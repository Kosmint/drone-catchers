--!strict
-- Unit tests for Shared/TutorialRules (Stage 10 #465, run with lune).
-- Run from the repo root:  lune run scripts/tests/TutorialRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local TutorialRules = mock.require(mock.Shared.TutorialRules)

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
	check(TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }) == 3, "Catch3 advances on a common catch")
	check(TutorialRules.nextStep(steps, 3, "recall", {}) == 4, "Recall advances on a recall event")
	check(TutorialRules.nextStep(steps, 4, "sell", {}) == 5, "SellOne advances on a sell event")
	check(TutorialRules.nextStep(steps, 5, "place", {}) == 6, "PlaceOne advances on a place event")
	check(TutorialRules.nextStep(steps, 6, "upgrade", {}) == 7, "BuyDroneUpgrade advances on an upgrade event")
end

-- nextStep: the client step never advances from an event
do
	check(TutorialRules.nextStep(steps, 0, "launch", {}) == 0, "WalkToConsole is not advanced by an event")
	check(TutorialRules.nextStep(steps, 0, "catch", {}) == 0, "WalkToConsole ignores every event")
end

-- nextStep: out of order -> no change
do
	check(TutorialRules.nextStep(steps, 0, "recall", {}) == 0, "recall before WalkToConsole -> no change")
	check(TutorialRules.nextStep(steps, 2, "sell", {}) == 2, "sell while on Catch3 -> no change")
	check(TutorialRules.nextStep(steps, 5, "launch", {}) == 5, "launch while on PlaceOne -> no change")
end

-- nextStep: Catch3 counts commons only
do
	check(TutorialRules.nextStep(steps, 2, "catch", { rarity = "Common" }) == 3, "a common catch advances Catch3")
	check(TutorialRules.nextStep(steps, 2, "catch", { rarity = "Rare" }) == 2, "a Rare catch does not count")
	check(TutorialRules.nextStep(steps, 2, "catch", { rarity = "Uncommon" }) == 2, "an Uncommon catch does not count")
	check(TutorialRules.nextStep(steps, 2, "catch", {}) == 2, "a catch with no rarity does not count")
	check(TutorialRules.nextStep(steps, 2, "catch", nil) == 2, "a catch with no info does not count")
end

-- nextStep: at the end, or junk input
do
	check(TutorialRules.nextStep(steps, 7, "upgrade", {}) == 7, "all steps done -> no change")
	check(TutorialRules.nextStep(steps, 99, "upgrade", {}) == 99, "past the end stays put")
	check(TutorialRules.nextStep(steps, -3, "launch", {}) == 0, "negative current -> 0")
	check(TutorialRules.nextStep(steps, nan, "launch", {}) == 0, "NaN current -> 0")
	check(TutorialRules.nextStep(steps, 1, nil, {}) == 1, "nil event -> no change")
	check(TutorialRules.nextStep(nil, 1, "launch", {}) == 1, "nil steps -> no change")
end

if failures > 0 then
	print(("TutorialRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("TutorialRules: %d passed"):format(passed))
