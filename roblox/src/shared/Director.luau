--!strict
--!native
--!optimize 2
-- Directeur de pièces : choisit des trios qui rendent le jeu satisfaisant (et facile en mode facile).
-- Pour chaque trio candidat, une recherche en faisceau trouve la meilleure façon de le jouer et note :
-- lignes effacées (bonus fort pour plusieurs lignes), combo prolongé, perfect clear, santé de la grille,
-- et en mode facile la tolérance (le trio marche dans plusieurs ordres, chaque pièce rentre tout de suite).
-- La grille est codée en bitboard : 8 entiers de 8 bits (bit c = colonne c occupée).

local Pieces: typeof(require(script.Parent.Pieces)) = if script
	then require(script.Parent.Pieces)
	else (require :: any)("./Pieces")

type Piece = Pieces.Piece
type Rng = Pieces.Rng

export type Ctx = { combo: number?, grace: number?, dry: number?, recent: { string }?, easy: boolean?, zen: boolean? }
export type Opts = { rng: Rng?, budget: number?, maxEval: number?, generosity: number?, beam: number?, count: number? }
export type Info = {
	names: { string }?,
	score: number?,
	depth: number?,
	lines: number?,
	perfect: boolean?,
	evals: number,
	ms: number,
	fallback: boolean?,
}
export type Job = { step: (self: Job, slice: number) -> { Piece }? }

local band, bor, bxor, bnot, lshift, rshift = bit32.band, bit32.bor, bit32.bxor, bit32.bnot, bit32.lshift, bit32.rshift
local FULL = 255
local GRACE = 3

local PC = table.create(1024, 0)
for i = 1, 1023 do
	PC[i + 1] = PC[rshift(i, 1) + 1] + band(i, 1)
end
local function pc(v: number): number
	return PC[v + 1]
end

-- valeurs de « plaisir »
local CLEAR_V = { 14, 42, 80, 125, 170, 215, 260, 305, 350 }
local PER_BLOCK = 0.8
local COMBO_STEP = 7
local COMBO_BREAK = 14
local PERFECT_V = 170

type Mask = {
	name: string,
	m: { number },
	h: number,
	w: number,
	n: number,
	weight: number,
	cells: { { number } },
	perim: number,
}
local SH: { [string]: Mask } = {}
for _, name in Pieces.NAMES do
	local s = Pieces.SHAPES[name]
	local m = table.create(s.h, 0)
	for i, row in s.rows do
		local v = 0
		for c = 1, #row do
			if string.sub(row, c, c) == "X" then
				v = bor(v, lshift(1, c - 1))
			end
		end
		m[i] = v
	end
	local cells = {}
	for _, b in s.cells do
		table.insert(cells, { b.r, b.c })
	end
	local inner = 0
	for _, a in cells do
		for _, b in cells do
			if (b[1] == a[1] and b[2] == a[2] + 1) or (b[2] == a[2] and b[1] == a[1] + 1) then
				inner += 1
			end
		end
	end
	SH[name] = {
		name = name,
		m = m,
		h = s.h,
		w = s.w,
		n = s.n,
		weight = s.weight,
		cells = cells,
		perim = #cells * 4 - inner * 2,
	}
end

-- part des côtés de la pièce posée en (r0, c0) qui touchent un bloc ou un bord (1 = s'emboîte parfaitement)
local NEIGH = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }
local function snug(rows: { number }, s: Mask, r0: number, c0: number): number
	local touch = 0
	for _, cell in s.cells do
		local r, c = r0 + cell[1], c0 + cell[2]
		for _, d in NEIGH do
			local nr, nc = r + d[1], c + d[2]
			if nr < 0 or nr > 7 or nc < 0 or nc > 7 then
				touch += 1
			else
				local inPiece = false
				for _, o in s.cells do
					if o[1] == nr - r0 and o[2] == nc - c0 then
						inPiece = true
						break
					end
				end
				if not inPiece and band(rshift(rows[nr + 1], nc), 1) == 1 then
					touch += 1
				end
			end
		end
	end
	return touch / s.perim
end

local function toRows(grid: { number }): { number }
	local rows = table.create(8, 0)
	for r = 0, 7 do
		local v = 0
		for c = 0, 7 do
			if grid[r * 8 + c + 1] ~= 0 then
				v = bor(v, lshift(1, c))
			end
		end
		rows[r + 1] = v
	end
	return rows
