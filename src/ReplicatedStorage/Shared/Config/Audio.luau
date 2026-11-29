--!strict
-- Audio ids for Stage 3 (contract #58). Agents can't listen: every id here is a
-- PLACEHOLDER until a human picks by ear (insan-karari Issue "Ses seçimi"); the
-- candidates and their listen links live in that Issue and in plan/PROGRESS.md
-- "Placeholders to replace". "" = no sound yet (AudioController plays nothing).
-- Only free-to-use Creator Store audio or original audio.

export type MusicSet = { calm: string, tension: string, danger: string }
export type Sfx = { id: string, volume: number?, maxDuration: number?, fadeOut: number? }

local Audio = {}

-- SoundGroups (AudioController creates them under SoundService)
Audio.groups = { "Music", "Ambience", "SFX", "UI" }

-- music layers per zone (crossfade on Mood and zone change) + the base theme
Audio.music = {
	base = "rbxassetid://1835176977",
	LowSky = {
		calm = "rbxassetid://1842008726",
		tension = "rbxassetid://103012997729456",
		danger = "rbxassetid://9043602056",
	} :: MusicSet,
	SunsetHeights = {
		calm = "rbxassetid://1842008726",
		tension = "rbxassetid://103012997729456",
		danger = "rbxassetid://9043602056",
	} :: MusicSet,
	EdgeOfSpace = {
		calm = "rbxassetid://1842008726",
		tension = "rbxassetid://103012997729456",
		danger = "rbxassetid://9043602056",
	} :: MusicSet,
}

-- looping ambience per zone (wind, distant calls; SoundscapeController #70 adds more)
Audio.ambience = {
	LowSky = "rbxassetid://9114057104",
	SunsetHeights = "rbxassetid://9114057128",
	EdgeOfSpace = "rbxassetid://9119462099",
}

-- one-shots, keyed by event (hazard modules and controllers play these by key)
Audio.sfx = {
	-- hazards
	WindGustTelegraph = { id = "rbxassetid://9125742262" },
	WindGust = { id = "rbxassetid://9119379402" },
	LightningRumble = { id = "rbxassetid://9119414091" },
	LightningStrike = { id = "rbxassetid://9119594928" },
	MeteorWhoosh = { id = "rbxassetid://9119379409" },
	MeteorImpact = { id = "rbxassetid://9119380378" },
	HullHit = { id = "rbxassetid://9113100017" }, -- placeholder (#118 row 13)
	Explosion = { id = "rbxassetid://9116774591" }, -- placeholder (#118 row 12)
	-- catch tiers T0..T5 (Config/Celebrations `sound` slots point here)
	CatchT0 = { id = "rbxassetid://9040193225", volume = 0.5, maxDuration = 0.55, fadeOut = 0.12 },
	CatchT1 = { id = "rbxassetid://9040193225", volume = 0.5, maxDuration = 0.55, fadeOut = 0.12 },
	CatchT2 = { id = "rbxassetid://9040193225", volume = 0.5, maxDuration = 0.55, fadeOut = 0.12 },
	CatchT3 = { id = "rbxassetid://9038467993" },
	CatchT4 = { id = "rbxassetid://9038467993" },
	CatchT5 = { id = "rbxassetid://9038469500" },
	TriumphSting = { id = "rbxassetid://87681931953984" }, -- Legendary+ catch over the ducked music (#134; placeholder #118 row 16)
	-- creatures
	CreatureCall = { id = "rbxassetid://9113844972", volume = 0.7 }, -- Chime Lark song (#69; placeholder #118 row 17)
	-- launch sequence (LaunchFx, Stage 4 #152); placeholders until the humans pick by ear (#118)
	LaunchCountdown = { id = "rbxassetid://9125530803", volume = 0.6 }, -- short beep, pitched up each second
	LaunchIgnition = { id = "rbxassetid://9119379409", volume = 0.9 }, -- whoosh (same clip as MeteorWhoosh for now)
	-- a SHORT (<= 6 s) rumble: one-shots are never stopped, so a long engine loop would run into the flight
	LaunchRumble = { id = "" },
	-- UI
	Click = { id = "rbxassetid://88442833509532", volume = 0.5 }, -- placeholder (#118 row 14)
	Warning = { id = "rbxassetid://98180814011947", volume = 0.6 }, -- placeholder (#118 row 15)
} :: { [string]: Sfx }

return Audio
