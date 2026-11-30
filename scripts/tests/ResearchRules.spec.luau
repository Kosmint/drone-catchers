--!strict
-- Unit tests for Config/Research + Shared/ResearchRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/ResearchRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Research = mock.require(Shared.Config.Research)
local ResearchRules = mock.require(Shared.ResearchRules)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function profile(coins: number, done: { string }?, active: any?): any
	local d: { [string]: boolean } = {}
	for _, id in done or {} do
		d[id] = true
	end
	return { coins = coins, research = { done = d, active = active or false } }
end

-- config sanity
do
	local seen: { [string]: boolean } = {}
	local branches: { [string]: boolean } = {}
	for _, b in Research.branches do
		branches[b.id] = true
	end
	for _, n in Research.nodes do
		check(not seen[n.id], "unique id " .. n.id)
		seen[n.id] = true
		check(branches[n.branch] == true, n.id .. " has a known branch")
		check(n.cost > 0 and n.seconds >= 600 and n.seconds <= 8 * 3600, n.id .. " cost>0, 10 min..8 h")
		check(n.effect.value ~= 0, n.id .. " has an effect")
	end
	-- prerequisites exist and the graph is acyclic (every node resolves in dependency order)
	local resolved: { [string]: boolean } = {}
	local progress = true
	while progress do
		progress = false
		for _, n in Research.nodes do
			if not resolved[n.id] then
				local ok = true
				for _, r in n.requires do
					check(Research.byId[r] ~= nil, n.id .. " requires a known node " .. r)
					if not resolved[r] then
						ok = false
					end
				end
				if ok then
					resolved[n.id] = true
					progress = true
				end
			end
		end
	end
	for _, n in Research.nodes do
		check(resolved[n.id] == true, n.id .. " is reachable (no cycle)")
	end
	-- the whole tree stays within the caps
	local all: { string } = {}
	for _, n in Research.nodes do
		table.insert(all, n.id)
	end
	local t = ResearchRules.effects(profile(0, all))
	for key, v in t do
		local cap = Research.caps[key]
		check(cap ~= nil, key .. " has a cap")
		check(cap == nil or v <= cap, key .. " within cap")
	end
	check(t.evolveTime == nil, "pending effects are not applied")
end

-- canStart: prerequisites, coins, one job
do
	local now = 1000
	check(ResearchRules.canStart(profile(0), "Nope", now).reason == "unknown", "unknown id")
	check(ResearchRules.canStart(profile(0), "EfficientCells", now).reason == "coins", "not enough coins")
	local ok = ResearchRules.canStart(profile(10000), "EfficientCells", now)
	check(ok.ok and ok.cost == 400 and ok.seconds == 600, "start with enough coins")
	check(ResearchRules.canStart(profile(10000), "ReinforcedHull", now).reason == "locked", "prerequisite missing")
	check(ResearchRules.canStart(profile(10000, { "EfficientCells" }), "ReinforcedHull", now).ok, "prerequisite done")
	check(
		ResearchRules.canStart(profile(10000, { "EfficientCells" }), "EfficientCells", now).reason == "done",
		"no repeat"
	)
	local busy = profile(10000, {}, { id = "BetterLenses", endsAt = now + 50 })
	check(ResearchRules.canStart(busy, "EfficientCells", now).reason == "busy", "one job at a time")
	check(ResearchRules.canStart(profile(10000), "QuickEvolve", now).reason == "soon", "pending research can't start")
	check(ResearchRules.status(busy, "BetterLenses", now) == "active", "status active")
end

-- timers
do
	local d = profile(0, {}, { id = "BetterLenses", endsAt = 1500 })
	check(ResearchRules.remaining(d, 1000) == 500, "remaining")
	check(ResearchRules.remaining(d, 2000) == 0, "remaining never negative")
	check(not ResearchRules.isFinished(d, 1000) and ResearchRules.isFinished(d, 1500), "finished at endsAt")
	check(ResearchRules.speedUp(d, 1000, 0.5) == 1250, "potion halves the remaining time")
	check(ResearchRules.speedUp(profile(0), 1000, 0.5) == nil, "no job, no speed-up")
	check(ResearchRules.speedUp(d, 1000, 5) == 1000, "fraction clamps to 1")
	check(ResearchRules.active(profile(0, {}, { id = "Bogus", endsAt = 5 })) == nil, "unknown active id is ignored")
end

-- effects feed the existing maths
do
	local d = profile(
		0,
		{ "EfficientCells", "ReinforcedHull", "MarketContacts", "LongTermStorage", "BetterLenses", "WideBeam" }
	)
	local t = ResearchRules.effects(d)
	local stats = ResearchRules.droneStats({ battery = 100, armor = 3, scanner = 50, beamRange = 20, speed = 1 }, t)
	check(math.abs(stats.battery - 110) < 1e-9, "battery +10%")
	check(stats.armor == 4, "hull +1")
	check(math.abs(stats.scanner - 55) < 1e-9, "scanner +10%")
	check(math.abs(stats.beamRange - 22) < 1e-9, "beam range +10%")
	check(stats.speed == 1, "speed untouched")
	check(math.abs(ResearchRules.sellMult(t) - 1.1) < 1e-9, "sell +10%")
	check(ResearchRules.offlineCapAdd(t) == 3600, "offline cap +1 h")
	check(ResearchRules.incomeMult({}) == 1, "no research = x1")
	check(ResearchRules.sellMult(ResearchRules.effects(nil)) == 1, "nil data is safe")
end

if failures > 0 then
	print(("%d failure(s)"):format(failures))
	process.exit(1)
end
print("ResearchRules.spec: all passed")
