--!strict
-- BeamController: the suction beam. Aim (mouse / right stick / touch auto-aim),
-- cone targeting, pull progress (beamStrength / resistance), Rare+ struggle,
-- swarm multi-pull, catch requests to the server (which rolls modifier + size).
-- Visuals (built once per run): rarity-tinted glow + core wedge, energy tether with
-- flowing particles, progress tag, struggle kick and catch-snap flash.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Quality = require(Shared.Quality)
local Audio = require(Shared.Config.Audio)
local Balance = require(Shared.Config.Balance)
local Signal = require(Shared.Util.Signal)
local CreatureSimClient = require(script.Parent.CreatureSimClient)
local CatchEvents = require(script.Parent.CatchEvents)
local DataController = require(script.Parent.DataController)
local SkinFx = require(script.Parent.SkinFx)
local SkinFxStyle = require(Shared.SkinFxStyle)

local B = Balance.beam
local ORIGIN = Balance.flight.origin
local BEAM_CYAN = Color3.fromRGB(79, 216, 255)
local WHITE = Color3.new(1, 1, 1)
local BEAM_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local FLASH_COLOR = ColorSequence.new(WHITE, BEAM_CYAN)
local COS_HALF = math.cos(B.halfAngle)
local TAN_HALF = math.tan(B.halfAngle)
local AIM_DEAD_ZONE = 0.5 -- studs from nozzle: fall back to nearest-creature auto-aim (#604)
local DRONE_RADIUS = 2.85 -- half of ~5.7 stud drone for body-contact targeting (#604)
local TWO_PI = math.pi * 2
local KICK_TIME = 0.15
local FLASH_TIME = 0.2
local STYLE_STEP = 1 / 30 -- throttle continuously varying visual styles to 30 Hz
local LOCK_STEPS = 20 -- quantized lock steps for ColorSequence / core transparency caches
local FLICKER_STEPS = 12 -- quantized struggle flicker steps (0..0.6 in 0.05 steps)

type ColorPalette = {
	flat: ColorSequence,
	tagText: Color3,
	core: { [number]: ColorSequence },
	tetherCore: { [number]: ColorSequence },
}

-- Reusable sequence / range caches (bounded by rarity count and quantized steps; zero per-frame allocs once warm).
local colorCache: { [Color3]: ColorPalette } = {}

-- Skin Bay (#622): the equipped drone skin's beam colour while nothing is targeted (cached; the
-- per-frame path must not allocate). Locked-on beams keep the rarity colour.
local idleBeamColor = BEAM_CYAN
local function refreshSkinBeam()
	local localPlayer = Players.LocalPlayer
	local preset = SkinFx.presets(localPlayer, "drone").beam
	idleBeamColor = if preset then preset.color else BEAM_CYAN
end
refreshSkinBeam()
Players.LocalPlayer:GetAttributeChangedSignal("SkinDrone"):Connect(refreshSkinBeam)
DataController.Changed:Connect(function(key: string)
	if key == "skins" then
		refreshSkinBeam()
	end
end)
DataController.Loaded:Connect(refreshSkinBeam)
local wedgeTransCache: { [number]: NumberSequence } = {}
local coreTransCache: { [number]: NumberSequence } = {}
local flatTransCache: { [number]: NumberSequence } = {}
local flowSpeedCache: { [number]: NumberRange } = {}

local function getPalette(c: Color3): ColorPalette
	local p = colorCache[c]
	if not p then
		p = {
			flat = ColorSequence.new(c),
			tagText = c:Lerp(WHITE, 0.35),
			core = {},
			tetherCore = {},
		}
		colorCache[c] = p
	end
	return p
end

local function getCoreColor(palette: ColorPalette, c: Color3, lockStep: number): ColorSequence
	local seq = palette.core[lockStep]
	if not seq then
		local lockQ = lockStep / LOCK_STEPS
		seq = ColorSequence.new(c:Lerp(WHITE, 0.35 + 0.4 * lockQ))
		palette.core[lockStep] = seq
	end
	return seq
end

local function getTetherCoreColor(palette: ColorPalette, c: Color3, lockStep: number): ColorSequence
	local seq = palette.tetherCore[lockStep]
	if not seq then
		local lockQ = lockStep / LOCK_STEPS
		seq = ColorSequence.new(c:Lerp(WHITE, 0.5 + 0.3 * lockQ))
		palette.tetherCore[lockStep] = seq
	end
	return seq
end

local function getWedgeTrans(a0: number, a1: number): NumberSequence
	local q0 = math.floor(a0 * 100 + 0.5)
	local q1 = math.floor(a1 * 100 + 0.5)
	local key = q0 * 101 + q1
	local seq = wedgeTransCache[key]
	if not seq then
		seq = NumberSequence.new({
			NumberSequenceKeypoint.new(0, q0 * 0.01),
			NumberSequenceKeypoint.new(0.75, q1 * 0.01),
			NumberSequenceKeypoint.new(1, 1),
		})
		wedgeTransCache[key] = seq
	end
	return seq
end

local function getCoreTrans(lockStep: number, flickerStep: number): NumberSequence
	local key = lockStep * 16 + flickerStep
	local seq = coreTransCache[key]
	if not seq then
		local lockQ = lockStep / LOCK_STEPS
		local flkQ = flickerStep / FLICKER_STEPS * 0.6
		seq = NumberSequence.new({
			NumberSequenceKeypoint.new(0, math.clamp(0.15 - 0.1 * lockQ + flkQ, 0, 1)),
			NumberSequenceKeypoint.new(0.8, math.clamp(0.7 - 0.3 * lockQ + flkQ, 0, 1)),
			NumberSequenceKeypoint.new(1, 1),
		})
		coreTransCache[key] = seq
	end
	return seq
end

local function getFlatTrans(alpha: number): NumberSequence
	local q = math.floor(math.clamp(alpha, 0, 1) * 100 + 0.5)
	local seq = flatTransCache[q]
	if not seq then
		seq = NumberSequence.new(q * 0.01)
		flatTransCache[q] = seq
	end
	return seq
end

local function getFlowSpeed(speed: number): NumberRange
	local q = math.max(1, math.floor(speed + 0.5))
	local r = flowSpeedCache[q]
	if not r then
		r = NumberRange.new(q)
		flowSpeedCache[q] = r
	end
	return r
end

local BeamController = {}
-- A confirmed catch fires CatchEvents.Caught(info, live) (see CatchEvents).
BeamController.CargoFull = Signal.new()
BeamController.Struggle = Signal.new() -- (live)

local run: any = nil
local runToken = 0
local cargoCount = 0
local pendingCount = 0
local fullWarned = false
local aimDir = Vector2.new(1, 0)
local rng = Random.new()
local t = 0

-- visuals
local folder: Folder? = nil
local endPart: BasePart? = nil
local tetherPart: BasePart? = nil
local wedge: Beam? = nil -- outer glow
local core: Beam? = nil
local tether: Beam? = nil
local tetherCore: Beam? = nil
local flow: ParticleEmitter? = nil
local flashPart: BasePart? = nil
local flashEmitter: ParticleEmitter? = nil
local popEmitter: ParticleEmitter? = nil -- Skin Bay drone capture pop (nil for the Default skin)
local popCount = 0
local flashT = 0 -- remaining catch-flash time
local kickT = 0 -- remaining struggle-kick time
local smoothProg = 0
local tag: BillboardGui? = nil
local tagFill: Frame? = nil
local tagLabel: TextLabel? = nil
local nozzleLight: PointLight? = nil

-- cached last-written visual state so unchanged properties are skipped (reset on begin/finish)
local styleTimer = 0
local kickDirty = false
local flashDirty = false
local lastNozzle = Vector3.zero
local lastActive = false
local lastShow = false
local lastBest: CreatureSimClient.Live? = nil
local lastWedgeColor: ColorSequence? = nil
local lastWedgeTrans: NumberSequence? = nil
local lastWedgeWidth1 = -1
local lastCoreColor: ColorSequence? = nil
local lastCoreTrans: NumberSequence? = nil
local lastCoreWidth0 = -1
local lastCoreWidth1 = -1
local lastCoreTexSpeed = -1
local lastTetherColor: ColorSequence? = nil
local lastTetherTrans: NumberSequence? = nil
local lastTetherWidth0 = -1
local lastTetherWidth1 = -1
local lastTetherCoreColor: ColorSequence? = nil
local lastTetherCoreTrans: NumberSequence? = nil
local lastTetherCoreWidth0 = -1
local lastTetherCoreWidth1 = -1
local lastTetherCoreTexSpeed = -1
local lastFlowSpeed: NumberRange? = nil
local lastFlowRate = -1
local lastTagProg = -1
local lastTagColor: Color3? = nil
local lastTagName = ""
local lastLightOn = false
local lastLightColor: Color3? = nil
local lastLightBrightness = -1

local function resetVisualState()
	styleTimer = 0
	kickDirty = false
	flashDirty = false
	lastNozzle = Vector3.zero
	lastActive = false
	lastShow = false
	lastBest = nil
	lastWedgeColor = nil
	lastWedgeTrans = nil
	lastWedgeWidth1 = -1
	lastCoreColor = nil
	lastCoreTrans = nil
	lastCoreWidth0 = -1
	lastCoreWidth1 = -1
	lastCoreTexSpeed = -1
	lastTetherColor = nil
	lastTetherTrans = nil
	lastTetherWidth0 = -1
	lastTetherWidth1 = -1
	lastTetherCoreColor = nil
	lastTetherCoreTrans = nil
	lastTetherCoreWidth0 = -1
	lastTetherCoreWidth1 = -1
	lastTetherCoreTexSpeed = -1
	lastFlowSpeed = nil
	lastFlowRate = -1
	lastTagProg = -1
	lastTagColor = nil
	lastTagName = ""
	lastLightOn = false
	lastLightColor = nil
	lastLightBrightness = -1
end

local function anchorPart(name: string, parent: Instance): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Size = Vector3.new(0.2, 0.2, 0.2)
	p.Transparency = 1
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Parent = parent
	return p
end

local function buildVisuals(nozzle: Attachment?)
	local f = Instance.new("Folder")
	f.Name = "Beam"
	f.Parent = workspace:FindFirstChild("FlightSpace") or workspace
	folder = f
	local e = anchorPart("BeamEnd", f)
	local ea = Instance.new("Attachment")
	ea.Parent = e
	local tp = anchorPart("Tether", f)
	local ta = Instance.new("Attachment")
	ta.Parent = tp
	endPart, tetherPart = e, tp

	-- outer glow: wide, saturated, only partly additive so it still shows over white clouds
	local w = Instance.new("Beam")
	w.Name = "Glow"
	w.Attachment0 = nozzle
	w.Attachment1 = ea
	w.FaceCamera = true
	w.LightEmission = 0.4
	w.LightInfluence = 0
	w.Segments = 1
	w.Width0 = 0.9
	w.Width1 = 18
	w.Enabled = false
	w.Parent = e
	wedge = w

	-- bright core: narrow, fully additive, scrolling sparkle texture
	local c = Instance.new("Beam")
	c.Name = "Core"
	c.Attachment0 = nozzle
	c.Attachment1 = ea
	c.FaceCamera = true
	c.LightEmission = 1
	c.LightInfluence = 0
	c.Segments = 1
	c.Texture = BEAM_TEXTURE
	c.TextureMode = Enum.TextureMode.Wrap
	c.TextureLength = 4
	c.Width0 = 0.4
	c.Width1 = 5
	c.Enabled = false
	c.Parent = e
	core = c

	-- tether: curvy energy line to the target (outer + inner so it reads on any background)
	local th = Instance.new("Beam")
	th.Name = "Tether"
	th.Attachment0 = nozzle
	th.Attachment1 = ta
	th.FaceCamera = true
	th.LightEmission = 0.5
	th.LightInfluence = 0
	th.Segments = 24
	th.Width0 = 0.5
	th.Width1 = 1.6
	th.Enabled = false
	th.Parent = tp
	tether = th

	local ti = Instance.new("Beam")
	ti.Name = "TetherCore"
	ti.Attachment0 = nozzle
	ti.Attachment1 = ta
	ti.FaceCamera = true
	ti.LightEmission = 1
	ti.LightInfluence = 0
	ti.Segments = 24
	ti.Texture = BEAM_TEXTURE
	ti.TextureMode = Enum.TextureMode.Wrap
	ti.TextureLength = 2
	ti.Width0 = 0.2
	ti.Width1 = 0.7
	ti.Enabled = false
	ti.Parent = tp
	tetherCore = ti

	-- particles flowing from the creature toward the nozzle (part is oriented toward the nozzle)
	local pe = Instance.new("ParticleEmitter")
	pe.Name = "Flow"
	pe.Texture = BEAM_TEXTURE
	pe.EmissionDirection = Enum.NormalId.Front
	pe.Lifetime = NumberRange.new(0.5)
	pe.Speed = NumberRange.new(20)
	pe.Rate = 0
	pe.Enabled = false
	pe.LightEmission = 1
	pe.LightInfluence = 0
	pe.SpreadAngle = Vector2.new(8, 8)
	pe.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	pe.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	pe.Parent = tp
	flow = pe

	-- catch flash at the nozzle (Emit on Caught)
	local fp = anchorPart("Flash", f)
	local fe = Instance.new("ParticleEmitter")
	fe.Name = "Snap"
	fe.Texture = BEAM_TEXTURE
	fe.Color = FLASH_COLOR
	fe.Rate = 0
	fe.Lifetime = NumberRange.new(0.25)
	fe.Speed = NumberRange.new(0)
	fe.LightEmission = 1
	fe.LightInfluence = 0
	fe.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 2),
		NumberSequenceKeypoint.new(1, 7),
	})
	fe.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	fe.Parent = fp
	flashPart, flashEmitter = fp, fe

	-- Skin Bay (#656): the drone skin's capture slot adds one extra emitter on the flash part, built
	-- once per run and only Emit()ed per catch (the Default skin builds nothing)
	popEmitter = nil
	local cap = SkinFx.presets(Players.LocalPlayer, "drone").capture
	if cap and not SkinFx.isDefault("capture", cap) then
		local look = SkinFxStyle.capture(cap.style)
		local pe2 = Instance.new("ParticleEmitter")
		pe2.Name = "SkinPop"
		pe2.Texture = BEAM_TEXTURE
		pe2.Color = ColorSequence.new(cap.color, cap.accent)
		pe2.Rate = 0
		pe2.Lifetime = NumberRange.new(look.life * 0.7, look.life)
		pe2.Speed = NumberRange.new(look.speedMin, look.speedMax)
		pe2.SpreadAngle = Vector2.new(180, 180)
		pe2.RotSpeed = NumberRange.new(-look.spin, look.spin)
		pe2.Rotation = NumberRange.new(0, 360)
		pe2.LightEmission = 1
		pe2.LightInfluence = 0
		pe2.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1.2),
			NumberSequenceKeypoint.new(1, 0.1),
		})
		pe2.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		})
		pe2.Parent = fp
		popEmitter, popCount = pe2, look.count
	end

	-- progress tag above the creature being pulled
	local bb = Instance.new("BillboardGui")
	bb.Name = "PullTag"
	bb.Size = UDim2.fromOffset(96, 30)
	bb.StudsOffsetWorldSpace = Vector3.new(0, 4.2, 0)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Enabled = false
	bb.Adornee = tp
	bb.Parent = tp
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, 0, 0, 14)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 13
	label.TextColor3 = WHITE
	label.TextStrokeTransparency = 0.4
	label.Parent = bb
	local bar = Instance.new("Frame")
	bar.BackgroundColor3 = Color3.fromRGB(13, 19, 36)
	bar.BackgroundTransparency = 0.25
	bar.Position = UDim2.fromOffset(8, 17)
	bar.Size = UDim2.new(1, -16, 0, 8)
	bar.Parent = bb
	local c1 = Instance.new("UICorner")
	c1.CornerRadius = UDim.new(1, 0)
	c1.Parent = bar
	local fill = Instance.new("Frame")
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(0, 1)
	fill.Parent = bar
	local c2 = Instance.new("UICorner")
	c2.CornerRadius = UDim.new(1, 0)
	c2.Parent = fill
	tag, tagFill, tagLabel = bb, fill, label

	nozzleLight = if nozzle then nozzle:FindFirstChildOfClass("PointLight") else nil
	if nozzleLight then
		nozzleLight.Enabled = false
	end
