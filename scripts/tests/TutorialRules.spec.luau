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

-- things done before their step (#862): the service's loop, event by event
do
	local function profile(): any
		return {
			creatures = { a = { id = "CloudPuff" }, b = { id = "CloudPuff" } },
			habitat = { placed = {} },
			companions = { equipped = {} },
			drone = { battery = 1, speed = 1, armor = 1 },
		}
	end
	local function run(start: number, data: any, events: { any }): number
		local step, sold = start, false
		for _, e in events do
			if e.apply then
				e.apply(data)
			end
			sold = sold or e.stat == "sell"
			local idx = TutorialRules.nextStep(steps, step, e.stat, e.info)
			if idx ~= step then
				local facts = TutorialRules.factsOf(data)
				facts.sold, facts.home = sold, false
				step = TutorialRules.settle(steps, idx, facts)
			end
		end
		return step
	end
	local sell = {
		stat = "sell",
		apply = function(d: any)
			d.creatures.a = nil
		end,
	}
	local place = {
		stat = "place",
		apply = function(d: any)
			d.habitat.placed = { "b" }
		end,
	}
	local upgrade = {
		stat = "upgrade",
		info = { kind = "drone.speed" },
		apply = function(d: any)
			d.drone.speed = 2
		end,
	}
	local engine = {
		stat = "upgrade",
		info = { kind = "rocket.engine" },
		apply = function(d: any)
			d.rocket = { engine = 2 }
		end,
	}
	check(run(4, profile(), { sell }) == 5, "sell -> PlaceOne")
	check(run(4, profile(), { sell, place }) == 6, "sell, place -> BuyDroneUpgrade")
	check(run(4, profile(), { sell, place, upgrade }) == 7, "normal order: sell, place, upgrade finishes")
	check(run(4, profile(), { sell, upgrade }) == 5, "upgrade on PlaceOne: still PlaceOne")
	check(run(4, profile(), { sell, upgrade, place }) == 7, "upgrade before place finishes with the place")
	check(run(4, profile(), { upgrade, sell, place }) == 7, "upgrade before sell finishes with the place")
	check(run(4, profile(), { place, sell }) == 6, "place before sell: straight to BuyDroneUpgrade")
	check(run(4, profile(), { place, upgrade, sell }) == 7, "place and upgrade before sell: the sale finishes")
	check(run(4, profile(), { engine, sell, place }) == 6, "a rocket upgrade is no drone upgrade")
	check(run(3, profile(), { sell, { stat = "recall" } }) == 5, "sold before Recall: SellOne is not asked again")
	check(
		run(3, profile(), { sell, place, upgrade, { stat = "recall" } }) == 7,
		"everything done before the last landing: the landing finishes"
	)
	check(run(2, profile(), { { stat = "recall" }, place, upgrade }) == 2, "Catch3 is never skipped")
end

-- settle on load: `home` finishes Recall only, stuck players move on
do
	local F = TutorialRules.factsOf
	local data: any = { creatures = { a = {} }, habitat = { placed = { "a" } }, drone = { speed = 3 } }
	local facts = F(data)
	check(facts.placed == true and facts.droneUpgraded == true, "facts of a player who did both")
	check(TutorialRules.settle(steps, 6, facts) == 7, "stuck on BuyDroneUpgrade with an upgrade: done on load")
	check(TutorialRules.settle(steps, 5, facts) == 7, "stuck on PlaceOne with a placed creature and an upgrade: done")
	check(TutorialRules.settle(steps, 4, facts) == 4, "SellOne has no record in the profile: stays")
	check(TutorialRules.settle(steps, 3, { home = true }) == 4, "Recall with no flight running: done")
	check(TutorialRules.settle(steps, 3, { home = false }) == 3, "Recall in flight: stays")
	for _, i in { 0, 1, 2 } do
		check(
			TutorialRules.settle(steps, i, { home = true, sold = true, placed = true, droneUpgraded = true }) == i,
			`step {i} is never skipped`
		)
	end
	local fresh = F({ creatures = {}, habitat = { placed = { "ghost" } }, drone = { speed = 1, armor = 1 } })
	check(not fresh.placed and not fresh.droneUpgraded, "a placed uid that no longer exists does not count")
	for _, junk in { nil, 5, "x", { drone = 3, habitat = "x", creatures = false } } :: { any } do
		local f = F(junk)
		check(not f.placed and not f.droneUpgraded, "junk profile: nothing done")
	end
	check(TutorialRules.settle(steps, 7, facts) == 7 and TutorialRules.settle(steps, nan, facts) == 0, "end and NaN")
	check(TutorialRules.settle(nil, 6, facts) == 6 and TutorialRules.settle(steps, 6, nil) == 6, "nil input: no change")
end

-- needsFlight: SellOne / PlaceOne with nothing to use
do
	local N = TutorialRules.needsFlight
	local function own(placed: { string }, equipped: { string }, creatures: any): any
		return { creatures = creatures, habitat = { placed = placed }, companions = { equipped = equipped } }
	end
	check(N("SellOne", own({}, {}, {})) and N("PlaceOne", own({}, {}, {})), "no creature at all")
	check(not N("SellOne", own({}, {}, { a = {} })) and not N("PlaceOne", own({}, {}, { a = {} })), "a free creature")
	check(N("SellOne", own({ "a" }, {}, { a = {} })), "the only creature is in the aquarium: nothing to sell")
	check(N("SellOne", own({}, { "a" }, { a = {} })), "the only creature is a buddy: nothing to sell")
	check(not N("PlaceOne", own({}, { "a" }, { a = {} })), "a buddy can be placed")
	check(N("SellOne", own({}, {}, { a = { origin = "robux" } })), "a Robux pet can't be sold")
	check(not N("SellOne", own({ "a" }, {}, { a = {}, b = {} })), "one placed, one free")
	for _, id in { "WalkToConsole", "Launch", "Catch3", "Recall", "BuyDroneUpgrade" } do
		check(not N(id, own({}, {}, {})), id .. " never needs it")
	end
	check(not N(nil, nil) and N("SellOne", nil), "junk input")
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

-- coinDetour: the card and arrow at BuyDroneUpgrade when the coins are short
do
	local B = "BuyDroneUpgrade"
	local sellable = { a = { origin = "wild" } }
	check(TutorialRules.coinDetour(B, { coins = 50, creatures = sellable }, 50) == nil, "detour: exactly the price")
	check(TutorialRules.coinDetour(B, { coins = 99, creatures = sellable }, 50) == nil, "detour: enough coins")
	check(
		TutorialRules.coinDetour(B, { coins = 49, creatures = sellable }, 50) == "SellOne",
		"detour: one short with a sellable creature"
	)
	check(TutorialRules.coinDetour(B, { coins = 49, creatures = {} }, 50) == "Launch", "detour: one short, none")
	check(TutorialRules.coinDetour(B, {
		coins = 10,
		creatures = sellable,
		habitat = { placed = { "a" } },
	}, 50) == "Launch", "detour: only a placed creature")
	check(TutorialRules.coinDetour(B, {
		coins = 10,
		creatures = sellable,
		companions = { equipped = { "a" } },
	}, 50) == "Launch", "detour: only a buddy")
	check(
		TutorialRules.coinDetour(B, { coins = 10, creatures = { a = { origin = "robux" } } }, 50) == "Launch",
		"detour: only a Robux pet"
	)
	check(TutorialRules.coinDetour("SellOne", { coins = 1, creatures = sellable }, 50) == nil, "detour: other step")
	check(TutorialRules.coinDetour(nil, { coins = 1 }, 50) == nil, "detour: nil step")
	check(TutorialRules.coinDetour(B, { coins = 1, creatures = sellable }, nil) == nil, "detour: no price")
	check(TutorialRules.coinDetour(B, nil, 50) == "Launch", "detour: nil data")
	check(TutorialRules.coinDetour(B, { creatures = sellable }, 50) == "SellOne", "detour: coins missing")
end

if failures > 0 then
	print(("TutorialRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("TutorialRules: %d passed"):format(passed))
