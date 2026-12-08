--!strict
-- SkinFxStyle (Stage 12 #656): pure numbers behind the skin effect styles (Config/Skins presets), so
-- the controllers only apply them and the spec can check them. Cosmetic only. Unknown styles fall
-- back to the plain look.

export type TrailLook = { lifeMin: number, lifeMax: number, rateMult: number, sizeMult: number, spread: number }
export type CaptureLook = { count: number, speedMin: number, speedMax: number, spin: number, life: number }

local SkinFxStyle = {}

-- Drone steering trail (the thruster emitter): "smoke" is today's look.
local TRAIL: { [string]: TrailLook } = {
	smoke = { lifeMin = 0.25, lifeMax = 0.45, rateMult = 1, sizeMult = 1, spread = 14 },
	ribbon = { lifeMin = 0.5, lifeMax = 0.8, rateMult = 1, sizeMult = 0.7, spread = 6 },
	sparkle = { lifeMin = 0.35, lifeMax = 0.6, rateMult = 0.8, sizeMult = 0.55, spread = 30 },
}

-- Drone catch pop: extra particles on top of the normal flash.
local CAPTURE: { [string]: CaptureLook } = {
	pop = { count = 6, speedMin = 6, speedMax = 10, spin = 0, life = 0.35 },
	burst = { count = 16, speedMin = 14, speedMax = 24, spin = 0, life = 0.5 },
	swirl = { count = 14, speedMin = 8, speedMax = 12, spin = 360, life = 0.7 },
}

-- Sound accent: an existing sfx key played on top, pitched by the preset. "none" plays nothing.
local ACCENT: { [string]: { rocket: string, drone: string } } = {
	whoosh = { rocket = "SkinAccentWhoosh", drone = "SkinAccentWhoosh" },
	hum = { rocket = "SkinAccentHum", drone = "SkinAccentHum" },
	chime = { rocket = "SkinAccentChime", drone = "SkinAccentChime" },
}

SkinFxStyle.ACCENT_VOLUME = 0.5

function SkinFxStyle.trail(style: string): TrailLook
	return TRAIL[style] or TRAIL.smoke
end

function SkinFxStyle.capture(style: string): CaptureLook
	return CAPTURE[style] or CAPTURE.pop
end

function SkinFxStyle.accentKey(kind: "rocket" | "drone", style: string): string?
	local a = ACCENT[style]
	return if a then a[kind] else nil
end

SkinFxStyle.TRAIL_STYLES = TRAIL
SkinFxStyle.CAPTURE_STYLES = CAPTURE
SkinFxStyle.ACCENT_STYLES = ACCENT

return SkinFxStyle
