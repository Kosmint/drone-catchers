--!strict
-- RadiationHazard: the Chapter 2 radiation belt inside Moon Approach (#339;
-- Config/Hazards.byId.RadiationBelt, continuous, band 280..360, battery drain x1.5).
--
--   The belt is drawn in the world, so the player sees it coming: glowing green-yellow edges at
--   bandFrom and bandTo, a faint tinted haze between them with drifting motes.
--   Inside the belt: battery drains DEF.drain times faster (FlightController.setDrainMult),
--   Geiger-counter ticks, a green glow at the screen edges, Mood Tension, and a one-time info
--   warning per run. Leaving the belt (or Recall / the exit dive) ends all of it at once.
--   Counter-play: cross the belt quickly, or hunt above or below it; it never damages the hull.
--
-- No schedule and no server check: the drain only shortens the player's own run (the server's
-- battery limit is the upper bound, like ColdHazard). Chapter 2 runs only.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Hazards = require(Shared.Config.Hazards)
local Mood = require(Shared.Mood)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local HazardArt = require(Controllers.HazardArt)
local UiLayers = require(script.Parent.UiLayers)

local DEF = Hazards.byId.RadiationBelt
local BAND_FROM = DEF.bandFrom
local BAND_TO = DEF.bandTo
local DRAIN = DEF.drain or 1.5
local EDGE_H = 2.4 -- studs
local GLOW_IN = 2.5 -- screen glow fade-in rate (1/s)
local GLOW_OUT = 4

local BELT_COLOR = Color3.fromRGB(150, 255, 110)
local EDGE_COLOR = Color3.fromRGB(214, 255, 120)

local RadiationHazard = {}

local folder: Folder? = nil
local haze: HazardArt.Card? = nil
local hazeFill: Frame? = nil
local edges: { { card: HazardArt.Card, grad: UIGradient } } = {}
local motes: Part? = nil
local moteEmitter: ParticleEmitter? = nil
local gui: ScreenGui? = nil
local glowFrames: { Frame } = {}

local inside = false
local warned = false
local glow = 0
local nextTick = 0
local wasActive = false
local tickRng = Random.new()

local function ensureWorld()
	if folder and folder.Parent then
		return
	end
	local f = HazardArt.folder("RadiationHazard")
	folder = f

	local h = HazardArt.card("RadiationHaze", f, Vector2.new(512, 256))
	local fill = HazardArt.frame(h.gui, BELT_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1))
	fill.BackgroundTransparency = 0.9
	haze, hazeFill = h, fill

	table.clear(edges)
	for i = 1, 2 do
		local c = HazardArt.card("RadiationEdge" .. i, f, Vector2.new(1024, 48))
		local band = HazardArt.frame(c.gui, EDGE_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1), 0.5)
		local grad = Instance.new("UIGradient")
		-- soft bumps along the edge; Offset slides them so the edge shimmers
		grad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(0.2, 0.15),
			NumberSequenceKeypoint.new(0.4, 0.5),
			NumberSequenceKeypoint.new(0.6, 0.1),
			NumberSequenceKeypoint.new(0.8, 0.45),
			NumberSequenceKeypoint.new(1, 0.55),
		})
		grad.Parent = band
		table.insert(edges, { card = c, grad = grad })
	end

	local m = Instance.new("Part")
	m.Name = "RadiationMotes"
	m.Anchored, m.CanCollide, m.CanQuery, m.CanTouch, m.CastShadow = true, false, false, false, false
	m.Transparency = 1
	m.Size = Vector3.new(1, 1, 0.1)
	m.CFrame = HazardArt.PARK
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = ColorSequence.new(EDGE_COLOR, BELT_COLOR)
	pe.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.3, 0.35),
		NumberSequenceKeypoint.new(1, 0),
	})
	pe.Transparency = NumberSequence.new(0.2, 1)
	pe.Lifetime = NumberRange.new(1.5, 3)
	pe.Speed = NumberRange.new(0.5, 2)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.LightEmission = 1
	pe.LightInfluence = 0
	pe.Rate = 0
	pe.Parent = m
	m.Parent = f
	motes, moteEmitter = m, pe
end

