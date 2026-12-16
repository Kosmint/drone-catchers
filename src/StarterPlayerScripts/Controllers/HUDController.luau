--!strict
-- HUDController: Mission Control HUD (Stage 2, plan/03_ART_AND_AUDIO.md §4).
-- Flight monitor: battery bar + %, hull pips, vertical altimeter with zone bands
-- and engine limit, bottom-center cargo bay, top-center warning & zone banners,
-- toasts, touch-ready recall & beam controls. Also styles Base wallet/launch and
-- Mission Debrief results card.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local Modifiers = require(Shared.Config.Modifiers)
local RiftDebriefView = require(Shared.RiftDebriefView)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)
local StationRules = require(Shared.StationRules)
local Stats = require(Shared.Stats)
local BreweryConfig = require(Shared.Config.Brewery)
local DataController = require(script.Parent.DataController)
local InputController = require(script.Parent.InputController)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local HUDController = {}

local C = {
	panel = Color3.fromRGB(11, 18, 32), -- #0B1220
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255), -- #39D5FF (primary accent)
	cyanDim = Color3.fromRGB(26, 98, 130),
	cyanDark = Color3.fromRGB(8, 18, 30),
	amber = Color3.fromRGB(255, 184, 77), -- caution / low battery / credits
	danger = Color3.fromRGB(255, 77, 106), -- critical / hazard / engine limit
	dangerBg = Color3.fromRGB(40, 12, 22),
	disabled = Color3.fromRGB(36, 49, 74),
}

local ZONE_COLORS: { [string]: Color3 } = {
	LowSky = Color3.fromRGB(102, 212, 156),
	SunsetHeights = Color3.fromRGB(255, 158, 109),
	EdgeOfSpace = Color3.fromRGB(157, 124, 240),
	LowOrbit = Color3.fromRGB(88, 182, 255),
	MoonApproach = Color3.fromRGB(196, 204, 224),
	AsteroidBelt = Color3.fromRGB(232, 168, 108),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FADE_IN = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FADE_OUT = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local WARN_PULSE = TweenInfo.new(0.26, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)

local gui: ScreenGui
local flightFrame: Frame
local scannerLayer: Frame
local baseFrame: Frame
local resultsFrame: Frame
local fadeFrame: Frame
local toastHolder: Frame
local bannerFrame: CanvasGroup
local warningFrame: CanvasGroup
local refs: { [string]: any } = {}

local altMax = 600
local chapterId = 1
local launchPick = 1 -- the chapter the LAUNCH button launches (#337 picker; 1 until Chapter 2 opens)
local launchHidden = false -- a window covers the base (ModalState): LAUNCH, its line and the picker hide
local pickerLocked = false -- a launch is under way: the chapter can no longer change (setPickerLocked)

-- flight smoothing & cached state (no per-frame Instance.new)
local lastUpdateT = 0
local refreshChapterPicker: () -> () -- forward (defined after the base HUD builder)
local smoothBat = 1
local trailBat = 1
local smoothAltY = 0
local lastBatState = "ok" -- "ok" | "low" | "crit"
local lastBatPct = -1
local lastKmText = ""
local lastBeaming = false

local hullPips: { Frame } = {}
local hullCount = -1
local cargoSlots: { Frame } = {}
local cargoDots: { Frame } = {}
local cargoStrokes: { UIStroke } = {}
local cargoCorners: { UICorner } = {}
local lastCargoFilled = 0
local cargoMax = 0
local cargoColorsShown: { Color3 } = {}
local cargoMode = "slots" -- "slots" (square slots) | "bar" (one-row segmented bar)
local cargoSlot = 28 -- current slot size in slots mode (logical px)
local hudScale: UIScale? = nil

-- Cargo bay sizing (phone test 2026-12-03, K4). All logical px unless noted.
local CARGO_SLOT = 28 -- design slot size
local CARGO_MIN_PX = 14 -- smallest slot on the real screen (physical px); below it the bar takes over
local CARGO_BAR_H = 20 -- segmented bar height
local CARGO_BAR_GAP = 3 -- gap between bar slices (wider than two slice borders)
local CARGO_PANEL_H = 58
local CARGO_BOTTOM = 12 -- panel's distance from the bottom edge
local CARGO_EDGE = 16 -- kept free at the screen edges
local CARGO_CLEAR = 12 -- kept free next to RECALL / BEAM / the left panels
local CARGO_FIXED = 14 + 86 + 12 + 1 + 12 + 14 -- padding, meta, divider and the gaps around it
local TOAST_CLEAR = 10 -- toasts stack this far above the cargo bay

local bannerGen = 0
local warningGen = 0
local warningPulseTween: Tween? = nil
local warningStrokeTween: Tween? = nil

----------------------------------------------------------------------------
-- UI primitives
----------------------------------------------------------------------------
local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if children then
		for _, c in children do
			c.Parent = inst
		end
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

-- Return Instance so mixed child lists passed to make() infer as { Instance }.
local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function stroke(color: Color3, transp: number, thickness: number?): Instance
	return make("UIStroke", {
		Color = color,
		Transparency = transp,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function aspect(ratio: number): Instance
	return make("UIAspectRatioConstraint", { AspectRatio = ratio })
end

local function addTopSheen(parent: Instance, color: Color3, zIndex: number?): Frame
	local bar = make("Frame", {
		Name = "AccentLine",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 0, 2),
		ZIndex = zIndex or 2,
		Parent = parent,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.15, 0.15),
			NumberSequenceKeypoint.new(0.85, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bar,
	})
	return bar
end

local function addCornerTicks(parent: Instance, color: Color3, zIndex: number?)
	local z = zIndex or 3
	-- top-left L tick
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = z,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = z,
		Parent = parent,
	})
	-- bottom-right L tick
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = z,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = z,
		Parent = parent,
	})
end

local function panel(props: { [string]: any }, accent: Color3?, ticks: boolean?): Frame
	local col = accent or C.cyan
	props.BackgroundColor3 = props.BackgroundColor3 or C.panel
	props.BackgroundTransparency = props.BackgroundTransparency or 0.20
	props.BorderSizePixel = 0
	local f = make("Frame", props)
	corner(8).Parent = f
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(C.panelTop, C.panelBot),
		Parent = f,
	})
	stroke(col, 0.58, 1.2).Parent = f
	addTopSheen(f, col, (props.ZIndex or 1) + 1)
	if ticks then
		addCornerTicks(f, col, (props.ZIndex or 1) + 1)
	end
	return f
end

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function button(props: { [string]: any }, color: Color3, borderCol: Color3?): TextButton
	props.BackgroundColor3 = color
	props.AutoButtonColor = true
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.cyanDark
	props.BorderSizePixel = 0
	local b = make("TextButton", props)
	corner(8).Parent = b
	if borderCol then
		stroke(borderCol, 0.3, 1.5).Parent = b
	end
	local s = make("UIScale", { Scale = 1, Parent = b })
	b.MouseButton1Down:Connect(function()
		s.Scale = 0.94
		TweenService:Create(s, POP, { Scale = 1 }):Play()
	end)
	return b
end

-- Crisp geometric vector icons (no external image ids needed)
local function buildBatteryIcon(parent: Instance, pos: UDim2): Frame
	local holder =
		make("Frame", { BackgroundTransparency = 1, Position = pos, Size = UDim2.fromOffset(18, 11), Parent = parent })
	local body = make("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(15, 11), Parent = holder }, {
		corner(2),
		stroke(C.cyan, 0.15, 1.4),
	})
	make("Frame", {
		Name = "Fill",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(2, 2),
		Size = UDim2.new(1, -4, 1, -4),
		Parent = body,
	}, { corner(1) })
	make("Frame", {
		Name = "Nub",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 3),
		Size = UDim2.fromOffset(2, 5),
		Parent = holder,
	}, { corner(1) })
	return holder
end

local function buildHullIcon(parent: Instance, pos: UDim2): Frame
	local holder = make(
		"Frame",
		{ BackgroundTransparency = 1, Position = pos, Size = UDim2.fromOffset(14, 14), Parent = parent },
		{ aspect(1) }
	)
	local diamond = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(9, 9),
		Rotation = 45,
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.72,
		BorderSizePixel = 0,
		Parent = holder,
	}, {
		corner(2),
		stroke(C.cyan, 0.15, 1.3),
	})
	make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(3, 3),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Parent = diamond,
	})
	return holder
end

local function buildCargoIcon(parent: Instance, pos: UDim2): Frame
	local holder = make(
		"Frame",
		{ BackgroundTransparency = 1, Position = pos, Size = UDim2.fromOffset(14, 14), Parent = parent },
		{ aspect(1) }
	)
	for r = 0, 1 do
		for c = 0, 1 do
			make("Frame", {
				BackgroundColor3 = C.cyan,
				BackgroundTransparency = 0.2,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(c * 7 + 1, r * 7 + 1),
				Size = UDim2.fromOffset(5, 5),
				Parent = holder,
			}, { corner(1) })
		end
	end
	return holder
end

