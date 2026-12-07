--!strict
-- RiftDebriefView (Stage 11 #528): pure data shaping for the rift section of the Mission
-- Debrief. After a run that went through a rift the debrief celebrates it: a header like
-- "ANOMALY RIFT · 1:04 inside", the rift catches listed first, and a "rift haul" total. The HUD
-- only draws the View; it never computes this. No Roblox services, no config: the caller passes
-- the run's cargo (creatureId/name/rarity/modifiers/value), the rift (Config/Rifts entry shape)
-- and a function that says which catches are rift creatures.
--
--   build(catches, rift, seconds, isRift, closedBy?) -> View?
--   closedBy = the server's RiftClosed reason: "time" (the rift ran out), "ended" (the player
--   recalled / the run ended while it was open), or "ejected" (too many rift hazard hits).
--   nil = unknown: guessed from seconds vs duration.
--
-- Covered by scripts/tests/RiftDebriefView.spec.luau (run with lune).

local NumberFormat = require(script.Parent.Util.NumberFormat)

export type Catch = {
	creatureId: string,
	name: string,
	rarity: string,
	modifiers: { string }?,
	value: number,
}

export type Row = {
	text: string, -- "2× Glitch Moth  [Glitched]"
	count: number,
	value: number,
	valueText: string,
	rarity: string,
}

export type View = {
	header: string, -- "ANOMALY RIFT · 1:04 inside"
	riftRows: { Row }, -- rift catches, grouped by name + modifiers, highest value first
	otherRows: { Row }, -- every other catch, same grouping and order
	riftTotal: number,
	riftTotalText: string, -- "Rift haul: 60K"
	total: number,
	totalText: string, -- "Cargo value: 75K"
	empty: boolean, -- true when no rift catches
	emptyText: string?, -- shown when empty ("closed" / "left" / "ejected")
	ejected: boolean, -- true when closedBy == "ejected"
	ejectedText: string?, -- shown above rift catches when ejected with catches
}

type Group = {
	name: string,
	mods: { string },
	count: number,
	value: number,
	rarity: string,
}

local RiftDebriefView = {}

local EMPTY_TEXT = "The rift closed before you caught anything."
local EMPTY_TEXT_LEFT = "You left the rift before catching anything."
local EMPTY_TEXT_EJECTED = "Too many hits! The rift threw you out."
local EJECTED_CATCH_TEXT = "Thrown out after too many hits. Your catch is safe."
local LEFT_EARLY_SLACK = 2 -- seconds: leaving this close to the end still counts as "the rift closed"

