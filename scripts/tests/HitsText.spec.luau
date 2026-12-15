--!strict
-- Unit tests for Shared/HitsText (#861). Run: lune run scripts/tests/HitsText.spec.luau
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local H = mock.require(mock.Shared.HitsText)
local Upgrades = mock.require(mock.Shared.Config.Upgrades)

local failures, passed = 0, 0
local function eq(a: string, b: string, msg: string)
	if a == b then
		passed += 1
	else
		failures += 1
		print(`FAIL: {msg}: got "{a}", want "{b}"`)
	end
end

local u = Upgrades.drone.armor
local function at(l: number): string
	return H.change(u.value, l, u.maxLevel)
end

eq(H.count(1), "1 hit", "singular")
eq(H.count(2), "2 hits", "plural")
eq(at(1), "1 hit · next hit at Lv 4", "lv1")
eq(at(2), "1 hit · next hit at Lv 4", "lv2")
eq(at(3), "1 hit -> 2 hits", "lv3 gains")
eq(at(4), "2 hits · next hit at Lv 7", "lv4 already 2")
eq(at(25), "9 hits", "max")
eq(
	H.change(function(l)
		return l
	end, 1, 5),
	"1 hit -> 2 hits",
	"gain on next level"
)
eq(
	H.change(function(_)
		return 1
	end, 1, 5),
	"1 hit",
	"never gains"
)

print(`HitsText: {passed} passed, {failures} failed`)
process.exit(if failures == 0 then 0 else 1)
