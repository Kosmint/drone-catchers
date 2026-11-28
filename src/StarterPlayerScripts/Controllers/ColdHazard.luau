--!strict
-- ColdHazard: continuous altitude hazard at the top of the Edge of Space (Stage 3, #65).
-- Exposure (0..1) rises inside Config/Hazards.byId.Cold (450..600 studs), faster near the
-- top (~20 s at 600, ~40 s at 450), and falls back ~2x faster below the band.
-- Effects: soft white-blue frost overlay at the four screen edges (behind HUD, clear centre),
-- battery drain multiplier up to 1.5x via FlightController.setDrainMult, one-time info
-- warning at 0.3 exposure, and Mood.request("Cold", "Tension") above 0.5 (released < 0.3).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Hazards = require(Shared.Config.Hazards)
local Mood = require(Shared.Mood)

local Controllers = script.Parent
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)

local COLD = Hazards.byId.Cold
local BAND_FROM = if COLD then COLD.bandFrom else 450
local BAND_TO = if COLD then COLD.bandTo else 600
local BAND_SPAN = math.max(1, BAND_TO - BAND_FROM)

local RISE_LOW = 1 / 40 -- ~40 s to full frost at bandFrom (450 studs)
local RISE_HIGH = 1 / 20 -- ~20 s to full frost at bandTo (600 studs)
local FALL_RATE = 1 / 10 -- clears ~2x faster than max rise rate below the band

local WARN_THRESHOLD = 0.3
local MOOD_ON = 0.5
local MOOD_OFF = 0.3
local MAX_DRAIN_BONUS = 0.5 -- up to 1.5x battery drain at full exposure
local MAX_EDGE_ALPHA = 0.62 -- stays semi-transparent even at full frost

local FROST_BASE = Color3.fromRGB(215, 240, 255)
local FROST_SPARK = Color3.fromRGB(238, 250, 255)
local FROST_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(240, 250, 255)),
	ColorSequenceKeypoint.new(0.45, Color3.fromRGB(185, 228, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(150, 210, 255)),
})
local FROST_ALPHA_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.35, 0.38),
	NumberSequenceKeypoint.new(0.75, 0.82),
	NumberSequenceKeypoint.new(1, 1),
})

type FrostEdge = { size: UDim2, pos: UDim2, rot: number }
type Sparkle = {
	frame: Frame,
	edge: number, -- 1 = top, 2 = bottom, 3 = left, 4 = right
	u: number, -- position along the edge (0..1)
	v: number, -- depth from the screen edge (0..1)
	speed: number,
	phase: number,
	twinkle: number,
}

local ColdHazard = {}

local gui: ScreenGui? = nil
local edgeFrames: { Frame } = {}
local sparkles: { Sparkle } = {}

local exposure = 0
local sparkT = 0
local wasActive = false
local warned = false
local moodActive = false
local drainActive = false

local function ensureGui(): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local g = Instance.new("ScreenGui")
	g.Name = "ColdFrost"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.DisplayOrder = 5 -- behind HUD (DisplayOrder = 10) so panels are never covered
	g.Enabled = false
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = g

	-- Four frost edge strips: max 16% width on sides, 22% height top/bottom (centre stays clear)
	table.clear(edgeFrames)
	local edges: { FrostEdge } = {
		{ size = UDim2.fromScale(1, 0.22), pos = UDim2.fromScale(0, 0), rot = 90 }, -- top
		{ size = UDim2.fromScale(1, 0.22), pos = UDim2.fromScale(0, 0.78), rot = 270 }, -- bottom
		{ size = UDim2.fromScale(0.16, 1), pos = UDim2.fromScale(0, 0), rot = 0 }, -- left
		{ size = UDim2.fromScale(0.16, 1), pos = UDim2.fromScale(0.84, 0), rot = 180 }, -- right
	}
	for _, e in edges do
		local fr = Instance.new("Frame")
		fr.Name = "FrostEdge"
		fr.Size = e.size
		fr.Position = e.pos
		fr.BackgroundColor3 = FROST_BASE
		fr.BackgroundTransparency = 1
		fr.BorderSizePixel = 0
		fr.Active = false
		fr.Parent = g

		local grad = Instance.new("UIGradient")
		grad.Rotation = e.rot
		grad.Color = FROST_COLOR_SEQ
		grad.Transparency = FROST_ALPHA_SEQ
		grad.Parent = fr

		table.insert(edgeFrames, fr)
	end

	-- Subtle drifting frost sparkles confined to the outer border
	table.clear(sparkles)
	for i = 1, 12 do
		local edge = ((i - 1) % 4) + 1
		local slot = math.floor((i - 1) / 4) -- 0, 1, 2
		local sz = 4 + (i % 3)
		local fr = Instance.new("Frame")
		fr.Name = "Sparkle"
		fr.AnchorPoint = Vector2.new(0.5, 0.5)
		fr.Size = UDim2.fromOffset(sz, sz)
		fr.Rotation = 45
		fr.BackgroundColor3 = FROST_SPARK
		fr.BackgroundTransparency = 1
		fr.BorderSizePixel = 0
		fr.Active = false
		fr.Parent = g

		table.insert(sparkles, {
			frame = fr,
			edge = edge,
			u = 0.14 + slot * 0.34 + ((i * 19) % 11) * 0.01,
			v = 0.02 + ((i * 7) % 6) * 0.012,
			speed = 0.012 + (i % 3) * 0.005,
			phase = i * 1.37,
			twinkle = 1.6 + (i % 4) * 0.45,
		})
	end

	return g
