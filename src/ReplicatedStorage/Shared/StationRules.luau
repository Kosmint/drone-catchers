--!strict
-- StationRules (Stage 6 #237): pure station helpers shared by the server (BaseService unlocks,
-- UpgradeService routing) and the client (station UIs, locked looks). No instances: covered by
-- scripts/tests/StationRules.spec.luau.
--   * unlocked(data, stationId): the Config/Base unlock rule ("start", "firstRun", "firstCatch",
--     "edgeOfSpace" = best altitude reached the Edge of Space, i.e. Ch1 late)
--   * stationFor(category, id): which station sells an upgrade (a station's `sells` list wins
--     over the category's station, so the Luck Reactor sells luckReactor, Storage sells storage)
--   * foundModifiers(data): every modifier the player has found: the saved history
--     (data.modifiersFound, #421) plus the modifiers on owned creatures (Infuser grid)
--   * noteModifiers(data, mods) / backfillModifiers(data): add to that history (server; additive)
--   * luck / modifier chance now and at the next level (BoostRules, same inputs as the server)

local Shared = script.Parent
local Base = require(Shared.Config.Base)
local Chapters = require(Shared.Config.Chapters)
local Modifiers = require(Shared.Config.Modifiers)
local BoostRules = require(Shared.BoostRules)
local ExpansionRules = require(Shared.ExpansionRules)

local StationRules = {}

-- Best altitude (km, data.stats.bestAltitude) that unlocks the "edgeOfSpace" stations.
StationRules.edgeOfSpaceKm = Chapters.zoneById[Base.lateUnlockZone].kmFrom

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

function StationRules.unlocked(data: any, stationId: string): boolean
	local s = Base.stationById[stationId]
	if not s then
		return false
	end
	local stats = if type(data) == "table" and type(data.stats) == "table" then data.stats else {}
	if s.unlock == "firstRun" then
		return num(stats.totalRuns) > 0
	elseif s.unlock == "firstCatch" then
		return num(stats.totalCatches) > 0
	elseif s.unlock == "edgeOfSpace" then
		return num(stats.bestAltitude) >= StationRules.edgeOfSpaceKm
	end
	return true
end

-- Short hint shown on a locked station ("" when the rule has none).
function StationRules.lockedHint(stationId: string): string
	local s = Base.stationById[stationId]
	if not s then
		return ""
	elseif s.unlock == "firstRun" then
		return "Fly once to unlock"
	elseif s.unlock == "firstCatch" then
		return "Catch a creature to unlock"
	elseif s.unlock == "edgeOfSpace" then
		return "Unlocks at Edge of Space"
	end
	return ""
end

local sellerOf: { [string]: string } = {} -- "category.id" -> station id (from `sells`)
local categoryStation: { [string]: string } = {}
for _, s in Base.stations do
	local sells = s.sells
	if sells then
		for _, id in sells.ids do
			sellerOf[sells.category .. "." .. id] = s.id
		end
	end
	if s.upgrades and not categoryStation[s.upgrades] then
		categoryStation[s.upgrades] = s.id
	end
end

-- The station whose unlock rule gates buying this upgrade (nil = no station, always allowed).
function StationRules.stationFor(category: string, id: string): string?
	return sellerOf[category .. "." .. id] or categoryStation[category]
end

-- Remember modifier ids in data.modifiersFound (#421), so the Infuser keeps them after the
-- creature is sold. Additive only: nothing is ever removed. Unknown ids and junk are ignored.
function StationRules.noteModifiers(data: any, mods: any)
	if type(data) ~= "table" or type(mods) ~= "table" then
		return
	end
	local found = data.modifiersFound
	-- a map of id -> true; anything else (corrupt save, an array) starts over: nothing real is lost,
	-- the backfill re-adds the owned creatures' modifiers
	if type(found) ~= "table" or #found > 0 then
		found = {}
		data.modifiersFound = found
	end
	for _, m in mods do
		if type(m) == "string" and Modifiers.byId[m] then
			found[m] = true
		end
	end
end

-- Load-time migration (#421): every owned creature's modifiers go into the history. Idempotent.
function StationRules.backfillModifiers(data: any)
	if type(data) ~= "table" or type(data.creatures) ~= "table" then
		return
	end
	for _, c in data.creatures do
		if type(c) == "table" then
			StationRules.noteModifiers(data, c.modifiers)
		end
	end
end

-- Every modifier the player has found, in Config/Modifiers order (unknown ids ignored): the saved
-- history plus the modifiers on owned creatures (a catch shows before the next snapshot, too).
function StationRules.foundModifiers(data: any): { string }
	local found: { [string]: boolean } = {}
	if type(data) == "table" then
		if type(data.modifiersFound) == "table" then
			for m, v in data.modifiersFound do
				if v == true and type(m) == "string" then
					found[m] = true
				end
			end
		end
		if type(data.creatures) == "table" then
			for _, c in data.creatures do
				local mods = type(c) == "table" and c.modifiers
				if type(mods) == "table" then
					for _, m in mods do
						if type(m) == "string" then
							found[m] = true
						end
					end
				end
			end
		end
	end
	local out: { string } = {}
	for _, m in Modifiers.list do
		if found[m.id] then
			table.insert(out, m.id)
		end
	end
	return out
end

local function levelOf(data: any, id: string): number
	local u = if type(data) == "table" and type(data.upgrades) == "table" then data.upgrades else {}
	return math.max(0, math.floor(num(u[id])))
end

-- Aquarium boost totals the server uses at launch (CreatureService.totals: same slots rule).
local function totalsOf(data: any): BoostRules.Totals
	if type(data) ~= "table" or type(data.creatures) ~= "table" then
		return {}
	end
	local habitat = if type(data.habitat) == "table" then data.habitat else {}
	local slots = ExpansionRules.slotsFor(data)
	local placed = if type(habitat.placed) == "table" then habitat.placed else nil
	return BoostRules.totals(data.creatures, placed, slots)
end

-- Total luck x now and with one more reactor level (creature luck boosts included).
function StationRules.luck(data: any): (number, number)
	local lvl = levelOf(data, "luckReactor")
	local t = totalsOf(data)
	return BoostRules.luck(lvl, t), BoostRules.luck(lvl + 1, t)
end

-- Modifier chance per catch now and with one more infuser level.
function StationRules.modifierChance(data: any): (number, number)
	local lvl = levelOf(data, "modifierInfuser")
	return BoostRules.modifierChance(lvl), BoostRules.modifierChance(lvl + 1)
end

return StationRules
