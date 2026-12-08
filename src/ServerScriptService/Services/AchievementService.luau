--!strict
-- AchievementService (Stage 10 #466): the Achievement Board on the server. Counter tracks get
-- their progress from ProgressEvents (server-validated actions only; no remote adds progress);
-- derived tracks are read from the profile (ProgressDataRules.derivedValues). Rules live in
-- Shared/AchievementRules, rewards are paid only through Rewards.grant from Config/Achievements.
--
-- Remotes (Net.luau; every reply is { ok, reason? }):
--   ClaimAchievement(trackId: string) -> { ok, tier?, reason? }
--     Reasons: "bad" (not a string), "no_data", "unknown" (no such track), "not_ready" (next tier's
--     goal not met, or everything is claimed), "failed" (the reward was refused; nothing changed).
--     Order: Guard -> claimableTier -> mark claimed -> Rewards.grant (no yield between the check
--     and the mark, so a double fire grants once).
--   EquipTitle(titleId: string) -> { ok, reason? }
--     "" takes the title off. Reasons: "bad", "no_data", "not_owned" (unknown id or not in
--     titles.owned).
-- A `Notify` toast goes out once per claimable tier per session. Progress is replicated to the
-- client in one DataChanged "achievements" at most once a second per player.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Achievements = require(Shared.Config.Achievements)
local AchievementRules = require(Shared.AchievementRules)
local MissionRules = require(Shared.MissionRules)
local ProgressDataRules = require(Shared.ProgressDataRules)
local SkinRules = require(Shared.SkinRules)
local DataService = require(script.Parent.DataService)
local ProgressEvents = require(script.Parent.ProgressEvents)
local Rewards = require(script.Parent.Rewards)
local SkinService = require(script.Parent.SkinService)

local AchievementService = {}

local SYNC_DELAY = 1 -- seconds between progress syncs to one client

-- per player: "TrackId:tier" already announced this session
local notified: { [Player]: { [string]: boolean } } = {}
local syncPending: { [Player]: boolean } = {}

local function sync(player: Player)
	if syncPending[player] then
		return
	end
	syncPending[player] = true
	task.delay(SYNC_DELAY, function()
		syncPending[player] = nil
		if player.Parent then
			DataService.changed(player, "achievements")
		end
	end)
end

-- Toasts every claimable tier that wasn't announced yet. With `quiet` (on join) it only records
-- them, so a returning player isn't greeted with a pile of toasts (the board's badge shows them).
local function checkReady(player: Player, data: any, quiet: boolean)
	local seen = notified[player]
	if not seen then
		seen = {}
		notified[player] = seen
	end
	local derived = ProgressDataRules.derivedValues(data)
	for _, t in Achievements.tracks do
		local track: any = t
		local entry = data.achievements[track.id]
		local tier = AchievementRules.claimableTier(track, entry, derived)
		if tier then
			local key = track.id .. ":" .. tier
			if not seen[key] then
				seen[key] = true
				if not quiet then
					Net.fire(player, "Notify", "Achievement ready: " .. track.name)
				end
			end
		end
	end
end

local function onProgress(player: Player, stat: string, amount: number, info: { [string]: any })
	if player.Parent == nil then
		return -- late event after leaving: don't recreate per-player state
	end
	local data: any = DataService.get(player)
	if not data or type(data.achievements) ~= "table" then
		return
	end
	local touched = false
	for _, t in Achievements.tracks do
		local track: any = t
		if track.derived ~= true and MissionRules.matches(track, stat, info) then
			local entry = data.achievements[track.id]
			if type(entry) ~= "table" then
				entry = { progress = 0, claimed = 0 }
				data.achievements[track.id] = entry
			end
			AchievementRules.addProgress(entry, amount)
			touched = true
		end
	end
	if touched then
		sync(player)
	end
	checkReady(player, data, false)
end

local function onLoaded(player: Player, _data: any)
	local data: any = DataService.get(player)
	if data then
		notified[player] = nil
		checkReady(player, data, true)
	end
end

type Reply = { ok: boolean, tier: number?, reason: string? }

function AchievementService.claim(player: Player, trackId: unknown): Reply
	if not Guard.string(trackId, 40) then
		return { ok = false, reason = "bad" }
	end
	local data: any = DataService.get(player)
	if not data or type(data.achievements) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	local track: any = Achievements.byId[trackId :: string]
	if not track then
		return { ok = false, reason = "unknown" }
	end
	local entry = data.achievements[track.id]
	local tier = AchievementRules.claimableTier(track, entry, ProgressDataRules.derivedValues(data))
	if not tier then
		return { ok = false, reason = "not_ready" }
	end
	-- mark first (no yield until the grant is done), so a second fire finds nothing to claim
	if type(entry) ~= "table" then
		entry = { progress = 0, claimed = 0 }
		data.achievements[track.id] = entry
	end
	local before = entry.claimed
	entry.claimed = tier
	if not Rewards.grant(player, track.tiers[tier].reward, `achievement:{track.id}:{tier}`) then
		entry.claimed = before
		return { ok = false, reason = "failed" }
	end
	-- skins tied to this tier (idempotent: an owned skin changes nothing)
	for _, skinId in SkinRules.skinsFromAchievement(track.id, tier) do
		local _, isNew = SkinService.grant(player, skinId, "achievement")
		if isNew then
			Net.fire(player, "PurchaseGranted", { key = "skin:" .. skinId })
		end
	end
	DataService.changed(player, "achievements")
	checkReady(player, data, false) -- the next tier may already be met
	return { ok = true, tier = tier }
end

function AchievementService.equipTitle(player: Player, titleId: unknown): { ok: boolean, reason: string? }
	if not Guard.string(titleId, 40) then
		return { ok = false, reason = "bad" }
	end
	local data: any = DataService.get(player)
	if not data or type(data.titles) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	local id = titleId :: string
	if id ~= "" then
		if not Achievements.titleById[id] or type(data.titles.owned) ~= "table" or data.titles.owned[id] ~= true then
			return { ok = false, reason = "not_owned" }
		end
	end
	data.titles.equipped = id
	DataService.changed(player, "titles")
	return { ok = true }
end

function AchievementService.init()
	Net.on("ClaimAchievement", AchievementService.claim)
	Net.on("EquipTitle", AchievementService.equipTitle)
	ProgressEvents.connect(onProgress)
	DataService.Loaded:Connect(onLoaded)
	Players.PlayerRemoving:Connect(function(player: Player)
		notified[player] = nil
		syncPending[player] = nil
		task.delay(30, function()
			notified[player] = nil
			syncPending[player] = nil
		end)
	end)
end

return AchievementService
