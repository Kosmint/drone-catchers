--!strict
-- Unit tests for Shared/HazardRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/HazardRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Hazards = mock.require(mock.Shared.Config.Hazards)
local HazardSchedule = mock.require(mock.Shared.HazardSchedule)
local HazardRules = mock.require(mock.Shared.HazardRules)

local passed = 0
local failures = 0

local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

type Event = {
	id: number,
	kind: string,
	t0: number,
	t1: number,
	warnAt: number,
	x: number,
	y: number,
	dirX: number,
	dirY: number,
	damage: number,
}

local function makeEvent(id: number, kind: string, t0: number, t1: number, damage: number?): Event
	local h = Hazards.byId[kind]
	local telegraph = if h then h.telegraph else 0
	local defaultDamage = if h then h.damage else 1
	return {
		id = id,
		kind = kind,
		t0 = t0,
		t1 = t1,
		warnAt = t0 - telegraph,
		x = 0,
		y = if h then h.bandFrom else 0,
		dirX = 1,
		dirY = 0,
		damage = if damage ~= nil then damage else defaultDamage,
	}
end

local EPS = 1e-4

-- "unknown": id not in the list, or event at that index has a different id
do
	local events = {
		makeEvent(1, "Lightning", 10, 12),
		makeEvent(99, "Lightning", 20, 22), -- mismatched id at index 2
	}
	local hits = {}
	check(HazardRules.canHit(events, 0, 11, hits) == "unknown", "id 0 -> unknown")
	check(HazardRules.canHit(events, -1, 11, hits) == "unknown", "negative id -> unknown")
	check(HazardRules.canHit(events, 3, 11, hits) == "unknown", "out-of-range id -> unknown")
	check(HazardRules.canHit(events, 2, 21, hits) == "unknown", "mismatched event.id -> unknown")
	check(HazardRules.canHit({}, 1, 11, hits) == "unknown", "empty events list -> unknown")
end

-- "harmless": damage <= 0 (WindGust has damage = 0; negative damage also harmless)
do
	local events = {
		makeEvent(1, "WindGust", 10, 12),
		makeEvent(2, "Lightning", 10, 12, 0),
		makeEvent(3, "Lightning", 10, 12, -1),
		makeEvent(4, "Lightning", 10, 12, 1),
	}
	local hits = {}
	check(Hazards.byId.WindGust.damage == 0, "WindGust config damage is 0")
	check(HazardRules.canHit(events, 1, 11, hits) == "harmless", "WindGust (damage 0) -> harmless")
	check(HazardRules.canHit(events, 2, 11, hits) == "harmless", "explicit damage 0 -> harmless")
	check(HazardRules.canHit(events, 3, 11, hits) == "harmless", "negative damage -> harmless")
	check(HazardRules.canHit(events, 4, 11, hits) == "ok", "positive damage -> ok")
end

-- "early" / "late" and exact + just-inside boundary tests on both edges
do
	local events = { makeEvent(1, "Lightning", 10, 12) }
	local hits = {}
	local earlyEdge = 10 - Hazards.hitSlackEarly
	local lateEdge = 12 + Hazards.hitSlackLate

	check(HazardRules.canHit(events, 1, earlyEdge - EPS, hits) == "early", "just before early edge -> early")
	check(HazardRules.canHit(events, 1, earlyEdge, hits) == "ok", "exact early edge -> ok")
	check(HazardRules.canHit(events, 1, earlyEdge + EPS, hits) == "ok", "just inside early edge -> ok")
	check(HazardRules.canHit(events, 1, 11, hits) == "ok", "middle of window -> ok")
	check(HazardRules.canHit(events, 1, lateEdge - EPS, hits) == "ok", "just inside late edge -> ok")
	check(HazardRules.canHit(events, 1, lateEdge, hits) == "ok", "exact late edge -> ok")
	check(HazardRules.canHit(events, 1, lateEdge + EPS, hits) == "late", "just after late edge -> late")
end

-- "spent": hazard without maxHits allows exactly 1 hit
do
	local lightningCfg = Hazards.byId.Lightning
	check(lightningCfg.maxHits == nil, "Lightning has no maxHits (defaults to 1)")

	local events = { makeEvent(1, "Lightning", 10, 12) }
	local hits = {}
	check(HazardRules.canHit(events, 1, 10.5, hits) == "ok", "Lightning hit 1 -> ok")
	HazardRules.record(hits, 1, 10.5)
	check(HazardRules.canHit(events, 1, 11.0, hits) == "spent", "Lightning hit 2 -> spent")
end

