--!strict
-- Unit tests for Config/Fusion and Shared/FusionRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/FusionRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Fusion = mock.require(mock.Shared.Config.Fusion)
local FusionRules = mock.require(mock.Shared.FusionRules)
local Rarities = mock.require(mock.Shared.Config.Rarities)
local Modifiers = mock.require(mock.Shared.Config.Modifiers)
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

local function sum(odds: any): number
	local t = 0
	for _, e in odds do
		t += e.chance
	end
	return t
end

-- a few species ids per rarity
local byRarity: { [string]: { string } } = {}
for _, c in Creatures.list do
	byRarity[c.rarity] = byRarity[c.rarity] or {}
	table.insert(byRarity[c.rarity], c.id)
end
local commonId = byRarity.Common[1]

local function profile(n: number, species: string?): any
	local creatures = {}
	for i = 1, n do
		creatures["c" .. i] = { id = species or commonId, stage = 1, caughtAt = i, modifiers = {}, size = "Normal" }
	end
	return {
		creatures = creatures,
		companions = { equipped = {} },
		habitat = { placed = {} },
		lab = { evolutions = {}, fusions = {} },
		rocket = { tech = "Chemical" },
	}
end
local function uids(n: number): { string }
	local out = {}
	for i = 1, n do
		out[i] = "c" .. i
	end
	return out
end

-- config sanity
check(
	#Fusion.counts == 3 and Fusion.counts[1] == 3 and Fusion.counts[2] == 5 and Fusion.counts[3] == 10,
	"counts 3/5/10"
)
check(Fusion.durationByRarity.Common == 120, "Common fusion takes 2 min")
for _, n in Fusion.counts do
	check(
		Fusion.modBias[n] ~= nil and Fusion.sizeBias[n] ~= nil and Fusion.minSizeIndex[n] ~= nil,
		"odds config for " .. n
	)
	check(math.abs(sum(FusionRules.modifierOdds(n, 1)) - 1) < 1e-9, "modifier odds sum to 1 for " .. n)
	check(math.abs(sum(FusionRules.modifierOdds(n, 9)) - 1) < 1e-9, "modifier odds sum to 1 (late chapter) for " .. n)
	check(math.abs(sum(FusionRules.sizeOdds(n)) - 1) < 1e-9, "size odds sum to 1 for " .. n)
end

-- odds exclude rift-only and unreached chapters; more inputs favour rarer modifiers
local function chanceOf(odds: any, id: string): number
	for _, e in odds do
		if e.id == id then
			return e.chance
		end
	end
	return 0
end
check(chanceOf(FusionRules.modifierOdds(3, 9), "Glitched") == 0, "no rift-only Glitched")
check(chanceOf(FusionRules.modifierOdds(3, 9), "NullTouched") == 0, "no rift-only NullTouched")
check(chanceOf(FusionRules.modifierOdds(3, 1), "Nebula") == 0, "Nebula needs chapter 2")
check(chanceOf(FusionRules.modifierOdds(3, 2), "Nebula") > 0, "Nebula allowed at chapter 2")
check(
	chanceOf(FusionRules.modifierOdds(10, 1), "Prism") > chanceOf(FusionRules.modifierOdds(3, 1), "Prism"),
	"10 inputs: better Prism odds"
)
check(
	chanceOf(FusionRules.modifierOdds(3, 1), "Glossy") > chanceOf(FusionRules.modifierOdds(10, 1), "Glossy"),
	"10 inputs: less Glossy"
)
check(
	chanceOf(FusionRules.sizeOdds(10), "Tiny") == 0 and chanceOf(FusionRules.sizeOdds(10), "Normal") == 0,
	"10 inputs: Big or better"
)
check(chanceOf(FusionRules.sizeOdds(3), "Tiny") == 0, "3 inputs: never Tiny")
check(
	chanceOf(FusionRules.sizeOdds(10), "Colossal") > chanceOf(FusionRules.sizeOdds(3), "Colossal"),
	"10 inputs: better Colossal odds"
)

