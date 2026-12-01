--!strict
-- FusionRules (Stage 7 #263): pure Fusion maths and validation, shared by FusionService (server) and
-- the lab UI. No Roblox instances: covered by scripts/tests/FusionRules.spec.luau.
--   * validateStart: atomic checks before anything mutates (owned, distinct, same rarity, allowed
--     count, not locked, output rarity allowed, a species exists, one job at a time).
--   * Odds tables (modifierOdds / sizeOdds) and roll(): the SERVER passes its own RNG; the rules only
--     define the odds. The result is rolled at start and stored in the job (no reroll on rejoin).
--   * remaining / isFinished / reconcile.
--   * snapshotInputs / inputsOf: what went into a job (species, top modifier, size), stored at start so the
--     panel can show the creatures being fused, also after a rejoin. Display only: the server never reads it.

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local BreweryRules = require(Shared.BreweryRules)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local EvolutionRules = require(Shared.EvolutionRules)
local Fusion = require(Shared.Config.Fusion)
local Modifiers = require(Shared.Config.Modifiers)
local Rarities = require(Shared.Config.Rarities)
local Stats = require(Shared.Stats)

export type Result = { creatureId: string, modifiers: { string }, size: string }
export type Input = { id: string, modifier: string?, size: string? } -- size: not shown yet (kept for a size badge)
export type Job = {
	id: string,
	inputRarity: string,
	count: number,
	startedAt: number,
	endsAt: number,
	result: Result,
	inputs: { Input }?, -- jobs started before 2026-12-01 have none
}
export type Odds = { { id: string, chance: number } }
export type Rng = { NextNumber: (self: any) -> number }

export type StartValidation = {
	ok: boolean,
	reason: string?,
	inputRarity: string?,
	outputRarity: string?,
	count: number?,
	duration: number?,
	floor: number?,
	essence: number?,
}

local FusionRules = {}

local ZONE_CHAPTER: { [string]: number } = {}
for _, ch in Chapters.list do
	for _, z in ch.zones do
		ZONE_CHAPTER[z.id] = ch.id
	end
end

local function finiteNumber(v: unknown): number?
	if typeof(v) ~= "number" then
		return nil
	end
	local n = v :: number
	if n ~= n or math.abs(n) == math.huge then
		return nil
	end
	return n
end

local function countAllowed(count: number): boolean
	return table.find(Fusion.counts, count) ~= nil
end
FusionRules.countAllowed = countAllowed

-- The next rarity on the NORMAL ladder that Fusion may output, or nil (Secret, rift and anything
-- above Fusion.maxOutputRarity are never produced).
function FusionRules.outputRarity(inputRarity: string): string?
	local r = Rarities.byId[inputRarity]
	local maxR = Rarities.byId[Fusion.maxOutputRarity]
	if not r or not maxR or r.rift ~= nil then
		return nil
	end
	local nxt = Rarities.list[r.rank + 1]
	if not nxt or nxt.rift ~= nil or nxt.id == "Secret" or nxt.rank > maxR.rank then
		return nil
	end
	return nxt.id
end

-- Creatures of `rarityId` from chapters up to `maxChapter` (list order, deterministic).
function FusionRules.speciesPool(rarityId: string, maxChapter: number): { string }
	local out: { string } = {}
	for _, c in Creatures.list do
		local ch = ZONE_CHAPTER[c.zone] or 1
		if c.rarity == rarityId and ch <= maxChapter then
			table.insert(out, c.id)
		end
	end
	return out
end

function FusionRules.duration(inputRarity: string): number?
	return Fusion.durationByRarity[inputRarity]
end

local function normalize(weights: { { id: string, w: number } }): Odds
	local total = 0
	for _, e in weights do
		total += e.w
	end
	local out: Odds = {}
	for _, e in weights do
		table.insert(out, { id = e.id, chance = if total > 0 then e.w / total else 0 })
	end
	return out
end

-- Modifier odds for a fusion of `count` inputs; the chances sum to 1 (a modifier is guaranteed).
function FusionRules.modifierOdds(count: number, maxChapter: number): Odds
	local bias = Fusion.modBias[count] or 0
	local weights: { { id: string, w: number } } = {}
	for i, m in Modifiers.list do
		if m.riftOnly == nil and (m.minChapter or 1) <= maxChapter then
			table.insert(weights, { id = m.id, w = m.weight * (1 + bias * (i - 1)) })
		end
	end
	return normalize(weights)
end

function FusionRules.sizeOdds(count: number): Odds
	local bias = Fusion.sizeBias[count] or 0
	local minIdx = Fusion.minSizeIndex[count] or 1
	local weights: { { id: string, w: number } } = {}
	for i, s in Balance.sizes.list do
		if i >= minIdx then
			table.insert(weights, { id = s.id, w = s.weight * (1 + bias * (i - 1)) })
		end
	end
	return normalize(weights)
end

local function pick(odds: Odds, rng: Rng): string
	local x = rng:NextNumber()
	local acc = 0
	for _, e in odds do
		acc += e.chance
		if x < acc then
			return e.id
		end
	end
	return odds[#odds].id
end

type SizeDef = { id: string, mult: number, weight: number }

-- Total real value of the inputs (modifiers, size and stage all count).
function FusionRules.inputValue(creatures: any, uids: { string }): number
	local total = 0
	if typeof(creatures) ~= "table" then
		return 0
	end
	for _, uid in uids do
		local o = creatures[uid]
		if typeof(o) == "table" and typeof(o.id) == "string" then
			total += Stats.creatureValue(o.id, o.modifiers, o.size, o.stage)
		end
	end
	return total
end

-- Minimum output value: ceil(valueFloor * inputTotal). Used by the roll, validateStart and the UI.
function FusionRules.valueFloor(inputTotal: number): number
	return math.ceil(Fusion.valueFloor * inputTotal)
end

-- Modifiers allowed in `maxChapter` (no rift-only), lowest mult first.
local function modifierLadder(maxChapter: number): { Modifiers.Modifier }
	local allowed: { Modifiers.Modifier } = {}
	for _, m in Modifiers.list do
		if m.riftOnly == nil and (m.minChapter or 1) <= maxChapter then
			table.insert(allowed, m)
		end
	end
	table.sort(allowed, function(a: Modifiers.Modifier, b: Modifiers.Modifier): boolean
		return a.mult < b.mult
	end)
	return allowed
end

local function sizeLadder(): { SizeDef }
	local sizes: { SizeDef } = table.clone(Balance.sizes.list)
	table.sort(sizes, function(a: SizeDef, b: SizeDef): boolean
		return a.mult < b.mult
	end)
	return sizes
end

-- Raises (modifier, size) until the value reaches `floor`. For each size tier from the rolled one up,
-- take the lowest modifier at or above the rolled one that meets the floor; first match wins, so the
-- modifier goes up before the size does. The species never changes. nil = unreachable.
function FusionRules.escalate(
	creatureId: string,
	modifierId: string,
	sizeId: string,
	floor: number,
	maxChapter: number
): Result?
	local mods = modifierLadder(maxChapter)
	local sizes = sizeLadder()
	local startMod, startSize = 1, 1
	for i, m in mods do
		if m.id == modifierId then
			startMod = i
		end
	end
	for i, s in sizes do
		if s.id == sizeId then
			startSize = i
		end
	end
	for si = startSize, #sizes do
		for mi = startMod, #mods do
			if Stats.creatureValue(creatureId, { mods[mi].id }, sizes[si].id, 1) >= floor then
				return { creatureId = creatureId, modifiers = { mods[mi].id }, size = sizes[si].id }
			end
		end
	end
	return nil
end

-- Can `floor` be met at all? Checks the lowest-value species of the output pool at the best modifier
-- + biggest size.
function FusionRules.reachable(outputRarityId: string, floor: number, maxChapter: number): boolean
	local mods = modifierLadder(maxChapter)
	local sizes = sizeLadder()
	local best = mods[#mods]
	local biggest = sizes[#sizes]
	if not best or not biggest then
		return false
	end
	local lowest: number? = nil
	for _, id in FusionRules.speciesPool(outputRarityId, maxChapter) do
		local v = Stats.creatureValue(id, { best.id }, biggest.id, 1)
		if lowest == nil or v < lowest then
			lowest = v
		end
	end
	return lowest ~= nil and lowest >= floor
end

-- Rolls the output. `rng` is the server's Random; returns nil when no species exists or the optional
-- value `floor` cannot be reached. A roll below the floor is escalated (see escalate).
function FusionRules.roll(inputRarity: string, count: number, maxChapter: number, rng: Rng, floor: number?): Result?
	local out = FusionRules.outputRarity(inputRarity)
	if not out or not countAllowed(count) then
		return nil
	end
	local pool = FusionRules.speciesPool(out, maxChapter)
	if #pool == 0 then
		return nil
	end
	local idx = math.min(#pool, math.floor(rng:NextNumber() * #pool) + 1)
	local result: Result = {
		creatureId = pool[idx],
		modifiers = { pick(FusionRules.modifierOdds(count, maxChapter), rng) },
		size = pick(FusionRules.sizeOdds(count), rng),
	}
	if floor and Stats.creatureValue(result.creatureId, result.modifiers, result.size, 1) < floor then
		return FusionRules.escalate(result.creatureId, result.modifiers[1], result.size, floor, maxChapter)
	end
	return result
end

function FusionRules.remaining(job: any, now: number): number
	local endsAt = if typeof(job) == "table" then finiteNumber(job.endsAt) else nil
	return math.max(0, math.ceil((endsAt or 0) - (finiteNumber(now) or 0)))
end

function FusionRules.isFinished(job: any, now: number): boolean
	return typeof(job) == "table" and FusionRules.remaining(job, now) == 0
end

local function validResult(r: any): boolean
	if typeof(r) ~= "table" or typeof(r.creatureId) ~= "string" or not Creatures.byId[r.creatureId] then
		return false
	end
	if typeof(r.modifiers) ~= "table" or typeof(r.size) ~= "string" then
		return false
	end
	for _, id in r.modifiers do
		if typeof(id) ~= "string" or not Modifiers.byId[id] then
			return false
		end
	end
	return true
end

-- Drops junk entries from data.lab.fusions (keeps at most Fusion.maxJobs). Returns true if changed.
-- Note: a dropped job loses its inputs (they were removed at start); only a corrupt save can hit this.
function FusionRules.reconcile(data: any): boolean
	if typeof(data) ~= "table" then
		return false
	end
	if typeof(data.lab) ~= "table" then
		data.lab = { evolutions = {}, fusions = {} }
		return true
	end
	local lab = data.lab
	if typeof(lab.fusions) ~= "table" then
		lab.fusions = {}
		return true
	end
	local raw = lab.fusions
	local clean: { Job } = {}
	for _, e in raw do
		if
			#clean < Fusion.maxJobs
			and typeof(e) == "table"
			and typeof(e.id) == "string"
			and #e.id > 0
			and typeof(e.inputRarity) == "string"
			and Rarities.byId[e.inputRarity] ~= nil
			and FusionRules.outputRarity(e.inputRarity) ~= nil
			and typeof(e.count) == "number"
			and countAllowed(e.count)
			and finiteNumber(e.startedAt) ~= nil
			and finiteNumber(e.endsAt) ~= nil
			and validResult(e.result)
		then
			table.insert(clean, e)
		end
	end
	local changed = false
	local n = 0
	for _ in raw do
		n += 1
	end
	if n ~= #clean or #raw ~= #clean then
		changed = true
	end
	lab.fusions = clean
	return changed
end

-- Pure validation; nothing mutates. `uids` must already be a clean array of strings.
function FusionRules.validateStart(data: any, uids: { string }, _now: number, inRun: boolean?): StartValidation
	if inRun then
		return { ok = false, reason = "busy" }
	end
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	local count = #uids
	if not countAllowed(count) then
		return { ok = false, reason = "bad_count" }
	end
	local lab = data.lab
	local jobs = if typeof(lab) == "table" and typeof(lab.fusions) == "table" then lab.fusions else {}
	if #jobs >= Fusion.maxJobs then
		return { ok = false, reason = "job_running" }
	end

	local companions = EvolutionRules.equippedCompanionSet(data)
	local habitat = EvolutionRules.habitatSet(data)
	local evolving = EvolutionRules.evolvingUidSet(data)
	local seen: { [string]: boolean } = {}
	local rarity: string? = nil
	for _, uid in uids do
		if typeof(uid) ~= "string" or #uid == 0 then
			return { ok = false, reason = "bad" }
		end
		if seen[uid] then
			return { ok = false, reason = "duplicate_uid" }
		end
		seen[uid] = true
		local owned = data.creatures[uid]
		if typeof(owned) ~= "table" or typeof(owned.id) ~= "string" then
			return { ok = false, reason = "not_owned" }
		end
		local def = Creatures.byId[owned.id]
		if not def then
			return { ok = false, reason = "unknown_species" }
		end
		if (owned :: any).inCargo == true then
			return { ok = false, reason = "in_cargo" }
		end
		if companions[uid] then
			return { ok = false, reason = "companion_equipped" }
		end
		if habitat[uid] then
			return { ok = false, reason = "in_aquarium" }
		end
		if evolving[uid] then
			return { ok = false, reason = "evolving" }
		end
		if rarity == nil then
			rarity = def.rarity
		elseif rarity ~= def.rarity then
			return { ok = false, reason = "mixed_rarity" }
		end
	end

	local inputRarity = rarity :: string
	local out = FusionRules.outputRarity(inputRarity)
	if not out then
		return { ok = false, reason = "max_rarity" }
	end
	local maxChapter = Stats.maxChapter(data)
	if #FusionRules.speciesPool(out, maxChapter) == 0 then
		return { ok = false, reason = "no_species" }
	end
	local floor = FusionRules.valueFloor(FusionRules.inputValue(data.creatures, uids))
	if not FusionRules.reachable(out, floor, maxChapter) then
		return { ok = false, reason = "too_valuable", floor = floor }
	end
	local duration = FusionRules.duration(inputRarity)
	if not duration then
		return { ok = false, reason = "max_rarity" }
	end
	return {
		ok = true,
		inputRarity = inputRarity,
		outputRarity = out,
		count = count,
		duration = duration,
		floor = floor,
		essence = BreweryRules.fusionEssence(data.creatures, uids),
	}
end

-- Client-side verdict for a selection: the very same check the server runs at start (minus the
-- "in expedition" gate, which the UI handles separately), so the two cannot disagree.
function FusionRules.preview(data: any, uids: { string }): StartValidation
	return FusionRules.validateStart(data, uids, 0, false)
end

-- The creatures a job consumes, as small display records (call it before removing them from storage).
-- Unknown uids or species are skipped; the result is at most #uids long.
function FusionRules.snapshotInputs(creatures: any, uids: { string }): { Input }
	local out: { Input } = {}
	if typeof(creatures) ~= "table" then
		return out
	end
	for _, uid in uids do
		local owned = creatures[uid]
		if typeof(owned) == "table" and typeof(owned.id) == "string" and Creatures.byId[owned.id] then
			local mods = owned.modifiers
			local top = if typeof(mods) == "table"
					and typeof(mods[1]) == "string"
					and Modifiers.byId[mods[1]]
				then mods[1]
				else nil
			table.insert(out, {
				id = owned.id,
				modifier = top,
				size = if typeof(owned.size) == "string" then owned.size else nil,
			})
		end
	end
	return out
end

-- A job's inputs, cleaned for display: known species only, at most `job.count` entries.
-- Empty for old jobs (no `inputs`) or junk data; the panel then shows rarity placeholders.
function FusionRules.inputsOf(job: any): { Input }
	local out: { Input } = {}
	if typeof(job) ~= "table" or typeof(job.inputs) ~= "table" then
		return out
	end
	local limit = if typeof(job.count) == "number" then job.count else 0
	for _, e in job.inputs do
		if #out >= limit then
			break
		end
		if typeof(e) == "table" and typeof(e.id) == "string" and Creatures.byId[e.id] then
			table.insert(out, {
				id = e.id,
				modifier = if typeof(e.modifier) == "string" and Modifiers.byId[e.modifier] then e.modifier else nil,
				size = if typeof(e.size) == "string" then e.size else nil,
			})
		end
	end
	return out
end

-- 0..1 progress of a job at `now` (1 when finished; 0 for junk).
function FusionRules.progress(job: any, now: number): number
	if typeof(job) ~= "table" then
		return 0
	end
	local s, e, t = finiteNumber(job.startedAt), finiteNumber(job.endsAt), finiteNumber(now)
	if not s or not e or not t then
		return 0
	end
	if e <= s then
		return 1
	end
	return math.clamp((t - s) / (e - s), 0, 1)
end

return FusionRules
