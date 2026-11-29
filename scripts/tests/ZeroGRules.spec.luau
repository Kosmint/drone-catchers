--!strict
-- Unit tests for Shared/ZeroGRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/ZeroGRules.spec.luau

local process = require("@lune/process")
local roblox = require("@lune/roblox")
local MockShared = require("./lib/MockShared")

local Vector3 = roblox.Vector3
local mock = MockShared.create()
local Z = mock.require(mock.Shared.ZeroGRules)
local P = Z.DEFAULTS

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

-- Galaxy Aquarium: radius 22, floor 8 studs below the centre, entrance toward -Z
local dome = { radius = 22, floorY = -8, entranceDir = Vector3.new(0, 0, -1) }
local DT = 1 / 60
local limit = dome.radius - P.bodyMargin

-- simulate n frames with a constant wish; physics follows the velocity exactly
local function sim(pos: any, vel: any, wish: any, n: number, alpha: number): (any, any, number, number)
	local maxD, minH = 0, math.huge
	for _ = 1, n do
		vel = Z.step(vel, wish, pos, dome, DT, alpha, P)
		pos += vel * DT
		maxD = math.max(maxD, pos.Magnitude)
		minH = math.min(minH, pos.Y - dome.floorY)
	end
	return pos, vel, maxD, minH
end

-- 1. inside / doorway / exit classification
check(Z.isInside(Vector3.new(0, 0, 0), dome, P), "centre is inside")
check(Z.isInside(Vector3.new(0, -5, -15), dome, P), "walking in on the floor near the door is inside")
check(not Z.isInside(Vector3.new(0, -5, -20.5), dome, P), "at the doorway glass is not yet inside")
check(not Z.isInside(Vector3.new(0, -9, 0), dome, P), "below the floor is not inside")
check(not Z.isInside(Vector3.new(0 / 0, 0, 0), dome, P), "NaN is not inside")
check(Z.inDoorway(Vector3.new(0, -5, -18), dome, P), "low on the -Z side is the doorway")
check(not Z.inDoorway(Vector3.new(0, 5, -18), dome, P), "above the door top is not the doorway")
check(not Z.inDoorway(Vector3.new(18, -5, 0), dome, P), "the +X side is not the doorway")
check(not Z.inDoorway(Vector3.new(0, -5, 18), dome, P), "the back (+Z) is not the doorway")
check(Z.shouldExit(Vector3.new(0, -5, -20.5), dome, P), "at the doorway glass you exit")
check(not Z.shouldExit(Vector3.new(0, -5, -18), dome, P), "just inside the doorway you stay (hysteresis)")
check(not Z.shouldExit(Vector3.new(20.5, -5, 0), dome, P), "near the side glass you stay")
check(Z.shouldExit(Vector3.new(30, 0, 0), dome, P), "outside the shell you exit")
check(Z.shouldExit(Vector3.new(0, -12, 0), dome, P), "below the floor you exit")
-- enter/exit thresholds never overlap (no flicker at the door)
check(P.enterInset > P.exitInset, "enter inset is deeper than exit inset")

-- 2. alpha blend and ease
local a = 0
for _ = 1, 36 do
	a = Z.stepAlpha(a, 1, DT, P)
end
check(near(a, 1, 1e-6), "alpha reaches 1 after easeTime")
local half = 0
for _ = 1, 18 do
	half = Z.stepAlpha(half, 1, DT, P)
end
check(half > 0.4 and half < 0.6, "alpha is about half way after half the ease time")
check(Z.stepAlpha(0.5, 1, 0 / 0, P) == 0.5, "NaN dt leaves alpha unchanged")
check(Z.stepAlpha(0.05, 0, 10, P) == 0, "alpha never overshoots below 0")
check(near(Z.stepAlpha(0, 1, 10, P), 0.1 / P.easeTime), "a long frame is capped (no pop)")
check(Z.ease(0) == 0 and Z.ease(1) == 1 and near(Z.ease(0.5), 0.5), "ease is a smoothstep")

