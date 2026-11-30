--!strict
-- Stage Evolution config (Stage 7 #257, plan/00_GAME_DESIGN.md §6, plan/02_CONTENT.md §5).
-- The same creature goes Stage 1 -> 2 -> 3 using duplicates of that species + coins + real time
-- (continues offline). Each stage raises size/visuals (CreatureLook), boost strength and income.
--
-- Proposed Ch1 economy numbers (against plan/02_CONTENT.md §5):
--   Ch1 values: Common 10-60, Uncommon 30-180, Rare 100-600, Epic 350-2.1K, Legendary 1.5K-9K.
--   Stage 1 -> 2: 3 duplicates + 150..20K coins + 5m..4h (early commons finish in 1-2 runs;
--   Epic/Legendary are multi-hour lab goals). Stage 2 -> 3: 5 duplicates + 4x coins + 3x time,
--   jumping to x2.5 boost and x6 income. Higher / Ch2+ / Rift rarities scale via fallbacks.

export type StageStep = {
	fromStage: number,
	toStage: number,
	duplicates: number,
	coinMult: number, -- multiplier on baseCoinsByRarity
	timeMult: number, -- multiplier on baseTimeByRarity
}

local Evolution = {}

Evolution.maxStage = 3
Evolution.maxSlots = 1 -- max concurrent stage-evolution jobs (2nd slot via expansion later)
Evolution.maxDuplicatesPerRequest = 20 -- upper bound for remote array guard
Evolution.minDurationSeconds = 1 -- safety floor after time-reduction boosts

-- Boost strength multiplier per stage (Stage 1..3; design: x1.5 stage 2, x2.5 stage 3)
Evolution.boostMult = { 1, 1.5, 2.5 }

-- Income multiplier per stage (Stage 1..3; matches plan/02_CONTENT.md §5 stageMult 1, 2.5, 6)
Evolution.incomeMult = { 1, 2.5, 6 }

-- Per-transition requirements, keyed by `fromStage` (1 = Stage 1->2, 2 = Stage 2->3)
Evolution.steps = {
	[1] = { fromStage = 1, toStage = 2, duplicates = 3, coinMult = 1, timeMult = 1 },
	[2] = { fromStage = 2, toStage = 3, duplicates = 5, coinMult = 4, timeMult = 3 },
} :: { [number]: StageStep }

-- Base coin cost (Stage 1 -> 2) by rarity id. Unlisted rarities fall back to rarity.mult * fallbackCoinPerMult.
Evolution.baseCoinsByRarity = {
	Common = 150,
	Uncommon = 450,
	Rare = 1500,
	Epic = 5000,
	Legendary = 20000,
	Mythic = 75000,
	Celestial = 250000,
} :: { [string]: number }
Evolution.fallbackCoinPerMult = 125

-- Base real-time duration in seconds (Stage 1 -> 2) by rarity id.
-- Stage 2 -> 3 multiplies by step.timeMult (x3), capped at maxDurationSeconds (24 h).
Evolution.baseTimeByRarity = {
	Common = 5 * 60, -- 5 min (S2->3: 15 min)
	Uncommon = 15 * 60, -- 15 min (S2->3: 45 min)
	Rare = 45 * 60, -- 45 min (S2->3: 2h 15m)
	Epic = 2 * 3600, -- 2 h (S2->3: 6 h)
	Legendary = 4 * 3600, -- 4 h (S2->3: 12 h)
	Mythic = 8 * 3600, -- 8 h (S2->3: 24 h)
} :: { [string]: number }
Evolution.fallbackBaseTimeSeconds = 12 * 3600 -- 12 h for Celestial+ / Rift rarities
Evolution.maxDurationSeconds = 24 * 3600 -- 24 h cap on any single evolution step

return Evolution
