--!strict
-- Unit tests for Shared/PotionRules + Config/Potions (run with lune).
-- Run from the repo root:  lune run scripts/tests/PotionRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local PotionRules = mock.require(mock.Shared.PotionRules)
local Potions = mock.require(mock.Shared.Config.Potions)
local BoostRules = mock.require(mock.Shared.BoostRules)
local Balance = mock.require(mock.Shared.Config.Balance)
local Modifiers = mock.require(mock.Shared.Config.Modifiers)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local NOW = 1_000_000
local function fresh(): any
	return PotionRules.normalize({ owned = {}, active = {} })
end

-- config: every potion has exactly one of seconds / runs / once
for _, d in Potions.list do
	local n = (if d.seconds then 1 else 0) + (if d.runs then 1 else 0) + (if d.once then 1 else 0)
	check(n == 1, d.id .. " has one duration kind")
	check(Potions.byId[d.id] == d, d.id .. " indexed")
end

-- use: refusals change nothing
local p = fresh()
local ok, why = PotionRules.use(p, "Luck1", NOW)
check(not ok and why == "none", "not owned is refused")
ok, why = PotionRules.use(p, "Nope", NOW)
check(not ok and why == "unknown", "unknown id is refused")
check(Potions.byId.Evolution.available and Potions.byId.Research.available, "Evolution + Research are usable (#731)")
PotionRules.give(p, "Evolution", 1)
ok, why = PotionRules.use(p, "Evolution", NOW)
check(ok and p.owned.Evolution == nil and next(p.active) == nil, "once potion is spent, no timer")
check(not PotionRules.give(p, "Nope", 1) and not PotionRules.give(p, "Luck1", 0 / 0), "bad give refused")

-- stacking duration, not strength
PotionRules.give(p, "Luck1", 2)
check(PotionRules.use(p, "Luck1", NOW), "use #1")
check(p.active.Luck1.endsAt == NOW + 3600, "first use = 60 min")
check(PotionRules.use(p, "Luck1", NOW + 10), "use #2")
check(p.active.Luck1.endsAt == NOW + 7200, "second use extends to 120 min")
check(p.owned.Luck1 == nil, "owned count spent")
check(PotionRules.effects(p, NOW + 20).luck == 2, "two Luck I = x2, not x3")
check(not PotionRules.use(p, "Luck1", NOW), "no third use")

-- Luck II beats Luck I (strongest counts, no addition)
-- (use now refuses it while Luck I runs, so the state is set directly: old saves can hold both)
p.active.Luck2 = { endsAt = NOW + 600 }
check(PotionRules.effects(p, NOW).luck == 11, "strongest luck potion counts")

-- expiry
check(PotionRules.effects(p, NOW + 601).luck == 2, "Luck II ended, Luck I remains")
check(PotionRules.effects(p, NOW + 7200).luck == nil, "all luck ended")
check(PotionRules.prune(p, NOW + 7200) and next(p.active) == nil, "prune removes expired")
check(not PotionRules.prune(p, NOW + 7200), "prune again changes nothing")
-- an expired buff restarts from now, not from its old end
PotionRules.give(p, "Coin", 1)
PotionRules.use(p, "Coin", NOW)
PotionRules.give(p, "Coin", 1)
PotionRules.use(p, "Coin", NOW + 5000)
check(p.active.Coin.endsAt == NOW + 5000 + 1800, "expired buff restarts from now")

-- run based
local b = fresh()
PotionRules.give(b, "Battery", 2)
PotionRules.use(b, "Battery", NOW)
PotionRules.use(b, "Battery", NOW)
check(b.active.Battery.runsLeft == 10, "run potions stack runs")
check(PotionRules.effects(b, NOW).battery == 1.5, "battery x1.5")
for _ = 1, 9 do
	PotionRules.consumeRun(b)
end
check(b.active.Battery.runsLeft == 1, "one run per launch")
check(PotionRules.effects(b, NOW).battery == 1.5, "still active on the last run")
PotionRules.consumeRun(b)
check(b.active.Battery == nil, "gone after the last run")
check(not PotionRules.consumeRun(b), "nothing to consume")

