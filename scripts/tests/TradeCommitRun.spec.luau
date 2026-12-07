--!strict
-- Unit tests for Shared/TradeCommitRun (guarded trade commit step, #306; run with lune).
-- Run from the repo root:  lune run scripts/tests/TradeCommitRun.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local TradeCommitRun = mock.require(mock.Shared.TradeCommitRun)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local logged: { string } = {}
local function log(msg: string)
	table.insert(logged, msg)
end

local function run(notify: () -> (), commit: () -> (boolean, string?), finishErr: boolean?): (any, any, any)
	local act = { committing = false }
	local seen: any = {}
	local ok, why = TradeCommitRun.run(act, {
		notify = function()
			seen.committingInNotify = act.committing
			notify()
		end,
		commit = function(): (boolean, string?)
			seen.committingInCommit = act.committing
			return commit()
		end,
		finish = function(okF: boolean, reasonF: string?)
			seen.finished = true
			seen.ok, seen.reason, seen.committingInFinish = okF, reasonF, act.committing
			if finishErr then
				error("finish boom")
			end
		end,
		log = log,
	})
	seen.committingAfter = act.committing
	return ok, why, seen
end

-- normal
do
	local ok, why, seen = run(function() end, function()
		return true, nil
	end)
	check(ok == true and why == nil, "normal: ok")
	check(seen.committingInNotify and seen.committingInCommit, "normal: committing while notify + commit run")
	check(seen.finished and seen.ok == true and seen.committingInFinish == false, "normal: finish after clear")
	check(seen.committingAfter == false, "normal: committing cleared")
end

-- a throwing push still commits and closes
do
	table.clear(logged)
	local committed = false
	local ok, _, seen = run(function()
		error("push boom")
	end, function()
		committed = true
		return true, nil
	end)
	check(ok == true and committed, "push error: commit still runs")
	check(seen.finished and seen.committingAfter == false, "push error: closed, committing cleared")
	check(#logged == 1, "push error: logged")
end

-- a throwing commit is a failure, still closes
do
	table.clear(logged)
	local ok, why, seen = run(function() end, function(): (boolean, string?)
		error("commit boom")
	end)
	check(ok == false and why == "failed", "commit error: failed")
	check(seen.finished and seen.ok == false and seen.reason == "failed", "commit error: finish told failed")
	check(seen.committingAfter == false, "commit error: committing cleared")
end

-- a refusal keeps its reason; a missing reason becomes "failed"
do
	local ok, why = run(function() end, function()
		return false, "left"
	end)
	check(ok == false and why == "left", "refusal: reason kept")
	local ok2, why2 = run(function() end, function()
		return false, nil
	end)
	check(ok2 == false and why2 == "failed", "refusal without reason: failed")
end

-- a throwing finish is logged; committing is already cleared
do
	table.clear(logged)
	local ok, _, seen = run(function() end, function()
		return true, nil
	end, true)
	check(ok == true and seen.committingAfter == false and #logged == 1, "finish error: logged, committing cleared")
end

print(("TradeCommitRun: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
