--!strict
-- ObservatoryRules (Stage 8 #286): pure helpers for the Observatory sky map panel and wall screen.
-- No instances, no remotes: everything comes from SkyEventSchedule (the shared world timetable).
-- Covered by scripts/tests/ObservatoryRules.spec.luau.
--   zoneRows(chapter, now)          -> { ZoneRow } top zone first (like the flight column)
--   upcomingList(chapter, now)      -> { Occurrence } next `SkyEvents.upcomingCount` events not yet on
--   rareHint(chapter, now, horizon) -> RareHint?  rarest creature an event within `horizon` s unlocks
--   countdown(seconds)              -> "4m 05s" / "1h 02m"

local Shared = script.Parent
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local SkyEvents = require(Shared.Config.SkyEvents)
local SkyEventSchedule = require(Shared.SkyEventSchedule)

export type ZoneRow = {
	zoneId: string,
	name: string,
	active: SkyEventSchedule.Occurrence?,
}

export type RareHint = {
	creatureId: string,
	eventId: string,
	startsAt: number,
	active: boolean,
}

local ObservatoryRules = {}

ObservatoryRules.hintHorizon = 3600 -- "today's rare sighting" looks one hour ahead

function ObservatoryRules.countdown(seconds: number): string
	if seconds ~= seconds then
		return "0s"
	end
	seconds = math.max(0, math.ceil(seconds))
	if seconds >= 3600 then
		return string.format("%dh %02dm", seconds // 3600, (seconds % 3600) // 60)
	elseif seconds >= 60 then
		return string.format("%dm %02ds", seconds // 60, seconds % 60)
	end
	return string.format("%ds", seconds)
end

function ObservatoryRules.zoneRows(chapter: number, now: number): { ZoneRow }
	local ok, ch = pcall(Chapters.get, chapter)
	if not ok or not ch then
		return {}
	end
	local active = SkyEventSchedule.active(chapter, now)
	local rows: { ZoneRow } = {}
	for i = #ch.zones, 1, -1 do -- highest zone first
		local z = ch.zones[i]
		table.insert(rows, {
			zoneId = z.id,
			name = z.name,
			active = if active and active.zone == z.id then active else nil,
		})
	end
	return rows
end

-- the next events that have not started yet (the active one is shown on its zone instead)
function ObservatoryRules.upcomingList(chapter: number, now: number): { SkyEventSchedule.Occurrence }
	local out: { SkyEventSchedule.Occurrence } = {}
	for _, o in SkyEventSchedule.upcoming(chapter, now, SkyEvents.upcomingCount + 1) do
		if o.startsAt > now and #out < SkyEvents.upcomingCount then
			table.insert(out, o)
		end
	end
	return out
end

function ObservatoryRules.rareHint(chapter: number, now: number, horizon: number?): RareHint?
	local window = horizon or ObservatoryRules.hintHorizon
	local best: RareHint? = nil
	local bestRank = -1
	local roster = Creatures.inChapter(chapter) -- only this chapter's creatures (#336)
	for _, o in SkyEventSchedule.upcoming(chapter, now, 20) do
		if o.startsAt > now + window then
			break
		end
		local def = SkyEvents.byId[o.id]
		local luckBoost = def ~= nil and (def.luck or 1) > 1
		for _, c in roster do
			-- boosted = only spawns during this event, or its zone has better luck during it
			-- Secrets (#602) are never hinted: their conditions stay hidden
			if
				c.rarity ~= "Secret"
				and (c.condition == o.id or (luckBoost and c.zone == o.zone and c.condition == nil))
			then
				local r = Rarities.byId[c.rarity]
				local rank = if r then r.rank else 0
				if rank > bestRank then
					bestRank = rank
					best = {
						creatureId = c.id,
						eventId = o.id,
						startsAt = o.startsAt,
						active = o.startsAt <= now,
					}
				end
			end
		end
	end
	return best
end

return ObservatoryRules
