--!strict
-- RiftOddsView (Stage 11 #510): pure text and number helpers for the Rift Odds Board — the panel
-- that shows every rift tier with its odds at the player's current luck (plan/00_GAME_DESIGN.md
-- §9-§10). Only turns numbers and tier data into strings; the panel itself just lays the rows out.
-- The odds math comes from RiftRules.effectiveOdds (never copied).
--
--   oneIn(n)                      -> "1 in 500", "1 in 2.5K", "1 in 1B"; math.huge -> "never"
--   percent(n)                    -> "0.20%", "0.00000010%"; math.huge -> "0%"
--   rows(tiers, luck, minOdds)    -> one row per tier for the board
--   luckText(luck)                -> "Luck ×2.35"
--
-- Covered by scripts/tests/RiftOddsView.spec.luau (run with lune).

local RiftRules = require(script.Parent.RiftRules)

export type Row = {
	id: string,
	name: string,
	index: number,
	base: string, -- oneIn(odds)
	now: string, -- oneIn(effectiveOdds(odds, luck, minOdds))
	better: boolean, -- luck made it likelier
	available: boolean, -- the tier has creatures
}

local RiftOddsView = {}

-- K, M, B, T cover the ladder (odds never exceed 1 in 1,000,000,000 = B) with headroom.
local SUFFIXES = { "K", "M", "B", "T" }

-- A finite positive number, or nil for junk (nil, NaN, ±inf, <= 0, non-numbers).
local function positiveNumber(n: any): number?
	if type(n) == "number" and n == n and n > 0 and n < math.huge then
		return n
	end
	return nil
end

-- Rounds to one decimal and drops a trailing ".0" ("2.5", "10", "1").
local function oneDecimal(n: number): string
	return ("%.1f"):format(n):gsub("%.0$", "")
end

-- "1 in 500", "1 in 2.5K", "1 in 10K", "1 in 1M", "1 in 1B". Under 1000 it is a whole number
-- (208.5 -> "1 in 209"); K/M/B show one decimal only when it is not ".0". Bad odds (nil, NaN, <= 0, inf, non-numbers) -> "never".
function RiftOddsView.oneIn(n: number?): string
	local odds = positiveNumber(n)
	if odds == nil then
		return "never"
	end
	local whole = math.floor(odds + 0.5)
	if whole < 1000 then
		return "1 in " .. tostring(math.max(whole, 1)) -- whole numbers under 1000 (208.5 -> 209)
	end
	local v = math.max(odds, 1000) -- 999.5+ rounds up to 1000 = 1K
	local tier = 0
	while v >= 1000 and tier < #SUFFIXES do
		v /= 1000
		tier += 1
	end
	v = math.floor(v * 10 + 0.5) / 10 -- round to one decimal
	if v >= 1000 and tier < #SUFFIXES then
		v /= 1000 -- carry: 999.9K -> 1M
		tier += 1
	end
	return "1 in " .. oneDecimal(v) .. SUFFIXES[tier]
end

-- The per-launch chance as a percent with two significant digits: 500 -> "0.20%",
-- 1e9 -> "0.00000010%". Bad odds (nil, NaN, <= 0, inf, non-numbers) -> "0%".
function RiftOddsView.percent(n: number?): string
	local odds = positiveNumber(n)
	if odds == nil then
		return "0%"
	end
	local p = 100 / odds
	local decimals = math.max(0, 1 - math.floor(math.log10(p)))
	return ("%." .. tostring(decimals) .. "f"):format(p) .. "%"
end

-- One row per tier, in order. Bad tier entries (not a table, or no string id) are skipped; a row
-- for a valid entry has base = oneIn(odds), now = oneIn(effectiveOdds(odds, luck, minOdds)),
-- better = luck made it likelier, available = the tier's creatures list is non-empty.
function RiftOddsView.rows(tiers: { any }?, luck: number?, minOdds: number?): { Row }
	local out: { Row } = {}
	if type(tiers) ~= "table" then
		return out
	end
	for _, tier in ipairs(tiers) do
		if type(tier) == "table" and type(tier.id) == "string" then
			local odds = positiveNumber(tier.odds)
			local eff = RiftRules.effectiveOdds(tier.odds, luck, minOdds)
			table.insert(out, {
				id = tier.id,
				name = if type(tier.name) == "string" then tier.name else tier.id,
				index = if type(tier.index) == "number" then tier.index else 0,
				base = RiftOddsView.oneIn(tier.odds),
				now = RiftOddsView.oneIn(eff),
				better = odds ~= nil and eff < odds,
				available = type(tier.creatures) == "table" and #tier.creatures > 0,
			})
		end
	end
	return out
end

-- "Luck ×2.35": two decimals with trailing zeros removed (×2, ×2.5, ×2.35). Bad luck
-- (nil, NaN, <= 0, inf, non-numbers) -> "Luck ×1".
function RiftOddsView.luckText(luck: number?): string
	local l = positiveNumber(luck)
	if l == nil then
		return "Luck ×1"
	end
	return "Luck ×" .. (("%.2f"):format(l):gsub("0+$", ""):gsub("%.$", ""))
end

return RiftOddsView
