--!strict
-- RiftEntranceController (Stage 11, #501): screen-effect entrances for the five common rifts
-- (R1-R5, plan/00_GAME_DESIGN.md §9) that play before DroneFeedController takes over.
-- Pure code-built visuals (frames, gradients, Lighting ColorCorrection/Blur — no external assets):
--   * R1 Anomaly:      glitch flicker + colour shift (3 hue jumps)               [1.75 s]
--   * R2 Flicker Rift: strobing white light (<= 3 Hz, <= 60 % opacity) + static  [2.00 s]
--   * R3 Static Rift:  "SIGNAL LOST" on black static (~1 s), then "RECONNECTING…" [2.40 s]
--   * R4 Echo Rift:    horizontal screen tears sliding apart + doubled ghost edges [2.10 s]
--   * R5 Mirage Rift:  vertical heat-haze melt waves + colour inversion at peak  [2.30 s]
-- Strobe safety: <= 3 flashes/s everywhere; full-screen bright flash opacity capped at 56 % (<= 60 %).
-- Non-blocking (Active = false on every GuiObject, no buttons) above HUD via UiLayers.Cinematic.
-- Single RenderStepped connection while playing; all Gui, Lighting effects & connections cleaned by Trove.
-- No sounds in this module (added in the audio pass).
-- Studio hook: ReplicatedStorage attribute `DebugRiftEntrance` (1..5 plays that tier, then resets to 0).

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Trove = require(Shared.Util.Trove)
local UiLayers = require(script.Parent.UiLayers)

local RiftEntranceController = {}

-- Strobe-safety ceiling: never allow a full-screen bright flash above 56 % opacity (spec limit: 60 %).
local MAX_FLASH_ALPHA = 0.56
local WHITE = Color3.new(1, 1, 1)
local STROKE_DARK = Color3.fromRGB(6, 10, 18)

local TIER_DURATIONS: { [number]: number } = {
	[1] = 1.75,
	[2] = 2.0,
	[3] = 2.4,
	[4] = 2.1,
	[5] = 2.3,
}

type EdgeSpec = { size: UDim2, pos: UDim2, rot: number }

local SOFT_EDGES: { EdgeSpec } = {
	{ size = UDim2.fromScale(1, 0.24), pos = UDim2.fromScale(0, 0), rot = 90 },
	{ size = UDim2.fromScale(1, 0.24), pos = UDim2.fromScale(0, 0.76), rot = 270 },
	{ size = UDim2.fromScale(0.18, 1), pos = UDim2.fromScale(0, 0), rot = 0 },
	{ size = UDim2.fromScale(0.18, 1), pos = UDim2.fromScale(0.82, 0), rot = 180 },
}

local EDGE_GRAD_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.4, 0.48),
	NumberSequenceKeypoint.new(1, 1),
})

local FLARE_GRAD_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.35, 0.3),
	NumberSequenceKeypoint.new(0.5, 0),
	NumberSequenceKeypoint.new(0.65, 0.3),
	NumberSequenceKeypoint.new(1, 1),
})

local TEAR_LEFT_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.08),
	NumberSequenceKeypoint.new(0.65, 0.45),
	NumberSequenceKeypoint.new(1, 0.92),
})

local TEAR_RIGHT_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.92),
	NumberSequenceKeypoint.new(0.35, 0.45),
	NumberSequenceKeypoint.new(1, 0.08),
})

local MIRAGE_WAVE_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.18, 0.28),
	NumberSequenceKeypoint.new(0.38, 0.84),
	NumberSequenceKeypoint.new(0.54, 0.16),
	NumberSequenceKeypoint.new(0.74, 0.78),
	NumberSequenceKeypoint.new(0.88, 0.32),
	NumberSequenceKeypoint.new(1, 1),
})

local SCANLINE_CYCLES = 8

local function buildScanlineSeq(): NumberSequence
	local keypoints: { NumberSequenceKeypoint } = {}
	local steps = SCANLINE_CYCLES * 2
	for idx = 0, steps do
		local pos = idx / steps
		local trans = if idx % 2 == 1 then 0 else 1
		table.insert(keypoints, NumberSequenceKeypoint.new(pos, trans))
	end
	return NumberSequence.new(keypoints)
end

local SCANLINE_SEQ = buildScanlineSeq()

type TierStep = (elapsed: number, dt: number) -> ()

type Session = {
	trove: any,
	duration: number,
	elapsed: number,
	step: TierStep,
	onDone: (() -> ())?,
	doneFired: boolean,
}

local rng = Random.new()
local activeSession: Session? = nil
local playGen = 0
local started = false
local debugRunId = 0

-- Helpers -------------------------------------------------------------------

local function isValidTier(tier: any): boolean
	return typeof(tier) == "number" and tier == tier and tier >= 1 and tier <= 5 and math.floor(tier) == tier
end

local function smoothstep(edge0: number, edge1: number, x: number): number
	if edge1 <= edge0 then
		return if x >= edge1 then 1 else 0
	end
	local u = math.clamp((x - edge0) / (edge1 - edge0), 0, 1)
	return u * u * (3 - 2 * u)
end

local function envelope(t: number, fadeIn: number, fadeOutStart: number, duration: number): number
	local inW = smoothstep(0, fadeIn, t)
	local outW = 1 - smoothstep(fadeOutStart, duration, t)
	return inW * outW
end

local function fireDone(cb: (() -> ())?)
	if not cb then
		return
	end
	local result = table.pack(pcall(cb))
	if not result[1] then
		warn("[RiftEntranceController] onDone callback failed: " .. tostring(result[2]))
	end
end

