--!strict
-- The player's base (Stage 5 contract, plan/00_GAME_DESIGN.md §5): plots and stations.
-- BaseService gives every player one plot (index 1..maxPlots) and the plot's stations unlock
-- from the player's data. Station models live in the plot (Studio work, lead): each station is a
-- Model named after its id with a BasePart "Prompt" that carries the ProximityPrompt.

-- "edgeOfSpace" = Ch1 late: the player's best altitude reached Base.lateUnlockZone (StationRules)
export type Unlock = "start" | "firstRun" | "firstCatch" | "edgeOfSpace"
export type Station = {
	id: string,
	name: string,
	unlock: Unlock,
	prompt: string, -- ProximityPrompt ActionText
	upgrades: string?, -- Config/Upgrades category this station sells ("drone", "rocket", "base")
	-- single upgrades this station sells instead of the category's station (StationRules.stationFor)
	sells: { category: string, ids: { string } }?,
}

local Base = {}

-- plots: one per player, side by side along +X from the origin, far from FlightSpace (X 20000)
Base.maxPlots = 8 -- Players.MaxPlayers must not be higher
Base.plotOrigin = Vector3.new(0, 0, 0)
Base.plotSpacing = 400 -- studs between plot centres
-- the plot template (built by the lead in Studio); BaseService clones it per player
Base.templatePath = { "ServerStorage", "PlotTemplate" }

Base.stations = {
	{ id = "LaunchPad", name = "Launch Pad", unlock = "start", prompt = "Mission Control" },
	{ id = "Hangar", name = "Drone Hangar", unlock = "start", prompt = "Upgrade Drone", upgrades = "drone" },
	{ id = "Market", name = "Market", unlock = "start", prompt = "Sell Creatures" },
	{ id = "Storage", name = "Storage Vault", unlock = "start", prompt = "Open Vault", upgrades = "base" },
	{ id = "Workshop", name = "Rocket Workshop", unlock = "firstRun", prompt = "Upgrade Rocket", upgrades = "rocket" },
	-- Stage 7 (#266): timed tech tree; the model is Workspace.Base.ResearchStation (lead, Studio)
	{ id = "ResearchStation", name = "Research Station", unlock = "firstRun", prompt = "Research" },
	-- Stage 8 (#286): telescope + sky map of upcoming Sky Events; Workspace.Base.Observatory
	{ id = "Observatory", name = "Observatory", unlock = "firstRun", prompt = "Stargaze" },
	{ id = "Aquarium", name = "Galaxy Aquarium", unlock = "start", prompt = "Boost Slots" },
	-- Stage 7 (#265): brew potions from coins + essence; the model is Workspace.Base.PotionBrewery
	{ id = "PotionBrewery", name = "Potion Brewery", unlock = "edgeOfSpace", prompt = "Brew" },
	{
		id = "ModifierInfuser",
		name = "Modifier Infuser",
		unlock = "edgeOfSpace",
		prompt = "Infuse",
		sells = { category = "base", ids = { "modifierInfuser" } },
	},
	{
		id = "LuckReactor",
		name = "Luck Reactor",
		unlock = "edgeOfSpace",
		prompt = "Boost Luck",
		sells = { category = "base", ids = { "luckReactor" } },
	},
} :: { Station }

-- zone (Config/Chapters) whose bottom the best altitude must reach for "edgeOfSpace" stations
Base.lateUnlockZone = "EdgeOfSpace"

local byId: { [string]: Station } = {}
for _, s in Base.stations do
	byId[s.id] = s
end
Base.stationById = byId

-- What BuyUpgrade sells now (per Config/Upgrades category). Upgrades whose effect isn't in the
-- game yet stay off this list, so nobody pays for nothing: fuel (Perfect window / steadier ascent)
-- and heat shield (Ch3) join when their effect lands.
Base.forSale = {
	drone = {
		battery = true,
		speed = true,
		beamStrength = true,
		beamRange = true,
		cargo = true,
		scanner = true,
		armor = true,
	},
	rocket = { engine = true },
	base = { storage = true, luckReactor = true, modifierInfuser = true },
} :: { [string]: { [string]: boolean } }

-- Storage: creatures beyond the cap are never lost. When a run brings home more than fits, the
-- overflow is sold at its full Market price (High Demand included) with a toast that says so.
Base.overflow = "autoSell"

-- online income: EconomyService pays income every tick (coins/sec x tickSeconds)
Base.incomeTickSeconds = 5

return Base