end

local function fits(rows: { number }, s: Mask, r: number, c: number): boolean
	for i = 1, s.h do
		if band(rows[r + i], lshift(s.m[i], c)) ~= 0 then
			return false
		end
	end
	return true
end

-- pose + effacement ; renvoie (nouvelles lignes, nb de lignes effacées)
local function place(rows: { number }, s: Mask, r: number, c: number): ({ number }, number)
	local out = table.clone(rows)
	for i = 1, s.h do
		out[r + i] = bor(out[r + i], lshift(s.m[i], c))
	end
	local colAnd, fullRows = FULL, 0
	for i = 1, 8 do
		colAnd = band(colAnd, out[i])
		if out[i] == FULL then
			fullRows = bor(fullRows, lshift(1, i - 1))
		end
	end
	local lines = pc(fullRows) + pc(colAnd)
	if lines > 0 then
		local keep = band(bnot(colAnd), FULL)
		for i = 1, 8 do
			if band(rshift(fullRows, i - 1), 1) == 1 then
				out[i] = 0
			else
				out[i] = band(out[i], keep)
			end
		end
	end
	return out, lines
end

local function isEmpty(rows: { number }): boolean
	for i = 1, 8 do
		if rows[i] ~= 0 then
			return false
		end
	end
	return true
end

-- qualité d'une grille pour la suite
local function boardValue(rows: { number }): number
	local filled, trans, iso, near, prevE = 0, 0, 0, 0, 0
	for r = 1, 8 do
		local v = rows[r]
		local E = band(bnot(v), FULL)
		filled += pc(v)
		local p = bor(lshift(v, 1), 1, 512)
		trans += pc(band(bxor(p, rshift(p, 1)), 511))
		local below = if r < 8 then band(bnot(rows[r + 1]), FULL) else 0
		local nb = band(bor(lshift(E, 1), rshift(E, 1), prevE, below), FULL)
		iso += pc(band(E, band(bnot(nb), FULL)))
		prevE = E
		local k = pc(v)
		if k == 7 then
			near += 3
		elseif k == 6 then
			near += 1.2
		end
		if r < 8 then
			trans += pc(bxor(v, rows[r + 1]))
		end
	end
	trans += pc(band(bnot(rows[1]), FULL)) + pc(band(bnot(rows[8]), FULL))
	for c = 0, 7 do
		local k = 0
		for r = 1, 8 do
			k += band(rshift(rows[r], c), 1)
		end
		if k == 7 then
			near += 3
		elseif k == 6 then
			near += 1.2
		end
	end
	local o3 = false
	for r = 1, 6 do
		local E = band(bnot(bor(rows[r], rows[r + 1], rows[r + 2])), FULL)
		if band(E, rshift(E, 1), rshift(E, 2)) ~= 0 then
			o3 = true
			break
		end
	end
	local h5 = false
	for r = 1, 8 do
		local E = band(bnot(rows[r]), FULL)
		if band(E, rshift(E, 1), rshift(E, 2), rshift(E, 3), rshift(E, 4)) ~= 0 then
			h5 = true
			break
		end
	end
	local v5 = false
	for r = 1, 4 do
		if band(bnot(bor(rows[r], rows[r + 1], rows[r + 2], rows[r + 3], rows[r + 4])), FULL) ~= 0 then
			v5 = true
			break
		end
	end
	return 0.25 * (64 - filled)
		- 0.35 * trans
		- 2.2 * iso
		+ near
		+ (if o3 then 5 else -14)
		+ (if h5 then 2.5 else -5)
		+ (if v5 then 2.5 else -5)
end

