--!nocheck
-- Banc d'essai du client hors de Roblox (Lune) : `lune run tests/client_smoke`
-- Les objets d'interface sont de vrais objets Roblox (via @lune/roblox) : chaque propriété affectée est
-- vérifiée (nom et type). Les services (souris, réseau, caméra…) sont simulés. Une partie est jouée.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local RealInstance = roblox.Instance

--------------------------------------------------------------------------------
-- signaux simulés
--------------------------------------------------------------------------------
local function Signal()
	local s = { fns = {} }
	function s:Connect(fn)
		table.insert(self.fns, fn)
		return { Disconnect = function() end }
	end
	function s:Fire(...)
		for _, fn in self.fns do
			fn(...)
		end
	end
	return s
end

--------------------------------------------------------------------------------
-- enveloppe d'instance : propriétés réelles (vérifiées), événements simulés
--------------------------------------------------------------------------------
local EVENTS = {
	Activated = true,
	InputBegan = true,
	MouseEnter = true,
	MouseLeave = true,
	MouseButton1Click = true,
	Changed = true,
}
local wrappers = setmetatable({}, { __mode = "k" })
local signals = {}
local unwrap
local wrap

local function signalFor(inst, key)
	signals[inst] = signals[inst] or {}
	signals[inst][key] = signals[inst][key] or Signal()
	return signals[inst][key]
end

wrap = function(inst)
	if inst == nil then
		return nil
	end
	if wrappers[inst] then
		return wrappers[inst]
	end
	local proxy = {}
	setmetatable(proxy, {
		__index = function(_, k)
			if EVENTS[k] then
				return signalFor(inst, k)
			end
			if k == "GetPropertyChangedSignal" then
				return function(_, prop)
					return signalFor(inst, "prop_" .. prop)
				end
			end
			if k == "FindFirstChild" or k == "WaitForChild" then
				return function(_, n)
					return wrap(inst:FindFirstChild(n))
				end
			end
			if k == "FindFirstChildOfClass" then
				return function(_, cls)
					for _, c in inst:GetChildren() do
						if c.ClassName == cls then
							return wrap(c)
						end
					end
					return nil
				end
			end
			if k == "GetChildren" then
				return function()
					local out = {}
					for i, c in inst:GetChildren() do
						out[i] = wrap(c)
					end
					return out
				end
			end
			if k == "Destroy" or k == "SetAttribute" or k == "GetAttribute" or k == "IsA" then
				return function(_, ...)
					return inst[k](inst, ...)
				end
			end
			if k == "AbsoluteSize" then
				return roblox.Vector2.new(0, 0)
			end
			local v = inst[k]
			if typeof(v) == "Instance" then
				return wrap(v)
			end
			return v
		end,
		__newindex = function(_, k, v)
			inst[k] = unwrap(v)
		end,
		__tostring = function()
			return inst.Name
		end,
	})
	wrappers[inst] = proxy
	rawset(proxy, "__inst", inst)
	return proxy
end
unwrap = function(v)
	if type(v) == "table" and rawget(v, "__inst") then
		return rawget(v, "__inst")
	end
	return v
end

