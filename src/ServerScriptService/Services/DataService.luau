--!strict
-- DataService: the ONLY module that touches player DataStores.
-- Gameplay reads/writes the in-memory profile via DataService.get / DataService.set.
--
-- Safety (plan/01_ARCHITECTURE.md §5, roblox-datastores skill):
--  * UpdateAsync everywhere (never Get+Set), retries with exponential backoff.
--  * Session lock: { job, time } written on load; another server's fresh lock blocks
--    loading (player is kicked with a friendly message instead of risking dupes).
--  * Saves abort if our lock was taken over (never overwrite another server's data).
--  * Autosave (staggered), save on leave, save all on BindToClose.
--  * Schema version + migrations + reconcile (fills new default fields).
--  * A failed load NEVER falls back to a fresh profile; the player is kicked.
--  * Trade journal recovery (#306, TradeStore.recover) runs on load BEFORE Loaded fires and before
--    the profile is visible to DataService.get, so a player can't act on a half-applied trade. An
--    incomplete recovery (journal unreadable, save failed) refuses the load like a failed load.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Types = require(Shared.Types)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local Balance = require(Shared.Config.Balance)
local PotionRules = require(Shared.PotionRules)
local DataRetry = require(script.Parent.DataRetry)
local StationRules = require(Shared.StationRules)
local ProgressDataRules = require(Shared.ProgressDataRules)
local ExpansionRules = require(Shared.ExpansionRules)
local ProgressEvents = require(script.Parent.ProgressEvents)

local IS_STUDIO = RunService:IsStudio()
local STORE_NAME = if IS_STUDIO then "PlayerData_v1_studio" else "PlayerData_v1"
local CURRENT_VERSION = 1
local AUTOSAVE = Balance.data.autosaveSeconds
local LOCK_STALE_SECONDS = AUTOSAVE * 2 + 30
local LOCK_RETRIES = 5
local LOCK_RETRY_WAIT = 3

-- JobId is "" in Studio; use a random id so locks still work there
local SERVER_ID = if game.JobId ~= "" then game.JobId else ("studio-" .. HttpService:GenerateGUID(false))

local MIGRATIONS: { [number]: (any) -> any } = {
	-- [1] = function(data) ... return data end, -- v1 -> v2
}

type Profile = {
	data: Types.PlayerData,
	key: string,
	loadedAt: number,
	released: boolean,
	saving: boolean,
	nextSave: number,
}

local DataService = {}
DataService.Loaded = Signal.new() -- (player, data)
DataService.Releasing = Signal.new() -- (player, data) fired just before the final save
DataService.Changed = Signal.new() -- (player, key) fired by DataService.changed (#306 trade resets)

local profiles: { [Player]: Profile } = {}
local loading: { [Player]: boolean } = {} -- a load is in progress (never load a player twice)
local store: DataStore? = nil

----------------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------------
local function keyFor(userId: number): string
	return "u_" .. tostring(userId)
end

local withRetry = DataRetry.withRetry

local function migrate(data: any): any
	if typeof(data.version) ~= "number" then
		data.version = 1
	end
	while data.version < CURRENT_VERSION do
		local step = MIGRATIONS[data.version]
		if not step then
			error("missing migration from v" .. data.version)
		end
		data = step(data)
		data.version += 1
	end
	return data
end

-- Repair a loaded profile so every system can trust its shape: default fields, wrong-typed
-- scalars, then per-system normalizers. Runs before Loaded fires (audit M1/M2, #276).
local function sanitize(data: any)
	Types.reconcile(data, Types.DEFAULT_PROFILE)
	PotionRules.normalizeInPlace(data.potions)
	StationRules.backfillModifiers(data) -- additive: owned creatures' modifiers join the history (#421)
	ProgressDataRules.normalize(data) -- Stage 10 progress fields (#463)
	ExpansionRules.raiseBaseSlots(data) -- start boost slots 2 -> 3 (2026-12-04), only ever raises
end

-- strip server-only fields before sending to the client
local function clientView(data: any): any
	local copy = table.clone(data)
	copy.purchases = nil
	return copy
end

----------------------------------------------------------------------------
-- load
----------------------------------------------------------------------------
type LoadResult = "ok" | "locked" | "error"

local function tryLoad(st: DataStore, serverId: string, key: string): (LoadResult, any)
	local lockedElsewhere = false
	local loaded: any = nil
	local ok, err = withRetry(4, "load " .. key, function()
		lockedElsewhere = false
		loaded = nil
		st:UpdateAsync(key, function(old: any)
			local now = os.time()
			if old ~= nil then
				local lock = old.lock
				-- Studio only (separate store): a lock left by an earlier Studio playtest is
				-- never live, because stopping a playtest can cut the final save short.
				local studioLeftover = IS_STUDIO
					and typeof(lock) == "table"
					and typeof(lock.job) == "string"
					and string.sub(lock.job, 1, 7) == "studio-"
				if
					typeof(lock) == "table"
					and lock.job ~= serverId
					and not studioLeftover
					and now - (lock.time or 0) < LOCK_STALE_SECONDS
				then
					lockedElsewhere = true
					return nil -- abort write
				end
			else
				old = Types.deepCopy(Types.DEFAULT_PROFILE)
				old.coins = Balance.economy.startingCoins
			end
			local data = migrate(old)
			sanitize(data)
			data.lock = { job = serverId, time = now }
			loaded = data
			return data
		end)
		return nil
	end)
	if not ok then
		return "error", err
	end
	if lockedElsewhere then
		return "locked", nil
	end
	return "ok", loaded
end

local writeProfile: (DataStore, string, string, any, boolean, number) -> "ok" | "stolen" | "error"

-- Clears our lock on the stored profile without writing `data` (a load that is refused or abandoned).
local function releaseLock(st: DataStore, key: string)
	withRetry(3, "release " .. key, function()
		st:UpdateAsync(key, function(old: any)
			if old and typeof(old.lock) == "table" and old.lock.job == SERVER_ID then
				old.lock = nil
				return old
			end
			return nil
		end)
		return nil
	end)
end

-- Applies committed trades still pending for this user (TradeStore journal). Saves the profile itself
-- (keeping our lock) when something changed. Returns false when recovery is incomplete (journal store
-- unavailable, a pending list or entry unreadable, a failed save, or an error, including one while
-- requiring the trade modules): the load must then be refused so nobody plays with an item a pending
-- trade may still move. TradeStore is required here, inside the pcall, so a broken trade module can
-- never stop DataService itself from loading or saving the players already in.
local function recoverTrades(player: Player, st: DataStore, key: string, data: any): boolean
	local ok, result = pcall(function(): boolean
		local TradeStore = require(script.Parent.TradeStore) :: any
		local journal = TradeStore.live()
		if not journal then
			warn(`[DataService] trade journal unavailable for {player.Name}; load refused`)
			return false
		end
		local report = TradeStore.recover(journal, player.UserId, data, function(): boolean
			return writeProfile(st, SERVER_ID, key, data, false, os.time()) == "ok"
		end, os.time())
		if report.applied + report.failed + report.kept + report.dropped > 0 or report.incomplete then
			print(
				string.format(
					"[DataService] trade recovery for %s: %d applied, %d failed, %d kept, %d dropped%s",
					player.Name,
					report.applied,
					report.failed,
					report.kept,
					report.dropped,
					if report.incomplete then " (incomplete)" else ""
				)
			)
		end
		return not report.incomplete
	end)
	if not ok then
		warn(`[DataService] trade recovery errored for {player.Name}: {result}`)
		return false
	end
	return result
end

local function loadPlayer(player: Player)
	if not store then
		player:Kick("Saving is unavailable right now. Please rejoin in a moment.")
		return
	end
	local key = keyFor(player.UserId)
	local result, data
	for attempt = 1, LOCK_RETRIES do
		result, data = tryLoad(store :: DataStore, SERVER_ID, key)
		if result ~= "locked" then
			break
		end
		-- another server may be finishing its final save; give it time
		if attempt < LOCK_RETRIES then
			task.wait(LOCK_RETRY_WAIT)
		end
		if not player.Parent then
			return
		end
	end
	if not player.Parent then
		-- left while loading: release the lock we may have taken
		if result == "ok" then
			pcall(function()
				(store :: DataStore):UpdateAsync(key, function(old: any)
					if old and old.lock and old.lock.job == SERVER_ID then
						old.lock = nil
						return old
					end
					return nil
				end)
			end)
		end
		return
	end
	if result == "locked" then
		player:Kick("Your progress is still being saved on another server. Please rejoin in a few seconds.")
		return
	elseif result == "error" then
		player:Kick("Your data couldn't be loaded (Roblox servers may be busy). Please rejoin.")
		return
	end

	data.lock = nil -- lock lives only in the stored copy
	if not recoverTrades(player, store :: DataStore, key, data) then
		-- treated like a failed load: the stored profile stays as recovery left it, pending ids retry
		releaseLock(store :: DataStore, key)
		if player.Parent then
			player:Kick("Your data couldn't be loaded (Roblox servers may be busy). Please rejoin.")
		end
		return
	end
	if not player.Parent then
		-- left during recovery: save what we have and release the lock
		pcall(writeProfile, store :: DataStore, SERVER_ID, key, data, true, os.time())
		return
	end
	-- random first offset staggers autosaves across players
	profiles[player] = {
		data = data,
		key = key,
		loadedAt = os.time(),
		released = false,
		saving = false,
		nextSave = os.clock() + AUTOSAVE * (0.5 + math.random() * 0.5),
	}
	Net.fire(player, "DataSnapshot", clientView(data))
	DataService.Loaded:Fire(player, data)
end

local function onPlayerAdded(player: Player)
	if loading[player] or profiles[player] then
		return -- PlayerAdded and the init sweep can both see the same player
	end
	loading[player] = true
	local okLoad, errLoad = pcall(function(): string?
		loadPlayer(player)
		return nil
	end)
	loading[player] = nil
	if not okLoad then
		warn(`[DataService] loadPlayer failed for {player.Name}: {errLoad}`)
	end
end

----------------------------------------------------------------------------
-- save
----------------------------------------------------------------------------
-- One UpdateAsync write of a profile (retries inside). "stolen" = another server holds the lock
-- and nothing was written. Takes the store and server id so the Studio stress runner can use a
-- separate store and fake servers (see DataService.Internal); live code passes its own.
function writeProfile(
	st: DataStore,
	serverId: string,
	key: string,
	data: any,
	release: boolean,
	now: number
): "ok" | "stolen" | "error"
	local stolen = false
	local ok = withRetry(if release then 5 else 3, "save " .. key, function()
		stolen = false
		st:UpdateAsync(key, function(old: any)
			if old and typeof(old.lock) == "table" and old.lock.job ~= serverId then
				stolen = true
				return nil -- someone else owns this profile now; don't overwrite
			end
			local out = Types.deepCopy(data) :: any
			out.lock = if release then nil else { job = serverId, time = now }
			return out
		end)
		return nil
	end)
	if stolen then
		return "stolen"
	end
	return if ok then "ok" else "error"
end

-- release = true clears the lock (player leaving / server closing)
local function save(player: Player, release: boolean): boolean
	local profile = profiles[player]
	if not profile or profile.released or not store then
		return false
	end
	-- wait for an in-flight save so we never interleave writes
	local waited = 0
	while profile.saving and waited < 30 do
		task.wait(0.25)
		waited += 0.25
	end
	if profile.released then
		return false
	end
	profile.saving = true
	if release then
		profile.released = true
	end

	local now = os.time()
	profile.data.lastOnline = now
	local stats = profile.data.stats
	stats.playTime = (stats.playTime or 0) + (now - profile.loadedAt)
	profile.loadedAt = now

	local result = writeProfile(store :: DataStore, SERVER_ID, profile.key, profile.data, release, now)
	local ok = result ~= "error"
	local stolen = result == "stolen"
	profile.saving = false
	if stolen then
		warn("[DataService] lock for " .. profile.key .. " is held by another server; save skipped")
		profile.released = true
		if player.Parent then
			player:Kick("You joined from another server. Please rejoin.")
		end
		return false
	end
	return ok
end

local function onPlayerRemoving(player: Player)
	local profile = profiles[player]
	if not profile then
		return
	end
	DataService.Releasing:Fire(player, profile.data)
	save(player, true)
	profiles[player] = nil
end

----------------------------------------------------------------------------
-- public API
----------------------------------------------------------------------------
function DataService.get(player: Player): Types.PlayerData?
	local p = profiles[player]
	return if p and not p.released then p.data else nil
end

-- yields until the player's data is loaded (or they leave). Returns nil if they left.
function DataService.waitFor(player: Player, timeout: number?): Types.PlayerData?
	local start = os.clock()
	while player.Parent and not profiles[player] do
		if timeout and os.clock() - start > timeout then
			return nil
		end
		task.wait(0.1)
	end
	return DataService.get(player)
end

-- Tell the client a top-level key changed (call after mutating data[key]).
function DataService.changed(player: Player, key: string)
	local data = DataService.get(player)
	if not data or key == "purchases" then
		return
	end
	Net.fire(player, "DataChanged", key, (data :: any)[key])
	DataService.Changed:Fire(player, key)
end

-- Convenience: set a top-level key and replicate it.
function DataService.set(player: Player, key: string, value: any)
	local data = DataService.get(player)
	if not data then
		return
	end
	(data :: any)[key] = value
	DataService.changed(player, key)
end

-- Add coins (negative to spend). Returns false if it would go below zero.
function DataService.addCoins(player: Player, amount: number): boolean
	local data = DataService.get(player)
	if not data or amount ~= amount or math.abs(amount) == math.huge then
		return false
	end
	if data.coins + amount < 0 then
		return false
	end
	data.coins += amount
	if amount > 0 then
		data.stats.coinsEarned = (data.stats.coinsEarned or 0) + amount
	end
	DataService.changed(player, "coins")
	DataService.changed(player, "stats")
	if amount > 0 then
		ProgressEvents.fire(player, "coinsEarned", amount, { coins = amount })
	end
	return true
end

-- Coins BOUGHT with Robux (Coin Packs, #639): added like addCoins but never counted as earned: no
-- stats.coinsEarned, no coinsEarned event, so nothing on the Richest board or coin achievements.
function DataService.addPurchasedCoins(player: Player, amount: number): boolean
	local data = DataService.get(player)
	if not data or amount ~= amount or amount <= 0 or amount == math.huge then
		return false
	end
	data.coins += math.floor(amount)
	DataService.changed(player, "coins")
	return true
end

-- Debug/QA only: replace the profile with a fresh default (keeps the lock owner). Keeps `passes` and
-- the receipt journal: a receipt retried after a reset must not grant twice (plan §4d).
function DataService.resetForDebug(player: Player)
	local profile = profiles[player]
	if not profile then
		return
	end
	local oldPasses, oldPurchases = profile.data.passes, profile.data.purchases
	profile.data = Types.deepCopy(Types.DEFAULT_PROFILE)
	if type(oldPasses) == "table" then
		profile.data.passes = oldPasses
	end
	if type(oldPurchases) == "table" then
		profile.data.purchases = oldPurchases
	end
	Net.fire(player, "DataSnapshot", clientView(profile.data))
end

-- Studio-only hooks for DataStressService (nil on live servers): the same load/write code,
-- pointed at a separate store with a caller-chosen server id.
if IS_STUDIO then
	DataService.Internal = {
		load = tryLoad,
		write = writeProfile,
		reconcile = function(data: any)
			migrate(data)
			sanitize(data)
		end,
	}
end

function DataService.saveNow(player: Player): boolean
	return save(player, false)
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
function DataService.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result
	else
		warn("[DataService] DataStore unavailable: " .. tostring(result))
	end

	Net.on("RequestSnapshot", function(player: Player)
		local data = DataService.get(player)
		if data then
			Net.fire(player, "DataSnapshot", clientView(data))
		end
	end)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end

	game:BindToClose(function()
		local pending = 0
		for player in profiles do
			pending += 1
			task.spawn(function()
				DataService.Releasing:Fire(player, profiles[player] and profiles[player].data)
				save(player, true)
				pending -= 1
			end)
		end
		local limit = if IS_STUDIO then 5 else 25
		local start = os.clock()
		while pending > 0 and os.clock() - start < limit do
			task.wait(0.1)
		end
	end)
end

function DataService.start()
	-- staggered autosave: each player saves on their own offset within the interval
	while true do
		task.wait(1)
		local now = os.clock()
		for player, profile in profiles do
			if not profile.released and not profile.saving and now >= profile.nextSave then
				profile.nextSave = now + AUTOSAVE
				task.spawn(save, player, false)
			end
		end
	end
end

return DataService
