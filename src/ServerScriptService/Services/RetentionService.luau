--!strict
-- RetentionService: stub from the Stage 10 contract #463; filled by #466.
-- Until then every remote answers { ok = false, reason = "not_ready" }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)

local RetentionService = {}

local function notReady(): { ok: boolean, reason: string }
	return { ok = false, reason = "not_ready" }
end

function RetentionService.init()
	Net.on("ClaimMission", notReady)
	Net.on("ClaimDailyReward", notReady)
end

return RetentionService
