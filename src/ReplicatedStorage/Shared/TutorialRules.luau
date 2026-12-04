--!strict
-- TutorialRules (Stage 10 #465): pure rules for the first-run tutorial step machine. The step ids
-- come from Config/Tutorial and are passed in, so this module reads nothing from player data and
-- uses no Roblox services. Covered by scripts/tests/TutorialRules.spec.luau.
--
--   nextStep(stepIds, current, eventStat, info) -> newIndex
--       Only the event of the current step advances it: an event for any other step is ignored,
--       and the client step (WalkToConsole) never advances from an event (the client reports it
--       itself). Catch3 only counts common catches (rarity = "Common").
--   isClientStep(stepId) -> boolean   (only WalkToConsole)

local TutorialRules = {}

-- The ProgressEvents stat that completes each non-client step.
local STEP_STAT: { [string]: string } = {
	Launch = "launch",
	Catch3 = "catch",
	Recall = "recall",
	SellOne = "sell",
	PlaceOne = "place",
	BuyDroneUpgrade = "upgrade",
}

local CLIENT_STEPS: { [string]: boolean } = { WalkToConsole = true }

local function whole(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge and n >= 0 then
		return math.floor(n)
	end
	return nil
end

-- Only WalkToConsole is reported by the client (TutorialReport); every other step moves on from a
-- ProgressEvents event.
function TutorialRules.isClientStep(stepId: string?): boolean
	return type(stepId) == "string" and CLIENT_STEPS[stepId] == true
end

-- Whether the event advances the tutorial and the new step count (data.tutorial.step). `current`
-- is the number of steps already finished, so the step being worked on is stepIds[current + 1].
function TutorialRules.nextStep(
	stepIds: { string }?,
	current: number?,
	eventStat: string?,
	info: { [string]: any }?
): number
	local cur = whole(current) or 0
	if type(stepIds) ~= "table" or cur >= #stepIds then
		return cur
	end
	local stepId = stepIds[cur + 1]
	if type(stepId) ~= "string" then
		return cur
	end
	if TutorialRules.isClientStep(stepId) then
		return cur
	end
	local stat = STEP_STAT[stepId]
	if stat == nil then
		return cur
	end
	if type(eventStat) ~= "string" or eventStat ~= stat then
		return cur
	end
	if stepId == "Catch3" then
		local rarity = if type(info) == "table" then info.rarity else nil
		if rarity ~= "Common" then
			return cur
		end
	end
	return cur + 1
end

return TutorialRules
