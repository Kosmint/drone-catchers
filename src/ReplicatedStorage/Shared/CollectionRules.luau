--!strict
-- CollectionRules (Stage 6 #206): pure helpers for the Collection Book.
-- Progress counts per zone and per chapter, creature sorting, boost formatting and
-- sky-event condition hints. No Roblox instances; covered by scripts/tests/CollectionRules.spec.luau.

local Shared = script.Parent
local Boosts = require(Shared.Config.Boosts)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)

export type CollectionEntry = {
	caught: number,
	maxStage: number,
	firstCaughtAt: number,
}

export type ZoneSummary = {
	zone: Chapters.Zone,
	creatures: { Creatures.Creature }, -- every card of the zone, Secrets included
	caught: number, -- caught / total leave Secrets out (#602: a bonus, never needed for completion)
	total: number,
}

export type ChapterSummary = {
	chapter: Chapters.Chapter,
	zones: { ZoneSummary },
	caught: number,
	total: number,
}

local CONDITION_LABELS: { [string]: string } = {
	MeteorShower = "Meteor Showers",
}

local CollectionRules = {}

-- Reads a sanitized collection entry for `creatureId`, or nil if not yet caught.
function CollectionRules.entryOf(collection: { [string]: any }?, creatureId: string): CollectionEntry?
	if typeof(collection) ~= "table" then
		return nil
	end
	local raw = collection[creatureId]
	if typeof(raw) ~= "table" then
		return nil
	end
	local caught = raw.caught
	if typeof(caught) ~= "number" or caught ~= caught or caught <= 0 then
		return nil
	end
	local maxStage = raw.maxStage
	if typeof(maxStage) ~= "number" or maxStage ~= maxStage or maxStage < 1 then
		maxStage = 1
	end
	local firstCaughtAt = raw.firstCaughtAt
	if typeof(firstCaughtAt) ~= "number" or firstCaughtAt ~= firstCaughtAt or firstCaughtAt < 0 then
		firstCaughtAt = 0
	end
	return {
		caught = math.floor(caught),
		maxStage = math.floor(maxStage),
		firstCaughtAt = math.floor(firstCaughtAt),
	}
end

function CollectionRules.isCaught(collection: { [string]: any }?, creatureId: string): boolean
	return CollectionRules.entryOf(collection, creatureId) ~= nil
end

-- Creatures in `zoneId`, sorted by rarity rank ascending then name ascending.
function CollectionRules.creaturesForZone(zoneId: string): { Creatures.Creature }
	local raw = Creatures.byZone[zoneId]
	if not raw then
		return {}
	end
	local out = table.clone(raw)
	table.sort(out, function(a: Creatures.Creature, b: Creatures.Creature): boolean
		local ra = Rarities.byId[a.rarity]
		local rb = Rarities.byId[b.rarity]
		local rankA = if ra then ra.rank else 0
		local rankB = if rb then rb.rank else 0
		if rankA ~= rankB then
			return rankA < rankB
		end
		return a.name < b.name
	end)
	return out
end

-- Per-zone and total progress for a chapter (e.g. Chapter 1: Low Sky / Sunset Heights / Edge of Space).
function CollectionRules.chapterSummary(chapterId: number, collection: { [string]: any }?): ChapterSummary
	local chapter = Chapters.get(chapterId)
	local zones: { ZoneSummary } = {}
	local totalCaught = 0
	local totalCreatures = 0

	for _, zone in chapter.zones do
		local list = CollectionRules.creaturesForZone(zone.id)
		local zoneCaught = 0
		local zoneTotal = 0
		for _, c in list do
			-- a Secret (#602) has a card in its zone but is a bonus: it never counts toward completion
			-- (companion slot, Tech unlock %), so a 1 in 2000 roll never gates progress
			if c.rarity ~= "Secret" then
				zoneTotal += 1
				if CollectionRules.isCaught(collection, c.id) then
					zoneCaught += 1
				end
			end
		end
		totalCaught += zoneCaught
		totalCreatures += zoneTotal
		table.insert(zones, {
			zone = zone,
			creatures = list,
			caught = zoneCaught,
			total = zoneTotal,
		})
	end

	return {
		chapter = chapter,
		zones = zones,
		caught = totalCaught,
		total = totalCreatures,
	}
end

-- Formats a creature's base boost as (family, effectText), e.g. ("Money", "+2% income").
function CollectionRules.formatBoost(boost: Creatures.Boost?): (string, string)
	if not boost then
		return "", ""
	end
	local def = Boosts.stats[boost.stat]
	local label = if def then def.label else boost.stat
	local sign = if def and def.mode == "less" then "-" else "+"
	local pct = math.floor(math.abs(boost.amount) * 100 + 0.5)
	return boost.family, string.format("%s%d%% %s", sign, pct, label)
end

-- One short glyph per boost family, shown in front of the boost text on cards.
local FAMILY_ICONS: { [string]: string } = {
	Money = "💰",
	Protection = "🛡",
	Speed = "⚡",
	Time = "⏱",
	Luck = "🍀",
}

function CollectionRules.familyIcon(family: string): string
	return FAMILY_ICONS[family] or "•"
end

-- Card line for a creature's boost: (text, family, live). Text carries " (soon)" while no system
-- reads the stat yet (Boosts.stats[stat].live == false); the UI dims the line then.
function CollectionRules.boostLine(boost: Creatures.Boost?): (string, string, boolean)
	if not boost then
		return "", "", true
	end
	local family, text = CollectionRules.formatBoost(boost)
	local def = Boosts.stats[boost.stat]
	local live = not (def and def.live == false)
	if not live then
		text ..= " (soon)"
	end
	return text, family, live
end

-- Short sky-event hint for conditional creatures when not yet caught, or nil if unconditional.
function CollectionRules.conditionHint(condition: string?): string?
	if not condition or condition == "" then
		return nil
	end
	local friendly = CONDITION_LABELS[condition]
	if not friendly then
		friendly = (string.gsub(condition, "(%l)(%u)", "%1 %2"))
	end
	return "Appears during " .. friendly
end

return CollectionRules
