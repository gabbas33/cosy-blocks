--!strict
-- Briques d'interface : création d'instances, coussins de cuir, animations pilotées par image.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Assets = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Assets"))

local Ui = {}

Ui.COLORS = {
	Color3.fromHex("A23DB4"), -- violet
	Color3.fromHex("CC3530"), -- rouge
	Color3.fromHex("3A9E48"), -- vert
	Color3.fromHex("EAB820"), -- jaune
	Color3.fromHex("2B9FD4"), -- bleu
	Color3.fromHex("E5802C"), -- orange
}
Ui.SAND = Color3.fromHex("C6AE94")
Ui.PANEL = Color3.fromHex("3A3031")
Ui.CELL = Color3.fromHex("463A38")
Ui.INK = Color3.fromHex("5A3D2B")
Ui.ORANGE = Color3.fromHex("F59A2A")
Ui.FONT = Enum.Font.FredokaOne
local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
local GRAY = Color3.fromRGB(128, 120, 112)

Ui.scale = 1

function Ui.make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if children then
		for _, ch in children do
			ch.Parent = inst
		end
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

function Ui.corner(scale: number): UICorner
	return Ui.make("UICorner", { CornerRadius = UDim.new(scale, 0) })
end

-- Les épaisseurs de UIStroke sont en pixels : on les recalcule quand l'échelle change.
local strokes: { { stroke: UIStroke, base: number } } = {}
function Ui.stroke(props: { [string]: any }, base: number): UIStroke
	local s = Ui.make("UIStroke", props)
	s.Thickness = math.max(1, base * Ui.scale)
	table.insert(strokes, { stroke = s, base = base })
	return s
end
function Ui.setScale(s: number)
	Ui.scale = s
	-- on oublie les contours d'une interface détruite (reconstruction téléphone <-> PC)
	for i = #strokes, 1, -1 do
		local e = strokes[i]
		local ok, parent = pcall(function()
			return e.stroke.Parent
		end)
		if not ok or parent == nil then
			table.remove(strokes, i)
		else
			e.stroke.Thickness = math.max(1, e.base * s)
		end
	end
end

