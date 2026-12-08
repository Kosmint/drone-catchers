--!strict
-- ColdHazard: continuous altitude hazard at the top of the Edge of Space (Stage 3, #65).
-- Exposure (0..1) rises inside Config/Hazards.byId.Cold (450..600 studs), faster near the
-- top (~20 s at 600, ~40 s at 450), and falls back ~2x faster below the band.
-- Effects: ice-blue frost overlay creeping from the four corners then along the edges
-- (behind HUD, clear centre) with crystal shards & sparkles, battery drain multiplier
-- up to 1.5x via FlightController.setDrainMult, one-time info warning at 0.3 exposure,
-- and Mood.request("Cold", "Tension") above 0.5 (released < 0.3, or at once below the band, #134).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Hazards = require(Shared.Config.Hazards)
local Mood = require(Shared.Mood)

local Controllers = script.Parent
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local UiLayers = require(script.Parent.UiLayers)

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
-- #134: the tension ends as soon as the drone is this far below the band (or recalling),
-- even while the frost is still melting, so the music calms ~4 s after leaving the cold
local MOOD_EXIT_MARGIN = 15
local MAX_DRAIN_BONUS = 0.5 -- up to 1.5x battery drain at full exposure

local MAX_EDGE_ALPHA = 0.76 -- ~0.75 right at the screen edge at full exposure
local MAX_CORNER_ALPHA = 0.82 -- corners build first and read stronger
local MAX_SHARD_ALPHA = 0.56
local CORNER_MIN_SIZE = 0.22 -- RelativeYY scale at low exposure
local CORNER_MAX_SIZE = 0.36 -- diagonal reach ~25% of screen height at full exposure

local WHITE = Color3.fromRGB(255, 255, 255)
local SPARK_CORE = Color3.fromRGB(255, 255, 255)
local SPARK_ICE = Color3.fromRGB(195, 238, 255)

local EDGE_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(220, 245, 255)),
	ColorSequenceKeypoint.new(0.35, Color3.fromRGB(130, 212, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(80, 180, 255)),
})
local EDGE_ALPHA_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.18, 0.14),
	NumberSequenceKeypoint.new(0.45, 0.52),
	NumberSequenceKeypoint.new(0.78, 0.86),
	NumberSequenceKeypoint.new(1, 1),
})

-- Diagonal gradient hits t=0.5 along the inner box edges, so fading to 1 at t=0.5 prevents any rectangular seam.
local CORNER_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(232, 248, 255)),
	ColorSequenceKeypoint.new(0.22, Color3.fromRGB(140, 218, 255)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(90, 188, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(90, 188, 255)),
})
local CORNER_ALPHA_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.16, 0.12),
	NumberSequenceKeypoint.new(0.32, 0.48),
	NumberSequenceKeypoint.new(0.46, 0.88),
	NumberSequenceKeypoint.new(0.5, 1),
	NumberSequenceKeypoint.new(1, 1),
})

local SHARD_COLOR_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(242, 252, 255)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(155, 226, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(110, 200, 255)),
})
local SHARD_ALPHA_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.35, 0.25),
	NumberSequenceKeypoint.new(0.75, 0.72),
	NumberSequenceKeypoint.new(1, 1),
})

type FrostEdge = { size: UDim2, pos: UDim2, rot: number }
type FrostCorner = { anchor: Vector2, pos: UDim2, rot: number, baseAngle: number }
type CrystalShard = {
	frame: Frame,
	maxLen: number,
	thick: number,
}
type CrystalSparkle = {
	holder: Frame,
	parts: { Frame },
	isCorner: boolean,
	edge: number, -- 1..4 (edges: top/bottom/left/right; corners: TL/TR/BR/BL)
	u: number,
	v: number,
	speed: number,
	phase: number,
	twinkle: number,
	maxAlpha: number,
}

local ColdHazard = {}

local gui: ScreenGui? = nil
local edgeFrames: { Frame } = {}
local cornerFrames: { Frame } = {}
local shards: { CrystalShard } = {}
local sparkles: { CrystalSparkle } = {}

