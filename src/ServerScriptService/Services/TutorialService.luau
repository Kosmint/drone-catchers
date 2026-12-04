--!strict
-- TutorialService: stub from the Stage 10 contract #463; filled by #473.
-- Until then every remote answers { ok = false, reason = "not_ready" }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)

local TutorialService = {}

local function notReady(): { ok: boolean, reason: string }
	return { ok = false, reason = "not_ready" }
end

function TutorialService.init()
	Net.on("TutorialReport", notReady)
	Net.on("SkipTutorial", notReady)
end

return TutorialService
