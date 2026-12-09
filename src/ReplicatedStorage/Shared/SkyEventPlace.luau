--!strict
-- SkyEventPlace (#812): where a camera-locked sky-event card sits on screen for a given drone altitude.
-- Pure maths, no Roblox APIs. The card stays at a fixed screen x; only its height on screen changes,
-- like SkyController's moon (VIEW_UNITS * 0.2 + (alt - 4300) * 0.015): climbing moves it DOWN the
-- screen. It shows only inside an altitude band of the event's zone, with a short fade at both edges.

local SkyEventPlace = {}

SkyEventPlace.FADE_STUDS = 8 -- fade length at each band edge
SkyEventPlace.UNITS_PER_STUD = 10 -- demo units per stud (0.1 studs = 1 demo unit)

-- Per event: its band (fractions of its zone), the card centre at the bottom of the band (demo units from
-- the top; a full-view card centres at 310) and the rate. `h` is the card height in demo units when the
-- card is a strip (the aurora), used by the spec to check its bottom edge.
export type Spec = { bandFrom: number, bandTo: number, sy: number, rate: number, h: number? }
local VIEW_UNITS = 620
SkyEventPlace.EVENTS = {
	AuroraNight = { bandFrom = 0.5, bandTo = 1, sy = VIEW_UNITS * 0.125, rate = 0.03, h = VIEW_UNITS * 0.25 },
	WhaleMigration = { bandFrom = 0, bandTo = 1, sy = VIEW_UNITS / 2, rate = 0.02 },
	RiftStorm = { bandFrom = 0, bandTo = 1, sy = VIEW_UNITS * 0.22, rate = 0.02 },
	NebulaBloom = { bandFrom = 0, bandTo = 1, sy = VIEW_UNITS / 2, rate = 0.015 },
	SolarFlare = { bandFrom = 0, bandTo = 1, sy = VIEW_UNITS * 0.22, rate = 0.02 },
	CometPass = { bandFrom = 0, bandTo = 1, sy = VIEW_UNITS / 2, rate = 0.02 },
	Eclipse = { bandFrom = 0, bandTo = 1, sy = VIEW_UNITS * 0.24, rate = 0.02 },
} :: { [string]: Spec }
SkyEventPlace.VIEW_UNITS = VIEW_UNITS

-- alt: drone altitude (studs). zFrom / zTo: the zone (studs). bandFrom / bandTo: the band as fractions
-- of the zone. baseSy: the card's centre (demo units from the top) at the bottom of the band.
-- rate: demo units of screen y per demo unit of altitude (the moon uses 0.015).
-- Returns sy (the card's centre, demo units from the top) and alpha (0..1).
function SkyEventPlace.place(
	alt: number,
	zFrom: number,
	zTo: number,
	bandFrom: number,
	bandTo: number,
	baseSy: number,
	rate: number
): (number, number)
	local span = zTo - zFrom
	local lo = zFrom + span * bandFrom
	local hi = zFrom + span * bandTo
	local inside = math.clamp(alt, lo, hi)
	local sy = baseSy + (inside - lo) * SkyEventPlace.UNITS_PER_STUD * rate
	-- an edge on the zone border does not fade (the scene fade covers the zone change); only edges
	-- inside the zone do
	local fadeLo = bandFrom > 0
	local fadeHi = bandTo < 1
	-- no zone check here: the scene only runs inside the event's zone, and the drone overshoots the
	-- zone border by a hair at the ceiling
	if (fadeLo and alt <= lo) or (fadeHi and alt >= hi) then
		return sy, 0
	end
	local fade = math.min(SkyEventPlace.FADE_STUDS, (hi - lo) / 2)
	local alpha = 1.0
	if fadeLo then
		alpha = math.min(alpha, (alt - lo) / fade)
	end
	if fadeHi then
		alpha = math.min(alpha, (hi - alt) / fade)
	end
	return sy, math.max(alpha, 0)
end

return SkyEventPlace
