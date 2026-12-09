--!strict
-- Unit tests for Shared/SilhouettePlan (run with lune).
-- Run from the repo root:  lune run scripts/tests/SilhouettePlan.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local SilhouettePlan = mock.require(mock.Shared.SilhouettePlan)
local S = mock.require(mock.Shared.Config.Silhouettes)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- config sanity
check(#S.shapes >= 2, "at least two shapes")
for _, sh in S.shapes do
	check(sh.pxW > 0 and sh.pxH > 0 and sh.unitsW > 0, sh.name .. " has sizes")
	check(string.sub(sh.image, 1, 13) == "rbxassetid://", sh.name .. " has an asset id")
end
check(S.count.min >= 1 and S.count.max <= #S.startWindows, "count fits the start windows")
check(S.alphaLow > 0 and S.alphaLow < 0.5 and S.alphaHigh > 0 and S.alphaHigh < 0.5, "low alpha (calm, never loud)")

-- deterministic per seed, varied across seeds
local sawOne, sawTwo = false, false
for seed = 1, 200 do
	local a = SilhouettePlan.build(seed)
	local b = SilhouettePlan.build(seed)
	check(#a == #b, "same count for the same seed")
	check(#a >= S.count.min and #a <= S.count.max, "count in range")
	if #a == 1 then
		sawOne = true
	elseif #a == 2 then
		sawTwo = true
	end
	for i, g in a do
		local h = b[i]
		check(g.startAt == h.startAt and g.shape == h.shape and g.dir == h.dir, "same giant for the same seed")
		local w = S.startWindows[i]
		check(g.startAt >= w[1] and g.startAt <= w[2], "start inside its window")
		check(g.duration >= S.glideSeconds.min and g.duration <= S.glideSeconds.max, "glide time in range")
		check(g.band >= S.band.min and g.band <= S.band.max, "band in range")
		check(g.dir == 1 or g.dir == -1, "direction is +-1")
	end
	if #a == 2 then
		check(a[1].shape ~= a[2].shape, "two giants in one run are different shapes")
	end
end
check(sawOne and sawTwo, "some runs have one giant, some two")

-- glide: off-screen at both ends, faded at the ends, full in the middle
local W, V = 1100, 620
local g = { shape = 1, startAt = 10, duration = 20, dir = 1, band = 0.3, scale = 1, bobPhase = 0 }
check(SilhouettePlan.at(g, 9.9, W, V) == nil, "not shown before its start")
check(SilhouettePlan.at(g, 30.1, W, V) == nil, "gone after its glide")
local x0, _, w0, _, a0 = SilhouettePlan.at(g, 10, W, V)
check(x0 ~= nil and math.abs((x0 :: number) + w0 / 2) < 1e-6, "starts fully off the left edge")
check(a0 == 0, "faded out at the start")
local x1, _, w1, _, a1 = SilhouettePlan.at(g, 30, W, V)
check(x1 ~= nil and math.abs((x1 :: number) - (W + w1 / 2)) < 1e-6, "ends fully off the right edge")
check(a1 == 0, "faded out at the end")
local xm, ym, _, hm, am = SilhouettePlan.at(g, 20, W, V)
check(xm ~= nil and math.abs((xm :: number) - W / 2) < 1e-6, "crosses the middle halfway")
check(am == 1, "fully visible mid-glide")
check(math.abs(ym - V * 0.3) <= S.bob.units + 1e-6, "stays in its band (bob only)")
check(hm > 0, "has height")
g.dir = -1
local xr = SilhouettePlan.at(g, 10, W, V)
check(xr ~= nil and (xr :: number) > W, "right-to-left starts off the right edge")

-- altitude parallax and zone band (#815)
do
	local Z, F = S.zoneUnits, S.edgeFade
	local dy, a = SilhouettePlan.altitude(Z + 500, Z + 500)
	check(dy == 0 and a == 1, "no shift at the start altitude")
	dy = SilhouettePlan.altitude(Z + 500, Z + 1500)
	check(math.abs(dy - 1000 * S.altRate) < 1e-9 and dy > 0, "climbing moves it down the screen")
	dy = SilhouettePlan.altitude(Z + 500, Z + 100)
	check(dy < 0, "descending moves it up")
	local _, aTop = SilhouettePlan.altitude(Z + 500, 2 * Z - F / 2)
	check(math.abs(aTop - 0.5) < 1e-9, "fades at the zone's upper border")
	local _, aOut = SilhouettePlan.altitude(Z + 500, 2 * Z + 1)
	check(aOut == 0, "gone above its zone")
	local _, aBelow = SilhouettePlan.altitude(Z + 500, Z - 1)
	check(aBelow == 0, "gone below its zone")
	local _, aLow = SilhouettePlan.altitude(Z + 500, Z + F / 4)
	check(math.abs(aLow - 0.25) < 1e-9, "fades in at the zone's lower border")
	local _, aGround = SilhouettePlan.altitude(300, 0)
	check(aGround == 1, "no fade at the ground")
	local ceiling = Z * S.zoneCount
	local _, aCeil = SilhouettePlan.altitude(ceiling - 300, ceiling)
	check(aCeil == 1, "no fade at the flight ceiling")
	local _, aLast = SilhouettePlan.altitude(ceiling - 300, ceiling - Z - 1)
	check(aLast == 0, "last zone still ends at its lower border")
	local _, aOn = SilhouettePlan.altitude(ceiling, ceiling - 100)
	check(aOn == 1, "start on the ceiling counts as the last zone")
end

if failures > 0 then
	print(("SilhouettePlan: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("SilhouettePlan: %d passed"):format(passed))
