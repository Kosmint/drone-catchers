--!strict
-- Audio ids (Stage 3 contract #58; audio rules 2026-12-01). Agents can't listen, so every id here
-- was picked by its measured TimeLength and its Creator Store title. Each stays a PLACEHOLDER until
-- a human picks by ear on #118. "" = no sound yet (AudioController plays nothing).
-- Only free-to-use Creator Store audio or original audio.
--
-- Rules (scripts/tests/AudioConfig.spec.luau checks them):
--   * every one-shot has maxDuration + fadeOut; effects <= 2 s, celebrations (Audio.celebrations) <= 3 s;
--   * a music track is never a one-shot;
--   * flight music is ONE continuous track (Audio.music.flight, or flight<N> in chapter N). The mood never swaps tracks; it only
--     lowers the music a little (Audio.musicMood) so the hazard sounds come forward.
-- Each line says what the clip is: "<title>, <TimeLength>".

export type Sfx = { id: string, volume: number?, maxDuration: number, fadeOut: number }
export type Loop = { id: string, volume: number }

local Audio = {}

-- SoundGroups (AudioController creates them under SoundService)
Audio.groups = { "Music", "Ambience", "SFX", "UI" }

-- Music. `base` plays at the base and `flight` for the whole run (`flight<N>` instead in chapter N
-- when set). The flight track never restarts or swaps, and zone changes keep it going. Picks kept by
-- muhammet842 on #118 (2026-12-04); DistroKid tracks are licensed for Roblox use.
Audio.music = {
	base = "rbxassetid://87083199878076", -- Quiet Library Clouds, 202 s
	flight = "rbxassetid://113643532013687", -- Calmdust Horizon, 90 s (loops), Chapter 1
	flight2 = "rbxassetid://125272129788388", -- Lunar Tranquil Passage, 149 s, Chapter 2 (Near Space)
} :: { [string]: string }

-- Where a track's loop ends, in seconds, for tracks that end in silence (measured in Studio with
-- PlaybackLoudness). Lunar Tranquil Passage fades out by 144 s and is silent to 148.7 s; looping at
-- 144.3 s skips that 4 s gap, and its own fade-in starts the next pass (no click: both ends are 0).
-- Looked up for every layered loop (ambience too); only the ids listed here get a loop region.
Audio.musicLoopEnd = {
	["rbxassetid://125272129788388"] = 144.3,
} :: { [string]: number }

