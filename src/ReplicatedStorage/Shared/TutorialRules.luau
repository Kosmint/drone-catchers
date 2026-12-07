--!strict
-- TutorialRules (Stage 10 #465): pure rules for the first-run tutorial step machine. The step ids
-- come from Config/Tutorial and are passed in, so this module reads nothing from player data and
-- uses no Roblox services. Covered by scripts/tests/TutorialRules.spec.luau.
--
--   nextStep(stepIds, current, eventStat, info, caughtSoFar) -> (newIndex, caughtNow)
--       Only the event of the current step advances it: an event for any other step is ignored,
--       and the client step (WalkToConsole) only advances from an event in one case: a launch
--       while it is current finishes it and the Launch step after it at once (LAUNCH works from
--       anywhere at the base; without this the whole first flight would count for nothing, #496).
--       Otherwise the client reports it itself. Catch3 needs CATCH_GOAL catches of any rarity: the profile has no counter, so the
--       caller keeps `caughtSoFar` in memory and passes back the returned `caughtNow` (0 on every
--       other step). BuyDroneUpgrade needs an `upgrade` whose info.kind starts with "drone.".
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

local CATCH_GOAL = 3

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
	info: { [string]: any }?,
	caughtSoFar: number?
): (number, number)
	local cur = whole(current) or 0
	if type(stepIds) ~= "table" or cur >= #stepIds then
		return cur, 0
	end
	local stepId = stepIds[cur + 1]
	if stepId == "WalkToConsole" and eventStat == "launch" and stepIds[cur + 2] == "Launch" then
		return cur + 2, 0
	end
	if type(stepId) ~= "string" or TutorialRules.isClientStep(stepId) then
		return cur, 0
	end
	local caught = if stepId == "Catch3" then whole(caughtSoFar) or 0 else 0
	local stat = STEP_STAT[stepId]
	if stat == nil or type(eventStat) ~= "string" or eventStat ~= stat then
		return cur, caught
	end
	if stepId == "Catch3" then
		caught += 1
		if caught < CATCH_GOAL then
			return cur, caught
		end
		return cur + 1, caught
	end
	if stepId == "BuyDroneUpgrade" then
		local kind = if type(info) == "table" then info.kind else nil
		if type(kind) ~= "string" or string.sub(kind, 1, 6) ~= "drone." then
			return cur, 0
		end
	end
	return cur + 1, 0
end

return TutorialRules
