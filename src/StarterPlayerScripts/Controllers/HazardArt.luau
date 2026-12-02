--!strict
-- HazardArt: small shared helpers for the Chapter 2 hazard modules (#339): flat camera-facing
-- cards in the demo style (thin anchored parts with a SurfaceGui, like SkyController's sky
-- cards), placed on the flight plane just behind the drone and in front of every sky card,
-- plus the "is this hazard live for the drone right now" check and per-kind ordinals.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Hazards = require(Shared.Config.Hazards)

local Controllers = script.Parent
local FlightController = require(Controllers.FlightController)
local HazardClient = require(Controllers.HazardClient)

local ORIGIN = Balance.flight.origin

local HazardArt = {}

HazardArt.PARK = CFrame.new(0, -10000, 0)
-- flight-plane depth offsets: the drone is at 0, the nearest sky cards at -1 (SkyController
-- planeZ(1)), so hazards drawn here sit in front of the sky and never cover the drone
HazardArt.Z_BACK = -0.6 -- lane markers, glow
HazardArt.Z_FRONT = -0.3 -- the dangerous objects themselves

export type Card = { part: Part, gui: SurfaceGui }

-- a folder for one module's run objects in FlightSpace
function HazardArt.folder(name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = workspace:FindFirstChild("FlightSpace") or workspace
	return f
end

-- a thin, parked, non-colliding part with a SurfaceGui the flight camera sees (canvas px)
function HazardArt.card(name: string, parent: Instance, canvas: Vector2): Card
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.new(1, 1, 0.05)
	p.CFrame = HazardArt.PARK
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Back -- the camera looks down -Z and sees the +Z (Back) face
	g.LightInfluence = 0
	g.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	g.CanvasSize = canvas
	g.Parent = p
	p.Parent = parent
	return { part = p, gui = g }
end

function HazardArt.image(parent: Instance, image: string): ImageLabel
	local l = Instance.new("ImageLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(1, 1)
	l.Image = image
	l.ScaleType = Enum.ScaleType.Stretch
	l.Parent = parent
	return l
end

function HazardArt.frame(parent: Instance, color: Color3, pos: UDim2, size: UDim2, round: number?): Frame
	local f = Instance.new("Frame")
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = pos
	f.Size = size
	f.Parent = parent
	if round then
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(round, 0)
		c.Parent = f
	end
	return f
end

-- place a card centred on flight coords (x, y), w x h studs, turned rotZ radians
function HazardArt.place(card: Card, x: number, y: number, w: number, h: number, rotZ: number, z: number)
	local size = Vector3.new(math.max(0.05, w), math.max(0.05, h), 0.05)
	if card.part.Size ~= size then
		card.part.Size = size
	end
	card.part.CFrame = CFrame.new(ORIGIN.X + x, ORIGIN.Y + y, ORIGIN.Z + z) * CFrame.Angles(0, 0, rotZ)
end

function HazardArt.park(card: Card)
	card.part.CFrame = HazardArt.PARK
end

-- this hazard belongs to the run's chapter (every chapter reuses the same altitudes)
function HazardArt.inChapter(def: Hazards.Hazard): boolean
	return (def.chapter or 1) == FlightController.state.chapter
end

-- the drone can steer and is inside the hazard's band (not on the exit dive / locked / wrecked)
function HazardArt.live(def: Hazards.Hazard): boolean
	local fs = FlightController.state
	if not fs.active or fs.locked or fs.diving or fs.hull <= 0 then
		return false
	end
	return fs.y >= def.bandFrom and fs.y <= math.min(def.bandTo, fs.maxAltitude)
end

-- ordinal of every event of one kind in this run (ids are shared by all kinds); rebuilt when
-- the schedule changes
type OrdinalCache = { events: { any }, n: number, map: { [number]: number } }
local ordinalCache: { [string]: OrdinalCache } = {}
function HazardArt.ordinal(kind: string, eventId: number): number
	local events = HazardClient.events()
	local cached = ordinalCache[kind]
	if cached and cached.events == events and cached.n == #events then
		return cached.map[eventId] or eventId
	end
	local map: { [number]: number } = {}
	local n = 0
	for _, e in events do
		if e.kind == kind then
			n += 1
			map[e.id] = n
		end
	end
	ordinalCache[kind] = { events = events, n = #events, map = map }
	return map[eventId] or eventId
end

-- the centre of a lane meant to pass beside the drone: `offset` studs to `side` (+1 up, -1 down),
-- kept inside [lo, hi]. If the clamp would bring it closer than `minClear` (band edge, floor,
-- rocket ceiling), it goes to the other side instead; if neither side fits, the roomier one.
function HazardArt.sideLane(y: number, offset: number, side: number, lo: number, hi: number, minClear: number): number
	hi = math.max(lo, hi)
	local a = math.clamp(y + side * offset, lo, hi)
	if math.abs(a - y) >= minClear then
		return a
	end
	local b = math.clamp(y - side * offset, lo, hi)
	if math.abs(b - y) >= minClear or math.abs(b - y) > math.abs(a - y) then
		return b
	end
	return a
end

-- the flight-plane rectangle the camera shows: centre x, y and width, height (studs)
function HazardArt.view(): (number, number, number, number)
	local fs = FlightController.state
	local cam = workspace.CurrentCamera
	local aspect = 16 / 9
	local vx, vy = fs.x, fs.y
	if cam then
		local vp = cam.ViewportSize
		if vp.Y > 0 then
			aspect = vp.X / vp.Y
		end
		local cf = cam.CFrame
		local look = cf.LookVector
		if math.abs(look.Z) > 1e-4 then
			local t = (ORIGIN.Z - cf.Position.Z) / look.Z
			if t > 0 then
				local hit = cf.Position + look * t
				vx = hit.X - ORIGIN.X
				vy = hit.Y - ORIGIN.Y
			end
		end
	end
	local h = Balance.flight.viewHeight
	return vx, vy, h * aspect, h
end

return HazardArt
