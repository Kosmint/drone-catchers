--!strict
-- Unit tests for Shared/TutorialRules (Stage 10 #465, run with lune).
-- Run from the repo root:  lune run scripts/tests/TutorialRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local TutorialRules = mock.require(mock.Shared.TutorialRules)
local TutorialConfig = mock.require(mock.Shared.Config.Tutorial)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0

local steps = { "WalkToConsole", "Launch", "Catch3", "Recall", "SellOne", "PlaceOne", "BuyDroneUpgrade" }

-- isClientStep
do
	check(TutorialRules.isClientStep("WalkToConsole") == true, "WalkToConsole is a client step")
	check(TutorialRules.isClientStep("Launch") == false, "Launch is not a client step")
	check(TutorialRules.isClientStep("Catch3") == false, "Catch3 is not a client step")
	check(TutorialRules.isClientStep("BuyDroneUpgrade") == false, "BuyDroneUpgrade is not a client step")
	check(TutorialRules.isClientStep(nil) == false, "nil step is not a client step")
	check(TutorialRules.isClientStep("") == false, "empty step is not a client step")
end

-- nextStep: only the event of the current step advances it
do
	check(TutorialRules.nextStep(steps, 1, "launch", {}) == 2, "Launch advances on a launch event")
	check(TutorialRules.nextStep(steps, 1, "catch", {}) == 1, "Launch does not advance on a catch event")
	check(TutorialRules.nextStep(steps, 3, "recall", {}) == 4, "Recall advances on a recall event")
	check(TutorialRules.nextStep(steps, 4, "sell", {}) == 5, "SellOne advances on a sell event")
	check(TutorialRules.nextStep(steps, 5, "place", {}) == 6, "PlaceOne advances on a place event")
end

-- nextStep: BuyDroneUpgrade only advances for a drone.* upgrade
do
	check(TutorialRules.nextStep(steps, 6, "upgrade", { kind = "drone.speed" }) == 7, "a drone.speed upgrade advances")
	check(TutorialRules.nextStep(steps, 6, "upgrade", { kind = "drone.engine" }) == 7, "any drone.* upgrade advances")
	check(
		TutorialRules.nextStep(steps, 6, "upgrade", { kind = "rocket.engine" }) == 6,
		"a rocket.engine upgrade does not advance"
	)
	check(
		TutorialRules.nextStep(steps, 6, "upgrade", { kind = "base.generator" }) == 6,
		"a base.* upgrade does not advance"
	)
	check(TutorialRules.nextStep(steps, 6, "upgrade", {}) == 6, "an upgrade with no kind does not advance")
	check(
		TutorialRules.nextStep(steps, 6, "upgrade", { kind = "drone" }) == 6,
		"kind 'drone' without a dot does not advance"
	)
end

-- nextStep: the client step never advances from an event
do
	check(
		TutorialRules.nextStep(steps, 0, "launch", {}) == 2,
		"a launch while WalkToConsole is current finishes it and Launch (LAUNCH works from anywhere)"
	)
	check(
		TutorialRules.nextStep({ "WalkToConsole", "Catch3" }, 0, "launch", {}) == 0,
		"the launch shortcut needs Launch to be the next step"
	)
	check(TutorialRules.nextStep(steps, 0, "catch", {}) == 0, "WalkToConsole ignores every event")
end

-- nextStep: out of order -> no change
do
	check(TutorialRules.nextStep(steps, 0, "recall", {}) == 0, "recall before WalkToConsole -> no change")
	check(TutorialRules.nextStep(steps, 2, "sell", {}) == 2, "sell while on Catch3 -> no change")
	check(TutorialRules.nextStep(steps, 5, "launch", {}) == 5, "launch while on PlaceOne -> no change")
end

-- nextStep: Catch3 needs 3 catches of any rarity (counter passed in and returned)
do
	local idx, caught
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }, 0)
	check(idx == 2 and caught == 1, "1st catch does not move Catch3, caughtNow 1")
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }, caught)
	check(idx == 2 and caught == 2, "2nd catch does not move Catch3, caughtNow 2")
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }, caught)
	check(idx == 3 and caught == 3, "3rd catch moves Catch3 on")

	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Rare" }, 0)
	check(idx == 2 and caught == 1, "a Rare catch counts toward Catch3")
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", {}, 0)
	check(idx == 2 and caught == 1, "a catch with no rarity still counts")
end

-- nextStep: junk caughtSoFar counts as 0
do
	local idx, caught
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }, nan)
	check(idx == 2 and caught == 1, "NaN caughtSoFar counts as 0")
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }, -4)
	check(idx == 2 and caught == 1, "negative caughtSoFar counts as 0")
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }, 1.9)
	check(idx == 2 and caught == 2, "fractional caughtSoFar floors to 1")
end

-- nextStep: a non-catch event while on Catch3 preserves the counter
do
	local idx, caught
	idx, caught = TutorialRules.nextStep(steps, 2, "recall", {}, 2)
	check(idx == 2 and caught == 2, "a recall while on Catch3 keeps the counter")
	idx, caught = TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }, caught)
	check(idx == 3 and caught == 3, "the preserved 2nd catch reaches 3 on the next catch")
end

-- nextStep: at the end, or junk input
do
	local idx, caught
	idx, caught = TutorialRules.nextStep(steps, 7, "upgrade", { kind = "drone.speed" })
	check(idx == 7 and caught == 0, "all steps done -> no change")
	idx, caught = TutorialRules.nextStep(steps, 99, "upgrade", { kind = "drone.speed" })
	check(idx == 99 and caught == 0, "past the end stays put")
	idx, caught = TutorialRules.nextStep(steps, -3, "catch", {})
	check(idx == 0 and caught == 0, "negative current -> 0")
	idx, caught = TutorialRules.nextStep(steps, nan, "catch", {})
	check(idx == 0 and caught == 0, "NaN current -> 0")
	idx, caught = TutorialRules.nextStep(steps, 1, nil, {})
	check(idx == 1 and caught == 0, "nil event -> no change")
	idx, caught = TutorialRules.nextStep(nil, 1, "launch", {})
	check(idx == 1 and caught == 0, "nil steps -> no change")
end

-- every Config/Tutorial step is known to the rules: a renamed step would stall the tutorial
do
	local ids = {}
	for _, step in TutorialConfig.steps do
		table.insert(ids, step.id)
	end
	for i, step in TutorialConfig.steps do
		check(
			TutorialRules.isClientStep(step.id) == (step.client == true),
			"client flag matches Config for " .. step.id
		)
		if not step.client then
			-- some event moves it on: try every stat with an info that satisfies the step
			local moved = false
			for _, stat in { "launch", "catch", "recall", "sell", "place", "upgrade" } do
				local idx = TutorialRules.nextStep(ids, i - 1, stat, { kind = "drone.speed" }, 2)
				if idx == i then
					moved = true
				end
			end
			check(moved, "an event moves Config step " .. step.id)
		end
	end
end

if failures > 0 then
	print(("TutorialRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("TutorialRules: %d passed"):format(passed))
