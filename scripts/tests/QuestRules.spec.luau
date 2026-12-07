--!strict
-- Unit tests for Shared/QuestRules (Stage 10 #465, run with lune).
-- Run from the repo root:  lune run scripts/tests/QuestRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local QuestRules = mock.require(mock.Shared.QuestRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0

local npcIds = { "Collector", "Engineer", "Astronomer" }
local questsByNpc = {
	Collector = { "CollectorA", "CollectorB" },
	Engineer = { "EngineerA", "EngineerB" },
	Astronomer = { "AstronomerA", "AstronomerB", "AstronomerC" },
}
local chains = {
	CollectorShelf = { npc = "Collector", steps = { "CS1", "CS2", "CS3" } },
	EngineerWorkshop = { npc = "Engineer", steps = { "ES1", "ES2" } },
}

-- rollOffers: an unfinished chain offers its next step instead of a random quest
do
	local offers = QuestRules.rollOffers(npcIds, questsByNpc, chains, { CollectorShelf = 0, EngineerWorkshop = 1 }, 7)
	check(offers.Collector == "CS1", "chain at step 0 offers its first step")
	check(offers.Engineer == "ES2", "chain at step 1 offers its second step")
	check(type(offers.Astronomer) == "string", "an NPC without a chain gets a random quest")
	check(
		offers.Astronomer == "AstronomerA" or offers.Astronomer == "AstronomerB" or offers.Astronomer == "AstronomerC",
		"random quest comes from its pool"
	)
end

-- rollOffers: a finished chain falls back to a random quest
do
	local offers = QuestRules.rollOffers(npcIds, questsByNpc, chains, { CollectorShelf = 3, EngineerWorkshop = 2 }, 7)
	check(
		offers.Collector == "CollectorA" or offers.Collector == "CollectorB",
		"finished Collector chain -> random from pool"
	)
	check(
		offers.Engineer == "EngineerA" or offers.Engineer == "EngineerB",
		"finished Engineer chain -> random from pool"
	)
end

-- rollOffers: deterministic for a given seed, different for different seeds
do
	local chainSteps = { CollectorShelf = 3, EngineerWorkshop = 2 }
	local a = QuestRules.rollOffers(npcIds, questsByNpc, chains, chainSteps, 99)
	local b = QuestRules.rollOffers(npcIds, questsByNpc, chains, chainSteps, 99)
	check(
		a.Collector == b.Collector and a.Engineer == b.Engineer and a.Astronomer == b.Astronomer,
		"same seed gives the same offers"
	)

	local first = a.Astronomer
	local varied = false
	for day = 1, 40 do
		local o = QuestRules.rollOffers(npcIds, questsByNpc, chains, chainSteps, 99 + day)
		if o.Astronomer ~= first then
			varied = true
		end
	end
	check(varied, "different seeds give different random offers")
end

-- rollOffers: empty input
do
	local empty = QuestRules.rollOffers(nil, nil, nil, nil, 1)
	check(next(empty) == nil, "no npcs -> no offers")
	local noPool = QuestRules.rollOffers({ "Stranger" }, nil, nil, nil, 1)
	check(next(noPool) == nil, "an npc with no chain and no pool gives no offer")
end

-- matches: same as MissionRules
do
	local quest = { npc = "Collector", stat = "catch", filter = { rarity = "Rare" }, goal = 2 }
	check(QuestRules.matches(quest, "catch", { rarity = "Rare" }) == true, "quest filter subset match")
	check(QuestRules.matches(quest, "catch", { rarity = "Epic" }) == false, "quest filter mismatch")
	check(QuestRules.matches(quest, "launch", { rarity = "Rare" }) == false, "quest different stat")
	check(QuestRules.matches(quest, "catch", {}) == false, "quest filter with no info fails")
end

-- advance: same as MissionRules (cap at the goal, whole numbers)
do
	local e = { questId = "CollectorGlossy", progress = 0, claimed = false }
	check(QuestRules.advance(e, 2, 1) == e and e.progress == 1, "advance adds and returns the entry")
	check(QuestRules.advance(e, 2, 5).progress == 2, "capped at the goal")
	check(QuestRules.advance(e, 2, nan).progress == 2, "NaN amount adds 0")
	check(QuestRules.advance(e, 2, 0.9).progress == 2, "fractional amount floors to 0")
end

-- chainAfterClaim: advance one step and report completion
do
	local step, finished = QuestRules.chainAfterClaim(chains, "CollectorShelf", 0)
	check(step == 1 and finished == false, "step 0 -> 1, not finished")
	step, finished = QuestRules.chainAfterClaim(chains, "CollectorShelf", 1)
	check(step == 2 and finished == false, "step 1 -> 2, not finished")
	step, finished = QuestRules.chainAfterClaim(chains, "CollectorShelf", 2)
	check(step == 3 and finished == true, "last step finishes the chain")
	step, finished = QuestRules.chainAfterClaim(chains, "CollectorShelf", 3)
	check(step == 3 and finished == false, "an already finished chain stays at its step count, not finished again")
	step, finished = QuestRules.chainAfterClaim(chains, "CollectorShelf", 9)
	check(step == 3 and finished == false, "a step past the end stays at total, not finished")
	step, finished = QuestRules.chainAfterClaim(chains, "CollectorShelf", nil)
	check(step == 1 and finished == false, "nil step -> 1")
	step, finished = QuestRules.chainAfterClaim(chains, "CollectorShelf", nan)
	check(step == 1 and finished == false, "NaN step -> 1")
	step, finished = QuestRules.chainAfterClaim(chains, "NoSuchChain", 1)
	check(step == 0 and finished == false, "unknown chain -> (0, false)")
end

if failures > 0 then
	print(("QuestRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("QuestRules: %d passed"):format(passed))
