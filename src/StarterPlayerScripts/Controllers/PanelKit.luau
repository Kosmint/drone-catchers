--!strict
-- PanelKit (#905): the one kit every panel is built with (plan/03_ART_AND_AUDIO.md section 4a), so all
-- panels share one size rule, one spacing, one header, one X, one button / tab / pill / card / scroll
-- bar look. The numbers come from Shared/PanelRules; a panel never writes a spacing number itself.
--
--   local trove = Trove.new()
--   local win = PanelKit.window({
--   	name = "StorageUI", trove = trove, kind = "list",
--   	eyebrow = "STATION // STORAGE", title = "CREATURE VAULT",
--   	onClose = close, wallet = true,
--   })
--   -- body rows in a UIListLayout (Padding SECTION): a sideways-scrolling tab row grows by its bar
--   PanelKit.tabs(win.body, { items = { { id = "All", text = "ALL" } }, onPick = pick, props = { LayoutOrder = 1 } })
--   local list = PanelKit.scroll(win.body, "Y", { LayoutOrder = 2, Size = UDim2.fromScale(1, 0) })
--   -- (give the list a UIFlexItem Fill, or size it to what the rows above leave)
-- kind = "small": the window is as tall as its body's content (up to the safe area, then the body
-- scrolls by itself), so body children need offset or automatic heights, never a scale height / Fill.
--   local card = PanelKit.card(list, { Size = UDim2.new(1, 0, 0, 120) }, rarityColor)
--   PanelKit.text(card, "name", { Text = "Puffling" })
--   PanelKit.button(card, { text = "SELL", style = "primary", onActivated = sell })
--   win.show()  -- ... win.message("Sold!")  -- ... trove:Clean() removes everything
--
-- The window's ScreenGui, and so every instance and instance connection made under it, lives in the
-- trove given to window(); the kit's own signal connections (wallet, viewport) go into that trove too.
-- No per-frame work: only tweens on open / press / message.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelRules = require(Shared.PanelRules)
local PanelClose = require(Shared.Util.PanelClose)
local NumberFormat = require(Shared.Util.NumberFormat)
local UiIcons = require(Shared.Config.UiIcons)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)
local PanelLayout = require(Controllers.PanelLayout)
local UiLayers = require(Controllers.UiLayers)
local VirtualGrid = require(Controllers.VirtualGrid)

local PanelKit = {}

