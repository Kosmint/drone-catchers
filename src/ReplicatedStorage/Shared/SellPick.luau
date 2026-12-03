--!strict
-- SellPick (Stage 9 #420): which creatures the Market may select for a bulk sale. Today the Market's
-- "Select All" / "Common / Uncommon" buttons skip only buddies, so they also pick creatures placed in
-- the Galaxy Aquarium (item.inHabitat) and creatures busy in the Evolution Lab (item.evolving). These
-- pure helpers are the single rule shared by those buttons and the per-card tap (B4/B5 wire them in).
-- No instances; covered by scripts/tests/SellPick.spec.luau.

export type Item = { uid: string, rarityId: string, buddy: boolean, inHabitat: boolean, evolving: boolean? }

local SellPick = {}

-- Whether an item may be selected, and why not. Reasons are ordered most-specific first: the equipped
-- companion (buddy), then a creature placed in the Galaxy Aquarium, then one evolving in the Lab.
function SellPick.canSelect(item: Item): (boolean, string?)
	if item.buddy then
		return false, "equipped"
	end
	if item.inHabitat then
		return false, "in_habitat"
	end
	if item.evolving then
		return false, "evolving"
	end
	return true, nil
end

-- Uids of the selectable items, in input order. "commonUncommon" keeps only Common and Uncommon;
-- neither mode ever returns a buddy, an aquarium creature or an evolving creature.
function SellPick.quick(items: { Item }, mode: "all" | "commonUncommon"): { string }
	local out: { string } = {}
	for _, item in items do
		local ok = SellPick.canSelect(item)
		if ok and (mode == "all" or item.rarityId == "Common" or item.rarityId == "Uncommon") then
			table.insert(out, item.uid)
		end
	end
	return out
end

return SellPick
