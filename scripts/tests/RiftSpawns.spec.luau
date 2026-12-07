--!strict
-- Unit tests for Shared/RiftSpawns (Stage 11 #505, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftSpawns.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Rifts = mock.require(mock.Shared.Config.Rifts)
local RiftRules = mock.require(mock.Shared.RiftRules)
local RiftSpawns = mock.require(mock.Shared.RiftSpawns)
local Creatures = mock.require(mock.Shared.Config.Creatures)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local R1 = Rifts.byId.Anomaly

local function same(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for i, x in a do
		local y = b[i]
		for _, k in { "id", "creatureId", "appearAt", "lifetime", "x", "y", "phase" } do
			if x[k] ~= y[k] then
				return false
			end
		end
	end
	return true
end

-- determinism: same seed -> same list; different seeds -> different lists
do
	for _, seed in { 1, 42, 123456, 2 ^ 31 - 2 } do
		check(same(RiftSpawns.build(seed, R1), RiftSpawns.build(seed, R1)), `seed {seed}: same list twice`)
	end
	check(not same(RiftSpawns.build(1, R1), RiftSpawns.build(2, R1)), "seeds 1 and 2 differ")
end

-- every spawn of many seeds: id range, only the rift's creatures, windows inside duration
do
	local duration = RiftRules.duration(R1.duration)
	local allowed: { [string]: boolean } = {}
	for _, id in R1.creatures do
		allowed[id] = true
	end
	local minCount, maxCount = math.huge, 0
	local seenCreature: { [string]: boolean } = {}
	for seed = 1, 300 do
		local list = RiftSpawns.build(seed * 7919, R1)
		minCount = math.min(minCount, #list)
		maxCount = math.max(maxCount, #list)
		local prev = -math.huge
		for n, s in list do
			local where = `seed {seed} spawn {n}`
			check(s.id == Rifts.ID_OFFSET + n, where .. ": id is ID_OFFSET + n")
			check(RiftSpawns.isRiftId(s.id), where .. ": isRiftId")
			check(s.id <= RiftSpawns.MAX_ID, where .. ": id within MAX_ID")
			check(RiftSpawns.get(list, s.id) == s, where .. ": get finds it")
			check(allowed[s.creatureId] == true, where .. ": creature " .. s.creatureId .. " not in R1")
			local c = Creatures.byId[s.creatureId]
			check(c ~= nil and c.rarity == R1.rarity, where .. ": creature exists with the rift's rarity")
			seenCreature[s.creatureId] = true
			check(s.appearAt >= RiftSpawns.ENTRANCE.screen, where .. ": appears after the entrance")
			check(s.appearAt >= prev, where .. ": sorted by appearAt")
			prev = s.appearAt
			check(s.lifetime >= RiftSpawns.MIN_STAY - 1e-9, where .. ": stays at least MIN_STAY")
			check(s.appearAt + s.lifetime <= duration + 1e-9, where .. ": window inside duration")
			check(math.abs(s.x) <= RiftSpawns.HALF_WIDTH, where .. ": x in band")
			check(math.abs(s.y) <= RiftSpawns.HALF_HEIGHT, where .. ": y in band")
		end
	end
	-- density like a busy normal zone: a full first wave, then about one every 4 s
	check(minCount >= 12, `at least 12 spawns in a 60 s rift (min {minCount})`)
	check(maxCount <= 30, `at most 30 spawns in a 60 s rift (max {maxCount})`)
	for _, id in R1.creatures do
		check(seenCreature[id] == true, id .. " spawns in some R1 rift")
	end
end

-- on screen at once: never empty after the entrance, never a crowd
do
	local list = RiftSpawns.build(777, R1)
	local duration = RiftRules.duration(R1.duration)
	local t = RiftSpawns.ENTRANCE.screen + 1
	while t < duration - RiftSpawns.MIN_STAY do
		local alive = 0
		for _, s in list do
			if s.appearAt <= t and t <= s.appearAt + s.lifetime then
				alive += 1
			end
		end
		check(alive >= 2 and alive <= 10, `t={t}: {alive} alive (2..10)`)
		t += 2
	end
end

-- colossal creatures (riftWeight < 1): rare, at most one per rift, deterministic
do
	for _, rid in { "Abyssal", "Null" } do
		local rift = Rifts.byId[rid]
		local isColossal: { [string]: boolean } = {}
		for _, id in rift.creatures do
			local c = Creatures.byId[id]
			isColossal[id] = c ~= nil and c.riftWeight ~= nil and c.riftWeight < 1
		end
		local colossalCount, total, withColossal = 0, 0, 0
		for seed = 1, 2000 do
			local list = RiftSpawns.build(seed * 104, rift)
			check(same(list, RiftSpawns.build(seed * 104, rift)), `{rid} seed {seed}: same list twice`)
			local n = 0
			for _, s in list do
				total += 1
				if isColossal[s.creatureId] then
					n += 1
				end
			end
			check(n <= 1, `{rid} seed {seed}: {n} colossals`)
			colossalCount += n
			withColossal += if n > 0 then 1 else 0
		end
		local share = colossalCount / total
		check(share >= 0.03 and share <= 0.10, `{rid}: colossal share {share} in 3-10%`)
		check(withColossal > 0, `{rid}: a colossal does appear sometimes`)
	end

	-- tiers without weights stay uniform
	local counts: { [string]: number } = {}
	local total = 0
	for seed = 1, 2000 do
		for _, s in RiftSpawns.build(seed * 31, R1) do
			counts[s.creatureId] = (counts[s.creatureId] or 0) + 1
			total += 1
		end
	end
	for _, id in R1.creatures do
		local share = (counts[id] or 0) / total
		check(math.abs(share - 1 / #R1.creatures) < 0.02, `R1 {id}: share {share} is uniform`)
	end

	-- junk weights count as 1
	local saved = Creatures.byId.DeepLeviathan.riftWeight
	local abyssal = Rifts.byId.Abyssal
	for _, junk in { 0 / 0, 0, -3, math.huge } do
		Creatures.byId.DeepLeviathan.riftWeight = junk
		local cnt, tot = 0, 0
		for seed = 1, 1000 do
			for _, s in RiftSpawns.build(seed, abyssal) do
				tot += 1
				if s.creatureId == "DeepLeviathan" then
					cnt += 1
				end
			end
		end
		check(cnt / tot > 0.2, `junk weight {junk}: counts as 1 (share {cnt / tot})`)
	end
	Creatures.byId.DeepLeviathan.riftWeight = saved
end

-- bad input
do
	check(#RiftSpawns.build(1, Rifts.byId.Flicker) == 0 or #Rifts.byId.Flicker.creatures > 0, "empty rift: none")
	local empty = table.clone(R1)
	empty.creatures = {}
	check(#RiftSpawns.build(5, empty) == 0, "rift without creatures: no spawns")
	check(#RiftSpawns.build(0 / 0, R1) > 0, "NaN seed still builds (seed 0)")
	check(same(RiftSpawns.build(0 / 0, R1), RiftSpawns.build(0, R1)), "NaN seed = seed 0")
	check(#RiftSpawns.build(1, nil :: any) == 0, "nil rift: none")
	local list = RiftSpawns.build(9, R1)
	check(RiftSpawns.get(list, Rifts.ID_OFFSET) == nil, "get(ID_OFFSET) = nil")
	check(RiftSpawns.get(list, Rifts.ID_OFFSET + #list + 1) == nil, "get past the end = nil")
	check(RiftSpawns.get(list, Rifts.ID_OFFSET + 1.5) == nil, "get(non-integer) = nil")
	check(RiftSpawns.get(list, 0 / 0) == nil, "get(NaN) = nil")
	check(not RiftSpawns.isRiftId(Rifts.ID_OFFSET), "ID_OFFSET itself is not a rift id")
	check(not RiftSpawns.isRiftId(150000), "event ids are not rift ids")
	check(not RiftSpawns.isRiftId(RiftSpawns.MAX_ID + 1), "above MAX_ID is not a rift id")
	check(RiftSpawns.MAX_ID == Rifts.ID_OFFSET + 10000, "MAX_ID = ID_OFFSET + 10000 (contract)")
end

if failures > 0 then
	print(`RiftSpawns: {failures} failure(s), {passed} passed`)
	process.exit(1)
end
print(`RiftSpawns: {passed} passed`)