-- Mission Control palette. The panel surface is a real navy: the panel frame is white and its
-- gradient panelTop -> panelBot gives the colour (review #912: the old C.panel times the gradient was
-- almost black and hid dark creatures).
PanelKit.C = table.freeze({
	panel = Color3.fromRGB(11, 18, 32), -- a flat dark colour for parts without a gradient; not the window frame
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(25, 39, 66), -- cards lift off the panel (review #912)
	pictureTop = Color3.fromRGB(40, 62, 100), -- CreaturePicture background gradient
	pictureBot = Color3.fromRGB(14, 22, 40),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(230, 72, 96),
	dangerText = Color3.fromRGB(255, 242, 245),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
	dark = Color3.fromRGB(16, 20, 32),
})
local C = PanelKit.C

local FONTS: { [PanelRules.Weight]: Enum.Font } = {
	Black = Enum.Font.GothamBlack,
	Bold = Enum.Font.GothamBold,
	Medium = Enum.Font.GothamMedium,
}

local BACKDROP_COLOR = Color3.fromRGB(4, 8, 16)
local BACKDROP_ALPHA = 0.45
local OPEN_FROM = 0.92
local OPEN_POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local PRESS = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PRESS_SCALE = 0.96
local HOVER_LIGHTEN = 0.12
local MESSAGE_SECONDS = 3
local MESSAGE_FADE = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SMALL_WIDTH = 560 -- a small window's width when the panel gives none
local ICON_TEXT = 20 -- an icon next to a pill / tab text
local CLOSE_TEXT = 22
local DOT = 10
local DOUBLE_TAP = 0.05 -- s: one press reaches both the button and its touch pad only once
-- how far a button's touch pad reaches past it ((68 - 44) / 2): a small panel's scroll leaves this
-- much room around the body so the pads are not clipped (it fits in PAD)
local HIT_BLEED = math.ceil((PanelLayout.MIN_HIT - PanelRules.BUTTON_H) / 2)

export type Kind = "list" | "small"
export type Style = "primary" | "success" | "remove" | "quiet"

export type WindowOpts = {
	name: string,
	trove: any,
	kind: Kind,
	width: number?,
	eyebrow: string,
	title: string,
	onClose: () -> (),
	displayOrder: number?,
	wallet: boolean?,
}

export type Window = {
	gui: ScreenGui,
	panel: Frame,
	header: Frame,
	headerRight: Frame,
	body: Frame,
	compact: boolean,
	show: () -> (),
	hide: () -> (),
	message: (text: string, color: Color3?) -> (),
	setTitle: (text: string) -> (),
}

export type Button = {
	root: TextButton,
	set: (text: string, enabled: boolean, style: Style?) -> (),
}

export type Pill = {
	root: Frame,
	set: (text: string, color: Color3?) -> (),
}

export type TabItem = { id: string, text: string, icon: string? }

export type Tabs = {
	root: GuiObject,
	select: (id: string) -> (),
	setText: (id: string, text: string) -> (),
	setDot: (id: string, on: boolean) -> (),
}

type Props = { [string]: any }

----------------------------------------------------------------------------
-- small helpers
----------------------------------------------------------------------------
local function make(className: string, props: Props?): any
	local inst = Instance.new(className)
	VirtualGrid.countInstances(1)
	local parent = nil
	if props then
		for k, v in props do
			if k == "Parent" then
				parent = v
			else
				(inst :: any)[k] = v
			end
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function apply(inst: Instance, props: Props?)
	if not props then
		return
	end
	local parent = nil
	for k, v in props do
		if k == "Parent" then
			parent = v
		else
			(inst :: any)[k] = v
		end
	end
	if parent then
		inst.Parent = parent
	end
end

local function corner(parent: Instance, radius: number)
	make("UICorner", { CornerRadius = UDim.new(0, radius), Parent = parent })
end

-- every stroke of the kit: drawn inside its box, so no list or frame can cut it
local function stroke(parent: Instance, color: Color3, transparency: number, thickness: number): UIStroke
	return make("UIStroke", {
		Color = color,
		Transparency = transparency,
		Thickness = thickness,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		BorderStrokePosition = Enum.BorderStrokePosition.Inner,
		Parent = parent,
	})
end

local function padding(parent: Instance, top: number, right: number, bottom: number, left: number)
	make("UIPadding", {
		PaddingTop = UDim.new(0, top),
		PaddingRight = UDim.new(0, right),
		PaddingBottom = UDim.new(0, bottom),
		PaddingLeft = UDim.new(0, left),
		Parent = parent,
	})
end

local function row(parent: Instance, gap: number, align: Enum.HorizontalAlignment?): UIListLayout
	return make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = align or Enum.HorizontalAlignment.Left,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, gap),
		Parent = parent,
	})
end

local function roleOf(role: PanelRules.Role): PanelRules.TextRole
	local r = (PanelRules.TEXT :: any)[role] :: PanelRules.TextRole?
	if not r then
		warn("[PanelKit] unknown text role " .. tostring(role) .. ", using body")
		return PanelRules.TEXT.body
	end
	return r
end

----------------------------------------------------------------------------
-- text, icon, card
----------------------------------------------------------------------------

-- A TextLabel in one of the text roles of section 4a: font, size and colour from the role, left
-- aligned, one line high unless props say otherwise. A TextSize under MIN_TEXT is raised to it.
function PanelKit.text(parent: Instance, role: PanelRules.Role, props: Props?): TextLabel
	local r = roleOf(role)
	local label: TextLabel = make("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Font = FONTS[r.weight],
		TextSize = r.size,
		TextColor3 = if role == "eyebrow" then C.cyan elseif role == "note" then C.muted else C.fg,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextTruncate = Enum.TextTruncate.None,
		Text = "",
		Size = UDim2.new(1, 0, 0, r.size + 6),
	})
	apply(label, props)
	if label.TextSize < PanelRules.MIN_TEXT then
		label.TextSize = PanelRules.MIN_TEXT
	end
	label.Parent = parent
	return label
end

-- An icon of Config/UiIcons, `size` logical px square.
function PanelKit.icon(parent: Instance, name: string, size: number, props: Props?): ImageLabel
	local id = UiIcons[name]
	if not id then
		warn("[PanelKit] no UiIcons entry " .. tostring(name))
	end
	local img: ImageLabel = make("ImageLabel", {
		Name = name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Image = id or "",
		ScaleType = Enum.ScaleType.Fit,
		Size = UDim2.fromOffset(size, size),
	})
	apply(img, props)
	img.Parent = parent
	return img
end

