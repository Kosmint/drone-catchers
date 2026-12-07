--!strict
-- Consistency of Config/Rifts with Config/Rarities (Stage 11 contract), run with lune:
--   lune run scripts/tests/Rifts.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Rifts = mock.require(mock.Shared.Config.Rifts)
local Rarities = mock.require(mock.Shared.Config.Rarities)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

check(#Rifts.list == 9, "nine rift tiers")
local lastOdds = 0
for i, r in Rifts.list do
	check(r.index == i, `{r.id}: index {i}`)
	check(Rifts.byId[r.id] == r, `{r.id}: byId`)
	check(r.odds > lastOdds, `{r.id}: rarer than the tier below`)
	lastOdds = r.odds
	local rarity = Rarities.byId[r.rarity]
	check(rarity ~= nil, `{r.id}: rarity {r.rarity} exists`)
	check(rarity ~= nil and rarity.rift == r.id, `{r.id}: rarity {r.rarity} points back to this rift`)
	check(r.entrance == (if i <= 5 then "screen" else "cinematic"), `{r.id}: entrance kind`)
	check(r.duration >= 60 and r.duration <= 120, `{r.id}: duration 60..120`)
	check(r.maxHits >= 1, `{r.id}: maxHits >= 1`)
	check(type(r.creatures) == "table", `{r.id}: creatures list`)
end
-- every rift rarity belongs to a rift
for _, rarity in Rarities.list do
	if rarity.rift ~= nil then
		check(Rifts.byId[rarity.rift] ~= nil, `rarity {rarity.id}: its rift {rarity.rift} exists`)
	end
end
-- every rift-only modifier names a real rift
local Modifiers = mock.require(mock.Shared.Config.Modifiers)
for _, m in Modifiers.list do
	if type(m) == "table" and m.riftOnly ~= nil then
		check(Rifts.byId[m.riftOnly] ~= nil, `modifier {m.id}: riftOnly {m.riftOnly} exists`)
	end
end
check(Rifts.MIN_ODDS >= 2, "MIN_ODDS >= 2")
check(Rifts.ID_OFFSET > 100000, "rift spawn ids above the sky-event ids")

print(`Rifts: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