-- Texte arrondi avec contour (comme les textes « Good! », « +30 »…)
function Ui.text(props: { [string]: any }, strokeColor: Color3?, strokeBase: number?): TextLabel
	local p = table.clone(props)
	p.BackgroundTransparency = 1
	p.Font = p.Font or Ui.FONT
	p.TextColor3 = p.TextColor3 or WHITE
	-- Roblox limite TextSize à 100 : au-delà, on écrit à 100 et on agrandit avec un UIScale
	local fit = 1
	if typeof(p.TextSize) == "number" and p.TextSize > 100 then
		fit = p.TextSize / 100
		p.TextSize = 100
		local sz: UDim2 = p.Size or UDim2.new()
		p.Size = UDim2.new(sz.X.Scale / fit, sz.X.Offset / fit, sz.Y.Scale / fit, sz.Y.Offset / fit)
	end
	local label = Ui.make("TextLabel", p)
	if fit ~= 1 then
		label:SetAttribute("Fit", fit)
		Ui.make("UIScale", { Name = "Fit", Scale = fit, Parent = label })
	end
	if strokeColor then
		local st = Ui.make("UIStroke", {
			Color = strokeColor,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
			LineJoinMode = Enum.LineJoinMode.Round,
			Parent = label,
		})
		st.Thickness = math.max(1, (strokeBase or 6) * Ui.scale) -- (le contour n'est pas agrandi par « Fit »)
	end
	return label
end

--------------------------------------------------------------------------------
-- Styles de blocs (un nouveau style à chaque grille vidée) et coussin générique.
-- Tout est dessiné avec des formes Roblox : aucune image à importer.
--------------------------------------------------------------------------------
local function hex(list: { string }): { Color3 }
	local out = {}
	for i, h in list do
		out[i] = Color3.fromHex(h)
	end
	return out
end
-- ordre commun des couleurs : violet, rouge, vert, jaune, bleu, orange
Ui.THEMES = {
	{ name = "Cuir", colors = Ui.COLORS },
	{ name = "Gemmes", colors = hex({ "9B3DFF", "E0245E", "14B37D", "FFB000", "2F7BFF", "FF6A2B" }) },
	{ name = "Bonbons", colors = hex({ "B266FF", "FF4F7B", "4CD964", "FFD23F", "38BDF8", "FF9F43" }) },
	{ name = "Bois", colors = hex({ "7B4F9E", "B4412F", "4F8A3C", "C9962B", "3A6EA5", "C46A2B" }) },
	{ name = "Givre", colors = hex({ "B9A4FF", "FF9EC4", "7FE3C0", "FFE08A", "8FD3FF", "FFC08A" }) },
}
Ui.theme = 0 -- 0 = Cuir

function Ui.palette(): { Color3 }
	return Ui.THEMES[Ui.theme + 1].colors
end

export type Cushion = {
	root: Frame,
	rootCorner: UICorner,
	inner: Frame,
	innerCorner: UICorner,
	grad: UIGradient,
	shine: Frame,
	seamFrame: Frame,
	seamCorner: UICorner,
	seam: UIStroke,
	sparkle: TextLabel,
	flash: Frame,
	flashCorner: UICorner,
	image: ImageLabel?,
	size: number,
	styled: number,
}

function Ui.cushion(parent: Instance, size: number, name: string?): Cushion
	local root = Ui.make("Frame", {
		Name = name or "Cushion",
		Size = UDim2.fromOffset(size, size),
		AnchorPoint = Vector2.new(0.5, 1),
		BorderSizePixel = 0,
		Visible = false,
		Parent = parent,
	})
	local rootCorner = Ui.corner(0.16)
	rootCorner.Parent = root
	local inner = Ui.make("Frame", {
		Name = "Inner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.88, 0.88),
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		Parent = root,
	})
	local innerCorner = Ui.corner(0.13)
	innerCorner.Parent = inner
	local grad = Ui.make("UIGradient", { Rotation = 45, Parent = inner })
	local shine = Ui.make("Frame", {
		Name = "Shine",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.06),
		Size = UDim2.fromScale(0.8, 0.42),
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		Parent = inner,
	})
	Ui.make("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = shine })
	Ui.make("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.72),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = shine,
	})
	local seamFrame = Ui.make("Frame", {
		Name = "Seam",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.74, 0.74),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = root,
	})
	local seamCorner = Ui.corner(0.09)
	seamCorner.Parent = seamFrame
	local seam = Ui.stroke({ Transparency = 0.3, Parent = seamFrame }, size * 0.022)
	local sparkle = Ui.make("TextLabel", {
		Name = "Sparkle",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.32, 0.32),
		Size = UDim2.fromScale(0.34, 0.34),
		BackgroundTransparency = 1,
		Text = "✦",
		TextScaled = true,
		TextColor3 = WHITE,
		Font = Ui.FONT,
		Visible = false,
		Parent = root,
	})
	local image: ImageLabel? = nil
	if Assets.Cushions[1] ~= "" then
		image = Ui.make("ImageLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Parent = root,
		})
	end
	local flash = Ui.make("Frame", {
		Name = "Flash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(255, 250, 238),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = root,
	})
	local flashCorner = Ui.corner(0.16)
	flashCorner.Parent = flash
	return {
		root = root,
		rootCorner = rootCorner,
		inner = inner,
		innerCorner = innerCorner,
		grad = grad,
		shine = shine,
		seamFrame = seamFrame,
		seamCorner = seamCorner,
		seam = seam,
		sparkle = sparkle,
		flash = flash,
		flashCorner = flashCorner,
		image = image,
		size = size,
		styled = -1,
	}
end

