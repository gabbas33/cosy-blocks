--!strict
-- Sauvegarde des joueurs : record, réglages, partie en cours.
-- Règles : UpdateAsync uniquement, retries avec backoff, verrou de session (un seul serveur
-- possède le profil), autosave décalé, sauvegarde au départ et à la fermeture du serveur.
-- Si le chargement échoue en jeu publié, on expulse avec un message plutôt que d'écraser la vraie sauvegarde.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local CURRENT_VERSION = 2
local LOCK_STALE = Config.AUTOSAVE_INTERVAL * 2.5

export type Profile = {
	version: number,
	best: number,
	level: string, -- "normal" | "easy" | "zen"
	game: any?, -- GameLogic.Saved
	gamesPlayed: number,
}

local DEFAULT_PROFILE: Profile = {
	version = CURRENT_VERSION,
	best = 0,
	level = "easy",
	game = nil,
	gamesPlayed = 0,
}

local MIGRATIONS: { [number]: (any) -> any } = {
	-- v1 -> v2 : interrupteur « mode facile » remplacé par un niveau à trois choix
	[1] = function(data)
		data.level = if data.easy == false then "normal" else "easy"
		data.easy = nil
		return data
	end,
}

local PlayerData = {}

local store: DataStore? = nil
local profiles: { [Player]: Profile } = {}
local temporary: { [Player]: boolean } = {} -- Studio sans accès API : rien n'est sauvegardé
local saveHooks: { (Player, Profile) -> () } = {}
local loadedSignal = Instance.new("BindableEvent")

local function deepCopy<T>(t: T): T
	if typeof(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t :: any do
		out[k] = deepCopy(v)
	end
	return out :: any
end

local function migrate(data: any): Profile
	if typeof(data) ~= "table" or typeof(data.version) ~= "number" then
		return deepCopy(DEFAULT_PROFILE)
	end
	while data.version < CURRENT_VERSION do
		local step = MIGRATIONS[data.version]
		if not step then
			error(`migration manquante depuis v{data.version}`)
		end
		data = step(data)
		data.version += 1
	end
	-- champs ajoutés plus tard : valeurs par défaut
	for k, v in DEFAULT_PROFILE :: any do
		if data[k] == nil then
			data[k] = deepCopy(v)
		end
	end
	return data
end

local function withRetry(attempts: number, fn: () -> ()): boolean
	local delaySeconds = 1
	for attempt = 1, attempts do
		local ok, err = pcall(fn)
		if ok then
			return true
		end
		warn(`[PlayerData] tentative {attempt}/{attempts} échouée : {err}`)
		if attempt < attempts then
			task.wait(delaySeconds)
			delaySeconds = math.min(delaySeconds * 2, 16)
		end
	end
	return false
end

local function keyFor(player: Player): string
	return "u_" .. player.UserId
end

-- Charge le profil et pose le verrou. Renvoie nil si le joueur a été expulsé.
function PlayerData.load(player: Player): Profile?
	local loaded: Profile? = nil
	if store then
		for _ = 1, 4 do
			local blocked = false
			local ok = withRetry(3, function()
				(store :: DataStore):UpdateAsync(keyFor(player), function(old: any)
					blocked = false
					local rec = if typeof(old) == "table" then old else { data = deepCopy(DEFAULT_PROFILE) }
					local lock = rec.lock
					if
						typeof(lock) == "table"
						and lock.jobId ~= game.JobId
						and typeof(lock.time) == "number"
						and os.time() - lock.time < LOCK_STALE
					then
						blocked = true
						return nil -- un autre serveur sauvegarde encore : on n'écrit rien
					end
					rec.data = migrate(rec.data)
					rec.lock = { jobId = game.JobId, time = os.time() }
					loaded = deepCopy(rec.data)
					return rec
				end)
			end)
			if not ok then
				break
			end
			if not blocked then
				break
			end
			loaded = nil
			task.wait(3)
		end
	end
	if not player.Parent then
		-- parti pendant le chargement : on libère le verrou tout de suite pour son retour
		if loaded then
			profiles[player] = loaded :: Profile
			PlayerData.save(player, true)
			profiles[player] = nil
		end
		return nil
	end
	if not loaded then
		if RunService:IsStudio() then
			warn(
				"[PlayerData] DataStore indisponible dans Studio : profil temporaire (active « Enable Studio Access to API Services » pour tester la sauvegarde)"
			)
			loaded = deepCopy(DEFAULT_PROFILE)
			temporary[player] = true
		else
			player:Kick("Ta sauvegarde n'a pas pu être chargée. Reviens dans un instant !")
			return nil
		end
	end
	profiles[player] = loaded :: Profile
	loadedSignal:Fire(player)
	return loaded
end

function PlayerData.get(player: Player): Profile?
	return profiles[player]
end

function PlayerData.onBeforeSave(fn: (Player, Profile) -> ())
	table.insert(saveHooks, fn)
end

function PlayerData.save(player: Player, release: boolean): boolean
	local profile = profiles[player]
	if not profile or not store or temporary[player] then
		return true
	end
	for _, hook in saveHooks do
		local ok, err = pcall(hook, player, profile)
		if not ok then
			warn("[PlayerData] hook de sauvegarde : " .. tostring(err))
		end
	end
	local snapshot = deepCopy(profile)
	return withRetry(3, function()
		(store :: DataStore):UpdateAsync(keyFor(player), function(old: any)
			if typeof(old) == "table" and typeof(old.lock) == "table" and old.lock.jobId ~= game.JobId then
				return nil -- le profil appartient à un autre serveur : on n'écrase pas
			end
			return {
				data = snapshot,
				lock = if release then nil else { jobId = game.JobId, time = os.time() },
			}
		end)
	end)
end

function PlayerData.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.DATASTORE_NAME)
	end)
	if ok then
		store = result
	else
		warn("[PlayerData] DataStore inaccessible : " .. tostring(result))
	end
end

function PlayerData.start()
	-- autosave décalé par joueur
	task.spawn(function()
		while true do
			task.wait(1)
			local now = os.time()
			for player in profiles do
				if (now + player.UserId) % Config.AUTOSAVE_INTERVAL == 0 then
					task.spawn(PlayerData.save, player, false)
				end
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		if profiles[player] then
			PlayerData.save(player, true)
			profiles[player] = nil
			temporary[player] = nil
		end
	end)

	game:BindToClose(function()
		local pending = 0
		for player in profiles do
			pending += 1
			task.spawn(function()
				PlayerData.save(player, true)
				pending -= 1
			end)
		end
		local deadline = os.clock() + (if RunService:IsStudio() then 3 else 25)
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

PlayerData.Loaded = loadedSignal.Event

return PlayerData
