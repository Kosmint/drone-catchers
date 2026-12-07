--!strict
-- Unit tests for Shared/ExpansionRules + Config/Expansions (Stage 7 #270).
-- Run from the repo root:  lune run scripts/tests/ExpansionRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local ExpansionRules = mock.require(mock.Shared.ExpansionRules)
local Expansions = mock.require(mock.Shared.Config.Expansions)
local Boosts = mock.require(mock.Shared.Config.Boosts)
local EconomyRules = mock.require(mock.Shared.EconomyRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function data(owned: any, coins: number?, slots: any?): any
	return { coins = coins or 0, base = { unlockedStations = {}, expansions = owned }, habitat = { slots = slots } }
end

-- order and config
check(#Expansions.order == 3, "three expansions")
check(Expansions.order[1] == "EastTerrace", "order 1")
check(Expansions.order[2] == "SkyGarden", "order 2")
check(Expansions.order[3] == "LabWing", "order 3")
check(Expansions.byId.EastTerrace.cost == 15000, "East Terrace costs 15,000")
check(Expansions.byId.SkyGarden.cost == 60000, "Sky Garden costs 60,000")
check(Expansions.byId.LabWing.cost == 200000, "Lab Wing costs 200,000")
for _, e in Expansions.list do
	check(e.requires == nil or Expansions.byId[e.requires] ~= nil, e.id .. " requires a known id")
end

-- validateBuy
local ok, reason = ExpansionRules.validateBuy(data({}, 1e9), "Nope", true)
check(not ok and reason == "unknown", "unknown id")
ok, reason = ExpansionRules.validateBuy(data({}, 1e9), 5, true)
check(not ok and reason == "unknown", "non-string id is unknown")
ok, reason = ExpansionRules.validateBuy(data({}, 1e9), "EastTerrace", false)
check(not ok and reason == "locked", "East Terrace locked before Edge of Space")
ok, reason = ExpansionRules.validateBuy(data({}, 14999), "EastTerrace", true)
check(not ok and reason == "coins", "East Terrace needs coins")
ok, reason = ExpansionRules.validateBuy(data({}, 15000), "EastTerrace", true)
check(ok and reason == nil, "East Terrace buyable at exactly 15,000")
ok, reason = ExpansionRules.validateBuy(data({ EastTerrace = true }, 1e9), "EastTerrace", true)
check(not ok and reason == "owned", "owned")
ok, reason = ExpansionRules.validateBuy(data({}, 1e9), "SkyGarden", true)
check(not ok and reason == "requires", "Sky Garden needs East Terrace")
ok, reason = ExpansionRules.validateBuy(data({ EastTerrace = true }, 1e9), "SkyGarden", false)
check(ok, "Sky Garden does not need the altitude rule itself")
ok, reason = ExpansionRules.validateBuy(data({ EastTerrace = true }, 59999), "SkyGarden", true)
check(not ok and reason == "coins", "Sky Garden needs 60,000")
ok, reason = ExpansionRules.validateBuy(data({ EastTerrace = true }, 1e9), "LabWing", true)
check(not ok and reason == "requires", "Lab Wing needs Sky Garden")
ok, reason = ExpansionRules.validateBuy(data({ EastTerrace = true, SkyGarden = true }, 200000), "LabWing", true)
check(ok, "Lab Wing buyable")

-- nextId / ownedList
check(ExpansionRules.nextId(data({})) == "EastTerrace", "next is East Terrace")
check(ExpansionRules.nextId(data({ EastTerrace = true })) == "SkyGarden", "next is Sky Garden")
check(ExpansionRules.nextId(data({ EastTerrace = true, SkyGarden = true, LabWing = true })) == nil, "all owned")

-- bonuses derive from flags
check(ExpansionRules.slotsFor(data({})) == Boosts.slots.start, "no expansions: start slots")
check(ExpansionRules.slotsFor(data({ EastTerrace = true })) == Boosts.slots.start + 1, "first deed: start + 1 slots")
local all = { EastTerrace = true, SkyGarden = true, LabWing = true }
check(ExpansionRules.slotsFor(data(all)) == Boosts.slots.start + 3, "all three: +3 slots")
check(ExpansionRules.slotBonus(data(all)) == 3, "slot bonus 3")
check(ExpansionRules.storageBonus(data({ EastTerrace = true })) == 0, "East Terrace: no storage")
check(ExpansionRules.storageBonus(data({ EastTerrace = true, SkyGarden = true })) == 0, "Sky Garden: no storage (#430)")
check(ExpansionRules.offlineCapBonus(data({ EastTerrace = true })) == 0, "East Terrace: no offline cap")
check(
	ExpansionRules.offlineCapBonus(data({ EastTerrace = true, SkyGarden = true })) == 3600,
	"Sky Garden: +1 h offline"
)
check(ExpansionRules.offlineCapBonus(data(all)) == 3600, "all owned: +1 h offline")
check(ExpansionRules.researchSlots(data(all)) == 1, "Lab Wing: +1 research slot")
check(ExpansionRules.researchSlots(data({ EastTerrace = true })) == 0, "no research slot yet")
check(ExpansionRules.slotsFor(data(all, 0, 9)) == Boosts.slots.max, "max-slot clamp (9 + 3 -> 10)")
check(ExpansionRules.slotsFor(data({}, 0, 99)) == Boosts.slots.max, "stored 99 clamps to max")
check(ExpansionRules.slotsFor(data({}, 0, -5)) == 0, "negative stored slots clamp to 0")
check(ExpansionRules.slotsFor(data({}, 0, 0 / 0)) == Boosts.slots.start, "NaN stored slots -> start")

-- storage cap goes through EconomyRules
local capBase = EconomyRules.storageCap(data({}))
check(EconomyRules.storageCap(data({ EastTerrace = true, SkyGarden = true })) == capBase, "Sky Garden adds no storage")

-- #430: Sky Garden storage kept by owners from before the change
local function kept(owned: any, v: any): any
	local d = data(owned)
	d.base.skyGardenStorageKept = v
	return d
end
local garden = { EastTerrace = true, SkyGarden = true }
check(ExpansionRules.keptStorage(kept(garden, 12)) == 12, "kept 12")
check(EconomyRules.storageCap(kept(garden, 12)) == capBase + 12, "storageCap includes the kept storage")
check(ExpansionRules.keptStorage(kept(garden, nil)) == 0, "not worked out yet: 0")
check(ExpansionRules.keptStorage(kept(garden, 99)) == 25, "kept clamps to 25")
check(ExpansionRules.keptStorage(kept(garden, -3)) == 0, "negative kept -> 0")
check(ExpansionRules.keptStorage(kept(garden, 0 / 0)) == 0, "NaN kept -> 0")
check(ExpansionRules.keptStorage(kept(garden, math.huge)) == 0, "inf kept -> 0")
check(ExpansionRules.keptStorage(kept(garden, "25")) == 0, "string kept -> 0")
check(ExpansionRules.keptStorage(kept(garden, 7.9)) == 7, "fractional kept floors")
check(ExpansionRules.keptStorage(kept({ EastTerrace = true }, 25)) == 0, "kept only while Sky Garden is owned")
check(ExpansionRules.keepOnLoad(80, 75) == 5, "5 over the cap: keep 5")
check(ExpansionRules.keepOnLoad(75, 75) == 0, "exactly at the cap: keep 0")
check(ExpansionRules.keepOnLoad(10, 75) == 0, "under the cap: keep 0")
check(ExpansionRules.keepOnLoad(140, 75) == 25, "far over: keep at most 25")
check(ExpansionRules.keepOnLoad(0 / 0, 75) == 0, "NaN count: keep 0")
-- unclaimed fusion results count as creatures (review H1)
check(ExpansionRules.pendingCreatures(nil) == 0, "pending: nil data")
check(ExpansionRules.pendingCreatures({ lab = { fusions = {} } }) == 0, "pending: none")
check(ExpansionRules.pendingCreatures({ lab = { fusions = { { id = "a" } } } }) == 1, "pending: one fusion")
check(
	ExpansionRules.pendingCreatures({ lab = { fusions = { { id = "a" }, "junk", 5 } } }) == 1,
	"pending: junk ignored"
)
check(ExpansionRules.pendingCreatures({ lab = "x" }) == 0, "pending: bad lab")
do
	-- 80 creatures + 1 fusion running, cap without kept 75 -> keep 6, so the claimed result fits
	local count = 80 + ExpansionRules.pendingCreatures({ lab = { fusions = { { id = "f" } } } })
	check(ExpansionRules.keepOnLoad(count, 75) == 6, "a running fusion is kept room for")
end
-- every creature an owner had under the old +25 still fits after the change
for count = 0, 120 do
	local d = kept(garden, nil)
	local oldCap = capBase + 25 -- what the cap was before #430 (East Terrace + Sky Garden)
	if count <= oldCap then
		d.base.skyGardenStorageKept = ExpansionRules.keepOnLoad(count, EconomyRules.storageCap(d))
		check(count <= EconomyRules.storageCap(d), "count " .. count .. " still fits after #430")
	end
end

-- junk data never errors and gives no bonus
for _, junk in
	{ 1, "x", false, {}, { base = 1 }, { base = {} }, { base = { expansions = 5 } }, { base = { expansions = "x" } } }
do
	check(ExpansionRules.slotBonus(junk) == 0, "junk data: no slot bonus")
	check(ExpansionRules.storageBonus(junk) == 0, "junk data: no storage bonus")
	check(#ExpansionRules.ownedList(junk) == 0, "junk data: none owned")
	check(ExpansionRules.nextId(junk) == "EastTerrace", "junk data: next is first")
	check(ExpansionRules.slotsFor(junk) == Boosts.slots.start, "junk data: start slots")
end
check(ExpansionRules.slotBonus(nil) == 0, "nil data")
-- unknown ids and non-true flags are ignored
check(
	ExpansionRules.slotBonus(data({ Ghost = true, EastTerrace = 1, SkyGarden = "yes" })) == 0,
	"unknown ids / non-true flags ignored"
)
check(not ExpansionRules.owned(data({ Ghost = true }), "Ghost"), "unknown id is never owned")
-- a stored huge coins value or NaN coins does not pass
ok, reason = ExpansionRules.validateBuy(data({}, 0 / 0), "EastTerrace", true)
check(not ok and reason == "coins", "NaN coins")

-- raiseBaseSlots: start slots 2 -> 3 (balance decision 2026-12-04), only ever raises
check(Boosts.slots.start == 3, "start boost slots = 3")
do
	local old = data({}, 0, 2)
	old.habitat.placed = { "a", "b" }
	check(ExpansionRules.raiseBaseSlots(old) == true and old.habitat.slots == 3, "old save 2 -> 3")
	check(#old.habitat.placed == 2 and old.habitat.placed[1] == "a", "placed creatures are kept")
	check(ExpansionRules.raiseBaseSlots(old) == false and old.habitat.slots == 3, "second load: no change")
	local withDeed = data({ EastTerrace = true }, 0, 2)
	ExpansionRules.raiseBaseSlots(withDeed)
	check(ExpansionRules.slotsFor(withDeed) == 4, "deed bonus stays on top: 3 + 1")
	for _, v in { 3, 4, 7, 10, 99, math.huge } do
		local d = data({}, 0, v)
		check(ExpansionRules.raiseBaseSlots(d) == false and d.habitat.slots == v, "kept at " .. tostring(v))
	end
	for _, v in { 0, 1, 2.9, -5, 0 / 0 } do
		local d = data({}, 0, v)
		check(ExpansionRules.raiseBaseSlots(d) == true and d.habitat.slots == 3, "raised from " .. tostring(v))
	end
	for _, junk in { nil, 1, "x", {}, { habitat = 5 } } do
		check(ExpansionRules.raiseBaseSlots(junk) == false, "junk data: no change, no error")
	end
	local strSlots = { habitat = { slots = "2", placed = {} } }
	check(ExpansionRules.raiseBaseSlots(strSlots) == true and strSlots.habitat.slots == 3, "string slots -> start")
end

-- Stage 12: boostSlots pass (ExtraBoostSlots +3), still clamped to Boosts.slots.max
do
	local plain = data({}, 0, 3)
	check(ExpansionRules.slotsFor(plain) == 3, "no pass: unchanged")
	plain.passes = {}
	check(ExpansionRules.slotsFor(plain) == 3, "empty passes: unchanged")
	plain.passes = { ExtraBoostSlots = 1 }
	check(ExpansionRules.slotsFor(plain) == 6, "pass alone: 3 + 3")
	plain.passes = { LuckyDrone = 1, BiggerStorage = 1 }
	check(ExpansionRules.slotsFor(plain) == 3, "other passes: unchanged")
	plain.passes = { ExtraBoostSlots = "x" }
	check(ExpansionRules.slotsFor(plain) == 3, "junk value: unchanged")
	local withDeed = data({ Expansions.order[1] }, 0, 3)
	local deedOnly = ExpansionRules.slotsFor(withDeed)
	withDeed.passes = { ExtraBoostSlots = 1 }
	check(ExpansionRules.slotsFor(withDeed) == math.min(Boosts.slots.max, deedOnly + 3), "pass + deed combine")
	local big = data(Expansions.order, 0, 10)
	big.passes = { ExtraBoostSlots = 1 }
	check(ExpansionRules.slotsFor(big) == Boosts.slots.max, "clamped to the max")
end

print(("ExpansionRules: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
