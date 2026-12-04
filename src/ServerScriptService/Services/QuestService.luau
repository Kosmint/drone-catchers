--!strict
-- QuestService: stub from the Stage 10 contract #463; filled by #467.
-- Until then every remote answers { ok = false, reason = "not_ready" }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)

local QuestService = {}

local function notReady(): { ok: boolean, reason: string }
	return { ok = false, reason = "not_ready" }
end

function QuestService.init()
	Net.on("ClaimQuest", notReady)
end

return QuestService