-- The one card: inset colour, 12 px corners, 1.5 px stroke in the accent (muted when none), CARD_PAD
-- inside.
function PanelKit.card(parent: Instance, props: Props?, accent: Color3?): Frame
	local card: Frame = make("Frame", {
		Name = "Card",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 120),
	})
	corner(card, PanelRules.CARD_CORNER)
	local s = stroke(card, accent or C.muted, if accent then 0.35 else 0.6, PanelRules.CARD_STROKE)
	s.Name = "Accent"
	local p = PanelRules.CARD_PAD
	padding(card, p, p, p, p)
	apply(card, props)
	card.Parent = parent
	return card
end

-- Recolour a card's stroke; `strong` draws it fully opaque (the selected / maxed card).
function PanelKit.setAccent(card: GuiObject, color: Color3, strong: boolean?)
	local s = card:FindFirstChild("Accent")
	if s and s:IsA("UIStroke") then
		s.Color = color
		s.Transparency = if strong then 0 else 0.35
	end
end

----------------------------------------------------------------------------
-- button
----------------------------------------------------------------------------
type Look = { bg: Color3, fg: Color3, line: Color3, lineAlpha: number }

local function lookOf(style: Style, enabled: boolean): Look
	if not enabled then
		return { bg = C.disabled, fg = C.muted, line = C.muted, lineAlpha = 0.7 }
	elseif style == "primary" then
		return { bg = C.cyan, fg = C.cyanDark, line = C.cyan, lineAlpha = 0.2 }
	elseif style == "success" then
		return { bg = C.success, fg = C.dark, line = C.success, lineAlpha = 0.2 }
	elseif style == "remove" then
		return { bg = C.inset, fg = C.danger, line = C.danger, lineAlpha = 0.45 }
	end
	return { bg = C.inset, fg = C.fg, line = C.cyan, lineAlpha = 0.45 }
end

-- Press / hover feedback for `targets` (the button and its touch pad): lighter while hovered,
-- UIScale PRESS_SCALE while pressed. `isEnabled` gates both.
local function bindFeedback(
	root: GuiButton,
	targets: { GuiButton },
	scale: UIScale,
	baseColor: () -> Color3,
	isEnabled: () -> boolean
)
	local hovered: { [GuiButton]: boolean } = {}
	local function paint()
		local over = next(hovered) ~= nil and isEnabled()
		local base = baseColor()
		root.BackgroundColor3 = if over then base:Lerp(Color3.new(1, 1, 1), HOVER_LIGHTEN) else base
	end
	local function press(on: boolean)
		TweenService:Create(scale, PRESS, { Scale = if on and isEnabled() then PRESS_SCALE else 1 }):Play()
	end
	for _, t in targets do
		t.MouseEnter:Connect(function()
			hovered[t] = true
			paint()
		end)
		t.MouseLeave:Connect(function()
			hovered[t] = nil
			paint()
			press(false)
		end)
		t.InputBegan:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				press(true)
			end
		end)
		t.InputEnded:Connect(function(input: InputObject)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				press(false)
			end
		end)
	end
	return paint
end

-- The touch pad size (width, height) of a button in a column: as high as the button plus the gap to
-- its neighbours (never over PanelLayout.MIN_HIT), as wide as the button itself. Rows: `along = "X"`.
function PanelKit.stackHit(buttonSize: number, gap: number?, along: ("X" | "Y")?): Vector2
	local n = PanelRules.padSize(buttonSize, gap or PanelRules.SMALL_GAP, PanelLayout.MIN_HIT)
	return if along == "X" then Vector2.new(n, 0) else Vector2.new(0, n)
end

