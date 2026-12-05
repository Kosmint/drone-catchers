--!strict
-- RiftHazardController (Stage 11 #578): rift hazards on the client. begin() builds the same
-- schedule as the server (Shared/RiftHazards from the rift's seed), update() draws each hazard's
-- warning ring + hit flash, detects a hit with RiftHazardTimeline.hits and reports it once through
-- HazardHit. A rift hit costs no hull: the hits-left pips drop from the reply's `riftHits`, and the
-- hit that reaches maxHits ejects the drone (RiftClosed "ejected": a short "Too many hits!" moment,
-- then ExpeditionController leaves the rift like a "time" close).
--
-- Rules this module keeps:
--   * the clock is seconds since RiftOpened arrived (the server's window starts there, not after
--     the entrance), so a hit is never "late";
--   * the drone can move during an entrance cinematic but the screen is covered, so a hazard whose
--     telegraph would start before the entrance ends is skipped: never drawn, never reported
--     (a skipped hit is not forced by the server);
--   * a hit is only reported when the drone's centre is inside the hazard's disc during its hit
--     window (RiftHazardTimeline.hits, no pad), once per hazard.
-- Drawing uses a fixed pool of BillboardGuis made once per rift: nothing is created per frame.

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

local POOL_SIZE = 6 -- hazards are at least 1.5 s apart and warn at most 1.5 s: 3 at once is the worst case
local WHITE = Color3.new(1, 1, 1)
local PIP_LEFT = Color3.fromRGB(255, 120, 140)
local NAVY = Color3.fromRGB(10, 14, 36)
local PIP_SPENT = Color3.fromRGB(40, 36, 52)
local PIP_SIZE = 14

type Slot = {
	part: Part,
	gui: BillboardGui,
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

-- pooled visuals
local folder: Folder? = nil
local slots: { Slot } = {}
local slotOf: { [number]: Slot } = {}

-- screen parts (built once, reused for every rift)
local pipGui: ScreenGui? = nil
local pipFrames: { Frame } = {}
local pipNext: Frame? = nil -- the "next" pip, pulsed while only one hit is left
local pipDanger = false
local ejectGui: ScreenGui? = nil
local ejectFlash: Frame? = nil
local ejectLabel: TextLabel? = nil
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

local function makeSlot(parent: Instance): Slot
	local part = Instance.new("Part")
	part.Name = "RiftHazard"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.one
	local gui = Instance.new("BillboardGui")
	gui.Adornee = part
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromScale(8, 8)
	gui.Enabled = false
	-- layers, bottom to top: dark backing disc, kind-coloured fill, dark outline (wider than the
	-- ring), bright ring, accent rim just inside it: readable on pale and dark rift skies alike
	local backing = circle(gui, "Backing")
	backing.BackgroundColor3 = NAVY
	local fill = circle(gui, "Fill")
	local outline = circle(gui, "Outline")
	local outlineStroke = stroke(outline, 9)
	outlineStroke.Color = NAVY
	local ring = circle(gui, "Ring")
	local ringStroke = stroke(ring, 5)
	local rim = circle(gui, "Rim")
	local rimStroke = stroke(rim, 3)
	local flash = circle(gui, "Flash")
	flash.BackgroundColor3 = WHITE
	gui.Parent = part
	part.Parent = parent
	return {
		part = part,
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
		id = 0,
		stamp = 0,
	}
end

local function releaseSlot(s: Slot)
	slotOf[s.id] = nil
	s.id = 0
	s.gui.Enabled = false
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
			-- the canvas holds the widest ring (2x the radius): 4r studs across
			c.gui.Size = UDim2.fromScale(4 * h.radius, 4 * h.radius)
			c.part.Position = FlightController.toWorld(anchorX + h.x, anchorY + h.y)
			local st = RiftHazardView.style(h.kind)
			c.style = st
			c.fill.BackgroundColor3 = st.color
			c.rimStroke.Color = st.accent
			c.ringStroke.Color = st.color
			c.gui.Enabled = true
			return c
		end
	end
	return nil
end

local function drawSlot(s: Slot, a: RiftHazardTimeline.Active)
	local f = RiftHazardView.frame(a)
	local st = s.style
	local ringSize = f.ringScale * 0.5 -- of the 4r canvas: the disc is 0.5
	local size = UDim2.fromScale(ringSize, ringSize)
	s.ring.Size = size
	s.outline.Size = UDim2.fromScale(ringSize * 1.1, ringSize * 1.1)
	s.rim.Size = UDim2.fromScale(ringSize * 0.88, ringSize * 0.88)
	s.backing.Size = size
	local fillA = math.clamp(f.fillAlpha + 0.15, 0, 1)
	s.fill.BackgroundTransparency = 1 - fillA
	s.backing.BackgroundTransparency = 1 - math.clamp(fillA * 1.4, 0, 0.7)
	-- blink toward white as the hit nears: reads on the dark Null palette too
	s.ringStroke.Color = st.color:Lerp(WHITE, 0.6 * f.pulse)
	s.ringStroke.Transparency = 1 - f.ringAlpha
	s.outlineStroke.Transparency = 1 - math.clamp(f.ringAlpha * 0.9 + 0.1, 0, 1) * 0.75
	s.rimStroke.Transparency = 1 - f.ringAlpha
	local flashSize = 0.5 * (1 + 0.35 * f.flash)
	s.flash.Size = UDim2.fromScale(flashSize, flashSize)
	s.flash.BackgroundTransparency = 1 - f.flash * 0.8
end

local function setPips(hits: number)
	hitsTaken = hits
	local row = RiftHitPips.row(hits, maxHits)
	pipDanger = row.danger
	pipNext = nil
	for i, f in pipFrames do
		local kind = row.pips[i]
		local left = kind ~= "lost"
		f.BackgroundColor3 = if left then PIP_LEFT else PIP_SPENT
		f.Size = UDim2.fromOffset(PIP_SIZE, PIP_SIZE)
		local s = f:FindFirstChildOfClass("UIStroke")
		if s then
			s.Color = if left then WHITE else Color3.fromRGB(110, 100, 130)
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
		layout.Parent = row
		row.Parent = g
		g.Parent = playerGui
		pipGui = g
	end
	local row = g:FindFirstChild("Row") :: Frame
	for _, f in pipFrames do
		f:Destroy()
	end
	table.clear(pipFrames)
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
	g.DisplayOrder = UiLayers.ScreenFx + 1
	g.Enabled = false
	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Color3.fromRGB(255, 70, 100)
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Parent = g
	local label = Instance.new("TextLabel")
	label.Name = "Text"
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.4)
	label.Size = UDim2.fromOffset(360, 56)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.Text = "Too many hits!"
	label.TextSize = 40
	label.TextScaled = false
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
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	ejectGui, ejectFlash, ejectLabel = g, flash, label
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
	if not folder or not folder.Parent then
		local f = Instance.new("Folder")
		f.Name = "RiftHazardFx"
		f.Parent = workspace:FindFirstChild("FlightSpace") or workspace
		folder = f
		table.clear(slots)
		for _ = 1, POOL_SIZE do
			table.insert(slots, makeSlot(f))
		end
	end
	buildPips()
end

-- The entrance (screen effects or cinematic) is over and the HUD is visible: from here hazards
-- show. Any hazard whose telegraph began before now is skipped for good (the player could not see it).
function RiftHazardController.entranceDone()
	if not list or skipBefore ~= math.huge then
		return
	end
	skipBefore = os.clock() - openAt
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
			drawSlot(s, a)
		end
		if a.phase == "hit" and not reported[h.id] and RiftHazardTimeline.hits(h, t, dx, dy) then
			onHit(h)
		end
	end
	for _, s in slots do
		if s.id ~= 0 and s.stamp ~= frameNo then
			releaseSlot(s)
		end
	end
end

-- "Too many hits!": a red flash and the words, fading over about 1.8 s. Once per rift.
function RiftHazardController.eject()
	if ejectShown then
		return
	end
	ejectShown = true
	buildEject()
	local g, flash, label = ejectGui, ejectFlash, ejectLabel
	if not g or not flash or not label then
		return
	end
	if ejectTween then
		ejectTween:Cancel()
	end
	g.Enabled = true
	flash.BackgroundTransparency = 0.55
	label.TextTransparency = 0
	label.Position = UDim2.fromScale(0.5, 0.4)
	local info = TweenInfo.new(1.8, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	local tween = TweenService:Create(flash, info, { BackgroundTransparency = 1 })
	TweenService:Create(label, info, { TextTransparency = 1, Position = UDim2.fromScale(0.5, 0.36) }):Play()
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
