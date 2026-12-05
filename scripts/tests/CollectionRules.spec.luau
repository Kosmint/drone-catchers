--!strict
-- Unit tests for Shared/CollectionRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/CollectionRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CollectionRules = mock.require(mock.Shared.CollectionRules)
local Creatures = mock.require(mock.Shared.Config.Creatures)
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

-- entryOf & isCaught
check(CollectionRules.entryOf(nil, "CloudPuff") == nil, "nil collection -> nil entry")
check(CollectionRules.entryOf({}, "CloudPuff") == nil, "missing creature -> nil entry")
check(
	CollectionRules.entryOf({ CloudPuff = { caught = 0, maxStage = 1 } }, "CloudPuff") == nil,
	"0 caught -> not caught"
)
check(
	CollectionRules.entryOf({ CloudPuff = { caught = -2, maxStage = 1 } }, "CloudPuff") == nil,
	"negative caught -> not caught"
)
check(
	CollectionRules.entryOf({ CloudPuff = { caught = 0 / 0, maxStage = 1 } }, "CloudPuff") == nil,
	"NaN caught -> not caught"
)
check(
	CollectionRules.isCaught({ CloudPuff = { caught = 3, maxStage = 2, firstCaughtAt = 100 } }, "CloudPuff"),
	"caught"
)

local entry =
	CollectionRules.entryOf({ CloudPuff = { caught = 3.9, maxStage = 2.5, firstCaughtAt = 1234 } }, "CloudPuff")
check(
	entry ~= nil and entry.caught == 3 and entry.maxStage == 2 and entry.firstCaughtAt == 1234,
	"entryOf floors valid numbers"
)

local defaultStage = CollectionRules.entryOf({ CloudPuff = { caught = 1 } }, "CloudPuff")
check(
	defaultStage ~= nil and defaultStage.maxStage == 1 and defaultStage.firstCaughtAt == 0,
	"entryOf defaults missing maxStage and firstCaughtAt"
)

