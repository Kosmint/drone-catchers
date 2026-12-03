--!strict
-- SkyEventRules (Stage 8): what an active Sky Event does to a run. Pure; used by the server
-- (authority: modifier rolls, luck, conditional spawns) and the client (HUD, Observatory).
--
-- A run takes a SNAPSHOT of the schedule at launch (snapshot): the event on now plus any that
-- start before the run can end. The server keeps it in the run record and sends it with the
-- launch reply, so client and server use the same list for the whole run even if the world
-- clock moves on. Boosts only apply inside the event's zone and time window.
-- The server NEVER takes an event list from a client: it builds the snapshot itself and keeps it
-- in the run record. `verify` exists for client-side use and tests (it only keeps entries that
-- exactly match the timetable).
-- Wiring (#283): ExpeditionService snapshots at launch, turns it into SpawnGen per-zone inputs
-- with zoneInputs (condition + luck per zone at launch time) and rolls catch modifiers with
-- mergeMults(hazard mults, modifierMults(snapshot, zone, now)).
--   snapshot(chapter, now, horizon)           -> { Occurrence }
--   activeIn(events, zoneId, at)              -> { Occurrence } on in that zone at `at`
--   modifierMults(events, zoneId, at)         -> { [modifierId] = mult } (overlaps take the max)
--   luck(events, zoneId, at)                  -> multiplier >= 1 (overlaps take the max)
--   combinedLuck(baseLuck, eventLuck)         -> base * event, capped by Balance.luck.cap
--   conditionAt(events, zoneId, at)           -> event id on in that zone at `at` (conditional
--                                                creatures of that zone), first one wins
--   zoneInputs(events, chapter, at, baseLuck) -> SpawnGen.ZoneInputs: { [zoneId] = { eventId, luck } }
--                                                for every zone of the chapter (luck = combinedLuck)
--   timeLeft(o, now)                          -> seconds until it ends (0 when over)
--   verify(list)                              -> keeps only entries identical to the timetable
-- Covered by scripts/tests/SkyEvents.spec.luau.

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local SkyEvents = require(Shared.Config.SkyEvents)
local SkyEventSchedule = require(Shared.SkyEventSchedule)

local SkyEventRules = {}

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function SkyEventRules.snapshot(chapter: number, now: number, horizon: number): { SkyEventSchedule.Occurrence }
	local out: { SkyEventSchedule.Occurrence } = {}
	if not finite(now) then
		return out
	end
	local h = if finite(horizon) then math.max(0, horizon) else 0
	local w0 = SkyEventSchedule.windowOf(now)
	local w1 = SkyEventSchedule.windowOf(now + h)
	local maxWindows = math.ceil(h / SkyEvents.schedule.windowSeconds) + 1
	for w = w0, math.min(w1, w0 + maxWindows) do
		local o = SkyEventSchedule.eventIn(chapter, w)
		if o and o.endsAt > now and o.startsAt <= now + h then
			table.insert(out, o)
		end
	end
	return out
end

function SkyEventRules.verify(list: any): { SkyEventSchedule.Occurrence }
	local out: { SkyEventSchedule.Occurrence } = {}
	if type(list) ~= "table" then
		return out
	end
	for _, o in list do
		if type(o) == "table" and finite(o.chapter) and finite(o.window) then
			local real = SkyEventSchedule.eventIn(o.chapter, o.window)
			if real and SkyEventSchedule.same(real, o) then
				table.insert(out, real)
			end
		end
	end
	return out
end

function SkyEventRules.activeIn(
	events: { SkyEventSchedule.Occurrence },
	zoneId: string?,
	at: number
): { SkyEventSchedule.Occurrence }
	local out: { SkyEventSchedule.Occurrence } = {}
	if not finite(at) then
		return out
	end
	for _, o in events do
		if at >= o.startsAt and at < o.endsAt and (zoneId == nil or o.zone == zoneId) then
			table.insert(out, o)
		end
	end
	return out
end

function SkyEventRules.modifierMults(
	events: { SkyEventSchedule.Occurrence },
	zoneId: string,
	at: number
): { [string]: number }
	local out: { [string]: number } = {}
	for _, o in SkyEventRules.activeIn(events, zoneId, at) do
		local e = SkyEvents.byId[o.id]
		if e then
			for modifierId, mult in e.modifiers do
				if finite(mult) and mult > 0 and (out[modifierId] == nil or mult > out[modifierId]) then
					out[modifierId] = mult
				end
			end
		end
	end
	return out
end

-- Merge two modifier multiplier maps (e.g. hazards + sky events): overlaps take the max.
function SkyEventRules.mergeMults(a: { [string]: number }, b: { [string]: number }): { [string]: number }
	local out: { [string]: number } = table.clone(a)
	for k, v in b do
		if finite(v) and v > 0 and (out[k] == nil or v > out[k]) then
			out[k] = v
		end
	end
	return out
end

function SkyEventRules.luck(events: { SkyEventSchedule.Occurrence }, zoneId: string, at: number): number
	local best = 1
	for _, o in SkyEventRules.activeIn(events, zoneId, at) do
		local e = SkyEvents.byId[o.id]
		local l = e and e.luck
		if l and finite(l) and l > best then
			best = l
		end
	end
	return best
end

function SkyEventRules.combinedLuck(baseLuck: number, eventLuck: number): number
	local b = if finite(baseLuck) and baseLuck >= 1 then baseLuck else 1
	local e = if finite(eventLuck) and eventLuck >= 1 then eventLuck else 1
	return math.min(b * e, Balance.luck.cap)
end

function SkyEventRules.conditionAt(events: { SkyEventSchedule.Occurrence }, zoneId: string, at: number): string?
	local on = SkyEventRules.activeIn(events, zoneId, at)
	return if on[1] then on[1].id else nil
end

-- SpawnGen per-zone inputs (#283) at `at` (the launch): every zone of the chapter gets its
-- conditional event (or nil) and its luck (base luck x the zone's event luck, capped).
function SkyEventRules.zoneInputs(
	events: { SkyEventSchedule.Occurrence },
	chapter: number,
	at: number,
	baseLuck: number
): { [string]: { eventId: string?, luck: number } }
	local out: { [string]: { eventId: string?, luck: number } } = {}
	local ok, ch = pcall(Chapters.get, chapter)
	if not ok or not ch then
		return out
	end
	for _, z in ch.zones do
		out[z.id] = {
			eventId = SkyEventRules.conditionAt(events, z.id, at),
			luck = SkyEventRules.combinedLuck(baseLuck, SkyEventRules.luck(events, z.id, at)),
		}
	end
	return out
end

function SkyEventRules.timeLeft(o: SkyEventSchedule.Occurrence?, now: number): number
	if not o or not finite(now) then
		return 0
	end
	return math.max(0, o.endsAt - now)
end

return SkyEventRules
