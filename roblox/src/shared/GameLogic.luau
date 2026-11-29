--!strict
-- Logique pure du jeu, identique côté serveur (autorité) et côté client (prédiction instantanée).

local Pieces: typeof(require(script.Parent.Pieces)) = if script
	then require(script.Parent.Pieces)
	else (require :: any)("./Pieces")
local Director: typeof(require(script.Parent.Director)) = if script
	then require(script.Parent.Director)
	else (require :: any)("./Director")

type Piece = Pieces.Piece
type Cell = Pieces.Cell
type Rng = Pieces.Rng

local N = 8
--[[ Comptabilité façon Block Blast (la formule officielle n'est pas publiée ; barème des guides de joueurs) :
	+1 par bloc posé ; 10 par bloc effacé (une ligne = 80) avec un coefficient selon le nombre de lignes
	effacées d'un coup (2 = x3, 3 = x6, 4 = x10…) ; multiplicateur de combo x1, x2, x3… ; bonus grille vidée. ]]
local PER_BLOCK_PLACED = 1
local PER_CLEARED_BLOCK = 10
local PERFECT_BONUS = 2400
local COMBO_GRACE = 3
local RESCUES = 3
local THEME_COUNT = 5 -- styles de blocs : un nouveau à chaque grille vidée

export type Mode = "normal" | "easy" | "zen"
export type State = {
	grid: { number },
	score: number,
	combo: number,
	grace: number,
	dry: number,
	recent: { string },
	mode: Mode,
	rescues: number,
	pieces: { Piece | false },
	over: boolean,
	theme: number,
}
export type MoveResult = {
	placed: { Cell },
	rows: { number },
	cols: { number },
	cleared: { Cell },
	nLines: number,
	points: { place: number, lines: number, perfect: number, total: number },
	combo: number,
	comboMult: number,
	perfect: boolean,
	refilled: boolean,
	needsRefill: boolean,
	needsRescue: boolean,
	rescued: { number }?,
	over: boolean,
}
export type MoveOpts = { deferRefill: boolean?, budget: number? }
export type Saved = {
	grid: string,
	score: number,
	combo: number,
	grace: number,
	dry: number,
	recent: { string },
	mode: string,
	rescues: number,
	pieces: { string },
	over: boolean,
	theme: number,
}

local GameLogic = {}
GameLogic.N = N
GameLogic.PERFECT_BONUS = PERFECT_BONUS
GameLogic.COMBO_GRACE = COMBO_GRACE
GameLogic.RESCUES = RESCUES
GameLogic.THEME_COUNT = THEME_COUNT

function GameLogic.emptyGrid(): { number }
	return table.create(N * N, 0)
end

function GameLogic.lineScore(n: number): number
	if n <= 0 then
		return 0
	end
	return (n * (n + 1) / 2) * PER_CLEARED_BLOCK * N
end

function GameLogic.findFullLines(grid: { number }): ({ number }, { number })
	local rows, cols = {}, {}
	for r = 0, N - 1 do
		local full = true
		for c = 0, N - 1 do
			if grid[r * N + c + 1] == 0 then
				full = false
				break
			end
		end
		if full then
			table.insert(rows, r)
		end
	end
	for c = 0, N - 1 do
		local full = true
		for r = 0, N - 1 do
			if grid[r * N + c + 1] == 0 then
				full = false
				break
			end
		end
		if full then
			table.insert(cols, c)
		end
	end
	return rows, cols
end

-- lignes qui seraient complétées par une pose hypothétique
function GameLogic.previewLines(grid: { number }, p: Piece, r0: number, c0: number): ({ number }, { number })
	local g = table.clone(grid)
	for _, b in p.cells do
		g[(r0 + b.r) * N + c0 + b.c + 1] = 1
	end
	return GameLogic.findFullLines(g)
end

function GameLogic.isEmpty(grid: { number }): boolean
	for i = 1, N * N do
		if grid[i] ~= 0 then
			return false
		end
	end
	return true
end

function GameLogic.anyMove(grid: { number }, pieces: { Piece | false }): boolean
	for _, p in pieces do
		if p and Pieces.canPlaceAnywhere(grid, p) then
			return true
		end
	end
	return false
end

function GameLogic.dirCtx(s: State)
	return {
		combo = s.combo,
		grace = s.grace,
		dry = s.dry,
		recent = s.recent,
		easy = s.mode ~= "normal",
		zen = s.mode == "zen",
	}
end

function GameLogic.canRescue(s: State): boolean
	return s.mode == "zen" or (s.mode == "easy" and s.rescues > 0)
end

function GameLogic.stuckSlots(s: State): { number }
	local out = {}
	for i = 1, 3 do
		if s.pieces[i] then
			table.insert(out, i)
		end
	end
	return out
end

local function pushRecent(s: State, pieces: { Piece })
	for _, p in pieces do
		table.insert(s.recent, p.name)
	end
	while #s.recent > 6 do
		table.remove(s.recent, 1)
	end
end

function GameLogic.setPieces(s: State, pieces: { Piece })
	s.pieces = { pieces[1] or false, pieces[2] or false, pieces[3] or false }
	pushRecent(s, pieces)
	s.over = not GameLogic.anyMove(s.grid, s.pieces)
end

-- coup de pouce : remplace les pièces bloquées (slots) par celles fournies
function GameLogic.rescue(s: State, slots: { number }, pieces: { Piece })
	for i, slot in slots do
		s.pieces[slot] = pieces[i] or false
	end
	if s.mode ~= "zen" then
		s.rescues = math.max(0, s.rescues - 1)
	end
	pushRecent(s, pieces)
	s.over = not GameLogic.anyMove(s.grid, s.pieces)
end

function GameLogic.generate(s: State, rng: Rng?, budget: number?, count: number?): { Piece }
	return Director.generate(s.grid, GameLogic.dirCtx(s), { rng = rng, budget = budget, count = count })
end

function GameLogic.refill(s: State, rng: Rng?, budget: number?)
	GameLogic.setPieces(s, GameLogic.generate(s, rng, budget, 3))
	if s.over and GameLogic.canRescue(s) then
		GameLogic.rescue(s, { 1, 2, 3 }, GameLogic.generate(s, rng, budget, 3))
	end
end

function GameLogic.newState(mode: Mode?, rng: Rng?, budget: number?): State
	local m: Mode = mode or "normal"
	local s: State = {
		grid = GameLogic.emptyGrid(),
		score = 0,
		combo = 0,
		grace = 0,
		dry = 0,
		recent = {},
		mode = m,
		rescues = if m == "easy" then RESCUES else 0,
		pieces = { false, false, false },
		over = false,
		theme = 0,
	}
	GameLogic.refill(s, rng, budget)
	return s
end

--[[
	Pose la pièce du slot (1..3) avec son coin haut-gauche en (r0, c0), 0..7.
	Renvoie nil si le coup est invalide. Avec deferRefill (client), aucune pièce n'est générée :
	le résultat signale needsRefill / needsRescue et le serveur enverra les pièces.
]]
function GameLogic.applyMove(s: State, slot: number, r0: number, c0: number, rng: Rng?, opts: MoveOpts?): MoveResult?
	local o: MoveOpts = opts or {}
	local piece = s.pieces[slot]
	if not piece or s.over or not Pieces.canPlace(s.grid, piece, r0, c0) then
		return nil
	end
	local placed: { Cell } = {}
	for _, b in piece.cells do
		local cell = { r = r0 + b.r, c = c0 + b.c, ci = b.ci }
		table.insert(placed, cell)
		s.grid[cell.r * N + cell.c + 1] = cell.ci
	end
	s.pieces[slot] = false

	local rows, cols = GameLogic.findFullLines(s.grid)
	local nLines = #rows + #cols
	local cleared: { Cell } = {}
	local seen: { [number]: boolean } = {}
	local function take(r: number, c: number)
		local k = r * N + c + 1
		if not seen[k] then
			seen[k] = true
			table.insert(cleared, { r = r, c = c, ci = s.grid[k] })
		end
	end
	for _, r in rows do
		for c = 0, N - 1 do
			take(r, c)
		end
	end
	for _, c in cols do
		for r = 0, N - 1 do
			take(r, c)
		end
	end
	for _, k in cleared do
		s.grid[k.r * N + k.c + 1] = 0
	end

	local placePts, comboMult, linePts, perfectPts = #placed * PER_BLOCK_PLACED, 1, 0, 0
	if nLines > 0 then
		s.combo += 1
		s.grace = COMBO_GRACE
		comboMult = s.combo
		linePts = GameLogic.lineScore(nLines) * comboMult
	elseif s.combo > 0 then
		s.grace -= 1
		if s.grace <= 0 then
			s.combo, s.grace = 0, 0
		end
	end
	s.dry = if nLines > 0 then 0 else s.dry + 1
	local perfect = nLines > 0 and GameLogic.isEmpty(s.grid)
	if perfect then
		perfectPts = PERFECT_BONUS
		s.theme = (s.theme + 1) % THEME_COUNT -- grille vidée : nouveau style pour la suite
	end
	local total = placePts + linePts + perfectPts
	s.score += total

	local refilled, needsRefill, needsRescue = false, false, false
	local rescued: { number }? = nil
	if not s.pieces[1] and not s.pieces[2] and not s.pieces[3] then
		if o.deferRefill then
			needsRefill = true
			s.over = false
		else
			GameLogic.refill(s, rng, o.budget)
			refilled = true
		end
	else
		s.over = not GameLogic.anyMove(s.grid, s.pieces)
	end
	-- mode facile : bloqué -> coup de pouce au lieu du game over
	if s.over and not needsRefill and not refilled and GameLogic.canRescue(s) then
		if o.deferRefill then
			needsRescue = true
			s.over = false
		else
			local sl = GameLogic.stuckSlots(s)
			GameLogic.rescue(s, sl, GameLogic.generate(s, rng, o.budget, #sl))
			rescued = sl
		end
	end

	return {
		placed = placed,
		rows = rows,
		cols = cols,
		cleared = cleared,
		nLines = nLines,
		points = { place = placePts, lines = linePts, perfect = perfectPts, total = total },
		combo = s.combo,
		comboMult = comboMult,
		perfect = perfect,
		refilled = refilled,
		needsRefill = needsRefill,
		needsRescue = needsRescue,
		rescued = rescued,
		over = s.over,
	}
end

function GameLogic.gridKey(grid: { number }): string
	local parts = table.create(N * N)
	for i = 1, N * N do
		parts[i] = tostring(grid[i])
	end
	return table.concat(parts)
end

function GameLogic.piecesCompact(s: State): { string }
	local out = table.create(3)
	for i = 1, 3 do
		local p = s.pieces[i]
		out[i] = if p then Pieces.toCompact(p) else ""
	end
	return out
end

-- forme sauvegardable (JSON) : grille en chaîne de 64 chiffres, pièces en chaînes compactes
function GameLogic.serialize(s: State): Saved
	return {
		grid = GameLogic.gridKey(s.grid),
		score = s.score,
		combo = s.combo,
		grace = s.grace,
		dry = s.dry,
		recent = table.clone(s.recent),
		mode = s.mode,
		rescues = s.rescues,
		pieces = GameLogic.piecesCompact(s),
		over = s.over,
		theme = s.theme,
	}
end

local function nonNegInt(x: unknown, max: number): number?
	if typeof(x) ~= "number" or x ~= x or x < 0 or x > max or x ~= math.floor(x) then
		return nil
	end
	return x
end

function GameLogic.parseGrid(str: unknown): { number }?
	if typeof(str) ~= "string" or #str ~= N * N or not string.match(str, "^[0-6]+$") then
		return nil
	end
	local grid = table.create(N * N, 0)
	for i = 1, N * N do
		grid[i] = string.byte(str, i) - 48
	end
	return grid
end

-- relit une sauvegarde (ou un état envoyé par le serveur) en validant tout ; nil si invalide
function GameLogic.deserialize(t: unknown): State?
	if typeof(t) ~= "table" then
		return nil
	end
	local d = t :: any
	local grid = GameLogic.parseGrid(d.grid)
	local score = nonNegInt(d.score, 2 ^ 40)
	local combo = nonNegInt(d.combo, 10000)
	local grace = nonNegInt(d.grace, COMBO_GRACE)
	local dry = nonNegInt(d.dry, 1e9)
	local rescues = nonNegInt(d.rescues, RESCUES)
	if not grid or not score or not combo or not grace or not dry or not rescues then
		return nil
	end
	if typeof(d.pieces) ~= "table" or #d.pieces ~= 3 then
		return nil
	end
	local pieces: { Piece | false } = { false, false, false }
	for i = 1, 3 do
		local str = d.pieces[i]
		if str ~= "" then
			local p = Pieces.fromCompact(str)
			if not p then
				return nil
			end
			pieces[i] = p
		end
	end
	local recent: { string } = {}
	if typeof(d.recent) == "table" then
		for _, n in d.recent do
			if typeof(n) == "string" and Pieces.SHAPES[n] and #recent < 6 then
				table.insert(recent, n)
			end
		end
	end
	return {
		grid = grid,
		score = score,
		combo = combo,
		grace = grace,
		dry = dry,
		recent = recent,
		mode = if d.mode == "easy" or d.mode == "zen" then d.mode else "normal",
		rescues = rescues,
		pieces = pieces,
		over = d.over == true,
		theme = nonNegInt(d.theme, THEME_COUNT - 1) or 0,
	}
end

return GameLogic
