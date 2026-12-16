--!strict
-- Where the Earth below Low Orbit sits on the screen (Chapter 2, #404). Pure numbers, in the demo
-- units of SkyController (the screen is 620 units tall), so the lune spec can check that no edge of
-- the art ever shows. Art and sizes: Config/SkyArt.ch2.earth, drawn by art/ch2_earth.py.
--
-- The globe has two cards, the ground and the clouds. Both only turn around the middle of the globe:
-- very slowly on their own (the clouds a little faster than the ground) and a bit more when the
-- drone flies sideways, as if it circled the Earth. The round edge itself never slides.

local OrbitEarth = {}

export type Art = { unitsW: number, unitsH: number, topU: number, radius: number }

local ALT_LOW, ALT_GONE = 300, 2750 -- camera altitude: lowest in a flight / the Earth is below the screen
local FILL_LOW = 0.56 -- share of the screen height the Earth covers at ALT_LOW
local SCALE_LOW, SCALE_HIGH = 1.12, 0.92 -- it looks a little smaller from higher up

local DRIFT_PERIOD = 400 -- seconds for one slow swing (there and back)
local DRIFT_PHASE = -1 -- starts on the move, then goes one way for about 160 s
local DRIFT_GROUND, DRIFT_CLOUDS = math.rad(3), math.rad(5)
local CIRCLE_PER_UNIT = 0.05 / 1200 -- radians of turn per unit flown sideways

-- how much of the screen height the Earth covers (0..1) and its size, at a camera altitude
function OrbitEarth.pose(alt: number): (number, number)
	local t = math.clamp((alt - ALT_LOW) / (ALT_GONE - ALT_LOW), 0, 1)
	-- slow at first, faster near the top: a wide Earth at the drop altitude, gone before the Moon is in
	return FILL_LOW * (1 - t * t), SCALE_LOW + (SCALE_HIGH - SCALE_LOW) * t
end

-- how far the ground and the clouds are turned (radians, + = to the left)
function OrbitEarth.turns(cx: number, clock: number): (number, number)
	local swing = math.sin(clock * 2 * math.pi / DRIFT_PERIOD + DRIFT_PHASE)
	local circle = cx * CIRCLE_PER_UNIT
	return circle + DRIFT_GROUND * swing, circle + DRIFT_CLOUDS * swing
end

-- the card of one layer: centre (from the screen's top left) and size, in units
function OrbitEarth.card(
	art: Art,
	fill: number,
	scale: number,
	turn: number,
	viewW: number,
	viewH: number
): (number, number, number, number)
	local globeY = viewH * (1 - fill) + art.radius * scale -- the middle of the globe, below the screen
	local arm = (art.topU + art.radius - art.unitsH / 2) * scale -- from there up to the card's middle
	return viewW / 2 - math.sin(turn) * arm, globeY - math.cos(turn) * arm, art.unitsW * scale, art.unitsH * scale
end

return OrbitEarth
