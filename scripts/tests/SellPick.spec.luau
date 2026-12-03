--!strict
-- Unit tests for Shared/SellPick (run with lune).
-- Run from the repo root:  lune run scripts/tests/SellPick.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local SellPick = mock.require(mock.Shared.SellPick)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end
local function uidsEqual(got: { string }, want: { string }): boolean
	if #got ~= #want then
		return false
	end
	for i = 1, #got do
		if got[i] ~= want[i] then
			return false
		end
	end
	return true
end

-- 8 items covering every kind: normal Common/Uncommon/Rare, a buddy, an aquarium creature, an
-- evolving creature, one both buddy and in habitat, and an evolving Uncommon.
local items = {
	{ uid = "u1", rarityId = "Common", buddy = false, inHabitat = false },
	{ uid = "u2", rarityId = "Uncommon", buddy = false, inHabitat = false },
	{ uid = "u3", rarityId = "Rare", buddy = false, inHabitat = false },
	{ uid = "u4", rarityId = "Common", buddy = true, inHabitat = false },
	{ uid = "u5", rarityId = "Uncommon", buddy = false, inHabitat = true },
	{ uid = "u6", rarityId = "Rare", buddy = false, inHabitat = false, evolving = true },
	{ uid = "u7", rarityId = "Common", buddy = true, inHabitat = true },
	{ uid = "u8", rarityId = "Uncommon", buddy = false, inHabitat = false, evolving = true },
}

-- quick: exact uid lists for both modes, in input order
check(uidsEqual(SellPick.quick(items, "all"), { "u1", "u2", "u3" }), "all skips buddy/in_habitat/evolving")
check(uidsEqual(SellPick.quick(items, "commonUncommon"), { "u1", "u2" }), "commonUncommon keeps only Common/Uncommon")

-- empty list
check(uidsEqual(SellPick.quick({}, "all"), {}), "empty list -> {}")
check(uidsEqual(SellPick.quick({}, "commonUncommon"), {}), "empty list -> {} (commonUncommon)")

-- canSelect reasons for each kind
local ok1, r1 = SellPick.canSelect(items[1])
check(ok1 and r1 == nil, "normal creature is selectable")
local ok4, r4 = SellPick.canSelect(items[4])
check(not ok4 and r4 == "equipped", "buddy -> equipped")
local ok5, r5 = SellPick.canSelect(items[5])
check(not ok5 and r5 == "in_habitat", "in habitat -> in_habitat")
local ok6, r6 = SellPick.canSelect(items[6])
check(not ok6 and r6 == "evolving", "evolving -> evolving")
-- reason order: buddy wins over in_habitat
local ok7, r7 = SellPick.canSelect(items[7])
check(not ok7 and r7 == "equipped", "buddy + in habitat -> equipped (order)")
-- evolving wins over nothing else here; a normal-evolving creature reports evolving
local ok8, r8 = SellPick.canSelect(items[8])
check(not ok8 and r8 == "evolving", "evolving Uncommon -> evolving")

if failures > 0 then
	print(("SellPick: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("SellPick: %d passed"):format(passed))
