--!strict
-- Unit tests for Shared/Config/Drone tierFor / nextTier / unlockText (run with lune).
-- Run from the repo root:  lune run scripts/tests/DroneTiers.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Drone = mock.require(mock.Shared.Config.Drone)
local Tech = mock.require(mock.Shared.Config.Tech)

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

check(Drone.tierFor(nil).id == "Tier1", "no tech -> Tier1")
check(Drone.tierFor(Tech.starter).id == "Tier1", "starter tech -> Tier1")
check(Drone.tierFor("Unknown").id == "Tier1", "unknown tech -> Tier1")
check(Drone.tierFor("OrbitalBooster").id == "Tier2", "OrbitalBooster -> Tier2")
check(Drone.tierFor("OrbitalBooster").model == "Tier2", "Tier2 model name")

for _, t in Drone.tiers do
	check(t.fromTech == nil or Tech.byId[t.fromTech] ~= nil, t.id .. " fromTech is a real tech")
end

local t1 = Drone.tierFor(nil)
local t2 = Drone.tierFor("OrbitalBooster")
check(Drone.nextTier(t1) == t2, "Tier1 -> Tier2 next")
check(Drone.nextTier(t2) == nil, "Tier2 is last")

local function name(id: string): string
	return Tech.byId[id].name
end
check(Drone.unlockText(t1, name) == "Unlocks with Orbital Booster", "unlock text on Tier1")
check(Drone.unlockText(t2, name) == nil, "no unlock text on last tier")

if failures > 0 then
	print(failures .. " failure(s)")
	process.exit(1)
end
print("DroneTiers: all passed")
