--!strict
-- ColorContrast (Stage 11 #583): pure colour helper so the rift hazard telegraphs (#578 / PR #580)
-- can pick an outline that stands out on each rift's sky. WCAG relative luminance and contrast
-- ratio, plus `best` (the candidate whose lowest ratio against a set of backgrounds is highest) and
-- `outline` (near-black vs white for a set of sky colours). Pure and deterministic: no Roblox
-- services; `Color3` is fine.
--
--   luminance(c)               -> 0..1 WCAG relative luminance
--   ratio(a, b)                -> 1..21 WCAG contrast ratio (symmetric)
--   best(candidates, backgrounds) -> (Color3?, number) candidate and its lowest ratio
--   outline(backgrounds)       -> Color3 (near-black or white)
--
-- Covered by scripts/tests/ColorContrast.spec.luau (run with lune).

local ColorContrast = {}

-- sRGB channel linearisation: c <= 0.03928 -> c / 12.92, else ((c + 0.055) / 1.055) ^ 2.4.
local function linearise(c: number): number
	if c <= 0.03928 then
		return c / 12.92
	end
	return ((c + 0.055) / 1.055) ^ 2.4
end

-- WCAG relative luminance, 0..1.
function ColorContrast.luminance(c: Color3): number
	return 0.2126 * linearise(c.R) + 0.7152 * linearise(c.G) + 0.0722 * linearise(c.B)
end

-- WCAG contrast ratio 1..21, symmetric: (L1 + 0.05) / (L2 + 0.05) with L1 the lighter.
function ColorContrast.ratio(a: Color3, b: Color3): number
	local la = ColorContrast.luminance(a)
	local lb = ColorContrast.luminance(b)
	local lighter = math.max(la, lb)
	local darker = math.min(la, lb)
	return (lighter + 0.05) / (darker + 0.05)
end

local function isColor3(v: any): boolean
	return typeof(v) == "Color3"
end

-- The candidate whose lowest ratio against all backgrounds is highest, and that lowest ratio. Ties
-- go to the earlier candidate. Empty or non-table input (either list, or no Color3 entries left
-- after skipping) gives nil, 0. Non-Color3 entries are skipped.
function ColorContrast.best(candidates: { Color3 }, backgrounds: { Color3 }): (Color3?, number)
	if type(candidates) ~= "table" or type(backgrounds) ~= "table" then
		return nil, 0
	end
	local bestColor: Color3? = nil
	local bestRatio = -1
	for i = 1, #candidates do
		local candidate = candidates[i]
		if isColor3(candidate) then
			local lowest = math.huge
			local any = false
			for j = 1, #backgrounds do
				local bg = backgrounds[j]
				if isColor3(bg) then
					any = true
					lowest = math.min(lowest, ColorContrast.ratio(candidate, bg))
				end
			end
			if any and lowest > bestRatio then
				bestRatio = lowest
				bestColor = candidate
			end
		end
	end
	if bestColor == nil then
		return nil, 0
	end
	return bestColor, bestRatio
end

local NEAR_BLACK = Color3.fromRGB(15, 12, 30)
local WHITE = Color3.new(1, 1, 1)

-- near-black vs white for a set of backgrounds, or near-black for junk input (nil, non-table, no
-- Color3 backgrounds).
function ColorContrast.outline(backgrounds: { Color3 }): Color3
	local color, _ = ColorContrast.best({ NEAR_BLACK, WHITE }, backgrounds)
	if color == nil then
		return NEAR_BLACK
	end
	return color
end

return ColorContrast
