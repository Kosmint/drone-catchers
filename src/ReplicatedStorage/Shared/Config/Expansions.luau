--!strict
-- Base expansions (Stage 7 #270, plan/00_GAME_DESIGN.md §5 "Base Expansion", §6 boost slots,
-- §6b research slots). The player buys new land next to their plot; each piece gives a permanent
-- bonus. Values are the lead's reversible assumption (logged on #26): change them here only.
-- Land models: Workspace.Base.Expansions.<id> (Studio, lead). Bought in `order`, coins only.

export type Expansion = {
	id: string,
	name: string,
	cost: number, -- coins
	requires: string?, -- id of the expansion that must be owned first
	needsEdgeOfSpace: boolean?, -- best altitude reached the Edge of Space (StationRules rule)
	boostSlots: number, -- extra Galaxy Aquarium boost slots
	storage: number, -- extra storage cap
	researchSlots: number, -- extra research slots (used by the Research Station, #266)
	blurb: string, -- one line shown on the deed card
	unlocks: string?, -- a station that stands on this land, shown on the "For Sale" sign
}

local Expansions = {}

Expansions.list = {
	{
		id = "EastTerrace",
		name = "East Terrace",
		cost = 15000,
		needsEdgeOfSpace = true,
		boostSlots = 1,
		storage = 0,
		researchSlots = 0,
		blurb = "+1 boost slot, and land for the Research Station",
		unlocks = "Research Station",
	},
	{
		id = "SkyGarden",
		name = "Sky Garden",
		cost = 60000,
		requires = "EastTerrace",
		boostSlots = 1,
		storage = 25,
		researchSlots = 0,
		blurb = "+1 boost slot, +25 storage",
	},
	{
		id = "LabWing",
		name = "Lab Wing",
		cost = 200000,
		requires = "SkyGarden",
		boostSlots = 1,
		storage = 0,
		researchSlots = 1,
		blurb = "+1 boost slot, +1 research slot",
	},
} :: { Expansion }

-- the model folder under Workspace.Base (and each plot)
Expansions.folderName = "Expansions"
Expansions.audioKey = "ExpansionBuilt" -- Config/Audio sfx

local byId: { [string]: Expansion } = {}
local order: { string } = {}
for _, e in Expansions.list do
	byId[e.id] = e
	table.insert(order, e.id)
end
Expansions.byId = byId
Expansions.order = order

return Expansions
