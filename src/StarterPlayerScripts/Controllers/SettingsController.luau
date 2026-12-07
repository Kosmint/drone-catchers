--!strict
-- SettingsController: base-screen gear button & Mission Control settings panel
-- for musicVolume, sfxVolume, shake and launchAlerts (Stage 3 #139, Stage 5 #215).
-- Owns its own ScreenGui; never edits HUDController or AudioController.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Net = require(Shared.Net)
local Trove = require(Shared.Util.Trove)
local DataController = require(script.Parent.DataController)
local FlightController = require(script.Parent.FlightController)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local SettingsController = {}

-- Mission Control palette (matches HUDController)
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	disabled = Color3.fromRGB(36, 49, 74),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack

local CODE_MESSAGES: { [any]: string } = {
	bad = "That doesn't look like a code.",
	unknown = "Code not found.",
	expired = "That code has expired.",
	used = "You already used this code.",
	slow_down = "Too many tries. Wait a minute.",
}

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local TOGGLE_TWEEN = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local DEBOUNCE_SECONDS = 0.25

type SettingKey = "musicVolume" | "sfxVolume" | "shake" | "launchAlerts"
type SliderKey = "musicVolume" | "sfxVolume"
type ProfileSettings = { musicVolume: number, sfxVolume: number, shake: boolean, launchAlerts: boolean }

type SliderWidgets = {
	key: SliderKey,
	track: Frame,
	fill: Frame,
	knob: Frame,
	valueLabel: TextLabel,
}

type ToggleWidgets = {
	pill: Frame,
	knob: Frame,
	text: TextLabel,
	stroke: UIStroke,
}

type DebounceState = {
	lastSentAt: number,
	lastSentValue: any,
	pending: any,
	timer: thread?,
	seq: number,
}

local guiTrove: any = nil
local lifecycleTrove: any = nil

local gearBtn: TextButton? = nil
local gearIcon: Frame? = nil
local overlayFrame: Frame? = nil
local cardScale: UIScale? = nil
local sliders: { [string]: SliderWidgets } = {}
local shakeToggle: ToggleWidgets? = nil
local launchAlertsToggle: ToggleWidgets? = nil

local panelOpen = false
local wasInFlight: boolean? = nil
local activeSlider: SliderWidgets? = nil
local activeInput: InputObject? = nil

local localValues: ProfileSettings = {
	musicVolume = 0.5,
	sfxVolume = 0.8,
	shake = true,
	launchAlerts = true,
}

local debounce: { [string]: DebounceState } = {
	musicVolume = { lastSentAt = 0, lastSentValue = nil, pending = nil, timer = nil, seq = 0 },
	sfxVolume = { lastSentAt = 0, lastSentValue = nil, pending = nil, timer = nil, seq = 0 },
	shake = { lastSentAt = 0, lastSentValue = nil, pending = nil, timer = nil, seq = 0 },
	launchAlerts = { lastSentAt = 0, lastSentValue = nil, pending = nil, timer = nil, seq = 0 },
}

local function getSliderValue(key: SliderKey): number
	if key == "musicVolume" then
		return localValues.musicVolume
	end
	return localValues.sfxVolume
end

local function setSliderValue(key: SliderKey, v: number)
	if key == "musicVolume" then
		localValues.musicVolume = v
	else
		localValues.sfxVolume = v
	end
end

----------------------------------------------------------------------------
-- UI primitives (Mission Control style)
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

local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function roundCorner(): Instance
	return make("UICorner", { CornerRadius = UDim.new(0.5, 0) })
end

local function stroke(color: Color3, transp: number, thickness: number?): UIStroke
	return make("UIStroke", {
		Color = color,
		Transparency = transp,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function addTopSheen(parent: Instance, color: Color3, zIndex: number)
	local bar = make("Frame", {
		Name = "AccentLine",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 0, 2),
		ZIndex = zIndex,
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
end

local function addCornerTicks(parent: Instance, color: Color3, zIndex: number)
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
end

local function makeLabel(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

-- Crisp geometric gear icon (no external image asset needed)
local function buildGearIcon(parent: Instance): Frame
	local holder: Frame = make("Frame", {
		Name = "GearIcon",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(34, 34),
		ZIndex = 3,
		Parent = parent,
	})
	for _, rot in { 0, 45, 90, 135 } do
		make("Frame", {
			BackgroundColor3 = C.cyan,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(7, 32),
			Rotation = rot,
			ZIndex = 3,
			Parent = holder,
		}, { corner(2) })
	end
	make("Frame", {
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(22, 22),
		ZIndex = 4,
		Parent = holder,
	}, { roundCorner() })
	make("Frame", {
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(10, 10),
		ZIndex = 5,
		Parent = holder,
	}, { roundCorner() })
	return holder
end

----------------------------------------------------------------------------
-- State -> UI rendering
----------------------------------------------------------------------------
local function renderSlider(key: SliderKey, val: number)
	local s = sliders[key]
	if not s then
		return
	end
	local clamped = math.clamp(val, 0, 1)
	s.fill.Size = UDim2.fromScale(clamped, 1)
	s.knob.Position = UDim2.fromScale(clamped, 0.5)
	s.valueLabel.Text = string.format("%d%%", math.round(clamped * 100))
end

local function renderToggle(widgets: ToggleWidgets?, enabled: boolean, animate: boolean)
	if not widgets then
		return
	end
	local pillColor = if enabled then C.cyan else C.disabled
	local strokeColor = if enabled then Color3.fromRGB(165, 238, 255) else C.muted
	local knobPos = if enabled then UDim2.new(1, -20, 0.5, 0) else UDim2.new(0, 20, 0.5, 0)
	local knobColor = if enabled then C.fg else C.muted
	widgets.text.Text = if enabled then "ON" else "OFF"
	widgets.text.TextColor3 = if enabled then C.cyanDark else C.muted
	widgets.text.TextXAlignment = if enabled then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
	widgets.stroke.Color = strokeColor

	if animate then
		TweenService:Create(widgets.pill, TOGGLE_TWEEN, { BackgroundColor3 = pillColor }):Play()
		TweenService:Create(widgets.knob, TOGGLE_TWEEN, { Position = knobPos, BackgroundColor3 = knobColor }):Play()
	else
		widgets.pill.BackgroundColor3 = pillColor
		widgets.knob.Position = knobPos
		widgets.knob.BackgroundColor3 = knobColor
	end
end

local function readProfileSettings(): ProfileSettings
	local data = DataController.get()
	local s = if data then data.settings else nil
	local musicVol = if s and typeof(s.musicVolume) == "number" then math.clamp(s.musicVolume, 0, 1) else 0.5
	local sfxVol = if s and typeof(s.sfxVolume) == "number" then math.clamp(s.sfxVolume, 0, 1) else 0.8
	local shakeOn = if s and typeof(s.shake) == "boolean" then s.shake else true
	local alertsOn = if s and typeof(s.launchAlerts) == "boolean" then s.launchAlerts else true
	return { musicVolume = musicVol, sfxVolume = sfxVol, shake = shakeOn, launchAlerts = alertsOn }
end

local function syncFromProfile(forceAll: boolean)
	local prof = readProfileSettings()
	local draggingKey: SliderKey? = if activeSlider then activeSlider.key else nil
	if forceAll or draggingKey ~= "musicVolume" then
		localValues.musicVolume = prof.musicVolume
		renderSlider("musicVolume", prof.musicVolume)
	end
	if forceAll or draggingKey ~= "sfxVolume" then
		localValues.sfxVolume = prof.sfxVolume
		renderSlider("sfxVolume", prof.sfxVolume)
	end
	localValues.shake = prof.shake
	renderToggle(shakeToggle, prof.shake, false)
	localValues.launchAlerts = prof.launchAlerts
	renderToggle(launchAlertsToggle, prof.launchAlerts, false)
end

----------------------------------------------------------------------------
-- Debounced server updates + rollback on failure
----------------------------------------------------------------------------
local function sendNow(key: SettingKey, value: any)
	local st = debounce[key]
	if st.timer then
		pcall(task.cancel, st.timer)
		st.timer = nil
	end
	st.pending = nil
	st.lastSentAt = os.clock()
	st.lastSentValue = value
	st.seq += 1
	local mySeq = st.seq

	task.spawn(function()
		local ok, res = pcall(Net.invoke, "UpdateSetting", key, value)
		if st.seq ~= mySeq then
			return
		end
		local accepted = ok and typeof(res) == "table" and (res :: any).ok == true
		if not accepted then
			syncFromProfile(true)
		end
	end)
end

local function queueSetting(key: SettingKey, value: any, immediate: boolean)
	local st = debounce[key]
	if immediate then
		sendNow(key, value)
		return
	end
	local elapsed = os.clock() - st.lastSentAt
	if elapsed >= DEBOUNCE_SECONDS then
		sendNow(key, value)
		return
	end
	st.pending = value
	if not st.timer then
		local delaySec = math.max(0.01, DEBOUNCE_SECONDS - elapsed)
		st.timer = task.delay(delaySec, function()
			st.timer = nil
			if st.pending ~= nil then
				local toSend = st.pending
				st.pending = nil
				sendNow(key, toSend)
			end
		end)
	end
end

local function flushSlider(key: SliderKey)
	local st = debounce[key]
	local currentVal = getSliderValue(key)
	if st.pending ~= nil or st.lastSentValue ~= currentVal then
		sendNow(key, currentVal)
	end
end

----------------------------------------------------------------------------
-- Open / Close panel
----------------------------------------------------------------------------
local function setPanelOpen(open: boolean)
	if open and FlightController.state.active then
		open = false
	end
	panelOpen = open
	local overlay = overlayFrame
	if not overlay then
		return
	end
	if open then
		ModalState.cover("settings")
	else
		ModalState.uncover("settings")
	end
	if not open then
		if activeSlider then
			flushSlider(activeSlider.key)
			activeSlider = nil
			activeInput = nil
		end
		overlay.Visible = false
		return
	end
	syncFromProfile(true)
	overlay.Visible = true
	local cs = cardScale
	if cs then
		cs.Scale = 0.86
		TweenService:Create(cs, POP, { Scale = 1 }):Play()
	end
end

----------------------------------------------------------------------------
-- Slider interaction
----------------------------------------------------------------------------
local function updateSliderFromX(slider: SliderWidgets, screenX: number)
	local track = slider.track
	local width = math.max(1, track.AbsoluteSize.X)
	local raw = math.clamp((screenX - track.AbsolutePosition.X) / width, 0, 1)
	local rounded = math.round(raw * 100) / 100
	if getSliderValue(slider.key) ~= rounded then
		setSliderValue(slider.key, rounded)
		renderSlider(slider.key, rounded)
		queueSetting(slider.key, rounded, false)
	end
end

local function buildSliderRow(parent: Instance, key: SliderKey, title: string, yOffset: number)
	local row = make("Frame", {
		Name = key .. "Row",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, yOffset),
		Size = UDim2.new(1, -48, 0, 72),
		ZIndex = 12,
		Parent = parent,
	})
	makeLabel({
		Text = title,
		Font = FONT,
		TextSize = 18,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.7, 0, 0, 22),
		ZIndex = 12,
		Parent = row,
	})
	local valLbl = makeLabel({
		Name = "Value",
		Text = "70%",
		Font = FONT_HEAVY,
		TextSize = 18,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.fromScale(0.7, 0),
		Size = UDim2.new(0.3, 0, 0, 22),
		ZIndex = 12,
		Parent = row,
	})

	-- Tall transparent hit target (>= 44 px even at 0.65 mobile UIScale)
	local hitArea: TextButton = make("TextButton", {
		Name = "SliderHit",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(1, 0, 0, 56),
		ZIndex = 13,
		Parent = row,
	})

	local track: Frame = make("Frame", {
		Name = "Track",
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Size = UDim2.new(1, -24, 0, 10),
		ZIndex = 4,
		Parent = hitArea,
	}, {
		corner(5),
		stroke(C.cyan, 0.72, 1),
	})

	local fill: Frame = make("Frame", {
		Name = "Fill",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0.7, 1),
		ZIndex = 5,
		Parent = track,
	}, { corner(5) })

	local knob: Frame = make("Frame", {
		Name = "Knob",
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.7, 0.5),
		Size = UDim2.fromOffset(26, 26),
		ZIndex = 6,
		Parent = track,
	}, {
		roundCorner(),
		stroke(C.cyan, 0.05, 2.5),
	})

	local widgets: SliderWidgets = {
		key = key,
		track = track,
		fill = fill,
		knob = knob,
		valueLabel = valLbl,
	}
	sliders[key] = widgets

	guiTrove:Connect(hitArea.InputBegan, function(input: InputObject)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			activeSlider = widgets
			activeInput = input
			updateSliderFromX(widgets, input.Position.X)
		end
	end)
end

local function buildToggleRow(
	parent: Instance,
	rowName: string,
	buttonName: string,
	title: string,
	yOffset: number,
	onToggle: () -> ()
): ToggleWidgets
	local row = make("Frame", {
		Name = rowName,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, yOffset),
		Size = UDim2.new(1, -48, 0, 52),
		ZIndex = 12,
		Parent = parent,
	})
	makeLabel({
		Text = title,
		Font = FONT,
		TextSize = 18,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromScale(0.6, 1),
		ZIndex = 12,
		Parent = row,
	})

	-- Hit button is 52px tall (pill 40px inside); card must fit 546 logical px on phone
	local hit: TextButton = make("TextButton", {
		Name = buttonName,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(120, 52),
		ZIndex = 13,
		Parent = row,
	})
	local pill: Frame = make("Frame", {
		Name = "Pill",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(112, 40),
		ZIndex = 13,
		Parent = hit,
	}, { roundCorner() })
	local pillStroke = stroke(Color3.fromRGB(165, 238, 255), 0.3, 1.5)
	pillStroke.Parent = pill

	local pillKnob: Frame = make("Frame", {
		Name = "Knob",
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -20, 0.5, 0),
		Size = UDim2.fromOffset(30, 30),
		ZIndex = 15,
		Parent = pill,
	}, { roundCorner() })

	local pillText = makeLabel({
		Name = "State",
		Text = "ON",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.cyanDark,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -28, 1, 0),
		ZIndex = 14,
		Parent = pill,
	})

	guiTrove:Connect(hit.Activated, onToggle)

	return {
		pill = pill,
		knob = pillKnob,
		text = pillText,
		stroke = pillStroke,
	}
