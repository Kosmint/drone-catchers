--!strict
-- Unit tests for Config/SkyEvents + Shared/SkyEventSchedule + Shared/SkyEventRules (Stage 8).
-- Run from the repo root:  lune run scripts/tests/SkyEvents.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local SkyEvents = mock.require(Shared.Config.SkyEvents)
local Chapters = mock.require(Shared.Config.Chapters)
local Modifiers = mock.require(Shared.Config.Modifiers)
local Hazards = mock.require(Shared.Config.Hazards)
local Balance = mock.require(Shared.Config.Balance)
local Schedule = mock.require(Shared.SkyEventSchedule)
local Rules = mock.require(Shared.SkyEventRules)
-- a second, independent load of the modules (fresh caches) to check determinism across instances
local mock2 = MockShared.create()
local Schedule2 = mock2.require(mock2.Shared.SkyEventSchedule)

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local cfg = SkyEvents.schedule
local W = cfg.windowSeconds
local T0 = cfg.epoch + 1000 * W -- some time well after the epoch

-- config sanity
do
	local zoneIds = {}
	for _, z in Chapters.get(1).zones do
		zoneIds[z.id] = true
	end
	for _, e in SkyEvents.list do
		check(SkyEvents.byId[e.id] == e, e.id .. ": byId")
		check(e.weight >= 0, e.id .. ": weight >= 0")
		check(e.minutes.min >= 1 and e.minutes.max >= e.minutes.min, e.id .. ": minutes range")
		check(e.minutes.max * 60 <= W, e.id .. ": fits inside one window")
		for _, z in e.zones do
			check(zoneIds[z] == true or e.chapter ~= 1, e.id .. ": zone " .. z .. " exists in chapter 1")
		end
		for modId, mult in e.modifiers do
			local m = Modifiers.byId[modId]
			check(m ~= nil, e.id .. ": modifier " .. modId .. " exists")
			check(
				m ~= nil and m.riftOnly == nil and (m.minChapter or 1) <= e.chapter,
				e.id .. ": modifier " .. modId .. " rollable in its chapter"
			)
			check(mult > 1, e.id .. ": modifier mult > 1")
		end
		if e.hazard then
			check(Hazards.byId[e.hazard] ~= nil, e.id .. ": hazard " .. e.hazard .. " exists")
		end
		check(e.luck == nil or (e.luck >= 1 and e.luck <= Balance.luck.cap), e.id .. ": luck in range")
		check(e.id ~= "MeteorShower", "MeteorShower stays a per-run hazard, not a sky event")
		check(#e.blurb > 0 and #e.blurb <= 60, e.id .. ": blurb length")
	end
end

-- determinism and shape over many windows
do
	local w0 = Schedule.windowOf(T0)
	local count, byId = 0, {}
	local N = 2000
	for w = w0, w0 + N - 1 do
		local a = Schedule.eventIn(1, w)
		local b = Schedule2.eventIn(1, w)
		check((a == nil) == (b == nil), "same window -> same answer")
		if a and b then
			check(
				a.id == b.id and a.zone == b.zone and a.startsAt == b.startsAt and a.endsAt == b.endsAt,
				"same window -> identical event"
			)
			local ws = cfg.epoch + w * W
			check(a.startsAt >= ws and a.endsAt <= ws + W, "event inside its window")
			local e = SkyEvents.byId[a.id]
			local secs = a.endsAt - a.startsAt
			check(secs >= e.minutes.min * 60 and secs <= e.minutes.max * 60, a.id .. ": duration in range")
			check(#e.zones == 0 or table.find(e.zones, a.zone) ~= nil, a.id .. ": zone from its list")
			check(a.window == w and a.chapter == 1, "window and chapter recorded")
			count += 1
			byId[a.id] = (byId[a.id] or 0) + 1
		end
	end
	local rate = count / N
	check(math.abs(rate - cfg.chance) < 0.06, ("event rate %.2f close to chance %.2f"):format(rate, cfg.chance))
	for _, e in SkyEvents.list do
		if e.chapter == 1 and e.weight > 0 then
			check((byId[e.id] or 0) > 0, e.id .. " appears at least once in 2000 windows")
		end
	end
	check((byId.RiftStorm or 0) < (byId.StarShower or 0), "Rift Storm is rarer than Star Shower")
	-- neighbouring windows are not all the same event (the seed spread works)
	local kinds = {}
	for w = w0, w0 + 30 do
		local o = Schedule.eventIn(1, w)
		if o then
			kinds[o.id] = true
		end
	end
	local nKinds = 0
	for _ in kinds do
		nKinds += 1
	end
	check(nKinds >= 3, "at least 3 different events in 30 neighbouring windows")
	-- windows before the epoch work too
	local early = 0
	for w = -500, -1 do
		local o = Schedule.eventIn(1, w)
		if o then
			early += 1
			check(
				o.startsAt >= cfg.epoch + w * W and o.endsAt <= cfg.epoch + (w + 1) * W,
				"pre-epoch event inside its window"
			)
		end
	end
	check(early > 200 and early < 400, "pre-epoch windows have events at about the same rate")
end

-- active / upcoming
do
	-- find a window with an event and test around it
	local w = Schedule.windowOf(T0)
	local o
	for i = 0, 50 do
		o = Schedule.eventIn(1, w + i)
		if o then
			break
		end
	end
	check(o ~= nil, "found an event in 50 windows")
	if o then
		local a = Schedule.active(1, o.startsAt)
		check(a ~= nil and a.id == o.id, "active at its start")
		check(Schedule.active(1, o.endsAt - 1) ~= nil, "active one second before the end")
		check(Schedule.active(1, o.endsAt) == nil, "not active at endsAt (exclusive)")
		if o.startsAt > o.window * W + cfg.epoch then
			check(Schedule.active(1, o.startsAt - 1) == nil, "not active one second before the start")
		end
		local up = Schedule.upcoming(1, o.startsAt - 1, 3)
		check(#up == 3, "upcoming returns 3")
		check(
			up[1] ~= nil and (up[1].startsAt == o.startsAt or up[1].endsAt == o.startsAt),
			"the next event comes first (or one ending right at its start)"
		)
		for i = 2, #up do
			check(up[i].startsAt >= up[i - 1].endsAt, "upcoming in time order, no overlaps")
		end
		local mid = Schedule.upcoming(1, o.startsAt + 1, 1)
		check(mid[1] and mid[1].startsAt == o.startsAt, "an event already on still counts as upcoming")
	end
	check(#Schedule.upcoming(1, T0, 0) == 0, "count 0 -> empty")
end

-- bad input never errors
do
	check(Schedule.active(1, 0 / 0) == nil, "NaN now -> nil")
	check(Schedule.active(99, T0) == nil, "unknown chapter -> nil")
	check(Schedule.eventIn(1, math.huge) == nil, "inf window -> nil")
	check(#Schedule.upcoming(99, T0, 4) == 0, "unknown chapter -> no upcoming")
	check(#Rules.snapshot(1, 0 / 0, 600) == 0, "NaN snapshot -> empty")
end

-- rules
do
	local ev = {
		{ id = "StarShower", chapter = 1, zone = "EdgeOfSpace", startsAt = 100, endsAt = 400, window = 0 },
		{ id = "AuroraNight", chapter = 1, zone = "EdgeOfSpace", startsAt = 300, endsAt = 900, window = 1 },
		{ id = "Thunderstorm", chapter = 1, zone = "SunsetHeights", startsAt = 100, endsAt = 400, window = 0 },
		{ id = "RiftStorm", chapter = 1, zone = "LowSky", startsAt = 0, endsAt = 900, window = 0 },
	}
	local m = Rules.modifierMults(ev, "EdgeOfSpace", 350)
	check(m.Starlit == 5 and m.Prism == 3, "overlapping events in a zone both boost")
	check(m.Electric == nil, "another zone's event doesn't boost")
	check(next(Rules.modifierMults(ev, "EdgeOfSpace", 950)) == nil, "after the end: no boost")
	check(Rules.modifierMults(ev, "SunsetHeights", 200).Electric == 5, "thunderstorm boosts Electric in Sunset Heights")
	check(Rules.luck(ev, "EdgeOfSpace", 200) == 1.5, "star shower luck")
	check(Rules.luck(ev, "EdgeOfSpace", 500) == 1, "aurora has no luck")
	check(Rules.luck(ev, "LowSky", 10) == 2, "rift storm luck")
	check(Rules.combinedLuck(3, 2) == 6, "luck multiplies")
	check(Rules.combinedLuck(40, 2) == Balance.luck.cap, "luck capped")
	check(Rules.combinedLuck(0 / 0, 2) == 2 and Rules.combinedLuck(2, -5) == 2, "bad luck values count as 1")
	check(Rules.conditionAt(ev, "LowSky", 50) == "RiftStorm", "condition = the event on in that zone")
	check(Rules.conditionAt(ev, "SunsetHeights", 200) == "Thunderstorm", "condition is per zone")
	check(Rules.conditionAt(ev, "LowSky", 1000) == nil, "no event -> no condition")
	check(Rules.conditionAt(ev, "EdgeOfSpace", 50) == nil, "Rift Storm in Low Sky is no condition in Edge of Space")
	check(
		Rules.timeLeft(ev[1], 300) == 100 and Rules.timeLeft(ev[1], 500) == 0 and Rules.timeLeft(nil, 1) == 0,
		"timeLeft"
	)
	local merged = Rules.mergeMults({ Starlit = 2, Molten = 3 }, { Starlit = 5 })
	check(merged.Starlit == 5 and merged.Molten == 3, "mergeMults takes the max")
	local junk = Rules.mergeMults({ Starlit = 2 }, { Starlit = 0 / 0, Molten = -3, Glass = math.huge })
	check(junk.Starlit == 2 and junk.Molten == nil and junk.Glass == nil, "mergeMults ignores NaN, negative and inf")
end

-- snapshot + verify
do
	-- find a moment with an event on, so the snapshot test is never empty
	local t = T0
	local on = nil
	for i = 0, 200 do
		local o = Schedule.eventIn(1, Schedule.windowOf(T0) + i)
		if o then
			on, t = o, o.startsAt + 1
			break
		end
	end
	check(on ~= nil, "found a moment with an event on")
	local snap = Rules.snapshot(1, t, 600)
	check(#snap >= 1, "snapshot during an event is not empty")
	check(snap[1] ~= nil and Schedule.same(snap[1], on), "snapshot holds the event that is on")
	for _, o in snap do
		check(o.endsAt > t and o.startsAt <= t + 600, "snapshot: on now or starts within the horizon")
	end
	-- a long horizon reaches the far windows
	local long = Rules.snapshot(1, T0, 5 * W)
	local inLong = {}
	for _, o in long do
		inLong[o.window] = true
	end
	for w = Schedule.windowOf(T0), Schedule.windowOf(T0 + 5 * W) do
		local o = Schedule.eventIn(1, w)
		if o and o.endsAt > T0 and o.startsAt <= T0 + 5 * W then
			check(inLong[w] == true, "a 5-window horizon includes window " .. w)
		end
	end
	-- verify keeps only exact timetable entries
	local fake = table.clone(on or {})
	fake.endsAt = (fake.endsAt or 0) + 1e6
	local wrongZone = table.clone(on or {})
	wrongZone.zone = if wrongZone.zone == "LowSky" then "EdgeOfSpace" else "LowSky"
	local kept = Rules.verify({
		on,
		fake,
		wrongZone,
		{ id = "RiftStorm", chapter = 1, zone = "LowSky", startsAt = 0, endsAt = 1e300, window = 0 },
		{ id = "Nope", chapter = 1, zone = "LowSky", startsAt = 1, endsAt = 2, window = 3 },
		"junk",
	})
	check(#kept == 1 and Schedule.same(kept[1], on), "verify drops fabricated / altered events")
	check(#Rules.verify(nil) == 0 and #Rules.verify(5) == 0, "verify junk -> empty")
end

-- zoneInputs (#283): the SpawnGen per-zone inputs the server builds from the launch snapshot
do
	local occ = { id = "StarShower", chapter = 1, zone = "EdgeOfSpace", startsAt = 1000, endsAt = 1300, window = -1 }
	local rift = { id = "RiftStorm", chapter = 1, zone = "LowSky", startsAt = 1100, endsAt = 1200, window = -1 }
	local events = { occ, rift }
	local star = SkyEvents.byId.StarShower
	local at = Rules.zoneInputs(events, 1, 1050, 1.2)
	for _, z in Chapters.get(1).zones do
		check(at[z.id] ~= nil, "zoneInputs: entry for " .. z.id)
	end
	check(at.EdgeOfSpace.eventId == "StarShower", "zoneInputs: Star Shower condition in Edge of Space")
	check(
		at.EdgeOfSpace.luck == Rules.combinedLuck(1.2, star.luck or 1),
		"zoneInputs: Edge of Space luck = base x event luck"
	)
	check(at.LowSky.eventId == nil and at.LowSky.luck == 1.2, "zoneInputs: Low Sky untouched before the rift")
	check(at.SunsetHeights.eventId == nil and at.SunsetHeights.luck == 1.2, "zoneInputs: other zone untouched")
	local later = Rules.zoneInputs(events, 1, 1150, 1)
	check(later.LowSky.eventId == "RiftStorm" and later.LowSky.luck == 2, "zoneInputs: rift on in Low Sky")
	local after = Rules.zoneInputs(events, 1, 1300, 1)
	check(after.EdgeOfSpace.eventId == nil and after.EdgeOfSpace.luck == 1, "zoneInputs: event over at endsAt")
	check(Rules.zoneInputs(events, 1, 1050, 1e9).EdgeOfSpace.luck == Balance.luck.cap, "zoneInputs: luck capped")
	check(next(Rules.zoneInputs(events, 99, 1050, 1)) == nil, "zoneInputs: unknown chapter -> empty")
	check(Rules.zoneInputs({}, 1, 1050, 0 / 0).LowSky.luck == 1, "zoneInputs: NaN base luck -> 1")

	-- catch modifier rolls at launch-snapshot level: Starlit boosted only in the event's zone
	local hazard = { Glass = 2 }
	local inZone = Rules.mergeMults(hazard, Rules.modifierMults(events, "EdgeOfSpace", 1050))
	check(inZone.Starlit == star.modifiers.Starlit and inZone.Glass == 2, "Star Shower boosts Starlit in its zone")
	local outZone = Rules.mergeMults(hazard, Rules.modifierMults(events, "SunsetHeights", 1050))
	check(outZone.Starlit == nil, "Star Shower does not boost other zones")
end

print(("SkyEvents: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
