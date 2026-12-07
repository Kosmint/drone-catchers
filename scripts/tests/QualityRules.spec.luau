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

-- Arms a tracker and runs it through the grace period at 60 fps.
local function armPastGrace(tr: any)
	QualityRules.arm(tr)
	for _ = 1, math.ceil(QualityRules.GRACE_SECONDS * 60) + 1 do
		QualityRules.step(tr, 1 / 60)
	end
end

-- 3a. Nothing counts before the tracker is armed (loading) or during the grace period
do
	local tr = QualityRules.newTracker(0, true)
	local dropped = false
	for _ = 1, 20 * 60 do -- 60 s at 5 fps while loading
		if QualityRules.step(tr, 1 / 5) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "mid", "slow frames before arming never drop")
	QualityRules.arm(tr)
	for _ = 1, 14 * 10 do -- 14 s at 10 fps inside the 15 s grace
		if QualityRules.step(tr, 1 / 10) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "mid" and tr.slowSeconds == 0, "grace period never drops")
end

-- 3b. A phone held at a steady 30 fps cap for 60 s after the grace stays mid
do
	local tr = QualityRules.newTracker(0, true)
	armPastGrace(tr)
	local dropped = false
	for _ = 1, 60 * 30 do
		if QualityRules.step(tr, 1 / 30) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "mid", "steady 30 fps for 60 s stays mid")
end

-- 3c. 20 fps for 10 s after the grace drops to low
do
	local tr = QualityRules.newTracker(0, true)
	armPastGrace(tr)
	local drops = 0
	for _ = 1, 12 * 20 do -- 12 s: ~1 s for the average to settle + 10 s counting
		if QualityRules.step(tr, 1 / 20) then
			drops += 1
		end
	end
	check(drops == 1 and tr.tier == "low", "20 fps for ~10 s after the grace drops mid -> low")
end

-- 3. Automatic frame-time drop (touch-only): under 28 fps for 10 s drops one tier
do
	local tr = QualityRules.newTracker(0, true) -- touch-only Automatic -> starts mid
	check(tr.tier == "mid", "touch auto starts mid")
	check(QualityRules.needsStepper(tr), "touch auto needs the stepper")
	armPastGrace(tr)

	-- Steady 60 fps for 20 s: never drops
	local dropped = false
	for _ = 1, 1200 do
		if QualityRules.step(tr, 1 / 60) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "mid", "60 fps never drops")

	-- Brief 5 s dip to 25 fps, then recover to 60 fps: must not drop
	for _ = 1, 125 do
		if QualityRules.step(tr, 1 / 25) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "mid", "5 s dip does not drop")
	for _ = 1, 300 do
		if QualityRules.step(tr, 1 / 60) then
			dropped = true
		end
	end
	check(not dropped and tr.tier == "mid" and tr.slowSeconds == 0, "recovery resets slowSeconds")

	-- Sustained 20 fps for 12 s: drops once mid -> low
	local drops = 0
	for _ = 1, 240 do
		if QualityRules.step(tr, 1 / 20) then
			drops += 1
		end
	end
	check(drops == 1 and tr.tier == "low", "sustained 20 fps for ~10 s drops mid -> low once")
	check(not QualityRules.needsStepper(tr), "stepper stops at low")

	-- Recover to 60 fps for 30 s: never goes back up within the session
	for _ = 1, 1800 do
		local ch = QualityRules.step(tr, 1 / 60)
		check(not ch, "never changes when fps recovers")
	end
	check(tr.tier == "low", "never goes back up within session")

	-- Further slow frames at low: no more drops
	for _ = 1, 600 do
		local ch = QualityRules.step(tr, 1 / 20)
		check(not ch, "low never drops further")
	end
	check(tr.tier == "low", "stays at low")
end

-- 3b. A non-touch Automatic client at 30 fps for 60 s stays "high"
do
	local tr = QualityRules.newTracker(0, false)
	check(tr.tier == "high" and tr.isAuto, "desktop auto starts high")
	check(not QualityRules.needsStepper(tr), "desktop auto needs no stepper")
	local changed = false
	for _ = 1, 30 * 60 do
		if QualityRules.step(tr, 1 / 30) then
			changed = true
		end
	end
	check(not changed and tr.tier == "high", "non-touch auto at 30 fps for 60 s stays high")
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

