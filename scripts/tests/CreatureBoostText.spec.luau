--!strict
-- Guard spec: every creature in Config/Creatures.list must produce a readable boost text.
-- Run from the repo root:  lune run scripts/tests/CreatureBoostText.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CollectionRules = mock.require(mock.Shared.CollectionRules)
local BoostRules = mock.require(mock.Shared.BoostRules)
local Boosts = mock.require(mock.Shared.Config.Boosts)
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
local function hasGarbage(s: string): boolean
	local low = string.lower(s)
	return low:find("nil", 1, true) ~= nil or low:find("nan", 1, true) ~= nil or low:find("inf", 1, true) ~= nil
end

for _, c in Creatures.list do
	-- the boost text shown on the creature's card
	local family, effect = CollectionRules.formatBoost(c.boost)
	check(family ~= "", c.id .. ": formatBoost family non-empty")
	check(effect ~= "" and not hasGarbage(effect), c.id .. ": formatBoost effect text non-empty and clean")

	-- the summed boost display holding only this creature's boost
	local totals = BoostRules.totals({ x = { id = c.id } }, { "x" }, 1)
	local lines = BoostRules.describe(totals)
	local def = Boosts.stats[c.boost.stat]
	-- "hits" stats (armor) only show a line once the creature reaches 10% (1 hit); a single low-stage
	-- creature can legitimately be below that, so "at least one line" applies to more/less stats only.
	if def and def.mode ~= "hits" then
		check(#lines >= 1, c.id .. ": describe returns at least one line")
	end
	for _, line in lines do
		check(not hasGarbage(line), c.id .. ": describe line clean")
	end
end

-- print (don't fail) the creatures whose boost stat is not live yet
local notLive: { string } = {}
for _, c in Creatures.list do
	local def = Boosts.stats[c.boost.stat]
	if def and def.live == false then
		table.insert(notLive, c.id)
	end
end
print("CreatureBoostText: boost stats with live = false: " .. table.concat(notLive, ", "))

if failures > 0 then
	print(("CreatureBoostText: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("CreatureBoostText: %d passed"):format(passed))
