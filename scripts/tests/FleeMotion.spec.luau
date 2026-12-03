--!strict
-- Unit tests for Shared/FleeMotion (#431): the Skittish flee animation.
-- Run from the repo root:  lune run scripts/tests/FleeMotion.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Balance = mock.require(Shared.Config.Balance)
local FleeMotion = mock.require(Shared.FleeMotion)
local S = Balance.spawns

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end
local function near(a: number, b: number, eps: number, msg: string)
	check(math.abs(a - b) <= eps, ("%s (expected %.3f, got %.3f)"):format(msg, b, a))
end

local R, V = S.skittishRadius, S.skittishDartSpeed
local DT = 1 / 60

-- the old dart: full speed until it leaves the radius, then exp decay; returns the total distance
local function oldDartDistance(d: number): number
	local x, v, t = d, V, 0
	while v > 0.05 and t < 10 do
		x += v * DT
		if x >= R then
			v *= math.exp(-FleeMotion.DECAY * DT)
		end
		t += DT
	end
	return x - d
end

for _, d in { 2, 8, 14, 16.5 } do
	local f = FleeMotion.start(d, 0, R, V, 1)
	-- same distance as the old dart (within a stud)
	near(f.dist, oldDartDistance(d), 1.0, ("distance at d=%.1f matches the old dart"):format(d))
	-- run it frame by frame
	local sx, sy = 0, 0
	local maxStep, prevSpeed, maxJerk = 0, 0, 0
	local minScale, maxScale = math.huge, -math.huge
	local pulledBack = false
	local over = false
	local frames = 0
	while not over and frames < 2000 do
		local ddx, ddy, scale
		ddx, ddy, scale, over = FleeMotion.step(f, DT)
		sx += ddx
		sy += ddy
		local speed = math.sqrt(ddx * ddx + ddy * ddy) / DT
		maxStep = math.max(maxStep, speed)
		maxJerk = math.max(maxJerk, math.abs(speed - prevSpeed))
		prevSpeed = speed
		minScale = math.min(minScale, scale)
		maxScale = math.max(maxScale, scale)
		if sx < -0.3 then
			pulledBack = true
		end
		frames += 1
	end
	check(over, "the flee ends")
	near(sx, f.dist, 0.01, ("lands at the full distance (d=%.1f)"):format(d))
	near(sy, 0, 0.01, "a sideways bend returns to the line at the end")
	check(pulledBack, "it pulls back toward the drone first (anticipation)")
	check(maxStep <= V * 1.35, ("top speed stays near the old dart speed (got %.1f)"):format(maxStep))
	-- smooth: speed never changes by more than 3 studs/s in one 60 fps frame (the old dart: 20)
	check(maxJerk < 3, ("no one-frame speed jump (largest %.2f)"):format(maxJerk))
	check(minScale >= 0.85 and minScale < 0.95, "squashes during the wind-up")
	check(maxScale > 1.05 and maxScale <= 1.11, "stretches while fast")
	near(select(3, FleeMotion.offset(f, FleeMotion.duration(f))), 1, 0.01, "normal size on landing")
	check(FleeMotion.duration(f) < 3, "a flee is short")
end

-- straight up: the old dart moved at dartSpeed * Y_SCALE until it left the radius, then decayed
do
	for _, d in { 5, 12 } do
		local y, v = d, V * FleeMotion.Y_SCALE
		while v > 0.02 do
			y += v * DT
			if y >= R then
				v *= math.exp(-FleeMotion.DECAY * DT)
			end
		end
		local f = FleeMotion.start(0, d, R, V, 1)
		local _, fy = FleeMotion.offset(f, FleeMotion.duration(f))
		near(fy, y - d, 1.0, ("vertical flee from d=%d covers the old distance"):format(d))
	end
end

-- the path bends to the requested side and the vertical part is flatter
do
	local a = FleeMotion.start(10, 0, R, V, 1)
	local b = FleeMotion.start(10, 0, R, V, -1)
	local mid = FleeMotion.WINDUP + a.dur / 2
	local _, ay = FleeMotion.offset(a, mid)
	local _, by = FleeMotion.offset(b, mid)
	check(ay > 0.5 and by < -0.5, "side +1 bends one way, -1 the other")
	local up = FleeMotion.start(0, 10, R, V, 1)
	local _, uy = FleeMotion.offset(up, FleeMotion.duration(up))
	near(uy, up.dist * FleeMotion.Y_SCALE, 0.01, "vertical flee is scaled by Y_SCALE")
end

-- direction: away from the drone, any quadrant; zero distance does not break
do
	local f = FleeMotion.start(-3, -4, R, V, 1)
	local x, y = FleeMotion.offset(f, FleeMotion.duration(f))
	check(x < 0 and y < 0, "flees away from a drone up-right of it")
	local z = FleeMotion.start(0, 0, R, V, 1)
	local zx = FleeMotion.offset(z, FleeMotion.duration(z))
	check(zx == zx and zx > 0, "zero distance: a finite flee")
end

print(("FleeMotion: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
