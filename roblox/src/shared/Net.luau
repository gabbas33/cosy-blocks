--!strict
-- Noms des RemoteEvents. Le serveur les crée ; le client les attend.
-- Client -> serveur : Place, Restart, SetLevel, Undo, Resync
-- Serveur -> client : State (état complet), MoveResult (accusé de coup), Boards (grilles des autres), Feed (annonces)

local NAMES = { "Place", "Restart", "SetLevel", "Undo", "Resync", "State", "MoveResult", "Boards", "Feed" }

export type Remotes = { [string]: RemoteEvent }

local Net = {}

function Net.create(parent: Instance): Remotes
	local folder = Instance.new("Folder")
	folder.Name = "Remotes"
	local out: Remotes = {}
	for _, name in NAMES do
		local ev = Instance.new("RemoteEvent")
		ev.Name = name
		ev.Parent = folder
		out[name] = ev
	end
	folder.Parent = parent
	return out
end

function Net.wait(parent: Instance): Remotes
	local folder = parent:WaitForChild("Remotes")
	local out: Remotes = {}
	for _, name in NAMES do
		out[name] = folder:WaitForChild(name) :: RemoteEvent
	end
	return out
end

return Net
