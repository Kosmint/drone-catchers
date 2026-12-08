--!strict
-- Unit tests for Shared/WelcomeBackRules (#766). Run: lune run scripts/tests/WelcomeBackRules.spec.luau
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local R = mock.require(mock.Shared.WelcomeBackRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

check(not R.shouldShowCard(5), "5 s: no card")
check(not R.shouldShowCard(599), "599 s: no card")
check(R.shouldShowCard(600), "10 min: card")
check(R.shouldShowCard(7200), "2 h: card")
check(R.toastCoins(0.4) == nil, "0.4 coins rounds to nothing")
check(R.toastCoins(1) == 1, "1 coin")
check(R.toastCoins(2.6) == 3, "rounds")

print(string.format("WelcomeBackRules: %d passed, %d failed", passed, failures))
process.exit(if failures == 0 then 0 else 1)
