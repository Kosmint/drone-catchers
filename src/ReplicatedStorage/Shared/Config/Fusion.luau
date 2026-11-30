--!strict
-- Fusion config (Stage 7 #263, plan/00_GAME_DESIGN.md §6): 3/5/10 creatures of one rarity become one
-- creature of the NEXT rarity, with a guaranteed modifier. Odds live here; the roll is FusionRules.roll.
local Fusion = {}

Fusion.counts = { 3, 5, 10 } :: { number }
Fusion.maxJobs = 1 -- one fusion job at a time (separate from the evolution slot)
Fusion.maxInputsPerRequest = 10 -- remote array guard

-- Highest rarity Fusion can OUTPUT. Never Secret, never a rift rarity (Rarities.rift).
Fusion.maxOutputRarity = "Mythic"

-- Real time per INPUT rarity, seconds (2 min for Common, hours for the top).
Fusion.durationByRarity = {
	Common = 2 * 60,
	Uncommon = 10 * 60,
	Rare = 30 * 60,
	Epic = 2 * 3600,
	Legendary = 6 * 3600,
} :: { [string]: number }

-- More inputs = better modifiers: weight' = Modifiers.weight * (1 + modBias * (index - 1)), where
-- index is the modifier's position in Config/Modifiers (rarer = later). Rift-only and not-yet-reached
-- chapter modifiers are never offered.
Fusion.modBias = { [3] = 0, [5] = 0.35, [10] = 0.9 } :: { [number]: number }

-- Bigger sizes with more inputs: sizes below minSizeIndex are removed, then
-- weight' = Balance.sizes weight * (1 + sizeBias * (index - 1)).
Fusion.minSizeIndex = { [3] = 2, [5] = 2, [10] = 3 } :: { [number]: number }
Fusion.sizeBias = { [3] = 0.5, [5] = 1.5, [10] = 4 } :: { [number]: number }

-- The output must be worth at least valueFloor x the real total value of its inputs
-- (Stats.creatureValue, so modifiers, size and stage count). No hidden multiplier: if the roll falls
-- short, FusionRules.roll raises the modifier first, then the size.
Fusion.valueFloor = 1.25

return Fusion
