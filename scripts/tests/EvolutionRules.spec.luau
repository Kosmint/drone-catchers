--!strict
-- Unit tests for Config/Evolution and Shared/EvolutionRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/EvolutionRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Evolution = mock.require(mock.Shared.Config.Evolution)
local EvolutionRules = mock.require(mock.Shared.EvolutionRules)
local Boosts = mock.require(mock.Shared.Config.Boosts)
local Rarities = mock.require(mock.Shared.Config.Rarities)
local Types = mock.require(mock.Shared.Types)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

----------------------------------------------------------------------------
-- Config/Evolution sanity & economy curve
----------------------------------------------------------------------------
check(Evolution.maxStage == 3, "maxStage is 3")
check(Evolution.maxSlots == 1, "maxSlots is 1")
check(near(EvolutionRules.boostMult(1), 1), "stage 1 boost mult = 1")
check(near(EvolutionRules.boostMult(2), 1.5), "stage 2 boost mult = 1.5")
check(near(EvolutionRules.boostMult(3), 2.5), "stage 3 boost mult = 2.5")
check(near(EvolutionRules.incomeMult(1), 1), "stage 1 income mult = 1")
check(near(EvolutionRules.incomeMult(2), 2.5), "stage 2 income mult = 2.5")
check(near(EvolutionRules.incomeMult(3), 6), "stage 3 income mult = 6")

local step1 = EvolutionRules.stepFor(1)
local step2 = EvolutionRules.stepFor(2)
check(step1 ~= nil and step1.duplicates == 3 and step1.toStage == 2, "stage 1->2 needs 3 duplicates")
check(step2 ~= nil and step2.duplicates == 5 and step2.toStage == 3, "stage 2->3 needs 5 duplicates")
check(EvolutionRules.stepFor(3) == nil, "stage 3 has no next step")
check(EvolutionRules.stepFor(0) == nil and EvolutionRules.stepFor(1.5) == nil, "invalid stages return nil")

-- Every rarity in Config/Rarities has valid coin cost & time for both steps
for _, r in Rarities.list do
	local c1 = EvolutionRules.coinCost(r.id, 1)
	local c2 = EvolutionRules.coinCost(r.id, 2)
	local t1 = EvolutionRules.baseDuration(r.id, 1)
	local t2 = EvolutionRules.baseDuration(r.id, 2)
	check(c1 ~= nil and c1 > 0 and c2 ~= nil and c2 > c1, r.id .. " coin cost increases S1->2 to S2->3")
	check(
		t1 ~= nil and t1 > 0 and t2 ~= nil and t2 >= t1 and t2 <= Evolution.maxDurationSeconds,
		r.id .. " duration valid"
	)
end

-- Ch1 progression: Common = 5 min, Epic/Legendary in hours
check(EvolutionRules.baseDuration("Common", 1) == 300, "Common S1->2 is 5 minutes")
check((EvolutionRules.baseDuration("Epic", 1) or 0) >= 3600, "Epic S1->2 is >= 1 hour")
check((EvolutionRules.baseDuration("Legendary", 1) or 0) >= 2 * 3600, "Legendary S1->2 is multi-hour")
check(EvolutionRules.coinCost("NoSuchRarity", 1) == nil, "unknown rarity coinCost is nil")

----------------------------------------------------------------------------
-- Time boost (evolveTime) within its cap
----------------------------------------------------------------------------
check(EvolutionRules.effectiveDuration(300, nil) == 300, "no boost keeps base duration")
check(EvolutionRules.effectiveDuration(300, { evolveTime = 0.05 }) == 285, "5% FrostDrifter boost -> 285s")
check(EvolutionRules.effectiveDuration(300, { evolveTime = 0.25 }) == 225, "25% boost -> 225s")
local cap = Boosts.stats.evolveTime.cap
check(
	EvolutionRules.effectiveDuration(300, { evolveTime = 0.95 }) == math.floor(300 * (1 - cap) + 0.5),
	"evolveTime boost clamped to cap (50%)"
)
check(EvolutionRules.effectiveDuration(300, { evolveTime = -0.5 }) == 300, "negative boost ignored")
check(EvolutionRules.effectiveDuration(300, { evolveTime = 0 / 0 }) == 300, "NaN boost ignored")
check(EvolutionRules.effectiveDuration(0, nil) == Evolution.minDurationSeconds, "minDurationSeconds floor")

local qBoosted = EvolutionRules.quoteFor("CloudPuff", 1, { evolveTime = 0.10 })
check(qBoosted ~= nil and qBoosted.duplicates == 3 and qBoosted.duration == 270, "quoteFor applies evolveTime boost")