-- 3. wish direction is camera-relative and capped at 1
local look, right = Vector3.new(0, 0, -1), Vector3.new(1, 0, 0)
local w1 = Z.wish(look, right, 1, 0, 0)
check(near(w1.Z, -1) and near(w1.Y, 0), "W swims along the camera look")
local w2 = Z.wish(look, right, 1, 1, 1)
check(near(w2.Magnitude, 1, 1e-5), "diagonal + up is normalised")
local upLook = Vector3.new(0, 0.6, -0.8)
check(Z.wish(upLook, right, 1, 0, 0).Y > 0.5, "looking up and pressing W swims up")
check(Z.wish(look, right, 0, 0, 0).Magnitude == 0, "no input = no wish")

-- 4. ramming the side glass at full speed never passes the limit
local _, _, maxD = sim(Vector3.new(0, 2, 0), Vector3.zero, Vector3.new(1, 0, 0), 600, 1)
check(maxD <= limit + 1e-3, ("side ram stays inside the limit (max %.3f <= %.3f)"):format(maxD, limit))
-- even starting already at full speed right next to the glass
local _, _, maxD2 = sim(Vector3.new(limit - 0.2, 0, 0), Vector3.new(30, 0, 0), Vector3.new(1, 0, 0), 300, 1)
check(maxD2 <= limit + 1e-3, "full-speed start at the glass is stopped in one frame")
-- the top of the dome
local _, _, maxD3 = sim(Vector3.new(0, 0, 0), Vector3.zero, Vector3.new(0, 1, 0), 600, 1)
check(maxD3 <= limit + 1e-3, "swimming straight up stays under the ceiling")
-- diagonal up into the back glass
local _, _, maxD4 = sim(Vector3.new(0, 0, 0), Vector3.zero, Vector3.new(0, 0.7, 0.7), 600, 1)
check(maxD4 <= limit + 1e-3, "diagonal ram into the back stays inside")

-- 5. the floor never lets you sink, even diving at full speed
local _, _, _, minH = sim(Vector3.new(0, 0, 0), Vector3.new(0, -40, 0), Vector3.new(0, -1, 0), 600, 1)
check(minH >= P.floorHard - 1e-3, ("dive never sinks below floorHard (min %.3f)"):format(minH))
-- full gravity (alpha 0) is still caught by the hard floor
local _, _, _, minH2 = sim(Vector3.new(0, 0, 0), Vector3.zero, Vector3.zero, 300, 0)
check(minH2 >= P.floorHard - 1e-3, "falling with full gravity stops at floorHard")

-- 6. entering: standing on the floor (root 3 studs up) lifts off to the floating height
do
	local pos, vel = Vector3.new(0, dome.floorY + 3, -10), Vector3.zero
	local alpha = 0
	for _ = 1, 240 do
		alpha = Z.stepAlpha(alpha, 1, DT, P)
		vel = Z.step(vel, Vector3.zero, pos, dome, DT, alpha, P)
		pos += vel * DT
	end
	local h = pos.Y - dome.floorY
	check(h > 3.6, ("lift-off raises you off the floor (h = %.2f)"):format(h))
	check(vel.Magnitude < 1.5, "after lift-off you hover calmly")
end

-- 7. no input: you drift to a stop (drag), no jitter
do
	local _, vel = sim(Vector3.new(0, 0, 0), Vector3.new(6, 0, 0), Vector3.zero, 300, 1)
	check(vel.Magnitude < 0.2, "drag brings you to rest")
	-- acceleration is smooth: no single frame changes speed by more than a few studs/s
	local v = Vector3.zero
	local pos = Vector3.new(0, 0, 0)
	local maxJump = 0
	for _ = 1, 120 do
		local nv = Z.step(v, Vector3.new(0, 0, 1), pos, dome, DT, 1, P)
		maxJump = math.max(maxJump, (nv - v).Magnitude)
		v = nv
		pos += v * DT
	end
	check(maxJump < 1, ("acceleration is smooth (max %.3f studs/s per frame)"):format(maxJump))
	check(v.Magnitude > P.maxSpeed * 0.7, "you reach near full speed in 2 s")
