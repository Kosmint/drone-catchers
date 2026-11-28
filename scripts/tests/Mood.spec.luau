--!strict
-- Unit tests for Shared/Mood + Shared/CatchRules (Stage 3 contract #58).
-- Run from the repo root:  lune run scripts/tests/Mood.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Mood = mock.require(mock.Shared.Mood)
local CatchRules = mock.require(mock.Shared.CatchRules)

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

do
	Mood.reset()
	local s, tri = Mood.evaluate(0)
	check(s == "Calm" and not tri, "starts calm")

	Mood.request("Battery", "Tension", nil, 0)
	check((Mood.evaluate(1)) == "Tension", "one tension request")

	Mood.request("Lightning", "Danger", 2, 1)
	check((Mood.evaluate(2)) == "Danger", "danger beats tension")
	check((Mood.evaluate(3.5)) == "Tension", "timed danger expires, tension stays")
	check(Mood.sources().Lightning == nil, "expired request removed")

	Mood.request("Battery", "Calm", nil, 4)
	check((Mood.evaluate(4)) == "Calm", "same source replaces its request")

	Mood.request("Pred", "Tension", nil, 5)
	Mood.release("Pred")
	check((Mood.evaluate(5)) == "Calm", "release drops the request")

	Mood.triumph(4, 10)
	local _, t1 = Mood.evaluate(12)
	local _, t2 = Mood.evaluate(14.5)
	check(t1 and not t2, "triumph lasts its seconds")

	Mood.request("X", "Danger", nil, 20)
	Mood.reset()
	check((Mood.evaluate(20)) == "Calm", "reset clears everything")
end

do
	local rarity = { resist = 3 }
	check(CatchRules.resistFor({}, rarity) == 3, "no resistMult -> rarity resist")
	check(CatchRules.resistFor({ resistMult = 2 }, rarity) == 6, "Heavy x2")
	check(CatchRules.resistFor(nil, rarity) == 3, "nil creature -> rarity resist")
	check(CatchRules.resistFor({ resistMult = 0 }, rarity) >= 0.3, "resistMult has a floor")
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("Mood: all tests passed")
