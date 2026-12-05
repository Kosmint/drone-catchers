--!strict
-- RiftHitPips (Stage 11 #577): pure helper for the rift HUD's hits-left row. Given the hits
-- taken so far and the tier's maxHits, it returns the row of pips the HUD draws (one per
-- maxHits, left to right: the lost ones first, then the "next" pip the next hit takes, then the
-- full ones) plus the hits left, a short label and a danger flag. Pure and deterministic: no
-- Roblox services, no config, and the caller passes maxHits in. The drawing lives in a later
-- client Issue.
--
--   row(hits, maxHits) -> { pips, left, text, danger }
--
-- Covered by scripts/tests/RiftHitPips.spec.luau (run with lune).

export type Pip = "full" | "lost" | "next" -- "next" = the pip the next hit takes
export type Row = {
	pips: { Pip }, -- one per maxHits, left to right: lost ones first, then "next", then "full"
	left: number, -- hits left before the eject (0..maxHits)
	text: string, -- "3 hits left", "1 hit left", "Ejected"
	danger: boolean, -- true when only one hit is left (or none)
}

local RiftHitPips = {}

local MAX_HITS = 10

-- A finite number (any sign, 0 allowed), or nil for junk (nil, NaN, ±inf, non-numbers).
local function finiteNumber(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
		return n
	end
	return nil
end

-- A positive finite number, or nil for junk (nil, NaN, ±inf, <= 0, non-numbers).
local function positiveNumber(n: any): number?
	if type(n) == "number" and n == n and n > 0 and n < math.huge then
		return n
	end
	return nil
end

local function emptyRow(): Row
	return { pips = {}, left = 0, text = "", danger = false }
end

-- The row for `hits` taken so far against a tier with `maxHits`. `left = maxHits - hits` clamped
-- to 0..maxHits, so it matches RiftRules.ejected (left == 0 exactly when ejected is true for valid
-- input). The pips are `hits` (clamped) × "lost", then one "next" if any hit is left, then "full"
-- for the rest: always exactly maxHits pips. Bad input never errors: maxHits not a positive finite
-- number gives the empty row; hits junk counts as 0; both are floored and maxHits is capped at 10.
function RiftHitPips.row(hits: number?, maxHits: number?): Row
	local max = positiveNumber(maxHits)
	if max == nil then
		return emptyRow()
	end
	max = math.min(math.floor(max), MAX_HITS)
	if max < 1 then
		return emptyRow()
	end
	local h = finiteNumber(hits)
	local taken = if h == nil then 0 else math.floor(h)
	local left = math.clamp(max - taken, 0, max)
	local lost = math.clamp(taken, 0, max)

	local pips: { Pip } = {}
	for _ = 1, max do
		table.insert(pips, "full")
	end
	for i = 1, lost do
		pips[i] = "lost"
	end
	if left > 0 then
		pips[lost + 1] = "next"
	end

	local text: string
	if left == 0 then
		text = "Ejected"
	elseif left == 1 then
		text = "1 hit left"
	else
		text = string.format("%d hits left", left)
	end

	return { pips = pips, left = left, text = text, danger = left <= 1 }
end

return RiftHitPips