local function makeFrame(name: string, parent: Instance, zIndex: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Active = false
	f.BorderSizePixel = 0
	f.ZIndex = zIndex
	f.Parent = parent
	return f
end

local function makeLabel(name: string, parent: Instance, zIndex: number): TextLabel
	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.Active = false
	lbl.BackgroundTransparency = 1
	lbl.BorderSizePixel = 0
	lbl.ZIndex = zIndex
	lbl.Parent = parent
	return lbl
end

local function makeColorCorrection(trove: any, name: string): ColorCorrectionEffect
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = name
	cc.Enabled = true
	cc.TintColor = WHITE
	cc.Brightness = 0
	cc.Contrast = 0
	cc.Saturation = 0
	cc.Parent = Lighting
	trove:Add(cc)
	return cc
end

local function makeBlur(trove: any, name: string): BlurEffect
	local blur = Instance.new("BlurEffect")
	blur.Name = name
	blur.Enabled = true
	blur.Size = 0
	blur.Parent = Lighting
	trove:Add(blur)
	return blur
end

local function makeSoftEdges(parent: Instance, name: string, color: Color3, zIndex: number): { Frame }
	local frames: { Frame } = {}
	for _, spec in SOFT_EDGES do
		local fr = makeFrame(name, parent, zIndex)
		fr.BackgroundColor3 = color
		fr.BackgroundTransparency = 1
		fr.Position = spec.pos
		fr.Size = spec.size
		local grad = Instance.new("UIGradient")
		grad.Rotation = spec.rot
		grad.Transparency = EDGE_GRAD_SEQ
		grad.Parent = fr
		table.insert(frames, fr)
	end
	return frames
end

local function makeScanlineBands(parent: Instance, count: number, color: Color3, zIndex: number): { Frame }
	local holder = makeFrame("Scanlines", parent, zIndex)
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromScale(1, 1)
	local bands: { Frame } = {}
	local bandH = 1 / count
	for idx = 1, count do
		local band = makeFrame("Band", holder, zIndex)
		band.BackgroundColor3 = color
		band.BackgroundTransparency = 1
		band.Position = UDim2.fromScale(0, (idx - 1) * bandH)
		band.Size = UDim2.fromScale(1, bandH + 0.002)
		local grad = Instance.new("UIGradient")
		grad.Rotation = 90
		grad.Transparency = SCANLINE_SEQ
		grad.Parent = band
		table.insert(bands, band)
	end
	return bands
end

-- Tier 1: R1 Anomaly — glitch flicker + colour shift (3 hue jumps) ----------

type R1Jump = {
	startT: number,
	endT: number,
	tint: Color3,
	edge: Color3,
	accent: Color3,
	sat: number,
	con: number,
	blur: number,
}

local R1_JUMPS: { R1Jump } = {
	{
		startT = 0.18,
		endT = 0.64,
		tint = Color3.fromRGB(130, 255, 240),
		edge = Color3.fromRGB(65, 235, 255),
		accent = Color3.fromRGB(110, 255, 245),
		sat = 0.35,
		con = 0.2,
		blur = 1.8,
	},
	{
		startT = 0.64,
		endT = 1.12,
		tint = Color3.fromRGB(255, 130, 248),
		edge = Color3.fromRGB(230, 85, 255),
		accent = Color3.fromRGB(255, 115, 230),
		sat = 0.55,
		con = 0.34,
		blur = 3.6,
	},
	{
		startT = 1.12,
		endT = 1.5,
		tint = Color3.fromRGB(212, 255, 125),
		edge = Color3.fromRGB(165, 255, 90),
		accent = Color3.fromRGB(230, 255, 125),
		sat = 0.42,
		con = 0.24,
		blur = 2.0,
	},
}

local R1_GLITCH_COLORS: { Color3 } = {
	Color3.fromRGB(90, 245, 255),
	Color3.fromRGB(255, 95, 235),
	Color3.fromRGB(190, 255, 100),
	Color3.fromRGB(240, 248, 255),
}

type R1Bar = { main: Frame, echo: Frame, baseAlpha: number }
type R1Block = { frame: Frame, baseAlpha: number }

local function buildTier1(gui: ScreenGui, trove: any): TierStep
	local duration = TIER_DURATIONS[1]
	local cc = makeColorCorrection(trove, "RiftEntranceR1CC")
	local blur = makeBlur(trove, "RiftEntranceR1Blur")

	local veil = makeFrame("AnomalyVeil", gui, 1)
	veil.Size = UDim2.fromScale(1, 1)
	veil.BackgroundColor3 = R1_JUMPS[1].edge
	veil.BackgroundTransparency = 1

	local edges = makeSoftEdges(gui, "AnomalyEdge", R1_JUMPS[1].edge, 2)
	local scanlines = makeScanlineBands(gui, 6, Color3.fromRGB(10, 18, 28), 3)

	local glitchHolder = makeFrame("GlitchLayer", gui, 4)
	glitchHolder.BackgroundTransparency = 1
	glitchHolder.Size = UDim2.fromScale(1, 1)
	glitchHolder.ClipsDescendants = true

	local bars: { R1Bar } = {}
	for _ = 1, 8 do
		local main = makeFrame("GlitchBar", glitchHolder, 4)
		main.BackgroundTransparency = 1
		main.Visible = false
		local echo = makeFrame("GlitchEcho", glitchHolder, 4)
		echo.BackgroundTransparency = 1
		echo.Visible = false
		table.insert(bars, { main = main, echo = echo, baseAlpha = 0.3 })
	end

	local blocks: { R1Block } = {}
	for _ = 1, 10 do
		local blk = makeFrame("GlitchBlock", glitchHolder, 5)
		blk.BackgroundTransparency = 1
		blk.Visible = false
		table.insert(blocks, { frame = blk, baseAlpha = 0.35 })
	end

	local glitchTimer = 0
	local lastJumpIdx = 0

	local function randomizeGlitch(intensity: number, jumpAccent: Color3, burst: boolean)
		local activeBars = if burst then #bars else math.clamp(math.floor(3 + 4 * intensity), 2, #bars)
		for idx, bar in bars do
			if idx <= activeBars then
				local h = if burst then rng:NextNumber(0.018, 0.062) else rng:NextNumber(0.008, 0.036)
				local y = rng:NextNumber(0.04, 0.96 - h)
				local shift = rng:NextNumber(-0.06, 0.06) * (if burst then 1.4 else 1)
				local col = if rng:NextNumber() < 0.45
					then jumpAccent
					else R1_GLITCH_COLORS[rng:NextInteger(1, #R1_GLITCH_COLORS)]
				local echoCol = R1_GLITCH_COLORS[rng:NextInteger(1, #R1_GLITCH_COLORS)]
				bar.baseAlpha = rng:NextNumber(0.22, if burst then 0.5 else 0.4)
				bar.main.BackgroundColor3 = col
				bar.main.Size = UDim2.fromScale(1.08, h)
				bar.main.Position = UDim2.fromScale(-0.04 + shift, y)
				bar.main.Visible = true
				bar.echo.BackgroundColor3 = echoCol
				bar.echo.Size = UDim2.fromScale(1.08, math.max(0.004, h * 0.45))
				bar.echo.Position = UDim2.fromScale(-0.04 - shift * 0.85, y + h * 0.25)
				bar.echo.Visible = true
			else
				bar.main.Visible = false
				bar.echo.Visible = false
			end
		end

		local activeBlocks = if burst then #blocks else math.clamp(math.floor(4 + 5 * intensity), 3, #blocks)
		for idx, blk in blocks do
			if idx <= activeBlocks then
				local w = rng:NextNumber(0.025, 0.14)
				local h = rng:NextNumber(0.01, 0.042)
				blk.baseAlpha = rng:NextNumber(0.24, 0.48)
				blk.frame.BackgroundColor3 = if rng:NextNumber() < 0.5
					then jumpAccent
					else R1_GLITCH_COLORS[rng:NextInteger(1, #R1_GLITCH_COLORS)]
				blk.frame.Size = UDim2.fromScale(w, h)
				blk.frame.Position = UDim2.fromScale(rng:NextNumber(0.02, 0.98 - w), rng:NextNumber(0.05, 0.95 - h))
				blk.frame.Visible = true
			else
				blk.frame.Visible = false
			end
		end
	end

	return function(elapsed: number, dt: number)
		local env = envelope(elapsed, 0.14, 1.48, duration)

		-- Pick active hue jump (3 distinct jumps across the effect)
		local jumpIdx = 0
		local jump: R1Jump? = nil
		for idx, spec in R1_JUMPS do
			if elapsed >= spec.startT and elapsed < spec.endT then
				jumpIdx = idx
				jump = spec
				break
			end
		end

		local isBurst = false
		if jumpIdx ~= lastJumpIdx and jumpIdx > 0 then
			lastJumpIdx = jumpIdx
			isBurst = true
		end

		local activeAccent = if jump then jump.accent else R1_JUMPS[1].accent
		local activeEdge = if jump
			then jump.edge
			elseif elapsed < R1_JUMPS[1].startT then R1_JUMPS[1].edge
			else R1_JUMPS[3].edge

		glitchTimer -= dt
		if isBurst or glitchTimer <= 0 then
			randomizeGlitch(env, activeAccent, isBurst)
			glitchTimer = rng:NextNumber(0.09, 0.13)
		end

		-- Apply hue shift + Lighting effects
		if jump then
			local jumpFade = math.min(1, (elapsed - jump.startT) / 0.05)
			local strength = env * jumpFade
			cc.TintColor = WHITE:Lerp(jump.tint, strength)
			cc.Saturation = jump.sat * strength
			cc.Contrast = jump.con * strength
			cc.Brightness = 0.04 * strength
			blur.Size = jump.blur * strength
			veil.BackgroundColor3 = jump.edge
			veil.BackgroundTransparency = 1 - 0.18 * strength
		else
			local tailW = env * 0.45
			local tailTint = if elapsed < R1_JUMPS[1].startT then R1_JUMPS[1].tint else R1_JUMPS[3].tint
			cc.TintColor = WHITE:Lerp(tailTint, tailW)
			cc.Saturation = 0.15 * tailW
			cc.Contrast = 0.1 * tailW
			cc.Brightness = 0
			blur.Size = 1.0 * tailW
			veil.BackgroundColor3 = activeEdge
			veil.BackgroundTransparency = 1 - 0.08 * tailW
		end

		local edgeTrans = 1 - 0.42 * env
		for _, ef in edges do
			ef.BackgroundColor3 = activeEdge
			ef.BackgroundTransparency = edgeTrans
		end

		local scanTrans = 1 - 0.14 * env
		for _, sb in scanlines do
			sb.BackgroundTransparency = scanTrans
		end

		for _, bar in bars do
			if bar.main.Visible then
				bar.main.BackgroundTransparency = 1 - bar.baseAlpha * env
				bar.echo.BackgroundTransparency = 1 - bar.baseAlpha * 0.72 * env
			end
		end
		for _, blk in blocks do
			if blk.frame.Visible then
				blk.frame.BackgroundTransparency = 1 - blk.baseAlpha * env
			end
		end
	end
end

-- Tier 2: R2 Flicker Rift — strobing white light (<= 3 Hz, <= 60 %) + static

type R2Pulse = { at: number, peak: number }

-- 4 pulses spaced 0.45 s apart (= 2.22 Hz, strictly <= 3 Hz) and peak <= 0.56 (<= 60 %)
local R2_PULSES: { R2Pulse } = {
	{ at = 0.25, peak = 0.38 },
	{ at = 0.7, peak = 0.5 },
	{ at = 1.15, peak = 0.56 },
	{ at = 1.6, peak = 0.34 },
}

local R2_STATIC_COLORS: { Color3 } = {
	Color3.fromRGB(245, 250, 255),
	Color3.fromRGB(200, 215, 232),
	Color3.fromRGB(130, 145, 165),
	Color3.fromRGB(28, 36, 48),
}

type StaticPiece = { frame: Frame, isLine: boolean, baseAlpha: number }

local function sampleR2Strobe(elapsed: number): number
	local best = 0
	for _, p in R2_PULSES do
		local d = elapsed - p.at
		local val = 0
		if d >= -0.06 and d < 0 then
			-- fast smooth rise over 0.06 s
			local u = (d + 0.06) / 0.06
			val = p.peak * u * u
		elseif d >= 0 and d < 0.24 then
			-- smooth decay over 0.24 s
			local u = 1 - d / 0.24
			val = p.peak * u * u
		end
		if val > best then
			best = val
		end
	end
	return math.min(best, MAX_FLASH_ALPHA)
end

local function buildTier2(gui: ScreenGui, trove: any): TierStep
	local duration = TIER_DURATIONS[2]
	local cc = makeColorCorrection(trove, "RiftEntranceR2CC")
	local blur = makeBlur(trove, "RiftEntranceR2Blur")

	-- Full-screen white light strobe (hard-clamped <= 56 % opacity)
	local flashFrame = makeFrame("WhiteStrobe", gui, 2)
	flashFrame.Size = UDim2.fromScale(1, 1)
	flashFrame.BackgroundColor3 = Color3.fromRGB(242, 248, 255)
	flashFrame.BackgroundTransparency = 1

	-- Soft horizontal light flare across centre for optical bloom feel
	local flareBand = makeFrame("LightFlare", gui, 3)
	flareBand.AnchorPoint = Vector2.new(0.5, 0.5)
	flareBand.Position = UDim2.fromScale(0.5, 0.5)
	flareBand.Size = UDim2.fromScale(1, 0.35)
	flareBand.BackgroundColor3 = WHITE
	flareBand.BackgroundTransparency = 1
	local flareGrad = Instance.new("UIGradient")
	flareGrad.Rotation = 90
	flareGrad.Transparency = FLARE_GRAD_SEQ
	flareGrad.Parent = flareBand

	local edges = makeSoftEdges(gui, "FlickerEdge", Color3.fromRGB(220, 240, 255), 3)

	-- Monochrome TV static snow (16 speckles + 12 thin horizontal snow lines)
	local staticHolder = makeFrame("StaticLayer", gui, 4)
	staticHolder.BackgroundTransparency = 1
	staticHolder.Size = UDim2.fromScale(1, 1)
	local pieces: { StaticPiece } = {}
	for _ = 1, 16 do
		local blk = makeFrame("SnowBlock", staticHolder, 4)
		blk.BackgroundTransparency = 1
		table.insert(pieces, { frame = blk, isLine = false, baseAlpha = 0.45 })
	end
	for _ = 1, 12 do
		local ln = makeFrame("SnowLine", staticHolder, 4)
		ln.BackgroundTransparency = 1
		table.insert(pieces, { frame = ln, isLine = true, baseAlpha = 0.4 })
	end

	local staticTimer = 0

	local function refreshStatic()
		for _, sp in pieces do
			sp.frame.BackgroundColor3 = R2_STATIC_COLORS[rng:NextInteger(1, #R2_STATIC_COLORS)]
			if sp.isLine then
				local w = rng:NextNumber(0.12, 0.58)
				local hPx = if rng:NextNumber() < 0.35 then 2 else 1
				sp.baseAlpha = rng:NextNumber(0.28, 0.56)
				sp.frame.Size = UDim2.new(w, 0, 0, hPx)
				sp.frame.Position = UDim2.fromScale(rng:NextNumber(0, 1 - w), rng:NextNumber(0.02, 0.98))
			else
				local w = rng:NextNumber(0.012, 0.055)
				local h = rng:NextNumber(0.008, 0.028)
				sp.baseAlpha = rng:NextNumber(0.32, 0.62)
				sp.frame.Size = UDim2.fromScale(w, h)
				sp.frame.Position = UDim2.fromScale(rng:NextNumber(0, 1 - w), rng:NextNumber(0, 1 - h))
			end
		end
	end

	return function(elapsed: number, dt: number)
		local env = envelope(elapsed, 0.16, 1.68, duration)
		local pulseAlpha = math.min(sampleR2Strobe(elapsed), MAX_FLASH_ALPHA)
		local pulseNorm = pulseAlpha / MAX_FLASH_ALPHA

		staticTimer -= dt
		if staticTimer <= 0 then
			refreshStatic()
			staticTimer = 0.06
		end

		-- Full-screen strobe capped <= 0.56 opacity (BackgroundTransparency >= 0.44)
		flashFrame.BackgroundTransparency = 1 - pulseAlpha

		-- Center light flare breathes with strobe (kept gentle so total brightness stays comfortable)
		flareBand.Size = UDim2.fromScale(1, 0.2 + 0.3 * pulseNorm)
		flareBand.BackgroundTransparency = 1 - (0.28 * pulseNorm)

		local edgeAlpha = math.min(0.48, 0.14 * env + 0.34 * pulseNorm)
		for _, ef in edges do
			ef.BackgroundTransparency = 1 - edgeAlpha
		end

		local staticBoost = 0.68 + 0.32 * pulseNorm
		for _, sp in pieces do
			sp.frame.BackgroundTransparency = 1 - math.clamp(sp.baseAlpha * env * staticBoost, 0, 0.72)
		end

		-- Lighting: bright washed-out pulse + desaturated cold tint
		cc.Brightness = 0.2 * pulseNorm
		cc.Contrast = 0.26 * pulseNorm
		cc.Saturation = -0.58 * env
		cc.TintColor = WHITE:Lerp(Color3.fromRGB(220, 238, 255), env * 0.6)
		blur.Size = 4.5 * pulseNorm
	end
end

-- Tier 3: R3 Static Rift — "SIGNAL LOST" on black static (~1 s), then "RECONNECTING…"

local R3_LOST_RED = Color3.fromRGB(255, 72, 82)
local R3_RECON_CYAN = Color3.fromRGB(115, 232, 255)
local R3_TEXT_WHITE = Color3.fromRGB(238, 245, 255)
local R3_SUB_RED = Color3.fromRGB(255, 165, 170)
local R3_SUB_CYAN = Color3.fromRGB(165, 232, 255)

local R3_STATIC_COLORS: { Color3 } = {
	Color3.fromRGB(210, 220, 234),
	Color3.fromRGB(145, 156, 172),
	Color3.fromRGB(85, 95, 112),
	Color3.fromRGB(48, 55, 68),
}

local function buildTier3(gui: ScreenGui, trove: any): TierStep
	local duration = TIER_DURATIONS[3]
	local cc = makeColorCorrection(trove, "RiftEntranceR3CC")

	-- Dark black static screen (dark backdrop, not a bright flash)
	local backdrop = makeFrame("BlackStaticBg", gui, 1)
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.fromRGB(7, 9, 14)
	backdrop.BackgroundTransparency = 1

	-- Static snow grains & horizontal CRT interference lines
	local staticHolder = makeFrame("StaticSnow", gui, 2)
	staticHolder.BackgroundTransparency = 1
	staticHolder.Size = UDim2.fromScale(1, 1)
	local pieces: { StaticPiece } = {}
	for _ = 1, 20 do
		local blk = makeFrame("Grain", staticHolder, 2)
		blk.BackgroundTransparency = 1
		table.insert(pieces, { frame = blk, isLine = false, baseAlpha = 0.35 })
	end
	for _ = 1, 14 do
		local ln = makeFrame("TrackLine", staticHolder, 2)
		ln.BackgroundTransparency = 1
		table.insert(pieces, { frame = ln, isLine = true, baseAlpha = 0.32 })
	end

	-- Rolling CRT hum bar + subtle scanlines
	local humBar = makeFrame("HumBar", gui, 3)
	humBar.Size = UDim2.fromScale(1, 0.16)
	humBar.Position = UDim2.fromScale(0, 0)
	humBar.BackgroundColor3 = Color3.fromRGB(160, 180, 205)
	humBar.BackgroundTransparency = 1
	local humGrad = Instance.new("UIGradient")
	humGrad.Rotation = 90
	humGrad.Transparency = FLARE_GRAD_SEQ
	humGrad.Parent = humBar

	local scanlines = makeScanlineBands(gui, 8, Color3.fromRGB(2, 4, 8), 3)

	-- Subtle cyan lock-in wash on reconnect (capped <= 22 % opacity)
	local lockWash = makeFrame("LockWash", gui, 4)
	lockWash.Size = UDim2.fromScale(1, 1)
	lockWash.BackgroundColor3 = R3_RECON_CYAN
	lockWash.BackgroundTransparency = 1

	-- Centered telemetry readout (responsive for PC 1920x1080 and iPhone 7 667x375)
	local centerBox = makeFrame("TelemetryBox", gui, 5)
	centerBox.AnchorPoint = Vector2.new(0.5, 0.5)
	centerBox.Position = UDim2.fromScale(0.5, 0.5)
	centerBox.Size = UDim2.fromScale(0.76, 0.34)
	centerBox.BackgroundTransparency = 1

	local topRule = makeFrame("TopRule", centerBox, 5)
	topRule.AnchorPoint = Vector2.new(0.5, 0)
	topRule.Position = UDim2.fromScale(0.5, 0.04)
	topRule.Size = UDim2.new(0.42, 0, 0, 2)
	topRule.BackgroundColor3 = R3_LOST_RED
	topRule.BackgroundTransparency = 1

	local tagLabel = makeLabel("StatusTag", centerBox, 5)
	tagLabel.AnchorPoint = Vector2.new(0.5, 0)
	tagLabel.Position = UDim2.fromScale(0.5, 0.12)
	tagLabel.Size = UDim2.fromScale(0.8, 0.14)
	tagLabel.Font = Enum.Font.Code
	tagLabel.Text = "● CARRIER DROPPED"
	tagLabel.TextColor3 = R3_LOST_RED
	tagLabel.TextScaled = true
	tagLabel.TextTransparency = 1
	local tagLimit = Instance.new("UITextSizeConstraint")
	tagLimit.MinTextSize = 10
	tagLimit.MaxTextSize = 18
	tagLimit.Parent = tagLabel

	local mainLabel = makeLabel("Headline", centerBox, 5)
	mainLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	mainLabel.Position = UDim2.fromScale(0.5, 0.48)
	mainLabel.Size = UDim2.fromScale(0.95, 0.38)
	mainLabel.Font = Enum.Font.GothamBlack
	mainLabel.Text = "SIGNAL LOST"
	mainLabel.TextColor3 = R3_TEXT_WHITE
	mainLabel.TextScaled = true
	mainLabel.TextTransparency = 1
	local mainLimit = Instance.new("UITextSizeConstraint")
	mainLimit.MinTextSize = 18
	mainLimit.MaxTextSize = 54
	mainLimit.Parent = mainLabel
	local mainStroke = Instance.new("UIStroke")
	mainStroke.Color = STROKE_DARK
	mainStroke.Thickness = 2
	mainStroke.Transparency = 1
	mainStroke.Parent = mainLabel

	local subLabel = makeLabel("SubReadout", centerBox, 5)
	subLabel.AnchorPoint = Vector2.new(0.5, 0)
	subLabel.Position = UDim2.fromScale(0.5, 0.72)
	subLabel.Size = UDim2.fromScale(0.85, 0.14)
	subLabel.Font = Enum.Font.Code
	subLabel.Text = "NO DRONE TELEMETRY"
	subLabel.TextColor3 = R3_SUB_RED
	subLabel.TextScaled = true
	subLabel.TextTransparency = 1
	local subLimit = Instance.new("UITextSizeConstraint")
	subLimit.MinTextSize = 10
	subLimit.MaxTextSize = 18
	subLimit.Parent = subLabel

	local barTrack = makeFrame("ProgressTrack", centerBox, 5)
	barTrack.AnchorPoint = Vector2.new(0.5, 0)
	barTrack.Position = UDim2.fromScale(0.5, 0.9)
	barTrack.Size = UDim2.new(0.46, 0, 0, 5)
	barTrack.BackgroundColor3 = Color3.fromRGB(24, 38, 52)
	barTrack.BackgroundTransparency = 1
	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(1, 0)
	trackCorner.Parent = barTrack

	local barFill = makeFrame("ProgressFill", barTrack, 5)
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = R3_RECON_CYAN
	barFill.BackgroundTransparency = 1
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(1, 0)
	fillCorner.Parent = barFill

	local staticTimer = 0
	local jitterTimer = 0

	local function refreshStatic()
		for _, sp in pieces do
			sp.frame.BackgroundColor3 = R3_STATIC_COLORS[rng:NextInteger(1, #R3_STATIC_COLORS)]
			if sp.isLine then
				local w = rng:NextNumber(0.18, 0.92)
				local hPx = if rng:NextNumber() < 0.3 then 2 else 1
				sp.baseAlpha = rng:NextNumber(0.18, 0.45)
				sp.frame.Size = UDim2.new(w, 0, 0, hPx)
				sp.frame.Position = UDim2.fromScale(rng:NextNumber(0, 1 - w), rng:NextNumber(0, 0.99))
			else
				local w = rng:NextNumber(0.015, 0.065)
				local h = rng:NextNumber(0.008, 0.032)
				sp.baseAlpha = rng:NextNumber(0.18, 0.48)
				sp.frame.Size = UDim2.fromScale(w, h)
				sp.frame.Position = UDim2.fromScale(rng:NextNumber(0, 1 - w), rng:NextNumber(0, 1 - h))
			end
		end
	end

	return function(elapsed: number, dt: number)
		staticTimer -= dt
		if staticTimer <= 0 then
			refreshStatic()
			staticTimer = 0.065
		end

		jitterTimer -= dt
		if jitterTimer <= 0 then
			local jx = if elapsed < 2.0 then rng:NextInteger(-2, 2) else 0
			mainLabel.Position = UDim2.new(0.5, jx, 0.48, 0)
			jitterTimer = 0.14
		end

		-- Phase weights:
		--   0.00..0.26: breakup into black static
		--   0.26..1.32: "SIGNAL LOST" (~1.06 s)
		--   1.32..2.04: "RECONNECTING…" (~0.72 s)
		--   2.04..2.40: signal restored, fade cleanly back
		local bgAlpha: number
		if elapsed < 0.26 then
			bgAlpha = 0.94 * smoothstep(0, 0.26, elapsed)
		elseif elapsed < 1.32 then
			bgAlpha = 0.94
		elseif elapsed < 2.04 then
			local reconP = (elapsed - 1.32) / (2.04 - 1.32)
			bgAlpha = 0.94 - 0.24 * reconP
		else
			local fadeP = smoothstep(2.04, duration, elapsed)
			bgAlpha = 0.7 * (1 - fadeP)
		end

		local snowAlpha = envelope(elapsed, 0.12, 2.02, duration)
		backdrop.BackgroundTransparency = 1 - bgAlpha

		for _, sp in pieces do
			sp.frame.BackgroundTransparency = 1 - sp.baseAlpha * snowAlpha
		end

		local humY = ((elapsed * 0.55) % 1.2) - 0.15
		humBar.Position = UDim2.fromScale(0, humY)
		humBar.BackgroundTransparency = 1 - 0.12 * snowAlpha

		local scanTrans = 1 - 0.26 * snowAlpha
		for _, sb in scanlines do
			sb.BackgroundTransparency = scanTrans
		end

		-- Text & progress bar state
		local textAlpha = 0
		if elapsed >= 0.22 and elapsed < 1.32 then
			-- SIGNAL LOST phase (~1.06 s)
			textAlpha = smoothstep(0.22, 0.3, elapsed)
			local dotOn = (elapsed % 0.5) < 0.28 -- 2 Hz blink (<= 3 Hz)
			topRule.BackgroundColor3 = R3_LOST_RED
			tagLabel.TextColor3 = R3_LOST_RED
			tagLabel.Text = if dotOn then "● CARRIER DROPPED" else "○ CARRIER DROPPED"
			mainLabel.Text = "SIGNAL LOST"
			mainLabel.TextColor3 = R3_TEXT_WHITE
			subLabel.Text = "NO DRONE TELEMETRY"
			subLabel.TextColor3 = R3_SUB_RED
			barTrack.BackgroundTransparency = 1
			barFill.BackgroundTransparency = 1
		elseif elapsed >= 1.32 then
			-- RECONNECTING… phase -> fade out
			local reconP = math.clamp((elapsed - 1.32) / (2.04 - 1.32), 0, 1)
			textAlpha = 1 - smoothstep(2.04, 2.26, elapsed)
			local dotOn = (elapsed % 0.5) < 0.28 -- 2 Hz blink (<= 3 Hz)
			topRule.BackgroundColor3 = R3_RECON_CYAN
			tagLabel.TextColor3 = R3_RECON_CYAN
			tagLabel.Text = if dotOn then "● LINK RESTORING" else "○ LINK RESTORING"
			mainLabel.Text = "RECONNECTING…"
			mainLabel.TextColor3 = R3_RECON_CYAN:Lerp(WHITE, 0.35)
			subLabel.Text = string.format("DRONE FEED LOCK // %d%%", math.floor(reconP * 100 + 0.5))
			subLabel.TextColor3 = R3_SUB_CYAN
			barTrack.BackgroundTransparency = 1 - 0.85 * textAlpha
			barFill.BackgroundTransparency = 1 - textAlpha
			barFill.Size = UDim2.fromScale(reconP, 1)
		end

		topRule.BackgroundTransparency = 1 - 0.85 * textAlpha
		tagLabel.TextTransparency = 1 - 0.9 * textAlpha
		mainLabel.TextTransparency = 1 - textAlpha
		mainStroke.Transparency = 1 - 0.8 * textAlpha
		subLabel.TextTransparency = 1 - 0.88 * textAlpha

		-- Brief gentle cyan lock-in wash right as feed comes back (max 22 % opacity)
		local lockAlpha = 0
		if elapsed >= 1.98 and elapsed < 2.32 then
			local lp = (elapsed - 1.98) / 0.34
			lockAlpha = 0.22 * math.sin(lp * math.pi)
		end
		lockWash.BackgroundTransparency = 1 - lockAlpha

		-- Lighting desaturates & darkens during dropout, then returns smoothly
		cc.Saturation = -0.82 * bgAlpha
		cc.Brightness = -0.22 * bgAlpha + 0.06 * lockAlpha / 0.22
		cc.Contrast = 0.16 * snowAlpha
		cc.TintColor = WHITE:Lerp(R3_RECON_CYAN, lockAlpha)
	end
end

-- Tier 4: R4 Echo Rift — screen tears (sliding strips) + doubled ghost edges

type TearStrip = {
	frame: Frame,
	seam: Frame,
	dir: number,
	amp: number,
	phase: number,
	baseAlpha: number,
}

type GhostEdge = {
	container: Frame,
	borders: { Frame },
	glows: { Frame },
}

local R4_CYAN = Color3.fromRGB(95, 232, 255)
local R4_VIOLET = Color3.fromRGB(210, 120, 255)
local R4_STRIP_HEIGHTS: { number } = {
	0.075,
	0.09,
	0.065,
	0.105,
	0.08,
	0.095,
	0.07,
	0.1,
	0.085,
	0.075,
	0.09,
	0.07,
}

local function makeGhostPerimeter(parent: Instance, name: string, color: Color3, zIndex: number): GhostEdge
	local container = makeFrame(name, parent, zIndex)
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.Position = UDim2.fromScale(0.5, 0.5)
	container.Size = UDim2.fromScale(1, 1)
	container.BackgroundTransparency = 1

	local borders: { Frame } = {}
	local glows = makeSoftEdges(container, "EdgeGlow", color, zIndex)

	-- Crisp 2 px outline around the four edges of the ghost screen frame
	local topB = makeFrame("Top", container, zIndex + 1)
	topB.Size = UDim2.new(1, 0, 0, 2)
	topB.Position = UDim2.fromScale(0, 0)
	local botB = makeFrame("Bottom", container, zIndex + 1)
	botB.Size = UDim2.new(1, 0, 0, 2)
	botB.Position = UDim2.new(0, 0, 1, -2)
	local leftB = makeFrame("Left", container, zIndex + 1)
	leftB.Size = UDim2.new(0, 2, 1, 0)
	leftB.Position = UDim2.fromScale(0, 0)
	local rightB = makeFrame("Right", container, zIndex + 1)
	rightB.Size = UDim2.new(0, 2, 1, 0)
	rightB.Position = UDim2.new(1, -2, 0, 0)

	local rawBorders = { topB, botB, leftB, rightB }
	for _, b in rawBorders do
		b.BackgroundColor3 = color:Lerp(WHITE, 0.35)
		b.BackgroundTransparency = 1
		table.insert(borders, b)
	end

	-- Four corner L-brackets to make the doubled ghost screen silhouette unmistakable
	local cornerSize = 0.055
	local corners: { { pos: UDim2, hSize: UDim2, vSize: UDim2, hPos: UDim2, vPos: UDim2 } } = {
		{
			pos = UDim2.fromScale(0.025, 0.035),
			hSize = UDim2.new(cornerSize, 0, 0, 3),
			vSize = UDim2.new(0, 3, cornerSize * 1.4, 0),
			hPos = UDim2.fromScale(0, 0),
			vPos = UDim2.fromScale(0, 0),
		},
		{
			pos = UDim2.fromScale(0.975, 0.035),
			hSize = UDim2.new(cornerSize, 0, 0, 3),
			vSize = UDim2.new(0, 3, cornerSize * 1.4, 0),
			hPos = UDim2.fromScale(-cornerSize, 0),
			vPos = UDim2.fromOffset(-3, 0),
		},
		{
			pos = UDim2.fromScale(0.025, 0.965),
			hSize = UDim2.new(cornerSize, 0, 0, 3),
			vSize = UDim2.new(0, 3, cornerSize * 1.4, 0),
			hPos = UDim2.fromOffset(0, -3),
			vPos = UDim2.fromScale(0, -cornerSize * 1.4),
		},
		{
			pos = UDim2.fromScale(0.975, 0.965),
			hSize = UDim2.new(cornerSize, 0, 0, 3),
			vSize = UDim2.new(0, 3, cornerSize * 1.4, 0),
			hPos = UDim2.new(-cornerSize, 0, 0, -3),
			vPos = UDim2.new(0, -3, -cornerSize * 1.4, 0),
		},
	}

	for _, c in corners do
		local hBar = makeFrame("CornerH", container, zIndex + 1)
		hBar.BackgroundColor3 = color:Lerp(WHITE, 0.45)
		hBar.BackgroundTransparency = 1
		hBar.Position = UDim2.new(
			c.pos.X.Scale + c.hPos.X.Scale,
			c.pos.X.Offset + c.hPos.X.Offset,
			c.pos.Y.Scale + c.hPos.Y.Scale,
			c.pos.Y.Offset + c.hPos.Y.Offset
		)
		hBar.Size = c.hSize
		table.insert(borders, hBar)

		local vBar = makeFrame("CornerV", container, zIndex + 1)
		vBar.BackgroundColor3 = color:Lerp(WHITE, 0.45)
		vBar.BackgroundTransparency = 1
		vBar.Position = UDim2.new(
			c.pos.X.Scale + c.vPos.X.Scale,
			c.pos.X.Offset + c.vPos.X.Offset,
			c.pos.Y.Scale + c.vPos.Y.Scale,
			c.pos.Y.Offset + c.vPos.Y.Offset
		)
		vBar.Size = c.vSize
		table.insert(borders, vBar)
	end

	return { container = container, borders = borders, glows = glows }
end

local function buildTier4(gui: ScreenGui, trove: any): TierStep
	local duration = TIER_DURATIONS[4]
	local cc = makeColorCorrection(trove, "RiftEntranceR4CC")
	local blur = makeBlur(trove, "RiftEntranceR4Blur")

	-- 12 alternating horizontal tear strips that slide apart in opposite directions
	local tearHolder = makeFrame("TearLayer", gui, 2)
	tearHolder.BackgroundTransparency = 1
	tearHolder.Size = UDim2.fromScale(1, 1)
	tearHolder.ClipsDescendants = true

	local strips: { TearStrip } = {}
	local yCursor = 0
	for idx, h in R4_STRIP_HEIGHTS do
		local dir = if idx % 2 == 1 then -1 else 1
		local col = if idx % 2 == 1 then R4_CYAN else R4_VIOLET
		local strip = makeFrame("TearStrip", tearHolder, 2)
		strip.BackgroundColor3 = col
		strip.BackgroundTransparency = 1
		strip.Position = UDim2.fromScale(0, yCursor)
		strip.Size = UDim2.fromScale(1, h + 0.002)

		local grad = Instance.new("UIGradient")
		grad.Transparency = if dir < 0 then TEAR_LEFT_SEQ else TEAR_RIGHT_SEQ
		grad.Parent = strip

		local seam = makeFrame("ShearSeam", strip, 3)
		seam.BackgroundColor3 = col:Lerp(WHITE, 0.55)
		seam.BackgroundTransparency = 1
		seam.Size = UDim2.new(1, 0, 0, 2)
		seam.Position = UDim2.fromScale(0, 0)

		table.insert(strips, {
			frame = strip,
			seam = seam,
			dir = dir,
			amp = 0.055 + 0.045 * ((idx * 37) % 10) / 10,
			phase = idx * 0.55,
			baseAlpha = 0.24 + 0.14 * ((idx * 23) % 10) / 10,
		})
		yCursor += h
	end

	-- Two doubled, offset ghost silhouettes of the screen edges (Cyan + Violet)
	local ghostHolder = makeFrame("GhostEdges", gui, 4)
	ghostHolder.BackgroundTransparency = 1
	ghostHolder.Size = UDim2.fromScale(1, 1)
	ghostHolder.ClipsDescendants = true

	local ghostA = makeGhostPerimeter(ghostHolder, "GhostCyan", R4_CYAN, 4)
	local ghostB = makeGhostPerimeter(ghostHolder, "GhostViolet", R4_VIOLET, 5)

	return function(elapsed: number, _dt: number)
		local env = envelope(elapsed, 0.28, 1.52, duration)
		-- Rhythmic echo pulse (~1.67 Hz, smooth reverberation)
		local echoPulse = 0.66 + 0.34 * math.sin(elapsed * 10.5 - 0.8)
		local wave = env * echoPulse

		-- Slide horizontal tear strips apart and back together
		for _, ts in strips do
			local stripOsc = 0.72 + 0.28 * math.sin(elapsed * 9.0 + ts.phase)
			local shiftX = ts.dir * ts.amp * env * stripOsc
			ts.frame.Position = UDim2.fromScale(shiftX, ts.frame.Position.Y.Scale)
			local alpha = ts.baseAlpha * env * (0.65 + 0.35 * stripOsc)
			ts.frame.BackgroundTransparency = 1 - alpha
			ts.seam.BackgroundTransparency = 1 - math.min(0.82, alpha * 2.1)
		end

		-- Offset the two doubled ghost screen frames in opposing directions while keeping all 4 edges visible
		local insetW = 0.044 * wave
		local insetH = 0.054 * wave
		local ox = 0.019 * wave
		local oy = 0.023 * wave

		ghostA.container.Position = UDim2.fromScale(0.5 - ox, 0.5 - oy)
		ghostA.container.Size = UDim2.fromScale(1 - insetW, 1 - insetH)
		ghostB.container.Position = UDim2.fromScale(0.5 + ox, 0.5 + oy)
		ghostB.container.Size = UDim2.fromScale(1 - insetW, 1 - insetH)

		local borderTrans = 1 - 0.76 * wave
		local glowTrans = 1 - 0.36 * wave
		for _, b in ghostA.borders do
			b.BackgroundTransparency = borderTrans
		end
		for _, g in ghostA.glows do
			g.BackgroundTransparency = glowTrans
		end
		for _, b in ghostB.borders do
			b.BackgroundTransparency = borderTrans
		end
		for _, g in ghostB.glows do
			g.BackgroundTransparency = glowTrans
		end

		-- Lighting echo grade + soft double-vision blur
		cc.TintColor = WHITE:Lerp(Color3.fromRGB(206, 224, 255), wave * 0.72)
		cc.Contrast = 0.28 * wave
		cc.Saturation = -0.2 * wave
		cc.Brightness = 0.04 * wave
		blur.Size = 4.6 * wave
	end
end

-- Tier 5: R5 Mirage Rift — vertical heat-haze melt waves + colour inversion at peak

type MirageBand = {
	frame: Frame,
	grad: UIGradient,
	baseX: number,
	phase: number,
	warmCol: Color3,
	invCol: Color3,
}

type MirageRipple = {
	frame: Frame,
	speed: number,
	startY: number,
}

local R5_WARM_A = Color3.fromRGB(255, 198, 112)
local R5_WARM_B = Color3.fromRGB(255, 130, 178)
local R5_INV_A = Color3.fromRGB(90, 245, 255)
local R5_INV_B = Color3.fromRGB(190, 112, 255)
local R5_TINT_WARM = Color3.fromRGB(255, 224, 182)
local R5_TINT_INV = Color3.fromRGB(220, 246, 255)

local function buildTier5(gui: ScreenGui, trove: any): TierStep
	local duration = TIER_DURATIONS[5]
	local cc = makeColorCorrection(trove, "RiftEntranceR5CC")
	local blur = makeBlur(trove, "RiftEntranceR5Blur")

	-- Subtle mirage atmospheric veil (max 20 % opacity, << 60 %)
	local veil = makeFrame("MirageVeil", gui, 1)
	veil.Size = UDim2.fromScale(1, 1)
	veil.BackgroundColor3 = R5_WARM_A
	veil.BackgroundTransparency = 1

	-- 16 vertical heat-haze / melt bands spanning the screen width
	local bandHolder = makeFrame("HeatWaveLayer", gui, 2)
	bandHolder.BackgroundTransparency = 1
	bandHolder.Size = UDim2.fromScale(1, 1)
	bandHolder.ClipsDescendants = true

	local bandCount = 16
	local bandW = 1 / bandCount
	local bands: { MirageBand } = {}
	for idx = 1, bandCount do
		local baseX = (idx - 1) * bandW
		local fr = makeFrame("MeltBand", bandHolder, 2)
		fr.Size = UDim2.fromScale(bandW + 0.014, 1.28)
		fr.Position = UDim2.fromScale(baseX, -0.14)
		fr.BackgroundColor3 = R5_WARM_A
		fr.BackgroundTransparency = 1

		local grad = Instance.new("UIGradient")
		grad.Rotation = 90
		grad.Transparency = MIRAGE_WAVE_SEQ
		grad.Parent = fr

		local mix = ((idx - 1) % 4) / 3
		table.insert(bands, {
			frame = fr,
			grad = grad,
			baseX = baseX,
			phase = idx * 0.68,
			warmCol = R5_WARM_A:Lerp(R5_WARM_B, mix),
			invCol = R5_INV_A:Lerp(R5_INV_B, mix),
		})
	end

	-- 5 soft horizontal heat-shimmer ripples rising across the vertical melt bands
	local ripples: { MirageRipple } = {}
	for idx = 1, 5 do
		local rip = makeFrame("HeatRipple", bandHolder, 3)
		rip.Size = UDim2.fromScale(1, 0.09)
		rip.Position = UDim2.fromScale(0, (idx - 1) * 0.2)
		rip.BackgroundColor3 = WHITE
		rip.BackgroundTransparency = 1
		local grad = Instance.new("UIGradient")
		grad.Rotation = 90
		grad.Transparency = FLARE_GRAD_SEQ
		grad.Parent = rip
		table.insert(ripples, {
			frame = rip,
			speed = 0.28 + 0.07 * idx,
			startY = (idx - 1) * 0.21,
		})
	end

	local edges = makeSoftEdges(gui, "MirageEdge", R5_WARM_B, 4)

	return function(elapsed: number, _dt: number)
		local env = envelope(elapsed, 0.3, 1.72, duration)

		-- Peak colour inversion window: ramps rapidly 0.72..0.90, holds 0.90..1.42, returns 1.42..1.64
		local invIn = smoothstep(0.72, 0.9, elapsed)
		local invOut = 1 - smoothstep(1.42, 1.64, elapsed)
		local inv = invIn * invOut

		-- Animate vertical melt/heat-haze bands
		local bandAlpha = 0.34 * env
		for _, b in bands do
			local waveX = math.sin(elapsed * 5.2 + b.phase) * 0.014 * env
			local waveY = math.sin(elapsed * 4.4 + b.phase * 0.85) * 0.065 * env + 0.03 * env
			b.frame.Position = UDim2.fromScale(b.baseX + waveX, -0.14 + waveY)
			b.grad.Offset = Vector2.new(0, math.sin(elapsed * 3.8 + b.phase * 1.15) * 0.25)
			b.frame.BackgroundColor3 = b.warmCol:Lerp(b.invCol, inv)
			b.frame.BackgroundTransparency = 1 - bandAlpha
		end

		-- Rising horizontal shimmer ripples
		local rippleCol = R5_WARM_A:Lerp(R5_INV_A, inv)
		local rippleAlpha = 0.14 * env
		for _, r in ripples do
			local ry = 1.05 - ((r.startY + elapsed * r.speed) % 1.2)
			r.frame.Position = UDim2.fromScale(0, ry)
			r.frame.BackgroundColor3 = rippleCol
			r.frame.BackgroundTransparency = 1 - rippleAlpha
		end

		-- Soft veil and edges crossfade from warm mirage into inverted astral hues
		local edgeCol = R5_WARM_B:Lerp(R5_INV_B, inv)
		veil.BackgroundColor3 = R5_WARM_A:Lerp(R5_INV_A, inv)
		veil.BackgroundTransparency = 1 - (0.16 * env + 0.06 * inv)
		for _, ef in edges do
			ef.BackgroundColor3 = edgeCol
			ef.BackgroundTransparency = 1 - 0.38 * env
		end

		-- Lighting: warm mirage haze -> true RGB colour inversion (Contrast = -2) at peak -> restore
		-- Push quickly through Contrast = -1 (flat grey) using a sharp S-blend so the flip feels crisp.
		local flip = smoothstep(0.15, 0.85, inv)
		local warmContrast = 0.18 * env
		cc.Contrast = warmContrast + (-2.0 - warmContrast) * flip
		cc.Saturation = (0.28 * env) + (0.32 * inv)
		cc.Brightness = 0.05 * env * (1 - 0.5 * inv)
		local targetTint = R5_TINT_WARM:Lerp(R5_TINT_INV, inv)
		cc.TintColor = WHITE:Lerp(targetTint, env)

		-- Heat-haze blur pulses gently with the waves
		local blurPulse = 0.72 + 0.28 * math.sin(elapsed * 7.4)
		blur.Size = 6.2 * env * blurPulse
	end
end

local TIER_BUILDERS: { [number]: (gui: ScreenGui, trove: any) -> TierStep } = {
	[1] = buildTier1,
	[2] = buildTier2,
	[3] = buildTier3,
	[4] = buildTier4,
	[5] = buildTier5,
}

-- Lifecycle -----------------------------------------------------------------

local function finishSession(s: Session)
	if activeSession == s then
		activeSession = nil
	end
	s.trove:Clean()
	if not s.doneFired then
		s.doneFired = true
		local cb = s.onDone
		s.onDone = nil
		fireDone(cb)
	end
end

-- Public API ----------------------------------------------------------------

-- tier 1..5; onDone is called once when the effect has finished (or right away for a bad tier)
function RiftEntranceController.play(tier: number, onDone: (() -> ())?)
	if not isValidTier(tier) then
		fireDone(onDone)
		return
	end

	local builder = TIER_BUILDERS[tier]
	local duration = TIER_DURATIONS[tier]
	if not builder or not duration then
		fireDone(onDone)
		return
	end

	-- Clean up any active entrance cleanly before starting the new one
	playGen += 1
	local myGen = playGen
	local prev = activeSession
	if prev then
		finishSession(prev)
		if playGen ~= myGen then
			fireDone(onDone)
			return
		end
	end

	local player = Players.LocalPlayer
	if not player then
		fireDone(onDone)
		return
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui")
	if not playerGui then
		fireDone(onDone)
		return
	end

	local trove = Trove.new()
	local gui = Instance.new("ScreenGui")
	gui.Name = "RiftEntrance"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = UiLayers.Cinematic
	trove:Add(gui)

	local stepFn = builder(gui, trove)
	gui.Parent = playerGui

	local s: Session = {
		trove = trove,
		duration = duration,
		elapsed = 0,
		step = stepFn,
		onDone = onDone,
		doneFired = false,
	}
	activeSession = s

	-- Apply initial frame immediately so start visuals are live on the very first render
	s.step(0, 0)

	trove:Connect(RunService.RenderStepped, function(rawDt: number)
		if activeSession ~= s then
			return
		end
		local dt = math.min(math.max(rawDt, 0), 0.1)
		s.elapsed += dt
		if s.elapsed >= s.duration then
			finishSession(s)
			return
		end
		s.step(s.elapsed, dt)
	end)
end

-- Stops a running entrance right now: same cleanup as a finished one (onDone still fires once).
function RiftEntranceController.stop()
	local s = activeSession
	if s then
		finishSession(s)
	end
end

function RiftEntranceController.isPlaying(): boolean
	return activeSession ~= nil
end

function RiftEntranceController.start()
	if started then
		return
	end
	started = true

	if not RunService:IsStudio() then
		return
	end

	local function applyDebugAttribute()
		local raw = ReplicatedStorage:GetAttribute("DebugRiftEntrance")
		if isValidTier(raw) then
			local tier = raw :: number
			debugRunId += 1
			local myRun = debugRunId
			RiftEntranceController.play(tier, function()
				if debugRunId == myRun and ReplicatedStorage:GetAttribute("DebugRiftEntrance") == tier then
					ReplicatedStorage:SetAttribute("DebugRiftEntrance", 0)
				end
			end)
		end
	end

	ReplicatedStorage:GetAttributeChangedSignal("DebugRiftEntrance"):Connect(applyDebugAttribute)
	applyDebugAttribute()
end

return RiftEntranceController
