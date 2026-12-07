--!strict
-- DroneFeedController (Stage 11, #500): self-contained "DRONE FEED" camera overlay
-- shown while the drone is inside a rift (plan/00_GAME_DESIGN.md §9).
-- Pure code-built visuals (frames, gradients, text — no external assets):
--   * horizontal scanlines across the whole screen (12 band frames × 9 lines = 108 lines, 25 instances)
--   * soft dark edge vignette
--   * flickering static blocks and lines jumping every 0.05–0.15 s (intensity scales with tier 1..9)
--   * header bar inside the free top bar: blinking "● REC DRONE FEED", rift name, live T+MM:SS.d timer
--   * occasional glitch every 3–6 s for 0.1–0.2 s: 2–3 horizontal tear strips + Lighting ColorCorrection
-- Non-blocking (no buttons, Active = false on everything) under UiLayers.ScreenFx (below the HUD).
-- Single RenderStepped connection while shown/fading; none while hidden. Cleaned via Shared/Util/Trove.
-- Studio hook: ReplicatedStorage attribute `DebugDroneFeed` (1..9 -> show, 0/nil -> hide).

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Trove = require(Shared.Util.Trove)
local UiLayers = require(script.Parent.UiLayers)

local DroneFeedController = {}

local FADE_IN_SECONDS = 0.25
local FADE_OUT_SECONDS = 0.4
local SCANLINE_BANDS = 12 -- 12 frames + 12 UIGradients + 1 holder = 25 instances (< 40)
local SCANLINE_CYCLES = 9 -- 19 keypoints per UIGradient (Roblox limit is 20) -> 108 scanlines total
local NOISE_BLOCK_COUNT = 6
local NOISE_LINE_COUNT = 4
local TEAR_COUNT = 3
local REC_BLINK_PERIOD = 1.0
local REC_BLINK_ON = 0.55

local SCANLINE_COLOR = Color3.fromRGB(0, 8, 16)
local VIGNETTE_COLOR = Color3.fromRGB(4, 8, 18)
local HEADER_BG = Color3.fromRGB(8, 13, 24)
local REC_RED = Color3.fromRGB(255, 62, 74)
local TEXT_MAIN = Color3.fromRGB(228, 242, 255)
local TEXT_TIMER = Color3.fromRGB(165, 228, 255)
local STROKE_DARK = Color3.fromRGB(6, 10, 18)
local WHITE = Color3.new(1, 1, 1)

local NOISE_COLORS: { Color3 } = {
	Color3.fromRGB(220, 240, 255),
	Color3.fromRGB(175, 210, 238),
	Color3.fromRGB(115, 232, 255),
	Color3.fromRGB(255, 115, 215),
}

local GLITCH_TINTS: { Color3 } = {
	Color3.fromRGB(206, 255, 242), -- cyan-mint shift
	Color3.fromRGB(255, 208, 255), -- violet-magenta shift
	Color3.fromRGB(205, 226, 255), -- electric blue shift
}

local TEAR_COLORS: { Color3 } = {
	Color3.fromRGB(120, 238, 255),
	Color3.fromRGB(255, 120, 220),
	Color3.fromRGB(225, 242, 255),
}

type EdgeSpec = { size: UDim2, pos: UDim2, rot: number }

local VIGNETTE_EDGES: { EdgeSpec } = {
	{ size = UDim2.fromScale(1, 0.2), pos = UDim2.fromScale(0, 0), rot = 90 },
	{ size = UDim2.fromScale(1, 0.2), pos = UDim2.fromScale(0, 0.8), rot = 270 },
	{ size = UDim2.fromScale(0.15, 1), pos = UDim2.fromScale(0, 0), rot = 0 },
	{ size = UDim2.fromScale(0.15, 1), pos = UDim2.fromScale(0.85, 0), rot = 180 },
}

local VIGNETTE_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.35, 0.42),
	NumberSequenceKeypoint.new(0.72, 0.82),
	NumberSequenceKeypoint.new(1, 1),
})

