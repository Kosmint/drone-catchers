--!strict
-- Unit tests for Shared/RocketSanity (run with lune).
-- Run from the repo root:  lune run scripts/tests/RocketSanity.spec.luau

local process = require("@lune/process")
local roblox = require("@lune/roblox")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RocketSanity = mock.require(mock.Shared.RocketSanity)

local CFrame = roblox.CFrame
local Vector3 = roblox.Vector3

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- the real T1/T2 layout: a 16-long cylinder lying on its side (Orientation 0,0,90), centre 10.7
-- above the pivot at the base; booster bells at x = +-4
local pivot = CFrame.new(0, -0.7, 0)
local bodyCF = CFrame.new(0, 10, 0) * CFrame.Angles(0, 0, math.rad(90))
local function input(atts: { any }): any
	return { pivot = pivot, bodyCFrame = bodyCF, bodySize = Vector3.new(16, 6, 6), footprint = 5.5, attachments = atts }
end
local function at(rel: any, rot: any?): any
	return pivot * CFrame.new(rel) * (rot or CFrame.new())
end
local right = CFrame.lookAt(Vector3.new(0, 0, 0), Vector3.new(1, 0, 0))

local good = {
	{ name = "Exhaust1", world = at(Vector3.new(0, -0.1, 0)) },
	{ name = "Exhaust2", world = at(Vector3.new(-4, 0.95, 0)) },
	{ name = "Exhaust3", world = at(Vector3.new(4, 0.95, 0)) },
	{ name = "DroneBay", world = at(Vector3.new(0, 16.7, 3.1), right) },
}
check(#RocketSanity.check(input(good)) == 0, "the fixed layout passes")

-- the old, broken layout (attachments placed in the body's local frame): must fail
local bodyAt = function(localPos: any): any
	return bodyCF * CFrame.new(localPos)
end
local broken = {
	{ name = "Exhaust1", world = bodyAt(Vector3.new(0, -10.8, 0)) }, -- 10.8 studs to the right, mid-body
	{ name = "DroneBay", world = bodyAt(Vector3.new(0, 6, 3.1)) }, -- 6 studs to the left, mid-body
}
local p = RocketSanity.check(input(broken))
local joined = table.concat(p, " | ")
check(string.find(joined, "Exhaust1 is", 1, true) ~= nil, "broken exhaust: too high")
-- a booster may end higher than the core (lower half of the body is fine), but not up top
local highBooster = { good[1], good[4], { name = "Exhaust2", world = at(Vector3.new(-4, 5, 0)) } }
check(#RocketSanity.check(input(highBooster)) == 0, "a booster exhaust on the lower half passes")
local topBooster = { good[1], good[4], { name = "Exhaust2", world = at(Vector3.new(-4, 15, 0)) } }
check(#RocketSanity.check(input(topBooster)) == 1, "a booster exhaust up top is caught")
check(string.find(joined, "outside the rocket footprint", 1, true) ~= nil, "broken exhaust: outside the footprint")
check(string.find(joined, "does not point down", 1, true) ~= nil, "broken exhaust: wrong direction")
check(string.find(joined, "DroneBay", 1, true) ~= nil, "broken drone bay reported")

-- single faults
local sideways =
	{ { name = "Exhaust1", world = at(Vector3.new(0, -0.1, 0), CFrame.Angles(0, 0, math.rad(90))) }, good[4] }
check(#RocketSanity.check(input(sideways)) == 1, "an exhaust pointing sideways is caught")
local lowBay = { good[1], { name = "DroneBay", world = at(Vector3.new(0, 6, 3.1), right) } }
check(#RocketSanity.check(input(lowBay)) == 1, "a drone bay on the lower half is caught")
local floatingBay = { good[1], { name = "DroneBay", world = at(Vector3.new(0, 16.7, 9), right) } }
check(#RocketSanity.check(input(floatingBay)) == 1, "a drone bay out in the air is caught")
check(#RocketSanity.check(input({ good[4] })) == 1, "no exhaust is caught")
check(#RocketSanity.check(input({ good[1] })) == 1, "no drone bay is caught")
check(#RocketSanity.check(input({ good[1], good[4], good[4] })) == 1, "two drone bays are caught")

if failures > 0 then
	print(("RocketSanity: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("RocketSanity: %d passed"):format(passed))
