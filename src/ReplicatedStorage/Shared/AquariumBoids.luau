--!strict
-- AquariumBoids (Stage 6 #211): pure 3D boid steering for creatures swimming inside
-- the Galaxy Aquarium dome (a half-sphere above floorY with inner radius `radius`).
-- Coordinates are local to the dome's Center part (worldPos = centerPos + boid.pos).
-- No instances, no CFrame: covered by scripts/tests/AquariumBoids.spec.luau.

export type Dome = {
	radius: number, -- inner dome radius (studs)
	floorY: number, -- floor height relative to dome center (0 = hemisphere equator)
	margin: number?, -- keep-away margin from glass shell and floor (studs)
}

export type Params = {
	minSpeed: number,
	maxSpeed: number,
	maxAccel: number,
	sepRadius: number,
	neighborRadius: number,
	sepWeight: number,
	alignWeight: number,
	cohesionWeight: number,
	wanderWeight: number,
	wallWeight: number,
	wallSoftZone: number,
	verticalDamp: number,
	turnSmooth: number,
	bankFactor: number,
	maxBank: number,
	maxPitch: number,
}

export type Boid = {
	id: string,
	pos: Vector3,
	vel: Vector3,
	yaw: number, -- heading around Y (+X forward: atan2(-vz, vx))
	pitch: number, -- nose up/down (positive = up)
	bank: number, -- roll into turns (rad)
	phase: number, -- gentle wander + bob phase (rad)
	speedMult: number, -- per-creature speed variation
}

local TWO_PI = math.pi * 2
local DEFAULT_MARGIN = 2.2
local MAX_DT = 0.1

local DEFAULT_PARAMS: Params = {
	minSpeed = 1.6,
	maxSpeed = 3.4,
	maxAccel = 4.2,
	sepRadius = 5.2,
	neighborRadius = 11.5,
	sepWeight = 3.2,
	alignWeight = 0.7,
	cohesionWeight = 0.42,
	wanderWeight = 0.85,
	wallWeight = 5.8,
	wallSoftZone = 3.4,
	verticalDamp = 0.65,
	turnSmooth = 3.6,
	bankFactor = 0.34,
	maxBank = 0.36,
	maxPitch = 0.46,
}

local AquariumBoids = {}
AquariumBoids.DEFAULT_PARAMS = DEFAULT_PARAMS

local function wrapAngle(a: number): number
	while a > math.pi do
		a -= TWO_PI
	end
	while a < -math.pi do
		a += TWO_PI
	end
	return a
end

-- Effective usable dome bounds: inner radius and minimum Y after applying safety margin.
local function boundsOf(dome: Dome): (number, number)
	local rawR = if dome.radius == dome.radius and dome.radius > 1 then dome.radius else 10
	local rawFloor = if dome.floorY == dome.floorY then dome.floorY else 0
	local reqMargin = if dome.margin ~= nil and dome.margin == dome.margin
		then math.max(0, dome.margin)
		else DEFAULT_MARGIN
	local margin = math.min(reqMargin, rawR * 0.35)
	local innerR = math.max(0.75, rawR - margin)
	local minY = rawFloor + margin
	if minY > innerR - 0.5 then
		minY = math.min(rawFloor, innerR - 0.5)
	end
	return innerR, minY
end

-- Deterministic positive integer seed from a string uid (FNV-1a 32-bit).
function AquariumBoids.seedFromUid(uid: string): number
	local h = 2166136261
	for i = 1, #uid do
		h = bit32.bxor(h, string.byte(uid, i))
		h = (h * 16777619) % 4294967296
	end
	if h == 0 then
		h = 1
	end
	return h
end

-- Returns true if `pos` (relative to dome center) lies inside the dome volume.
-- Pass `strictMargin = true` to test against the margin-inset safe volume.
function AquariumBoids.isInside(pos: Vector3, dome: Dome, strictMargin: boolean?): boolean
	if pos.X ~= pos.X or pos.Y ~= pos.Y or pos.Z ~= pos.Z then
		return false
	end
	if strictMargin then
		local innerR, minY = boundsOf(dome)
		return pos.Magnitude <= innerR + 1e-4 and pos.Y >= minY - 1e-4
	end
	return pos.Magnitude <= dome.radius + 1e-4 and pos.Y >= dome.floorY - 1e-4
end

-- Clamp a position (and deflect outward velocity) strictly inside the safe dome volume.
local function contain(pos: Vector3, vel: Vector3, innerR: number, minY: number): (Vector3, Vector3)
	local p = pos
	local v = vel

	if p.Y < minY then
		p = Vector3.new(p.X, minY, p.Z)
		if v.Y < 0 then
			v = Vector3.new(v.X, -v.Y * 0.35, v.Z)
		end
	end

	local r = p.Magnitude
	if r > innerR and r > 1e-6 then
		local n = p / r
		p = n * innerR
		local outward = v:Dot(n)
		if outward > 0 then
			v = v - n * (outward * 1.25)
		end
	end

	if p.Y < minY then
		p = Vector3.new(p.X, minY, p.Z)
		local maxHorizSq = math.max(0, innerR * innerR - minY * minY)
		local horizSq = p.X * p.X + p.Z * p.Z
		if horizSq > maxHorizSq and horizSq > 1e-6 then
			local scale = math.sqrt(maxHorizSq / horizSq)
			p = Vector3.new(p.X * scale, minY, p.Z * scale)
		end
		if v.Y < 0 then
			v = Vector3.new(v.X, -v.Y * 0.35, v.Z)
		end
	end

	return p, v
end

-- Deterministically spawn a boid comfortably inside the dome.
function AquariumBoids.spawn(id: string, dome: Dome, seed: number, params: Params?): Boid
	local cfg = params or DEFAULT_PARAMS
	local innerR, minY = boundsOf(dome)
	local rng = Random.new(seed)

	local maxSpawnY = math.max(minY + 0.1, innerR * 0.78)
	local y = rng:NextNumber(minY, maxSpawnY)
	local maxHoriz = math.sqrt(math.max(0, innerR * innerR - y * y)) * 0.75
	local angle = rng:NextNumber(0, TWO_PI)
	local dist = math.sqrt(rng:NextNumber(0, 1)) * maxHoriz
	local pos = Vector3.new(math.cos(angle) * dist, y, math.sin(angle) * dist)

	local speedMult = rng:NextNumber(0.85, 1.15)
	local initSpeed = (cfg.minSpeed + cfg.maxSpeed) * 0.5 * speedMult
	local heading = rng:NextNumber(-math.pi, math.pi)
	local initPitch = rng:NextNumber(-0.15, 0.15)
	local cosP = math.cos(initPitch)
	local vel = Vector3.new(math.cos(heading) * cosP, math.sin(initPitch), -math.sin(heading) * cosP) * initSpeed

	pos, vel = contain(pos, vel, innerR, minY)

	local horiz = math.sqrt(vel.X * vel.X + vel.Z * vel.Z)
	local yaw = if horiz > 1e-4 then math.atan2(-vel.Z, vel.X) else heading
	local pitch = math.clamp(math.atan2(vel.Y, math.max(horiz, 0.2)), -cfg.maxPitch, cfg.maxPitch)

	return {
		id = id,
		pos = pos,
		vel = vel,
		yaw = yaw,
		pitch = pitch,
		bank = 0,
		phase = rng:NextNumber(0, TWO_PI),
		speedMult = speedMult,
	}
end

-- Advance all boids in place by `dt` seconds.
function AquariumBoids.step(boids: { Boid }, dome: Dome, dt: number, params: Params?)
	local count = #boids
	if count == 0 or dt <= 0 or dt ~= dt then
		return
	end
	local stepDt = math.min(dt, MAX_DT)
	local cfg = params or DEFAULT_PARAMS
	local innerR, minY = boundsOf(dome)
	local sepRadSq = cfg.sepRadius * cfg.sepRadius
	local neighRadSq = cfg.neighborRadius * cfg.neighborRadius
	local softZone = math.min(cfg.wallSoftZone, innerR * 0.45)

	-- Snapshot positions & velocities so order of updates doesn't bias forces.
	local snapPos: { Vector3 } = table.create(count)
	local snapVel: { Vector3 } = table.create(count)
	for i = 1, count do
		snapPos[i] = boids[i].pos
		snapVel[i] = boids[i].vel
	end

	local rotAlpha = 1 - math.exp(-cfg.turnSmooth * stepDt)
	local bankAlpha = 1 - math.exp(-cfg.turnSmooth * 0.8 * stepDt)

	for i = 1, count do
		local b = boids[i]
		local pos = snapPos[i]
		local vel = snapVel[i]

		local sep = Vector3.zero
		local alignSum = Vector3.zero
		local cohSum = Vector3.zero
		local neighbors = 0

		for j = 1, count do
			if j ~= i then
				local diff = pos - snapPos[j]
				local dSq = diff:Dot(diff)
				if dSq <= 1e-6 then
					-- Deterministic nudge when two boids share a point.
					local ang = (i * 1.6180339 + j * 0.7548776) % TWO_PI
					sep += Vector3.new(math.cos(ang), 0.25, math.sin(ang))
				else
					if dSq < sepRadSq then
						local d = math.sqrt(dSq)
						local t = 1 - d / cfg.sepRadius
						sep += (diff / d) * (t * t)
					end
					if dSq < neighRadSq then
						alignSum += snapVel[j]
						cohSum += snapPos[j]
						neighbors += 1
					end
				end
			end
		end

		local align = Vector3.zero
		local coh = Vector3.zero
		if neighbors > 0 then
			local avgVel = alignSum / neighbors
			if avgVel.Magnitude > 1e-4 then
				align = avgVel.Unit - vel.Unit
			end
			local toCenter = (cohSum / neighbors) - pos
			if toCenter.Magnitude > 1e-4 then
				coh = toCenter / cfg.neighborRadius
			end
		end

		-- Smooth deterministic 3D wander (gentle, calm swimming arcs).
		b.phase = (b.phase + stepDt * (0.42 + 0.14 * b.speedMult)) % (TWO_PI * 100)
		local p1 = b.phase
		local wander = Vector3.new(
			math.cos(p1 * 0.73 + i * 1.3),
			math.sin(p1 * 0.41 + i * 2.1) * 0.45,
			math.sin(p1 * 0.67 + i * 0.9)
		)
		if wander.Magnitude > 1e-4 then
			wander = wander.Unit
		end

		-- Soft avoidance of glass dome shell and floor.
		local wall = Vector3.zero
		local r = pos.Magnitude
		if softZone > 1e-4 then
			if r > innerR - softZone and r > 1e-5 then
				local u = math.clamp((r - (innerR - softZone)) / softZone, 0, 1.5)
				wall -= (pos / r) * (cfg.wallWeight * u * u)
			end
			local aboveFloor = pos.Y - minY
			if aboveFloor < softZone then
				local u = math.clamp((softZone - aboveFloor) / softZone, 0, 1.5)
				wall += Vector3.new(0, cfg.wallWeight * u * u, 0)
			end
			local nearTop = pos.Y - (innerR - softZone * 0.65)
			if nearTop > 0 then
				local u = math.clamp(nearTop / (softZone * 0.65), 0, 1.5)
				wall -= Vector3.new(0, cfg.wallWeight * 0.6 * u * u, 0)
			end
		end

		local social = sep * cfg.sepWeight
			+ align * cfg.alignWeight
			+ coh * cfg.cohesionWeight
			+ wander * cfg.wanderWeight
		-- Keep social steering mostly graceful & horizontal; let wall avoidance act fully in Y.
		social = Vector3.new(social.X, social.Y * cfg.verticalDamp, social.Z)
		local accel = social + wall
		local accelMag = accel.Magnitude
		local accelCap = cfg.maxAccel + wall.Magnitude
		if accelMag > accelCap and accelMag > 1e-5 then
			accel = accel * (accelCap / accelMag)
		end

		local nextVel = vel + accel * stepDt
		local minSpd = cfg.minSpeed * b.speedMult
		local maxSpd = cfg.maxSpeed * b.speedMult
		local spd = nextVel.Magnitude
		if spd < 1e-4 then
			nextVel = Vector3.new(math.cos(b.yaw) * minSpd, 0, -math.sin(b.yaw) * minSpd)
		elseif spd < minSpd then
			nextVel = nextVel * (minSpd / spd)
		elseif spd > maxSpd then
			nextVel = nextVel * (maxSpd / spd)
		end

		local nextPos = pos + nextVel * stepDt
		nextPos, nextVel = contain(nextPos, nextVel, innerR, minY)

		b.pos = nextPos
		b.vel = nextVel

		-- Smooth orientation: face travel direction (+X forward), gentle pitch, bank into turns.
		local horiz = math.sqrt(nextVel.X * nextVel.X + nextVel.Z * nextVel.Z)
		local targetYaw = if horiz > 0.05 then math.atan2(-nextVel.Z, nextVel.X) else b.yaw
		local dYaw = wrapAngle(targetYaw - b.yaw)
		local prevYaw = b.yaw
		b.yaw = wrapAngle(b.yaw + dYaw * rotAlpha)
		local yawRate = wrapAngle(b.yaw - prevYaw) / stepDt

		local targetPitch = math.clamp(math.atan2(nextVel.Y, math.max(horiz, 0.25)), -cfg.maxPitch, cfg.maxPitch)
		b.pitch += (targetPitch - b.pitch) * rotAlpha

		local targetBank = math.clamp(-yawRate * cfg.bankFactor, -cfg.maxBank, cfg.maxBank)
		b.bank += (targetBank - b.bank) * bankAlpha
	end
end

return AquariumBoids
