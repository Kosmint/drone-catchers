--!strict
-- CapsuleRules: which creatures the emergency capsule saves when the drone explodes at
-- 0 hull (plan/00_GAME_DESIGN.md "Return trip", #66). Pure; the server calls it with its
-- own RNG (ExpeditionService.finalize), never the client.
--   keep(cargo, fraction, rng) -> (kept, lost)
-- Rules: an empty cargo keeps nothing. Otherwise max(1, floor(#cargo * fraction)) items are
-- kept; the single rarest item (rarity rank, ties -> higher value, then earlier catch) is
-- always one of them, the rest are drawn at random. Both lists keep the catch order.
local Creatures = require(script.Parent.Config.Creatures)
local Rarities = require(script.Parent.Config.Rarities)

export type Item = { creature: string, value: number }
export type Rng = { NextInteger: (self: any, lo: number, hi: number) -> number }

local CapsuleRules = {}

local function rankOf(item: Item): number
	local def = Creatures.byId[item.creature]
	local rarity = def and Rarities.byId[def.rarity]
	return if rarity then rarity.rank else 0
end

-- Index of the item the capsule always saves (nil for an empty cargo).
function CapsuleRules.rarestIndex<T>(cargo: { T & Item }): number?
	local best: number? = nil
	local bestRank, bestValue = -math.huge, -math.huge
	for i, item in cargo do
		local rank, value = rankOf(item), item.value
		if rank > bestRank or (rank == bestRank and value > bestValue) then
			best, bestRank, bestValue = i, rank, value
		end
	end
	return best
end

-- How many items survive out of `n`.
function CapsuleRules.keepCount(n: number, fraction: number): number
	if n <= 0 then
		return 0
	end
	return math.clamp(math.floor(n * math.clamp(fraction, 0, 1)), 1, n)
end

function CapsuleRules.keep<T>(cargo: { T & Item }, fraction: number, rng: Rng): ({ T & Item }, { T & Item })
	local n = #cargo
	local kept: { T & Item }, lost: { T & Item } = {}, {}
	local rarest = CapsuleRules.rarestIndex(cargo)
	if n == 0 or not rarest then
		return kept, lost
	end
	local keepIdx: { [number]: boolean } = { [rarest] = true }
	-- the others, shuffled (partial Fisher-Yates): the first k-1 survive
	local pool: { number } = {}
	for i = 1, n do
		if i ~= rarest then
			table.insert(pool, i)
		end
	end
	local extra = CapsuleRules.keepCount(n, fraction) - 1
	for j = 1, extra do
		local pick = rng:NextInteger(j, #pool)
		pool[j], pool[pick] = pool[pick], pool[j]
		keepIdx[pool[j]] = true
	end
	for i, item in cargo do
		table.insert(if keepIdx[i] then kept else lost, item)
	end
	return kept, lost
end

return CapsuleRules