----------------------------------------------------------------------------
-- Flight HUD
----------------------------------------------------------------------------
local function buildFlight()
	flightFrame = make("Frame", {
		Name = "Flight",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = gui,
	})

	-- 0) Scanner layer (behind HUD panels, leaves center free for ring & blips)
	scannerLayer = make("Frame", {
		Name = "Scanner",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 0,
		Parent = flightFrame,
	})

	-- 1) Top-left Telemetry Status (Battery + Hull)
	local status = panel({
		Name = "Status",
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.fromOffset(276, 94),
		Parent = flightFrame,
	}, C.cyan, true)
	refs.statusPanel = status
	refs.statusStroke = status:FindFirstChildOfClass("UIStroke")

	-- Battery row
	refs.batIcon = buildBatteryIcon(status, UDim2.fromOffset(12, 13))
	label({
		Text = "BATTERY",
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(36, 9),
		Size = UDim2.fromOffset(86, 18),
		Parent = status,
	})
	refs.batDrainTag = label({
		Text = "BEAM",
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(126, 9),
		Size = UDim2.fromOffset(58, 18),
		Visible = false,
		Parent = status,
	})
	refs.batPct = label({
		Text = "100%",
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.new(1, -76, 0, 9),
		Size = UDim2.fromOffset(64, 18),
		Parent = status,
	})

	local batTrack = make("Frame", {
		Name = "BatteryTrack",
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Position = UDim2.fromOffset(12, 32),
		Size = UDim2.new(1, -24, 0, 14),
		Parent = status,
	}, {
		corner(4),
		stroke(C.cyan, 0.78, 1),
	})
	refs.batTrail = make("Frame", {
		Name = "Trail",
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		BackgroundTransparency = 0.65,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 2,
		Parent = batTrack,
	}, { corner(4) })
	refs.batFill = make("Frame", {
		Name = "Fill",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 3,
		Parent = batTrack,
	}, {
		corner(4),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(185, 210, 230)),
		}),
	})
	-- Subtle gauge notch ticks at 25%, 50%, 75%
	for _, frac in { 0.25, 0.5, 0.75 } do
		make("Frame", {
			BackgroundColor3 = C.panel,
			BackgroundTransparency = 0.35,
			BorderSizePixel = 0,
			Position = UDim2.fromScale(frac, 0),
			Size = UDim2.new(0, 1, 1, 0),
			ZIndex = 4,
			Parent = batTrack,
		})
	end

	-- Divider
	make("Frame", {
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.82,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(12, 54),
		Size = UDim2.new(1, -24, 0, 1),
		Parent = status,
	})

	-- Hull row
	buildHullIcon(status, UDim2.fromOffset(12, 66))
	label({
		Text = "HULL",
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(32, 64),
		Size = UDim2.fromOffset(52, 18),
		Parent = status,
	})
	refs.hull = make("Frame", {
		Name = "HullPips",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(88, 65),
		Size = UDim2.new(1, -148, 0, 16),
		Parent = status,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 5),
		}),
	})
	refs.hullReadout = label({
		Text = "3/3",
		TextSize = 16,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.new(1, -56, 0, 64),
		Size = UDim2.fromOffset(44, 18),
		Parent = status,
	})

	-- 2) Left Vertical Altimeter (ends at logical y=344 -> 224px at 0.65 scale, clear of thumbstick)
	local alt = panel({
		Name = "Altimeter",
		Position = UDim2.fromOffset(16, 114),
		Size = UDim2.fromOffset(188, 230),
		Parent = flightFrame,
	}, C.cyan, true)
	refs.altPanel = alt
	label({
		Text = "ALTITUDE",
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -24, 0, 18),
		Parent = alt,
	})
	refs.altKm = label({
		Text = "0.0 km",
		TextSize = 21,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(12, 26),
		Size = UDim2.new(1, -24, 0, 24),
		Parent = alt,
	})
	refs.altZone = label({
		Text = "LOW SKY",
		Font = FONT,
		TextSize = 16,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(12, 50),
		Size = UDim2.new(1, -24, 0, 18),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = alt,
	})
	make("Frame", {
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.82,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(12, 72),
		Size = UDim2.new(1, -24, 0, 1),
		Parent = alt,
	})
	refs.altTrack = make("Frame", {
		Name = "Track",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 80),
		Size = UDim2.new(1, -26, 1, -90),
		Parent = alt,
	})

	-- 3) Bottom Cargo Bay Dock: centred, or shifted into the free room between the left panels and
	-- RECALL / BEAM (layoutCargo)
	local cargoPanel = panel({
		Name = "CargoBay",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -CARGO_BOTTOM),
		Size = UDim2.fromOffset(0, CARGO_PANEL_H),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = flightFrame,
	}, C.cyan, false)
	refs.cargoPanel = cargoPanel
	local cargoContent = make("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(0, CARGO_PANEL_H),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = cargoPanel,
	}, {
		make("UIPadding", {
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
		}),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 12),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	local cargoMeta = make("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(86, 40),
		LayoutOrder = 1,
		Parent = cargoContent,
	})
	buildCargoIcon(cargoMeta, UDim2.fromOffset(0, 2))
	label({
		Text = "CARGO",
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.fromOffset(66, 18),
		Parent = cargoMeta,
	})
	refs.cargoCount = label({
		Text = "0 / 5",
		TextSize = 16,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.fromOffset(86, 18),
		Parent = cargoMeta,
	})

	make("Frame", {
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.78,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(1, 30),
		LayoutOrder = 2,
		Parent = cargoContent,
	})

	refs.cargo = make("Frame", {
		Name = "Slots",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 32),
		LayoutOrder = 3,
		Parent = cargoContent,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 7),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	-- 4) Zone Banner (top-center, below warning banner)
	bannerFrame = make("CanvasGroup", {
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 58),
		Size = UDim2.fromOffset(480, 76),
		BackgroundTransparency = 1,
		GroupTransparency = 1,
		ZIndex = 10, -- over every other flight HUD element (#429 B2)
		Parent = flightFrame,
	})
	-- a near-opaque backing (#429 B2): the banner must read over any sky art (ISS, nebula, flare)
	local bannerBg = make("Frame", {
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Parent = bannerFrame,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.14, 0.04),
			NumberSequenceKeypoint.new(0.86, 0.04),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bannerBg,
	})
	local bannerTopLine = make("Frame", {
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 2),
		Parent = bannerFrame,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.2, 0),
			NumberSequenceKeypoint.new(0.8, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bannerTopLine,
	})
	local bannerBotLine = make("Frame", {
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 1, -2),
		Size = UDim2.new(1, 0, 0, 2),
		Parent = bannerFrame,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0.35),
			NumberSequenceKeypoint.new(0.75, 0.35),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bannerBotLine,
	})
	label({
		Text = "ENTERING SECTOR",
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 20),
		Parent = bannerFrame,
	})
	refs.bannerName = label({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 32,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 0, 40),
		TextStrokeTransparency = 0.3,
		Parent = bannerFrame,
	})

	-- 5) Bottom-Right Recall button (>= 44px even at 0.65 mobile UIScale -> 68px logical)
	local recall = button({
		Name = "Recall",
		Text = "",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -12),
		Size = UDim2.fromOffset(172, 68),
		BackgroundTransparency = 0.14,
		Parent = flightFrame,
	}, C.panel, C.cyan)
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(C.panelTop, C.panelBot),
		Parent = recall,
	})
	addTopSheen(recall, C.cyan, 2)
	label({
		Text = "TO BASE",
		Font = FONT_BODY,
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.fromOffset(104, 18),
		Parent = recall,
	})
	label({
		Text = "RECALL",
		Font = FONT_HEAVY,
		TextSize = 20,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(14, 30),
		Size = UDim2.fromOffset(104, 24),
		Parent = recall,
	})
	-- Keycap badge (R)
	local keycap = make("Frame", {
		Name = "Keycap",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(32, 32),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Parent = recall,
	}, {
		corner(6),
		stroke(C.cyan, 0.35, 1.4),
		aspect(1),
	})
	label({
		Text = "R",
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Parent = keycap,
	})
	refs.recall = recall

	-- Touch-only Beam button above Recall
	local beam = button({
		Name = "Beam",
		Text = "BEAM",
		Font = FONT_HEAVY,
		TextSize = 18,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -92),
		Size = UDim2.fromOffset(104, 104),
		Visible = false,
		TextColor3 = C.fg,
		BackgroundTransparency = 0.28,
		Parent = flightFrame,
	}, C.cyanDim, C.cyan)
	local beamCorner = beam:FindFirstChildOfClass("UICorner")
	if beamCorner then
		beamCorner.CornerRadius = UDim.new(1, 0)
	end
	aspect(1).Parent = beam
	-- Inner target ring
	make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.82, 0.82),
		BackgroundTransparency = 1,
		Parent = beam,
	}, {
		make("UICorner", { CornerRadius = UDim.new(1, 0) }),
		stroke(C.cyan, 0.45, 1.5),
	})
	refs.beam = beam
end

----------------------------------------------------------------------------
-- Top-Center Warning Banner (Stage 3 hazards + info alerts)
----------------------------------------------------------------------------
local MIN_BADGE_SCREEN_TEXT = 11
local WARN_BADGE_BASE_TEXT = 16
local WARN_BADGE_BASE_SIZE = 24
local WARN_BADGE_BASE_RADIUS = 5

local function applyWarnBadgeScale()
	local badge = refs.warnBadge :: Frame?
	local badgeLabel = refs.warnBadgeLabel :: TextLabel?
	local badgeCorner = refs.warnBadgeCorner :: UICorner?
	if not (badge and badgeLabel and badgeCorner) then
		return
	end
	local sc = if hudScale and hudScale.Scale > 0 then hudScale.Scale else 1
	local textSize = if sc < 1
		then math.max(WARN_BADGE_BASE_TEXT, math.ceil(MIN_BADGE_SCREEN_TEXT / math.max(sc, 0.25)))
		else WARN_BADGE_BASE_TEXT
	badgeLabel.TextSize = textSize
	local sz = if textSize > WARN_BADGE_BASE_TEXT
		then math.max(WARN_BADGE_BASE_SIZE, textSize + 8)
		else WARN_BADGE_BASE_SIZE
	badge.Size = UDim2.fromOffset(sz, sz)
	local radius = if sz > WARN_BADGE_BASE_SIZE
		then math.ceil(sz * WARN_BADGE_BASE_RADIUS / WARN_BADGE_BASE_SIZE)
		else WARN_BADGE_BASE_RADIUS
	badgeCorner.CornerRadius = UDim.new(0, radius)
end

