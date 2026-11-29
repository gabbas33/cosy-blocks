--!strict
-- Contrôleur de jeu : interface, glisser-déposer, prédiction locale des coups, animations.
-- Le client applique chaque coup tout de suite (même logique que le serveur) pour une réponse
-- instantanée, puis réconcilie avec l'accusé du serveur, qui reste l'autorité.
-- Coordonnées : repère 924 × 1999 (celui de la maquette), mis à l'échelle par un UIScale.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameLogic = require(Shared:WaitForChild("GameLogic"))
local Pieces = require(Shared:WaitForChild("Pieces"))
local Net = require(Shared:WaitForChild("Net"))
local Assets = require(Shared:WaitForChild("Assets"))
local Ui = require(script.Parent.Parent:WaitForChild("Lib"):WaitForChild("Ui"))
local Social = require(script.Parent:WaitForChild("SocialController"))

type Piece = Pieces.Piece
type Cushion = Ui.Cushion

local C, BLOCK, TC = 102, 100, 46

-- Deux dispositions : portrait (téléphone) et paysage (PC, tablette couchée).
type Layout = {
	name: string,
	w: number,
	h: number,
	top: number, -- début du contenu utile (on peut couper ce qui est au-dessus)
	contentH: number,
	bx: number,
	by: number,
	trays: { Vector2 },
	hits: { { number } },
	crown: Vector2,
	best: Vector2,
	friends: Vector2,
	settings: Vector2,
	heart: Vector2,
	score: Vector3, -- x, y, largeur
	modal: Vector2,
	msg: Vector2,
}
local V2 = Vector2.new
local LAYOUTS: { [string]: Layout } = {
	portrait = {
		name = "portrait",
		w = 924,
		h = 1999,
		top = 95,
		contentH = 1660,
		bx = 54,
		by = 472,
		trays = { V2(194, 1530), V2(462, 1530), V2(730, 1530) },
		hits = { { 0, 1320, 308, 679 }, { 308, 1320, 308, 679 }, { 616, 1320, 308, 679 } },
		crown = V2(38, 122),
		best = V2(142, 121),
		friends = V2(688, 128),
		settings = V2(796, 124),
		heart = V2(462, 318),
		score = Vector3.new(262, 260, 400),
		modal = V2(462, 900),
		msg = V2(462, 1420),
	},
	-- PC : infos à gauche, grande grille au centre, pièces en colonne à droite
	landscape = {
		name = "landscape",
		w = 1640,
		h = 1000,
		top = 24,
		contentH = 976,
		bx = 411,
		by = 103,
		trays = { V2(1445, 235), V2(1445, 500), V2(1445, 765) },
		hits = { { 1250, 0, 390, 368 }, { 1250, 368, 390, 265 }, { 1250, 633, 390, 367 } },
		crown = V2(40, 40),
		best = V2(144, 39),
		friends = V2(70, 470),
		settings = V2(182, 466),
		heart = V2(200, 300),
		score = Vector3.new(20, 242, 360),
		modal = V2(820, 500),
		msg = V2(1445, 930),
	},
}
local LAY: Layout = LAYOUTS.portrait
local BX, BY = LAY.bx, LAY.by
local TRAY_X, TRAY_Y = { 0, 0, 0 }, { 0, 0, 0 }
local function setLayout(name: string)
	LAY = LAYOUTS[name]
	BX, BY = LAY.bx, LAY.by
	for k = 1, 3 do
		TRAY_X[k], TRAY_Y[k] = LAY.trays[k].X, LAY.trays[k].Y
	end
end
setLayout("portrait")
local WORDS = { "Bien !", "Super !", "Excellent !", "Génial !", "Incroyable !" }

local localPlayer = Players.LocalPlayer
local remotes: Net.Remotes = {}

-- état
local S: GameLogic.State? = nil
local best = 0
local bestBeaten = false
local moveSeq, lastSent = 0, 0
local dispScore, shownScore, shownBest = 0, -1, -1
local lastLand = 0
local modalOpen = false
local gameOverShown = false
local undoCount = 0 -- coups annulables (tenu par le serveur, prédit ici)
local prefs = { sensi = 1, lift = 1.35 } -- réglages tactiles (la souris n'en a pas besoin)
local hover = { false, false, false }
local hoverScales: { UIScale } = {}
local levelBtns: { [string]: TextButton } = {}
local levelHint: TextLabel
local sensiLabel: TextLabel
local liftLabel: TextLabel
local undoBtns: { TextButton } = {}
local PENTA = { 1, 1.125, 1.25, 1.5, 1.667, 2, 2.25, 2.5, 3 } -- la note monte avec le combo
local LEVEL_HINT = {
	normal = "Le jeu sans aide : à toi de jouer.",
	easy = "Pièces plus simples et 3 coups de pouce par partie.",
	zen = "Pièces taillées pour ta grille, coups de pouce illimités.",
}

-- interface
local gui: ScreenGui
local stage: Frame
local stageScale: UIScale
local modalLayer: Frame
local modalStage: Frame
local modalScale: UIScale
local settingsCard: Frame
local overCard: Frame
local overScore: TextLabel
local overBest: TextLabel
local overRecord: TextLabel
local scoreLabel: TextLabel
local scoreShadow: TextLabel
local bestLabel: TextLabel
local crown: GuiObject
local heartScale: UIScale
local friendsBadge: TextLabel
local fxLayer: Frame
local textLayer: Frame

local blocks: { Cushion } = {}
local visCi: { number } = table.create(64, 0)
local lockUntil: { number } = table.create(64, 0)
local gen: { number } = table.create(64, 0)
local ghost: { Cushion } = {}
type Tray = { frame: Frame, cushions: { Cushion }, shadows: { Frame }, appearAt: number }
local trays: { Tray } = {}
local dragC: { Cushion } = {}
local dragShadows: { Frame } = {}

local layout = { s = 1, offX = 0, offY = 0 }
local shake = { amp = 0, t0 = 0, dur = 1 }
local heartPop = { t0 = -10, big = false }

type Drag = {
	slot: number,
	input: InputObject?,
	mouse: boolean,
	p: Vector2,
	t0: number,
	from: Vector2,
	fromCell: number,
	center: Vector2,
	cell: number,
	snap: { r: number, c: number }?,
	pvKey: string,
	p0: Vector2,
}
local drag: Drag? = nil
local hiList: { number } = {}
local returning = { false, false, false }

local make = Ui.make
local function idx(r: number, c: number): number
	return r * 8 + c + 1
end
local function clamp01(x: number): number
	return math.clamp(x, 0, 1)
end

--------------------------------------------------------------------------------
-- sons (ids dans Assets : sons intégrés à Roblox par défaut)
--------------------------------------------------------------------------------
local soundCache: { [string]: Sound } = {}
local function play(name: string, speed: number?)
	local id = (Assets.Sounds :: any)[name]
	if typeof(id) ~= "string" or id == "" then
		return
	end
	local s = soundCache[name]
	if not s then
		s = make("Sound", { SoundId = id, Parent = SoundService })
		soundCache[name] = s
	end
	s.PlaybackSpeed = speed or 1
	SoundService:PlayLocalSound(s)
end

--------------------------------------------------------------------------------
-- mise en page
--------------------------------------------------------------------------------
local function viewport(): Vector2
	local cam = workspace.CurrentCamera
	return if cam then cam.ViewportSize else gui.AbsoluteSize
end

local function wantedLayout(): string
	local v = viewport()
	return if v.X >= v.Y * 1.2 then "landscape" else "portrait"
end

local function relayout()
	local size = viewport()
	local W, H = size.X, size.Y
	if W < 10 or H < 10 then
		return
	end
	local top = GuiService:GetGuiInset().Y
	local avail = W - Social.dockWidth(W, H)
	local s = math.min(avail / LAY.w, (H - top) / LAY.contentH)
	local offX = (avail - LAY.w * s) / 2
	local offY = math.max(top - LAY.top * s, (H - LAY.h * s) / 2)
	layout.s, layout.offX, layout.offY = s, offX, offY
	stage.Position = UDim2.fromOffset(offX, offY)
	stageScale.Scale = s
	modalStage.Position = UDim2.fromOffset(offX, offY)
	modalScale.Scale = s
	Ui.setScale(s)
end

-- position d'entrée (écran) -> repère de la maquette
local function toRef(pos: Vector3): Vector2
	local inset = GuiService:GetGuiInset()
	return Vector2.new((pos.X + inset.X - layout.offX) / layout.s, (pos.Y + inset.Y - layout.offY) / layout.s)
end

--------------------------------------------------------------------------------
-- construction de l'interface
--------------------------------------------------------------------------------
local function card(parent: Instance, height: number, title: string): Frame
	local f = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(LAY.modal.X, LAY.modal.Y),
		Size = UDim2.fromOffset(720, height),
		BackgroundColor3 = Color3.new(1, 1, 1), -- le UIGradient multiplie cette couleur
		BorderSizePixel = 0,
		Visible = false,
		Parent = parent,
	})
	Ui.corner(0.08).Parent = f
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.fromHex("F5EAD6"), Color3.fromHex("E3CFB0")),
		Parent = f,
	})
	Ui.text({
		Text = title,
		TextSize = 62,
		TextColor3 = Ui.INK,
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 0, 80),
		Parent = f,
	})
	return f