-- Per-track gain on top of the Settings slider (#351): the slider's 100% = 0.4 of the old level, so the
-- default 50% is 20% of it. Only the Music layer uses it: ambience (wind), SFX and UI are untouched.
Audio.musicGain = { base = 0.4, flight = 0.4, flight2 = 0.4 } :: { [string]: number }

-- Flight music volume factor per mood (MoodController state). Tension and danger come from the
-- hazards' own sounds; the music only steps back a little. Changes ease over `musicMoodFade` s.
-- A level holds for at least `musicMoodHold` s before it goes back up, so the music never pumps.
Audio.musicMood = { calm = 1, tension = 0.8, danger = 0.62 }
Audio.musicMoodFade = 4
Audio.musicMoodHold = 20

-- looping ambience per zone (Chapter 1 wind, Chapter 2 hum; SoundscapeController #70 adds calls).
-- Crossfades on a zone change.
Audio.ambience = {
	LowSky = "rbxassetid://9114057104", -- Desert Wind Whistley Light Gusts 1, 37 s
	SunsetHeights = "rbxassetid://9114057128", -- Desert Wind Whistley Light Gusts 2, 92 s
	EdgeOfSpace = "rbxassetid://9119462099", -- Spiraling Wind Data Tunnel Travelling 1, 18 s
	-- Chapter 2 (#403): no wind in space. Near-silence: a soft low hum, quieter than Chapter 1's wind
	LowOrbit = "rbxassetid://9119392328", -- Space Presence 1 (low, airy, steady, hollow), 46 s
	MoonApproach = "rbxassetid://9119392620", -- Space Presence 2 (low, airy, steady, hollow), 46.7 s
	AsteroidBelt = "rbxassetid://9112795583", -- Hollow Rumble 3 (deep steady drone), 122.5 s, kept very low
}

-- level of each zone's ambience loop (default 1). Chapter 2 is mostly silence (#403)
Audio.ambienceGain = {
	LowOrbit = 0.45,
	MoonApproach = 0.4,
	AsteroidBelt = 0.35,
} :: { [string]: number }

-- loops that controllers start and stop themselves (always quiet)
Audio.loops = {
	-- zero-g in the Galaxy Aquarium: plays only while the player moves (ZeroGController)
	ZeroGGlide = { id = "rbxassetid://9112855667", volume = 0.14 }, -- Rain On Water 3 (distant, muffled, soft), 57.5 s
	-- Sky Events (SkyEventFx, #284): a soft layer while an event is on in the zone you fly in. Which
	-- event uses which key: Fx's LOOP_FOR. "" = nothing yet, a human picks it by ear on #118.
	SkyEventStorm = { id = "rbxassetid://9119414091", volume = 0.1 }, -- Spaceship Interior Rocket Engine (the lightning rumble), 36 s, very low
	SkyEventHum = { id = "rbxassetid://9119392620", volume = 0.12 }, -- Space Presence 2, 46.7 s (soft airy shimmer for the calm events)
	-- the beam while it is held in flight (BeamController): fades in on press, out on release / recall / end
	BeamHum = { id = "rbxassetid://9125566994", volume = 0.15 }, -- Force Field Sci Fi Constant Deep Pulsing Hum 1, 27 s
} :: { [string]: Loop }

-- one-shots, keyed by event (hazard modules and controllers play these by key)
Audio.sfx = {
	-- hazards (long source clips are cut with a fade: none may run on into the flight)
	WindGustTelegraph = { id = "rbxassetid://9125742262", volume = 0.6, maxDuration = 1.8, fadeOut = 0.6 }, -- Plasma Trails Airy Whooshing, 33 s
	WindGust = { id = "rbxassetid://9119379402", maxDuration = 2, fadeOut = 0.5 }, -- Solar Whoosh Short 1, 3.3 s
	LightningRumble = { id = "rbxassetid://9119414091", volume = 0.7, maxDuration = 2, fadeOut = 0.8 }, -- Spaceship Interior Rocket Engine, 36 s
	LightningStrike = { id = "rbxassetid://9119594928", maxDuration = 1.5, fadeOut = 0.4 }, -- Static Zap Impact Buzz Twice, 2.3 s
	MeteorWhoosh = { id = "rbxassetid://9119379409", maxDuration = 2, fadeOut = 0.5 }, -- Solar Whoosh Short 2, 4.5 s
	MeteorImpact = { id = "rbxassetid://9119380378", maxDuration = 1.6, fadeOut = 0.5 }, -- Solar Whoosh Short 3, 4.7 s
	-- the drone hits Low Orbit junk (#398): a metal clang, so it never sounds like a meteor
	DebrisHit = { id = "rbxassetid://9125819208", volume = 0.9, maxDuration = 1.2, fadeOut = 0.3 }, -- Robot Impact Miscellaneous Metal Clangs Clunks 2, 1.6 s
	-- the rocket hits an ascent rock (#399): a rock smash, not the meteor's whoosh
	AscentDebrisHit = { id = "rbxassetid://9125869505", volume = 0.8, maxDuration = 1.6, fadeOut = 0.4 }, -- Rock Drops Smashes Impacts Hits Some Rocking 1, 2.0 s
	HullHit = { id = "rbxassetid://9113100017", maxDuration = 1.2, fadeOut = 0.3 }, -- Aluminum Pipe Rubber Mallet Hit, 1.75 s
	Explosion = { id = "rbxassetid://9116774591", maxDuration = 1.2, fadeOut = 0.2 }, -- Metal Pops Denting, 1.2 s
	-- catch tiers T0..T5 (Config/Celebrations `sound` slots point here): small bells, a bit richer per tier
	CatchT0 = { id = "rbxassetid://9119834248", volume = 0.45, maxDuration = 0.6, fadeOut = 0.15 }, -- Synth Sparkle Tone Burst 4, 0.7 s
	CatchT1 = { id = "rbxassetid://9119834248", volume = 0.5, maxDuration = 0.6, fadeOut = 0.15 }, -- (same, a touch louder)
	CatchT2 = { id = "rbxassetid://9126076030", volume = 0.5, maxDuration = 0.6, fadeOut = 0.15 }, -- Synth Sparkle Tone Burst Ping 4, 0.9 s
	CatchT3 = { id = "rbxassetid://9126073001", volume = 0.6, maxDuration = 1.2, fadeOut = 0.3 }, -- Synth Sparkle Bell Ding 4, 1.2 s
	CatchT4 = { id = "rbxassetid://9126072452", volume = 0.65, maxDuration = 1.6, fadeOut = 0.4 }, -- Synth Sparkle Bell Burst 8, 1.6 s
	CatchT5 = { id = "rbxassetid://9126072698", volume = 0.7, maxDuration = 2.3, fadeOut = 0.5 }, -- Synth Sparkle Bell Ding 2, 2.3 s
	-- Legendary+ catch over the ducked music (#134)
	TriumphSting = { id = "rbxassetid://9126073011", volume = 0.7, maxDuration = 2.5, fadeOut = 0.6 }, -- Synth Sparkle Bell Ding 3, 2.5 s
	-- station rewards: each has its own short sound (never the catch sounds)
	EvolutionClaim = { id = "rbxassetid://9126072453", volume = 0.6, maxDuration = 1.4, fadeOut = 0.3 }, -- Synth Sparkle Bell Burst 7, 1.4 s
	FusionClaim = { id = "rbxassetid://9126073318", volume = 0.6, maxDuration = 1.6, fadeOut = 0.4 }, -- Synth Sparkle Bell Ding 1, 1.6 s
	BrewClaim = { id = "rbxassetid://86074928120719", volume = 0.6, maxDuration = 1.2, fadeOut = 0.2 }, -- Bubble Pops (Daily Sounds), 1.2 s
	-- base expansion built (#270)
	ExpansionBuilt = { id = "rbxassetid://9126071775", volume = 0.6, maxDuration = 1.4, fadeOut = 0.3 }, -- Synth Sparkle Bell Burst 9, 1.4 s
	-- creatures
	CreatureCall = { id = "rbxassetid://9113844972", volume = 0.7, maxDuration = 2, fadeOut = 0.5 }, -- Cockatiel Whistling Chirps, 3.4 s
	-- launch sequence (LaunchFx, Stage 4 #152)
	LaunchCountdown = { id = "rbxassetid://9125530803", volume = 0.6, maxDuration = 0.6, fadeOut = 0.1 }, -- Electronic Blips Crystalline, 0.56 s
	LaunchIgnition = { id = "rbxassetid://9119379409", volume = 0.9, maxDuration = 2, fadeOut = 0.6 }, -- Solar Whoosh Short 2, 4.5 s
	LaunchRumble = { id = "rbxassetid://9119409849", volume = 0.5, maxDuration = 2, fadeOut = 0.6 }, -- Space Ship Constant Airy Rattling Presence 1, 46.9 s, cut at 2 s
	-- a Sky Event starts while you fly in its zone (SkyEventFx, #284); reuses the sparkle burst
	SkyEventStart = { id = "rbxassetid://9126072452", volume = 0.5, maxDuration = 1.6, fadeOut = 0.4 }, -- Synth Sparkle Bell Burst 8, 1.6 s
	-- Skin Bay sound accents (#656): own keys (reused clips) so SfxLimiter never mixes them with the launch or catch sounds
	SkinAccentWhoosh = { id = "rbxassetid://9119380378", volume = 0.5, maxDuration = 1.2, fadeOut = 0.4 }, -- Solar Whoosh Short 3
	SkinAccentHum = { id = "rbxassetid://9119392328", volume = 0.4, maxDuration = 1.2, fadeOut = 0.4 }, -- Space Presence 1 (airy, hollow, soft), cut at 1.2 s
	SkinAccentChime = { id = "rbxassetid://9126072453", volume = 0.5, maxDuration = 1, fadeOut = 0.3 }, -- Synth Sparkle Bell Burst 7
	-- coming home and the debrief (#755)
	Recall = { id = "rbxassetid://9114374049", maxDuration = 1.5, fadeOut = 0.4 }, -- Fast Pass By Airy Whooshes Windy 8, 2.2 s
	DebriefShow = { id = "rbxassetid://9125635430", volume = 0.7, maxDuration = 1.6, fadeOut = 0.4 }, -- Magical Exit Sparkling Pass Bys Clinking Chimes 5, 3.5 s
	-- coins arrive: Market sale, Daily reward (#755)
	CoinsIn = { id = "rbxassetid://9113849492", maxDuration = 1.2, fadeOut = 0.3 }, -- Coins Or Keys Jingle 6, 2.0 s
	-- a Hangar upgrade was bought (server confirmed, #755)
	UpgradeBought = { id = "rbxassetid://9116409842", volume = 0.7, maxDuration = 1.2, fadeOut = 0.4 }, -- Magic Swirling Tone 1, 5.0 s
	-- UI
	Click = { id = "rbxassetid://88442833509532", volume = 0.5, maxDuration = 0.3, fadeOut = 0.05 }, -- ui-simple-button-click, 0.03 s
	Warning = { id = "rbxassetid://98180814011947", volume = 0.6, maxDuration = 1.5, fadeOut = 0.3 }, -- ui warning alert beep, 2.0 s
} :: { [string]: Sfx }

-- keys that count as celebrations (may run up to 3 s); every other one-shot is an effect (<= 2 s)
Audio.celebrations = {
	CatchT3 = true,
	CatchT4 = true,
	CatchT5 = true,
	TriumphSting = true,
	EvolutionClaim = true,
	FusionClaim = true,
	BrewClaim = true,
	ExpansionBuilt = true,
}

return Audio