-- The one button: BUTTON_H high, TEXT_PAD each side of its text (grows with the text unless props
-- give a Size), a touch area of at least 68 logical px. Disabled = grey with muted text, not Active,
-- and onActivated is not called: put the reason in its text ("SLOTS FULL", "NEED 1.2K").
-- The touch pad is centred; `grow = "up" | "down"` grows it to one side only, for two buttons stacked
-- closer than 24 px (PanelLayout.padHit). `hit` = the pad's minimum width, height: buttons stacked in a
-- column / row pass PanelKit.stackHit(...), so their pads never cover each other.
function PanelKit.button(
	parent: Instance,
	opts: {
		text: string,
		style: Style,
		onActivated: () -> (),
		props: Props?,
		grow: ("up" | "down")?,
		hit: Vector2?,
	}
): Button
	local r = PanelRules.TEXT.button
	local style: Style = opts.style
	local enabled = true
	local btn: TextButton = make("TextButton", {
		Name = "Button",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Font = FONTS[r.weight],
		TextSize = r.size,
		Text = opts.text,
		TextWrapped = false,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, PanelRules.BUTTON_H),
		Active = true,
	})
	corner(btn, PanelRules.BUTTON_CORNER)
	local s = stroke(btn, C.cyan, 0.45, 1.4)
	padding(btn, 0, PanelRules.TEXT_PAD, 0, PanelRules.TEXT_PAD)
	local scale: UIScale = make("UIScale", { Name = "Press", Scale = 1, Parent = btn })
	if opts.props and opts.props.Size then
		btn.AutomaticSize = Enum.AutomaticSize.None
	end
	apply(btn, opts.props)

	local lastFire = -math.huge
	local function fire()
		local now = os.clock()
		if not enabled or now - lastFire < DOUBLE_TAP then
			return
		end
		lastFire = now
		opts.onActivated()
	end
	btn.Activated:Connect(fire)
	local pad = PanelLayout.padHit(btn, fire, opts.hit, opts.grow)

	local look = lookOf(style, enabled)
	local paint = bindFeedback(btn, { btn, pad }, scale, function()
		return look.bg
	end, function()
		return enabled
	end)

	local function set(text: string, on: boolean, newStyle: Style?)
		if newStyle then
			style = newStyle
		end
		enabled = on
		look = lookOf(style, enabled)
		btn.Text = text
		btn.TextColor3 = look.fg
		btn.Active = on
		s.Color = look.line
		s.Transparency = look.lineAlpha
		paint()
		if not on then
			scale.Scale = 1
		end
	end
	set(opts.text, true, style)
	btn.Parent = parent
	return { root = btn, set = set }
end

----------------------------------------------------------------------------
-- pill
----------------------------------------------------------------------------

-- A small rounded label, PILL_H high, as wide as its icon + text.
function PanelKit.pill(parent: Instance, opts: { icon: string?, text: string, color: Color3?, props: Props? }): Pill
	local root: Frame = make("Frame", {
		Name = "Pill",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, PanelRules.PILL_H),
	})
	corner(root, math.floor(PanelRules.PILL_H / 2))
	local s = stroke(root, opts.color or C.cyan, 0.4, 1.3)
	padding(root, 0, PanelRules.TEXT_PAD, 0, PanelRules.TEXT_PAD)
	row(root, PanelRules.SMALL_GAP / 2)
	if opts.icon then
		PanelKit.icon(root, opts.icon, ICON_TEXT, { LayoutOrder = 1 })
	end
	local label = PanelKit.text(root, "body", {
		Name = "Label",
		Text = opts.text,
		TextColor3 = opts.color or C.fg,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		LayoutOrder = 2,
	})
	apply(root, opts.props)
	root.Parent = parent
	return {
		root = root,
		set = function(text: string, color: Color3?)
			label.Text = text
			if color then
				label.TextColor3 = color
				s.Color = color
			end
		end,
	}
end

----------------------------------------------------------------------------
-- scroll
----------------------------------------------------------------------------