end

local function pill(parent: Instance, text: string, x: number, y: number, w: number, primary: boolean): TextButton
	local b = make("TextButton", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, 104),
		BackgroundColor3 = Color3.fromHex("CDB794"),
		BackgroundTransparency = if primary then 1 else 0,
		AutoButtonColor = not primary,
		Font = Ui.FONT,
		Text = if primary then "" else text,
		TextSize = 46,
		TextColor3 = Ui.INK,
		BorderSizePixel = 0,
		Parent = parent,
	})
	Ui.corner(0.5).Parent = b
	if primary then
		-- Un UIGradient teinte aussi le texte de son objet : le dégradé orange va sur un fond
		-- séparé (blanc, car le dégradé multiplie la couleur), et le texte blanc sur un label au-dessus.
		local fill = make("Frame", {
			Name = "Fill",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderSizePixel = 0,
			Parent = b,
		})
		Ui.corner(0.5).Parent = fill
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(Color3.fromHex("FFB43C"), Color3.fromHex("F07D1F")),
			Parent = fill,
		})
		make("TextLabel", {
			Name = "Label",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Font = Ui.FONT,
			Text = text,
			TextSize = 46,
			TextColor3 = Color3.new(1, 1, 1),
			Parent = b,
		})
	end
	return b
end

local refreshSettings: () -> ()
local setLevel: (string) -> ()
local doUndo: () -> ()

local function closeModals()
	modalLayer.Visible = false
	settingsCard.Visible = false
	overCard.Visible = false
	modalOpen = false
end

refreshSettings = function()
	local st = S
	local level = if st then st.mode else "easy"
	for key, b in levelBtns do
		local on = key == level
		b.BackgroundColor3 = if on then Color3.fromHex("F59A2A") else Color3.fromHex("CDB794")
		b.TextColor3 = if on then Color3.new(1, 1, 1) else Ui.INK
	end
	if levelHint then
		levelHint.Text = LEVEL_HINT[level] or ""
	end
	local function fr(x: number): string
		return (string.gsub(string.format("%.1f", x), "%.", ","))
	end
	if sensiLabel then
		sensiLabel.Text = "×" .. fr(prefs.sensi)
		liftLabel.Text = fr(prefs.lift)
	end
	for _, b in undoBtns do
		b.Active = undoCount > 0
		b.AutoButtonColor = undoCount > 0
		b.BackgroundTransparency = if undoCount > 0 then 0 else 0.55
		b.TextTransparency = if undoCount > 0 then 0 else 0.5
	end
	if undoBtns[2] then
		undoBtns[2].Visible = undoCount > 0
	end
end

-- niveau de difficulté : appliqué tout de suite (miroir exact du serveur)
setLevel = function(level: string)
	local st = S
	if not st then
		return
	end
	if level == "easy" and st.mode ~= "easy" then
		st.rescues = GameLogic.RESCUES
	end
	st.mode = level :: any
	remotes.SetLevel:FireServer(level)
	play("Pick")
	refreshSettings()
end

-- annuler le dernier coup : le serveur rétablit l'état d'avant et le renvoie
doUndo = function()
	if undoCount <= 0 then
		return
	end
	undoCount -= 1
	closeModals()
	gameOverShown = false
	remotes.Undo:FireServer()
	play("Pick", 0.8)
	refreshSettings()
end

