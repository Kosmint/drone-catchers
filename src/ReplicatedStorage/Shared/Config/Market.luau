--!strict
-- Market / Sell Terminal (Stage 5 contract, plan/00_GAME_DESIGN.md §5): selling creatures and the
-- High Demand board. The board is the SAME on every server and client: it is rolled from the
-- rotation slot (floor(serverTime / rotationSeconds)), so no remote is needed to show it
-- (Shared/EconomyRules.demandBoard). The server prices every sale itself.

export type DemandKind = "creature" | "rarity" | "modifier"

local Market = {}

Market.rotationSeconds = 3 * 3600 -- the board changes every 3 hours (visible countdown)
Market.slots = 3 -- entries on the board at once
-- each entry is one of these kinds (relative weights)
Market.kindWeights = { creature = 50, rarity = 30, modifier = 20 } :: { [string]: number }
-- bonus on top of the normal price: +50% .. +200%, in steps of 25%
Market.bonus = { min = 0.5, max = 2.0, step = 0.25 }
-- rarity entries come from this part of the ladder only (no "sell your Supernova for +200%")
Market.rarityMaxRank = 5 -- up to Legendary
-- entries never stack: a creature matching several entries gets the single biggest bonus
Market.stack = false

-- selling a creature this rare or rarer asks for a confirm tap first (client UX only)
Market.confirmFromRank = 4 -- Epic
-- one SellCreatures call sells at most this many creatures (the server rejects bigger lists)
Market.maxPerSale = 200

return Market