local exposure = 0
local sparkT = 0
local wasActive = false
local warned = false
local moodActive = false
local drainActive = false

local function makeCrystalSparkle(parent: Instance, sz: number, zIndex: number): (Frame, { Frame })
	local holder = Instance.new("Frame")
	holder.Name = "FrostCrystal"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Size = UDim2.fromOffset(sz, sz)
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Active = false
	holder.ZIndex = zIndex
	holder.Parent = parent

	local diamond = Instance.new("Frame")
	diamond.Name = "Diamond"
	diamond.AnchorPoint = Vector2.new(0.5, 0.5)
	diamond.Position = UDim2.fromScale(0.5, 0.5)
	diamond.Size = UDim2.fromScale(0.54, 0.54)
	diamond.Rotation = 45
	diamond.BackgroundColor3 = SPARK_ICE
	diamond.BackgroundTransparency = 1
	diamond.BorderSizePixel = 0
	diamond.Active = false
	diamond.ZIndex = zIndex
	diamond.Parent = holder

	local hBar = Instance.new("Frame")
	hBar.Name = "HGlint"
	hBar.AnchorPoint = Vector2.new(0.5, 0.5)
	hBar.Position = UDim2.fromScale(0.5, 0.5)
	hBar.Size = UDim2.fromScale(1, 0.2)
	hBar.BackgroundColor3 = SPARK_CORE
	hBar.BackgroundTransparency = 1
	hBar.BorderSizePixel = 0
	hBar.Active = false
	hBar.ZIndex = zIndex + 1
	hBar.Parent = holder

	local vBar = Instance.new("Frame")
	vBar.Name = "VGlint"
	vBar.AnchorPoint = Vector2.new(0.5, 0.5)
	vBar.Position = UDim2.fromScale(0.5, 0.5)
	vBar.Size = UDim2.fromScale(0.2, 1)
	vBar.BackgroundColor3 = SPARK_CORE
	vBar.BackgroundTransparency = 1
	vBar.BorderSizePixel = 0
	vBar.Active = false
	vBar.ZIndex = zIndex + 1
	vBar.Parent = holder

	return holder, { diamond, hBar, vBar }
end

