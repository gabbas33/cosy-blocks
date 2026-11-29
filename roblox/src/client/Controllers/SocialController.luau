--!strict
-- Social : grilles des autres joueurs du serveur en direct, invitations, annonces.
-- Sur grand écran en paysage, le panneau est fixé à droite ; sur téléphone, il s'ouvre avec le bouton 👥.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameLogic = require(Shared:WaitForChild("GameLogic"))
local Net = require(Shared:WaitForChild("Net"))
local Ui = require(script.Parent.Parent:WaitForChild("Lib"):WaitForChild("Ui"))

local localPlayer = Players.LocalPlayer
local make = Ui.make

type Entry = {
	frame: Frame,
	scoreL: TextLabel,
	friendL: TextLabel,
	cells: { Frame },
	grid: string,
}

local Social = {}

local countCbs: { (number) -> () } = {}
local entries: { [number]: Entry } = {}
local gui: ScreenGui
local panel: Frame
local list: ScrollingFrame
local emptyLabel: TextLabel
local toasts: Frame
local isOpen = false
local docked = false

local EMPTY = Color3.fromHex("463A38")

local function count(): number
	local n = 0
	for _ in entries do
		n += 1
	end
	return n
end

local function notifyCount()
	local n = count()
	emptyLabel.Visible = n == 0
	for _, fn in countCbs do
		task.spawn(fn, n)
	end
end

function Social.dockWidth(W: number, H: number): number
	return if W >= H * 1.15 and W >= 900 then 300 else 0
end

function Social.onCount(fn: (number) -> ())
	table.insert(countCbs, fn)
	if emptyLabel then
		fn(count())
	end
end

local function relayout()
	if not panel then
		return
	end
	local size = gui.AbsoluteSize
	local W, H = size.X, size.Y
	local top = GuiService:GetGuiInset().Y
	docked = Social.dockWidth(W, H) > 0
	if docked then
		panel.AnchorPoint = Vector2.new(1, 0)
		panel.Position = UDim2.fromOffset(W - 10, top + 10)
		panel.Size = UDim2.fromOffset(280, H - top - 20)
		panel.Visible = not isOpen -- en mode fixé, le bouton sert à masquer le panneau
	else
		panel.AnchorPoint = Vector2.new(0.5, 0.5)
		panel.Position = UDim2.fromOffset(W / 2, (H + top) / 2)
		panel.Size = UDim2.fromOffset(math.min(W * 0.92, 380), math.min((H - top) * 0.75, 560))
		panel.Visible = isOpen
	end
	toasts.Position = UDim2.fromOffset((W - Social.dockWidth(W, H)) / 2, top + 6)
end

function Social.toggle()
	if not gui then
		return
	end
	isOpen = not isOpen
	relayout()
end

local function invite()
	local ok, can = pcall(function()
		return SocialService:CanSendGameInviteAsync(localPlayer)
	end)
	if ok and can then
		pcall(function()
			SocialService:PromptGameInvite(localPlayer)
		end)
	end
end

local function toast(text: string)
	local t = Ui.text({
		Text = text,
		TextSize = 17,
		TextColor3 = Ui.INK,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 34),
		BackgroundTransparency = 0,
		BackgroundColor3 = Color3.fromHex("F5EAD6"),
		Parent = toasts,
	})
	t.BackgroundTransparency = 0.05
	Ui.corner(0.5).Parent = t
	make("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), Parent = t })
	task.delay(3.2, function()
		Ui.animate(0.4, function(p)
			t.TextTransparency = p
			t.BackgroundTransparency = 0.05 + 0.95 * p
		end, function()
			t:Destroy()
		end)
	end)
end

local function makeEntry(userId: number, name: string): Entry
	local frame = make("Frame", {
		Name = tostring(userId),
		Size = UDim2.new(1, -8, 0, 92),
		BackgroundColor3 = Color3.fromHex("FBF4E8"),
		BorderSizePixel = 0,
		Parent = list,
	})
	Ui.corner(0.14).Parent = frame
	local avatar = make("ImageLabel", {
		Position = UDim2.fromOffset(10, 10),
		Size = UDim2.fromOffset(40, 40),
		BackgroundColor3 = Color3.fromHex("E3CFB0"),
		Parent = frame,
	})
	Ui.corner(0.5).Parent = avatar
	task.spawn(function()
		local ok, img = pcall(function()
			return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size48x48)
		end)
		if ok then
			avatar.Image = img
		end
	end)
	Ui.text({
		Text = name,
		TextSize = 17,
		TextColor3 = Ui.INK,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(58, 10),
		Size = UDim2.new(1, -150, 0, 22),
		Parent = frame,
	})
	local scoreL = Ui.text({
		Text = "0",
		TextSize = 22,
		TextColor3 = Ui.ORANGE,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(58, 32),
		Size = UDim2.new(1, -150, 0, 26),
		Parent = frame,
	})
	local friendL = Ui.text({
		Text = "Ami",
		TextSize = 13,
		TextColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BackgroundColor3 = Color3.fromHex("8A45C8"),
		Position = UDim2.fromOffset(10, 60),
		Size = UDim2.fromOffset(40, 20),
		Visible = false,
		Parent = frame,
	})
	friendL.BackgroundTransparency = 0
	Ui.corner(0.5).Parent = friendL
	task.spawn(function()
		local ok, isFriend = pcall(function()
			return localPlayer:IsFriendsWith(userId)
		end)
		friendL.Visible = ok and isFriend == true
	end)
	-- mini-grille 8×8
	local mini = make("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(74, 74),
		BackgroundColor3 = Ui.PANEL,
		BorderSizePixel = 0,
		Parent = frame,
	})
	Ui.corner(0.08).Parent = mini
	local cells: { Frame } = {}
	for r = 0, 7 do
		for c = 0, 7 do
			local cell = make("Frame", {
				Position = UDim2.fromOffset(3 + c * 8.5, 3 + r * 8.5),
				Size = UDim2.fromOffset(7.5, 7.5),
				BackgroundColor3 = EMPTY,
				BorderSizePixel = 0,
				Parent = mini,
			})
			Ui.corner(0.25).Parent = cell
			cells[r * 8 + c + 1] = cell
		end
	end
	return { frame = frame, scoreL = scoreL, friendL = friendL, cells = cells, grid = "" }