-- forme du coussin selon le style (appliquée une seule fois par changement de style)
local function applyStyle(c: Cushion)
	local th = Ui.theme
	c.styled = th
	local corner = ({ 0.16, 0.08, 0.3, 0.08, 0.14 })[th + 1]
	c.rootCorner.CornerRadius = UDim.new(corner, 0)
	c.flashCorner.CornerRadius = UDim.new(corner, 0)
	c.innerCorner.CornerRadius = UDim.new(corner * 0.85, 0)
	c.inner.Size = UDim2.fromScale(if th == 0 then 0.88 else 0.9, if th == 0 then 0.88 else 0.9)
	c.inner.Visible = true
	c.root.BackgroundTransparency = 0
	c.shine.Visible = th == 0 or th == 1 or th == 2
	c.seamFrame.Visible = th == 0 or th == 1 or th == 4
	c.sparkle.Visible = th == 1 or th == 4
	if th == 0 then -- cuir : couture
		c.grad.Rotation = 45
		c.shine.Position, c.shine.Size = UDim2.fromScale(0.5, 0.06), UDim2.fromScale(0.8, 0.42)
		c.seamFrame.Size = UDim2.fromScale(0.74, 0.74)
		c.seamFrame.BackgroundTransparency = 1
		c.seamCorner.CornerRadius = UDim.new(0.09, 0)
		c.seam.Transparency = 0.3
	elseif th == 1 then -- gemmes : table centrale + éclat
		c.grad.Rotation = 45
		c.shine.Position, c.shine.Size = UDim2.fromScale(0.36, 0.1), UDim2.fromScale(0.36, 0.22)
		c.seamFrame.Size = UDim2.fromScale(0.5, 0.5)
		c.seamFrame.BackgroundTransparency = 0.15
		c.seamCorner.CornerRadius = UDim.new(0.04, 0)
		c.seam.Transparency = 0.45
		c.sparkle.Text = "✦"
		c.sparkle.Position = UDim2.fromScale(0.32, 0.32)
	elseif th == 2 then -- bonbons : gros reflet
		c.grad.Rotation = 90
		c.shine.Position, c.shine.Size = UDim2.fromScale(0.42, 0.08), UDim2.fromScale(0.62, 0.3)
	elseif th == 3 then -- bois : veines par bandes de dégradé
		c.grad.Rotation = 90
	else -- givre : reflet en biais, liseré blanc, cristaux
		c.grad.Rotation = 45
		c.seamFrame.Size = UDim2.fromScale(0.8, 0.8)
		c.seamFrame.BackgroundTransparency = 1
		c.seamCorner.CornerRadius = UDim.new(0.1, 0)
		c.seam.Transparency = 0.15
		c.sparkle.Text = "✧"
		c.sparkle.Position = UDim2.fromScale(0.7, 0.3)
	end
	if c.image then
		c.image.Visible = th == 0
		if th == 0 then
			c.root.BackgroundTransparency = 1
			c.inner.Visible = false
			c.seamFrame.Visible = false
		end
	end
end

local function seq(points: { { number | Color3 } }): ColorSequence
	local kp = {}
	for _, p in points do
		table.insert(kp, ColorSequenceKeypoint.new(p[1] :: number, p[2] :: Color3))
	end
	return ColorSequence.new(kp)
end