-- entries for the HUD
local e = fresh()
PotionRules.give(e, "Coin", 1)
PotionRules.give(e, "Battery", 1)
PotionRules.use(e, "Coin", NOW)
PotionRules.use(e, "Battery", NOW)
local list = PotionRules.entries(e, NOW + 100)
check(#list == 2, "two entries")
check(list[1].id == "Battery" or list[2].id == "Battery", "has battery")
for _, en in list do
	if en.id == "Coin" then
		check(en.secondsLeft == 1700, "coin time left")
	else
		check(en.runsLeft == 5, "battery runs left")
	end
end
check(#PotionRules.entries(e, NOW + 99999) == 1, "expired time potion leaves the row")

-- normalize: old number values, junk, unknown ids
local n = PotionRules.normalize({
	owned = { Luck1 = 3, Fake = 5, Coin = -2, Speed = 1.7, Magnet = "x" },
	active = {
		Coin = NOW + 50,
		Fake = 5,
		Battery = { runsLeft = 3 },
		Speed = { endsAt = "x" },
		Luck1 = { runsLeft = 2 },
	},
})
check(n.owned.Luck1 == 3 and n.owned.Fake == 5 and n.owned.Coin == nil, "owned cleaned")
check(n.owned.Speed == 1 and n.owned.Magnet == nil, "owned counts floored, junk dropped")
check(n.active.Coin ~= nil and n.active.Coin.endsAt == NOW + 50, "old number becomes endsAt")
check(n.active.Battery ~= nil and n.active.Battery.runsLeft == 3, "runs kept")
check(n.active.Fake == nil and n.active.Speed == nil and n.active.Luck1 == nil, "junk actives dropped")
local nn = PotionRules.normalize(nil)
check(next(nn.owned) == nil and next(nn.active) == nil, "nil -> empty")

-- caps: luck potion + reactor + creature luck never above the cap
check(BoostRules.luck(0, {}, 2) == 2, "luck potion x2")
check(BoostRules.luck(10, { luck = 0.2 }, 2) == 1.5 * 1.2 * 2, "potion multiplies the rest")
check(BoostRules.luck(30, { luck = 5 }, 11) == Balance.luck.cap, "luck never above the cap")
check(BoostRules.luck(0, {}, 0 / 0) == 1 and BoostRules.luck(0, {}, 0.1) == 1, "bad potion mult ignored")
check(BoostRules.modifierChance(0, 2) == Modifiers.BASE_CHANCE * 2, "modifier potion doubles the chance")
check(BoostRules.modifierChance(100, 2) == Modifiers.MAX_CHANCE, "modifier chance never above the cap")

-- junk entries (plain number) must not throw before normalizing
local junk: any = { owned = {}, active = { Coin = NOW + 50, Battery = 4 } }
check(pcall(PotionRules.prune, junk, NOW), "prune survives a plain-number entry")
check(pcall(PotionRules.effects, junk, NOW), "effects survives a plain-number entry")
check(pcall(PotionRules.consumeRun, junk), "consumeRun survives a plain-number entry")

-- offline coin boost: strongest running coin potion and its end time
local tb: any = { owned = {}, active = { Coin = { endsAt = NOW + 100 } } }
local tm, te = PotionRules.timedBoost(tb, "coin", NOW)
check(tm == 2 and te == NOW + 100, "timedBoost reads the coin potion")
local tm2, te2 = PotionRules.timedBoost(tb, "coin", NOW + 100)
check(tm2 == 1 and te2 == nil, "timedBoost ignores an expired potion")

-- run refund
local rp: PotionRules.PotionData = { owned = {}, active = { Battery = { runsLeft = 2 } } }
local ids = PotionRules.runIds(rp)
PotionRules.consumeRun(rp)
PotionRules.refundRuns(rp, ids)
check(rp.active.Battery ~= nil and rp.active.Battery.runsLeft == 2, "refundRuns gives the run back")

-- stacking ceiling (#288): refuse + keep the potion; normalize clamps old saves
do
	check(Potions.maxStackSeconds == 2 * 3600 and Potions.maxRuns == 10, "ceiling config")
	local runDef: any, timeDef: any
	for _, d in Potions.list do
		if d.available and d.runs and not runDef then
			runDef = d
		end
		if d.available and d.seconds and not timeDef then
			timeDef = d
		end
	end
	-- time potion: stack until the next use would pass 2 h
	local q = fresh()
	PotionRules.give(q, timeDef.id, 100)
	local uses = 0
	while true do
		local okUse, reason = PotionRules.use(q, timeDef.id, NOW)
		if not okUse then
			check(reason == "max", "time potion refused with max")
			break
		end
		uses += 1
		if uses > 200 then
			break
		end
	end
	check(uses == math.floor(Potions.maxStackSeconds / timeDef.seconds), "time stack stops at the ceiling")
	check(q.active[timeDef.id].endsAt - NOW <= Potions.maxStackSeconds, "endsAt within the ceiling")
	check(q.owned[timeDef.id] == 100 - uses, "refused use keeps the potion")
	-- run potion
	local r = fresh()
	PotionRules.give(r, runDef.id, 100)
	local runUses = 0
	while PotionRules.use(r, runDef.id, NOW) do
		runUses += 1
		if runUses > 200 then
			break
		end
	end
	check(r.active[runDef.id].runsLeft <= Potions.maxRuns, "runs within the ceiling")
	check(runUses == math.floor(Potions.maxRuns / runDef.runs), "run stack stops at the ceiling")
	local okR, whyR = PotionRules.use(r, runDef.id, NOW)
	check(not okR and whyR == "max" and r.owned[runDef.id] == 100 - runUses, "run potion refused and kept")
	-- normalize clamps saves above the ceiling
	local raw: any = {
		owned = {},
		active = {
			[timeDef.id] = { endsAt = NOW + 50 * 3600 },
			[runDef.id] = { runsLeft = 99 },
		},
	}
	PotionRules.normalizeInPlace(raw, NOW)
	check(raw.active[timeDef.id].endsAt == NOW + Potions.maxStackSeconds, "normalize clamps time")
	check(raw.active[runDef.id].runsLeft == Potions.maxRuns, "normalize clamps runs")
end

-- otherRunning: a second potion of one stat never burns out unused
do
	local q = fresh()
	PotionRules.give(q, "Luck1", 3)
	PotionRules.give(q, "Luck2", 3)
	check(PotionRules.use(q, "Luck2", NOW), "Luck2 starts")
	local okA, whyA = PotionRules.use(q, "Luck1", NOW)
	check(not okA and whyA == "otherRunning" and q.owned.Luck1 == 3, "Luck1 blocked while Luck2 runs, nothing spent")
	check(PotionRules.otherRunning(q, "Luck1", NOW) == "Luck2", "otherRunning names Luck2")
	local before = q.active.Luck2.endsAt
	check(PotionRules.use(q, "Luck2", NOW), "same id still extends")
	check(q.active.Luck2.endsAt == before + Potions.byId.Luck2.seconds, "extend adds time")
	local later = NOW + 3 * Potions.byId.Luck2.seconds
	check(PotionRules.use(q, "Luck1", later), "Luck1 works after Luck2 expired")
	local okB, whyB = PotionRules.use(q, "Luck2", later)
	check(not okB and whyB == "otherRunning" and q.owned.Luck2 == 1, "Luck2 blocked while Luck1 runs, nothing spent")
	-- max unchanged
	local m = fresh()
	PotionRules.give(m, "Luck1", 100)
	local uses = 0
	while PotionRules.use(m, "Luck1", NOW) do
		uses += 1
	end
	local _, whyM = PotionRules.use(m, "Luck1", NOW)
	check(uses > 0 and whyM == "max" and m.owned.Luck1 == 100 - uses, "max unchanged")
	-- give is not affected
	check(PotionRules.give(q, "Luck1", 1), "give ignores running potions")
end

if failures > 0 then
	print(("PotionRules: %d failed, %d passed"):format(failures, passed))
	process.exit(1)
end
print(("PotionRules: all %d checks passed"):format(passed))