-- output rarity: next on the ladder, never Secret/rift/above max
check(FusionRules.outputRarity("Common") == "Uncommon", "Common -> Uncommon")
check(FusionRules.outputRarity("Legendary") == "Mythic", "Legendary -> Mythic")
check(FusionRules.outputRarity("Mythic") == nil, "Mythic is the top input")
check(FusionRules.outputRarity("Apex") == nil, "Apex never reaches Secret")
check(FusionRules.outputRarity("Secret") == nil, "Secret has no output")
check(FusionRules.outputRarity("Null") == nil, "rift rarity has no output")
check(FusionRules.outputRarity("Nope") == nil, "unknown rarity has no output")
for _, r in Rarities.list do
	local o = FusionRules.outputRarity(r.id)
	check(o == nil or (Rarities.byId[o].rift == nil and o ~= "Secret"), "no Secret/rift output from " .. r.id)
end

-- roll: server RNG, guaranteed modifier, species from reached chapters, deterministic with a seed
-- seeded RNG with NextNumber() (lune has no Roblox Random); MINSTD
local Random = {}
function Random.new(seed: number): any
	local state = (seed * 7919) % 2147483646 + 1
	return {
		NextNumber = function(_self: any): number
			state = (state * 48271) % 2147483647
			return state / 2147483647
		end,
	}
