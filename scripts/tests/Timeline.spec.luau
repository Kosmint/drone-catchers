--!strict
-- Unit tests for Shared/Timeline (Stage 11 #506, run with lune).
-- Run from the repo root:  lune run scripts/tests/Timeline.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Timeline = mock.require(mock.Shared.Timeline)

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

-- sorting: stable order for equal times
do
	local order: { string } = {}
	local tl = Timeline.new({
		{
			at = 2,
			run = function()
				table.insert(order, "b")
			end,
		},
		{
			at = 1,
			run = function()
				table.insert(order, "a")
			end,
		},
		{
			at = 2,
			run = function()
				table.insert(order, "c")
			end,
		},
		{
			at = 0,
			run = function()
				table.insert(order, "z")
			end,
		},
	})
	tl:skip()
	check(
		#order == 4 and order[1] == "z" and order[2] == "a" and order[3] == "b" and order[4] == "c",
		"steps run sorted by at, stable for equal times"
	)
end

-- run fires exactly once, even with a big dt jump
do
	local count = 0
	local tl = Timeline.new({
		{
			at = 1,
			run = function()
				count += 1
			end,
		},
		{
			at = 2,
			run = function()
				count += 1
			end,
		},
		{
			at = 3,
			run = function()
				count += 1
			end,
		},
	})
	tl:advance(100)
	check(count == 3, "big dt fires every run exactly once")
	tl:advance(100)
	check(count == 3, "advancing again after the jump does not re-run")
end

-- run receives its at as the t argument
do
	local received: { number } = {}
	local tl = Timeline.new({ {
		at = 7,
		run = function(t: number)
			table.insert(received, t)
		end,
	} })
	tl:advance(100)
	check(#received == 1 and received[1] == 7, "run gets its at as t")
end

-- update alpha: start, middle, end
do
	local alphas: { number } = {}
	local tl = Timeline.new({
		{
			at = 1,
			untilT = 4,
			update = function(alpha: number)
				table.insert(alphas, alpha)
			end,
		},
	})
	tl:advance(1)
	tl:advance(1)
	tl:advance(1)
	tl:advance(1)
	check(#alphas == 4, "update called on each advance while active")
	check(math.abs(alphas[1] - 0) < 1e-9, "update starts at alpha 0")
	check(math.abs(alphas[2] - 1 / 3) < 1e-9, "update middle alpha 1/3")
	check(math.abs(alphas[3] - 2 / 3) < 1e-9, "update middle alpha 2/3")
	check(math.abs(alphas[4] - 1) < 1e-9, "update ends at alpha 1")
end

-- a jump past an update finishes it with a single 1
do
	local alphas: { number } = {}
	local tl = Timeline.new({
		{
			at = 0,
			untilT = 4,
			update = function(alpha: number)
				table.insert(alphas, alpha)
			end,
		},
	})
	tl:advance(10)
	check(#alphas == 1 and math.abs(alphas[1] - 1) < 1e-9, "a jump finishes an update with one alpha 1")
end

-- update is not called after its until has passed
do
	local alphas: { number } = {}
	local tl = Timeline.new({
		{
			at = 0,
			untilT = 1,
			update = function(alpha: number)
				table.insert(alphas, alpha)
			end,
		},
	})
	tl:advance(1)
	tl:advance(1)
	tl:advance(1)
	check(#alphas == 1, "update stops once until is reached")
end

-- seek forward runs everything between now and t; seek backwards does nothing
do
	local count = 0
	local tl = Timeline.new({ {
		at = 5,
		run = function()
			count += 1
		end,
	} })
	tl:seek(10)
	check(count == 1 and tl:time() == 10, "seek forward fires runs in order")
	tl:seek(3)
	check(count == 1 and tl:time() == 10, "seek backwards does nothing")
	tl:seek(10)
	check(count == 1 and tl:time() == 10, "seek to the same time does nothing")
end

-- skip seeks to the end and fires everything
do
	local count = 0
	local tl = Timeline.new({
		{
			at = 1,
			run = function()
				count += 1
			end,
		},
		{
			at = 10,
			run = function()
				count += 1
			end,
		},
	})
	tl:skip()
	check(count == 2, "skip fires every run")
	check(tl:time() == 10 and tl:isDone(), "skip reaches the end and is done")
end

-- onDone is called exactly once
do
	local done = 0
	local tl = Timeline.new({ { at = 2, run = function() end } })
	tl:onDone(function()
		done += 1
	end)
	tl:skip()
	tl:skip()
	tl:advance(1)
	check(done == 1, "onDone fires exactly once")
end

do
	local done = 0
	local tl = Timeline.new({ { at = 1, run = function() end } })
	tl:onDone(function()
		done += 1
	end)
	tl:advance(5)
	check(done == 1, "onDone fires once when advancing past the end")
end

-- an erroring step does not stop the rest, and is listed in errors()
do
	local ran: { string } = {}
	local tl = Timeline.new({
		{
			at = 0,
			run = function()
				error("run boom")
			end,
		},
		{
			at = 1,
			run = function()
				table.insert(ran, "a")
			end,
		},
		{
			at = 2,
			untilT = 3,
			update = function()
				error("update boom")
			end,
		},
		{
			at = 3,
			run = function()
				table.insert(ran, "b")
			end,
		},
	})
	tl:skip()
	check(#ran == 2 and ran[1] == "a" and ran[2] == "b", "a step erroring does not stop later steps")
	local errs = tl:errors()
	check(#errs == 2, "both step errors are recorded")
end

-- bad dt does nothing
do
	local count = 0
	local tl = Timeline.new({ {
		at = 1,
		run = function()
			count += 1
		end,
	} })
	tl:advance(nan)
	tl:advance(-1)
	tl:advance(math.huge)
	tl:advance(-math.huge)
	check(count == 0 and tl:time() == 0 and not tl:isDone(), "bad dt (NaN, negative, inf) does nothing")
	tl:advance(0)
	check(count == 0 and tl:time() == 0, "zero dt moves nothing")
end

-- time / length / isDone
do
	local tl = Timeline.new({ { at = 1 }, { at = 3 } })
	check(tl:length() == 3, "length is the last step's at")
	check(tl:time() == 0, "time starts at 0")
	check(not tl:isDone(), "not done before the end")
	tl:advance(1)
	check(tl:time() == 1 and not tl:isDone(), "time 1, not done")
	tl:advance(2)
	check(tl:isDone(), "done at the last step")
end

do
	local tl = Timeline.new({ { at = 1, untilT = 5, update = function() end } })
	check(tl:length() == 5, "length uses until when it is later than at")
end

do
	local tl = Timeline.new({})
	check(tl:length() == 0 and tl:isDone(), "an empty timeline is immediately done")
end

if failures > 0 then
	print(("Timeline: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("Timeline: %d passed"):format(passed))
