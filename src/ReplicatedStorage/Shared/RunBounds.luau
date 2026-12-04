--!strict
-- RunBounds: server plausibility bounds for a run (pure, no Roblox APIs).
-- ExpeditionService uses them to reject catches that come too fast or from zones
-- the drone can't have reached yet, and to cap the reported peak altitude (also by the
-- server's own evidence: evidenceCeiling) and to decide which sky event a run flew through
-- (eventFlownThrough, progress #463).
-- Unit tests: scripts/tests/RunBounds.spec.luau (run with lune).
--
-- Reachability: the drone starts at `flight.deployAltitude` and its speed is capped
-- at `flight.maxSpeed * speedMult` (FlightController.update), so after `elapsed`
-- seconds it can't be higher than deployAltitude + maxSpeed * speedMult * elapsed.
-- `elapsed` is server time since RequestLaunch, which is always >= the client's
-- flight time (the flight starts after the launch reply), so the bound only errs
-- in the player's favour. Slack covers bobbing and frame steps.
local Balance = require(script.Parent.Config.Balance)
local Chapters = require(script.Parent.Config.Chapters)
local SkyEventSchedule = require(script.Parent.SkyEventSchedule)

local F = Balance.flight
local E = Balance.expedition
-- studs kept below a zone's top by evidenceCeiling (0.1 stud = 1 demo unit; the km readout
-- rounds down to 0.1 km, so this stays just under the next zone's kmFrom)
local ZONE_TOP_MARGIN = 1

local RunBounds = {}

-- Highest altitude (studs) the drone can have reached `elapsed` seconds after launch.
function RunBounds.maxReach(elapsed: number, speedMult: number): number
	local t = math.max(0, elapsed)
	return F.deployAltitude + F.maxSpeed * speedMult * E.reachSpeedSlack * t + E.reachSlackStuds
end

-- Could the beam reach a creature living at or above `zoneFrom` by now?
-- The beam reaches `beamRange` studs above the drone.
function RunBounds.canReachZone(zoneFrom: number, elapsed: number, speedMult: number, beamRange: number): boolean
	return zoneFrom <= RunBounds.maxReach(elapsed, speedMult) + beamRange
end

-- Reported peak altitude, capped by what is reachable and by the rocket limit.
function RunBounds.clampPeak(peak: number, elapsed: number, speedMult: number, maxAltitude: number): number
	return math.clamp(peak, 0, math.min(maxAltitude, RunBounds.maxReach(elapsed, speedMult)))
end

-- Server evidence for the peak (#278): the highest zone the run has an accepted catch or hazard
-- hit in. Returns the ceiling (studs) for the reported peak: just below the top of the zone that
-- holds `evidenceY` (so evidence in one zone never counts as entering the next one), or the top
-- of the last zone. No evidence (nil) = the first zone. `zones` = Config/Chapters zones, low to high.
function RunBounds.evidenceCeiling(zones: { Chapters.Zone }, evidenceY: number?): number
	local n = #zones
	if n == 0 then
		return 0
	end
	local y = if evidenceY then evidenceY else zones[1].from
	for i, z in zones do
		if y < z.to then
			return if i < n then z.to - ZONE_TOP_MARGIN else z.to
		end
	end
	return zones[n].to
end

-- Sky event a run really flew through without a hit (#463, ProgressEvents "hazardSurvived"):
-- the first occurrence that overlaps the flight window [deployAt, endAt) (unix seconds) in a
-- zone the server has evidence the drone reached. endAt <= deployAt = the run ended before the
-- deploy (recalled during the ascent): nothing. evidenceY = highest flight-space y of an
-- accepted catch or hit (nil = none: only the bottom zone counts), so a catch in the event's
-- zone counts as reaching it. Unknown zones never count.
function RunBounds.eventFlownThrough(
	events: { SkyEventSchedule.Occurrence },
	zones: { Chapters.Zone },
	deployAt: number,
	endAt: number,
	evidenceY: number?
): string?
	if not (endAt > deployAt) or #zones == 0 then
		return nil
	end
	local top = if evidenceY then evidenceY else zones[1].from
	for _, o in events do
		if o.startsAt < endAt and o.endsAt > deployAt then
			for _, z in zones do
				if z.id == o.zone and top >= z.from then
					return o.id
				end
			end
		end
	end
	return nil
end

-- Minimum seconds between two separate catches: a pull takes resist / beamStrength
-- seconds; `resistGapFactor` (< 1) is lag slack.
function RunBounds.minCatchGap(resist: number, beamStrength: number): number
	return math.max(E.minCatchGap, resist / beamStrength * E.resistGapFactor)
end

return RunBounds