end

----------------------------------------------------------------------------
-- Build ScreenGui (cleanly rebuildable)
----------------------------------------------------------------------------
local function buildGui()
	if guiTrove then
		guiTrove:Clean()
	end
	guiTrove = Trove.new()
	sliders = {}
	shakeToggle = nil
	launchAlertsToggle = nil
	activeSlider = nil
	activeInput = nil

	local gui: ScreenGui = make("ScreenGui", {
		Name = "Settings",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.HudMenus,
	})
	guiTrove:Add(gui)

	-- the panel scale rule + safe area (PanelLayout, phone test K3)
	PanelLayout.bindScale(gui, guiTrove)

	-- Round gear button (top-left, >= 44 px at 0.65 mobile UIScale -> 70 px logical)
	local gear: TextButton = make("TextButton", {
		Name = "GearButton",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.fromOffset(70, 70),
		ZIndex = 2,
		Parent = gui,
	}, {
		roundCorner(),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.35, 1.8),
	})
	local gearScale: UIScale = make("UIScale", { Scale = 1, Parent = gear })
	gearIcon = buildGearIcon(gear)
	gearBtn = gear

	guiTrove:Connect(gear.MouseButton1Down, function()
		gearScale.Scale = 0.92
		TweenService:Create(gearScale, POP, { Scale = 1 }):Play()
	end)
	guiTrove:Connect(gear.Activated, function()
		local icon = gearIcon
		if icon then
			TweenService:Create(icon, TOGGLE_TWEEN, { Rotation = icon.Rotation + 45 }):Play()
		end
		setPanelOpen(not panelOpen)
	end)

	-- Modal overlay
	local overlay: Frame = make("Frame", {
		Name = "Overlay",
		BackgroundColor3 = Color3.fromRGB(6, 10, 20),
		BackgroundTransparency = 0.42,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 10,
		Parent = gui,
	})
	overlayFrame = overlay

	make("TextButton", {
		Name = "Backdrop",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 10,
		Parent = overlay,
	})
	PanelClose.bind(guiTrove, function()
		setPanelOpen(false)
	end)

	-- Mission Control settings card
	local card: Frame = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 484),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.06,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 11,
		Parent = overlay,
	}, {
		corner(10),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.45, 1.5),
	})
	addTopSheen(card, C.cyan, 12)
	addCornerTicks(card, C.cyan, 12)
	cardScale = make("UIScale", { Scale = 1, Parent = card })

	makeLabel({
		Text = "AUDIO & DISPLAY",
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 14),
		Size = UDim2.new(1, 0, 0, 16),
		ZIndex = 12,
		Parent = card,
	})
	makeLabel({
		Text = "SETTINGS",
		Font = FONT_HEAVY,
		TextSize = 24,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 28),
		ZIndex = 12,
		Parent = card,
	})
	make("Frame", {
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.78,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(24, 68),
		Size = UDim2.new(1, -48, 0, 1),
		ZIndex = 12,
		Parent = card,
	})

	-- Sliders
	buildSliderRow(card, "musicVolume", "Music", 76)
	buildSliderRow(card, "sfxVolume", "Effects", 148)

	-- Screen Shake toggle row
	shakeToggle = buildToggleRow(card, "ShakeRow", "ShakeToggle", "Screen Shake", 224, function()
		local nextVal = not localValues.shake
		localValues.shake = nextVal
		renderToggle(shakeToggle, nextVal, true)
		queueSetting("shake", nextVal, true)
	end)

	-- Launch Alerts toggle row (persisted in profile settings, #215)
	launchAlertsToggle = buildToggleRow(card, "LaunchAlertsRow", "LaunchAlertsToggle", "Launch Alerts", 278, function()
		local nextVal = not localValues.launchAlerts
		localValues.launchAlerts = nextVal
		renderToggle(launchAlertsToggle, nextVal, true)
		queueSetting("launchAlerts", nextVal, true)
	end)

	-- Codes box: type a code, the server answers (RedeemCode); nothing is granted client-side
	local codeBox: TextBox = make("TextBox", {
		Name = "CodeBox",
		Text = "",
		PlaceholderText = "ENTER CODE",
		PlaceholderColor3 = C.muted,
		TextColor3 = C.fg,
		Font = FONT,
		TextSize = 18,
		ClearTextOnFocus = false,
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(24, 336),
		Size = UDim2.new(1, -168, 0, 44),
		ZIndex = 12,
		Parent = card,
	}, { corner(8), stroke(C.cyan, 0.7, 1) })
	local redeemBtn: TextButton = make("TextButton", {
		Name = "Redeem",
		Text = "REDEEM",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.cyanDark,
		BackgroundColor3 = C.cyan,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 336),
		Size = UDim2.fromOffset(112, 44),
		ZIndex = 12,
		Parent = card,
	}, { corner(8) })
	local codeMsg: TextLabel = makeLabel({
		Name = "CodeMessage",
		Text = "",
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(24, 384),
		Size = UDim2.new(1, -48, 0, 18),
		ZIndex = 12,
		Parent = card,
	})
	local redeeming = false
	local function redeem()
		local code = codeBox.Text
		if redeeming or code == "" then
			return
		end
		redeeming = true
		codeMsg.TextColor3 = C.muted
		codeMsg.Text = "Checking..."
		local ok, res = pcall(Net.invoke, "RedeemCode", code)
		redeeming = false
		local reply: any = if ok and type(res) == "table" then res else nil
		if reply and reply.ok == true then
			codeMsg.TextColor3 = Color3.fromRGB(102, 212, 156)
			codeMsg.Text = "Code redeemed! Reward added."
			codeBox.Text = ""
			return
		end
		local reason = if reply then reply.reason else nil
		codeMsg.TextColor3 = Color3.fromRGB(255, 120, 120)
		codeMsg.Text = CODE_MESSAGES[reason] or "Something went wrong. Try again."
	end
	guiTrove:Connect(redeemBtn.Activated, redeem)
	guiTrove:Connect(codeBox.FocusLost, function(enterPressed: boolean)
		if enterPressed then
			redeem()
		end
	end)

	-- Close button (>= 44px even at 0.65 mobile UIScale -> 68px logical)
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		Text = "CLOSE",
		Font = FONT_HEAVY,
		TextSize = 18,
		TextColor3 = C.cyanDark,
		BackgroundColor3 = C.cyan,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.fromOffset(204, 68),
		ZIndex = 12,
		Parent = card,
	}, {
		corner(8),
		stroke(Color3.fromRGB(165, 238, 255), 0.3, 1.5),
	})
	local closeScale: UIScale = make("UIScale", { Scale = 1, Parent = closeBtn })
	guiTrove:Connect(closeBtn.MouseButton1Down, function()
		closeScale.Scale = 0.94
		TweenService:Create(closeScale, POP, { Scale = 1 }):Play()
	end)
	guiTrove:Connect(closeBtn.Activated, function()
		setPanelOpen(false)
	end)

	-- Global drag & release tracking for sliders (mouse + touch)
	guiTrove:Connect(UserInputService.InputChanged, function(input: InputObject)
		local slider = activeSlider
		if not slider then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input == activeInput then
			updateSliderFromX(slider, input.Position.X)
		end
	end)
	guiTrove:Connect(UserInputService.InputEnded, function(input: InputObject)
		local slider = activeSlider
		if not slider then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input == activeInput then
			local key: SliderKey = slider.key
			activeSlider = nil
			activeInput = nil
			flushSlider(key)
		end
	end)

	gui.Parent = player:WaitForChild("PlayerGui")
	syncFromProfile(true)

	-- Match current flight state immediately
	local inFlight = FlightController.state.active
	wasInFlight = inFlight
	gear.Visible = not inFlight
	if inFlight then
		setPanelOpen(false)
	end
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
local function updateVisibility()
	local inFlight = FlightController.state.active
	local gear = gearBtn
	if gear then
		-- the left menu column hides under any open window, its own included: one window at a
		-- time, and nothing clickable left over a window's backdrop (UI overlap check)
		gear.Visible = not inFlight and not ModalState.isCovered()
	end
	if inFlight == wasInFlight then
		return
	end
	wasInFlight = inFlight
	if inFlight and panelOpen then
		setPanelOpen(false)
	end
end

function SettingsController.init()
	if lifecycleTrove then
		lifecycleTrove:Clean()
	end
	lifecycleTrove = Trove.new()

	buildGui()

	lifecycleTrove:Connect(DataController.Loaded, function()
		syncFromProfile(true)
	end)
	lifecycleTrove:Connect(DataController.Changed, function(key: string)
		if key == "settings" then
			syncFromProfile(false)
		end
	end)
end

function SettingsController.launchAlertsEnabled(): boolean
	return localValues.launchAlerts
end

function SettingsController.start()
	if not lifecycleTrove then
		lifecycleTrove = Trove.new()
	end
	lifecycleTrove:Connect(RunService.Heartbeat, updateVisibility)
end

return SettingsController