-- A list that scrolls along `axis`: cyan SCROLL_BAR beside the content (the canvas is always inset
-- by the bar, plus the rest of SCROLL_GUTTER), canvas sized by its content. Fills its parent unless
-- props give a Size. Children of a kit scroll need a fixed height or their own layout: an
-- AutomaticSize child that fills the width gets the wrong width there (review #912).
function PanelKit.scroll(parent: Instance, axis: "X" | "Y", props: Props?): ScrollingFrame
	local isY = axis == "Y"
	local sf: ScrollingFrame = make("ScrollingFrame", {
		Name = "List",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = if isY then Enum.AutomaticSize.Y else Enum.AutomaticSize.X,
		ScrollingDirection = if isY then Enum.ScrollingDirection.Y else Enum.ScrollingDirection.X,
		ScrollBarThickness = PanelRules.SCROLL_BAR,
		ScrollBarImageColor3 = C.cyan,
		ScrollBarImageTransparency = 0.2,
		VerticalScrollBarInset = if isY then Enum.ScrollBarInset.Always else Enum.ScrollBarInset.None,
		HorizontalScrollBarInset = if isY then Enum.ScrollBarInset.None else Enum.ScrollBarInset.Always,
		ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
		Selectable = false,
	})
	local room = PanelRules.SCROLL_GUTTER - PanelRules.SCROLL_BAR
	padding(sf, 0, if isY then room else 0, if isY then 0 else room, 0)
	apply(sf, props)
	sf.Parent = parent
	return sf
end

----------------------------------------------------------------------------
-- tabs
----------------------------------------------------------------------------
type TabParts = { button: TextButton, label: TextLabel, stroke: UIStroke, dot: Frame }

-- One tab style: TAB_H high, SMALL_GAP apart, the active tab filled with the accent and dark text.
-- fill = true: equal widths over the row; false: text width + TEXT_PAD, and the row scrolls sideways
-- (a bar appears under it) only when the tabs are wider than the row.
function PanelKit.tabs(
	parent: Instance,
	opts: { items: { TabItem }, fill: boolean?, onPick: (id: string) -> (), props: Props? }
): Tabs
	local fill = opts.fill == true
	local gap = PanelRules.SMALL_GAP
	local root: GuiObject
	if fill then
		root = make("Frame", {
			Name = "Tabs",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, PanelRules.TAB_H),
		})
	else
		root = make("ScrollingFrame", {
			Name = "Tabs",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, PanelRules.TAB_H),
			CanvasSize = UDim2.fromScale(0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.X,
			ScrollingDirection = Enum.ScrollingDirection.X,
			ScrollBarThickness = 0,
			ScrollBarImageColor3 = C.cyan,
			HorizontalScrollBarInset = Enum.ScrollBarInset.Always,
			ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
			Selectable = false,
		})
	end
	local strip: Frame = make("Frame", {
		Name = "Strip",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = if fill then UDim2.fromScale(1, 1) else UDim2.fromOffset(0, PanelRules.TAB_H),
		AutomaticSize = if fill then Enum.AutomaticSize.None else Enum.AutomaticSize.X,
		Parent = root,
	})
	row(strip, gap)

	local parts: { [string]: TabParts } = {}
	local current: string? = nil
	local n = #opts.items

	local function paint(id: string)
		local p = parts[id]
		if not p then
			return
		end
		local on = id == current
		p.button.BackgroundColor3 = if on then C.cyan else C.inset
		p.label.TextColor3 = if on then C.cyanDark else C.fg
		p.stroke.Color = if on then C.cyan else C.muted
		p.stroke.Transparency = if on then 0 else 0.55
	end

	local function selectTab(id: string)
		local old = current
		current = id
		if old then
			paint(old)
		end
		paint(id)
	end

	for i, item in opts.items do
		local tab: TextButton = make("TextButton", {
			Name = "Tab_" .. item.id,
			Text = "",
			AutoButtonColor = false,
			BorderSizePixel = 0,
			LayoutOrder = i,
			Size = if fill then UDim2.new(1 / n, -math.ceil(gap * (n - 1) / n), 1, 0) else UDim2.fromScale(0, 1),
			AutomaticSize = if fill then Enum.AutomaticSize.None else Enum.AutomaticSize.X,
			Parent = strip,
		})
		corner(tab, PanelRules.BUTTON_CORNER)
		local s = stroke(tab, C.muted, 0.55, 1.3)
		-- icon + text in their own row, so the dot (a direct child of the tab) stays out of the layout
		local content: Frame = make("Frame", {
			Name = "Content",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = if fill then UDim2.fromScale(1, 1) else UDim2.fromScale(0, 1),
			AutomaticSize = if fill then Enum.AutomaticSize.None else Enum.AutomaticSize.X,
			Parent = tab,
		})
		padding(content, 0, PanelRules.TEXT_PAD, 0, PanelRules.TEXT_PAD)
		row(content, gap / 2, Enum.HorizontalAlignment.Center)
		if item.icon then
			PanelKit.icon(content, item.icon, ICON_TEXT, { LayoutOrder = 1 })
		end
		local label = PanelKit.text(content, "button", {
			Name = "Label",
			Text = item.text,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			TextXAlignment = Enum.TextXAlignment.Center,
			LayoutOrder = 2,
		})
		local dot: Frame = make("Frame", {
			Name = "Dot",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -DOT / 2, 0, DOT / 2),
			Size = UDim2.fromOffset(DOT, DOT),
			BackgroundColor3 = C.amber,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 3,
			Parent = tab,
		})
		dot:SetAttribute("UiDecor", true)
		corner(dot, math.floor(DOT / 2))
		parts[item.id] = { button = tab, label = label, stroke = s, dot = dot }
		paint(item.id)
		tab.Activated:Connect(function()
			if current ~= item.id then
				selectTab(item.id)
				opts.onPick(item.id)
			end
		end)
	end
	if n > 0 then
		selectTab(opts.items[1].id)
	end

	if not fill then
		local sf = root :: ScrollingFrame
		local function sideways()
			local need = strip.AbsoluteSize.X > sf.AbsoluteSize.X + 1
			sf.ScrollBarThickness = if need then PanelRules.SCROLL_BAR else 0
			local h = PanelRules.TAB_H + (if need then PanelRules.SCROLL_GUTTER else 0)
			if sf.Size.Y.Offset ~= h then
				sf.Size = UDim2.new(sf.Size.X, UDim.new(0, h))
			end
		end
		strip:GetPropertyChangedSignal("AbsoluteSize"):Connect(sideways)
		sf:GetPropertyChangedSignal("AbsoluteSize"):Connect(sideways)
		task.defer(sideways)
	end

	if opts.props then
		local p = table.clone(opts.props)
		-- the row's height belongs to the kit (TAB_H, + the bar when it scrolls); only take the width
		if p.Size then
			local size = p.Size :: UDim2
			p.Size = UDim2.new(size.X, root.Size.Y)
		end
		apply(root, p)
	end
	root.Parent = parent

	return {
		root = root,
		select = selectTab,
		setText = function(id: string, text: string)
			local p = parts[id]
			if p then
				p.label.Text = text
			end
		end,
		setDot = function(id: string, on: boolean)
			local p = parts[id]
			if p then
				p.dot.Visible = on
			end
		end,
	}
