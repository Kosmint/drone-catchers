--!strict
-- Potions (Stage 7, plan/00_GAME_DESIGN.md §11b): owned in data.potions.owned[id] = count, running
-- in data.potions.active[id] = { endsAt?, runsLeft? }. Same-type potions stack DURATION (or runs),
-- never strength; two different potions of one `stat` (Luck I / Luck II) do not add either: the
-- strongest one counts (Shared/PotionRules).
--
-- stat: what the potion changes (read by PotionRules.effects)
--   luck          x spawn-weight luck           modifierChance  x modifier chance (capped)
--   droneSpeed    x drone speed                battery         x battery seconds
--   beamRange     x beam range                  coin            x coins (income and sales)
--   evolution / research: one use, `available = false` until the Evolution Lab / Research exist
-- mult: the multiplier the potion gives (2 = +100 %). Exactly one of `seconds` / `runs` / `once`.

export type Def = {
	id: string,
	name: string,
	stat: string,
	mult: number,
	seconds: number?, -- real-time buff (counts offline too)
	runs: number?, -- run-based buff (one launch uses one run)
	once: boolean?, -- one-shot effect, no timer
	available: boolean, -- false = can be owned but not used yet
	color: Color3, -- HUD / panel icon colour
	blurb: string,
}

local MIN = 60

-- Stacking ceiling (#288): a use that would push a time potion past maxStackSeconds, or a run
-- potion past maxRuns, is refused and the potion is kept. A Def may override with its own value.
local maxStackSeconds = 2 * 60 * MIN
local maxRuns = 10

local list: { Def } = {
	{
		id = "Luck1",
		name = "Luck Potion I",
		stat = "luck",
		mult = 2,
		seconds = 60 * MIN,
		available = true,
		color = Color3.fromRGB(94, 214, 120),
		blurb = "+100% luck",
	},
	{
		id = "Luck2",
		name = "Luck Potion II",
		stat = "luck",
		mult = 11,
		seconds = 10 * MIN,
		available = true,
		color = Color3.fromRGB(48, 232, 160),
		blurb = "+1000% luck",
	},
	{
		id = "Modifier",
		name = "Modifier Potion",
		stat = "modifierChance",
		mult = 2,
		seconds = 30 * MIN,
		available = true,
		color = Color3.fromRGB(186, 108, 255),
		blurb = "x2 modifier chance",
	},
	{
		id = "Speed",
		name = "Speed Potion",
		stat = "droneSpeed",
		mult = 1.3,
		seconds = 30 * MIN,
		available = true,
		color = Color3.fromRGB(57, 213, 255),
		blurb = "+30% drone speed",
	},
	{
		id = "Battery",
		name = "Battery Potion",
		stat = "battery",
		mult = 1.5,
		runs = 5,
		available = true,
		color = Color3.fromRGB(255, 226, 92),
		blurb = "+50% battery",
	},
	{
		id = "Magnet",
		name = "Magnet Potion",
		stat = "beamRange",
		mult = 1.4,
		seconds = 20 * MIN,
		available = true,
		color = Color3.fromRGB(255, 120, 120),
		blurb = "+40% beam range",
	},
	{
		id = "Coin",
		name = "Coin Potion",
		stat = "coin",
		mult = 2,
		seconds = 30 * MIN,
		available = true,
		color = Color3.fromRGB(255, 184, 77),
		blurb = "x2 coins",
	},
	{
		id = "Evolution",
		name = "Evolution Potion",
		stat = "evolution",
		mult = 0.5,
		once = true,
		available = false, -- needs the Evolution Lab (#257)
		color = Color3.fromRGB(255, 140, 214),
		blurb = "Finish an evolution now",
	},
	{
		id = "Research",
		name = "Research Potion",
		stat = "research",
		mult = 0.5,
		once = true,
		available = false, -- no research yet
		color = Color3.fromRGB(120, 160, 255),
		blurb = "Halve the remaining research",
	},
}

local byId: { [string]: Def } = {}
for _, d in list do
	byId[d.id] = d
end

return {
	list = list,
	byId = byId,
	maxStackSeconds = maxStackSeconds,
	maxRuns = maxRuns,
}
