--!strict
-- SkyEventFx (Stage 8 #284): the in-flight look of a Sky Event, in the flat 2D sky style of
-- SkyController. Client only, no remotes. ExpeditionController calls begin() at deploy, update(dt)
-- after SkyController.update and finish() when the run ends.
--
--   * once a second: the event on in the run's chapter (SkyEventSchedule.active, or the Studio
--     attribute "SkyEventPreview" through Shared/SkyEventPreview, the same fake the chip uses). The
--     visuals show only while the drone's zone is the occurrence's zone.
--   * a scene fades in and out over FADE seconds (one CanvasGroup per camera-locked card, so the fade
--     is one property; single-Frame cards and the low tier fade transparencies directly). A scene is
--     built per occurrence and destroyed after it faded out, on a zone change, when the event ends,
--     and at finish(). A fading-out scene of the same event is revived, not rebuilt.
--   * every card is camera-locked at BASE_DEPTH + OFFSET (the depth order vs SkyController's layers),
--     at a fixed screen x. Things located in the sky (aurora, whales, rift, nebula, flare, comet,
--     eclipse) get a vertical parallax from the drone's altitude (Shared/SkyEventPlace, #812): they
--     slide down the screen as you climb and show only in an altitude band of the event's zone.
--     Thunderstorm clouds are world cards (#798), like SkyController's clouds.
--   * layering: camera-locked SurfaceGui cards at distances just behind the mountains
--     (CAM_DIST / 0.3), between SkyController's far sky and the creatures. Nothing is ever in front
--     of the creatures or the HUD. Emitters sit behind the flight plane.
--   * little per-frame work: motion is TweenService (a bounded set of tweens, replaced or reused,
--     never one more per spawn) or a CFrame write.
-- Quality: Quality.particleRate / particleBurst for emitters, Quality.isLow() thins the layers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Audio = require(Shared.Config.Audio)
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local Quality = require(Shared.Quality)
local SkyArt = require(Shared.Config.SkyArt)
local SkyEventArt = require(Shared.Config.SkyEventArt)
local SkyEventPlace = require(Shared.SkyEventPlace)
local SkyEventPreview = require(Shared.SkyEventPreview)
local SkyEventSchedule = require(Shared.SkyEventSchedule)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local FlightController = require(Controllers.FlightController)
local SkyController = require(Controllers.SkyController)

local F = Balance.flight
local ORIGIN = F.origin
local VIEW_UNITS = 620 -- the demo canvas height in units (as SkyController)
local TAN = math.tan(math.rad(F.fov / 2))
local CAM_DIST = (F.viewHeight / 2) / TAN
local BASE_DEPTH = CAM_DIST / 0.3 -- the far mountains; offsets below are studs BEHIND them

local FADE = 1.5 -- seconds in / out
local POLL = 1
local STING_WINDOW = 3 -- the sting plays only when the event started this recently
local MAX_CARD = 2040
local MAX_PARTICLE_LIFE = 5 -- longest emitter Lifetime (s): a retired scene lives this long past its fade

-- a layer with demo parallax factor d sits where perspective scrolls it at d x the flight plane
-- (as SkyController.planeZ)
local function planeZ(d: number): number
	if d == 1 then
		return -1 -- just behind the flight plane, never hides the drone or creatures
	end
	return CAM_DIST - CAM_DIST / d
end

-- distance offsets behind the mountains (SkyController DEPTH: gradient +23, stars +19, sun +16,
-- dust +15, moon +13, bigMoon +12, planet +10, riftLand +5.5, earth +5, earthClouds +4.85,
-- station +4.7). Smaller = nearer the camera = drawn in front. No two cards share a plane; storm clouds sit at +4.
-- One rule (#825): ATMOSPHERE events (aurora, storm, crystal hail, whales) are in front of every space
-- body (satellite +4.4 and everything behind it); SPACE events (comet, nebula, flare, eclipse, rift,
-- blood moon) stay on the far layer. The aurora is semi-transparent, so the moon and planet show through.
local OFFSET = {
	flash = 1,
	tint = 2,
	bolt = 3,
	whale = 3.5,
	streaks = 3,
	flare = 6, -- behind riftLand (5.5), in front of the rift event (8)
	rift = 8,
	comet = 11,
	eclipse = 12.5, -- between bigMoon (12) and moon (13)
	nebula = 14, -- Chapter 2: behind the big Moon (12), in front of the dust band (15) and stars (19)
	aurora = 4.2, -- atmosphere: in front of the satellite (4.4), moon (13), planet (10), stars; behind the whales (3.5)
}

-- which Audio.loops key an event plays while it is on
local LOOP_FOR: { [string]: string } = {
	Thunderstorm = "SkyEventStorm",
	StarShower = "SkyEventHum",
	AuroraNight = "SkyEventHum",
	RiftStorm = "SkyEventHum",
	NebulaBloom = "SkyEventHum",
	CometPass = "SkyEventHum",
	Eclipse = "SkyEventHum",
	BloodMoon = "SkyEventHum",
}

local SkyEventFx = {}

type FadeEntry = { inst: Instance, prop: string, base: number }

type Card = {
	part: Part,
	group: GuiObject, -- content parent: a CanvasGroup, or a plain Frame when `direct`
	direct: boolean, -- fade the registered transparencies instead of one GroupTransparency
	fades: { FadeEntry },
	depth: number,
	sx: number, -- centre, demo units from the top-left
	sy: number,
	w: number,
	h: number,
	full: number?, -- multiple of the view when the card tracks the view size
	rot: number, -- degrees
	place: SkyEventPlace.Spec?, -- altitude band + parallax (#812); sy is then set every frame
	bandAlpha: number, -- 0..1 from the band; the scene multiplies its fade by it
	sway: number, -- extra sy (demo units), set by the scene step
	breath: number, -- extra transparency (0..0.1), set by the scene step
	fadeKey: number,
	lastW: number,
	lastH: number,
}

type Follow = { part: Part, kind: string, depth: number, sx: number, sy: number }

type StormCloud = {
	gui: SurfaceGui,
	img: ImageLabel,
	x: number,
	y: number,
	r: number,
	halfH: number, -- half the view height at the card's depth: the card is on screen within this of the camera
	base: number, -- ImageTransparency at full alpha
}

type Scene = {
	id: string,
	trove: any,
	cards: { Card },
	follows: { Follow },
	emitters: { ParticleEmitter },
	alpha: number,
	target: number,
	retiredAt: number,
	loop: Sound?,
	loopVolume: number,
	step: ((self: Scene, dt: number) -> ())?,
	t: number,
	-- scene scratch (per event)
	rift: Card?,
	worldClouds: { StormCloud },
	boltImg: ImageLabel?,
	flash: Frame?,
	boltLeft: number,
	nextBolt: number,
	zFrom: number, -- altitude bounds (studs) of the zone the event runs in
	zTo: number,
	moonTint: Color3?, -- Blood Moon: tints SkyController's big Moon by the scene alpha
}

local folder: Folder? = nil
local scenes: { Scene } = {}
local pollAcc = POLL
local suppressed = false -- a rift is open (#578): no sky event shows inside it
local lastStingKey = ""
local rng = Random.new()
local camCF = CFrame.identity
local aspect = 16 / 9
local wUnits = VIEW_UNITS * aspect
local lastAspect = -1

----------------------------------------------------------------------------
-- building blocks
----------------------------------------------------------------------------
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

-- a camera-locked card (like SkyController's screen cards) whose content sits in one CanvasGroup
local function newCard(
	s: Scene,
	name: string,
	offset: number,
	canvas: Vector2,
	spec: { [string]: number },
	direct: boolean?
): Card
	local depth = BASE_DEPTH + offset
	local p = newPart(name, Vector3.new(1, 1, 0.05))
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Back
	g.LightInfluence = 0
	g.Brightness = 1
	g.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	g.CanvasSize = canvas
	g.ClipsDescendants = true
	g.Parent = p
	local isDirect = direct == true
	local cg: GuiObject
	if isDirect then
		local fr = Instance.new("Frame")
		fr.BackgroundTransparency = 1
		fr.BorderSizePixel = 0
		cg = fr
	else
		local grp = Instance.new("CanvasGroup")
		grp.BackgroundTransparency = 1
		grp.GroupTransparency = 1 -- faded in by the scene
		cg = grp
	end
	cg.Size = UDim2.fromScale(1, 1)
	cg.Parent = g
	local card: Card = {
		part = p,
		group = cg,
		direct = isDirect,
		fades = {},
		depth = depth,
		sx = spec.sx or 0,
		sy = spec.sy or (if spec.full then VIEW_UNITS / 2 else 0),
		w = spec.w or 1,
		h = spec.h or 1,
		full = spec.full,
		rot = 0,
		place = nil,
		bandAlpha = 1,
		sway = 0,
		breath = 0,
		fadeKey = -1,
		lastW = -1,
		lastH = -1,
	}
	table.insert(s.cards, card)
	return card
end

-- a card the size of the view (canvas 1000 px high, the view's aspect)
local function newFullCard(s: Scene, name: string, offset: number, mult: number, direct: boolean?): Card
	return newCard(s, name, offset, Vector2.new(math.floor(1000 * aspect), 1000), { full = mult }, direct)
end

-- gives a card its altitude band (#812): the event's entry in SkyEventPlace.EVENTS
local function placed(s: Scene, card: Card): Card
	card.place = SkyEventPlace.EVENTS[s.id]
	card.bandAlpha = 0 -- until the first frame has placed it
	return card
end

-- low tier: moving image cards fade their images directly (no CanvasGroup render target)
local function lowDirect(): boolean
	return Quality.isLow()
end

-- sets an image's transparency; on a direct card the scene fades it (base = transparency at full alpha)
local function fadeImage(card: Card, l: ImageLabel, base: number)
	if card.direct then
		l.ImageTransparency = 1
		table.insert(card.fades, { inst = l :: Instance, prop = "ImageTransparency", base = base })
	else
		l.ImageTransparency = base
	end
end

-- applies the scene's fade `a` (already multiplied by the card's band alpha) and the card's breathing
local function applyFade(c: Card, a: number)
	local key = a + c.breath * 7.3
	if key == c.fadeKey then
		return
	end
	c.fadeKey = key
	if c.direct then
		for _, f in c.fades do
			(f.inst :: any)[f.prop] = 1 - (1 - math.clamp(f.base + c.breath, 0, 1)) * a
		end
	else
		(c.group :: CanvasGroup).GroupTransparency = 1 - a * (1 - c.breath)
	end
end

local function placeCard(c: Card)
	local unit = 2 * TAN * c.depth / VIEW_UNITS
	local w, h, sx, sy = c.w, c.h, c.sx, c.sy
	if c.full then
		w, h = wUnits * c.full, VIEW_UNITS * c.full
		sx = wUnits / 2
	end
	local sw, sh = math.min(w * unit, MAX_CARD), math.min(h * unit, MAX_CARD)
	if math.abs(sw - c.lastW) > 1e-4 or math.abs(sh - c.lastH) > 1e-4 then
		c.part.Size = Vector3.new(sw, sh, 0.05)
		c.lastW, c.lastH = sw, sh
	end
	sy += c.sway
	local gui = c.group.Parent :: SurfaceGui
	gui.Enabled = c.bandAlpha > 0
	local cf = camCF * CFrame.new((sx - wUnits / 2) * unit, (VIEW_UNITS / 2 - sy) * unit, -c.depth)
	if c.rot ~= 0 then
		cf *= CFrame.Angles(0, 0, math.rad(c.rot))
	end
	c.part.CFrame = cf
end

local function image(parent: Instance, art: SkyEventArt.Sprite): ImageLabel
	local l = Instance.new("ImageLabel")
	l.BackgroundTransparency = 1
	l.Image = art.image
	l.ScaleType = Enum.ScaleType.Stretch
	l.BorderSizePixel = 0
	l.Parent = parent
	return l
end

local function aspectOf(l: GuiObject, ratio: number, axis: Enum.DominantAxis)
	local a = Instance.new("UIAspectRatioConstraint")
	a.AspectRatio = ratio
	a.DominantAxis = axis
	a.AspectType = Enum.AspectType.ScaleWithParentSize -- one-axis sizes would collapse under FitWithinMaxSize
	a.Parent = l
end

-- a tween that is cancelled with the scene
local function playTween(s: Scene, inst: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local tw = TweenService:Create(inst, info, goal)
	s.trove:Add(function()
		tw:Cancel()
	end)
	tw:Play()
	return tw
end

-- an emitter whose rate follows the quality tier
local function rated(s: Scene, e: ParticleEmitter, baseRate: number)
	e.Rate = Quality.particleRate(baseRate)
	s.trove:Connect(Quality.Changed, function()
		e.Rate = Quality.particleRate(baseRate)
	end)
	table.insert(s.emitters, e)
end

local function newEmitter(parent: Instance, art: SkyEventArt.Sprite): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = art.image
	e.LightEmission = 0.3
	e.LightInfluence = 0
	e.Rate = 0
	e.Enabled = false -- the scene turns it on after the build
	e.Parent = parent
	return e
end

----------------------------------------------------------------------------
-- the events
----------------------------------------------------------------------------
-- STAR SHOWER: 6-10 streaks falling at 155 degrees + sparkles near the drone
local STREAK_ANGLE = 155
local function buildStarShower(s: Scene)
	local art = SkyEventArt.sprites.starStreak
	local count = if Quality.isLow() then 4 else rng:NextInteger(6, 10)
	local card = newFullCard(s, "StarStreaks", OFFSET.streaks, 1.2)
	local dirX, dirY = math.cos(math.rad(STREAK_ANGLE)), math.sin(math.rad(STREAK_ANGLE))
	local canvasW = math.floor(1000 * aspect)
	local travel = 1100 -- canvas px per streak
	local alive = true
	s.trove:Add(function()
		alive = false
	end)

	-- one slot per streak: a relaunch cancels and overwrites its tweens (the trove never grows)
	local slots: { [ImageLabel]: { Tween } } = {}
	s.trove:Add(function()
		for _, tws in slots do
			for _, tw in tws do
				tw:Cancel()
			end
		end
		table.clear(slots)
	end)

	local function launch(l: ImageLabel)
		if not alive then
			return
		end
		local old = slots[l]
		if old then
			for _, tw in old do
				tw:Cancel()
			end
		end
		local dur = rng:NextNumber(1.2, 2)
		local x0 = rng:NextNumber(0.3, 1.15)
		local y0 = rng:NextNumber(-0.15, 0.3)
		l.Position = UDim2.fromScale(x0, y0)
		l.ImageTransparency = 1
		local posTw = TweenService:Create(
			l,
			TweenInfo.new(dur, Enum.EasingStyle.Linear),
			{ Position = UDim2.fromScale(x0 + dirX * travel / canvasW, y0 + dirY * travel / 1000) }
		)
		local inTw = TweenService:Create(l, TweenInfo.new(0.25), { ImageTransparency = 0.05 })
		local outTw = TweenService:Create(l, TweenInfo.new(math.max(0.2, dur - 0.25)), { ImageTransparency = 1 })
		slots[l] = { posTw, inTw, outTw }
		inTw.Completed:Once(function(state: Enum.PlaybackState)
			if state == Enum.PlaybackState.Completed then
				outTw:Play()
			end
		end)
		posTw.Completed:Once(function(state: Enum.PlaybackState)
			if state == Enum.PlaybackState.Completed then
				task.delay(rng:NextNumber(0, 0.4), launch, l)
			end
		end)
		posTw:Play()
		inTw:Play()
	end

	for i = 1, count do
		local l = image(card.group, art)
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.Size = UDim2.fromOffset(art.pxW * 0.55, art.pxH * 0.55)
		l.Rotation = STREAK_ANGLE
		l.ImageTransparency = 1
		task.delay((i - 1) * 0.18, launch, l)
	end

	-- sparkles near the drone (behind the flight plane)
	local p = newPart("StarSparks", Vector3.new(34, 22, 1))
	local e = newEmitter(p, SkyEventArt.sprites.starSpark)
	e.Lifetime = NumberRange.new(1.5, 2.4)
	e.Speed = NumberRange.new(0.5, 2.5)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.3, 1.4),
		NumberSequenceKeypoint.new(1, 0),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.2, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.RotSpeed = NumberRange.new(-60, 60)
	e.Rotation = NumberRange.new(0, 360)
	e.Color = ColorSequence.new(SkyEventArt.colors.StarShower)
	rated(s, e, 9)
	table.insert(s.follows, { part = p, kind = "drone", depth = 0, sx = 0, sy = 0 })
end

-- AURORA NIGHT (#812): a camera-locked aurora strip in the sky background, in the upper half of Edge of
-- Space (band 0.5-1). It slides down the screen as you climb (SkyEventPlace keeps its bottom edge
-- above 35 % of the view) and moves as ONE piece: a shared 8 s sway of +-2 % of the card height and a
-- shared brightness breathing (0.40-0.50 transparency), plus a 20 px/s drift of the tiles (seamless wrap).
local AURORA_BASE = 0.4 -- image transparency; the breathing adds 0..0.1
local AURORA_SWAY = 0.02 -- of the card height
local AURORA_PERIOD = 8 -- seconds
local function buildAurora(s: Scene)
	local art = SkyEventArt.sprites.aurora
	local h = VIEW_UNITS * 0.25
	local card = placed(
		s,
		newCard(s, "Aurora", OFFSET.aurora, Vector2.new(art.pxW * 2, art.pxH), {
			sx = wUnits / 2,
			sy = h / 2,
			w = wUnits * 1.5,
			h = h,
		}, lowDirect())
	)
	s.step = function(self: Scene)
		card.w = wUnits * 1.5 -- wider than the view (the aspect can change)
		card.sx = wUnits / 2
		card.sway = math.sin(self.t * 2 * math.pi / AURORA_PERIOD) * h * AURORA_SWAY
		card.breath = 0.05 + 0.05 * math.sin(self.t * 2 * math.pi / (AURORA_PERIOD * 1.25))
	end
	local strip = Instance.new("Frame")
	strip.BackgroundTransparency = 1
	strip.Size = UDim2.fromOffset(art.pxW * 3, art.pxH)
	strip.Parent = card.group
	for i = 0, 2 do
		local l = image(strip, art)
		l.Size = UDim2.fromOffset(art.pxW, art.pxH)
		l.Position = UDim2.fromOffset(art.pxW * i, 0)
		fadeImage(card, l, AURORA_BASE)
	end
	-- 20 px/s: one tile (1024 px) every 51 s, then it wraps seamlessly
	playTween(
		s,
		strip,
		TweenInfo.new(art.pxW / 20, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1),
		{ Position = UDim2.fromOffset(-art.pxW, 0) }
	)
end

-- CRYSTAL HAIL: ice shards fall from above the camera past the drone
local function buildCrystalHail(s: Scene)
	local p = newPart("HailSource", Vector3.new(60, 1, 1))
	-- two emitters with different shard sizes (about 1/3 of the first version) for some variety
	for _, size in { 1.1, 1.9 } do
		local e = newEmitter(p, SkyEventArt.sprites.iceShard)
		e.EmissionDirection = Enum.NormalId.Bottom
		e.Shape = Enum.ParticleEmitterShape.Box
		e.Lifetime = NumberRange.new(2.2, 2.8)
		e.Speed = NumberRange.new(26, 38)
		e.SpreadAngle = Vector2.new(6, 6)
		e.Size = NumberSequence.new(size)
		e.Squash = NumberSequence.new(0.5) -- the shard art is 1:2, particles are square
		e.Rotation = NumberRange.new(-12, 12)
		e.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.6),
			NumberSequenceKeypoint.new(0.1, 0.1),
			NumberSequenceKeypoint.new(1, 0.1),
		})
		rated(s, e, 6)
	end
	table.insert(s.follows, { part = p, kind = "above", depth = 0, sx = 0, sy = 0 })
end

-- world-anchored storm clouds (#798): flat cards at fixed altitudes in Sunset Heights, at
-- SkyController's parallax depths (planeZ), so they scroll with the climb. The SurfaceGui is only
-- enabled while the card is on screen. Everything is owned by the scene trove.
local STORM_ALT_MIN = 205 -- studs above the flight origin: inside Sunset Heights (200-400),
local STORM_ALT_MAX = 355 -- and clear of Edge of Space, so nothing is on screen above 400
local STORM_DEPTHS = { 0.5, 0.7, 0.85, 1 }
local STORM_DARK = Color3.fromRGB(95, 85, 125)
local STORM_LIGHT = Color3.fromRGB(120, 105, 150)

local function buildStormClouds(s: Scene)
	local n = if Quality.isLow() then 4 else 7
	local tone = SkyArt.cloudBaseTone
	for i = 1, n do
		local d = STORM_DEPTHS[(i - 1) % #STORM_DEPTHS + 1]
		-- stratified altitudes, squeezed toward the bottom so the top of the band is thin
		local u = (i - rng:NextNumber(0.1, 0.9)) / n
		local alt = STORM_ALT_MIN + (STORM_ALT_MAX - STORM_ALT_MIN) * u ^ 1.3
		local x = (((i * 0.618) % 1) * 2 - 1) * 200 + rng:NextNumber(-20, 20) -- studs around the origin
		local art = SkyArt.clouds[rng:NextInteger(1, #SkyArt.clouds)]
		local scale = rng:NextNumber(0.9, 1.3) * (0.55 + 0.45 * d) / d * (F.viewHeight / VIEW_UNITS)
		local w, h = art.unitsW * scale, art.unitsH * scale
		local p = newPart("StormCloud", Vector3.new(w, h, 0.05))
		local ox, oy = ORIGIN.X + x, ORIGIN.Y + alt
		p.CFrame = CFrame.new(ox + (0.5 - art.originU) * w, oy + (art.originV - 0.5) * h, ORIGIN.Z + planeZ(d))
		s.trove:Add(p)
		local g = Instance.new("SurfaceGui")
		g.Face = Enum.NormalId.Back
		g.LightInfluence = 0
		g.Brightness = 1.12
		g.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
		g.CanvasSize = Vector2.new(512, 512 * art.unitsH / art.unitsW)
		g.ClipsDescendants = true
		g.Enabled = false -- culled in by the scene step
		g.Parent = p
		local img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.Size = UDim2.fromScale(1, 1)
		img.Image = art.image
		img.ScaleType = Enum.ScaleType.Stretch
		local c = STORM_DARK:Lerp(STORM_LIGHT, rng:NextNumber(0, 1))
		img.ImageColor3 = Color3.new(math.min(1, c.R / tone), math.min(1, c.G / tone), math.min(1, c.B / tone))
		img.ImageTransparency = 1
		img.Parent = g
		table.insert(s.worldClouds, {
			gui = g,
			img = img,
			x = p.Position.X,
			y = p.Position.Y,
			r = math.max(w, h) / 2,
			halfH = TAN * CAM_DIST / d,
			base = rng:NextNumber(0.1, 0.25),
		})
	end
end

-- THUNDERSTORM: world-anchored storm clouds, a violet tint, a bolt + flash every 4-8 s
local function buildThunderstorm(s: Scene)
	buildStormClouds(s)

	local boltCard = newFullCard(s, "StormBolt", OFFSET.bolt, 1.2)
	local boltArt = SkyEventArt.sprites.bolt
	local bolt = image(boltCard.group, boltArt)
	bolt.AnchorPoint = Vector2.new(0.5, 0)
	bolt.Size = UDim2.fromScale(0, 0.55)
	aspectOf(bolt, boltArt.pxW / boltArt.pxH, Enum.DominantAxis.Height)
	bolt.Visible = false
	s.boltImg = bolt

	local tintCard = newFullCard(s, "StormTint", OFFSET.tint, 1.6, true)
	local tint = Instance.new("Frame")
	tint.Size = UDim2.fromScale(1, 1)
	tint.BorderSizePixel = 0
	tint.BackgroundColor3 = Color3.fromRGB(40, 30, 80)
	tint.BackgroundTransparency = 1
	tint.Parent = tintCard.group
	table.insert(tintCard.fades, { inst = tint :: Instance, prop = "BackgroundTransparency", base = 0.7 }) -- 0.3 purple

	local flashCard = newFullCard(s, "StormFlash", OFFSET.flash, 1.6, true) -- clear at rest: no fade
	local flash = Instance.new("Frame")
	flash.Size = UDim2.fromScale(1, 1)
	flash.BorderSizePixel = 0
	flash.BackgroundColor3 = Color3.new(1, 1, 1)
	flash.BackgroundTransparency = 1
	flash.Parent = flashCard.group
	s.flash = flash
	-- one flash tween, replayed for every bolt (created stopped: Cancel resets nothing we need)
	local flashTw = playTween(
		s,
		flash,
		TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ BackgroundTransparency = 1 }
	)
	flashTw:Cancel()
	s.boltLeft = 0
	s.nextBolt = rng:NextNumber(2.5, 5) -- the first one comes soon after the fade-in

	s.step = function(self: Scene, dt: number)
		local b = self.boltImg
		local f = self.flash
		if not b or not f then
			return
		end
		local cp = camCF.Position
		for _, c in self.worldClouds do
			c.gui.Enabled = math.abs(cp.Y - c.y) < c.halfH + c.r and math.abs(cp.X - c.x) < c.halfH * aspect + c.r
		end
		if self.boltLeft > 0 then
			self.boltLeft -= dt
			if self.boltLeft <= 0 then
				b.Visible = false
			end
		end
		self.nextBolt -= dt
		-- no reduced-flashes setting exists (SettingsController): at most 1 flash per 4 s,
		-- and none while the scene fades in or out (the next one is 4-8 s away)
		if self.nextBolt <= 0 then
			self.nextBolt = rng:NextNumber(4, 8)
			if self.alpha >= 1 then
				b.Position = UDim2.fromScale(rng:NextNumber(0.15, 0.85), 0.04)
				b.Visible = true
				self.boltLeft = 0.25
				f.BackgroundTransparency = 0.85
				flashTw:Play()
			end
		end
	end
end

-- WHALE MIGRATION: 1-2 whales (22 % of the view width), left to right in about 40 s
local function buildWhales(s: Scene)
	local art = SkyEventArt.sprites.whale
	local card = placed(s, newFullCard(s, "Whales", OFFSET.whale, 1.2, lowDirect()))
	local ys = { 0.27, 0.5 }
	for i = 1, 2 do
		local l = image(card.group, art)
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.Size = UDim2.fromScale(0.22, 0)
		aspectOf(l, art.pxW / art.pxH, Enum.DominantAxis.Width)
		fadeImage(card, l, 0.3)
		l.Position = UDim2.fromScale(-0.2, ys[i])
		-- the second whale joins 20 s later
		playTween(
			s,
			l,
			TweenInfo.new(40, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1, false, if i == 1 then 0 else 20),
			{ Position = UDim2.fromScale(1.2, ys[i]) }
		)
	end
end

-- RIFT STORM: the rift far behind the clouds, turning 6 degrees a second, sparkles drifting out
local function buildRift(s: Scene)
	local art = SkyEventArt.sprites.rift
	local size = 250 -- demo units
	local card = placed(
		s,
		newCard(s, "Rift", OFFSET.rift, Vector2.new(art.pxW, art.pxH), {
			sx = wUnits * 0.62,
			sy = VIEW_UNITS * 0.22, -- upper third, above the far mountain line
			w = size,
			h = size,
		}, lowDirect())
	)
	local l = image(card.group, art)
	l.Size = UDim2.fromScale(1, 1)
	fadeImage(card, l, 0.12)
	s.rift = card
	if not Quality.isLow() then
		local p = newPart("RiftSparks", Vector3.new(12, 12, 1))
		local e = newEmitter(p, SkyEventArt.sprites.starSpark)
		e.Shape = Enum.ParticleEmitterShape.Sphere
		e.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
		e.Lifetime = NumberRange.new(3, 4.5)
		e.Speed = NumberRange.new(8, 16)
		e.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.2, 3),
			NumberSequenceKeypoint.new(1, 0),
		})
		e.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.2, 0.2),
			NumberSequenceKeypoint.new(1, 1),
		})
		e.Color = ColorSequence.new(SkyEventArt.colors.RiftStorm)
		rated(s, e, 7)
		table.insert(s.follows, { part = p, kind = "card", depth = card.depth, sx = 0, sy = 0 })
	end
	s.step = function(self: Scene, dt: number)
		local r = self.rift
		if r then
			r.rot = (r.rot + 6 * dt) % 360
			r.sx = wUnits * 0.62
		end
	end
end

-- a full-view colour wash (direct card: its transparency is faded by the scene)
local function addTint(s: Scene, name: string, offset: number, color: Color3, transparency: number)
	local card = newFullCard(s, name, offset, 1.6, true)
	local f = Instance.new("Frame")
	f.Size = UDim2.fromScale(1, 1)
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.BackgroundTransparency = 1
	f.Parent = card.group
	table.insert(card.fades, { inst = f :: Instance, prop = "BackgroundTransparency", base = transparency })
end

-- NEBULA BLOOM (#429 B2: readability first): two soft pastel gas clouds at the left and right
-- edges of the view, one low and one high, swaying slowly; the middle band where the drone and the
-- creatures fly stays clear. A few sparkles drift near the drone.
local NEBULA_SPOTS = {
	-- card scale (the card is 1.2x the view: the view spans 0.083..0.917 of it)
	-- left one low (the HUD panels fill the upper left), right one high (clear of BEAM / RECALL)
	{ x = 0.13, y = 0.64, dx = -0.02, dy = 0.03 },
	{ x = 0.87, y = 0.33, dx = 0.02, dy = -0.03 },
}
local function buildNebulaBloom(s: Scene)
	local art = SkyEventArt.sprites.nebula
	local card = placed(s, newFullCard(s, "Nebula", OFFSET.nebula, 1.2, lowDirect()))
	local n = if Quality.isLow() then 1 else #NEBULA_SPOTS
	for i = 1, n do
		local spot = NEBULA_SPOTS[i]
		local l = image(card.group, art)
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		local x = spot.x + rng:NextNumber(-0.02, 0.02)
		local y = spot.y + rng:NextNumber(-0.03, 0.03)
		l.Position = UDim2.fromScale(x, y)
		l.Size = UDim2.fromScale(rng:NextNumber(0.36, 0.4), 0)
		aspectOf(l, art.pxW / art.pxH, Enum.DominantAxis.Width)
		l.Rotation = rng:NextNumber(-10, 10)
		-- soft edges: the cloud fades out toward both ends instead of stopping at a polygon edge
		local g = Instance.new("UIGradient")
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.3, 0),
			NumberSequenceKeypoint.new(0.7, 0),
			NumberSequenceKeypoint.new(1, 1),
		})
		g.Parent = l
		fadeImage(card, l, 0.45)
		playTween(
			s,
			l,
			TweenInfo.new(rng:NextNumber(14, 20), Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Position = UDim2.fromScale(x + spot.dx, y + spot.dy) }
		)
	end
	local p = newPart("NebulaSparks", Vector3.new(60, 30, 1))
	local e = newEmitter(p, SkyEventArt.sprites.starSpark)
	e.Shape = Enum.ParticleEmitterShape.Box
	e.Lifetime = NumberRange.new(2, 3.2)
	e.Speed = NumberRange.new(0.5, 2)
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.3, 1.2),
		NumberSequenceKeypoint.new(1, 0),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.25, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Color = ColorSequence.new(SkyEventArt.colors.NebulaBloom)
	rated(s, e, 3)
	table.insert(s.follows, { part = p, kind = "drone", depth = 0, sx = 0, sy = 0 })
