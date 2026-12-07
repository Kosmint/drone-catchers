--!strict
-- Unit tests for Shared/RiftRules (Stage 11 #499, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftRules = mock.require(mock.Shared.RiftRules)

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

-- A scripted rng that returns the given values in order, then 1 forever (never hits).
local function seq(values: { number }): () -> number
	local i = 0
	return function(): number
		i += 1
		return values[i] or 1
	end
end

-- effectiveOdds: base odds at luck 1, divided by luck, floored at minOdds (default 2)
do
	check(RiftRules.effectiveOdds(500, 1) == 500, "odds 500 at luck 1 -> 500")
	check(RiftRules.effectiveOdds(500, 1, 2) == 500, "default minOdds 2 does not lift 500")
	check(RiftRules.effectiveOdds(500, 2.5) == 200, "odds 500 at luck 2.5 -> 200")
	check(RiftRules.effectiveOdds(500, 50) == 10, "odds 500 at luck 50 -> 10")
	check(RiftRules.effectiveOdds(100, 50) == 2, "odds 100 at luck 50 hits the 2 floor")
	check(RiftRules.effectiveOdds(50, 50) == 2, "odds 50 at luck 50 (1) is floored to 2")
	check(RiftRules.effectiveOdds(10, 1, 5) == 10, "custom minOdds 5 does not lift 10")
	check(RiftRules.effectiveOdds(10, 1, 20) == 20, "custom minOdds 20 lifts 10 to 20")
	check(RiftRules.effectiveOdds(1, 1, 1) == 1, "custom minOdds 1 keeps 1")
	check(RiftRules.effectiveOdds(10, 1, nan) == 10, "bad minOdds falls back to 2")
end

-- effectiveOdds: bad luck counts as 1
do
	check(RiftRules.effectiveOdds(500, nil) == 500, "nil luck -> 500")
	check(RiftRules.effectiveOdds(500, 0) == 500, "luck 0 -> 500")
	check(RiftRules.effectiveOdds(500, -2) == 500, "negative luck -> 500")
	check(RiftRules.effectiveOdds(500, nan) == 500, "NaN luck -> 500")
	check(RiftRules.effectiveOdds(500, math.huge) == 500, "infinite luck -> 500")
end

-- effectiveOdds: bad odds never roll
do
	check(RiftRules.effectiveOdds(nil, 2) == math.huge, "nil odds -> huge")
	check(RiftRules.effectiveOdds(0, 2) == math.huge, "0 odds -> huge")
	check(RiftRules.effectiveOdds(-5, 2) == math.huge, "negative odds -> huge")
	check(RiftRules.effectiveOdds(nan, 2) == math.huge, "NaN odds -> huge")
	check(RiftRules.effectiveOdds(math.huge, 2) == math.huge, "infinite odds -> huge")
end

-- roll: nothing hits, only R1 hits, highest tier wins, bad entries skipped
do
	local idx, id = RiftRules.roll(nil, 1, seq({ 0.1 }))
	check(idx == 0 and id == nil, "nil tiers -> (0, nil)")

	idx, id = RiftRules.roll({}, 1, seq({ 0.1 }))
	check(idx == 0 and id == nil, "empty tiers -> (0, nil)")

	idx, id = RiftRules.roll({ { id = "R1", odds = 100 }, { id = "R2", odds = 200 } }, 1, seq({ 0.9, 0.9 }))
	check(idx == 0 and id == nil, "nothing hits -> (0, nil)")

	idx, id = RiftRules.roll({ { id = "R1", odds = 500 }, { id = "R2", odds = 2500 } }, 1, seq({ 0.5, 0.001 }))
	check(idx == 1 and id == "R1", "only R1 hits -> (1, R1)")

	idx, id = RiftRules.roll({
		{ id = "R1", odds = 2 },
		{ id = "R2", odds = 2 },
		{ id = "R3", odds = 2 },
		{ id = "R4", odds = 2 },
		{ id = "R5", odds = 2 },
	}, 1, seq({ 0.1 }))
	check(idx == 5 and id == "R5", "R1 and R5 both hit, R5 (highest) wins")

	idx, id = RiftRules.roll({ { id = "R1", odds = 2 }, { id = "R5", odds = 2 }, "junk" }, 1, seq({ 0.1 }))
	check(idx == 2 and id == "R5", "a non-table tier entry is skipped, R5 wins")

	idx, id = RiftRules.roll({ { id = "R1", odds = 2 }, { odds = 2 } }, 1, seq({ 0.1 }))
	check(idx == 1 and id == "R1", "a tier with no id is skipped, R1 wins")

	idx, id = RiftRules.roll({ { id = "R1", odds = 100 } }, 50, seq({ 0.4 }))
	check(idx == 1 and id == "R1", "luck 50: odds 100 floored to 2, rng 0.4 hits")

	idx, id = RiftRules.roll({ { id = "R1", odds = 100 } }, 1, seq({ 0.4 }))
	check(idx == 0 and id == nil, "luck 1: odds 100, rng 0.4 does not hit")

	idx, id = RiftRules.roll({ { id = "R1", odds = 2 } }, 1, nil :: any)
	check(idx == 0 and id == nil, "bad rng -> (0, nil)")
end

-- roll statistical check: 200,000 rolls, luck 1, R1 share within +-15% of 1/500
do
	math.randomseed(20261204)
	local rng = function(): number
		return math.random()
	end
	local N = 200000
	local r1 = 0
	for _ = 1, N do
		local idx = RiftRules.roll({ { id = "R1", odds = 500 }, { id = "R2", odds = 2500 } }, 1, rng)
		if idx == 1 then
			r1 += 1
		end
	end
	local share = r1 / N
	check(math.abs(share - 1 / 500) <= (1 / 500) * 0.15, ("R1 share %.5f within +-15%% of 1/500"):format(share))
end

-- announceLevel
do
	check(RiftRules.announceLevel(0) == "none", "index 0 -> none")
	check(RiftRules.announceLevel(1) == "none", "index 1 -> none")
	check(RiftRules.announceLevel(2) == "none", "index 2 -> none")
	check(RiftRules.announceLevel(3) == "server", "index 3 -> server")
	check(RiftRules.announceLevel(4) == "server", "index 4 -> server")
	check(RiftRules.announceLevel(5) == "server", "index 5 -> server")
	check(RiftRules.announceLevel(6) == "global", "index 6 -> global")
	check(RiftRules.announceLevel(9) == "global", "index 9 -> global")
	check(RiftRules.announceLevel(nil) == "none", "nil -> none")
	check(RiftRules.announceLevel(nan) == "none", "NaN -> none")
	check(RiftRules.announceLevel(-1) == "none", "negative -> none")
	check(RiftRules.announceLevel("x" :: any) == "none", "string -> none")
	check(RiftRules.announceLevel({} :: any) == "none", "table -> none")
end

-- ejected
do
	check(RiftRules.ejected(3, 3) == true, "hits == maxHits ejects")
	check(RiftRules.ejected(4, 3) == true, "hits > maxHits ejects")
	check(RiftRules.ejected(2, 3) == false, "hits < maxHits does not eject")
	check(RiftRules.ejected(0, 3) == false, "0 hits does not eject")
	check(RiftRules.ejected(-1, 3) == false, "negative hits does not eject")
	check(RiftRules.ejected(nil, 3) == false, "nil hits -> false")
	check(RiftRules.ejected(nan, 3) == false, "NaN hits -> false")
	check(RiftRules.ejected(math.huge, 3) == false, "infinite hits -> false")
	check(RiftRules.ejected(2, nil) == false, "nil maxHits -> false")
	check(RiftRules.ejected(2, nan) == false, "NaN maxHits -> false")
	check(RiftRules.ejected(2, 0) == false, "maxHits 0 -> false")
	check(RiftRules.ejected(2, math.huge) == false, "infinite maxHits -> false")
	check(RiftRules.ejected(2, -3) == false, "negative maxHits -> false")
end

-- duration
do
	check(RiftRules.duration(90) == 90, "90 stays 90")
	check(RiftRules.duration(60) == 60, "60 stays 60")
	check(RiftRules.duration(120) == 120, "120 stays 120")
	check(RiftRules.duration(61) == 61, "61 stays 61")
	check(RiftRules.duration(0) == 60, "0 clamps to 60")
	check(RiftRules.duration(-10) == 60, "negative clamps to 60")
	check(RiftRules.duration(59) == 60, "59 clamps to 60")
	check(RiftRules.duration(121) == 120, "121 clamps to 120")
	check(RiftRules.duration(1000) == 120, "1000 clamps to 120")
	check(RiftRules.duration(nil) == 90, "nil -> 90")
	check(RiftRules.duration(nan) == 90, "NaN -> 90")
	check(RiftRules.duration(math.huge) == 90, "infinite -> 90")
	check(RiftRules.duration(-math.huge) == 90, "-infinite -> 90")
end

-- takeGoalCard (#580): the goal card on the first `limit` rifts, counted in rifts.goalCards
do
	local rifts: any = { seen = {} }
	check(RiftRules.takeGoalCard(rifts, 2) == true, "goal card: 1st rift shows")
	check(rifts.goalCards == 1, "goal card: counted 1")
	check(RiftRules.takeGoalCard(rifts, 2) == true, "goal card: 2nd rift shows")
	check(rifts.goalCards == 2, "goal card: counted 2")
	check(RiftRules.takeGoalCard(rifts, 2) == false, "goal card: 3rd rift hidden")
	check(rifts.goalCards == 2, "goal card: count stays at the limit")
	for _, junk in { 0 / 0, math.huge, -math.huge, -3, "1", {} } :: { any } do
		local r: any = { goalCards = junk }
		check(RiftRules.takeGoalCard(r, 2) == true and r.goalCards == 1, "goal card: junk count -> 0 shown")
	end
	local frac: any = { goalCards = 1.7 }
	check(RiftRules.takeGoalCard(frac, 2) == true and frac.goalCards == 2, "goal card: fraction floors")
	local big: any = { goalCards = 99 }
	check(RiftRules.takeGoalCard(big, 2) == false and big.goalCards == 99, "goal card: past the limit stays")
	local ok, err = pcall(function()
		check(RiftRules.takeGoalCard(nil, 2) == false, "goal card: nil rifts")
		check(RiftRules.takeGoalCard("x" :: any, 2) == false, "goal card: string rifts")
		for _, lim in { nil, 0, -1, 0 / 0, math.huge, "2" } :: { any } do
			local r: any = {}
			check(RiftRules.takeGoalCard(r, lim) == false and r.goalCards == nil, "goal card: junk limit shows nothing")
		end
	end)
	check(ok, "goal card: junk never errors: " .. tostring(err))
end

if failures > 0 then
	print(("RiftRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("RiftRules: %d passed"):format(passed))
