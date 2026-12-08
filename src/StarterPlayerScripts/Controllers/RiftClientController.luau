--!strict
-- RiftClientController (Stage 11 #523): the rift look while the drone is inside a rift.
-- show() plays the tier's entrance (RiftEntranceController screen effects for R1-R5,
-- RiftCinematicController cinematics for R6-R9, #529), then shows the Drone Feed overlay plus a
-- small "TIME LEFT 48s  CAUGHT: N" row under its header, and on the player's first rifts a short goal
-- card (#580) that fades on its own and never pauses the game. hide() stops a running entrance and
-- fades the feed out. ExpeditionController calls show() on RiftOpened, setCaught() on every rift
-- catch and hide() on RiftClosed / run end.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local RiftSkyPalette = require(ReplicatedStorage.Shared.RiftSkyPalette)

local DroneFeedController = require(script.Parent.DroneFeedController)
local SkyController = require(script.Parent.SkyController)
local RiftCinematicController = require(script.Parent.RiftCinematicController)
local RiftEntranceController = require(script.Parent.RiftEntranceController)
local InputController = require(script.Parent.InputController)
local UiLayers = require(script.Parent.UiLayers)

local RiftClientController = {}

local MAX_SCREEN_TIER = 5 -- R1-R5: screen effects; above: cinematics

local gui: ScreenGui? = nil
local timer: TextLabel? = nil
local caughtLabel: TextLabel? = nil
local goalCard: Frame? = nil
local goalParts: { TextLabel } = {}
local goalStrokes: { UIStroke } = {}
local goalConn: RBXScriptConnection? = nil
local endsAt = 0
local counting: thread? = nil
local gen = 0 -- bumped by every show() / hide(): a stale entrance callback does nothing
local skyConn: RBXScriptConnection? = nil -- drives the rift sky look (#530) while a rift is open

local SKY_FADE_IN = 2.5 -- seconds: the sky turns into the rift's sky while the entrance plays
local SKY_FADE_OUT = 2 -- seconds before the rift closes, it turns back

-- the goal card (#580): the reward, how to catch, then the rule. Long enough to read (a 3 s card
-- was gone before the playtester could read it); no ring starts while it is fully up (show's
-- onEntered gets the seconds to hold the rings back)
local GOAL_LINE_1 = "Rare Rift creatures! Catch them before time runs out!"
local GOAL_LINE_2 = "Rings cost a hit. Lose them all and you're out."
local GOAL_FADE_IN = 0.25
local GOAL_HOLD = 6
local GOAL_FADE_OUT = 0.5
local GOAL_BG = 0.3 -- card background transparency when fully shown
local NAVY = Color3.fromRGB(10, 14, 36)
local STROKE = Color3.fromRGB(30, 20, 40)

local function rgb(c: { r: number, g: number, b: number }): Color3
	return Color3.fromRGB(c.r, c.g, c.b)
end

local function stopSky()
	if skyConn then
		skyConn:Disconnect()
		skyConn = nil
	end
	SkyController.setRiftLook(nil, nil, nil, 0)
	SkyController.setRiftLandmark(nil, 0)
end

-- the rift's own sky: SkyController blends toward this tier's palette over the rift's life
local function startSky(tier: number, openAt: number, closeAt: number)
	stopSky()
	local pal = RiftSkyPalette.get(tier)
	if not pal then
		return
	end
	local top, bot, cloud = rgb(pal.top), rgb(pal.bottom), rgb(pal.cloud)
	skyConn = RunService.Heartbeat:Connect(function()
		local w = RiftSkyPalette.weight(os.clock(), openAt, closeAt, SKY_FADE_IN, SKY_FADE_OUT)
		SkyController.setRiftLook(top, bot, cloud, w)
		SkyController.setRiftLandmark(tier, w)
	end)
end

local function rowLabel(name: string, order: number, parent: Instance): TextLabel
	local c = Instance.new("TextLabel")
	c.Name = name
	c.LayoutOrder = order
	c.Size = UDim2.fromOffset(0, 18)
	c.AutomaticSize = Enum.AutomaticSize.X
	c.BackgroundTransparency = 1
	c.Font = Enum.Font.GothamBold
	c.TextSize = 14
	c.TextColor3 = Color3.new(1, 1, 1)
	c.TextTransparency = 0
	c.Text = ""
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2 -- reads on pale rift clouds too (R7 phone, #631)
	stroke.Color = STROKE
	stroke.Parent = c
	c.Parent = parent
	return c
end

local function goalLine(
	name: string,
	text: string,
	font: Enum.Font,
	maxSize: number,
	y: number,
	h: number,
	parent: Instance
)
	local l = Instance.new("TextLabel")
	l.Name = name
	l.AnchorPoint = Vector2.new(0.5, 0)
	l.Position = UDim2.new(0.5, 0, 0, y)
	l.Size = UDim2.new(1, -20, 0, h)
	l.BackgroundTransparency = 1
	l.Font = font
	l.Text = text
	l.TextScaled = true
	l.TextColor3 = Color3.new(1, 1, 1)
	local c = Instance.new("UITextSizeConstraint")
	c.MaxTextSize = maxSize
	c.MinTextSize = 10
	c.Parent = l
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.5
	stroke.Color = NAVY
	stroke.Parent = l
	l.Parent = parent
	table.insert(goalParts, l)
	table.insert(goalStrokes, stroke)
	return l
end

local function build(): (ScreenGui, TextLabel)
	local g = Instance.new("ScreenGui")
	g.Name = "RiftOverlay"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.DisplayOrder = UiLayers.ScreenFx
	g.Enabled = false

	-- small, centred just under the feed header: clear of the battery panel and the top-right chip
	local row = Instance.new("Frame")
	row.Name = "Status"
	row.AnchorPoint = Vector2.new(0.5, 0)
	row.Position = UDim2.new(0.5, 0, 0, 44)
	row.Size = UDim2.fromOffset(0, 18)
	row.AutomaticSize = Enum.AutomaticSize.X
	row.BackgroundTransparency = 1
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 14)
	layout.Parent = row
	local c = rowLabel("Timer", 1, row)
	local caught = rowLabel("Caught", 2, row)
	caught.Text = "CAUGHT: 0"
	-- ScannerController keeps its off-screen blips off this row (#631)
	CollectionService:AddTag(row, "ScannerAvoid")
	row.Parent = g

	-- the goal card (#580): under the hit pips (RiftHazardController, y 66-80), narrow enough to
	-- leave the drone and most of the sky clear, and gone in about 3 s. A plain Frame faded part by
	-- part: a CanvasGroup did not render in the phone simulator (#580 test)
	local card = Instance.new("Frame")
	card.Name = "GoalCard"
	card.AnchorPoint = Vector2.new(0.5, 0)
	card.Position = UDim2.new(0.5, 0, 0, 84)
	card.Size = UDim2.new(0.86, 0, 0, 58)
	card.BackgroundColor3 = NAVY
	card.BackgroundTransparency = 1
	card.BorderSizePixel = 0
	card.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = card
	goalLine("Line1", GOAL_LINE_1, Enum.Font.GothamBlack, 24, 6, 28, card)
	local hint = goalLine("Hint", "", Enum.Font.GothamBold, 17, 36, 20, card)
	hint.TextColor3 = Color3.fromRGB(255, 226, 120)
	goalLine("Line2", GOAL_LINE_2, Enum.Font.GothamBold, 17, 58, 20, card)
	card.Parent = g

	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui, timer, caughtLabel, goalCard = g, c, caught, card
	return g, c
end

-- the biggest text size up to `max` that keeps `l` on one line inside `width` px
local function fitOneLine(l: TextLabel, max: number, width: number): number
	for size = max, 10, -1 do
		if TextService:GetTextSize(l.Text, size, l.Font, Vector2.new(10000, 1000)).X <= width then
			return size
		end
	end
	return 10
end

-- Width from the space between the left HUD panels (HUD.Flight.Status, the battery panel): on a
-- 667 px phone that is about 270 px, so both lines wrap there (#580 phone test).
local function layoutGoal()
	local card = goalCard
	if not card or #goalParts < 3 then
		return
	end
	local cam = workspace.CurrentCamera
	local vpX = if cam then cam.ViewportSize.X else 1280
	local clear = 0
	local hud = Players.LocalPlayer.PlayerGui:FindFirstChild("HUD")
	local flight = hud and hud:FindFirstChild("Flight")
	local status = flight and flight:FindFirstChild("Status")
	if status and status:IsA("GuiObject") then
		clear = status.AbsolutePosition.X + status.AbsoluteSize.X + 10
	end
	local w = math.clamp(vpX - 2 * clear, 240, 640)
	local narrow = w < 440
	local l1, hint, l2 = goalParts[1], goalParts[2], goalParts[3]
	-- wide: one line each at a fitted size (TextScaled without wrapping came out at 10 px on PC);
	-- narrow (phone): line 1 and line 2 wrap to two rows, scaled
	local rows: { { label: TextLabel, h: number } } = if narrow
		then { { label = l1, h = 30 }, { label = hint, h = 13 }, { label = l2, h = 24 } }
		else { { label = l1, h = 28 }, { label = hint, h = 20 }, { label = l2, h = 20 } }
	local gap = if narrow then 2 else 3
	local y = 6
	for _, r in rows do
		local l = r.label
		l.TextScaled = narrow
		l.TextWrapped = narrow
		l.Position = UDim2.new(0.5, 0, 0, y)
		l.Size = UDim2.new(1, -14, 0, r.h)
		y += r.h + gap
	end
	if not narrow then
		l1.TextSize = fitOneLine(l1, 24, w - 14)
		hint.TextSize = fitOneLine(hint, 17, w - 14)
		l2.TextSize = fitOneLine(l2, 17, w - 14)
	end
	card.Size = UDim2.fromOffset(w, y + 4)
	-- wide: under the hit pips; narrow (a 375 px tall phone): just under the drone, which the
	-- flight camera keeps at the screen's centre, so the drone and the top row stay clear
	card.Position = if narrow then UDim2.new(0.5, 0, 0.5, 30) else UDim2.new(0.5, 0, 0, 84)
end

local function setGoalAlpha(a: number)
	local card = goalCard
	if not card then
		return
	end
	card.BackgroundTransparency = 1 - (1 - GOAL_BG) * a
	for _, l in goalParts do
		l.TextTransparency = 1 - a
	end
	for _, st in goalStrokes do
		st.Transparency = 1 - a
	end
end

local function hideGoal()
	if goalConn then
		goalConn:Disconnect()
		goalConn = nil
	end
	setGoalAlpha(0)
	if goalCard then
		goalCard.Visible = false
	end
end

-- fade in, hold, fade out; never modal, and a hide() / new show() cuts it short
local function showGoal(myGen: number)
	local card = goalCard
	if not card then
		return
	end
	hideGoal()
	local device = InputController.device()
	goalParts[2].Text = if device == "touch"
		then "Hold BEAM near one to catch it."
		elseif device == "gamepad" then "Hold the beam button near one to catch it."
		else "Hold SPACE near one to catch it."
	layoutGoal()
	card.Visible = true
	setGoalAlpha(0)
	local t0 = os.clock()
	local total = GOAL_FADE_IN + GOAL_HOLD + GOAL_FADE_OUT
	goalConn = RunService.Heartbeat:Connect(function()
		if gen ~= myGen then
			hideGoal()
			return
		end
		local t = os.clock() - t0
		if t >= total then
			hideGoal()
		elseif t < GOAL_FADE_IN then
			setGoalAlpha(t / GOAL_FADE_IN)
		elseif t < GOAL_FADE_IN + GOAL_HOLD then
			setGoalAlpha(1)
		else
			setGoalAlpha(1 - (t - GOAL_FADE_IN - GOAL_HOLD) / GOAL_FADE_OUT)
		end
	end)
end

local function startCountdown(color: Color3)
	local g, c = gui, timer
	if not g then
		g, c = build()
	end
	local label = c :: TextLabel
	label.TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.55)
	if caughtLabel then
		caughtLabel.TextColor3 = label.TextColor3
	end
	label.Text = string.format("TIME LEFT %ds", math.max(0, math.ceil(endsAt - os.clock())));
	(g :: ScreenGui).Enabled = true
	if not counting then
		counting = task.spawn(function()
			while gui and gui.Enabled do
				label.Text = string.format("TIME LEFT %ds", math.max(0, math.ceil(endsAt - os.clock())))
				task.wait(0.25)
			end
			counting = nil
		end)
	end
end

-- tier = rift index 1..9; duration in seconds from now; color1 = the rift rarity's colour.
-- onEntered (optional) runs once the entrance is over and the Drone Feed shows (not when hide() came
-- first), with the seconds the rings should wait: the goal card's time on screen, else 0.
-- goal = true: the goal card shows once the entrance is over (RiftOpened `goal`, #580).
function RiftClientController.show(
	tier: number,
	name: string,
	duration: number,
	color1: Color3,
	_color2: Color3?,
	onEntered: ((holdSeconds: number) -> ())?,
	goal: boolean?
)
	gen += 1
	local myGen = gen
	hideGoal() -- a show() without a hide() first must not leave an old card up (review)
	endsAt = os.clock() + duration
	startSky(tier, os.clock(), endsAt)
	local function afterEntrance()
		if gen ~= myGen then
			return
		end
		DroneFeedController.show(tier, name)
		startCountdown(color1)
		if goal == true then
			showGoal(myGen)
		end
		if onEntered then
			onEntered(if goal == true then GOAL_FADE_IN + GOAL_HOLD else 0)
		end
	end
	-- never both on screen: a new RiftOpened without a RiftClosed first stops the other kind
	if tier > MAX_SCREEN_TIER then
		RiftEntranceController.stop()
		RiftCinematicController.play(tier, afterEntrance)
	else
		RiftCinematicController.stop()
		RiftEntranceController.play(tier, afterEntrance)
	end
end

function RiftClientController.hide()
	gen += 1
	stopSky()
	RiftEntranceController.stop()
	RiftCinematicController.stop()
	DroneFeedController.hide()
	hideGoal()
	if gui then
		gui.Enabled = false
	end
end

-- rift catches so far (ExpeditionController counts the server-confirmed ones); 0 at every rift start
function RiftClientController.setCaught(n: number)
	if not gui then
		build()
	end
	local label = caughtLabel
	if label then
		label.Text = "CAUGHT: " .. tostring(math.max(0, math.floor(n)))
	end
end

return RiftClientController