-- 5. A manual level sets the tier directly, up or down; automatic drops stay one-way
do
	local tr = QualityRules.newTracker(2, false)
	check(tr.tier == "low", "manual 2 is low")
	check(QualityRules.onSavedLevel(tr, 10, false), "level 2 -> 10 changes the tier")
	check(tr.tier == "high", "level 2 -> 10 gives high")
	check(QualityRules.onSavedLevel(tr, 5, false) and tr.tier == "mid", "level 10 -> 5 gives mid")
	check(QualityRules.onSavedLevel(tr, 0, false) and tr.tier == "high", "back to Automatic on desktop: high")

	-- touch Automatic drops to low, then a manual 10 gives high, then Automatic is low again
	local tt = QualityRules.newTracker(0, true)
	armPastGrace(tt)
	for _ = 1, 240 do
		QualityRules.step(tt, 1 / 20)
	end
	check(tt.tier == "low", "touch auto dropped to low")
	check(QualityRules.onSavedLevel(tt, 10, true) and tt.tier == "high", "manual 10 after auto drop gives high")
	check(not QualityRules.needsStepper(tt), "manual level needs no stepper")
	check(QualityRules.onSavedLevel(tt, 0, true) and tt.tier == "low", "back to Automatic keeps the auto drop")
end

-- 6. Bad dt inputs (NaN, 0, negative, huge spike) are handled safely
do
	local tr = QualityRules.newTracker(0, true)
	armPastGrace(tr)
	check(not QualityRules.step(tr, 0), "dt=0 ignored")
	check(not QualityRules.step(tr, -0.5), "negative dt ignored")
	check(not QualityRules.step(tr, 0 / 0), "NaN dt ignored")
	-- Single huge stall (5 s) is clamped to MAX_DT so it doesn't trigger a drop alone
	check(not QualityRules.step(tr, 5.0), "single huge stall does not drop")
	check(tr.tier == "mid", "still mid after single stall")
end

-- 7. Low-tier switch helpers
check(
	QualityRules.allowOptionalLights("high") and QualityRules.allowOptionalLights("mid"),
	"optional lights on mid/high"
)
check(not QualityRules.allowOptionalLights("low"), "optional lights off on low")
check(QualityRules.allowNearClouds("high") and QualityRules.allowNearClouds("mid"), "near clouds on mid/high")
check(not QualityRules.allowNearClouds("low"), "near clouds off on low")
check(QualityRules.allowPostFx("high") and QualityRules.allowPostFx("mid"), "post fx on mid/high")
check(not QualityRules.allowPostFx("low"), "post fx off on low")
check(
	QualityRules.allowAmbientHighlights("high") and QualityRules.allowAmbientHighlights("mid"),
	"highlights on mid/high"
)
check(not QualityRules.allowAmbientHighlights("low"), "ambient highlights off on low")
check(QualityRules.particleRate(80, "high") == 80, "particleRate unchanged on high")
check(QualityRules.particleRate(80, "mid") == 40, "particleRate halved on mid")
check(QualityRules.particleRate(80, "low") == 40, "particleRate halved on low")
check(QualityRules.particleBurst(14, "low") == 7, "particleBurst halved on low")
check(QualityRules.particleBurst(14, "mid") == 7, "particleBurst halved on mid")
check(QualityRules.particleBurst(14, "high") == 14, "particleBurst unchanged on high")
check(QualityRules.particleBurst(1, "low") == 1, "particleBurst floor is 1")
check(QualityRules.maxAquariumIdle("high") == nil, "aquarium idle unlimited on high")
check(QualityRules.maxAquariumIdle("mid") == 8, "aquarium idle capped at 8 on mid")
check(QualityRules.maxAquariumIdle("low") == 4, "aquarium idle capped at 4 on low")

-- 8. Highlight budget per tier: high 24, mid 8, low 0
check(QualityRules.highlightBudget("high") == 24, "high: 24 outlines")
check(QualityRules.highlightBudget("mid") == 8, "mid: 8 outlines")
check(QualityRules.highlightBudget("low") == 0, "low: no ambient outlines")

local function countWithin(sources: { [string]: { number } }, cutoff: number): number
	local n = 0
	for _, list in sources do
		for _, d in list do
			if d < cutoff then
				n += 1
			end
		end
	end
	return n
end