----------------------------------------------------------------------------
-- Highest modifier kept
----------------------------------------------------------------------------
local mEmpty = EvolutionRules.bestModifiers({}, { {}, {} })
check(#mEmpty == 0, "no modifiers -> empty")

local mFromDup = EvolutionRules.bestModifiers({}, { { "Glossy" }, { "Blazing" }, { "Frosted" } })
check(
	#mFromDup == 1 and mFromDup[1] == "Blazing",
	"keeps highest modifier from duplicates (Blazing > Frosted > Glossy)"
)

local mTargetWins = EvolutionRules.bestModifiers({ "Golden" }, { { "Glossy" }, { "Electric" } })
check(#mTargetWins == 1 and mTargetWins[1] == "Golden", "keeps target modifier when target is highest")

local mDupBeatsTarget = EvolutionRules.bestModifiers({ "Glossy" }, { { "Prism" }, { "Golden" } })
check(#mDupBeatsTarget == 1 and mDupBeatsTarget[1] == "Prism", "duplicate modifier upgrades target when higher")

local mIgnoresUnknown = EvolutionRules.bestModifiers({ "FakeMod" }, { { "Frosted" } })
check(#mIgnoresUnknown == 1 and mIgnoresUnknown[1] == "Frosted", "unknown modifiers ignored")

local mDouble = EvolutionRules.bestModifiers({ "Golden", "Frosted" }, { { "Prism" } })
check(#mDouble == 2 and mDouble[1] == "Prism" and mDouble[2] == "Golden", "double-modifier target keeps top 2")

----------------------------------------------------------------------------
-- Reconcile old saves
----------------------------------------------------------------------------
do
	local oldSave: any = { creatures = {}, coins = 100 }
	Types.reconcile(oldSave, Types.DEFAULT_PROFILE)
	check(
		typeof(oldSave.lab) == "table"
			and typeof(oldSave.lab.evolutions) == "table"
			and typeof(oldSave.lab.fusions) == "table",
		"Types.reconcile adds lab.evolutions and lab.fusions on old save"
	)

	local broken: any = {
		creatures = {
			c1 = { id = "CloudPuff", stage = 1, caughtAt = 10, modifiers = { "Golden" }, size = "Normal" },
		},
		lab = {
			evolutions = {
				{ uid = "c1", fromStage = 1, startedAt = 100, endsAt = 400 }, -- legacy shape missing fields
				"garbage",
				{ uid = "" },
			},
		},
	}
	local changed = EvolutionRules.reconcileLab(broken)
	check(changed == true, "reconcileLab reports mutation")
	check(#broken.lab.evolutions == 1, "reconcileLab drops malformed entries")
	local j = broken.lab.evolutions[1]
	check(
		j.uid == "c1"
			and j.creatureId == "CloudPuff"
			and j.toStage == 2
			and #j.keepModifiers == 1
			and j.keepModifiers[1] == "Golden",
		"reconcileLab backfills creatureId, toStage, keepModifiers"
	)
end

----------------------------------------------------------------------------
-- Eligible duplicate picker & priority ordering
----------------------------------------------------------------------------
local function makeData(): any
	return {
		coins = 5000,
		creatures = {
			target = { id = "CloudPuff", stage = 1, caughtAt = 1, modifiers = { "Glossy" }, size = "Normal" },
			d1 = { id = "CloudPuff", stage = 1, caughtAt = 2, modifiers = {}, size = "Normal" },
			d2 = { id = "CloudPuff", stage = 1, caughtAt = 3, modifiers = { "Golden" }, size = "Normal" },
			d3 = { id = "CloudPuff", stage = 1, caughtAt = 4, modifiers = {}, size = "Normal" },
			d4 = { id = "CloudPuff", stage = 1, caughtAt = 5, modifiers = {}, size = "Normal" },
			other = { id = "BreezeFin", stage = 1, caughtAt = 6, modifiers = {}, size = "Normal" },
		},
		habitat = { slots = 2, placed = { "d4" } },
		companions = { slots = 1, equipped = {} },
		lab = { evolutions = {}, fusions = {} },
	}
end

do
	local data = makeData()
	data.companions.equipped = { "d1" }
	local elig, skipped = EvolutionRules.eligibleDuplicates(data, "target")
	check(skipped == 1, "eligibleDuplicates counts equipped companion as skipped")
	check(#elig == 2, "eligibleDuplicates returns the 2 free same-species duplicates (placed d4 excluded)")
	check(table.find(elig, "d1") == nil, "equipped companion excluded from eligible duplicates")
	check(table.find(elig, "other") == nil, "other species excluded")
	check(elig[1] == "d3", "unplaced unmodified duplicate picked first")
	check(table.find(elig, "d4") == nil, "habitat-placed duplicate never offered")
end

----------------------------------------------------------------------------
-- Start validation (valid + every refused case)
----------------------------------------------------------------------------
do
	local data = makeData()
	local res = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, { evolveTime = 0.05 }, false)
	check(res.ok == true, "valid Stage 1->2 start succeeds")
	check(res.fromStage == 1 and res.toStage == 2 and res.creatureId == "CloudPuff", "start returns stage/species")
	check(res.coins == Evolution.baseCoinsByRarity.Common, "start returns expected coin cost")
	check(res.duration == 285, "start applies evolveTime boost")
	check(
		res.keepModifiers ~= nil and #res.keepModifiers == 1 and res.keepModifiers[1] == "Golden",
		"start computes highest kept modifier across target + duplicates"
	)

	-- A duplicate in an aquarium boost slot is refused (never sacrificed silently)
	local resHab = EvolutionRules.validateStart(data, "target", { "d1", "d3", "d4" }, nil, false)
	check(not resHab.ok and resHab.reason == "in_aquarium", "habitat-placed duplicate refused")
	-- An already evolved duplicate is refused
	data.creatures.d2.stage = 2
	local resEvo = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not resEvo.ok and resEvo.reason == "duplicate_evolved", "stage-2 duplicate refused")
	data.creatures.d2.stage = 1

	-- Robux pets are not evolvable and never sacrificed (#634)
	data.creatures.target.origin = "robux"
	local resRTarget = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not resRTarget.ok and resRTarget.reason == "robux", "robux target refused")
	data.creatures.target.origin = nil
	data.creatures.d2.origin = "robux"
	local resRDup = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not resRDup.ok and resRDup.reason == "robux", "robux duplicate refused")
	data.creatures.d2.origin = "caught"
	check(EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false).ok, "origin caught still ok")

	-- Stage 2 -> 3 needs 5 duplicates
	data.creatures.target.stage = 2
	data.creatures.d5 = { id = "CloudPuff", stage = 1, caughtAt = 7, modifiers = {}, size = "Normal" }
	local resS2Short = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not resS2Short.ok and resS2Short.reason == "not_enough_duplicates", "Stage 2->3 rejects 3 duplicates")
	data.habitat.placed = {} -- d4 out of the aquarium for this case
	local resS2Ok = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3", "d4", "d5" }, nil, false)
	check(resS2Ok.ok == true and resS2Ok.toStage == 3, "Stage 2->3 accepts 5 duplicates")

	-- Refused: max stage
	data.creatures.target.stage = 3
	local resMax = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not resMax.ok and resMax.reason == "max_stage", "Stage 3 creature refused as max_stage")
end

do
	local data = makeData()
	-- Refused: mid-run (busy)
	local rBusy = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, true)
	check(not rBusy.ok and rBusy.reason == "busy", "refused while in flight")

	-- Refused: target in cargo
	data.creatures.target.inCargo = true
	local rCargo = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not rCargo.ok and rCargo.reason == "in_cargo", "refused if target in cargo")
	data.creatures.target.inCargo = nil

	-- Refused: duplicate equipped as companion
	data.companions.equipped = { "d2" }
	local rComp = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not rComp.ok and rComp.reason == "companion_equipped", "refused when duplicate equipped as companion")
	data.companions.equipped = {}

	-- Refused: wrong species
	local rSpec = EvolutionRules.validateStart(data, "target", { "d1", "d2", "other" }, nil, false)
	check(not rSpec.ok and rSpec.reason == "wrong_species", "refused when duplicate is wrong species")

	-- Refused: duplicate is target
	local rSelf = EvolutionRules.validateStart(data, "target", { "target", "d1", "d2" }, nil, false)
	check(not rSelf.ok and rSelf.reason == "duplicate_is_target", "refused when target listed as duplicate")

	-- Refused: duplicate uid repeated
	local rDupUid = EvolutionRules.validateStart(data, "target", { "d1", "d1", "d2" }, nil, false)
	check(not rDupUid.ok and rDupUid.reason == "duplicate_uid", "refused when duplicate uid repeated")

	-- Refused: duplicate not owned
	local rUnowned = EvolutionRules.validateStart(data, "target", { "d1", "d2", "ghost" }, nil, false)
	check(not rUnowned.ok and rUnowned.reason == "duplicate_not_owned", "refused when duplicate not owned")

	-- Refused: not enough coins
	data.coins = 10
	local rCoins = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not rCoins.ok and rCoins.reason == "coins", "refused when coins insufficient")
	data.coins = 5000

	-- Refused: job already running
	data.lab.evolutions = {
		{
			uid = "other",
			creatureId = "BreezeFin",
			fromStage = 1,
			toStage = 2,
			startedAt = 100,
			endsAt = 400,
			keepModifiers = {},
		},
	}
	local rRunning = EvolutionRules.validateStart(data, "target", { "d1", "d2", "d3" }, nil, false)
	check(not rRunning.ok and rRunning.reason == "job_running", "refused when a job is already running")