local function buildWarning()
	warningFrame = make("CanvasGroup", {
		Name = "Warning",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromOffset(0, 42),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.12,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		Visible = false,
		ZIndex = 15,
		Parent = gui,
	})
	corner(8).Parent = warningFrame
	refs.warnStroke = stroke(C.cyan, 0.2, 1.8)
	refs.warnStroke.Parent = warningFrame
	make("UIPadding", {
		PaddingLeft = UDim.new(0, 14),
		PaddingRight = UDim.new(0, 16),
		Parent = warningFrame,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = warningFrame,
	})
	local badgeCorner: UICorner = make("UICorner", { CornerRadius = UDim.new(0, WARN_BADGE_BASE_RADIUS) })
	local badge = make("Frame", {
		Name = "Badge",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(WARN_BADGE_BASE_SIZE, WARN_BADGE_BASE_SIZE),
		LayoutOrder = 1,
		Parent = warningFrame,
	}, {
		badgeCorner :: Instance,
		aspect(1),
	})
	local badgeLabel = label({
		Text = "!",
		Font = FONT_HEAVY,
		TextSize = WARN_BADGE_BASE_TEXT,
		TextColor3 = C.cyanDark,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Parent = badge,
	})
	refs.warnBadge = badge
	refs.warnBadgeLabel = badgeLabel
	refs.warnBadgeCorner = badgeCorner
	applyWarnBadgeScale()
	refs.warnText = label({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.fg,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		LayoutOrder = 2,
		Parent = warningFrame,
	})
end

----------------------------------------------------------------------------
-- Base Screen & Mission Debrief Results
----------------------------------------------------------------------------
local function buildBase()
	baseFrame = make("Frame", {
		Name = "Base",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	})

	local wallet = panel({
		Name = "Wallet",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 12),
		Size = UDim2.fromOffset(272, 88),
		Parent = baseFrame,
	}, C.cyan, true)
	refs.wallet = wallet
	label({
		Text = "WALLET",
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(1, -28, 0, 18),
		Parent = wallet,
	})
	refs.coins = label({
		Text = "0 coins",
		Font = FONT_HEAVY,
		TextSize = 22,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(14, 30),
		Size = UDim2.new(1, -28, 0, 26),
		Parent = wallet,
	})
	-- the line grows once essence shows: shrink to fit instead of overflowing the card
	do
		local coinsLabel = refs.coins :: TextLabel
		coinsLabel.TextScaled = true
		local fit = Instance.new("UITextSizeConstraint")
		fit.MaxTextSize = 22
		fit.Parent = coinsLabel
	end
	refs.owned = label({
		Text = "0 creatures caught",
		Font = FONT_BODY,
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(14, 58),
		Size = UDim2.new(1, -28, 0, 20),
		Parent = wallet,
	})

	-- Keep exact path HUD.Base.Launch (>= 44px even at 0.65 mobile UIScale -> 70px logical)
	local launchBtn = button({
		Name = "Launch",
		Text = "LAUNCH",
		Font = FONT_HEAVY,
		TextSize = 24,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -48),
		Size = UDim2.fromOffset(264, 70),
		TextColor3 = C.cyanDark,
		Parent = baseFrame,
	}, C.cyan, Color3.fromRGB(165, 238, 255))
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(205, 232, 245)),
		Parent = launchBtn,
	})
	refs.launch = launchBtn
	refs.launchStroke = launchBtn:FindFirstChildOfClass("UIStroke")

	local subBg = make("Frame", {
		Name = "LaunchSub",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromOffset(248, 28),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Parent = baseFrame,
	}, {
		corner(6),
		stroke(C.cyan, 0.72, 1),
	})
	refs.launchSubFrame = subBg
	refs.launchSub = label({
		Text = "CHAPTER 1  ·  EARTH",
		Font = FONT,
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Parent = subBg,
	})

	-- Stage 9 #337: chapter picker above LAUNCH, shown only once Stats.maxChapter >= 2.
	-- One tab per open chapter (44 px tall: a finger-sized target on phones).
	local picker = make("Frame", {
		Name = "ChapterPicker",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -126),
		Size = UDim2.fromOffset(264, 44),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = baseFrame,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	refs.chapterPicker = picker
	local tabs: { TextButton } = {}
	for i = 1, #Chapters.list do
		local tab = button({
			Name = "Chapter" .. i,
			LayoutOrder = i,
			Text = "CH " .. i,
			Font = FONT_HEAVY,
			TextSize = 16,
			Size = UDim2.fromOffset(84, 44),
			TextColor3 = C.muted,
			Parent = picker,
		}, C.panel, C.cyan)
		local function pick()
			if i <= Stats.maxChapter(DataController.get()) then
				launchPick = i
				refreshChapterPicker()
			end
		end
		tab.Activated:Connect(pick)
		-- 44 logical is 28 px at the phone scale: a 44 px pad, grown upwards (LAUNCH sits just below)
		PanelLayout.padHit(tab, pick, nil, "up")
		tabs[i] = tab
	end
	refs.chapterTabs = tabs
end

-- Syncs the picker with the save: visible only with 2+ open chapters, the pick clamped to them.
function refreshChapterPicker()
	local picker = refs.chapterPicker :: Frame?
	local tabs = refs.chapterTabs :: { TextButton }?
	if not picker or not tabs then
		return
	end
	local unlocked = Stats.maxChapter(DataController.get())
	launchPick = math.clamp(launchPick, 1, unlocked)
	picker.Visible = unlocked >= 2 and not launchHidden and not pickerLocked
	for i, tab in tabs do
		local open = i <= unlocked
		local sel = i == launchPick
		tab.Visible = open
		tab.BackgroundColor3 = if sel then C.cyan else C.panel
		tab.TextColor3 = if sel then C.cyanDark else C.muted
	end
	local ch = Chapters.list[launchPick]
	local sub = refs.launchSub :: TextLabel?
	if sub and ch then
		sub.Text = string.format("CHAPTER %d  ·  %s", launchPick, string.upper(ch.name))
	end
end

-- Windows about the launch and the sky, not money (and the Propulsion Tech unlock show): the wallet hides under them (#443). Shops,
-- Welcome Back and every other window keep it (it draws under the panels, UiLayers).
-- The Observatory's reason is ModalState.stationReason(ObservatoryController's STATION_ID).
local WALLET_HIDING_REASONS: { [string]: boolean } = {
	launchConsole = true,
	techUnlock = true,
	[ModalState.stationReason("Observatory")] = true,
}

-- The wallet follows the open reasons, not just "covered": the Launch Console can open while a
-- shop is already up (covered stays true), so this runs on every reason change.
local function applyWallet()
	local wallet = refs.wallet :: GuiObject?
	if not wallet then
		return
	end
	local hide = false
	for _, reason in ModalState.reasons() do
		if WALLET_HIDING_REASONS[reason] then
			hide = true
			break
		end
	end
	wallet.Visible = not hide
end

-- Hide LAUNCH, its chapter line and the chapter picker while any window covers the base
-- (ModalState, phone test 2026-12-03 K2). The wallet: applyWallet above.
local function applyCovered(hidden: boolean)
	launchHidden = hidden
	for _, key in { "launch", "launchSubFrame" } do
		local g = refs[key] :: GuiObject?
		if g then
			g.Visible = not hidden
		end
	end
	refreshChapterPicker()
end

-- Hide the chapter picker while a launch is under way (ExpeditionController: from LAUNCH until
-- the player is back at base), so the tabs don't sit over the launch show.
function HUDController.setPickerLocked(locked: boolean)
	pickerLocked = locked
	refreshChapterPicker()
end

-- The ONE launch chapter choice (phone test E3): the HUD tabs and the Launch Console both read
-- and set it, so the console never launches a different chapter than the HUD shows.
function HUDController.setLaunchChapter(ch: number)
	launchPick = math.floor(ch)
	refreshChapterPicker() -- clamps to the open chapters
end

-- The chapter the LAUNCH button should launch (the server checks it against maxChapter again).
function HUDController.launchChapter(): number
	return math.clamp(launchPick, 1, Stats.maxChapter(DataController.get()))
end

local function buildResults()
	resultsFrame = make("Frame", {
		Name = "Results",
		BackgroundColor3 = Color3.fromRGB(6, 10, 20),
		BackgroundTransparency = 0.35,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		Visible = false,
		ZIndex = 20,
		Parent = gui,
	})

	local card = panel({
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(468, 432),
		BackgroundTransparency = 0.08,
		ZIndex = 21,
		Parent = resultsFrame,
	}, C.cyan, true)
	refs.resultsCard = card

	label({
		Text = "MISSION DEBRIEF",
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 14),
		Size = UDim2.new(1, 0, 0, 18),
		ZIndex = 22,
		Parent = card,
	})
	refs.resTitle = label({
		Text = "Drone recovered",
		Font = FONT_HEAVY,
		TextSize = 24,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(16, 34),
		Size = UDim2.new(1, -32, 0, 30),
		ZIndex = 22,
		Parent = card,
	})
	make("Frame", {
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.78,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(24, 70),
		Size = UDim2.new(1, -48, 0, 1),
		ZIndex = 22,
		Parent = card,
	})

	refs.resList = make("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(24, 80),
		Size = UDim2.new(1, -48, 1, -236),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 22,
		Parent = card,
	}, {
		make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
	})

	local totalBox = make("Frame", {
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 24, 1, -148),
		Size = UDim2.new(1, -48, 0, 50),
		ZIndex = 22,
		Parent = card,
	}, {
		corner(6),
		stroke(C.cyan, 0.78, 1),
	})
	refs.resTotal = label({
		Text = "",
		Font = FONT_BODY,
		TextSize = 16,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(10, 2),
		Size = UDim2.new(1, -20, 1, -4),
		ZIndex = 23,
		Parent = totalBox,
	})

	-- Keep exact path HUD.Results.Card.TextButton (>= 44px even at 0.65 mobile UIScale -> 70px logical)
	refs.resContinue = button({
		Text = "CONTINUE",
		Font = FONT_HEAVY,
		TextSize = 18,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.fromOffset(224, 70),
		TextColor3 = C.cyanDark,
		ZIndex = 22,
		Parent = card,
	}, C.cyan, Color3.fromRGB(165, 238, 255))
end

