--!strict
-- Unit tests for Shared/Config/Rocket tierFor + visualStage (run with lune).
-- Run from the repo root:  lune run scripts/tests/RocketTiers.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Rocket = mock.require(mock.Shared.Config.Rocket)
local Tech = mock.require(mock.Shared.Config.Tech)
local Upgrades = mock.require(mock.Shared.Config.Upgrades)

local ENGINE_MAX = Upgrades.rocket.engine.maxLevel

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- tiers picked by engine level alone (no fromTech), sorted by fromEngine
local engineTiers: { any } = {}
for _, t in Rocket.tiers do
	if t.fromTech == nil then
		table.insert(engineTiers, t)
	end
end
table.sort(engineTiers, function(a, b)
	return a.fromEngine < b.fromEngine
end)
check(#engineTiers >= 1, "there is at least one engine tier")

-- 1. the first tier is the fallback for a low level / no tech
check(Rocket.tierFor(1).id == engineTiers[1].id, "tierFor(1) = first tier")
check(Rocket.tierFor(1, nil).id == engineTiers[1].id, "tierFor(1, nil) = first tier")

-- 2. each engine tier starts at its fromEngine; one level below is the previous tier
for i, tier in engineTiers do
	check(Rocket.tierFor(tier.fromEngine).id == tier.id, tier.id .. " starts at its fromEngine")
	if i > 1 then
		check(
			Rocket.tierFor(tier.fromEngine - 1).id == engineTiers[i - 1].id,
			"one level below " .. tier.id .. " is " .. engineTiers[i - 1].id
		)
	end
end

-- 3. a maxed engine picks the highest engine tier, never a fromTech tier
check(Rocket.tierFor(ENGINE_MAX).id == engineTiers[#engineTiers].id, "tierFor(max engine) = highest engine tier")
check(Rocket.tierFor(ENGINE_MAX).fromTech == nil, "tierFor(max engine) never returns a fromTech tier")

-- 4. a tech with its own tier wins at every engine level
local techTier = nil
for _, t in Rocket.tiers do
	if t.fromTech == "OrbitalBooster" then
		techTier = t
	end
end
check(techTier ~= nil, "OrbitalBooster has a Rocket tier")
if techTier then
	for level = 1, ENGINE_MAX do
		check(
			Rocket.tierFor(level, "OrbitalBooster").id == techTier.id,
			"OrbitalBooster, engine " .. level .. " = " .. techTier.id
		)
	end
end

-- 5. unknown / starter / empty tech behave like nil
check(Rocket.tierFor(ENGINE_MAX, "Nope").id == Rocket.tierFor(ENGINE_MAX).id, "unknown tech behaves like nil")
check(Rocket.tierFor(ENGINE_MAX, "Chemical").id == Rocket.tierFor(ENGINE_MAX).id, "Chemical behaves like nil")
check(Rocket.tierFor(ENGINE_MAX, "").id == Rocket.tierFor(ENGINE_MAX).id, "empty tech behaves like nil")

-- 6. visualStage counts how many engineVisuals levels are reached, at least 1
local ev = Rocket.engineVisuals
check(Rocket.visualStage(0) == 1, "visualStage(0) = 1")
check(Rocket.visualStage(1) == 1, "visualStage(1) = 1")
for i, lvl in ev do
	check(Rocket.visualStage(lvl) == i, "visualStage(" .. lvl .. ") = " .. i)
end
check(Rocket.visualStage(ENGINE_MAX) == #ev, "visualStage(max engine) = #engineVisuals")
for level = 0, ENGINE_MAX do
	check(Rocket.visualStage(level) >= 1, "visualStage is never 0 at level " .. level)
end

-- 7. every tier with fromTech names a tech that exists in Config/Tech
for _, t in Rocket.tiers do
	if t.fromTech ~= nil then
		check(Tech.byId[t.fromTech] ~= nil, t.id .. " fromTech '" .. t.fromTech .. "' exists in Tech")
	end
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("RocketTiers: all tests passed")
