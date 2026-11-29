--!strict
-- Unit tests for Shared/CreatureLook (run with lune).
-- Run from the repo root:  lune run scripts/tests/CreatureLook.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CreatureLook = mock.require(mock.Shared.CreatureLook)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- clampStage: anything odd is stage 1, real stages clamp to 1..3
check(CreatureLook.clampStage(nil) == 1, "nil -> 1")
check(CreatureLook.clampStage("2") == 1, "string -> 1")
check(CreatureLook.clampStage(0 / 0) == 1, "NaN -> 1")
check(CreatureLook.clampStage(0) == 1, "0 -> 1")
check(CreatureLook.clampStage(-5) == 1, "negative -> 1")
check(CreatureLook.clampStage(1) == 1, "1 -> 1")
check(CreatureLook.clampStage(2) == 2, "2 -> 2")
check(CreatureLook.clampStage(2.9) == 2, "2.9 floors to 2")
check(CreatureLook.clampStage(3) == 3, "3 -> 3")
check(CreatureLook.clampStage(99) == 3, "99 -> 3")
check(CreatureLook.clampStage(math.huge) == 3, "inf -> 3")

-- scaleFor grows with the stage
check(CreatureLook.scaleFor(1) == 1, "stage 1 scale 1")
check(CreatureLook.scaleFor(2) > CreatureLook.scaleFor(1), "stage 2 bigger than 1")
check(CreatureLook.scaleFor(3) > CreatureLook.scaleFor(2), "stage 3 bigger than 2")
check(CreatureLook.scaleFor(nil) == 1, "unknown stage scale 1")
check(CreatureLook.scaleFor(3) <= 1.5, "stage 3 stays a sane size")

-- apply removes only the folders above the stage
local function fakeModel()
	local destroyed: { [string]: boolean } = {}
	local children: { [string]: any } = {}
	for _, name in { "Stage2", "Stage3" } do
		children[name] = {
			Destroy = function()
				destroyed[name] = true
			end,
		}
	end
	local model = {
		FindFirstChild = function(_self: any, name: string)
			if destroyed[name] then
				return nil
			end
			return children[name]
		end,
	}
	return model, destroyed
end
do
	local m, gone = fakeModel()
	CreatureLook.apply(m :: any, 1)
	check(gone.Stage2 == true and gone.Stage3 == true, "stage 1 removes Stage2 and Stage3")
end
do
	local m, gone = fakeModel()
	CreatureLook.apply(m :: any, 2)
	check(gone.Stage2 == nil and gone.Stage3 == true, "stage 2 keeps Stage2, removes Stage3")
end
do
	local m, gone = fakeModel()
	CreatureLook.apply(m :: any, 3)
	check(gone.Stage2 == nil and gone.Stage3 == nil, "stage 3 keeps both")
end
do
	local m, gone = fakeModel()
	CreatureLook.apply(m :: any, "junk")
	check(gone.Stage2 == true and gone.Stage3 == true, "junk stage acts as stage 1")
end
do -- a template without stage folders is fine
	local ok = pcall(function()
		CreatureLook.apply(
			{
				FindFirstChild = function()
					return nil
				end,
			} :: any,
			1
		)
	end)
	check(ok, "no stage folders: no error")
end

print(("CreatureLook: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
