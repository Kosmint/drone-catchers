--!strict
-- AudioController: music, zone ambience and pooled one-shot SFX (Stage 3, #60; audio rules 2026-12-01).
-- All ids live in Shared/Config/Audio (data only). "" / unknown key = silence, never an error.
--
--   AudioController.play("CatchT3")                                    -- 2D on the SFX group
--   AudioController.play("WindGust", { position = v, volume = 0.8, pitch = 1.1 }) -- 3D
--
-- Music: not in flight -> Audio.music.base; in flight -> Audio.music.flight (flight<N> in chapter N), one continuous track.
-- The mood never swaps tracks: it only scales the music volume (Audio.musicMood), easing over
-- Audio.musicMoodFade s. A level holds at least Audio.musicMoodHold s before the music comes back up.
-- A track that comes back (base after a run) resumes where it stopped.
-- The mood is read in currentMood() only (MoodController.current(), smoothed).
-- Volumes follow DataController.get().settings (musicVolume -> Music (x Audio.musicGain per track) + Ambience (x Audio.ambienceGain per zone, #403), sfxVolume -> SFX + UI).
-- Triumph (#134): the music ducks while MoodController.triumph() is on and "TriumphSting" plays once,
-- so a Legendary catch feels like a celebration even while the run is tense.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage.Shared
local Audio = require(Shared.Config.Audio)
local Chapters = require(Shared.Config.Chapters)
local SfxLimiter = require(Shared.SfxLimiter)
local SkinFxStyle = require(Shared.SkinFxStyle)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)
local FlightController = require(Controllers.FlightController)
local MoodController = require(Controllers.MoodController)
local SkinFx = require(Controllers.SkinFx)
local CatchEvents = require(Controllers.CatchEvents)

local AudioController = {}

local FADE_SECONDS = 1.5
local MAX_SFX_VOICES = 24
local SFX_BUSY_TIMEOUT = 30 -- a voice whose Ended never fired is reused after this
local DEFAULT_CUT_FADE = 0.12 -- fade-out seconds when an SFX has a maxDuration cutoff
local TRIUMPH_DUCK = 0.35 -- music volume factor during a triumph
local DUCK_RATE = 3 -- volume factor change per second (in ~0.2 s, out ~0.2 s)

export type PlayOptions = { position: Vector3?, volume: number?, pitch: number? }

local groups: { [string]: SoundGroup } = {}
local musicVolume = 0.5 -- from settings; groups.Music.Volume = musicVolume * duck * moodLevel
local duck = 1
local moodLevel = 1 -- eased toward moodTarget (Audio.musicMood)
local moodTarget = 1
local moodSetAt = -math.huge -- os.clock() when moodTarget last changed
local resumeAt: { [string]: number } = {} -- music/ambience id -> TimePosition when it stopped

local function applyMusicVolume()
	if groups.Music then
		groups.Music.Volume = musicVolume * duck * moodLevel
	end
end

----------------------------------------------------------------------------
-- fading layers (music, ambience): two voices so the old track fades while the new one fades in
----------------------------------------------------------------------------
type Voice = { sound: Sound, vol: number, target: number, id: string }
type Layer = { voices: { Voice }, currentId: string }

local function newLayer(group: SoundGroup, name: string): Layer
	local voices: { Voice } = {}
	for i = 1, 2 do
		local s = Instance.new("Sound")
		s.Name = name .. i
		s.Looped = true
		s.Volume = 0
		s.SoundGroup = group
		s.Parent = group
		table.insert(voices, { sound = s, vol = 0, target = 0, id = "" })
	end
	return { voices = voices, currentId = "" }
end

local function setLayer(layer: Layer, id: string, gain: number?)
	if id == layer.currentId then
		-- same track, maybe a new level (two zones sharing a loop with different gains)
		for _, v in layer.voices do
			if v.id == id then
				v.target = gain or 1
			end
		end
		return
	end
	layer.currentId = id
	for _, v in layer.voices do
		v.target = 0
	end
	if id == "" then
		return
	end
	-- reuse a voice already holding this id (fading out), else the quietest one
	local pick: Voice? = nil
	for _, v in layer.voices do
		if v.id == id then
			pick = v
			break
		end
	end
	if not pick then
		for _, v in layer.voices do
			if not pick or v.vol < pick.vol then
				pick = v
			end
		end
	end
	if not pick then
		return
	end
	if pick.id ~= id then
		if pick.id ~= "" then
			resumeAt[pick.id] = pick.sound.TimePosition
		end
		pick.sound:Stop()
		pick.sound.SoundId = id
		pick.id = id
		pick.vol = 0
		pick.sound.Volume = 0
		-- a track that ends in silence loops before it (Audio.musicLoopEnd, #118)
		local loopEnd = Audio.musicLoopEnd[id]
		pick.sound.PlaybackRegionsEnabled = loopEnd ~= nil
		pick.sound.LoopRegion = if loopEnd then NumberRange.new(0, loopEnd) else NumberRange.new(0, 60000)
		-- a track that comes back goes on where it was (never past its loop end)
		pick.sound.TimePosition = math.min(resumeAt[id] or 0, loopEnd or math.huge)
	end
	pick.target = gain or 1
	if not pick.sound.IsPlaying then
		pick.sound:Play()
	end
end

local function updateLayer(layer: Layer, dt: number)
	local step = dt / FADE_SECONDS
	for _, v in layer.voices do
		if v.vol ~= v.target then
			v.vol = if v.vol < v.target then math.min(v.target, v.vol + step) else math.max(v.target, v.vol - step)
			v.sound.Volume = v.vol
		end
		if v.vol == 0 and v.target == 0 and v.sound.IsPlaying then
			if v.id ~= "" then
				resumeAt[v.id] = v.sound.TimePosition
			end
			v.sound:Stop()
			v.id = ""
		end
	end
end

local music: Layer
local ambience: Layer

----------------------------------------------------------------------------
-- SFX pool + rate limiter (#244)
----------------------------------------------------------------------------
type SfxVoice = {
	sound: Sound,
	part: Part,
	attachment: Attachment,
	busyUntil: number,
	activeKey: string?,
	baseVol: number,
	stopAt: number,
	fadeStart: number,
}

local pool: { SfxVoice } = {}
local emitterFolder: Folder? = nil
local sfxLimiter = SfxLimiter.new()

local function getEmitterFolder(): Folder
	local existing = emitterFolder
	if existing and existing.Parent then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = "AudioEmitters"
	f.Parent = workspace
	emitterFolder = f
	return f
end

local function releaseVoice(voice: SfxVoice)
	local activeKey = voice.activeKey
	if activeKey then
		voice.activeKey = nil
		sfxLimiter:release(activeKey)
	end
	voice.busyUntil = 0
	voice.stopAt = 0
	voice.fadeStart = 0
end

local function updateSfxVoices(now: number)
	for _, v in pool do
		if not v.activeKey then
			continue
		end
		if v.stopAt > 0 then
			if now >= v.stopAt then
				v.sound:Stop()
				releaseVoice(v)
				continue
			elseif now >= v.fadeStart then
				local fadeLen = v.stopAt - v.fadeStart
				local remain = if fadeLen > 0 then math.clamp((v.stopAt - now) / fadeLen, 0, 1) else 0
				v.sound.Volume = v.baseVol * remain
			end
		end
		if v.busyUntil > 0 and now >= v.busyUntil then
			if v.sound.IsPlaying then
				v.sound:Stop()
			end
			releaseVoice(v)
		end
	end
end

local function newSfxVoice(): SfxVoice
	local sound = Instance.new("Sound")
	sound.Name = "Sfx"
	sound.SoundGroup = groups.SFX
	sound.Parent = SoundService
	local part = Instance.new("Part")
	part.Name = "Emitter"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.2, 0.2, 0.2)
	part.Parent = getEmitterFolder()
	local attachment = Instance.new("Attachment")
	attachment.Parent = part
	local voice: SfxVoice = {
		sound = sound,
		part = part,
		attachment = attachment,
		busyUntil = 0,
		activeKey = nil,
		baseVol = 1,
		stopAt = 0,
		fadeStart = 0,
	}
	sound.Ended:Connect(function()
		if not sound.IsPlaying then
			releaseVoice(voice)
		end
	end)
	return voice
end

local function acquireSfxVoice(now: number): SfxVoice?
	for _, v in pool do
		if v.busyUntil <= now then
			releaseVoice(v)
			return v
		end
	end
	if #pool < MAX_SFX_VOICES then
		local v = newSfxVoice()
		table.insert(pool, v)
		return v
	end
	return nil
end

function AudioController.play(key: string?, opts: PlayOptions?)
	if not key or key == "" then
		return
	end
	local def = Audio.sfx[key]
	if not def or def.id == "" then
		return
	end
	local now = os.clock()
	updateSfxVoices(now)
	local allowed, pitchMult = sfxLimiter:request(key, now)
	if not allowed then
		return
	end
	local v = acquireSfxVoice(now)
	if not v then
		sfxLimiter:release(key)
		return
	end
	local s = v.sound
	local sameId = s.SoundId == def.id
	s:Stop()
	s.TimePosition = 0
	s.SoundId = def.id
	local vol = (def.volume or 1) * (if opts and opts.volume then opts.volume else 1)
	local speed = (if opts and opts.pitch then opts.pitch else 1) * pitchMult
	s.Volume = vol
	s.PlaybackSpeed = speed
	local pos = if opts then opts.position else nil
	if pos then
		v.part.CFrame = CFrame.new(pos)
		if v.part.Parent == nil then
			v.part.Parent = getEmitterFolder()
		end
		s.Parent = v.attachment
	else
		s.Parent = SoundService
	end
	v.activeKey = key
	v.baseVol = vol
	v.stopAt = 0
	v.fadeStart = 0
	local maxDur = def.maxDuration
	if maxDur and maxDur > 0 then
		local playLen = math.huge
		if sameId and s.IsLoaded and s.TimeLength > 0 then
			playLen = s.TimeLength / math.max(0.01, speed)
		end
		if playLen > maxDur then
			local fade = math.min(def.fadeOut or DEFAULT_CUT_FADE, maxDur * 0.5)
			v.stopAt = now + maxDur
			v.fadeStart = now + maxDur - fade
		end
		v.busyUntil = now + maxDur + 0.1
	else
		v.busyUntil = now + SFX_BUSY_TIMEOUT
	end
	s:Play()
end

----------------------------------------------------------------------------
-- mood, zone, volumes
----------------------------------------------------------------------------
-- The one place that reads the mood: MoodController's smoothed state (hysteresis, #59).
local function currentMood(): string
	local state = MoodController.current()
	if state == "Danger" then
		return "danger"
	elseif state == "Tension" then
		return "tension"
	end
	return "calm"
end

local function applyVolumes()
	local data = DataController.get()
	local settings = if data then data.settings else nil
	local musicVol = math.clamp(if settings and settings.musicVolume then settings.musicVolume else 0.5, 0, 1)
	local sfxVol = math.clamp(if settings and settings.sfxVolume then settings.sfxVolume else 0.8, 0, 1)
	musicVolume = musicVol
	applyMusicVolume()
	groups.Ambience.Volume = musicVol
	groups.SFX.Volume = sfxVol
	groups.UI.Volume = sfxVol
end

local function tick(dt: number)
	local state = FlightController.state
	local now = os.clock()
	local wanted = 1
	if state.active then
		-- before the first flight step sets zoneId: the chapter's first zone, not Chapter 1's (#403)
		local ch = Chapters.list[state.chapter]
		local zoneId = if state.zoneId ~= ""
			then state.zoneId
			elseif ch and ch.zones[1] then ch.zones[1].id
			else "LowSky"
		-- one track for the whole run: never swapped by mood or zone; a chapter may have its own (#118)
		local key = "flight" .. tostring(state.chapter)
		local track = Audio.music[key] or Audio.music.flight
		setLayer(music, track, Audio.musicGain[key] or Audio.musicGain.flight)
		setLayer(ambience, (Audio.ambience :: any)[zoneId] or "", Audio.ambienceGain[zoneId])
		wanted = (Audio.musicMood :: any)[currentMood()] or 1
	else
		setLayer(music, Audio.music.base, Audio.musicGain.base)
		setLayer(ambience, "")
	end
	updateLayer(music, dt)
	updateLayer(ambience, dt)
	updateSfxVoices(now)

	-- mood level: steps down at once (eased), comes back up only after it held for musicMoodHold s;
	-- leaving the flight resets it
	if not state.active then
		moodTarget = 1
	else
		local down = wanted < moodTarget
		local upAllowed = wanted > moodTarget and now - moodSetAt >= Audio.musicMoodHold
		if down or upAllowed then
			moodTarget = wanted
			moodSetAt = now
		end
	end
	local changed = false
	if moodLevel ~= moodTarget then
		local step = dt / math.max(0.1, Audio.musicMoodFade)
		moodLevel = if moodLevel < moodTarget
			then math.min(moodTarget, moodLevel + step)
			else math.max(moodTarget, moodLevel - step)
		changed = true
	end

	local duckTarget = if state.active and MoodController.triumph() then TRIUMPH_DUCK else 1
	if duck ~= duckTarget then
		duck = if duck < duckTarget
			then math.min(duckTarget, duck + DUCK_RATE * dt)
			else math.max(duckTarget, duck - DUCK_RATE * dt)
		changed = true
	end
	if changed then
		applyMusicVolume()
	end
end

function AudioController.init()
	for _, name in Audio.groups do
		local found = SoundService:FindFirstChild(name)
		if found and found:IsA("SoundGroup") then
			groups[name] = found
		else
			local g = Instance.new("SoundGroup")
			g.Name = name
			g.Parent = SoundService
			groups[name] = g
		end
	end
	music = newLayer(groups.Music, "Music")
	ambience = newLayer(groups.Ambience, "Ambience")
	applyVolumes()
	DataController.Changed:Connect(function(key)
		if key == "settings" then
			applyVolumes()
		end
	end)
	DataController.Loaded:Connect(applyVolumes)
	-- Skin Bay (#656): the drone skin's catch sound accent (the Default skin plays nothing extra)
	CatchEvents.Caught:Connect(function()
		local snd = SkinFx.presets(Players.LocalPlayer, "drone").sound
		if snd and not SkinFx.isDefault("sound", snd) then
			local key = SkinFxStyle.accentKey("drone", snd.style)
			if key then
				AudioController.play(key, { pitch = snd.pitch or 1, volume = SkinFxStyle.ACCENT_VOLUME })
			end
		end
	end)
	local wasTriumph = false
	MoodController.Changed:Connect(function(_state, triumph: boolean)
		-- Changed also fires when the state moves during a triumph: play on the rising edge only
		if triumph and not wasTriumph and FlightController.state.active then
			AudioController.play("TriumphSting")
		end
		wasTriumph = triumph
	end)
end

function AudioController.start()
	RunService.Heartbeat:Connect(tick)
end

return AudioController
