--!strict
-- Unit tests for Shared/SecretSpawns (Stage 11 #602, run with lune): the server's once-per-run
-- Secret roll, its placement in the run's plan and the catch check.
-- Run from the repo root:  lune run scripts/tests/SecretSpawns.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local SecretSpawns = mock.require(Shared.SecretSpawns)
local SpawnGen = mock.require(Shared.SpawnGen)
local EventSpawns = mock.require(Shared.EventSpawns)
local Rifts = mock.require(Shared.Config.Rifts)
local Creatures = mock.require(Shared.Config.Creatures)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0
local AT = 1000 -- os.time() at launch in these tests
local HIT = 0 -- an rng value that always hits a 1 in 2000 roll
local MISS = 0.9999

local function const(v: number): () -> number
	return function(): number
		return v
	end
end

-- an rng that answers `first` for the roll, then 0.25, 0.5, 0.75 ... for the position draws
local function seq(first: number): () -> number
	local n = 0
	return function(): number
		n += 1
		if n == 1 then
			return first
		end
		return ((n - 1) % 4) * 0.25
	end
end

local function occ(id: string, chapter: number, zone: string, startsAt: number?, endsAt: number?): any
	return { id = id, chapter = chapter, zone = zone, startsAt = startsAt or 0, endsAt = endsAt or 5000, window = -1 }
end

local function zoneOf(plan: any, zoneId: string): any
	for _, zp in plan.zones do
		if zp.zone == zoneId then
			return zp
		end
	end
	return nil
end

local ch1Full = SpawnGen.build(1234, 1, 600, nil, 1, nil, 1) -- reaches Edge of Space
local ch1Low = SpawnGen.build(1234, 1, 300, nil, 1, nil, 1) -- stops in Sunset Heights
local ch2Full = SpawnGen.build(99, 2, 600, nil, 1, nil, 1)
check(zoneOf(ch1Full, "EdgeOfSpace") ~= nil, "fixture: the full Chapter 1 plan reaches Edge of Space")
check(zoneOf(ch1Low, "EdgeOfSpace") == nil, "fixture: the low Chapter 1 plan does not")
check(zoneOf(ch2Full, "MoonApproach") ~= nil, "fixture: the Chapter 2 plan reaches Moon Approach")

local aurora = { occ("AuroraNight", 1, "EdgeOfSpace") }

-- id range: one id, outside every other spawn id range
do
	check(SecretSpawns.isSecretId(SecretSpawns.ID), "ID is the secret id")
	check(not SecretSpawns.isSecretId(SecretSpawns.ID + 1), "ID + 1 is not")
	check(
		not SecretSpawns.isSecretId(1) and not SecretSpawns.isSecretId(EventSpawns.ID_OFFSET + 1),
		"plan / event ids are not"
	)
	check(not SecretSpawns.isSecretId("150001"), "a string is not")
	check(SecretSpawns.ID > EventSpawns.MAX_ID and SecretSpawns.ID < Rifts.ID_OFFSET, "between event and rift ids")
	local maxPlanId = 0
	for id in ch1Full.byId do
		maxPlanId = math.max(maxPlanId, id)
	end
	check(maxPlanId < SecretSpawns.ID, "SpawnGen ids stay below the secret id")
end

-- eligible + rolled: exactly one secret, in the secret's zone
do
	local s, rolled = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, seq(HIT), false)
	check(rolled == true, "eligible -> rolled")
	check(s ~= nil, "eligible + hit -> a secret")
	if s then
		check(s.id == SecretSpawns.ID, "secret id")
		check(s.creature == "HushLantern", "Chapter 1 secret is Hush Lantern")
		check(s.zone == "EdgeOfSpace", "in Edge of Space")
		check(math.abs(s.x) <= SecretSpawns.X_RANGE, "x inside X_RANGE")
		check(s.v >= 0 and s.v <= 1, "v in 0..1")
		check(Creatures.byId[s.creature] ~= nil, "the creature exists in Config/Creatures")
		check(Creatures.byId[s.creature].rarity == "Secret", "rarity Secret")
		local sp = SecretSpawns.place(s, ch1Full)
		local zp = zoneOf(ch1Full, "EdgeOfSpace")
		check(sp ~= nil, "placed in the plan")
		if sp then
			check(sp.zone == "EdgeOfSpace" and sp.creature == "HushLantern", "placed spawn zone + creature")
			check(sp.y >= zp.from and sp.y <= zp.to, "placed inside the zone's spawn band")
			check(sp.index == 0, "in no zone queue")
			check(ch1Full.byId[sp.id] == nil, "the spawn plan itself is unchanged (no extra plan entry)")
		end
	end
	-- a roll is a single result: many runs, never two secrets in one, never another zone
	for i = 1, 50 do
		local plan = SpawnGen.build(i, 1, 600, nil, 1, nil, 1)
		local one = SecretSpawns.roll(1, plan, aurora, AT, 4, const(HIT), false)
		check(one ~= nil and one.zone == "EdgeOfSpace", "seed " .. i .. ": hit lands in Edge of Space only")
	end
