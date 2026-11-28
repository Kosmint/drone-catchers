--!strict
-- Unit tests for Shared/CapsuleRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/CapsuleRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CapsuleRules = mock.require(mock.Shared.CapsuleRules)
local Balance = mock.require(mock.Shared.Config.Balance)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- seeded RNG with NextInteger(lo, hi) (lune has no Roblox Random); MINSTD, exact in doubles
local function newRng(seed: number): any
	local r = { state = seed }
	function r.NextInteger(self: any, lo: number, hi: number): number
		self.state = (self.state * 48271) % 2147483647
		return lo + (self.state % (hi - lo + 1))
	end
	return r
end

type Item = { spawnId: number, creature: string, value: number }

local function item(id: number, creature: string, value: number?): Item
	return { spawnId = id, creature = creature, value = value or 10 }
end

local function ids(list: { Item }): string
	local out = {}
	for _, it in list do
		table.insert(out, tostring(it.spawnId))
	end
	return table.concat(out, ",")
end

local function has(list: { Item }, spawnId: number): boolean
	for _, it in list do
		if it.spawnId == spawnId then
			return true
		end
	end
	return false
end

local FRACTION = Balance.economy.explodeKeepFraction
check(FRACTION == 0.5, "Balance.economy.explodeKeepFraction is 0.5")

-- empty cargo keeps nothing
do
	local kept, lost = CapsuleRules.keep({}, FRACTION, newRng(1))
	check(#kept == 0 and #lost == 0, "empty cargo -> nothing kept, nothing lost")
	check(CapsuleRules.rarestIndex({}) == nil, "empty cargo -> no rarest")
end

-- a single item is always saved
do
	local a = item(1, "CloudPuff")
	local kept, lost = CapsuleRules.keep({ a }, FRACTION, newRng(2))
	check(#kept == 1 and kept[1] == a and #lost == 0, "1 item -> kept")
end

-- kept count for 1..12 items: max(1, floor(n / 2)), kept + lost = cargo, no duplicates
for n = 1, 12 do
	local cargo = {}
	for i = 1, n do
		table.insert(cargo, item(i, if i % 2 == 0 then "BreezeFin" else "CloudPuff", i))
	end
	local kept, lost = CapsuleRules.keep(cargo, FRACTION, newRng(100 + n))
	local want = math.max(1, math.floor(n / 2))
	check(#kept == want, ("n=%d: kept %d, want %d"):format(n, #kept, want))
	check(#kept + #lost == n, ("n=%d: kept + lost = %d"):format(n, #kept + #lost))
	check(CapsuleRules.keepCount(n, FRACTION) == want, ("n=%d: keepCount"):format(n))
	local seen: { [number]: boolean } = {}
	for _, it in kept do
		check(not seen[it.spawnId], ("n=%d: duplicate %d"):format(n, it.spawnId))
		seen[it.spawnId] = true
	end
	for _, it in lost do
		check(not seen[it.spawnId], ("n=%d: %d both kept and lost"):format(n, it.spawnId))
		seen[it.spawnId] = true
	end
	-- catch order is kept in both lists
	for i = 2, #kept do
		check(kept[i - 1].spawnId < kept[i].spawnId, ("n=%d: kept list out of catch order"):format(n))
	end
	for i = 2, #lost do
		check(lost[i - 1].spawnId < lost[i].spawnId, ("n=%d: lost list out of catch order"):format(n))
	end
end

-- keepCount edges
check(CapsuleRules.keepCount(0, FRACTION) == 0, "keepCount(0) = 0")
check(CapsuleRules.keepCount(5, 0) == 1, "fraction 0 still keeps 1")
check(CapsuleRules.keepCount(5, 1) == 5, "fraction 1 keeps all")
check(CapsuleRules.keepCount(5, 3) == 5, "fraction > 1 is clamped")

-- the rarest item is always kept, wherever it sits, over many seeds
do
	for seed = 1, 300 do
		local cargo = {}
		local pos = (seed % 7) + 1
		for i = 1, 7 do
			table.insert(cargo, if i == pos then item(i, "DuskManta", 5) else item(i, "CloudPuff", 50))
		end
		local kept = CapsuleRules.keep(cargo, FRACTION, newRng(seed))
		if not has(kept, pos) then
			check(false, ("seed %d: Epic at %d not kept (%s)"):format(seed, pos, ids(kept)))
			break
		end
	end
	-- rarity beats value: a cheap Legendary wins over a pricey Rare
	local cargo = { item(1, "HaloGlider", 999), item(2, "Skyhorn", 1), item(3, "CloudPuff", 500) }
	check(CapsuleRules.rarestIndex(cargo) == 2, "rarest: rank beats value")
	local kept = CapsuleRules.keep(cargo, FRACTION, newRng(9))
	check(#kept == 1 and kept[1].spawnId == 2, "3 items -> only the Legendary kept")
end

-- same rarity: ties broken by the higher value (then the earlier catch)
do
	local cargo = { item(1, "CloudPuff", 10), item(2, "BreezeFin", 40), item(3, "DuskMoth", 20) }
	check(CapsuleRules.rarestIndex(cargo) == 2, "tie: higher value wins")
	local even = { item(1, "CloudPuff", 10), item(2, "BreezeFin", 10) }
	check(CapsuleRules.rarestIndex(even) == 1, "full tie: earlier catch wins")
	for seed = 1, 100 do
		local kept = CapsuleRules.keep(cargo, FRACTION, newRng(seed))
		if #kept ~= 1 or kept[1].spawnId ~= 2 then
			check(false, ("seed %d: same rarity, kept %s, want 2"):format(seed, ids(kept)))
			break
		end
	end
end

-- all the same rarity: the random picks vary between seeds (not always the first items)
do
	local cargo = {}
	for i = 1, 8 do
		table.insert(cargo, item(i, "CloudPuff", 10))
	end
	local seenLost: { [number]: boolean } = {}
	for seed = 1, 200 do
		local _, lost = CapsuleRules.keep(cargo, FRACTION, newRng(seed))
		for _, it in lost do
			seenLost[it.spawnId] = true
		end
	end
	for i = 2, 8 do
		check(seenLost[i] == true, ("same rarity: item %d is never lost over 200 seeds"):format(i))
	end
	check(seenLost[1] == nil, "same rarity, same value: item 1 is the rarest and never lost")
end

-- determinism: same seed -> same split; the input cargo is not changed
do
	local cargo = {}
	for i = 1, 10 do
		table.insert(cargo, item(i, if i == 4 then "AmberKite" else "DuskMoth", i))
	end
	local a = CapsuleRules.keep(cargo, FRACTION, newRng(4242))
	local b = CapsuleRules.keep(cargo, FRACTION, newRng(4242))
	check(ids(a) == ids(b), "same seed -> same kept list")
	check(has(a, 4), "determinism case keeps the Rare")
	check(#cargo == 10 and cargo[1].spawnId == 1 and cargo[10].spawnId == 10, "input cargo unchanged")
end

if failures > 0 then
	print(("CapsuleRules: %d failure(s)"):format(failures))
	process.exit(1)
end
print("CapsuleRules: all tests passed")
