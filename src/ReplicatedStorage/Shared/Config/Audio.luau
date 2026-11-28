--!strict
-- Audio ids for Stage 3 (contract #58). Agents can't listen: every id here is a
-- PLACEHOLDER until a human picks by ear (insan-karari Issue "Ses seçimi"); the
-- candidates and their listen links live in that Issue and in plan/PROGRESS.md
-- "Placeholders to replace". "" = no sound yet (AudioController plays nothing).
-- Only free-to-use Creator Store audio or original audio.

export type MusicSet = { calm: string, tension: string, danger: string }
export type Sfx = { id: string, volume: number? }

local Audio = {}

-- SoundGroups (AudioController creates them under SoundService)
Audio.groups = { "Music", "Ambience", "SFX", "UI" }

-- music layers per zone (crossfade on Mood and zone change) + the base theme
Audio.music = {
	base = "",
	LowSky = { calm = "", tension = "", danger = "" } :: MusicSet,
	SunsetHeights = { calm = "", tension = "", danger = "" } :: MusicSet,
	EdgeOfSpace = { calm = "", tension = "", danger = "" } :: MusicSet,
}

-- looping ambience per zone (wind, distant calls; SoundscapeController #70 adds more)
Audio.ambience = {
	LowSky = "",
	SunsetHeights = "",
	EdgeOfSpace = "",
}

-- one-shots, keyed by event (hazard modules and controllers play these by key)
Audio.sfx = {
	-- hazards
	WindGustTelegraph = { id = "" },
	WindGust = { id = "" },
	LightningRumble = { id = "" },
	LightningStrike = { id = "" },
	MeteorWhoosh = { id = "" },
	MeteorImpact = { id = "" },
	HullHit = { id = "" },
	Explosion = { id = "" },
	-- catch tiers T0..T5 (Config/Celebrations `sound` slots point here)
	CatchT0 = { id = "" },
	CatchT1 = { id = "" },
	CatchT2 = { id = "" },
	CatchT3 = { id = "" },
	CatchT4 = { id = "" },
	CatchT5 = { id = "" },
	-- UI
	Click = { id = "", volume = 0.5 },
	Warning = { id = "" },
} :: { [string]: Sfx }

return Audio
