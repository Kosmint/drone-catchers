--!strict
-- SkyController: the flight sky, ported 1:1 from the approved Stage 0.5 demo (flat low-poly style).
--   * sky gradient that shifts with altitude (blue/peach -> violet/orange -> navy -> black)
--   * sun glow (fades out by ~35 km), twinkling stars, ringed planet, moon and the Earth curve
--     with its blue rim near the Edge of Space. These are "screen" layers: locked to the camera,
--     placed in demo screen units with the demo's tiny parallax.
--   * 80 flat faceted 2D clouds at five parallax depths (0.4 .. 1.25, the nearest pass in front
--     of the drone at half opacity) and the far blue mountain range (depth 0.3). These sit at
--     real 3D depths chosen so perspective gives exactly the demo's parallax.
-- Everything here is client-only and rebuilt per flight.
-- Chapter 2 (Near Space, #338; the run's chapter from FlightController): the same flat style in
-- space. A black-navy gradient, stars throughout, no clouds or mountains. Low Orbit: the Earth
-- fills the bottom and sinks away, satellites and a station drift past. Moon Approach: the big
-- Moon grows on the right. Asteroid Belt: a warm dust band with faceted rocks at three depths.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local OrbitEarth = require(Shared.OrbitEarth)
local Quality = require(Shared.Quality)
local SkyArt = require(Shared.Config.SkyArt)

local FlightController = require(script.Parent.FlightController)

local F = Balance.flight
local ORIGIN = F.origin
local VIEW_UNITS = 620 -- the demo canvas height in units
local UNIT = F.viewHeight / VIEW_UNITS -- studs per demo unit on the flight plane
local TAN = math.tan(math.rad(F.fov / 2))
local CAM_DIST = (F.viewHeight / 2) / TAN

local SkyController = {}

local folder: Folder? = nil
local rng = Random.new(7)
local clock = 0
local chapter = 1 -- the run's chapter (set in begin)
local skyKeys = SkyArt.sky

local STAR_TWINKLE_INTERVAL = 0.1 -- ~10 Hz

-- screen layers ---------------------------------------------------------------
type ScreenCard = { part: BasePart, gui: SurfaceGui, depth: number, lastW: number, lastH: number }
local gradientCard: ScreenCard? = nil
local gradient: UIGradient? = nil
local starCard: ScreenCard? = nil
type Star = { frame: Frame, x: number, y: number, s: number, tw: number }
local stars: { Star } = {}
local starTwinkleAcc = STAR_TWINKLE_INTERVAL
local lastStarCx = math.huge
local lastStarAlt = math.huge
local lastStarAspect = -1
local sunCard: ScreenCard? = nil
local sunLabel: ImageLabel? = nil
local planetCard: ScreenCard? = nil
local planetLabel: ImageLabel? = nil
local moonCard: ScreenCard? = nil
local moonLabel: ImageLabel? = nil
local earthCard: ScreenCard? = nil
local earthCloudCard: ScreenCard? = nil -- Chapter 2 only (#404)
local earthLabels: { ImageLabel } = {} -- every Earth tile (ground, then clouds)
-- world cards (clouds, rocks): SurfaceGui disabled while the card is off screen (each enabled
-- SurfaceGui is a separate render pass); near = the depth > 1.1 cloud pass, dropped on low tier
type CullCard = {
	gui: SurfaceGui,
	x: number,
	y: number,
	r: number,
	halfH: number,
	near: boolean,
	img: ImageLabel?, -- clouds: the image and its own tint, for the rift look (#530)
	base: Color3?,
}
local cullCards: { CullCard } = {}
-- rift look (#530): while the drone is inside a rift the sky gradient and the clouds blend toward
-- that rift's palette (Shared/RiftSkyPalette, driven by RiftClientController); weight 0 = normal sky
type RiftLook = { top: Color3, bot: Color3, cloud: Color3 }
local riftLook: RiftLook? = nil
local riftWeight = 0
local riftCloudWeight = -1 -- the weight the clouds were last tinted with
-- rift landmark (#530 part 2): one far tileable layer per tier (SkyArt.riftLandmarks), shown
-- with the rift weight while the zone's own landmarks (mountains, sun, moon, planet, Earth,
-- Chapter 2 sprites) fade out by the same weight
local riftLandCard: ScreenCard? = nil
local riftLandTiles: { ImageLabel } = {}
local riftLandIndex = 0 -- tier whose image the tiles show; 0 = none
local riftLandWeight = 0
local riftLandAlpha = -1 -- last alpha written to the tiles (-1 = none yet)
local mountainImages: { ImageLabel } = {}
local mountainFade = -1 -- the transparency the mountains were last set to
local allowNear = true
local lastGradAlt = math.huge
-- Chapter 2 screen layers (#338)
type Sprite = { card: ScreenCard, label: ImageLabel, art: { pxW: number, pxH: number } }
local ch2Station: Sprite? = nil
local ch2Satellites: { Sprite } = {}
local ch2Moon: Sprite? = nil
local ch2Dust: Sprite? = nil
-- Roblox's own sun/moon are hidden during a flight (the demo sky has its own); restored after.
local savedCelestial: boolean? = nil

local function clamp01(v: number): number
	return math.clamp(v, 0, 1)
end

local function sky(a: number): (Color3, Color3)
	local keys = skyKeys
	a = math.clamp(a, 0, 6000)
	for i = 1, #keys - 1 do
		local k, n = keys[i], keys[i + 1]
		if a <= n.a then
			local t = (a - k.a) / (n.a - k.a)
			return k.top:Lerp(n.top, t), k.bot:Lerp(n.bot, t)
		end
	end
	local last = keys[#keys]
	return last.top, last.bot
end

local function newPart(name: string, size: Vector3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = size
	p.Parent = folder
	return p
end

local function newGui(part: BasePart, canvas: Vector2): SurfaceGui
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Back -- the camera looks down -Z, so it sees the +Z (Back) face
	g.LightInfluence = 0
	g.Brightness = 1
	g.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	g.CanvasSize = canvas
	g.ClipsDescendants = true
	g.Parent = part
	return g
end

local function newImage(parent: Instance, image: string): ImageLabel
	local l = Instance.new("ImageLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(1, 1)
	l.Image = image
	l.ScaleType = Enum.ScaleType.Stretch
	l.Parent = parent
	return l
end

-- depth = distance from the camera (studs); all screen cards are thin and face the camera
local function screenCard(name: string, depth: number, canvas: Vector2): ScreenCard
	local p = newPart(name, Vector3.new(1, 1, 0.05))
	return { part = p, gui = newGui(p, canvas), depth = depth, lastW = -1, lastH = -1 }
end

-- per-frame camera numbers
local camCF = CFrame.identity
local aspect = 16 / 9
local wUnits = VIEW_UNITS * aspect

-- place a screen card: centre at demo screen point (sx, sy) (units from the top-left), size in
-- units, turned by `turn` radians (+ = its top to the left)
local function placeScreen(c: ScreenCard, sx: number, sy: number, w: number, h: number, turn: number?)
	local unit = 2 * TAN * c.depth / VIEW_UNITS
	local sxW = math.min(w * unit, 2040)
	local sxH = math.min(h * unit, 2040)
	if math.abs(sxW - c.lastW) > 1e-4 or math.abs(sxH - c.lastH) > 1e-4 then
		c.part.Size = Vector3.new(sxW, sxH, 0.05)
		c.lastW = sxW
		c.lastH = sxH
	end
	local cf = camCF * CFrame.new((sx - wUnits / 2) * unit, (VIEW_UNITS / 2 - sy) * unit, -c.depth)
	c.part.CFrame = if turn then cf * CFrame.Angles(0, 0, turn) else cf
end

-- world layers ------------------------------------------------------------------
-- a layer with demo parallax factor d sits where perspective scrolls it at d x the flight plane
local function planeZ(d: number): number
	if d == 1 then
		return -1
	end -- just behind the drone so it never hides the drone or creatures
	return CAM_DIST - CAM_DIST / d
end

local function buildClouds()
	local depths = { 0.4, 0.6, 0.85, 1, 1.25 }
	local tone = SkyArt.cloudBaseTone
	allowNear = Quality.allowNearClouds()
	for i = 0, 79 do
		local d = depths[i % 5 + 1]
		local alt = rng:NextNumber(300, 4300) -- demo units
		local x = rng:NextNumber(-2800, 2800) -- demo units at the flight plane
		local art = SkyArt.clouds[rng:NextInteger(1, #SkyArt.clouds)]
		local scale = rng:NextNumber(0.75, 1.1) * (0.55 + 0.45 * d) / d * UNIT
		local w, h = art.unitsW * scale, art.unitsH * scale
		local ox = ORIGIN.X + x * UNIT
		local oy = ORIGIN.Y + alt * UNIT
		local p = newPart("Cloud", Vector3.new(w, h, 0.05))
		p.CFrame = CFrame.new(ox + (0.5 - art.originU) * w, oy + (art.originV - 0.5) * h, ORIGIN.Z + planeZ(d))
		local g = newGui(p, Vector2.new(512, 512 * art.unitsH / art.unitsW))
		g.Brightness = 1.12 -- tone mapping greys pure white; lift clouds back to the demo white
		local img = newImage(g, art.image)
		-- demo: base = mix(white, sky(alt).bot, .28); images hold that base at grey `tone`
		local _, bot = sky(alt)
		local base = Color3.new(1, 1, 1):Lerp(bot, 0.28)
		img.ImageColor3 = Color3.new(math.min(1, base.R / tone), math.min(1, base.G / tone), math.min(1, base.B / tone))
		img.ImageTransparency = if d > 1.1 then 0.5 else 0
		-- always built (even the near pass) so a tier change mid-flight can switch them both ways
		g.Enabled = false -- SkyController.update culls it in
		table.insert(cullCards, {
			gui = g,
			x = p.Position.X,
			y = p.Position.Y,
			r = math.max(w, h) / 2,
			halfH = TAN * CAM_DIST / d,
			near = d > 1.1,
			img = img,
			base = img.ImageColor3,
		})
	end
end

local function buildMountains()
	local m = SkyArt.mountains
	local d = m.depth
	local k = UNIT / d
	for i, image in m.images do
		local x0 = m.x0 + (i - 1) * m.tileW
		local w = m.tileW * k
		local h = (m.top - m.bottom) * k
		local p = newPart("Mountains", Vector3.new(w + 0.2, h, 0.05))
		p.CFrame =
			CFrame.new(ORIGIN.X + (x0 + m.tileW / 2) * k, ORIGIN.Y + (m.top + m.bottom) / 2 * k, ORIGIN.Z + planeZ(d))
		local img = newImage(newGui(p, Vector2.new(1024, 1024 * (m.top - m.bottom) / m.tileW)), image)
		table.insert(mountainImages, img)
	end
end

-- Chapter 2, Asteroid Belt: faceted rocks at three parallax depths (behind the drone, like the
-- far clouds), tinted darker the farther they are. Decoration only: the asteroid hazards are #339.
local function buildRocks()
	local art = SkyArt.ch2
	local depths = { 0.35, 0.55, 0.8 }
	local count = if Quality.isLow() then 36 else 70
	for i = 0, count - 1 do
		local d = depths[i % 3 + 1]
		local alt = rng:NextNumber(3900, 6300) -- demo units
		local x = rng:NextNumber(-2800, 2800)
		local units = rng:NextNumber(40, 120) * (0.5 + 0.5 * d)
		local size = units / d * UNIT
		local p = newPart("Rock", Vector3.new(size, size, 0.05))
		p.CFrame = CFrame.new(ORIGIN.X + x * UNIT, ORIGIN.Y + alt * UNIT, ORIGIN.Z + planeZ(d))
			* CFrame.Angles(0, 0, rng:NextNumber(0, math.pi * 2))
		local rg = newGui(p, Vector2.new(256, 256))
		rg.Enabled = false -- SkyController.update culls it in
		table.insert(cullCards, {
			gui = rg,
			x = p.Position.X,
			y = p.Position.Y,
			r = size * 0.71, -- half the diagonal: rocks are rotated
			halfH = TAN * CAM_DIST / d,
			near = false,
		})
		local img = newImage(rg, art.rocks[rng:NextInteger(1, #art.rocks)])
		local k = 0.5 + 0.5 * d
		img.ImageColor3 = Color3.new(k, k * 0.97, k * 0.95)
	end
end

-- Screen-card distances from the camera (studs). Kept JUST behind the farthest world layer
-- (mountains, depth 0.3 = CAM_DIST / 0.3 ≈ 327) and as close as possible: at low graphics
-- quality Roblox stops drawing far geometry (it was cut between 337 and 500 studs in a test),
-- and the old 600-1200 put the whole sky out of reach on phones (#51). Cards are camera-locked
-- and sized by depth in placeScreen, so these numbers only set the draw order.
local DEPTH = {
	gradient = CAM_DIST / 0.3 + 23, -- farthest
	stars = CAM_DIST / 0.3 + 19,
	sun = CAM_DIST / 0.3 + 16,
	moon = CAM_DIST / 0.3 + 13,
	planet = CAM_DIST / 0.3 + 10,
	earth = CAM_DIST / 0.3 + 5, -- nearest sky card, still behind the mountains
	-- Chapter 2 (no mountains): the dust band and the big Moon far back, the station and
	-- satellites just in front of the Earth, in free slots (+3 = silhouettes / event bolts,
	-- +2 = the event tint, +4 = storm clouds: no coplanar cards)
	dust = CAM_DIST / 0.3 + 15,
	bigMoon = CAM_DIST / 0.3 + 12,
	earthClouds = CAM_DIST / 0.3 + 4.85, -- just over the Earth (+5), under the station (+4.7)
	station = CAM_DIST / 0.3 + 4.7,
	satellite = CAM_DIST / 0.3 + 4.4,
	-- the rift landmark, in a free slot: behind the Earth (+5) and the event tint / bolts /
	-- storm / silhouettes (+2..+4), so an event's tint still colours it; in front of the far
	-- event cards (flare +6, rift event +8, comet, eclipse, aurora)
	riftLand = CAM_DIST / 0.3 + 5.5,
}

-- tiles side by side: the card's left edge scrolls between -tileW and 0, so it covers
-- (RIFT_LAND_TILES - 1) * tileW = 2000 units at heightFrac 0.42, i.e. screens up to 3.2:1
-- (620 units tall): 20:9 phones and 21:9 PCs included
local RIFT_LAND_TILES = 4

local function buildScreenLayers()
	-- sky gradient (farthest)
	local gc = screenCard("SkyGradient", DEPTH.gradient, Vector2.new(64, 64))
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = Color3.new(1, 1, 1)
	frame.BorderSizePixel = 0
	frame.Parent = gc.gui
	local ug = Instance.new("UIGradient")
	ug.Rotation = 90
	ug.Parent = frame
	gradientCard, gradient = gc, ug

	-- stars: 180 twinkling dots on a camera-locked card (demo: 0.03 parallax, wrap around)
	local sc = screenCard("Stars", DEPTH.stars, Vector2.new(1240 * 2.4, 1240))
	starCard = sc
	local srng = Random.new(3)
	for _ = 1, 180 do
		local f = Instance.new("Frame")
		f.BorderSizePixel = 0
		f.BackgroundColor3 = Color3.new(1, 1, 1)
		f.BackgroundTransparency = 1
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		local s = srng:NextNumber(0.6, 1.8)
		f.Size = UDim2.fromOffset(s * 2.6, s * 2.6)
		f.Parent = sc.gui
		table.insert(
			stars,
			{ frame = f, x = srng:NextNumber(), y = srng:NextNumber(), s = s, tw = srng:NextNumber(0, 6) }
		)
	end

	local sun = screenCard("SunGlow", DEPTH.sun, Vector2.new(256, 256))
	sunCard, sunLabel = sun, newImage(sun.gui, SkyArt.sunGlow)

	local mc = screenCard("Moon", DEPTH.moon, Vector2.new(240, 240))
	moonCard, moonLabel = mc, newImage(mc.gui, SkyArt.moon.image)

	local pc = screenCard("Planet", DEPTH.planet, Vector2.new(512, 300))
	planetCard, planetLabel = pc, newImage(pc.gui, SkyArt.planet.image)

	-- rift landmark: RIFT_LAND_TILES copies of the tier's tileable image on one card (#530)
	local rl = SkyArt.riftLandmarks
	local rc = screenCard("RiftLandmark", DEPTH.riftLand, Vector2.new(512 * RIFT_LAND_TILES, 512 * rl.pxH / rl.pxW))
	rc.gui.Enabled = false
	riftLandCard, riftLandTiles, riftLandIndex, riftLandAlpha = rc, {}, 0, -1
	for i = 1, RIFT_LAND_TILES do
		local l = newImage(rc.gui, "")
		l.Size = UDim2.fromScale(1 / RIFT_LAND_TILES, 1)
		l.Position = UDim2.fromScale((i - 1) / RIFT_LAND_TILES, 0)
		table.insert(riftLandTiles, l)
	end

	-- Earth: tiles side by side on one card (each under Roblox's 1024 px limit, crisp limb).
	-- Chapter 2 has its own, richer Earth with the clouds on a second card (#404)
	earthLabels = {}
	local function tiledCard(name: string, depth: number, canvas: Vector2, images: { string }): ScreenCard
		local c = screenCard(name, depth, canvas)
		for i, image in images do
			local l = newImage(c.gui, image)
			l.Size = UDim2.fromScale(1 / #images, 1)
			l.Position = UDim2.fromScale((i - 1) / #images, 0)
			table.insert(earthLabels, l)
		end
		return c
	end
	if chapter == 2 then
		local art = SkyArt.ch2.earth
		earthCard = tiledCard("Earth", DEPTH.earth, Vector2.new(art.pxW, art.pxH), art.images)
		earthCloudCard =
			tiledCard("EarthClouds", DEPTH.earthClouds, Vector2.new(art.cloudsPxW, art.cloudsPxH), art.clouds)
	else
		local art = SkyArt.earth
		earthCard = tiledCard("Earth", DEPTH.earth, Vector2.new(art.pxW, art.pxH), art.images)
	end

	if chapter == 2 then
		local a = SkyArt.ch2
		local function sprite(name: string, depth: number, img: { image: string, pxW: number, pxH: number }): Sprite
			local c = screenCard(name, depth, Vector2.new(img.pxW, img.pxH))
			c.gui.Enabled = false
			return { card = c, label = newImage(c.gui, img.image), art = img }
		end
		ch2Station = sprite("Station", DEPTH.station, a.station)
		ch2Satellites = {}
		for i, sat in a.satellites do
			table.insert(ch2Satellites, sprite("Satellite" .. i, DEPTH.satellite, sat))
		end
		ch2Moon = sprite("BigMoon", DEPTH.bigMoon, a.moon)
		ch2Dust = sprite("DustBand", DEPTH.dust, a.dustGlow)
	end
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
function SkyController.begin()
	SkyController.finish()
	local space = workspace:FindFirstChild("FlightSpace") or workspace
	local f = Instance.new("Folder")
	f.Name = "DemoSky"
	folder = f
	rng = Random.new(7)
	clock = 0
	chapter = FlightController.state.chapter or 1
	-- Studio only: workspace attribute "SkyChapterPreview" = 2 shows the Chapter 2 sky on any run
	-- (the look only; spawns and zones stay the run's own)
	local preview = workspace:GetAttribute("SkyChapterPreview")
	if RunService:IsStudio() and typeof(preview) == "number" and (preview == 1 or preview == 2) then
		chapter = preview
	end
	skyKeys = if chapter == 2 then SkyArt.ch2.sky else SkyArt.sky
	buildScreenLayers()
	if chapter == 2 then
		buildRocks()
	else
		buildClouds()
		buildMountains()
	end
	f.Parent = space
	local skyObj = Lighting:FindFirstChildOfClass("Sky")
	if skyObj then
		savedCelestial = skyObj.CelestialBodiesShown
		skyObj.CelestialBodiesShown = false
	end
	SkyController.update(0)
end

function SkyController.finish()
	if folder then
		folder:Destroy()
	end
	folder = nil
	local skyObj = Lighting:FindFirstChildOfClass("Sky")
	if skyObj and savedCelestial ~= nil then
		skyObj.CelestialBodiesShown = savedCelestial
	end
	savedCelestial = nil
	table.clear(stars)
	table.clear(cullCards)
	lastGradAlt = math.huge
	riftLook, riftWeight, riftCloudWeight = nil, 0, -1
	riftLandCard, riftLandTiles, riftLandIndex, riftLandWeight, riftLandAlpha = nil, {}, 0, 0, -1
	mountainImages, mountainFade = {}, -1
	starTwinkleAcc = STAR_TWINKLE_INTERVAL
	lastStarCx, lastStarAlt, lastStarAspect = math.huge, math.huge, -1
	gradientCard, gradient, starCard = nil, nil, nil
	sunCard, sunLabel, planetCard, planetLabel = nil, nil, nil, nil
	moonCard, moonLabel, earthCard, earthCloudCard = nil, nil, nil, nil
	earthLabels = {}
	ch2Station, ch2Moon, ch2Dust = nil, nil, nil
	ch2Satellites = {}
	chapter = 1
	skyKeys = SkyArt.sky
end

-- Rift look (#530): blend the sky gradient toward top/bot and the clouds toward `cloud` by
-- `weight` (0..1). nil or weight 0 gives the normal sky back. Cheap to call every frame: the
-- clouds are only re-tinted when the weight moved by more than 0.02.
function SkyController.setRiftLook(top: Color3?, bot: Color3?, cloud: Color3?, weight: number)
	local w = if top and bot and cloud and weight == weight then math.clamp(weight, 0, 1) else 0
	if w <= 0 then
		if riftLook then
			lastGradAlt = math.huge -- once: the normal gradient comes back on the next update
		end
		riftLook, riftWeight = nil, 0
	else
		local look = riftLook
		if not (look and look.top == top and look.bot == bot and look.cloud == cloud) then
			riftLook = { top = top :: Color3, bot = bot :: Color3, cloud = cloud :: Color3 }
		end
		riftWeight = w
	end
	if math.abs(w - riftCloudWeight) > 0.02 or (w == 0 and riftCloudWeight ~= 0) then
		riftCloudWeight = w
		for _, c in cullCards do
			local img, base = c.img, c.base
			if img and base then
				img.ImageColor3 = if w > 0 then base:Lerp(cloud :: Color3, w * 0.85) else base
			end
		end
	end
end

-- Rift landmark (#530 part 2): show tier `index`'s far layer at `weight` (0..1) and fade the
-- zone's own landmarks out by the same weight. A tier without art (6..9 for now), nil or weight 0
-- shows no landmark (the zone's landmarks still fade while weight > 0 with art, else stay).
function SkyController.setRiftLandmark(index: number?, weight: number)
	local tiers = SkyArt.riftLandmarks.tiers
	local art = if type(index) == "number" then tiers[index] else nil
	local w = if art and weight == weight then math.clamp(weight, 0, 1) else 0
	riftLandWeight = w
	if art and w > 0 and riftLandIndex ~= index then
		riftLandIndex = index :: number
		for _, l in riftLandTiles do
			l.Image = art.image
		end
	end
end

-- tints the Chapter 2 big Moon toward `color` by `amount` (0..1); nil or 0 restores it (Blood Moon event)
function SkyController.setMoonTint(color: Color3?, amount: number)
	local m = ch2Moon
	if not m then
		return
	end
	local a = if color then math.clamp(amount, 0, 1) else 0
	m.label.ImageColor3 = if color and a > 0 then Color3.new(1, 1, 1):Lerp(color, a) else Color3.new(1, 1, 1)
end

-- show a Chapter 2 sprite at alpha `a` (0 hides it), centred at (sx, sy), `w` units wide
local function showSprite(sp: Sprite?, a: number, sx: number, sy: number, w: number)
	if not sp then
		return
	end
	a *= 1 - riftLandWeight -- a rift landmark replaces the zone's own
	local on = a > 0.001
	if sp.card.gui.Enabled ~= on then
		sp.card.gui.Enabled = on
	end
	if on then
		sp.label.ImageTransparency = 1 - a
		placeScreen(sp.card, sx, sy, w, w * sp.art.pxH / sp.art.pxW)
	end
end

-- one layer (ground or clouds) of the Chapter 2 Earth (#404)
local function placeOrbitEarth(c: ScreenCard, fill: number, scale: number, turn: number)
	local sx, sy, w, h = OrbitEarth.card(SkyArt.ch2.earth, fill, scale, turn, wUnits, VIEW_UNITS)
	placeScreen(c, sx, sy, w, h, turn)
end

-- Chapter 2 layers per frame (alt / cx in demo units; zones: Low Orbit 0-2000, Moon Approach
-- 2000-4000, Asteroid Belt 4000-6000)
local function updateCh2(alt: number, cx: number)
	-- Low Orbit (the drone is dropped at 1650): the station and satellites drift past and fade
	-- out on the way into Moon Approach; positions are relative to the drop altitude
	local lo = clamp01((2500 - alt) / 500)
	local da0 = alt - 1650
	showSprite(ch2Station, lo, wUnits * 0.62 - cx * 0.04, VIEW_UNITS * 0.22 + da0 * 0.04, 300)
	local sats = ch2Satellites
	if sats[1] then
		showSprite(sats[1], lo, wUnits * 0.3 - cx * 0.06, VIEW_UNITS * 0.34 + da0 * 0.06, 130) -- clear of the HUD panels
	end
	if sats[2] then
		showSprite(sats[2], lo * 0.9, wUnits * 0.42 - cx * 0.03, VIEW_UNITS * 0.12 + da0 * 0.03, 80)
	end
	-- Moon Approach: the Moon fades in near mid-screen, grows and drifts down as the drone climbs;
	-- it fades out at the Asteroid Belt
	local mo = clamp01((alt - 2100) / 500) * clamp01((4700 - alt) / 600)
	local mt = clamp01((alt - 2100) / 1900)
	showSprite(ch2Moon, mo, wUnits * 0.82 - cx * 0.03, VIEW_UNITS * 0.55 + (alt - 3000) * 0.08, 480 + 500 * mt)
	-- Asteroid Belt: the warm dust band
	local da = clamp01((alt - 3700) / 600) * 0.9
	showSprite(ch2Dust, da, wUnits / 2 - cx * 0.02, VIEW_UNITS * 0.55, wUnits * 1.4)
end

-- call after the camera moved this frame
function SkyController.update(dt: number)
	if not folder then
		return
	end
	clock += dt
	local cam = workspace.CurrentCamera
	camCF = cam.CFrame
	local vp = cam.ViewportSize
	aspect = if vp.Y > 0 then vp.X / vp.Y else 16 / 9
	wUnits = VIEW_UNITS * aspect
	local camPos = camCF.Position
	local alt = (camPos.Y - ORIGIN.Y) / UNIT -- camera altitude in demo units
	local cx = (camPos.X - ORIGIN.X) / UNIT

	-- gradient: top = sky(alt + 330).top, bottom = sky(alt - 330).bot (demo drawSky)
	if gradientCard and gradient then
		-- the colours only change with altitude (2 units of altitude is far below one colour step)
		local look = riftLook
		if look and riftWeight > 0 then
			-- inside a rift: re-blend every frame while the weight fades (cheap: one sequence)
			lastGradAlt = math.huge
			local top = sky(alt + 330)
			local _, bot = sky(alt - 330)
			gradient.Color = ColorSequence.new(top:Lerp(look.top, riftWeight), bot:Lerp(look.bot, riftWeight))
		elseif math.abs(alt - lastGradAlt) > 2 then
			lastGradAlt = alt
			local top = sky(alt + 330)
			local _, bot = sky(alt - 330)
			gradient.Color = ColorSequence.new(top, bot)
		end
		-- 1.6x the flight view: the launch camera blend arrives with a wider FOV (40 vs 35) and the
		-- card must still fill the screen (no base sky showing at the edges)
		placeScreen(gradientCard, wUnits / 2, VIEW_UNITS / 2, wUnits * 1.6, VIEW_UNITS * 1.6)
	end

	-- rift landmark (#530): the tier's tileable far layer, scrolled with a small parallax and a
	-- gentle bob; Flicker's spires pulse slowly (0.2 Hz, never a flash)
	if riftLandCard then
		local w = riftLandWeight
		local on = w > 0.001 and riftLandIndex > 0
		if riftLandCard.gui.Enabled ~= on then
			riftLandCard.gui.Enabled = on
			riftLandAlpha = -1
		end
		if on then
			local rl = SkyArt.riftLandmarks
			local art = rl.tiers[riftLandIndex]
			local h = VIEW_UNITS * (art.heightFrac or rl.heightFrac)
			local tileW = h * rl.pxW / rl.pxH
			local scroll = (cx * rl.parallax) % tileW
			local bob = math.sin(clock * 0.5) * 4
			-- a bottom band overhangs the screen edge by more than the bob, so no strip of sky
			-- ever shows under its solid ground
			local sy = if art.anchor == "top" then h / 2 + rl.topOffset + bob else VIEW_UNITS - h / 2 + 6 + bob
			placeScreen(riftLandCard, RIFT_LAND_TILES * tileW / 2 - scroll, sy, RIFT_LAND_TILES * tileW, h)
			local a = (art.alpha or rl.alpha) * (if art.pulse then w * (0.85 + 0.15 * math.sin(clock * 1.25)) else w)
			if math.abs(a - riftLandAlpha) > 0.002 then
				riftLandAlpha = a
				for _, l in riftLandTiles do
					l.ImageTransparency = 1 - a
				end
			end
		end
	end
	-- the far mountains fade with the rift landmark (only when the value moved: 4 tiles)
	local mFade = math.floor(riftLandWeight * 50 + 0.5) / 50
	if mFade ~= mountainFade then
		mountainFade = mFade
		for _, img in mountainImages do
			img.ImageTransparency = mFade
		end
	end

	-- stars
	local sa = if chapter == 2 then 1 else clamp01((alt - 2900) / 1600)
	if starCard then
		local starsOn = sa > 0
		if starCard.gui.Enabled ~= starsOn then
			starCard.gui.Enabled = starsOn
		end
		if starsOn then
			local canvasW = math.floor(1240 * aspect)
			if starCard.gui.CanvasSize.X ~= canvasW then
				starCard.gui.CanvasSize = Vector2.new(canvasW, 1240) -- keep the dots square
			end
			placeScreen(starCard, wUnits / 2, VIEW_UNITS / 2, wUnits, VIEW_UNITS)
			-- stars drift at 0.03x: 8 units of camera travel is a quarter of a demo unit (half a canvas px)
			local starsMoved = math.abs(cx - lastStarCx) > 8
				or math.abs(alt - lastStarAlt) > 8
				or math.abs(aspect - lastStarAspect) > 1e-4
			starTwinkleAcc += dt
			local twinkleDue = starTwinkleAcc >= STAR_TWINKLE_INTERVAL
			if twinkleDue then
				starTwinkleAcc %= STAR_TWINKLE_INTERVAL
			end
			if starsMoved then
				lastStarCx = cx
				lastStarAlt = alt
				lastStarAspect = aspect
			end
			if starsMoved and twinkleDue then
				for _, s in stars do
					local x = ((s.x * wUnits - cx * 0.03) % wUnits) / wUnits
					local y = ((s.y * VIEW_UNITS + alt * 0.03) % VIEW_UNITS) / VIEW_UNITS
					s.frame.Position = UDim2.fromScale(x, y)
					s.frame.BackgroundTransparency = 1 - sa * (0.55 + 0.45 * math.sin(clock * 1.5 + s.tw))
				end
			elseif starsMoved then
				for _, s in stars do
					local x = ((s.x * wUnits - cx * 0.03) % wUnits) / wUnits
					local y = ((s.y * VIEW_UNITS + alt * 0.03) % VIEW_UNITS) / VIEW_UNITS
					s.frame.Position = UDim2.fromScale(x, y)
				end
			elseif twinkleDue then
				for _, s in stars do
					s.frame.BackgroundTransparency = 1 - sa * (0.55 + 0.45 * math.sin(clock * 1.5 + s.tw))
				end
			end
		else
			starTwinkleAcc = STAR_TWINKLE_INTERVAL
		end
	end

	-- sun glow (upper right, gone by ~35 km)
	local keep = 1 - riftLandWeight -- the zone's landmarks fade out while a rift landmark shows
	local sunA = (if chapter == 2 then 0 else clamp01(1 - alt / 3500)) * keep
	if sunCard and sunLabel then
		local sunOn = sunA > 0
		if sunCard.gui.Enabled ~= sunOn then
			sunCard.gui.Enabled = sunOn
		end
		if sunOn then
			sunLabel.ImageTransparency = 1 - sunA
			placeScreen(sunCard, wUnits * 0.8, VIEW_UNITS * 0.18, 340, 340)
		end
	end

	-- moon (upper left)
	local ma = (if chapter == 2 then 0 else clamp01((alt - 3000) / 1200)) * keep
	if moonCard and moonLabel then
		local moonOn = ma > 0
		if moonCard.gui.Enabled ~= moonOn then
			moonCard.gui.Enabled = moonOn
		end
		if moonOn then
			moonLabel.ImageTransparency = 1 - ma
			local r = 26
			local size = SkyArt.moon.pxW / SkyArt.moon.radiusPx * r
			placeScreen(
				moonCard,
				wUnits * 0.3 - cx * 0.015, -- 0.3: clear of the HUD panels (top-left)
				VIEW_UNITS * 0.2 + (alt - 4300) * 0.015,
				size,
				size
			)
		end
	end

	-- ringed planet
	local pa = (if chapter == 2 then 0 else clamp01((alt - 2600) / 1400)) * keep
	if planetCard and planetLabel then
		local planetOn = pa > 0
		if planetCard.gui.Enabled ~= planetOn then
			planetCard.gui.Enabled = planetOn
		end
		if planetOn then
			planetLabel.ImageTransparency = 1 - pa
			local pl = SkyArt.planet
			local k = 70 / pl.radiusPx
			placeScreen(
				planetCard,
				wUnits * 0.78 - cx * 0.02,
				VIEW_UNITS * 0.26 + (alt - 4500) * 0.02,
				pl.pxW * k,
				pl.pxH * k
			)
		end
	end

	-- Earth curve with its blue rim: sinks and shrinks slightly as the drone climbs
	local ea = (if chapter == 2 then clamp01((3000 - alt) / 500) else clamp01((alt - 3700) / 900)) * keep
	if earthCard and #earthLabels > 0 then
		local earthOn = ea > 0
		if earthCard.gui.Enabled ~= earthOn then
			earthCard.gui.Enabled = earthOn
			if earthCloudCard then
				earthCloudCard.gui.Enabled = earthOn
			end
		end
		if earthOn then
			for _, l in earthLabels do
				l.ImageTransparency = 1 - ea
			end
			if chapter == 2 then
				-- Low Orbit: the Earth fills the lower part (a third at the drop altitude, more lower
				-- down), turns very slowly and sinks away as the drone climbs into Moon Approach
				local fill, scale = OrbitEarth.pose(alt)
				local ground, clouds = OrbitEarth.turns(cx, clock)
				placeOrbitEarth(earthCard, fill, scale, ground)
				if earthCloudCard then
					placeOrbitEarth(earthCloudCard, fill, scale, clouds)
				end
			else
				local e = SkyArt.earth
				local t = clamp01((alt - e.altStart) / (e.altEnd - e.altStart))
				local scale = e.scaleStart + (e.scaleEnd - e.scaleStart) * t
				local fill = e.fillStart + (e.fillEnd - e.fillStart) * t
				local curveTop = VIEW_UNITS * (1 - fill)
				local ecx = wUnits / 2 - cx * 0.05
				local top = curveTop - e.topU * scale
				local h = e.unitsH * scale
				placeScreen(earthCard, ecx, top + h / 2, e.unitsW * scale, h)
			end
		end
	end

	if chapter == 2 then
		updateCh2(alt, cx)
	end

	-- world cards: only the ones inside the view (x1.3 margin for the launch FOV blend) are enabled
	local camX, camY = camPos.X, camPos.Y
	for _, c in cullCards do
		local halfH = c.halfH * 1.3 + c.r
		local halfW = c.halfH * 1.3 * aspect + c.r
		local on = math.abs(c.x - camX) < halfW and math.abs(c.y - camY) < halfH and (allowNear or not c.near)
		if c.gui.Enabled ~= on then
			c.gui.Enabled = on
		end
	end
end

Quality.Changed:Connect(function()
	allowNear = Quality.allowNearClouds() -- applied by the next update's culling pass
end)

return SkyController
