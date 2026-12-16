--!strict
-- Unit tests for Shared/ToastQueue (run with lune).
-- Run from the repo root:  lune run scripts/tests/ToastQueue.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local ToastQueue = mock.require(mock.Shared.ToastQueue)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function new()
	return ToastQueue.new({ seconds = 4, seenAfter = 2, settle = 0.4, max = 4 })
end

-- free: shows at once, for its time, then nil
do
	local q = new()
	check(q:step(0.1, false) == nil, "empty queue shows nothing")
	q:push("a")
	check(q:step(0.1, false) == "a", "free base: shows at once")
	check(q:step(3.8, false) == "a", "still showing at 3.9 s")
	check(q:step(0.2, false) == nil, "gone after 4 s")
end

-- dedupe and FIFO
do
	local q = new()
	q:push("a")
	q:push("b")
	q:push("a")
	check(q:step(0.1, false) == "a", "FIFO: a first")
	q:push("a")
	q:push("b")
	check(q:step(4, false) == "b", "FIFO: b next, duplicates ignored")
	check(q:step(4, false) == nil, "nothing left")
end

-- max 4 waiting: the oldest is dropped
do
	local q = new()
	for _, t in { "1", "2", "3", "4", "5" } do
		q:push(t)
	end
	check(q:step(0.1, false) == "2", "oldest waiting dropped")
end

-- blocked: nothing shows, settle after it opens
do
	local q = new()
	q:push("a")
	check(q:step(1, true) == nil, "blocked: nothing")
	check(q:step(0.3, false) == nil, "settle: not yet at 0.3 s")
	check(q:step(0.2, false) == "a", "settle done: shows")
end

-- interrupted before seenAfter: comes back for its full time
do
	local q = new()
	q:push("a")
	check(q:step(0.1, false) == "a", "shows")
	check(q:step(1.5, false) == "a", "1.6 s visible")
	check(q:step(0.1, true) == nil, "panel opens")
	check(q:step(0.5, false) == "a", "back after settle")
	check(q:step(3.4, false) == "a", "full time again (3.4 s)")
	check(q:step(0.7, false) == nil, "gone after 4 s")
end

-- interrupted after seenAfter: counts as seen
do
	local q = new()
	q:push("a")
	q:step(0.1, false)
	q:step(2.5, false)
	check(q:step(0.1, true) == nil, "panel opens after 2 s")
	check(q:step(1, false) == nil, "seen: does not come back")
end

-- a toast pushed while blocked waits behind a returning one
do
	local q = new()
	q:push("a")
	q:step(0.1, false)
	q:step(0.1, true)
	q:push("b")
	check(q:step(0.5, false) == "a", "returned toast first")
end

if failures > 0 then
	print(("ToastQueue: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("ToastQueue: %d passed"):format(passed))