end

-- 8. leaving through the doorway: no soft wall there, so you reach the exit point
do
	local pos, vel = Vector3.new(0, dome.floorY + 4, -12), Vector3.zero
	local exited = false
	for _ = 1, 300 do
		vel = Z.step(vel, Vector3.new(0, 0, -1), pos, dome, DT, 1, P)
		pos += vel * DT
		if Z.shouldExit(pos, dome, P) then
			exited = true
			break
		end
	end
	check(exited, "swimming out through the doorway reaches the exit")
end

-- 9. exit blend: gravity returns and you settle on the floor
do
	local pos, vel = Vector3.new(0, dome.floorY + 5, -12), Vector3.zero
	local alpha = 1
	for _ = 1, 180 do
		alpha = Z.stepAlpha(alpha, 0, DT, P)
		vel = Z.step(vel, Vector3.zero, pos, dome, DT, alpha, P)
		pos += vel * DT
	end
	check(alpha == 0, "alpha returns to 0")
	check(near(pos.Y - dome.floorY, P.floorHard, 0.05), "you settle down to the floor")
end

-- 10. pose: faces the swim direction, leans with speed, keeps yaw when still
do
	local yaw, lean = Z.pose(Vector3.new(0, 0, -P.maxSpeed), 1.2, 1, P)
	check(near(yaw, 0, 1e-6) or near(math.abs(yaw), 0, 1e-6), "swimming -Z faces yaw 0")
	check(near(lean, P.maxLean, 1e-6), "full speed = full lean")
	local yaw2 = Z.pose(Vector3.new(P.maxSpeed, 0, 0), 0, 1, P)
	check(near(yaw2, -math.pi / 2, 1e-6), "swimming +X faces yaw -pi/2")
	local yaw3, lean3 = Z.pose(Vector3.new(0.1, 0, 0), 0.7, 1, P)
	check(yaw3 == 0.7 and lean3 < 0.02, "nearly still keeps yaw and stands up")
	local _, leanOff = Z.pose(Vector3.new(0, 0, -P.maxSpeed), 0, 0, P)
	check(leanOff == 0, "no lean when zero-g is off")
	local _, nanLean = Z.pose(Vector3.new(0 / 0, 0, 0), 0.3, 1, P)
	check(nanLean == 0, "NaN velocity gives no lean")
end

-- 11. bob fades with speed and is zero when zero-g is off
check(Z.bob(0, 0, 1, P) > 0, "idle bob moves")
check(near(Z.bob(0, P.maxSpeed, 1, P), 0), "no bob at full speed")
check(Z.bob(0, 0, 0, P) == 0, "no bob when zero-g is off")

-- 12. outside the shell (walked out / teleported) the dome pulls nothing back
do
	local outside = Vector3.new(30, 0, 0)
	local v0 = Vector3.new(0, 0, 0)
	local v1 = Z.step(v0, Vector3.zero, outside, dome, DT, 1, P)
	check(near(v1.X, 0) and near(v1.Y, 0) and near(v1.Z, 0), "no wall or floor push outside the shell")
	local low = Vector3.new(0, dome.floorY - 3, -30)
	local v2 = Z.step(v0, Vector3.zero, low, dome, DT, 0, P)
	check(v2.Y < 0, "outside, normal gravity applies (no floor clamp)")
end

-- 13. NaN-safe step
local nanV = Z.step(Vector3.new(0 / 0, 0, 0), Vector3.new(0 / 0, 0, 0), Vector3.new(0, 0, 0), dome, DT, 1, P)
check(nanV.X == nanV.X and nanV.Y == nanV.Y, "NaN velocity/wish recovers to a finite velocity")
local same = Vector3.new(1, 2, 3)
check(Z.step(same, Vector3.zero, Vector3.zero, dome, 0 / 0, 1, P) == same, "NaN dt is a no-op")

if failures > 0 then
	print(("ZeroGRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("ZeroGRules: %d passed"):format(passed))
