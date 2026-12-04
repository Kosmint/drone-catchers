--!strict
-- DataStressService: Studio-only data stress tests (Stage 7 gate: "no data loss").
--
-- HOW TO RUN (Studio, any playtest; use the debug console or Net.invoke("DebugCommand", ...)):
--   stress "all"       every scenario below, one after another
--   stress "rapid"     100 upgrade buys (50 in one frame, 50 over ~2 s) on a fake profile
--                      PASS: coins never negative, every level goes up by exactly 1, and the one
--                      save at the end loads back equal to memory.
--   stress "rejoin"    save + release, then load again (same server id)
--                      PASS: the loaded profile equals the saved one (lock is cleared by release).
--   stress "lock"      server B holds a fresh lock, server A tries to load and to save
--                      PASS: A's load is "locked" (no fresh-profile fallback), A's save is
--                      "stolen" and B's stored data is untouched.
--   stress "shutdown"  20 profiles released in parallel (the BindToClose path)
--                      PASS: every one saved, locks cleared, within the Studio budget (5 s).
--   stress "corrupt"   profiles with wrong types in potions.active, lab, research, companions
--                      PASS: after reconcile every default field has the default's type, and the
--                      loops that read them don't error.
--   stress "retention"     daily reward + mission claims on YOUR profile (needs a player; the keys it
--                      touches are copied first and restored afterwards)
--                      PASS: a claim before the goal, an unknown / NaN / inf / out-of-range
--                      argument and a second claim pay nothing; a valid claim pays exactly once.
--   stress "achievements"  the same for Achievement Board claims and EquipTitle
--   stress "quests"       Quest NPC claims on YOUR profile (copied first, restored afterwards)
--                      PASS: bad / NaN / junk arguments, an unknown NPC, a claim before the goal and
--                      a finished quest claimed away from the NPC anchor pay nothing (the success
--                      path needs a character at the anchor: test it by hand with `quests done`).
--   stress "midrun"    SKIP: ExpeditionService.finalize is bound to a live Player + profile.
--   stress "timers"    SKIP: lab / potion / research jobs are not in main yet (#260, #264, #267).
--
-- Every scenario prints PASS / FAIL / SKIP lines, a summary, and returns the same text.
-- Safety: refuses outside Studio, uses the separate store "PlayerData_stress_studio" with
-- throw-away keys (removed afterwards), and never touches a player's profile. It drives the
-- same load/write code as DataService through DataService.Internal (Studio only).

local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Types = require(Shared.Types)
local EconomyRules = require(Shared.EconomyRules)
local Base = require(Shared.Config.Base)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local AchievementService = require(script.Parent.AchievementService)
local RetentionService = require(script.Parent.RetentionService)
local QuestService = require(script.Parent.QuestService)
local Quests = require(Shared.Config.Quests)
local Missions = require(Shared.Config.Missions)
local Achievements = require(Shared.Config.Achievements)

local STORE_NAME = "PlayerData_stress_studio"
local SERVER_A = "stress-A"
local SERVER_B = "stress-B" -- must not start with "studio-" (DataService treats those as leftovers)
local SHUTDOWN_BUDGET = 5

local DataStressService = {}

type Log = { lines: { string }, fails: number, passes: number, skips: number }
type Internal = {
	load: (DataStore, string, string) -> (string, any),
	write: (DataStore, string, string, any, boolean, number) -> string,
	reconcile: (any) -> (),
}

local function newLog(): Log
	return { lines = {}, fails = 0, passes = 0, skips = 0 }
end

local function record(log: Log, scenario: string, kind: string, text: string)
	table.insert(log.lines, string.format("%s %s: %s", kind, scenario, text))
	if kind == "PASS" then
		log.passes += 1
	elseif kind == "FAIL" then
		log.fails += 1
	else
		log.skips += 1
	end
end

local function check(log: Log, scenario: string, cond: boolean, text: string)
	record(log, scenario, if cond then "PASS" else "FAIL", text)
end

local function deepEqual(a: any, b: any): boolean
	if typeof(a) ~= typeof(b) then
		return false
	end
	if typeof(a) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function stripLock(data: any): any
	local copy = Types.deepCopy(data)
	copy.lock = nil
	return copy
end

local function freshProfile(coins: number): any
	local data = Types.deepCopy(Types.DEFAULT_PROFILE) :: any
	data.coins = coins
	return data
end

local function uniqueKey(scenario: string, n: number?): string
	return string.format("stress_%s_%s_%d", scenario, string.sub(HttpService:GenerateGUID(false), 1, 8), n or 0)
end

local function readRaw(store: DataStore, key: string): any
	local ok, value = pcall(function()
		return store:GetAsync(key)
	end)
	return if ok then value else nil
end

local function cleanup(store: DataStore, keys: { string })
	for _, key in keys do
		pcall(function()
			store:RemoveAsync(key)
		end)
	end
end

----------------------------------------------------------------------------
-- scenarios: (store, internal, log, keys) -> ()
----------------------------------------------------------------------------
type Ctx = { store: DataStore, int: Internal, log: Log, keys: { string }, player: Player? }

local function newKey(ctx: Ctx, scenario: string, n: number?): string
	local key = uniqueKey(scenario, n)
	table.insert(ctx.keys, key)
	return key
end

local function buyOnce(data: any, ids: { string }, i: number, ctx: Ctx): boolean
	local id = ids[(i - 1) % #ids + 1]
	local before = EconomyRules.levelOf(data, "drone", id)
	local coinsBefore = data.coins
	local q = EconomyRules.quote(data, "drone", id)
	if not q.ok then
		return true -- refused (coins / max) is fine, it just must not change anything
	end
	data.coins -= q.cost
	data.drone[id] = q.level + 1
	local ok = data.coins >= 0 and data.coins == coinsBefore - q.cost and data.drone[id] == before + 1
	if not ok then
		check(
			ctx.log,
			"rapid",
			false,
			string.format(
				"bad buy %s: coins %d -> %d, level %d -> %d",
				id,
				coinsBefore,
				data.coins,
				before,
				data.drone[id]
			)
		)
	end
	return ok
end

local function rapid(ctx: Ctx)
	local ids = {}
	for id in Base.forSale.drone do
		table.insert(ids, id)
	end
	table.sort(ids)
	local data = freshProfile(4000)
	local ok = true
	for i = 1, 50 do -- one frame
		ok = buyOnce(data, ids, i, ctx) and ok
	end
	for i = 51, 100 do -- over ~2 s
		ok = buyOnce(data, ids, i, ctx) and ok
		task.wait(0.04)
	end
	check(
		ctx.log,
		"rapid",
		ok and data.coins >= 0,
		"100 buys: coins never negative, levels never skip (coins left " .. data.coins .. ")"
	)
	local key = newKey(ctx, "rapid")
	local result = ctx.int.write(ctx.store, SERVER_A, key, data, true, os.time())
	check(ctx.log, "rapid", result == "ok", "single save at the end succeeded")
	local stored = readRaw(ctx.store, key)
	check(ctx.log, "rapid", stored ~= nil and deepEqual(stripLock(stored), data), "stored profile equals memory")
end

local function rejoin(ctx: Ctx)
	local key = newKey(ctx, "rejoin")
	local first, data = ctx.int.load(ctx.store, SERVER_A, key)
	check(ctx.log, "rejoin", first == "ok" and data ~= nil, "first load of a new key gives a fresh profile")
	data.lock = nil
	data.coins = 777
	data.drone.cargo = 3
	data.creatures["c1"] = { id = "Wisp", stage = 1, caughtAt = 1, modifiers = { "Shiny" }, size = "Normal" }
	local saved = ctx.int.write(ctx.store, SERVER_A, key, data, true, os.time())
	check(ctx.log, "rejoin", saved == "ok", "save + release succeeded")
	local second, again = ctx.int.load(ctx.store, SERVER_A, key)
	check(ctx.log, "rejoin", second == "ok" and again ~= nil, "second load (same server) succeeded")
	check(ctx.log, "rejoin", again ~= nil and deepEqual(stripLock(again), data), "profile equals the one saved")
end

local function lock(ctx: Ctx)
	local key = newKey(ctx, "lock")
	local b, dataB = ctx.int.load(ctx.store, SERVER_B, key)
	check(ctx.log, "lock", b == "ok", "server B loads and takes the lock")
	dataB.lock = nil
	dataB.coins = 4242
	ctx.int.write(ctx.store, SERVER_B, key, dataB, false, os.time())
	local a = ctx.int.load(ctx.store, SERVER_A, key)
	check(ctx.log, "lock", a == "locked", "server A is refused while B's lock is fresh (no fresh profile fallback)")
	local mine = freshProfile(1)
	local w = ctx.int.write(ctx.store, SERVER_A, key, mine, false, os.time())
	check(ctx.log, "lock", w == "stolen", "server A's save is skipped (never overwrites B)")
	local stored = readRaw(ctx.store, key)
	check(ctx.log, "lock", stored ~= nil and stored.coins == 4242, "B's stored data is untouched")
end

local function shutdown(ctx: Ctx)
	local count = 20
	local pending = count
	local failed = 0
	local keys = {}
	local profiles = {}
	for i = 1, count do
		keys[i] = newKey(ctx, "shutdown", i)
		profiles[i] = freshProfile(i * 10)
	end
	local start = os.clock()
	for i = 1, count do
		task.spawn(function()
			local r = ctx.int.write(ctx.store, SERVER_A, keys[i], profiles[i], true, os.time())
			if r ~= "ok" then
				failed += 1
			end
			pending -= 1
		end)
	end
	while pending > 0 and os.clock() - start < SHUTDOWN_BUDGET do
		task.wait(0.05)
	end
	local took = os.clock() - start
	check(
		ctx.log,
		"shutdown",
		pending == 0 and failed == 0,
		string.format("%d profiles released in %.2f s (budget %d s)", count, took, SHUTDOWN_BUDGET)
	)
	local allOk = true
	for i = 1, count do
		local stored = readRaw(ctx.store, keys[i])
		if not (stored and stored.coins == i * 10 and stored.lock == nil) then
			allOk = false
		end
	end
	check(ctx.log, "shutdown", allOk, "every stored profile matches and its lock is cleared")
end

-- the same shape check reconcile is supposed to give: each default field keeps the default's type
local function typeMismatches(data: any, template: any, path: string, out: { string })
	for k, v in template do
		local d = data[k]
		if path .. k == "research.active" then
			continue -- union field (false | { id, endsAt }), checked by its own case
		elseif typeof(d) ~= typeof(v) then
			table.insert(out, path .. k)
		elseif typeof(v) == "table" and next(v) ~= nil and #v == 0 then
			typeMismatches(d, v, path .. k .. ".", out)
		end
	end
end

local function corrupt(ctx: Ctx)
	local cases: { { name: string, apply: (any) -> () } } = {
		{
			name = "potions.active = string",
			apply = function(d)
				d.potions.active = "oops"
			end,
		},
		{
			name = "potions = number",
			apply = function(d)
				d.potions = 5
			end,
		},
		{
			name = "lab = string",
			apply = function(d)
				d.lab = "bad"
			end,
		},
		{
			name = "lab.evolutions = number",
			apply = function(d)
				d.lab.evolutions = 12
			end,
		},
		{
			name = "research.active = array of junk, done = string",
			apply = function(d)
				d.research.active = { 1, 2, 3 }
				d.research.done = "x"
			end,
		},
		{
			name = "coins = string, habitat.slots = string, lastOnline = NaN",
			apply = function(d)
				d.coins = "100"
				d.habitat.slots = "2"
				d.lastOnline = 0 / 0
			end,
		},
		{
			name = "settings scalars wrong, stats.totalRuns = table",
			apply = function(d)
				d.settings.shake = "yes"
				d.settings.musicVolume = true
				d.stats.totalRuns = {}
				d.companions.slots = "1"
			end,
		},
		{
			name = "creatures entries not tables",
			apply = function(d)
				d.creatures.a = 5
				d.creatures.b = "x"
			end,
		},
		{
			name = "potions.active endsAt = string",
			apply = function(d)
				d.potions.active.Luck1 = { endsAt = "soon" }
				d.potions.owned.x = "many"
			end,
		},
		{
			name = "research = nil, companions = number",
			apply = function(d)
				d.research = nil
				d.companions = 9
			end,
		},
	}
	for _, case in cases do
		local data = freshProfile(5)
		case.apply(data)
		local ok, err = pcall(function(): any
			ctx.int.reconcile(data)
			return nil
		end)
		if not ok then
			check(ctx.log, "corrupt", false, case.name .. ": reconcile errored: " .. tostring(err))
			continue
		end
		local bad: { string } = {}
		typeMismatches(data, Types.DEFAULT_PROFILE, "", bad)
		check(
			ctx.log,
			"corrupt",
			#bad == 0,
			case.name .. (if #bad == 0 then " -> fixed" else " -> still wrong: " .. table.concat(bad, ", "))
		)
		-- the loops gameplay runs over these fields must not error
		local n = 0
		local loopOk, loopErr = pcall(function()
			for _ in data.potions.active do
				n += 1
			end
			for _ in data.potions.owned do
				n += 1
			end
			for _ in data.lab.evolutions do
				n += 1
			end
			for _ in data.lab.fusions do
				n += 1
			end
			for _ in data.research.done do
				n += 1
			end
			n += data.coins + data.habitat.slots + data.companions.slots + data.lastOnline
			for _, c in data.creatures do
				assert(typeof(c) == "table", "creature entry is not a table")
			end
		end)
		check(
			ctx.log,
			"corrupt",
			loopOk,
			case.name .. ": loops over potions/lab/research " .. (if loopOk then "ok" else tostring(loopErr))
		)
	end
	-- a valid running research job must survive reconcile untouched
	do
		local data = freshProfile(5)
		data.research.active = { id = "x", endsAt = 123 }
		ctx.int.reconcile(data)
		local active = data.research.active
		check(
			ctx.log,
			"corrupt",
			typeof(active) == "table" and active[1] ~= nil and active[1].id == "x" and active[1].endsAt == 123,
			"running research survives"
		)
	end
	-- the stored round trip: write a corrupt profile, load it through the real load path
	local key = newKey(ctx, "corrupt")
	local bad = freshProfile(5)
	bad.potions.active = "oops"
	bad.lab = "bad"
	ctx.int.write(ctx.store, SERVER_A, key, bad, true, os.time())
	local result, loaded = ctx.int.load(ctx.store, SERVER_A, key)
	check(ctx.log, "corrupt", result == "ok", "a stored corrupt profile still loads (no kick loop)")
	if result == "ok" then
		local left: { string } = {}
		typeMismatches(loaded, Types.DEFAULT_PROFILE, "", left)
		check(
			ctx.log,
			"corrupt",
			#left == 0,
			"loaded profile has every default field with the right type"
				.. (if #left == 0 then "" else ": " .. table.concat(left, ", "))
		)
	end
end

-- Scenarios that run the real claim handlers need a live profile: they use the caller's, copy the
-- keys they touch first and put them back afterwards (also when a check errors).
local TOUCHED = { "coins", "essence", "potions", "titles", "achievements", "retention", "stats", "rocket", "quests" }
local BAD_ARGS: { any } = { 0 / 0, math.huge, -math.huge, -1, 0, 1.5, 99, "", {}, true }

local function withOwnProfile(ctx: Ctx, scenario: string, body: (Player, any) -> ())
	local player = ctx.player
	local data: any = if player then DataService.get(player) else nil
	if not player or not data then
		record(ctx.log, scenario, "SKIP", "needs a player with a loaded profile (run it from the debug console)")
		return
	end
	local saved: { [string]: any } = {}
	for _, key in TOUCHED do
		saved[key] = Types.deepCopy(data[key])
	end
	local ok, err = pcall(function(): any
		body(player, data)
		return nil
	end)
	for _, key in TOUCHED do
		data[key] = saved[key]
		DataService.changed(player, key)
	end
	if not ok then
		record(ctx.log, scenario, "FAIL", "errored: " .. tostring(err))
	end
end

local function wealth(data: any): number
	local potions = 0
	for _, n in data.potions.owned do
		potions += n
	end
	return data.coins + (data.essence or 0) + potions
end

local function retention(ctx: Ctx)
	withOwnProfile(ctx, "retention", function(player, data)
		local r = data.retention
		local function paid(fn: () -> any): (boolean, any)
			local before = wealth(data)
			local reply = fn()
			return wealth(data) ~= before, reply
		end
		-- daily reward: once per day
		r.lastRewardDay = 0
		local did, reply = paid(function()
			return RetentionService.claimDaily(player)
		end)
		check(ctx.log, "retention", did and reply.ok == true, "the daily reward pays once")
		did, reply = paid(function()
			return RetentionService.claimDaily(player)
		end)
		check(ctx.log, "retention", not did and reply.reason == "claimed", "a second daily claim pays nothing")
		-- missions: one that is not finished
		r.missions.daily.list = { { id = Missions.daily[1].id, progress = 0, claimed = false } }
		did, reply = paid(function()
			return RetentionService.claimMission(player, "daily", 1)
		end)
		check(
			ctx.log,
			"retention",
			not did and reply.reason == "not_ready",
			"a mission claim before the goal pays nothing"
		)
		r.missions.daily.list[1].progress = Missions.daily[1].goal
		for _, bad in BAD_ARGS do
			did = (paid(function()
				return RetentionService.claimMission(player, "daily", bad)
			end))
			check(ctx.log, "retention", not did, "bad mission index pays nothing: " .. tostring(bad))
			did = (paid(function()
				return RetentionService.claimMission(player, bad, 1)
			end))
			check(ctx.log, "retention", not did, "bad mission kind pays nothing: " .. tostring(bad))
		end
		did, reply = paid(function()
			return RetentionService.claimMission(player, "daily", 3)
		end)
		check(ctx.log, "retention", not did and reply.reason == "unknown", "an empty mission slot pays nothing")
		did, reply = paid(function()
			return RetentionService.claimMission(player, "daily", 1)
		end)
		check(ctx.log, "retention", did and reply.ok == true, "a finished mission pays")
		did, reply = paid(function()
			return RetentionService.claimMission(player, "daily", 1)
		end)
		check(ctx.log, "retention", not did and reply.reason == "claimed", "a second mission claim pays nothing")
	end)
end

local function achievements(ctx: Ctx)
	withOwnProfile(ctx, "achievements", function(player, data)
		local track = Achievements.byId.HighDemandSale
		data.achievements = {}
		local before = wealth(data)
		local reply: any = AchievementService.claim(player, track.id)
		check(
			ctx.log,
			"achievements",
			wealth(data) == before and reply.reason == "not_ready",
			"a claim before the goal pays nothing"
		)
		reply = AchievementService.claim(player, "NoSuchTrack")
		check(
			ctx.log,
			"achievements",
			wealth(data) == before and reply.reason == "unknown",
			"an unknown track pays nothing"
		)
		for _, bad in BAD_ARGS do
			AchievementService.claim(player, bad)
			AchievementService.equipTitle(player, bad)
		end
		check(
			ctx.log,
			"achievements",
			wealth(data) == before and data.titles.equipped == "",
			"NaN / inf / junk arguments change nothing"
		)
		data.achievements[track.id] = { progress = track.tiers[1].goal, claimed = 0 }
		reply = AchievementService.claim(player, track.id)
		local gained = wealth(data) - before
		check(ctx.log, "achievements", reply.ok == true and gained > 0, "a ready tier pays")
		reply = AchievementService.claim(player, track.id)
		check(
			ctx.log,
			"achievements",
			wealth(data) - before == gained and reply.reason == "not_ready",
			"a second claim pays nothing"
		)
		-- titles
		local title = Achievements.titles[1].id
		data.titles = { owned = {}, equipped = "" }
		reply = AchievementService.equipTitle(player, title)
		check(
			ctx.log,
			"achievements",
			reply.ok == false and data.titles.equipped == "",
			"a title that isn't owned can't be equipped"
		)
		data.titles.owned[title] = true
		reply = AchievementService.equipTitle(player, title)
		check(
			ctx.log,
			"achievements",
			reply.ok == true and data.titles.equipped == title,
			"an owned title can be equipped"
		)
	end)
end

local function quests(ctx: Ctx)
	withOwnProfile(ctx, "quests", function(player, data)
		local npcId = "Merchant" -- always active
		local questId = Quests.chains.MerchantDeal.steps[1]
		local goal = Quests.quests[questId].goal
		data.quests = { day = math.floor(os.time() / 86400), offers = {}, chains = {} }
		data.quests.offers[npcId] = { questId = questId, progress = 0, claimed = false }
		local before = wealth(data)
		local reply: any = QuestService.claim(player, npcId)
		check(ctx.log, "quests", wealth(data) == before and not reply.ok, "a claim before the goal pays nothing")
		data.quests.offers[npcId].progress = goal
		for _, bad in BAD_ARGS do
			QuestService.claim(player, bad)
		end
		QuestService.claim(player, "NoSuchNpc")
		-- move the character far from every NPC for this check (no yield), then put it back
		local root = if player.Character then player.Character:FindFirstChild("HumanoidRootPart") else nil
		local home = if root and root:IsA("BasePart") then root.CFrame else nil
		if root and root:IsA("BasePart") and home then
			root.CFrame = home + Vector3.new(0, 5000, 0)
		end
		reply = QuestService.claim(player, npcId)
		if root and root:IsA("BasePart") and home then
			root.CFrame = home
		end
		check(
			ctx.log,
			"quests",
			wealth(data) == before
				and data.quests.offers[npcId].claimed == false
				and data.quests.chains.MerchantDeal == nil,
			"junk arguments, an unknown NPC and a claim away from the NPC change nothing"
		)
	end)
end

local SCENARIOS: { [string]: (Ctx) -> () } = {
	rapid = rapid,
	rejoin = rejoin,
	lock = lock,
	shutdown = shutdown,
	corrupt = corrupt,
	retention = retention,
	achievements = achievements,
	quests = quests,
}
local ORDER =
	{ "rapid", "rejoin", "lock", "shutdown", "corrupt", "retention", "achievements", "quests", "midrun", "timers" }
local SKIPPED: { [string]: string } = {
	midrun = "ExpeditionService.finalize needs a live Player + profile; test by hand: launch, catch, leave (see #268)",
	timers = "lab / potion / research timers are not in main yet (#260, #264, #267)",
}

function DataStressService.run(which: string, player: Player?): string
	if not RunService:IsStudio() then
		return "stress tests run in Studio only"
	end
	local int = (DataService :: any).Internal :: Internal?
	if not int then
		return "DataService.Internal missing"
	end
	local names: { string } = {}
	if which == "all" then
		names = ORDER
	elseif SCENARIOS[which] or SKIPPED[which] then
		names = { which }
	else
		return 'usage: stress "<all|' .. table.concat(ORDER, "|") .. '>"'
	end
	local okStore, store = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if not okStore then
		return "FAIL: DataStore unavailable (enable Studio API access): " .. tostring(store)
	end
	local log = newLog()
	local keys: { string } = {}
	for _, name in names do
		local skip = SKIPPED[name]
		if skip then
			record(log, name, "SKIP", skip)
			continue
		end
		local ctx: Ctx = { store = store :: DataStore, int = int, log = log, keys = keys, player = player }
		local ok, err = pcall(function(): any
			SCENARIOS[name](ctx)
			return nil
		end)
		if not ok then
			record(log, name, "FAIL", "scenario errored: " .. tostring(err))
		end
	end
	cleanup(store :: DataStore, keys)
	table.insert(
		log.lines,
		string.format("SUMMARY: %d PASS, %d FAIL, %d SKIP (store %s)", log.passes, log.fails, log.skips, STORE_NAME)
	)
	local text = table.concat(log.lines, "\n")
	print("[DataStress]\n" .. text)
	return text
end

function DataStressService.init()
	DebugService.commands.stress = function(player: Player, arg: any): string
		if type(arg) ~= "string" then
			return 'usage: stress "<all|' .. table.concat(ORDER, "|") .. '>"'
		end
		return DataStressService.run(arg, player)
	end
end

return DataStressService
