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
		check(Chapters.zoneById[c.zone] ~= nil, where .. " unknown zone " .. tostring(c.zone))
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
	for _, z in Chapters.get(1).zones do
		check(zoneHasSpawn[z.id] == true, "creatures: zone " .. z.id .. " has no creature with spawn weight > 0")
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
	local ch1 = Chapters.get(1)
	local top = ch1.zones[#ch1.zones].to
	for _, h in Hazards.list do
		local where = "hazards: " .. tostring(h.id)
		check(isStr(h.id), "hazards: entry without id")
		check(not seen[h.id], where .. " duplicate id")
		seen[h.id] = true
		check(h.bandFrom >= 0 and h.bandTo <= top, where .. " band must lie inside the chapter altitude range")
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
else
	print("ConfigSanity: Config/Hazards not found, hazard checks skipped")
end

if failures > 0 then
	print(("ConfigSanity: %d check(s) failed"):format(failures))
	process.exit(1)
end
print("ConfigSanity: all tests passed")
