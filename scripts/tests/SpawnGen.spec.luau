--!strict
-- Unit tests for Shared/SpawnGen determinism and structure (run with lune).
-- Run from the repo root:  lune run scripts/tests/SpawnGen.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Balance = mock.require(Shared.Config.Balance)
local SpawnGen = mock.require(Shared.SpawnGen)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local SPAWN_FIELDS = { "id", "creature", "zone", "index", "group", "slot", "x", "y", "phase" }

-- true if two plans are identical in every field
local function samePlan(a: any, b: any): boolean
	if a.seed ~= b.seed or #a.zones ~= #b.zones then
		return false
	end
	for zi, za in a.zones do
		local zb = b.zones[zi]
		if za.zone ~= zb.zone or za.from ~= zb.from or za.to ~= zb.to or za.active ~= zb.active then
			return false
		end
		if #za.queue ~= #zb.queue then
			return false
		end
		for i, sa in za.queue do
			local sb = zb.queue[i]
			for _, f in SPAWN_FIELDS do
				if sa[f] ~= sb[f] then
					return false
				end
			end
		end
	end
	return true
end

local MAX_ALT = 600
local plan = SpawnGen.build(12345, 1, MAX_ALT)

check(#plan.zones >= 1, "build: at least one zone")
check(plan.seed == 12345, "build: plan keeps the seed")

-- determinism
do
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT)), "same input -> identical plan")
	check(
		samePlan(SpawnGen.build(777, 1, 400), SpawnGen.build(777, 1, 400)),
		"same input (seed 777, alt 400) -> identical"
	)
	check(not samePlan(plan, SpawnGen.build(54321, 1, MAX_ALT)), "different seed -> different plan")
	check(not samePlan(plan, SpawnGen.build(12346, 1, MAX_ALT)), "adjacent seed -> different plan")
end

-- structure of every queue
do
	local seenIds: { [number]: boolean } = {}
	local total = 0
	for _, zp in plan.zones do
		check(#zp.queue >= zp.active, ("zone %s: queue at least `active` long"):format(zp.zone))
		check(zp.active >= 4, ("zone %s: active >= 4"):format(zp.zone))
		check(zp.from < zp.to, ("zone %s: from < to"):format(zp.zone))
		local halfWidth = Balance.flight.halfWidth - 10
		local lastGroup = 0
		local closedGroups: { [number]: boolean } = {}
		local expectedSlot = 0
		for i, s in zp.queue do
			total += 1
			check(s.index == i, ("zone %s: index matches position at %d"):format(zp.zone, i))
			check(s.zone == zp.zone, "spawn zone matches its ZonePlan")
			check(not seenIds[s.id], ("id %d unique"):format(s.id))
			seenIds[s.id] = true
			check(plan.byId[s.id] == s, ("byId maps id %d to the queue entry"):format(s.id))
			check(s.x >= -halfWidth and s.x <= halfWidth, "x inside the flight band")
			check(s.y >= zp.from and s.y <= zp.to, "y inside the zone")
			-- groups are contiguous: once a group ends it never comes back
			if s.group ~= lastGroup then
				check(not closedGroups[s.group], ("group %d is contiguous"):format(s.group))
				if lastGroup ~= 0 then
					closedGroups[lastGroup] = true
				end
				lastGroup = s.group
				expectedSlot = 0
			end
			expectedSlot += 1
			check(s.slot == expectedSlot, ("group %d: slots count 1,2,3..."):format(s.group))
		end
		-- all members of a swarm share position and creature
		local first: { [number]: any } = {}
		for _, s in zp.queue do
			local f = first[s.group]
			if f == nil then
				first[s.group] = s
			else
				check(
					f.x == s.x and f.y == s.y and f.creature == s.creature,
					("group %d shares position/creature"):format(s.group)
				)
			end
		end
	end
	local byIdCount = 0
	for _ in plan.byId do
		byIdCount += 1
	end
	check(byIdCount == total, "byId holds exactly every queue entry")
end

-- maxAltitude caps the zones
do
	for _, alt in { 200, 300, 400, 600 } do
		local p = SpawnGen.build(1, 1, alt)
		check(#p.zones >= 1, ("alt %d: has zones"):format(alt))
		for _, zp in p.zones do
			check(zp.to <= alt, ("alt %d: zone %s stays below the cap"):format(alt, zp.zone))
		end
	end
	local low = SpawnGen.build(1, 1, 200)
	check(#low.zones == 1 and low.zones[1].zone == "LowSky", "alt 200: only Low Sky")
	local mid = SpawnGen.build(1, 1, 400)
	check(#mid.zones == 2 and mid.zones[2].zone == "SunsetHeights", "alt 400: Low Sky + Sunset Heights")
	check(#plan.zones >= #mid.zones, "alt 600 has at least as many zones as alt 400")
	check(#SpawnGen.build(1, 1, 0).zones == 0, "alt 0: no zones")
end

-- luck (#208): luck 1 = the plan without luck, same seed + luck = same plan, more luck = more rares
do
	local Rarities = mock.require(Shared.Config.Rarities)
	local Creatures = mock.require(Shared.Config.Creatures)
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, 1)), "luck 1 = today's plan")
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, 0 / 0)), "NaN luck = no luck")
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, 0.2)), "luck below 1 never thins rares")
	check(
		samePlan(SpawnGen.build(12345, 1, MAX_ALT, nil, 3), SpawnGen.build(12345, 1, MAX_ALT, nil, 3)),
		"same seed + luck -> identical plan"
	)
	local cap = Balance.luck.cap
	local function sameAt(a: number, b: number): boolean
		for seed = 1, 20 do
			if not samePlan(SpawnGen.build(seed, 1, MAX_ALT, nil, a), SpawnGen.build(seed, 1, MAX_ALT, nil, b)) then
				return false
			end
		end
		return true
	end
	check(sameAt(cap, cap + 0.5), "luck above Balance.luck.cap = the cap")
	check(sameAt(cap, 1e9), "huge luck = the cap")
	check(not sameAt(cap - 1, cap), "luck just below the cap still differs from the cap")
	local function rareCount(luck: number): number
		local n = 0
		for seed = 1, 40 do
			for _, zp in SpawnGen.build(seed, 1, MAX_ALT, nil, luck).zones do
				for _, s in zp.queue do
					if Rarities.byId[Creatures.byId[s.creature].rarity].rank >= 3 then
						n += 1
					end
				end
			end
		end
		return n
	end
	check(rareCount(3) > rareCount(1), "luck 3 spawns more Rare+ creatures than luck 1")
