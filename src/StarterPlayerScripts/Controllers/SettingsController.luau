--!strict
-- SettingsController: base-screen gear button & Mission Control settings panel
-- for musicVolume, sfxVolume, shake and launchAlerts (Stage 3 #139, Stage 5 #215).
-- Owns its own ScreenGui; never edits HUDController or AudioController.

local GroupService = game:GetService("GroupService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Social = require(Shared.Config.Social)
local PanelClose = require(Shared.Util.PanelClose)
local PurchaseNotice = require(Shared.PurchaseNotice)
local Stage10View = require(Shared.Stage10View)
local Net = require(Shared.Net)
local Trove = require(Shared.Util.Trove)
local DataController = require(script.Parent.DataController)
local FlightController = require(script.Parent.FlightController)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local PurchaseNoticeController = require(script.Parent.PurchaseNoticeController)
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
local GROUP_RETRY_SECONDS = 15
local GROUP_JOIN_TEXT = "Join the Droners group: +5% luck and a free Luck Potion."
local GROUP_MEMBER_TEXT = "Droners member: +5% luck"
local GROUP_LAG_TEXT = "Joined! Your gift arrives soon."
local GROUP_PENDING_TEXT = "Join request pending."
local GROUP_NONE_TEXT = "Not joined yet."
local GROUP_GREEN = Color3.fromRGB(102, 212, 156)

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

local CARD_W = 420
local CARD_H = 510
local CARD_MARGIN = PanelLayout.MARGIN

local guiTrove: any = nil
local lifecycleTrove: any = nil

local settingsGui: ScreenGui? = nil
local gearBtn: TextButton? = nil
local gearIcon: Frame? = nil
local overlayFrame: Frame? = nil
local cardScale: UIScale? = nil
local cardPopTween: Tween? = nil
local sliders: { [string]: SliderWidgets } = {}
local shakeToggle: ToggleWidgets? = nil
local launchAlertsToggle: ToggleWidgets? = nil
local groupRow: Frame? = nil
local groupText: TextLabel? = nil
local groupStatus: TextLabel? = nil
local joinGroupBtn: TextButton? = nil

local panelOpen = false
local wasInFlight: boolean? = nil
local activeSlider: SliderWidgets? = nil
local activeInput: InputObject? = nil
local groupConfirmedMember = false
local groupBusy = false
local groupStatusText = ""
local groupStatusColor: Color3 = C.muted
local groupRetryTimer: thread? = nil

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

local function cancelGroupRetry()
	if groupRetryTimer then
		pcall(task.cancel, groupRetryTimer)
		groupRetryTimer = nil
	end
end

local function isGroupMember(): boolean
	return player:GetAttribute("GroupMember") == true or groupConfirmedMember
end

local function renderGroupRow()
	local row = groupRow
	local label = groupText
	local status = groupStatus
	local btn = joinGroupBtn
	if not (row and label and status and btn) then
		return
	end
	if Social.group.id == 0 then
		row.Visible = false
		return
	end
	row.Visible = true
	if isGroupMember() then
		btn.Visible = false
		status.Visible = false
		label.Position = UDim2.fromOffset(12, 4)
		label.Size = UDim2.new(1, -24, 1, -8)
		label.Text = GROUP_MEMBER_TEXT
		label.TextColor3 = GROUP_GREEN
		label.TextXAlignment = Enum.TextXAlignment.Center
		return
	end

	btn.Visible = true
	btn.Active = not groupBusy
	btn.AutoButtonColor = not groupBusy
	btn.BackgroundColor3 = if groupBusy then C.disabled else C.cyan
	btn.TextColor3 = if groupBusy then C.muted else C.cyanDark
	btn.Text = if groupBusy then "..." else "JOIN"

	label.Text = GROUP_JOIN_TEXT
	label.TextColor3 = C.fg
	label.TextXAlignment = Enum.TextXAlignment.Left
	if groupStatusText ~= "" then
		label.Position = UDim2.fromOffset(10, 4)
		label.Size = UDim2.new(1, -116, 0, 32)
		status.Text = groupStatusText
		status.TextColor3 = groupStatusColor
		status.Visible = true
	else
		label.Position = UDim2.fromOffset(10, 4)
		label.Size = UDim2.new(1, -116, 1, -8)
		status.Visible = false
	end
end

local function checkGroupOnServer(allowRetry: boolean)
	local ok, res = pcall(Net.invoke, "CheckGroupReward")
	local reply: any = if ok and type(res) == "table" then res else nil
	if reply and reply.ok == true and reply.member == true then
		groupConfirmedMember = true
		groupStatusText = ""
		cancelGroupRetry()
		renderGroupRow()
		return
	end
	-- Server's membership cache can lag right after joining: show a reassuring line and retry once.
	groupStatusText = GROUP_LAG_TEXT
	groupStatusColor = C.cyan
	renderGroupRow()
	if allowRetry then
		cancelGroupRetry()
		groupRetryTimer = task.delay(GROUP_RETRY_SECONDS, function()
			groupRetryTimer = nil
			if not isGroupMember() then
				checkGroupOnServer(false)
			end
		end)
	end
end

local function onJoinGroupActivated()
	if groupBusy or isGroupMember() or Social.group.id == 0 then
		return
	end
	groupBusy = true
	groupStatusText = ""
	renderGroupRow()

	local ok, status = pcall(function()
		return GroupService:PromptJoinAsync(Social.group.id)
	end)
	if not ok then
		groupBusy = false
		renderGroupRow()
		return
	end

	if status == Enum.GroupMembershipStatus.Joined or status == Enum.GroupMembershipStatus.AlreadyMember then
		groupStatusText = "Checking..."
		groupStatusColor = C.muted
		renderGroupRow()
		checkGroupOnServer(true)
		groupBusy = false
		renderGroupRow()
		return
	end

	if status == Enum.GroupMembershipStatus.JoinRequestPending then
		groupStatusText = GROUP_PENDING_TEXT
		groupStatusColor = C.muted
	elseif status == Enum.GroupMembershipStatus.None then
		groupStatusText = GROUP_NONE_TEXT
		groupStatusColor = C.muted
	end
	groupBusy = false
	renderGroupRow()
end

----------------------------------------------------------------------------
-- Open / Close panel
----------------------------------------------------------------------------
local function targetCardScale(): number
	local gui = settingsGui
	if not gui then
		return 1
	end
	local room = PanelLayout.logicalSize(gui) - Vector2.new(2 * CARD_MARGIN, 2 * CARD_MARGIN)
	if room.X <= 0 or room.Y <= 0 then
		return 1
	end
	return math.clamp(math.min(1, room.X / CARD_W, room.Y / CARD_H), 0.4, 1)
end

local function applyCardScale()
	local cs = cardScale
	if not cs then
		return
	end
	if cardPopTween then
		cardPopTween:Cancel()
		cardPopTween = nil
	end
	cs.Scale = targetCardScale()
end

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
		if cardPopTween then
			cardPopTween:Cancel()
			cardPopTween = nil
		end
		if activeSlider then
			flushSlider(activeSlider.key)
			activeSlider = nil
			activeInput = nil
		end
		overlay.Visible = false
		return
	end
	syncFromProfile(true)
	renderGroupRow()
	overlay.Visible = true
	local cs = cardScale
	if cs then
		if cardPopTween then
			cardPopTween:Cancel()
			cardPopTween = nil
		end
		local target = targetCardScale()
		cs.Scale = target * 0.86
		local tween = TweenService:Create(cs, POP, { Scale = target })
		cardPopTween = tween
		tween:Play()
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
		Size = UDim2.new(1, -48, 0, 68),
		ZIndex = 12,
		Parent = parent,
	})
	makeLabel({
		Text = title,
		Font = FONT,
		TextSize = 18,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.7, 0, 0, 20),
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
		Size = UDim2.new(0.3, 0, 0, 20),
		ZIndex = 12,
		Parent = row,
	})

	-- Tall transparent hit target (>= 52 logical px so phone touches stay comfortable)
	local hitArea: TextButton = make("TextButton", {
		Name = "SliderHit",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Position = UDim2.fromOffset(0, 12),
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

	-- Hit button is 52 logical px tall (pill 40 px inside) for big enough touch targets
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
	if cardPopTween then
		cardPopTween:Cancel()
		cardPopTween = nil
	end
	guiTrove = Trove.new()
	settingsGui = nil
	sliders = {}
	shakeToggle = nil
	launchAlertsToggle = nil
	groupRow = nil
	groupText = nil
	groupStatus = nil
	joinGroupBtn = nil
	activeSlider = nil
	activeInput = nil
	groupBusy = false
	cancelGroupRetry()
	guiTrove:Add(cancelGroupRetry)

	local gui: ScreenGui = make("ScreenGui", {
		Name = "Settings",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.HudMenus,
	})
	guiTrove:Add(gui)
	settingsGui = gui

	-- the panel scale rule + safe area (PanelLayout, phone test K3)
	local panelScale = PanelLayout.bindScale(gui, guiTrove)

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
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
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
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 10,
		Parent = overlay,
	})
	PanelClose.bind(guiTrove, function()
		setPanelOpen(false)
	end)

	-- Mission Control settings card (scales down inside the safe area on short screens)
	local card: Frame = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(CARD_W, CARD_H),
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
	guiTrove:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), applyCardScale)
	guiTrove:Connect(panelScale:GetPropertyChangedSignal("Scale"), applyCardScale)

	makeLabel({
		Text = "AUDIO & DISPLAY",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 14),
		ZIndex = 12,
		Parent = card,
	})
	makeLabel({
		Text = "SETTINGS",
		Font = FONT_HEAVY,
		TextSize = 24,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 0, 26),
		ZIndex = 12,
		Parent = card,
	})
	make("Frame", {
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.78,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(24, 50),
		Size = UDim2.new(1, -48, 0, 1),
		ZIndex = 12,
		Parent = card,
	})

	-- Sliders
	buildSliderRow(card, "musicVolume", "Music", 54)
	buildSliderRow(card, "sfxVolume", "Effects", 124)

	-- Screen Shake toggle row
	shakeToggle = buildToggleRow(card, "ShakeRow", "ShakeToggle", "Screen Shake", 194, function()
		local nextVal = not localValues.shake
		localValues.shake = nextVal
		renderToggle(shakeToggle, nextVal, true)
		queueSetting("shake", nextVal, true)
	end)

	-- Launch Alerts toggle row (persisted in profile settings, #215)
	launchAlertsToggle = buildToggleRow(card, "LaunchAlertsRow", "LaunchAlertsToggle", "Launch Alerts", 248, function()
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
		Position = UDim2.fromOffset(24, 306),
		Size = UDim2.new(1, -168, 0, 42),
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
		Position = UDim2.new(1, -24, 0, 306),
		Size = UDim2.fromOffset(112, 42),
		ZIndex = 12,
		Parent = card,
	}, { corner(8) })
	local codeMsg: TextLabel = makeLabel({
		Name = "CodeMessage",
		Text = "",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(24, 350),
		Size = UDim2.new(1, -48, 0, 16),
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
			codeMsg.TextColor3 = GROUP_GREEN
			local named = Stage10View.rewardText(reply.reward)
			codeMsg.Text = if named ~= "" then `Code redeemed! +{named}` else "Code redeemed! Reward added."
			local hint = PurchaseNotice.potionHint(reply.reward)
			if hint ~= nil then
				PurchaseNoticeController.show(hint)
			end
			codeBox.Text = ""
			return
		end
		local reason = if reply then reply.reason else nil
		codeMsg.TextColor3 = Color3.fromRGB(255, 120, 120)
		codeMsg.Text = CODE_MESSAGES[reason] or "Something went wrong. Try again."
	end
	guiTrove:Connect(redeemBtn.Activated, redeem)
	PanelLayout.padHit(redeemBtn, redeem, 52)
	guiTrove:Connect(codeBox.FocusLost, function(enterPressed: boolean)
		if enterPressed then
			redeem()
		end
	end)

	-- Droners group reward row (Stage 12 #653): prompt join + server CheckGroupReward
	local gRow: Frame = make("Frame", {
		Name = "GroupRow",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(24, 368),
		Size = UDim2.new(1, -48, 0, 58),
		ZIndex = 12,
		Parent = card,
	}, { corner(8), stroke(C.cyan, 0.72, 1) })
	local gText = makeLabel({
		Name = "GroupText",
		Text = GROUP_JOIN_TEXT,
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.fg,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Position = UDim2.fromOffset(10, 4),
		Size = UDim2.new(1, -116, 1, -8),
		ZIndex = 13,
		Parent = gRow,
	})
	local gStatus = makeLabel({
		Name = "GroupStatus",
		Text = "",
		Font = FONT,
		TextSize = 12,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Position = UDim2.fromOffset(10, 38),
		Size = UDim2.new(1, -116, 0, 16),
		Visible = false,
		ZIndex = 13,
		Parent = gRow,
	})
	local gBtn: TextButton = make("TextButton", {
		Name = "JoinGroup",
		Text = "JOIN",
		Font = FONT_HEAVY,
		TextSize = 15,
		TextColor3 = C.cyanDark,
		BackgroundColor3 = C.cyan,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(96, 42),
		ZIndex = 13,
		Parent = gRow,
	}, { corner(8) })
	groupRow = gRow
	groupText = gText
	groupStatus = gStatus
	joinGroupBtn = gBtn
	guiTrove:Connect(gBtn.Activated, onJoinGroupActivated)
	-- Invisible >= 56 logical px hit area so the compact 42 px JOIN button stays easy to tap
	PanelLayout.padHit(gBtn, onJoinGroupActivated, 56)
	guiTrove:Connect(player:GetAttributeChangedSignal("GroupMember"), function()
		if player:GetAttribute("GroupMember") ~= true then
			groupConfirmedMember = false
		else
			groupStatusText = ""
			cancelGroupRetry()
		end
		renderGroupRow()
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
		Position = UDim2.new(0.5, 0, 1, -8),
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
	applyCardScale()
	syncFromProfile(true)
	renderGroupRow()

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
	-- no per-frame work: window changes update at once, flight start/end (no signal) within 0.25 s
	lifecycleTrove:Connect(ModalState.Changed, updateVisibility)
	local acc = 0
	lifecycleTrove:Connect(RunService.Heartbeat, function(dt: number)
		acc += dt
		if acc >= 0.25 then
			acc = 0
			updateVisibility()
		end
	end)
end

return SettingsController