local function build()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	gui = make("ScreenGui", {
		Name = "CosyBlocks",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 1,
		Parent = playerGui,
	})
	-- fond sable (masque le monde 3D)
	local backdrop = make("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1), -- le UIGradient (sable) multiplie cette couleur
		BorderSizePixel = 0,
		Parent = gui,
	})
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromHex("C3AA8F")),
			ColorSequenceKeypoint.new(0.45, Color3.fromHex("CBB49A")),
			ColorSequenceKeypoint.new(1, Color3.fromHex("C1A88C")),
		}),
		Parent = backdrop,
	})
	if Assets.Leather ~= "" then
		make("ImageLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = Assets.Leather,
			ScaleType = Enum.ScaleType.Tile,
			TileSize = UDim2.fromOffset(256, 256),
			Parent = backdrop,
		})
	end

	stage = make("Frame", {
		Name = "Stage",
		Size = UDim2.fromOffset(LAY.w, LAY.h),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	stageScale = make("UIScale", { Parent = stage })

	-- couronne + record
	if Assets.Crown ~= "" then
		crown = make("ImageLabel", {
			Position = UDim2.fromOffset(LAY.crown.X, LAY.crown.Y + 5),
			Size = UDim2.fromOffset(96, 72),
			BackgroundTransparency = 1,
			Image = Assets.Crown,
			Parent = stage,
		})
	else
		crown = Ui.text({
			Text = "👑",
			TextSize = 72,
			Position = UDim2.fromOffset(LAY.crown.X, LAY.crown.Y),
			Size = UDim2.fromOffset(96, 80),
			Parent = stage,
		})
	end
	make("UIScale", { Name = "Pop", Parent = crown })
	bestLabel = Ui.text({
		Text = "0",
		TextSize = 58,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(LAY.best.X, LAY.best.Y),
		Size = UDim2.fromOffset(340, 80),
		Parent = stage,
	})
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.fromHex("FFC23A"), Color3.fromHex("F6902A")),
		Parent = bestLabel,
	})

	-- bouton amis (à la place de la galerie) + réglages
	local friendsBtn = make("TextButton", {
		Name = "Friends",
		Position = UDim2.fromOffset(LAY.friends.X, LAY.friends.Y),
		Size = UDim2.fromOffset(80, 80),
		BackgroundColor3 = Color3.fromHex("EADCCD"),
		Text = "👥",
		TextSize = 46,
		Font = Ui.FONT,
		AutoButtonColor = true,
		Parent = stage,
	})
	Ui.corner(0.22).Parent = friendsBtn
	Ui.stroke(
		{ Color = Color3.fromHex("BFA994"), ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = friendsBtn },
		3
	)
	friendsBadge = Ui.text({
		Text = "",
		TextSize = 22,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -2, 0, 2),
		Size = UDim2.fromOffset(30, 30),
		BackgroundTransparency = 0,
		BackgroundColor3 = Color3.fromHex("E5231A"),
		Visible = false,
		Parent = friendsBtn,
	})
	friendsBadge.BackgroundTransparency = 0
	Ui.corner(0.5).Parent = friendsBadge
	local settingsBtn = make("TextButton", {
		Name = "Settings",
		Position = UDim2.fromOffset(LAY.settings.X, LAY.settings.Y),
		Size = UDim2.fromOffset(88, 88),
		BackgroundTransparency = 1,
		Text = "⚙️",
		TextSize = 64,
		Font = Ui.FONT,
		Parent = stage,
	})

	-- cœur + score
	local heart = make("Frame", {
		Name = "Heart",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(LAY.heart.X, LAY.heart.Y),
		Size = UDim2.fromOffset(220, 190),
		BackgroundTransparency = 1,
		Parent = stage,
	})
	heartScale = make("UIScale", { Parent = heart })
	if Assets.Heart ~= "" then
		make(
			"ImageLabel",
			{ Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Image = Assets.Heart, Parent = heart }
		)
	else
		Ui.text({
			Text = "♥",
			TextSize = 260,
			TextColor3 = Color3.fromHex("FFB347"),
			TextTransparency = 0.65,
			Size = UDim2.fromScale(1.15, 1.15),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = heart,
		})
		Ui.text({
			Text = "♥",
			TextSize = 230,
			TextColor3 = Color3.fromHex("FF9A26"),
			TextTransparency = 0.08,
			Size = UDim2.fromScale(1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = heart,
		})
	end
	scoreShadow = Ui.text({
		Text = "0",
		TextSize = 108,
		TextColor3 = Color3.fromRGB(140, 135, 160),
		TextTransparency = 0.5,
		Position = UDim2.fromOffset(LAY.score.X, LAY.score.Y + 5),
		Size = UDim2.fromOffset(LAY.score.Z, 150),
		Parent = stage,
	})
	scoreLabel = Ui.text({
		Text = "0",
		TextSize = 108,
		Position = UDim2.fromOffset(LAY.score.X, LAY.score.Y),
		Size = UDim2.fromOffset(LAY.score.Z, 150),
		Parent = stage,
	})

	-- plateau
	local rim = make("Frame", {
		Position = UDim2.fromOffset(BX - 11, BY - 11),
		Size = UDim2.fromOffset(838, 840),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		Parent = stage,
	})
	make("UICorner", { CornerRadius = UDim.new(0, 22), Parent = rim })
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromHex("A98F78")),
			ColorSequenceKeypoint.new(0.5, Color3.fromHex("CDB9A6")),
			ColorSequenceKeypoint.new(1, Color3.fromHex("EAD9CC")),
		}),
		Parent = rim,
	})
	local panel = make("Frame", {
		Position = UDim2.fromOffset(BX - 4, BY - 4),
		Size = UDim2.fromOffset(824, 823),
		BackgroundColor3 = Ui.PANEL,
		BorderSizePixel = 0,
		Parent = stage,
	})
	make("UICorner", { CornerRadius = UDim.new(0, 17), Parent = panel })
	for r = 0, 7 do
		for c = 0, 7 do
			local cell = make("Frame", {
				Position = UDim2.fromOffset(BX + c * C + 1.5, BY + r * C + 1.5),
				Size = UDim2.fromOffset(99, 99),
				BackgroundColor3 = Color3.new(1, 1, 1), -- le UIGradient multiplie cette couleur
				BorderSizePixel = 0,
				Parent = stage,
			})
			make("UICorner", { CornerRadius = UDim.new(0, 9), Parent = cell })
			make("UIGradient", {
				Rotation = 90,
				Color = ColorSequence.new(Color3.fromHex("403536"), Color3.fromHex("4B3C37")),
				Parent = cell,
			})
		end
	end
	local blockLayer =
		make("Frame", { Name = "Blocks", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = stage })
	for r = 0, 7 do
		for c = 0, 7 do
			local b = Ui.cushion(blockLayer, BLOCK, `B{r}{c}`)
			b.root.Position = UDim2.fromOffset(BX + c * C + 51, BY + r * C + 101)
			blocks[idx(r, c)] = b
		end
	end
	fxLayer = make("Frame", { Name = "Fx", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = stage })
	local ghostLayer =
		make("Frame", { Name = "Ghost", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = stage })
	for i = 1, 9 do
		ghost[i] = Ui.cushion(ghostLayer, BLOCK, "G" .. i)
	end

	-- emplacements des pièces + zones de saisie
	for k = 1, 3 do
		local frame = make("Frame", {
			Name = "Slot" .. k,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(TRAY_X[k], TRAY_Y[k]),
			Size = UDim2.fromOffset(240, 240),
			BackgroundTransparency = 1,
			Parent = stage,
		})
		hoverScales[k] = make("UIScale", { Name = "Hover", Parent = frame })
		local t: Tray = { frame = frame, cushions = {}, shadows = {}, appearAt = 0 }
		for i = 1, 9 do
			local sh = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 1),
				Size = UDim2.fromOffset(TC - 2, TC - 2),
				BackgroundColor3 = Color3.fromRGB(60, 40, 25),
				BackgroundTransparency = 0.7,
				BorderSizePixel = 0,
				Visible = false,
				Parent = frame,
			})
			Ui.corner(0.16).Parent = sh
			t.shadows[i] = sh
		end
		for i = 1, 9 do
			t.cushions[i] = Ui.cushion(frame, TC - 2, "T" .. i)
		end
		trays[k] = t
	end
	local hits: { TextButton } = {}
	for k = 1, 3 do
		hits[k] = make("TextButton", {
			Name = "Hit" .. k,
			Position = UDim2.fromOffset(LAY.hits[k][1], LAY.hits[k][2]),
			Size = UDim2.fromOffset(LAY.hits[k][3], LAY.hits[k][4]),
			BackgroundTransparency = 1,
			Text = "",
			AutoButtonColor = false,
			Parent = stage,
		})
	end

	-- pièce tenue
	local dragLayer =
		make("Frame", { Name = "Drag", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = stage })
	for i = 1, 9 do
		local sh = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 1),
			BackgroundColor3 = Color3.fromRGB(60, 40, 25),
			BackgroundTransparency = 0.75,
			BorderSizePixel = 0,
			Visible = false,
			Parent = dragLayer,
		})
		Ui.corner(0.16).Parent = sh
		dragShadows[i] = sh
	end
	for i = 1, 9 do
		dragC[i] = Ui.cushion(dragLayer, BLOCK, "D" .. i)
	end
	textLayer =
		make("Frame", { Name = "Texts", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = stage })

	-- fenêtres
	modalLayer = make("Frame", {
		Name = "Modal",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(40, 26, 18),
		BackgroundTransparency = 0.5,
		Visible = false,
		Active = true,
		Parent = gui,
	})
	modalStage =
		make("Frame", { Size = UDim2.fromOffset(LAY.w, LAY.h), BackgroundTransparency = 1, Parent = modalLayer })
	modalScale = make("UIScale", { Parent = modalStage })

	settingsCard = card(modalStage, 900, "Réglages")
	Ui.text({
		Text = "Difficulté",
		TextSize = 44,
		TextColor3 = Ui.INK,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(60, 135),
		Size = UDim2.fromOffset(600, 56),
		Parent = settingsCard,
	})
	for i, lv in { { "normal", "Normal" }, { "easy", "Facile" }, { "zen", "Très facile" } } do
		local b = make("TextButton", {
			Position = UDim2.fromOffset(60 + (i - 1) * 204, 200),
			Size = UDim2.fromOffset(196, 84),
			BackgroundColor3 = Color3.fromHex("CDB794"),
			Text = lv[2],
			TextSize = 34,
			Font = Ui.FONT,
			TextColor3 = Ui.INK,
			Parent = settingsCard,
		})
		Ui.corner(0.4).Parent = b
		levelBtns[lv[1]] = b
		b.Activated:Connect(function()
			setLevel(lv[1])
		end)
	end
	levelHint = Ui.text({
		Text = "",
		TextSize = 28,
		TextColor3 = Ui.INK,
		TextTransparency = 0.35,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(60, 292),
		Size = UDim2.fromOffset(600, 70),
		Parent = settingsCard,
	})
	local function stepper(y: number, title: string, key: string, lo: number, hi: number): TextLabel
		Ui.text({
			Text = title,
			TextSize = 34,
			TextColor3 = Ui.INK,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.fromOffset(60, y),
			Size = UDim2.fromOffset(380, 60),
			Parent = settingsCard,
		})
		local value = Ui.text({
			Text = "",
			TextSize = 34,
			TextColor3 = Color3.fromHex("D9731A"),
			Position = UDim2.fromOffset(430, y),
			Size = UDim2.fromOffset(100, 60),
			Parent = settingsCard,
		})
		for j, sign in { -1, 1 } do
			local b = make("TextButton", {
				Position = UDim2.fromOffset(540 + (j - 1) * 66, y),
				Size = UDim2.fromOffset(60, 60),
				BackgroundColor3 = Color3.fromHex("F59A2A"),
				Text = if sign < 0 then "−" else "+",
				TextSize = 40,
				Font = Ui.FONT,
				TextColor3 = Color3.new(1, 1, 1),
				Parent = settingsCard,
			})
			Ui.corner(0.5).Parent = b
			b.Activated:Connect(function()
				local v = math.clamp(math.floor(((prefs :: any)[key] + sign * 0.1) * 10 + 0.5) / 10, lo, hi);
				(prefs :: any)[key] = v
				refreshSettings()
			end)
		end
		return value
	end
	sensiLabel = stepper(390, "Sensibilité (tactile)", "sensi", 1, 2.5)
	liftLabel = stepper(475, "Hauteur de la pièce", "lift", 0.5, 2.5)
	undoBtns[1] = pill(settingsCard, "↶ Annuler le dernier coup", 360, 640, 600, false)
	local restartBtn = pill(settingsCard, "Recommencer", 230, 790, 340, false)
	local closeBtn = pill(settingsCard, "Fermer", 540, 790, 240, true)

	overCard = card(modalStage, 760, "Partie terminée")
	overRecord = Ui.text({
		Text = "Nouveau record !",
		TextSize = 36,
		TextColor3 = Ui.INK,
		TextTransparency = 0.3,
		Position = UDim2.fromOffset(0, 130),
		Size = UDim2.new(1, 0, 0, 50),
		Visible = false,
		Parent = overCard,
	})
	overScore = Ui.text({
		Text = "0",
		TextSize = 150,
		Position = UDim2.fromOffset(0, 180),
		Size = UDim2.new(1, 0, 0, 170),
		Parent = overCard,
	}, Color3.fromHex("E0731C"), 10)
	overBest = Ui.text({
		Text = "",
		TextSize = 40,
		TextColor3 = Ui.INK,
		Position = UDim2.fromOffset(0, 370),
		Size = UDim2.new(1, 0, 0, 60),
		Parent = overCard,
	})
	local replayBtn = pill(overCard, "Rejouer", 360, 530, 380, true)
	undoBtns[2] = pill(overCard, "↶ Annuler le dernier coup", 360, 660, 560, false)

	-- connexions des boutons
	friendsBtn.Activated:Connect(function()
		Social.toggle()
	end)
	settingsBtn.Activated:Connect(function()
		if gameOverShown then
			return
		end
		refreshSettings()
		modalOpen = true
		modalLayer.Visible = true
		settingsCard.Visible = true
	end)
	for _, b in undoBtns do
		b.Activated:Connect(doUndo)
	end
	closeBtn.Activated:Connect(closeModals)
	restartBtn.Activated:Connect(function()
		closeModals()
		remotes.Restart:FireServer()
	end)
	replayBtn.Activated:Connect(function()
		closeModals()
		gameOverShown = false
		remotes.Restart:FireServer()
	end)
	Social.onCount(function(n: number)
		friendsBadge.Visible = n > 0
		friendsBadge.Text = tostring(n)
	end)

	return hits
