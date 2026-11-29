--!strict
-- ZeroGRules (Stage 6 #223): pure maths for zero-g swimming inside the Galaxy Aquarium dome.
-- The dome is a sphere (inner radius `radius`) cut by a floor plane at `floorY`; positions are
-- relative to the dome's Center part (rel = worldPos - center.Position), like AquariumBoids.
-- The entrance is a doorway in the shell near the floor, facing `entranceDir` (horizontal).
--
--   ZeroGRules.isInside(rel, dome, p)        far enough inside to switch zero-g on
--   ZeroGRules.inDoorway(rel, dome, p)       inside the doorway sector (no soft wall there)
--   ZeroGRules.shouldExit(rel, dome, p)      leaving through the doorway (or somehow outside)
--   ZeroGRules.stepAlpha(alpha, target, dt, p) linear blend 0..1 toward target over p.easeTime
--   ZeroGRules.ease(alpha)                   smoothstep of the blend
--   ZeroGRules.wish(camLook, camRight, fwd, right, up)  camera-relative swim direction (|w| <= 1)
--   ZeroGRules.step(vel, wish, rel, dome, dt, alpha, p)  next velocity: accel/drag, fading
--                                            gravity, soft walls/floor and hard no-pass clamps
--   ZeroGRules.pose(vel, lastYaw, alpha, p)  yaw + forward lean for the character
-- No instances, no CFrame: covered by scripts/tests/ZeroGRules.spec.luau.

export type Dome = {
	radius: number, -- inner radius of the glass (studs)
	floorY: number, -- floor height relative to the Center (negative = below the centre)
	entranceDir: Vector3, -- horizontal unit vector from the Center toward the entrance
}

export type Params = {
	easeTime: number, -- seconds to blend in/out of zero-g
	enterInset: number, -- switch on once this far inside the glass
	exitInset: number, -- in the doorway, switch off once closer than this to the glass
	doorHalfAngle: number, -- radians around entranceDir counted as the doorway
	doorHeight: number, -- doorway height above the floor (studs)
	maxSpeed: number, -- full-input swim speed (studs/s)
	maxVertical: number, -- full up/down speed (studs/s)
	accel: number, -- 1/s, how fast velocity follows the input
	drag: number, -- 1/s, how fast you coast to a stop with no input
	gravity: number, -- studs/s^2 at alpha = 0
	bodyMargin: number, -- keep the root part this far inside the glass (studs)
	wallSoftZone: number, -- soft push starts this far before the hard limit (studs)
	wallPush: number, -- studs/s^2 of soft push at the hard limit
	floorHard: number, -- root part never goes below floorY + floorHard
	floorSoft: number, -- floating height the floor spring lifts you to
	floorPush: number, -- studs/s^2 of floor spring per stud below floorSoft
	maxCorrection: number, -- cap on the hard clamps' push-back speed (studs/s): no pops
	maxLean: number, -- forward lean at full speed (rad)
	verticalLean: number, -- extra lean from climbing/diving at full vertical speed (rad)
	bobAmp: number, -- idle bob amplitude (studs)
	bobPeriod: number, -- idle bob period (s)
}

local DEFAULTS: Params = {
	easeTime = 0.6,
	enterInset = 3,
	exitInset = 2.4,
	doorHalfAngle = math.rad(32),
	doorHeight = 9,
	maxSpeed = 11,
	maxVertical = 8,
	accel = 2.2,
	drag = 1.3,
	gravity = 196.2,
	bodyMargin = 3,
	wallSoftZone = 4,
	wallPush = 60,
	floorHard = 2.6,
	floorSoft = 4.6,
	floorPush = 14,
	maxCorrection = 8,
	maxLean = math.rad(38),
	verticalLean = math.rad(22),
	bobAmp = 0.35,
	bobPeriod = 3.4,
}

local MAX_DT = 0.1
local EPS = 1e-6

local ZeroGRules = {}
ZeroGRules.DEFAULTS = DEFAULTS

local function finite(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z and v.Magnitude < math.huge
end

local function horizontal(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- true when `rel` is well inside the dome volume (zero-g may switch on)
function ZeroGRules.isInside(rel: Vector3, dome: Dome, p: Params): boolean
	if not finite(rel) then
		return false
	end
	return rel.Magnitude < dome.radius - p.enterInset and rel.Y > dome.floorY + 0.5
end

-- true inside the doorway sector: within doorHalfAngle of the entrance direction and below the
-- top of the door. The soft wall is off here so you can swim or walk out.
function ZeroGRules.inDoorway(rel: Vector3, dome: Dome, p: Params): boolean
	if not finite(rel) then
		return false
	end
	if rel.Y - dome.floorY > p.doorHeight then
		return false
	end
	local h = horizontal(rel)
	if h.Magnitude < EPS then
		return false
	end
	local dir = horizontal(dome.entranceDir)
	if dir.Magnitude < EPS then
		return false
	end
	return h.Unit:Dot(dir.Unit) >= math.cos(p.doorHalfAngle)
end

-- true when zero-g should ease off: at the doorway near the glass, or outside the volume
function ZeroGRules.shouldExit(rel: Vector3, dome: Dome, p: Params): boolean
	if not finite(rel) then
		return true
	end
	local d = rel.Magnitude
	if d > dome.radius + 1 or rel.Y < dome.floorY - 1 then
		return true
	end
	return ZeroGRules.inDoorway(rel, dome, p) and d > dome.radius - p.exitInset
end

function ZeroGRules.stepAlpha(alpha: number, target: number, dt: number, p: Params): number
	if not (dt > 0) then -- also rejects NaN
		return alpha
	end
	local rate = if p.easeTime > EPS then math.min(dt, MAX_DT) / p.easeTime else 1
	if alpha < target then
		return math.min(target, alpha + rate)
	end
	return math.max(target, alpha - rate)
end

function ZeroGRules.ease(alpha: number): number
	local a = math.clamp(alpha, 0, 1)
	return a * a * (3 - 2 * a)
end

-- Camera-relative swim direction. fwd/right are the stick/WASD axes (-1..1), up is -1..1.
-- Forward follows the full camera look (so looking up and pressing W swims up).
function ZeroGRules.wish(camLook: Vector3, camRight: Vector3, fwd: number, right: number, up: number): Vector3
	local w = camLook * fwd + camRight * right + Vector3.yAxis * up
	if not finite(w) then
		return Vector3.zero
	end
	local m = w.Magnitude
	if m > 1 then
		return w / m
	end
	return w
end

-- Next velocity for one frame. `alpha` is the zero-g blend (0 = normal gravity, 1 = zero-g).
function ZeroGRules.step(
	vel: Vector3,
	wish: Vector3,
	rel: Vector3,
	dome: Dome,
	dt: number,
	alpha: number,
	p: Params
): Vector3
	if not (dt > 0) then -- also rejects NaN
		return vel
	end
	dt = math.min(dt, MAX_DT)
	local v = if finite(vel) then vel else Vector3.zero
	local w = if finite(wish) then wish else Vector3.zero
	local k = ZeroGRules.ease(alpha)

	-- 1. follow the input with a soft exponential response (floaty, never jittery)
	local target = Vector3.new(w.X * p.maxSpeed, w.Y * p.maxVertical, w.Z * p.maxSpeed) * k
	local rate = if w.Magnitude > 0.05 then p.accel else p.drag
	v += (target - v) * (1 - math.exp(-rate * dt))

	-- 2. gravity fades out as zero-g blends in
	v -= Vector3.yAxis * (p.gravity * (1 - k) * dt)

	-- 3. soft wall: push back toward the centre near the glass (not in the doorway)
	local d = rel.Magnitude
	local limit = math.max(1, dome.radius - p.bodyMargin)
	-- outside the shell (walked out of the door, teleported) the dome exerts nothing
	local inShell = d <= dome.radius
	local doorway = ZeroGRules.inDoorway(rel, dome, p)
	local n = if d > EPS then rel / d else Vector3.zero
	if inShell and not doorway and d > EPS then
		local softStart = limit - p.wallSoftZone
		if d > softStart then
			local t = math.clamp((d - softStart) / math.max(p.wallSoftZone, EPS), 0, 1)
			v -= n * (p.wallPush * t * t * dt)
		end
	end

	-- 4. floor spring lifts you to a floating height (scaled by the blend so you settle on exit)
	local h = rel.Y - dome.floorY
	if inShell and h < p.floorSoft then
		v += Vector3.yAxis * (p.floorPush * (p.floorSoft - h) * k * dt)
	end

	-- 5. hard clamps: the next step never crosses the glass or the floor; push-back is capped
	if inShell and not doorway and d > EPS then
		local maxOut = math.max((limit - d) / dt, -p.maxCorrection)
		local out = v:Dot(n)
		if out > maxOut then
			v -= n * (out - maxOut)
		end
	end
	local minVy = math.min((p.floorHard - h) / dt, p.maxCorrection)
	if inShell and v.Y < minVy then
		v = Vector3.new(v.X, minVy, v.Z)
	end

	return v
end

-- Idle bob as a vertical velocity (studs/s) at time t; fades out while swimming fast.
function ZeroGRules.bob(t: number, speed: number, alpha: number, p: Params): number
	if p.bobPeriod <= EPS then
		return 0
	end
	local w = 2 * math.pi / p.bobPeriod
	local idle = 1 - math.clamp(speed / math.max(p.maxSpeed, EPS), 0, 1)
	return p.bobAmp * w * math.cos(w * t) * idle * ZeroGRules.ease(alpha)
end

-- Facing: yaw toward the horizontal swim direction (keeps lastYaw when nearly still) and a
-- forward lean that grows with speed, less when climbing and more when diving.
-- yaw follows CFrame.fromEulerAnglesYXZ(-lean, yaw, 0): LookVector = (-sin yaw, 0, -cos yaw).
function ZeroGRules.pose(vel: Vector3, lastYaw: number, alpha: number, p: Params): (number, number)
	if not finite(vel) then
		return lastYaw, 0
	end
	local hv = horizontal(vel)
	local hs = hv.Magnitude
	local yaw = lastYaw
	if hs > 0.6 then
		yaw = math.atan2(-hv.X, -hv.Z)
	end
	local speedT = math.clamp(hs / math.max(p.maxSpeed, EPS), 0, 1)
	local vertT = math.clamp(vel.Y / math.max(p.maxVertical, EPS), -1, 1)
	local lean = speedT * p.maxLean - vertT * p.verticalLean * speedT
	lean = math.clamp(lean, -p.verticalLean, p.maxLean + p.verticalLean)
	return yaw, lean * ZeroGRules.ease(alpha)
end

return ZeroGRules