----------------------------------------------------------------------------
-- Flight HUD updates
----------------------------------------------------------------------------
local function rebuildAltimeter(chapter: number, maxAlt: number)
	local track = refs.altTrack :: Frame
	track:ClearAllChildren()
	local zones = Chapters.get(chapter).zones
	local top = zones[#zones].to
	local function yOf(a: number): number
		return 1 - math.clamp(a / top, 0, 1)
	end

	-- Recessed vertical bar backdrop
	make("Frame", {
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0, 10, 1, 0),
		Parent = track,
	}, { corner(4) })

	-- Layout constants in logical track pixels (Altimeter is 188x230, Track is -90 height = 140).
	-- UIScale scales the whole ScreenGui uniformly, so logical pixel clearances match on PC and phone.
	local TRACK_H = 140
	local LABEL_H = 18
	local LINE_H = 2
	local LINE_GAP = 1
	local CLEAR_GAP = 2
	local TAG_MIN_Y = -6 -- stays below the header divider (y = -8..-7 in track coords)
	local TAG_MAX_Y = TRACK_H - LABEL_H

	local limY = yOf(maxAlt)
	local limPx = limY * TRACK_H

	local function bandSpill(p: number, bandTop: number, bandBot: number): number
		return math.max(0, bandTop - p) + math.max(0, (p + LABEL_H) - bandBot)
	end

	type AltLayout = {
		tagOffset: number,
		labelTops: { number },
		cost: number,
	}

	local function solveLayout(tagOffset: number): AltLayout?
		local tagTop = limPx + tagOffset
		if tagTop < TAG_MIN_Y or tagTop > TAG_MAX_Y then
			return nil
		end
		local obsTop = math.min(limPx, tagTop)
		local obsBot = math.max(limPx + LINE_H, tagTop + LABEL_H)

		local labelTops: { number } = table.create(#zones, 0)
		local totalCost = if tagTop < 0 then -tagTop * 2 else 0

		for i, z in zones do
			local bandTop = yOf(z.to) * TRACK_H
			local bandBot = yOf(z.from) * TRACK_H
			local ideal = (bandTop + bandBot) * 0.5 - LABEL_H * 0.5
			local chosen = ideal

			if ideal + LABEL_H > obsTop - CLEAR_GAP and ideal < obsBot + CLEAR_GAP then
				local upPos = obsTop - CLEAR_GAP - LABEL_H
				local downPos = obsBot + CLEAR_GAP
				local upOk = upPos >= 0
				local downOk = downPos + LABEL_H <= TRACK_H

				if upOk and downOk then
					local upCost = bandSpill(upPos, bandTop, bandBot) * 10 + math.abs(upPos - ideal)
					local downCost = bandSpill(downPos, bandTop, bandBot) * 10 + math.abs(downPos - ideal)
					chosen = if upCost <= downCost then upPos else downPos
				elseif upOk then
					chosen = upPos
				elseif downOk then
					chosen = downPos
				else
					chosen = math.clamp(ideal, 0, TRACK_H - LABEL_H)
				end
			end

			labelTops[i] = chosen
			totalCost += bandSpill(chosen, bandTop, bandBot) * 10 + math.abs(chosen - ideal)
		end

		-- Penalize any overlap between adjacent zone labels (zones are ordered bottom-to-top).
		for i = #zones, 2, -1 do
			if labelTops[i] + LABEL_H + CLEAR_GAP > labelTops[i - 1] then
				totalCost += 1000
			end
		end

		return {
			tagOffset = tagOffset,
			labelTops = labelTops,
			cost = totalCost,
		}
	end

	local aboveLayout = solveLayout(-(LABEL_H + LINE_GAP))
	local belowLayout = solveLayout(LINE_H + LINE_GAP)
	local layout: AltLayout? = if aboveLayout and belowLayout
		then (if aboveLayout.cost <= belowLayout.cost then aboveLayout else belowLayout)
		else (aboveLayout or belowLayout)

	for i, z in zones do
		local col = ZONE_COLORS[z.id] or C.muted
		local yTop = yOf(z.to)
		local yBot = yOf(z.from)
		make("Frame", {
			BackgroundColor3 = col,
			BackgroundTransparency = 0.15,
			BorderSizePixel = 0,
			Position = UDim2.new(0, 1, yTop, 1),
			Size = UDim2.new(0, 8, yBot - yTop, -2),
			ZIndex = 2,
			Parent = track,
		}, { corner(3) })

		-- Zone boundary tick
		if i > 1 then
			make("Frame", {
				BackgroundColor3 = C.fg,
				BackgroundTransparency = 0.65,
				BorderSizePixel = 0,
				Position = UDim2.new(0, 10, yBot, 0),
				Size = UDim2.fromOffset(5, 1),
				ZIndex = 2,
				Parent = track,
			})
		end

		local labelPos = if layout
			then UDim2.fromOffset(18, math.floor(layout.labelTops[i] + 0.5))
			else UDim2.new(0, 18, yOf((z.from + z.to) / 2), -9)

		label({
			Text = z.name,
			Font = FONT_BODY,
			TextSize = 16,
			TextColor3 = C.fg,
			Position = labelPos,
			Size = UDim2.new(1, -18, 0, LABEL_H),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 2,
			Parent = track,
		})
	end

	-- Engine-limit horizontal line + compact tag
	make("Frame", {
		Name = "Limit",
		BackgroundColor3 = C.danger,
		BorderSizePixel = 0,
		Position = UDim2.new(0, -3, limY, 0),
		Size = UDim2.new(1, 3, 0, LINE_H),
		ZIndex = 4,
		Parent = track,
	})
	local tagOffset = if layout then layout.tagOffset else (LINE_H + LINE_GAP)
	label({
		Text = "MAX LIMIT",
		TextSize = 16,
		TextColor3 = C.danger,
		TextStrokeColor3 = C.panel,
		TextStrokeTransparency = 0.35,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.new(0, 0, limY, tagOffset),
		Size = UDim2.new(1, 0, 0, LABEL_H),
		ZIndex = 4,
		Parent = track,
	})

	-- Glowing drone altitude marker
	local marker = make("Frame", {
		Name = "Marker",
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromOffset(16, 4),
		ZIndex = 5,
		Parent = track,
	}, {
		corner(2),
		stroke(C.cyan, 0.1, 1.4),
	})
	refs.altMarker = marker
	refs.altYOf = yOf
end

local function setHull(n: number, max: number)
	local key = n * 100 + max
	if hullCount == key then
		return
	end
	hullCount = key

	local holder = refs.hull :: Frame
	if #hullPips ~= max then
		for _, p in hullPips do
			p:Destroy()
		end
		table.clear(hullPips)
		local pipW = math.clamp(math.floor((124 - (max - 1) * 5) / math.max(1, max)), 10, 28)
		for i = 1, max do
			local pip = make("Frame", {
				BackgroundColor3 = C.track,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(pipW, 12),
				LayoutOrder = i,
				Parent = holder,
			}, {
				corner(3),
				stroke(C.cyan, 0.65, 1),
			})
			table.insert(hullPips, pip)
		end
	end

	local fillCol = if n <= 1 then C.danger elseif n <= math.ceil(max / 2) and max > 2 then C.amber else C.cyan
	for i, pip in hullPips do
		local active = i <= n
		pip.BackgroundColor3 = if active then fillCol else C.track
		local st = pip:FindFirstChildOfClass("UIStroke")
		if st then
			st.Color = if active then fillCol else C.cyanDim
			st.Transparency = if active then 0.2 else 0.7
		end
	end
	(refs.hullReadout :: TextLabel).Text = string.format("%d/%d", n, max);
	(refs.hullReadout :: TextLabel).TextColor3 = if n <= 1 then C.danger else C.fg
end

local function paintCargoSlot(i: number, filled: Color3?)
	local slot = cargoSlots[i]
	local dot = cargoDots[i]
	local st = cargoStrokes[i]
	local big = math.max(4, math.floor(cargoSlot * 0.36))
	local small = math.max(3, math.floor(cargoSlot * 0.22))
	if filled then
		slot.BackgroundColor3 = filled
		st.Color = filled:Lerp(Color3.new(1, 1, 1), 0.45)
		st.Transparency = 0.1
		dot.Size = UDim2.fromOffset(big, big)
		dot.BackgroundColor3 = Color3.new(1, 1, 1)
		dot.BackgroundTransparency = 0.65
	else
		slot.BackgroundColor3 = C.track
		st.Color = C.cyanDim
		st.Transparency = 0.55
		dot.Size = UDim2.fromOffset(small, small)
		dot.BackgroundColor3 = C.cyanDim
		dot.BackgroundTransparency = 0.5
	end
end

-- The things the cargo bay must keep clear of: the left panels and RECALL / BEAM.
local function cargoObstacles(): { GuiObject }
	local list: { GuiObject } = {}
	for _, key in { "statusPanel", "altPanel", "recall", "beam" } do
		local o = refs[key]
		if o and o.Visible then
			table.insert(list, o)
		end
	end
	return list
end

-- Size the cargo bay to the room it has (phone test 2026-12-03, K4):
--   1. the free room is the bay's bottom band minus every obstacle that reaches into it
--      (measured from AbsolutePosition / AbsoluteSize, so it follows the real layout);
--   2. slots shrink from 28 to the smallest size that is still CARGO_MIN_PX on the real screen;
--   3. if even that is too wide, the slots turn into one row of thin slices (never two rows).
-- The bay stays centred when it fits, else it moves into the free room. Toasts sit above it.
local function layoutCargo()
	local holder = refs.cargo :: Frame?
	local bay = refs.cargoPanel :: Frame?
	if not (holder and bay and gui) then
		return
	end
	local scale = if hudScale then math.max(hudScale.Scale, 0.01) else 1
	local origin = gui.AbsolutePosition
	local screen = gui.AbsoluteSize / scale
	if screen.X < 1 or screen.Y < 1 then
		return
	end
	local bandBot = screen.Y - CARGO_BOTTOM
	local bandTop = bandBot - CARGO_PANEL_H
	local left, right = CARGO_EDGE, screen.X - CARGO_EDGE
	for _, o in cargoObstacles() do
		local p = (o.AbsolutePosition - origin) / scale
		local s = o.AbsoluteSize / scale
		if s.X > 0 and p.Y < bandBot and p.Y + s.Y > bandTop then
			if p.X + s.X / 2 < screen.X / 2 then
				left = math.max(left, p.X + s.X + CARGO_CLEAR)
			else
				right = math.min(right, p.X - CARGO_CLEAR)
			end
		end
	end
	local room = math.max(0, right - left - CARGO_FIXED)
	local n = math.max(cargoMax, 1)

	-- 2) the biggest slot that fits, down to CARGO_MIN_PX real pixels
	local minSlot = math.ceil(CARGO_MIN_PX / scale)
	local slot, pad = 0, 0
	for s = CARGO_SLOT, minSlot, -1 do
		local p = math.max(2, math.floor(s / 4))
		if n * s + (n - 1) * p <= room then
			slot, pad = s, p
			break
		end
	end

	local width: number
	if slot > 0 then
		cargoMode, cargoSlot = "slots", slot
		width = n * slot + (n - 1) * pad
		holder.Size = UDim2.fromOffset(0, slot + 4)
		for i, el in cargoSlots do
			el.Size = UDim2.fromOffset(slot, slot)
			cargoCorners[i].CornerRadius = UDim.new(0, math.max(3, math.floor(slot * 0.22)))
			cargoStrokes[i].Thickness = 1.3
		end
	else
		-- 3) one row of slices across the room
		cargoMode = "bar"
		pad = CARGO_BAR_GAP
		local w = math.max(2, math.floor((room - (n - 1) * pad) / n))
		width = n * w + (n - 1) * pad
		holder.Size = UDim2.fromOffset(0, CARGO_BAR_H + 4)
		for i, el in cargoSlots do
			el.Size = UDim2.fromOffset(w, CARGO_BAR_H)
			cargoCorners[i].CornerRadius = UDim.new(0, 3)
			cargoStrokes[i].Thickness = 0.8 -- thin borders: neighbouring slices stay apart
		end
	end
	local list = holder:FindFirstChildOfClass("UIListLayout")
	if list then
		list.Padding = UDim.new(0, pad)
	end
	for _, dot in cargoDots do
		dot.Visible = cargoMode == "slots"
	end

	-- centred when it fits, else pushed into the free room
	local total = CARGO_FIXED + width
	local cx = screen.X / 2
	if right - left >= total then
		cx = math.clamp(cx, left + total / 2, right - total / 2)
	else
		cx = left + total / 2
	end
	bay.AnchorPoint = Vector2.new(0.5, 1)
	bay.Position = UDim2.new(0, cx, 1, -CARGO_BOTTOM)
	for i in cargoSlots do
		paintCargoSlot(i, cargoColorsShown[i]) -- dot sizes follow the slot size
	end
