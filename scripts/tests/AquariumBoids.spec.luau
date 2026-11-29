--!strict
-- Unit tests for Shared/AquariumBoids (run with lune).
-- Run from the repo root:  lune run scripts/tests/AquariumBoids.spec.luau

local process = require("@lune/process")
local roblox = require("@lune/roblox")
local MockShared = require("./lib/MockShared")

local Vector3 = roblox.Vector3
local mock = MockShared.create()
local AquariumBoids = mock.require(mock.Shared.AquariumBoids)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end

local function nearVec(a: any, b: any, eps: number?): boolean
	local e = eps or 1e-6
	return math.abs(a.X - b.X) <= e and math.abs(a.Y - b.Y) <= e and math.abs(a.Z - b.Z) <= e
end

-- 1. seedFromUid is deterministic and distinguishes different uids
local s1 = AquariumBoids.seedFromUid("creature-alpha-1")
local s2 = AquariumBoids.seedFromUid("creature-alpha-1")
local s3 = AquariumBoids.seedFromUid("creature-beta-2")
check(s1 == s2 and s1 > 0, "seedFromUid is deterministic and positive")
check(s1 ~= s3, "seedFromUid differs for distinct uids")

-- 2. Spawn + multi-step simulation stays inside the dome (hemisphere floorY = 0)
local dome = { radius = 16, floorY = 0, margin = 2.2 }
local boids = {}
for i = 1, 10 do
	table.insert(boids, AquariumBoids.spawn("b" .. i, dome, AquariumBoids.seedFromUid("uid-" .. i)))
end

local allInsideSpawn = true
for _, b in boids do
	if not AquariumBoids.isInside(b.pos, dome, true) then
		allInsideSpawn = false
	end
end
check(allInsideSpawn, "all 10 spawned boids start inside the margin-inset dome")

-- Run 600 steps (10 seconds at 60 FPS) + several large dt spikes
local allInsideSteps = true
local allFinite = true
local maxBankSeen = 0
local maxPitchSeen = 0
for stepIdx = 1, 600 do
	local dt = if stepIdx % 120 == 0 then 0.5 else 1 / 60
	AquariumBoids.step(boids, dome, dt)
	for _, b in boids do
		if not AquariumBoids.isInside(b.pos, dome, true) then
			allInsideSteps = false
		end
		if
			b.pos.X ~= b.pos.X
			or b.pos.Y ~= b.pos.Y
			or b.pos.Z ~= b.pos.Z
			or b.vel.X ~= b.vel.X
			or b.yaw ~= b.yaw
			or b.pitch ~= b.pitch
			or b.bank ~= b.bank
		then
			allFinite = false
		end
		maxBankSeen = math.max(maxBankSeen, math.abs(b.bank))
		maxPitchSeen = math.max(maxPitchSeen, math.abs(b.pitch))
	end
end
check(allInsideSteps, "all 10 boids stay inside dome over 600 steps (including dt spikes)")
check(allFinite, "all boid positions, velocities and angles remain finite")
check(maxBankSeen <= AquariumBoids.DEFAULT_PARAMS.maxBank + 1e-4, "bank stays within maxBank")
check(maxPitchSeen <= AquariumBoids.DEFAULT_PARAMS.maxPitch + 1e-4, "pitch stays within maxPitch")

-- 3. Determinism: identical seeds + identical steps produce identical state
local runA = {}
local runB = {}
for i = 1, 6 do
	local seed = 1000 + i * 37
	table.insert(runA, AquariumBoids.spawn("c" .. i, dome, seed))
	table.insert(runB, AquariumBoids.spawn("c" .. i, dome, seed))
end
for _ = 1, 180 do
	AquariumBoids.step(runA, dome, 1 / 60)
	AquariumBoids.step(runB, dome, 1 / 60)
end
local deterministic = true
for i = 1, 6 do
	if
		not nearVec(runA[i].pos, runB[i].pos)
		or not nearVec(runA[i].vel, runB[i].vel)
		or not near(runA[i].yaw, runB[i].yaw)
		or not near(runA[i].pitch, runB[i].pitch)
		or not near(runA[i].bank, runB[i].bank)
	then
		deterministic = false
	end
end
check(deterministic, "simulation is fully deterministic for a given seed")

-- 4. Separation pushes overlapping boids apart
local pair = {
	AquariumBoids.spawn("p1", dome, 42),
	AquariumBoids.spawn("p2", dome, 43),
}
pair[1].pos = Vector3.new(0, 6, 0)
pair[2].pos = Vector3.new(0, 6, 0)
pair[1].vel = Vector3.new(2, 0, 0)
pair[2].vel = Vector3.new(2, 0, 0)
for _ = 1, 90 do
	AquariumBoids.step(pair, dome, 1 / 60)
end
local sepDist = (pair[1].pos - pair[2].pos).Magnitude
check(sepDist > 1.5, "overlapping boids separate smoothly (dist=" .. string.format("%.2f", sepDist) .. ")")

-- 5. Non-zero floorY offset (e.g. floor slightly above or below Center.Position.Y)
local raisedDome = { radius = 14, floorY = 2.0, margin = 1.8 }
local raised = {}
for i = 1, 5 do
	table.insert(raised, AquariumBoids.spawn("r" .. i, raisedDome, 700 + i))
end
local raisedOk = true
for _ = 1, 240 do
	AquariumBoids.step(raised, raisedDome, 1 / 60)
	for _, b in raised do
		if not AquariumBoids.isInside(b.pos, raisedDome, true) then
			raisedOk = false
		end
	end
end
check(raisedOk, "boids respect non-zero floorY offset")

-- 6. Zero / negative / NaN dt is a safe no-op
local beforePos = raised[1].pos
AquariumBoids.step(raised, raisedDome, 0)
AquariumBoids.step(raised, raisedDome, -1)
AquariumBoids.step(raised, raisedDome, 0 / 0)
check(nearVec(raised[1].pos, beforePos), "zero, negative, and NaN dt are safe no-ops")

if failures > 0 then
	print(("AquariumBoids: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("AquariumBoids: %d passed"):format(passed))