end

-- eligible but missed: no secret, the roll still counts (a QA force is used up)
do
	local s, rolled = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, const(MISS), false)
	check(s == nil and rolled == true, "eligible + miss -> nothing, rolled")
	local f, frolled = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, const(MISS), true)
	check(f ~= nil and frolled == true, "QA force hits an eligible roll")
end

-- luck: divides the odds, capped (SecretRules)
do
	check(SecretSpawns.roll(1, ch1Full, aurora, AT, 4, seq(1 / 500 - 1e-9), false) ~= nil, "luck 4 -> 1 in 500 hits")
	check(SecretSpawns.roll(1, ch1Full, aurora, AT, 1, seq(1 / 500 - 1e-9), false) == nil, "luck 1 misses that")
	check(SecretSpawns.roll(1, ch1Full, aurora, AT, 99, seq(1 / 500), false) == nil, "luck cap holds")
end

-- not eligible: never a secret, never rolled, even with the QA force
do
	local function none(chapter: number, plan: any, events: any, at: number, msg: string)
		local s, rolled = SecretSpawns.roll(chapter, plan, events, at, 4, const(HIT), true)
		check(s == nil and rolled == false, msg)
	end
	none(1, ch1Full, {}, AT, "no sky event -> nothing")
	none(1, ch1Full, { occ("StarShower", 1, "EdgeOfSpace") }, AT, "another event in the zone -> nothing")
	none(1, ch1Full, { occ("AuroraNight", 1, "SunsetHeights") }, AT, "the event in another zone -> nothing")
	none(
		1,
		ch1Full,
		{ occ("AuroraNight", 1, "EdgeOfSpace", AT + 60, AT + 600) },
		AT,
		"event not started yet -> nothing"
	)
	none(1, ch1Full, { occ("AuroraNight", 1, "EdgeOfSpace", 0, AT) }, AT, "event already over -> nothing")
	none(1, ch1Low, aurora, AT, "route never reaches Edge of Space -> nothing")
	none(2, ch2Full, aurora, AT, "Chapter 2 run with the Chapter 1 event -> nothing")
	none(2, ch2Full, { occ("BloodMoon", 2, "AsteroidBelt") }, AT, "Blood Moon in the wrong zone -> nothing")
	none(1, ch1Full, { occ("BloodMoon", 2, "MoonApproach") }, AT, "Chapter 1 run with the Chapter 2 event -> nothing")
	none(3, ch1Full, aurora, AT, "a chapter without a secret -> nothing")
	none(nan :: any, ch1Full, aurora, AT, "NaN chapter -> nothing")
	none(1, ch1Full, aurora, nan, "NaN time -> nothing")
	none(1, {} :: any, aurora, AT, "empty plan -> nothing")
	none(1, nil :: any, aurora, AT, "nil plan -> nothing")
	none(1, ch1Full, nil :: any, AT, "nil events -> nothing")
	local s, rolled = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, nil :: any, true)
	check(s == nil and rolled == false, "no rng -> nothing")
end

-- Chapter 2: Red Hollow Moth in Moon Approach during the Blood Moon
do
	local s = SecretSpawns.roll(2, ch2Full, { occ("BloodMoon", 2, "MoonApproach") }, AT, 1, seq(HIT), false)
	check(s ~= nil and s.creature == "RedHollowMoth" and s.zone == "MoonApproach", "Chapter 2 secret")
end

-- a throwing rng after the hit only moves the position, never breaks the roll
do
	local n = 0
	local s = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, function(): number
		n += 1
		if n > 1 then
			error("boom")
		end
		return HIT
	end, false)
	check(s ~= nil and s.x == 0 and s.v == 0.5, "bad position draws fall back to the middle")
end

