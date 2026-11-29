--!nocheck
-- Banc d'essai du serveur hors de Roblox (Lune) : `lune run tests/server_smoke`
-- DataStore, joueurs et réseau sont simulés ; les objets créés par le serveur (RemoteEvent, leaderstats)
-- sont de vrais objets Roblox (via @lune/roblox), donc leurs propriétés sont vérifiées.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local task = require("@lune/task")
local RealInstance = roblox.Instance

local function Signal()
	local s = { fns = {} }
	function s:Connect(fn)
		table.insert(self.fns, fn)
		return { Disconnect = function() end }
	end
	function s:Fire(...)
		for _, fn in self.fns do
			task.spawn(fn, ...)
		end
	end
	return s
end

-- vrais objets Roblox ; événements et envois réseau simulés
local toClient = {} -- { joueur, remote, données }
local wrappers = setmetatable({}, { __mode = "k" })
local events = {}
local function unwrap(v)
	if type(v) == "table" and rawget(v, "__inst") then
		return rawget(v, "__inst")
	end
	return v
end
local function wrap(inst)
	if inst == nil then
		return nil
	end
	if wrappers[inst] then
		return wrappers[inst]
	end
	local proxy = setmetatable({}, {
		__index = function(_, k)
			if k == "OnServerEvent" or k == "Event" then
				events[inst] = events[inst] or Signal()
				return events[inst]
			end
			if k == "Fire" then -- BindableEvent
				return function(_, ...)
					events[inst] = events[inst] or Signal()
					events[inst]:Fire(...)
				end
			end
			if k == "FireClient" then
				return function(_, player, data)
					table.insert(toClient, { player, inst.Name, data })
				end
			end
			if k == "FireAllClients" then
				return function(_, data)
					table.insert(toClient, { "all", inst.Name, data })
				end
			end
			if k == "WaitForChild" or k == "FindFirstChild" then
				return function(_, n)
					return wrap(inst:FindFirstChild(n))
				end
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
	})
	rawset(proxy, "__inst", inst)
	wrappers[inst] = proxy
	return proxy
end

-- arbre des scripts
local function Node(name, path, inst)
	local n = { Name = name, path = path, children = {}, __inst = inst }
	function n:WaitForChild(c)
		return assert(self.children[c], "enfant introuvable : " .. c)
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
local ReplicatedStorage = Node("ReplicatedStorage", nil, RealInstance.new("Folder"))
local Shared = add(ReplicatedStorage, Node("Shared"))
for _, m in { "Pieces", "Director", "GameLogic", "Net", "Config", "Assets" } do
	add(Shared, Node(m, "src/shared/" .. m .. ".luau"))
end
local Server = Node("Server")
local Systems = add(Server, Node("Systems"))
add(Systems, Node("GameService", "src/server/Systems/GameService.luau"))
add(Systems, Node("PlayerData", "src/server/Systems/PlayerData.luau"))
local Lib = add(Server, Node("Lib"))
add(Lib, Node("RateLimit", "src/server/Lib/RateLimit.luau"))

-- DataStore simulé (en mémoire), avec panne injectable
local db = {}
local failNext = 0
local store = {
	UpdateAsync = function(_, key, fn)
		if failNext > 0 then
			failNext -= 1
			error("panne simulée")
		end
		local copy = db[key] and roblox and db[key]
		local res = fn(copy)
		if res ~= nil then
			db[key] = res
		end
		return res
	end,
}

local PlayerAdded, PlayerRemoving = Signal(), Signal()
local closeFns = {}
local services = {
	Players = {
		PlayerAdded = PlayerAdded,
		PlayerRemoving = PlayerRemoving,
		GetPlayers = function()
			return {}
		end,
	},
	ReplicatedStorage = ReplicatedStorage,
	DataStoreService = {
		GetDataStore = function()
			return store
		end,
	},
	RunService = {
		IsStudio = function()
			return false
		end,
	},
}
local game = {
	JobId = "serveur-1",
	GetService = function(_, n)
		return assert(services[n], "service non simulé : " .. n)
	end,
	BindToClose = function(_, fn)
		table.insert(closeFns, fn)
	end,
}

local cache, env = {}, nil
local function requireNode(node)
	if cache[node] ~= nil then
		return cache[node]
	end
	local menv = setmetatable({ script = node }, { __index = env })
	local fn = luau.load(fs.readFile(node.path), { debugName = node.path, environment = menv, injectGlobals = false })
	cache[node] = fn()
	return cache[node]
end
env = {
	game = game,
	require = requireNode,
	task = task,
	Instance = {
		new = function(cls)
			return wrap(RealInstance.new(cls))
		end,
	},
	Random = {
		new = function()
			return {
				NextNumber = function()
					return math.random()
				end,
			}
		end,
	},
	warn = function(...)
		print("       [warn]", ...)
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
		print = print,
	}
do
	env[k] = v
end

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

-- joueur simulé (UserId, Kick…) adossé à un vrai objet pour y ranger les leaderstats
local function Player(id, name)
	local p = { UserId = id, DisplayName = name, Parent = {}, kicked = nil, __inst = RealInstance.new("Folder") }
	function p:Kick(msg)
		self.kicked = msg
	end
	function p:FindFirstChild(n)
		return p.__inst:FindFirstChild(n)
	end
	return p