end

local function onBoards(batch: any)
	if typeof(batch) ~= "table" then
		return
	end
	for _, b in batch do
		if typeof(b) ~= "table" or typeof(b.userId) ~= "number" or b.userId == localPlayer.UserId then
			continue
		end
		if b.gone then
			local e = entries[b.userId]
			if e then
				e.frame:Destroy()
				entries[b.userId] = nil
			end
			continue
		end
		local e = entries[b.userId]
		if not e then
			e = makeEntry(b.userId, if typeof(b.name) == "string" then b.name else "?")
			entries[b.userId] = e
		end
		local entry = e :: Entry
		entry.scoreL.Text = (if b.over then "Terminé · " else "") .. tostring(b.score or 0)
		entry.frame.LayoutOrder = -(tonumber(b.score) or 0)
		if typeof(b.grid) == "string" and b.grid ~= entry.grid then
			local grid = GameLogic.parseGrid(b.grid)
			if grid then
				entry.grid = b.grid
				for i = 1, 64 do
					local ci = grid[i]
					entry.cells[i].BackgroundColor3 = if ci == 0 then EMPTY else Ui.COLORS[ci]
				end
			end
		end
	end
	notifyCount()
end

local function onFeed(ev: any)
	if typeof(ev) ~= "table" or ev.userId == localPlayer.UserId or typeof(ev.name) ~= "string" then
		return
	end
	local v = tonumber(ev.value) or 0
	if ev.kind == "perfect" then
		toast(`✨ {ev.name} a fait un Perfect !`)
	elseif ev.kind == "combo" then
		toast(`🔥 {ev.name} enchaîne un combo x{v} !`)
	elseif ev.kind == "record" then
		toast(`👑 {ev.name} bat son record : {v} !`)
	elseif ev.kind == "over" then
		toast(`{ev.name} a terminé avec {v} points`)
	end
end

function Social.start()
	local remotes = Net.wait(ReplicatedStorage)
	gui = make("ScreenGui", {
		Name = "CosyBlocksSocial",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 2,
		Parent = localPlayer:WaitForChild("PlayerGui"),
	})
	panel = make("Frame", {
		Name = "Friends",
		BackgroundColor3 = Color3.fromHex("F0E2C9"),
		BorderSizePixel = 0,
		Visible = false,
		Parent = gui,
	})
	Ui.corner(0.05).Parent = panel
	make("UIStroke", { Color = Color3.fromHex("CDB794"), Thickness = 2, Parent = panel })
	Ui.text({
		Text = "Sur ce serveur",
		TextSize = 22,
		TextColor3 = Ui.INK,
		Position = UDim2.fromOffset(0, 12),
		Size = UDim2.new(1, 0, 0, 30),
		Parent = panel,
	})
	list = make("ScrollingFrame", {
		Position = UDim2.fromOffset(10, 52),
		Size = UDim2.new(1, -16, 1, -120),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = panel,
	})
	make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	emptyLabel = Ui.text({
		Text = "Personne d'autre ici pour l'instant.\nInvite des amis pour jouer ensemble !",
		TextSize = 16,
		TextColor3 = Ui.INK,
		TextTransparency = 0.35,
		TextWrapped = true,
		Position = UDim2.fromOffset(16, 70),
		Size = UDim2.new(1, -32, 0, 60),
		Parent = panel,
	})
	local inviteBtn = make("TextButton", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.new(1, -40, 0, 48),
		BackgroundColor3 = Color3.fromHex("F59A2A"),
		Text = "Inviter des amis",
		TextSize = 20,
		TextColor3 = Color3.new(1, 1, 1),
		Font = Ui.FONT,
		Parent = panel,
	})
	Ui.corner(0.5).Parent = inviteBtn
	inviteBtn.Activated:Connect(invite)
	toasts = make("Frame", {
		Name = "Toasts",
		AnchorPoint = Vector2.new(0.5, 0),
		Size = UDim2.fromOffset(10, 10),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Parent = toasts,
	})

	relayout()
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
	notifyCount()
	remotes.Boards.OnClientEvent:Connect(onBoards)
	remotes.Feed.OnClientEvent:Connect(onFeed)
	Players.PlayerRemoving:Connect(function(p)
		local e = entries[p.UserId]
		if e then
			e.frame:Destroy()
			entries[p.UserId] = nil
			notifyCount()
		end
	end)
end

return Social