end

----------------------------------------------------------------------------
-- Claim validation
----------------------------------------------------------------------------
do
	local data = makeData()
	local cNone = EvolutionRules.validateClaim(data, 1000, false)
	check(not cNone.ok and cNone.reason == "no_job", "claim refused with no active job")

	data.lab.evolutions = {
		{
			uid = "target",
			creatureId = "CloudPuff",
			fromStage = 1,
			toStage = 2,
			startedAt = 1000,
			endsAt = 1300,
			keepModifiers = { "Golden" },
		},
	}

	local cBusy = EvolutionRules.validateClaim(data, 1500, true)
	check(not cBusy.ok and cBusy.reason == "busy", "claim refused while in flight")

	local cEarly = EvolutionRules.validateClaim(data, 1200, false)
	check(not cEarly.ok and cEarly.reason == "not_ready" and cEarly.remaining == 100, "claim refused before endsAt")

	local cReady = EvolutionRules.validateClaim(data, 1300, false)
	check(
		cReady.ok == true
			and cReady.toStage == 2
			and cReady.keepModifiers ~= nil
			and cReady.keepModifiers[1] == "Golden",
		"claim succeeds at endsAt and keeps highest modifier"
	)

	-- Orphan job (target creature disappeared)
	data.creatures.target = nil
	local cOrphan = EvolutionRules.validateClaim(data, 1500, false)
	check(not cOrphan.ok and cOrphan.reason == "not_owned" and cOrphan.orphan == true, "claim detects orphaned job")
