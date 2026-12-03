--!strict
-- LaunchMinigameUI: the launch timing bar (Stage 4 #153; plan/00_GAME_DESIGN.md §3.3).
-- LaunchEvents.MinigameStart({ speed, timeout, startedAt }) shows a big bar: grey = Bad, yellow =
-- Good, green in the middle = Perfect. The marker follows LaunchRules.barPosition (the same maths
-- the server grades with). One press (Space / click / tap anywhere / gamepad A / the Launch button)
-- fires LaunchEvents.MinigamePressed(pressAt) and freezes the marker. No press by `timeout` fires
-- nothing (the server gives Good). LaunchEvents.MinigameResult(grade) flashes the grade, then hides.
-- ExpeditionController owns the state machine and has its own press listener; the first press wins.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local LaunchRules = require(Shared.LaunchRules)
local Rocket = require(Shared.Config.Rocket)

local LaunchEvents = require(script.Parent.LaunchEvents)
local UiLayers = require(script.Parent.UiLayers)

local HINT_LAUNCHES = 3 -- the "Tap in the green!" hint shows for the first launches of a session
local FLASH_SECONDS = 0.9
local FONT = Enum.Font.GothamBold

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	grey = Color3.fromRGB(70, 80, 104),
	good = Color3.fromRGB(255, 214, 90),
	perfect = Color3.fromRGB(80, 235, 130),
	bad = Color3.fromRGB(255, 120, 110),
	fg = Color3.fromRGB(233, 238, 248),
}
local GRADE_COLOR: { [string]: Color3 } = { Perfect = C.perfect, Good = C.good, Bad = C.bad }
local GRADE_TEXT: { [string]: string } = { Perfect = "PERFECT!", Good = "GOOD", Bad = "WOBBLY" }

local LaunchMinigameUI = {}

local M = Rocket.minigame

type Session = {
	speed: number,
	timeout: number,
	startedAt: number,
	pressed: boolean,
	frozenAt: number?,
}

local gui: ScreenGui? = nil
local bar: Frame? = nil
local marker: Frame? = nil
local sweetZone: Frame? = nil
local hintLabel: TextLabel? = nil
local gradeLabel: TextLabel? = nil
local session: Session? = nil
local renderConn: RBXScriptConnection? = nil
local inputConn: RBXScriptConnection? = nil
local pressedConn: { Disconnect: (any) -> () }? = nil
local launchesShown = 0
local token = 0 -- bumps on every start/hide so stale delayed callbacks do nothing

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	inst.Parent = parent
	return inst
end

local function round(parent: Instance, radius: number)
	make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function isTouch(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

local function build()
	if gui then
		return
	end
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local g = make("ScreenGui", {
		Name = "LaunchMinigame",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = UiLayers.Card,
		Enabled = false,
	}, playerGui)
	-- phone: the bar spans >= 60% of the screen width (here 80%); PC: 60%
	local r = make("Frame", {
		Name = "Root",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.62),
		Size = UDim2.fromScale(if isTouch() then 0.8 else 0.6, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	}, g)
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, r)

	local hint = make("TextLabel", {
		Name = "Hint",
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, if isTouch() then 34 else 30),
		BackgroundTransparency = 1,
		Font = FONT,
		TextScaled = true,
		TextColor3 = C.fg,
		TextStrokeTransparency = 0.5,
		Text = if isTouch() then "Tap in the green!" else "Press in the green!",
	}, r)
	make("UITextSizeConstraint", { MaxTextSize = 30, MinTextSize = 14 }, hint)

	local b = make("Frame", {
		Name = "Bar",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, if isTouch() then 58 else 48),
		BackgroundColor3 = C.grey,
		ClipsDescendants = true,
	}, r)
	round(b, 14)
	make("UIStroke", { Color = C.panel, Thickness = 4 }, b)
	-- zones, centred on 0.5 (the sweet spot is in the middle of the bar)
	local goodZone = make("Frame", {
		Name = "Good",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(M.goodWidth, 1),
		BackgroundColor3 = C.good,
		BorderSizePixel = 0,
	}, b)
	local sweet = make("Frame", {
		Name = "Sweet",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(M.sweetWidth, 1),
		BackgroundColor3 = C.perfect,
		BorderSizePixel = 0,
	}, b)
	goodZone.ZIndex = 1
	sweet.ZIndex = 2
	local m = make("Frame", {
		Name = "Marker",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(0, 8, 1.3, 0),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 5,
	}, b)
	round(m, 4)
	make("UIStroke", { Color = C.panel, Thickness = 2 }, m)

	local gl = make("TextLabel", {
		Name = "Grade",
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundTransparency = 1,
		Font = FONT,
		TextScaled = true,
		Text = "",
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}, r)
	make("UITextSizeConstraint", { MaxTextSize = 42, MinTextSize = 16 }, gl)

	gui, bar, marker, sweetZone, hintLabel, gradeLabel = g, b, m, sweet, hint, gl
end

