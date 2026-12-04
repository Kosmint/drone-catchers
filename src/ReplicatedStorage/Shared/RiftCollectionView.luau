--!strict
-- RiftCollectionView (Stage 11 #514): pure data helpers for the Collection Book's Rifts page.
-- The page itself only draws; this module turns the rift ladder, the creature defs, the
-- ever-caught flags and the rift visit counts into the page's rows and the summary line. No
-- Roblox services, no config: the caller passes the tier list in (Config/Rifts.list shape) and
-- the creature defs (Config/Creatures.byId shape).
--
--   pages(tiers, creatureDefs, owned, seen) -> { Page }
--   summary(pages)                         -> string
--
-- Covered by scripts/tests/RiftCollectionView.spec.luau (run with lune).

export type CreatureEntry = {
	id: string,
	name: string,
	caught: boolean,
	shownName: string, -- "???" until caught
}

export type Page = {
	id: string,
	name: string,
	index: number,
	rarity: string,
	seenCount: number,
	seenText: string, -- "Entered 3 times" / "Entered 1 time" / "Never entered"
	caught: number,
	total: number,
	progressText: string, -- "2 / 3 caught" / "No creatures yet"
	locked: boolean, -- never entered AND nothing caught
	creatures: { CreatureEntry },
}

local RiftCollectionView = {}

-- A finite number (any sign), or nil for junk (nil, NaN, ±inf, non-numbers).
local function finiteNumber(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
		return n
	end
	return nil
end

-- A finite non-negative count, floored, or 0 for junk (nil, NaN, ±inf, negative, non-numbers).
local function countOf(n: any): number
	local v = finiteNumber(n)
	if v == nil or v < 0 then
		return 0
	end
	return math.floor(v)
end

-- One page per rift tier, ordered by `index`. A creature listed in a tier but missing from
-- `creatureDefs`, or whose `rift` field doesn't match the tier, is skipped. Every function
-- survives junk input (nil, NaN counts, wrong shapes, strings).
function RiftCollectionView.pages(
	tiers: { any }?,
	creatureDefs: { [string]: any }?,
	owned: { [string]: any }?,
	seen: { [string]: any }?
): { Page }
	local withOrder: { { page: Page, order: number } } = {}
	if type(tiers) ~= "table" then
		return {}
	end
	local defs: { [string]: any } = if type(creatureDefs) == "table" then creatureDefs else {}
	local ownedMap: { [string]: any } = if type(owned) == "table" then owned else {}
	local seenMap: { [string]: any } = if type(seen) == "table" then seen else {}

	local order = 0
	for _, tier in ipairs(tiers) do
		if type(tier) == "table" and type(tier.id) == "string" then
			order += 1
			local id = tier.id
			local entries: { CreatureEntry } = {}
			local caught = 0
			if type(tier.creatures) == "table" then
				for _, creatureId in ipairs(tier.creatures) do
					if type(creatureId) == "string" then
						local def = defs[creatureId]
						if type(def) == "table" and def.rift == id then
							local isCaught = ownedMap[creatureId] == true
							if isCaught then
								caught += 1
							end
							local name = if type(def.name) == "string" then def.name else creatureId
							table.insert(entries, {
								id = creatureId,
								name = name,
								caught = isCaught,
								shownName = if isCaught then name else "???",
							})
						end
					end
				end
			end
			local seenCount = countOf(seenMap[id])
			local total = #entries
			local seenText: string
			if seenCount == 0 then
				seenText = "Never entered"
			elseif seenCount == 1 then
				seenText = "Entered 1 time"
			else
				seenText = "Entered " .. tostring(seenCount) .. " times"
			end
			table.insert(withOrder, {
				page = {
					id = id,
					name = if type(tier.name) == "string" then tier.name else id,
					index = finiteNumber(tier.index) or 0,
					rarity = if type(tier.rarity) == "string" then tier.rarity else "",
					seenCount = seenCount,
					seenText = seenText,
					caught = caught,
					total = total,
					progressText = if total == 0 then "No creatures yet" else caught .. " / " .. total .. " caught",
					locked = seenCount == 0 and caught == 0,
					creatures = entries,
				},
				order = order,
			})
		end
	end

	table.sort(withOrder, function(a: { page: Page, order: number }, b: { page: Page, order: number }): boolean
		if a.page.index ~= b.page.index then
			return a.page.index < b.page.index
		end
		return a.order < b.order
	end)
	local out: { Page } = {}
	for _, e in withOrder do
		table.insert(out, e.page)
	end
	return out
end

-- "Rifts: 2 / 9 entered · 5 / 12 creatures". `entered` counts pages seen at least once;
-- the creature totals are the sums of each page's caught/total.
function RiftCollectionView.summary(pages: { Page }?): string
	local entered = 0
	local riftCount = 0
	local caught = 0
	local total = 0
	if type(pages) == "table" then
		for _, page in pages do
			if type(page) == "table" then
				riftCount += 1
				if countOf(page.seenCount) > 0 then
					entered += 1
				end
				caught += countOf(page.caught)
				total += countOf(page.total)
			end
		end
	end
	return "Rifts: " .. entered .. " / " .. riftCount .. " entered · " .. caught .. " / " .. total .. " creatures"
end

return RiftCollectionView
