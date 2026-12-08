--!strict
-- RarityText (#708): returns a readable text colour for a rarity on a dark panel background.
-- Pure and deterministic: no Roblox services, only Color3 and Shared/ColorContrast.
--
--   RarityText.color(rarity, bg?) -> Color3
--
-- Starts from `rarity.color`; if its WCAG contrast ratio against `bg` (default: dark panel
-- Color3.fromRGB(16, 22, 34)) is at least 4.5:1, returns it unchanged. Otherwise tries
-- `rarity.color2`, and if that is missing or still below 4.5:1, mixes the better candidate
-- toward white until it reaches 4.5:1.
--
-- Covered by scripts/tests/RarityText.spec.luau (run with lune).

local ColorContrast = require(script.Parent.ColorContrast)

export type RarityLike = {
	color: Color3,
	color2: Color3?,
}

local DEFAULT_BG = Color3.fromRGB(16, 22, 34)
local MIN_CONTRAST = 4.5
local WHITE = Color3.new(1, 1, 1)

local RarityText = {
	DEFAULT_BG = DEFAULT_BG,
	MIN_CONTRAST = MIN_CONTRAST,
}

local function mixTowardWhite(c: Color3, bg: Color3, minRatio: number): Color3
	if ColorContrast.ratio(WHITE, bg) < minRatio then
		return WHITE
	end
	local lo = 0
	local hi = 1
	for _ = 1, 16 do
		local mid = (lo + hi) * 0.5
		if ColorContrast.ratio(c:Lerp(WHITE, mid), bg) >= minRatio then
			hi = mid
		else
			lo = mid
		end
	end
	return c:Lerp(WHITE, hi)
end

function RarityText.color(rarity: RarityLike, bg: Color3?): Color3
	local background = if bg ~= nil then bg else DEFAULT_BG
	local base = rarity.color
	local baseRatio = ColorContrast.ratio(base, background)
	if baseRatio >= MIN_CONTRAST then
		return base
	end

	local alt = rarity.color2
	if alt ~= nil then
		local altRatio = ColorContrast.ratio(alt, background)
		if altRatio >= MIN_CONTRAST then
			return alt
		end
		if altRatio > baseRatio then
			return mixTowardWhite(alt, background, MIN_CONTRAST)
		end
	end

	return mixTowardWhite(base, background, MIN_CONTRAST)
end

return RarityText