end

local function applyOverlay(dt: number)
	if exposure <= 0.001 then
		if gui then
			gui.Enabled = false
		end
		return
	end

	local g = ensureGui()
	g.Enabled = true

	local edgeTrans = 1 - exposure * MAX_EDGE_ALPHA
	for _, fr in edgeFrames do
		fr.BackgroundTransparency = edgeTrans
	end

	sparkT += dt
	for _, sp in sparkles do
		local u = (sp.u + sparkT * sp.speed) % 0.88 + 0.06
		local sway = math.sin(sparkT * 0.9 + sp.phase) * 0.008
		local depth = math.clamp(sp.v + sway, 0.015, 0.095)
		if sp.edge == 1 then
			sp.frame.Position = UDim2.fromScale(u, depth)
		elseif sp.edge == 2 then
			sp.frame.Position = UDim2.fromScale(u, 1 - depth)
		elseif sp.edge == 3 then
			sp.frame.Position = UDim2.fromScale(depth * 0.8, u)
		else
			sp.frame.Position = UDim2.fromScale(1 - depth * 0.8, u)
		end
		local pulse = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(sparkT * sp.twinkle + sp.phase))
		sp.frame.BackgroundTransparency = 1 - exposure * pulse * 0.72
	end
end

local function cleanup()
	exposure = 0
	sparkT = 0
	wasActive = false
	warned = false
	if moodActive then
		moodActive = false
		Mood.release("Cold")
	end
	if drainActive then
		drainActive = false
		FlightController.clearDrainMult("Cold")
	end
	if gui then
		gui.Enabled = false
		for _, fr in edgeFrames do
			fr.BackgroundTransparency = 1
		end
		for _, sp in sparkles do
			sp.frame.BackgroundTransparency = 1
		end
	end
end

local function step(rawDt: number)
	local fs = FlightController.state
	if not fs.active then
		if wasActive or exposure > 0 or moodActive or drainActive then
			cleanup()
		end
		return
	end
	wasActive = true

	local dt = math.min(rawDt, 0.25)
	if not fs.diving and fs.y >= BAND_FROM then
		local depth = math.clamp((fs.y - BAND_FROM) / BAND_SPAN, 0, 1)
		local riseRate = RISE_LOW + (RISE_HIGH - RISE_LOW) * depth
		exposure = math.min(1, exposure + riseRate * dt)
	elseif exposure > 0 then
		exposure = math.max(0, exposure - FALL_RATE * dt)
	end

	-- Battery drain multiplier: 1..1.5x
	if exposure > 0 then
		drainActive = true
		FlightController.setDrainMult("Cold", 1 + MAX_DRAIN_BONUS * exposure)
	elseif drainActive then
		drainActive = false
		FlightController.clearDrainMult("Cold")
	end

	-- One-time warning per run
	if not warned and exposure >= WARN_THRESHOLD then
		warned = true
		HUDController.warning("Brrr! It's freezing up here", "info")
	end

	-- Mood hysteresis: Tension above 0.5, released below 0.3
	if not moodActive and exposure > MOOD_ON then
		moodActive = true
		Mood.request("Cold", "Tension")
	elseif moodActive and exposure < MOOD_OFF then
		moodActive = false
		Mood.release("Cold")
	end

	applyOverlay(dt)
end

function ColdHazard.exposure(): number
	return exposure
end

function ColdHazard.init()
	RunService.Heartbeat:Connect(step)
end

return ColdHazard
