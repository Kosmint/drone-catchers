--!strict
-- SkinService (Stage 12 contract, plan/01_ARCHITECTURE.md §4d): owned / equipped rocket and drone
-- skins (Config/Skins, rules in Shared/SkinRules). COSMETIC ONLY: nothing here changes a number.
--
-- Contract stubs: both remotes answer { ok = false, reason = "not_ready" } until the SkinService
-- helper Issue fills them in. Target behaviour (the helper implements it):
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

local SkinService = {}

type Reply = { ok: boolean, reason: string? }

local function notReady(_player: Player): Reply
	return { ok = false, reason = "not_ready" }
end

function SkinService.init()
	Net.on("EquipSkin", notReady)
	Net.on("BuySkin", notReady)
end

return SkinService
