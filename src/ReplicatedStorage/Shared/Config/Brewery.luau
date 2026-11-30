--!strict
-- Potion Brewery (Stage 7 #265, plan/00_GAME_DESIGN.md §11b): brew potions from coins + creature
-- essence. One job at a time; the finished potion is claimed into data.potions.owned.
-- Essence (data.essence) is earned when creatures are SOLD, a fixed amount per rarity (modifiers
-- and size do not count, so fancy creatures can't be farmed). Essence is never tradable.
-- Only potions that work today have a recipe (Evolution / Research potions come later).

export type Recipe = {
	potionId: string,
	coins: number,
	essence: number,
	seconds: number,
}

local MIN = 60

local Brewery = {}

Brewery.stationId = "PotionBrewery"

-- essence for selling one creature of this rarity (unknown rarity = 0)
Brewery.essencePerRarity = {
	Common = 1,
	Uncommon = 3,
	Rare = 10,
	Epic = 30,
	Legendary = 100,
	Mythic = 300,
	Celestial = 800,
	Cosmic = 2000,
	Astral = 4000,
	Galactic = 8000,
} :: { [string]: number }

-- Fusion inputs give this share of their (selling) essence when the fusion starts. Below 1 so
-- fusing stays worse for essence than selling.
Brewery.fusionShare = 0.5

Brewery.recipes = {
	{ potionId = "Luck1", coins = 1500, essence = 8, seconds = 5 * MIN },
	{ potionId = "Luck2", coins = 25000, essence = 120, seconds = 30 * MIN },
	{ potionId = "Modifier", coins = 5000, essence = 30, seconds = 10 * MIN },
	{ potionId = "Speed", coins = 4000, essence = 20, seconds = 8 * MIN },
	{ potionId = "Battery", coins = 3000, essence = 15, seconds = 6 * MIN },
	{ potionId = "Magnet", coins = 3500, essence = 18, seconds = 7 * MIN },
	{ potionId = "Coin", coins = 8000, essence = 50, seconds = 15 * MIN },
} :: { Recipe }

Brewery.byId = {} :: { [string]: Recipe }
for _, r in Brewery.recipes do
	Brewery.byId[r.potionId] = r
end

return Brewery
