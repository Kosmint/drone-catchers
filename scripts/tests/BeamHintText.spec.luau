--!strict
-- Unit tests for Shared/BeamHintText (#749). Run: lune run scripts/tests/BeamHintText.spec.luau
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local B = mock.require(mock.Shared.BeamHintText)

local failures, passed = 0, 0
local function eq(a: string, b: string, msg: string)
	if a == b then
		passed += 1
	else
		failures += 1
		print(`FAIL: {msg}: got "{a}", want "{b}"`)
	end
end

eq(B.pcHint({ "Space" }, 3), "Hold Space or the left mouse button on 3 creatures to catch them.", "space only")
eq(B.pcHint({ "MouseButton1" }, 3), "Hold the left mouse button on 3 creatures to catch them.", "mouse only")
eq(
	B.pcHint({ "Space", "MouseButton1" }, 3),
	"Hold Space or the left mouse button on 3 creatures to catch them.",
	"space + mouse"
)
eq(B.pcHint({ "F13" }, 3), "Hold the left mouse button on 3 creatures to catch them.", "unknown key")
eq(
	B.pcHint({ "LeftShift", "RightShift", "E" }, 3),
	"Hold Shift or E or the left mouse button on 3 creatures to catch them.",
	"shift dedupe, letter"
)

print(`BeamHintText: {passed} passed, {failures} failed`)
process.exit(if failures == 0 then 0 else 1)
