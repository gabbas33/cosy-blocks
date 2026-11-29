--!strict
-- Partie de chaque joueur, côté serveur (autorité) :
--  - le serveur tire les pièces (directeur) et valide chaque coup ; le client ne fait que demander ;
--  - leaderstats « Record » et « Score » visibles par tout le serveur ;
--  - grilles en direct et annonces (perfect, combo, record) envoyées aux autres joueurs.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameLogic = require(Shared:WaitForChild("GameLogic"))
local Config = require(Shared:WaitForChild("Config"))
local Net = require(Shared:WaitForChild("Net"))
local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local RateLimit = require(script.Parent.Parent:WaitForChild("Lib"):WaitForChild("RateLimit"))

type Session = {
	state: GameLogic.State,
	profile: PlayerData.Profile,
	dirty: boolean,
	startBest: number, -- record au début de la partie (annonce « nouveau record » une seule fois)
	recordAnnounced: boolean,
	stats: { record: IntValue, score: IntValue },
	undo: { any }, -- états sauvegardés avant chaque coup (le plus récent à la fin)
}
local MAX_UNDO = 30
local LEVELS = { normal = true, easy = true, zen = true }

local sessions: { [Player]: Session } = {}
local remotes: Net.Remotes = {}
local random = Random.new()
local function rng(): number
	return random:NextNumber()
end

local function isInt(x: unknown, lo: number, hi: number): boolean
	return typeof(x) == "number" and x == x and x >= lo and x <= hi and x == math.floor(x)
end

local function boardPayload(player: Player, sess: Session)
	return {
		userId = player.UserId,
		name = player.DisplayName,
		score = sess.state.score,
		best = sess.profile.best,
		grid = GameLogic.gridKey(sess.state.grid),
		over = sess.state.over,
	}
end

local function sendState(player: Player, sess: Session, ack: number?)
	remotes.State:FireClient(player, {
		state = GameLogic.serialize(sess.state),
		best = sess.profile.best,
		level = sess.profile.level,
		undo = #sess.undo,
		ack = ack,
	})
end

local function feed(player: Player, kind: string, value: number?)
	remotes.Feed:FireAllClients({ userId = player.UserId, name = player.DisplayName, kind = kind, value = value })
end

local function refreshStats(sess: Session)
	sess.stats.score.Value = sess.state.score
	sess.stats.record.Value = sess.profile.best
end

local function newGame(player: Player, sess: Session)
	sess.state = GameLogic.newState(sess.profile.level :: any, rng, Config.DIRECTOR_BUDGET)
	table.clear(sess.undo)
	sess.startBest = sess.profile.best
	sess.recordAnnounced = false
	sess.profile.game = GameLogic.serialize(sess.state)
	sess.dirty = true
	refreshStats(sess)
	sendState(player, sess)
end

local function onPlace(player: Player, moveId: unknown, slot: unknown, r: unknown, c: unknown)
	if not RateLimit.allow(player, "Place", 15, 30) then
		return
	end
	if not isInt(moveId, 0, 2 ^ 31) or not isInt(slot, 1, 3) or not isInt(r, 0, 7) or not isInt(c, 0, 7) then
		return
	end
	local sess = sessions[player]
	if not sess then
		return
	end
	local s = sess.state
	local before = GameLogic.serialize(s)
	local res =
		GameLogic.applyMove(s, slot :: number, r :: number, c :: number, rng, { budget = Config.DIRECTOR_BUDGET })
	if res then
		table.insert(sess.undo, before)
		if #sess.undo > MAX_UNDO then
			table.remove(sess.undo, 1)
		end
	end
	if not res then
		-- coup refusé (désynchronisation ou triche) : on renvoie l'état officiel
		sendState(player, sess, moveId :: number)
		return
	end

	local profile = sess.profile
	if s.score > profile.best then
		profile.best = s.score
		if not sess.recordAnnounced and sess.startBest > 0 then
			sess.recordAnnounced = true
			feed(player, "record", s.score)
		end
	end
	if res.perfect then
		feed(player, "perfect")
	elseif res.nLines > 0 and res.combo >= 5 then
		feed(player, "combo", res.combo)
	end
	if s.over then
		profile.gamesPlayed += 1
		profile.game = nil
		feed(player, "over", s.score)
	else
		profile.game = GameLogic.serialize(s)
	end
	refreshStats(sess)
	sess.dirty = true

	remotes.MoveResult:FireClient(player, {
		ack = moveId,
		score = s.score,
		grid = GameLogic.gridKey(s.grid),
		refilled = res.refilled,
		rescued = res.rescued,
		pieces = if res.refilled or res.rescued then GameLogic.piecesCompact(s) else nil,
		rescues = s.rescues,
		over = s.over,
		undo = #sess.undo,
	})
end