-- place(): follows the final plan (launch grade / debris can drop the zone)
do
	local s = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, seq(HIT), false)
	check(SecretSpawns.place(nil, ch1Full) == nil, "no secret -> no spawn")
	check(SecretSpawns.place(s, ch1Low) == nil, "zone left the plan -> no spawn")
	local lower = SpawnGen.build(1234, 1, 520, nil, 1, nil, 1)
	local sp = SecretSpawns.place(s, lower)
	local zp = zoneOf(lower, "EdgeOfSpace")
	check(sp ~= nil and zp ~= nil and sp.y >= zp.from and sp.y <= zp.to, "a lower max altitude keeps it in the band")
end

-- canCatch(): server check; an unplanned secret is refused, a planned one only once
do
	local s = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, seq(HIT), false)
	local sp, why = SecretSpawns.canCatch(nil, ch1Full, SecretSpawns.ID, {})
	check(sp == nil and why == "gone", "no secret planned this run -> refused (forged catch)")
	local sp2, why2 = SecretSpawns.canCatch(s, ch1Full, SecretSpawns.ID + 1, {})
	check(sp2 == nil and why2 == "gone", "another id -> refused")
	local caught: { [number]: boolean } = {}
	local ok1 = SecretSpawns.canCatch(s, ch1Full, SecretSpawns.ID, caught)
	check(ok1 ~= nil and ok1.creature == "HushLantern", "planned secret -> its spawn")
	caught[SecretSpawns.ID] = true
	local sp3, why3 = SecretSpawns.canCatch(s, ch1Full, SecretSpawns.ID, caught)
	check(sp3 == nil and why3 == "gone", "already caught -> refused (no duplicate)")
	local sp4, why4 = SecretSpawns.canCatch(s, ch1Low, SecretSpawns.ID, {})
	check(sp4 == nil and why4 == "gone", "its zone left the plan -> refused")
end

-- fromReply(): the client keeps only a clean copy
do
	local s = SecretSpawns.roll(1, ch1Full, aurora, AT, 1, seq(HIT), false) :: any
	local copy = SecretSpawns.fromReply(s)
	check(copy ~= nil and copy ~= s and copy.creature == s.creature and copy.x == s.x, "valid reply -> copy")
	local function bad(patch: { [string]: any }, msg: string)
		local t = table.clone(s)
		for k, v in patch do
			t[k] = v
		end
		check(SecretSpawns.fromReply(t) == nil, msg)
	end
	bad({ id = 1 }, "wrong id")
	bad({ creature = "CloudPuff" }, "not a secret creature")
	bad({ zone = "LowSky" }, "zone does not match the secret")
	bad({ x = nan }, "NaN x")
	bad({ x = SecretSpawns.X_RANGE + 1 }, "x out of range")
	bad({ v = 1.5 }, "v above 1")
	bad({ v = -0.1 }, "v below 0")
	bad({ phase = math.huge }, "inf phase")
	check(SecretSpawns.fromReply(nil) == nil and SecretSpawns.fromReply("x") == nil, "junk -> nil")
end

-- Secrets never come from a zone spawn table, not even with max luck and their event on
do
	local found = false
	local zoneEvents = { EdgeOfSpace = { eventId = "AuroraNight", luck = 10 } }
	for seed = 1, 200 do
		local plan = SpawnGen.build(seed, 1, 600, nil, 10, zoneEvents, 1.3)
		for _, sp in plan.byId do
			if Creatures.byId[sp.creature].rarity == "Secret" then
				found = true
			end
		end
		local plan2 =
			SpawnGen.build(seed, 2, 600, nil, 10, { MoonApproach = { eventId = "BloodMoon", luck = 10 } }, 1.3)
		for _, sp in plan2.byId do
			if Creatures.byId[sp.creature].rarity == "Secret" then
				found = true
			end
		end
	end
	check(not found, "no Secret in 400 SpawnGen plans")
end

-- rollAllowed: ROLL_GAP between eligible rolls (#606 review: no abort-and-reroll)
do
	local gap = SecretSpawns.ROLL_GAP
	check(gap >= 60, "ROLL_GAP is at least a minute")
	check(SecretSpawns.rollAllowed(nil, 0) == true, "first roll allowed")
	check(SecretSpawns.rollAllowed(100, 100 + gap - 0.01) == false, "inside the gap: no roll")
	check(SecretSpawns.rollAllowed(100, 100 + gap) == true, "at the gap: roll")
	check(SecretSpawns.rollAllowed(100, 100 + gap * 3) == true, "long after: roll")
	check(SecretSpawns.rollAllowed(0 / 0, 5) == true, "NaN last roll counts as none")
	check(SecretSpawns.rollAllowed("x" :: any, 5) == true, "junk last roll counts as none")
end

print(("SecretSpawns: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