local function ensureGui(): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local g = Instance.new("ScreenGui")
	g.Name = "ColdFrost"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.ScreenInsets = Enum.ScreenInsets.None
	g.DisplayOrder = UiLayers.ScreenFx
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
		fr.BackgroundColor3 = WHITE
		fr.BackgroundTransparency = 1
		fr.BorderSizePixel = 0
		fr.Active = false
		fr.ZIndex = 1
		fr.Parent = g

		local grad = Instance.new("UIGradient")
		grad.Rotation = e.rot
		grad.Color = EDGE_COLOR_SEQ
		grad.Transparency = EDGE_ALPHA_SEQ
		grad.Parent = fr

		table.insert(edgeFrames, fr)
	end

	-- Four corner frost wedges + radiating crystal shards (build first, reach ~25% screen height)
	table.clear(cornerFrames)
	table.clear(shards)
	local corners: { FrostCorner } = {
		{ anchor = Vector2.new(0, 0), pos = UDim2.fromScale(0, 0), rot = 45, baseAngle = 45 }, -- top-left
		{ anchor = Vector2.new(1, 0), pos = UDim2.fromScale(1, 0), rot = 135, baseAngle = 135 }, -- top-right
		{ anchor = Vector2.new(1, 1), pos = UDim2.fromScale(1, 1), rot = 225, baseAngle = 225 }, -- bottom-right
		{ anchor = Vector2.new(0, 1), pos = UDim2.fromScale(0, 1), rot = 315, baseAngle = 315 }, -- bottom-left
	}
	local shardSpecs = {
		{ offset = -26, maxLen = 0.17, thick = 0.02 },
		{ offset = 0, maxLen = 0.22, thick = 0.026 },
		{ offset = 26, maxLen = 0.16, thick = 0.02 },
	}
	for _, c in corners do
		local cfr = Instance.new("Frame")
		cfr.Name = "FrostCorner"
		cfr.AnchorPoint = c.anchor
		cfr.Position = c.pos
		cfr.SizeConstraint = Enum.SizeConstraint.RelativeYY
		cfr.Size = UDim2.fromScale(CORNER_MIN_SIZE, CORNER_MIN_SIZE)
		cfr.BackgroundColor3 = WHITE
		cfr.BackgroundTransparency = 1
		cfr.BorderSizePixel = 0
		cfr.Active = false
		cfr.ZIndex = 2
		cfr.Parent = g

		local cgrad = Instance.new("UIGradient")
		cgrad.Rotation = c.rot
		cgrad.Color = CORNER_COLOR_SEQ
		cgrad.Transparency = CORNER_ALPHA_SEQ
		cgrad.Parent = cfr

		table.insert(cornerFrames, cfr)

		for _, spec in shardSpecs do
			local sfr = Instance.new("Frame")
			sfr.Name = "FrostShard"
			sfr.AnchorPoint = Vector2.new(0, 0.5)
			sfr.Position = c.pos
			sfr.SizeConstraint = Enum.SizeConstraint.RelativeYY
			sfr.Size = UDim2.fromScale(0.05, spec.thick)
			sfr.Rotation = c.baseAngle + spec.offset
			sfr.BackgroundColor3 = WHITE
			sfr.BackgroundTransparency = 1
			sfr.BorderSizePixel = 0
			sfr.Active = false
			sfr.ZIndex = 3
			sfr.Parent = g

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.5, 0)
			corner.Parent = sfr

			local sgrad = Instance.new("UIGradient")
			sgrad.Rotation = 0
			sgrad.Color = SHARD_COLOR_SEQ
			sgrad.Transparency = SHARD_ALPHA_SEQ
			sgrad.Parent = sfr

			table.insert(shards, {
				frame = sfr,
				maxLen = spec.maxLen,
				thick = spec.thick,
			})
		end
	end

	-- Bright 4-point crystal sparkles: 12 bigger ones clustered near the 4 corners + 8 smaller drifting along edges
	table.clear(sparkles)
	local cornerOffsets = {
		{ u = 0.032, v = 0.055, sz = 12 },
		{ u = 0.078, v = 0.038, sz = 9 },
		{ u = 0.052, v = 0.125, sz = 10 },
	}
	for cornerIdx = 1, 4 do
		for j, off in cornerOffsets do
			local idx = (cornerIdx - 1) * 3 + j
			local holder, parts = makeCrystalSparkle(g, off.sz, 4)
			table.insert(sparkles, {
				holder = holder,
				parts = parts,
				isCorner = true,
				edge = cornerIdx,
				u = off.u,
				v = off.v,
				speed = 0,
				phase = idx * 1.29,
				twinkle = 2.1 + (idx % 4) * 0.5,
				maxAlpha = 0.92,
			})
		end
	end

	for i = 1, 8 do
		local edge = ((i - 1) % 4) + 1
		local slot = math.floor((i - 1) / 4) -- 0, 1
		local sz = 6 + (i % 3)
		local holder, parts = makeCrystalSparkle(g, sz, 4)
		table.insert(sparkles, {
			holder = holder,
			parts = parts,
			isCorner = false,
			edge = edge,
			u = 0.24 + slot * 0.44 + ((i * 19) % 9) * 0.01,
			v = 0.02 + ((i * 7) % 5) * 0.012,
			speed = 0.01 + (i % 3) * 0.004,
			phase = i * 1.53,
			twinkle = 1.7 + (i % 4) * 0.45,
			maxAlpha = 0.78,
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

	-- Corners build first, then the edge strips fill in around the perimeter
	local cornerExp = math.clamp(exposure * 1.45, 0, 1)
	local edgeExp = math.clamp((exposure - 0.12) / 0.88, 0, 1)

	local edgeTrans = 1 - edgeExp * MAX_EDGE_ALPHA
	for _, fr in edgeFrames do
		fr.BackgroundTransparency = edgeTrans
	end

	local cornerTrans = 1 - cornerExp * MAX_CORNER_ALPHA
	local cornerSize = CORNER_MIN_SIZE + (CORNER_MAX_SIZE - CORNER_MIN_SIZE) * cornerExp
	for _, cfr in cornerFrames do
		cfr.BackgroundTransparency = cornerTrans
		cfr.Size = UDim2.fromScale(cornerSize, cornerSize)
	end

	local shardTrans = 1 - cornerExp * MAX_SHARD_ALPHA
	local shardGrow = 0.35 + 0.65 * cornerExp
	for _, sh in shards do
		sh.frame.BackgroundTransparency = shardTrans
		sh.frame.Size = UDim2.fromScale(sh.maxLen * shardGrow, sh.thick)
	end

	sparkT += dt
	for _, sp in sparkles do
		local sway = math.sin(sparkT * 0.9 + sp.phase) * 0.006
		if sp.isCorner then
			local sx = sp.u + sway * 0.6
			local sy = sp.v + math.cos(sparkT * 0.8 + sp.phase) * 0.006
			if sp.edge == 1 then
				sp.holder.Position = UDim2.fromScale(sx, sy)
			elseif sp.edge == 2 then
				sp.holder.Position = UDim2.fromScale(1 - sx, sy)
			elseif sp.edge == 3 then
				sp.holder.Position = UDim2.fromScale(1 - sx, 1 - sy)
			else
				sp.holder.Position = UDim2.fromScale(sx, 1 - sy)
			end
		else
			local u = (sp.u + sparkT * sp.speed) % 0.72 + 0.14
			local depth = math.clamp(sp.v + sway, 0.015, 0.085)
			if sp.edge == 1 then
				sp.holder.Position = UDim2.fromScale(u, depth)
			elseif sp.edge == 2 then
				sp.holder.Position = UDim2.fromScale(u, 1 - depth)
			elseif sp.edge == 3 then
				sp.holder.Position = UDim2.fromScale(depth * 0.8, u)
			else
				sp.holder.Position = UDim2.fromScale(1 - depth * 0.8, u)
			end
		end

		local weight = if sp.isCorner then cornerExp else edgeExp
		local pulse = 0.4 + 0.6 * (0.5 + 0.5 * math.sin(sparkT * sp.twinkle + sp.phase))
		local alpha = weight * pulse * sp.maxAlpha
		local trans = 1 - alpha
		for _, part in sp.parts do
			part.BackgroundTransparency = trans
		end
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
		for _, cfr in cornerFrames do
			cfr.BackgroundTransparency = 1
		end
		for _, sh in shards do
			sh.frame.BackgroundTransparency = 1
		end
		for _, sp in sparkles do
			for _, part in sp.parts do
				part.BackgroundTransparency = 1
			end
		end
	end
end

local function step(rawDt: number)
	local fs = FlightController.state
	-- Chapter 1 only (#339): a Chapter 2 run reuses the same altitudes (Asteroid Belt 400-600)
	if not fs.active or (fs.chapter or 1) ~= (if COLD then COLD.chapter or 1 else 1) then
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

	-- Mood hysteresis: Tension above 0.5 while in the cold; released below 0.3, or at once
	-- when the drone leaves the band (bandFrom - MOOD_EXIT_MARGIN) or recalls home
	-- (request only inside the band, release below bandFrom - margin: a 15-stud gap, no re-requests)
	local inBand = not fs.diving and fs.y >= BAND_FROM
	local nearBand = not fs.diving and fs.y >= BAND_FROM - MOOD_EXIT_MARGIN
	if not moodActive and exposure > MOOD_ON and inBand then
		moodActive = true
		Mood.request("Cold", "Tension")
	elseif moodActive and (exposure < MOOD_OFF or not nearBand) then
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
