--!strict
-- Unit tests for Shared/ProgressDataRules (Stage 10 contract #463): junk in, clean out.
-- Run from the repo root:  lune run scripts/tests/ProgressDataRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Types = mock.require(mock.Shared.Types)
local ProgressDataRules = mock.require(mock.Shared.ProgressDataRules)
local Achievements = mock.require(mock.Shared.Config.Achievements)
local Quests = mock.require(mock.Shared.Config.Quests)
local Missions = mock.require(mock.Shared.Config.Missions)
local Tutorial = mock.require(mock.Shared.Config.Tutorial)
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

local function count(t: any): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local NAN = 0 / 0
local INF = math.huge

local function fresh(): any
	local d: any = Types.deepCopy(Types.DEFAULT_PROFILE)
	return d
end

-- a clean default profile stays as it is
do
	local d = fresh()
	ProgressDataRules.normalize(d)
	check(count(d.achievements) == 0, "default: no achievements")
	check(d.quests.day == 0 and count(d.quests.offers) == 0 and count(d.quests.chains) == 0, "default quests")
	check(#d.retention.missions.daily.list == 0 and #d.retention.missions.weekly.list == 0, "default missions")
	check(
		d.tutorial.step == 0
			and d.tutorial.done == false
			and d.tutorial.skipped == false
			and d.tutorial.started == false,
		"default tutorial"
	)
	check(count(d.titles.owned) == 0 and d.titles.equipped == "", "default titles")
end

-- achievements
do
	local d = fresh()
	local engine = Achievements.byId.EngineLevel
	d.achievements = {
		EngineLevel = { progress = 12.7, claimed = 99, junk = "x" },
		Catches = { progress = -5, claimed = NAN },
		FirstRare = { progress = INF, claimed = -INF },
		Modifiers = { progress = "10", claimed = true },
		NotATrack = { progress = 1, claimed = 0 },
		PerfectLaunches = "broken",
		[5] = { progress = 1, claimed = 0 },
	}
	ProgressDataRules.normalize(d)
	local a = d.achievements
	check(a.EngineLevel.progress == 12, "progress floored")
	check(a.EngineLevel.claimed == #engine.tiers, "claimed capped at the tier count")
	check(a.EngineLevel.junk == nil, "extra keys dropped from an entry")
	check(a.Catches.progress == 0 and a.Catches.claimed == 0, "negative / NaN become 0")
	check(a.FirstRare.progress == 0 and a.FirstRare.claimed == 0, "inf becomes 0")
	check(a.Modifiers.progress == 0 and a.Modifiers.claimed == 0, "wrong types become 0")
	check(a.NotATrack == nil, "unknown track dropped")
	check(a.PerfectLaunches == nil, "non-table entry dropped")
	check(a[5] == nil, "non-string key dropped")
	local wrong = fresh()
	wrong.achievements = "x"
	ProgressDataRules.normalize(wrong)
	check(type(wrong.achievements) == "table" and count(wrong.achievements) == 0, "achievements of the wrong type")
end

-- quests
do
	local d = fresh()
	local glossy = Quests.quests.CollectorGlossy
	d.quests = {
		day = -3.5,
		offers = {
			Collector = { questId = "CollectorGlossy", progress = 1e9, claimed = "yes" },
			Engineer = { questId = "CollectorRare", progress = 1, claimed = false }, -- another npc's quest
			Astronomer = { questId = "NoSuchQuest", progress = 1, claimed = false },
			Merchant = { questId = "MerchantSell", progress = NAN, claimed = true },
			Stranger = { questId = "CollectorGlossy", progress = 1, claimed = false },
		},
		chains = { CollectorShelf = 50, EngineerWorkshop = 1.9, NoChain = 1, AstronomerSkyMap = -1 },
		extra = true,
	}
	ProgressDataRules.normalize(d)
	local q = d.quests
	check(q.day == 0, "negative day becomes 0")
	check(q.offers.Collector.progress == glossy.goal, "offer progress capped at the goal")
	check(q.offers.Collector.claimed == false, "non-boolean claimed becomes false")
	check(q.offers.Engineer == nil, "an offer of another npc's quest is dropped")
	check(q.offers.Astronomer == nil, "unknown quest id dropped")
	check(q.offers.Merchant.progress == 0 and q.offers.Merchant.claimed == true, "NaN progress 0, claimed kept")
	check(q.offers.Stranger == nil, "unknown npc dropped")
	check(q.chains.CollectorShelf == #Quests.chains.CollectorShelf.steps, "chain step capped at its step count")
	check(q.chains.EngineerWorkshop == 1, "chain step floored")
	check(q.chains.AstronomerSkyMap == 0, "negative chain step becomes 0")
	check(q.chains.NoChain == nil, "unknown chain dropped")
	check(q.extra == nil, "unknown quests keys dropped")
	local wrong = fresh()
	wrong.quests = { offers = "x", chains = 5, day = "1" }
	ProgressDataRules.normalize(wrong)
	check(
		count(wrong.quests.offers) == 0 and count(wrong.quests.chains) == 0 and wrong.quests.day == 0,
		"wrong-typed quest parts reset"
	)
end

-- missions
do
	local d = fresh()
	local daily = Missions.daily
	local list = {}
	for i = 1, #daily do
		table.insert(list, { id = daily[i].id, progress = 1e12, claimed = i == 1 })
	end
	table.insert(list, 1, { id = "Nope", progress = 1, claimed = false })
	table.insert(list, 2, "junk")
	table.insert(list, 3, { id = daily[1].id, progress = 1, claimed = false }) -- duplicate below
	d.retention.missions = {
		daily = { day = INF, list = list },
		weekly = { week = 12.5, list = { { id = Missions.weekly[1].id, progress = -1, claimed = 1 } } },
	}
	d.retention.loginStreak = -2
	d.retention.lastLoginDay = NAN
	d.retention.lastRewardDay = 19999.9
	ProgressDataRules.normalize(d)
	local m = d.retention.missions
	check(m.daily.day == 0, "inf day becomes 0")
	check(#m.daily.list == Missions.perDay, "daily list capped at perDay")
	check(m.daily.list[1].id == daily[1].id, "unknown and junk entries dropped, order kept")
	local ids: { [string]: boolean } = {}
	local dup = false
	for _, e in m.daily.list do
		dup = dup or ids[e.id] == true
		ids[e.id] = true
	end
	check(not dup, "duplicate mission ids dropped")
	check(m.daily.list[2].progress == daily[2].goal, "mission progress capped at the goal")
	check(m.daily.list[1].claimed == false, "the first copy wins (claimed false)")
	check(m.weekly.week == 12, "week floored")
	check(m.weekly.list[1].progress == 0 and m.weekly.list[1].claimed == false, "weekly entry cleaned")
	check(d.retention.loginStreak == 0 and d.retention.lastLoginDay == 0, "bad streak numbers become 0")
	check(d.retention.lastRewardDay == 19999, "lastRewardDay floored")
	local daily1 = fresh()
	daily1.retention.missions.daily.list = { { id = Missions.weekly[1].id, progress = 1, claimed = false } }
	ProgressDataRules.normalize(daily1)
	check(#daily1.retention.missions.daily.list == 0, "a weekly id in the daily list is dropped")
	local wrong = fresh()
	wrong.retention = "x"
	ProgressDataRules.normalize(wrong)
	check(type(wrong.retention) == "table" and type(wrong.retention.missions.weekly.list) == "table", "retention reset")
end

-- tutorial
do
	local d = fresh()
	d.tutorial = { step = 99, done = "no", skipped = 1, started = "yes" }
	ProgressDataRules.normalize(d)
	check(d.tutorial.step == #Tutorial.steps, "tutorial step clamped to the step count")
	check(
		d.tutorial.done == false and d.tutorial.skipped == false and d.tutorial.started == false,
		"tutorial flags are booleans"
	)
	local neg = fresh()
	neg.tutorial.step = NAN
	ProgressDataRules.normalize(neg)
	check(neg.tutorial.step == 0, "NaN step becomes 0")
	-- an old player (has flown) skips the tutorial; a new player doesn't
	local veteran = fresh()
	veteran.stats.totalRuns = 12
	ProgressDataRules.normalize(veteran)
	check(veteran.tutorial.done == true, "old player: tutorial done")
	local newbie = fresh()
	ProgressDataRules.normalize(newbie)
	check(newbie.tutorial.done == false, "new player: tutorial not done")
	local midway = fresh()
	midway.stats.totalRuns = 1
	midway.tutorial.step = 3
	ProgressDataRules.normalize(midway)
	check(midway.tutorial.done == false and midway.tutorial.step == 3, "a player mid-tutorial keeps going")
	-- a new player whose tutorial was started (#473) and who flew before finishing step 1 keeps it
	local started = fresh()
	started.tutorial.started = true
	started.stats.totalRuns = 2
	ProgressDataRules.normalize(started)
	check(started.tutorial.done == false and started.tutorial.started == true, "started tutorial: not marked done")
	ProgressDataRules.normalize(started)
	check(started.tutorial.done == false, "started tutorial: still not done on the next load")
	local badRuns = fresh()
	badRuns.stats.totalRuns = NAN
	ProgressDataRules.normalize(badRuns)
	check(badRuns.tutorial.done == false, "NaN runs don't count as an old player")
end

-- titles
do
	local title = Achievements.titles[1].id
	local d = fresh()
	d.titles = { owned = { [title] = true, Fake = true, [Achievements.titles[2].id] = "yes" }, equipped = "Fake" }
	ProgressDataRules.normalize(d)
	check(d.titles.owned[title] == true, "owned title kept")
	check(d.titles.owned.Fake == nil, "unknown title dropped")
	check(d.titles.owned[Achievements.titles[2].id] == nil, "non-true owned value dropped")
	check(d.titles.equipped == "", "equipped title that isn't owned cleared")
	local ok = fresh()
	ok.titles = { owned = { [title] = true }, equipped = title }
	ProgressDataRules.normalize(ok)
	check(ok.titles.equipped == title, "equipped owned title kept")
	local notOwned = fresh()
	notOwned.titles = { owned = {}, equipped = title }
	ProgressDataRules.normalize(notOwned)
	check(notOwned.titles.equipped == "", "a real title that isn't owned can't be equipped")
	local wrong = fresh()
	wrong.titles = { owned = "x", equipped = 5 }
	ProgressDataRules.normalize(wrong)
	check(count(wrong.titles.owned) == 0 and wrong.titles.equipped == "", "wrong-typed titles reset")
end

-- normalize is idempotent and ignores non-tables
do
	local d = fresh()
	d.achievements = { Catches = { progress = 3, claimed = 1 } }
	d.titles.owned[Achievements.titles[1].id] = true
	ProgressDataRules.normalize(d)
	local before = Types.deepCopy(d)
	ProgressDataRules.normalize(d)
	check(
		d.achievements.Catches.progress == before.achievements.Catches.progress
			and d.achievements.Catches.claimed == before.achievements.Catches.claimed
			and d.titles.owned[Achievements.titles[1].id] == true,
		"normalize twice = once"
	)
	ProgressDataRules.normalize(nil)
	ProgressDataRules.normalize("x")
	check(true, "non-table data doesn't throw")
end

-- derived values
do
	local d = fresh()
	local v = ProgressDataRules.derivedValues(d)
	check(v.engineLevel == 1, "derived engine level from rocket.engine")
	check(v.collectionCount == 0 and v.modifiersFound == 0, "new player: nothing collected")
	check(v.coinsEarned == 0 and v.totalCatches == 0, "new player: no coins / catches")
	for stat in Achievements.derivedStats do
		check(type(v[stat]) == "number", "derivedValues has " .. stat)
	end
	d.rocket.engine = 7
	d.collection = { [Creatures.list[1].id] = { caught = 2 }, [Creatures.list[2].id] = { caught = 1 }, Fake = {} }
	d.modifiersFound = { Glossy = true, Golden = true, Bogus = true }
	d.stats.coinsEarned = 5e9
	d.stats.totalCatches = 42
	v = ProgressDataRules.derivedValues(d)
	check(v.engineLevel == 7, "engine level 7")
	check(v.collectionCount == 2, "unknown collection entries not counted")
	check(v.modifiersFound == 2, "unknown modifiers not counted")
	check(v.coinsEarned == 5e9, "coins earned past 2^31 (the 1B tier)")
	check(v.totalCatches == 42, "total catches")
	d.stats.totalCatches = NAN
	d.rocket.engine = "x"
	v = ProgressDataRules.derivedValues(d)
	check(v.totalCatches == 0 and v.engineLevel == 0, "bad numbers become 0")
	check(ProgressDataRules.derivedValues(nil).engineLevel == 0, "nil data: zeros")
end

print(string.format("ProgressDataRules.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
