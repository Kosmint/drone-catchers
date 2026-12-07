--!strict
-- Rift economy: a value table for every rift creature plus the invariants that keep
-- the rift economy from drifting (Stage 11 contract #531). Run with lune:
--   lune run scripts/tests/RiftEconomy.spec.luau
-- Exits non-zero on any failure.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Stats = mock.require(mock.Shared.Stats)
local EconomyRules = mock.require(mock.Shared.EconomyRules)
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Rifts = mock.require(mock.Shared.Config.Rifts)
local Rarities = mock.require(mock.Shared.Config.Rarities)
local Modifiers = mock.require(mock.Shared.Config.Modifiers)
local Chapters = mock.require(mock.Shared.Config.Chapters)
local Boosts = mock.require(mock.Shared.Config.Boosts)
local NumberFormat = mock.require(mock.Shared.Util.NumberFormat)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- Rift creatures live in "RiftSpace", which is not a chapter zone, so Stats.creatureValue
-- uses its fallback base of 10 (Shared/Stats.luau). Their value is exactly fallback x rarity mult.
local ZONE_FALLBACK = 10
local SIZE_NORMAL = "Normal"
local GLITCHED = "Glitched"
local NULLTOUCHED = "NullTouched"

local function whole(v: number): boolean
	return v > 0 and v < 1e15 and v == math.floor(v)
end

print("RiftEconomy: rift creature values")
print(("%-5s %-13s %-10s %-10s %-12s %s"):format("tier", "id", "base", "Glitched", "Null-touched", "income/s"))

local tierMin: { [number]: number } = {}
local tierMax: { [number]: number } = {}

for _, c in Creatures.list do
	if c.rift == nil then
		continue
	end

	local rift = Rifts.byId[c.rift]
	local rarity = Rarities.byId[c.rarity]
	check(rift ~= nil, `{c.id}: rift {c.rift} exists`)
	check(rarity ~= nil, `{c.id}: rarity {c.rarity} exists`)
	if rift == nil or rarity == nil then
		continue
	end

	-- a rift creature's rarity is its tier's (rift's) rarity, and its rift field names that tier
	check(c.rarity == rift.rarity, `{c.id}: rarity {c.rarity} == {rift.id} rarity {rift.rarity}`)
	check(c.rift == rift.id, `{c.id}: rift {c.rift} == tier id {rift.id}`)

	-- RiftSpace has no chapter zone, so the value uses the fallback base (a Chapter-zone
	-- baseValue change can't move rift values).
	check(Chapters.zoneById[c.zone] == nil, `{c.id}: zone {c.zone} has no chapter base`)

	local base = Stats.creatureValue(c.id, nil, SIZE_NORMAL, 1)
	local glitched = Stats.creatureValue(c.id, { GLITCHED }, SIZE_NORMAL, 1)
	local nullTouched: number? = nil
	if Modifiers.byId[NULLTOUCHED] ~= nil then
		nullTouched = Stats.creatureValue(c.id, { NULLTOUCHED }, SIZE_NORMAL, 1)
	end

	-- every value is a whole number > 0 and < 1e15
	check(whole(base), `{c.id}: base value whole and in range (got {base})`)
	check(whole(glitched), `{c.id}: Glitched value whole and in range (got {glitched})`)
	if nullTouched ~= nil then
		check(whole(nullTouched), `{c.id}: Null-touched value whole and in range (got {nullTouched})`)
	end

	-- value = zone fallback base x rarity multiplier
	check(
		base == ZONE_FALLBACK * rarity.mult,
		`{c.id}: base = fallback x mult ({base} vs {ZONE_FALLBACK * rarity.mult})`
	)

	local income = EconomyRules.incomePerSecond({ uid = { id = c.id, stage = 1 } }, { "uid" })

	local idx = rift.index
	tierMin[idx] = math.min(tierMin[idx] or base, base)
	tierMax[idx] = math.max(tierMax[idx] or base, base)

	local nt = if nullTouched ~= nil then NumberFormat.short(nullTouched) else "-"
	print(
		("%-5d %-13s %-10s %-10s %-12s %s"):format(
			idx,
			c.id,
			NumberFormat.short(base),
			NumberFormat.short(glitched),
			nt,
			NumberFormat.short(income)
		)
	)
end

-- values strictly increase by tier: each tier's minimum beats the previous tier's maximum
local prevMax: number? = nil
for _, r in Rifts.list do
	local mn = tierMin[r.index]
	local mx = tierMax[r.index]
	if mn ~= nil and mx ~= nil then
		if prevMax ~= nil then
			check(mn > prevMax, `tier {r.index}: min value {mn} > previous tier max {prevMax}`)
		end
		prevMax = mx
	end
end

-- best non-rift catch per chapter (highest value, no modifier)
local function bestNormal(chapter: number): (string, number)
	local bestId = ""
	local bestValue = -1
	for _, c in Creatures.list do
		if c.rift == nil and Chapters.zoneChapter[c.zone] == chapter then
			local v = Stats.creatureValue(c.id, nil, SIZE_NORMAL, 1)
			if v > bestValue then
				bestValue = v
				bestId = c.id
			end
		end
	end
	return bestId, bestValue
end

local ch1Id, ch1Value = bestNormal(1)
local ch2Id, ch2Value = bestNormal(2)
check(ch1Value > 0, "chapter 1 has a best non-rift catch")
check(ch2Value > 0, "chapter 2 has a best non-rift catch")
print(`best non-rift catch: Ch1 {ch1Id} = {NumberFormat.short(ch1Value)}, Ch2 {ch2Id} = {NumberFormat.short(ch2Value)}`)

-- riftOnly: the modifier can only roll for a creature caught inside that rift (never a
-- normal chapter catch); every riftOnly must name a real rift.
print("riftOnly = the rift whose catches may roll this modifier")
for _, m in Modifiers.list do
	if type(m) == "table" and m.riftOnly ~= nil then
		check(Rifts.byId[m.riftOnly] ~= nil, `modifier {m.id}: riftOnly {m.riftOnly} names a real rift`)
	end
end

-- a creature's boost.amount must not exceed its stat's cap (the card would promise more than
-- BoostRules gives)
print("boost.amount <= Boosts.stats[stat].cap")
for _, c in Creatures.list do
	local b = c.boost
	local def = Boosts.stats[b.stat]
	check(def ~= nil, `{c.id}: boost stat {b.stat} exists`)
	if def ~= nil then
		check(b.amount <= def.cap, `{c.id}: boost {b.stat} {b.amount} <= cap {def.cap}`)
	end
end

print(`RiftEconomy: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