end

-- Re-measure after the engine's layout pass: when the screen or the scale changes, RECALL's and the
-- panels' AbsolutePosition / AbsoluteSize only settle on the next frame. Triggers in one frame run once.
local cargoLayoutQueued = false
local function queueCargoLayout()
	if cargoLayoutQueued then
		return
	end
	cargoLayoutQueued = true
	task.defer(function()
		RunService.Heartbeat:Wait()
		cargoLayoutQueued = false
		layoutCargo()
	end)
end

function HUDController.setCargo(colors: { Color3 }, max: number)
	local holder = refs.cargo :: Frame
	if #cargoSlots ~= max then
		for _, s in cargoSlots do
			s:Destroy()
		end
		table.clear(cargoSlots)
		table.clear(cargoDots)
		table.clear(cargoStrokes)
		table.clear(cargoCorners)
		for i = 1, max do
			local cornerObj = corner(6) :: UICorner
			local slot = make("Frame", {
				Name = "Slot" .. tostring(i),
				BackgroundColor3 = C.track,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(CARGO_SLOT, CARGO_SLOT),
				LayoutOrder = i,
				Parent = holder,
			})
			cornerObj.Parent = slot
			local st = stroke(C.cyanDim, 0.55, 1.3) :: UIStroke
			st.Parent = slot
			local dot = make("Frame", {
				Name = "Core",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(6, 6),
				BackgroundColor3 = C.cyanDim,
				BackgroundTransparency = 0.5,
				BorderSizePixel = 0,
				Parent = slot,
			}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			make("UIScale", { Scale = 1, Parent = slot })
			table.insert(cargoSlots, slot)
			table.insert(cargoDots, dot)
			table.insert(cargoStrokes, st)
			table.insert(cargoCorners, cornerObj)
		end
		cargoMax = max
		layoutCargo()
	end

	cargoColorsShown = table.clone(colors)
	local count = #colors
	for i = 1, max do
		paintCargoSlot(i, colors[i])
		if colors[i] and i > lastCargoFilled then
			-- catch pop: the same in both modes (slot or slice)
			local sc = cargoSlots[i]:FindFirstChildOfClass("UIScale")
			if sc then
				sc.Scale = 1.55
				TweenService:Create(sc, POP, { Scale = 1 }):Play()
			end
		end
	end
	lastCargoFilled = count

	local countLbl = refs.cargoCount :: TextLabel
	countLbl.Text = string.format("%d / %d", count, max)
	countLbl.TextColor3 = if count >= max and max > 0 then C.amber else C.fg
end

function HUDController.updateFlight(state: any, t: number)
	local dt = if lastUpdateT > 0 then math.clamp(t - lastUpdateT, 0.001, 0.25) else 0.05
	lastUpdateT = t

	-- Smooth battery bar + trailing drain indicator
	local frac = if state.batteryMax > 0 then math.clamp(state.battery / state.batteryMax, 0, 1) else 0
	smoothBat += (frac - smoothBat) * (1 - math.exp(-14 * dt))
	if frac < trailBat then
		trailBat += (frac - trailBat) * (1 - math.exp(-2.6 * dt))
	else
		trailBat = frac
	end

	local fill = refs.batFill :: Frame
	local trail = refs.batTrail :: Frame
	fill.Size = UDim2.fromScale(math.clamp(smoothBat, 0, 1), 1)
	trail.Size = UDim2.fromScale(math.clamp(trailBat, 0, 1), 1)

	local pct = math.ceil(frac * 100)
	local pctLbl = refs.batPct :: TextLabel
	if pct ~= lastBatPct then
		lastBatPct = pct
		pctLbl.Text = string.format("%d%%", pct)
	end

	local beaming = state.beaming == true
	if beaming ~= lastBeaming then
		lastBeaming = beaming;
		(refs.batDrainTag :: TextLabel).Visible = beaming
	end

	-- Battery color states from Balance thresholds
	local lowThresh = Balance.battery.lowThreshold
	local critThresh = Balance.battery.criticalThreshold
	local batState = if frac < critThresh then "crit" elseif frac < lowThresh then "low" else "ok"
	local stStroke = refs.statusStroke :: UIStroke?

	if batState == "crit" then
		local pulse = 0.5 + 0.5 * math.sin(t * 11)
		local col = C.danger:Lerp(Color3.fromRGB(255, 165, 175), pulse * 0.45)
		fill.BackgroundColor3 = col
		pctLbl.TextColor3 = col
		if stStroke then
			stStroke.Color = C.danger
			stStroke.Transparency = 0.12 + 0.5 * (1 - pulse)
		end
	elseif batState == "low" then
		if lastBatState ~= "low" then
			fill.BackgroundColor3 = C.amber
			pctLbl.TextColor3 = C.amber
			if stStroke then
				stStroke.Color = C.amber
				stStroke.Transparency = 0.42
			end
		end
	elseif lastBatState ~= "ok" then
		fill.BackgroundColor3 = C.cyan
		pctLbl.TextColor3 = C.cyan
		if stStroke then
			stStroke.Color = C.cyan
			stStroke.Transparency = 0.58
		end
	end
	lastBatState = batState

	-- Optional hull sync if Stage 3 exposes hull on state
	if typeof(state.hull) == "number" and typeof(state.hullMax) == "number" then
		setHull(state.hull, state.hullMax)
	end

	-- Smooth altimeter marker + km readout
	local altY = math.max(0, state.y)
	smoothAltY += (altY - smoothAltY) * (1 - math.exp(-14 * dt))
	local yOf = refs.altYOf
	if yOf and refs.altMarker then
		(refs.altMarker :: Frame).Position = UDim2.fromScale(0, yOf(smoothAltY))
	end
	local km = Chapters.toKm(state.chapter, altY)
	local kmText = string.format("%.1f km", km)
	if kmText ~= lastKmText then
		lastKmText = kmText;
		(refs.altKm :: TextLabel).Text = kmText
	end
end

local function applyZoneLabel(zoneName: string)
	local lbl = refs.altZone :: TextLabel
	lbl.Text = string.upper(zoneName)
	local ch = Chapters.get(chapterId)
	local col = C.cyan
	for _, z in ch.zones do
		if z.name == zoneName then
			col = ZONE_COLORS[z.id] or C.cyan
			break
		end
	end
	lbl.TextColor3 = col
end

function HUDController.zoneBanner(zoneName: string)
	applyZoneLabel(zoneName);
	(refs.bannerName :: TextLabel).Text = string.upper(zoneName)
	bannerGen += 1
	local myGen = bannerGen
	bannerFrame.GroupTransparency = 1
	bannerFrame.Position = UDim2.new(0.5, 0, 0, 48)
	TweenService:Create(bannerFrame, FADE_IN, {
		GroupTransparency = 0,
		Position = UDim2.new(0.5, 0, 0, 58),
	}):Play()
	task.delay(2.4, function()
		if myGen ~= bannerGen then
			return
		end
		TweenService:Create(bannerFrame, TweenInfo.new(0.75, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			GroupTransparency = 1,
		}):Play()
	end)
end

function HUDController.setZoneName(zoneName: string)
	applyZoneLabel(zoneName)
end

function HUDController.warning(text: string, level: "info" | "danger")
	local isDanger = level == "danger"
	warningGen += 1
	local myGen = warningGen

	if warningPulseTween then
		warningPulseTween:Cancel()
		warningPulseTween = nil
	end
	if warningStrokeTween then
		warningStrokeTween:Cancel()
		warningStrokeTween = nil
	end

	local accent = if isDanger then C.danger else C.cyan
	local bg = if isDanger then C.dangerBg else C.panel
	local warnStroke = refs.warnStroke :: UIStroke
	local warnBadge = refs.warnBadge :: Frame
	local warnText = refs.warnText :: TextLabel

	warningFrame.BackgroundColor3 = bg
	warnStroke.Color = accent
	warnStroke.Transparency = 0.15
	warnBadge.BackgroundColor3 = accent
	warnText.Text = string.upper(text)
	warnText.TextColor3 = if isDanger then Color3.fromRGB(255, 224, 230) else C.fg

	warningFrame.Visible = true
	warningFrame.GroupTransparency = 1
	warningFrame.Position = UDim2.new(0.5, 0, 0, 4)
	TweenService:Create(warningFrame, FADE_IN, {
		GroupTransparency = 0,
		Position = UDim2.new(0.5, 0, 0, 12),
	}):Play()

	if isDanger then
		local pt = TweenService:Create(warningFrame, WARN_PULSE, {
			BackgroundColor3 = Color3.fromRGB(98, 18, 34),
		})
		warningPulseTween = pt
		pt:Play()
		local st = TweenService:Create(warnStroke, WARN_PULSE, {
			Transparency = 0.65,
		})
		warningStrokeTween = st
		st:Play()
	end

	task.delay(2.5, function()
		if myGen ~= warningGen then
			return
		end
		if warningPulseTween then
			warningPulseTween:Cancel()
			warningPulseTween = nil
		end
		if warningStrokeTween then
			warningStrokeTween:Cancel()
			warningStrokeTween = nil
		end
		local tw = TweenService:Create(warningFrame, FADE_OUT, { GroupTransparency = 1 })
		tw:Play()
		tw.Completed:Connect(function()
			if myGen == warningGen then
				warningFrame.Visible = false
			end
		end)
	end)
end

-- The tutorial card (own ScreenGui, same layer) sits above the cargo bay on a phone, right where the
-- toasts stack. While it is shown and in the way, the toast stack moves up to sit above it.
local TOAST_CARD_GAP = 8
local hookedCard: GuiObject? = nil
local layoutToasts: () -> ()

local function hookTutorialCard(): (GuiObject?, ScreenGui?)
	local tg = Players.LocalPlayer.PlayerGui:FindFirstChild("TutorialUI")
	local card = tg and tg:FindFirstChild("Card")
	if not (tg and tg:IsA("ScreenGui") and card and card:IsA("GuiObject")) then
		return nil, nil
	end
	if hookedCard ~= card then
		hookedCard = card
		card:GetPropertyChangedSignal("AbsolutePosition"):Connect(layoutToasts)
		card:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutToasts)
		card:GetPropertyChangedSignal("Visible"):Connect(layoutToasts)
		tg:GetPropertyChangedSignal("Enabled"):Connect(layoutToasts)
	end
	return card, tg
