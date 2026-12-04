--!strict
-- AchievementService: stub from the Stage 10 contract #463; filled by #466.
-- Until then every remote answers { ok = false, reason = "not_ready" }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)

local AchievementService = {}

local function notReady(): { ok: boolean, reason: string }
	return { ok = false, reason = "not_ready" }
end

function AchievementService.init()
	Net.on("ClaimAchievement", notReady)
	Net.on("EquipTitle", notReady)
end

return AchievementService
