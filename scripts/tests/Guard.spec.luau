--!strict
-- Unit tests for Shared/Util/Guard (remote argument validation; run with lune).
-- Run from the repo root:  lune run scripts/tests/Guard.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Guard = mock.require(mock.Shared.Util.Guard)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local NAN = 0 / 0
local INF = math.huge

-- number
do
	check(Guard.number(0), "number: 0 ok")
	check(Guard.number(-5.5), "number: negative float ok")
	check(not Guard.number(NAN), "number: NaN rejected")
	check(not Guard.number(INF), "number: +inf rejected")
	check(not Guard.number(-INF), "number: -inf rejected")
	check(not Guard.number("5"), "number: numeric string rejected")
	check(not Guard.number(nil), "number: nil rejected")
	check(not Guard.number(true), "number: boolean rejected")
	check(not Guard.number({}), "number: table rejected")
	check(Guard.number(1, 1, 10), "number: min edge inclusive")
	check(Guard.number(10, 1, 10), "number: max edge inclusive")
	check(not Guard.number(0.999, 1, 10), "number: below min rejected")
	check(not Guard.number(10.001, 1, 10), "number: above max rejected")
	check(Guard.number(-3, -5, -1), "number: negative range ok")
	check(not Guard.number(-6, -5, -1), "number: below negative min rejected")
	check(Guard.number(1e9, 0), "number: only min given")
	check(not Guard.number(-1, 0), "number: only min, below")
	check(Guard.number(-1e9, nil, 0), "number: only max given")
	check(not Guard.number(1, nil, 0), "number: only max, above")
end

-- int
do
	check(Guard.int(0), "int: 0 ok")
	check(Guard.int(-7), "int: negative ok")
	check(not Guard.int(1.5), "int: 1.5 rejected")
	check(not Guard.int(NAN), "int: NaN rejected")
	check(not Guard.int(INF), "int: inf rejected")
	check(not Guard.int(-INF), "int: -inf rejected")
	check(not Guard.int("3"), "int: string rejected")
	check(Guard.int(5, 5, 5), "int: min == max edge")
	check(not Guard.int(6, 1, 5), "int: above max rejected")
	check(not Guard.int(0, 1, 5), "int: below min rejected")
end

-- string
do
	check(Guard.string(""), "string: empty ok")
	check(Guard.string("hello"), "string: normal ok")
	check(not Guard.string(5), "string: number rejected")
	check(not Guard.string(nil), "string: nil rejected")
	check(not Guard.string({}), "string: table rejected")
	check(Guard.string(string.rep("a", 64)), "string: default max 64 inclusive")
	check(not Guard.string(string.rep("a", 65)), "string: 65 chars rejected by default")
	check(Guard.string(string.rep("a", 10), 10), "string: custom max edge ok")
	check(not Guard.string(string.rep("a", 11), 10), "string: custom max + 1 rejected")
	check(Guard.string(string.rep("a", 200), 200), "string: custom larger max ok")
end

-- oneOf
do
	local lookup = { speed = 1, range = { x = 1 } }
	check(Guard.oneOf("speed", lookup), "oneOf: known key ok")
	check(Guard.oneOf("range", lookup), "oneOf: known key with table value ok")
	check(not Guard.oneOf("nope", lookup), "oneOf: unknown key rejected")
	check(not Guard.oneOf(1, { 10, 20 }), "oneOf: non-string rejected even if key exists")
	check(not Guard.oneOf(nil, lookup), "oneOf: nil rejected")
	local long = string.rep("a", 65)
	check(not Guard.oneOf(long, { [long] = true }), "oneOf: key longer than 64 rejected")
	local ok64 = string.rep("a", 64)
	check(Guard.oneOf(ok64, { [ok64] = true }), "oneOf: 64 char key ok")
end

-- boolean
do
	check(Guard.boolean(true), "boolean: true ok")
	check(Guard.boolean(false), "boolean: false ok")
	check(not Guard.boolean(nil), "boolean: nil rejected")
	check(not Guard.boolean(0), "boolean: 0 rejected")
	check(not Guard.boolean("true"), "boolean: string rejected")
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("Guard: all tests passed")