local PERMS = {
	{ { 1 } },
	{ { 1, 2 }, { 2, 1 } },
	{ { 1, 2, 3 }, { 1, 3, 2 }, { 2, 1, 3 }, { 2, 3, 1 }, { 3, 1, 2 }, { 3, 2, 1 } },
}
local function uniqueOrders(shapes: { Mask }): { { number } }
	local seen, out = {}, {}
	for _, o in PERMS[#shapes] do
		local parts = table.create(#o)
		for i, k in o do
			parts[i] = shapes[k].name
		end
		local key = table.concat(parts, ",")
		if not seen[key] then
			seen[key] = true
			table.insert(out, o)
		end
	end
	return out
end

type Node = {
	rows: { number },
	val: number,
	combo: number,
	grace: number,
	lines: number,
	perfect: boolean,
	clearMoves: number,
	prio: number,
}
export type SearchResult = {
	score: number,
	depth: number,
	lines: number,
	perfect: boolean,
	clearMoves: number,
	okOrders: number,
	nOrders: number,
}

local function byPrio(a: Node, b: Node): boolean
	return a.prio > b.prio
end

-- Meilleure séquence de pose (recherche en faisceau sur tous les ordres)
local function search(rows0: { number }, shapes: { Mask }, ctx: Ctx, B: number?): SearchResult
	local beamW = B or 4
	local best: SearchResult? = nil
	local okOrders, nOrders = 0, 0
	for _, ord in uniqueOrders(shapes) do
		local beam: { Node } = {
			{
				rows = rows0,
				val = 0,
				combo = ctx.combo or 0,
				grace = ctx.grace or 0,
				lines = 0,
				perfect = false,
				clearMoves = 0,
				prio = 0,
			},
		}
		local depth = 0
		for k = 1, #shapes do
			local s = shapes[ord[k]]
			local nextNodes: { Node } = {}
			for _, nd in beam do
				for r = 0, 8 - s.h do
					for c = 0, 8 - s.w do
						if fits(nd.rows, s, r, c) then
							local out, lines = place(nd.rows, s, r, c)
							local v = nd.val + PER_BLOCK * s.n
							local combo, grace, perfect, cm = nd.combo, nd.grace, nd.perfect, nd.clearMoves
							if lines > 0 then
								combo += 1
								grace = GRACE
								cm += 1
								v += CLEAR_V[math.min(lines, 9)] + COMBO_STEP * math.min(combo - 1, 6)
								if isEmpty(out) then
									v += PERFECT_V
									perfect = true
								end
							elseif combo > 0 then
								grace -= 1
								if grace <= 0 then
									combo, grace = 0, 0
									v -= COMBO_BREAK
								end
							end
							table.insert(nextNodes, {
								rows = out,
								val = v,
								combo = combo,
								grace = grace,
								lines = nd.lines + lines,
								perfect = perfect,
								clearMoves = cm,
								prio = v + boardValue(out),
							})
						end
					end
				end
			end
			if #nextNodes == 0 then
				break
			end
			depth = k
			table.sort(nextNodes, byPrio)
			if #nextNodes > beamW then
				beam = table.move(nextNodes, 1, beamW, 1, table.create(beamW))
			else
				beam = nextNodes
			end
		end
		local top = beam[1]
		nOrders += 1
		if depth == #shapes then
			okOrders += 1
		end
		local score = if depth == #shapes
			then top.prio + (if top.combo > 0 then 4 else 0)
			else -1e6 + depth * 1e4 + top.prio
		if not best or score > best.score then
			best = {
				score = score,
				depth = depth,
				lines = top.lines,
				perfect = top.perfect,
				clearMoves = top.clearMoves,
				okOrders = 0,
				nOrders = 0,
			}
		end
	end
	local res = best :: SearchResult
	res.okOrders, res.nOrders = okOrders, nOrders
	return res
end

local Director = { lastInfo = nil :: Info? }

type Stat = { fitsN: number, clearN: number, maxL: number, maxSnug: number }
type Cand = { names: { string }, pre: number, score: number, res: SearchResult? }

-- Calcul découpable : job:step(secondes) avance au plus ~ce temps et renvoie les pièces quand c'est fini.
function Director.createJob(grid: { number }, ctxIn: Ctx?, optsIn: Opts?): Job
	local ctx: Ctx = ctxIn or {}
	local opts: Opts = optsIn or {}
	local rng: Rng = opts.rng or math.random
	local t0 = os.clock()
	local budget = opts.budget or 0.06
	local maxEval = opts.maxEval or 48
	local count = opts.count or 3
	local zen = ctx.zen == true -- très facile : pièces taillées pour la grille du moment
	local easy = ctx.easy == true or zen
	local rows = toRows(grid)
	local filled = 0
	for _, v in rows do
		filled += pc(v)
	end
	local f = filled / 64

	-- statistiques de chaque forme seule
	local stats: { [string]: Stat } = {}
	for _, name in Pieces.NAMES do
		local s = SH[name]
		local fitsN, clearN, maxL, maxSnug = 0, 0, 0, 0
		for r = 0, 8 - s.h do
			for c = 0, 8 - s.w do
				if fits(rows, s, r, c) then
					fitsN += 1
					local _, lines = place(rows, s, r, c)
					if lines > 0 then
						clearN += 1
						maxL = math.max(maxL, lines)
					end
					if zen and filled > 0 then
						maxSnug = math.max(maxSnug, snug(rows, s, r, c))
					end
				end
			end
		end
		stats[name] = { fitsN = fitsN, clearN = clearN, maxL = maxL, maxSnug = maxSnug }
	end

	local heavyPenalty = if zen
		then (if f > 0.3 then 0.03 else 0.15)
		elseif easy then (if f > 0.4 then 0.1 elseif f > 0.25 then 0.25 else 0.4)
		else (if f > 0.55 then 0.25 elseif f > 0.4 then 0.6 else 1)
	local recent = ctx.recent or {}
	local baseW: { number } = {}
	for i, name in Pieces.NAMES do
		local s, st = SH[name], stats[name]
		local w = s.weight
		if s.n >= 5 then
			w *= heavyPenalty
		end
		if easy and s.n <= 3 then
			w *= 1.5
		end
		if zen then -- pièces qui effacent ou bouchent un trou
			w *= (if st.clearN > 0 then 3 + math.min(st.clearN, 6) * 0.5 else 1) * (0.5 + st.maxSnug)
		end
		if st.fitsN == 0 then
			w *= 0.06
		end
		local ml = math.min(st.maxL, 3)
		w *= 1 + 0.5 * ml + 0.45 * ml * ml
		local rc = 0
		for _, x in recent do
			if x == name then
				rc += 1
			end
		end
		baseW[i] = w * 0.45 ^ rc
	end
	local function pick(already: { string }): string
		local total = 0
		local ws = table.create(#baseW, 0)
		for i, w in baseW do
			local v = if table.find(already, Pieces.NAMES[i]) then w * 0.12 else w
			ws[i] = v
			total += v
		end
		local x = rng() * total
		for i, v in ws do
			x -= v
			if x <= 0 then
				return Pieces.NAMES[i]
			end
		end
		return Pieces.NAMES[#Pieces.NAMES]
	end

	-- candidats
	local seen: { [string]: boolean } = {}
	local cands: { Cand } = {}
	for _ = 1, 260 do
		if #cands >= 110 then
			break
		end
		local names: { string } = {}
		for _ = 1, count do
			table.insert(names, pick(names))
		end
		local heavy, dots = 0, 0
		for _, n in names do
			if SH[n].n >= 5 then
				heavy += 1
			end
			if n == "dot" then
				dots += 1
			end
		end
		local skip = (f > 0.4 and heavy >= 3) or (f > 0.55 and heavy >= 2) or dots > 1
		local sorted = table.clone(names)
		table.sort(sorted)
		local key = table.concat(sorted, ",")
		if not skip and not seen[key] then
			seen[key] = true
			local pre = rng() * 18
			for _, n in names do
				local st = stats[n]
				pre += st.maxL * st.maxL * 9 + st.maxL * 6 + math.min(st.clearN, 6) * 1.5 + (if st.fitsN > 0
					then 0
					else -25)
			end
			table.insert(cands, { names = names, pre = pre, score = 0 })
		end
	end
	table.sort(cands, function(a: Cand, b: Cand)
		return a.pre > b.pre
	end)

	local evaluated: { Cand } = {}
	local idx, spent = 1, os.clock() - t0
	local result: { Piece }? = nil

	local function evalOne(cd: Cand)
		local shapes = table.create(#cd.names)
		for i, n in cd.names do
			shapes[i] = SH[n]
		end
		local res = search(rows, shapes, ctx, opts.beam)
		local ease, multiNow = 0, 0
		for _, n in cd.names do
			ease += stats[n].clearN
			multiNow = math.max(multiNow, stats[n].maxL)
		end
		local score = res.score + math.min(ease, 10) * 1.2 + (if multiNow >= 2 then 10 * (multiNow - 1) else 0)
		if easy then
			local fitAll, room, heavy = true, 0, 0
			for _, n in cd.names do
				local st = stats[n]
				if st.fitsN == 0 then
					fitAll = false
				end
				room += math.log(1 + st.fitsN, 2)
				if SH[n].n >= 5 then
					heavy += 1
				end
			end
			score += 30 * res.okOrders / res.nOrders + 3 * room + (if fitAll then 12 else -30) - 8 * heavy
			if zen then
				-- trio jouable dans tous les ordres, chaque pièce trouve sa place dans la grille actuelle
				local fitBonus = 0
				for _, n in cd.names do
					local st = stats[n]
					fitBonus += (if st.clearN > 0 then 18 + 5 * math.min(st.clearN, 5) else 0) + 25 * st.maxSnug
				end
				score += (if res.okOrders == res.nOrders then 30 else -40) + fitBonus
			end
		end
		cd.res = res
		cd.score = score
		table.insert(evaluated, cd)
	end

	local function finish(): { Piece }
		local solvable: { Cand } = {}
		for _, c in evaluated do
			if (c.res :: SearchResult).depth == count then
				table.insert(solvable, c)
			end
		end
		local pool = solvable
		if #pool == 0 then
			pool = table.clone(evaluated)
			table.sort(pool, function(a: Cand, b: Cand)
				local da, db = (a.res :: SearchResult).depth, (b.res :: SearchResult).depth
				if da ~= db then
					return da > db
				end
				return a.score > b.score
			end)
			if #pool == 0 or (pool[1].res :: SearchResult).depth == 0 then
				Director.lastInfo = { fallback = true, evals = #evaluated, ms = spent * 1000 }
				return Pieces.randomSet(grid, rng, count)
			end
			pool = { pool[1] }
		end
		-- générosité : plus le joueur galère, plus on choisit parmi les tout meilleurs trios
		local g = opts.generosity or (if easy then 1 else 0.78)
		g += 0.06 * math.min(ctx.dry or 0, 5) + 0.5 * math.max(0, f - 0.45)
		g = math.clamp(g, 0, 1)
		local T = 2 + (1 - g) * 30
		table.sort(pool, function(a: Cand, b: Cand)
			return a.score > b.score
		end)
		local top = table.move(pool, 1, math.min(12, #pool), 1, {})
		local ws, total = table.create(#top, 0), 0
		for i, c in top do
			ws[i] = math.exp((c.score - top[1].score) / T)
			total += ws[i]
		end
		local x, chosen = rng() * total, top[1]
		for i, c in top do
			x -= ws[i]
			if x <= 0 then
				chosen = c
				break
			end
		end
		local cres = chosen.res :: SearchResult
		Director.lastInfo = {
			names = chosen.names,
			score = chosen.score,
			depth = cres.depth,
			lines = cres.lines,
			perfect = cres.perfect,
			evals = #evaluated,
			ms = spent * 1000,
		}
		local out = table.create(#chosen.names)
		for i, n in chosen.names do
			out[i] = Pieces.make(n, rng)
		end
		return out
	end

	local job = {}
	function job.step(_self: Job, slice: number): { Piece }?
		if result then
			return result
		end
		local s0 = os.clock()
		while idx <= #cands and idx <= maxEval do
			if idx > 8 and spent + os.clock() - s0 > budget then
				break
			end
			evalOne(cands[idx])
			idx += 1
			if os.clock() - s0 >= slice then
				spent += os.clock() - s0
				return nil
			end
		end
		spent += os.clock() - s0
		result = finish()
		return result
	end
	return (job :: any) :: Job
end

function Director.generate(grid: { number }, ctx: Ctx?, opts: Opts?): { Piece }
	return Director.createJob(grid, ctx, opts):step(math.huge) :: { Piece }
end

-- Analyse d'un trio donné (tests, bots)
function Director.analyze(grid: { number }, pieces: { Piece }, ctx: Ctx?): SearchResult
	local shapes = table.create(#pieces)
	for i, p in pieces do
		shapes[i] = SH[p.name]
	end
	return search(toRows(grid), shapes, ctx or {}, 6)
end

Director.toRows = toRows
Director.fits = fits
Director.place = place
Director.boardValue = boardValue
Director.snug = snug
Director.SH = SH

return Director
