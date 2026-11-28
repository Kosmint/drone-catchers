--!strict
-- Unit tests for Shared/PhaserRhythm (run with lune).
-- Run from the repo root:  lune run scripts/tests/PhaserRhythm.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Balance = mock.require(Shared.Config.Balance)
local PhaserRhythm = mock.require(Shared.PhaserRhythm)
local F = Balance.flight

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- applies is true only for Phaser
do
	check(PhaserRhythm.applies("Phaser"), "applies: true for Phaser")
	for _, behavior in { "Drifter", "Skittish", "Swarm", "Hidden", "Heavy", "Mimic", "phaser", "" } do
		check(not PhaserRhythm.applies(behavior), ("applies: false for %q"):format(behavior))
	end
end

-- schedule(seed, id) and sample(sched, t) are deterministic across repeated calls
do
	local cases = {
		{ seed = 0, id = 1 },
		{ seed = 42, id = 7 },
		{ seed = 123456, id = 99 },
		{ seed = 987654321, id = 13 },
		{ seed = -17, id = 5 },
	}
	for _, c in cases do
		local a = PhaserRhythm.schedule(c.seed, c.id)
		local b = PhaserRhythm.schedule(c.seed, c.id)
		check(a.visibleTime == b.visibleTime, ("deterministic visibleTime for (%d, %d)"):format(c.seed, c.id))
		check(a.phasedTime == b.phasedTime, ("deterministic phasedTime for (%d, %d)"):format(c.seed, c.id))
		check(a.period == b.period, ("deterministic period for (%d, %d)"):format(c.seed, c.id))
		check(a.offset == b.offset, ("deterministic offset for (%d, %d)"):format(c.seed, c.id))
		for step = 0, 20 do
			local t = step * 0.25
			local sa = PhaserRhythm.sample(a, t)
			local sb = PhaserRhythm.sample(b, t)
			check(
				sa.state == sb.state
					and sa.alpha == sb.alpha
					and sa.targetable == sb.targetable
					and sa.tell == sb.tell
					and sa.jumpIndex == sb.jumpIndex,
				("deterministic sample at t=%.2f for (%d, %d)"):format(t, c.seed, c.id)
			)
		end
	end
end

