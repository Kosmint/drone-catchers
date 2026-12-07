--!strict
-- RetentionService (Stage 10 #466): the daily login streak and reward, and the daily / weekly
-- missions. Days are UTC day numbers (os.time() // 86400); a week is (day + 3) // 7 (Monday start,
-- contract #463). Rules: Shared/StreakRules and Shared/MissionRules; rewards only from
-- Config/DailyRewards and Config/Missions, paid only through Rewards.grant. Mission progress comes
-- from ProgressEvents (server-validated actions); no remote adds progress.
--
-- On join, and again at UTC midnight for players still online (a loop every 30 s, and on every
-- event / claim): StreakRules.onLogin (resets to DailyRewards.missedResetsTo), then the mission
-- slots re-roll when the day / week changed (seed = MissionRules.seedFor(userId, day or week)).
--
-- Remotes (Net.luau; every reply is { ok, reason? }):
--   ClaimMission(kind: "daily"|"weekly", index: 1..3) -> { ok, reason? }
--     Reasons: "bad" (wrong type / out of range), "no_data", "unknown" (no mission in that slot),
--     "claimed", "not_ready", "failed" (reward refused; nothing changed).
--   ClaimDailyReward() -> { ok, day?, reason? }   day = reward slot 1..7
--     Reasons: "no_data", "claimed" (already taken today), "failed".
--   RedeemCode(code) / CheckGroupReward() (Stage 12 contract, plan/01_ARCHITECTURE.md §4d): stubs
--     that answer { ok = false, reason = "not_ready" } until the codes / group reward Issue.
-- Claim rule: check -> mark claimed -> Rewards.grant (no yield in between, so a double fire grants
-- once); a refused grant undoes the mark.
--
-- QA (Studio / owner, via DebugCommand): `progress <stat> <n> [key=value]` (DebugService) moves
-- progress; `retention nextday` pretends a day passed, `retention nextweek` a week,
-- `retention reset` clears the streak and the missions.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Missions = require(Shared.Config.Missions)
local DailyRewards = require(Shared.Config.DailyRewards)
local MissionRules = require(Shared.MissionRules)
local StreakRules = require(Shared.StreakRules)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local ProgressEvents = require(script.Parent.ProgressEvents)
local Rewards = require(script.Parent.Rewards)

local RetentionService = {}

local DAY = 86400
local KINDS: { [string]: boolean } = { daily = true, weekly = true }
local CHECK_EVERY = 30

local byKind: { [string]: { [string]: Missions.Mission } } = { daily = {}, weekly = {} }
for _, m in Missions.daily do
	byKind.daily[m.id] = m
end
for _, m in Missions.weekly do
	byKind.weekly[m.id] = m
end
local pools: { [string]: { Missions.Mission } } = { daily = Missions.daily, weekly = Missions.weekly }
local counts: { [string]: number } = { daily = Missions.perDay, weekly = Missions.perWeek }

local lastDay: { [Player]: number } = {} -- the UTC day each player was last refreshed for
local toasted: { [Player]: number } = {} -- the day the "reward ready" toast went out

local function today(): number
	return math.floor(os.time() / DAY)
end

local function weekOf(day: number): number
	return math.floor((day + 3) / 7)
end

local function rollSlot(player: Player, slot: any, kind: string, stamp: number)
	local ids = MissionRules.roll(pools[kind], counts[kind], MissionRules.seedFor(player.UserId, stamp))
	local list = {}
	for _, id in ids do
		table.insert(list, { id = id, progress = 0, claimed = false })
	end
	slot.list = list
	if kind == "daily" then
		slot.day = stamp
	else
		slot.week = stamp
	end
end

-- Streak + mission slots for `day`. Returns true when the day changed for this player.
local function refresh(player: Player, data: any, day: number)
	local r = data.retention
	if type(r) ~= "table" or type(r.missions) ~= "table" then
		return
	end
	local changed = false
	local streak, last = StreakRules.onLogin(r.lastLoginDay, r.loginStreak, day, DailyRewards.missedResetsTo)
	if streak ~= r.loginStreak or last ~= r.lastLoginDay then
		r.loginStreak = streak
		r.lastLoginDay = last or r.lastLoginDay
		changed = true
	end
	if MissionRules.needsReset(r.missions.daily, day) then
		rollSlot(player, r.missions.daily, "daily", day)
		changed = true
	end
	local week = weekOf(day)
	if MissionRules.needsReset(r.missions.weekly, week) then
		rollSlot(player, r.missions.weekly, "weekly", week)
		changed = true
	end
	if changed then
		DataService.changed(player, "retention")
	end
	lastDay[player] = day
	if StreakRules.canClaim(r.lastRewardDay, day) and toasted[player] ~= day then
		toasted[player] = day
		Net.fire(player, "Notify", "Daily reward ready!")
	end
end

local function refreshIfDue(player: Player, data: any)
	local day = today()
	if lastDay[player] ~= day then
		refresh(player, data, day)
	end
end

local function onLoaded(player: Player, _data: any)
	local data: any = DataService.get(player)
	if data then
		lastDay[player] = nil
		refresh(player, data, today())
	end
end

local function onProgress(player: Player, stat: string, amount: number, info: { [string]: any })
	if player.Parent == nil then
		return -- late event after leaving: don't recreate per-player state
	end
	local data: any = DataService.get(player)
	if not data or type(data.retention) ~= "table" then
		return
	end
	refreshIfDue(player, data)
	local touched = false
	for kind in KINDS do
		local slot = data.retention.missions[kind]
		for _, entry in slot.list do
			local mission = byKind[kind][entry.id]
			if mission and not entry.claimed and MissionRules.matches(mission, stat, info) then
				local before = entry.progress
				MissionRules.advance(entry, mission.goal, amount)
				touched = touched or entry.progress ~= before
			end
		end
	end
	if touched then
		DataService.changed(player, "retention")
	end
end

type Reply = { ok: boolean, reason: string?, day: number? }

function RetentionService.claimMission(player: Player, kind: unknown, index: unknown): Reply
	if not Guard.string(kind, 10) or not KINDS[kind :: string] or not Guard.int(index, 1, 3) then
		return { ok = false, reason = "bad" }
	end
	local data: any = DataService.get(player)
	if not data or type(data.retention) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	refreshIfDue(player, data)
	local entry = data.retention.missions[kind :: string].list[index :: number]
	local mission = if entry then byKind[kind :: string][entry.id] else nil
	if not entry or not mission then
		return { ok = false, reason = "unknown" }
	end
	if entry.claimed then
		return { ok = false, reason = "claimed" }
	end
	if entry.progress < mission.goal then
		return { ok = false, reason = "not_ready" }
	end
	entry.claimed = true
	if not Rewards.grant(player, mission.reward, `mission:{kind}:{entry.id}`) then
		entry.claimed = false
		return { ok = false, reason = "failed" }
	end
	DataService.changed(player, "retention")
	return { ok = true }
end

function RetentionService.claimDaily(player: Player): Reply
	local data: any = DataService.get(player)
	if not data or type(data.retention) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	local r = data.retention
	local day = today()
	refreshIfDue(player, data)
	if not StreakRules.canClaim(r.lastRewardDay, day) then
		return { ok = false, reason = "claimed" }
	end
	local slot = StreakRules.rewardIndex(r.loginStreak, #DailyRewards.rewards)
	local before = r.lastRewardDay
	r.lastRewardDay = day
	if not Rewards.grant(player, DailyRewards.rewards[slot], `daily:{slot}`) then
		r.lastRewardDay = before
		return { ok = false, reason = "failed" }
	end
	DataService.changed(player, "retention")
	return { ok = true, day = slot }
end

-- QA: shift the stored days back so the next refresh sees a new day / week
local function debugRetention(player: Player, arg: any): string
	local data: any = DataService.get(player)
	if not data or type(data.retention) ~= "table" then
		return "no data"
	end
	local r = data.retention
	if arg == "reset" then
		r.loginStreak, r.lastLoginDay, r.lastRewardDay = 0, 0, 0
		r.missions.daily.day, r.missions.weekly.week = 0, 0
	elseif arg == "nextday" or arg == "nextweek" then
		local n = if arg == "nextweek" then 7 else 1
		r.lastLoginDay = math.max(1, r.lastLoginDay - n)
		r.lastRewardDay = math.max(0, r.lastRewardDay - n)
		r.missions.daily.day = math.max(0, r.missions.daily.day - n)
		r.missions.weekly.week = math.max(0, r.missions.weekly.week - (if n == 7 then 1 else 0))
	else
		return "usage: retention <reset|nextday|nextweek>"
	end
	toasted[player] = nil
	refresh(player, data, today())
	return `streak {r.loginStreak}, rewardDay {r.lastRewardDay}, daily {r.missions.daily.day}, week {r.missions.weekly.week}`
end

function RetentionService.init()
	Net.on("ClaimMission", RetentionService.claimMission)
	Net.on("ClaimDailyReward", RetentionService.claimDaily)
	-- Stage 12 contract stubs (codes + group reward Issue fills them in)
	Net.on("RedeemCode", function(_player: Player, _code: unknown): Reply
		return { ok = false, reason = "not_ready" }
	end)
	Net.on("CheckGroupReward", function(_player: Player): Reply
		return { ok = false, reason = "not_ready" }
	end)
	ProgressEvents.connect(onProgress)
	DataService.Loaded:Connect(onLoaded)
	DebugService.commands.retention = debugRetention
	Players.PlayerRemoving:Connect(function(player: Player)
		lastDay[player] = nil
		toasted[player] = nil
		task.delay(30, function()
			lastDay[player] = nil
			toasted[player] = nil
		end)
	end)
end

-- UTC midnight for players who stay online
function RetentionService.start()
	while true do
		task.wait(CHECK_EVERY)
		for _, player in Players:GetPlayers() do
			local data: any = DataService.get(player)
			if data then
				local ok, err = pcall(function(): any
					refreshIfDue(player, data)
					return nil
				end)
				if not ok then
					warn("[RetentionService] midnight refresh failed:", err)
				end
			end
		end
	end
end

return RetentionService