local function buildScanlineSequence(): NumberSequence
	local keypoints: { NumberSequenceKeypoint } = {}
	local steps = SCANLINE_CYCLES * 2
	for i = 0, steps do
		local t = i / steps
		local transparency = if i % 2 == 1 then 0 else 1
		table.insert(keypoints, NumberSequenceKeypoint.new(t, transparency))
	end
	return NumberSequence.new(keypoints)
end

local SCANLINE_SEQ = buildScanlineSequence()

type NoisePiece = {
	frame: Frame,
	isLine: boolean,
	baseAlpha: number,
}

type TearPiece = {
	frame: Frame,
	edge: Frame,
	baseAlpha: number,
}

type Session = {
	trove: any,
	gui: ScreenGui,
	cc: ColorCorrectionEffect,
	tierT: number,
	shownAt: number,
	fadeAlpha: number,
	fadingOut: boolean,
	fadeStartAlpha: number,
	fadeElapsed: number,
	scanlines: { Frame },
	scanlineAlpha: number,
	vignettes: { Frame },
	vignetteAlpha: number,
	noise: { NoisePiece },
	noiseTimer: number,
	tears: { TearPiece },
	glitchCooldown: number,
	glitchLeft: number,
	glitchHalf: number,
	glitchRejittered: boolean,
	header: Frame,
	headerStroke: UIStroke,
	recDot: Frame,
	recText: TextLabel,
	nameLabel: TextLabel,
	nameStroke: UIStroke,
	timerLabel: TextLabel,
	lastTenths: number,
	blinkT: number,
}

local rng = Random.new()
local shown = false
local session: Session? = nil
local started = false

local function tierAccent(tier: number): Color3
	if tier <= 2 then
		return Color3.fromRGB(115, 232, 255)
	elseif tier <= 4 then
		return Color3.fromRGB(145, 200, 255)
	elseif tier <= 6 then
		return Color3.fromRGB(205, 155, 255)
	elseif tier <= 8 then
		return Color3.fromRGB(255, 130, 170)
	end
	return Color3.fromRGB(235, 225, 255)
end

local function sanitizeTier(tier: number): number
	if tier ~= tier then
		return 1
	end
	return math.clamp(math.floor(tier + 0.5), 1, 9)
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

local function formatTimestamp(totalTenths: number): string
	local clamped = math.max(0, totalTenths)
	local tenths = clamped % 10
	local totalSecs = math.floor(clamped / 10)
	local secs = totalSecs % 60
	local mins = math.floor(totalSecs / 60)
	return string.format("T+%02d:%02d.%d", mins, secs, tenths)
end

local function resetColorCorrection(cc: ColorCorrectionEffect)
	cc.Enabled = false
	cc.TintColor = WHITE
	cc.Saturation = 0
	cc.Contrast = 0
	cc.Brightness = 0
end

local function layoutHeader(s: Session)
	local tb = GuiService.TopbarInset
	local screenW = s.gui.AbsoluteSize.X
	if screenW < 1 then
		local cam = workspace.CurrentCamera
		screenW = if cam then cam.ViewportSize.X else 1280
	end

	local leftX: number, barW: number, topY: number, barH: number
	if tb.Width > 80 and tb.Height > 0 then
		leftX = tb.Min.X + 8
		barW = math.max(160, tb.Width - 16)
		barH = math.clamp(math.floor(tb.Height - 10), 22, 34)
		topY = math.floor(tb.Min.Y + (tb.Height - barH) * 0.5)
	else
		leftX = 16
		barW = math.max(160, screenW - 32)
		barH = 28
		topY = 8
	end

	s.header.Position = UDim2.fromOffset(leftX, topY)
	s.header.Size = UDim2.fromOffset(barW, barH)

	local bodySize = math.clamp(math.floor(barW / 46), 11, 16)
	local nameSize = math.clamp(math.floor(barW / 40), 12, 18)
	local dotSize = math.clamp(math.floor(bodySize * 0.62), 7, 10)
	s.recDot.Size = UDim2.fromOffset(dotSize, dotSize)
	s.recText.TextSize = bodySize
	s.recText.Position = UDim2.fromOffset(dotSize + 6, 0)
	s.recText.Size = UDim2.new(1, -(dotSize + 6), 1, 0)
	s.nameLabel.TextSize = nameSize
	s.timerLabel.TextSize = bodySize