end

function layoutToasts()
	if not (toastHolder and gui) then
		return
	end
	local scale = hudScale and hudScale.Scale or 1
	if scale <= 0 then
		scale = 1
	end
	local offset = CARGO_BOTTOM + CARGO_PANEL_H + TOAST_CLEAR -- logical px above the screen bottom
	local card, tg = hookTutorialCard()
	if card and tg and tg.Enabled and card.Visible then
		local guiBottom = gui.AbsolutePosition.Y + gui.AbsoluteSize.Y
		local defTop = guiBottom - (offset + toastHolder.Size.Y.Offset) * scale
		local cardTop, cardBottom = card.AbsolutePosition.Y, card.AbsolutePosition.Y + card.AbsoluteSize.Y
		-- the card is in the toast band: stack the toasts above its top edge
		if cardBottom > defTop and cardTop < guiBottom - offset * scale then
			offset = math.max(offset, (guiBottom - cardTop + TOAST_CARD_GAP) / scale)
		end
	end
	toastHolder.Position = UDim2.new(0.5, 0, 1, -offset)
end

function HUDController.toast(text: string, color: Color3?, big: boolean?)
	layoutToasts()
	local accent = color or C.cyan
	local size = if big then 20 else 16
	local t = make("Frame", {
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(0, size + 18),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = toastHolder,
	}, {
		corner(8),
		stroke(accent, 0.45, 1.3),
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 16) }),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 9),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	make("Frame", {
		BackgroundColor3 = accent,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(3, size + 4),
		LayoutOrder = 1,
		Parent = t,
	}, { corner(2) })
	label({
		Text = text,
		Font = if big then FONT_HEAVY else FONT,
		TextSize = size,
		TextColor3 = accent:Lerp(C.fg, 0.22),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = 2,
		Parent = t,
	})
	local s = make("UIScale", { Scale = 0.65, Parent = t })
	TweenService:Create(s, POP, { Scale = 1 }):Play()
	task.delay(2.6, function()
		if t.Parent then
			TweenService:Create(s, FADE_OUT, { Scale = 0 }):Play()
			task.wait(0.45)
			if t.Parent then
				t:Destroy()
			end
		end
	end)
	-- Keep at most 4 toasts stacked
	local items = {}
	for _, c in toastHolder:GetChildren() do
		if c:IsA("Frame") then
			table.insert(items, c)
		end
	end
	if #items > 4 then
		items[1]:Destroy()
	end
end

----------------------------------------------------------------------------
-- Modes, fade, results
----------------------------------------------------------------------------
function HUDController.beginFlight(run: any)
	altMax = run.maxAltitude
	chapterId = run.chapter
	rebuildAltimeter(chapterId, altMax)
	hullCount = -1
	setHull(run.stats.armor, run.stats.armor)
	lastCargoFilled = 0
	HUDController.setCargo({}, run.stats.cargo)

	lastUpdateT = 0
	smoothBat = 1
	trailBat = 1
	smoothAltY = Balance.flight.deployAltitude
	lastBatState = "ok"
	lastBatPct = -1
	lastKmText = ""
	lastBeaming = false
	(refs.batFill :: Frame).Size = UDim2.fromScale(1, 1);
	(refs.batFill :: Frame).BackgroundColor3 = C.cyan;
	(refs.batTrail :: Frame).Size = UDim2.fromScale(1, 1);
	(refs.batPct :: TextLabel).Text = "100%"
	(refs.batPct :: TextLabel).TextColor3 = C.cyan;
	(refs.batDrainTag :: TextLabel).Visible = false
	local stStroke = refs.statusStroke :: UIStroke?
	if stStroke then
		stStroke.Color = C.cyan
		stStroke.Transparency = 0.58
	end
end

function HUDController.scannerLayer(): Frame
	return scannerLayer
end

function HUDController.setMode(m: string)
	flightFrame.Visible = m == "flight"
	baseFrame.Visible = m == "base"
	refs.beam.Visible = m == "flight" and InputController.hasTouchControls()
	if m == "flight" then
		queueCargoLayout() -- a resize may have happened while the flight HUD was hidden
	end
end

function HUDController.fade(to: number, duration: number)
	local tw = TweenService:Create(fadeFrame, TweenInfo.new(duration, Enum.EasingStyle.Quad), {
		BackgroundTransparency = 1 - to,
	})
	tw:Play()
	tw.Completed:Wait()
end

function HUDController.setLaunch(enabled: boolean, text: string)
	local b = refs.launch :: TextButton
	b.Text = text
	b.AutoButtonColor = enabled
	b.BackgroundColor3 = if enabled then C.cyan else C.disabled
	b.TextColor3 = if enabled then C.cyanDark else C.muted
	local st = refs.launchStroke :: UIStroke?
	if st then
		st.Color = if enabled then Color3.fromRGB(165, 238, 255) else C.cyanDim
		st.Transparency = if enabled then 0.25 else 0.72
	end
end