local function ensureGui()
	if gui and gui.Parent then
		return
	end
	local sg = Instance.new("ScreenGui")
	sg.Name = "RadiationGlow"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	sg.ScreenInsets = Enum.ScreenInsets.None
	sg.DisplayOrder = UiLayers.WorldFxBack
	sg.Enabled = false
	sg.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	table.clear(glowFrames)
	-- four edge glows, transparent toward the centre
	type Spec = { pos: UDim2, size: UDim2, rot: number }
	local specs: { Spec } = {
		{ pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.18), rot = 90 },
		{ pos = UDim2.fromScale(0, 0.82), size = UDim2.fromScale(1, 0.18), rot = -90 },
		{ pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.14, 1), rot = 0 },
		{ pos = UDim2.fromScale(0.86, 0), size = UDim2.fromScale(0.14, 1), rot = 180 },
	}
	for _, s in specs do
		local fr = Instance.new("Frame")
		fr.Position = s.pos
		fr.Size = s.size
		fr.BackgroundColor3 = BELT_COLOR
		fr.BackgroundTransparency = 1
		fr.BorderSizePixel = 0
		fr.Active = false
		local grad = Instance.new("UIGradient")
		grad.Rotation = s.rot
		grad.Transparency = NumberSequence.new(0, 1)
		grad.Parent = fr
		fr.Parent = sg
		table.insert(glowFrames, fr)
	end
	gui = sg
end

local function setInside(on: boolean)
	if on == inside then
		return
	end
	inside = on
	if on then
		FlightController.setDrainMult("Radiation", DRAIN)
		Mood.request("Radiation", "Tension")
		if not warned then
			warned = true
			HUDController.warning("Radiation belt: battery drains faster!", "info")
		end
	else
		FlightController.clearDrainMult("Radiation")
		Mood.release("Radiation")
	end
end

local function cleanupRun()
	setInside(false)
	warned = false
	glow = 0
	if folder then
		folder:Destroy()
	end
	folder, haze, hazeFill, motes, moteEmitter = nil, nil, nil, nil, nil
	table.clear(edges)
	if gui then
		gui.Enabled = false
	end
	wasActive = false
end

local function step(rawDt: number)
	local fs = FlightController.state
	if not fs.active or not HazardArt.inChapter(DEF) or BAND_FROM >= fs.maxAltitude then
		if wasActive then
			cleanupRun()
		end
		return
	end
	wasActive = true
	local dt = math.min(rawDt, 0.1)
	local steering = not fs.locked and not fs.diving and fs.hull > 0
	setInside(steering and fs.y >= BAND_FROM and fs.y <= BAND_TO)

	-- world belt: only built and drawn when it is near the view
	local vx, vy, vw, vh = HazardArt.view()
	local viewLo, viewHi = vy - vh / 2 - EDGE_H, vy + vh / 2 + EDGE_H
	local near = viewHi >= BAND_FROM and viewLo <= BAND_TO
	if near then
		ensureWorld()
	end
	local h, fill, m, pe = haze, hazeFill, motes, moteEmitter
	if h and fill and m and pe then
		local t = os.clock()
		local lo, hi = math.max(BAND_FROM, viewLo), math.min(BAND_TO, viewHi)
		if near and hi > lo then
			HazardArt.place(h, vx, (lo + hi) / 2, vw + 40, hi - lo, 0, HazardArt.Z_BACK - 0.2)
			fill.BackgroundTransparency = 0.88 + 0.03 * math.sin(t * 1.3)
			m.Size = Vector3.new(vw + 10, hi - lo, 0.1)
			m.CFrame = CFrame.new(FlightController.toWorld(vx, (lo + hi) / 2)) + Vector3.new(0, 0, -0.5)
			pe.Rate = 25
		else
			HazardArt.park(h)
			m.CFrame = HazardArt.PARK
			pe.Rate = 0
		end
		for i, edge in edges do
			local ey = if i == 1 then BAND_FROM else BAND_TO
			if near and ey >= viewLo and ey <= viewHi then
				HazardArt.place(edge.card, vx, ey, vw + 40, EDGE_H, 0, HazardArt.Z_BACK)
				edge.grad.Offset = Vector2.new(((t * 0.07 + i * 0.3) % 1) - 0.5, 0)
			else
				HazardArt.park(edge.card)
			end
		end
	end

	-- inside: screen-edge glow + Geiger ticks
	local target = if inside then 0.35 + 0.08 * math.sin(os.clock() * 3) else 0
	glow = if target > glow then math.min(target, glow + GLOW_IN * dt) else math.max(target, glow - GLOW_OUT * dt)
	if glow > 0.002 then
		ensureGui()
	end
	if gui then
		gui.Enabled = glow > 0.002
		for _, fr in glowFrames do
			fr.BackgroundTransparency = 1 - glow
		end
	end
	if inside then
		nextTick -= dt
		if nextTick <= 0 then
			-- irregular clicks, sometimes in quick bursts, like a real counter
			nextTick = if tickRng:NextNumber() < 0.3
				then tickRng:NextNumber(0.04, 0.09)
				else tickRng:NextNumber(0.12, 0.4)
			AudioController.play("Click", { volume = 0.35, pitch = tickRng:NextNumber(0.7, 1.5) })
		end
	end
end

function RadiationHazard.init()
	RunService.Heartbeat:Connect(step)
end

return RadiationHazard