end

local function applyFade(s: Session)
	local a = math.clamp(s.fadeAlpha, 0, 1)
	local scanTrans = 1 - s.scanlineAlpha * a
	for _, fr in s.scanlines do
		fr.BackgroundTransparency = scanTrans
	end
	local vigTrans = 1 - s.vignetteAlpha * a
	for _, fr in s.vignettes do
		fr.BackgroundTransparency = vigTrans
	end
	for _, np in s.noise do
		if np.frame.Visible then
			np.frame.BackgroundTransparency = 1 - np.baseAlpha * a
		end
	end
	for _, tp in s.tears do
		if tp.frame.Visible then
			tp.frame.BackgroundTransparency = 1 - tp.baseAlpha * a
			tp.edge.BackgroundTransparency = 1 - math.min(1, tp.baseAlpha * 1.45) * a
		end
	end

	-- Header bar + text
	s.header.BackgroundTransparency = 1 - 0.55 * a
	s.headerStroke.Transparency = 1 - 0.38 * a
	s.recText.TextTransparency = 1 - 0.95 * a
	s.nameLabel.TextTransparency = 1 - a
	s.nameStroke.Transparency = 1 - 0.65 * a
	s.timerLabel.TextTransparency = 1 - 0.95 * a

	local dotLit = (s.blinkT % REC_BLINK_PERIOD) < REC_BLINK_ON
	local dotAlpha = if dotLit then 1 else 0.14
	s.recDot.BackgroundTransparency = 1 - dotAlpha * a
end