end

--------------------------------------------------------------------------------
-- plateau
--------------------------------------------------------------------------------
local function resetBlock(b: Cushion)
	b.root.Size = UDim2.fromOffset(BLOCK, BLOCK)
	b.flash.BackgroundTransparency = 1
	Ui.setAlpha(b, 1)
end

local function showBlock(i: number, ci: number)
	local b = blocks[i]
	gen[i] += 1
	resetBlock(b)
	Ui.paint(b, ci)
	b.root.Visible = true
	visCi[i] = ci
end

local function hideBlock(i: number)
	gen[i] += 1
	blocks[i].root.Visible = false
	visCi[i] = 0
end

local function syncBoard(force: boolean?)
	local st = S
	if not st then
		return
	end
	local t = os.clock()
	for i = 1, 64 do
		if force or t >= lockUntil[i] then
			local want = st.grid[i]
			if force or want ~= visCi[i] then
				if want == 0 then
					hideBlock(i)
				else
					showBlock(i, want)
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- emplacements
--------------------------------------------------------------------------------
local function layoutCells(
	cushions: { Cushion },
	shadows: { Frame }?,
	piece: Piece,
	cx: number,
	cy: number,
	cell: number,
	rel: boolean
)
	for i = 1, 9 do
		local b = piece.cells[i]
		local cu = cushions[i]
		if b then
			local x = (b.c + 0.5 - piece.w / 2) * cell
			local y = (b.r + 1 - piece.h / 2) * cell
			local sz = UDim2.fromOffset(cell * 0.98, cell * 0.98)
			cu.root.Size = sz
			cu.root.Position = if rel then UDim2.new(0.5, x, 0.5, y) else UDim2.fromOffset(cx + x, cy + y)
			cu.root.Visible = true
			if shadows then
				local sh = shadows[i]
				local o = cell * 0.1
				sh.Size = sz
				sh.Position = if rel
					then UDim2.new(0.5, x + o, 0.5, y + o)
					else UDim2.fromOffset(cx + x + o, cy + y + o)
				sh.Visible = true
			end
		else
			cu.root.Visible = false
			if shadows then
				shadows[i].Visible = false
			end
		end
	end
end

