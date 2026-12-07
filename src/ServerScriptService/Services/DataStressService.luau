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
--   stress "trade"     trade journal (#306, TradeStore) with fake users and profiles:
--                      normal trade; crash after the commit (recovery applies on both); crash while
--                      still prepared (recovery cancels, nothing moves);
--                      A saved + B not (B recovers); replay of an applied id (no-op); corrupt
--                      pending list; pre-check refusal; cancelled commit; gift; one-sided trade
--                      refused; "stands" path; recovery refusal (failed + failed_<userId>);
--                      recovery save failure; unreadable pending list; full pending list; an error
--                      before the apply (cancelled) and after it (stands); one side's apply
--                      throwing (only the applied side is finished); a throwing push or
--                      commit (`committing` always clears, TradeCommitRun).
--                      Dupe cases (#669): a second trade of an already-traded uid, a gift into a full
--                      receiver (kept expansion storage counted), a stage-3 creature with modifiers.
--                      PASS: every creature exists exactly once, nothing invented, stored = memory,
--                      finished journal entries removed, pending lists empty, incomplete
--                      recoveries refuse the load. (~15 s: two cases wait out DataRetry backoff.)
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
--   stress "timers"    SKIP: lab / brewery / research timers are live-only (os.time); test by hand.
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
local TradeStore = require(script.Parent.TradeStore)
local TradeRules = require(Shared.TradeRules)
local TradeJournal = require(Shared.TradeJournal)
local TradeCommitRun = require(Shared.TradeCommitRun)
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

----------------------------------------------------------------------------
-- trade (#306): TradeStore commit + recovery against the stress store, fake users
----------------------------------------------------------------------------
type Side = { userId: number, key: string, uid: string, holder: { data: any } }

local function fakeCreature(): any
	return { id = "StressWisp", stage = 1, caughtAt = 1, modifiers = { "Shiny" }, size = "Normal" }
end

-- negative ids never collide with a real player's pending_<userId> key
local function fakeUserId(): number
	return -math.random(1000000, 999999999)
end

local function tradeSide(ctx: Ctx, n: number): Side
	local data = freshProfile(10)
	local uid = "stress-" .. string.sub(HttpService:GenerateGUID(false), 1, 12)
	data.creatures[uid] = fakeCreature()
	local key = newKey(ctx, "trade", n)
	ctx.int.write(ctx.store, SERVER_A, key, data, true, os.time())
	local userId = fakeUserId()
	table.insert(ctx.keys, TradeJournal.pendingKey(userId))
	table.insert(ctx.keys, TradeJournal.failedKey(userId))
	return { userId = userId, key = key, uid = uid, holder = { data = data } }
end

local function saveFn(ctx: Ctx, side: Side): () -> boolean
	return function(): boolean
		return ctx.int.write(ctx.store, SERVER_A, side.key, side.holder.data, true, os.time()) == "ok"
	end
end

local function partyOf(ctx: Ctx, side: Side): any
	return {
		userId = side.userId,
		get = function(): any
			return side.holder.data
		end,
		save = saveFn(ctx, side),
	}
end

local function newTradeId(ctx: Ctx): string
	local id = HttpService:GenerateGUID(false)
	table.insert(ctx.keys, id)
	return id
end

-- the "rejoin": load the stored profile like DataService does, then run recovery on it. `st` and
-- `save` override the journal store / the profile save (failure injection).
local function reload(ctx: Ctx, side: Side, st: any?, save: (() -> boolean)?): any
	local result, data = ctx.int.load(ctx.store, SERVER_A, side.key)
	if result ~= "ok" then
		return nil
	end
	data.lock = nil
	side.holder.data = data
	return TradeStore.recover(st or ctx.store, side.userId, data, save or saveFn(ctx, side), os.time())
end

-- a journal store whose UpdateAsync fails for keys starting with `prefix` (DataRetry backs off ~7 s)
local function failingStore(ctx: Ctx, prefix: string): any
	return {
		UpdateAsync = function(_self: any, key: string, fn: (any) -> any): any
			if string.sub(key, 1, #prefix) == prefix then
				error("stress: simulated DataStore failure")
			end
			return ctx.store:UpdateAsync(key, fn)
		end,
		RemoveAsync = function(_self: any, key: string): any
			return ctx.store:RemoveAsync(key)
		end,
	}
end

local function owners(uid: string, a: Side, b: Side): number
	local n = 0
	for _, side in { a, b } do
		if side.holder.data.creatures[uid] ~= nil then
			n += 1
		end
	end
	return n
end

-- the pending list is empty (an empty list stays stored as {})
local function pendingEmpty(ctx: Ctx, side: Side): boolean
	local ok, list = TradeStore.readPending(ctx.store, side.userId)
	return ok and #list == 0
end

-- both sides applied (or cancelled): the entry is removed from the store
local function journalFinished(ctx: Ctx, tradeId: string): boolean
	local ok, entry = TradeStore.readEntry(ctx.store, tradeId)
	return ok and entry == nil
end

local function pendingHas(ctx: Ctx, side: Side, tradeId: string): boolean
	local ok, list = TradeStore.readPending(ctx.store, side.userId)
	return ok and table.find(list, tradeId) ~= nil
end

local function storedEqualsMemory(ctx: Ctx, side: Side): boolean
	local stored = readRaw(ctx.store, side.key)
	return stored ~= nil and deepEqual(stripLock(stored), side.holder.data)
end

local function swapped(a: Side, b: Side): boolean
	return a.holder.data.creatures[b.uid] ~= nil
		and a.holder.data.creatures[a.uid] == nil
		and b.holder.data.creatures[a.uid] ~= nil
		and b.holder.data.creatures[b.uid] == nil
		and owners(a.uid, a, b) == 1
		and owners(b.uid, a, b) == 1
end

local function commitArgs(ctx: Ctx, tradeId: string, a: Side, b: Side): any
	return {
		tradeId = tradeId,
		a = partyOf(ctx, a),
		b = partyOf(ctx, b),
		giveA = { a.uid },
		giveB = { b.uid },
		gift = false,
		now = os.time(),
	}
end

local function trade(ctx: Ctx)
	local log = ctx.log
	-- 1. normal trade
	local a, b = tradeSide(ctx, 1), tradeSide(ctx, 2)
	local id1 = newTradeId(ctx)
	local ok, reason = TradeStore.commit(ctx.store, commitArgs(ctx, id1, a, b))
	check(log, "trade", ok, "normal: commit ok (" .. tostring(reason) .. ")")
	check(log, "trade", swapped(a, b), "normal: creatures swapped, each exists exactly once")
	check(log, "trade", storedEqualsMemory(ctx, a) and storedEqualsMemory(ctx, b), "normal: stored = memory")
	check(log, "trade", journalFinished(ctx, id1), "normal: both sides applied, journal entry removed")
	check(log, "trade", pendingEmpty(ctx, a) and pendingEmpty(ctx, b), "normal: pending lists empty")
	local recA = a.holder.data.tradeRecords
	check(
		log,
		"trade",
		#recA == 1 and recA[1].id == id1 and recA[1].partner == b.userId,
		"normal: trade record written"
	)

	-- 2. replay of an applied id: back in pending with the entry gone, then with a committed entry
	-- whose side is not marked
	local before = Types.deepCopy(a.holder.data.creatures)
	TradeStore.addPending(ctx.store, a.userId, id1)
	local r1 = reload(ctx, a)
	check(
		log,
		"trade",
		r1 ~= nil and not r1.incomplete and deepEqual(a.holder.data.creatures, before) and pendingEmpty(ctx, a),
		"replay (entry removed): no change, dropped from pending"
	)
	pcall(function()
		ctx.store:SetAsync(id1, {
			id = id1,
			at = os.time(),
			state = "committed",
			a = {
				userId = a.userId,
				partner = b.userId,
				gave = { a.uid },
				got = { [b.uid] = fakeCreature() },
				applied = false,
			},
			b = {
				userId = b.userId,
				partner = a.userId,
				gave = { b.uid },
				got = { [a.uid] = fakeCreature() },
				applied = true,
			},
		})
	end)
	TradeStore.addPending(ctx.store, a.userId, id1)
	local r2 = reload(ctx, a)
	check(
		log,
		"trade",
		r2 ~= nil
			and r2.applied == 1
			and deepEqual(a.holder.data.creatures, before)
			and #a.holder.data.tradeRecords == 1,
		"replay (journal not marked): applySide is a no-op on the profile"
	)
	check(log, "trade", journalFinished(ctx, id1) and pendingEmpty(ctx, a), "replay: journal re-marked + removed")
	local okDirect = TradeRules.applySide(a.holder.data, id1, { b.uid }, {}, b.userId, os.time())
	check(
		log,
		"trade",
		okDirect and deepEqual(a.holder.data.creatures, before),
		"replay: applySide with an applied id changes nothing"
	)

	-- 3. crash after the promote, before any save: recovery applies on both
	local c, d = tradeSide(ctx, 3), tradeSide(ctx, 4)
	local id2 = newTradeId(ctx)
	local args2 = commitArgs(ctx, id2, c, d)
	args2.stopAfter = "pending"
	TradeStore.commit(ctx.store, args2)
	check(
		log,
		"trade",
		c.holder.data.creatures[c.uid] ~= nil and d.holder.data.creatures[d.uid] ~= nil,
		"crash: nothing applied before the crash"
	)
	local rc, rd = reload(ctx, c), reload(ctx, d)
	check(log, "trade", rc ~= nil and rd ~= nil and rc.applied == 1 and rd.applied == 1, "crash: recovery ran on both")
	check(log, "trade", swapped(c, d), "crash: creatures swapped after recovery, each exactly once")
	check(log, "trade", storedEqualsMemory(ctx, c) and storedEqualsMemory(ctx, d), "crash: recovered profiles saved")
	check(
		log,
		"trade",
		journalFinished(ctx, id2) and pendingEmpty(ctx, c) and pendingEmpty(ctx, d),
		"crash: journal finished, pending empty"
	)

	-- 3b. crash (or a player rejoined elsewhere) while the entry is still prepared: recovery cancels
	-- it, nothing moves, and the in-flight commit can no longer promote it
	local p1, p2 = tradeSide(ctx, 14), tradeSide(ctx, 15)
	local idP = newTradeId(ctx)
	local argsP = commitArgs(ctx, idP, p1, p2)
	argsP.stopAfter = "prepared"
	TradeStore.commit(ctx.store, argsP)
	local rp = reload(ctx, p1)
	check(
		log,
		"trade",
		rp ~= nil and rp.applied == 0 and p1.holder.data.creatures[p1.uid] ~= nil and pendingEmpty(ctx, p1),
		"prepared: recovery applies nothing, pending dropped"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, idP) and not TradeStore.promote(ctx.store, idP),
		"prepared: entry cancelled + removed, a late promote fails"
	)
	reload(ctx, p2)
	check(
		log,
		"trade",
		p2.holder.data.creatures[p2.uid] ~= nil and owners(p1.uid, p1, p2) == 1 and pendingEmpty(ctx, p2),
		"prepared: partner unchanged too"
	)

	-- 4. A saved, B not: B recovers
	local e, f = tradeSide(ctx, 5), tradeSide(ctx, 6)
	local id3 = newTradeId(ctx)
	local args3 = commitArgs(ctx, id3, e, f)
	args3.stopAfter = "saveA"
	TradeStore.commit(ctx.store, args3)
	local storedF = readRaw(ctx.store, f.key)
	check(
		log,
		"trade",
		storedEqualsMemory(ctx, e) and storedF ~= nil and storedF.creatures[f.uid] ~= nil,
		"half: A saved with the trade, B's stored profile still old"
	)
	local rf = reload(ctx, f)
	check(
		log,
		"trade",
		rf ~= nil and rf.applied == 1 and swapped(e, f),
		"half: B recovered, each creature exactly once"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, id3) and pendingEmpty(ctx, e) and pendingEmpty(ctx, f),
		"half: journal finished, pending empty"
	)

	-- 5. corrupt pending lists
	local g = tradeSide(ctx, 7)
	pcall(function()
		ctx.store:SetAsync(TradeJournal.pendingKey(g.userId), "junk")
	end)
	local okG, rg = pcall(reload, ctx, g)
	local okGList, gList = TradeStore.readPending(ctx.store, g.userId)
	check(
		log,
		"trade",
		okG and rg ~= nil and not rg.incomplete and okGList and #gList == 0,
		"corrupt: string pending list repaired, load ok"
	)
	local h, i = tradeSide(ctx, 8), tradeSide(ctx, 9)
	local id4 = newTradeId(ctx)
	local args4 = commitArgs(ctx, id4, h, i)
	args4.stopAfter = "pending"
	TradeStore.commit(ctx.store, args4)
	pcall(function()
		ctx.store:SetAsync(
			TradeJournal.pendingKey(h.userId),
			{ 1, {}, "missing-" .. id4, id4, id4, string.rep("x", 99) } :: { any }
		)
	end)
	local okH, rh = pcall(reload, ctx, h)
	check(
		log,
		"trade",
		okH and rh ~= nil and rh.applied == 1 and h.holder.data.creatures[i.uid] ~= nil and pendingEmpty(ctx, h),
		"corrupt: junk ids dropped, the valid one applied once"
	)
	reload(ctx, i)
	check(log, "trade", swapped(h, i), "corrupt: partner recovered too, each creature exactly once")

	-- 6. a player left before anything was written: refused, nothing written
	local j, k = tradeSide(ctx, 10), tradeSide(ctx, 11)
	local id5 = newTradeId(ctx)
	local args5 = commitArgs(ctx, id5, j, k)
	args5.beforeApply = function(): string?
		return "left"
	end
	local okCancel, why = TradeStore.commit(ctx.store, args5)
	check(
		log,
		"trade",
		not okCancel
			and why == "left"
			and j.holder.data.creatures[j.uid] ~= nil
			and k.holder.data.creatures[k.uid] ~= nil,
		"pre-check: refused, profiles untouched"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, id5) and pendingEmpty(ctx, j) and pendingEmpty(ctx, k),
		"pre-check: no journal entry or pending written"
	)
	-- 6b. left during the store writes: the committed entry is cancelled and removed
	local id5b = newTradeId(ctx)
	local args5b = commitArgs(ctx, id5b, j, k)
	local calls5b = 0
	args5b.beforeApply = function(): string?
		calls5b += 1
		return if calls5b >= 2 then "left" else nil
	end
	local okCancelB, whyB = TradeStore.commit(ctx.store, args5b)
	check(
		log,
		"trade",
		not okCancelB
			and whyB == "left"
			and j.holder.data.creatures[j.uid] ~= nil
			and k.holder.data.creatures[k.uid] ~= nil,
		"cancel: refused after the writes, profiles untouched"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, id5b) and pendingEmpty(ctx, j) and pendingEmpty(ctx, k),
		"cancel: journal cancelled + removed, pending empty"
	)
	local rj = reload(ctx, j)
	check(log, "trade", rj ~= nil and j.holder.data.creatures[j.uid] ~= nil, "cancel: reload applies nothing")

	-- 7. gift (giveB = {}) counts against the sender's daily limit
	local l, m = tradeSide(ctx, 12), tradeSide(ctx, 13)
	local id6 = newTradeId(ctx)
	local args6 = commitArgs(ctx, id6, l, m)
	args6.giveB = {}
	args6.gift = true
	local okGift = TradeStore.commit(ctx.store, args6)
	check(
		log,
		"trade",
		okGift
			and l.holder.data.creatures[l.uid] == nil
			and m.holder.data.creatures[l.uid] ~= nil
			and m.holder.data.creatures[m.uid] ~= nil
			and l.holder.data.trade.giftsSent == 1,
		"gift: creature moved, receiver keeps theirs, sender's gift count 1"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, id6) and storedEqualsMemory(ctx, l) and storedEqualsMemory(ctx, m),
		"gift: journal finished, both saved"
	)

	-- 8. one-sided trade: refused before any write (must be a gift)
	local n1, n2 = tradeSide(ctx, 16), tradeSide(ctx, 17)
	local id7 = newTradeId(ctx)
	local args7 = commitArgs(ctx, id7, n1, n2)
	args7.giveB = {}
	local okOne, whyOne = TradeStore.commit(ctx.store, args7)
	check(
		log,
		"trade",
		not okOne and whyOne == "empty_side" and journalFinished(ctx, id7) and n1.holder.data.creatures[n1.uid] ~= nil,
		"one-sided trade refused, nothing written"
	)

	-- 9. "stands": the last check fails, but a recovery elsewhere already claimed B's side, so the
	-- cancel can't land and the gift goes through here (gift count + afterApply too)
	local s1, s2 = tradeSide(ctx, 18), tradeSide(ctx, 19)
	local id8 = newTradeId(ctx)
	local args8 = commitArgs(ctx, id8, s1, s2)
	args8.giveB = {}
	args8.gift = true
	local calls8, afterCalls = 0, 0
	args8.beforeApply = function(): string?
		calls8 += 1
		if calls8 >= 2 then
			TradeStore.claim(ctx.store, id8, s2.userId)
			return "changed"
		end
		return nil
	end
	args8.afterApply = function()
		afterCalls += 1
	end
	local okStands, whyStands = TradeStore.commit(ctx.store, args8)
	check(
		log,
		"trade",
		okStands
			and whyStands == "stands"
			and s1.holder.data.creatures[s1.uid] == nil
			and s2.holder.data.creatures[s1.uid] ~= nil
			and owners(s1.uid, s1, s2) == 1,
		"stands: trade went through, the creature exists exactly once"
	)
	check(
		log,
		"trade",
		s1.holder.data.trade.giftsSent == 1 and afterCalls == 1,
		"stands: gift counted for the sender, afterApply ran"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, id8)
			and pendingEmpty(ctx, s1)
			and pendingEmpty(ctx, s2)
			and storedEqualsMemory(ctx, s1)
			and storedEqualsMemory(ctx, s2),
		"stands: both saved, journal finished"
	)

	-- 10. recovery refusal: the giver no longer holds the creature -> side failed, nothing invented
	local u1, u2 = tradeSide(ctx, 20), tradeSide(ctx, 21)
	local id9 = newTradeId(ctx)
	local args9 = commitArgs(ctx, id9, u1, u2)
	args9.stopAfter = "pending"
	TradeStore.commit(ctx.store, args9)
	local broken = Types.deepCopy(u1.holder.data)
	broken.creatures[u1.uid] = nil
	ctx.int.write(ctx.store, SERVER_A, u1.key, broken, true, os.time())
	local ru = reload(ctx, u1)
	local okU, entryU = TradeStore.readEntry(ctx.store, id9)
	local okF, failedU = TradeStore.readFailed(ctx.store, u1.userId)
	check(
		log,
		"trade",
		ru ~= nil and ru.failed == 1 and ru.applied == 0 and not ru.incomplete,
		"refusal: recovery refused the side, load still ok"
	)
	check(
		log,
		"trade",
		u1.holder.data.creatures[u2.uid] == nil and u1.holder.data.creatures[u1.uid] == nil,
		"refusal: nothing invented"
	)
	check(
		log,
		"trade",
		okU
			and entryU ~= nil
			and entryU.a.failed == "unknown_creature"
			and okF
			and #failedU == 1
			and failedU[1].id == id9
			and pendingEmpty(ctx, u1),
		"refusal: side marked failed, listed in failed_<userId>, dropped from pending"
	)

	-- 11. recovery save failure (the write landed but reported failure): load refused, ids stay
	-- pending, the next load replays as a no-op
	local v1, v2 = tradeSide(ctx, 22), tradeSide(ctx, 23)
	local id10 = newTradeId(ctx)
	local args10 = commitArgs(ctx, id10, v1, v2)
	args10.stopAfter = "pending"
	TradeStore.commit(ctx.store, args10)
	local rv = reload(ctx, v1, nil, function(): boolean
		saveFn(ctx, v1)()
		return false
	end)
	check(
		log,
		"trade",
		rv ~= nil and rv.incomplete and pendingHas(ctx, v1, id10),
		"save failure: load refused, id stays pending"
	)
	local rv2 = reload(ctx, v1)
	check(
		log,
		"trade",
		rv2 ~= nil
			and not rv2.incomplete
			and v1.holder.data.creatures[v2.uid] ~= nil
			and #v1.holder.data.tradeRecords == 1
			and pendingEmpty(ctx, v1),
		"save failure: replay is a no-op on the saved profile, pending cleared"
	)
	reload(ctx, v2)
	check(log, "trade", swapped(v1, v2) and journalFinished(ctx, id10), "save failure: partner recovered, finished")

	-- 12. unreadable pending list: load refused, profile untouched (DataRetry backs off ~7 s)
	local w1, w2 = tradeSide(ctx, 24), tradeSide(ctx, 25)
	local id11 = newTradeId(ctx)
	local args11 = commitArgs(ctx, id11, w1, w2)
	args11.stopAfter = "pending"
	TradeStore.commit(ctx.store, args11)
	local rw = reload(ctx, w1, failingStore(ctx, "pending_"))
	check(
		log,
		"trade",
		rw ~= nil and rw.incomplete and w1.holder.data.creatures[w2.uid] == nil and pendingHas(ctx, w1, id11),
		"unreadable pending: load refused, nothing applied, id kept"
	)
	reload(ctx, w1)
	reload(ctx, w2)
	check(log, "trade", swapped(w1, w2) and journalFinished(ctx, id11), "unreadable pending: next load recovers")

	-- 13. full pending list: refused, nothing evicted, nothing moves
	local x1, x2 = tradeSide(ctx, 26), tradeSide(ctx, 27)
	local fullList: { string } = {}
	for n = 1, TradeJournal.MAX_PENDING do
		fullList[n] = "stress-full-" .. n
	end
	pcall(function()
		ctx.store:SetAsync(TradeJournal.pendingKey(x1.userId), fullList)
	end)
	local id12 = newTradeId(ctx)
	local okFull, whyFull = TradeStore.commit(ctx.store, commitArgs(ctx, id12, x1, x2))
	local okXL, xList = TradeStore.readPending(ctx.store, x1.userId)
	check(
		log,
		"trade",
		not okFull
			and whyFull == "pending_full"
			and okXL
			and #xList == TradeJournal.MAX_PENDING
			and xList[1] == "stress-full-1"
			and journalFinished(ctx, id12)
			and x1.holder.data.creatures[x1.uid] ~= nil,
		"full pending: refused, nothing evicted, entry cancelled + removed"
	)

	-- 14. an error in the last checks (after the promote, before the apply): a refusal, the committed
	-- entry is cancelled + removed, and a rejoin applies nothing
	local t1, t2 = tradeSide(ctx, 28), tradeSide(ctx, 29)
	local id13 = newTradeId(ctx)
	local args13 = commitArgs(ctx, id13, t1, t2)
	local calls13 = 0
	args13.beforeApply = function(): string?
		calls13 += 1
		if calls13 >= 2 then
			error("stress: simulated error before the apply")
		end
		return nil
	end
	local okThrowBefore, whyThrowBefore = TradeStore.commit(ctx.store, args13)
	check(
		log,
		"trade",
		not okThrowBefore
			and whyThrowBefore == "error"
			and t1.holder.data.creatures[t1.uid] ~= nil
			and t2.holder.data.creatures[t2.uid] ~= nil,
		"throw before apply: refused (error), profiles untouched"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, id13) and pendingEmpty(ctx, t1) and pendingEmpty(ctx, t2),
		"throw before apply: journal cancelled + removed, pending empty"
	)
	local rt1 = reload(ctx, t1)
	check(
		log,
		"trade",
		rt1 ~= nil and not rt1.incomplete and t1.holder.data.creatures[t1.uid] ~= nil,
		"throw before apply: rejoin applies nothing"
	)

	-- 15. an error after the apply (afterApply throws): the trade stands, reported as done, saved
	local t3, t4 = tradeSide(ctx, 30), tradeSide(ctx, 31)
	local id14 = newTradeId(ctx)
	local args14 = commitArgs(ctx, id14, t3, t4)
	args14.afterApply = function()
		error("stress: simulated error after the apply")
	end
	local okThrowAfter, whyThrowAfter = TradeStore.commit(ctx.store, args14)
	check(
		log,
		"trade",
		okThrowAfter and whyThrowAfter == nil and swapped(t3, t4),
		"throw after apply: reported done, each creature exactly once"
	)
	check(
		log,
		"trade",
		journalFinished(ctx, id14) and storedEqualsMemory(ctx, t3) and storedEqualsMemory(ctx, t4),
		"throw after apply: both saved, journal finished"
	)

	-- 15b. B's in-memory apply throws after A applied: the trade stands, only A is saved + marked,
	-- B stays pending and recovery applies it at B's next join (nothing lost, nothing duplicated)
	local t7, t8 = tradeSide(ctx, 34), tradeSide(ctx, 35)
	local id16 = newTradeId(ctx)
	local args16 = commitArgs(ctx, id16, t7, t8)
	args16.stopAfter = "applyFailB"
	local notApplied16: { string } = {}
	args16.onNotApplied = function(key: string)
		table.insert(notApplied16, key)
	end
	local okFailB = TradeStore.commit(ctx.store, args16)
	-- review L2: TradeService kicks that player on this callback, so recovery runs before they can
	-- sell or trade what they gave
	check(
		log,
		"trade",
		#notApplied16 == 1 and notApplied16[1] == "b",
		"apply error on B: onNotApplied called for B only"
	)
	check(
		log,
		"trade",
		okFailB
			and t7.holder.data.creatures[t8.uid] ~= nil
			and t8.holder.data.creatures[t8.uid] ~= nil
			and storedEqualsMemory(ctx, t7)
			and pendingEmpty(ctx, t7)
			and pendingHas(ctx, t8, id16),
		"apply error on B: stands, A saved + finished, B left pending"
	)
	local rt8 = reload(ctx, t8)
	check(
		log,
		"trade",
		rt8 ~= nil and rt8.applied == 1 and swapped(t7, t8) and journalFinished(ctx, id16),
		"apply error on B: B recovered at rejoin, each creature exactly once"
	)

	-- 15c. review L1: a recovery read the entry as prepared, then the commit's promote landed. Its
	-- cancel must leave the committed entry alone ("kept"); the trade is then claimed + applied, so
	-- each creature still exists exactly once
	local t9, t10 = tradeSide(ctx, 36), tradeSide(ctx, 37)
	local id17 = newTradeId(ctx)
	local args17 = commitArgs(ctx, id17, t9, t10)
	args17.stopAfter = "pending" -- promoted, nothing applied yet
	TradeStore.commit(ctx.store, args17)
	local okRead17, entry17 = TradeStore.readEntry(ctx.store, id17)
	check(
		log,
		"trade",
		TradeStore.cancelPrepared(ctx.store, id17) == "kept"
			and okRead17
			and typeof(entry17) == "table"
			and entry17.state == "committed",
		"L1: recovery's cancel leaves a committed entry alone"
	)
	local okAfter17, after17 = TradeStore.readEntry(ctx.store, id17)
	check(
		log,
		"trade",
		okAfter17 and typeof(after17) == "table" and after17.state == "committed",
		"L1: entry still committed after the prepared-only cancel"
	)
	local r9, r10 = reload(ctx, t9), reload(ctx, t10)
	check(
		log,
		"trade",
		r9 ~= nil and r10 ~= nil and r9.applied == 1 and r10.applied == 1 and swapped(t9, t10),
		"L1: committed entry recovered on both, each creature exactly once"
	)
	-- a mark against an entry that is no longer committed (cancelled + removed in 3b) reports it
	check(
		log,
		"trade",
		TradeStore.markSide(ctx.store, idP, p1.userId, "applied") == "not_committed",
		"L1: markSide on a cancelled / removed entry is not_committed"
	)

	-- 16. a throwing push (TradeService's notify step) and a throwing commit: `committing` always
	-- clears and the activity always ends
	local t5, t6 = tradeSide(ctx, 32), tradeSide(ctx, 33)
	local id15 = newTradeId(ctx)
	local act15 = { committing = false }
	local finished15: { any } = {}
	local quiet = function(_msg: string) end
	local okPush = TradeCommitRun.run(act15, {
		notify = function()
			error("stress: simulated push error")
		end,
		commit = function(): (boolean, string?)
			return TradeStore.commit(ctx.store, commitArgs(ctx, id15, t5, t6))
		end,
		finish = function(okDone: boolean, reasonDone: string?)
			finished15 = { okDone, reasonDone, act15.committing }
		end,
		log = quiet,
	})
	check(
		log,
		"trade",
		okPush and finished15[1] == true and finished15[3] == false and not act15.committing and swapped(t5, t6),
		"throwing push: trade done, committing cleared before the close"
	)
	local act16 = { committing = false }
	local finished16: { any } = {}
	local okErr, whyErr = TradeCommitRun.run(act16, {
		notify = function() end,
		commit = function(): (boolean, string?)
			error("stress: simulated commit error")
		end,
		finish = function(okDone: boolean, reasonDone: string?)
			finished16 = { okDone, reasonDone }
		end,
		log = quiet,
	})
	check(
		log,
		"trade",
		not okErr and whyErr == "failed" and finished16[1] == false and not act16.committing,
		"throwing commit: failed, committing cleared, activity closed"
	)

	-- 17. dupe scenarios (#669) through the real store: the same uid offered in a second trade, a
	-- full receiver (cap includes the kept expansion storage) and a stage-3 creature with modifiers
	local d1, d2, d3 = tradeSide(ctx, 40), tradeSide(ctx, 41), tradeSide(ctx, 42)
	local rare = { id = "StressWisp", stage = 3, caughtAt = 7, modifiers = { "Shiny", "Golden" }, size = "Giant" }
	d1.holder.data.creatures[d1.uid] = Types.deepCopy(rare)
	local rareBefore = Types.deepCopy(rare)
	local idD1 = newTradeId(ctx)
	local okD1 = TradeStore.commit(ctx.store, commitArgs(ctx, idD1, d1, d2))
	check(log, "trade", okD1 and swapped(d1, d2), "dupe 1: first trade of the uid commits")
	check(
		log,
		"trade",
		deepEqual(d2.holder.data.creatures[d1.uid], rareBefore),
		"dupe 6: stage-3 creature arrives with stage, size and modifiers unchanged"
	)
	local idD2 = newTradeId(ctx)
	local d3Before = Types.deepCopy(d3.holder.data)
	local okD2, whyD2 = TradeStore.commit(ctx.store, {
		tradeId = idD2,
		a = partyOf(ctx, d1),
		b = partyOf(ctx, d3),
		giveA = { d1.uid }, -- d1 no longer owns it
		giveB = { d3.uid },
		gift = false,
		now = os.time(),
	})
	check(
		log,
		"trade",
		not okD2
			and whyD2 == "unknown_creature"
			and owners(d1.uid, d1, d3) == 0
			and deepEqual(d3.holder.data, d3Before)
			and journalFinished(ctx, idD2),
		"dupe 1: a second trade of the same uid is refused (unknown_creature), nothing written, nothing duplicated"
	)
	-- receiver at exactly full storage (kept Sky Garden storage included)
	local full, giver = tradeSide(ctx, 43), tradeSide(ctx, 44)
	full.holder.data.base.expansions = { SkyGarden = true }
	full.holder.data.base.skyGardenStorageKept = 5
	local cap = EconomyRules.storageCap(full.holder.data)
	for n = 1, cap - 1 do
		full.holder.data.creatures["stress-fill-" .. n] = fakeCreature()
	end
	local fullBefore, giverBefore = Types.deepCopy(full.holder.data), Types.deepCopy(giver.holder.data)
	local idF = newTradeId(ctx)
	local okFullGift, whyFullGift = TradeStore.commit(ctx.store, {
		tradeId = idF,
		a = partyOf(ctx, giver),
		b = partyOf(ctx, full),
		giveA = { giver.uid },
		giveB = {},
		gift = true,
		now = os.time(),
	})
	check(
		log,
		"trade",
		not okFullGift
			and whyFullGift == "storage_full"
			and deepEqual(full.holder.data, fullBefore)
			and deepEqual(giver.holder.data, giverBefore)
			and journalFinished(ctx, idF),
		"dupe 5: gift to a full receiver refused (storage_full), both sides unchanged"
	)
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
	trade = trade,
	retention = retention,
	achievements = achievements,
	quests = quests,
}
local ORDER = {
	"rapid",
	"rejoin",
	"lock",
	"shutdown",
	"corrupt",
	"trade",
	"retention",
	"achievements",
	"quests",
	"midrun",
	"timers",
}
local SKIPPED: { [string]: string } = {
	midrun = "ExpeditionService.finalize needs a live Player + profile; test by hand: launch, catch, leave (see #268)",
	timers = "lab / brewery / research timers run on os.time in live profiles (their stored shape is covered by "
		.. "'corrupt'); test by hand: start a job, leave, rejoin after it ends, claim",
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
