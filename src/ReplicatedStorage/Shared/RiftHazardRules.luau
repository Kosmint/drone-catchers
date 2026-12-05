--!strict
-- RiftHazardRules (Stage 11 #563): the server's check of a client-reported rift hazard hit.
-- Pure. The client draws and detects the hazards (RiftHazardTimeline); the server only accepts a
-- reported hit that is in its own seed-built schedule (RiftHazards.build), once per hazard, while
-- the server clock is inside the hazard's hit window plus latency slack. Hits are client-reported
-- like normal hazards (contract plan/01_ARCHITECTURE.md §4b: a modified client never takes one);
-- this only stops a client from claiming hits that never existed or replaying one.
--
--   canHit(list, id, sinceOpen, hits) -> Verdict
--     list       the rift's hazards (RiftHazards.build), sorted, list[n].id == ID_OFFSET + n
--     id         the reported hazard id
--     sinceOpen  os.clock() - rift.openAt on the server
--     hits       { [id]: true } hazards already counted in this rift
--   SLACK_EARLY / SLACK_LATE: the same latency slack as normal hazards (Config/Hazards)
--
-- Unit tests: scripts/tests/RiftHazardRules.spec.luau.

local Shared = script.Parent
local Hazards = require(Shared.Config.Hazards)
local RiftHazards = require(Shared.RiftHazards)
local RiftHazardTimeline = require(Shared.RiftHazardTimeline)

export type Verdict = "ok" | "bad" | "unknown" | "early" | "late" | "spent"

local RiftHazardRules = {}

RiftHazardRules.SLACK_EARLY = Hazards.hitSlackEarly -- seconds before `at` a hit may arrive
RiftHazardRules.SLACK_LATE = Hazards.hitSlackLate -- seconds after the hit window it may arrive

local function finite(v: any): number?
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return nil
end

function RiftHazardRules.canHit(list: { any }?, id: any, sinceOpen: number?, hits: { [number]: boolean }?): Verdict
	local t = finite(sinceOpen)
	if type(hits) ~= "table" or t == nil or not RiftHazards.isHazardId(id) or id % 1 ~= 0 then
		return "bad"
	end
	local h = RiftHazards.get(list :: any, id)
	local at = if h then finite(h.at) else nil
	if not h or at == nil then
		return "unknown"
	end
	if hits[id] then
		return "spent"
	end
	if t < at - RiftHazardRules.SLACK_EARLY then
		return "early"
	end
	if t > at + RiftHazardTimeline.HIT_TIME + RiftHazardRules.SLACK_LATE then
		return "late"
	end
	return "ok"
end

return RiftHazardRules