end

----------------------------------------------------------------------------
-- catching
----------------------------------------------------------------------------
local function requestCatch(l: CreatureSimClient.Live)
	l.pending = true
	l.beamed = false
	pendingCount += 1
	local token = runToken
	local runId = run.runId
	task.spawn(function()
		local ok, res = pcall(Net.invoke, "ReportCatch", runId, l.spawn.id)
		if token ~= runToken then
			return
		end -- run already over
		pendingCount -= 1
		if ok and typeof(res) == "table" and res.ok then
			cargoCount += 1
			local info = CatchEvents.info(
				l.def,
				l.rarity,
				res,
				cargoCount,
				run.stats.cargo,
				Vector3.new(ORIGIN.X + l.x, ORIGIN.Y + l.y, ORIGIN.Z)
			)
			CreatureSimClient.confirmCatch(l, info)
			CatchEvents.Caught:Fire(info, l)
		else
			local reason = if ok and typeof(res) == "table" and typeof(res.reason) == "string" then res.reason else nil
			CreatureSimClient.rejectCatch(l, reason)
			if reason == "full" then
				BeamController.CargoFull:Fire()
			end
		end
	end)
end

BeamController.Struggle:Connect(function()
	kickT = KICK_TIME
	kickDirty = true
end)

CatchEvents.Caught:Connect(function()
	if flashPart and flashEmitter then
		flashPart.CFrame = CFrame.new(lastNozzle)
		flashEmitter:Emit(2)
		if popEmitter then
			popEmitter:Emit(Quality.particleBurst(popCount))
		end
		flashT = FLASH_TIME
		flashDirty = true
	end
end)

