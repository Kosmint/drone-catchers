--!strict
-- Research Station tech tree (Stage 7 #266, plan/00_GAME_DESIGN.md §6b).
-- Permanent upgrades that cost coins and take real time (continues offline). One job at a time.
-- Effect kinds (Shared/ResearchRules turns them into multipliers):
--   mult   : value is a fraction added to a x1 multiplier (0.10 = +10 %)
--   add    : value is added (hull hits, offline cap seconds)
-- Effect keys wired today: battery, beamRange, scanner, sellMult, incomeMult (mult); armor,
-- offlineCap (add). Keys with `pending = true` are in the tree for later but cannot be started
-- yet (their system isn't in the game): evolveTime / brewTime (Evolution Lab, Potions),
-- autoSell (Auto-Sorter), eventWarning / eventChance (Exploration, sky events).
export type Branch = { id: string, name: string, color: Color3 }
export type Effect = { key: string, kind: "mult" | "add", value: number }
export type Node = {
	id: string,
	name: string,
	desc: string,
	branch: string,
	cost: number,
	seconds: number, -- research time
	requires: { string }, -- node ids that must be done first
	effect: Effect,
	pending: boolean?,
}

local Research = {}

Research.branches = {
	{ id = "Drone", name = "Drone Tech", color = Color3.fromRGB(57, 213, 255) },
	{ id = "Economy", name = "Economy", color = Color3.fromRGB(255, 184, 77) },
	{ id = "Exploration", name = "Exploration", color = Color3.fromRGB(102, 212, 156) },
	{ id = "Lab", name = "Lab", color = Color3.fromRGB(179, 136, 255) },
} :: { Branch }

local MIN = 60
local HOUR = 3600

Research.nodes = {
	-- Drone Tech
	{
		id = "EfficientCells",
		name = "Efficient Cells",
		desc = "+10% battery",
		branch = "Drone",
		cost = 400,
		seconds = 10 * MIN,
		requires = {},
		effect = { key = "battery", kind = "mult", value = 0.10 },
	},
	{
		id = "BetterLenses",
		name = "Better Lenses",
		desc = "+10% scanner range",
		branch = "Drone",
		cost = 600,
		seconds = 15 * MIN,
		requires = {},
		effect = { key = "scanner", kind = "mult", value = 0.10 },
	},
	{
		id = "WideBeam",
		name = "Wide Beam",
		desc = "+10% beam range",
		branch = "Drone",
		cost = 1500,
		seconds = 30 * MIN,
		requires = { "BetterLenses" },
		effect = { key = "beamRange", kind = "mult", value = 0.10 },
	},
	{
		id = "ReinforcedHull",
		name = "Reinforced Hull",
		desc = "+1 hull",
		branch = "Drone",
		cost = 4000,
		seconds = 1 * HOUR,
		requires = { "EfficientCells" },
		effect = { key = "armor", kind = "add", value = 1 },
	},
	{
		id = "DeepCells",
		name = "Deep Cells",
		desc = "+15% battery",
		branch = "Drone",
		cost = 12000,
		seconds = 3 * HOUR,
		requires = { "EfficientCells", "ReinforcedHull" },
		effect = { key = "battery", kind = "mult", value = 0.15 },
	},
	-- Economy
	{
		id = "MarketContacts",
		name = "Market Contacts",
		desc = "+10% sell price",
		branch = "Economy",
		cost = 800,
		seconds = 20 * MIN,
		requires = {},
		effect = { key = "sellMult", kind = "mult", value = 0.10 },
	},
	{
		id = "LongTermStorage",
		name = "Long-term Storage",
		desc = "+1 h offline earnings cap",
		branch = "Economy",
		cost = 2500,
		seconds = 45 * MIN,
		requires = { "MarketContacts" },
		effect = { key = "offlineCap", kind = "add", value = 1 * HOUR },
	},
	{
		id = "CompoundInterest",
		name = "Compound Interest",
		desc = "+5% creature income",
		branch = "Economy",
		cost = 6000,
		seconds = 2 * HOUR,
		requires = { "MarketContacts" },
		effect = { key = "incomeMult", kind = "mult", value = 0.05 },
	},
	{
		id = "TradeNetwork",
		name = "Trade Network",
		desc = "+15% sell price",
		branch = "Economy",
		cost = 20000,
		seconds = 8 * HOUR,
		requires = { "LongTermStorage", "CompoundInterest" },
		effect = { key = "sellMult", kind = "mult", value = 0.15 },
	},
	{
		id = "AutoSorter",
		name = "Auto-Sorter",
		desc = "Auto-sell junk catches",
		branch = "Economy",
		cost = 8000,
		seconds = 3 * HOUR,
		requires = { "MarketContacts" },
		effect = { key = "autoSell", kind = "add", value = 1 },
		pending = true,
	},
	-- Exploration (stubs: the effects land with the sky events)
	{
		id = "SkyCharts",
		name = "Sky Charts",
		desc = "Spot sky events earlier",
		branch = "Exploration",
		cost = 1200,
		seconds = 30 * MIN,
		requires = {},
		effect = { key = "eventWarning", kind = "mult", value = 0.25 },
		pending = true,
	},
	{
		id = "EventMagnet",
		name = "Event Magnet",
		desc = "More sky events per flight",
		branch = "Exploration",
		cost = 5000,
		seconds = 2 * HOUR,
		requires = { "SkyCharts" },
		effect = { key = "eventChance", kind = "mult", value = 0.15 },
		pending = true,
	},
	-- Lab (effects land with the Evolution Lab and Potion Brewery)
	{
		id = "QuickEvolve",
		name = "Quick Evolve",
		desc = "-15% evolve time",
		branch = "Lab",
		cost = 3000,
		seconds = 1 * HOUR,
		requires = {},
		effect = { key = "evolveTime", kind = "mult", value = -0.15 },
		pending = true,
	},
	{
		id = "BrewingMastery",
		name = "Brewing Mastery",
		desc = "-20% brew time",
		branch = "Lab",
		cost = 5000,
		seconds = 2 * HOUR,
		requires = { "QuickEvolve" },
		effect = { key = "brewTime", kind = "mult", value = -0.20 },
		pending = true,
	},
} :: { Node }

-- Safety caps on the total multiplier of a key (spec checks every tree stays under them).
Research.caps = {
	battery = 1.0, -- at most +100 %
	scanner = 1.0,
	beamRange = 1.0,
	sellMult = 1.0,
	incomeMult = 1.0,
	armor = 5, -- at most +5 hull
	offlineCap = 8 * HOUR,
} :: { [string]: number }

-- How many researches can run at once (a 2nd slot comes from an expansion, later).
Research.baseSlots = 1

local byId: { [string]: Node } = {}
for _, n in Research.nodes do
	byId[n.id] = n
end
Research.byId = byId

return Research