end

-- SOLAR FLARE: a flare starburst in the upper right corner, turning slowly and pulsing, a warm
-- wash. #429 B2: smaller, softer and further into the corner, so creatures flying past it still read.
local FLARE_X = 0.80
local function buildSolarFlare(s: Scene)
	local art = SkyEventArt.sprites.flare
	local size = 260
	local card = placed(
		s,
		newCard(s, "Flare", OFFSET.flare, Vector2.new(art.pxW, art.pxH), {
			sx = wUnits * FLARE_X,
			sy = VIEW_UNITS * 0.22,
			w = size,
			h = size,
		}, true)
	)
	local l = image(card.group, art)
	l.Size = UDim2.fromScale(1, 1)
	fadeImage(card, l, 0.3)
	s.rift = card -- the card the step turns
	addTint(s, "FlareTint", OFFSET.tint, Color3.fromRGB(255, 150, 60), 0.88)
	s.t = 0
	s.step = function(self: Scene, dt: number)
		local c = self.rift
		if c then
			c.rot = (c.rot + 4 * dt) % 360
			c.sx = wUnits * FLARE_X
			local pulse = 1 + 0.08 * math.sin(self.t * 1.6) -- a gentle 4 s breathing
			c.w, c.h = size * pulse, size * pulse
		end
	end
