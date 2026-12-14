--!strict
-- Soundscape data for SoundscapeController (Stage 3, #70): distant calls panned around the
-- drone and the rare creature call. Agents can't listen: all zone picks are by title and length
-- (Chapter 1: #844, Chapter 2: #403); a human may swap them by ear on #118. Zone ids must be set (no ""); the rare-call
-- id may be "" (silent, the chevron still shows). Every zone call is a one-shot with maxDuration + fadeOut. Only free-to-use Creator Store audio or original audio.
-- The giant silhouettes live in their own config (#162), not here.

export type Gap = { min: number, max: number }
export type ZoneCalls = { ids: { string }, gap: Gap, maxDuration: number?, fadeOut: number? }

local Soundscape = {}

-- distant one-shots per zone, one picked at random every `gap` seconds (Ambience SoundGroup)
Soundscape.zones = {
	-- Chapter 1 (#844): living sky low down, a softer ring at sunset, glassy sparkle near space.
	-- Low Sky: far birdsong, the friendliest layer for the first flights
	LowSky = {
		ids = { "rbxassetid://9119383479" }, -- Sonoma Morning Birds California Chirping 1 (10.1 s)
		gap = { min = 14, max = 26 },
		maxDuration = 4,
		fadeOut = 0.8,
	} :: ZoneCalls,
	-- Sunset Heights: metal key dings, catalogued as "possible use: wind chimes"
	SunsetHeights = {
		ids = { "rbxassetid://9116162096" }, -- Key Dings Metal Clinking 1 (4.7 s)
		gap = { min = 16, max = 30 },
		maxDuration = 4.5,
		fadeOut = 0.8,
	} :: ZoneCalls,
	-- Edge of Space: soft clusters of chiming hits, airy and starry
	EdgeOfSpace = {
		ids = { "rbxassetid://9116394545", "rbxassetid://9116394876" }, -- Magic Glows Soft Clusters Of Chiming Hits 1 (1.4 s), 2 (2.0 s)
		gap = { min = 20, max = 36 },
		maxDuration = 1.4,
		fadeOut = 0.4,
	} :: ZoneCalls,
	-- Chapter 2 (#403): distant metallic echoes now and then (old satellites, rocks), long gaps.
	-- ProSoundEffects "Metal Stress" (muffled impacts, booms, distant, reverb), 4-5 s each
	LowOrbit = {
		ids = { "rbxassetid://9116877916", "rbxassetid://9116878484" }, -- Metal Stress 5 (4.9 s), 11 (4.0 s)
		gap = { min = 28, max = 50 },
		maxDuration = 4,
		fadeOut = 0.8,
	} :: ZoneCalls,
	MoonApproach = {
		ids = { "rbxassetid://9116877389", "rbxassetid://9116877916" }, -- Metal Stress 1 (4.4 s), 5 (4.9 s)
		gap = { min = 30, max = 55 },
		maxDuration = 4,
		fadeOut = 0.8,
	} :: ZoneCalls,
	AsteroidBelt = {
		ids = { "rbxassetid://9116878484", "rbxassetid://9116877389" }, -- Metal Stress 11 (4.0 s), 1 (4.4 s)
		gap = { min = 24, max = 44 },
		maxDuration = 4,
		fadeOut = 0.8,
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