-- A finite number (any sign), or nil for junk (nil, NaN, ±inf, non-numbers).
local function finiteNumber(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
		return n
	end
	return nil
end

-- A finite non-negative value, or 0 for junk (nil, NaN, ±inf, negative, non-numbers).
local function valueOf(n: any): number
	local v = finiteNumber(n)
	if v == nil or v < 0 then
		return 0
	end
	return v
end

-- "Anomaly" -> "ANOMALY RIFT"; "Flicker Rift" -> "FLICKER RIFT" (no double "RIFT").
local function riftTitle(name: string): string
	local upper = string.upper(name)
	if upper == "" or string.sub(upper, -5) == " RIFT" then
		return upper
	end
	return upper .. " RIFT"
end

-- "m:ss" for the seconds spent inside, or nil for junk (nil, NaN, ±inf, negative, non-numbers).
local function timeText(seconds: any): string?
	if
		type(seconds) ~= "number"
		or seconds ~= seconds
		or seconds < 0
		or seconds == math.huge
		or seconds == -math.huge
	then
		return nil
	end
	local s = math.floor(seconds)
	return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

-- The caller's isRift, wrapped: an error (or a nil / non-function) counts as "not a rift catch".
local function riftFlag(isRift: ((creatureId: any) -> boolean)?, creatureId: any): boolean
	if type(isRift) ~= "function" then
		return false
	end
	local ok, result = pcall(isRift, creatureId)
	return ok and result == true
end

-- Sorts a group list by total value, highest first, then by name on a tie.
local function sortGroups(groups: { Group })
	table.sort(groups, function(a: Group, b: Group): boolean
		if a.value ~= b.value then
			return a.value > b.value
		end
		return a.name < b.name
	end)
end

-- One Row per group, in order.
local function toRows(groups: { Group }): { Row }
	local out: { Row } = {}
	for _, g in groups do
		local text = tostring(g.count) .. "× " .. g.name
		if #g.mods > 0 then
			text ..= "  [" .. table.concat(g.mods, ", ") .. "]"
		end
		table.insert(out, {
			text = text,
			count = g.count,
			value = g.value,
			valueText = NumberFormat.short(g.value),
			rarity = g.rarity,
		})
	end
	return out
end

-- nil when rift is nil or not a table; otherwise the View. Every function survives junk input:
-- non-table catches are skipped, NaN/negative values count as 0, a missing name falls back to
-- creatureId, and an erroring isRift is treated as false.
function RiftDebriefView.build(
	catches: { any }?,
	rift: any?,
	seconds: any?,
	isRift: ((creatureId: any) -> boolean)?,
	closedBy: any?
): View?
	if type(rift) ~= "table" then
		return nil
	end

	local riftGroups: { Group } = {}
	local otherGroups: { Group } = {}
	local riftMap: { [string]: { [string]: Group } } = {}
	local otherMap: { [string]: { [string]: Group } } = {}

	if type(catches) == "table" then
		for _, entry in catches do
			if type(entry) == "table" then
				local creatureId = entry.creatureId
				local name = if type(entry.name) == "string"
					then entry.name
					elseif type(creatureId) == "string" then creatureId
					else ""
				local mods: { string } = {}
				if type(entry.modifiers) == "table" then
					for _, m in entry.modifiers do
						if type(m) == "string" then
							table.insert(mods, m)
						end
					end
				end
				table.sort(mods)

				local isRiftCatch = riftFlag(isRift, creatureId)
				local groups = if isRiftCatch then riftGroups else otherGroups
				local map = if isRiftCatch then riftMap else otherMap
				local byMods = map[name]
				if byMods == nil then
					byMods = {}
					map[name] = byMods
				end
				local group = byMods[table.concat(mods, "\0")]
				if group == nil then
					group = {
						name = name,
						mods = mods,
						count = 0,
						value = 0,
						rarity = if type(entry.rarity) == "string" then entry.rarity else "",
					}
					byMods[table.concat(mods, "\0")] = group
					table.insert(groups, group)
				end
				group.count += 1
				group.value += valueOf(entry.value)
			end
		end
	end

	sortGroups(riftGroups)
	sortGroups(otherGroups)
	local riftRows = toRows(riftGroups)
	local otherRows = toRows(otherGroups)

	local riftTotal = 0
	for _, g in riftGroups do
		riftTotal += g.value
	end
	local total = riftTotal
	for _, g in otherGroups do
		total += g.value
	end

	local riftName = if type(rift.name) == "string" then rift.name elseif type(rift.id) == "string" then rift.id else ""
	local title = riftTitle(riftName)
	local t = timeText(seconds)
	local header = if t ~= nil then title .. " · " .. t .. " inside" else title
	local empty = #riftRows == 0
	-- ejected = server closed the rift after maxHits hazard hits.
	-- left early = the run ended while the rift was still open. The server's reason decides;
	-- without one (nil) the seconds inside are compared with the rift's duration. Any other
	-- unknown/junk reason keeps the neutral "rift closed" wording.
	local ejected = closedBy == "ejected"
	local leftEarly = false
	if closedBy == "ended" then
		leftEarly = true
	elseif closedBy == nil then
		local inside = finiteNumber(seconds)
		local duration = finiteNumber(rift.duration)
		leftEarly = inside ~= nil and duration ~= nil and inside >= 0 and inside < duration - LEFT_EARLY_SLACK
	end

	local emptyText: string? = nil
	if empty then
		emptyText = if ejected then EMPTY_TEXT_EJECTED elseif leftEarly then EMPTY_TEXT_LEFT else EMPTY_TEXT
	end
	local ejectedText: string? = if ejected and not empty then EJECTED_CATCH_TEXT else nil

	return {
		header = header,
		riftRows = riftRows,
		otherRows = otherRows,
		riftTotal = riftTotal,
		riftTotalText = "Rift haul: " .. NumberFormat.short(riftTotal),
		total = total,
		totalText = "Cargo value: " .. NumberFormat.short(total),
		empty = empty,
		emptyText = emptyText,
		ejected = ejected,
		ejectedText = ejectedText,
	}
end

return RiftDebriefView