local function refreshNoise(s: Session)
	local t = s.tierT
	local maxBlocks = math.clamp(math.floor(1 + 5 * t + 0.5), 1, NOISE_BLOCK_COUNT)
	local maxLines = math.clamp(math.floor(1 + 3 * t + 0.5), 1, NOISE_LINE_COUNT)
	local wantBlocks = rng:NextInteger(math.max(1, maxBlocks - 1), maxBlocks)
	local wantLines = rng:NextInteger(math.max(1, maxLines - 1), maxLines)

	local blocksShown = 0
	local linesShown = 0
	for _, np in s.noise do
		local active = false
		if np.isLine then
			if linesShown < wantLines then
				linesShown += 1
				active = true
			end
		else
			if blocksShown < wantBlocks then
				blocksShown += 1
				active = true
			end
		end

		if active then
			local alphaMin = 0.08 + 0.22 * t
			local alphaMax = 0.16 + 0.36 * t
			np.baseAlpha = rng:NextNumber(alphaMin, alphaMax)

			local colIdx = if t >= 0.35 and rng:NextNumber() < 0.35 * t
				then rng:NextInteger(3, #NOISE_COLORS)
				else rng:NextInteger(1, 2)
			np.frame.BackgroundColor3 = NOISE_COLORS[colIdx]

			if np.isLine then
				local w = rng:NextNumber(0.08, 0.28 + 0.18 * t)
				local hPx = if t > 0.5 and rng:NextNumber() < 0.35 then 2 else 1
				np.frame.Size = UDim2.new(w, 0, 0, hPx)
				np.frame.Position = UDim2.fromScale(rng:NextNumber(0, 1 - w), rng:NextNumber(0.09, 0.94))
			else
				local w = rng:NextNumber(0.014, 0.048 + 0.035 * t)
				local h = rng:NextNumber(0.008, 0.02 + 0.016 * t)
				np.frame.Size = UDim2.fromScale(w, h)
				np.frame.Position = UDim2.fromScale(rng:NextNumber(0.02, 0.96 - w), rng:NextNumber(0.1, 0.92 - h))
			end
			np.frame.BackgroundTransparency = 1 - np.baseAlpha * s.fadeAlpha
			np.frame.Visible = true
		else
			np.frame.Visible = false
		end
	end

	local minStep = 0.09 - 0.04 * t -- 0.09 s (R1) -> 0.05 s (R9)
	local maxStep = 0.15 - 0.05 * t -- 0.15 s (R1) -> 0.10 s (R9)
	s.noiseTimer = rng:NextNumber(minStep, maxStep)
end

local function endGlitch(s: Session)
	s.glitchLeft = 0
	s.glitchRejittered = false
	for _, tp in s.tears do
		tp.frame.Visible = false
	end
	resetColorCorrection(s.cc)
	s.nameLabel.Position = UDim2.fromScale(0.5, 0.5)
end

local function startGlitch(s: Session)
	local t = s.tierT
	local duration = rng:NextNumber(0.1, 0.2)
	s.glitchLeft = duration
	s.glitchHalf = duration * 0.5
	s.glitchRejittered = false

	local activeTears = rng:NextInteger(2, TEAR_COUNT)
	for i, tp in s.tears do
		if i <= activeTears then
			local h = rng:NextNumber(0.022, 0.05 + 0.032 * t)
			local y = rng:NextNumber(0.12, 0.88 - h)
			local dir = if rng:NextNumber() < 0.5 then -1 else 1
			local shift = dir * rng:NextNumber(0.015, 0.035 + 0.035 * t)
			local col = TEAR_COLORS[rng:NextInteger(1, #TEAR_COLORS)]
			tp.baseAlpha = rng:NextNumber(0.18 + 0.16 * t, 0.28 + 0.24 * t)
			tp.frame.Position = UDim2.fromScale(shift, y)
			tp.frame.Size = UDim2.fromScale(1, h)
			tp.frame.BackgroundColor3 = col
			tp.frame.BackgroundTransparency = 1 - tp.baseAlpha * s.fadeAlpha
			tp.edge.BackgroundColor3 = WHITE:Lerp(col, 0.45)
			tp.edge.BackgroundTransparency = 1 - math.min(1, tp.baseAlpha * 1.45) * s.fadeAlpha
			tp.frame.Visible = true
		else
			tp.frame.Visible = false
		end
	end

	-- Brief chromatic colour shift in Lighting
	local tintTarget = GLITCH_TINTS[rng:NextInteger(1, #GLITCH_TINTS)]
	local strength = 0.28 + 0.55 * t
	s.cc.TintColor = WHITE:Lerp(tintTarget, strength)
	s.cc.Contrast = 0.08 + 0.22 * t
	s.cc.Saturation = -(0.15 + 0.35 * t)
	s.cc.Brightness = 0.03 + 0.05 * t
	s.cc.Enabled = true

	-- Subtle header horizontal jitter during the tear
	local jitterPx = math.floor((2 + 4 * t) * (if rng:NextNumber() < 0.5 then -1 else 1))
	s.nameLabel.Position = UDim2.new(0.5, jitterPx, 0.5, 0)

	s.glitchCooldown = rng:NextNumber(3.0, 6.0 - 1.5 * t)
end

local function rejitterTears(s: Session)
	local t = s.tierT
	for _, tp in s.tears do
		if tp.frame.Visible then
			local dir = if rng:NextNumber() < 0.5 then -1 else 1
			local shift = dir * rng:NextNumber(0.012, 0.032 + 0.032 * t)
			tp.frame.Position = UDim2.fromScale(shift, tp.frame.Position.Y.Scale)
		end
	end
end

local function destroySession()
	local s = session
	if not s then
		return
	end
	session = nil
	resetColorCorrection(s.cc)
	s.trove:Clean()
end

local function stepSession(rawDt: number)
	local s = session
	if not s then
		return
	end
	local dt = math.min(rawDt, 0.25)

	-- Fade envelope
	if s.fadingOut then
		s.fadeElapsed += dt
		local p = math.clamp(s.fadeElapsed / FADE_OUT_SECONDS, 0, 1)
		s.fadeAlpha = s.fadeStartAlpha * (1 - p)
		applyFade(s)
		if p >= 1 then
			destroySession()
		end
		return
	end

	local fadeChanged = false
	if s.fadeAlpha < 1 then
		s.fadeAlpha = math.min(1, s.fadeAlpha + dt / FADE_IN_SECONDS)
		fadeChanged = true
	end

	-- REC dot blink
	local prevLit = (s.blinkT % REC_BLINK_PERIOD) < REC_BLINK_ON
	s.blinkT += dt
	local nowLit = (s.blinkT % REC_BLINK_PERIOD) < REC_BLINK_ON
	if fadeChanged then
		applyFade(s)
	elseif nowLit ~= prevLit then
		local dotAlpha = if nowLit then 1 else 0.14
		s.recDot.BackgroundTransparency = 1 - dotAlpha * s.fadeAlpha
	end

	-- Running timestamp (updates at 10 Hz when tenths change)
	local totalTenths = math.floor(math.max(0, os.clock() - s.shownAt) * 10)
	if totalTenths ~= s.lastTenths then
		s.lastTenths = totalTenths
		s.timerLabel.Text = formatTimestamp(totalTenths)
	end

	-- Flickering static / noise
	s.noiseTimer -= dt
	if s.noiseTimer <= 0 then
		refreshNoise(s)
	end

	-- Occasional horizontal tear + colour shift
	if s.glitchLeft > 0 then
		s.glitchLeft -= dt
		if s.glitchLeft <= 0 then
			endGlitch(s)
		elseif not s.glitchRejittered and s.glitchLeft <= s.glitchHalf then
			s.glitchRejittered = true
			rejitterTears(s)
		end
	else
		s.glitchCooldown -= dt
		if s.glitchCooldown <= 0 then
			startGlitch(s)
		end
	end
end

local function buildSession(tier: number, name: string): Session?
	local player = Players.LocalPlayer
	if not player then
		return nil
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui")
	if not playerGui then
		return nil
	end

	local trove = Trove.new()
	local tierT = (tier - 1) / 8
	local accent = tierAccent(tier)
	local displayName = if name ~= "" then string.upper(name) else "RIFT FEED"

	local gui = Instance.new("ScreenGui")
	gui.Name = "DroneFeed"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = UiLayers.ScreenFx
	trove:Add(gui)

	-- 1) Scanlines: 12 vertical bands × 9 gradient cycles = 108 thin lines (25 instances)
	local scanHolder = makeFrame("Scanlines", gui, 1)
	scanHolder.BackgroundTransparency = 1
	scanHolder.Size = UDim2.fromScale(1, 1)
	local scanlines: { Frame } = {}
	local bandH = 1 / SCANLINE_BANDS
	for i = 1, SCANLINE_BANDS do
		local band = makeFrame("Band", scanHolder, 1)
		band.BackgroundColor3 = SCANLINE_COLOR
		band.BackgroundTransparency = 1
		band.Position = UDim2.fromScale(0, (i - 1) * bandH)
		band.Size = UDim2.fromScale(1, bandH + 0.001)
		local grad = Instance.new("UIGradient")
		grad.Rotation = 90
		grad.Transparency = SCANLINE_SEQ
		grad.Parent = band
		table.insert(scanlines, band)
	end

	-- 2) Soft dark vignette on all four edges
	local vigHolder = makeFrame("Vignette", gui, 2)
	vigHolder.BackgroundTransparency = 1
	vigHolder.Size = UDim2.fromScale(1, 1)
	local vignettes: { Frame } = {}
	for _, edge in VIGNETTE_EDGES do
		local fr = makeFrame("Edge", vigHolder, 2)
		fr.BackgroundColor3 = VIGNETTE_COLOR
		fr.BackgroundTransparency = 1
		fr.Position = edge.pos
		fr.Size = edge.size
		local grad = Instance.new("UIGradient")
		grad.Rotation = edge.rot
		grad.Transparency = VIGNETTE_SEQ
		grad.Parent = fr
		table.insert(vignettes, fr)
	end

	-- 3) Noise / static pool (blocks + thin horizontal lines)
	local noiseHolder = makeFrame("Noise", gui, 3)
	noiseHolder.BackgroundTransparency = 1
	noiseHolder.Size = UDim2.fromScale(1, 1)
	local noise: { NoisePiece } = {}
	for _ = 1, NOISE_BLOCK_COUNT do
		local blk = makeFrame("StaticBlock", noiseHolder, 3)
		blk.BackgroundColor3 = NOISE_COLORS[1]
		blk.BackgroundTransparency = 1
		blk.Visible = false
		table.insert(noise, { frame = blk, isLine = false, baseAlpha = 0.1 })
	end
	for _ = 1, NOISE_LINE_COUNT do
		local ln = makeFrame("StaticLine", noiseHolder, 3)
		ln.BackgroundColor3 = NOISE_COLORS[1]
		ln.BackgroundTransparency = 1
		ln.Visible = false
		table.insert(noise, { frame = ln, isLine = true, baseAlpha = 0.1 })
	end

	-- 4) Occasional glitch tear strips (2–3 active during a 0.1–0.2 s tear)
	local tearHolder = makeFrame("Tears", gui, 4)
	tearHolder.BackgroundTransparency = 1
	tearHolder.Size = UDim2.fromScale(1, 1)
	tearHolder.ClipsDescendants = true
	local tears: { TearPiece } = {}
	for _ = 1, TEAR_COUNT do
		local strip = makeFrame("TearStrip", tearHolder, 4)
		strip.BackgroundColor3 = TEAR_COLORS[1]
		strip.BackgroundTransparency = 1
		strip.Visible = false
		local edgeLine = makeFrame("Edge", strip, 4)
		edgeLine.BackgroundColor3 = WHITE
		edgeLine.BackgroundTransparency = 1
		edgeLine.Size = UDim2.new(1, 0, 0, 1)
		table.insert(tears, { frame = strip, edge = edgeLine, baseAlpha = 0.25 })
	end

	-- 5) Header bar in the free top bar (above HUD.Status and clear of Roblox topbar buttons)
	local header = makeFrame("Header", gui, 5)
	-- ScannerController keeps its off-screen blips off the header (#631)
	CollectionService:AddTag(header, "ScannerAvoid")
	header.BackgroundColor3 = HEADER_BG
	header.BackgroundTransparency = 1
	header.ClipsDescendants = true
	local headerCorner = Instance.new("UICorner")
	headerCorner.CornerRadius = UDim.new(0, 6)
	headerCorner.Parent = header
	local headerStroke = Instance.new("UIStroke")
	headerStroke.Color = accent
	headerStroke.Thickness = 1
	headerStroke.Transparency = 1
	headerStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	headerStroke.Parent = header
	local headerPad = Instance.new("UIPadding")
	headerPad.PaddingLeft = UDim.new(0, 10)
	headerPad.PaddingRight = UDim.new(0, 10)
	headerPad.Parent = header

	-- Top-left: "● REC DRONE FEED" with blinking red dot
	local recGroup = makeFrame("RecGroup", header, 5)
	recGroup.BackgroundTransparency = 1
	recGroup.AnchorPoint = Vector2.new(0, 0.5)
	recGroup.Position = UDim2.fromScale(0, 0.5)
	recGroup.Size = UDim2.fromScale(0.34, 1)

	local recDot = makeFrame("RecDot", recGroup, 5)
	recDot.AnchorPoint = Vector2.new(0, 0.5)
	recDot.Position = UDim2.fromScale(0, 0.5)
	recDot.Size = UDim2.fromOffset(8, 8)
	recDot.BackgroundColor3 = REC_RED
	recDot.BackgroundTransparency = 1
	local recDotCorner = Instance.new("UICorner")
	recDotCorner.CornerRadius = UDim.new(1, 0)
	recDotCorner.Parent = recDot

	local recText = makeLabel("RecText", recGroup, 5)
	recText.Font = Enum.Font.Code
	recText.Text = "REC DRONE FEED"
	recText.TextColor3 = TEXT_MAIN
	recText.TextTransparency = 1
	recText.TextXAlignment = Enum.TextXAlignment.Left
	recText.TextYAlignment = Enum.TextYAlignment.Center
	recText.TextTruncate = Enum.TextTruncate.AtEnd

	-- Top-centre: rift name
	local nameLabel = makeLabel("RiftName", header, 5)
	nameLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	nameLabel.Position = UDim2.fromScale(0.5, 0.5)
	nameLabel.Size = UDim2.fromScale(0.3, 1)
	nameLabel.Font = Enum.Font.GothamBlack
	nameLabel.Text = displayName
	nameLabel.TextColor3 = accent:Lerp(WHITE, 0.45)
	nameLabel.TextTransparency = 1
	nameLabel.TextXAlignment = Enum.TextXAlignment.Center
	nameLabel.TextYAlignment = Enum.TextYAlignment.Center
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local nameStroke = Instance.new("UIStroke")
	nameStroke.Color = STROKE_DARK
	nameStroke.Thickness = 1.4
	nameStroke.Transparency = 1
	nameStroke.Parent = nameLabel

	-- Top-right: running timestamp T+00:12.4
	local timerLabel = makeLabel("Timestamp", header, 5)
	timerLabel.AnchorPoint = Vector2.new(1, 0.5)
	timerLabel.Position = UDim2.fromScale(1, 0.5)
	timerLabel.Size = UDim2.fromScale(0.34, 1)
	timerLabel.Font = Enum.Font.Code
	timerLabel.Text = "T+00:00.0"
	timerLabel.TextColor3 = TEXT_TIMER
	timerLabel.TextTransparency = 1
	timerLabel.TextXAlignment = Enum.TextXAlignment.Right
	timerLabel.TextYAlignment = Enum.TextYAlignment.Center

	-- Short colour-shift effect in Lighting (disabled outside glitches, destroyed on cleanup)
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = "DroneFeedGlitch"
	cc.Enabled = false
	cc.Parent = Lighting
	trove:Add(cc)

	gui.Parent = playerGui

	local s: Session = {
		trove = trove,
		gui = gui,
		cc = cc,
		tierT = tierT,
		shownAt = os.clock(),
		fadeAlpha = 0,
		fadingOut = false,
		fadeStartAlpha = 0,
		fadeElapsed = 0,
		scanlines = scanlines,
		scanlineAlpha = 0.1 + 0.1 * tierT,
		vignettes = vignettes,
		vignetteAlpha = 0.32 + 0.24 * tierT,
		noise = noise,
		noiseTimer = 0,
		tears = tears,
		glitchCooldown = rng:NextNumber(3.0, 6.0 - 1.5 * tierT),
		glitchLeft = 0,
		glitchHalf = 0,
		glitchRejittered = false,
		header = header,
		headerStroke = headerStroke,
		recDot = recDot,
		recText = recText,
		nameLabel = nameLabel,
		nameStroke = nameStroke,
		timerLabel = timerLabel,
		lastTenths = 0,
		blinkT = 0,
	}

	layoutHeader(s)
	refreshNoise(s)
	applyFade(s)

	trove:Connect(GuiService:GetPropertyChangedSignal("TopbarInset"), function()
		layoutHeader(s)
	end)
	trove:Connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
		layoutHeader(s)
	end)
	trove:Connect(RunService.RenderStepped, stepSession)

	return s
