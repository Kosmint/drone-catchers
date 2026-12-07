--!strict
-- Boosts (Stage 6 contract, plan/00_GAME_DESIGN.md §6): creatures placed in Galaxy Aquarium boost
-- slots earn x2 income AND give their boost (Config/Creatures `boost = { family, stat, amount }`).
-- This table says what each boost stat does, how it stacks and where it is capped.
-- `amount` is a fraction (0.03 = +3 %); evolution stages multiply it (stageMult).

export type Family = "Money" | "Protection" | "Speed" | "Time" | "Luck"
export type StatDef = {
	family: Family,
	label: string, -- shown on cards and in the boost display ("+6% income")
	cap: number, -- the most the summed fraction can reach (0.5 = +50 %)
	-- how the sum is used (Shared/BoostRules): "more" = x(1 + sum), "less" = x(1 - sum),
	-- "hits" = + floor(sum / 0.1) extra hits (armor: every 10 % = +1 hit)
	mode: "more" | "less" | "hits",
	live: boolean?, -- false = no system reads this stat yet; BoostRules.describe adds " (soon)"
}

local Boosts = {}

-- start 3 since 2026-12-04 (balance decision, #474 sim); older saves below 3 are raised on load
-- (ExpansionRules.raiseBaseSlots). Expansions add their bonus on top (ExpansionRules.slotsFor).
Boosts.slots = { start = 3, max = 10 } -- data.habitat.slots
Boosts.stageMult = { 1, 1.5, 2.5, 4 } -- evolution stage 1..4 (design: x1.5 / x2.5)

Boosts.stats = {
	-- Money
	income = { family = "Money", label = "income", cap = 1.0, mode = "more" },
	sellPrice = { family = "Money", label = "sell price", cap = 0.5, mode = "more" },
	-- Protection
	armor = { family = "Protection", label = "hull", cap = 0.3, mode = "hits" }, -- at most +3 hits
	batteryOnCatch = { family = "Protection", label = "battery back per catch", cap = 0.1, mode = "more" },
	-- Chapter 2 stats (#336, live since #428): sunlightRegen cuts the battery drain in sunlit zones
	-- (Chapters `sunlight = true`) by that fraction (BoostRules.sunlightDrainMult).
	sunlightRegen = { family = "Protection", label = "battery regen in sunlight", cap = 0.2, mode = "more" },
	-- Speed
	droneSpeed = { family = "Speed", label = "drone speed", cap = 0.3, mode = "more" },
	launchCooldown = { family = "Speed", label = "launch cooldown", cap = 0.5, mode = "less" },
	ascentSpeed = { family = "Speed", label = "ascent speed", cap = 0.3, mode = "more" }, -- Ch2 (#336, live #428)
	-- Time
	offlineCap = { family = "Time", label = "offline time", cap = 1.0, mode = "more" },
	evolveTime = { family = "Time", label = "evolution time", cap = 0.5, mode = "less" },
	researchTime = { family = "Time", label = "research time", cap = 0.5, mode = "less" }, -- Ch2 (#336, live #428)
	-- Luck
	luck = { family = "Luck", label = "luck", cap = 2.0, mode = "more" },
	scannerRange = { family = "Luck", label = "scanner range", cap = 0.5, mode = "more" },
	creaturesPerZone = { family = "Luck", label = "creatures per zone", cap = 0.3, mode = "more" }, -- Ch2 (#336, live #428)
} :: { [string]: StatDef }

Boosts.familyColors = {
	Money = Color3.fromRGB(255, 196, 64),
	Protection = Color3.fromRGB(90, 200, 255),
	Speed = Color3.fromRGB(120, 230, 140),
	Time = Color3.fromRGB(190, 150, 255),
	Luck = Color3.fromRGB(255, 120, 190),
} :: { [Family]: Color3 }

-- Luck (plan/02_CONTENT.md Luck Reactor): +5 % per reactor level, creature luck boosts add on top;
-- the total multiplier is capped at Balance.luck.cap. Luck multiplies the spawn weight of Rare and
-- rarer creatures (Shared/BoostRules.rarityWeights).
Boosts.luckPerReactorLevel = 0.05
Boosts.luckFromRank = 3 -- Rare and rarer get luck x weight

-- Modifier chance (plan/02_CONTENT.md Modifier Infuser): +4 % per infuser level, multiplicative on
-- Modifiers.BASE_CHANCE; capped at Modifiers.MAX_CHANCE.
Boosts.modifierPerInfuserLevel = 0.04

return Boosts
