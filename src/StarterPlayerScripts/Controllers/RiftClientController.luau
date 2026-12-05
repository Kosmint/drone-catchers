--!strict
-- RiftClientController (Stage 11 #523): the rift look while the drone is inside a rift.
-- show() plays the tier's entrance (RiftEntranceController screen effects for R1-R5,
-- RiftCinematicController cinematics for R6-R9, #529), then shows the Drone Feed overlay plus a
-- small seconds countdown under its header. hide() stops a running entrance and fades the feed out. ExpeditionController calls
-- show() on RiftOpened and hide() on RiftClosed / run end.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local RiftSkyPalette = require(ReplicatedStorage.Shared.RiftSkyPalette)

local DroneFeedController = require(script.Parent.DroneFeedController)
local SkyController = require(script.Parent.SkyController)
local RiftCinematicController = require(script.Parent.RiftCinematicController)
local RiftEntranceController = require(script.Parent.RiftEntranceController)
local UiLayers = require(script.Parent.UiLayers)

local RiftClientController = {}

local MAX_SCREEN_TIER = 5 -- R1-R5: screen effects; above: cinematics

local gui: ScreenGui? = nil
local timer: TextLabel? = nil
local endsAt = 0
local counting: thread? = nil
local gen = 0 -- bumped by every show() / hide(): a stale entrance callback does nothing
local skyConn: RBXScriptConnection? = nil -- drives the rift sky look (#530) while a rift is open

local SKY_FADE_IN = 2.5 -- seconds: the sky turns into the rift's sky while the entrance plays
local SKY_FADE_OUT = 2 -- seconds before the rift closes, it turns back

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

local function build(): (ScreenGui, TextLabel)
	local g = Instance.new("ScreenGui")
	g.Name = "RiftOverlay"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.DisplayOrder = UiLayers.ScreenFx
	g.Enabled = false

	-- small, centred just under the feed header: clear of the battery panel and the top-right chip
	local c = Instance.new("TextLabel")
	c.Name = "Timer"
	c.AnchorPoint = Vector2.new(0.5, 0)
	c.Position = UDim2.new(0.5, 0, 0, 44)
	c.Size = UDim2.fromOffset(80, 18)
	c.BackgroundTransparency = 1
	c.Font = Enum.Font.GothamBold
	c.TextSize = 14
	c.TextColor3 = Color3.new(1, 1, 1)
	c.TextTransparency = 0.1
	c.Text = ""
	c.Parent = g
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.5
	stroke.Color = Color3.fromRGB(30, 20, 40)
	stroke.Parent = c

	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui, timer = g, c
	return g, c
end

local function startCountdown(color: Color3)
	local g, c = gui, timer
	if not g then
		g, c = build()
	end
	local label = c :: TextLabel
	label.TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.55)
	label.Text = string.format("%ds", math.max(0, math.ceil(endsAt - os.clock())));
	(g :: ScreenGui).Enabled = true
	if not counting then
		counting = task.spawn(function()
			while gui and gui.Enabled do
				label.Text = string.format("%ds", math.max(0, math.ceil(endsAt - os.clock())))
				task.wait(0.25)
			end
			counting = nil
		end)
	end
end

-- tier = rift index 1..9; duration in seconds from now; color1 = the rift rarity's colour.
-- onEntered (optional) runs once the entrance is over and the Drone Feed shows (not when hide() came first).
function RiftClientController.show(
	tier: number,
	name: string,
	duration: number,
	color1: Color3,
	_color2: Color3?,
	onEntered: (() -> ())?
)
	gen += 1
	local myGen = gen
	endsAt = os.clock() + duration
	startSky(tier, os.clock(), endsAt)
	local function afterEntrance()
		if gen ~= myGen then
			return
		end
		DroneFeedController.show(tier, name)
		startCountdown(color1)
		if onEntered then
			onEntered()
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
	if gui then
		gui.Enabled = false
	end
end

return RiftClientController
