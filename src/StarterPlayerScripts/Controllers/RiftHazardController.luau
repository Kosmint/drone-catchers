--!strict
-- RiftHazardController (Stage 11 #578): rift hazards on the client. begin() builds the same
-- schedule as the server (Shared/RiftHazards from the rift's seed), update() draws each hazard's
-- warning ring + hit flash, detects a hit with RiftHazardTimeline.hits and reports it once through
-- HazardHit. A rift hit costs no hull: the hits-left pips drop from the reply's `riftHits`, and the
-- hit that reaches maxHits ejects the drone (RiftClosed "ejected": a short "The rift threw you out!
-- N caught" moment, #580, then ExpeditionController leaves the rift like a "time" close).
--
-- Rules this module keeps:
--   * the clock is seconds since RiftOpened arrived (the server's window starts there, not after
--     the entrance), so a hit is never "late";
--   * the drone can move during an entrance cinematic but the screen is covered, so a hazard whose
--     telegraph would start before the entrance ends is skipped: never drawn, never reported
--     (a skipped hit is not forced by the server);
--   * a hit is only reported when the drone's centre is inside the hazard's disc during its hit
--     window (RiftHazardTimeline.hits, no pad), once per hazard.
-- Drawing uses a fixed pool of screen-space canvases (one ScreenGui, built once): nothing is created
-- per frame. They are placed by projecting each hazard onto the screen, like the scanner rings.
--
-- Readability (#580 review): the client knows the whole schedule, so each hazard gets a faint
-- pre-telegraph RiftHazardView.PRE_TIME seconds before its warn phase (client only, the server's
-- timing is untouched). Strokes are sized to the screen (about 7 px at 1080 p, never under 3 px),
-- the backing turns dark during the warn so the ring reads on the pale Anomaly sky, and the ring
-- blinks to white. Off-screen hazards get no marker: they can only hit a drone that is on them,
-- and an arrow read as "go there" (playtest 2026-12-05).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local RiftHazards = require(Shared.RiftHazards)
local RiftHazardTimeline = require(Shared.RiftHazardTimeline)
local RiftHazardView = require(Shared.RiftHazardView)
local RiftHitPips = require(Shared.RiftHitPips)

local AudioController = require(script.Parent.AudioController)
local CameraController = require(script.Parent.CameraController)
local FlightController = require(script.Parent.FlightController)
local UiLayers = require(script.Parent.UiLayers)

local RiftHazardController = {}

-- hazards are at least 1.5 s apart and each shows for pre 1.5 + warn <= 1.5 + hit 0.35 s: 3 at once
-- is the worst case
local POOL_SIZE = 6
local PRE_TIME = RiftHazardView.PRE_TIME
local WHITE = Color3.new(1, 1, 1)
local PIP_LEFT = Color3.fromRGB(255, 120, 140)
local NAVY = Color3.fromRGB(10, 14, 36)
local PIP_SPENT = Color3.fromRGB(40, 36, 52)
local PIP_SIZE = 14
-- stroke widths in px at a 1080 px tall screen; scaled to the viewport, never under MIN_RING_PX
local RING_PX, OUTLINE_PX, RIM_PX = 7, 13, 4
local MIN_RING_PX = 3
-- the first hazards of each rift carry a "Dodge the ring!" line, so a new player learns what the
-- rings mean (#580 playtest: "I saw them but didn't know what they do")
local HINT_COUNT = 2
local HINT_TEXT = "Dodge the ring! (-1 hit)"
local HINT_MARGIN = 12 -- px the hint keeps from the screen sides (#631)
local HINT_TOP = 92 -- px: above this the hint would sit on the feed header / pips, so it goes under the ring
local HINT_PX = 26 -- text size at a 1080 px tall screen

type Slot = {
	world: Vector3, -- the hazard's centre on the flight plane
	radius: number, -- studs
	gui: Frame, -- screen-space canvas, 4r studs across, centred on the projected hazard
	fill: Frame,
	backing: Frame, -- dark disc under the fill so the danger zone reads on any sky
	outline: Frame, -- dark outer outline, wider than the ring
	outlineStroke: UIStroke,
	rim: Frame, -- accent rim just inside the ring
	rimStroke: UIStroke,
	style: RiftHazardView.Style,
	ring: Frame,
	ringStroke: UIStroke,
	flash: Frame,
	hint: TextLabel, -- "Dodge the ring!" over the ring, on the first HINT_COUNT hazards of a rift
	id: number, -- hazard id it shows, 0 = free
	stamp: number,
}

-- run state (nil list = no rift)
local list: { RiftHazards.Hazard }? = nil
local runId = 0
local gen = 0 -- bumped by begin() / finish(): a stale reply does nothing
local openAt = 0 -- os.clock() when RiftOpened arrived
local anchorX, anchorY = 0, 0
local maxHits = 0
local hitsTaken = 0
local skipBefore = math.huge -- hazards whose telegraph starts before this (rift seconds) are skipped
local cursor = 1
local reported: { [number]: boolean } = {}
local ejectShown = false
local frameNo = 0
local hintsLeft = 0 -- hazards of this rift that still get the hint line

-- pooled visuals (screen space, built once and reused for every rift)
local slots: { Slot } = {}
local slotOf: { [number]: Slot } = {}

-- screen parts (built once, reused for every rift)
local hazardGui: ScreenGui? = nil -- the canvases, over the HUD panels
local strokeScale = 1 -- viewport height / 1080, refreshed per frame
local pipGui: ScreenGui? = nil
local pipFrames: { Frame } = {}
local pipNext: Frame? = nil -- the "next" pip, pulsed while only one hit is left
local pipDanger = false
local pipKinds: { string } = {} -- each pip's last kind, to spot the one a hit just took
local ejectGui: ScreenGui? = nil
local ejectFlash: Frame? = nil
local ejectLabel: TextLabel? = nil
local ejectSub: TextLabel? = nil -- "N caught" under the eject line (#580)
local caughtNow = 0 -- rift catches so far (setCaught), for the eject line
local ejectTween: Tween? = nil

local function circle(parent: Instance, name: string): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.fromScale(0.5, 0.5)
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = f
	f.Parent = parent
	return f
end

local function stroke(f: Frame, thickness: number): UIStroke
	local s = Instance.new("UIStroke")
	s.Thickness = thickness
	s.Transparency = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = f
	return s
end

-- One ScreenGui over the HUD panels (a hazard under the altitude panel still hits, so it must show).
-- IgnoreGuiInset, so its pixels match Camera:WorldToViewportPoint.
local function ensureHazardGui(): ScreenGui
	local existing = hazardGui
	if existing and existing.Parent then
		return existing
	end
	local g = Instance.new("ScreenGui")
	g.Name = "RiftHazards"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.DisplayOrder = UiLayers.HudFeed -- over the HUD side panels: a hazard there still hits
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	hazardGui = g
	return g
end

-- A hazard is drawn in screen space (like the scanner's rings): a square canvas that update()
-- moves onto the projected hazard centre and sizes to 4r studs each frame. The layers inside are
-- sized as fractions of it.
local function makeSlot(parent: Instance): Slot
	local gui = Instance.new("Frame")
	gui.Name = "RiftHazard"
	gui.AnchorPoint = Vector2.new(0.5, 0.5)
	gui.BackgroundTransparency = 1
	gui.BorderSizePixel = 0
	gui.ZIndex = 1
	gui.Visible = false
	-- layers, bottom to top: dark backing disc, kind-coloured fill, dark outline (wider than the
	-- ring), bright ring, accent rim just inside it: readable on pale and dark rift skies alike
	local backing = circle(gui, "Backing")
	backing.BackgroundColor3 = NAVY
	local fill = circle(gui, "Fill")
	local outline = circle(gui, "Outline")
	local outlineStroke = stroke(outline, OUTLINE_PX)
	outlineStroke.Color = NAVY
	local ring = circle(gui, "Ring")
	local ringStroke = stroke(ring, RING_PX)
	local rim = circle(gui, "Rim")
	local rimStroke = stroke(rim, RIM_PX)
	local flash = circle(gui, "Flash")
	flash.BackgroundColor3 = WHITE
	local hint = Instance.new("TextLabel")
	hint.Name = "Hint"
	hint.AnchorPoint = Vector2.new(0.5, 1)
	hint.Position = UDim2.fromScale(0.5, 0)
	hint.Size = UDim2.fromOffset(0, 0)
	hint.AutomaticSize = Enum.AutomaticSize.XY
	hint.BackgroundTransparency = 1
	hint.Font = Enum.Font.GothamBlack
	hint.Text = HINT_TEXT
	hint.TextSize = HINT_PX
	hint.TextColor3 = WHITE
	hint.ZIndex = 3
	hint.Visible = false
	local hintStroke = Instance.new("UIStroke")
	hintStroke.Thickness = 3
	hintStroke.Color = NAVY
	hintStroke.Parent = hint
	hint.Parent = gui
	gui.Parent = parent
	return {
		world = Vector3.zero,
		radius = 1,
		gui = gui,
		fill = fill,
		backing = backing,
		outline = outline,
		outlineStroke = outlineStroke,
		rim = rim,
		rimStroke = rimStroke,
		style = RiftHazardView.style(nil),
		ring = ring,
		ringStroke = ringStroke,
		flash = flash,
		hint = hint,
		id = 0,
		stamp = 0,
	}
end

local function releaseSlot(s: Slot)
	slotOf[s.id] = nil
	s.id = 0
	s.gui.Visible = false
	s.hint.Visible = false
end

-- Stroke widths follow the screen height: about 7 / 13 / 4 px at 1080 p, the ring never under 3 px.
local function applyStrokes(s: Slot)
	s.ringStroke.Thickness = math.max(MIN_RING_PX, RING_PX * strokeScale)
	s.outlineStroke.Thickness = math.max(MIN_RING_PX + 3, OUTLINE_PX * strokeScale)
	s.rimStroke.Thickness = math.max(2, RIM_PX * strokeScale)
	s.hint.TextSize = math.max(16, math.floor(HINT_PX * strokeScale))
	local hs = s.hint:FindFirstChildOfClass("UIStroke")
	if hs then
		hs.Thickness = math.max(2, 3 * strokeScale)
	end
end

local function slotFor(h: RiftHazards.Hazard): Slot?
	local s = slotOf[h.id]
	if s then
		return s
	end
	for _, c in slots do
		if c.id == 0 then
			c.id = h.id
			slotOf[h.id] = c
			-- the canvas holds the warn's widest ring (2x the radius): 4r studs across, sized per frame
			c.radius = h.radius
			c.world = FlightController.toWorld(anchorX + h.x, anchorY + h.y)
			local st = RiftHazardView.style(h.kind)
			c.style = st
			c.fill.BackgroundColor3 = st.color
			c.rimStroke.Color = st.accent
			c.ringStroke.Color = st.color
			c.hint.Visible = hintsLeft > 0
			if hintsLeft > 0 then
				hintsLeft -= 1
			end
			applyStrokes(c)
			c.gui.Visible = true
			return c
		end
	end
	return nil
end

-- phase: "pre" (client lead-in), "warn" or "hit"
local function drawSlot(s: Slot, f: RiftHazardView.Frame, phase: string)
	local st = s.style
	local ringSize = f.ringScale * 0.5 -- of the 4r canvas: the disc is 0.5
	local size = UDim2.fromScale(ringSize, ringSize)
	s.ring.Size = size
	s.outline.Size = UDim2.fromScale(ringSize * 1.1, ringSize * 1.1)
	s.rim.Size = UDim2.fromScale(ringSize * 0.88, ringSize * 0.88)
	s.backing.Size = size
	-- pre ramps every layer up to exactly where the warn starts (pre progress = ringAlpha / 0.35),
	-- so the handover doesn't pop
	local preP = if phase == "pre" then math.clamp(f.ringAlpha / 0.35, 0, 1) else 1
	local fillA = math.clamp(f.fillAlpha + 0.15 * preP, 0, 1)
	s.fill.BackgroundTransparency = 1 - fillA
	-- the dark backing carries the ring on pale skies: 45 % -> 75 % opaque through the warn,
	-- fading out with the hit
	local backingA = if phase == "warn"
		then 0.45 + 0.3 * f.ringAlpha
		elseif phase == "hit" then 0.75 * f.ringAlpha
		else (0.45 + 0.3 * 0.35) * preP
	s.backing.BackgroundTransparency = 1 - backingA
	-- blink to white through the warn (the pulse speeds up toward the hit): reads on every palette.
	-- The warn's pulse starts at 0.5, so pre eases into that tint.
	local whiteness = if phase == "pre" then 0.85 * 0.5 * preP else 0.85 * f.pulse
	s.ringStroke.Color = st.color:Lerp(WHITE, whiteness)
	s.ringStroke.Transparency = 1 - f.ringAlpha
	s.outlineStroke.Transparency = 1 - math.clamp(f.ringAlpha * 0.9 + 0.1, 0, 1) * 0.75
	s.rimStroke.Transparency = 1 - f.ringAlpha
	local flashSize = 0.5 * (1 + 0.35 * f.flash)
	s.flash.Size = UDim2.fromScale(flashSize, flashSize)
	s.flash.BackgroundTransparency = 1 - f.flash * 0.8
	if s.hint.Visible then
		-- just above the ring's outline (canvas fractions: the outline is ringSize * 1.1 across),
		-- in through the pre-telegraph, solid through the warn, gone with the hit
		-- kept on screen (#631): a ring near a side slides its line inward, a ring near the top
		-- puts it under the ring. Read from the canvas' own Position/Size (placeCanvas runs after
		-- drawSlot, so this is last frame's spot: a pixel or two off while the ring drifts, and the
		-- hint is still transparent on a slot's first frames).
		local cx, cy = s.gui.Position.X.Offset, s.gui.Position.Y.Offset
		local canvas = s.gui.Size.X.Offset
		local vp = workspace.CurrentCamera.ViewportSize
		local hw, hh = s.hint.AbsoluteSize.X, s.hint.AbsoluteSize.Y
		local lo, hi = HINT_MARGIN + hw * 0.5, vp.X - HINT_MARGIN - hw * 0.5
		local dx = (if lo <= hi then math.clamp(cx, lo, hi) else vp.X * 0.5) - cx
		local above = cy + canvas * (-ringSize * 0.55 - 0.04)
		if above - hh < HINT_TOP then
			s.hint.AnchorPoint = Vector2.new(0.5, 0)
			s.hint.Position = UDim2.new(0.5, dx, 0.5 + ringSize * 0.55 + 0.04, 0)
		else
			s.hint.AnchorPoint = Vector2.new(0.5, 1)
			s.hint.Position = UDim2.new(0.5, dx, 0.5 - ringSize * 0.55 - 0.04, 0)
		end
		local a = if phase == "hit" then 0 elseif phase == "pre" then preP else 1
		s.hint.TextTransparency = 1 - a
		local hs = s.hint:FindFirstChildOfClass("UIStroke")
		if hs then
			hs.Transparency = 1 - a
		end
	end
end

-- Moves the canvas onto the projected hazard centre and sizes it to 4r studs (pxPerStud is the
-- flight plane's scale this frame).
local function placeCanvas(s: Slot, cam: Camera, pxPerStud: number)
	local p = cam:WorldToViewportPoint(s.world)
	local px = 4 * s.radius * pxPerStud
	s.gui.Position = UDim2.fromOffset(p.X, p.Y)
	s.gui.Size = UDim2.fromOffset(px, px)
end

-- A pip a hit just took: it pops big and white, then shrinks into the spent colour, and the row
-- shakes, so the player sees what the hit cost.
local function popPip(f: Frame)
	f.BackgroundColor3 = WHITE
	f.Size = UDim2.fromOffset(PIP_SIZE * 2.2, PIP_SIZE * 2.2)
	local info = TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	TweenService:Create(f, info, { Size = UDim2.fromOffset(PIP_SIZE, PIP_SIZE), BackgroundColor3 = PIP_SPENT }):Play()
	local row = f.Parent
	if row and row:IsA("Frame") then
		local home = UDim2.new(0.5, 0, 0, 66)
		row.Position = home + UDim2.fromOffset(8, 0)
		local shake = TweenInfo.new(0.06, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 3, true)
		local t = TweenService:Create(row, shake, { Position = home - UDim2.fromOffset(8, 0) })
		t.Completed:Connect(function()
			row.Position = home
		end)
		t:Play()
	end
end

local function setPips(hits: number)
	hitsTaken = hits
	local row = RiftHitPips.row(hits, maxHits)
	pipDanger = row.danger
	pipNext = nil
	for i, f in pipFrames do
		local kind = row.pips[i]
		local left = kind ~= "lost"
		local justLost = not left and pipKinds[i] ~= nil and pipKinds[i] ~= "lost"
		pipKinds[i] = kind
		local s = f:FindFirstChildOfClass("UIStroke")
		if s then
			s.Color = if left then WHITE else Color3.fromRGB(110, 100, 130)
		end
		if justLost then
			popPip(f)
		else
			f.BackgroundColor3 = if left then PIP_LEFT else PIP_SPENT
			f.Size = UDim2.fromOffset(PIP_SIZE, PIP_SIZE)
		end
		if kind == "next" then
			pipNext = f
		end
	end
end

local function buildPips()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local g: ScreenGui
	local existing = pipGui
	if existing and existing.Parent then
		g = existing
	else
		g = Instance.new("ScreenGui")
		g.Name = "RiftHitPips"
		g.ResetOnSpawn = false
		g.IgnoreGuiInset = true
		g.DisplayOrder = UiLayers.ScreenFx
		g.Enabled = false
		-- centred under the feed header and the seconds countdown (RiftClientController, y 44-62):
		-- clear of the battery / hull panel, the cargo bar and the top-right chip, on PC and phone
		local row = Instance.new("Frame")
		row.Name = "Row"
		row.AnchorPoint = Vector2.new(0.5, 0)
		row.Position = UDim2.new(0.5, 0, 0, 66)
		row.Size = UDim2.fromOffset(0, PIP_SIZE)
		row.AutomaticSize = Enum.AutomaticSize.X
		row.BackgroundTransparency = 1
		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		layout.Padding = UDim.new(0, 5)
		layout.VerticalAlignment = Enum.VerticalAlignment.Center
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = row
		-- what the pips are (#580 playtest)
		local label = Instance.new("TextLabel")
		label.Name = "Label"
		label.LayoutOrder = 0
		label.Size = UDim2.fromOffset(0, PIP_SIZE)
		label.AutomaticSize = Enum.AutomaticSize.X
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.GothamBold
		label.Text = "HITS LEFT"
		label.TextSize = 12
		label.TextColor3 = WHITE
		local ls = Instance.new("UIStroke")
		ls.Thickness = 1.5
		ls.Color = NAVY
		ls.Parent = label
		label.Parent = row
		-- ScannerController keeps its off-screen blips off the pips (#631)
		CollectionService:AddTag(row, "ScannerAvoid")
		row.Parent = g
		g.Parent = playerGui
		pipGui = g
	end
	local row = g:FindFirstChild("Row") :: Frame
	for _, f in pipFrames do
		f:Destroy()
	end
	table.clear(pipFrames)
	table.clear(pipKinds)
	for i = 1, maxHits do
		local f = Instance.new("Frame")
		f.Name = "Pip" .. i
		f.LayoutOrder = i
		f.Size = UDim2.fromOffset(PIP_SIZE, PIP_SIZE)
		f.BorderSizePixel = 0
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = f
		local s = Instance.new("UIStroke")
		s.Thickness = 1.5
		s.Parent = f
		f.Parent = row
		pipFrames[i] = f
	end
	setPips(0)
end

local function buildEject()
	if ejectGui and ejectGui.Parent then
		return
	end
	local g = Instance.new("ScreenGui")
	g.Name = "RiftEject"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.ScreenInsets = Enum.ScreenInsets.None
	g.DisplayOrder = UiLayers.ScreenFx + 1
	g.Enabled = false
	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Color3.fromRGB(255, 70, 100)
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Parent = g
	-- "The rift threw you out!" over "N caught" (#580): scaled text, 60 % wide so it stays clear of
	-- the left HUD panels (they draw above this layer) on a 667 px wide phone
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.4)
	label.Size = UDim2.new(0.6, 0, 0, 52)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.Text = "The Rift threw you out!"
	label.TextScaled = true
	label.TextColor3 = WHITE
	label.TextTransparency = 1
	label.Parent = g
	local c = Instance.new("UITextSizeConstraint")
	c.MaxTextSize = 40
	c.Parent = label
	local s = Instance.new("UIStroke")
	s.Thickness = 3
	s.Color = Color3.fromRGB(60, 10, 30)
	s.Parent = label
	local sub = Instance.new("TextLabel")
	sub.Name = "Caught"
	sub.AnchorPoint = Vector2.new(0, 0)
	sub.Position = UDim2.new(0, 0, 1, 2)
	sub.Size = UDim2.new(1, 0, 0, 30)
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.GothamBlack
	sub.Text = ""
	sub.TextScaled = true
	sub.TextColor3 = Color3.fromRGB(255, 226, 120)
	sub.TextTransparency = 1
	sub.Parent = label
	local sc = Instance.new("UITextSizeConstraint")
	sc.MaxTextSize = 26
	sc.Parent = sub
	local ss = Instance.new("UIStroke")
	ss.Thickness = 2.5
	ss.Color = Color3.fromRGB(60, 10, 30)
	ss.Parent = sub
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	ejectGui, ejectFlash, ejectLabel, ejectSub = g, flash, label, sub
end

local function clearVisuals()
	for _, s in slots do
		if s.id ~= 0 then
			releaseSlot(s)
		end
	end
	table.clear(slotOf)
end

-- Start the rift's hazards. `at` = os.clock() when RiftOpened arrived; the anchor is the drone's
-- position at that moment (the same one CreatureSimClient.beginRift gets).
function RiftHazardController.begin(info: {
	runId: number,
	seed: number,
	index: number,
	duration: number,
	maxHits: number,
	at: number,
	anchorX: number,
	anchorY: number,
})
	RiftHazardController.finish()
	gen += 1
	local built = RiftHazards.build(info.seed, info.index, info.duration)
	list = built
	runId = info.runId
	openAt = info.at
	anchorX, anchorY = info.anchorX, info.anchorY
	maxHits = math.max(1, math.floor(info.maxHits))
	hitsTaken = 0
	skipBefore = math.huge -- nothing shows until the entrance is over (entranceDone)
	cursor = 1
	table.clear(reported)
	ejectShown = false
	hintsLeft = HINT_COUNT
	caughtNow = 0
	local g = ensureHazardGui()
	if #slots == 0 or slots[1].gui.Parent ~= g then
		for _, s in slots do
			s.gui:Destroy()
		end
		table.clear(slots)
		for _ = 1, POOL_SIZE do
			table.insert(slots, makeSlot(g))
		end
	end
	buildPips()
end

-- The entrance (screen effects or cinematic) is over and the HUD is visible: from here hazards
-- show. Any hazard whose telegraph began before now is skipped for good (the player could not see it).
-- holdSeconds (the goal card's time on screen, #580) moves that point later: no ring while the
-- card is up. Skipped hazards are never reported, and the server never forces a hit.
function RiftHazardController.entranceDone(holdSeconds: number?)
	if not list or skipBefore ~= math.huge then
		return
	end
	local hold = if typeof(holdSeconds) == "number"
			and holdSeconds == holdSeconds
			and holdSeconds > 0
		then math.min(holdSeconds, 10)
		else 0
	skipBefore = os.clock() - openAt + hold
	if pipGui then
		pipGui.Enabled = true
	end
end

-- The drone was hit by hazard `h` (client-detected). Feedback now, report once.
local function onHit(h: RiftHazards.Hazard)
	reported[h.id] = true
	CameraController.shake(0.06)
	AudioController.play("HullHit")
	local myGen, myRun = gen, runId
	task.spawn(function()
		local ok, res = pcall(Net.invoke, "HazardHit", myRun, h.id)
		if gen ~= myGen or not ok or typeof(res) ~= "table" or res.ok ~= true then
			return
		end
		local n = tonumber(res.riftHits)
		if n and n > hitsTaken then
			setPips(math.min(n, maxHits))
		end
		if res.ejected == true then
			RiftHazardController.eject()
		end
	end)
end

-- Per frame while the rift is open and the drone flies. (droneX, droneY) = FlightController.state.
function RiftHazardController.update(droneX: number, droneY: number)
	local hazards = list
	if not hazards or skipBefore == math.huge then
		return
	end
	frameNo += 1
	local nextPip = pipNext
	if nextPip and pipDanger then
		-- one hit left: the "next" pip beats
		local px = math.floor(PIP_SIZE * (1 + 0.35 * (0.5 + 0.5 * math.sin(os.clock() * 9))))
		nextPip.Size = UDim2.fromOffset(px, px)
	end
	local t = os.clock() - openAt
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1920, 1080)
	local newScale = math.max(vp.Y, 1) / 1080
	local rescale = math.abs(newScale - strokeScale) > 0.01
	strokeScale = newScale
	-- px per stud on the flight plane this frame (the canvases are sized in studs)
	local pxPerStud = 0
	if cam then
		local here = FlightController.toWorld(droneX, droneY)
		local a = cam:WorldToViewportPoint(here)
		local b = cam:WorldToViewportPoint(here + Vector3.new(1, 0, 0))
		pxPerStud = math.abs(b.X - a.X)
	end
	cursor = math.max(cursor, RiftHazardTimeline.firstLive(hazards, t))
	local active = RiftHazardTimeline.activeAt(hazards, t, cursor)
	local dx, dy = droneX - anchorX, droneY - anchorY
	for _, a in active do
		local h = a.hazard :: RiftHazards.Hazard
		if h.at - h.warn < skipBefore then
			continue -- its telegraph started under the entrance: never shown, never reported
		end
		local s = slotFor(h)
		if s then
			s.stamp = frameNo
			drawSlot(s, RiftHazardView.frame(a), a.phase)
			if cam then
				placeCanvas(s, cam, pxPerStud)
			end
		end
		if a.phase == "hit" and not reported[h.id] and RiftHazardTimeline.hits(h, t, dx, dy) then
			onHit(h)
		end
	end
	-- pre-telegraph: hazards whose warn starts within PRE_TIME (sorted by `at`, so stop at the first
	-- one that is still further away). Same skip rule as above: drawn only if its warn comes after
	-- the entrance.
	for i = cursor, #hazards do
		local h = hazards[i]
		local warnAt = h.at - h.warn
		if warnAt - PRE_TIME > t then
			break
		end
		if t < warnAt and warnAt >= skipBefore then
			local s = slotFor(h)
			if s then
				s.stamp = frameNo
				drawSlot(s, RiftHazardView.preFrame(1 - (warnAt - t) / PRE_TIME), "pre")
				if cam then
					placeCanvas(s, cam, pxPerStud)
				end
			end
		end
	end
	if rescale then
		for _, s in slots do
			if s.id ~= 0 then
				applyStrokes(s)
			end
		end
	end
	for _, s in slots do
		if s.id ~= 0 and s.stamp ~= frameNo then
			releaseSlot(s)
		end
	end
end

-- Rift catches so far (ExpeditionController, server-confirmed); the eject line shows it.
function RiftHazardController.setCaught(n: number)
	caughtNow = if typeof(n) == "number" and n == n and n > 0 then math.floor(n) else 0
end

-- "The rift threw you out!" + "N caught": a red flash and the words, right away (not on the results
-- card), fading over about 2.4 s. Once per rift.
function RiftHazardController.eject()
	if ejectShown then
		return
	end
	ejectShown = true
	buildEject()
	local g, flash, label, sub = ejectGui, ejectFlash, ejectLabel, ejectSub
	if not g or not flash or not label or not sub then
		return
	end
	if ejectTween then
		ejectTween:Cancel()
	end
	g.Enabled = true
	flash.BackgroundTransparency = 0.55
	label.TextTransparency = 0
	label.Position = UDim2.fromScale(0.5, 0.4)
	sub.Text = `{caughtNow} caught`
	sub.TextTransparency = 0
	local info = TweenInfo.new(2.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	local tween = TweenService:Create(flash, info, { BackgroundTransparency = 1 })
	TweenService:Create(label, info, { TextTransparency = 1, Position = UDim2.fromScale(0.5, 0.36) }):Play()
	TweenService:Create(sub, info, { TextTransparency = 1 }):Play()
	tween.Completed:Connect(function()
		if ejectGui then
			ejectGui.Enabled = false
		end
	end)
	ejectTween = tween
	tween:Play()
	CameraController.shake(0.12)
	AudioController.play("HullHit", { pitch = 0.8 })
end

-- The rift is over (any reason): drop the hazards and the pips. The eject flash fades on its own.
function RiftHazardController.finish()
	gen += 1
	list = nil
	skipBefore = math.huge
	clearVisuals()
	if pipGui then
		pipGui.Enabled = false
	end
end

return RiftHazardController