end
local function lastTo(player, remote)
	for i = #toClient, 1, -1 do
		local e = toClient[i]
		if e[1] == player and e[2] == remote then
			return e[3]
		end
	end
	return nil
end

-- démarrage du serveur
local PlayerData = requireNode(Systems.children.PlayerData)
local GameService = requireNode(Systems.children.GameService)
local GameLogic = requireNode(Shared.children.GameLogic)
local Pieces = requireNode(Shared.children.Pieces)
PlayerData.init()
GameService.init()
task.spawn(PlayerData.start)
task.spawn(GameService.start)
task.wait(0.1)
local remotes = ReplicatedStorage.__inst:FindFirstChild("Remotes")
check(remotes and remotes:FindFirstChild("Place") and remotes:FindFirstChild("Undo"), "remotes créés par le serveur")
local function fire(name, player, ...)
	events[remotes:FindFirstChild(name)]:Fire(player, ...)
	task.wait(0.05)
end

-- ancienne sauvegarde v1 (interrupteur « facile » coupé) : doit devenir le niveau « normal »
db["u_42"] = { data = { version = 1, best = 1234, easy = false, gamesPlayed = 3 } }
local alice = Player(42, "Alice")
PlayerAdded:Fire(alice)
task.wait(0.3)
local st = lastTo(alice, "State")
check(
	st ~= nil and st.level == "normal" and st.best == 1234,
	"ancienne sauvegarde migrée (niveau normal, record 1234)"
)
check(db["u_42"].lock and db["u_42"].lock.jobId == "serveur-1", "verrou de session posé")
local stats = alice.__inst:FindFirstChild("leaderstats")
check(stats and stats:FindFirstChild("Record").Value == 1234, "leaderstats « Record » visible par les autres")

-- un coup valide
local s = GameLogic.deserialize(st.state)
local slot, r, c
for k = 1, 3 do
	local p = s.pieces[k]
	if p and not slot then
		for rr = 0, 8 - p.h do
			for cc = 0, 8 - p.w do
				if not slot and Pieces.canPlace(s.grid, p, rr, cc) then
					slot, r, c = k, rr, cc
				end
			end
		end
	end
end
fire("Place", alice, 1, slot, r, c)
local mr = lastTo(alice, "MoveResult")
check(mr and mr.ack == 1 and mr.score > 0 and mr.undo == 1, `coup accepté (score {mr and mr.score}, 1 coup annulable)`)

-- données truquées : ignorées sans planter
local function repliesTo(player)
	local n = 0
	for _, e in toClient do
		if e[1] == player then
			n += 1
		end
	end
	return n
end
local before = repliesTo(alice)
fire("Place", alice, 2, 0 / 0, 0, 0)
fire("Place", alice, 3, "1", 0, 0)
fire("Place", alice, 4, 1, 99, 0)
fire("Place", alice, math.huge, 1, 0, 0)
fire("SetLevel", alice, "triche")
check(repliesTo(alice) == before, "données truquées ignorées (NaN, texte, hors grille, niveau inconnu)")

-- annuler : retour à l'état d'avant
fire("Undo", alice)
local after = lastTo(alice, "State")
check(after and after.state.score == 0 and after.undo == 0, "annulation : score revenu à 0")

-- niveau « Très facile »
fire("SetLevel", alice, "zen")
local z = lastTo(alice, "State")
check(z and z.level == "zen" and z.state.mode == "zen", "niveau « Très facile » appliqué")

-- nouvelle partie
fire("Restart", alice)
check(lastTo(alice, "State").state.score == 0, "nouvelle partie")

-- départ : sauvegarde + verrou libéré
fire("Place", alice, 5, 1, 0, 0)
PlayerRemoving:Fire(alice)
task.wait(0.3)
check(db["u_42"].lock == nil, "départ : verrou libéré")
check(db["u_42"].data.level == "zen" and db["u_42"].data.version == 2, "départ : niveau et version sauvegardés")
check(db["u_42"].data.game ~= nil, "départ : partie en cours sauvegardée")

-- retour : la partie reprend
local alice2 = Player(42, "Alice")
PlayerAdded:Fire(alice2)
task.wait(0.3)
local back = lastTo(alice2, "State")
check(back and back.state.grid == db["u_42"].data.game.grid, "retour : la partie reprend où elle en était")

-- un autre serveur tient encore le verrou : pas de chargement, le joueur est prévenu
db["u_7"] =
	{ data = { version = 2, best = 0, level = "easy", gamesPlayed = 0 }, lock = { jobId = "autre", time = os.time() } }
local bob = Player(7, "Bob")
PlayerAdded:Fire(bob)
task.wait(13)
check(bob.kicked ~= nil, "verrou d'un autre serveur respecté (joueur prévenu)")

print(string.format("\n%d réussis, %d échoués", passed, failed))
-- les boucles du serveur (autosave, diffusion) tournent sans fin : on quitte explicitement
require("@lune/process").exit(if failed > 0 then 1 else 0)
