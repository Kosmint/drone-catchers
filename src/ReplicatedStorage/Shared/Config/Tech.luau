--!strict
-- Propulsion Tech (Stage 9 #337; plan/02_CONTENT.md §4 "Propulsion Tech"): the chapter gate.
-- Buying a tech needs: the engine maxed for the current tech + `cost` coins + at least
-- `collectionPct` of the previous chapter's creatures caught (CollectionRules.chapterSummary).
-- The server buys it (TechService -> data.rocket.tech); Stats.maxChapter reads rocket.tech.
-- Rules: Shared/TechRules. Later techs (Ion Drive, Warp Drive, ...) get a row here.

export type Tech = {
	id: string, -- the value saved in data.rocket.tech (= Config/Chapters `tech`)
	name: string,
	chapter: number, -- the chapter it opens
	requires: string, -- the tech the player must have now
	cost: number, -- coins
	collectionChapter: number, -- chapter whose Collection Book % is checked
	collectionPct: number, -- 0..1 of that chapter's creatures caught at least once
	rocketModel: string, -- Assets.Rockets model shown by the unlock cinematic
	rocketFallback: string, -- used while `rocketModel` is not in the place yet
}

local Tech = {}

-- the tech every new save starts with (Types.default: rocket.tech = "Chemical")
Tech.starter = "Chemical"

Tech.list = {
	{
		id = "OrbitalBooster",
		name = "Orbital Booster",
		chapter = 2,
		requires = "Chemical",
		-- about 2x the last Engine level (29 -> 30 costs ~1.24M): a big goal, not a wall
		cost = 2_500_000,
		collectionChapter = 1,
		collectionPct = 0.6,
		-- Assets.Rockets.T3 (lead, Studio v372) = Config/Rocket tier T3 (fromTech); T2 if the model is missing
		rocketModel = "T3",
		rocketFallback = "T2",
	},
} :: { Tech }

Tech.byId = {} :: { [string]: Tech }
for _, t in Tech.list do
	Tech.byId[t.id] = t
end

-- the unlock cinematic (TechUnlockController): about 4 s, skippable
Tech.cinematic = {
	seconds = 4,
	swapAt = 1.6, -- the rocket model swaps tier here
	stingTier = 5, -- Config/Celebrations tier whose sound is reused as the sting (no new sound ids)
}

return Tech
