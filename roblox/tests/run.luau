--!strict
-- Tests de la logique partagée, exécutés hors de Roblox avec Lune : `lune run tests/run`

local Pieces = (require :: any)("../src/shared/Pieces")
local Director = (require :: any)("../src/shared/Director")
local GameLogic = (require :: any)("../src/shared/GameLogic")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("ok   - " .. name)
	else
		failed += 1
		print("FAIL - " .. name .. "\n       " .. tostring(err))
	end
end
local function check(cond: any, msg: string?)
	if not cond then
		error(msg or "assertion failed", 2)
	end
end

local function seeded(seed: number): () -> number
	local s = seed
	return function()
		s = (s * 1664525 + 1013904223) % 4294967296
		return s / 4294967296
	end
end
local function P(name: string, ci: number?)
	local p = Pieces.make(name, function()
		return 0
	end)
	for _, c in p.cells do
		c.ci = ci or 1
	end
	return p
end
local function idx(r: number, c: number): number
	return r * 8 + c + 1
end
local function state(mode: string?)
	local s = GameLogic.newState(mode or "normal", seeded(1), 0.02)
	s.pieces = { P("dot"), P("dot"), P("dot") }
	return s
end

test("placement : hors grille et case occupée refusés", function()
	local g = GameLogic.emptyGrid()
	check(Pieces.canPlace(g, P("i3h"), 0, 5))
	check(not Pieces.canPlace(g, P("i3h"), 0, 6))
	check(not Pieces.canPlace(g, P("dot"), -1, 0))
	g[idx(2, 2)] = 1
	check(not Pieces.canPlace(g, P("o2"), 1, 1))
	check(Pieces.canPlace(g, P("o2"), 3, 3))
end)

