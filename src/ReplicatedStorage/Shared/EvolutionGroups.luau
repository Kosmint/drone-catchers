--!strict
-- EvolutionGroups: pure grouping of identical creatures for the Evolution Lab list.
-- Two entries are the same when species, stage, size, modifiers (as a set), buddy, aquarium
-- (habitat) and evolving state are equal. A group is represented by its lowest uid, so the
-- choice stays stable between refreshes.

local EvolutionGroups = {}

export type Item = {
	uid: string,
	id: string,
	stage: number,
	size: string?,
	modifiers: { string }?,
	buddy: boolean?,
	habitat: boolean?,
	evolving: boolean?,
}

export type Group<T> = {
	rep: T, -- the member with the lowest uid
	uid: string, -- rep's uid
	count: number,
	uids: { string }, -- every member uid, ascending
}

-- Canonical key; modifiers are compared as a sorted set (duplicates ignored).
function EvolutionGroups.keyOf(item: Item): string
	local seen: { [string]: boolean } = {}
	local mods: { string } = {}
	if item.modifiers then
		for _, m in item.modifiers do
			if typeof(m) == "string" and not seen[m] then
				seen[m] = true
				table.insert(mods, m)
			end
		end
	end
	table.sort(mods)
	return table.concat({
		item.id,
		tostring(item.stage),
		item.size or "",
		table.concat(mods, ","),
		if item.buddy then "1" else "0",
		if item.habitat then "1" else "0",
		if item.evolving then "1" else "0",
	}, "|")
end

-- Groups `items`; groups keep the order of their first member in the input.
function EvolutionGroups.group<T>(items: { T & Item }): { Group<T & Item> }
	local out: { Group<T & Item> } = {}
	local byKey: { [string]: Group<T & Item> } = {}
	for _, item in items do
		local key = EvolutionGroups.keyOf(item)
		local existing = byKey[key]
		local g: Group<T & Item>
		if existing then
			g = existing
		else
			g = { rep = item, uid = item.uid, count = 0, uids = {} }
			byKey[key] = g
			table.insert(out, g)
		end
		g.count += 1
		table.insert(g.uids, item.uid)
		if item.uid < g.uid then
			g.uid = item.uid
			g.rep = item
		end
	end
	for _, g in out do
		table.sort(g.uids)
	end
	return out
end

return EvolutionGroups
