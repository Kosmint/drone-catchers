--!strict
-- TutorialRules (Stage 10 #465): pure rules for the first-run tutorial step machine. The step ids
-- come from Config/Tutorial and are passed in; the module uses no Roblox services. Covered by
-- scripts/tests/TutorialRules.spec.luau.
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
--   factsOf(data) -> Facts, settle(stepIds, current, facts) -> newIndex
--       Things done before their step (#862): the base is open from the first landing, so a player
--       can place a creature or buy an upgrade early. settle moves past every step that is already
--       true; the caller runs it after each step change and on load.
--   needsFlight(stepId, data) -> boolean
--       SellOne / PlaceOne with no creature to use (all sold, placed or lost): the card sends the
--       player back up instead of to a station where nothing can be done.
--   coinDetour(stepId, data, cheapestCost) -> "SellOne" | "Launch" | nil
--       BuyDroneUpgrade with fewer coins than the cheapest drone upgrade: "SellOne" when a creature
--       can be sold, else "Launch". Display only; nil when the player can afford it.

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

-- What is already true for the player. `placed` and `droneUpgraded` come from the profile (factsOf);
-- `sold` (sold a creature this session) and `home` (no flight is running) from the caller.
export type Facts = { placed: boolean?, droneUpgraded: boolean?, sold: boolean?, home: boolean? }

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

local function tableOf(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

local function uidSet(list: any, creatures: { [any]: any }): ({ [any]: boolean }, number)
	local set, n = {}, 0
	for _, uid in tableOf(list) do
		if creatures[uid] ~= nil and not set[uid] then
			set[uid] = true
			n += 1
		end
	end
	return set, n
end

function TutorialRules.factsOf(data: any): Facts
	local d = tableOf(data)
	local _, placed = uidSet(tableOf(d.habitat).placed, tableOf(d.creatures))
	local upgraded = false
	for _, level in tableOf(d.drone) do
		upgraded = upgraded or (type(level) == "number" and level > 1) -- every drone stat starts at 1
	end
	return { placed = placed > 0, droneUpgraded = upgraded }
end

local function alreadyDone(stepId: string?, facts: Facts): boolean
	if stepId == "Recall" then
		return facts.home == true -- left the game in flight: the run ended without this player
	elseif stepId == "SellOne" then
		return facts.sold == true
	elseif stepId == "PlaceOne" then
		return facts.placed == true
	elseif stepId == "BuyDroneUpgrade" then
		return facts.droneUpgraded == true
	end
	return false
end

function TutorialRules.settle(stepIds: { string }?, current: number?, facts: Facts?): number
	local cur = whole(current) or 0
	if type(stepIds) ~= "table" or type(facts) ~= "table" then
		return cur
	end
	while cur < #stepIds and alreadyDone(stepIds[cur + 1], facts :: Facts) do
		cur += 1
	end
	return cur
end

function TutorialRules.needsFlight(stepId: string?, data: any): boolean
	if stepId ~= "SellOne" and stepId ~= "PlaceOne" then
		return false
	end
	local d = tableOf(data)
	local creatures = tableOf(d.creatures)
	local placed = uidSet(tableOf(d.habitat).placed, creatures)
	local buddies = uidSet(tableOf(d.companions).equipped, creatures)
	for uid, c in creatures do
		if not placed[uid] then
			-- a buddy can be placed but not sold, a Robux pet is never sold (EconomyService)
			if stepId == "PlaceOne" or (not buddies[uid] and tableOf(c).origin ~= "robux") then
				return false
			end
		end
	end
	return true
end

function TutorialRules.coinDetour(stepId: string?, data: any, cheapestCost: number?): string?
	if stepId ~= "BuyDroneUpgrade" or type(cheapestCost) ~= "number" or cheapestCost ~= cheapestCost then
		return nil
	end
	local coins = tableOf(data).coins
	if type(coins) ~= "number" or coins ~= coins then
		coins = 0
	end
	if coins >= cheapestCost then
		return nil
	end
	return if TutorialRules.needsFlight("SellOne", data) then "Launch" else "SellOne"
end

return TutorialRules
