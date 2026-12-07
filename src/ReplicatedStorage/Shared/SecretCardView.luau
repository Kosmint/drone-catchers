--!strict
-- SecretCardView (Stage 11 #594): pure helpers and constants for uncaught Secret creature cards
-- in the Collection Book (plan/02_CONTENT.md §1: "glitching ??? until caught").
-- No Roblox services or config dependencies; covered by scripts/tests/SecretCardView.spec.luau.

export type BarFrame = {
	x: number,
	y: number,
	width: number,
	height: number,
	transparency: number,
}

local SecretCardView = {}

SecretCardView.RARITY = "Secret"
SecretCardView.BASE_NAME = "???"
SecretCardView.CHIP_TEXT = "???"
SecretCardView.GLYPHS = "#%&@?!"
SecretCardView.HINT_TEXT = "Some say it only appears under special skies..."
SecretCardView.BAR_COUNT = 3
SecretCardView.BAR_INTERVAL = 0.15 -- seconds between coloured glitch bar jumps
SecretCardView.NAME_INTERVAL = 0.2 -- seconds between one-frame name glitches
SecretCardView.NAME_SHIFT_PX = 2 -- max +/- pixel jitter on name glitch frames
SecretCardView.STRIPE_SCROLL_SPEED = 0.7 -- scanline scroll cycles per second

local function sampleUnit(rng: (() -> number)?): number
	local v = if type(rng) == "function" then rng() else math.random()
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return 0
	end
	if v < 0 then
		return 0
	end
	if v >= 1 then
		return 0.9999999
	end
	return v
end

local function pickIndex(count: number, rng: (() -> number)?): number
	return math.clamp(math.floor(sampleUnit(rng) * count) + 1, 1, count)
end

local function pickGlyph(avoid: string, rng: (() -> number)?): string
	local glyphs = SecretCardView.GLYPHS
	local choices: { string } = {}
	for i = 1, #glyphs do
		local g = string.sub(glyphs, i, i)
		if g ~= avoid then
			table.insert(choices, g)
		end
	end
	if #choices == 0 then
		return string.sub(glyphs, 1, 1)
	end
	return choices[pickIndex(#choices, rng)]
end

-- True when `creature` has rarity "Secret" and has not been caught yet.
-- Survives junk inputs (nil, non-table, missing rarity).
function SecretCardView.isHidden(creature: any, caught: boolean): boolean
	if type(creature) ~= "table" then
		return false
	end
	if creature.rarity ~= SecretCardView.RARITY then
		return false
	end
	return caught ~= true
end

-- Swaps 1-2 characters of `base` with random glyphs from `SecretCardView.GLYPHS`.
-- Always changes 1 or 2 distinct positions (1 when #base == 1) and preserves string length.
function SecretCardView.glitchName(base: string, rng: (() -> number)?): string
	if type(base) ~= "string" then
		return ""
	end
	local len = #base
	if len == 0 then
		return ""
	end

	local chars: { string } = table.create(len)
	for i = 1, len do
		chars[i] = string.sub(base, i, i)
	end

	local swaps = 1
	if len >= 2 and sampleUnit(rng) >= 0.5 then
		swaps = 2
	end

	local pos1 = pickIndex(len, rng)
	chars[pos1] = pickGlyph(chars[pos1], rng)

	if swaps == 2 then
		local offset = pickIndex(len - 1, rng)
		local pos2 = if offset >= pos1 then offset + 1 else offset
		chars[pos2] = pickGlyph(chars[pos2], rng)
	end

	return table.concat(chars)
end

-- Returns a non-zero integer (dx, dy) pixel offset within [-NAME_SHIFT_PX, NAME_SHIFT_PX].
function SecretCardView.glitchOffset(rng: (() -> number)?): (number, number)
	local limit = SecretCardView.NAME_SHIFT_PX
	local span = limit * 2 + 1
	local dx = pickIndex(span, rng) - limit - 1
	local dy = pickIndex(span, rng) - limit - 1
	if dx == 0 and dy == 0 then
		dx = if sampleUnit(rng) < 0.5 then -limit else limit
	end
	return dx, dy
end

-- Computes a random offset horizontal glitch bar inside a normalized [0..1] viewport.
-- `index` (1..BAR_COUNT) spreads bars across vertical bands so they don't stack together.
function SecretCardView.barFrame(index: number, rng: (() -> number)?): BarFrame
	local count = SecretCardView.BAR_COUNT
	local band = if type(index) == "number" and index == index then math.clamp(math.floor(index), 1, count) else 1
	local bandSpan = 0.84 / count
	local yMin = 0.05 + (band - 1) * bandSpan
	local y = yMin + sampleUnit(rng) * math.max(0.02, bandSpan - 0.06)
	local height = 0.06 + sampleUnit(rng) * 0.09
	y = math.clamp(y, 0.04, 0.96 - height)
	local x = -0.08 + sampleUnit(rng) * 0.44
	local width = 0.58 + sampleUnit(rng) * 0.4
	local transparency = 0.22 + sampleUnit(rng) * 0.3
	return {
		x = x,
		y = y,
		width = width,
		height = height,
		transparency = transparency,
	}
end

return SecretCardView