-- full cycle order, tell window, phased untargetability, and jumpIndex transitions
do
	local sched = PhaserRhythm.schedule(77, 3)
	check(sched.visibleTime >= 1.45 and sched.visibleTime <= 1.75, "visibleTime in [1.45, 1.75]")
	check(sched.fadeOutTime > 0.2 and sched.fadeOutTime < 0.4, "fadeOutTime around 0.3s")
	check(sched.phasedTime >= 0.9 and sched.phasedTime <= 1.1, "phasedTime in [0.9, 1.1]")
	check(sched.fadeInTime > 0.2 and sched.fadeInTime < 0.4, "fadeInTime around 0.3s")
	check(sched.tellTime > 0.2 and sched.tellTime < 0.4, "tellTime around 0.3s")

	-- align to start of a fresh cycle
	local cycleStart = sched.period - sched.offset
	local sEarly = PhaserRhythm.sample(sched, cycleStart + 0.1)
	check(sEarly.state == "visible", "early visible state")
	check(sEarly.alpha == 1, "early visible alpha == 1")
	check(sEarly.targetable, "early visible targetable")
	check(sEarly.tell == 0, "early visible has no tell yet")

	local sTell = PhaserRhythm.sample(sched, cycleStart + sched.visibleTime - sched.tellTime * 0.5)
	check(sTell.state == "visible", "tell window stays visible")
	check(sTell.targetable, "tell window stays targetable")
	check(sTell.tell > 0 and sTell.tell < 1, "tell ramps during the 0.3s pre-fade window")

	local sFadeOut = PhaserRhythm.sample(sched, cycleStart + sched.visibleTime + sched.fadeOutTime * 0.5)
	check(sFadeOut.state == "fadeOut", "fadeOut state")
	check(sFadeOut.alpha > 0 and sFadeOut.alpha < 1, "fadeOut alpha between 0 and 1")
	check(not sFadeOut.targetable, "fadeOut is not targetable")
	check(sFadeOut.jumpIndex == sEarly.jumpIndex, "fadeOut keeps same jumpIndex")

	local phasedT = cycleStart + sched.visibleTime + sched.fadeOutTime + sched.phasedTime * 0.5
	local sPhased = PhaserRhythm.sample(sched, phasedT)
	check(sPhased.state == "phased", "phased state")
	check(sPhased.alpha == 0, "phased alpha == 0")
	check(not sPhased.targetable, "phased is not targetable")
	check(sPhased.jumpIndex == sEarly.jumpIndex, "phased keeps same jumpIndex")

	local fadeInBase = cycleStart + sched.visibleTime + sched.fadeOutTime + sched.phasedTime
	local sFadeInEarly = PhaserRhythm.sample(sched, fadeInBase + sched.fadeInTime * 0.2)
	check(sFadeInEarly.state == "fadeIn", "fadeIn early state")
	check(sFadeInEarly.alpha > 0 and sFadeInEarly.alpha < 0.5, "fadeIn early alpha < 0.5")
	check(not sFadeInEarly.targetable, "fadeIn early protects paused progress")
	check(sFadeInEarly.jumpIndex == sEarly.jumpIndex + 1, "jumpIndex increments on entering fadeIn")

	local sFadeInLate = PhaserRhythm.sample(sched, fadeInBase + sched.fadeInTime * 0.8)
	check(sFadeInLate.state == "fadeIn", "fadeIn late state")
	check(sFadeInLate.targetable, "fadeIn late is targetable")
	check(sFadeInLate.jumpIndex == sFadeInEarly.jumpIndex, "jumpIndex stays constant through fadeIn")

	local sNextVisible = PhaserRhythm.sample(sched, cycleStart + sched.period + 0.1)
	check(sNextVisible.state == "visible", "next cycle returns to visible")
	check(sNextVisible.targetable, "next cycle visible is targetable")
	check(sNextVisible.jumpIndex == sFadeInEarly.jumpIndex, "jumpIndex persists into next visible window")
end

-- jumpTarget stays deterministic, within 8 studs, and inside flight/zone bounds
do
	local hw = F.halfWidth - 4
	local zoneFrom, zoneTo = 400, 600
	local sched = PhaserRhythm.schedule(2026, 11)
	local x, y = 0, 500
	for jump = 1, 25 do
		local nx1, ny1 = PhaserRhythm.jumpTarget(sched, jump, x, y, zoneFrom, zoneTo)
		local nx2, ny2 = PhaserRhythm.jumpTarget(sched, jump, x, y, zoneFrom, zoneTo)
		check(nx1 == nx2 and ny1 == ny2, ("jump %d is deterministic"):format(jump))
		local dx, dy = nx1 - x, ny1 - y
		local dist = math.sqrt(dx * dx + dy * dy)
		check(dist >= 2 and dist <= 8.001, ("jump %d distance %.3f within [2, 8]"):format(jump, dist))
		check(nx1 >= -hw and nx1 <= hw, ("jump %d x in flight band"):format(jump))
		check(ny1 >= zoneFrom + 4 and ny1 <= zoneTo - 4, ("jump %d y in zone band"):format(jump))
		x, y = nx1, ny1
	end

	-- corner clamping still relocates within bounds
	local cx, cy = hw, zoneTo - 4
	local jx, jy = PhaserRhythm.jumpTarget(sched, 99, cx, cy, zoneFrom, zoneTo)
	check(jx >= -hw and jx <= hw, "corner jump x inside flight band")
	check(jy >= zoneFrom + 4 and jy <= zoneTo - 4, "corner jump y inside zone band")
	local cdx, cdy = jx - cx, jy - cy
	check(math.sqrt(cdx * cdx + cdy * cdy) >= 2, "corner jump visibly relocates")
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("PhaserRhythm: all tests passed")
