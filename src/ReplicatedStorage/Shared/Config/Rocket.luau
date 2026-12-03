--!strict
-- Rocket: Stage 4 launch sequence data (contract #150; plan/00_GAME_DESIGN.md §3, §5b).
-- Models live in ReplicatedStorage.Assets.Rockets.<model> (Studio, #151): PrimaryPart `Body`,
-- attachments `Exhaust1..n` and `DroneBay`, folders `Stage1..4` shown by engine level.
-- The launch pad is Workspace.Base.LaunchPad with a `RocketMount` attachment and a `Console` part.

-- fromTech: a tier given by Propulsion Tech (Config/Tech, data.rocket.tech), not by engine level
export type Tier = { id: string, model: string, fromEngine: number, fromTech: string? }

local Rocket = {}

-- propulsion tiers by engine upgrade level (highest `fromEngine` <= level wins)
Rocket.tiers = {
	{ id = "T1", model = "T1", fromEngine = 1 }, -- scrappy
	{ id = "T2", model = "T2", fromEngine = 10 }, -- clean
	-- Chapter 2 look (lead, Studio v372): white/violet, cyan orbital band, four boosters (#337)
	{ id = "T3", model = "T3", fromEngine = 1, fromTech = "OrbitalBooster" },
} :: { Tier }

-- engine levels where the model shows one more stage of engines/fins/lights (Stage1..4)
Rocket.engineVisuals = { 1, 5, 10, 20 }

Rocket.countdownSeconds = 3

-- timing mini-game (Shared/LaunchRules): the bar sweeps 0 -> 1 -> 0 at `speed` cycles/s;
-- sweet spot = 0.5 +- sweetWidth/2 (Perfect), good = 0.5 +- goodWidth/2, else Bad
Rocket.minigame = {
	baseSpeed = 0.9,
	perChapter = 0.12,
	sweetWidth = 0.12,
	goodWidth = 0.36,
	timeout = 4, -- no press by then = Good (never fails the launch)
	minPress = 0.2, -- a press faster than this is not a real reaction -> Good
	clockSlack = 0.6, -- reported press time vs the server's own clock
}

-- ignition -> drone deployed (the run clock starts at deploy). 7 s since #353 (2026-12-01): the
-- rocket is seen leaving the island, entering a cloud layer and coming out above it before the
-- cloud curtain closes. The server reads this too (run.startedAt = launch + ascentSeconds).
Rocket.ascentSeconds = 7
Rocket.blendSeconds = 1.2 -- ascent camera -> flight camera

-- ascent debris (Stage 4 #155): off in Chapter 1. `count` pieces per ascent (AscentDebris builds
-- them from the run seed); a hit lowers the run's max altitude by `altitudePenalty` (a fraction),
-- at most `maxHits` times per run (server-validated by AscentService).
Rocket.debris = { fromChapter = 2, count = 5, altitudePenalty = 0.03, maxHits = 3 }

-- the tier for an engine level and propulsion tech (data.rocket.tech; nil = the starter tech).
-- A tech with its own tier always shows it; otherwise the engine level picks a fromTech-less tier.
function Rocket.tierFor(engineLevel: number, tech: string?): Tier
	if tech then
		for _, t in Rocket.tiers do
			if t.fromTech == tech then
				return t
			end
		end
	end
	local best = Rocket.tiers[1]
	for _, t in Rocket.tiers do
		if t.fromTech == nil and engineLevel >= t.fromEngine and t.fromEngine >= best.fromEngine then
			best = t
		end
	end
	return best
end

-- how many Stage folders are visible at this engine level (1..#engineVisuals)
function Rocket.visualStage(engineLevel: number): number
	local n = 0
	for _, lvl in Rocket.engineVisuals do
		if engineLevel >= lvl then
			n += 1
		end
	end
	return math.max(1, n)
end

return Rocket