-- creaturesForZone sorting: rarity rank ascending, then name ascending
local lowSky = CollectionRules.creaturesForZone("LowSky")
check(#lowSky == #Creatures.byZone.LowSky and #lowSky > 0, "LowSky count matches config")
local sortedOk = true
for i = 2, #lowSky do
	local prev = lowSky[i - 1]
	local curr = lowSky[i]
	local rPrev = Rarities.byId[prev.rarity].rank
	local rCurr = Rarities.byId[curr.rarity].rank
	if rPrev > rCurr or (rPrev == rCurr and prev.name > curr.name) then
		sortedOk = false
		break
	end
end
check(sortedOk, "creaturesForZone sorts by rarity rank then name")
check(#CollectionRules.creaturesForZone("UnknownZone") == 0, "unknown zone -> empty list")

-- chapterSummary counts match collection
local emptySum = CollectionRules.chapterSummary(1, {})
local ch1Counted = 0 -- a Secret has a card but never counts toward completion (#602)
for _, c in Creatures.inChapter(1) do
	if c.rarity ~= "Secret" then
		ch1Counted += 1
	end
end
check(emptySum.caught == 0 and emptySum.total == ch1Counted, "empty collection has 0 caught and full Ch1 total")

-- Secrets (#602): a card in their zone, but never part of caught / total (companion slot, Tech %)
do
	local edge = CollectionRules.creaturesForZone("EdgeOfSpace")
	local hasCard = false
	for _, c in edge do
		if c.id == "HushLantern" then
			hasCard = true
		end
	end
	check(hasCard, "Hush Lantern has a card on the Edge of Space page")
	local withSecret =
		CollectionRules.chapterSummary(1, { HushLantern = { caught = 1, maxStage = 1, firstCaughtAt = 1 } })
	check(withSecret.caught == 0 and withSecret.total == emptySum.total, "a caught Secret changes no book count")
	local edgeZone = nil
	for _, z in withSecret.zones do
		if z.zone.id == "EdgeOfSpace" then
			edgeZone = z
		end
	end
	check(
		edgeZone ~= nil and edgeZone.caught == 0 and edgeZone.total == #edgeZone.creatures - 1,
		"the Edge of Space zone count leaves the Secret out"
	)
end
-- chapter gate (#336): the Chapter 1 book counts 18 creatures, no matter how many later chapters add
check(emptySum.total == 18, "Chapter 1 book total stays 18 with Chapter 2 in the roster")
check(CollectionRules.chapterSummary(2, {}).total == 11, "Chapter 2 book total is 11")
check(#emptySum.zones == 3, "Chapter 1 has 3 zones")

local sample = {
	CloudPuff = { caught = 4, maxStage = 1, firstCaughtAt = 10 },
	BreezeFin = { caught = 1, maxStage = 2, firstCaughtAt = 20 },
	DuskManta = { caught = 2, maxStage = 1, firstCaughtAt = 30 },
	Skyhorn = { caught = 1, maxStage = 3, firstCaughtAt = 40 },
	NotARealCreature = { caught = 99, maxStage = 4, firstCaughtAt = 50 },
}
local sum = CollectionRules.chapterSummary(1, sample)
check(sum.caught == 4, "chapterSummary ignores unknown ids and sums valid catches")
check(sum.zones[1].zone.id == "LowSky" and sum.zones[1].caught == 2, "LowSky caught = 2")
check(sum.zones[2].zone.id == "SunsetHeights" and sum.zones[2].caught == 1, "SunsetHeights caught = 1")
check(sum.zones[3].zone.id == "EdgeOfSpace" and sum.zones[3].caught == 1, "EdgeOfSpace caught = 1")

-- formatBoost
local fam1, eff1 = CollectionRules.formatBoost(Creatures.byId.CloudPuff.boost)
check(fam1 == "Money" and eff1 == "+2% income", "formatBoost more stat: " .. fam1 .. " / " .. eff1)
local fam2, eff2 = CollectionRules.formatBoost(Creatures.byId.SkySkipper.boost)
check(fam2 == "Speed" and eff2 == "-3% launch cooldown", "formatBoost less stat: " .. fam2 .. " / " .. eff2)
local fam3, eff3 = CollectionRules.formatBoost(Creatures.byId.DuskMoth.boost)
check(fam3 == "Protection" and eff3 == "+3% hull", "formatBoost hits stat: " .. fam3 .. " / " .. eff3)

-- boostLine: live stat has no suffix, a not-yet-live stat gets " (soon)" and live = false
local bt, _, bl = CollectionRules.boostLine(Creatures.byId.CloudPuff.boost)
check(bt == "+2% income" and bl == true, "boostLine live: " .. bt)
local Boosts = mock.require(mock.Shared.Config.Boosts)
Boosts.stats.ascentSpeed.live = false -- (every stat is live since #428; fake an unwired one)
local st, sf, sl = CollectionRules.boostLine({ family = "Speed", stat = "ascentSpeed", amount = 0.05 })
Boosts.stats.ascentSpeed.live = nil
check(st == "+5% ascent speed (soon)" and sf == "Speed" and sl == false, "boostLine soon: " .. st)
local nt = CollectionRules.boostLine(nil)
check(nt == "", "boostLine nil")
check(CollectionRules.familyIcon("Money") ~= "" and CollectionRules.familyIcon("Nope") == "•", "familyIcon")

-- conditionHint
check(CollectionRules.conditionHint(nil) == nil, "nil condition -> nil")
check(CollectionRules.conditionHint("") == nil, "empty condition -> nil")
check(CollectionRules.conditionHint("MeteorShower") == "Appears during Meteor Showers", "MeteorShower friendly hint")
check(CollectionRules.conditionHint("SolarFlare") == "Appears during Solar Flare", "CamelCase fallback hint")

if failures > 0 then
	print(("CollectionRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("CollectionRules: %d passed"):format(passed))
