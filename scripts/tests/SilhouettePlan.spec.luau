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

-- altitude parallax: slides down with the climb, gone outside its zone, no fade on zone borders
local rate = S.altRate
local y0, f0 = SilhouettePlan.place(250, 250, 200, 400, 150, rate)
check(y0 == 150 and f0 == 1, "unchanged at the start altitude")
local y1, f1 = SilhouettePlan.place(350, 250, 200, 400, 150, rate)
check(math.abs(y1 - (150 + 100 * S.unitsPerStud * rate)) < 1e-9 and f1 == 1, "climbing moves it down the screen")
local y2 = SilhouettePlan.place(200, 250, 200, 400, 150, rate)
check(y2 < 150, "descending moves it up")
local _, fb = SilhouettePlan.place(200, 250, 200, 400, 150, rate)
check(fb == 1, "full alpha right on the bottom zone border (no fade)")
local _, ft = SilhouettePlan.place(399.9, 250, 200, 400, 150, rate)
check(ft == 1, "full alpha just below the top zone border (no fade)")
local _, fa = SilhouettePlan.place(400, 250, 200, 400, 150, rate)
check(fa == 0, "gone once the drone leaves the zone upward")
local _, fz = SilhouettePlan.place(199, 250, 200, 400, 150, rate)
check(fz == 0, "gone once the drone leaves the zone downward")

if failures > 0 then
	print(("SilhouettePlan: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("SilhouettePlan: %d passed"):format(passed))