end

-- per-zone sky event inputs (#283): zoneEvents replace eventId / luck in their zone only
do
	local Rarities = mock.require(Shared.Config.Rarities)
	local Creatures = mock.require(Shared.Config.Creatures)
	local Chapters = mock.require(Shared.Config.Chapters)
	local zones = Chapters.get(1).zones
	local lastZone = zones[#zones].id
	local function zoneOf(p: any, id: string): any
		for _, zp in p.zones do
			if zp.zone == id then
				return zp
			end
		end
		return nil
	end
	local function sameZone(a: any, b: any): boolean
		if a == nil or b == nil then
			return a == b
		end
		return samePlan({ seed = 0, zones = { a } }, { seed = 0, zones = { b } })
	end

	-- no / empty / junk inputs = the plan without them
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, nil, nil)), "zoneEvents nil = today's plan")
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, nil, {})), "zoneEvents {} = today's plan")
	local junk: any = { [lastZone] = { eventId = 5, luck = "x" }, LowSky = "junk", Nowhere = { luck = 3 } }
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, nil, junk)), "malformed zoneEvents are ignored")
	local bad: any = { [lastZone] = { luck = 0 / 0 } }
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, nil, bad)), "NaN zone luck = no luck")
	local junkAll: any = "junk"
	check(samePlan(plan, SpawnGen.build(12345, 1, MAX_ALT, nil, nil, junkAll)), "non-table zoneEvents ignored")

	-- a zone entry without luck keeps the run's luck; with the run's luck = the same plan
	local runLuck3 = SpawnGen.build(12345, 1, MAX_ALT, nil, 3)
	check(
		samePlan(runLuck3, SpawnGen.build(12345, 1, MAX_ALT, nil, 3, { [lastZone] = {} })),
		"zone entry without luck falls back to run luck"
	)
	local all3 = {}
	for _, z in zones do
		all3[z.id] = { luck = 3 }
	end
	check(samePlan(runLuck3, SpawnGen.build(12345, 1, MAX_ALT, nil, 1, all3)), "luck 3 in every zone = run luck 3")

	-- luck in the last zone only: earlier zones unchanged, the last zone gets more rares
	local function rareIn(zoneId: string, zoneLuck: number?): number
		local n = 0
		for seed = 1, 60 do
			local ze = if zoneLuck then { [zoneId] = { luck = zoneLuck } } else nil
			local zp = zoneOf(SpawnGen.build(seed, 1, MAX_ALT, nil, nil, ze), zoneId)
			for _, s in (if zp then zp.queue else {}) do
				if Rarities.byId[Creatures.byId[s.creature].rarity].rank >= 3 then
					n += 1
				end
			end
		end
		return n
	end
	local lucky = SpawnGen.build(12345, 1, MAX_ALT, nil, nil, { [lastZone] = { luck = 3 } })
	for i = 1, #zones - 1 do
		check(
			sameZone(zoneOf(plan, zones[i].id), zoneOf(lucky, zones[i].id)),
			"luck in " .. lastZone .. " leaves " .. zones[i].id .. " unchanged"
		)
	end
	check(not sameZone(zoneOf(plan, lastZone), zoneOf(lucky, lastZone)), "zone luck changes that zone")
	check(rareIn(lastZone, 3) > rareIn(lastZone, nil), "zone luck 3 spawns more Rare+ in that zone")
	check(
		samePlan(lucky, SpawnGen.build(12345, 1, MAX_ALT, nil, nil, { [lastZone] = { luck = 3 } })),
		"same seed + zoneEvents -> identical plan (client = server)"
	)

	-- conditional creatures: only in the zone whose entry names their event
	for _, c in Creatures.list do
		if c.condition and (Rarities.spawnWeights[c.rarity] or 0) > 0 then
			local function count(ze: any): number
				local n = 0
				for seed = 1, 60 do
					for _, zp in SpawnGen.build(seed, 1, MAX_ALT, nil, nil, ze).zones do
						for _, s in zp.queue do
							if s.creature == c.id then
								n += 1
							end
						end
					end
				end
				return n
			end
			local cond = c.condition :: string
			check(count(nil) == 0, c.id .. ": no event -> never spawns")
			check(count({ [c.zone] = { eventId = cond } }) > 0, c.id .. ": its event in its zone -> spawns")
			local other = if c.zone == zones[1].id then zones[2].id else zones[1].id
			check(count({ [other] = { eventId = cond } }) == 0, c.id .. ": its event in another zone -> never")
		end
	end
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("SpawnGen: all tests passed")