local function renderTray(k: number)
	local st = S
	local t = trays[k]
	local piece = st and st.pieces[k]
	local dragged = drag ~= nil and (drag :: Drag).slot == k
	if not st or not piece or dragged or returning[k] then
		for i = 1, 9 do
			t.cushions[i].root.Visible = false
			t.shadows[i].Visible = false
		end
		return
	end
	local ok = Pieces.canPlaceAnywhere(st.grid, piece)
	layoutCells(t.cushions, t.shadows, piece, 0, 0, TC, true)
	for i, b in piece.cells do
		Ui.paint(t.cushions[i], b.ci, not ok)
		Ui.setAlpha(t.cushions[i], if ok then 1 else 0.65)
	end
end

local function renderTrays()
	for k = 1, 3 do
		renderTray(k)
	end
end

local function spawnSlot(k: number, delay: number)
	local t = trays[k]
	t.appearAt = os.clock() + delay
	t.frame.Position = UDim2.fromOffset(TRAY_X[k], TRAY_Y[k] + 420)
	Ui.animate(0.55, function(p)
		t.frame.Position = UDim2.fromOffset(TRAY_X[k], TRAY_Y[k] + (1 - Ui.easeOutBack(p, 2.2)) * 420)
	end, nil, delay)
	renderTray(k)
end