end

----------------------------------------------------------------------------
-- boostTotalsExcluding (shared by EvolutionService and the panel)
----------------------------------------------------------------------------
do
	local Creatures = mock.require(mock.Shared.Config.Creatures)
	local BoostRules = mock.require(mock.Shared.BoostRules)
	local id = Creatures.list[1].id
	local _, amt = BoostRules.boostOf({ id = id, stage = 1 })
	local function mk(expansions: any, equipped: { string }?): any
		return {
			creatures = {
				a = { id = id, stage = 1 },
				b = { id = id, stage = 1 },
				c = { id = id, stage = 1 },
			},
			habitat = { slots = 1, placed = { "a", "b" } },
			base = { unlockedStations = {}, expansions = expansions },
			companions = { equipped = equipped or {} },
			collection = {},
		}
	end
	local function total(t: any): number
		local sum = 0
		for _, v in t do
			sum += v
		end
		return sum
	end
	local base = total(EvolutionRules.boostTotalsExcluding(mk({}), nil))
	check(near(base, amt), "1 slot: only the first placed creature boosts")
	check(
		total(EvolutionRules.boostTotalsExcluding(mk({ EastTerrace = true }), nil)) > base + 1e-9,
		"an expansion slot adds the second placed creature"
	)
	check(
		total(EvolutionRules.boostTotalsExcluding(mk({}, { "c" }), nil)) > base + 1e-9,
		"an equipped companion changes the totals"
	)
	check(near(total(EvolutionRules.boostTotalsExcluding(mk({}), { "a", "b" })), 0), "excluded duplicates do not boost")
	check(
		near(total(EvolutionRules.boostTotalsExcluding(mk({ EastTerrace = true }), { "a" })), amt),
		"excluding one of two placed leaves the other"
	)
	check(next(EvolutionRules.boostTotalsExcluding(nil, nil)) == nil, "junk data gives empty totals")
end

-- Evolution potion hook (#731)
do
	local function lab(...: any): any
		return { lab = { evolutions = { ... } } }
	end
	local one = EvolutionRules.speedUp(lab({ endsAt = 1100 }), 1000, 0.5)
	check(#one == 1 and one[1].index == 1 and near(one[1].endsAt, 1050), "potion halves the remaining time")
	check(#EvolutionRules.speedUp(lab(), 1000, 0.5) == 0, "no job: nothing to speed up")
	check(#EvolutionRules.speedUp(lab({ endsAt = 900 }), 1000, 0.5) == 0, "a finished job is not a running one")
	check(near(EvolutionRules.speedUp(lab({ endsAt = 1100 }), 1000, 5)[1].endsAt, 1000), "fraction clamps to 1")
	check(
		near(EvolutionRules.speedUp(lab({ endsAt = 1100 }), 1000, -1)[1].endsAt, 1100),
		"negative fraction = no change"
	)
	check(EvolutionRules.speedUp(lab({ endsAt = 1100 }), 1000, 0.5)[1].endsAt >= 1000, "never before now")
	check(#EvolutionRules.speedUp(nil, 1000, 0.5) == 0, "junk data is safe")
	check(#EvolutionRules.speedUp(lab("x", { endsAt = "soon" }), 1000, 0.5) == 0, "junk jobs are ignored")
end

if failures > 0 then
	print(("EvolutionRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("EvolutionRules: %d passed"):format(passed))
