--!strict
--!native
-- Catalogue de pièces et opérations de base sur la grille (logique pure, partagée client/serveur).
-- Grille : tableau plat de 64 nombres, index r*8 + c + 1 (r, c de 0 à 7). 0 = vide, 1..6 = couleur.

export type Cell = { r: number, c: number, ci: number }
export type Piece = { name: string, cells: { Cell }, w: number, h: number, n: number }
export type Shape = {
	name: string,
	rows: { string },
	weight: number,
	cells: { { r: number, c: number } },
	w: number,
	h: number,
	n: number,
}
export type Rng = () -> number

local N = 8
local NUM_COLORS = 6

local SHAPES: { [string]: Shape } = {}
local NAMES: { string } = {}

local function add(name: string, rows: { string }, weight: number)
	local cells = {}
	for r, row in rows do
		for c = 1, #row do
			if string.sub(row, c, c) == "X" then
				table.insert(cells, { r = r - 1, c = c - 1 })
			end
		end
	end
	SHAPES[name] = { name = name, rows = rows, weight = weight, cells = cells, w = #rows[1], h = #rows, n = #cells }
	table.insert(NAMES, name)
end

add("dot", { "X" }, 1.0)
add("i2h", { "XX" }, 1.3)
add("i2v", { "X", "X" }, 1.3)
add("i3h", { "XXX" }, 1.3)
add("i3v", { "X", "X", "X" }, 1.3)
add("i4h", { "XXXX" }, 0.9)
add("i4v", { "X", "X", "X", "X" }, 0.9)
add("i5h", { "XXXXX" }, 0.55)
add("i5v", { "X", "X", "X", "X", "X" }, 0.55)
add("o2", { "XX", "XX" }, 1.3)
add("o3", { "XXX", "XXX", "XXX" }, 0.55)
add("r23", { "XXX", "XXX" }, 0.7)
add("r32", { "XX", "XX", "XX" }, 0.7)
-- coins (3 cases)
add("c3a", { "XX", "X." }, 1.1)
add("c3b", { "XX", ".X" }, 1.1)
add("c3c", { "X.", "XX" }, 1.1)
add("c3d", { ".X", "XX" }, 1.1)
-- grands coins (5 cases)
add("c5a", { "XXX", "X..", "X.." }, 0.65)
add("c5b", { "XXX", "..X", "..X" }, 0.65)
add("c5c", { "X..", "X..", "XXX" }, 0.65)
add("c5d", { "..X", "..X", "XXX" }, 0.65)
-- L / J (4 cases)
add("l4a", { "XXX", "X.." }, 0.8)
add("l4b", { "XXX", "..X" }, 0.8)
add("l4c", { "X..", "XXX" }, 0.8)
add("l4d", { "..X", "XXX" }, 0.8)
add("l4e", { "X.", "X.", "XX" }, 0.8)
add("l4f", { ".X", ".X", "XX" }, 0.8)
add("l4g", { "XX", "X.", "X." }, 0.8)
add("l4h", { "XX", ".X", ".X" }, 0.8)
-- T
add("t4a", { "XXX", ".X." }, 0.7)
add("t4b", { ".X.", "XXX" }, 0.7)
add("t4c", { "X.", "XX", "X." }, 0.7)
add("t4d", { ".X", "XX", ".X" }, 0.7)
-- S / Z
add("s4a", { ".XX", "XX." }, 0.75)
add("z4a", { "XX.", ".XX" }, 0.75)
add("s4b", { "X.", "XX", ".X" }, 0.75)
add("z4b", { ".X", "XX", "X." }, 0.75)
-- diagonales
add("d2a", { "X.", ".X" }, 0.45)
add("d2b", { ".X", "X." }, 0.45)
add("d3a", { "X..", ".X.", "..X" }, 0.4)
add("d3b", { "..X", ".X.", "X.." }, 0.4)

local Pieces = {}
Pieces.N = N
Pieces.NUM_COLORS = NUM_COLORS
Pieces.SHAPES = SHAPES
Pieces.NAMES = NAMES

function Pieces.idx(r: number, c: number): number
	return r * N + c + 1
end

function Pieces.make(name: string, rng: Rng): Piece
	local s = SHAPES[name]
	local cells = table.create(s.n)
	for _, b in s.cells do
		table.insert(cells, { r = b.r, c = b.c, ci = math.floor(rng() * NUM_COLORS) + 1 })
	end
	return { name = name, cells = cells, w = s.w, h = s.h, n = s.n }
end

-- Forme compacte pour le réseau et la sauvegarde : "l4a:3152" (nom : une couleur par bloc)
function Pieces.toCompact(p: Piece): string
	local digits = table.create(#p.cells)
	for i, b in p.cells do
		digits[i] = tostring(b.ci)
	end
	return p.name .. ":" .. table.concat(digits)
end

function Pieces.fromCompact(str: unknown): Piece?
	if typeof(str) ~= "string" or #str > 24 then
		return nil
	end
	local name, colors = string.match(str, "^(%w+):(%d+)$")
	if not name or not colors then
		return nil
	end
	local s = SHAPES[name]
	if not s or #colors ~= s.n then
		return nil
	end
	local cells = table.create(s.n)
	for i, b in s.cells do
		local ci = tonumber(string.sub(colors, i, i)) :: number
		if ci < 1 or ci > NUM_COLORS then
			return nil
		end
		cells[i] = { r = b.r, c = b.c, ci = ci }
	end
	return { name = name, cells = cells, w = s.w, h = s.h, n = s.n }
end

function Pieces.canPlace(grid: { number }, p: Piece, r0: number, c0: number): boolean
	for _, b in p.cells do
		local r, c = r0 + b.r, c0 + b.c
		if r < 0 or c < 0 or r >= N or c >= N then
			return false
		end
		if grid[r * N + c + 1] ~= 0 then
			return false
		end
	end
	return true
end

function Pieces.canPlaceAnywhere(grid: { number }, p: Piece): boolean
	for r = 0, N - p.h do
		for c = 0, N - p.w do
			if Pieces.canPlace(grid, p, r, c) then
				return true
			end
		end
	end
	return false
end

function Pieces.fullness(grid: { number }): number
	local n = 0
	for i = 1, N * N do
		if grid[i] ~= 0 then
			n += 1
		end
	end
	return n / (N * N)
end

-- Tirage aléatoire simple (secours du directeur) : au moins une pièce posable si possible.
function Pieces.randomSet(grid: { number }, rng: Rng, count: number): { Piece }
	for _ = 1, 60 do
		local set = {}
		for _ = 1, count do
			local total = 0
			for _, name in NAMES do
				total += SHAPES[name].weight
			end
			local x = rng() * total
			local chosen = NAMES[#NAMES]
			for _, name in NAMES do
				x -= SHAPES[name].weight
				if x <= 0 then
					chosen = name
					break
				end
			end
			table.insert(set, Pieces.make(chosen, rng))
		end
		for _, p in set do
			if Pieces.canPlaceAnywhere(grid, p) then
				return set
			end
		end
	end
	local small = { "dot", "i2h", "i2v", "c3a", "c3b", "c3c", "c3d" }
	local set = {}
	for _ = 1, count do
		table.insert(set, Pieces.make(small[math.floor(rng() * #small) + 1], rng))
	end
	return set
end

return Pieces
