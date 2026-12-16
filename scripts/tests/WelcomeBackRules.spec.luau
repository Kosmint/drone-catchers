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

-- toast width (#885): phone numbers from the issue (design px at scale 1: screen 750 wide,
-- SHOP right edge 215, wallet left edge 562)
check(R.toastWidth(1280, nil, nil, 1) == 560, "nothing to measure keeps 560")
check(R.toastWidth(1920, 300, 1600, 1.25) == 560, "wide PC keeps 560")
local w = R.toastWidth(750, 215, 562, 1)
check(w == 2 * (375 - 215 - 8), "phone: limited by SHOP, got " .. w)
check(375 - w / 2 >= 215 + 8, "phone: clear of SHOP")
check(375 + w / 2 <= 562 - 8, "phone: clear of wallet")
local w2 = R.toastWidth(750 * 0.65, 215 * 0.65, 562 * 0.65, 0.65)
check(math.abs(w2 - w) < 0.001, "scale independent")
check(R.toastWidth(800, 790, nil, 1) == 120, "never below the minimum")
check(R.toastWidth(1280, nil, 900, 1) == 2 * (900 - 640 - 8), "wallet only")

print(string.format("WelcomeBackRules: %d passed, %d failed", passed, failures))
process.exit(if failures == 0 then 0 else 1)
