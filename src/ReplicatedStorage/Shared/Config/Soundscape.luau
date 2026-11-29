--!strict
-- Soundscape data for SoundscapeController (Stage 3, #70): distant calls panned around the
-- drone and the rare creature call. Agents can't listen: EVERY id here is a PLACEHOLDER ""
-- until a human picks by ear (same rule as Config/Audio). "" = no sound (the code runs silently;
-- the rare-call chevron still shows). Only free-to-use Creator Store audio or original audio.
-- The giant silhouettes live in their own config (#162), not here.

export type Gap = { min: number, max: number }
export type ZoneCalls = { ids: { string }, gap: Gap }

local Soundscape = {}

-- distant one-shots per zone, one picked at random every `gap` seconds (Ambience SoundGroup)
Soundscape.zones = {
	LowSky = { ids = { "" }, gap = { min = 14, max = 26 } } :: ZoneCalls,
	SunsetHeights = { ids = { "" }, gap = { min = 16, max = 30 } } :: ZoneCalls,
	EdgeOfSpace = { ids = { "" }, gap = { min = 20, max = 36 } } :: ZoneCalls,
}

-- panned 3D calls: placed this far left or right of the drone (studs), so they pan
Soundscape.pan = { minOffset = 60, maxOffset = 90, volume = 0.5, maxDistance = 220, pool = 3 }

-- rare creature call: an off-screen Epic-or-rarer creature within `range` studs
Soundscape.rareCall = {
	id = "", -- PLACEHOLDER
	volume = 0.8,
	minRarity = "Epic",
	cooldown = 25, -- seconds between calls (at most one chevron at a time)
	range = 60, -- studs from the drone
	chevronTime = 2.5, -- seconds the chevron pulses on the screen edge
}

return Soundscape
