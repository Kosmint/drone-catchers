--!strict
-- Chapter gate (#336): adding Chapter 2 content changes nothing for a player still in Chapter 1.
-- Two copies of Shared are loaded: `full` (the real config) and `ch1` (the same config with every
-- Chapter 2 creature, hazard, sky event and pack chance removed before any rule module loads).
-- Every Chapter 1 answer of the rule modules must be identical in both.
-- Rarities, Modifiers and Boosts are not stripped (both copies share them): changes there are
-- not covered by this spec.
-- Run from the repo root:  lune run scripts/tests/ChapterGate.spec.luau
-- Exits with code 1 if a test fails.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Ch1Golden = require("./lib/Ch1Golden")
local MockShared = require("./lib/MockShared")

local failures = 0
local passes = 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function deepEqual(a: any, b: any): boolean
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		if type(a) == "userdata" then
			return tostring(a) == tostring(b)
		end
		return a == b
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- seeded RNG with NextNumber()/NextInteger() for FusionRules.roll (lune has no Roblox Random)
local function newRng(seed: number): any
	local state = (seed * 7919) % 2147483646 + 1
	local rng = {}
	function rng.NextNumber(_self: any, lo: number?, hi: number?): number
		state = (state * 48271) % 2147483647
		local u = state / 2147483647
		if lo and hi then
			return lo + (hi - lo) * u
		end
		return u
	end
	function rng.NextInteger(self: any, lo: number, hi: number): number
		return lo + math.floor(self:NextNumber() * (hi - lo + 1))
	end
	return rng
end

local function loadAll(stripChapter2: boolean)
	local mock = MockShared.create()
	local S = mock.Shared
	local Chapters = mock.require(S.Config.Chapters)
	if stripChapter2 then
		local function isCh2Zone(zoneId: string): boolean
			return (Chapters.zoneChapter[zoneId] or 1) >= 2
		end
		local Creatures = mock.require(S.Config.Creatures)
		for i = #Creatures.list, 1, -1 do
			local c = Creatures.list[i]
			if isCh2Zone(c.zone) then
				table.remove(Creatures.list, i)
				Creatures.byId[c.id] = nil
				Creatures.byZone[c.zone] = nil
			end
		end
		local Hazards = mock.require(S.Config.Hazards)
		for i = #Hazards.list, 1, -1 do
			local h = Hazards.list[i]
			if (h.chapter or 1) >= 2 then
				table.remove(Hazards.list, i)
				Hazards.byId[h.id] = nil
			end
		end
		local SkyEvents = mock.require(S.Config.SkyEvents)
		for i = #SkyEvents.list, 1, -1 do
			local e = SkyEvents.list[i]
			if e.chapter >= 2 then
				table.remove(SkyEvents.list, i)
				SkyEvents.byId[e.id] = nil
			end
		end
		local Packs = mock.require(S.Config.Packs)
		for zoneId in Packs.perZone do
			if isCh2Zone(zoneId) then
				Packs.perZone[zoneId] = nil
			end
		end
	end
	return {
		Chapters = Chapters,
		Packs = mock.require(S.Config.Packs),
		Creatures = mock.require(S.Config.Creatures),
		Rarities = mock.require(S.Config.Rarities),
		Stats = mock.require(S.Stats),
		EconomyRules = mock.require(S.EconomyRules),
		FusionRules = mock.require(S.FusionRules),
		ObservatoryRules = mock.require(S.ObservatoryRules),
		SkyEventSchedule = mock.require(S.SkyEventSchedule),
		HazardSchedule = mock.require(S.HazardSchedule),
		SpawnGen = mock.require(S.SpawnGen),
		EventSpawns = mock.require(S.EventSpawns),
		CollectionRules = mock.require(S.CollectionRules),
		PackRules = mock.require(S.PackRules),
	}
end

local full = loadAll(false)
local ch1 = loadAll(true)

-- the stripped copy really lost Chapter 2 (otherwise this spec proves nothing)
check(
	#full.Creatures.list == #ch1.Creatures.list + 12,
	"the stripped roster lost the 11 Chapter 2 creatures and the Chapter 2 Secret"
)
check(full.Creatures.byId.VoidOrca ~= nil and ch1.Creatures.byId.VoidOrca == nil, "VoidOrca only in the full roster")

-- the one rule: Stats.maxChapter(data) picks the roster through Creatures.upTo
do
	local ch1Data = { rocket = { tech = "Chemical" } }
	local ch2Data = { rocket = { tech = "OrbitalBooster" } }
	check(full.Stats.maxChapter(ch1Data) == 1, "Chemical tech -> chapter 1")
	check(full.Stats.maxChapter(ch2Data) == 2, "Orbital Booster tech -> chapter 2")
	check(full.Stats.maxChapter(nil) == 1, "no data -> chapter 1")
	local ids = {}
	for _, c in full.Creatures.upTo(full.Stats.maxChapter(ch1Data)) do
		table.insert(ids, c.id)
		check(full.Creatures.chapterOf(c.id) == 1, c.id .. " in upTo(1) is a Chapter 1 creature")
	end
	local ids1 = {}
	local riftCount = 0 -- rift creatures (#505) have no chapter: upTo never lists them
	for _, c in ch1.Creatures.list do
		if c.rift == nil and not c.pet then
			table.insert(ids1, c.id)
		end
	end
	for _, c in full.Creatures.list do
		if c.rift ~= nil or c.pet then
			riftCount += 1
			check(full.Creatures.chapterOf(c.id) == nil, c.id .. ": a rift creature / pet has no chapter")
		end
	end
	check(deepEqual(ids, ids1), "upTo(1) = the Chapter 1 roster, same order")
	check(#full.Creatures.upTo(2) == #full.Creatures.list - riftCount, "upTo(2) = the whole roster but rifts")
	check(#full.Creatures.inChapter(2) == 12, "inChapter(2) has 11 creatures + the Secret (#602)")
	check(full.Creatures.chapterOf("OrbitMite") == 2, "chapterOf OrbitMite = 2")
	check(full.Creatures.chapterOf("Nope") == nil, "chapterOf unknown = nil")
	check(#full.Creatures.upTo(0 / 0) == #ids, "upTo(NaN) falls back to chapter 1")
end

-- Market demand board (EconomyRules): server-wide, Chapter 1 only
do
	local same = true
	for slot = 0, 400 do
		if not deepEqual(full.EconomyRules.demandBoard(slot), ch1.EconomyRules.demandBoard(slot)) then
			same = false
			print("  board differs in slot " .. slot)
			break
		end
	end
	check(same, "Market demand boards identical for 401 slots")
	local owned = { id = "CloudPuff", stage = 1 }
	for slot = 0, 50 do
		local fb = full.EconomyRules.demandBoard(slot)
		check(
			full.EconomyRules.demandBonus(owned, fb) == ch1.EconomyRules.demandBonus(owned, fb),
			"demand bonus identical"
		)
		for _, e in fb do
			if e.kind == "creature" then
				check(full.Creatures.chapterOf(e.key) == 1, "board creature " .. e.key .. " is Chapter 1")
			end
		end
	end
end

-- Fusion pool and rolls (FusionRules) for a Chapter 1 player
do
	for _, r in full.Rarities.list do
		check(
			deepEqual(full.FusionRules.speciesPool(r.id, 1), ch1.FusionRules.speciesPool(r.id, 1)),
			"fusion species pool for " .. r.id .. " identical"
		)
	end
	for _, input in { "Common", "Uncommon", "Rare", "Epic" } do
		for _, count in { 3, 5, 10 } do
			for seed = 1, 40 do
				local a = full.FusionRules.roll(input, count, 1, newRng(seed))
				local b = ch1.FusionRules.roll(input, count, 1, newRng(seed))
				if not deepEqual(a, b) then
					check(false, ("fusion roll %s x%d seed %d identical"):format(input, count, seed))
				end
			end
		end
	end
	check(#full.FusionRules.speciesPool("Mythic", 1) == 0, "no Mythic in a Chapter 1 fusion pool")
	check(#full.FusionRules.speciesPool("Mythic", 2) == 1, "VoidOrca in the Chapter 2 Mythic pool")
	check(
		table.find(full.FusionRules.speciesPool("Legendary", 2), "GravityPearl") ~= nil,
		"GravityPearl in the Chapter 2 Legendary pool"
	)
end

-- Observatory (ObservatoryRules + SkyEventSchedule): Chapter 1 timetable and hints
do
	local t0 = 1764460800 + 86400 * 3
	local same = true
	for i = 0, 300 do
		local now = t0 + i * 397
		if
			not deepEqual(full.ObservatoryRules.rareHint(1, now), ch1.ObservatoryRules.rareHint(1, now))
			or not deepEqual(full.ObservatoryRules.upcomingList(1, now), ch1.ObservatoryRules.upcomingList(1, now))
			or not deepEqual(full.ObservatoryRules.zoneRows(1, now), ch1.ObservatoryRules.zoneRows(1, now))
		then
			same = false
			print("  observatory differs at " .. now)
			break
		end
	end
	check(same, "Observatory rows, upcoming list and rare hint identical for Chapter 1")
	local sameSched = true
	local w0 = full.SkyEventSchedule.windowOf(t0)
	local ch2Seen = {}
	for w = w0, w0 + 1500 do
		if not deepEqual(full.SkyEventSchedule.eventIn(1, w), ch1.SkyEventSchedule.eventIn(1, w)) then
			sameSched = false
		end
		local o = full.SkyEventSchedule.eventIn(2, w)
		if o then
			ch2Seen[o.id] = true
			check(full.Creatures.byId[o.id] == nil, "event id is not a creature id")
		end
	end
	check(sameSched, "Chapter 1 sky event timetable identical")
	for _, id in { "NebulaBloom", "SolarFlare", "CometPass", "Eclipse", "BloodMoon" } do
		check(ch2Seen[id] == true, id .. " shows up in the Chapter 2 timetable")
	end
	-- a Chapter 2 rare hint only names Chapter 2 creatures
	for i = 0, 100 do
		local h = full.ObservatoryRules.rareHint(2, t0 + i * 997)
		if h then
			check(full.Creatures.chapterOf(h.creatureId) == 2, "Chapter 2 rare hint names a Chapter 2 creature")
		end
	end
end

-- Flight: spawn plan, hazards and event riders of a Chapter 1 run
do
	local sameHaz, samePlan, sameEvents = true, true, true
	for seed = 1, 60 do
		local seedN = seed * 104729
		for _, maxAlt in { 150, 380, 600 } do
			local hf = full.HazardSchedule.build(seedN, maxAlt)
			local hc = ch1.HazardSchedule.build(seedN, maxAlt)
			if not deepEqual(hf, hc) or not deepEqual(full.HazardSchedule.build(seedN, maxAlt, 1), hc) then
				sameHaz = false
			end
			local pf = full.SpawnGen.build(seedN, 1, maxAlt)
			local pc = ch1.SpawnGen.build(seedN, 1, maxAlt)
			if not deepEqual(pf, pc) then
				samePlan = false
			end
			if not deepEqual(full.EventSpawns.build(pf, hf), ch1.EventSpawns.build(pc, hc)) then
				sameEvents = false
			end
		end
	end
	check(sameHaz, "Chapter 1 hazard schedules identical (default and chapter 1)")
	check(samePlan, "Chapter 1 spawn plans identical")
	check(sameEvents, "Chapter 1 meteor riders identical")

	-- a Chapter 2 run only gets Chapter 2 hazards and creatures
	local kinds = {}
	for _, e in full.HazardSchedule.build(4242, 600, 2) do
		kinds[e.kind] = true
	end
	for _, id in { "DebrisField", "SatelliteSweep", "Micrometeoroids", "AsteroidCollision" } do
		check(kinds[id] == true, "Chapter 2 schedule has " .. id)
	end
	for _, id in { "WindGust", "Lightning", "MeteorShower", "RadiationBelt" } do
		check(kinds[id] == nil, "Chapter 2 schedule has no " .. id)
	end
	local plan2 = full.SpawnGen.build(4242, 2, 600)
	local n = 0
	for _, s in plan2.byId do
		n += 1
		check(full.Creatures.chapterOf(s.creature) == 2, "Chapter 2 plan spawns " .. s.creature)
	end
	check(n > 0, "Chapter 2 plan has spawns")
	-- Chapter 1 meteor showers never bring a creature into a Chapter 2 run
	local ev2 = full.EventSpawns.build(plan2, full.HazardSchedule.build(4242, 600, 1))
	check(#ev2.list == 0, "no Chapter 1 riders in a Chapter 2 run")
end

-- Collection Book counts
do
	local coll = {}
	for i, c in full.Creatures.list do
		if i % 2 == 0 then
			coll[c.id] = { caught = 1, maxStage = 1, firstCaughtAt = 1 }
		end
	end
	local a = full.CollectionRules.chapterSummary(1, coll)
	local b = ch1.CollectionRules.chapterSummary(1, coll)
	check(a.caught == b.caught and a.total == b.total, "Chapter 1 book counts identical")
	check(a.total == 18, "Chapter 1 book total 18")
end

-- Packs: every pack forms only in zones of its own chapter, and a Chapter 2 run has no Chapter 1
-- pack
do
	local Chapters = full.Chapters
	for _, p in full.Packs.list do
		for _, z in p.zones do
			check(
				(Chapters.zoneChapter[z] or 0) == p.chapter,
				("pack %s (chapter %d) only forms in its chapter's zones, not %s"):format(p.id, p.chapter, z)
			)
		end
	end
	for seed = 1, 30 do
		for _, s in full.SpawnGen.build(seed * 7727, 2, 600).byId do
			if s.packKind then
				local def = full.Packs.byId[s.packKind]
				check(def ~= nil and def.chapter == 2, "Chapter 2 run pack " .. s.packKind .. " is a Chapter 2 pack")
			end
		end
	end
	for _, z in { "LowSky", "SunsetHeights", "EdgeOfSpace" } do
		check(
			deepEqual(full.PackRules.allowedIn(z), ch1.PackRules.allowedIn(z)),
			"packs allowed in " .. z .. " identical"
		)
	end
end

-- Golden fixtures recorded on origin/main before Chapter 2 existed (scripts/tests/lib/Ch1Golden.luau).
-- Unlike the stripped-copy checks above, these also catch a changed Chapter 1 creature, a
-- reordered Chapter 1 event or a change in shared rule code (seeds, pool order).
do
	local golden = serde.decode("json", fs.readFile("scripts/tests/fixtures/ch1-golden.json"))
	local now = Ch1Golden.record(MockShared.create())
	local function sameList(name: string, a: { string }, b: { string })
		local n = math.max(#a, #b)
		for i = 1, n do
			if a[i] ~= b[i] then
				check(
					false,
					("golden %s differs at row %d: main %s, now %s"):format(name, i, tostring(a[i]), tostring(b[i]))
				)
				return
			end
		end
		check(n > 0, "golden " .. name .. " is not empty")
	end
	sameList("market", golden.market, now.market)
	sameList("schedule", golden.schedule, now.schedule)
	sameList("rareHint", golden.rareHint, now.rareHint)
	for _, kind in { "spawns", "hazards" } do
		local count = 0
		for key, rows in golden[kind] do
			count += 1
			sameList(kind .. " " .. key, rows, now[kind][key] or {})
		end
		check(count == #Ch1Golden.seeds * #Ch1Golden.maxAltitudes, "golden " .. kind .. " has every seed x altitude")
	end
end

if failures > 0 then
	print(("ChapterGate: %d failure(s), %d passed"):format(failures, passes))
	process.exit(1)
end
print(("ChapterGate: %d passed"):format(passes))