end

-- COMET PASS: a comet crosses the upper sky from the right to the left in about 30 s. #429 B2: its
-- path stays in the upper part of the view (about 0-36 % of its height), clear of the drone in the middle.
local function buildCometPass(s: Scene)
	local art = SkyEventArt.sprites.comet
	local card = placed(s, newFullCard(s, "Comet", OFFSET.comet, 1.2, lowDirect()))
	local l = image(card.group, art)
	l.AnchorPoint = Vector2.new(0.5, 0.5)
	l.Size = UDim2.fromScale(0.42, 0)
	aspectOf(l, art.pxW / art.pxH, Enum.DominantAxis.Width)
	l.Rotation = 162 -- the art faces right; it flies to the lower left (tail trails up and right)
	fadeImage(card, l, 0.15)
	l.Position = UDim2.fromScale(1.3, -0.06)
	playTween(
		s,
		l,
		TweenInfo.new(30, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1, false, 2),
		{ Position = UDim2.fromScale(-0.3, 0.46) }
	)
end

-- ECLIPSE: the dark disc with its corona hangs in the sky, the whole sky darkens
local function buildEclipse(s: Scene)
	local art = SkyEventArt.sprites.eclipse
	local size = 300
	local card = placed(
		s,
		newCard(s, "Eclipse", OFFSET.eclipse, Vector2.new(art.pxW, art.pxH), {
			sx = wUnits * 0.32,
			sy = VIEW_UNITS * 0.24,
			w = size,
			h = size,
		}, true)
	)
	local l = image(card.group, art)
	l.Size = UDim2.fromScale(1, 1)
	fadeImage(card, l, 0.05)
	s.rift = card
	addTint(s, "EclipseTint", OFFSET.tint, Color3.fromRGB(4, 3, 16), 0.3)
	s.step = function(self: Scene)
		local c = self.rift
		if c then
			c.sx = wUnits * 0.32 -- the aspect can change
		end
	end
