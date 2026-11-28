--!strict
-- Unit tests for Shared/HazardRewards (run with lune).
-- Run from the repo root:  lune run scripts/tests/HazardRewards.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Hazards = mock.require(Shared.Config.Hazards)
local HazardSchedule = mock.require(Shared.HazardSchedule)
local HazardRewards = mock.require(Shared.HazardRewards)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function isEmpty(t: { [string]: number }): boolean
	return next(t) == nil
end

local function countKeys(t: { [string]: number }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local function makeEvent(id: number, kind: string, t0: number, t1: number, y: number?): any
	return {
		id = id,
		kind = kind,
		t0 = t0,
		t1 = t1,
		warnAt = t0 - 3,
		x = 0,
		y = y or 300,
		dirX = 0,
		dirY = 0,
		damage = 1,
	}
end

local showerCfg = Hazards.byId.MeteorShower
local showerRewards = showerCfg.rewards
assert(showerRewards ~= nil, "Config/Hazards.byId.MeteorShower.rewards must exist")

-- inside window + band -> Config/Hazards MeteorShower rewards
do
	local events = { makeEvent(1, "MeteorShower", 30, 60) }
	local expectedCount = countKeys(showerRewards)
	local samples = {
		{ t = 30, alt = showerCfg.bandFrom, label = "t0 + bandFrom" },
		{ t = 45, alt = 300, label = "mid window + mid band" },
		{ t = 60, alt = showerCfg.bandTo, label = "t1 + bandTo" },
	}
	for _, sample in samples do
		local mults = HazardRewards.modifierMults(events, sample.t, sample.alt)
		check(countKeys(mults) == expectedCount, sample.label .. ": exact modifier count")
		for id, want in showerRewards do
			check(mults[id] == want, ("%s: %s == %s"):format(sample.label, id, tostring(want)))
		end
	end
end

-- just before t0, just after t1 -> empty (no slack on the window)
do
	local events = { makeEvent(1, "MeteorShower", 30, 60) }
	check(isEmpty(HazardRewards.modifierMults(events, 29.999, 300)), "just before t0 -> empty")
	check(isEmpty(HazardRewards.modifierMults(events, 27, 300)), "during telegraph (warnAt) -> empty")
	check(isEmpty(HazardRewards.modifierMults(events, 60.001, 300)), "just after t1 -> empty")
	check(isEmpty(HazardRewards.modifierMults({}, 45, 300)), "no events -> empty")
end

-- altitude below bandFrom / above bandTo -> empty
do
	local events = { makeEvent(1, "MeteorShower", 30, 60) }
	local below = HazardRewards.modifierMults(events, 45, showerCfg.bandFrom - 0.001)
	local above = HazardRewards.modifierMults(events, 45, showerCfg.bandTo + 0.001)
	check(isEmpty(below), "altitude below bandFrom -> empty")
	check(isEmpty(above), "altitude above bandTo -> empty")
end

-- hazards without rewards (WindGust, Cold, unknown) -> empty;
-- Lightning defines rewards in Config/Hazards -> boosted inside its band, empty outside
do
	local windCfg = Hazards.byId.WindGust
	check(windCfg.rewards == nil, "WindGust has no rewards")
	local windEvents = { makeEvent(1, "WindGust", 10, 20, 100) }
	check(isEmpty(HazardRewards.modifierMults(windEvents, 15, 100)), "active WindGust -> empty")

	local coldCfg = Hazards.byId.Cold
	check(coldCfg.rewards == nil, "Cold has no rewards")
	local coldEvents = { makeEvent(2, "Cold", 10, 20, 500) }
	check(isEmpty(HazardRewards.modifierMults(coldEvents, 15, 500)), "active Cold -> empty")

	local unknownEvents = { makeEvent(3, "NoSuchHazard", 10, 20, 300) }
	check(isEmpty(HazardRewards.modifierMults(unknownEvents, 15, 300)), "unknown hazard -> empty")

	local lightningCfg = Hazards.byId.Lightning
	local lightningRewards = lightningCfg.rewards
	if lightningRewards then
		local lEvents = { makeEvent(4, "Lightning", 10, 20, 350) }
		local inBand = HazardRewards.modifierMults(lEvents, 15, 350)
		for id, want in lightningRewards do
			check(inBand[id] == want, ("Lightning in band: %s == %s"):format(id, tostring(want)))
		end
		local outBand = HazardRewards.modifierMults(lEvents, 15, lightningCfg.bandFrom - 1)
		check(isEmpty(outBand), "Lightning outside band -> empty")
	end
end

-- two overlapping events boosting the same id -> max, not product
do
	local events = {
		makeEvent(1, "MeteorShower", 30, 60),
		makeEvent(2, "MeteorShower", 40, 70),
	}
	local mults = HazardRewards.modifierMults(events, 50, 300)
	for id, want in showerRewards do
		check(mults[id] == want, ("overlapping showers take max (%s == %s, not product)"):format(id, tostring(want)))
	end

	-- distinct multipliers on the same modifier id: max regardless of event order
	Hazards.byId._TestLow = {
		id = "_TestLow",
		name = "Test Low",
		bandFrom = 200,
		bandTo = 600,
		duration = 10,
		telegraph = 0,
		damage = 0,
		rewards = { Molten = 2 },
	}
	Hazards.byId._TestHigh = {
		id = "_TestHigh",
		name = "Test High",
		bandFrom = 200,
		bandTo = 600,
		duration = 10,
		telegraph = 0,
		damage = 0,
		rewards = { Molten = 7 },
	}
	local lowFirst = { makeEvent(1, "_TestLow", 10, 20), makeEvent(2, "_TestHigh", 10, 20) }
	local highFirst = { makeEvent(1, "_TestHigh", 10, 20), makeEvent(2, "_TestLow", 10, 20) }
	check(HazardRewards.modifierMults(lowFirst, 15, 300).Molten == 7, "overlap low then high -> max (7)")
	check(HazardRewards.modifierMults(highFirst, 15, 300).Molten == 7, "overlap high then low -> max (7)")
	Hazards.byId._TestLow = nil
	Hazards.byId._TestHigh = nil
end

-- real HazardSchedule.build(seed, 600): middle of first MeteorShower at altitude 300 -> boosted
do
	local events = HazardSchedule.build(9, 600)
	local firstShower = nil
	for _, e in events do
		if e.kind == "MeteorShower" then
			firstShower = e
			break
		end
	end
	check(firstShower ~= nil, "seed 9 schedule has a MeteorShower")
	if firstShower then
		local mid = (firstShower.t0 + firstShower.t1) / 2
		local mults = HazardRewards.modifierMults(events, mid, 300)
		for id, want in showerRewards do
			check(mults[id] == want, ("real schedule mid-shower at 300: %s == %s"):format(id, tostring(want)))
		end
		local lowAlt = HazardRewards.modifierMults(events, mid, 100)
		for id in showerRewards do
			check(lowAlt[id] == nil, ("real schedule mid-shower at 100 (Low Sky): %s not boosted"):format(id))
		end
		local before = HazardRewards.modifierMults(events, firstShower.t0 - 1, 300)
		for id in showerRewards do
			check(before[id] == nil, ("real schedule before first shower: %s not boosted"):format(id))
		end
	end
end

if failures > 0 then
	print(("HazardRewards: %d failure(s)"):format(failures))
	process.exit(1)
end
print("HazardRewards: all tests passed")
