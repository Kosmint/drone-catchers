--!strict
-- Unit tests for the audio rules in Config/Audio (humans, 2026-12-01; Stage 14 #688; run with lune):
--   every one-shot has maxDuration + fadeOut; effects <= 2 s, celebrations <= 3 s;
--   every sound table entry has a valid rbxassetid://<digits> (or explicit "" placeholder) and volume in (0, 1];
--   no two keys share an asset id unless listed in ALLOWED_SHARED with a reason;
--   every sfx key played by code under src/ exists in Audio.sfx;
--   flight music is one continuous track (no per-mood or per-zone tracks);
--   the mood only scales the music (levels in (0, 1], a fade and a hold of at least 20 s);
--   catch, claim and expansion sounds are all distinct from each other's keys and exist.
-- Run from the repo root:  lune run scripts/tests/AudioConfig.spec.luau
-- Exits with code 1 if a test fails.

local fs = require("@lune/fs")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

-- Intentional asset-id reuses across Audio.music / ambience / loops / sfx.
-- Keys are sorted alphabetically as "tableA.keyA|tableB.keyB" -> one-line reason.
local ALLOWED_SHARED: { [string]: string } = {
	["ambience.MoonApproach|loops.SkyEventHum"] = "SkyEventHum is the same quiet Space Presence 2 clip as the Moon Approach ambience (#755)",
	["ambience.LowOrbit|sfx.SkinAccentHum"] = "Skin Bay hum accent reuses LowOrbit space presence (#656)",
	["loops.SkyEventStorm|sfx.LightningRumble"] = "SkyEventStorm loops the lightning rumble clip (#284)",
	["sfx.CatchT0|sfx.CatchT1"] = "CatchT1 intentionally reuses CatchT0 a touch louder",
	["sfx.CatchT4|sfx.SkyEventStart"] = "SkyEventStart reuses the CatchT4 sparkle burst (#284)",
	["sfx.EvolutionClaim|sfx.SkinAccentChime"] = "Skin Bay chime accent reuses EvolutionClaim (#656)",
	["sfx.LaunchIgnition|sfx.MeteorWhoosh"] = "LaunchIgnition reuses the Solar Whoosh Short 2 placeholder (#118)",
	["sfx.MeteorImpact|sfx.SkinAccentWhoosh"] = "Skin Bay whoosh accent reuses MeteorImpact (#656)",
}

local mock = MockShared.create()
local Shared = mock.Shared
local Audio = mock.require(Shared.Config.Audio)
local Celebrations = mock.require(Shared.Config.Celebrations)
local Chapters = mock.require(Shared.Config.Chapters)
local Expansions = mock.require(Shared.Config.Expansions)
local Soundscape = mock.require(Shared.Config.Soundscape)
local SkinFxStyle = mock.require(Shared.SkinFxStyle)

local failures, passed = 0, 0

local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function isValidAssetId(id: any): boolean
	return type(id) == "string" and string.match(id, "^rbxassetid://%d+$") ~= nil
end

local function isValidVolume(vol: any): boolean
	return type(vol) == "number" and vol == vol and vol > 0 and vol <= 1
end

local EFFECT_MAX = 2
local CELEBRATION_MAX = 3

-- 1. every one-shot: maxDuration and fadeOut, within its class limit, valid id and volume
for key, def in Audio.sfx do
	local limit = if Audio.celebrations[key] then CELEBRATION_MAX else EFFECT_MAX
	check(type(def.maxDuration) == "number" and def.maxDuration > 0, key .. " has a maxDuration")
	check(def.maxDuration <= limit, ("%s maxDuration %.2f <= %.1f s"):format(key, def.maxDuration, limit))
	check(
		type(def.fadeOut) == "number" and def.fadeOut > 0 and def.fadeOut < def.maxDuration,
		key .. " has a fadeOut shorter than its maxDuration"
	)
	check(def.id == "" or isValidAssetId(def.id), key .. " id is rbxassetid://<n> or empty")
	if def.volume ~= nil then
		check(isValidVolume(def.volume), key .. " volume in (0, 1]")
	end
end

-- 2. a music track is never a one-shot
local musicIds: { [string]: boolean } = {}
for _, id in Audio.music do
	musicIds[id] = true
end
for key, def in Audio.sfx do
	check(not musicIds[def.id], key .. " does not reuse a music track")
end

-- 3. flight music: one track, no mood or zone sets, every entry is rbxassetid://<digits>
check(type(Audio.music.flight) == "string" and Audio.music.flight ~= "", "music.flight is set")
check(type(Audio.music.base) == "string" and Audio.music.base ~= "", "music.base is set")
for k, v in Audio.music do
	check(type(v) == "string", "music." .. tostring(k) .. " is a single id, not a per-mood set")
	check(isValidAssetId(v), "music." .. tostring(k) .. " is rbxassetid://<n>")
	local n = string.match(tostring(k), "^flight(%d+)$")
	if n then
		check(Chapters.list[tonumber(n) :: number] ~= nil, "music." .. tostring(k) .. " is for a real chapter")
	end
end
-- loop ends: only for music tracks, positive seconds
for id, t in Audio.musicLoopEnd do
	check(musicIds[id] == true, "musicLoopEnd " .. id .. " is a music track")
	check(type(t) == "number" and t > 10 and t < 600, "musicLoopEnd " .. id .. " is a time in seconds (10..600)")
end

-- 4. the mood only scales the music
for _, mood in { "calm", "tension", "danger" } do
	local v = Audio.musicMood[mood]
	check(isValidVolume(v), "musicMood." .. mood .. " in (0, 1]")
end
check(Audio.musicMood.calm == 1, "calm plays the music at full level")
check(Audio.musicMood.danger <= Audio.musicMood.tension, "danger is not louder than tension")
check(Audio.musicMoodFade >= 1, "mood changes ease over at least 1 s")
check(Audio.musicMoodHold >= 20, "a mood level holds at least 20 s")

-- 4a. every zone of every chapter has an ambience loop; every ambience id is valid; gains in (0, 1] (#403)
for _, ch in Chapters.list do
	for _, z in ch.zones do
		local id = (Audio.ambience :: any)[z.id]
		check(isValidAssetId(id), "ambience." .. z.id .. " is set")
	end
end
for zone, id in Audio.ambience do
	check(isValidAssetId(id), "ambience." .. tostring(zone) .. " is rbxassetid://<n>")
end
for zone, g in Audio.ambienceGain do
	check((Audio.ambience :: any)[zone] ~= nil, "ambienceGain." .. zone .. " is a zone with ambience")
	check(isValidVolume(g), "ambienceGain." .. zone .. " in (0, 1]")
end

-- 4b. every music track has a gain in (0, 1]
for key in Audio.music do
	local g = (Audio.musicGain :: any)[key]
	check(isValidVolume(g), "musicGain." .. tostring(key) .. " in (0, 1]")
end

-- 5. every celebration tier, skin accent and reward has its own existing key
local referencedSfx: { [string]: boolean } = {}
for tier = 0, Celebrations.MAX_TIER do
	local c = Celebrations.tiers[tier]
	local key = c and c.sound
	if key then
		referencedSfx[key] = true
		check(Audio.sfx[key] ~= nil, ("celebration tier %d sound %s exists"):format(tier, key))
	end
end
for _, key in { "EvolutionClaim", "FusionClaim", "BrewClaim", "ExpansionBuilt", "TriumphSting" } do
	check(Audio.sfx[key] ~= nil and Audio.sfx[key].id ~= "", key .. " exists with an id")
	check(Audio.celebrations[key] == true, key .. " is a celebration (<= 3 s)")
end
referencedSfx[Expansions.audioKey] = true
check(Audio.sfx[Expansions.audioKey] ~= nil, "Expansions.audioKey points at an sfx")
for style, pair in SkinFxStyle.ACCENT_STYLES do
	for _, key in { pair.rocket, pair.drone } do
		referencedSfx[key] = true
		check(Audio.sfx[key] ~= nil, ("SkinFxStyle %s accent %s exists"):format(style, key))
	end
end
local claimIds: { [string]: string } = {}
for _, key in { "EvolutionClaim", "FusionClaim", "BrewClaim" } do
	local id = Audio.sfx[key].id
	check(claimIds[id] == nil, key .. " has its own sound (not shared with " .. tostring(claimIds[id]) .. ")")
	claimIds[id] = key
	for _, catchKey in { "CatchT3", "CatchT4", "CatchT5" } do
		check(Audio.sfx[catchKey].id ~= id, key .. " does not borrow " .. catchKey)
	end
end

-- 6. loops: every entry has a valid id (or explicit "") and volume in (0, 1]; zero-g glide is quiet
for key, def in Audio.loops do
	check(def.id == "" or isValidAssetId(def.id), "loops." .. key .. " id is rbxassetid://<n> or empty")
	check(isValidVolume(def.volume), "loops." .. key .. " volume in (0, 1]")
end
local glide = Audio.loops.ZeroGGlide
check(glide ~= nil and glide.id ~= "", "loops.ZeroGGlide is set")
check(glide ~= nil and glide.volume > 0 and glide.volume <= 0.25, "loops.ZeroGGlide is quiet (<= 0.25)")

-- 6b. the sound gaps filled in #755: every key is set, quiet loops stay quiet, the rare call is cut
for _, key in { "CoinsIn", "UpgradeBought", "Recall", "DebriefShow", "LaunchRumble" } do
	check(Audio.sfx[key] ~= nil and Audio.sfx[key].id ~= "", "sfx." .. key .. " has an id")
	check(Audio.celebrations[key] == nil, "sfx." .. key .. " is an effect (<= 2 s)")
end
for _, key in { "BeamHum", "SkyEventHum" } do
	check(Audio.loops[key] ~= nil and Audio.loops[key].id ~= "", "loops." .. key .. " has an id")
	check(Audio.loops[key].volume <= 0.2, "loops." .. key .. " is quiet (<= 0.2)")
end
-- every zone has at least one call (Chapter 1 filled in #844), each a valid id
for _, ch in Chapters.list do
	for _, z in ch.zones do
		check((Soundscape.zones :: any)[z.id] ~= nil, "Soundscape.zones." .. z.id .. " exists")
	end
end
for zone, calls in Soundscape.zones do
	check(0 < calls.gap.min and calls.gap.min <= calls.gap.max, "Soundscape." .. zone .. " gap has 0 < min <= max")
	check(
		type(calls.maxDuration) == "number" and calls.maxDuration > 0,
		"Soundscape." .. zone .. " calls have maxDuration > 0"
	)
	check(type(calls.fadeOut) == "number" and calls.fadeOut >= 0, "Soundscape." .. zone .. " calls have fadeOut >= 0")
	check(#calls.ids > 0, "Soundscape." .. zone .. " has calls")
	for _, id in calls.ids do
		check(isValidAssetId(id), "Soundscape." .. zone .. " call id is rbxassetid://<n>")
	end
end
local rare = Soundscape.rareCall
check(isValidAssetId(rare.id), "Soundscape.rareCall.id is set")
check(type(rare.maxDuration) == "number" and rare.maxDuration <= 2.5, "Soundscape.rareCall is cut at 2.5 s or less")
check(
	type(rare.fadeOut) == "number" and rare.fadeOut > 0 and rare.fadeOut < rare.maxDuration,
	"Soundscape.rareCall has a fadeOut shorter than its maxDuration"
)

-- 7. no two keys share an asset id unless explicitly listed in ALLOWED_SHARED (#688)
local keysByAssetId: { [string]: { string } } = {}
local function registerId(qualifiedKey: string, id: string)
	if id == "" then
		return
	end
	local list = keysByAssetId[id]
	if not list then
		list = {}
		keysByAssetId[id] = list
	end
	table.insert(list, qualifiedKey)
end

for key, id in Audio.music do
	registerId("music." .. key, id)
end
for key, id in Audio.ambience do
	registerId("ambience." .. key, id)
end
for key, def in Audio.loops do
	registerId("loops." .. key, def.id)
end
for key, def in Audio.sfx do
	registerId("sfx." .. key, def.id)
end

for assetId, keys in keysByAssetId do
	if #keys > 1 then
		table.sort(keys)
		for i = 1, #keys - 1 do
			for j = i + 1, #keys do
				local pairKey = keys[i] .. "|" .. keys[j]
				local reason = ALLOWED_SHARED[pairKey]
				check(
					type(reason) == "string" and #reason > 0,
					("unexpected shared asset id %s between %s and %s (add to ALLOWED_SHARED if intended)"):format(
						assetId,
						keys[i],
						keys[j]
					)
				)
			end
		end
	end
end

-- 8. every sfx key played by code under src/ exists in Audio.sfx (#688)
local function findSrcDir(): string
	if fs.isDir("src") then
		return "src"
	elseif fs.isDir("../../src") then
		return "../../src"
	end
	error("Cannot locate src directory from cwd: " .. process.cwd)
end

local function collectLuauFiles(dirPath: string, out: { string })
	for _, entry in fs.readDir(dirPath) do
		local fullPath = dirPath .. "/" .. entry
		if fs.isDir(fullPath) then
			collectLuauFiles(fullPath, out)
		elseif fs.isFile(fullPath) and #entry > 5 and string.sub(entry, -5) == ".luau" then
			table.insert(out, fullPath)
		end
	end
end

-- Strips Luau line and block comments while keeping string literals intact.
local function stripComments(source: string): string
	local out: { string } = {}
	local len = #source
	local i = 1
	local chunkStart = 1

	while i <= len do
		local b = string.byte(source, i)
		if b == 34 or b == 39 then -- " or '
			local quote = b
			i += 1
			while i <= len do
				local c = string.byte(source, i)
				if c == 92 then -- backslash escape
					i += 2
				elseif c == quote then
					i += 1
					break
				else
					i += 1
				end
			end
		elseif b == 45 and string.byte(source, i + 1) == 45 then -- --
			if i > chunkStart then
				table.insert(out, string.sub(source, chunkStart, i - 1))
			end
			local eqs = string.match(source, "^%[(=*)%[", i + 2)
			if eqs then
				local closePat = "]" .. eqs .. "]"
				local _, closeEnd = string.find(source, closePat, i + 4 + #eqs, true)
				i = if closeEnd then closeEnd + 1 else len + 1
			else
				local nl = string.find(source, "\n", i + 2, true)
				i = if nl then nl else len + 1
			end
			chunkStart = i
		else
			i += 1
		end
	end

	if chunkStart <= len then
		table.insert(out, string.sub(source, chunkStart, len))
	end
	return table.concat(out)
end

local PLAY_PATTERNS = {
	'AudioController%.play%s*%(%s*"([^"]*)"',
	"AudioController%.play%s*%(%s*'([^']*)'",
	'audio%.play%s*%(%s*"([^"]*)"',
	"audio%.play%s*%(%s*'([^']*)'",
	'playSfx%s*%(%s*"([^"]*)"',
	"playSfx%s*%(%s*'([^']*)'",
}

local SFX_INDEX_PATTERNS = {
	"Audio%.sfx%.([%w_]+)",
	'Audio%.sfx%s*%[%s*"([^"]*)"%s*%]',
	"Audio%.sfx%s*%[%s*'([^']*)'%s*%]",
}

local srcDir = findSrcDir()
local luauFiles: { string } = {}
collectLuauFiles(srcDir, luauFiles)
table.sort(luauFiles)
check(#luauFiles > 0, "found .luau files under src/ to scan")

local playedCalls = 0
for _, filePath in luauFiles do
	local code = stripComments(fs.readFile(filePath))
	for _, pat in PLAY_PATTERNS do
		for key in string.gmatch(code, pat) do
			if key ~= "" then
				playedCalls += 1
				referencedSfx[key] = true
				check(Audio.sfx[key] ~= nil, ("%s plays unknown Audio.sfx key %q"):format(filePath, key))
			end
		end
	end
	if string.sub(filePath, -17) ~= "Config/Audio.luau" then
		for _, pat in SFX_INDEX_PATTERNS do
			for key in string.gmatch(code, pat) do
				if key ~= "" then
					referencedSfx[key] = true
					check(Audio.sfx[key] ~= nil, ("%s indexes unknown Audio.sfx key %q"):format(filePath, key))
				end
			end
		end
	end
end
check(playedCalls > 0, "found AudioController.play / playSfx string-literal calls under src/")

-- Optional warning: list Audio.sfx keys with no code reference (does not fail the spec).
local unusedKeys: { string } = {}
for key in Audio.sfx do
	if not referencedSfx[key] then
		table.insert(unusedKeys, key)
	end
end
if #unusedKeys > 0 then
	table.sort(unusedKeys)
	print("WARN: Audio.sfx keys with no code reference: " .. table.concat(unusedKeys, ", "))
end

print(("AudioConfig: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