end

-- BLOOD MOON: SkyController's big Moon turns deep red (setScene lerps it with the scene alpha),
-- a red wash, embers around the drone
local function buildBloodMoon(s: Scene)
	s.moonTint = Color3.fromRGB(150, 14, 18)
	addTint(s, "BloodTint", OFFSET.tint, Color3.fromRGB(120, 10, 30), 0.82)
	if not Quality.isLow() then
		local p = newPart("BloodEmbers", Vector3.new(50, 1, 1))
		local e = newEmitter(p, SkyEventArt.sprites.starSpark)
		e.EmissionDirection = Enum.NormalId.Top
		e.Shape = Enum.ParticleEmitterShape.Box
		e.Lifetime = NumberRange.new(2.5, 4)
		e.Speed = NumberRange.new(3, 7)
		e.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.3, 1.2),
			NumberSequenceKeypoint.new(1, 0),
		})
		e.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0.25),
			NumberSequenceKeypoint.new(1, 1),
		})
		e.Color = ColorSequence.new(SkyEventArt.colors.BloodMoon)
		rated(s, e, 5)
		table.insert(s.follows, { part = p, kind = "below", depth = 0, sx = 0, sy = 0 })
	end
end

local BUILDERS: { [string]: (Scene) -> () } = {
	StarShower = buildStarShower,
	AuroraNight = buildAurora,
	CrystalHail = buildCrystalHail,
	Thunderstorm = buildThunderstorm,
	WhaleMigration = buildWhales,
	RiftStorm = buildRift,
	NebulaBloom = buildNebulaBloom,
	SolarFlare = buildSolarFlare,
	CometPass = buildCometPass,
	Eclipse = buildEclipse,
	BloodMoon = buildBloodMoon,
}