test("ligne complète effacée", function()
	local s = state()
	s.grid[idx(0, 0)] = 4
	for c = 0, 6 do
		s.grid[idx(7, c)] = 2
	end
	local res = GameLogic.applyMove(s, 1, 7, 7)
	check(res and #res.rows == 1 and res.rows[1] == 7)
	check(#res.cleared == 8)
	for c = 0, 7 do
		check(s.grid[idx(7, c)] == 0)
	end
	check(res.points.total == 81, "1 bloc + 80 pour la ligne")
end)

test("croix ligne + colonne : 15 cases, 30 points", function()
	local s = state()
	s.grid[idx(0, 0)] = 4
	for c = 0, 7 do
		s.grid[idx(3, c)] = 1
	end
	for r = 0, 7 do
		s.grid[idx(r, 5)] = 1
	end
	s.grid[idx(3, 5)] = 0
	local res = GameLogic.applyMove(s, 1, 3, 5)
	check(res.nLines == 2 and #res.cleared == 15)
	check(res.points.lines == 240, "2 lignes d'un coup = 80 x 3")
end)

test("combo multiplie les points puis retombe", function()
	local s = state()
	s.grid[idx(0, 0)] = 4
	for c = 0, 6 do
		s.grid[idx(7, c)] = 2
		s.grid[idx(6, c)] = 2
	end
	GameLogic.applyMove(s, 1, 7, 7)
	local r2 = GameLogic.applyMove(s, 2, 6, 7)
	check(r2.comboMult == 2 and r2.points.lines == 160, "ligne en combo x2")
	for i = 1, GameLogic.COMBO_GRACE do
		s.pieces = { P("dot"), P("dot"), P("dot") }
		GameLogic.applyMove(s, 1, 2, i)
	end
	check(s.combo == 0, "combo retombé")
end)

test("perfect clear : gros bonus et style suivant", function()
	local s = state()
	for c = 0, 6 do
		s.grid[idx(0, c)] = 3
	end
	local res = GameLogic.applyMove(s, 1, 0, 7)
	check(res.perfect and res.points.perfect == GameLogic.PERFECT_BONUS)
	check(s.theme == 1, "style suivant")
	check(GameLogic.deserialize(GameLogic.serialize(s)).theme == 1)
end)

test("refill quand les 3 pièces sont posées ; différé côté client", function()
	local s = state()
	GameLogic.applyMove(s, 1, 0, 0)
	GameLogic.applyMove(s, 2, 0, 1)
	local r = GameLogic.applyMove(s, 3, 0, 2, seeded(3), { budget = 0.02 })
	check(r.refilled and s.pieces[1] and s.pieces[2] and s.pieces[3])
	local c = state()
	GameLogic.applyMove(c, 1, 0, 0)
	GameLogic.applyMove(c, 2, 0, 1)
	local rc = GameLogic.applyMove(c, 3, 0, 2, nil, { deferRefill = true })
	check(rc.needsRefill and not c.over and not c.pieces[1])
end)

local function stuckGrid(g: { number })
	for r = 0, 7 do
		for c = 0, 7 do
			g[idx(r, c)] = (r * 3 + c) % 6 + 1
		end
	end
	for r = 0, 7 do
		g[idx(r, r)] = 0
		g[idx(r, (r + 4) % 8)] = 0
	end
end

test("game over en mode normal", function()
	local s = state("normal")
	stuckGrid(s.grid)
	s.pieces = { P("dot"), P("o2"), P("i3h") }
	local res = GameLogic.applyMove(s, 1, 0, 0)
	check(res.over and s.over)
end)

test("mode facile : coup de pouce au lieu du game over (serveur et client)", function()
	local s = state("easy")
	check(s.rescues == GameLogic.RESCUES)
	stuckGrid(s.grid)
	s.pieces = { P("dot"), P("o2"), P("i3h") }
	local res = GameLogic.applyMove(s, 1, 0, 0, seeded(5), { budget = 0.05 })
	check(not res.over and res.rescued and #res.rescued == 2)
	check(s.rescues == GameLogic.RESCUES - 1)
	check(GameLogic.anyMove(s.grid, s.pieces), "une pièce rentre après le coup de pouce")
	local c = state("easy")
	stuckGrid(c.grid)
	c.pieces = { P("dot"), P("o2"), P("i3h") }
	local rc = GameLogic.applyMove(c, 1, 0, 0, nil, { deferRefill = true })
	check(rc.needsRescue and not c.over)
end)

test("le client prédit exactement comme le serveur", function()
	local rng = seeded(9)
	local server = GameLogic.newState("easy", rng, 0.02)
	local client = assert(GameLogic.deserialize(GameLogic.serialize(server)))
	for _ = 1, 40 do
		-- premier coup possible
		local mv = nil
		for slot = 1, 3 do
			local p = server.pieces[slot]
			if p and not mv then
				for r = 0, 8 - p.h do
					for c = 0, 8 - p.w do
						if not mv and Pieces.canPlace(server.grid, p, r, c) then
							mv = { slot, r, c }
						end
					end
				end
			end
		end
		if not mv then
			break
		end
		local rs = GameLogic.applyMove(server, mv[1], mv[2], mv[3], rng, { budget = 0.02 })
		local rcl = GameLogic.applyMove(client, mv[1], mv[2], mv[3], nil, { deferRefill = true })
		check(rs and rcl and rs.points.total == rcl.points.total, "mêmes points")
		check(GameLogic.gridKey(server.grid) == GameLogic.gridKey(client.grid), "même grille")
		if rs.refilled or rs.rescued then
			client.pieces = table.clone(server.pieces)
			client.rescues, client.over = server.rescues, server.over
		end
		if server.over then
			break
		end
	end
	check(server.score == client.score, "même score")
end)

test("très facile : coups de pouce illimités", function()
	local s = state("zen")
	for k = 1, 5 do
		stuckGrid(s.grid)
		s.pieces = { P("dot"), P("o2"), P("i3h") }
		local res = GameLogic.applyMove(s, 1, 0, 0, seeded(30 + k), { budget = 0.05 })
		check(res and not res.over, `sauvé au blocage n°{k}`)
		check(GameLogic.anyMove(s.grid, s.pieces))
	end
	check(GameLogic.deserialize(GameLogic.serialize(s)).mode == "zen")
end)

test("très facile : pièces mieux adaptées à la grille", function()
	local function measure(zen: boolean)
		local clearNow, total = 0, 0
		for i = 1, 30 do
			local rng = seeded(1200 + i)
			local g = GameLogic.emptyGrid()
			for k = 1, 64 do
				if rng() < 0.45 then
					g[k] = 1
				end
			end
			local rows, cols = GameLogic.findFullLines(g)
			for _, r in rows do
				g[idx(r, 0)] = 0
			end
			for _, c in cols do
				g[idx(0, c)] = 0
			end
			local ps = Director.generate(g, { easy = true, zen = zen }, { rng = rng, budget = 1, maxEval = 40 })
			local bits = Director.toRows(g)
			for _, p in ps do
				total += 1
				local sh = Director.SH[p.name]
				local can = false
				for r = 0, 8 - sh.h do
					for c = 0, 8 - sh.w do
						if Director.fits(bits, sh, r, c) then
							local _, lines = Director.place(bits, sh, r, c)
							if lines > 0 then
								can = true
							end
						end
					end
				end
				if can then
					clearNow += 1
				end
			end
		end
		return clearNow / total
	end
	local e, z = measure(false), measure(true)
	print(string.format("       effacent tout de suite : facile %d %% -> très facile %d %%", e * 100, z * 100))
	check(z >= e, "très facile au moins aussi bon")
end)

test("format compact : aller-retour et rejet des données invalides", function()
	local p = Pieces.make("l4a", seeded(2))
	local q = Pieces.fromCompact(Pieces.toCompact(p))
	check(q and q.name == "l4a" and q.cells[4].ci == p.cells[4].ci)
	check(Pieces.fromCompact("l4a:12") == nil, "mauvais nombre de couleurs")
	check(Pieces.fromCompact("l4a:1297") == nil, "couleur hors plage")
	check(Pieces.fromCompact("nope:1") == nil)
	check(Pieces.fromCompact(42) == nil)
	local s = GameLogic.newState("easy", seeded(4), 0.02)
	s.score = 1234
	local d = GameLogic.deserialize(GameLogic.serialize(s))
	check(d and d.score == 1234 and d.mode == "easy")
	check(GameLogic.deserialize({ grid = "x", score = 1 }) == nil)
	local bad = GameLogic.serialize(s)
	bad.score = 0 / 0
	check(GameLogic.deserialize(bad) == nil, "NaN refusé")
end)

test("directeur : une ligne presque pleine -> le trio permet de l'effacer", function()
	local ok = 0
	for i = 1, 30 do
		local rng = seeded(100 + i)
		local g = GameLogic.emptyGrid()
		local hole = i % 8
		for c = 0, 7 do
			if c ~= hole then
				g[idx(7, c)] = 1
			end
		end
		g[idx(3, 2)] = 2
		local pieces = Director.generate(g, {}, { rng = rng, budget = 1, maxEval = 40 })
		if Director.analyze(g, pieces).lines > 0 then
			ok += 1
		end
	end
	check(ok >= 28, `effacement possible dans {ok}/30 cas`)
end)

test("directeur facile : peu de grosses pièces, toutes posables", function()
	local heavyN, heavyE, unfit = 0, 0, 0
	for i = 1, 30 do
		for _, easy in { false, true } do
			local rng = seeded(900 + i)
			local g = GameLogic.emptyGrid()
			for k = 1, 64 do
				if rng() < 0.4 then
					g[k] = 1
				end
			end
			local rows, cols = GameLogic.findFullLines(g)
			for _, r in rows do
				g[idx(r, 0)] = 0
			end
			for _, c in cols do
				g[idx(0, c)] = 0
			end
			local ps = Director.generate(g, { easy = easy }, { rng = rng, budget = 1, maxEval = 40 })
			for _, p in ps do
				if p.n >= 5 then
					if easy then
						heavyE += 1
					else
						heavyN += 1
					end
				end
				if easy and not Pieces.canPlaceAnywhere(g, p) then
					unfit += 1
				end
			end
		end
	end
	check(heavyE < heavyN / 2, `grosses pièces : facile {heavyE} vs normal {heavyN}`)
	check(unfit <= 2, `pièces impossibles en facile : {unfit}`)
end)

test("directeur : temps de calcul respecté", function()
	local rng = seeded(77)
	local worst = 0
	for _ = 1, 15 do
		local g = GameLogic.emptyGrid()
		for k = 1, 64 do
			if rng() < 0.45 then
				g[k] = 1
			end
		end
		local t = os.clock()
		Director.generate(g, { easy = true }, { rng = rng, budget = 0.025 })
		worst = math.max(worst, os.clock() - t)
	end
	print(string.format("       pire temps : %.1f ms (budget 25 ms)", worst * 1000))
	check(worst < 0.12, "pire cas trop long")
end)

print(string.format("\n%d réussis, %d échoués", passed, failed))
if failed > 0 then
	error("des tests ont échoué")
end
