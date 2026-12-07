--!strict
-- Unit tests for Types.reconcile scalar / map-entry repair (#276; run with lune).
-- Run from the repo root:  lune run scripts/tests/TypesReconcile.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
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

local data: any = Types.deepCopy(Types.DEFAULT_PROFILE)
data.coins = "100"
data.habitat.slots = "2"
data.companions.slots = {}
data.settings.shake = "yes"
data.stats.totalRuns = true
data.lastOnline = 0 / 0
data.creatures = { a = { id = "x" }, b = 5, c = "s" }
Types.reconcile(data, Types.DEFAULT_PROFILE)
check(data.coins == 0, "string coins reset to the default")
check(data.habitat.slots == Types.DEFAULT_PROFILE.habitat.slots, "habitat.slots repaired")
check(data.companions.slots == Types.DEFAULT_PROFILE.companions.slots, "companions.slots repaired")
check(data.settings.shake == true, "settings.shake repaired")
check(data.stats.totalRuns == 0, "stats.totalRuns repaired")
check(data.lastOnline == 0, "NaN lastOnline repaired")
check(data.creatures.a ~= nil and data.creatures.b == nil and data.creatures.c == nil, "junk creatures dropped")

local ok: any = Types.deepCopy(Types.DEFAULT_PROFILE)
ok.coins = 1234
ok.settings.musicVolume = 0.25
Types.reconcile(ok, Types.DEFAULT_PROFILE)
check(ok.coins == 1234 and ok.settings.musicVolume == 0.25, "valid values are kept")

local running: any = Types.deepCopy(Types.DEFAULT_PROFILE)
running.research.active = { id = "x", endsAt = 123 }
Types.reconcile(running, Types.DEFAULT_PROFILE)
check(
	#running.research.active == 1 and running.research.active[1].id == "x" and running.research.active[1].endsAt == 123,
	"running old single job becomes a one-entry list"
)
local two: any = Types.deepCopy(Types.DEFAULT_PROFILE)
two.research.active = { { id = "x", endsAt = 123 }, { id = "y", endsAt = 456 } }
Types.reconcile(two, Types.DEFAULT_PROFILE)
check(
	#two.research.active == 2 and two.research.active[1].id == "x" and two.research.active[2].id == "y",
	"two running jobs survive reconcile"
)
local idle: any = Types.deepCopy(Types.DEFAULT_PROFILE)
idle.research.active = false
Types.reconcile(idle, Types.DEFAULT_PROFILE)
check(
	typeof(idle.research.active) == "table" and #idle.research.active == 0,
	"old research.active false becomes an empty list"
)
local junk: any = Types.deepCopy(Types.DEFAULT_PROFILE)
junk.research.active = "x"
Types.reconcile(junk, Types.DEFAULT_PROFILE)
check(typeof(junk.research.active) == "table" and #junk.research.active == 0, "junk research.active becomes {}")

-- brewery.job (#265): false | { potionId, startedAt, endsAt }; a running brew must survive
local brewing: any = Types.deepCopy(Types.DEFAULT_PROFILE)
brewing.brewery.job = { potionId = "Luck1", startedAt = 100, endsAt = 200 }
Types.reconcile(brewing, Types.DEFAULT_PROFILE)
check(
	typeof(brewing.brewery.job) == "table" and brewing.brewery.job.potionId == "Luck1",
	"a running brew survives reconcile"
)
local noBrew: any = Types.deepCopy(Types.DEFAULT_PROFILE)
Types.reconcile(noBrew, Types.DEFAULT_PROFILE)
check(noBrew.brewery.job == false, "brewery.job false stays false")
local junkBrew: any = Types.deepCopy(Types.DEFAULT_PROFILE)
junkBrew.brewery.job = "x"
Types.reconcile(junkBrew, Types.DEFAULT_PROFILE)
check(junkBrew.brewery.job == false, "junk brewery.job repaired")
local badEssence: any = Types.deepCopy(Types.DEFAULT_PROFILE)
badEssence.essence = "lots"
Types.reconcile(badEssence, Types.DEFAULT_PROFILE)
check(badEssence.essence == 0, "essence of the wrong type repaired")

-- Stage 7.5 trade fields (#306)
local oldSave: any = Types.deepCopy(Types.DEFAULT_PROFILE)
oldSave.trade = nil
oldSave.tradeRecords = nil
oldSave.appliedTrades = nil
Types.reconcile(oldSave, Types.DEFAULT_PROFILE)
check(oldSave.trade.giftsDay == 0 and oldSave.trade.giftsSent == 0, "missing trade gets the default gift counter")
check(typeof(oldSave.tradeRecords) == "table" and #oldSave.tradeRecords == 0, "missing tradeRecords = {}")
check(typeof(oldSave.appliedTrades) == "table" and next(oldSave.appliedTrades) == nil, "missing appliedTrades = {}")
local badTrade: any = Types.deepCopy(Types.DEFAULT_PROFILE)
badTrade.trade = { giftsDay = "today", giftsSent = 0 / 0 }
badTrade.tradeRecords = "x"
badTrade.appliedTrades = 7
Types.reconcile(badTrade, Types.DEFAULT_PROFILE)
check(badTrade.trade.giftsDay == 0 and badTrade.trade.giftsSent == 0, "corrupt gift counter repaired")
check(typeof(badTrade.tradeRecords) == "table" and typeof(badTrade.appliedTrades) == "table", "corrupt maps reset")
local junkEntries: any = Types.deepCopy(Types.DEFAULT_PROFILE)
local goodRecord = { id = "t1", partner = 5, gave = { "u1" }, got = {}, at = 10 }
junkEntries.tradeRecords = { goodRecord, 5, { id = 3 }, { id = "t2", partner = 1, gave = "u", got = {}, at = 1 } }
junkEntries.appliedTrades = { t1 = 10, t2 = "x", t3 = 0 / 0, [4] = 1 }
Types.reconcile(junkEntries, Types.DEFAULT_PROFILE)
check(
	#junkEntries.tradeRecords == 1 and junkEntries.tradeRecords[1].id == "t1",
	"junk tradeRecords dropped, valid kept"
)
check(
	junkEntries.appliedTrades.t1 == 10
		and junkEntries.appliedTrades.t2 == nil
		and junkEntries.appliedTrades.t3 == nil
		and junkEntries.appliedTrades[4] == nil,
	"junk appliedTrades dropped, valid kept"
)
-- Stage 10 contract (#463): old profiles gain the new progress fields, existing values are kept
local old: any = Types.deepCopy(Types.DEFAULT_PROFILE)
old.quests = {}
old.retention = { loginStreak = 4, lastLoginDay = 20000, redeemedCodes = { X = true }, groupRewardClaimed = true }
old.tutorial = { step = 2, done = false }
old.titles = nil
old.achievements = { Catches = { progress = 5, claimed = 0 } }
Types.reconcile(old, Types.DEFAULT_PROFILE)
check(
	old.quests.day == 0 and typeof(old.quests.offers) == "table" and typeof(old.quests.chains) == "table",
	"old quests = {} gains day, offers and chains"
)
check(old.retention.loginStreak == 4 and old.retention.lastLoginDay == 20000, "old retention values kept")
check(old.retention.redeemedCodes.X == true and old.retention.groupRewardClaimed == true, "codes and group kept")
check(old.retention.lastRewardDay == 0, "retention gains lastRewardDay")
check(
	old.retention.missions.daily.day == 0
		and #old.retention.missions.daily.list == 0
		and old.retention.missions.weekly.week == 0
		and #old.retention.missions.weekly.list == 0,
	"retention gains empty daily / weekly missions"
)
check(
	old.tutorial.step == 2
		and old.tutorial.done == false
		and old.tutorial.skipped == false
		and old.tutorial.started == false,
	"tutorial gains skipped and started"
)
check(typeof(old.titles.owned) == "table" and old.titles.equipped == "", "titles added")
check(old.achievements.Catches.progress == 5, "achievement entries kept")
local wrong: any = Types.deepCopy(Types.DEFAULT_PROFILE)
wrong.quests = "x"
wrong.titles = 5
wrong.retention.missions = false
Types.reconcile(wrong, Types.DEFAULT_PROFILE)
check(typeof(wrong.quests) == "table" and wrong.quests.day == 0, "wrong-typed quests repaired")
check(typeof(wrong.titles) == "table" and wrong.titles.equipped == "", "wrong-typed titles repaired")
check(typeof(wrong.retention.missions.daily) == "table", "wrong-typed missions repaired")

print(string.format("TypesReconcile.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