----------------------------------------------------------------------------
-- scenes
----------------------------------------------------------------------------
local function startLoop(s: Scene)
	local key = LOOP_FOR[s.id]
	local def = if key then Audio.loops[key] else nil
	if not def or def.id == "" then
		return
	end
	local snd = Instance.new("Sound")
	snd.Name = "SkyEventLoop"
	snd.SoundId = def.id
	snd.Looped = true
	snd.Volume = 0
	local group = SoundService:FindFirstChild("SFX")
	if group and group:IsA("SoundGroup") then
		snd.SoundGroup = group
	end
	snd.Parent = folder
	snd:Play()
	s.loop = snd
	s.loopVolume = def.volume
	s.trove:Add(snd)
end

local function newScene(id: string, sting: boolean, chapter: number, zoneId: string): Scene?
	local build = BUILDERS[id]
	if not build then
		return nil
	end
	local zFrom, zTo = 0, 200
	for _, z in Chapters.get(chapter).zones do
		if z.id == zoneId then
			zFrom, zTo = z.from, z.to
		end
	end
	local s: Scene = {
		id = id,
		trove = Trove.new(),
		cards = {},
		follows = {},
		emitters = {},
		alpha = 0,
		target = 1,
		retiredAt = 0,
		loop = nil,
		loopVolume = 0,
		step = nil,
		t = 0,
		rift = nil,
		worldClouds = {},
		boltImg = nil,
		flash = nil,
		boltLeft = 0,
		nextBolt = 0,
		zFrom = zFrom,
		zTo = zTo,
		moonTint = nil,
	}
	local ok = xpcall(build, function(err: unknown)
		warn("[SkyEventFx] build " .. id .. " failed: " .. tostring(err))
	end, s)
	if not ok then
		s.trove:Clean()
		for _, c in s.cards do
			c.part:Destroy()
		end
		for _, f in s.follows do
			f.part:Destroy()
		end
		return nil
	end
	startLoop(s)
	for _, e in s.emitters do
		e.Enabled = true
	end
	if sting then
		AudioController.play("SkyEventStart")
	end
	return s
