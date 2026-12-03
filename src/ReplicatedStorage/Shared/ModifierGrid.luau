--!strict
-- ModifierGrid (Stage 9 #420): the full modifier grid for the Infuser (B6). The grid always shows all
-- of Config/Modifiers.list — found or not — so the player can see every enchantment that exists.
-- Unknown ids in `found` are ignored and duplicates are counted once. No instances; covered by
-- scripts/tests/ModifierGrid.spec.luau.

local Shared = script.Parent
local Modifiers = require(Shared.Config.Modifiers)

export type Cell = { id: string, name: string, color: Color3, found: boolean }

local ModifierGrid = {}

-- Every modifier in Config/Modifiers.list, in list order, marked found or not.
function ModifierGrid.cells(found: { string }): { Cell }
	local has: { [string]: boolean } = {}
	for _, id in found do
		if type(id) == "string" then
			has[id] = true
		end
	end
	local out: { Cell } = {}
	for _, m in Modifiers.list do
		table.insert(out, {
			id = m.id,
			name = m.name,
			color = m.color,
			found = has[m.id] == true,
		})
	end
	return out
end

-- (found, total): how many of the modifiers the player has found, out of all of them. Unknown ids in
-- `found` are ignored; duplicates are counted once.
function ModifierGrid.counts(found: { string }): (number, number)
	local n = 0
	local seen: { [string]: boolean } = {}
	for _, id in found do
		if type(id) == "string" and Modifiers.byId[id] and not seen[id] then
			seen[id] = true
			n += 1
		end
	end
	return n, #Modifiers.list
end

return ModifierGrid
