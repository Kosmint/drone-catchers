--!strict
-- RiftRules (Stage 11 #499): pure rules for the rift roll. No Roblox services, no config; the
-- caller passes the tier list in (Config/Stage 11 comes later). The server rolls once per launch
-- and the highest tier rolled wins. Effective odds are the base odds divided by luck, with a floor.
-- Covered by scripts/tests/RiftRules.spec.luau (run with lune).
--
--   effectiveOdds(odds, luck, minOdds) -> number            -- "1 in N" after luck; minOdds default 2
--   roll(tiers, luck, rng, minOdds)    -> (index, id)       -- rarest down; first hit wins; (0, nil)
--   announceLevel(index)               -> "none" | "server" | "global"
--   ejected(hits, maxHits)             -> boolean
--   duration(seconds)                  -> 60..120 (bad input -> 90)
--   takeGoalCard(rifts, limit)         -> boolean  -- the goal card on a player's first `limit` rifts

export type Tier = { id: string, odds: number }

local RiftRules = {}

local DEFAULT_MIN_ODDS = 2
local MIN_DURATION = 60
local MAX_DURATION = 120
local DEFAULT_DURATION = 90

-- A finite positive number, or nil for junk (nil, NaN, ±inf, <= 0, non-numbers).
local function positiveNumber(n: any): number?
	if type(n) == "number" and n == n and n > 0 and n < math.huge then
		return n
	end
	return nil
end

-- A finite number (any sign, 0 allowed), or nil for junk (nil, NaN, ±inf, non-numbers).
local function finiteNumber(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
		return n
	end
	return nil
end

-- "1 in N" after luck, floored at minOdds. Bad luck (nil, NaN, <= 0, inf) counts as 1; bad odds
-- (nil, NaN, <= 0, inf) never roll (math.huge).
function RiftRules.effectiveOdds(odds: number?, luck: number?, minOdds: number?): number
	local o = positiveNumber(odds)
	if o == nil then
		return math.huge
	end
	local l = positiveNumber(luck) or 1
	local floor = positiveNumber(minOdds) or DEFAULT_MIN_ODDS
	return math.max(o / l, floor)
end

-- Roll once. `tiers` is ordered from the most common (index 1) to the rarest (last). Rolls every
-- tier from the rarest down; the first hit wins, so the highest tier rolled is returned. `rng`
-- returns a number in [0, 1); a tier hits when rng() < 1 / effectiveOdds. Returns the tier's index
-- and id, or (0, nil) when nothing hit. Bad tier entries (not a table, or no string id) are skipped.
function RiftRules.roll(tiers: { Tier }?, luck: number?, rng: () -> number, minOdds: number?): (number, string?)
	if type(tiers) ~= "table" or type(rng) ~= "function" then
		return 0, nil
	end
	local l = positiveNumber(luck) or 1
	local floor = positiveNumber(minOdds) or DEFAULT_MIN_ODDS
	for i = #tiers, 1, -1 do
		local tier = tiers[i]
		if type(tier) == "table" then
			local id = tier.id
			if type(id) == "string" then
				if rng() < 1 / RiftRules.effectiveOdds(tier.odds, l, floor) then
					return i, id
				end
			end
		end
	end
	return 0, nil
end

-- Announcement band for a rolled tier index: server banner from 3, global from 6 (§9).
function RiftRules.announceLevel(index: number?): string
	if type(index) ~= "number" or index ~= index then
		return "none"
	end
	if index >= 6 then
		return "global"
	elseif index >= 3 then
		return "server"
	end
	return "none"
end

-- True once the drone has taken `hits` >= `maxHits` (ejected early, keeps the catch). Bad input
-- (nil, NaN, inf, non-numbers, or a non-positive maxHits) -> false.
function RiftRules.ejected(hits: number?, maxHits: number?): boolean
	local h = finiteNumber(hits)
	local max = positiveNumber(maxHits)
	if h == nil or max == nil then
		return false
	end
	return h >= max
end

-- Clamps a rift's run length into 60..120 s; bad input (nil, NaN, inf, non-numbers) -> 90.
function RiftRules.duration(seconds: number?): number
	local s = finiteNumber(seconds)
	if s == nil then
		return DEFAULT_DURATION
	end
	return math.clamp(s, MIN_DURATION, MAX_DURATION)
end

-- The rift goal card (#580): "Rare rift creatures! ..." shows on a player's first `limit` rifts.
-- `rifts` is the profile's data.rifts. When the card should show, counts it in rifts.goalCards and
-- returns true; otherwise returns false. A junk count (nil, NaN, inf, negative, non-number) counts
-- as 0 shown and is repaired; junk `rifts` or `limit` never errors and shows nothing.
function RiftRules.takeGoalCard(rifts: any, limit: number?): boolean
	if type(rifts) ~= "table" then
		return false
	end
	local cap = finiteNumber(limit)
	if not cap or cap < 1 then
		return false
	end
	local n = finiteNumber(rifts.goalCards)
	local shown = if n and n > 0 then math.floor(n) else 0
	if shown >= math.floor(cap) then
		rifts.goalCards = shown
		return false
	end
	rifts.goalCards = shown + 1
	return true
end

return RiftRules