end

local function setScene(s: Scene, alpha: number)
	s.alpha = alpha
	for _, c in s.worldClouds do
		c.img.ImageTransparency = 1 - (1 - c.base) * alpha
	end
	for _, c in s.cards do
		applyFade(c, alpha * c.bandAlpha)
	end
	if s.moonTint then
		SkyController.setMoonTint(s.moonTint, alpha)
	end
	local loop = s.loop
	if loop then
		loop.Volume = s.loopVolume * alpha
	end
end

local function retire(s: Scene)
	s.target = 0
	s.retiredAt = s.t
	for _, e in s.emitters do
		e.Enabled = false -- already flying particles live out their lifetime
	end
end

-- a fading-out scene of the same event is wanted again (zone-border flicker): bring it back
local function revive(s: Scene)
	s.target = 1
	for _, e in s.emitters do
		e.Enabled = true
	end
end

local function destroyScene(s: Scene)
	if s.moonTint then
		SkyController.setMoonTint(nil, 0)
	end
	s.trove:Clean()
	for _, c in s.cards do
		c.part:Destroy()
	end
	for _, f in s.follows do
		f.part:Destroy()
	end
end

----------------------------------------------------------------------------
-- poll + per-frame
----------------------------------------------------------------------------
local function wantedId(): (string?, SkyEventSchedule.Occurrence?)
	local fs = FlightController.state
	if suppressed or not fs.active or fs.zoneId == "" then
		return nil, nil
	end
	local now = workspace:GetServerTimeNow()
	local o = SkyEventPreview.occurrence(now) or SkyEventSchedule.active(fs.chapter, now)
	if
		o
		and o.chapter == fs.chapter
		and o.zone == fs.zoneId
		and now >= o.startsAt
		and now < o.endsAt
		and BUILDERS[o.id]
	then
		return o.id, o
	end
	return nil, nil