do
	local scratch = {}
	-- 20 aquarium + 6 pets + 15 flight = 41 candidates
	local aquarium, pets, flight = {}, {}, {}
	for i = 1, 20 do
		table.insert(aquarium, i * 3)
	end
	for i = 1, 6 do
		table.insert(pets, i * 3 + 1)
	end
	for i = 1, 15 do
		table.insert(flight, i * 3 + 2)
	end
	local sources = { aquarium = aquarium, companions = pets, flight = flight }
	local cHigh = QualityRules.highlightCutoff(sources, QualityRules.highlightBudget("high"), scratch)
	check(countWithin(sources, cHigh) == 24, "high outlines the nearest 24 in total")
	local cMid = QualityRules.highlightCutoff(sources, QualityRules.highlightBudget("mid"), scratch)
	check(countWithin(sources, cMid) == 8, "mid outlines the nearest 8 in total")
	check(cMid == 11, "mid cutoff is the 9th nearest (strict <)")
	local cLow = QualityRules.highlightCutoff(sources, QualityRules.highlightBudget("low"), scratch)
	check(countWithin(sources, cLow) == 0, "low outlines none")
	local few = { aquarium = { 5, 9 }, flight = {} }
	check(QualityRules.highlightCutoff(few, 8, scratch) == math.huge, "fewer candidates than budget: all fit")
	check(countWithin(few, QualityRules.highlightCutoff(few, 8, scratch)) == 2, "both outlined")

	-- a tie at the edge never passes the budget
	local ties = { aquarium = { 1, 2, 5, 5, 5, 9 } }
	check(countWithin(ties, QualityRules.highlightCutoff(ties, 3, scratch)) <= 3, "tie at the cutoff stays in budget")

	-- the 31 cap: 3 own buddies + 6 catch targets/intake + the drone = 10 always on
	local alwaysOn = 3 + 6 + 1
	local amb = QualityRules.ambientBudget(QualityRules.highlightBudget("high"), alwaysOn)
	check(amb <= 19, "high with 10 always-on outlines: ambient <= 19")
	check(
		amb + alwaysOn + QualityRules.HIGHLIGHT_RESERVE <= QualityRules.MAX_HIGHLIGHTS,
		"ambient + always-on + reserve stays within Roblox's 31"
	)
	local cCap = QualityRules.highlightCutoff(sources, amb, scratch)
	check(countWithin(sources, cCap) == amb, "high with the cap outlines exactly the capped count")
	check(QualityRules.ambientBudget(24, 0) == 24, "no always-on outlines: full high budget")
	check(QualityRules.ambientBudget(8, 10) == 8, "mid budget is under the cap")
	check(QualityRules.ambientBudget(24, 40) == 0, "budget never goes negative")
end

-- 9. Studio override parsing
check(QualityRules.parseOverride("low") == "low", "override low")
check(QualityRules.parseOverride("mid") == "mid", "override mid")
check(QualityRules.parseOverride("high") == "high", "override high")
check(QualityRules.parseOverride("ultra") == nil, "unknown override ignored")
check(QualityRules.parseOverride(nil) == nil, "missing override ignored")

-- 10. post-fx wanted value
local W = QualityRules.postFxWanted
check(W(true, "high", false, true) == true, "high + base: on")
check(W(true, "high", true, true) == false, "high + flying: flight-off flag is off")
check(W(true, "high", true, false) == true, "high + flying: bloom stays on")
check(W(true, "low", false, false) == false, "low + base: off")
check(W(true, "low", true, false) == false, "low + flying: off")
check(W(false, "high", false, true) == false, "authored off stays off")
check(W(true, "low", true, true) == false, "low, flying: off")
check(W(true, "high", true, true) == false, "low -> high mid-flight: still off")
check(W(true, "high", false, true) == true, "then landed on high: back on")
check(W(true, "low", false, true) == false, "high, flew, low mid-flight, landed: off at base")

-- 11. low tier: far SurfaceGuis off
check(QualityRules.lowGuiOff(50) == false, "near gui stays on")
check(QualityRules.lowGuiOff(120) == false, "gui at the radius stays on")
check(QualityRules.lowGuiOff(121) == true, "far gui off")

-- 12. night lights
check(QualityRules.nightLightOn(1, "high") == true, "night, high: on")
check(QualityRules.nightLightOn(1, "mid") == true, "night, mid: on")
check(QualityRules.nightLightOn(1, "low") == false, "night, low: off")
check(QualityRules.nightLightOn(0, "high") == false, "day, high: off")
check(QualityRules.nightLightOn(0.02, "high") == false, "dusk threshold: off")

if failures > 0 then
	print(("QualityRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("QualityRules: %d passed"):format(passed))
