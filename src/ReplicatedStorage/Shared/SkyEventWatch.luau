--!strict
-- SkyEventWatch (Stage 8): pure poll logic for the "EVENT ACTIVE" HUD chip (SkyEventChip).
-- Decides when a poll should raise the "event started" toast and what the toast says.
--
--   newStart(prev, cur, firstPoll)  -> true when `cur` is an occurrence that was not on at the last
--                                      poll. The first poll after joining (or after the chapter
--                                      changed) never counts: an event already running is no news.
--   toastText(o)                    -> "Star Shower in Edge of Space for 6 min!" (nil if unknown id)
--   chipMode(o, nextO, now, atBase) -> "active" | "next" | "hidden"
--
-- Covered by scripts/tests/SkyEventWatch.spec.luau.

local Shared = script.Parent
local SkyEvents = require(Shared.Config.SkyEvents)
local SkyEventFormat = require(Shared.SkyEventFormat)

export type Occurrence = SkyEventFormat.Occurrence

local SkyEventWatch = {}

SkyEventWatch.NEXT_SHOW_SECONDS = 60 * 60 -- the base chip shows "Next:" only when it is this close

local function same(a: Occurrence, b: Occurrence): boolean
	return a.id == b.id
		and a.chapter == b.chapter
		and a.zone == b.zone
		and a.startsAt == b.startsAt
		and a.endsAt == b.endsAt
		and a.window == b.window
end

function SkyEventWatch.newStart(prev: Occurrence?, cur: Occurrence?, firstPoll: boolean): boolean
	if firstPoll or not cur then
		return false
	end
	if prev and same(prev, cur) then
		return false
	end
	return true
end

function SkyEventWatch.toastText(o: Occurrence?): string?
	if not o then
		return nil
	end
	local event = SkyEvents.byId[o.id]
	if not event then
		return nil
	end
	local minutes = math.max(1, math.floor((o.endsAt - o.startsAt) / 60 + 0.5))
	return string.format("%s in %s for %d min!", event.name, SkyEventFormat.zoneName(o.chapter, o.zone), minutes)
end

function SkyEventWatch.chipMode(active: Occurrence?, nextO: Occurrence?, now: number, atBase: boolean): string
	if active and now >= active.startsAt and now < active.endsAt then
		return "active"
	end
	if atBase and nextO and nextO.startsAt > now and nextO.startsAt - now <= SkyEventWatch.NEXT_SHOW_SECONDS then
		return "next"
	end
	return "hidden"
end

return SkyEventWatch