-- "tooSoon" and "spent": MeteorShower allows maxHits with hitGap between hits
do
	local showerCfg = Hazards.byId.MeteorShower
	local maxHits = showerCfg.maxHits or 1
	local hitGap = showerCfg.hitGap or 0
	check(maxHits >= 2, "MeteorShower has maxHits >= 2")
	check(hitGap > 0, "MeteorShower has positive hitGap")

	local t0 = 20
	local t1 = t0 + math.max(showerCfg.duration, (maxHits + 2) * hitGap)
	local events = { makeEvent(1, "MeteorShower", t0, t1) }
	local hits = {}

	local t = t0
	for i = 1, maxHits do
		check(HazardRules.canHit(events, 1, t, hits) == "ok", ("MeteorShower hit %d -> ok"):format(i))
		HazardRules.record(hits, 1, t)
		if i < maxHits then
			check(
				HazardRules.canHit(events, 1, t + hitGap - EPS, hits) == "tooSoon",
				("MeteorShower hit %d just inside hitGap -> tooSoon"):format(i + 1)
			)
			check(
				HazardRules.canHit(events, 1, t + hitGap, hits) == "ok",
				("MeteorShower hit %d at exact hitGap -> ok"):format(i + 1)
			)
			check(
				HazardRules.canHit(events, 1, t + hitGap + EPS, hits) == "ok",
				("MeteorShower hit %d just past hitGap -> ok"):format(i + 1)
			)
		end
		t += hitGap
	end

	check(HazardRules.canHit(events, 1, t, hits) == "spent", "MeteorShower after maxHits -> spent")
	check(HazardRules.canHit(events, 1, t + hitGap * 2, hits) == "spent", "MeteorShower stays spent later")
end

-- HazardRules.record: creates { count = 1, last = t }, then increments count and updates last
do
	local hits: { [number]: { count: number, last: number } } = {}
	HazardRules.record(hits, 5, 12.5)
	check(hits[5] ~= nil and hits[5].count == 1 and hits[5].last == 12.5, "record first -> count 1, last t")

	HazardRules.record(hits, 5, 15.0)
	check(hits[5].count == 2 and hits[5].last == 15.0, "record second -> count 2, last updated")

	HazardRules.record(hits, 5, 18.25)
	check(hits[5].count == 3 and hits[5].last == 18.25, "record third -> count 3, last updated")

	HazardRules.record(hits, 7, 30.0)
	check(hits[7] ~= nil and hits[7].count == 1 and hits[7].last == 30.0, "record new id -> separate entry")
	check(hits[5].count == 3 and hits[5].last == 18.25, "record new id -> existing entry intact")
end

-- integration with HazardSchedule.build(seed, maxAltitude)
do
	local events = HazardSchedule.build(42, 600)
	local gust, strike, shower
	for _, e in events do
		if e.kind == "WindGust" and not gust then
			gust = e
		elseif e.kind == "Lightning" and not strike then
			strike = e
		elseif e.kind == "MeteorShower" and not shower then
			shower = e
		end
	end
	check(gust ~= nil and strike ~= nil and shower ~= nil, "schedule seed 42 has all 3 timed kinds")
	if gust and strike and shower then
		local hits = {}
		check(HazardRules.canHit(events, #events + 1, strike.t0, hits) == "unknown", "schedule: unknown id")
		check(HazardRules.canHit(events, gust.id, gust.t0, hits) == "harmless", "schedule: WindGust -> harmless")
		check(
			HazardRules.canHit(events, strike.id, strike.t0 - Hazards.hitSlackEarly - EPS, hits) == "early",
			"schedule: Lightning early"
		)
		check(
			HazardRules.canHit(events, strike.id, strike.t1 + Hazards.hitSlackLate + EPS, hits) == "late",
			"schedule: Lightning late"
		)
		check(HazardRules.canHit(events, strike.id, strike.t0, hits) == "ok", "schedule: Lightning ok")
		HazardRules.record(hits, strike.id, strike.t0)
		check(HazardRules.canHit(events, strike.id, strike.t0, hits) == "spent", "schedule: Lightning spent")

		local hitGap = Hazards.byId.MeteorShower.hitGap or 0
		check(HazardRules.canHit(events, shower.id, shower.t0, hits) == "ok", "schedule: MeteorShower hit 1 ok")
		HazardRules.record(hits, shower.id, shower.t0)
		check(
			HazardRules.canHit(events, shower.id, shower.t0 + hitGap - EPS, hits) == "tooSoon",
			"schedule: MeteorShower tooSoon"
		)
		check(
			HazardRules.canHit(events, shower.id, shower.t0 + hitGap + EPS, hits) == "ok",
			"schedule: MeteorShower hit 2 ok after hitGap"
		)
	end
end

if failures > 0 then
	print(("HazardRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("HazardRules: %d passed"):format(passed))
