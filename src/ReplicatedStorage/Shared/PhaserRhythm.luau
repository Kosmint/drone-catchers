--!strict
-- PhaserRhythm: deterministic phase-in / phase-out schedule for Phaser creatures
-- (e.g. Skyhorn). Derived purely from run seed + spawn id like Shared/EpicBlink,
-- so every client sees the exact same rhythm and jump offsets with nothing random
-- per frame.
--
-- Cycle layout:
--   visible (~1.6 s; last ~0.3 s raises the shimmer tell)
--   -> fadeOut (~0.3 s)
--   -> phased (~1.0 s; untargetable, hidden)
--   -> fadeIn (~0.3 s at a new nearby spot within 8 studs; jumpIndex increments)

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)

local F = Balance.flight
local TWO_PI = math.pi * 2

local VISIBLE_MIN = 1.45
local VISIBLE_MAX = 1.75
local FADE_OUT_TIME = 0.3
local PHASED_MIN = 0.9
local PHASED_MAX = 1.1
local FADE_IN_TIME = 0.3
local TELL_TIME = 0.3
local MIN_JUMP_DIST = 4
local MAX_JUMP_DIST = 8
local EDGE_MARGIN = 4

export type PhaseState = "visible" | "fadeOut" | "phased" | "fadeIn"

export type Schedule = {
	seed: number,
	spawnId: number,
	visibleTime: number,
	fadeOutTime: number,
	phasedTime: number,
	fadeInTime: number,
	tellTime: number,
	period: number,
	offset: number,
}

export type Sample = {
	state: PhaseState,
	alpha: number, -- 0..1 visibility
	targetable: boolean,
	tell: number, -- 0..1 shimmer ring tell just before fadeOut (0 otherwise)
	jumpIndex: number, -- increments each time the creature enters fadeIn at a new spot
}

local PhaserRhythm = {}

function PhaserRhythm.applies(behavior: string): boolean
	return behavior == "Phaser"
end

-- Deterministic per run seed + spawn id.
function PhaserRhythm.schedule(seed: number, spawnId: number): Schedule
	local rng = Random.new(seed * 7907 + spawnId * 131)
	local visibleTime = rng:NextNumber(VISIBLE_MIN, VISIBLE_MAX)
	local phasedTime = rng:NextNumber(PHASED_MIN, PHASED_MAX)
	local period = visibleTime + FADE_OUT_TIME + phasedTime + FADE_IN_TIME
	local offset = rng:NextNumber(0, period)
	return {
		seed = seed,
		spawnId = spawnId,
		visibleTime = visibleTime,
		fadeOutTime = FADE_OUT_TIME,
		phasedTime = phasedTime,
		fadeInTime = FADE_IN_TIME,
		tellTime = TELL_TIME,
		period = period,
		offset = offset,
	}
end

-- Sample the schedule at `elapsed` seconds since activation.
function PhaserRhythm.sample(sched: Schedule, elapsed: number): Sample
	local total = math.max(0, elapsed) + sched.offset
	local cycle = math.floor(total / sched.period)
	local localT = total - cycle * sched.period
	local fadeOutStart = sched.visibleTime
	local phasedStart = fadeOutStart + sched.fadeOutTime
	local fadeInStart = phasedStart + sched.phasedTime

	if localT < fadeOutStart then
		local tellStart = fadeOutStart - sched.tellTime
		local tell = if localT >= tellStart then math.clamp((localT - tellStart) / sched.tellTime, 0, 1) else 0
		return {
			state = "visible",
			alpha = 1,
			targetable = true,
			tell = tell,
			jumpIndex = cycle,
		}
	elseif localT < phasedStart then
		local u = math.clamp((localT - fadeOutStart) / sched.fadeOutTime, 0, 1)
		return {
			state = "fadeOut",
			alpha = 1 - u,
			targetable = false,
			tell = 0,
			jumpIndex = cycle,
		}
	elseif localT < fadeInStart then
		return {
			state = "phased",
			alpha = 0,
			targetable = false,
			tell = 0,
			jumpIndex = cycle,
		}
	else
		local u = math.clamp((localT - fadeInStart) / sched.fadeInTime, 0, 1)
		return {
			state = "fadeIn",
			alpha = u,
			targetable = u >= 0.5,
			tell = 0,
			jumpIndex = cycle + 1,
		}
	end
end

-- Deterministic nearby position (4..8 studs) for `jumpIndex`, clamped inside the
-- flight band and zone band. If clamping pins it too close to (x, y), the opposite
-- direction is used so the creature still visibly relocates.
function PhaserRhythm.jumpTarget(
	sched: Schedule,
	jumpIndex: number,
	x: number,
	y: number,
	zoneFrom: number,
	zoneTo: number
): (number, number)
	local rng = Random.new(sched.seed * 6151 + sched.spawnId * 257 + jumpIndex * 97)
	local angle = rng:NextNumber(0, TWO_PI)
	local dist = rng:NextNumber(MIN_JUMP_DIST, MAX_JUMP_DIST)
	local hw = F.halfWidth - EDGE_MARGIN
	local midY = (zoneFrom + zoneTo) * 0.5
	local loY = math.min(zoneFrom + EDGE_MARGIN, midY)
	local hiY = math.max(zoneTo - EDGE_MARGIN, loY)

	local nx = math.clamp(x + math.cos(angle) * dist, -hw, hw)
	local ny = math.clamp(y + math.sin(angle) * dist, loY, hiY)
	local dx = nx - x
	local dy = ny - y
	if dx * dx + dy * dy < 4 then
		local opp = angle + math.pi
		nx = math.clamp(x + math.cos(opp) * dist, -hw, hw)
		ny = math.clamp(y + math.sin(opp) * dist, loY, hiY)
	end
	return nx, ny
end

return PhaserRhythm
