--!strict
-- SkinService (Stage 12 contract, plan/01_ARCHITECTURE.md §4d): owned / equipped rocket and drone
-- skins (Config/Skins, rules in Shared/SkinRules). COSMETIC ONLY: nothing here changes a number.
--
-- Behaviour:
--   EquipSkin(kind: "rocket"|"drone", skinId: string) -> { ok, reason? }
--     Guard both arguments (Guard.oneOf kind, Guard.string(skinId, Skins.maxIdLength)), then
--     SkinRules.equip(data.skins, kind, skinId); DataService.changed(player, "skins"); set the
--     Player attributes SkinRocket / SkinDrone so every client draws the right look.
--     Reasons: "bad", "no_data", "unknown", "wrong_kind", "not_owned".
--   BuySkin(skinId: string) -> { ok, reason?, cost? }
--     SkinRules.canBuy(data, skinId) -> DataService.addCoins(player, -cost) -> SkinRules.grant(
--     data.skins, skinId, "coins") with no yield in between; DataService.changed(player, "skins").
--     Reasons: "bad", "no_data", "unknown", "not_for_coins", "owned", "coins".
--   SkinService.grant(player, skinId, via) for the other sources: MonetizationService (via "robux",
--     inside ProcessReceipt), Rewards (via "achievement"), the catch ProgressEvent with skyEvent
--     (via "event", SkinRules.skinsFromEvent). Always through SkinRules.grant, so a source can only
--     hand out its own skins.
--   On load: SkinRules.normalize(data.skins).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Skins = require(Shared.Config.Skins)
local SkinRules = require(Shared.SkinRules)
local DataService = require(script.Parent.DataService)

local SkinService = {}

type Reply = { ok: boolean, reason: string?, cost: number? }

local KINDS = { rocket = true, drone = true }

local function skinsOf(player: Player): SkinRules.SkinData?
	local data = DataService.get(player)
	if not data then
		return nil
	end
	return data.skins
end

-- mirror the equipped ids onto the Player so every client draws the right look
local function applyAttributes(player: Player, skins: SkinRules.SkinData)
	player:SetAttribute("SkinRocket", skins.equipped.rocket)
	player:SetAttribute("SkinDrone", skins.equipped.drone)
end

local function onEquip(player: Player, kind: unknown, skinId: unknown): Reply
	if not Guard.oneOf(kind, KINDS) or not Guard.string(skinId, Skins.maxIdLength) then
		return { ok = false, reason = "bad" }
	end
	local skins = skinsOf(player)
	if not skins then
		return { ok = false, reason = "no_data" }
	end
	local ok, reason = SkinRules.equip(skins, kind, skinId)
	if not ok then
		return { ok = false, reason = reason }
	end
	applyAttributes(player, skins)
	DataService.changed(player, "skins")
	return { ok = true }
end

local function onBuy(player: Player, skinId: unknown): Reply
	if not Guard.string(skinId, Skins.maxIdLength) then
		return { ok = false, reason = "bad" }
	end
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	-- no yield from the check to the grant: a second BuySkin can't slip in between
	local canBuy, reason, cost = SkinRules.canBuy(data, skinId)
	if not canBuy or not cost then
		return { ok = false, reason = reason or "bad", cost = cost }
	end
	if not DataService.addCoins(player, -cost) then
		return { ok = false, reason = "coins", cost = cost }
	end
	local granted = SkinRules.grant(data.skins, skinId, "coins")
	if not granted then
		data.coins += cost -- cannot happen after canBuy; never keep coins for a skin we didn't give
		DataService.changed(player, "coins")
		return { ok = false, reason = "bad", cost = cost }
	end
	DataService.changed(player, "skins")
	return { ok = true, cost = cost }
end

-- Other sources (MonetizationService "robux", Rewards "achievement", catch events "event").
-- SkinRules.grant only accepts a skin from its own source kind. Returns ok, newlyOwned.
function SkinService.grant(player: Player, skinId: string, via: string): (boolean, boolean)
	local skins = skinsOf(player)
	if not skins then
		return false, false
	end
	local ok, note = SkinRules.grant(skins, skinId, via)
	if not ok then
		return false, false
	end
	local isNew = note ~= "owned"
	if isNew then
		DataService.changed(player, "skins")
	end
	return true, isNew
end

function SkinService.init()
	Net.on("EquipSkin", onEquip)
	Net.on("BuySkin", onBuy)

	DataService.Loaded:Connect(function(player: Player, data)
		local changed = SkinRules.normalize(data.skins)
		-- backfill: achievement skins for tiers claimed before skins existed
		for _, id in SkinRules.skinsFromClaimed(data.achievements) do
			local ok, note = SkinRules.grant(data.skins, id, "achievement")
			if ok and note ~= "owned" then
				changed = true
			end
		end
		if changed then
			DataService.changed(player, "skins")
		end
		applyAttributes(player, data.skins)
	end)
end

return SkinService
