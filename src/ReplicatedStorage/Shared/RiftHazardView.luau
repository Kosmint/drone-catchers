--!strict
-- RiftHazardView (Stage 11 #572): pure look numbers for one active rift hazard. The client's
-- drawing code reads an entry from RiftHazardTimeline.activeAt and turns it into a Style (a colour
-- pair and a short name per hazard kind) and a Frame (ring radius, ring/fill alpha, hit flash and
-- a pulse). Pure and deterministic: no Roblox services, and the pulse is a function of progress
-- only, so the same progress always gives the same blink and the look stays tunable and testable
-- without Studio.
--
--   style(kind)    -> { color, accent, label }  (the five hazard kinds; junk -> a neutral fallback)
--   frame(active)  -> { ringScale, ringAlpha, fillAlpha, flash, pulse }  (one Active entry)
--   preFrame(p)    -> the same Frame shape for the client-only pre-telegraph: PRE_TIME seconds
--                     before the warn phase, a faint ring that closes from 2.6x to 2x (#580)
--
-- Covered by scripts/tests/RiftHazardView.spec.luau (run with lune).

export type Style = { color: Color3, accent: Color3, label: string }
export type Frame = {
	ringScale: number, -- ring radius as a multiple of the hazard radius
	ringAlpha: number, -- 0 = invisible .. 1 = solid
	fillAlpha: number, -- the danger disc inside the ring
	flash: number, -- 0..1 brightness of the hit flash
	pulse: number, -- 0..1, for a blink that speeds up near the hit
}

local RiftHazardView = {}

-- Seconds of pre-telegraph before a hazard's warn phase (client only: the server's warn / hit timing
-- is unchanged). With the 0.8-1.5 s warn the player sees each hazard coming for 2.3-3 s (#580).
RiftHazardView.PRE_TIME = 1.5

-- A neutral style for an unknown or junk kind: never nil, but no player-facing name.
local FALLBACK: Style = {
	color = Color3.fromRGB(180, 180, 185),
	accent = Color3.fromRGB(110, 110, 120),
	label = "",
}

-- One Style per hazard kind (RiftHazards). Colours are distinct per kind and keep to the hazard
-- reads of the tiers: the glitch bolt is electric, static bursts are pale and grainy, the echo
-- shard is cold blue, the mirage wave is warm with a cyan edge, the void tendril is dark violet.
local STYLES: { [string]: Style } = {
	glitch_bolt = {
		color = Color3.fromRGB(120, 255, 140),
		accent = Color3.fromRGB(255, 40, 200),
		label = "Glitch Bolt",
	},
	static_burst = {
		color = Color3.fromRGB(255, 244, 150),
		accent = Color3.fromRGB(235, 235, 235),
		label = "Static Burst",
	},
	echo_shard = {
		color = Color3.fromRGB(90, 170, 255),
		accent = Color3.fromRGB(200, 230, 255),
		label = "Echo Shard",
	},
	mirage_wave = {
		color = Color3.fromRGB(255, 180, 70),
		accent = Color3.fromRGB(60, 220, 230),
		label = "Mirage Wave",
	},
	void_tendril = {
		color = Color3.fromRGB(150, 90, 255),
		accent = Color3.fromRGB(30, 10, 50),
		label = "Void Tendril",
	},
}

-- The Style for a kind, or the neutral fallback for junk (nil, non-string, unknown kind). Never nil.
function RiftHazardView.style(kind: string?): Style
	if type(kind) == "string" then
		local s = STYLES[kind]
		if s ~= nil then
			return s
		end
	end
	return FALLBACK
end

-- 0..1 progress, or nil for junk (nil, NaN, ±inf, non-numbers). A finite number outside 0..1 is
-- clamped, matching the timeline's own clamp.
local function progressOf(p: any): number?
	if type(p) == "number" and p == p and p ~= math.huge and p ~= -math.huge then
		return math.clamp(p, 0, 1)
	end
	return nil
end

local function zeroFrame(): Frame
	return { ringScale = 1, ringAlpha = 0, fillAlpha = 0, flash = 0, pulse = 0 }
end

-- The blink: 0..1, a cosine hump whose frequency ramps from about 2 cycles per warn to about 8 as
-- progress rises, so the warning blinks faster the closer the hit gets. Deterministic: it is a
-- function of progress only (2p + 3p^2 is the integral of 2 + 6p).
local function pulseAt(progress: number): number
	local phase = 2 * math.pi * (2 * progress + 3 * progress * progress)
	return 0.5 + 0.5 * math.sin(phase)
end

-- The frame for one RiftHazardTimeline Active entry ({ hazard, phase, progress }). Warn: the ring
-- shrinks 2 -> 1 and both alphas rise to their hit start; flash is 0 and the pulse speeds up. Hit:
-- the ring stays at 1, the flash and both alphas fall to 0, the pulse stops. Junk input (nil,
-- non-table, unknown phase, NaN / inf / string progress) never errors and gives an all-zero frame
-- with ringScale 1.
function RiftHazardView.frame(active: any): Frame
	if type(active) ~= "table" then
		return zeroFrame()
	end
	local phase = active.phase
	if phase ~= "warn" and phase ~= "hit" then
		return zeroFrame()
	end
	local progress = progressOf(active.progress)
	if progress == nil then
		return zeroFrame()
	end
	if phase == "warn" then
		return {
			ringScale = 2 - progress,
			ringAlpha = 0.35 + 0.65 * progress,
			fillAlpha = 0.05 + 0.3 * progress,
			flash = 0,
			pulse = pulseAt(progress),
		}
	end
	return {
		ringScale = 1,
		ringAlpha = 1 - progress,
		fillAlpha = 0.35 * (1 - progress),
		flash = 1 - progress,
		pulse = 0,
	}
end

-- The pre-telegraph frame for 0..1 progress through PRE_TIME. The ring closes 2.6 -> 2 (where the
-- warn phase starts), fades in to the warn phase's opening alpha and the fill stays faint; no flash,
-- no blink. Junk progress (nil, NaN, inf, non-numbers) gives the all-zero frame with ringScale 1.
function RiftHazardView.preFrame(progress: any): Frame
	local p = progressOf(progress)
	if p == nil then
		return zeroFrame()
	end
	return {
		ringScale = 2.6 - 0.6 * p,
		ringAlpha = 0.35 * p,
		fillAlpha = 0.05 * p,
		flash = 0,
		pulse = 0,
	}
end

return RiftHazardView