local function findDescendant(root, name)
	for _, c in root:GetDescendants() do
		if c.Name == name then
			return wrap(c)
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- arbre de scripts simulé (d'après default.project.json) et require
--------------------------------------------------------------------------------
local function Node(name, path)
	local n = { Name = name, path = path, children = {}, Parent = nil }
	function n:WaitForChild(c)
		local x = self.children[c]
		assert(x, "enfant introuvable : " .. c .. " dans " .. self.Name)
		return x
	end
	n.FindFirstChild = function(self, c)
		return self.children[c]
	end
	function n:GetChildren()
		local out = {}
		for _, c in self.children do
			table.insert(out, c)
		end
		return out
	end
	function n:IsA(cls)
		return cls == "ModuleScript" and self.path ~= nil
	end
	-- comme dans Roblox : script.Parent.Pieces désigne l'enfant « Pieces »
	return setmetatable(n, {
		__index = function(self, k)
			return rawget(self, "children")[k]
		end,
	})
end
local function add(parent, child)
	parent.children[child.Name] = child
	child.Parent = parent
	return child
end

local ReplicatedStorage = Node("ReplicatedStorage")
local Shared = add(ReplicatedStorage, Node("Shared"))
for _, m in { "Pieces", "Director", "GameLogic", "Net", "Config", "Assets" } do
	add(Shared, Node(m, "src/shared/" .. m .. ".luau"))
end
local ClientScript = Node("Client")
local Controllers = add(ClientScript, Node("Controllers"))
add(Controllers, Node("GameController", "src/client/Controllers/GameController.luau"))
add(Controllers, Node("SocialController", "src/client/Controllers/SocialController.luau"))
local Lib = add(ClientScript, Node("Lib"))
add(Lib, Node("Ui", "src/client/Lib/Ui.luau"))

-- remotes simulés : on enregistre ce que le client envoie
local sent = {}
local Remotes = add(ReplicatedStorage, Node("Remotes"))
for _, name in { "Place", "Restart", "SetLevel", "Undo", "Resync", "State", "MoveResult", "Boards", "Feed" } do
	local r = add(Remotes, Node(name))
	r.OnClientEvent = Signal()
	r.FireServer = function(_, ...)
		table.insert(sent, { name, ... })
	end
end

--------------------------------------------------------------------------------
-- services simulés
--------------------------------------------------------------------------------
local PlayerGui = wrap(RealInstance.new("Folder"))
PlayerGui.Name = "PlayerGui"
local LocalPlayer = {
	UserId = 1,
	DisplayName = "Moi",
	WaitForChild = function(_, n)
		assert(n == "PlayerGui")
		return PlayerGui
	end,
	IsFriendsWith = function()
		return true
	end,
}
local viewport = roblox.Vector2.new(390, 844)
local camSignal = Signal()
local workspace = {
	CurrentCamera = setmetatable({}, {
		__index = function(_, k)
			if k == "ViewportSize" then
				return viewport
			end
			if k == "GetPropertyChangedSignal" then
				return function()
					return camSignal
				end
			end
		end,
	}),
}
local RenderStepped = Signal()
local UIS = { InputBegan = Signal(), InputChanged = Signal(), InputEnded = Signal() }
function UIS:IsKeyDown()
	return false
end
local played = {}
local services = {
	Players = {
		LocalPlayer = LocalPlayer,
		PlayerRemoving = Signal(),
		GetUserThumbnailAsync = function()
			return ""
		end,
	},
	ReplicatedStorage = ReplicatedStorage,
	RunService = {
		RenderStepped = RenderStepped,
		IsStudio = function()
			return true
		end,
	},
	UserInputService = UIS,
	GuiService = {
		GetGuiInset = function()
			return roblox.Vector2.new(0, 58), roblox.Vector2.new(0, 0)
		end,
	},
	SoundService = {
		__inst = RealInstance.new("Folder"), -- les Sound y sont rangés comme dans Roblox
		PlayLocalSound = function(_, s)
			table.insert(played, s.SoundId)
		end,
	},
	StarterGui = { SetCoreGuiEnabled = function() end },
	SocialService = {
		CanSendGameInviteAsync = function()
			return true
		end,
		PromptGameInvite = function() end,
	},
	TweenService = {
		Create = function()
			return { Play = function() end }
		end,
	},
}
local game = {
	GetService = function(_, name)
		return assert(services[name], "service non simulé : " .. name)
	end,
}

--------------------------------------------------------------------------------
-- chargement des modules avec cet environnement
--------------------------------------------------------------------------------
local cache = {}
local env
local function requireNode(node)
	if type(node) == "string" then
		error("require par chemin non prévu : " .. node)
	end
	if cache[node] ~= nil then
		return cache[node]
	end
	local src = fs.readFile(node.path)
	local menv = setmetatable({ script = node }, { __index = env })
	local fn = luau.load(src, { debugName = node.path, environment = menv, injectGlobals = false })
	local result = fn()
	cache[node] = result
	return result
end
env = {
	game = game,
	workspace = workspace,
	require = requireNode,
	task = task,
	Instance = {
		new = function(cls)
			return wrap(RealInstance.new(cls))
		end,
	},
	UDim = roblox.UDim,
	UDim2 = roblox.UDim2,
	Vector2 = roblox.Vector2,
	Vector3 = roblox.Vector3,
	Color3 = roblox.Color3,
	ColorSequence = roblox.ColorSequence,
	ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
	NumberSequence = roblox.NumberSequence,
	NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
	Enum = roblox.Enum,
	Random = roblox.Random,
	TweenInfo = {
		new = function()
			return {}
		end,
	},
	warn = function(...)
		print("[warn]", ...)
	end,
}
for k, v in
	{
		math = math,
		table = table,
		string = string,
		os = os,
		bit32 = bit32,
		coroutine = coroutine,
		utf8 = utf8,
		pcall = pcall,
		xpcall = xpcall,
		error = error,
		assert = assert,
		type = type,
		typeof = typeof,
		tostring = tostring,
		tonumber = tonumber,
		pairs = pairs,
		ipairs = ipairs,
		next = next,
		select = select,
		setmetatable = setmetatable,
		getmetatable = getmetatable,
		rawget = rawget,
		rawset = rawset,
		rawequal = rawequal,
		print = print,
	}
do
	env[k] = v
end

--------------------------------------------------------------------------------
-- scénario
--------------------------------------------------------------------------------
local Pieces = requireNode(Shared.children.Pieces)
local GameLogic = requireNode(Shared.children.GameLogic)
local GameController = requireNode(Controllers.children.GameController)
local Social = requireNode(Controllers.children.SocialController)
local Ui = requireNode(Lib.children.Ui)

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed += 1
		print("ok   - " .. msg)
	else
		failed += 1
		print("FAIL - " .. msg)
	end
end

local function frames(n)
	for _ = 1, n do
		RenderStepped:Fire(1 / 60)
		task.wait(1 / 60)
	end
end

Social.start()
GameController.init()
task.spawn(GameController.start)
task.wait(0.05)
local gui = PlayerGui.__inst:FindFirstChild("CosyBlocks")
check(gui ~= nil, "interface construite (téléphone)")

-- état initial envoyé par le serveur
local seed = 7
local function rng()
	seed = (seed * 1664525 + 1013904223) % 4294967296
	return seed / 4294967296
end
local st = GameLogic.newState("easy", rng, 0.02)
Remotes.children.State.OnClientEvent:Fire({ state = GameLogic.serialize(st), best = 500, level = "easy", undo = 0 })
frames(40)

-- conversions repère maquette -> écran (même calcul que le client)
local function screen(lay, x, y)
	local W, H = viewport.X, viewport.Y
	local top = 58
	local avail = W - Social.dockWidth(W, H)
	local s = math.min(avail / lay.w, (H - top) / lay.contentH)
	local offX = (avail - lay.w * s) / 2
	local offY = math.max(top - lay.top * s, (H - lay.h * s) / 2)
	return roblox.Vector3.new(x * s + offX, y * s + offY - top, 0)
end
local PORTRAIT = {
	w = 924,
	h = 1999,
	top = 95,
	contentH = 1660,
	bx = 54,
	by = 472,
	trays = { { 194, 1530 }, { 462, 1530 }, { 730, 1530 } },
}
local LANDSCAPE = {
	w = 1640,
	h = 1000,
	top = 24,
	contentH = 976,
	bx = 411,
	by = 103,
	trays = { { 1445, 235 }, { 1445, 500 }, { 1445, 765 } },
}

-- un coup à la souris : la pièce est centrée sous le curseur
local function playMouseMove(lay, label)
	local slot, r, c
	for k = 1, 3 do
		local p = st.pieces[k]
		if p and not slot then
			for rr = 0, 8 - p.h do
				for cc = 0, 8 - p.w do
					if not slot and Pieces.canPlace(st.grid, p, rr, cc) then
						slot, r, c = k, rr, cc
					end
				end
			end
		end
	end
	local p = st.pieces[slot]
	local hit = findDescendant(gui, "Hit" .. slot)
	local from = screen(lay, lay.trays[slot][1], lay.trays[slot][2])
	local tx, ty = lay.bx + c * 102 + p.w * 51, lay.by + r * 102 + p.h * 51
	hit.InputBegan:Fire({ UserInputType = roblox.Enum.UserInputType.MouseButton1, Position = from })
	frames(3)
	for i = 1, 8 do
		local q = i / 8
		local x = lay.trays[slot][1] + (tx - lay.trays[slot][1]) * q
		local y = lay.trays[slot][2] + (ty - lay.trays[slot][2]) * q
		UIS.InputChanged:Fire({ UserInputType = roblox.Enum.UserInputType.MouseMovement, Position = screen(lay, x, y) })
		frames(1)
	end
	frames(12)
	local before = #sent
	UIS.InputEnded:Fire({ UserInputType = roblox.Enum.UserInputType.MouseButton1, Position = screen(lay, tx, ty) })
	frames(5)
	local last = sent[#sent]
	check(
		#sent == before + 1 and last[1] == "Place" and last[3] == slot and last[4] == r and last[5] == c,
		`{label} : pose envoyée au serveur (pièce {slot} en {r},{c})`
	)
	-- le serveur applique le même coup et accuse réception
	local res = GameLogic.applyMove(st, slot, r, c, rng, { budget = 0.02 })
	Remotes.children.MoveResult.OnClientEvent:Fire({
		ack = last[2],
		score = st.score,
		grid = GameLogic.gridKey(st.grid),
		refilled = res.refilled,
		rescued = res.rescued,
		pieces = if res.refilled or res.rescued then GameLogic.piecesCompact(st) else nil,
		rescues = st.rescues,
		over = st.over,
		undo = 1,
	})
	frames(60)
	local resync = false
	for _, e in sent do
		if e[1] == "Resync" then
			resync = true
		end
	end
	check(not resync, `{label} : prédiction identique au serveur (pas de resynchronisation)`)
end

playMouseMove(PORTRAIT, "téléphone")

-- réglages : niveau « Très facile », puis annuler
findDescendant(gui, "Settings").Activated:Fire()
frames(2)
local zenBtn
for _, d in gui:GetDescendants() do
	if d.ClassName == "TextButton" and d.Text == "Très facile" then
		zenBtn = wrap(d)
	end
end
zenBtn.Activated:Fire()
frames(2)
check(sent[#sent][1] == "SetLevel" and sent[#sent][2] == "zen", "réglages : niveau « Très facile » envoyé")
local undoBtn
for _, d in gui:GetDescendants() do
	if d.ClassName == "TextButton" and string.find(d.Text, "Annuler", 1, true) and d.Visible then
		undoBtn = wrap(d)
	end
end
undoBtn.Activated:Fire()
frames(2)
check(sent[#sent][1] == "Undo", "bouton « Annuler le dernier coup » envoyé")
Remotes.children.State.OnClientEvent:Fire({ state = GameLogic.serialize(st), best = 500, level = "zen", undo = 0 })
frames(30)

-- passage en écran PC (paysage) : l'interface se reconstruit
viewport = roblox.Vector2.new(1920, 1080)
camSignal:Fire()
frames(20)
gui = PlayerGui.__inst:FindFirstChild("CosyBlocks")
local stage = gui and gui:FindFirstChild("Stage")
check(stage and stage.Size.X.Offset == 1640, "interface PC (paysage) reconstruite")
playMouseMove(LANDSCAPE, "PC")

-- grille vidée : nouveau style
st.grid = GameLogic.emptyGrid()
for c = 0, 6 do
	st.grid[c + 1] = 3
end
st.pieces = { Pieces.make("dot", rng), false, false }
Remotes.children.State.OnClientEvent:Fire({ state = GameLogic.serialize(st), best = 500, level = "zen", undo = 0 })
frames(30)
local hit = findDescendant(gui, "Hit1")
hit.InputBegan:Fire({ UserInputType = roblox.Enum.UserInputType.MouseButton1, Position = screen(LANDSCAPE, 1445, 235) })
frames(3)
local tx, ty = LANDSCAPE.bx + 7 * 102 + 51, LANDSCAPE.by + 51
UIS.InputChanged:Fire({ UserInputType = roblox.Enum.UserInputType.MouseMovement, Position = screen(LANDSCAPE, tx, ty) })
frames(12)
UIS.InputEnded:Fire({ UserInputType = roblox.Enum.UserInputType.MouseButton1, Position = screen(LANDSCAPE, tx, ty) })
for _ = 1, 150 do
	RenderStepped:Fire(1 / 60)
	task.wait(1 / 60)
end
check(Ui.theme == 1, "grille vidée : style « " .. Ui.THEMES[Ui.theme + 1].name .. " » appliqué")
check(#played > 0, `sons joués : {#played}`)

print(string.format("\n%d réussis, %d échoués", passed, failed))
if failed > 0 then
	error("banc d'essai client en échec")
end
