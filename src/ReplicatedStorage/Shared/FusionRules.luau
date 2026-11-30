--!strict
-- FusionRules (Stage 7 #263): pure Fusion maths and validation, shared by FusionService (server) and
-- the lab UI. No Roblox instances: covered by scripts/tests/FusionRules.spec.luau.
--   * validateStart: atomic checks before anything mutates (owned, distinct, same rarity, allowed
--     count, not locked, output rarity allowed, a species exists, one job at a time).
--   * Odds tables (modifierOdds / sizeOdds) and roll(): the SERVER passes its own RNG; the rules only
--     define the odds. The result is rolled at start and stored in the job (no reroll on rejoin).
--   * remaining / isFinished / reconcile.

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local EvolutionRules = require(Shared.EvolutionRules)
local Fusion = require(Shared.Config.Fusion)
local Modifiers = require(Shared.Config.Modifiers)
local Rarities = require(Shared.Config.Rarities)
local Stats = require(Shared.Stats)

export type Result = { creatureId: string, modifiers: { string }, size: string }
export type Job = {
	id: string,
	inputRarity: string,
	count: number,
	startedAt: number,
	endsAt: number,
	result: Result,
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

-- Rolls the output. `rng` is the server's Random; returns nil when no species exists.
function FusionRules.roll(inputRarity: string, count: number, maxChapter: number, rng: Rng): Result?
	local out = FusionRules.outputRarity(inputRarity)
	if not out or not countAllowed(count) then
		return nil
	end
	local pool = FusionRules.speciesPool(out, maxChapter)
	if #pool == 0 then
		return nil
	end
	local idx = math.min(#pool, math.floor(rng:NextNumber() * #pool) + 1)
	return {
		creatureId = pool[idx],
		modifiers = { pick(FusionRules.modifierOdds(count, maxChapter), rng) },
		size = pick(FusionRules.sizeOdds(count), rng),
	}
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
	if #FusionRules.speciesPool(out, Stats.maxChapter(data)) == 0 then
		return { ok = false, reason = "no_species" }
	end
	local duration = FusionRules.duration(inputRarity)
	if not duration then
		return { ok = false, reason = "max_rarity" }
	end
	return { ok = true, inputRarity = inputRarity, outputRarity = out, count = count, duration = duration }
end

return FusionRules
