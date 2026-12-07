--!strict
-- Config data sanity checks (run with lune): creatures, rarities, modifiers, upgrades,
-- chapters and hazards stay consistent as content grows.
-- Run from the repo root:  lune run scripts/tests/ConfigSanity.spec.luau
-- Exits with code 1 if a check fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Config = Shared.Config
local Creatures = mock.require(Config.Creatures)
local Rarities = mock.require(Config.Rarities)
local Modifiers = mock.require(Config.Modifiers)
local Upgrades = mock.require(Config.Upgrades)
local Chapters = mock.require(Config.Chapters)
local Celebrations = mock.require(Config.Celebrations)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function isNum(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isStr(v: any): boolean
	return type(v) == "string" and #v > 0
end

local KNOWN_BEHAVIORS = {
	Drifter = true,
	Skittish = true,
	Swarm = true,
	Hidden = true,
	Heavy = true,
	Phaser = true,
	Mimic = true,
	Conditional = true,
	Aggressive = true,
	Burrower = true,
	Caller = true,
}

-- Chapters
do
	local seenChapters: { [number]: boolean } = {}
	for _, ch in Chapters.list do
		check(not seenChapters[ch.id], ("chapters: duplicate chapter id %d"):format(ch.id))
		seenChapters[ch.id] = true
		check(#ch.zones > 0, ("chapters: chapter %d has no zones"):format(ch.id))
		for i, z in ch.zones do
			local where = ("chapter %d zone %s"):format(ch.id, tostring(z.id))
			check(isStr(z.id) and isStr(z.name), where .. ": needs id and name")
			check(z.from < z.to, where .. ": from must be < to")
			check(z.kmFrom < z.kmTo, where .. ": kmFrom must be < kmTo")
			check(isNum(z.baseValue) and z.baseValue > 0, where .. ": baseValue must be > 0")
			if i == 1 then
				check(z.from == 0, where .. ": first zone must start at 0")
			else
				local prev = ch.zones[i - 1]
				check(prev.to == z.from, where .. (": must start where %s ends"):format(prev.id))
				check(prev.kmTo == z.kmFrom, where .. (": kmFrom must equal %s kmTo"):format(prev.id))
			end
		end
	end
	check(Chapters.zoneById.LowSky ~= nil, "chapters: LowSky missing")
	local ch1 = Chapters.get(1)
	check(#ch1.zones == 3, "chapters: chapter 1 should have 3 zones")
end

-- Rarities
local rarityCount = 0
do
	local seen: { [string]: boolean } = {}
	local anyWeight = false
	for _, r in Rarities.list do
		rarityCount += 1
		check(not seen[r.id], "rarities: duplicate id " .. r.id)
		seen[r.id] = true
		check(Rarities.byId[r.id] == r, "rarities: byId mismatch for " .. r.id)
		check(isNum(r.resist) and r.resist > 0, "rarities: resist must be > 0 for " .. r.id)
		check(isNum(r.mult) and r.mult > 0, "rarities: mult must be > 0 for " .. r.id)
		check(isNum(r.tier) and r.tier >= 0 and r.tier == math.floor(r.tier), "rarities: bad tier for " .. r.id)
		local ok, cel = pcall(Celebrations.forTier, r.tier)
		check(ok and cel ~= nil, "rarities: no celebration for tier of " .. r.id)
		check(typeof(r.color) == "Color3", "rarities: color must be Color3 for " .. r.id)
	end
	for id, w in Rarities.spawnWeights do
		check(Rarities.byId[id] ~= nil, "rarities: spawn weight for unknown rarity " .. id)
		check(isNum(w) and w >= 0, "rarities: spawn weight must be >= 0 for " .. id)
		if isNum(w) and w > 0 then
			anyWeight = true
		end
	end
	check(anyWeight, "rarities: at least one spawn weight must be > 0")
end

-- Creatures
do
	local seen: { [string]: boolean } = {}
	local zoneHasSpawn: { [string]: boolean } = {}
	for _, c in Creatures.list do
		local where = "creatures: " .. tostring(c.id)
		check(isStr(c.id), "creatures: entry without id")
		check(not seen[c.id], where .. " duplicate id")
		seen[c.id] = true
		local riftId = (c :: any).rift
		if riftId ~= nil then
			-- rift creature (#505): no chapter zone; its rift exists, lists it and has its rarity
			local Rifts = mock.require(Config.Rifts)
			local rift = Rifts.byId[riftId]
			check(rift ~= nil, where .. " unknown rift " .. tostring(riftId))
			check(rift == nil or table.find(rift.creatures, c.id) ~= nil, where .. " missing in its rift's creatures")
			check(rift == nil or rift.rarity == c.rarity, where .. " rarity must be its rift's rarity")
			check(Chapters.zoneById[c.zone] == nil, where .. " a rift creature must not be in a chapter zone")
		elseif (c :: any).pet then
			check(Chapters.zoneById[c.zone] == nil, where .. " a Robux pet must not be in a chapter zone")
		else
			check(Chapters.zoneById[c.zone] ~= nil, where .. " unknown zone " .. tostring(c.zone))
		end
		check(Rarities.byId[c.rarity] ~= nil, where .. " unknown rarity " .. tostring(c.rarity))
		check(KNOWN_BEHAVIORS[c.behavior] == true, where .. " unknown behavior " .. tostring(c.behavior))
		check(isStr(c.name), where .. " needs a name")
		check(isStr(c.lore), where .. " needs lore")
		check(typeof(c.color) == "Color3", where .. " needs a Color3 color")
		local resistMult = (c :: any).resistMult
		if resistMult ~= nil then
			check(isNum(resistMult) and resistMult >= 1 and resistMult <= 5, where .. " resistMult must be in [1, 5]")
		end
		local w = Rarities.spawnWeights[c.rarity]
		if w ~= nil and w > 0 then
			zoneHasSpawn[c.zone] = true
		end
	end
	for _, ch in Chapters.list do
		for _, z in ch.zones do
			check(zoneHasSpawn[z.id] == true, "creatures: zone " .. z.id .. " has no creature with spawn weight > 0")
		end
	end
end

-- Chapter 2 roster (#336): 11 creatures, every one in a Chapter 2 zone, with look notes, a boost
-- stat from Config/Boosts and a rarity that exists by then
do
	local Boosts = mock.require(Config.Boosts)
	local ch2 = Creatures.inChapter(2)
	local ch2Secrets = 0 -- the chapter's Secret (#602) comes on top of the 11
	for _, c in ch2 do
		if c.rarity == "Secret" then
			ch2Secrets += 1
		end
	end
	check(#ch2 - ch2Secrets == 11, ("creatures: chapter 2 should have 11 creatures, has %d"):format(#ch2 - ch2Secrets))
	check(ch2Secrets == 1, "creatures: chapter 2 should have 1 Secret")
	local perZone: { [string]: number } = {}
	for _, c in ch2 do
		local where = "creatures: " .. c.id
		check(Chapters.zoneChapter[c.zone] == 2, where .. " zone must be in chapter 2")
		check(Creatures.chapterOf(c.id) == 2, where .. " chapterOf must be 2")
		check(isStr(c.look), where .. " needs look notes for the creature kit")
		perZone[c.zone] = (perZone[c.zone] or 0) + 1
	end
	for _, z in Chapters.get(2).zones do
		check((perZone[z.id] or 0) >= 3, "creatures: chapter 2 zone " .. z.id .. " needs at least 3 creatures")
	end
	for _, c in Creatures.list do
		local where = "creatures: " .. c.id
		local def = Boosts.stats[c.boost.stat]
		check(def ~= nil, where .. " boost stat " .. tostring(c.boost.stat) .. " missing in Config/Boosts")
		check(def == nil or def.family == c.boost.family, where .. " boost family must match its stat")
		check(isNum(c.boost.amount) and c.boost.amount > 0, where .. " boost amount must be > 0")
		local r = Rarities.byId[c.rarity]
		local ch = Chapters.zoneChapter[c.zone] or 1
		check(r == nil or r.chapter == nil or r.chapter <= ch, where .. " rarity not available in its chapter yet")
	end
	-- creatures are listed chapter by chapter, so upTo(n) is a prefix of the list
	local last = 1
	for _, c in Creatures.list do
		local ch = Chapters.zoneChapter[c.zone] or (if (c :: any).rift or (c :: any).pet then math.huge else 1)
		check(ch >= last, "creatures: " .. c.id .. " is listed after a later chapter's creature")
		last = ch
	end
end

-- Sky events: every zone exists in the event's chapter, modifiers and packs exist
do
	local SkyEvents = mock.require(Config.SkyEvents)
	local Packs = mock.require(Config.Packs)
	local Hazards = mock.require(Config.Hazards)
	local seen: { [string]: boolean } = {}
	for _, e in SkyEvents.list do
		local where = "sky events: " .. e.id
		check(not seen[e.id], where .. " duplicate id")
		seen[e.id] = true
		check(Chapters.list[e.chapter] ~= nil, where .. " unknown chapter")
		for _, z in e.zones do
			check(Chapters.zoneChapter[z] == e.chapter, where .. " zone " .. z .. " is not in chapter " .. e.chapter)
		end
		for modId in e.modifiers do
			local m = Modifiers.byId[modId]
			check(m ~= nil and (m.minChapter or 1) <= e.chapter, where .. " modifier " .. modId .. " not rollable")
		end
		if e.packs then
			for packId, mult in e.packs do
				check(Packs.byId[packId] ~= nil, where .. " unknown pack " .. packId)
				check(isNum(mult) and mult > 0, where .. " pack multiplier must be > 0")
				-- the pack must be able to form in at least one of the event's zones
				local def = Packs.byId[packId]
				local forms = false
				if def and def.weight > 0 then
					for _, z in e.zones do
						if table.find(def.zones, z) then
							forms = true
						end
					end
				end
				check(forms, where .. " pack " .. packId .. " can't form in any of the event's zones")
			end
		end
		if e.hazard then
			local h = Hazards.byId[e.hazard]
			check(h ~= nil and (h.chapter or 1) == e.chapter, where .. " hazard must be in the same chapter")
		end
	end
	for _, id in { "NebulaBloom", "SolarFlare", "CometPass", "Eclipse", "BloodMoon" } do
		check(SkyEvents.byId[id] ~= nil and SkyEvents.byId[id].chapter == 2, "sky events: " .. id .. " in chapter 2")
	end
	check(
		SkyEvents.byId.BloodMoon ~= nil
			and #SkyEvents.byId.BloodMoon.zones == 1
			and SkyEvents.byId.BloodMoon.zones[1] == "MoonApproach",
		"sky events: Blood Moon only in Moon Approach"
	)
	-- a creature's condition names a sky event or hazard of its own chapter
	for _, c in Creatures.list do
		local cond = c.condition
		if cond then
			local ch = Chapters.zoneChapter[c.zone] or 1
			local e = SkyEvents.byId[cond]
			local h = Hazards.byId[cond]
			check(
				(e ~= nil and e.chapter == ch) or (h ~= nil and (h.chapter or 1) == ch),
				"creatures: " .. c.id .. " condition " .. cond .. " is not an event of its chapter"
			)
		end
	end
	-- Blood Moon names Chapter 2 packs that form in Moon Approach
	do
		local bm = SkyEvents.byId.BloodMoon
		local n = 0
		for _ in bm.packs or {} do
			n += 1
		end
		check(n >= 1, "sky events: Blood Moon names at least one pack")
	end
	for zoneId, z in Packs.perZone do
		check(Chapters.zoneById[zoneId] ~= nil, "packs: perZone " .. zoneId .. " is not a zone")
		check(isNum(z.chance) and z.chance >= 0 and z.chance < 1, "packs: perZone " .. zoneId .. " chance")
	end
	for _, ch in Chapters.list do
		if ch.id <= 2 then
			for _, z in ch.zones do
				check(Packs.perZone[z.id] ~= nil, "packs: perZone missing for " .. z.id)
			end
		end
	end
end

-- Modifiers
do
	local seen: { [string]: boolean } = {}
	for _, m in Modifiers.list do
		local where = "modifiers: " .. tostring(m.id)
		check(not seen[m.id], where .. " duplicate id")
		seen[m.id] = true
		check(Modifiers.byId[m.id] == m, where .. " byId mismatch")
		check(isNum(m.weight) and m.weight > 0, where .. " weight must be > 0")
		check(isNum(m.mult) and m.mult >= 1, where .. " mult must be >= 1")
		check(typeof(m.color) == "Color3", where .. " needs a Color3 color")
		if m.minChapter ~= nil then
			check(isNum(m.minChapter) and m.minChapter >= 1, where .. " minChapter must be >= 1")
		end
	end
	local base, max, dbl = Modifiers.BASE_CHANCE, Modifiers.MAX_CHANCE, Modifiers.DOUBLE_CHANCE
	check(isNum(base) and base > 0 and base <= 1, "modifiers: BASE_CHANCE must be in (0, 1]")
	check(isNum(max) and max > 0 and max <= 1, "modifiers: MAX_CHANCE must be in (0, 1]")
	check(isNum(dbl) and dbl >= 0 and dbl <= 1, "modifiers: DOUBLE_CHANCE must be in [0, 1]")
	check(base <= max, "modifiers: BASE_CHANCE must be <= MAX_CHANCE")
end

-- Upgrades
do
	local groups: { [string]: { [string]: any } } = {
		drone = Upgrades.drone,
		rocket = Upgrades.rocket,
		base = Upgrades.base,
	}
	for groupName, group in groups do
		for key, u in group do
			local where = ("upgrades: %s.%s"):format(groupName, key)
			check(u.id == key, where .. " id must match its key")
			check(isNum(u.maxLevel) and u.maxLevel >= 1, where .. " maxLevel must be >= 1")
			check(isNum(u.baseCost) and u.baseCost > 0, where .. " baseCost must be > 0")
			check(isNum(u.growth) and u.growth > 1, where .. " growth must be > 1")
			if isNum(u.maxLevel) then
				local prevValue = -math.huge
				local prevCost = -math.huge
				for level = 1, u.maxLevel do
					local v = u.value(level)
					check(isNum(v), where .. (" value(%d) must be a number"):format(level))
					check(v >= prevValue, where .. (" value must not decrease at level %d"):format(level))
					prevValue = v
					if level < u.maxLevel then
						local c = Upgrades.cost(u, level)
						check(isNum(c) and c > 0, where .. (" cost(%d) must be > 0"):format(level))
						check(c >= prevCost, where .. (" cost must not decrease at level %d"):format(level))
						prevCost = c
					end
				end
			end
		end
	end
end

-- Hazards (arrives with the Stage 3 contract; skipped while the module is missing)
local hazardsNode = Config.Hazards
if hazardsNode ~= nil then
	local Hazards = mock.require(hazardsNode)
	local seen: { [string]: boolean } = {}
	local maxTelegraph1 = 0
	for _, h in Hazards.list do
		if (h.chapter or 1) == 1 then
			maxTelegraph1 = math.max(maxTelegraph1, h.telegraph)
		end
	end
	local perChapter: { [number]: number } = {}
	for _, h in Hazards.list do
		local where = "hazards: " .. tostring(h.id)
		check(isStr(h.id), "hazards: entry without id")
		check(not seen[h.id], where .. " duplicate id")
		seen[h.id] = true
		local chId = h.chapter or 1
		local ok, chapter = pcall(Chapters.get, chId)
		check(ok, where .. " unknown chapter " .. tostring(chId))
		local top = if ok then chapter.zones[#chapter.zones].to else 0
		perChapter[chId] = (perChapter[chId] or 0) + 1
		check(h.bandFrom >= 0 and h.bandTo <= top, where .. " band must lie inside the chapter altitude range")
		-- HazardClient takes its max telegraph over the whole list: a later chapter must not raise it
		check(h.telegraph <= maxTelegraph1, where .. " telegraph must not exceed Chapter 1's longest")
		if h.drain ~= nil then
			check(h.continuous == true, where .. " drain is for continuous hazards only")
			check(isNum(h.drain) and h.drain >= 1, where .. " drain must be >= 1")
		end
		if h.continuous ~= true then
			check(h.every ~= nil, where .. " timed hazard needs `every`")
		end
		check(h.bandFrom < h.bandTo, where .. " bandFrom must be < bandTo")
		if h.every ~= nil then
			check(h.every.min > 0 and h.every.min <= h.every.max, where .. " every.min must be in (0, every.max]")
		end
		check(h.telegraph >= 0, where .. " telegraph must be >= 0")
		check(h.damage >= 0, where .. " damage must be >= 0")
		check(h.duration >= 0, where .. " duration must be >= 0")
		if h.rewards ~= nil then
			for modId, chance in h.rewards do
				check(Modifiers.byId[modId] ~= nil, where .. " rewards unknown modifier " .. tostring(modId))
				check(isNum(chance) and chance > 0, where .. " reward multiplier must be > 0 for " .. tostring(modId))
			end
		end
	end
	check((perChapter[2] or 0) == 5, "hazards: chapter 2 should have 5 hazards")
else
	print("ConfigSanity: Config/Hazards not found, hazard checks skipped")
end

if failures > 0 then
	print(("ConfigSanity: %d check(s) failed"):format(failures))
	process.exit(1)
end
print("ConfigSanity: all tests passed")
