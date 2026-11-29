--!strict
-- Companions (Stage 6 #229, plan/00_GAME_DESIGN.md §5d): a caught creature equipped as your travel
-- buddy. It follows you at the base (other players see it) and floats beside the drone in flight.
-- It gives one small bonus that counts toward the same caps as aquarium boosts (Config/Boosts), so
-- companions never push past what the aquarium already allows (Shared/BoostRules.totalsWith).
--
-- Data: data.companions = { slots, equipped = { uid } }; every owned creature has
-- `origin` ("caught" | "robux"; missing = "caught"). Robux special pets come in Stage 12.

local Companions = {}

Companions.slots = {
	start = 1, -- everyone
	collectionChapter = 1, -- +1 when this chapter's Collection Book is complete
	max = 3, -- the 3rd is the "+1 Pet Slot" gamepass (Stage 12)
}

-- Bonus a caught creature gives by its rarity (fraction: 0.01 = +1 %). Rarer than Legendary = 3 %.
Companions.bonusByRarity = {
	Common = 0.01,
	Uncommon = 0.015,
	Rare = 0.02,
	Epic = 0.025,
	Legendary = 0.03,
} :: { [string]: number }
Companions.bonusAboveLegendary = 0.03
Companions.robuxBonus = 0.05 -- special pets (Stage 12)

-- Which boost stat the bonus goes to: the family of the creature's own boost (Config/Creatures).
-- Coins, luck or battery; any other family gives coins.
Companions.statByFamily = {
	Money = "income",
	Luck = "luck",
	Protection = "batteryOnCatch",
} :: { [string]: string }
Companions.defaultStat = "income"

-- Look (CompanionController)
Companions.view = {
	baseRadius = 150, -- other players' companions render only this close (studs)
	shoulder = Vector3.new(2.6, 2.2, 1.2), -- offset from the root part (right, up, back), per slot spread
	spread = 2.4, -- studs between companions of one player
	bobHeight = 0.35,
	bobSpeed = 2.2,
	scale = 2.4, -- size at the base (studs, longest side)
	-- beside the drone in flight: behind (x, flipped with the drone's heading) and above (y), ~9.5
	-- studs out so it sits outside the drone's inner ring (~8 studs) and never reads as a wild
	-- creature in the beam; z < 0 puts it a little behind the flight plane (camera looks from +z)
	flightOffset = Vector3.new(-7, 6.5, -1),
	flightScale = 3.2,
	-- "this one is yours" in flight: pink outline + small ★ badge (wild creatures have neither)
	flightOutline = Color3.fromRGB(255, 120, 190),
	badgeSize = 22, -- px
}

return Companions
