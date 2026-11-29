--!strict
-- Unit tests for Shared/SoundscapeRules + Config/Soundscape (run with lune).
-- Run from the repo root:  lune run scripts/tests/SoundscapeRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local R = mock.require(Shared.SoundscapeRules)
local Cfg = mock.require(Shared.Config.Soundscape)
local Rarities = mock.require(Shared.Config.Rarities)

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

check(R.nextGap(10, 20, 0) == 10 and R.nextGap(10, 20, 1) == 20 and R.nextGap(10, 20, 0.5) == 15, "nextGap")
check(R.nextGap(20, 10, 0) == 10, "nextGap swapped bounds")
check(R.pickId({}, 0.5) == nil, "pickId empty list")
check(R.pickId({ "" }, 0.5) == nil, "pickId placeholder is silent")
check(
	R.pickId({ "a", "b" }, 0) == "a" and R.pickId({ "a", "b" }, 0.99) == "b" and R.pickId({ "a", "b" }, 1) == "b",
	"pickId"
)
check(R.panOffset(60, 90, -1, 0) == -60 and R.panOffset(60, 90, 1, 1) == 90, "panOffset sides")
check(R.onScreen(5, 5, 100, 50) and not R.onScreen(-1, 5, 100, 50) and not R.onScreen(5, 51, 100, 50), "onScreen")

local epic = Rarities.byId.Epic.rank
check(R.shouldCall(epic, epic, 50, 60, false, 0, false), "call: epic offscreen in range")
check(not R.shouldCall(epic - 1, epic, 50, 60, false, 0, false), "no call: rare")
check(not R.shouldCall(epic, epic, 70, 60, false, 0, false), "no call: out of range")
check(not R.shouldCall(epic, epic, 50, 60, true, 0, false), "no call: on screen")
check(not R.shouldCall(epic, epic, 50, 60, false, 3, false), "no call: cooldown")
check(not R.shouldCall(epic, epic, 50, 60, false, 0, true), "no call: chevron active")

do
	local x, y, a = R.edgePoint(500, 250, 2000, 250, 1000, 500, 40)
	check(math.abs(x - 960) < 0.01 and math.abs(y - 250) < 0.01 and math.abs(a) < 1e-6, "edge: right")
	x, y, a = R.edgePoint(500, 250, -900, 250, 1000, 500, 40)
	check(math.abs(x - 40) < 0.01 and math.abs(a - math.pi) < 1e-6, "edge: left")
	x, y = R.edgePoint(500, 250, 500, -3000, 1000, 500, 40)
	check(math.abs(y - 40) < 0.01 and math.abs(x - 500) < 0.01, "edge: up (screen y grows down)")
	x, y = R.edgePoint(500, 250, 1500, 750, 1000, 500, 40)
	check(x <= 960.001 and y <= 460.001 and x >= 40 and y >= 40, "edge: diagonal stays inside")
	x, y = R.edgePoint(500, 250, 500, 250, 1000, 500, 40)
	check(x == 960, "edge: degenerate target does not NaN")
end

for zone, z in Cfg.zones do
	check(z.gap.min > 0 and z.gap.max >= z.gap.min and #z.ids >= 1, "config zone " .. zone)
end
check(Cfg.rareCall.cooldown >= 20, "cooldown >= 20s")
check(Rarities.byId[Cfg.rareCall.minRarity] ~= nil, "minRarity exists")
check(Cfg.pan.minOffset >= 60 and Cfg.pan.maxOffset <= 90, "pan offsets 60-90")

if failures > 0 then
	print(string.format("%d failure(s)", failures))
	process.exit(1)
end
print("SoundscapeRules: all tests passed")