local function stopLoops()
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	if inputConn then
		inputConn:Disconnect()
		inputConn = nil
	end
	if pressedConn then
		pressedConn:Disconnect()
		pressedConn = nil
	end
end

local function hide()
	token += 1
	stopLoops()
	session = nil
	if gui then
		gui.Enabled = false
	end
end

local function setMarker(pos: number)
	if marker then
		marker.Position = UDim2.fromScale(pos, 0.5)
	end
end

-- freeze the marker at the position of `pressAt` (seconds after the bar started)
local function freeze(s: Session, pressAt: number)
	if s.pressed then
		return
	end
	s.pressed = true
	s.frozenAt = pressAt
	setMarker(LaunchRules.barPosition(pressAt, s.speed))
	if marker then
		local grow = TweenService:Create(
			marker,
			TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = UDim2.new(0, 14, 1.5, 0) }
		)
		grow:Play()
	end
end

local function press(s: Session)
	if s.pressed then
		return
	end
	local pressAt = math.max(0, os.clock() - s.startedAt)
	if pressAt > s.timeout then
		return -- too late: the server already counts this as no press
	end
	freeze(s, pressAt)
	LaunchEvents.MinigamePressed:Fire(pressAt)
end

local function onStart(info: any)
	if typeof(info) ~= "table" then
		return
	end
	local speed, timeout, startedAt = info.speed, info.timeout, info.startedAt
	if typeof(speed) ~= "number" or typeof(timeout) ~= "number" or typeof(startedAt) ~= "number" then
		return
	end
	build()
	hide()
	token += 1
	local myToken = token
	local s: Session = { speed = speed, timeout = timeout, startedAt = startedAt, pressed = false }
	session = s
	launchesShown += 1

	local g, mk, hl, gl, sw = gui, marker, hintLabel, gradeLabel, sweetZone
	if not (g and mk and hl and gl and sw) then
		return
	end
	mk.Size = UDim2.new(0, 8, 1.3, 0)
	gl.Text = ""
	gl.TextTransparency = 1
	gl.TextStrokeTransparency = 1
	hl.Visible = launchesShown <= HINT_LAUNCHES
	hl.TextTransparency = 0
	sw.BackgroundColor3 = C.perfect
	setMarker(LaunchRules.barPosition(os.clock() - startedAt, speed))
	g.Enabled = true

	renderConn = RunService.RenderStepped:Connect(function()
		if s.pressed then
			return
		end
		local t = os.clock() - s.startedAt
		setMarker(LaunchRules.barPosition(t, s.speed))
		if t > s.timeout then
			-- no press: the marker stops, the server grades Good, nothing is sent
			s.pressed = true
			s.frozenAt = nil
			if marker then
				marker.BackgroundTransparency = 0.5
			end
		end
	end)
	inputConn = UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		local k, t = input.KeyCode, input.UserInputType
		local pointer = t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch
		-- taps and clicks count anywhere (even on the Launch button); keys not while typing in chat
		if pointer or (not gameProcessed and (k == Enum.KeyCode.Space or k == Enum.KeyCode.ButtonA)) then
			press(s)
		end
	end)
	-- a press made by someone else (ExpeditionController's placeholder listener) freezes us too
	pressedConn = LaunchEvents.MinigamePressed:Connect(function(pressAt: unknown)
		if myToken == token and typeof(pressAt) == "number" and session == s then
			freeze(s, math.clamp(pressAt, 0, s.timeout))
		end
	end)
	-- safety: if no result ever comes, don't leave the bar on screen
	task.delay(timeout + 6, function()
		if myToken == token then
			hide()
		end
	end)
end

local function onResult(grade: unknown)
	local g = gui
	if not g or not g.Enabled or typeof(grade) ~= "string" then
		return
	end
	local s = session
	local color = GRADE_COLOR[grade] or C.good
	stopLoops()
	if s and not s.pressed then
		s.pressed = true
	end
	token += 1
	local myToken = token
	if hintLabel then
		hintLabel.Visible = false
	end
	if gradeLabel then
		gradeLabel.Text = GRADE_TEXT[grade] or grade
		gradeLabel.TextColor3 = color
		gradeLabel.TextTransparency = 0
		gradeLabel.TextStrokeTransparency = 0.4
		gradeLabel.Size = UDim2.new(1, 0, 0, 60)
		TweenService:Create(
			gradeLabel,
			TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = UDim2.new(1, 0, 0, 44) }
		):Play()
	end
	-- flash the zone the marker ended in
	local zone = if grade == "Perfect" then sweetZone else bar
	if zone then
		local original = zone.BackgroundColor3
		zone.BackgroundColor3 = Color3.new(1, 1, 1)
		TweenService:Create(zone, TweenInfo.new(0.35), { BackgroundColor3 = original }):Play()
	end
	task.delay(FLASH_SECONDS, function()
		if myToken == token then
			hide()
		end
	end)
end

function LaunchMinigameUI.init()
	LaunchEvents.MinigameStart:Connect(onStart)
	LaunchEvents.MinigameResult:Connect(onResult)
end

return LaunchMinigameUI