end

-- Public API ----------------------------------------------------------------

-- tier: 1..9 (index in the rift ladder); name: shown in the header, e.g. "ANOMALY RIFT"
function DroneFeedController.show(tier: number, name: string)
	local clamped = sanitizeTier(tier)
	destroySession()
	local built = buildSession(clamped, name)
	if not built then
		shown = false
		return
	end
	session = built
	shown = true
end

-- Fades out over ~0.4 s and destroys everything it made (Gui, ColorCorrection, connections).
function DroneFeedController.hide()
	shown = false
	local s = session
	if not s or s.fadingOut then
		return
	end
	endGlitch(s)
	s.fadingOut = true
	s.fadeStartAlpha = s.fadeAlpha
	s.fadeElapsed = 0
	if s.fadeStartAlpha <= 0.001 then
		destroySession()
	end
end

function DroneFeedController.isShown(): boolean
	return shown
end

function DroneFeedController.start()
	if started then
		return
	end
	started = true

	if not RunService:IsStudio() then
		return
	end

	local function applyDebugAttribute()
		local raw = ReplicatedStorage:GetAttribute("DebugDroneFeed")
		if typeof(raw) == "number" and raw == raw and raw >= 1 and raw <= 9 then
			local n = math.floor(raw)
			DroneFeedController.show(n, "TEST RIFT " .. tostring(n))
		elseif raw == nil or raw == 0 then
			DroneFeedController.hide()
		end
	end

	ReplicatedStorage:GetAttributeChangedSignal("DebugDroneFeed"):Connect(applyDebugAttribute)
	applyDebugAttribute()
end

return DroneFeedController