end
local rngA = Random.new(7)
local rngB = Random.new(7)
local ra = FusionRules.roll("Common", 5, 1, rngA)
local rb = FusionRules.roll("Common", 5, 1, rngB)
check(
	ra ~= nil
		and rb ~= nil
		and ra.creatureId == rb.creatureId
		and ra.modifiers[1] == rb.modifiers[1]
		and ra.size == rb.size,
	"same rng -> same roll"
)
for i = 1, 200 do
	local r = FusionRules.roll("Common", 3, 1, Random.new(i))
	check(r ~= nil and #r.modifiers == 1 and Modifiers.byId[r.modifiers[1]] ~= nil, "guaranteed modifier")
	check(r ~= nil and Creatures.byId[r.creatureId].rarity == "Uncommon", "output is next rarity")
	check(r ~= nil and r.size ~= "Tiny", "3 inputs never Tiny")
end
check(FusionRules.roll("Common", 4, 1, Random.new(1)) == nil, "count 4 not allowed")
check(FusionRules.roll("Legendary", 3, 1, Random.new(1)) == nil, "no Mythic species in chapter 1")
check(FusionRules.roll("Secret", 3, 9, Random.new(1)) == nil, "no Secret output")

-- validateStart
do
	local data = profile(10)
	local ok = FusionRules.validateStart(data, uids(3), 1000, false)
	check(
		ok.ok and ok.inputRarity == "Common" and ok.outputRarity == "Uncommon" and ok.count == 3 and ok.duration == 120,
		"3 commons ok"
	)
	local per = mock.require(mock.Shared.BreweryRules).essenceFor("Common")
	local share = mock.require(mock.Shared.Config.Brewery).fusionShare
	check(share > 0 and share < 1, "fusionShare is below selling")
	check(ok.essence == math.floor(3 * per * share), "fusion essence = share x rarity essence")
	check(FusionRules.validateStart(data, uids(10), 1000, false).essence == math.floor(10 * per * share), "10 inputs")
	check(FusionRules.validateStart(data, uids(4), 1000, false).essence == nil, "refused start has no essence")
	check(FusionRules.validateStart(data, uids(5), 1000, false).ok, "5 ok")
	-- Robux pets are never fused (#634)
	local firstUid = uids(3)[1]
	data.creatures[firstUid].origin = "robux"
	local refused = FusionRules.validateStart(data, uids(3), 1000, false)
	check(not refused.ok and refused.reason == "robux", "a robux input refuses the fusion")
	data.creatures[firstUid].origin = "caught"
	check(FusionRules.validateStart(data, uids(3), 1000, false).ok, "origin caught still fuses")
	data.creatures[firstUid].origin = nil
	check(FusionRules.validateStart(data, uids(10), 1000, false).ok, "10 ok")
	check(FusionRules.validateStart(data, uids(4), 1000, false).reason == "bad_count", "4 refused")
	check(FusionRules.validateStart(data, uids(3), 1000, true).reason == "busy", "mid-run refused")
	check(FusionRules.validateStart(data, { "c1", "c1", "c2" }, 1000, false).reason == "duplicate_uid", "duplicate uid")
	check(FusionRules.validateStart(data, { "c1", "c2", "ghost" }, 1000, false).reason == "not_owned", "unowned")
	check(FusionRules.validateStart(nil, uids(3), 1000, false).reason == "no_data", "no data")

	local mixed = profile(10)
	mixed.creatures.c3.id = byRarity.Uncommon[1]
	check(FusionRules.validateStart(mixed, uids(3), 1000, false).reason == "mixed_rarity", "mixed rarity")

	local cargo = profile(10)
	cargo.creatures.c2.inCargo = true
	check(FusionRules.validateStart(cargo, uids(3), 1000, false).reason == "in_cargo", "in cargo")

	local comp = profile(10)
	comp.companions.equipped = { "c1" }
	check(FusionRules.validateStart(comp, uids(3), 1000, false).reason == "companion_equipped", "companion")

	local hab = profile(10)
	hab.habitat.placed = { "c3" }
	check(FusionRules.validateStart(hab, uids(3), 1000, false).reason == "in_aquarium", "aquarium")

	local evo = profile(10)
	evo.lab.evolutions = { { uid = "c2" } }
	check(FusionRules.validateStart(evo, uids(3), 1000, false).reason == "evolving", "evolving")

	local running = profile(10)
	running.lab.fusions = { { id = "x" } }
	check(FusionRules.validateStart(running, uids(3), 1000, false).reason == "job_running", "one fusion at a time")

	local evoFree = profile(10)
	evoFree.lab.evolutions = { { uid = "c9" } }
	check(FusionRules.validateStart(evoFree, uids(3), 1000, false).ok, "evolution slot is separate")

	local noSpecies = profile(10, byRarity.Legendary[1])
	check(FusionRules.validateStart(noSpecies, uids(3), 1000, false).reason == "no_species", "no Mythic species yet")
end

-- value floor: output >= ceil(1.25 x real input value); modifier rises before size
do
	local Stats = mock.require(mock.Shared.Stats)
	check(Fusion.valueFloor == 1.25, "valueFloor config 1.25")
	local function floorOf(data: any, n: number): number
		return FusionRules.valueFloor(FusionRules.inputValue(data.creatures, uids(n)))
	end
	local function valueOf(r: any): number
		return Stats.creatureValue(r.creatureId, r.modifiers, r.size, 1)
	end
	local function holds(data: any, n: number, label: string)
		local floor = floorOf(data, n)
		local v = FusionRules.validateStart(data, uids(n), 0, false)
		check(v.ok and v.floor == floor, label .. ": validateStart ok, same floor as preview")
		for seed = 1, 300 do
			local r = FusionRules.roll("Common", n, 1, Random.new(seed), floor)
			check(r ~= nil and valueOf(r) >= floor, label .. ": result >= floor (seed " .. seed .. ")")
		end
	end
	for _, n in Fusion.counts do
		holds(profile(10), n, n .. " plain")
	end
	-- floor = ceil(1.25 x total), real value of plain Commons
	local plain = profile(10)
	local one = Stats.creatureValue(commonId, {}, "Normal", 1)
	check(floorOf(plain, 3) == math.ceil(1.25 * 3 * one), "floor is 1.25 x real total")

	-- modifiers and sizes count
	local starlit = profile(10)
	for i = 1, 3 do
		starlit.creatures["c" .. i].modifiers = { "Starlit" }
	end
	check(floorOf(starlit, 3) > floorOf(plain, 3) * 5, "Starlit inputs raise the floor")
	holds(starlit, 3, "3 Starlit")
	local mixed = profile(10)
	mixed.creatures.c1.modifiers = { "Glossy" }
	mixed.creatures.c2.modifiers = { "Golden" }
	mixed.creatures.c2.size = "Big"
	holds(mixed, 3, "mixed")
	holds(mixed, 5, "mixed x5")

	-- stage counts
	local staged = profile(10)
	staged.creatures.c1.stage = 3
	check(floorOf(staged, 3) > floorOf(plain, 3), "stage 3 input raises the floor")
	holds(staged, 3, "staged")

	-- escalation: the lowest step that works, modifier before size
	local uncommon = byRarity.Uncommon[1]
	local floor = Stats.creatureValue(uncommon, { "Glass" }, "Normal", 1)
	local r = FusionRules.escalate(uncommon, "Glossy", "Normal", floor, 1)
	check(r ~= nil and r.modifiers[1] == "Glass" and r.size == "Normal", "modifier rises first, lowest that works")
	check(r ~= nil and r.creatureId == uncommon, "species kept")
	local top = Stats.creatureValue(uncommon, { "Prism" }, "Normal", 1) + 1
	local r2 = FusionRules.escalate(uncommon, "Glossy", "Normal", top, 1)
	check(
		r2 ~= nil and r2.size ~= "Normal" and valueOf(r2) >= top,
		"size grows only when the top modifier is not enough"
	)
	check(
		r2 ~= nil and Stats.creatureValue(uncommon, { "Prism" }, "Big", 1) < top or (r2 :: any).size == "Big",
		"first size tier that works"
	)
	check(FusionRules.escalate(uncommon, "Glossy", "Normal", 1e12, 1) == nil, "unreachable floor -> nil")

	-- unreachable set: 3 Prism + Colossal Commons
	local huge = profile(10)
	for i = 1, 3 do
		huge.creatures["c" .. i].modifiers = { "Prism" }
		huge.creatures["c" .. i].size = "Colossal"
	end
	check(FusionRules.validateStart(huge, uids(3), 0, false).reason == "too_valuable", "too_valuable refused")
	check(FusionRules.validateStart(plain, uids(3), 0, false).ok, "plain still fine")
	for _, c in { { huge, "huge" }, { plain, "plain" }, { profile(10), "fresh" } } do
		local d = c[1]
		local a, b = FusionRules.preview(d, uids(3)), FusionRules.validateStart(d, uids(3), 0, false)
		check(a.ok == b.ok and a.reason == b.reason and a.floor == b.floor, "preview == validateStart: " .. c[2])
	end
	check(FusionRules.preview(huge, uids(3)).reason == "too_valuable", "preview too_valuable")
	check(FusionRules.preview(plain, uids(4)).reason == "bad_count", "preview bad_count")
end

-- remaining / isFinished
do
	local job = { endsAt = 1100 }
	check(FusionRules.remaining(job, 1000) == 100, "remaining 100")
	check(not FusionRules.isFinished(job, 1099), "not finished early")
	check(FusionRules.isFinished(job, 1100), "finished at endsAt")
	check(FusionRules.remaining(job, 5000) == 0, "remaining floors at 0")
	check(not FusionRules.isFinished(nil, 1), "no job is not finished")
end

-- reconcile (result stored in the job survives; junk is dropped)
do
	local good = {
		id = "j1",
		inputRarity = "Common",
		count = 3,
		startedAt = 1,
		endsAt = 2,
		result = { creatureId = byRarity.Uncommon[1], modifiers = { "Glossy" }, size = "Big" },
	}
	local data = { lab = { evolutions = {}, fusions = { good, { junk = true }, "x", good } } }
	check(FusionRules.reconcile(data), "junk repaired")
	check(#data.lab.fusions == 1 and data.lab.fusions[1] == good, "good job kept, extras dropped")
	check(not FusionRules.reconcile(data), "clean data unchanged")
	local missing = { lab = { evolutions = {} } }
	check(FusionRules.reconcile(missing) and typeof(missing.lab.fusions) == "table", "fusions table created")
	local badResult = {
		lab = {
			fusions = {
				{
					id = "j",
					inputRarity = "Common",
					count = 3,
					startedAt = 1,
					endsAt = 2,
					result = { creatureId = "Nope", modifiers = {}, size = "Big" },
				},
			},
		},
	}
	FusionRules.reconcile(badResult)
	check(#badResult.lab.fusions == 0, "unknown result species dropped")
	local rift = {
		lab = {
			fusions = { { id = "j", inputRarity = "Null", count = 3, startedAt = 1, endsAt = 2, result = good.result } },
		},
	}
	FusionRules.reconcile(rift)
	check(#rift.lab.fusions == 0, "rift input dropped")
end

-- snapshotInputs / inputsOf / progress (the panel's active-job view, 2026-12-01)
do
	local creatures = {
		a = { id = "HaloGlider", stage = 1, modifiers = { "Frosted" }, size = "Big" },
		b = { id = "NimbusWink", stage = 1, modifiers = {}, size = "Normal" },
		c = { id = "NoSuchCreature", stage = 1, modifiers = {} },
		d = { id = "HaloGlider", stage = 1, modifiers = { "NoSuchMod" } },
	}
	local snap = FusionRules.snapshotInputs(creatures, { "a", "b", "c", "d", "missing" })
	check(#snap == 3, "snapshot keeps known species only")
	check(
		snap[1].id == "HaloGlider" and snap[1].modifier == "Frosted" and snap[1].size == "Big",
		"snapshot copies top modifier + size"
	)
	check(snap[2].modifier == nil, "no modifier -> nil")
	check(snap[3].modifier == nil, "unknown modifier dropped")
	check(#FusionRules.snapshotInputs(nil, { "a" }) == 0, "snapshot of nil storage is empty")

	local job = { count = 3, inputs = { snap[1], snap[2], { id = "NoSuchCreature" }, snap[3], snap[1] } }
	local ins = FusionRules.inputsOf(job)
	check(#ins == 3, "inputsOf caps at job.count and skips unknown species")
	check(ins[1].id == "HaloGlider" and ins[2].id == "NimbusWink", "inputsOf keeps order")
	check(#FusionRules.inputsOf({ count = 3 }) == 0, "old job without inputs -> empty")
	check(#FusionRules.inputsOf({ count = 3, inputs = "junk" }) == 0, "junk inputs -> empty")
	check(#FusionRules.inputsOf(nil) == 0, "nil job -> empty")
	local badMod = FusionRules.inputsOf({ count = 1, inputs = { { id = "HaloGlider", modifier = "Nope", size = 5 } } })
	check(badMod[1].modifier == nil and badMod[1].size == nil, "inputsOf drops bad modifier/size")

	local pj = { startedAt = 100, endsAt = 200 }
	check(FusionRules.progress(pj, 100) == 0, "progress 0 at start")
	check(math.abs(FusionRules.progress(pj, 150) - 0.5) < 1e-9, "progress 0.5 halfway")
	check(FusionRules.progress(pj, 250) == 1, "progress clamps at 1")
	check(FusionRules.progress(pj, 50) == 0, "progress clamps at 0")
	check(FusionRules.progress({ startedAt = 100, endsAt = 100 }, 100) == 1, "zero-length job is done")
	check(
		FusionRules.progress(nil, 1) == 0 and FusionRules.progress({ startedAt = 0 / 0, endsAt = 1 }, 1) == 0,
		"junk -> 0"
	)

	-- reconcile keeps the inputs of a valid job
	local good = FusionRules.roll("Rare", 3, 1, Random.new(1) :: any, nil)
	local data = {
		lab = {
			evolutions = {},
			fusions = {
				{ id = "j1", inputRarity = "Rare", count = 3, startedAt = 1, endsAt = 2, result = good, inputs = snap },
			},
		},
	}
	FusionRules.reconcile(data)
	check(#data.lab.fusions == 1 and data.lab.fusions[1].inputs == snap, "reconcile keeps inputs")
end

if failures > 0 then
	print(("FusionRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("FusionRules: %d passed"):format(passed))
