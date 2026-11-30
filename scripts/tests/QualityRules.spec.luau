--!strict
-- Unit tests for Shared/QualityRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/QualityRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local QualityRules = mock.require(mock.Shared.QualityRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- 1. SavedQualityLevel mapping (1..3 low, 4..7 mid, 8..10 high, 0 Automatic)
for lvl = 1, 3 do
	local t, isAuto = QualityRules.fromSavedLevel(lvl, false)
	check(t == "low" and not isAuto, ("level %d -> low, manual"):format(lvl))
end
for lvl = 4, 7 do
	local t, isAuto = QualityRules.fromSavedLevel(lvl, false)
	check(t == "mid" and not isAuto, ("level %d -> mid, manual"):format(lvl))
end
for lvl = 8, 10 do
	local t, isAuto = QualityRules.fromSavedLevel(lvl, true)
	check(t == "high" and not isAuto, ("level %d -> high, manual (even on touch)"):format(lvl))
end

do
	local tDesk, autoDesk = QualityRules.fromSavedLevel(0, false)
	check(tDesk == "high" and autoDesk, "Automatic on desktop starts high")
	local tTouch, autoTouch = QualityRules.fromSavedLevel(0, true)
	check(tTouch == "mid" and autoTouch, "Automatic on touch-only starts mid")
end

-- 2. stepDown & minTier
check(QualityRules.stepDown("high") == "mid", "high steps down to mid")
check(QualityRules.stepDown("mid") == "low", "mid steps down to low")
check(QualityRules.stepDown("low") == "low", "low stays low")
check(QualityRules.minTier("high", "mid") == "mid", "minTier(high, mid) = mid")
check(QualityRules.minTier("low", "high") == "low", "minTier(low, high) = low")

-- 3. Automatic frame-time drop: under 40 fps (dt > 0.025) for 10 s drops one tier
do
	local tr = QualityRules.newTracker(0, false) -- desktop Automatic -> starts high
	check(tr.tier == "high", "desktop auto starts high")

	-- Steady 60 fps for 20 s: never drops
	local dropped = false
	for _ = 1, 1200 do
		if QualityRules.step(tr, 1 / 60) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "high", "60 fps never drops")

	-- Brief 5 s dip to 25 fps, then recover to 60 fps: must not drop
	for _ = 1, 125 do
		if QualityRules.step(tr, 1 / 25) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "high", "5 s dip does not drop")
	for _ = 1, 300 do
		if QualityRules.step(tr, 1 / 60) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "high" and tr.slowSeconds == 0, "recovery resets slowSeconds")

	-- Sustained 30 fps (dt = 1/30 > 1/40) for 12 s: drops once from high -> mid
	local drops = 0
	for _ = 1, 360 do
		if QualityRules.step(tr, 1 / 30) then
			drops += 1
		end
	end
	check(drops == 1 and tr.tier == "mid", "sustained 30 fps for ~10 s drops high -> mid once")

	-- Recover to 60 fps for 30 s: NEVER goes back up within session
	for _ = 1, 1800 do
		local ch = QualityRules.step(tr, 1 / 60)
		check(not ch, "never changes when fps recovers")
	end
	check(tr.tier == "mid", "never goes back up to high within session")

	-- Sustained 30 fps again for 12 s: drops mid -> low
	drops = 0
	for _ = 1, 360 do
		if QualityRules.step(tr, 1 / 30) then
			drops += 1
		end
	end
	check(drops == 1 and tr.tier == "low", "second sustained dip drops mid -> low")

	-- Further slow frames at low: no more drops
	for _ = 1, 600 do
		local ch = QualityRules.step(tr, 1 / 20)
		check(not ch, "low never drops further")
	end
	check(tr.tier == "low", "stays at low")
end

-- 4. Manual quality level ignores frame time
do
	local tr = QualityRules.newTracker(10, false)
	check(tr.tier == "high" and not tr.isAuto, "manual 10 is high and not auto")
	for _ = 1, 600 do
		local ch = QualityRules.step(tr, 1 / 15)
		check(not ch, "manual quality does not auto-drop")
	end
	check(tr.tier == "high", "manual quality stays high")
end

-- 5. onSavedLevel never goes back up within a session
do
	local tr = QualityRules.newTracker(0, true) -- touch Automatic -> mid
	check(tr.tier == "mid", "touch auto starts mid")
	check(not QualityRules.onSavedLevel(tr, 10, true), "raising saved level does not raise session tier")
	check(tr.tier == "mid", "still mid after saved level raised")
	check(QualityRules.onSavedLevel(tr, 2, true), "lowering saved level drops to low")
	check(tr.tier == "low", "now low")
	check(not QualityRules.onSavedLevel(tr, 0, true), "returning to auto stays low")
	check(tr.tier == "low", "still low")
end

-- 6. Bad dt inputs (NaN, 0, negative, huge spike) are handled safely
do
	local tr = QualityRules.newTracker(0, false)
	check(not QualityRules.step(tr, 0), "dt=0 ignored")
	check(not QualityRules.step(tr, -0.5), "negative dt ignored")
	check(not QualityRules.step(tr, 0 / 0), "NaN dt ignored")
	-- Single huge stall (5 s) is clamped to MAX_DT so it doesn't trigger a drop alone
	check(not QualityRules.step(tr, 5.0), "single huge stall does not drop")
	check(tr.tier == "high", "still high after single stall")
end

-- 7. Low-tier switch helpers
check(
	QualityRules.allowOptionalLights("high") and QualityRules.allowOptionalLights("mid"),
	"optional lights on mid/high"
)
check(not QualityRules.allowOptionalLights("low"), "optional lights off on low")
check(QualityRules.allowNearClouds("high") and QualityRules.allowNearClouds("mid"), "near clouds on mid/high")
check(not QualityRules.allowNearClouds("low"), "near clouds off on low")
check(
	QualityRules.allowAmbientHighlights("high") and QualityRules.allowAmbientHighlights("mid"),
	"highlights on mid/high"
)
check(not QualityRules.allowAmbientHighlights("low"), "ambient highlights off on low")
check(QualityRules.particleRate(80, "high") == 80, "particleRate unchanged on high")
check(QualityRules.particleRate(80, "mid") == 80, "particleRate unchanged on mid")
check(QualityRules.particleRate(80, "low") == 40, "particleRate halved on low")
check(QualityRules.particleBurst(14, "low") == 7, "particleBurst halved on low")
check(QualityRules.particleBurst(1, "low") == 1, "particleBurst floor is 1")
check(
	QualityRules.maxAquariumIdle("high") == nil and QualityRules.maxAquariumIdle("mid") == nil,
	"aquarium idle unlimited on mid/high"
)
check(QualityRules.maxAquariumIdle("low") == 4, "aquarium idle capped at 4 on low")

if failures > 0 then
	print(("QualityRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("QualityRules: %d passed"):format(passed))
