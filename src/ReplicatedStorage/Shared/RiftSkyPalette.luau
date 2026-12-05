--!strict
-- RiftSkyPalette (Stage 11 #536): pure per-tier rift sky colours and the blend math the flight
-- uses to ease from the normal sky into a rift's sky and back. No Roblox services and no Color3:
-- every colour is a plain { r, g, b } table (0..255); the caller (SkyController) turns it into
-- Color3. The tier colours come from plan/00_GAME_DESIGN.md §9 and plan/02_CONTENT.md rift rarities.
--
--   get(index)                 -> the tier's Palette (1..9; bad index -> nil)
--   lerp(a, b, alpha)          -> channel-wise lerp (alpha clamped 0..1)
--   blend(from, index, alpha)  -> from blended toward the tier's palette
--   weight(now, openAt, closeAt, fadeIn, fadeOut)  -> 0..1 blend weight over the rift's life
--   luma(c)                    -> relative luminance 0..255
--
-- Covered by scripts/tests/RiftSkyPalette.spec.luau (run with lune).

export type RGB = { r: number, g: number, b: number }
export type Palette = { top: RGB, mid: RGB, bottom: RGB, cloud: RGB, accent: RGB }

local RiftSkyPalette = {}

local function rgb(r: number, g: number, b: number): RGB
	return { r = r, g = g, b = b }
end

-- One palette per tier 1..9 (index = tier). Cloud colour is chosen so that
-- |luma(cloud) - luma(mid)| >= 40 on every tier (readable against the mid sky).
local TIERS: { Palette } = {
	-- 1 Anomaly: sickly green/magenta glitch
	{
		top = rgb(96, 232, 128),
		mid = rgb(140, 96, 176),
		bottom = rgb(224, 48, 176),
		cloud = rgb(232, 255, 216),
		accent = rgb(255, 40, 200),
	},
	-- 2 Flicker: pale strobe yellow/grey
	{
		top = rgb(255, 244, 180),
		mid = rgb(160, 160, 160),
		bottom = rgb(120, 120, 120),
		cloud = rgb(255, 255, 235),
		accent = rgb(255, 255, 120),
	},
	-- 3 Static: grey TV noise
	{
		top = rgb(90, 90, 90),
		mid = rgb(130, 130, 130),
		bottom = rgb(60, 60, 60),
		cloud = rgb(235, 235, 235),
		accent = rgb(200, 200, 200),
	},
	-- 4 Echo: cold blue doubled
	{
		top = rgb(40, 100, 200),
		mid = rgb(60, 90, 150),
		bottom = rgb(20, 40, 90),
		cloud = rgb(210, 230, 255),
		accent = rgb(100, 180, 255),
	},
	-- 5 Mirage: warm amber haze with cyan
	{
		top = rgb(255, 200, 90),
		mid = rgb(180, 140, 90),
		bottom = rgb(90, 200, 220),
		cloud = rgb(255, 250, 235),
		accent = rgb(60, 220, 230),
	},
	-- 6 Prism: rainbow pastel
	{
		top = rgb(255, 180, 200),
		mid = rgb(195, 185, 235),
		bottom = rgb(160, 210, 255),
		cloud = rgb(255, 255, 255),
		accent = rgb(255, 120, 230),
	},
	-- 7 Abyssal: near-black navy with cyan lures
	{
		top = rgb(6, 8, 28),
		mid = rgb(12, 18, 48),
		bottom = rgb(2, 4, 14),
		cloud = rgb(110, 200, 240),
		accent = rgb(40, 220, 255),
	},
	-- 8 Hollow: white / very light grey outline world
	{
		top = rgb(232, 232, 238),
		mid = rgb(185, 185, 190),
		bottom = rgb(150, 150, 156),
		cloud = rgb(255, 255, 255),
		accent = rgb(110, 110, 120),
	},
	-- 9 Null: black/white inverted
	{
		top = rgb(255, 255, 255),
		mid = rgb(16, 16, 16),
		bottom = rgb(0, 0, 0),
		cloud = rgb(255, 255, 255),
		accent = rgb(128, 128, 128),
	},
}

-- A finite number (any sign), or nil for junk (nil, NaN, ±inf, non-numbers).
local function channel(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
		return n
	end
	return nil
end

-- A valid RGB table (finite channels), or nil for junk.
local function toRGB(c: any): RGB?
	if type(c) ~= "table" then
		return nil
	end
	local r, g, b = channel(c.r), channel(c.g), channel(c.b)
	if r == nil or g == nil or b == nil then
		return nil
	end
	return { r = r, g = g, b = b }
end

-- The tier's palette (index 1..9), or nil for a bad index (nil, NaN, ±inf, fraction, non-number,
-- out of range).
function RiftSkyPalette.get(index: number?): Palette?
	if type(index) ~= "number" or index ~= index then
		return nil
	end
	local i = math.floor(index)
	if i ~= index or i < 1 or i > #TIERS then
		return nil
	end
	return TIERS[i]
end

-- Channel-wise lerp with alpha clamped to 0..1. Bad `a` -> { 0, 0, 0 }; bad `b` or `alpha` -> a
-- copy of `a`.
function RiftSkyPalette.lerp(a: RGB?, b: RGB?, alpha: number?): RGB
	local ca = toRGB(a)
	if ca == nil then
		return { r = 0, g = 0, b = 0 }
	end
	local cb = toRGB(b)
	local t = channel(alpha)
	if cb == nil or t == nil then
		return { r = ca.r, g = ca.g, b = ca.b }
	end
	t = math.clamp(t, 0, 1)
	return {
		r = ca.r + (cb.r - ca.r) * t,
		g = ca.g + (cb.g - ca.g) * t,
		b = ca.b + (cb.b - ca.b) * t,
	}
end

-- The whole palette blended from `from` toward the tier's palette by `alpha`. nil when there is no
-- such tier (bad index) or `from` is not a palette.
function RiftSkyPalette.blend(from: Palette?, index: number?, alpha: number?): Palette?
	local target = RiftSkyPalette.get(index)
	if target == nil or type(from) ~= "table" then
		return nil
	end
	return {
		top = RiftSkyPalette.lerp(from.top, target.top, alpha),
		mid = RiftSkyPalette.lerp(from.mid, target.mid, alpha),
		bottom = RiftSkyPalette.lerp(from.bottom, target.bottom, alpha),
		cloud = RiftSkyPalette.lerp(from.cloud, target.cloud, alpha),
		accent = RiftSkyPalette.lerp(from.accent, target.accent, alpha),
	}
end

-- smoothstep 0..1 over [lo, hi]: 0 at/below lo, 1 at/above hi; hi <= lo acts as a step at lo.
local function ramp(x: number, lo: number, hi: number): number
	if x <= lo then
		return 0
	end
	if x >= hi then
		return 1
	end
	local t = (x - lo) / (hi - lo)
	return t * t * (3 - 2 * t)
end

-- 0..1 blend weight over the rift's life: 0 before openAt, smoothstep up over `fadeIn` s, 1 in the
-- middle, smoothstep down over `fadeOut` s before closeAt, 0 after. Bad input (nil, NaN, ±inf,
-- non-numbers, a negative fade, or closeAt <= openAt) -> 0.
function RiftSkyPalette.weight(
	now: number?,
	openAt: number?,
	closeAt: number?,
	fadeIn: number?,
	fadeOut: number?
): number
	local t = channel(now)
	local o = channel(openAt)
	local c = channel(closeAt)
	local fi = channel(fadeIn)
	local fo = channel(fadeOut)
	if t == nil or o == nil or c == nil or fi == nil or fo == nil then
		return 0
	end
	if fi < 0 or fo < 0 or c <= o then
		return 0
	end
	if t < o or t >= c then
		return 0
	end
	local inW = ramp(t, o, o + fi)
	local outW = 1 - ramp(t, c - fo, c)
	return math.min(inW, outW)
end

-- Relative luminance 0..255 (0.2126 r + 0.7152 g + 0.0722 b). Bad input -> 0.
function RiftSkyPalette.luma(c: RGB?): number
	local col = toRGB(c)
	if col == nil then
		return 0
	end
	return 0.2126 * col.r + 0.7152 * col.g + 0.0722 * col.b
end

return RiftSkyPalette