--------------------------------------------------------------------------------
-- effets : particules, textes, flash de ligne
--------------------------------------------------------------------------------
type Particle = {
	f: Frame,
	x: number,
	y: number,
	vx: number,
	vy: number,
	life: number,
	max: number,
	vr: number,
	g: number,
}
local particles: { Particle } = {}
local pool: { Frame } = {}
local function getParticleFrame(): Frame
	local f = table.remove(pool)
	if f then
		return f
	end
	local nf = make("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, Parent = fxLayer })
	Ui.corner(0.3).Parent = nf
	return nf
end
local function burst(x: number, y: number, color: Color3, n: number, size: number)
	for _ = 1, n do
		if #particles > 160 then
			return
		end
		local a = math.random() * math.pi * 2
		local sp = 160 + math.random() * 360
		local f = getParticleFrame()
		local s = size * (0.55 + math.random() * 0.55)
		f.Size = UDim2.fromOffset(s, s)
		f.BackgroundColor3 = color
		f.BackgroundTransparency = 0
		f.Visible = true
		table.insert(particles, {
			f = f,
			x = x + (math.random() - 0.5) * 28,
			y = y + (math.random() - 0.5) * 28,
			vx = math.cos(a) * sp,
			vy = math.sin(a) * sp - 220,
			life = 0,
			max = 0.55 + math.random() * 0.4,
			vr = (math.random() - 0.5) * 900,
			g = 1500,
		})
	end
end
local function sparkles(x: number, y: number, n: number, spread: number, color: Color3?)
	for _ = 1, n do
		if #particles > 160 then
			return
		end
		local f = getParticleFrame()
		local s = 8 + math.random() * 10
		f.Size = UDim2.fromOffset(s, s)
		f.BackgroundColor3 = color or Color3.fromHex("FFF1B8")
		f.BackgroundTransparency = 0
		f.Visible = true
		table.insert(particles, {
			f = f,
			x = x + (math.random() - 0.5) * 2 * spread,
			y = y + (math.random() - 0.5) * spread * 0.8,
			vx = (math.random() - 0.5) * 120,
			vy = -80 - math.random() * 180,
			life = 0,
			max = 0.8 + math.random() * 0.6,
			vr = (math.random() - 0.5) * 300,
			g = 120,
		})
	end
end
local function updateParticles(dt: number)
	local i = 1
	while i <= #particles do
		local p = particles[i]
		p.life += dt
		if p.life >= p.max then
			p.f.Visible = false
			table.insert(pool, p.f)
			particles[i] = particles[#particles]
			table.remove(particles)
			continue
		end
		local d = math.exp(-1.6 * dt)
		p.vx *= d
		p.vy = p.vy * d + p.g * dt
		p.x += p.vx * dt
		p.y += p.vy * dt
		local t = p.life / p.max
		p.f.Position = UDim2.fromOffset(p.x, p.y)
		p.f.Rotation += p.vr * dt
		p.f.BackgroundTransparency = if t < 0.65 then 0 else (t - 0.65) / 0.35
		i += 1
	end
end

local function floatText(
	text: string,
	x: number,
	y: number,
	size: number,
	strokeColor: Color3,
	keyframes: (number) -> (number, number, number),
	dur: number
)
	local label = Ui.text({
		Text = text,
		TextSize = size,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(900, size * 1.3),
		Parent = textLayer,
	}, strokeColor, size * 0.1)
	local fit = (label:GetAttribute("Fit") :: number?) or 1
	local sc = (label:FindFirstChild("Fit") :: UIScale?) or make("UIScale", { Parent = label })
	sc.Scale = 0.3 * fit
	local stroke = label:FindFirstChildOfClass("UIStroke")
	Ui.animate(dur, function(p)
		local dy, scale, alpha = keyframes(p)
		label.Position = UDim2.fromOffset(x, y + dy)
		sc.Scale = math.max(0.01, scale) * fit
		label.TextTransparency = 1 - alpha
		if stroke then
			stroke.Transparency = 1 - alpha
		end
	end, function()
		label:Destroy()
	end)
end

local function wordKeys(p: number): (number, number, number)
	if p < 0.22 then
		local e = p / 0.22
		return 20 * (1 - e), 0.3 + 0.92 * Ui.easeOutCubic(e), e
	elseif p < 0.36 then
		return 0, 1.22 - 0.22 * (p - 0.22) / 0.14, 1
	elseif p < 0.7 then
		return -10 * (p - 0.36) / 0.34, 1 + 0.04 * (p - 0.36) / 0.34, 1
	end
	local e = (p - 0.7) / 0.3
	return -10 - 140 * e, 1.04 + 0.06 * e, 1 - e
end
local function ptsKeys(p: number): (number, number, number)
	if p < 0.2 then
		local e = p / 0.2
		return 10 - 20 * e, 0.5 + 0.65 * e, e
	elseif p < 0.55 then
		return -10 - 40 * (p - 0.2) / 0.35, 1.15 - 0.15 * (p - 0.2) / 0.35, 1
	end
	local e = (p - 0.55) / 0.45
	return -50 - 70 * e, 1 - 0.05 * e, 1 - e
end

local function lineFlash(kind: string, i: number, delay: number)
	local f = make("Frame", {
		BackgroundColor3 = Color3.fromRGB(255, 248, 225),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = if kind == "row"
			then UDim2.fromOffset(BX, BY + i * C - 20)
			else UDim2.fromOffset(BX + i * C - 20, BY),
		Size = if kind == "row" then UDim2.fromOffset(816, C + 40) else UDim2.fromOffset(C + 40, 816),
		Parent = fxLayer,
	})
	Ui.corner(0.3).Parent = f
	make("UIGradient", {
		Rotation = if kind == "row" then 90 else 0,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = f,
	})
	Ui.animate(0.52, function(p)
		f.BackgroundTransparency = 1 - (1 - p) * 0.5 * math.sin(math.min(1, p * 5) * math.pi / 2)
	end, function()
		f:Destroy()
	end, delay)
end

local function doShake(amp: number, dur: number)
	shake.amp, shake.t0, shake.dur = amp, os.clock(), dur
end

--------------------------------------------------------------------------------
-- glisser-déposer
--------------------------------------------------------------------------------
local function dragTarget(d: Drag, piece: Piece): Vector2
	-- souris : pièce centrée sous le curseur ; tactile : au-dessus du doigt, déplacement amplifié
	local lift = if d.mouse then 0 else piece.h * C / 2 + prefs.lift * C
	local sens = if d.mouse then 1 else prefs.sensi
	local v = Vector2.new(d.p0.X, d.p0.Y - lift) + (d.p - d.p0) * sens
	return Vector2.new(math.clamp(v.X, -80, LAY.w + 80), math.clamp(v.Y, 60, LAY.h - 40))
end

local function computeSnap(d: Drag): { r: number, c: number }?
	local st = S :: GameLogic.State
	local piece = st.pieces[d.slot]
	if not piece then
		return nil
	end
	local tg = dragTarget(d, piece)
	local rf = (tg.Y - piece.h * C / 2 - BY) / C
	local cf = (tg.X - piece.w * C / 2 - BX) / C
	local bestSnap, bd = nil, math.huge
	for r = math.floor(rf) - 2, math.ceil(rf) + 2 do
		for c = math.floor(cf) - 2, math.ceil(cf) + 2 do
			if Pieces.canPlace(st.grid, piece, r, c) then
				local dist = math.sqrt((r - rf) ^ 2 + (c - cf) ^ 2)
				if d.snap and d.snap.r == r and d.snap.c == c then
					dist -= 0.18
				end
				if dist < bd then
					bd, bestSnap = dist, { r = r, c = c }
				end
			end
		end
	end
	local radius = if st.mode == "easy" then 1.9 else 1.35
	return if bestSnap and bd < radius then bestSnap else nil
end

local function hideGhost()
	for i = 1, 9 do
		ghost[i].root.Visible = false
	end
end

local function clearHi()
	for _, i in hiList do
		blocks[i].flash.BackgroundTransparency = 1
	end
	table.clear(hiList)
end

local function hideDrag()
	for i = 1, 9 do
		dragC[i].root.Visible = false
		dragShadows[i].Visible = false
	end
end

local function beginDrag(k: number, input: InputObject)
	local st = S
	if modalOpen or not st or st.over or drag then
		return
	end
	local piece = st.pieces[k]
	if not piece or returning[k] or os.clock() < trays[k].appearAt + 0.08 then
		return
	end
	local p = toRef(input.Position)
	local framePos = trays[k].frame.Position
	drag = {
		slot = k,
		input = if input.UserInputType == Enum.UserInputType.Touch then input else nil,
		mouse = input.UserInputType == Enum.UserInputType.MouseButton1,
		p = p,
		t0 = os.clock(),
		from = Vector2.new(framePos.X.Offset, framePos.Y.Offset),
		fromCell = TC,
		center = Vector2.new(framePos.X.Offset, framePos.Y.Offset),
		cell = TC,
		snap = nil,
		pvKey = "",
		p0 = p,
	}
	for i, b in piece.cells do
		Ui.paint(dragC[i], b.ci)
		Ui.setAlpha(dragC[i], 1)
	end
	hideGhost() -- le fantôme sera repeint aux couleurs de cette pièce
	renderTray(k)
	play("Pick")
end

local function returnToTray(k: number, piece: Piece, from: Vector2, fromCell: number)
	local target = Vector2.new(TRAY_X[k], TRAY_Y[k])
	returning[k] = true
	renderTray(k)
	Ui.animate(0.4, function(p)
		if drag then
			return -- une autre pièce est saisie : elle a besoin des coussins de glisser
		end
		local e = Ui.easeOutBack(p, 2.4)
		local c = from:Lerp(target, e)
		local cell = fromCell + (TC - fromCell) * Ui.easeOutCubic(math.min(1, p * 1.4))
		layoutCells(dragC, dragShadows, piece, c.X, c.Y, cell, false)
	end, function()
		returning[k] = false
		if not drag then
			hideDrag()
		end
		renderTray(k)
	end)
end

local function startGameOver()
	local st = S
	if not st or gameOverShown then
		return
	end
	gameOverShown = true
	play("GameOver")
	task.delay(0.7, function()
		for r = 0, 7 do
			for c = 0, 7 do
				local i = idx(r, c)
				task.delay((r + c) * 0.055, function()
					if visCi[i] ~= 0 then
						Ui.paint(blocks[i], visCi[i], true)
					end
				end)
			end
		end
		task.delay(1.5, function()
			if not gameOverShown then
				return
			end
			overScore.Text = tostring(st.score)
			overBest.Text = "Meilleur score  " .. tostring(best)
			overRecord.Visible = bestBeaten and st.score >= best and st.score > 0
			modalOpen = true
			modalLayer.Visible = true
			overCard.Visible = true
		end)
	end)
end

local function applyTheme(celebrate: boolean)
	local st = S
	if not st or st.theme == Ui.theme then
		return
	end
	Ui.theme = st.theme
	syncBoard(true)
	renderTrays()
	if celebrate then
		floatText(
			"Nouveau style : " .. Ui.THEMES[st.theme + 1].name,
			LAY.msg.X,
			LAY.msg.Y,
			60,
			Color3.fromHex("8A45C8"),
			wordKeys,
			1.7
		)
		sparkles(TRAY_X[2], TRAY_Y[2], 30, 340)
		play("Combo", 1.5)
	end
end

local function onLanded(res: GameLogic.MoveResult)
	local st = S :: GameLogic.State
	local t = os.clock()
	lastLand = t
	play("Place")
	local clearedSet: { [number]: boolean } = {}
	for _, k in res.cleared do
		clearedSet[idx(k.r, k.c)] = true
	end
	-- pop en cascade des blocs posés
	for n, cell in res.placed do
		local i = idx(cell.r, cell.c)
		showBlock(i, cell.ci)
		lockUntil[i] = t + 0.45
		if not clearedSet[i] then
			local token = gen[i]
			local b = blocks[i]
			Ui.animate(0.34, function(p)
				if gen[i] ~= token then
					return
				end
				local d = (1 - p) ^ 2 * math.cos(p * math.pi * 2.2)
				b.root.Size = UDim2.fromOffset(BLOCK * (1 + 0.1 * d), BLOCK * (1 - 0.16 * d))
			end, nil, (n - 1) * 0.015)
		end
	end

	local pr, pc = 0, 0
	for _, cell in res.placed do
		pr += cell.r
		pc += cell.c
	end
	pr /= #res.placed
	pc /= #res.placed

	local lastClear = 0
	if res.nLines > 0 then
		local cx, cy = 0, 0
		for _, k in res.cleared do
			local i = idx(k.r, k.c)
			local delay = 0.13 + (math.abs(k.r - pr) + math.abs(k.c - pc)) * 0.03
			lastClear = math.max(lastClear, delay + 0.3)
			lockUntil[i] = t + delay + 0.32
			if visCi[i] == 0 then
				showBlock(i, k.ci)
			end
			local token = gen[i]
			local b = blocks[i]
			cx += BX + k.c * C + 51
			cy += BY + k.r * C + 51
			Ui.animate(0.3, function(p)
				if gen[i] ~= token then
					return
				end
				local sc = 1 + 0.2 * Ui.easeOutCubic(math.min(1, p / 0.7))
				b.root.Size = UDim2.fromOffset(BLOCK * sc, BLOCK * sc)
				b.flash.BackgroundTransparency = 1 - math.min(1, p * 1.6) * 0.92
				Ui.setAlpha(b, 1 - math.max(0, (p - 0.72) / 0.28))
			end, function()
				if gen[i] ~= token then
					return
				end
				hideBlock(i)
				resetBlock(b)
				local x, y = BX + k.c * C + 51, BY + k.r * C + 51
				burst(x, y, Ui.palette()[k.ci] or Color3.new(1, 1, 1), 7, 17)
				sparkles(x, y, 1, 20)
			end, delay)
		end
		cx /= #res.cleared
		cy /= #res.cleared
		for _, r in res.rows do
			lineFlash("row", r, 0.13)
		end
		for _, c in res.cols do
			lineFlash("col", c, 0.13)
		end
		task.delay(0.13, play, "Clear", PENTA[math.min(res.combo, #PENTA)])

		local gained = res.points.lines + res.points.perfect
		task.delay(0.2, function()
			floatText("+" .. gained, cx, cy, 84, Color3.fromHex("C8601A"), ptsKeys, 1.1)
		end)
		local tier = math.min(res.nLines - 1 + (if res.combo >= 4 then 1 else 0), 4)
		if res.perfect then
			task.delay(0.32, function()
				floatText("Parfait !", BX + 408, BY + 388, 150, Color3.fromHex("E0731C"), wordKeys, 1.5)
				play("Perfect")
				sparkles(BX + 408, BY + 408, 40, 330, Color3.fromHex("FFD35C"))
			end)
		else
			task.delay(0.26, function()
				floatText(
					WORDS[tier + 1],
					BX + 408,
					BY + (if res.combo >= 2 then 368 else 408),
					150 * (0.9 + tier * 0.08),
					Color3.fromHex("E0731C"),
					wordKeys,
					1.5
				)
			end)
		end
		if res.combo >= 2 then
			task.delay(0.4, function()
				floatText(
					"Combo x" .. res.combo,
					BX + 408,
					BY + (if res.perfect then 538 else 513),
					66,
					Color3.fromHex("8A45C8"),
					wordKeys,
					1.5
				)
				play("Combo")
				for _ = 1, 3 do
					burst(BX + 408, BY + 428, Ui.palette()[math.random(1, 6)], 6 + res.combo, 14)
				end
			end)
		end
		local big = res.nLines >= 3 or res.combo >= 4 or res.perfect
		task.delay(0.3, function()
			heartPop.t0, heartPop.big = os.clock(), big
		end)
		if big then
			task.delay(0.33, doShake, if res.perfect then 7 else 4.5, 0.52)
		end
		-- grille vidée : les blocs suivants changent de style une fois l'explosion finie
		if res.perfect then
			task.delay(lastClear + 0.42, applyTheme, true)
		end
	else
		heartPop.t0, heartPop.big = os.clock(), false
	end

	if st.score > best then
		if not bestBeaten and best > 0 then
			bestBeaten = true
			local pop = crown:FindFirstChild("Pop") :: UIScale?
			if pop then
				Ui.animate(0.6, function(p)
					pop.Scale = 1 + 0.3 * math.sin(p * math.pi) * (1 - p * 0.3)
				end)
			end
			sparkles(LAY.crown.X + 50, LAY.crown.Y + 38, 14, 60)
		end
		best = st.score
	end
	renderTrays()
end

local function release()
	local d = drag
	local st = S
	if not d or not st then
		return
	end
	local piece = st.pieces[d.slot]
	local snap = computeSnap(d)
	drag = nil
	hideGhost()
	clearHi()
	if not piece then
		hideDrag()
		return
	end
	if not snap then
		returnToTray(d.slot, piece, d.center, d.cell)
		return
	end
	local from, fromCell = d.center, d.cell
	local res = GameLogic.applyMove(st, d.slot, snap.r, snap.c, nil, { deferRefill = true })
	if not res then
		returnToTray(d.slot, piece, from, fromCell)
		return
	end
	moveSeq += 1
	lastSent = moveSeq
	undoCount += 1
	remotes.Place:FireServer(moveSeq, d.slot, snap.r, snap.c)
	-- les cases posées n'apparaissent qu'à l'atterrissage
	for _, cell in res.placed do
		lockUntil[idx(cell.r, cell.c)] = os.clock() + 1
	end
	for _, k in res.cleared do
		lockUntil[idx(k.r, k.c)] = os.clock() + 1
	end
	renderTrays()
	local to = Vector2.new(BX + snap.c * C + piece.w * C / 2, BY + snap.r * C + piece.h * C / 2)
	Ui.animate(0.075, function(p)
		if drag then
			return
		end
		local e = Ui.easeOutCubic(p)
		layoutCells(
			dragC,
			dragShadows,
			piece,
			from.X + (to.X - from.X) * e,
			from.Y + (to.Y - from.Y) * e,
			fromCell + (C - fromCell) * e,
			false
		)
	end, function()
		if not drag then
			hideDrag()
		end
		onLanded(res)
	end)
end

local function updateDrag(t: number)
	local d = drag
	local st = S
	if not d or not st then
		return
	end
	local piece = st.pieces[d.slot]
	if not piece then
		drag = nil
		hideDrag()
		return
	end
	local g = clamp01((t - d.t0) / 0.15)
	local eg = Ui.easeOutCubic(g)
	local tg = dragTarget(d, piece)
	d.center = d.from:Lerp(tg, eg)
	d.cell = d.fromCell + (C - d.fromCell) * Ui.easeOutBack(g, 1.2)
	layoutCells(dragC, dragShadows, piece, d.center.X, d.center.Y, d.cell, false)

	local snap = computeSnap(d)
	d.snap = snap
	if snap then
		for i = 1, 9 do
			local b = piece.cells[i]
			local gc = ghost[i]
			if b then
				gc.root.Position = UDim2.fromOffset(BX + (snap.c + b.c) * C + 51, BY + (snap.r + b.r) * C + 101)
				if not gc.root.Visible then
					Ui.paint(gc, b.ci)
					Ui.setAlpha(gc, 0.45)
					gc.flash.BackgroundTransparency = 0.85
					gc.root.Visible = true
				end
			else
				gc.root.Visible = false
			end
		end
		-- lignes qui seraient complétées : les blocs existants brillent
		local key = `{d.slot},{snap.r},{snap.c}`
		if key ~= d.pvKey then
			d.pvKey = key
			clearHi()
			local rows, cols = GameLogic.previewLines(st.grid, piece, snap.r, snap.c)
			local seen: { [number]: boolean } = {}
			for _, r in rows do
				for c = 0, 7 do
					seen[idx(r, c)] = true
				end
			end
			for _, c in cols do
				for r = 0, 7 do
					seen[idx(r, c)] = true
				end
			end
			for i in seen do
				if visCi[i] ~= 0 then
					table.insert(hiList, i)
				end
			end
		end
		local pulse = 0.5 + 0.5 * math.sin(t * 6)
		for _, i in hiList do
			blocks[i].flash.BackgroundTransparency = 0.78 - 0.18 * pulse
		end
	else
		if d.pvKey ~= "" then
			d.pvKey = ""
			clearHi()
		end
		hideGhost()
	end
end

--------------------------------------------------------------------------------
-- messages du serveur
--------------------------------------------------------------------------------
local firstState = true
local function applyState(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	local st = GameLogic.deserialize(payload.state)
	if not st then
		return
	end
	S = st
	Ui.theme = st.theme
	undoCount = if typeof(payload.undo) == "number" then payload.undo else 0
	if typeof(payload.best) == "number" then
		best = math.max(best, payload.best)
	end
	drag = nil
	hideDrag()
	hideGhost()
	clearHi()
	for i = 1, 64 do
		lockUntil[i] = 0
	end
	syncBoard(true)
	if firstState or st.score < dispScore then
		dispScore = st.score
	end
	firstState = false
	refreshSettings()
	bestBeaten = false
	gameOverShown = false
	-- la fenêtre des réglages reste ouverte (changement de niveau) ; le reste se ferme
	local keepSettings = settingsCard.Visible and not st.over
	modalLayer.Visible = keepSettings
	overCard.Visible = false
	modalOpen = keepSettings
	for k = 1, 3 do
		spawnSlot(k, 0.1 + (k - 1) * 0.11)
	end
	if st.over then
		startGameOver()
	end
end

local function applyMoveResult(payload: any)
	local st = S
	if typeof(payload) ~= "table" or not st then
		return
	end
	if payload.ack == lastSent then
		if payload.grid ~= GameLogic.gridKey(st.grid) or payload.score ~= st.score then
			remotes.Resync:FireServer()
			return
		end
	end
	if typeof(payload.undo) == "number" and payload.ack == lastSent then
		undoCount = payload.undo
	end
	if typeof(payload.rescues) == "number" then
		st.rescues = payload.rescues
	end
	if typeof(payload.pieces) == "table" then
		local changed = {}
		for k = 1, 3 do
			local str = payload.pieces[k]
			local p = if typeof(str) == "string" and str ~= "" then Pieces.fromCompact(str) else nil
			local before = st.pieces[k]
			st.pieces[k] = p or false
			if p and (not before or Pieces.toCompact(before) ~= str) then
				table.insert(changed, k)
			end
		end
		st.over = payload.over == true
		local wait = math.max(0, lastLand + 0.24 - os.clock())
		for n, k in changed do
			spawnSlot(k, wait + (n - 1) * 0.11)
		end
		if payload.rescued then
			task.delay(wait, function()
				floatText("Coup de pouce !", LAY.msg.X, LAY.msg.Y, 66, Color3.fromHex("8A45C8"), wordKeys, 1.5)
				sparkles(TRAY_X[2], TRAY_Y[2], 26, 320)
				play("Rescue")
			end)
		end
	end
	if payload.over == true then
		st.over = true
		renderTrays()
		startGameOver()
	end
end

--------------------------------------------------------------------------------
-- boucle
--------------------------------------------------------------------------------
local function step(dt: number)
	local t = os.clock()
	updateDrag(t)
	syncBoard()
	updateParticles(dt)

	-- score qui roule
	local st = S
	if st then
		local target = st.score
		local diff = target - dispScore
		if math.abs(diff) > 0.4 then
			dispScore += math.sign(diff) * math.max(1, math.abs(diff) * (1 - math.exp(-dt * 9)))
			if (target - dispScore) * diff < 0 then
				dispScore = target
			end
		else
			dispScore = target
		end
		local shown = math.floor(dispScore + 0.5)
		if shown ~= shownScore then
			shownScore = shown
			scoreLabel.Text = tostring(shown)
			scoreShadow.Text = scoreLabel.Text
		end
		local b = math.max(best, shown)
		if b ~= shownBest then
			shownBest = b
			bestLabel.Text = tostring(b)
		end
	end

	-- cœur : pulsation douce + pop à chaque gain
	local pulse = 1 + 0.03 * math.sin(t * 2.4)
	local pp = (t - heartPop.t0) / (if heartPop.big then 0.7 else 0.38)
	local pop = if pp >= 0 and pp < 1 then math.sin(pp * math.pi) * (if heartPop.big then 0.32 else 0.15) else 0
	heartScale.Scale = pulse + pop

	-- survol des pièces à la souris : légère mise en avant
	for k = 1, 3 do
		local hs = hoverScales[k]
		if hs then
			local want = if hover[k] and not drag and not modalOpen then 1.1 else 1
			hs.Scale += (want - hs.Scale) * math.min(1, dt * 14)
		end
	end

	-- secousse de l'écran
	local sp = (t - shake.t0) / shake.dur
	if sp >= 0 and sp < 1 then
		local k = (1 - sp) ^ 2 * shake.amp * layout.s
		stage.Position =
			UDim2.fromOffset(layout.offX + math.sin(sp * 38) * k, layout.offY + math.cos(sp * 31 + 1) * k * 0.7)
	elseif shake.amp ~= 0 then
		shake.amp = 0
		stage.Position = UDim2.fromOffset(layout.offX, layout.offY)
	end
end

--------------------------------------------------------------------------------
local GameController = {}

function GameController.init()
	task.spawn(function()
		for _ = 1, 10 do
			local ok = pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
			end)
			if ok then
				break
			end
			task.wait(0.5)
		end
	end)
end

local function connectHits(hits: { TextButton })
	for k, btn in hits do
		btn.InputBegan:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				beginDrag(k, input)
			end
		end)
		btn.MouseEnter:Connect(function()
			hover[k] = true
		end)
		btn.MouseLeave:Connect(function()
			hover[k] = false
		end)
	end
end

-- (re)construit toute l'interface pour une disposition donnée
local function mount(mode: string)
	if gui then
		gui:Destroy()
	end
	Ui.cancelAnims() -- les animations visaient l'ancienne interface
	returning = { false, false, false }
	drag = nil
	table.clear(blocks)
	table.clear(ghost)
	table.clear(trays)
	table.clear(dragC)
	table.clear(dragShadows)
	table.clear(particles)
	table.clear(pool)
	table.clear(hoverScales)
	table.clear(levelBtns)
	table.clear(undoBtns)
	hover = { false, false, false }
	for i = 1, 64 do
		visCi[i], lockUntil[i] = 0, 0
	end
	setLayout(mode)
	connectHits(build())
	relayout()
	refreshSettings()
	if S then
		syncBoard(true)
		for k = 1, 3 do
			spawnSlot(k, 0.05 * k)
		end
	end
end

function GameController.start()
	-- l'écran « Appuie sur Jouer » (visible dans Studio en mode édition) n'a plus de raison d'être
	local hint = localPlayer:WaitForChild("PlayerGui"):FindFirstChild("EditorHint")
	if hint then
		hint:Destroy()
	end
	remotes = Net.wait(ReplicatedStorage)
	mount(wantedLayout())
	local function onResize()
		if wantedLayout() ~= LAY.name then
			mount(wantedLayout())
		else
			relayout()
		end
	end
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(onResize)
	end
	-- clavier (PC) : Ctrl+Z ou Retour arrière pour annuler le dernier coup
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end
		local ctrl = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.LeftMeta)
		if (input.KeyCode == Enum.KeyCode.Z and ctrl) or input.KeyCode == Enum.KeyCode.Backspace then
			if not drag then
				doUndo()
			end
		end
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject)
		local d = drag
		if not d then
			return
		end
		if
			(d.mouse and input.UserInputType == Enum.UserInputType.MouseMovement) or (not d.mouse and input == d.input)
		then
			d.p = toRef(input.Position)
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local d = drag
		if not d then
			return
		end
		if
			(d.mouse and input.UserInputType == Enum.UserInputType.MouseButton1) or (not d.mouse and input == d.input)
		then
			d.p = toRef(input.Position)
			release()
		end
	end)

	remotes.State.OnClientEvent:Connect(applyState)
	remotes.MoveResult.OnClientEvent:Connect(applyMoveResult)
	RunService.RenderStepped:Connect(step)
end

return GameController