local function refreshWallet()
	local data = DataController.get()
	if not data then
		return
	end
	local coinsText = NumberFormat.coins(data.coins or 0)
	-- essence shows only once the Potion Brewery is unlocked (#265)
	if StationRules.unlocked(data, BreweryConfig.stationId) then
		coinsText ..= "  ·  " .. NumberFormat.short(data.essence or 0) .. " essence"
	end
	(refs.coins :: TextLabel).Text = coinsText
	-- lifetime catches (server-written), so selling a creature never lowers it
	local stats = data.stats
	local caught = if stats and typeof(stats.totalCatches) == "number" then stats.totalCatches else 0
	(refs.owned :: TextLabel).Text = NumberFormat.count(caught, "creature") .. " caught"
end

local RIFT_LIFT_TO = Color3.fromRGB(190, 200, 220) -- near-black rarity colours are lifted towards this
local RIFT_MIN_LUMA = 0.5 -- below this a rarity accent would vanish on the dark header bar
local RIFT_HEADER_TIME = 0.20
local RIFT_ROW_STEP = 0.12
local RIFT_ROW_POP_TIME = 0.18
local RIFT_HAUL_TIME = 0.80
local RIFT_SHINE_TIME = 0.35
local RIFT_TOTAL_MAX = 1.60
local RIFT_HAUL_MAX_START = RIFT_TOTAL_MAX - RIFT_HAUL_TIME - RIFT_SHINE_TIME - 0.01 -- 0.44 s -> finishes <= 1.59 s
local RIFT_HEADER_SLIDE = TweenInfo.new(RIFT_HEADER_TIME, Enum.EasingStyle.Cubic, Enum.EasingDirection.Out)
local RIFT_ROW_POP = TweenInfo.new(RIFT_ROW_POP_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local RIFT_SHINE_SWEEP = TweenInfo.new(RIFT_SHINE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
local RIFT_SHIMMER_SPEED = 0.28 -- gentle rainbow cycles per second on Glitched / Null-touched accent bars
local RIFT_SHIMMER_MODS: { [string]: boolean } = {
	Glitched = true,
	NullTouched = true,
}

local resultsTrove = Trove.new()

local function hasRiftShimmerMod(modifiers: { string }?): boolean
	if not modifiers then
		return false
	end
	for _, m in modifiers do
		if RIFT_SHIMMER_MODS[m] then
			return true
		end
	end
	return false
end

local function colorLuma(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end

-- keeps dark rift rarity colours (Abyssal navy, Null black, Hollow/Static dark end) visible on C.panel
local function liftRiftColor(c: Color3): Color3
	local l = colorLuma(c)
	if l >= RIFT_MIN_LUMA then
		return c
	end
	return c:Lerp(RIFT_LIFT_TO, (RIFT_MIN_LUMA - l) / (colorLuma(RIFT_LIFT_TO) - l))
end

-- results = server EndRun reply
function HUDController.showResults(
	results: any,
	onContinue: () -> (),
	rift: { tier: any, seconds: number, closedBy: string? }?
)
	resultsTrove:Clean()
	local alive = true
	resultsTrove:Add(function()
		alive = false
	end)
	local function trackTween(tw: Tween): Tween
		resultsTrove:Add(function()
			tw:Cancel()
			tw:Destroy()
		end)
		return tw
	end
	local list = refs.resList :: ScrollingFrame
	for _, c in list:GetChildren() do
		if not c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
	local exploded = results.exploded == true
	local kept = results.cargo or {}
	local lost = if exploded then results.lost or {} else {}
	local titleLbl = refs.resTitle :: TextLabel
	titleLbl.Text = if exploded then "EMERGENCY CAPSULE" elseif results.towed then "EMERGENCY TOW" else "DRONE RECOVERED"
	titleLbl.TextColor3 = if exploded or results.towed then C.amber else C.fg

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	local function note(text: string, color: Color3)
		label({
			Text = text,
			Font = FONT_BODY,
			TextSize = 16,
			TextColor3 = color,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, -6, 0, 26),
			LayoutOrder = nextOrder(),
			ZIndex = 23,
			Parent = list,
		})
	end

	type RiftRowAnim = { row: Frame, scale: UIScale }
	local riftRowAnims: { RiftRowAnim } = {}
	local shimmerGrads: { UIGradient } = {}

	-- One row per group of identical catches (creature + modifiers + size), rarest first.
	-- greyed = lost in the explosion; savedId = the capsule's guaranteed save (#66).
	local function addRows(items: { any }, greyed: boolean, savedId: number?, riftOnly: boolean?)
		local groups: { [string]: any } = {}
		local keys: { string } = {}
		for _, item in items do
			if riftOnly ~= nil and (Creatures.byId[item.creature].rift ~= nil) ~= riftOnly then
				continue
			end
			local key = item.creature .. "|" .. table.concat(item.modifiers or {}, ",") .. "|" .. tostring(item.size)
			if not groups[key] then
				groups[key] = { item = item, n = 0, value = 0, saved = false }
				table.insert(keys, key)
			end
			local g = groups[key]
			g.n += 1
			g.value += item.value
			if savedId ~= nil and item.spawnId == savedId then
				g.saved = true
			end
		end
		table.sort(keys, function(ka, kb)
			local ga, gb = groups[ka], groups[kb]
			local ra = Rarities.byId[Creatures.byId[ga.item.creature].rarity].rank
			local rb = Rarities.byId[Creatures.byId[gb.item.creature].rarity].rank
			return if ra ~= rb then ra > rb else ga.value > gb.value
		end)
		for _, key in keys do
			local g = groups[key]
			local def = Creatures.byId[g.item.creature]
			local rarity = Rarities.byId[def.rarity]
			local isRiftRow = riftOnly == true and rift ~= nil
			local row: Frame
			if isRiftRow then
				-- fixed-height slot so UIListLayout never jumps while rift rows pop in one by one
				local rowSlot = make("Frame", {
					Name = "RiftRowSlot",
					BackgroundTransparency = 1,
					Size = UDim2.new(1, -6, 0, 34),
					LayoutOrder = nextOrder(),
					ZIndex = 23,
					Parent = list,
				})
				row = make("Frame", {
					Name = "RiftRow",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(1, 1),
					BackgroundColor3 = C.inset,
					BackgroundTransparency = if greyed then 0.6 else 0.3,
					BorderSizePixel = 0,
					Visible = false,
					ZIndex = 23,
					Parent = rowSlot,
				}, { corner(6) })
				local rowScale: UIScale = make("UIScale", { Scale = 1.08, Parent = row })
				table.insert(riftRowAnims, { row = row, scale = rowScale })
			else
				row = make("Frame", {
					BackgroundColor3 = C.inset,
					BackgroundTransparency = if greyed then 0.6 else 0.3,
					BorderSizePixel = 0,
					Size = UDim2.new(1, -6, 0, 34),
					LayoutOrder = nextOrder(),
					ZIndex = 23,
					Parent = list,
				}, { corner(6) })
			end
			if g.saved then
				stroke(C.amber, 0.15, 2).Parent = row
			end
			local shimmer = rift ~= nil and not greyed and hasRiftShimmerMod(g.item.modifiers)
			if isRiftRow and rift then
				local rr = Rarities.byId[rift.tier.rarity]
				local riftAccent: Frame = make("Frame", {
					Name = "RiftAccent",
					BackgroundColor3 = if shimmer then Color3.new(1, 1, 1) elseif rr then rr.color else C.cyan,
					BorderSizePixel = 0,
					Position = UDim2.fromOffset(0, 0),
					Size = UDim2.new(0, 3, 1, 0),
					ZIndex = 25,
					Parent = row,
				}, { corner(2) })
				if shimmer then
					local grad: UIGradient = make("UIGradient", {
						Rotation = 90,
						Parent = riftAccent,
					})
					table.insert(shimmerGrads, grad)
				end
			end
			local rarityAccent: Frame = make("Frame", {
				BackgroundColor3 = if greyed
					then C.disabled
					elseif shimmer and not isRiftRow then Color3.new(1, 1, 1)
					else rarity.color,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(4, 5),
				Size = UDim2.new(0, 3, 1, -10),
				ZIndex = 24,
				Parent = row,
			}, { corner(2) })
			if shimmer and not isRiftRow then
				local grad: UIGradient = make("UIGradient", {
					Rotation = 90,
					Parent = rarityAccent,
				})
				table.insert(shimmerGrads, grad)
			end
			local tags = {}
			for _, m in g.item.modifiers or {} do
				local mod = Modifiers.byId[m]
				table.insert(tags, mod and mod.name or m)
			end
			if g.item.size and g.item.size ~= "Normal" then
				table.insert(tags, g.item.size)
			end
			local name = string.format("%d× %s", g.n, def.name)
			if #tags > 0 then
				name ..= "  [" .. table.concat(tags, ", ") .. "]"
			end
			label({
				Text = name,
				TextSize = 16,
				TextColor3 = if greyed then C.muted else RarityText.color(rarity),
				TextTransparency = if greyed then 0.35 else 0,
				Position = UDim2.fromOffset(14, 0),
				Size = UDim2.new(0.72, -14, 1, 0),
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 24,
				Parent = row,
			})
			label({
				Text = if g.saved then "SAVED!" elseif greyed then "LOST" else NumberFormat.short(g.value),
				Font = if g.saved then FONT_HEAVY else FONT,
				TextSize = 16,
				TextColor3 = if greyed then C.muted else C.amber,
				TextTransparency = if greyed then 0.35 else 0,
				TextXAlignment = Enum.TextXAlignment.Right,
				Position = UDim2.fromScale(0.72, 0),
				Size = UDim2.new(0.28, -10, 1, 0),
				ZIndex = 24,
				Parent = row,
			})
		end
	end

	if exploded and #kept + #lost > 0 then
		note(string.format("Recovered %d of %d creatures", #kept, #kept + #lost), C.fg)
	end
	if #kept == 0 and not rift then
		note(
			if exploded and #lost == 0 then "The capsule made it home safe" else "No creatures caught this run",
			C.muted
		)
	end
	local savedId = if exploded then tonumber(results.saved) else nil
	local view: RiftDebriefView.View? = nil
	if rift then
		local catches: { any } = {}
		for _, item in kept do
			local def = Creatures.byId[item.creature]
			table.insert(catches, {
				creatureId = item.creature,
				name = def.name,
				rarity = def.rarity,
				value = item.value,
			})
		end
		view = RiftDebriefView.build(catches, rift.tier, rift.seconds, function(id: any): boolean
			local def = Creatures.byId[id]
			return def ~= nil and def.rift ~= nil
		end, rift.closedBy)
	end
	if view then
		local rarity = Rarities.byId[(rift :: any).tier.rarity]
		local c1 = liftRiftColor(if rarity then rarity.color else C.cyan)
		local c2 = liftRiftColor(if rarity and rarity.color2 then rarity.color2 else c1)
		local riftColors = ColorSequence.new(c1, c2)
		-- inset box inside a transparent slot so the outer border stroke is never clipped by resList
		local headerSlot = make("Frame", {
			Name = "RiftHeaderSlot",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -6, 0, 34),
			LayoutOrder = nextOrder(),
			ZIndex = 23,
			Parent = list,
		})
		local box: Frame = make("Frame", {
			Name = "RiftHeader",
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			Position = UDim2.new(-0.6, 2, 0, 2),
			Size = UDim2.new(1, -4, 1, -4),
			ZIndex = 23,
			Parent = headerSlot,
		}, { corner(6) })
		local border = stroke(Color3.new(1, 1, 1), 0.15, 1.8)
		make("UIGradient", {
			Rotation = 0,
			Color = riftColors,
			Parent = border,
		})
		border.Parent = box
		make("Frame", {
			Name = "Accent",
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(5, 5),
			Size = UDim2.new(0, 4, 1, -10),
			ZIndex = 24,
			Parent = box,
		}, {
			corner(2),
			make("UIGradient", {
				Rotation = 90,
				Color = riftColors,
			}),
		})
		label({
			Text = view.header,
			Font = FONT_HEAVY,
			TextSize = 16,
			TextColor3 = C.fg,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(14, 0),
			Size = UDim2.new(1, -28, 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 24,
			Parent = box,
		})
		trackTween(TweenService:Create(box, RIFT_HEADER_SLIDE, {
			Position = UDim2.fromOffset(2, 2),
		})):Play()

		if view.empty then
			note(view.emptyText or "", if view.ejected then C.amber else C.muted)
		elseif view.ejectedText then
			note(view.ejectedText, C.amber)
		end
		addRows(kept, false, savedId, true)

		local rowCount = #riftRowAnims
		local rowStep = RIFT_ROW_STEP
		if rowCount > 1 then
			rowStep = math.min(RIFT_ROW_STEP, (RIFT_TOTAL_MAX - RIFT_ROW_POP_TIME - RIFT_HEADER_TIME) / (rowCount - 1))
		end
		for i, entry in riftRowAnims do
			local delayAt = RIFT_HEADER_TIME + (i - 1) * rowStep
			resultsTrove:Add(task.delay(delayAt, function()
				if not alive then
					return
				end
				entry.row.Visible = true
				entry.scale.Scale = 1.08
				trackTween(TweenService:Create(entry.scale, RIFT_ROW_POP, { Scale = 1 })):Play()
			end))
		end

		if not view.empty then
			local haulFrame = make("Frame", {
				Name = "RiftHaul",
				BackgroundTransparency = 1,
				ClipsDescendants = true,
				Size = UDim2.new(1, -6, 0, 26),
				LayoutOrder = nextOrder(),
				ZIndex = 23,
				Parent = list,
			})
			local haulLabel = label({
				Name = "Label",
				Text = "Rift haul: 0",
				Font = FONT,
				TextSize = 16,
				TextColor3 = C.amber,
				TextXAlignment = Enum.TextXAlignment.Center,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 23,
				Parent = haulFrame,
			})
			-- soft shine overlay kept at 35% max opacity (<= 40% photosensitivity cap)
			local shine: Frame = make("Frame", {
				Name = "Shine",
				BackgroundColor3 = Color3.fromRGB(255, 244, 200),
				BackgroundTransparency = 0.65,
				BorderSizePixel = 0,
				Size = UDim2.fromScale(1, 1),
				Visible = false,
				Active = false,
				ZIndex = 24,
				Parent = haulFrame,
			}, { corner(6) })
			local shineGrad: UIGradient = make("UIGradient", {
				Rotation = 20,
				Offset = Vector2.new(-1.1, 0),
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.32, 1),
					NumberSequenceKeypoint.new(0.5, 0),
					NumberSequenceKeypoint.new(0.68, 1),
					NumberSequenceKeypoint.new(1, 1),
				}),
				Parent = shine,
			})

			local riftTotal: number = if typeof(view.riftTotal) == "number" then view.riftTotal else 0
			local finalText: string = if typeof(view.riftTotalText) == "string"
				then view.riftTotalText
				else "Rift haul: " .. NumberFormat.short(riftTotal)
			local haulDelay = math.min(RIFT_HEADER_TIME + rowCount * rowStep, RIFT_HAUL_MAX_START)

			local function playShine()
				if not alive then
					return
				end
				shine.Visible = true
				shineGrad.Offset = Vector2.new(-1.1, 0)
				local tw = trackTween(TweenService:Create(shineGrad, RIFT_SHINE_SWEEP, {
					Offset = Vector2.new(1.1, 0),
				}))
				resultsTrove:Connect(tw.Completed, function()
					if alive then
						shine.Visible = false
					end
				end)
				tw:Play()
			end

			resultsTrove:Add(task.delay(haulDelay, function()
				if not alive then
					return
				end
				if riftTotal <= 0 then
					haulLabel.Text = finalText
					playShine()
					return
				end
				local startAt = os.clock()
				local countConn: RBXScriptConnection? = nil
				countConn = resultsTrove:Connect(RunService.RenderStepped, function()
					if not alive then
						return
					end
					local alpha = math.clamp((os.clock() - startAt) / RIFT_HAUL_TIME, 0, 1)
					if alpha >= 1 then
						haulLabel.Text = finalText
						if countConn then
							countConn:Disconnect()
							countConn = nil
						end
						playShine()
					else
						local eased = 1 - (1 - alpha) * (1 - alpha)
						haulLabel.Text = "Rift haul: " .. NumberFormat.short(math.floor(riftTotal * eased))
					end
				end)
			end))
		end
		addRows(kept, false, savedId, false)

		if #shimmerGrads > 0 then
			local shimmerStart = os.clock()
			local function paintShimmer(t: number)
				for idx, grad in shimmerGrads do
					local h = (t * RIFT_SHIMMER_SPEED + (idx - 1) * 0.17) % 1
					grad.Color = ColorSequence.new({
						ColorSequenceKeypoint.new(0, Color3.fromHSV(h, 0.58, 0.96)),
						ColorSequenceKeypoint.new(0.5, Color3.fromHSV((h + 0.18) % 1, 0.58, 0.96)),
						ColorSequenceKeypoint.new(1, Color3.fromHSV((h + 0.36) % 1, 0.58, 0.96)),
					})
				end
			end
			paintShimmer(0)
			resultsTrove:Connect(RunService.RenderStepped, function()
				if not alive then
					return
				end
				paintShimmer(os.clock() - shimmerStart)
			end)
		end
	else
		addRows(kept, false, savedId)
	end
	if #lost > 0 then
		note("Lost in the explosion", C.muted)
		addRows(lost, true, nil)
	end

	local total = results.total or 0
	local fee = results.fee or 0
	(refs.resTotal :: TextLabel).Text = if exploded
		then string.format("Base value: %s. Upgrade your Hull to survive more hits!", NumberFormat.short(total))
		elseif results.towed and fee > 0 then string.format(
			"Emergency Tow fee: %s coins. You keep every creature. Base value: %s",
			NumberFormat.short(fee),
			NumberFormat.short(total)
		)
		elseif results.towed then string.format(
			"The Emergency Tow was free this time. You keep every creature. Base value: %s",
			NumberFormat.short(total)
		)
		elseif #kept == 0 then "Hold the beam on a creature until it's pulled in."
		else string.format(
			"Base value: %s. Your creatures are now at the base. The Market may pay more with your boosts.",
			NumberFormat.short(total)
		)

	resultsFrame.Visible = true
	local card = refs.resultsCard :: Frame
	local s = card:FindFirstChildOfClass("UIScale") or make("UIScale", { Parent = card })
	s.Scale = 0.78
	trackTween(TweenService:Create(s, POP, { Scale = 1 })):Play()

	-- the debrief is a window: the left menu column and LAUNCH hide under it (one window at a time)
	ModalState.cover("results")
	local closed = false
	resultsTrove:Connect((refs.resContinue :: TextButton).Activated, function()
		if closed then
			return
		end
		closed = true
		resultsTrove:Clean()
		resultsFrame.Visible = false
		ModalState.uncover("results")
		onContinue()
	end)
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
function HUDController.init()
	gui = make("ScreenGui", {
		Name = "HUD",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Hud,
	})

	-- Global scale: keeps layout identical on PC (16:9) and landscape phones,
	-- while keeping touch targets >= 44px at minimum scale (0.65).
	local uiScale = make("UIScale", { Parent = gui })
	local function rescale()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local vp = cam.ViewportSize
		uiScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
	end
	rescale()
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	hudScale = uiScale

	buildFlight()
	buildWarning()
	buildBase()
	buildResults()

	toastHolder = make("Frame", {
		Name = "Toasts",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		-- stacks upward from just above the cargo bay, so a message never covers it
		Position = UDim2.new(0.5, 0, 1, -(CARGO_BOTTOM + CARGO_PANEL_H + TOAST_CLEAR)),
		Size = UDim2.fromOffset(620, 180),
		Parent = gui,
	}, {
		make("UIListLayout", {
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	-- the cargo bay re-measures its room when the screen, the scale or an obstacle changes (BEAM sits
	-- above the bay's band today; it is watched in case the layout moves)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(queueCargoLayout)
	uiScale:GetPropertyChangedSignal("Scale"):Connect(queueCargoLayout)
	uiScale:GetPropertyChangedSignal("Scale"):Connect(applyWarnBadgeScale)
	for _, key in { "statusPanel", "altPanel", "recall", "beam" } do
		local o = refs[key] :: GuiObject?
		if o then
			o:GetPropertyChangedSignal("AbsolutePosition"):Connect(queueCargoLayout)
			o:GetPropertyChangedSignal("AbsoluteSize"):Connect(queueCargoLayout)
			o:GetPropertyChangedSignal("Visible"):Connect(queueCargoLayout)
		end
	end

	-- Keep exact path HUD.Fade
	fadeFrame = make("Frame", {
		Name = "Fade",
		BackgroundColor3 = Color3.fromRGB(8, 13, 24),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 50,
		Parent = gui,
	})

	gui.Parent = player:WaitForChild("PlayerGui")

	InputController.bindButton("Launch", refs.launch)
	ModalState.Changed:Connect(applyCovered)
	applyCovered(ModalState.isCovered())
	ModalState.ReasonsChanged:Connect(applyWallet)
	applyWallet()
	InputController.bindButton("Recall", refs.recall)
	InputController.bindButton("Beam", refs.beam)

	DataController.Loaded:Connect(function()
		refreshWallet()
		refreshChapterPicker()
	end)
	DataController.Changed:Connect(function(key)
		if key == "coins" or key == "creatures" or key == "essence" or key == "stats" then
			refreshWallet()
		elseif key == "rocket" then
			refreshChapterPicker()
		end
	end)
	refreshWallet()
	refreshChapterPicker()
	HUDController.setMode("base")
end

return HUDController
