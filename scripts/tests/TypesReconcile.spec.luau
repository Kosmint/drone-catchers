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

-- research.active (after #273): a list of { id, endsAt }; old single jobs are migrated, not lost
local running: any = Types.deepCopy(Types.DEFAULT_PROFILE)
running.research.active = { id = "x", endsAt = 123 } -- old single-job save
Types.reconcile(running, Types.DEFAULT_PROFILE)
local ra = running.research.active
check(
	typeof(ra) == "table" and #ra == 1 and ra[1].id == "x" and ra[1].endsAt == 123,
	"a running research (old shape) survives reconcile as a one-entry list"
)
local list: any = Types.deepCopy(Types.DEFAULT_PROFILE)
list.research.active = { { id = "a", endsAt = 5 }, { id = "b", endsAt = 6 } }
Types.reconcile(list, Types.DEFAULT_PROFILE)
check(#list.research.active == 2, "two running research jobs survive")
local idle: any = Types.deepCopy(Types.DEFAULT_PROFILE)
idle.research.active = false -- old idle save
Types.reconcile(idle, Types.DEFAULT_PROFILE)
check(typeof(idle.research.active) == "table" and #idle.research.active == 0, "old idle research becomes an empty list")
local junk: any = Types.deepCopy(Types.DEFAULT_PROFILE)
junk.research.active = "x"
Types.reconcile(junk, Types.DEFAULT_PROFILE)
check(typeof(junk.research.active) == "table" and #junk.research.active == 0, "junk research.active repaired")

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

print(string.format("TypesReconcile.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
