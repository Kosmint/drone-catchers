--!strict
-- DayNight (#180): pure sampling of the base day/night cycle (Config/DayNight). No instances:
-- covered by scripts/tests/DayNight.spec.luau.

local Config = require(script.Parent.Config.DayNight)

export type Sample = {
	clockTime: number,
	brightness: number,
	ambient: Color3,
	outdoorAmbient: Color3,
	atmosColor: Color3,
	atmosDecay: Color3,
	tint: Color3,
	lampBrightness: number,
	lampRange: number,
	night: number, -- 0 = full day .. 1 = full night (for anything that wants to react)
}

local DayNight = {}

-- phase 0..1 of the cycle at this server time (same on every client)
function DayNight.phaseAt(serverTime: number): number
	local c = Config.cycleSeconds
	return (serverTime % c) / c
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- smoothstep so the light eases in and out of each key instead of turning at a corner
local function ease(t: number): number
	return t * t * (3 - 2 * t)
end

function DayNight.sample(phase: number): Sample
	local keys = Config.keys
	local p = phase % 1
	local a, b = keys[1], keys[#keys]
	for i = 1, #keys - 1 do
		if p >= keys[i].at and p <= keys[i + 1].at then
			a, b = keys[i], keys[i + 1]
			break
		end
	end
	local span = b.at - a.at
	local raw = if span > 0 then (p - a.at) / span else 0
	local t = ease(math.clamp(raw, 0, 1))
	local nightA = if a.brightness <= 1.0 then 1 else 0
	local nightB = if b.brightness <= 1.0 then 1 else 0
	return {
		clockTime = lerp(a.hours, b.hours, raw) % 24, -- the sun itself moves linearly
		brightness = lerp(a.brightness, b.brightness, t),
		ambient = a.ambient:Lerp(b.ambient, t),
		outdoorAmbient = a.outdoorAmbient:Lerp(b.outdoorAmbient, t),
		atmosColor = a.atmosColor:Lerp(b.atmosColor, t),
		atmosDecay = a.atmosDecay:Lerp(b.atmosDecay, t),
		tint = a.tint:Lerp(b.tint, t),
		lampBrightness = lerp(a.lampBrightness, b.lampBrightness, t),
		lampRange = lerp(a.lampRange, b.lampRange, t),
		night = lerp(nightA, nightB, t),
	}
end

return DayNight
