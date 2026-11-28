--!strict
-- CatchRules: per-creature catch numbers shared by the beam (client) and the server's
-- catch-time check, so both agree (Stage 3 contract #58).
--
-- resistFor: rarity resistance x the creature's own multiplier. Heavy creatures set
-- `resistMult` in Config/Creatures (#68 adds the typed field; read loosely until then).
local CatchRules = {}

function CatchRules.resistFor(creature: any, rarity: { resist: number }): number
	local mult = if type(creature) == "table" and type(creature.resistMult) == "number" then creature.resistMult else 1
	return rarity.resist * math.max(mult, 0.1)
end

return CatchRules
