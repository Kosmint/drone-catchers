--!strict
-- CreatureSimClient: simulates and renders the run's creatures from the shared
-- deterministic spawn plan. Behaviours: Drifter, Skittish (darts away from a
-- fast-approaching drone, like a fish), Swarm (schools; members orbit a moving
-- centre), Hidden (revealed by scanner), Phaser (deterministic phase rhythm +
-- shimmer tell + nearby teleport), Heavy (slow, sagging, heavier wobble), and
-- Mimic (disguised as a small cloud with wiggle tells; reveals, pops "!" and
-- bolts on beam touch or close approach, then turns Skittish), Aggressive
-- (telegraphs then chases), Burrower (hides in a puffy cloud bank, peeks, then
-- emerges), and Caller (sings an expanding ring that gathers nearby same-kind
-- creatures), and Conditional (only during a sky event, Shared/EventSpawns: meteor riders
-- pop in during a meteor shower by the hazard clock, surf on a glowing pebble with an ember
-- trail and fly away when the shower ends).
-- Secret (Stage 11 #602, Shared/SecretSpawns): the server's once-per-run roll arrives in the launch
-- reply; on a hit the secret is in its zone from the deploy, like an active plan spawn, but in no
-- zone queue (its catch refills nothing, the server does the same).
-- Epic creatures blink away while being pulled (Shared/EpicBlink, Balance.epicBlink).
-- Packs (Stage 8 #285, Config/Packs + Shared/PackRules): a pack member's ROLE replaces its own
-- behaviour while the pack holds together: guards orbit the giant and chase a close drone,
-- followers trail the leader and scatter when it is caught, scouts watch around the escorted
-- creature (seen = the whole group flees), ambushers hide by the bait until the trap springs
-- (a scanner of revealScannerLevel shows them), symbiotes are tethered and must be caught
-- within the pairing window or the other one gets enraged. Reactions: PackRules.onCatch.
-- Once a pack breaks up its members drift like Drifters.
-- Models are pooled per creature id and only exist near the camera.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Creatures = require(Shared.Config.Creatures)
local CreatureLook = require(ReplicatedStorage.Shared.CreatureLook)
local CreatureIdleRunner = require(script.Parent.CreatureIdleRunner)
local Rarities = require(Shared.Config.Rarities)
local SkyArt = require(Shared.Config.SkyArt)
local SpawnGen = require(Shared.SpawnGen)
local SpawnWindow = require(Shared.SpawnWindow)
local EventSpawns = require(Shared.EventSpawns)
local RiftSpawns = require(Shared.RiftSpawns)
local SecretSpawns = require(Shared.SecretSpawns)
local EpicBlink = require(Shared.EpicBlink)
local FleeMotion = require(Shared.FleeMotion)
local PhaserRhythm = require(Shared.PhaserRhythm)
local Mood = require(Shared.Mood)
local Quality = require(Shared.Quality)
local CatchEvents = require(script.Parent.CatchEvents)
local HazardClient = require(script.Parent.HazardClient)
local AudioController = require(script.Parent.AudioController)
local ModifierFx = require(script.Parent.ModifierFx)
local DataController = require(script.Parent.DataController)
local Packs = require(Shared.Config.Packs)
local PackRules = require(Shared.PackRules)

local F = Balance.flight
local S = Balance.spawns
local EB = Balance.epicBlink
local ORIGIN = F.origin
local TWO_PI = math.pi * 2

local CreatureSimClient = {}

export type Live = {
	spawn: SpawnGen.Spawn,
	def: Creatures.Creature,
	rarity: Rarities.Rarity,
	zoneFrom: number,
	zoneTo: number,
	x: number,
	y: number,
	vx: number, -- wander drift
	dartX: number, -- pack / enraged escape velocity (decays)
	dartY: number,
	flee: FleeMotion.Flee?, -- Skittish flee in progress (#431)
	fleeCool: number, -- seconds before it can flee again
	fleeScale: number, -- body squash/stretch of the flee (1 = none)
	fleeTrailOn: boolean, -- the flee trail is showing
	ph: number,
	facing: number, -- 1 right, -1 left
	yaw: number, -- smoothed render yaw
	pitch: number, -- smoothed nose up/down
	px: number, -- previous position (for the real velocity)
	py: number,
	svx: number, -- smoothed velocity
	svy: number,
	progress: number, -- beam pull 0..1
	beamed: boolean, -- in the beam this frame
	pending: boolean, -- catch request in flight
	caught: boolean,
	intake: number, -- 0..1 intake animation after a confirmed catch
	intakeFrom: Vector2,
	catchInfo: CatchEvents.CatchInfo?, -- set on a confirmed catch; Landed fires with it
	revealed: boolean, -- false = a Hidden creature the scanner hasn't found (not drawn, not beamable)
	blink: EpicBlink.BlinkPlan?, -- Epic only: deterministic blink plan
	blinksDone: number,
	regrab: number, -- seconds left before the beam can grab it again after a blink
	vanish: number, -- seconds left of the shrink-out before it jumps
	appear: number, -- 0..1 pop-in after the jump (1 = normal)
	blinkToX: number,
	blinkToY: number,
	phaser: PhaserRhythm.Schedule?, -- Phaser only: deterministic phase schedule
	phaserTime: number,
	phaserJump: number,
	phaserState: PhaserRhythm.PhaseState,
	phaserAlpha: number,
	phaserTargetable: boolean,
	phaserTell: number,
	mimicState: string, -- "" (non-mimic) | "disguised" | "bolting" | "skittish"
	mimicBolt: number, -- seconds left of fast escape after reveal
	mimicBoltX: number,
	mimicBoltY: number,
	mimicWiggleNext: number, -- seconds until next disguised wiggle tell
	mimicWiggleLeft: number, -- seconds left of current wiggle tell
	mimicWiggleCount: number,
	mimicRevealPop: number, -- 0..1 reveal pop-in animation
	aggroState: string, -- "" (non-aggressive) | "idle" | "telegraph" | "chase" | "backoff"
	aggroTimer: number, -- seconds left in telegraph / chase / backoff
	aggroDirX: number, -- normalized chase/backoff heading
	aggroDirY: number,
	aggroGlow: number, -- 0..1 red telegraph/chase glow intensity
	appliedAggroGlow: number, -- last glow written to model parts
	burrowHomeX: number, -- Burrower cloud bank home position
	burrowHomeY: number,
	burrowTime: number, -- elapsed cycle time
	burrowHiddenDur: number,
	burrowShownDur: number,
	burrowState: string, -- "" (non-burrower) | "hidden" | "peek" | "shown"
	burrowTargetable: boolean,
	burrowAlpha: number,
	burrowPeekU: number, -- 0..1 progress inside peek tell
	callNext: number, -- seconds until next Caller song
	callSingLeft: number, -- seconds left in current song (>0 = singing)
	callCount: number, -- deterministic counter for next song interval
	callGatherLeft: number, -- seconds left drifting toward a Caller
	callTarget: Live?, -- the Caller this creature is gathering toward (followed while it sings/wanders)
	embers: ParticleEmitter?, -- Conditional rider: pebble ember trail (pooled model)
	emberLight: PointLight?,
	emberBrightness: number, -- last Brightness written to EmberGlow
	leaveAt: number?, -- Conditional (#142): hazard clock time it flies away (nil = normal spawn)
	role: string, -- pack role (#285, Config/Packs); "" = not in a pack
	pack: PackLive?,
	packIdx: number, -- 1-based index among the pack's members still in formation (this frame)
	packFree: boolean, -- the pack broke up: drifts on its own
	packChase: boolean, -- guard chasing the drone
	packConcealed: boolean, -- ambusher hidden by the bait (not drawn, not beamable, not listed)
	packFlee: number, -- seconds left of fleeing from the drone
	packFleeSpeed: number,
	packTimer: number, -- ambusher rush time left / enraged symbiote break-free cooldown
	ghostLeft: number, -- Studio DevHooks.ShowRider: seconds until the visual-only rider is removed (0 = real creature)
	leaving: number, -- seconds left of the fly-away after the server refused it for good (0 = not leaving)
	scale: number,
	baseRadius: number, -- unscaled X/Y radius of the model (studs, for beam body-contact #604)
	appliedScale: number, -- last scale written via Model:ScaleTo
	appliedAlpha: number, -- last fade alpha written to model parts
	appliedDisguise: boolean, -- true when model currently shows Mimic cloud disguise
	lightBrightness: number, -- last Brightness written to RarityGlow
	modifierCleanup: (() -> ())?, -- active ModifierFx cleanup during catch intake
	model: Model?,
	root: BasePart?,
	light: PointLight?,
	done: boolean,
}

type Group = { cx: number, cy: number, vx: number, ph: number, members: number }
type PackLive = {
	def: Packs.PackDef,
	state: PackRules.PackState,
	core: Live?,
	members: { Live }, -- everyone but the core, in slot order
	alive: number, -- members still in formation (this frame)
	cx: number, -- the core's position (kept after it is caught: members scatter from there)
	cy: number,
	phase: number, -- formation angle offset (from the core's spawn phase)
	orbit: { [string]: number }, -- orbitOffset params for this pack's formation
	fleeLeft: number, -- Escort: seconds left of the flight after a scout saw the drone
	spotCooldown: number, -- Escort: seconds before scouts can spot again after regrouping
	enraged: boolean, -- Symbiotes: the pairing window ran out
	pairedFx: boolean,
	alertAt: number, -- packClock of the last "!" (one alert per pack at a time, not one per guard)
}
type PartVisual = { part: BasePart, baseColor: Color3, baseTrans: number, disguiseColor: Color3 }
type ModelMeta = {
	parts: { PartVisual },
	highlight: Highlight?,
	baseOutlineColor: Color3,
	baseOutlineTrans: number,
	baseRadius: number,
}

local live: { Live } = {}
local ghostCount = 0 -- visual-only Studio riders (DevHooks.ShowRider) currently in `live`
local lastDroneX = 0
local lastDroneY = 0
local groups: { [number]: Group } = {}
local zoneQueues: { [string]: { queue: { SpawnGen.Spawn }, nextIndex: number, from: number, to: number } } = {}
local pools: { [string]: { Model } } = {}
local modelMeta: { [Model]: ModelMeta } = {}
local folder: Folder? = nil
local packs: { [number]: PackLive } = {}
local packClock = 0 -- run clock for pack formations and the symbiote pairing window
local scannerLevel = 1 -- the drone's Scanner upgrade level (ambushers show at revealScannerLevel)
local concealedCount = 0 -- live ambushers currently concealed (list() filters them)
local tethers: { Tether } = {}

local VIEW_X = 75 -- studs from camera centre where models exist
local VIEW_Y = 48
local CAM_PITCH = CFrame.Angles(math.rad(10), 0, 0)
-- heading: model faces +X; turning to -X goes through -pi/2 (facing the camera)
local YAW_RIGHT = math.rad(-12) -- slight 3/4 turn toward the camera
local YAW_LEFT = -math.pi + math.rad(12)
local MAX_PITCH = math.rad(55)
local HIDDEN = CFrame.new(0, -10000, 0)
local CREATURE_Z_BEHIND = 5 -- studs behind the flight plane so the drone and beam always draw in front (#604)
local BURROW_BANK_EXTRA_Z = 0.6 -- behind the creature so it peeks in front
local TETHER_EXTRA_Z = 0.4 -- behind the creature so the bond doesn't clip through it
local CAM_K_EPS = 0.01 -- only rescale models when perspective factor k changes by > 1 %
local MAX_SCALE = 1.3 -- cap so rift creatures never dwarf or hide the drone (#604)
local DEFAULT_BASE_RADIUS = 2.85 -- fallback half-size (~5.7 stud template) before a model is acquired
local MIN_BASE_RADIUS = 1.5
local MAX_BASE_RADIUS = 4.5
local INTAKE_TIME = 0.45 -- seconds from confirmed catch to swallowed
local FLASH_TIME = 0.22
local LEAVE_TIME = 0.6 -- fly-away + shrink-out after a final server refusal
local LEAVE_SPEED = 14
local SCALE_EPS = 0.01 -- minimum scale delta before calling Model:ScaleTo
local ALPHA_EPS = 0.02 -- minimum fade alpha delta before updating part transparencies
local LIGHT_EPS = 0.05 -- minimum brightness delta before updating RarityGlow
local WHITE = Color3.new(1, 1, 1)
local CLOUD_BODY = Color3.fromRGB(244, 247, 252)
local CLOUD_FIN = Color3.fromRGB(224, 232, 244)
local CLOUD_BELLY = Color3.fromRGB(252, 253, 255)
local CLOUD_OUTLINE = Color3.fromRGB(165, 178, 198)
local CLOUD_OUTLINE_TRANS = 0.55
local MIMIC_REVEAL_RADIUS = 8
local MIMIC_BOLT_TIME = 1.5
local MIMIC_BOLT_SPEED = 27
local MIMIC_REGRAB_DELAY = 0.2
local MIMIC_WIGGLE_TIME = 0.34
local MIMIC_DISGUISE_SCALE = 0.86
local MIMIC_REVEAL_POP_TIME = 0.28
local AGGRO_RADIUS = 14
local AGGRO_GIVEUP_RADIUS = 30
local AGGRO_TELEGRAPH_TIME = 0.6
local AGGRO_CHASE_TIME = 6
local AGGRO_CHASE_SPEED = 30 -- drone top speed is 43
local AGGRO_TURN_RATE = 2.6 -- rad/s turn-rate limit (dodgeable)
local AGGRO_HIT_RADIUS = 2.5
local AGGRO_COOLDOWN = 2
local AGGRO_BACKOFF_SPEED = 14
local AGGRO_GLOW_EPS = 0.04
local AGGRO_GLOW_COLOR = Color3.fromRGB(255, 72, 64)
local AGGRO_ALERT_COLOR = Color3.fromRGB(255, 92, 82)
local ALERT_GOLD_STROKE = Color3.fromRGB(255, 224, 96)
local ALERT_GOLD_TEXT = Color3.fromRGB(255, 232, 110)
local BURROW_PEEK_TIME = 0.5
local BURROW_SHOW_Y = 2.6
local BURROW_PEEK_Y0 = -0.5
local BURROW_PEEK_Y1 = 1.1
local BURROW_HIDE_Y = -1.0
-- the bank is a flat demo-style cloud card (same art as the sky's clouds), warm Sunset tint,
-- a little BEHIND the flight plane so it never covers the drone; the creature peeks in front of it
local BURROW_BANK_TINT = Color3.fromRGB(255, 226, 212)
local BURROW_BANK_WIDTH = 9 -- studs (readable on a phone)
local BURROW_BANK_LIFT = 0.4 -- card centre above the burrow home
local MAX_BURROW_BANKS = 12
local CALL_SING_TIME = 1.0
local CALL_ATTRACT_RADIUS = 25
local CALL_GATHER_TIME = 3.0
local CALL_GATHER_SPEED = 6
local CALL_STOP_DIST = 3.5
local CALL_DRONE_AVOID_RADIUS = 7.5
local CALL_DRONE_PUSH_RADIUS = 5.0
local CALL_AUDIO_RADIUS = 50
-- Conditional meteor riders (#142): surf on a glowing pebble, meteor colours (MeteorHazard)
local SURF_SPEED = 7 -- studs/s horizontal glide
local SURF_WAVE = 3.2 -- studs/s vertical wave
local EMBER_LIGHT = 1.6 -- EmberGlow brightness at full alpha
local EMBER_ORANGE = Color3.fromRGB(255, 132, 42)
local EMBER_HALO = Color3.fromRGB(255, 212, 74)
local EMBER_SEQ = ColorSequence.new({
	ColorSequenceKeypoint.new(0, EMBER_HALO),
	ColorSequenceKeypoint.new(0.5, EMBER_ORANGE),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 92, 38)),
})
-- server refusals that can never turn into a catch: let the creature go for good
-- (destroyed = hull 0; returning = catch after Recall, sent once #140's server change is merged)
-- (late = a sky-event creature reported after its event ended, #142)
-- packs (#285)
local PACK_SEEK_RATE = 3 -- 1/s: how fast a member closes on its formation slot
local PACK_SEEK_MAX = 18 -- studs/s cap when far from the slot (lured guards come back at this)
local GUARD_CHASE_SPEED = 16 -- drone top speed is 43: guards are a nuisance, not a wall
local GUARD_LEASH = 26 -- guards give up the chase this far from the giant (lure them away!)
local GUARD_GIVEUP = 2.2 -- x aggroRadius: drone this far from a chasing guard -> it goes back
local LEADER_FLEE_TIME = 3
local ESCORT_FLEE_TIME = 2.5
local ESCORT_SPOT_COOLDOWN = 2
local SCOUT_ORBIT_SPEED = 0.25
local LURK_RADIUS = 5 -- ambushers lurk this close to the bait
local AMBUSH_RUSH_TIME = 1.6
local AMBUSH_RUSH_SPEED = 22
local DISPERSE_SPEED = 10
local ENRAGED_RADIUS = 14
local ENRAGED_DART_SPEED = 24
local ENRAGED_BREAK_COOLDOWN = 1.6
local MAX_TETHERS = 4
local TETHER_WIDTH = 0.35 -- bright core of the symbiote bond (pulses 0.3..0.4)
local TETHER_GLOW_WIDTH = 1.1 -- soft halo around it
local TETHER_SLOW_PULSE = 2.2 -- rad/s while both symbiotes live
local TETHER_FAST_PULSE = 14 -- rad/s during the pairing window (catch the survivor now!)
local GIANT_SCALE = 1.5 -- Guarded Giant core drawn bigger than its guards (visual only)
local GIANT_ORBIT_PAD = 1.5 -- guards orbit a bit wider so they ring the bigger giant

local FINAL_REJECT =
	{ inactive = true, gone = true, norun = true, bad = true, destroyed = true, returning = true, late = true }
-- "unreachable": the zone isn't reachable *yet* (Shared/RunBounds) -> wait before the beam re-grabs
local UNREACHABLE_REGRAB_DELAY = 2

-- intake flash: one part per run (light + sparkles), reused for every catch
local flash: BasePart? = nil
local flashLight: PointLight? = nil
local flashEmitter: ParticleEmitter? = nil
local flashLeft = 0

-- blink / phase / alert effects: pooled per run, reused across creatures
type BlinkFx = { part: BasePart, light: PointLight, emitter: ParticleEmitter, left: number }
type Tether = { a0: Attachment, a1: Attachment, core: Beam, glow: Beam, color: Color3?, on: boolean }
type PhaseRing = { part: BasePart, bb: BillboardGui, stroke: UIStroke }
type AlertFx = {
	part: BasePart,
	bb: BillboardGui,
	bg: Frame,
	stroke: UIStroke,
	label: TextLabel,
	x: number,
	y: number,
	left: number,
}
type BurrowBank = {
	part: BasePart,
	gui: SurfaceGui,
	img: ImageLabel,
	artIndex: number, -- SkyArt.clouds index currently shown
	alpha: number, -- ImageTransparency currently written
	scaleK: number, -- perspective factor k last applied to part.Size
	active: boolean,
}
local blinkFx: { BlinkFx } = {}
local phaseFx: { BlinkFx } = {}
local phaseRings: { PhaseRing } = {}
local callRings: { PhaseRing } = {}
local alertFx: { AlertFx } = {}
local burrowBanks: { BurrowBank } = {}
local nextAlertFx = 1
local BLINK_FX_TIME = 0.3
local MAX_PHASE_RINGS = 4
local MAX_CALL_RINGS = 4 -- Callers have their own pool (2 rings per song) so they never take Phaser rings
local MAX_ALERT_FX = 3
local ALERT_FX_TIME = 0.7
local runSeed = 0
local eventPlan: EventSpawns.Plan = { list = {}, byId = {} } -- this run's sky-event spawns
local eventNext = 1 -- first eventPlan.list entry not activated yet (sorted by appearAt)
-- rift (#505): its spawns as event-style entries on the run clock; the normal sky's creatures
-- wait in `riftStash` (not drawn, not updated, not beamable) until the rift closes
local riftPlan: { EventSpawns.EventSpawn } = {}
local riftNext = 1
local riftStash: { Live }? = nil
local RIFT_BAND_PAD = 4 -- studs above / below the spawn band the rift creatures may wander
local viewCamX, viewCamY = 0, 0 -- camera centre this frame (flight coords), set in update()
local camPos = Vector3.new(ORIGIN.X, ORIGIN.Y, ORIGIN.Z + 98)
local camDz = 98
local camK = 1 -- exact (dz + CREATURE_Z_BEHIND) / dz for this frame
local camScaleK = 1 -- stepped copy of camK (updated when k shifts by > CAM_K_EPS)
local camValid = false
local predatorMoodOn = false

local function updateCameraPlane()
	local cam = workspace.CurrentCamera
	if not cam then
		camValid = false
		camK = 1
		camScaleK = 1
		return
	end
	local pos = cam.CFrame.Position
	local dz = pos.Z - ORIGIN.Z
	if dz > 1 then
		camPos = pos
		camDz = dz
		camK = (dz + CREATURE_Z_BEHIND) / dz
		if not camValid or math.abs(camK - camScaleK) / camScaleK > CAM_K_EPS then
			camScaleK = camK
		end
		camValid = true
	else
		camValid = false
		camK = 1
		camScaleK = 1
	end
end

-- Project flight-plane point (x, y) onto the camera ray behind ORIGIN.Z so perspective draws it
-- at the exact same screen pixel as (x, y, ORIGIN.Z) while keeping it behind the drone (#604).
local function behindPlane(x: number, y: number, extraZ: number?): Vector3
	local off = if extraZ then CREATURE_Z_BEHIND + extraZ else CREATURE_Z_BEHIND
	if not camValid then
		return Vector3.new(ORIGIN.X + x, ORIGIN.Y + y, ORIGIN.Z - off)
	end
	local k = if extraZ then (camDz + off) / camDz else camK
	local px = ORIGIN.X + x
	local py = ORIGIN.Y + y
	return Vector3.new(camPos.X + (px - camPos.X) * k, camPos.Y + (py - camPos.Y) * k, ORIGIN.Z - off)
end

----------------------------------------------------------------------------
-- models (pooled)
----------------------------------------------------------------------------
local TINT_PARTS = { Body = true, Rear = true, Tuft1 = true, Tuft2 = true, Tuft3 = true, Tuft4 = true }
local FIN_PARTS = { Fin = true, TailTop = true, TailBot = true }

local function buildModel(def: Creatures.Creature, rarity: Rarities.Rarity, scale: number): Model
	local tpl = ReplicatedStorage.Assets.Creatures:FindFirstChild(def.id)
		or ReplicatedStorage.Assets.Creatures:FindFirstChild("Placeholder")
	assert(tpl and tpl:IsA("Model"), "[CreatureSimClient] missing creature template")
	local m = tpl:Clone()
	m.Name = def.id
	CreatureLook.apply(m, 1) -- wild creatures are always stage 1
	if tpl.Name == "Placeholder" then
		-- greybox tint (final models arrive in Stage 6)
		local fin = def.color:Lerp(Color3.new(0, 0, 0), 0.25)
		for _, p in m:GetDescendants() do
			if p:IsA("BasePart") then
				if TINT_PARTS[p.Name] then
					p.Color = def.color
				elseif FIN_PARTS[p.Name] then
					p.Color = fin
					p.Transparency = 0.1
				elseif p.Name == "Belly" then
					p.Color = def.color:Lerp(Color3.new(1, 1, 1), 0.5)
				end
			end
		end
		local hl = m:FindFirstChildOfClass("Highlight")
		if hl then
			hl.OutlineColor = def.color:Lerp(Color3.new(0, 0, 0), 0.45)
		end
	end
	if def.condition then
		-- sky-event rider (#142): it surfs a glowing meteor pebble that leaves an ember trail.
		-- A model that carries its own `Pebble` part (the Blender models) keeps it; only the glow
		-- and the trail are added to it. Older models get a generated ball, as before.
		local own = m:FindFirstChild("Pebble")
		local pebble: BasePart
		if own and own:IsA("BasePart") then
			pebble = own
			-- same flags as the generated ball (the template part is welded to Root like every part)
			own.CanCollide, own.CanQuery, own.CanTouch, own.CastShadow = false, false, false, false
			own.Massless = true
			own.Anchored = false
		else
			local root0 = m.PrimaryPart :: BasePart
			local ext = m:GetExtentsSize()
			local ball = Instance.new("Part")
			ball.Name = "Pebble"
			ball.Shape = Enum.PartType.Ball
			ball.Material = Enum.Material.Neon
			ball.Color = EMBER_HALO:Lerp(EMBER_ORANGE, 0.35)
			ball.Size = Vector3.new(ext.X * 0.7, ext.Y * 0.32, ext.Z * 0.7)
			ball.CanCollide, ball.CanQuery, ball.CanTouch, ball.CastShadow = false, false, false, false
			ball.Massless = true
			ball.Anchored = false
			ball.CFrame = root0.CFrame * CFrame.new(0, -ext.Y * 0.5, 0)
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = root0
			weld.Part1 = ball
			weld.Parent = ball
			pebble = ball
		end
		local oldGlow = pebble:FindFirstChild("EmberGlow")
		if oldGlow then
			oldGlow:Destroy()
		end
		local glow = Instance.new("PointLight")
		glow.Name = "EmberGlow"
		glow.Color = EMBER_ORANGE
		glow.Range = 12
		glow.Brightness = EMBER_LIGHT
		glow.Shadows = false
		glow.Parent = pebble
		-- world-space particles: they stay behind as the rider moves = a trail
		local oldEmbers = pebble:FindFirstChild("Embers")
		if oldEmbers then
			oldEmbers:Destroy()
		end
		local embers = Instance.new("ParticleEmitter")
		embers.Name = "Embers"
		embers.Rate = 22
		embers.Lifetime = NumberRange.new(0.45, 0.8)
		embers.Speed = NumberRange.new(0.5, 2)
		embers.SpreadAngle = Vector2.new(40, 40)
		embers.Acceleration = Vector3.new(0, -3, 0)
		embers.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 0) })
		embers.Transparency =
			NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(1, 1) })
		embers.Color = EMBER_SEQ
		embers.LightEmission = 1
		embers.LockedToPart = false
		embers.Parent = pebble
		if pebble ~= own then
			pebble.Parent = m
		end
	end
	local baseScale = math.max(1e-3, m:GetScale())
	local baseExt = m:GetExtentsSize()
	local baseRadius = math.clamp(math.max(baseExt.X, baseExt.Y) * 0.5 / baseScale, MIN_BASE_RADIUS, MAX_BASE_RADIUS)
	m:ScaleTo(scale)
	local root = m.PrimaryPart :: BasePart
	if rarity.rank >= 2 then
		-- rarity glow (Uncommon+): soft light in the rarity colour
		local light = Instance.new("PointLight")
		light.Name = "RarityGlow"
		light.Color = rarity.color
		light.Range = 6 + rarity.rank * 2
		light.Brightness = 0.6 + rarity.rank * 0.35
		light.Shadows = false
		light.Parent = root
		local hl = m:FindFirstChildOfClass("Highlight")
		if hl and rarity.rank >= 3 then
			hl.OutlineColor = rarity.color
			hl.OutlineTransparency = 0.25
		end
	end
	local parts: { PartVisual } = {}
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then
			local disguiseColor = CLOUD_BODY
			if FIN_PARTS[p.Name] then
				disguiseColor = CLOUD_FIN
			elseif p.Name == "Belly" then
				disguiseColor = CLOUD_BELLY
			end
			table.insert(parts, {
				part = p,
				baseColor = p.Color,
				baseTrans = p.Transparency,
				disguiseColor = disguiseColor,
			})
		end
	end
	local modelHl = m:FindFirstChildOfClass("Highlight")
	modelMeta[m] = {
		parts = parts,
		highlight = modelHl,
		baseOutlineColor = if modelHl then modelHl.OutlineColor else Color3.new(0, 0, 0),
		baseOutlineTrans = if modelHl then modelHl.OutlineTransparency else 0,
		baseRadius = baseRadius,
	}
	return m
end

local function applyDisguise(l: Live, disguised: boolean)
	local m = l.model
	if not m then
		return
	end
	local meta = modelMeta[m]
	if not meta then
		return
	end
	for _, pv in meta.parts do
		pv.part.Color = if disguised then pv.disguiseColor else pv.baseColor
	end
	local hl = meta.highlight
	if hl then
		hl.OutlineColor = if disguised then CLOUD_OUTLINE else meta.baseOutlineColor
		hl.OutlineTransparency = if disguised then CLOUD_OUTLINE_TRANS else meta.baseOutlineTrans
	end
	if l.light then
		if disguised then
			l.light.Brightness = 0
			l.light.Enabled = false
			l.lightBrightness = 0
		else
			l.light.Enabled = Quality.allowOptionalLights()
			l.lightBrightness = -1
		end
	end
	l.appliedDisguise = disguised
end

local function applyAlpha(l: Live, alpha: number)
	local m = l.model
	if not m then
		return
	end
	local meta = modelMeta[m]
	if not meta then
		return
	end
	local clamped = math.clamp(alpha, 0, 1)
	for _, pv in meta.parts do
		pv.part.Transparency = pv.baseTrans + (1 - pv.baseTrans) * (1 - clamped)
	end
	local hl = meta.highlight
	if hl then
		local baseTrans = if l.appliedDisguise then CLOUD_OUTLINE_TRANS else meta.baseOutlineTrans
		hl.OutlineTransparency = baseTrans + (1 - baseTrans) * (1 - clamped)
	end
	l.appliedAlpha = clamped
end

local function applyAggroGlow(l: Live, glow: number)
	local m = l.model
	if not m then
		return
	end
	local meta = modelMeta[m]
	if not meta then
		return
	end
	local clamped = math.clamp(glow, 0, 1)
	for _, pv in meta.parts do
		if clamped <= 0 then
			pv.part.Color = pv.baseColor
		else
			local isEye = string.find(pv.part.Name, "Eye") ~= nil
			pv.part.Color = pv.baseColor:Lerp(AGGRO_GLOW_COLOR, if isEye then clamped else clamped * 0.55)
		end
	end
	local hl = meta.highlight
	if hl then
		if clamped <= 0 then
			hl.OutlineColor = meta.baseOutlineColor
			hl.OutlineTransparency = meta.baseOutlineTrans
		else
			hl.OutlineColor = meta.baseOutlineColor:Lerp(AGGRO_GLOW_COLOR, clamped)
			hl.OutlineTransparency = meta.baseOutlineTrans * (1 - clamped)
		end
	end
	if l.light then
		l.light.Color = if clamped <= 0 then l.rarity.color else l.rarity.color:Lerp(AGGRO_GLOW_COLOR, clamped)
	end
	l.appliedAggroGlow = clamped
end

local function clearModifierFx(l: Live)
	local cleanup = l.modifierCleanup
	if cleanup then
		l.modifierCleanup = nil
		cleanup()
	end
end

local function acquire(l: Live)
	local pool = pools[l.def.id]
	local pooled: Model? = if pool and #pool > 0 then table.remove(pool) else nil
	local initScale = l.scale * camScaleK
	local m: Model = if pooled then pooled else buildModel(l.def, l.rarity, initScale)
	if pooled and math.abs(pooled:GetScale() - initScale) > 1e-3 then
		pooled:ScaleTo(initScale) -- a Guarded Giant core and a plain creature of the same kind share the pool
	end
	m.Parent = folder
	CreatureIdleRunner.attach(m, l.spawn.id)
	l.model = m
	l.root = m.PrimaryPart
	l.light = (m.PrimaryPart :: BasePart):FindFirstChild("RarityGlow") :: PointLight?
	local pebble = m:FindFirstChild("Pebble")
	local meta = modelMeta[m]
	if meta then
		l.baseRadius = meta.baseRadius
		if meta.highlight then
			meta.highlight.Enabled = false -- enabled by the per-frame Highlight budget in update()
		end
	end
	l.embers = if pebble then pebble:FindFirstChild("Embers") :: ParticleEmitter? else nil
	if l.embers then
		l.embers.Rate = Quality.particleRate(22)
	end
	l.emberLight = if pebble then pebble:FindFirstChild("EmberGlow") :: PointLight? else nil
	if l.emberLight then
		l.emberLight.Enabled = Quality.allowOptionalLights()
	end
	l.emberBrightness = -1
	l.appliedScale = initScale
	l.appliedAlpha = 1
	l.appliedDisguise = false
	l.appliedAggroGlow = 0
	l.lightBrightness = -1
	local initAlpha = l.phaserAlpha * l.burrowAlpha
	if l.mimicState == "disguised" then
		applyDisguise(l, true)
	elseif l.light then
		l.light.Enabled = Quality.allowOptionalLights() and initAlpha > 0.02
	end
	if l.aggroGlow > 0 then
		applyAggroGlow(l, l.aggroGlow)
	end
	if initAlpha < 1 then
		applyAlpha(l, initAlpha)
	end
	local catchInfo = l.catchInfo
	if l.caught and catchInfo and catchInfo.modifiers[1] and not l.modifierCleanup then
		l.modifierCleanup = ModifierFx.apply(m, catchInfo.modifiers[1])
	end
end

-- short glowing trail while a Skittish creature flees (#431); built once per pooled model
local function setFleeTrail(l: Live, on: boolean)
	if l.fleeTrailOn == on then
		return -- nothing to change (no lookups every frame)
	end
	l.fleeTrailOn = on
	local root = l.root
	if not root then
		return
	end
	local trail = root:FindFirstChild("FleeTrail") :: Trail?
	if not trail then
		if not on then
			return
		end
		local h = math.max(0.4, root.Size.Y * 0.3)
		local a0 = Instance.new("Attachment")
		a0.Name = "FleeTrailTop"
		a0.Position = Vector3.new(0, h, 0)
		a0.Parent = root
		local a1 = Instance.new("Attachment")
		a1.Name = "FleeTrailBottom"
		a1.Position = Vector3.new(0, -h, 0)
		a1.Parent = root
		local t = Instance.new("Trail")
		t.Name = "FleeTrail"
		t.Attachment0 = a0
		t.Attachment1 = a1
		t.Lifetime = 0.22
		t.MinLength = 0.05
		t.FaceCamera = true
		t.LightEmission = 0.5
		t.Transparency = NumberSequence.new(0.45, 1)
		t.WidthScale = NumberSequence.new(1, 0)
		t.Enabled = false
		t.Parent = root
		trail = t
	end
	local tr = trail :: Trail
	if on then
		tr.Color = ColorSequence.new(l.rarity.color) -- once per switch-on (pooled models are shared)
	end
	tr.Enabled = on
	if not on then
		tr:Clear()
	end
end

local function release(l: Live)
	local m = l.model
	if not m then
		clearModifierFx(l)
		return
	end
	clearModifierFx(l)
	CreatureIdleRunner.detach(m)
	-- a flee keeps going off screen (only the trail goes); the scale is restored below
	setFleeTrail(l, false)
	if l.root then
		l.root.CFrame = HIDDEN
	end
	if math.abs(l.appliedScale - l.scale) > 1e-3 then
		m:ScaleTo(l.scale)
	end -- undo intake / blink / leave shrink
	l.appliedScale = l.scale
	if l.appliedDisguise then
		applyDisguise(l, false)
	end
	if l.appliedAggroGlow > 0 then
		applyAggroGlow(l, 0)
	end
	if l.appliedAlpha < 1 then
		applyAlpha(l, 1)
	end
	local meta = modelMeta[m]
	if meta and meta.highlight then
		meta.highlight.Enabled = false
	end
	if l.light then
		l.light.Enabled = false
	end
	if l.embers then
		l.embers.Enabled = true
		l.embers:Clear()
	end
	if l.emberLight then
		l.emberLight.Brightness = EMBER_LIGHT
	end
	m.Parent = nil
	pools[l.def.id] = pools[l.def.id] or {}
	table.insert(pools[l.def.id], m)
	l.model, l.root, l.light = nil, nil, nil
	l.embers, l.emberLight = nil, nil
end

----------------------------------------------------------------------------
-- spawning
----------------------------------------------------------------------------
local function scaleFor(r: Rarities.Rarity): number
	return math.min(MAX_SCALE, 0.72 + (r.rank - 1) * 0.06) -- placeholder ~5.7 studs (≈ drone size); rarer = slightly bigger
end

local function sampleBurrow(hiddenDur: number, shownDur: number, t: number): (string, number)
	local period = hiddenDur + BURROW_PEEK_TIME + shownDur
	local localT = t % period
	if localT < hiddenDur then
		return "hidden", 0
	elseif localT < hiddenDur + BURROW_PEEK_TIME then
		return "peek", math.clamp((localT - hiddenDur) / BURROW_PEEK_TIME, 0, 1)
	else
		return "shown", 0
	end
end

-- packs (#285) -------------------------------------------------------------
local function inFormation(m: Live): boolean
	return not m.caught and not m.done and m.leaving <= 0 and not m.packFree
end

local function setConcealed(l: Live, on: boolean)
	if l.packConcealed ~= on then
		l.packConcealed = on
		concealedCount += if on then 1 else -1
	end
end

-- where a pack member wants to be right now (formation slot), relative to the pack centre
local function formationOffset(l: Live, p: PackLive): (number, number)
	local role: string = l.role
	local n = math.max(1, p.alive)
	if role == "guard" or role == "scout" or role == "ambusher" then
		return PackRules.orbitOffset(l.packIdx, n, packClock, p.orbit, p.phase)
	elseif role == "follower" then
		local core = p.core
		local hx, hy = 1, 0
		if core then
			hx, hy = core.svx, core.svy
			if hx * hx + hy * hy < 0.25 then
				hx, hy = core.facing, 0
			end
		end
		return PackRules.followOffset(l.packIdx, p.def.params, hx, hy)
	elseif role == "symbiote" then
		return PackRules.orbitOffset(1, 1, packClock, p.orbit, p.phase)
	end
	return 0, 0
end

local function joinPack(l: Live)
	local s = l.spawn
	local packNo = s.pack
	local def = if s.packKind then Packs.byId[s.packKind] else nil
	if not packNo or not def then
		l.role = "" -- unknown kind (config changed under an old plan): plain creature
		return
	end
	local p = packs[packNo]
	if not p then
		local params = def.params
		local orbit: { [string]: number } = if def.template == "Escort"
			then { orbitRadius = params.scoutDistance or 9, orbitSpeed = SCOUT_ORBIT_SPEED }
			elseif def.template == "BaitAmbush" then { orbitRadius = LURK_RADIUS, orbitSpeed = 0.35 }
			elseif def.template == "Symbiotes" then { orbitRadius = params.tether or 6, orbitSpeed = 0.5 }
			elseif def.template == "GuardedGiant" then {
				orbitRadius = (params.orbitRadius or 8) + GIANT_ORBIT_PAD,
				orbitSpeed = params.orbitSpeed or 0.6,
			}
			else params
		p = {
			def = def,
			state = PackRules.newState(),
			core = nil,
			members = {},
			alive = 0,
			cx = s.x,
			cy = s.y,
			phase = s.phase,
			orbit = orbit,
			fleeLeft = 0,
			spotCooldown = 0,
			enraged = false,
			pairedFx = false,
			alertAt = -math.huge,
		}
		packs[packNo] = p
	end
	l.pack = p
	if s.slot == 1 then
		p.core = l
		p.cx, p.cy = l.x, l.y
	else
		table.insert(p.members, l)
		p.alive += 1
		l.packIdx = p.alive
		if l.role == "ambusher" then
			-- hidden by the bait unless the scanner is strong enough to show the trap
			setConcealed(l, not PackRules.ambushVisible(scannerLevel, def.params))
		end
		local ox, oy = formationOffset(l, p)
		l.x, l.y = p.cx + ox, p.cy + oy
	end
end

-- es = the sky-event entry for a Conditional spawn (#142); nil for normal zone spawns
local function activate(s: SpawnGen.Spawn, es: EventSpawns.EventSpawn?): Live
	local def = Creatures.byId[s.creature]
	local rarity = Rarities.byId[def.rarity]
	local zq = if es then { from = es.from, to = es.to } else zoneQueues[s.zone]
	-- a pack role (#285) replaces the creature's own behaviour (no phasing, disguise, burrow...)
	local role = s.role or ""
	local beh = if role ~= "" then "Pack" else def.behavior
	local phaserSched: PhaserRhythm.Schedule? = nil
	local phaserState: PhaserRhythm.PhaseState = "visible"
	local phaserAlpha = 1
	local phaserTargetable = true
	local phaserTell = 0
	local phaserJump = 0
	if PhaserRhythm.applies(beh) then
		local sched = PhaserRhythm.schedule(runSeed, s.id)
		local first = PhaserRhythm.sample(sched, 0)
		phaserSched = sched
		phaserState = first.state
		phaserAlpha = first.alpha
		phaserTargetable = first.targetable
		phaserTell = first.tell
		phaserJump = first.jumpIndex
	end
	local mimicState = if beh == "Mimic" then "disguised" else ""
	local mimicWiggleNext = 3 + ((s.phase * 1.37) % 1) * 2 -- deterministic 3..5 s
	local aggroState = if beh == "Aggressive" then "idle" else ""
	local burrowHomeX = s.x
	local burrowHomeY = math.clamp(s.y, zq.from + 2, math.max(zq.from + 2, zq.to - 3.5))
	local burrowHiddenDur = 2.5 + ((s.phase * 1.37) % 1) * 1.0 -- deterministic 2.5..3.5 s
	local burrowShownDur = 2.0 + ((s.phase * 2.19) % 1) * 0.5 -- deterministic 2.0..2.5 s
	local burrowPeriod = burrowHiddenDur + BURROW_PEEK_TIME + burrowShownDur
	local burrowTime = ((s.phase * 0.73) % 1) * burrowPeriod
	local burrowState = ""
	local burrowTargetable = true
	local burrowAlpha = 1
	local burrowPeekU = 0
	local initY = s.y
	if beh == "Burrower" then
		local st, pu = sampleBurrow(burrowHiddenDur, burrowShownDur, burrowTime)
		burrowState = st
		burrowPeekU = pu
		burrowTargetable = st == "shown"
		if st == "hidden" then
			burrowAlpha = 0
			initY = burrowHomeY + BURROW_HIDE_Y
		elseif st == "peek" then
			burrowAlpha = 0.3 + 0.7 * pu
			initY = burrowHomeY + BURROW_PEEK_Y0 + (BURROW_PEEK_Y1 - BURROW_PEEK_Y0) * pu
		else
			burrowAlpha = 1
			initY = burrowHomeY + BURROW_SHOW_Y
		end
	end
	local callPeriod = 6 + ((s.phase * 1.73) % 1) * 3 -- deterministic 6..9 s
	local callNext = 1.5 + ((s.phase * 2.41) % 1) * (callPeriod - 1.5)
	local initFacing = if math.sin(s.phase * 3.1) >= 0 then 1 else -1
	local initVx = math.sin(s.phase * 3.1) * 3
	if beh == "Conditional" then
		initVx = initFacing * SURF_SPEED
	end
	local l: Live = {
		spawn = s,
		def = def,
		rarity = rarity,
		zoneFrom = zq.from,
		zoneTo = zq.to,
		x = s.x,
		y = initY,
		vx = initVx,
		dartX = 0,
		dartY = 0,
		flee = nil,
		fleeCool = 0,
		fleeScale = 1,
		fleeTrailOn = false,
		ph = s.phase,
		facing = initFacing,
		yaw = if initFacing >= 0 then YAW_RIGHT else YAW_LEFT,
		pitch = 0,
		px = s.x,
		py = s.y,
		svx = 0,
		svy = 0,
		progress = 0,
		beamed = false,
		pending = false,
		caught = false,
		intake = 0,
		intakeFrom = Vector2.zero,
		catchInfo = nil,
		blink = if EpicBlink.applies(rarity.id) then EpicBlink.plan(runSeed, s.id) else nil,
		blinksDone = 0,
		regrab = 0,
		vanish = 0,
		appear = 1,
		blinkToX = 0,
		blinkToY = 0,
		phaser = phaserSched,
		phaserTime = 0,
		phaserJump = phaserJump,
		phaserState = phaserState,
		phaserAlpha = phaserAlpha,
		phaserTargetable = phaserTargetable,
		phaserTell = phaserTell,
		mimicState = mimicState,
		mimicBolt = 0,
		mimicBoltX = 1,
		mimicBoltY = 0,
		mimicWiggleNext = mimicWiggleNext,
		mimicWiggleLeft = 0,
		mimicWiggleCount = 0,
		mimicRevealPop = 1,
		aggroState = aggroState,
		aggroTimer = 0,
		aggroDirX = initFacing,
		aggroDirY = 0,
		aggroGlow = 0,
		appliedAggroGlow = 0,
		burrowHomeX = burrowHomeX,
		burrowHomeY = burrowHomeY,
		burrowTime = burrowTime,
		burrowHiddenDur = burrowHiddenDur,
		burrowShownDur = burrowShownDur,
		burrowState = burrowState,
		burrowTargetable = burrowTargetable,
		burrowAlpha = burrowAlpha,
		burrowPeekU = burrowPeekU,
		callNext = callNext,
		callSingLeft = 0,
		callCount = 0,
		callGatherLeft = 0,
		callTarget = nil,
		embers = nil,
		emberLight = nil,
		emberBrightness = -1,
		leaveAt = if es then es.leaveAt else nil,
		role = role,
		pack = nil,
		packIdx = 0,
		packFree = false,
		packChase = false,
		packConcealed = false,
		packFlee = 0,
		packFleeSpeed = 0,
		packTimer = 0,
		ghostLeft = 0,
		leaving = 0,
		revealed = not (beh == "Hidden" and Balance.scanner.hideHidden),
		scale = scaleFor(rarity),
		baseRadius = DEFAULT_BASE_RADIUS,
		appliedScale = 0,
		appliedAlpha = 1,
		appliedDisguise = false,
		lightBrightness = -1,
		modifierCleanup = nil,
		model = nil,
		root = nil,
		light = nil,
		done = false,
	}
	if beh == "Swarm" then
		local g = groups[s.group]
		if not g then
			g = { cx = s.x, cy = s.y, vx = math.sin(s.phase * 2.3) * 3, ph = s.phase, members = 0 }
			groups[s.group] = g
		end
		g.members += 1
		l.x = g.cx + math.cos(s.slot * 1.9) * 4
		l.y = g.cy + math.sin(s.slot * 1.9) * 2.5
	end
	if role ~= "" then
		joinPack(l)
		if l.role == "giant" then
			l.scale = math.min(MAX_SCALE, l.scale * GIANT_SCALE) -- reads as the big prize; capped like every creature
		end
	end
	l.px, l.py = l.x, l.y
	if es then
		l.appear = 0 -- pops into the sky (the blink pop-in animation)
	end
	table.insert(live, l)
	return l
end

-- activate the next queued spawn in a zone (whole swarm groups at once; the server
-- tracks the same window through Shared/SpawnWindow)
local function activateNext(zoneId: string)
	local zq = zoneQueues[zoneId]
	if not zq then
		return
	end
	local to = SpawnWindow.advance(zq.queue, zq.nextIndex)
	for i = zq.nextIndex, to - 1 do
		activate(zq.queue[i])
	end
	zq.nextIndex = to
end

local function buildBlinkFx(parent: Instance): BlinkFx
	local p = Instance.new("Part")
	p.Name = "BlinkFx"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.one * 0.5
	p.CFrame = HIDDEN
	local light = Instance.new("PointLight")
	light.Range = 14
	light.Brightness = 0
	light.Enabled = false
	light.Shadows = false
	light.Parent = p
	local em = Instance.new("ParticleEmitter")
	em.Enabled = false
	em.Rate = 0
	em.Lifetime = NumberRange.new(0.25, 0.45)
	em.Speed = NumberRange.new(6, 14)
	em.SpreadAngle = Vector2.new(180, 180)
	em.Drag = 4
	em.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 0) })
	em.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	em.LightEmission = 1
	em.Parent = p
	p.Parent = parent
	return { part = p, light = light, emitter = em, left = 0 }
end

local function playBlinkFx(fx: BlinkFx?, x: number, y: number, color: Color3)
	if not fx then
		return
	end
	fx.part.CFrame = CFrame.new(behindPlane(x, y))
	fx.light.Color = color
	fx.light.Brightness = 4
	fx.light.Enabled = true
	fx.left = BLINK_FX_TIME
	fx.emitter.Color = ColorSequence.new(Color3.new(1, 1, 1), color)
	fx.emitter:Emit(12)
end

local function buildPhaseRing(parent: Instance): PhaseRing
	local p = Instance.new("Part")
	p.Name = "PhaseRing"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.one * 0.5
	p.CFrame = HIDDEN
	local bb = Instance.new("BillboardGui")
	bb.Name = "Ring"
	bb.Size = UDim2.fromScale(6, 6)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Enabled = false
	bb.Adornee = p
	bb.Parent = p
	local f = Instance.new("Frame")
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Parent = bb
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0.5, 0)
	c.Parent = f
	local st = Instance.new("UIStroke")
	st.Color = WHITE
	st.Thickness = 4
	st.Transparency = 0.2
	st.Parent = f
	p.Parent = parent
	return { part = p, bb = bb, stroke = st }
end

local function buildAlertFx(parent: Instance): AlertFx
	local p = Instance.new("Part")
	p.Name = "MimicAlert"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.one * 0.5
	p.CFrame = HIDDEN
	local bb = Instance.new("BillboardGui")
	bb.Name = "Alert"
	bb.Size = UDim2.fromOffset(36, 36)
	bb.StudsOffsetWorldSpace = Vector3.new(0, 4.2, 0)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Enabled = false
	bb.Adornee = p
	bb.Parent = p
	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Color3.fromRGB(18, 24, 42)
	bg.BackgroundTransparency = 0.12
	bg.BorderSizePixel = 0
	bg.Parent = bb
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0.5, 0)
	c.Parent = bg
	local st = Instance.new("UIStroke")
	st.Color = Color3.fromRGB(255, 224, 96)
	st.Thickness = 2.5
	st.Transparency = 0
	st.Parent = bg
	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.Font = Enum.Font.GothamBlack
	lbl.Text = "!"
	lbl.TextSize = 24
	lbl.TextColor3 = Color3.fromRGB(255, 232, 110)
	lbl.TextStrokeTransparency = 0.35
	lbl.Parent = bg
	p.Parent = parent
	return { part = p, bb = bb, bg = bg, stroke = st, label = lbl, x = 0, y = 0, left = 0 }
end

local function playAlertFx(x: number, y: number, accent: Color3?)
	if #alertFx == 0 then
		return
	end
	local fx = alertFx[nextAlertFx]
	nextAlertFx = (nextAlertFx % #alertFx) + 1
	fx.x = x
	fx.y = y
	fx.left = ALERT_FX_TIME
	fx.part.CFrame = CFrame.new(behindPlane(x, y))
	fx.bb.Size = UDim2.fromOffset(22, 22)
	fx.bg.BackgroundTransparency = 0.12
	fx.stroke.Color = accent or ALERT_GOLD_STROKE
	fx.stroke.Transparency = 0
	fx.label.TextColor3 = if accent then accent:Lerp(WHITE, 0.25) else ALERT_GOLD_TEXT
	fx.label.TextTransparency = 0
	fx.bb.Enabled = true
end

local function setBankArt(bank: BurrowBank, artIndex: number, scaleK: number)
	local art = SkyArt.clouds[artIndex]
	bank.artIndex = artIndex
	bank.scaleK = scaleK
	bank.img.Image = art.image
	local w = BURROW_BANK_WIDTH * scaleK
	bank.part.Size = Vector3.new(w, w * art.unitsH / art.unitsW, 0.05)
	bank.gui.CanvasSize = Vector2.new(256, math.floor(256 * art.unitsH / art.unitsW))
end

local function buildBurrowBank(parent: Instance, index: number): BurrowBank
	-- flat card like SkyController's clouds: thin invisible part + SurfaceGui + cloud image
	local artIndex = (index - 1) % #SkyArt.clouds + 1
	local art = SkyArt.clouds[artIndex]
	local h = BURROW_BANK_WIDTH * art.unitsH / art.unitsW
	local p = Instance.new("Part")
	p.Name = "BurrowBank"
	p.Size = Vector3.new(BURROW_BANK_WIDTH, h, 0.05)
	p.Transparency = 1
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.CFrame = HIDDEN
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Back -- the camera looks down -Z and sees the +Z (Back) face
	g.LightInfluence = 0
	g.Brightness = 1.12 -- same lift as the sky clouds (tone mapping greys pure white)
	g.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	g.CanvasSize = Vector2.new(256, math.floor(256 * art.unitsH / art.unitsW))
	g.Parent = p
	local img = Instance.new("ImageLabel")
	img.BackgroundTransparency = 1
	img.Size = UDim2.fromScale(1, 1)
	img.Image = art.image
	img.ScaleType = Enum.ScaleType.Stretch
	local tone = SkyArt.cloudBaseTone
	img.ImageColor3 = Color3.new(
		math.min(1, BURROW_BANK_TINT.R / tone),
		math.min(1, BURROW_BANK_TINT.G / tone),
		math.min(1, BURROW_BANK_TINT.B / tone)
	)
	img.Parent = g
	p.Parent = parent
	return { part = p, gui = g, img = img, artIndex = artIndex, alpha = 0, scaleK = 1, active = false }
end

-- artIndex comes from the creature (stable shape even when banks are re-paired between frames);
-- alpha fades the card out while its creature is pulled in or flies away
local function placeBurrowBank(bank: BurrowBank, artIndex: number, alpha: number, x: number, y: number)
	bank.active = true
	local k = if camValid then (camDz + CREATURE_Z_BEHIND + BURROW_BANK_EXTRA_Z) / camDz else 1
	if bank.artIndex ~= artIndex then
		setBankArt(bank, artIndex, k)
	elseif math.abs(k - bank.scaleK) / bank.scaleK > CAM_K_EPS then
		local art = SkyArt.clouds[artIndex]
		bank.scaleK = k
		local w = BURROW_BANK_WIDTH * k
		bank.part.Size = Vector3.new(w, w * art.unitsH / art.unitsW, 0.05)
	end
	if math.abs(bank.alpha - alpha) >= 0.02 or (alpha == 0 and bank.alpha ~= 0) then
		bank.alpha = alpha
		bank.img.ImageTransparency = alpha
	end
	bank.part.CFrame = CFrame.new(behindPlane(x, y + BURROW_BANK_LIFT, BURROW_BANK_EXTRA_Z))
end

local function hideBurrowBank(bank: BurrowBank)
	if not bank.active then
		return
	end
	bank.active = false
	bank.part.CFrame = HIDDEN
end

-- symbiote tether: a glowing Beam bond between the two (pooled, a few per run). The anchor part
-- sits at the world origin, so attachment Position = world position.
local function newTetherBeam(name: string, a0: Attachment, a1: Attachment, width: number, trans: number): Beam
	local b = Instance.new("Beam")
	b.Name = name
	b.Attachment0, b.Attachment1 = a0, a1
	b.FaceCamera = true
	b.Segments = 1
	b.LightEmission = 1
	b.LightInfluence = 0
	b.Width0, b.Width1 = width, width
	b.Transparency = NumberSequence.new(trans)
	b.Enabled = false
	return b
end

local function buildTether(parent: Instance): Tether
	local p = Instance.new("Part")
	p.Name = "SymbioteTether"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.one * 0.2
	p.CFrame = CFrame.identity
	local a0 = Instance.new("Attachment")
	a0.Parent = p
	local a1 = Instance.new("Attachment")
	a1.Parent = p
	local glow = newTetherBeam("Glow", a0, a1, TETHER_GLOW_WIDTH, 0.72)
	glow.Parent = p
	local core = newTetherBeam("Core", a0, a1, TETHER_WIDTH, 0.05)
	core.Parent = p
	p.Parent = parent
	return { a0 = a0, a1 = a1, core = core, glow = glow, color = nil, on = false }
end

----------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------
-- `secret` = the launch reply's Secret (#602, SecretSpawns.fromReply), nil = none this run
function CreatureSimClient.begin(plan: SpawnGen.Plan, secret: SecretSpawns.Secret?)
	CreatureSimClient.finish()
	updateCameraPlane()
	runSeed = plan.seed
	local f = Instance.new("Folder")
	f.Name = "Creatures"
	f.Parent = workspace:FindFirstChild("FlightSpace") or workspace
	folder = f
	local fp = Instance.new("Part")
	fp.Name = "IntakeFlash"
	fp.Anchored, fp.CanCollide, fp.CanQuery, fp.CanTouch, fp.CastShadow = true, false, false, false, false
	fp.Transparency = 1
	fp.Size = Vector3.one * 0.5
	fp.CFrame = HIDDEN
	local fl = Instance.new("PointLight")
	fl.Color = Color3.fromRGB(255, 244, 200)
	fl.Range = 16
	fl.Brightness = 0
	fl.Enabled = false
	fl.Shadows = false
	fl.Parent = fp
	local em = Instance.new("ParticleEmitter")
	em.Enabled = false
	em.Rate = 0
	em.Lifetime = NumberRange.new(0.2, 0.35)
	em.Speed = NumberRange.new(10, 18)
	em.SpreadAngle = Vector2.new(180, 180)
	em.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.1), NumberSequenceKeypoint.new(1, 0) })
	em.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	em.Color = ColorSequence.new(Color3.fromRGB(255, 252, 225), Color3.fromRGB(255, 214, 120))
	em.LightEmission = 1
	em.Parent = fp
	fp.Parent = f
	flash, flashLight, flashEmitter, flashLeft = fp, fl, em, 0
	blinkFx = { buildBlinkFx(f), buildBlinkFx(f), buildBlinkFx(f) } -- [3] = sky-event pop-in (#142)
	phaseFx = { buildBlinkFx(f), buildBlinkFx(f) }
	for _ = 1, MAX_PHASE_RINGS do
		table.insert(phaseRings, buildPhaseRing(f))
	end
	for _ = 1, MAX_ALERT_FX do
		table.insert(alertFx, buildAlertFx(f))
	end
	for _ = 1, MAX_CALL_RINGS do
		table.insert(callRings, buildPhaseRing(f))
	end
	for i = 1, MAX_BURROW_BANKS do
		table.insert(burrowBanks, buildBurrowBank(f, i))
	end
	for _ = 1, MAX_TETHERS do
		table.insert(tethers, buildTether(f))
	end
	nextAlertFx = 1
	-- the Scanner level decides whether ambushers show (visual only; the server never asks)
	local data = DataController.get()
	local drone = if type(data) == "table" and type(data.drone) == "table" then data.drone else nil
	scannerLevel = if drone and type(drone.scanner) == "number" then drone.scanner else 1
	packClock = 0
	-- HazardClient.begin ran first (ExpeditionController), so its schedule is this run's
	eventPlan = EventSpawns.build(plan, HazardClient.events())
	eventNext = 1
	for _, zp in plan.zones do
		zoneQueues[zp.zone] = { queue = zp.queue, nextIndex = 1, from = zp.from, to = zp.to }
		-- activate `active` entries (a swarm straddling the limit comes in whole), same as the server
		local to = SpawnWindow.initial(zp.queue, zp.active)
		while zoneQueues[zp.zone].nextIndex < to do
			activateNext(zp.zone)
		end
	end
	-- the Secret (#602): placed in its zone of this plan (nil when the route no longer reaches it)
	local secretSpawn = SecretSpawns.place(secret, plan)
	if secretSpawn then
		activate(secretSpawn)
	end
end

function CreatureSimClient.finish()
	for _, l in live do
		release(l)
	end
	table.clear(live)
	-- flight's outlines are gone: free the shared budget now instead of after the 1 s stale timeout
	Quality.reportHighlights("flight", {}, 0)
	ghostCount = 0
	table.clear(groups)
	table.clear(zoneQueues)
	table.clear(packs)
	table.clear(tethers) -- parts die with the folder
	concealedCount = 0
	packClock = 0
	eventPlan = { list = {}, byId = {} }
	eventNext = 1
	riftPlan, riftNext, riftStash = {}, 1, nil -- stashed models were released when the rift opened
	if folder then
		folder:Destroy()
	end
	folder = nil
	flash, flashLight, flashEmitter, flashLeft = nil, nil, nil, 0
	table.clear(blinkFx) -- parts die with the folder
	table.clear(phaseFx)
	table.clear(phaseRings)
	table.clear(alertFx)
	table.clear(callRings)
	table.clear(burrowBanks)
	nextAlertFx = 1
	camValid = false
	camK = 1
	camScaleK = 1
	if predatorMoodOn then
		predatorMoodOn = false
		Mood.release("Predator")
	end
	-- keep pooled models (already parented to nil by release) across runs
end

-- Rift opened (#505, RiftOpened): the normal sky's creatures step aside (kept for later; ones
-- being caught finish first) and the rift's spawns (Shared/RiftSpawns, same list as the server)
-- come in around the drone's lane. `clock0` = the run clock (HazardClient.clock) at the open,
-- `duration` = the rift's seconds, (anchorX, anchorY) = where the drone was.
function CreatureSimClient.beginRift(
	spawns: { RiftSpawns.RiftSpawn },
	clock0: number,
	duration: number,
	anchorX: number,
	anchorY: number
)
	CreatureSimClient.endRift()
	local stash: { Live } = {}
	local keep: { Live } = {}
	for _, l in live do
		if l.caught or l.pending or l.ghostLeft > 0 then
			table.insert(keep, l)
		else
			l.beamed, l.progress = false, 0
			release(l)
			table.insert(stash, l)
		end
	end
	table.clear(live)
	for _, l in keep do
		table.insert(live, l)
	end
	riftStash = stash
	riftPlan = {}
	riftNext = 1
	local band = RiftSpawns.HALF_HEIGHT + RIFT_BAND_PAD
	for _, rs in spawns do
		local def = Creatures.byId[rs.creatureId]
		if def then
			table.insert(riftPlan, {
				spawn = {
					id = rs.id,
					creature = rs.creatureId,
					zone = def.zone,
					index = 0, -- not in a zone queue
					group = rs.id, -- never a swarm burst
					slot = 1,
					x = anchorX + rs.x,
					y = anchorY + rs.y,
					phase = rs.phase,
				},
				eventId = 0,
				appearAt = clock0 + rs.appearAt,
				leaveAt = clock0 + math.min(rs.appearAt + rs.lifetime, duration),
				from = anchorY - band,
				to = anchorY + band,
			})
		end
	end
end

-- Rift closed (#505, RiftClosed): rift creatures not being caught leave, the normal sky's
-- creatures come back where they were.
function CreatureSimClient.endRift()
	local stash = riftStash
	if not stash then
		return
	end
	for i = #live, 1, -1 do
		local l = live[i]
		if RiftSpawns.isRiftId(l.spawn.id) and not l.caught and not l.pending then
			release(l)
			live[i] = live[#live]
			live[#live] = nil
		end
	end
	for _, l in stash do
		table.insert(live, l)
	end
	riftStash = nil
	riftPlan = {}
	riftNext = 1
end

local realList: { Live } = {}

-- Real creatures only: the beam, scanner and soundscape never see DevHooks.ShowRider ghosts.
-- Concealed ambushers (#285) are left out too: nothing may give the trap away.
function CreatureSimClient.list(): { Live }
	if ghostCount <= 0 and concealedCount <= 0 then
		return live
	end
	table.clear(realList)
	for _, l in live do
		if l.ghostLeft <= 0 and not l.packConcealed then
			table.insert(realList, l)
		end
	end
	return realList
end

-- Can the beam (and auto-aim) target it right now?
function CreatureSimClient.isTargetable(l: Live): boolean
	return l.revealed
		and l.phaserTargetable
		and l.burrowTargetable
		and not l.caught
		and not l.pending
		and l.regrab <= 0
		and l.leaving <= 0
		and l.ghostLeft <= 0
		and not l.packConcealed
end

-- Rendered X/Y radius of the creature in studs on the flight plane (for beam body-contact targeting, #604).
function CreatureSimClient.radius(l: Live): number
	local s = if l.appliedScale > 0 then l.appliedScale / camScaleK else l.scale
	return l.baseRadius * s
end

-- Called by the beam after it adds progress. An Epic that crosses its next blink
-- threshold blinks: the link breaks (progress drops, not targetable for
-- regrabDelay) and it jumps behind / left / right of the beam origin (bx, by).
-- Returns true if it blinked.
function CreatureSimClient.tryBlink(l: Live, bx: number, by: number): boolean
	local plan = l.blink
	if not plan or l.blinksDone >= plan.count or l.pending or l.caught then
		return false
	end
	if l.progress < EB.thresholds[l.blinksDone + 1] then
		return false
	end
	l.blinksDone += 1
	l.blinkToX, l.blinkToY = EpicBlink.spot(plan.spots[l.blinksDone], bx, by, l.x, l.y, l.zoneFrom, l.zoneTo)
	l.progress = EB.keepProgress
	l.beamed = false
	l.regrab = EB.regrabDelay
	l.vanish = EB.vanishTime
	l.dartX, l.dartY = 0, 0
	playBlinkFx(blinkFx[1], l.x, l.y, l.rarity.color)
	return true
end

-- Scanner found a Hidden creature: draw it and let the beam target it.
function CreatureSimClient.reveal(l: Live)
	l.revealed = true
end

-- pack reactions (#285) ----------------------------------------------------
local function dartFrom(m: Live, fromX: number, fromY: number, speed: number)
	local dx, dy = m.x - fromX, m.y - fromY
	local d = math.sqrt(dx * dx + dy * dy)
	if d < 0.01 then
		dx, dy, d = math.cos(m.spawn.phase), math.sin(m.spawn.phase), 1
	end
	m.dartX = dx / d * speed
	m.dartY = dy / d * speed * 0.75
	m.facing = if dx >= 0 then 1 else -1
end

-- the pack breaks up: every member left in formation drifts off on its own
local function breakPack(p: PackLive, speed: number)
	for _, m in p.members do
		if inFormation(m) then
			m.packFree = true
			m.packChase = false
			m.aggroGlow = 0
			setConcealed(m, false)
			dartFrom(m, p.cx, p.cy, speed)
		end
	end
end

local function springAmbush(p: PackLive)
	if p.state.phase ~= "calm" and p.state.phase ~= "ambush" then
		return
	end
	-- proximity has no PackRules reaction of its own: it is the same trap as taking the bait
	p.state = { phase = "ambush", caught = table.clone(p.state.caught), firstSymbioteAt = p.state.firstSymbioteAt }
	for _, m in p.members do
		if inFormation(m) and m.packTimer <= 0 then
			if m.packConcealed then
				setConcealed(m, false)
				m.appear = 0 -- pops out of hiding
			end
			m.packTimer = AMBUSH_RUSH_TIME
			m.aggroGlow = 1
			if math.abs(m.x - viewCamX) < VIEW_X and math.abs(m.y - viewCamY) < VIEW_Y then
				playAlertFx(m.x, m.y, AGGRO_ALERT_COLOR)
			end
		end
	end
	if #p.members > 0 then
		playBlinkFx(blinkFx[2], p.cx, p.cy, AGGRO_GLOW_COLOR)
	end
end

-- a member was caught: PackRules.onCatch decides what the rest of the pack does
local function packCaught(l: Live)
	local p = l.pack
	if not p or l.role == "" then
		return
	end
	local before = p.state.phase
	p.state = PackRules.onCatch(p.def, p.state, l.role, packClock)
	local phase = p.state.phase
	if l == p.core then
		p.cx, p.cy = l.x, l.y
	end
	if phase == before and phase ~= "paired" then
		return
	end
	if phase == "scatter" then
		breakPack(p, p.def.params.scatterSpeed or 14) -- leader caught: the herd scatters
		playAlertFx(p.cx, p.cy)
	elseif phase == "leaderFled" then
		local core = p.core
		if core and inFormation(core) then
			core.packFlee = LEADER_FLEE_TIME
			core.packFleeSpeed = p.def.params.fleeSpeed or 16
			playAlertFx(core.x, core.y)
		end
	elseif phase == "disperse" then
		breakPack(p, DISPERSE_SPEED) -- nothing left to guard / escort
	elseif phase == "ambush" then
		springAmbush(p)
	elseif phase == "paired" and not p.pairedFx then
		p.pairedFx = true
		playBlinkFx(phaseFx[2], l.x, l.y, ALERT_GOLD_STROKE)
	end
end

-- a member left for good (final refusal): a lost core frees the others
local function packLost(l: Live)
	local p = l.pack
	if p and l == p.core then
		p.cx, p.cy = l.x, l.y
		breakPack(p, DISPERSE_SPEED)
	end
end

-- server confirmed the catch: play the intake (fires CatchEvents.Landed when it ends)
-- and replace it in the sky
function CreatureSimClient.confirmCatch(l: Live, info: CatchEvents.CatchInfo)
	l.caught = true
	l.pending = false
	l.revealed = true
	l.phaserTargetable = true
	l.phaserAlpha = 1
	l.phaserTell = 0
	l.burrowTargetable = true
	l.burrowAlpha = 1
	l.burrowPeekU = 0
	if l.burrowState ~= "" then
		l.burrowState = "shown"
	end
	l.callSingLeft = 0
	l.callGatherLeft = 0
	if l.mimicState == "disguised" then
		l.mimicState = "skittish"
		if l.model then
			applyDisguise(l, false)
		end
	end
	if l.aggroState ~= "" then
		l.aggroState = "idle"
		l.aggroGlow = 0
		if l.model and l.appliedAggroGlow > 0 then
			applyAggroGlow(l, 0)
		end
	end
	if l.model and l.appliedAlpha < 1 then
		applyAlpha(l, 1)
	end
	l.catchInfo = info
	clearModifierFx(l)
	local firstModifier = info.modifiers[1]
	if firstModifier and l.model then
		l.modifierCleanup = ModifierFx.apply(l.model, firstModifier)
	end
	l.intake = 0
	l.intakeFrom = Vector2.new(l.x, l.y)
	local g = groups[l.spawn.group]
	if g then
		g.members -= 1
	end
	l.packChase, l.packFlee, l.packTimer = false, 0, 0
	packCaught(l)
	if l.leaveAt == nil and not SecretSpawns.isSecretId(l.spawn.id) then
		-- sky-event spawns and the Secret (#602) don't refill a zone queue (server does the same)
		activateNext(l.spawn.zone)
	end
end

-- Server refused. reason = the server's reply reason (nil = no reply / call failed).
-- FINAL_REJECT reasons ("inactive", "gone", "norun", "bad", "destroyed", "returning") can never
-- become a catch: the creature flies away and shrinks out (not caught, not beamable, no refill).
-- "unreachable" (zone not reachable yet): no beam re-grab for UNREACHABLE_REGRAB_DELAY s.
-- Anything else ("fast", "full", "early", no reply): let it go again, the beam can retry.
function CreatureSimClient.rejectCatch(l: Live, reason: string?)
	l.pending = false
	local stash = riftStash
	if reason == "rift" and stash and not RiftSpawns.isRiftId(l.spawn.id) then
		-- a normal-sky catch that was in flight when the rift opened (#505): it waits outside too
		local i = table.find(live, l)
		if i then
			l.progress, l.beamed = 0, false
			release(l)
			table.remove(live, i)
			table.insert(stash, l)
		end
		return
	end
	if reason and FINAL_REJECT[reason] then
		l.leaving = LEAVE_TIME
		l.progress = 0
		l.beamed = false
		l.vanish, l.appear = 0, 1
		l.phaserTargetable = true
		l.phaserAlpha = 1
		l.phaserTell = 0
		l.burrowTargetable = true
		l.burrowAlpha = 1
		l.burrowPeekU = 0
		if l.burrowState ~= "" then
			l.burrowState = "shown"
		end
		l.callSingLeft = 0
		l.callGatherLeft = 0
		if l.aggroState ~= "" then
			l.aggroState = "idle"
			l.aggroGlow = 0
		end
		local g = groups[l.spawn.group]
		if g then
			g.members -= 1
		end
		l.packChase, l.packFlee, l.packTimer = false, 0, 0
		l.aggroGlow = 0
		setConcealed(l, false)
		packLost(l)
		return
	end
	l.progress = 0.55
	if reason == "unreachable" then
		l.progress = 0
		l.beamed = false
		l.regrab = math.max(l.regrab, UNREACHABLE_REGRAB_DELAY)
	end
end

----------------------------------------------------------------------------
-- simulation
----------------------------------------------------------------------------
local function revealMimic(l: Live, droneX: number, droneY: number)
	l.mimicState = "bolting"
	l.mimicBolt = MIMIC_BOLT_TIME
	l.mimicWiggleLeft = 0
	l.mimicRevealPop = 0
	-- beam touch triggers reveal and breaks the initial frame's lock so it visibly bolts away
	l.progress = 0
	l.beamed = false
	l.regrab = math.max(l.regrab, MIMIC_REGRAB_DELAY)
	local dx = l.x - droneX
	local dy = l.y - droneY
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist > 0.01 then
		l.mimicBoltX = dx / dist
		l.mimicBoltY = dy / dist
	else
		l.mimicBoltX = l.facing
		l.mimicBoltY = 0.25
	end
	l.facing = if l.mimicBoltX >= 0 then 1 else -1
	if l.model then
		applyDisguise(l, false)
	end
	playAlertFx(l.x, l.y)
	playBlinkFx(phaseFx[1], l.x, l.y, l.rarity.color)
end

local function attractSameKind(caller: Live)
	local cid = caller.def.id
	local rSq = CALL_ATTRACT_RADIUS * CALL_ATTRACT_RADIUS
	for _, other in live do
		if
			other ~= caller
			and other.def.id == cid
			and not other.caught
			and not other.pending
			and other.leaving <= 0
		then
			local dx = caller.x - other.x
			local dy = caller.y - other.y
			if dx * dx + dy * dy <= rSq then
				other.callTarget = caller
				other.callGatherLeft = CALL_GATHER_TIME
			end
		end
	end
end

-- move toward (tx, ty): eased, capped at maxSpeed studs/s
local function seek(l: Live, tx: number, ty: number, dt: number, maxSpeed: number)
	local k = 1 - math.exp(-PACK_SEEK_RATE * dt)
	local mx, my = (tx - l.x) * k, (ty - l.y) * k
	local step = math.sqrt(mx * mx + my * my)
	local cap = maxSpeed * dt
	if step > cap and step > 0 then
		mx, my = mx / step * cap, my / step * cap
	end
	l.x += mx
	l.y += my
	if math.abs(mx) > 0.01 then
		l.facing = if mx >= 0 then 1 else -1
	end
end

-- pack-level checks once per frame (#285): formation indices, scouts spotting, the bait trap,
-- the symbiote pairing window
local function stepPacks(dt: number, droneX: number, droneY: number)
	packClock += dt
	for _, p in packs do
		local core = p.core
		local coreHere = core ~= nil and inFormation(core)
		if core and coreHere then
			p.cx, p.cy = core.x, core.y
		end
		local n = 0
		for _, m in p.members do
			if inFormation(m) then
				n += 1
				m.packIdx = n
			end
		end
		p.alive = n
		local def = p.def
		local params = def.params
		if def.template == "Escort" then
			p.spotCooldown = math.max(0, p.spotCooldown - dt)
			if p.state.phase == "fled" then
				p.fleeLeft -= dt
				if p.fleeLeft <= 0 then
					-- regrouped: the scouts keep watch again (client-only; the server never asks)
					p.state = { phase = "calm", caught = table.clone(p.state.caught) }
					p.spotCooldown = ESCORT_SPOT_COOLDOWN
				end
			elseif p.state.phase == "calm" and coreHere and p.spotCooldown <= 0 then
				for _, m in p.members do
					if
						inFormation(m)
						and not m.pending
						and PackRules.scoutSees(m.x, m.y, m.x - p.cx, m.y - p.cy, droneX, droneY, params)
					then
						p.state = PackRules.onSpotted(def, p.state)
						p.fleeLeft = ESCORT_FLEE_TIME
						playAlertFx(m.x, m.y)
						local speed = params.fleeSpeed or 15
						for _, o in p.members do
							if inFormation(o) and not o.pending then
								o.packFlee, o.packFleeSpeed = ESCORT_FLEE_TIME, speed
							end
						end
						if core and not core.pending then
							core.packFlee, core.packFleeSpeed = ESCORT_FLEE_TIME, speed
						end
						break
					end
				end
			end
		elseif def.template == "BaitAmbush" then
			if p.state.phase == "calm" and core and coreHere then
				local dx, dy = core.x - droneX, core.y - droneY
				if PackRules.ambushTriggered(math.sqrt(dx * dx + dy * dy), params) then
					springAmbush(p)
				end
			end
		elseif def.template == "Symbiotes" and not p.enraged then
			if PackRules.symbioteStatus(p.state, packClock, params) == "enraged" then
				p.enraged = true -- the window ran out: the one left goes wild
				local pair: { Live } = table.clone(p.members)
				if core then
					table.insert(pair, core)
				end
				for _, m in pair do
					if not m.caught and not m.done and m.leaving <= 0 then
						m.aggroGlow = 0.7
						playAlertFx(m.x, m.y, AGGRO_ALERT_COLOR)
					end
				end
			end
		end
	end
end

-- a pack member's role step; true = it moved the creature (else the Drifter wander runs)
local function stepPackMember(l: Live, dt: number, droneX: number, droneY: number): boolean
	local p = l.pack
	if not p or l.packFree then
		return false
	end
	if l.packFlee > 0 then
		l.packFlee = math.max(0, l.packFlee - dt)
		local dx, dy = l.x - droneX, l.y - droneY
		local d = math.max(0.01, math.sqrt(dx * dx + dy * dy))
		l.x += dx / d * l.packFleeSpeed * dt
		l.y += dy / d * l.packFleeSpeed * 0.6 * dt
		l.facing = if dx >= 0 then 1 else -1
		return true
	end
	local role: string = l.role
	if role == "symbiote" and p.enraged then
		-- enraged: twitchy, faster wander; darts off a close drone and breaks a weak beam grip
		l.packTimer = math.max(0, l.packTimer - dt)
		l.x += (l.vx * 1.6 + math.cos(l.ph * 1.4) * 3.2) * dt
		l.y += math.sin(l.ph * 1.8) * 2.6 * dt
		local dx, dy = l.x - droneX, l.y - droneY
		local d = math.sqrt(dx * dx + dy * dy)
		if l.packTimer <= 0 and d < ENRAGED_RADIUS and d > 0.01 and l.progress < 0.5 then
			l.packTimer = ENRAGED_BREAK_COOLDOWN
			l.progress *= 0.5
			l.dartX = dx / d * ENRAGED_DART_SPEED
			l.dartY = dy / d * ENRAGED_DART_SPEED * 0.75
			l.facing = if dx > 0 then 1 else -1
		end
		return true
	end
	if l.beamed and l ~= p.core then
		return true -- held by the beam: no formation tug-of-war (like swarm members)
	end
	if l == p.core then
		if role == "giant" then
			-- the giant lumbers: slow, heavy drift
			l.x += (l.vx * 0.5 + math.cos(l.ph * 0.4) * 1.0) * dt
			l.y += math.sin(l.ph * 0.6) * 0.9 * dt
			if math.abs(l.vx) > 0.3 then
				l.facing = if l.vx > 0 then 1 else -1
			end
			return true
		end
		return false -- leader, escorted, bait, first symbiote: their usual lazy wander
	end
	local core = p.core
	local coreHere = core ~= nil and inFormation(core)
	local isAmbusher = role == "ambusher"
	if not coreHere and not isAmbusher then
		return false -- nothing to hold formation around
	end
	if role == "guard" then
		local params = p.def.params
		local dx, dy = droneX - l.x, droneY - l.y
		local d = math.sqrt(dx * dx + dy * dy)
		local gx, gy = l.x - p.cx, l.y - p.cy
		if l.packChase then
			if d > (params.aggroRadius or 12) * GUARD_GIVEUP or gx * gx + gy * gy > GUARD_LEASH * GUARD_LEASH then
				l.packChase = false -- lured too far: back to the giant
			end
		elseif PackRules.guardsAggro(d, params) then
			l.packChase = true
			if packClock - p.alertAt > 1.5 then
				p.alertAt = packClock
				playAlertFx(l.x, l.y, AGGRO_ALERT_COLOR)
			end
		end
		if l.packChase and d > 0.01 then
			l.x += dx / d * GUARD_CHASE_SPEED * dt
			l.y += dy / d * GUARD_CHASE_SPEED * dt
			l.facing = if dx >= 0 then 1 else -1
			l.aggroGlow = math.min(1, l.aggroGlow + dt * 4)
			return true
		end
		l.aggroGlow = math.max(0, l.aggroGlow - dt * 2)
	elseif isAmbusher and p.state.phase == "ambush" then
		if l.packTimer > 0 then
			-- the trap springs: rush the drone, then scatter as normal creatures
			l.packTimer = math.max(0, l.packTimer - dt)
			local dx, dy = droneX - l.x, droneY - l.y
			local d = math.sqrt(dx * dx + dy * dy)
			if d > 1.5 then
				l.x += dx / d * AMBUSH_RUSH_SPEED * dt
				l.y += dy / d * AMBUSH_RUSH_SPEED * dt
				l.facing = if dx >= 0 then 1 else -1
			end
			if l.packTimer <= 0 then
				l.packFree = true
				l.aggroGlow = 0
			end
			return true
		end
		l.packFree = true
		return false
	elseif isAmbusher and not coreHere then
		l.packFree = true
		setConcealed(l, false)
		return false
	end
	local ox, oy = formationOffset(l, p)
	seek(l, p.cx + ox, p.cy + oy, dt, PACK_SEEK_MAX)
	if role == "scout" then
		-- scouts look outward (the side camera only shows left / right)
		l.facing = if l.x >= p.cx then 1 else -1
	elseif role == "follower" and core then
		l.facing = core.facing
	end
	return true
end

local function stepBehaviour(l: Live, dt: number, droneX: number, droneY: number, droneSpeed: number)
	local b = if l.role ~= "" then "Pack" else l.def.behavior
	l.ph += dt
	local packed = false -- true = the pack role moved it (formation, chase, flight)
	if l.role ~= "" and stepPackMember(l, dt, droneX, droneY) then
		packed = true
	elseif b == "Swarm" then
		local g = groups[l.spawn.group]
		if g then
			local n = math.max(1, g.members)
			local a = g.ph * 1.2 + l.spawn.slot * TWO_PI / n
			local tx = g.cx + math.cos(a) * (3 + n * 0.6)
			local ty = g.cy + math.sin(a) * (2 + n * 0.35)
			local k = 1 - math.exp(-3 * dt)
			if not l.beamed then
				l.x += (tx - l.x) * k
				l.y += (ty - l.y) * k
			end
			l.facing = if g.vx >= 0 then 1 else -1
		end
	elseif b == "Heavy" then
		-- Heavy: ~40% slower drift with a sluggish, weighted cadence
		l.x += (l.vx * 0.6 + math.cos(l.ph * 0.45) * 1.3) * dt
		l.y += math.sin(l.ph * 0.65) * 1.1 * dt
		if math.abs(l.vx) > 0.3 then
			l.facing = if l.vx > 0 then 1 else -1
		end
	elseif b == "Mimic" then
		if l.mimicState == "disguised" then
			local mdx = l.x - droneX
			local mdy = l.y - droneY
			if l.beamed or (mdx * mdx + mdy * mdy) <= MIMIC_REVEAL_RADIUS * MIMIC_REVEAL_RADIUS then
				revealMimic(l, droneX, droneY)
			end
		end
		if l.mimicState == "disguised" then
			-- slow cloud drift + periodic wiggle tell every 3..5 s
			l.x += (l.vx * 0.55 + math.cos(l.ph * 0.5) * 1.1) * dt
			l.y += math.sin(l.ph * 0.7) * 0.8 * dt
			if math.abs(l.vx) > 0.3 then
				l.facing = if l.vx > 0 then 1 else -1
			end
			if l.mimicWiggleLeft > 0 then
				l.mimicWiggleLeft = math.max(0, l.mimicWiggleLeft - dt)
			else
				l.mimicWiggleNext -= dt
				if l.mimicWiggleNext <= 0 then
					l.mimicWiggleLeft = MIMIC_WIGGLE_TIME
					l.mimicWiggleCount += 1
					l.mimicWiggleNext = 3 + ((l.mimicWiggleCount * 1.6180339 + l.spawn.phase) % 1) * 2
				end
			end
		elseif l.mimicState == "bolting" then
			l.mimicBolt = math.max(0, l.mimicBolt - dt)
			l.mimicRevealPop = math.min(1, l.mimicRevealPop + dt / MIMIC_REVEAL_POP_TIME)
			local bdx = l.x - droneX
			local bdy = l.y - droneY
			local bd = math.sqrt(bdx * bdx + bdy * bdy)
			if bd > 0.01 then
				local blend = 1 - math.exp(-4 * dt)
				local ux = l.mimicBoltX + (bdx / bd - l.mimicBoltX) * blend
				local uy = l.mimicBoltY + (bdy / bd - l.mimicBoltY) * blend
				local ulen = math.sqrt(ux * ux + uy * uy)
				if ulen > 0.01 then
					l.mimicBoltX, l.mimicBoltY = ux / ulen, uy / ulen
				end
			end
			local frac = l.mimicBolt / MIMIC_BOLT_TIME
			local beamSlow = if l.beamed then 0.35 else 1
			-- ease in over the first 0.15 s (it was full speed in one frame, #431)
			local since = MIMIC_BOLT_TIME - l.mimicBolt
			local ease = math.clamp(since / 0.15, 0, 1)
			ease = ease * ease * (3 - 2 * ease)
			local boltSpd = MIMIC_BOLT_SPEED * (0.6 + 0.4 * frac) * beamSlow * ease
			local weave = math.sin(l.ph * 14) * 3.5 * frac
			l.x += (l.mimicBoltX * boltSpd - l.mimicBoltY * weave) * dt
			l.y += (l.mimicBoltY * boltSpd * 0.8 + l.mimicBoltX * weave) * dt
			if math.abs(l.mimicBoltX) > 0.1 then
				l.facing = if l.mimicBoltX >= 0 then 1 else -1
			end
			if l.mimicBolt <= 0 then
				l.mimicState = "skittish"
			end
		else
			-- post-bolt Mimic: normal wander + Skittish dart below
			l.mimicRevealPop = math.min(1, l.mimicRevealPop + dt / MIMIC_REVEAL_POP_TIME)
			l.x += (l.vx + math.cos(l.ph * 0.7) * 2.2) * dt
			l.y += math.sin(l.ph * 1.1) * 1.8 * dt
			if math.abs(l.vx) > 0.3 then
				l.facing = if l.vx > 0 then 1 else -1
			end
		end
	elseif b == "Aggressive" then
		local dx, dy = droneX - l.x, droneY - l.y
		local dist = math.sqrt(dx * dx + dy * dy)
		if l.aggroState == "telegraph" then
			-- grumpy wind-up before the charge: glow red and face the drone
			l.aggroTimer -= dt
			l.aggroGlow = math.min(1, l.aggroGlow + dt / 0.2)
			if dist > 0.01 then
				l.aggroDirX, l.aggroDirY = dx / dist, dy / dist
			end
			l.facing = if dx >= 0 then 1 else -1
			if l.aggroTimer <= 0 then
				l.aggroState = "chase"
				l.aggroTimer = AGGRO_CHASE_TIME
			end
		elseif l.aggroState == "chase" then
			l.aggroTimer -= dt
			l.aggroGlow = 1
			if l.aggroTimer <= 0 or dist > AGGRO_GIVEUP_RADIUS then
				if dist > AGGRO_GIVEUP_RADIUS then
					l.aggroState = "idle"
				else
					l.aggroState = "backoff"
					l.aggroTimer = AGGRO_COOLDOWN
					if dist > 0.01 then
						l.aggroDirX, l.aggroDirY = -dx / dist, -dy / dist
					else
						l.aggroDirX, l.aggroDirY = -l.facing, 0.25
					end
				end
			elseif dist <= AGGRO_HIT_RADIUS then
				HazardClient.predatorHit(l.spawn.id)
				l.aggroState = "backoff"
				l.aggroTimer = AGGRO_COOLDOWN
				if dist > 0.01 then
					l.aggroDirX, l.aggroDirY = -dx / dist, -dy / dist
				else
					l.aggroDirX, l.aggroDirY = -l.facing, 0.25
				end
			else
				local curAng = math.atan2(l.aggroDirY, l.aggroDirX)
				local desAng = math.atan2(dy, dx)
				local diff = (desAng - curAng + math.pi) % TWO_PI - math.pi
				local maxTurn = AGGRO_TURN_RATE * dt
				local newAng = curAng + math.clamp(diff, -maxTurn, maxTurn)
				l.aggroDirX, l.aggroDirY = math.cos(newAng), math.sin(newAng)
				local beamSlow = if l.beamed then 0.45 else 1
				l.x += l.aggroDirX * AGGRO_CHASE_SPEED * beamSlow * dt
				l.y += l.aggroDirY * AGGRO_CHASE_SPEED * beamSlow * dt
				if math.abs(l.aggroDirX) > 0.1 then
					l.facing = if l.aggroDirX >= 0 then 1 else -1
				end
			end
		elseif l.aggroState == "backoff" then
			l.aggroTimer = math.max(0, l.aggroTimer - dt)
			l.aggroGlow = math.max(0, l.aggroGlow - dt * 2.5)
			local frac = l.aggroTimer / AGGRO_COOLDOWN
			l.x += l.aggroDirX * AGGRO_BACKOFF_SPEED * frac * dt
			l.y += l.aggroDirY * AGGRO_BACKOFF_SPEED * frac * dt
			if math.abs(l.aggroDirX) > 0.1 then
				l.facing = if l.aggroDirX >= 0 then 1 else -1
			end
			if l.aggroTimer <= 0 then
				l.aggroState = "idle"
			end
		else
			-- idle wander until the drone enters aggro radius
			l.aggroGlow = math.max(0, l.aggroGlow - dt * 3)
			l.x += (l.vx + math.cos(l.ph * 0.7) * 2.2) * dt
			l.y += math.sin(l.ph * 1.1) * 1.8 * dt
			if math.abs(l.vx) > 0.3 then
				l.facing = if l.vx > 0 then 1 else -1
			end
			if dist <= AGGRO_RADIUS then
				l.aggroState = "telegraph"
				l.aggroTimer = AGGRO_TELEGRAPH_TIME
				if dist > 0.01 then
					l.aggroDirX, l.aggroDirY = dx / dist, dy / dist
				else
					l.aggroDirX, l.aggroDirY = l.facing, 0
				end
				l.facing = if dx >= 0 then 1 else -1
				playAlertFx(l.x, l.y, AGGRO_ALERT_COLOR)
				AudioController.play("Warning")
			end
		end
	elseif b == "Burrower" then
		local prevState = l.burrowState
		local period = l.burrowHiddenDur + BURROW_PEEK_TIME + l.burrowShownDur
		local pulling = l.beamed or l.progress > 0.01
		if prevState == "shown" and pulling then
			-- keep it out until the beam pull finishes (no unfair escape mid-catch)
			local localT = l.burrowTime % period
			local holdMax = period - 0.1
			if localT < holdMax then
				l.burrowTime += math.min(dt, holdMax - localT)
			end
		else
			l.burrowTime += dt
		end
		local st, pu = sampleBurrow(l.burrowHiddenDur, l.burrowShownDur, l.burrowTime)
		l.burrowState = st
		l.burrowPeekU = pu
		l.burrowTargetable = st == "shown"
		-- hide/peek puffs only for Burrowers on screen (the puff effects are shared with Phaser/Mimic)
		local nearDrone = math.abs(l.burrowHomeX - viewCamX) < VIEW_X * 0.6
			and math.abs(l.burrowHomeY - viewCamY) < VIEW_Y * 0.6
		if st == "hidden" then
			l.burrowAlpha = 0
			l.beamed = false
			if prevState ~= "hidden" then
				l.x = l.burrowHomeX
				l.y = l.burrowHomeY + BURROW_HIDE_Y
				l.px, l.py = l.x, l.y
				l.svx, l.svy = 0, 0
				if nearDrone then
					playBlinkFx(phaseFx[2], l.burrowHomeX, l.burrowHomeY + 0.5, CLOUD_BODY)
				end
			end
		elseif st == "peek" then
			l.burrowAlpha = 0.3 + 0.7 * pu
			l.x = l.burrowHomeX
			l.y = l.burrowHomeY + BURROW_PEEK_Y0 + (BURROW_PEEK_Y1 - BURROW_PEEK_Y0) * pu
			l.facing = if droneX >= l.x then 1 else -1
			if prevState == "hidden" then
				l.px, l.py = l.x, l.y
				l.svx, l.svy = 0, 0
				if nearDrone then
					playBlinkFx(phaseFx[1], l.burrowHomeX, l.burrowHomeY + 0.5, CLOUD_BODY)
				end
			end
		else
			l.burrowAlpha = 1
			if not l.beamed then
				local tx = l.burrowHomeX + math.sin(l.ph * 1.4) * 1.3
				local ty = l.burrowHomeY + BURROW_SHOW_Y + math.cos(l.ph * 1.8) * 0.45
				local k = 1 - math.exp(-4.5 * dt)
				l.x += (tx - l.x) * k
				l.y += (ty - l.y) * k
			end
		end
	elseif b == "Caller" then
		if l.callSingLeft > 0 then
			l.callSingLeft = math.max(0, l.callSingLeft - dt)
			-- stops and sings in place (expanding ring + bob handled in render)
		else
			if not l.beamed then
				l.callNext -= dt
				if l.callNext <= 0 then
					l.callSingLeft = CALL_SING_TIME
					l.callCount += 1
					l.callNext = 6 + ((l.callCount * 1.6180339 + l.spawn.phase) % 1) * 3
					l.callGatherLeft = 0
					attractSameKind(l)
					local ddx, ddy = l.x - droneX, l.y - droneY
					if ddx * ddx + ddy * ddy <= CALL_AUDIO_RADIUS * CALL_AUDIO_RADIUS then
						AudioController.play("CreatureCall", {
							position = Vector3.new(ORIGIN.X + l.x, ORIGIN.Y + l.y, ORIGIN.Z),
						})
					end
				end
			end
			if l.callSingLeft <= 0 then
				if l.callGatherLeft > 0 and not l.beamed then
					l.callGatherLeft = math.max(0, l.callGatherLeft - dt)
					local c = l.callTarget
					local tx, ty = l.x, l.y -- no movement if the Caller is gone
					if c and not c.caught and not c.pending and c.leaving <= 0 and not c.done then
						tx, ty = c.x, c.y
					else
						-- the Caller was caught or left: stop gathering at once
						l.callGatherLeft = 0
						l.callTarget = nil
					end
					local gx = tx - l.x
					local gy = ty - l.y
					local gd = math.sqrt(gx * gx + gy * gy)
					if gd > CALL_STOP_DIST then
						local ux, uy = gx / gd, gy / gd
						-- steer around the drone so gathering creatures never drift through it
						local awayX = l.x - droneX
						local awayY = l.y - droneY
						local dd = math.sqrt(awayX * awayX + awayY * awayY)
						if dd > 0.01 and dd < CALL_DRONE_AVOID_RADIUS then
							local ax, ay = awayX / dd, awayY / dd
							local towardDrone = -(ux * ax + uy * ay)
							if towardDrone > 0 then
								local sx, sy = -ay, ax -- sidestep direction, tangent to the drone
								if sx * ux + sy * uy < 0 then
									sx, sy = ay, -ax
								end
								local w = (1 - dd / CALL_DRONE_AVOID_RADIUS) * 1.6
								ux += sx * w
								uy += sy * w
							end
							if dd < CALL_DRONE_PUSH_RADIUS then
								local push = (1 - dd / CALL_DRONE_PUSH_RADIUS) * 2.2
								ux += ax * push
								uy += ay * push
							end
							local ulen = math.sqrt(ux * ux + uy * uy)
							if ulen > 0.01 then
								ux, uy = ux / ulen, uy / ulen
							end
						end
						l.x += ux * CALL_GATHER_SPEED * dt
						l.y += uy * CALL_GATHER_SPEED * dt
						if math.abs(ux) > 0.1 then
							l.facing = if ux >= 0 then 1 else -1
						end
					else
						l.callGatherLeft = 0
					end
				else
					-- normal gentle wander between calls
					l.x += (l.vx + math.cos(l.ph * 0.7) * 2.2) * dt
					l.y += math.sin(l.ph * 1.1) * 1.8 * dt
					if math.abs(l.vx) > 0.3 then
						l.facing = if l.vx > 0 then 1 else -1
					end
				end
			end
		end
	elseif b == "Conditional" then
		-- meteor rider: surfs across the sky on its pebble in long gentle waves
		l.x += (l.vx + math.cos(l.ph * 0.9) * 1.5) * dt
		l.y += math.sin(l.ph * 1.4) * SURF_WAVE * dt
		l.facing = if l.vx > 0 then 1 else -1
	else
		-- Drifter (and fallback): lazy wander
		l.x += (l.vx + math.cos(l.ph * 0.7) * 2.2) * dt
		l.y += math.sin(l.ph * 1.1) * 1.8 * dt
		if math.abs(l.vx) > 0.3 then
			l.facing = if l.vx > 0 then 1 else -1
		end
	end

	-- Skittish flee (#431): one animated flee (wind-up, eased curved dash) per scare, then a
	-- cooldown; same distance as the old one-frame dart (Shared/FleeMotion)
	local isSkittish = not packed and (b == "Skittish" or (b == "Mimic" and l.mimicState == "skittish"))
	local grabbed = l.progress >= 0.05 or l.pending
	local flee = l.flee
	if flee and (grabbed or not isSkittish) then
		-- the beam caught it mid-flee (or it stopped being skittish): the flee ends here
		l.flee = nil
		l.fleeScale = 1
		l.fleeCool = FleeMotion.COOLDOWN
		flee = nil
	end
	if flee then
		local ddx, ddy, scale, over = FleeMotion.step(flee, dt)
		l.x += ddx
		l.y += ddy
		l.fleeScale = scale
		if over then
			l.flee = nil
			l.fleeScale = 1
			l.fleeCool = FleeMotion.COOLDOWN
		end
	else
		l.fleeCool = math.max(0, l.fleeCool - dt)
		if isSkittish and not grabbed and l.fleeCool <= 0 then
			local dx, dy = l.x - droneX, l.y - droneY
			local d = math.sqrt(dx * dx + dy * dy)
			if d < S.skittishRadius and d > 0.01 and droneSpeed > S.skittishTriggerSpeed then
				-- the path bends toward the middle of its zone band (fleeing sideways), else by phase
				local side = if (l.spawn.phase * 1000) % 2 < 1 then 1 else -1
				local ux = dx / d
				if math.abs(ux) > 0.3 then
					local wantUp = l.y < (l.zoneFrom + l.zoneTo) * 0.5
					side = if (ux > 0) == wantUp then 1 else -1
				end
				l.flee = FleeMotion.start(dx, dy, S.skittishRadius, S.skittishDartSpeed, side)
				l.facing = if dx > 0 then 1 else -1 -- the yaw turns toward it during the wind-up
			end
		end
	end
	if l.dartX ~= 0 or l.dartY ~= 0 then
		l.x += l.dartX * dt
		l.y += l.dartY * dt
		local decay = math.exp(-2.2 * dt)
		l.dartX *= decay
		l.dartY *= decay
		if math.abs(l.dartX) + math.abs(l.dartY) < 0.3 then
			l.dartX, l.dartY = 0, 0
		end
	end

	-- stay in the zone band and the flight width
	local hw = F.halfWidth + 10
	if l.x > hw then
		l.vx = -math.abs(l.vx)
		l.x -= (l.x - hw) * dt
	elseif l.x < -hw then
		l.vx = math.abs(l.vx)
		l.x += (-hw - l.x) * dt
	end
	if l.y > l.zoneTo then
		l.y -= (l.y - l.zoneTo) * 2 * dt
	elseif l.y < l.zoneFrom then
		l.y += (l.zoneFrom - l.y) * 2 * dt
	end
end

local function stepGroups(dt: number)
	for _, g in groups do
		g.ph += dt
		g.cx += (g.vx + math.cos(g.ph * 0.5) * 2) * dt
		g.cy += math.sin(g.ph * 0.8) * 2 * dt
		local hw = F.halfWidth
		if g.cx > hw then
			g.vx = -math.abs(g.vx)
		elseif g.cx < -hw then
			g.vx = math.abs(g.vx)
		end
	end
end

local function stepBlinkFxList(list: { BlinkFx }, dt: number)
	for _, fx in list do
		if fx.left > 0 then
			fx.left = math.max(0, fx.left - dt)
			if fx.left <= 0 then
				fx.light.Brightness = 0
				fx.light.Enabled = false
			else
				local k = fx.left / BLINK_FX_TIME
				fx.light.Brightness = 4 * k * k
			end
		end
	end
end

-- droneX/Y: flight-plane coords; nozzle: world position; camX/Y: camera centre (flight coords)
-- Studio only: ReplicatedStorage.DevHooks.ShowRider:Fire(creatureId?) puts a visual-only
-- meteor rider (default PebbleSurfer) ~12 studs beside the drone for 20 s, built by the
-- same code path as a real Conditional spawn. Not catchable, nothing goes to the server.
local GHOST_TIME = 20
local GHOST_OFFSET = 12
local nextGhostId = 0

local function showRider(creatureId: string?)
	local def = Creatures.byId[creatureId or "PebbleSurfer"]
	if not def or not def.condition or not folder then
		warn("[DevHooks.ShowRider] needs a Conditional creature id and a flight in progress")
		return
	end
	nextGhostId += 1
	local y = lastDroneY
	local spawn: SpawnGen.Spawn = {
		id = -nextGhostId, -- negative: never matches a server spawn id
		creature = def.id,
		zone = "DevHooks",
		index = 0,
		group = -nextGhostId,
		slot = 0,
		x = lastDroneX + GHOST_OFFSET,
		y = y,
		phase = nextGhostId * 1.7,
	}
	local es: EventSpawns.EventSpawn = {
		spawn = spawn,
		eventId = 0,
		appearAt = 0,
		leaveAt = math.huge,
		from = y - 8,
		to = y + 8,
	}
	local l = activate(spawn, es)
	l.ghostLeft = GHOST_TIME
	ghostCount += 1
end

-- Studio only: ReplicatedStorage.DevHooks.ShowPack:Fire(kindId?) puts a visual-only pack
-- (Config/Packs id, default GuardedGiant) ~20 studs beside the drone for 20 s, built by the same
-- code path as a real pack (roles, formation, chase, scouts, ambush, tether). Not catchable,
-- nothing goes to the server; catch reactions need a real pack.
local PACK_GHOST_OFFSET = 20

local function showPack(kindId: string?)
	local def = Packs.byId[kindId or "GuardedGiant"]
	if not def or not folder then
		warn("[DevHooks.ShowPack] needs a Config/Packs id and a flight in progress")
		return
	end
	-- creatures of the zone the drone is in (else the pack's first zone)
	local zoneId = def.zones[1]
	for id, zq in zoneQueues do
		if lastDroneY >= zq.from and lastDroneY <= zq.to then
			zoneId = id
		end
	end
	local pool: { Creatures.Creature } = {}
	for _, z in { zoneId, def.zones[1] } do
		local zoneList = Creatures.byZone[z]
		if #pool == 0 and zoneList then
			for _, c in zoneList do
				table.insert(pool, c)
			end
		end
	end
	local rngAny: any = Random.new(math.floor(os.clock() * 1000))
	local comp = PackRules.compose(rngAny, def, pool)
	if not comp then
		warn("[DevHooks.ShowPack] no creatures for " .. def.id .. " in " .. zoneId)
		return
	end
	nextGhostId += 1
	local packNo = -nextGhostId -- negative: never matches a plan pack
	local members = { comp.core }
	for _, m in comp.members do
		table.insert(members, m)
	end
	local x, y = lastDroneX + PACK_GHOST_OFFSET, lastDroneY
	for slot, m in members do
		nextGhostId += 1
		local spawn: SpawnGen.Spawn = {
			id = -nextGhostId,
			creature = m.creature,
			zone = "DevHooks",
			index = 0,
			group = packNo,
			slot = slot,
			x = x,
			y = y,
			phase = nextGhostId * 1.7,
			pack = packNo,
			packKind = def.id,
			role = m.role,
		}
		local es: EventSpawns.EventSpawn = {
			spawn = spawn,
			eventId = 0,
			appearAt = 0,
			leaveAt = math.huge,
			from = y - 20,
			to = y + 20,
		}
		local l = activate(spawn, es)
		l.ghostLeft = GHOST_TIME
		ghostCount += 1
	end
end

if RunService:IsStudio() then
	local devHooks = ReplicatedStorage:FindFirstChild("DevHooks")
	if not devHooks then
		devHooks = Instance.new("Folder")
		devHooks.Name = "DevHooks"
		devHooks.Parent = ReplicatedStorage
	end
	local ev = Instance.new("BindableEvent")
	ev.Name = "ShowRider"
	ev.Event:Connect(showRider)
	ev.Parent = devHooks
	local packEv = Instance.new("BindableEvent")
	packEv.Name = "ShowPack"
	packEv.Event:Connect(showPack)
	packEv.Parent = devHooks
end

local hlDists: { number } = {} -- reused: wild creatures' squared distances for Quality's outline budget
local liveHlDist: { [Live]: number } = {} -- reused: outline candidates this frame (-1 = always on)

function CreatureSimClient.update(
	dt: number,
	droneX: number,
	droneY: number,
	droneSpeed: number,
	nozzle: Vector3,
	camX: number,
	camY: number
)
	viewCamX, viewCamY = camX, camY
	lastDroneX, lastDroneY = droneX, droneY
	updateCameraPlane()
	stepGroups(dt)
	stepPacks(dt, droneX, droneY)
	-- intake flash decay
	if flashLeft > 0 and flashLight then
		flashLeft = math.max(0, flashLeft - dt)
		if flashLeft <= 0 then
			flashLight.Brightness = 0
			flashLight.Enabled = false
		else
			local k = flashLeft / FLASH_TIME
			flashLight.Brightness = 6 * k * k
		end
	end
	stepBlinkFxList(blinkFx, dt)
	stepBlinkFxList(phaseFx, dt)
	for _, fx in alertFx do
		if fx.left > 0 then
			fx.left = math.max(0, fx.left - dt)
			if fx.left <= 0 then
				fx.bb.Enabled = false
				fx.part.CFrame = HIDDEN
			else
				local u = 1 - fx.left / ALERT_FX_TIME
				local rise = 2.4 * (1 - (1 - u) * (1 - u))
				fx.part.CFrame = CFrame.new(behindPlane(fx.x, fx.y + rise))
				local popScale = 1.2 - 0.2 * math.min(1, (u - 0.2) / 0.2)
				if u < 0.2 then
					popScale = 0.6 + 0.6 * (u / 0.2)
				end
				local px = math.floor(36 * popScale + 0.5)
				fx.bb.Size = UDim2.fromOffset(px, px)
				local fade = if u > 0.65 then (u - 0.65) / 0.35 else 0
				fx.bg.BackgroundTransparency = 0.12 + 0.88 * fade
				fx.stroke.Transparency = fade
				fx.label.TextTransparency = fade
			end
		end
	end
	-- Conditional (#142): sky-event spawns enter and leave by the hazard clock
	local hazardClock = HazardClient.clock()
	-- rift (#505): its creatures pop in by the run clock; sky-event spawns wait until it closes
	while riftStash and riftNext <= #riftPlan and riftPlan[riftNext].appearAt <= hazardClock do
		local es = riftPlan[riftNext]
		riftNext += 1
		if hazardClock < es.leaveAt then
			local l = activate(es.spawn, es)
			if math.abs(l.x - camX) < VIEW_X and math.abs(l.y - camY) < VIEW_Y then
				playBlinkFx(blinkFx[3], l.x, l.y, l.rarity.color)
			end
		end
	end
	while not riftStash and eventNext <= #eventPlan.list and eventPlan.list[eventNext].appearAt <= hazardClock do
		local es = eventPlan.list[eventNext]
		eventNext += 1
		if hazardClock < es.leaveAt then
			local l = activate(es.spawn, es)
			if math.abs(l.x - camX) < VIEW_X and math.abs(l.y - camY) < VIEW_Y then
				playBlinkFx(blinkFx[3], l.x, l.y, EMBER_ORANGE)
			end
		end
	end
	local ringUsed = 0
	local allowLights = Quality.allowOptionalLights()
	local allowAmbientHl = Quality.allowAmbientHighlights()
	table.clear(hlDists)
	table.clear(liveHlDist)
	local hlAlwaysOn = 0
	local callUsed = 0
	local bankUsed = 0
	local anyChasing = false
	local i = 1
	while i <= #live do
		local l = live[i]
		local leaveAt = l.leaveAt
		if leaveAt and hazardClock >= leaveAt and not l.caught and not l.pending and l.leaving <= 0 then
			CreatureSimClient.rejectCatch(l, "late") -- the shower is over: it surfs away
		end
		if l.regrab > 0 then
			l.regrab = math.max(0, l.regrab - dt)
		end
		local sched = l.phaser
		if sched and not l.caught and not l.pending and l.leaving <= 0 then
			l.phaserTime += dt
			local prevState = l.phaserState
			local sample = PhaserRhythm.sample(sched, l.phaserTime)
			l.phaserState = sample.state
			l.phaserAlpha = sample.alpha
			l.phaserTargetable = sample.targetable
			l.phaserTell = sample.tell
			if prevState == "visible" and sample.state == "fadeOut" then
				l.beamed = false
				if l.model then
					playBlinkFx(phaseFx[1], l.x, l.y, l.rarity.color)
				end
			end
			if sample.jumpIndex > l.phaserJump then
				l.phaserJump = sample.jumpIndex
				local jumpX, jumpY = PhaserRhythm.jumpTarget(sched, sample.jumpIndex, l.x, l.y, l.zoneFrom, l.zoneTo)
				l.x, l.y = jumpX, jumpY
				l.px, l.py = jumpX, jumpY -- no velocity spike from the phase jump
				l.svx, l.svy = 0, 0
				if math.abs(l.x - camX) < VIEW_X and math.abs(l.y - camY) < VIEW_Y then
					playBlinkFx(phaseFx[2], l.x, l.y, l.rarity.color)
				end
			end
		end
		if l.vanish > 0 then
			-- shrinking out at the old spot; then jump and pop in at the new one
			l.vanish -= dt
			if l.vanish <= 0 then
				l.vanish = 0
				l.x, l.y = l.blinkToX, l.blinkToY
				l.px, l.py = l.x, l.y -- no velocity spike from the jump
				l.svx, l.svy = 0, 0
				l.appear = 0
				playBlinkFx(blinkFx[2], l.x, l.y, l.rarity.color)
			end
		elseif l.appear < 1 then
			l.appear = math.min(1, l.appear + dt / EB.appearTime)
		end
		if l.caught then
			-- intake: corkscrew along the beam line to the nozzle (accelerating), then swallowed
			l.intake = math.min(1, l.intake + dt / INTAKE_TIME)
			local t = l.intake * l.intake
			local nx, ny = nozzle.X - ORIGIN.X, nozzle.Y - ORIGIN.Y
			local dx, dy = l.intakeFrom.X - nx, l.intakeFrom.Y - ny
			-- centre travels the straight beam line; the offset swings around it and shrinks
			local ang = l.intake * 9
			local rad = math.sin(l.intake * math.pi) * 2.5 * (1 - l.intake)
			local len = math.max(0.01, math.sqrt(dx * dx + dy * dy))
			local px, py = -dy / len, dx / len -- perpendicular to the beam
			l.x = nx + dx * (1 - t) + px * rad * math.cos(ang)
			l.y = ny + dy * (1 - t) + py * rad * math.sin(ang)
			if l.intake >= 1 then
				l.done = true
				if flash and flashLight and flashEmitter then
					flash.CFrame = CFrame.new(nozzle)
					flashLight.Brightness = 6
					flashLight.Enabled = true
					flashLeft = FLASH_TIME
					flashEmitter:Emit(8)
				end
				local info = l.catchInfo
				if info then
					CatchEvents.Landed:Fire(info)
				end
			end
		elseif l.leaving > 0 then
			-- refused for good: fly away from the drone (and a bit up), then gone
			l.leaving -= dt
			local dx, dy = l.x - droneX, l.y - droneY
			local d = math.max(0.01, math.sqrt(dx * dx + dy * dy))
			l.x += dx / d * LEAVE_SPEED * dt
			l.y += (dy / d * LEAVE_SPEED * 0.75 + 2) * dt
			if l.leaving <= 0 then
				l.done = true
			end
		elseif not l.pending and l.vanish <= 0 and l.phaserState ~= "phased" then
			stepBehaviour(l, dt, droneX, droneY, droneSpeed)
		end

		if l.ghostLeft > 0 then
			l.ghostLeft -= dt
			if l.ghostLeft <= 0 then
				l.done = true
				ghostCount -= 1
			end
		end
		if l.done then
			setConcealed(l, false)
			release(l)
			live[i] = live[#live]
			live[#live] = nil
			continue
		end
		if not l.caught and l.leaving <= 0 and l.aggroState == "chase" then
			anyChasing = true
		end
		if l.burrowState ~= "" and not l.done then
			if
				bankUsed < #burrowBanks
				and math.abs(l.burrowHomeX - camX) < VIEW_X
				and math.abs(l.burrowHomeY - camY) < VIEW_Y
			then
				bankUsed += 1
				local bankBob = math.sin(l.ph * 1.6) * 0.22
				local peekJiggle = if l.burrowState == "peek" then math.sin(l.burrowPeekU * math.pi * 6) * 0.22 else 0
				local bankAlpha = if l.caught then l.intake elseif l.leaving > 0 then 1 - l.leaving / LEAVE_TIME else 0
				placeBurrowBank(
					burrowBanks[bankUsed],
					l.spawn.id % #SkyArt.clouds + 1,
					bankAlpha,
					l.burrowHomeX + peekJiggle,
					l.burrowHomeY + bankBob
				)
			end
		end

		-- render only near the camera (and not while phased out or burrowed)
		local renderAlpha = l.phaserAlpha * l.burrowAlpha
		local near = l.revealed
			and not l.packConcealed
			and renderAlpha > 0.01
			and math.abs(l.x - camX) < VIEW_X
			and math.abs(l.y - camY) < VIEW_Y
		if near and not l.model then
			acquire(l)
		elseif not near and l.model then
			release(l)
		end
		-- 3D heading from the actual motion (behaviour + beam pull), smoothed
		if dt > 0 then
			local k = 1 - math.exp(-6 * dt)
			l.svx += ((l.x - l.px) / dt - l.svx) * k
			l.svy += ((l.y - l.py) / dt - l.svy) * k
		end
		l.px, l.py = l.x, l.y

		local root = l.root
		if root then
			local isHeavy = l.def.behavior == "Heavy"
			local turnRate = if isHeavy then 2.5 else 5
			-- facing: follow horizontal motion (hysteresis); while pulled it strains AWAY from the drone
			if l.beamed or l.pending then
				l.facing = if droneX >= l.x then -1 else 1
			elseif l.svx > 0.6 then
				l.facing = 1
			elseif l.svx < -0.6 then
				l.facing = -1
			end
			-- yaw passes through the camera side (-pi/2) when turning, so it turns toward us
			local targetYaw = if l.facing >= 0 then YAW_RIGHT else YAW_LEFT
			l.yaw += (targetYaw - l.yaw) * (1 - math.exp(-turnRate * dt))
			-- pitch: nose up when rising, down when sinking (beam pull = straining away)
			local vx, vy = math.abs(l.svx), l.svy
			if l.beamed or l.pending then
				vy = -vy
			end
			local targetPitch = math.clamp(math.atan2(vy, math.max(vx, 2)), -MAX_PITCH, MAX_PITCH)
			if isHeavy then
				targetPitch = math.clamp(targetPitch - 0.16, -MAX_PITCH, MAX_PITCH)
			end
			l.pitch += (targetPitch - l.pitch) * (1 - math.exp(-turnRate * dt))
			-- bank into turns (fast yaw change) + gentle idle roll (Heavy sags, disguised Mimic wiggles)
			local bob = math.sin(l.ph * 2.2) * 0.25
			local idleRoll = math.sin(l.ph * 1.6) * 0.06
			if isHeavy then
				bob = math.sin(l.ph * 1.15) * 0.32 - 0.16 * math.abs(math.sin(l.ph * 0.575))
				idleRoll = math.sin(l.ph * 0.85) * 0.09
			elseif l.mimicState == "disguised" then
				bob = math.sin(l.ph * 1.4) * 0.15
				idleRoll = math.sin(l.ph * 1.1) * 0.03
			end
			local wiggleRoll = 0
			if l.mimicState == "disguised" and l.mimicWiggleLeft > 0 then
				local wu = 1 - l.mimicWiggleLeft / MIMIC_WIGGLE_TIME
				wiggleRoll = math.sin(wu * math.pi * 6) * 0.42 * (1 - wu * 0.3)
			elseif l.aggroState == "telegraph" then
				wiggleRoll = math.sin(l.ph * 42) * 0.2
			elseif l.burrowState == "peek" then
				wiggleRoll = math.sin(l.burrowPeekU * math.pi * 6) * 0.32
			elseif l.callSingLeft > 0 then
				local su = 1 - l.callSingLeft / CALL_SING_TIME
				wiggleRoll = math.sin(su * math.pi * 4) * 0.14
			end
			local roll = idleRoll + wiggleRoll + math.clamp((targetYaw - l.yaw) * 0.25, -0.35, 0.35)
			-- squash & stretch: bulge back first, stretch while flying in, squash at the intake
			local shrink = 1
			local stretchPitch, stretchRoll = 0, 0
			if l.caught then
				local u = l.intake
				if u < 0.2 then
					shrink = 1 + 0.18 * math.sin(u / 0.2 * math.pi * 0.5) -- wind-up bulge
				else
					local v = (u - 0.2) / 0.8
					shrink = 1.18 * (1 - v * v) * (1 + 0.12 * math.sin(v * math.pi * 3)) + 0.05 * v * v
				end
				-- lean into the pull and tumble
				stretchPitch = math.sin(u * math.pi) * 0.5
				stretchRoll = u * u * 5
			end
			-- beamed: faster, bigger wobble as the pull locks in (Heavy = slower, heavier heave)
			local wobble = 0
			local heavyRoll = 0
			if l.beamed then
				local pr = math.clamp(l.progress, 0, 1)
				local lean = math.clamp(math.atan2(droneY - l.y, math.max(math.abs(droneX - l.x), 2)), -0.6, 0.6)
				if isHeavy then
					wobble = math.sin(l.ph * (10 + 8 * pr)) * (0.09 + 0.14 * pr) * pr + lean * 0.1 * pr - 0.14 * pr
					heavyRoll = math.cos(l.ph * (9 + 7 * pr)) * (0.08 + 0.12 * pr) * pr
				else
					wobble = math.sin(l.ph * (30 + 25 * pr)) * (0.04 + 0.08 * pr) * pr + lean * 0.25 * pr
				end
			end
			local cf = CFrame.new(behindPlane(l.x, l.y + bob))
				* CAM_PITCH
				* CFrame.Angles(0, l.yaw, 0)
				* CFrame.Angles(roll + heavyRoll + stretchRoll, 0, l.pitch + wobble + stretchPitch)
			root.CFrame = cf
			-- flee trail (#431): switched after the move, so a model just taken from the pool
			-- (parked far away) never draws a streak to its spot
			local fl = l.flee
			setFleeTrail(l, fl ~= nil and fl.t >= FleeMotion.WINDUP)
			local restScale = l.scale * camScaleK
			local targetScale = restScale
			local snapScale = false
			if l.caught then
				-- intake pulse (scale is restored on release)
				targetScale = math.max(0.05, restScale * shrink)
			elseif l.leaving > 0 then
				-- flying away: shrink out (eased), scale is restored on release
				local k = l.leaving / LEAVE_TIME
				targetScale = math.max(0.05, restScale * k * (2 - k))
			elseif l.vanish > 0 or l.appear < 1 then
				-- blink: shrink out, then pop back in with a small overshoot
				local a = l.appear
				local b = if l.vanish > 0
					then l.vanish / EB.vanishTime
					else 1 - (1 - a) ^ 3 + 0.3 * math.sin(a * math.pi) * (1 - a)
				targetScale = math.max(0.05, restScale * b)
			elseif l.phaserAlpha < 1 then
				targetScale = math.max(0.05, restScale * (0.85 + 0.15 * l.phaserAlpha))
			elseif l.mimicState == "disguised" then
				local wigScale = 1
				if l.mimicWiggleLeft > 0 then
					local wu = 1 - l.mimicWiggleLeft / MIMIC_WIGGLE_TIME
					wigScale = 1 + 0.12 * math.sin(wu * math.pi * 2)
				end
				targetScale = math.max(0.05, restScale * MIMIC_DISGUISE_SCALE * wigScale)
			elseif l.mimicState ~= "" and l.mimicRevealPop < 1 then
				local pop = l.mimicRevealPop
				local basePop = MIMIC_DISGUISE_SCALE + (1 - MIMIC_DISGUISE_SCALE) * pop
				local kPop = basePop + 0.16 * math.sin(pop * math.pi)
				targetScale = math.max(0.05, restScale * kPop)
			elseif l.aggroState == "telegraph" then
				local tu = 1 - math.clamp(l.aggroTimer / AGGRO_TELEGRAPH_TIME, 0, 1)
				targetScale = math.max(0.05, restScale * (1 + 0.14 * math.sin(tu * math.pi)))
			elseif l.burrowState == "peek" then
				targetScale = math.max(0.05, restScale * (0.82 + 0.18 * l.burrowPeekU))
			elseif l.callSingLeft > 0 then
				local su = 1 - l.callSingLeft / CALL_SING_TIME
				targetScale = math.max(0.05, restScale * (1 + 0.1 * math.sin(su * math.pi * 4)))
			elseif l.fleeScale ~= 1 then
				targetScale = math.max(0.05, restScale * l.fleeScale) -- flee squash/stretch (#431)
			else
				snapScale = l.appliedScale ~= restScale
			end
			if snapScale or math.abs(targetScale - l.appliedScale) >= SCALE_EPS then
				(l.model :: Model):ScaleTo(targetScale)
				l.appliedScale = targetScale
			end
			local alphaDiff = math.abs(renderAlpha - l.appliedAlpha)
			if alphaDiff >= ALPHA_EPS or (renderAlpha >= 1 and l.appliedAlpha < 1) then
				applyAlpha(l, renderAlpha)
			end
			if l.aggroState ~= "" or l.role ~= "" then
				local glowDiff = math.abs(l.aggroGlow - l.appliedAggroGlow)
				if
					glowDiff >= AGGRO_GLOW_EPS
					or (l.aggroGlow <= 0 and l.appliedAggroGlow > 0)
					or (l.aggroGlow >= 1 and l.appliedAggroGlow < 1)
				then
					applyAggroGlow(l, l.aggroGlow)
				end
			end
			local showTell = l.phaserTell > 0 and not l.caught and not l.pending and l.leaving <= 0
			if showTell and ringUsed < #phaseRings then
				ringUsed += 1
				local ring = phaseRings[ringUsed]
				local ringSize = 9.2 - 3.6 * l.phaserTell
				ring.part.CFrame = CFrame.new(ORIGIN.X + l.x, ORIGIN.Y + l.y + bob, ORIGIN.Z)
				ring.bb.Size = UDim2.fromScale(ringSize, ringSize)
				ring.stroke.Color = l.rarity.color:Lerp(WHITE, 0.45)
				ring.stroke.Transparency = 1 - math.sin(l.phaserTell * math.pi) * 0.85
				ring.bb.Enabled = true
			end
			local showCall = l.callSingLeft > 0 and not l.caught and not l.pending and l.leaving <= 0
			if showCall and callUsed < #callRings then
				local su = 1 - l.callSingLeft / CALL_SING_TIME
				callUsed += 1
				local ring = callRings[callUsed]
				local ringSize = 3.5 + 16.5 * su
				ring.part.CFrame = CFrame.new(ORIGIN.X + l.x, ORIGIN.Y + l.y + bob, ORIGIN.Z)
				ring.bb.Size = UDim2.fromScale(ringSize, ringSize)
				ring.stroke.Color = l.def.color:Lerp(WHITE, 0.35)
				ring.stroke.Transparency = 0.15 + 0.85 * (su * su)
				ring.bb.Enabled = true
				if su > 0.25 and callUsed < #callRings then
					local su2 = (su - 0.25) / 0.75
					callUsed += 1
					local ring2 = callRings[callUsed]
					local ringSize2 = 3.0 + 13.0 * su2
					ring2.part.CFrame = CFrame.new(ORIGIN.X + l.x, ORIGIN.Y + l.y + bob, ORIGIN.Z)
					ring2.bb.Size = UDim2.fromScale(ringSize2, ringSize2)
					ring2.stroke.Color = l.def.color:Lerp(WHITE, 0.55)
					ring2.stroke.Transparency = 0.25 + 0.75 * (su2 * su2)
					ring2.bb.Enabled = true
				end
			end
			if l.embers then
				-- the trail stops while it pops in, is swallowed or flies away; the glow follows the body
				local trailOn = not l.caught and l.leaving <= 0 and l.appear >= 1
				if l.embers.Enabled ~= trailOn then
					l.embers.Enabled = trailOn
				end
				local emberRate = Quality.particleRate(22)
				if l.embers.Rate ~= emberRate then
					l.embers.Rate = emberRate
				end
				local emberLight = l.emberLight
				if emberLight then
					if emberLight.Enabled ~= allowLights then
						emberLight.Enabled = allowLights
					end
					if allowLights then
						local k = if l.caught
							then 1 - l.intake
							elseif l.leaving > 0 then l.leaving / LEAVE_TIME
							else l.appear
						local b = EMBER_LIGHT * math.clamp(k, 0, 1) * renderAlpha
						if math.abs(b - l.emberBrightness) >= LIGHT_EPS then
							emberLight.Brightness = b
							l.emberBrightness = b
						end
					end
				end
			end
			if l.light and l.mimicState ~= "disguised" then
				local on = allowLights and renderAlpha > 0.02
				if l.light.Enabled ~= on then
					l.light.Enabled = on
				end
				if on then
					local baseBright = (0.6 + l.rarity.rank * 0.35) * (0.75 + 0.25 * math.sin(l.ph * 3))
					local pulse = baseBright * (1 + l.progress) * (1 + 0.6 * l.aggroGlow) * renderAlpha
					if math.abs(pulse - l.lightBrightness) >= LIGHT_EPS then
						l.light.Brightness = pulse
						l.lightBrightness = pulse
					end
				end
			end
			local m = l.model
			local meta = if m then modelMeta[m] else nil
			if meta and meta.highlight then
				local dx = l.x - droneX
				local dy = l.y - droneY
				local dSq = dx * dx + dy * dy
				if l.beamed or l.pending or l.caught then
					liveHlDist[l] = -1 -- catch target / intake: always outlined, outside the budget
					hlAlwaysOn += 1
				elseif allowAmbientHl then
					liveHlDist[l] = dSq
					table.insert(hlDists, dSq)
				end
			end
		end
		i += 1
	end
	-- Highlight budget shared with the aquarium and companions (nearest 24 on high, 8 on mid, none on
	-- low); every catch target / intake creature keeps its outline on every tier. The always-on count
	-- (those plus the drone's own Outline) shrinks the ambient budget under Roblox's 31 cap.
	Quality.reportHighlights("flight", hlDists, hlAlwaysOn + 1)
	local hlCutoff = Quality.highlightCutoff()
	for _, l in live do
		local m = l.model
		if m then
			local meta = modelMeta[m]
			if meta and meta.highlight then
				local dSq = liveHlDist[l]
				local want = dSq ~= nil and (dSq < 0 or dSq < hlCutoff)
				if meta.highlight.Enabled ~= want then
					meta.highlight.Enabled = want
				end
			end
		end
	end
	for rIdx = ringUsed + 1, #phaseRings do
		local ring = phaseRings[rIdx]
		if ring.bb.Enabled then
			ring.bb.Enabled = false
			ring.part.CFrame = HIDDEN
		end
	end
	for rIdx = callUsed + 1, #callRings do
		local ring = callRings[rIdx]
		if ring.bb.Enabled then
			ring.bb.Enabled = false
			ring.part.CFrame = HIDDEN
		end
	end
	for bIdx = bankUsed + 1, #burrowBanks do
		hideBurrowBank(burrowBanks[bIdx])
	end
	-- symbiote tethers (#285): a glowing bar between the pair while both are in the sky; once one
	-- is caught, the survivor's tether reaches for the drone and pulses fast (catch it now!)
	local tetherUsed = 0
	for _, p in packs do
		local a, b = p.core, p.members[1]
		if p.def.template ~= "Symbiotes" or tetherUsed >= #tethers or not a or not b then
			continue
		end
		local aIn, bIn = inFormation(a) and a.root ~= nil, inFormation(b) and b.root ~= nil
		local status = PackRules.symbioteStatus(p.state, packClock, p.def.params)
		local x1, y1, x2, y2
		if aIn and bIn then
			x1, y1, x2, y2 = a.x, a.y, b.x, b.y
		elseif status == "waiting" and (aIn or bIn) then
			local survivor = if aIn then a else b
			x1, y1, x2, y2 = survivor.x, survivor.y, droneX, droneY
		else
			continue
		end
		local pa = behindPlane(x1, y1, TETHER_EXTRA_Z)
		local pb = if aIn and bIn
			then behindPlane(x2, y2, TETHER_EXTRA_Z)
			else Vector3.new(ORIGIN.X + x2, ORIGIN.Y + y2, ORIGIN.Z - TETHER_EXTRA_Z)
		local len = (pb - pa).Magnitude
		if len > 0.05 then
			tetherUsed += 1
			local t = tethers[tetherUsed]
			local speed = if status == "waiting" then TETHER_FAST_PULSE else TETHER_SLOW_PULSE
			local pulse = 0.5 + 0.5 * math.sin(packClock * speed)
			t.a0.Position, t.a1.Position = pa, pb
			local color = a.rarity.color
			if t.color ~= color then
				-- only on a colour change (no per-frame ColorSequence)
				t.color = color
				t.core.Color = ColorSequence.new(color:Lerp(WHITE, 0.45))
				t.glow.Color = ColorSequence.new(color)
			end
			local w = TETHER_WIDTH + 0.1 * (pulse - 0.5)
			t.core.Width0, t.core.Width1 = w, w
			t.core.Brightness = 1.5 + 2.5 * pulse
			local gw = TETHER_GLOW_WIDTH * (0.8 + 0.4 * pulse)
			t.glow.Width0, t.glow.Width1 = gw, gw
			t.glow.Brightness = 1 + 2 * pulse
			if not t.on then
				t.on = true
				t.core.Enabled, t.glow.Enabled = true, true
			end
		end
	end
	for tIdx = tetherUsed + 1, #tethers do
		local t = tethers[tIdx]
		if t.on then
			t.on = false
			t.core.Enabled, t.glow.Enabled = false, false
		end
	end
	if anyChasing and not predatorMoodOn then
		predatorMoodOn = true
		Mood.request("Predator", "Danger")
	elseif not anyChasing and predatorMoodOn then
		predatorMoodOn = false
		Mood.release("Predator")
	end
end

return CreatureSimClient