end

----------------------------------------------------------------------------
-- window
----------------------------------------------------------------------------

-- A panel: its own ScreenGui (in opts.trove), the full-screen backdrop, the panel frame (UiKind
-- attribute for the layout audit), the one header and the body under it. Starts hidden: call show().
function PanelKit.window(opts: WindowOpts): Window
	local trove = opts.trove
	local player = Players.LocalPlayer
	local gui: ScreenGui = make("ScreenGui", {
		Name = opts.name,
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = opts.displayOrder or UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(gui)
	local guiScale = PanelLayout.bindScale(gui, trove)
	gui.Parent = player:WaitForChild("PlayerGui")

	-- swallows clicks behind the panel; closing is X / Esc / B only (PanelClose)
	make("TextButton", {
		Name = "Backdrop",
		BackgroundColor3 = BACKDROP_COLOR,
		BackgroundTransparency = BACKDROP_ALPHA,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 1,
		Parent = gui,
	})
	PanelClose.bind(trove, opts.onClose)

	local pad = PanelRules.PAD
	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundColor3 = Color3.new(1, 1, 1), -- white: the gradient below alone gives the navy
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 2,
		Parent = gui,
	})
	panel:SetAttribute("UiKind", opts.kind)
	corner(panel, PanelRules.PANEL_CORNER)
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot), Parent = panel })
	stroke(panel, C.cyan, 0.35, PanelRules.PANEL_STROKE)
	padding(panel, pad, pad, pad, pad)
	local openScale: UIScale = make("UIScale", { Name = "OpenPop", Scale = 1, Parent = panel })
	-- while the open pop plays, AbsoluteSize changes every frame: measuring waits for its end
	local popTween: Tween? = nil
	local afterPop: { () -> () } = {}
	local function popping(): boolean
		return popTween ~= nil and popTween.PlaybackState == Enum.PlaybackState.Playing
	end

	if opts.kind == "list" then
		PanelLayout.fitTo(panel, PanelRules.listSize)
	end
	-- a small panel is sized with the body below (its height follows the body's content)

	-- header: eyebrow over title on the left, headerRight + X on the right; the title takes what the
	-- right side leaves (UIFlexItem Fill), so the two never overlap
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, PanelRules.HEADER),
		Parent = panel,
	})
	row(header, PanelRules.SECTION)
	local titleBlock: Frame = make("Frame", {
		Name = "TitleBlock",
		ClipsDescendants = true, -- a too long title is cut here, never drawn under the wallet / X
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
		LayoutOrder = 1,
		Parent = header,
	})
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill, Parent = titleBlock })
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = titleBlock,
	})
	PanelKit.text(titleBlock, "eyebrow", {
		Name = "Eyebrow",
		Text = opts.eyebrow,
		LayoutOrder = 1,
	})
	local title = PanelKit.text(titleBlock, "title", {
		Name = "Title",
		Text = opts.title,
		LayoutOrder = 2,
	})

	local headerRight: Frame = make("Frame", {
		Name = "HeaderRight",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		LayoutOrder = 2,
		Parent = header,
	})
	row(headerRight, PanelRules.SMALL_GAP, Enum.HorizontalAlignment.Right)

	local close: TextButton = make("TextButton", {
		Name = "Close",
		Size = UDim2.fromOffset(PanelRules.CLOSE, PanelRules.CLOSE),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		AutoButtonColor = true,
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = CLOSE_TEXT,
		LayoutOrder = 3,
		Parent = header,
	})
	corner(close, PanelRules.BUTTON_CORNER)
	stroke(close, C.cyan, 0.45, 1.4)
	-- the X and its touch pad may both see one tap: close once
	local lastClose = -math.huge
	local function closeOnce()
		local now = os.clock()
		if now - lastClose >= DOUBLE_TAP then
			lastClose = now
			opts.onClose()
		end
	end
	trove:Connect(close.Activated, closeOnce)
	PanelLayout.padHit(close, closeOnce)

	if opts.wallet then
		local pill = PanelKit.pill(headerRight, { icon = "Coin", text = "0", color = C.amber })
		pill.root.Name = "Wallet"
		local function refresh()
			local data = DataController.get()
			local coins = if data and typeof(data.coins) == "number" then data.coins else 0
			pill.set(NumberFormat.short(coins))
		end
		trove:Connect(DataController.Changed, function(key: string)
			if key == "coins" then
				refresh()
			end
		end)
		trove:Connect(DataController.Loaded, refresh)
		refresh()
	end

	local top = PanelRules.HEADER + PanelRules.SECTION
	local body: Frame
	if opts.kind == "list" then
		body = make("Frame", {
			Name = "Body",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(0, top),
			Size = UDim2.new(1, 0, 1, -top),
			Parent = panel,
		})
	else
		-- Small panel (review #912): the kit sets the height itself (an AutomaticSize frame ignores
		-- its UISizeConstraint), PanelRules.smallSizeXY of the body's content height, again when the
		-- content or the safe area changes. The body sits in a scroll that only scrolls, and only
		-- shows its bar and gutter, when the content is taller than the room. No per-frame work.
		local width = opts.width or SMALL_WIDTH
		local holder: ScrollingFrame = make("ScrollingFrame", {
			Name = "BodyScroll",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			-- reaches HIT_BLEED into the panel padding on every side (padded back below), so the
			-- 68 px touch pads of buttons on the body's edge are not cut by the scroll's clipping
			Position = UDim2.fromOffset(-HIT_BLEED, top - HIT_BLEED),
			Size = UDim2.new(1, 2 * HIT_BLEED, 1, 2 * HIT_BLEED - top),
			-- the canvas is set from the measured content height (review #912): with an automatic
			-- canvas, Roblox lays the AutomaticSize body out without the scroll's UIPadding (too wide)
			CanvasSize = UDim2.fromOffset(0, 2 * HIT_BLEED),
			AutomaticCanvasSize = Enum.AutomaticSize.None,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollingEnabled = false,
			ScrollBarThickness = 0,
			ScrollBarImageColor3 = C.cyan,
			ScrollBarImageTransparency = 0.2,
			VerticalScrollBarInset = Enum.ScrollBarInset.Always,
			ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
			Selectable = false,
			Parent = panel,
		})
		local bleed = UDim.new(0, HIT_BLEED)
		local gutter: UIPadding = make("UIPadding", {
			PaddingTop = bleed,
			PaddingBottom = bleed,
			PaddingLeft = bleed,
			PaddingRight = bleed,
			Parent = holder,
		})
		body = make("Frame", {
			Name = "Body",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Parent = holder,
		})
		local contentH = 0
		local scrolls = false
		local function sizeOf(safe: Vector2): Vector2
			local w, h, s = PanelRules.smallSizeXY(safe.X, safe.Y, width, contentH)
			if s ~= scrolls then
				scrolls = s
				holder.ScrollingEnabled = s
				holder.ScrollBarThickness = if s then PanelRules.SCROLL_BAR else 0
				gutter.PaddingRight =
					UDim.new(0, HIT_BLEED + (if s then PanelRules.SCROLL_GUTTER - PanelRules.SCROLL_BAR else 0))
				if not s then
					holder.CanvasPosition = Vector2.zero
				end
			end
			return Vector2.new(w, h)
		end
		local resize = PanelLayout.fitTo(panel, sizeOf)
		-- the body's logical height: its real size over the ScreenGui scale and the open pop
		local function measure()
			if popping() then
				return
			end
			local k = math.max(guiScale.Scale * openScale.Scale, 0.01)
			local h = math.floor(body.AbsoluteSize.Y / k + 0.5)
			if h ~= contentH then
				contentH = h
				holder.CanvasSize = UDim2.fromOffset(0, h + 2 * HIT_BLEED)
				resize()
			end
		end
		trove:Connect(body:GetPropertyChangedSignal("AbsoluteSize"), measure)
		table.insert(afterPop, measure)
	end

	-- The message layer: a frame over the panel with the panel's logical size, outside it, so the
	-- pill (centred on the bottom edge) takes no layout room and never counts as body content.
	local layer: Frame = make("Frame", {
		Name = "MessageLayer",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 20,
		Parent = gui,
	})
	layer:SetAttribute("UiDecor", true)
	local message: Frame? = nil
	-- The pill sits centred on the panel's bottom edge; where the screen ends too soon (a phone) it
	-- moves up to stay EDGE_INSET inside the ScreenGui. Runs on every resize / move of the panel.
	local function placeMessage()
		local m = message
		if not m or not m.Parent or popping() then
			return
		end
		local k = math.max(guiScale.Scale, 0.01)
		local panelBottom = panel.AbsolutePosition.Y + panel.AbsoluteSize.Y
		local roomBelow = (gui.AbsolutePosition.Y + gui.AbsoluteSize.Y - panelBottom) / k
		local pillH = if m.AbsoluteSize.Y > 0 then m.AbsoluteSize.Y / k else PanelRules.PILL_H
		local y = PanelRules.pillCenterY(layer.Size.Y.Offset, pillH, roomBelow, PanelRules.EDGE_INSET)
		m.Position = UDim2.new(0.5, 0, 0, y)
	end
	local function syncLayer()
		if popping() then
			return
		end
		local k = math.max(guiScale.Scale * openScale.Scale, 0.01)
		layer.Size = UDim2.fromOffset(panel.AbsoluteSize.X / k, panel.AbsoluteSize.Y / k)
		placeMessage()
	end
	trove:Connect(panel:GetPropertyChangedSignal("AbsoluteSize"), syncLayer)
	trove:Connect(panel:GetPropertyChangedSignal("AbsolutePosition"), placeMessage)
	trove:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), placeMessage)
	syncLayer()
	table.insert(afterPop, syncLayer)

	local messageThread: thread? = nil
	local function clearMessage()
		if messageThread then
			pcall(task.cancel, messageThread)
			messageThread = nil
		end
		if message then
			message:Destroy()
			message = nil
		end
	end
	trove:Add(clearMessage)

	local win: Window = {
		gui = gui,
		panel = panel,
		header = header,
		headerRight = headerRight,
		body = body,
		compact = PanelRules.isCompact(PanelLayout.logicalSize(gui)),
		show = function()
			-- stop a running pop (its Completed sees popTween changed and does nothing), then measure
			-- once at full scale, so the window has its final size from the first frame (review #912:
			-- a small window opened as a header strip and only grew after the pop)
			local old = popTween
			popTween = nil
			if old then
				old:Cancel()
			end
			gui.Enabled = true -- nothing is drawn before this function returns
			openScale.Scale = 1
			for _, f in afterPop do
				f()
			end
			openScale.Scale = OPEN_FROM
			local tween = TweenService:Create(openScale, OPEN_POP, { Scale = 1 })
			popTween = tween
			tween.Completed:Once(function()
				if popTween == tween then
					popTween = nil
					for _, f in afterPop do
						f()
					end
				end
			end)
			tween:Play()
		end,
		hide = function()
			gui.Enabled = false
		end,
		message = function(text: string, color: Color3?)
			clearMessage()
			local col = color or C.cyan
			syncLayer()
			local p = PanelKit.pill(layer, {
				text = text,
				color = col,
				props = {
					Name = "Message",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 1),
					BackgroundColor3 = C.panelBot,
					ZIndex = 20,
				},
			})
			p.root:SetAttribute("UiDecor", true)
			for _, d in p.root:GetDescendants() do
				if d:IsA("GuiObject") then
					d.ZIndex = 21
				end
			end
			local m = p.root
			message = m
			placeMessage()
			-- the pill's own height is known only after its first layout pass
			m:GetPropertyChangedSignal("AbsoluteSize"):Once(placeMessage)
			messageThread = task.delay(MESSAGE_SECONDS, function()
				messageThread = nil
				if message ~= m then
					return
				end
				TweenService:Create(m, MESSAGE_FADE, { BackgroundTransparency = 1 }):Play()
				for _, d in m:GetDescendants() do
					if d:IsA("TextLabel") then
						TweenService:Create(d, MESSAGE_FADE, { TextTransparency = 1 }):Play()
					elseif d:IsA("UIStroke") then
						TweenService:Create(d, MESSAGE_FADE, { Transparency = 1 }):Play()
					end
				end
				messageThread = task.delay(MESSAGE_FADE.Time, function()
					messageThread = nil
					if message == m then
						m:Destroy()
						message = nil
					end
				end)
			end)
		end,
		setTitle = function(text: string)
			title.Text = text
		end,
	}
	return win
end

return PanelKit
