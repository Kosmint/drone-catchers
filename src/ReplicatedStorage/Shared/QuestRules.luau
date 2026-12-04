--!strict
-- QuestRules (Stage 10 #465): pure rules for the rotating NPC quests and their chains. All config
-- is passed in (from Config/Quests), so this module reads nothing from player data and uses no
-- Roblox services. Covered by scripts/tests/QuestRules.spec.luau.
--
-- Shapes (contract #463, Config/Quests + Types):
--   quest  = { npc = string, stat = string, filter? = { [string]: any }, goal = number, ... }
--   chain  = { npc = string, steps = { questId }, reward = ... }
--   offer  = { questId = string, progress = number, claimed = boolean }   -- Types.QuestOffer
--
--   rollOffers(npcIds, questsByNpc, chains, chainSteps, seed) -> { [npcId] = questId }
--   matches(quest, stat, info)   -> boolean  (same as MissionRules)
--   advance(entry, goal, amount) -> entry    (same as MissionRules)
--   chainAfterClaim(chains, chainId, step) -> (newStep, finished)
--
-- questsByNpc[npcId] is the pool of quest ids for that NPC (every Config/Quests quest whose `npc` is
-- it; today they are all chain steps too). Build it SORTED by id: an unsorted pairs() order can
-- differ between servers and change the seeded pick. Config gives every NPC exactly one chain; an
-- NPC whose chain is unfinished (steps finished < #steps) offers its next chain step, after that a
-- seeded pick from its pool. Seed: MissionRules.seedFor(userId, day).

local MissionRules = require(script.Parent.MissionRules)

export type Quest = {
	npc: string,
	stat: string,
	filter: { [string]: any }?,
	goal: number,
}

export type Chain = { npc: string, steps: { string } }

export type Offer = { questId: string, progress: number?, claimed: boolean? }

local QuestRules = {}

local function whole(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge and n >= 0 then
		return math.floor(n)
	end
	return nil
end

local function seedNumber(s: any): number
	if type(s) == "number" and s == s and s ~= math.huge and s ~= -math.huge then
		return math.floor(s)
	end
	return 0
end

-- Same stat + subset filter match as MissionRules (quests and missions share the shape).
function QuestRules.matches(quest: Quest?, stat: string?, info: { [string]: any }?): boolean
	return MissionRules.matches(quest, stat, info)
end

-- Same whole-number, goal-capped progress as MissionRules.
function QuestRules.advance(entry: Offer, goal: number?, amount: number?): Offer
	MissionRules.advance(entry, goal, amount)
	return entry
end

-- The chain id for an NPC (nil when it has none). Config gives every NPC one chain, so a plain
-- scan is deterministic.
local function chainForNpc(chains: { [string]: Chain }?, npcId: string?): string?
	if type(chains) ~= "table" or type(npcId) ~= "string" then
		return nil
	end
	for chainId, chain in chains do
		if type(chain) == "table" and chain.npc == npcId then
			return chainId
		end
	end
	return nil
end

-- The quest each NPC offers today: the next step of its unfinished chain when it has one,
-- otherwise a random quest from questsByNpc[npcId]. Deterministic for a given seed.
function QuestRules.rollOffers(
	npcIds: { string }?,
	questsByNpc: { [string]: { string } }?,
	chains: { [string]: Chain }?,
	chainSteps: { [string]: number? }?,
	seed: number?
): { [string]: string }
	local offers: { [string]: string } = {}
	local rng = Random.new(seedNumber(seed))
	local order: { string } = if npcIds then npcIds else {}
	for _, npcId in ipairs(order) do
		local offer: string? = nil
		local chainId = chainForNpc(chains, npcId)
		if chainId then
			local chain = chains and chains[chainId]
			local steps = chain and chain.steps
			local done = whole(chainSteps and chainSteps[chainId]) or 0
			if type(steps) == "table" and done < #steps then
				offer = steps[done + 1]
			end
		end
		if offer == nil then
			local pool = questsByNpc and questsByNpc[npcId]
			if type(pool) == "table" and #pool > 0 then
				offer = pool[rng:NextInteger(1, #pool)]
			end
		end
		if type(offer) == "string" then
			offers[npcId] = offer
		end
	end
	return offers
end

-- After the current chain step is claimed, the stored step count advances by one. `step` is the
-- steps finished so far (data.quests.chains[chainId]). Returns (newStep, justFinished):
-- justFinished is true only for the claim that completes the chain (the chain reward is granted
-- once). An unknown chain gives (0, false); an already finished chain stays at (total, false).
function QuestRules.chainAfterClaim(chains: { [string]: Chain }?, chainId: string?, step: number?): (number, boolean)
	if type(chainId) ~= "string" then
		return 0, false
	end
	local chain = if chains then chains[chainId] else nil
	local steps = if chain then chain.steps else nil
	local total = if type(steps) == "table" then #steps else 0
	local done = whole(step) or 0
	if done >= total then
		return total, false -- already finished (or no steps): never "finished" a second time
	end
	return done + 1, done + 1 == total
end

return QuestRules