----------------------------------------------------------------------------
-- beam hum (#755): a quiet loop (Audio.loops.BeamHum) that fades in while the beam is held in
-- flight and fades out on release, Recall, explosion or flight end. Empty id = silent.
----------------------------------------------------------------------------
local HUM_FADE = 0.2 -- seconds for a full fade in or out
local humSound: Sound? = nil

local function getHum(def: Audio.Loop): Sound
	local existing = humSound
	if existing then
		return existing
	end
	local made = Instance.new("Sound")
	made.Name = "BeamHum"
	made.SoundId = def.id
	made.Looped = true
	made.Volume = 0
	local group = SoundService:FindFirstChild("SFX")
	if group and group:IsA("SoundGroup") then
		made.SoundGroup = group
	end
	made.Parent = SoundService
	humSound = made
	return made
end

local function updateHum(dt: number, on: boolean)
	local def = Audio.loops.BeamHum
	if def.id == "" or (not on and not humSound) then
		return
	end
	local snd = getHum(def)
	local step = def.volume * dt / HUM_FADE
	local vol = if on then math.min(def.volume, snd.Volume + step) else math.max(0, snd.Volume - step)
	snd.Volume = vol
	if on and not snd.IsPlaying then
		snd:Play()
	elseif not on and vol <= 0 and snd.IsPlaying then
		snd:Stop()
	end
end

local function stopHum()
	if humSound then
		humSound:Destroy()
		humSound = nil
	end
end

----------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------
function BeamController.begin(r: any, nozzle: Attachment?)
	BeamController.finish()
	run = r
	runToken += 1
	cargoCount, pendingCount = 0, 0
	fullWarned = false
	aimDir = Vector2.new(1, 0)
	buildVisuals(nozzle)
end

function BeamController.finish()
	runToken += 1
	run = nil
	stopHum()
	if folder then
		folder:Destroy()
	end
	folder, endPart, tetherPart, wedge, tether, tag, tagFill, tagLabel = nil, nil, nil, nil, nil, nil, nil, nil
	core, tetherCore, flow, flashPart, flashEmitter = nil, nil, nil, nil, nil
	popEmitter = nil
	flashT, kickT, smoothProg = 0, 0, 0
	if nozzleLight then
		nozzleLight.Enabled = false
	end
	nozzleLight = nil
	resetVisualState()
end

function BeamController.cargoCount(): number
	return cargoCount
end

local function isTargetInBeam(
	l: CreatureSimClient.Live,
	nx: number,
	ny: number,
	droneX: number,
	droneY: number,
	range: number
): (boolean, number)
	local dx, dy = l.x - nx, l.y - ny
	local d = math.sqrt(dx * dx + dy * dy)
	if d >= range then
		return false, d
	end
	local contactR = DRONE_RADIUS + CreatureSimClient.radius(l)
	local cdx, cdy = l.x - droneX, l.y - droneY
	if cdx * cdx + cdy * cdy <= contactR * contactR then
		return true, d
	end
	if d > 0.01 and (dx * aimDir.X + dy * aimDir.Y) / d > COS_HALF then
		return true, d
	end
	return false, d
end

-- held: beam button down; aimPoint: world point or nil (auto-aim)
-- flight: FlightController.state; nozzle: world position of the beam nozzle
function BeamController.update(dt: number, held: boolean, aimPoint: Vector3?, flight: any, nozzle: Vector3): boolean
	if not run then
		return false
	end
	debug.profilebegin("BeamController.update")
	t += dt
	lastNozzle = nozzle
	local stats = run.stats
	local range = stats.beamRange
	local full = cargoCount + pendingCount >= stats.cargo
	local wantBeam = held and not flight.locked
	if wantBeam and full and not fullWarned and pendingCount == 0 then
		fullWarned = true
		BeamController.CargoFull:Fire()
	end
	local active = wantBeam and not full
	flight.beaming = active
	updateHum(dt, active)

	local nx, ny = nozzle.X - ORIGIN.X, nozzle.Y - ORIGIN.Y
	local droneX: number = flight.x
	local droneY: number = flight.y
	local creatures = CreatureSimClient.list()

	-- aim direction
	local desired: Vector2? = nil
	if aimPoint then
		local v = Vector2.new(aimPoint.X - nozzle.X, aimPoint.Y - nozzle.Y)
		if v.Magnitude > AIM_DEAD_ZONE then
			desired = v.Unit
		end
	end
	if not desired then
		-- auto-aim: nearest targetable creature in reach (touch, gamepad without right stick,
		-- or mouse inside the nozzle dead zone, #604)
		local bestD = range * 1.15
		for _, l in creatures do
			if CreatureSimClient.isTargetable(l) then
				local dx, dy = l.x - nx, l.y - ny
				local d = math.sqrt(dx * dx + dy * dy)
				if d < bestD then
					bestD = d
					desired = if d > 0.01 then Vector2.new(dx / d, dy / d) else nil
				end
			end
		end
	end
	if desired then
		-- angular interpolation avoids the 180-degree antipodal lock of vector Lerp (#604)
		local curAng = math.atan2(aimDir.Y, aimDir.X)
		local desAng = math.atan2(desired.Y, desired.X)
		local diff = (desAng - curAng + math.pi) % TWO_PI - math.pi
		local k = 1 - math.exp(-18 * dt)
		local nextAng = curAng + diff * k
		aimDir = Vector2.new(math.cos(nextAng), math.sin(nextAng))
	end

	-- targeting
	local best: CreatureSimClient.Live? = nil
	local bestD = math.huge
	if active then
		for _, l in creatures do
			if CreatureSimClient.isTargetable(l) then
				local hit, d = isTargetInBeam(l, nx, ny, droneX, droneY, range)
				if hit and d < bestD then
					bestD = d
					best = l
				end
			end
		end
	end

	-- real swarms only: pack members never multi-pull (the server never counts a pack as a swarm burst)
	local swarmGroup = if best and best.role == "" and best.def.behavior == "Swarm" then best.spawn.group else -1
	local swarmPulled = 0
	for _, l in creatures do
		if not CreatureSimClient.isTargetable(l) then
			l.beamed = false
			continue
		end
		local inBeam = l == best
		if not inBeam and swarmGroup ~= -1 and l.spawn.group == swarmGroup and swarmPulled < B.swarmMultiPull - 1 then
			local hit = isTargetInBeam(l, nx, ny, droneX, droneY, range)
			if hit then
				inBeam = true
				swarmPulled += 1
			end
		end
		l.beamed = inBeam
		if inBeam then
			l.progress += dt * stats.beamStrength / (l.rarity.resist * (l.def.resistMult or 1))
			local dx, dy = nx - l.x, ny - l.y
			local d = math.max(0.01, math.sqrt(dx * dx + dy * dy))
			local pull = math.min(d, B.pullSpeed * l.progress * dt)
			l.x += dx / d * pull
			l.y += dy / d * pull
			if l.rarity.rank >= B.struggleMinRank and rng:NextNumber() < dt * B.struggleRate then
				-- struggle: jerk away, lose some progress
				l.x -= dx / d * rng:NextNumber(2.5, 5.5)
				l.y -= dy / d * rng:NextNumber(1, 4)
				l.progress = math.max(0, l.progress - 0.06)
				BeamController.Struggle:Fire(l)
			end
			-- Epic blink: link breaks, it jumps out of the cone (CreatureSimClient.tryBlink)
			if CreatureSimClient.tryBlink(l, nx, ny) then
				if l == best then
					best = nil
				end
				continue
			end
			if l.progress >= 1 then
				l.progress = 1
				requestCatch(l)
			end
		else
			l.progress = math.max(0, l.progress - dt * B.decayPerSecond)
		end
	end

	-- visuals
	local color = if best then best.rarity.color else idleBeamColor
	local prog = if best then math.clamp(best.progress, 0, 1) else 0
	smoothProg += (prog - smoothProg) * (1 - math.exp(-10 * dt))
	kickT = math.max(0, kickT - dt)
	flashT = math.max(0, flashT - dt)
	local kick = kickT / KICK_TIME -- 1 -> 0
	local lock = smoothProg
	local show = best ~= nil

	-- throttle continuously varying styles to 30 Hz; flush immediately on state changes
	styleTimer -= dt
	local stateChanged = active ~= lastActive or show ~= lastShow or best ~= lastBest or kickDirty or flashDirty
	local styleDue = stateChanged or styleTimer <= 0
	if styleDue then
		styleTimer = STYLE_STEP
		kickDirty = false
		flashDirty = false
	end
	lastBest = best

	local palette: ColorPalette? = nil
	local lockStep = 0
	local flickerStep = 0
	local flicker = 0
	if styleDue and (active or show) then
		palette = getPalette(color)
		lockStep = math.floor(lock * LOCK_STEPS + 0.5)
		-- struggle: random flicker + wider kick; locked-in look grows with progress
		if kick > 0 then
			local rawFlicker = rng:NextNumber(0, 0.6) * kick
			flickerStep = math.floor(rawFlicker / 0.6 * FLICKER_STEPS + 0.5)
			flicker = flickerStep / FLICKER_STEPS * 0.6
		end
	end

	if wedge and core and endPart then
		if active ~= lastActive then
			wedge.Enabled = active
			core.Enabled = active
			lastActive = active
		end
		if active then
			local tip = Vector3.new(nozzle.X + aimDir.X * range, nozzle.Y + aimDir.Y * range, ORIGIN.Z)
			endPart.CFrame = CFrame.new(tip)
			if styleDue and palette then
				local fullW = 2 * range * TAN_HALF
				local pulse = 0.06 * math.sin(t * 9)
				local w1 = fullW * (1 + 0.25 * kick)
				if math.abs(w1 - lastWedgeWidth1) > 0.01 then
					wedge.Width1 = w1
					lastWedgeWidth1 = w1
				end
				if palette.flat ~= lastWedgeColor then
					wedge.Color = palette.flat
					lastWedgeColor = palette.flat
				end
				local a0 = math.clamp(0.35 - 0.2 * lock + pulse + flicker, 0, 1)
				local a1 = math.clamp(0.8 - 0.2 * lock + pulse + flicker * 0.5, 0, 1)
				local wTrans = getWedgeTrans(a0, a1)
				if wTrans ~= lastWedgeTrans then
					wedge.Transparency = wTrans
					lastWedgeTrans = wTrans
				end
				-- core: narrow wedge, wider and brighter as the pull locks in
				local cw0 = 0.4 + 0.5 * lock
				if math.abs(cw0 - lastCoreWidth0) > 0.005 then
					core.Width0 = cw0
					lastCoreWidth0 = cw0
				end
				local cw1 = fullW * (0.12 + 0.2 * lock)
				if math.abs(cw1 - lastCoreWidth1) > 0.02 then
					core.Width1 = cw1
					lastCoreWidth1 = cw1
				end
				local cColor = getCoreColor(palette, color, lockStep)
				if cColor ~= lastCoreColor then
					core.Color = cColor
					lastCoreColor = cColor
				end
				local cTexSpeed = 2 + 8 * lock
				if math.abs(cTexSpeed - lastCoreTexSpeed) > 0.05 then
					core.TextureSpeed = cTexSpeed
					lastCoreTexSpeed = cTexSpeed
				end
				local cTrans = getCoreTrans(lockStep, flickerStep)
				if cTrans ~= lastCoreTrans then
					core.Transparency = cTrans
					lastCoreTrans = cTrans
				end
			end
		end
	end
	if tether and tetherCore and tetherPart and tag and tagFill and tagLabel and flow then
		if show ~= lastShow then
			tether.Enabled = show
			tetherCore.Enabled = show
			tag.Enabled = show
			flow.Enabled = show
			lastShow = show
		end
		if best then
			local target = Vector3.new(ORIGIN.X + best.x, ORIGIN.Y + best.y, ORIGIN.Z)
			local toNozzle = nozzle - target
			local dist = toNozzle.Magnitude
			if dist > 0.05 then
				tetherPart.CFrame = CFrame.lookAt(target, nozzle)
			else
				tetherPart.CFrame = CFrame.new(target)
			end
			if styleDue and palette then
				if dist > 0.05 then
					local spd = getFlowSpeed(dist * 2)
					if spd ~= lastFlowSpeed then
						flow.Speed = spd
						lastFlowSpeed = spd
					end
					local rate = Quality.particleRate(10 + 40 * lock)
					if math.abs(rate - lastFlowRate) > 0.5 then
						flow.Rate = rate
						lastFlowRate = rate
					end
				elseif lastFlowRate ~= 0 then
					flow.Rate = 0
					lastFlowRate = 0
				end
				local amp = (1 + 1.5 * lock) * (1 + 2 * kick)
				local speed = 1 + 1.2 * lock
				if palette.flat ~= lastTetherColor then
					tether.Color = palette.flat
					lastTetherColor = palette.flat
				end
				local tw0 = 0.5 + 0.4 * lock
				if math.abs(tw0 - lastTetherWidth0) > 0.005 then
					tether.Width0 = tw0
					lastTetherWidth0 = tw0
				end
				local tw1 = 1.6 + 0.8 * lock
				if math.abs(tw1 - lastTetherWidth1) > 0.01 then
					tether.Width1 = tw1
					lastTetherWidth1 = tw1
				end
				local tTrans = getFlatTrans(0.35 - 0.25 * lock + flicker)
				if tTrans ~= lastTetherTrans then
					tether.Transparency = tTrans
					lastTetherTrans = tTrans
				end
				local curve0 = math.sin(t * 17 * speed) * 1.2 * amp
				local curve1 = math.cos(t * 13 * speed) * 1.2 * amp
				tether.CurveSize0 = curve0
				tether.CurveSize1 = curve1
				local tcColor = getTetherCoreColor(palette, color, lockStep)
				if tcColor ~= lastTetherCoreColor then
					tetherCore.Color = tcColor
					lastTetherCoreColor = tcColor
				end
				local tcw0 = 0.2 + 0.2 * lock
				if math.abs(tcw0 - lastTetherCoreWidth0) > 0.005 then
					tetherCore.Width0 = tcw0
					lastTetherCoreWidth0 = tcw0
				end
				local tcw1 = 0.7 + 0.5 * lock
				if math.abs(tcw1 - lastTetherCoreWidth1) > 0.01 then
					tetherCore.Width1 = tcw1
					lastTetherCoreWidth1 = tcw1
				end
				local tcTexSpeed = 3 + 9 * lock
				if math.abs(tcTexSpeed - lastTetherCoreTexSpeed) > 0.05 then
					tetherCore.TextureSpeed = tcTexSpeed
					lastTetherCoreTexSpeed = tcTexSpeed
				end
				local tcTrans = getFlatTrans(0.1 + flicker)
				if tcTrans ~= lastTetherCoreTrans then
					tetherCore.Transparency = tcTrans
					lastTetherCoreTrans = tcTrans
				end
				tetherCore.CurveSize0 = curve0
				tetherCore.CurveSize1 = curve1
				local tagProg = math.floor(prog * 200 + 0.5)
				if tagProg ~= lastTagProg then
					tagFill.Size = UDim2.fromScale(prog, 1)
					lastTagProg = tagProg
				end
				if color ~= lastTagColor then
					tagFill.BackgroundColor3 = color
					tagLabel.TextColor3 = palette.tagText
					lastTagColor = color
				end
				local name = best.def.name
				if name ~= lastTagName then
					tagLabel.Text = name
					lastTagName = name
				end
			end
		end
	end
	if nozzleLight then
		local lightOn = active or flashT > 0
		if lightOn ~= lastLightOn then
			nozzleLight.Enabled = lightOn
			lastLightOn = lightOn
		end
		if lightOn then
			local lightColor = if flashT > 0 then WHITE else color
			if lightColor ~= lastLightColor then
				nozzleLight.Color = lightColor
				lastLightColor = lightColor
			end
			if styleDue then
				local b = (if active then 2.5 + 2 * lock else 0) + flashT / FLASH_TIME * 6
				if math.abs(b - lastLightBrightness) > 0.05 then
					nozzleLight.Brightness = b
					lastLightBrightness = b
				end
			end
		end
	end
	debug.profileend()
	return active
end

return BeamController
