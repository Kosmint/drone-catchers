--!strict
-- Unit tests for Shared/GentleStart (#748). Run: lune run scripts/tests/GentleStart.spec.luau
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local G = mock.require(mock.Shared.GentleStart)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function profile(runs: number, tut: any): any
	return { stats = { totalRuns = runs }, tutorial = tut }
end
local running = function(step: number)
	return { started = true, done = false, skipped = false, step = step }
end

check(G.isActive(profile(0, running(0))), "fresh player is protected")
check(G.isActive(profile(1, running(2))), "flight 2 protected")
check(G.isActive(profile(5, running(2))), "catch step pending after 5 flights: protected")
check(not G.isActive(profile(5, running(3))), "catch step done, 5 flights: not protected")
check(G.isActive(profile(1, running(5))), "first 2 flights protected even if catch step done")
check(not G.isActive(profile(2, running(3))), "2 flights + catch done: normal")
check(not G.isActive(profile(9, { started = true, done = true, step = 7 })), "tutorial done: normal")
check(not G.isActive(profile(9, { started = true, skipped = true, step = 0 })), "skipped: normal")
check(not G.isActive(profile(9, { started = false, step = 0 })), "old player, never started: normal")
check(not G.isActive(profile(9, nil)), "no tutorial table: normal")
check(not G.isActive(nil), "nil data")
check(G.isActive({ tutorial = running(0) }), "missing stats = 0 runs")
for _, step in { 0, 2 } do
	for _, runs in { 0, 1, 2, 9 } do
		check(G.isActive(profile(runs, running(step))), `step {step}, {runs} runs: protected`)
	end
	check(not G.isActive(profile(10, running(step))), `step {step}, 10 runs: off`)
	check(not G.isActive(profile(11, running(step))), `step {step}, 11 runs: off`)
end

local s = { armor = 1, battery = 90 }
local m = G.apply(s, 1)
check(s.armor == 3 and s.battery == 112.5 and m == 1.3, "apply raises hull, battery, count")
local s2 = { armor = 5, battery = 100 }
check(G.apply(s2, 1.3) == 1.3 and s2.armor == 5, "apply never lowers hull")

print(`GentleStart: {passed} passed, {failures} failed`)
process.exit(if failures == 0 then 0 else 1)
