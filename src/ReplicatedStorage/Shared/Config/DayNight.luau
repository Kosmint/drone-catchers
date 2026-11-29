--!strict
-- Base day/night cycle (Stage 5, #180): the base lighting moves through day -> sunset -> night ->
-- sunrise on a shared clock (server time), so every player sees the same sky. Mostly day; the night
-- is short and stays readable (kid-friendly). Flight never uses this: FlightController owns the
-- lighting while flying and restores the base values afterwards.
--
-- `at` = phase 0..1 of the cycle. `hours` = continuous clock (mod 24 gives Lighting.ClockTime), so
-- the night can run past midnight without jumping. Colours light the 3D base only.

export type Key = {
	at: number,
	hours: number,
	brightness: number,
	ambient: Color3,
	outdoorAmbient: Color3,
	atmosColor: Color3,
	atmosDecay: Color3,
	tint: Color3,
	lampBrightness: number, -- PointLight brightness of the base lamps
	lampRange: number,
}

local rgb = Color3.fromRGB

local DayNight = {}

DayNight.cycleSeconds = 15 * 60
DayNight.updateHz = 5 -- the light changes slowly; 5 updates a second look smooth

-- the day colours and brightness match the place's Lighting (plan/03_ART_AND_AUDIO.md baseline);
-- the sun now travels 09:30 -> 16:24 during the day instead of standing at 15:12
local DAY = {
	brightness = 2.6,
	ambient = rgb(120, 110, 140),
	outdoorAmbient = rgb(175, 160, 190),
	atmosColor = rgb(255, 220, 205),
	atmosDecay = rgb(170, 160, 220),
	tint = rgb(255, 250, 245),
	lampBrightness = 0.8,
	lampRange = 12,
}

type Look = {
	brightness: number,
	ambient: Color3,
	outdoorAmbient: Color3,
	atmosColor: Color3,
	atmosDecay: Color3,
	tint: Color3,
	lampBrightness: number,
	lampRange: number,
}

local function key(at: number, hours: number, k: Look): Key
	return {
		at = at,
		hours = hours,
		brightness = k.brightness,
		ambient = k.ambient,
		outdoorAmbient = k.outdoorAmbient,
		atmosColor = k.atmosColor,
		atmosDecay = k.atmosDecay,
		tint = k.tint,
		lampBrightness = k.lampBrightness,
		lampRange = k.lampRange,
	}
end

local SUNSET = {
	brightness = 1.9,
	ambient = rgb(135, 100, 115),
	outdoorAmbient = rgb(205, 145, 150),
	atmosColor = rgb(255, 170, 140),
	atmosDecay = rgb(185, 120, 170),
	tint = rgb(255, 228, 208),
	lampBrightness = 1.4,
	lampRange = 15,
}
local NIGHT = {
	brightness = 1.0,
	ambient = rgb(78, 86, 132),
	outdoorAmbient = rgb(100, 110, 170),
	atmosColor = rgb(125, 135, 205),
	atmosDecay = rgb(62, 62, 125),
	tint = rgb(215, 225, 255),
	lampBrightness = 2.2,
	lampRange = 19,
}
local SUNRISE = {
	brightness = 1.9,
	ambient = rgb(128, 108, 140),
	outdoorAmbient = rgb(195, 160, 188),
	atmosColor = rgb(255, 198, 188),
	atmosDecay = rgb(175, 140, 200),
	tint = rgb(255, 238, 232),
	lampBrightness = 1.2,
	lampRange = 14,
}

DayNight.keys = {
	key(0.0, 9.5, DAY),
	key(0.58, 16.4, DAY),
	key(0.68, 18.2, SUNSET),
	key(0.76, 20.5, NIGHT),
	key(0.88, 28.5, NIGHT), -- 04:30 next day
	key(0.95, 30.5, SUNRISE), -- 06:30
	key(1.0, 33.5, DAY), -- 09:30 = the start again
} :: { Key }

return DayNight