local function onRestart(player: Player)
	if not RateLimit.allow(player, "Restart", 0.5, 2) then
		return
	end
	local sess = sessions[player]
	if sess then
		if not sess.state.over then
			sess.profile.gamesPlayed += 1
		end
		newGame(player, sess)
	end
end

local function applyLevel(sess: Session, level: string)
	local s = sess.state
	local was = s.mode
	s.mode = level :: any
	if level == "easy" and was ~= "easy" then
		s.rescues = GameLogic.RESCUES
	end
end

local function onSetLevel(player: Player, level: unknown)
	if not RateLimit.allow(player, "SetLevel", 2, 4) or typeof(level) ~= "string" or not LEVELS[level] then
		return
	end
	local sess = sessions[player]
	if not sess then
		return
	end
	sess.profile.level = level
	applyLevel(sess, level)
	local s = sess.state
	-- bloqué au moment du changement : coup de pouce tout de suite
	if not s.over and not GameLogic.anyMove(s.grid, s.pieces) and GameLogic.canRescue(s) then
		local sl = GameLogic.stuckSlots(s)
		GameLogic.rescue(s, sl, GameLogic.generate(s, rng, Config.DIRECTOR_BUDGET, #sl))
	end
	sess.profile.game = GameLogic.serialize(s)
	sendState(player, sess)
end

-- annuler le dernier coup : l'état d'avant est rétabli (score compris)
local function onUndo(player: Player)
	if not RateLimit.allow(player, "Undo", 3, 6) then
		return
	end
	local sess = sessions[player]
	if not sess or #sess.undo == 0 then
		return
	end
	local st = GameLogic.deserialize(table.remove(sess.undo))
	if not st then
		return
	end
	sess.state = st
	applyLevel(sess, sess.profile.level)
	sess.profile.game = GameLogic.serialize(st)
	sess.dirty = true
	refreshStats(sess)
	sendState(player, sess)
end

local function onResync(player: Player)
	if not RateLimit.allow(player, "Resync", 1, 3) then
		return
	end
	local sess = sessions[player]
	if sess then
		sendState(player, sess)
	end
end

local function makeStats(player: Player)
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local record = Instance.new("IntValue")
	record.Name = "Record"
	record.Parent = folder
	local score = Instance.new("IntValue")
	score.Name = "Score"
	score.Parent = folder
	folder.Parent = player
	return { record = record, score = score }
end

local function onPlayerAdded(player: Player)
	local profile = PlayerData.load(player)
	if not profile or not player.Parent then
		return
	end
	local state = profile.game and GameLogic.deserialize(profile.game)
	if state and state.over then
		state = nil
	end
	local sess: Session = {
		state = state or GameLogic.newState(profile.level :: any, rng, Config.DIRECTOR_BUDGET),
		profile = profile,
		dirty = true,
		startBest = profile.best,
		recordAnnounced = false,
		stats = makeStats(player),
		undo = {},
	}
	-- partie sauvegardée avec ses 3 emplacements vides (calcul interrompu) : on la complète
	if not (sess.state.pieces[1] or sess.state.pieces[2] or sess.state.pieces[3]) then
		GameLogic.refill(sess.state, rng, Config.DIRECTOR_BUDGET)
	end
	applyLevel(sess, profile.level)
	sessions[player] = sess
	refreshStats(sess)
	sendState(player, sess)
	-- grilles des joueurs déjà présents
	local others = {}
	for other, otherSess in sessions do
		if other ~= player then
			table.insert(others, boardPayload(other, otherSess))
		end
	end
	if #others > 0 then
		remotes.Boards:FireClient(player, others)
	end
end

local GameService = {}

function GameService.init()
	remotes = Net.create(ReplicatedStorage)
	PlayerData.onBeforeSave(function(player, profile)
		local sess = sessions[player]
		if sess then
			profile.game = if sess.state.over then nil else GameLogic.serialize(sess.state)
		end
	end)
end

function GameService.start()
	remotes.Place.OnServerEvent:Connect(onPlace)
	remotes.Restart.OnServerEvent:Connect(onRestart)
	remotes.SetLevel.OnServerEvent:Connect(onSetLevel)
	remotes.Undo.OnServerEvent:Connect(onUndo)
	remotes.Resync.OnServerEvent:Connect(onResync)

	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		sessions[player] = nil
		remotes.Boards:FireAllClients({ { userId = player.UserId, gone = true } })
	end)

	-- diffusion groupée des grilles qui ont changé
	while true do
		task.wait(Config.BOARD_BROADCAST_INTERVAL)
		local batch = {}
		for player, sess in sessions do
			if sess.dirty then
				sess.dirty = false
				table.insert(batch, boardPayload(player, sess))
			end
		end
		if #batch > 0 then
			remotes.Boards:FireAllClients(batch)
		end
	end
end

return GameService
