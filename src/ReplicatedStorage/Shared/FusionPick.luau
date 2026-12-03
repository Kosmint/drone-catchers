--!strict
-- FusionPick (#424): which creatures a fusion would use. Pure; the Fusion panel (FusionLabController)
-- uses it for the count, the auto-pick and the locked list. Covered by scripts/tests/FusionPick.spec.luau.
--   * free: uids of the rarity that nothing locks, least precious first (the auto-pick order).
--   * locked: one entry per locked creature (uid, species id, first reason in LOCK_ORDER), sorted by
--     name then uid. `counts` is the same per reason.
-- Lock reasons mirror FusionRules.validateStart: cargo, buddy (companion), aquarium (habitat), evolving.
-- Trade has no lock for fusion (an offer in a trade is runtime state the client can't see and the
-- server doesn't check it), so it is not listed.

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Creatures = require(Shared.Config.Creatures)
local EvolutionRules = require(Shared.EvolutionRules)

export type Locked = { uid: string, id: string, why: string }
export type Pick = { free: { string }, locked: { Locked }, counts: { [string]: number } }

local FusionPick = {}

-- first matching reason wins
FusionPick.LOCK_ORDER = { "companion", "habitat", "evolving", "cargo" }

local SIZE_INDEX: { [string]: number } = {}
for i, s in Balance.sizes.list do
	SIZE_INDEX[s.id] = i
end

local function score(o: any): number
	local best = 0
	if typeof(o.modifiers) == "table" then
		for _, id in o.modifiers do
			best = math.max(best, EvolutionRules.modifierMult(id))
		end
	end
	return best * 100 + (SIZE_INDEX[o.size] or 2) * 10 + (EvolutionRules.stageOf(o) - 1) * 1000
end

function FusionPick.candidates(data: any, rarityId: string): Pick
	local out: Pick = { free = {}, locked = {}, counts = {} }
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return out
	end
	local sets: { [string]: { [string]: boolean } } = {
		companion = EvolutionRules.equippedCompanionSet(data),
		habitat = EvolutionRules.habitatSet(data),
		evolving = EvolutionRules.evolvingUidSet(data),
	}
	local scores: { [string]: number } = {}
	for uid, owned in data.creatures do
		local def = if typeof(uid) == "string" and typeof(owned) == "table" then Creatures.byId[owned.id] else nil
		if def and def.rarity == rarityId then
			local why: string? = nil
			for _, reason in FusionPick.LOCK_ORDER do
				if reason == "cargo" then
					if (owned :: any).inCargo == true then
						why = reason
					end
				elseif sets[reason][uid] then
					why = reason
				end
				if why then
					break
				end
			end
			if why then
				table.insert(out.locked, { uid = uid, id = def.id, why = why })
				out.counts[why] = (out.counts[why] or 0) + 1
			else
				table.insert(out.free, uid)
				scores[uid] = score(owned)
			end
		end
	end
	table.sort(out.free, function(a: string, b: string): boolean
		if scores[a] ~= scores[b] then
			return scores[a] < scores[b]
		end
		return a < b
	end)
	table.sort(out.locked, function(a: Locked, b: Locked): boolean
		local na, nb = Creatures.byId[a.id].name, Creatures.byId[b.id].name
		if na ~= nb then
			return na < nb
		end
		return a.uid < b.uid
	end)
	return out
end

return FusionPick
