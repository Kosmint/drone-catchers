--!strict
-- Soundscape data for SoundscapeController (Stage 3, #70): distant calls panned around the
-- drone and the rare creature call. Agents can't listen: Chapter 1 ids are PLACEHOLDERS ""
-- until a human picks by ear (same rule as Config/Audio); Chapter 2 picks are by title (#403). "" = no sound (the code runs silently;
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
	-- Chapter 2 (#403): distant metallic echoes now and then (old satellites, rocks), long gaps.
	-- ProSoundEffects "Metal Stress" (muffled impacts, booms, distant, reverb), 4-5 s each
	LowOrbit = {
		ids = { "rbxassetid://9116877916", "rbxassetid://9116878484" }, -- Metal Stress 5 (4.9 s), 11 (4.0 s)
		gap = { min = 28, max = 50 },
	} :: ZoneCalls,
	MoonApproach = {
		ids = { "rbxassetid://9116877389", "rbxassetid://9116877916" }, -- Metal Stress 1 (4.4 s), 5 (4.9 s)
		gap = { min = 30, max = 55 },
	} :: ZoneCalls,
	AsteroidBelt = {
		ids = { "rbxassetid://9116878484", "rbxassetid://9116877389" }, -- Metal Stress 11 (4.0 s), 1 (4.4 s)
		gap = { min = 24, max = 44 },
	} :: ZoneCalls,
}

-- panned 3D calls: placed this far left or right of the drone (studs), so they pan
Soundscape.pan = { minOffset = 60, maxOffset = 90, volume = 0.5, maxDistance = 220, pool = 3 }

-- rare creature call: an off-screen Epic-or-rarer creature within `range` studs
Soundscape.rareCall = {
	id = "rbxassetid://9125927601", -- Shakuhachi Japanese Flute Long Drawn Out Tones 7, 13.2 s, cut at maxDuration
	volume = 0.8,
	maxDuration = 2.5, -- the clip is cut here with a fade (audio rules: a one-shot never runs on)
	fadeOut = 0.7,
	minRarity = "Epic",
	cooldown = 25, -- seconds between calls (at most one chevron at a time)
	range = 60, -- studs from the drone
	chevronTime = 2.5, -- seconds the chevron pulses on the screen edge
}

return Soundscape