end

local function poll()
	local want, o = wantedId()
	local live: Scene? = nil
	local fading: Scene? = nil
	for _, s in scenes do
		if s.target > 0 then
			live = s
		elseif s.id == want then
			fading = s
		end
	end
	if live and live.id == want then
		return
	end
	if live then
		retire(live)
	end
	if want and o then
		if fading then
			revive(fading)
			return
		end
		local now = workspace:GetServerTimeNow()
		-- the sting plays once per occurrence, however often its scene is rebuilt
		local key = o.id .. "@" .. tostring(o.startsAt)
		local sting = now - o.startsAt <= STING_WINDOW and key ~= lastStingKey
		local s = newScene(want, sting, o.chapter, o.zone)
		if s then
			if sting then
				lastStingKey = key
			end
			table.insert(scenes, s)
		end
	end
end

local function followPart(f: Follow, s: Scene)
	local fs = FlightController.state
	if f.kind == "drone" then
		f.part.CFrame = CFrame.new(ORIGIN.X + fs.x, ORIGIN.Y + fs.y, ORIGIN.Z - 3)
	elseif f.kind == "above" then
		-- above the view, behind the flight plane, x = the camera
		local cp = camCF.Position
		f.part.CFrame = CFrame.new(cp.X, cp.Y + F.viewHeight / 2 + 6, ORIGIN.Z - 2)
		local w = 2 * TAN * CAM_DIST * aspect * 1.2
		if math.abs(f.part.Size.X - w) > 0.5 then
			f.part.Size = Vector3.new(w, 1, 1)
		end
	elseif f.kind == "below" then
		-- under the view, behind the flight plane, x = the camera (embers rise through the view)
		local cp = camCF.Position
		f.part.CFrame = CFrame.new(cp.X, cp.Y - F.viewHeight / 2 - 6, ORIGIN.Z - 2)
		local w = 2 * TAN * CAM_DIST * aspect * 1.2
		if math.abs(f.part.Size.X - w) > 0.5 then
			f.part.Size = Vector3.new(w, 1, 1)
		end
	elseif f.kind == "card" then
		local rift = s.rift
		if rift then
			local unit = 2 * TAN * f.depth / VIEW_UNITS
			f.part.CFrame = camCF
				* CFrame.new((rift.sx - wUnits / 2) * unit, (VIEW_UNITS / 2 - rift.sy) * unit, -f.depth)
		end
	end
