--!strict
-- HazardRules: server-side plausibility of a HazardHit report (pure; unit-tested in
-- scripts/tests/HazardRules.spec.luau). ExpeditionService calls canHit() with the run's
-- schedule; the client only says "hazard #id hit me".
--
-- What the server can check: the hazard exists in this run's schedule, it deals damage,
-- it was in its dangerous window by the server clock (with slack for latency), and the
-- event hasn't already dealt all its hits. What it can't check: the drone's position
-- (the server doesn't simulate flight). A cheating client can skip reports to avoid
-- damage; that only affects its own run, so it is accepted (nobody else loses anything).
local Hazards = require(script.Parent.Config.Hazards)
local HazardSchedule = require(script.Parent.HazardSchedule)

local HazardRules = {}

export type Verdict = "ok" | "unknown" | "harmless" | "early" | "late" | "spent" | "tooSoon"
export type HitLog = { [number]: { count: number, last: number } }

-- serverElapsed = os.clock() - run.startedAt on the server.
function HazardRules.canHit(
	events: { HazardSchedule.Event },
	hazardId: number,
	serverElapsed: number,
	hits: HitLog
): Verdict
	local e = events[hazardId]
	if not e or e.id ~= hazardId then
		return "unknown"
	end
	if e.damage <= 0 then
		return "harmless"
	end
	if serverElapsed < e.t0 - Hazards.hitSlackEarly then
		return "early"
	end
	if serverElapsed > e.t1 + Hazards.hitSlackLate then
		return "late"
	end
	local h = Hazards.byId[e.kind]
	local log = hits[hazardId]
	if log then
		if log.count >= (h.maxHits or 1) then
			return "spent"
		end
		if serverElapsed - log.last < (h.hitGap or 0) then
			return "tooSoon"
		end
	end
	return "ok"
end

-- Record an accepted hit (call only after canHit returned "ok").
function HazardRules.record(hits: HitLog, hazardId: number, serverElapsed: number)
	local log = hits[hazardId]
	if log then
		log.count += 1
		log.last = serverElapsed
	else
		hits[hazardId] = { count = 1, last = serverElapsed }
	end
end

return HazardRules