function Ui.paint(c: Cushion, ci: number, gray: boolean?)
	if c.styled ~= Ui.theme then
		applyStyle(c)
	end
	local th = Ui.theme
	local base = Ui.palette()[ci] or Ui.palette()[1]
	if gray then
		base = base:Lerp(GRAY, 0.86)
	end
	if c.image and th == 0 then
		c.image.Image = (if gray then Assets.CushionsGray[ci] else Assets.Cushions[ci]) or ""
		return
	end
	if th == 0 then
		c.root.BackgroundColor3 = base:Lerp(Color3.fromRGB(10, 0, 20), 0.38)
		c.grad.Color = seq({ { 0, base:Lerp(WHITE, 0.26) }, { 0.5, base }, { 1, base:Lerp(BLACK, 0.2) } })
		c.seam.Color = base:Lerp(Color3.fromRGB(20, 0, 0), 0.42)
	elseif th == 1 then
		c.root.BackgroundColor3 = base:Lerp(BLACK, 0.35)
		c.grad.Color = seq({
			{ 0, base:Lerp(WHITE, 0.5) },
			{ 0.45, base:Lerp(WHITE, 0.12) },
			{ 0.55, base },
			{ 1, base:Lerp(BLACK, 0.32) },
		})
		c.seamFrame.BackgroundColor3 = base:Lerp(WHITE, 0.22)
		c.seam.Color = WHITE
	elseif th == 2 then
		c.root.BackgroundColor3 = base:Lerp(BLACK, 0.3)
		c.grad.Color = seq({ { 0, base:Lerp(WHITE, 0.4) }, { 0.55, base }, { 1, base:Lerp(BLACK, 0.16) } })
	elseif th == 3 then
		c.root.BackgroundColor3 = base:Lerp(BLACK, 0.5)
		local light, dark = base:Lerp(WHITE, 0.1), base:Lerp(BLACK, 0.2)
		c.grad.Color = seq({
			{ 0, light },
			{ 0.13, dark },
			{ 0.22, light },
			{ 0.36, dark },
			{ 0.45, light },
			{ 0.58, dark },
			{ 0.68, light },
			{ 0.8, dark },
			{ 0.9, light },
			{ 1, dark },
		})
	else
		c.root.BackgroundColor3 = base:Lerp(Color3.fromRGB(30, 50, 110), 0.45)
		c.grad.Color = seq({
			{ 0, base:Lerp(WHITE, 0.65) },
			{ 0.38, base:Lerp(WHITE, 0.22) },
			{ 0.46, base:Lerp(WHITE, 0.72) },
			{ 0.54, base:Lerp(WHITE, 0.22) },
			{ 1, base:Lerp(WHITE, 0.05) },
		})
		c.seam.Color = WHITE
	end
end

-- opacité globale d'un coussin (fantôme, pièce grisée, fondu)
function Ui.setAlpha(c: Cushion, a: number)
	local t = 1 - a
	if c.image and c.image.Visible then
		c.image.ImageTransparency = t
	else
		c.root.BackgroundTransparency = t
		c.inner.BackgroundTransparency = t
		c.shine.BackgroundTransparency = t
		c.seam.Transparency = 1 - a * 0.7
		c.sparkle.TextTransparency = t
		if Ui.theme == 1 then
			c.seamFrame.BackgroundTransparency = 1 - a * 0.85
		end
	end
end

--------------------------------------------------------------------------------
-- Animations pilotées par image (plus souples que TweenService pour des formules sur mesure)
--------------------------------------------------------------------------------
type Anim = { t0: number, dur: number, fn: (number) -> (), done: (() -> ())? }
local anims: { Anim } = {}

function Ui.now(): number
	return os.clock()
end

-- arrête toutes les animations en cours (interface reconstruite)
function Ui.cancelAnims()
	table.clear(anims)
end

-- fn(p) reçoit p de 0 à 1 ; delay en secondes
function Ui.animate(dur: number, fn: (number) -> (), done: (() -> ())?, delay: number?)
	table.insert(anims, { t0 = os.clock() + (delay or 0), dur = dur, fn = fn, done = done })
end

RunService.RenderStepped:Connect(function()
	local t = os.clock()
	local i = 1
	while i <= #anims do
		local a = anims[i]
		if t >= a.t0 then
			local p = math.min(1, (t - a.t0) / a.dur)
			a.fn(p)
			if p >= 1 then
				table.remove(anims, i)
				if a.done then
					a.done()
				end
				continue
			end
		end
		i += 1
	end
end)

Ui.easeOutCubic = function(t: number): number
	return 1 - (1 - t) ^ 3
end
Ui.easeOutBack = function(t: number, c1: number?): number
	local k = c1 or 1.70158
	local c3 = k + 1
	return 1 + c3 * (t - 1) ^ 3 + k * (t - 1) ^ 2
end

return Ui