end

-- Hide the sky event's visuals while a rift is open (its scene fades out, and comes back on the next
-- poll after suppress(false) if the event is still running).
function SkyEventFx.suppress(on: boolean)
	suppressed = on
	pollAcc = POLL
end

function SkyEventFx.begin()
	SkyEventFx.finish()
	suppressed = false
	local f = Instance.new("Folder")
	f.Name = "SkyEventFx"
	f.Parent = workspace:FindFirstChild("FlightSpace") or workspace
	folder = f
	pollAcc = POLL
	lastAspect = -1
	lastStingKey = ""
end

function SkyEventFx.finish()
	for _, s in scenes do
		destroyScene(s)
	end
	table.clear(scenes)
	if folder then
		folder:Destroy()
	end
	folder = nil
end

local function frame(dt: number)
	pollAcc += dt
	if pollAcc >= POLL then
		pollAcc = 0
		xpcall(poll, function(err: unknown)
			warn("[SkyEventFx] poll failed: " .. tostring(err))
		end)
	end
	if #scenes == 0 then
		return
	end

	local cam = workspace.CurrentCamera
	camCF = cam.CFrame
	local vp = cam.ViewportSize
	aspect = if vp.Y > 0 then vp.X / vp.Y else 16 / 9
	wUnits = VIEW_UNITS * aspect
	local aspectChanged = math.abs(aspect - lastAspect) > 1e-3
	lastAspect = aspect

	local alt = FlightController.state.y -- studs
	local i = 1
	while i <= #scenes do
		local s = scenes[i]
		s.t += dt
		-- fade
		if s.alpha ~= s.target then
			local d = dt / FADE
			local a = if s.target > s.alpha then math.min(s.target, s.alpha + d) else math.max(s.target, s.alpha - d)
			setScene(s, a)
		end
		if s.target == 0 and s.alpha == 0 and s.t - s.retiredAt > FADE + MAX_PARTICLE_LIFE then
			-- gone from view, and the last particles had time to die
			destroyScene(s)
			table.remove(scenes, i)
		else
			if s.step then
				s.step(s, dt)
			end
			for _, c in s.cards do
				local pl = c.place
				if pl then
					local sy, ba = SkyEventPlace.place(alt, s.zFrom, s.zTo, pl.bandFrom, pl.bandTo, pl.sy, pl.rate)
					c.sy = sy
					c.bandAlpha = ba
					applyFade(c, s.alpha * ba)
				end
				if aspectChanged and c.full then
					(c.group.Parent :: SurfaceGui).CanvasSize = Vector2.new(math.floor(1000 * aspect), 1000)
				end
				placeCard(c)
			end
			for _, f in s.follows do
				followPart(f, s)
			end
			i += 1
		end
	end
end

local function onFrameError(err: unknown)
	warn("[SkyEventFx] update failed: " .. tostring(err))
end

-- call after SkyController.update (the camera moved this frame); an error here never breaks the flight loop
function SkyEventFx.update(dt: number)
	if not folder then
		return
	end
	xpcall(frame, onFrameError, dt)
end

return SkyEventFx
