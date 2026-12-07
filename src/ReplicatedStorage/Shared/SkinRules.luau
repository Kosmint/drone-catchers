--!strict
-- SkinRules (Stage 12 contract, plan/01_ARCHITECTURE.md §4d): pure skin ownership / equip / grant
-- rules shared by SkinService (authority) and the Skin Bay UI. No instances, no services: plain
-- tables. Covered by scripts/tests/Skins.spec.luau.
--
-- data.skins = { owned = { [skinId] = true }, equipped = { rocket = skinId, drone = skinId } }
--   isOwned(skins, id)                  "Default" is always owned
--   canEquip(skins, kind, id)           -> ok, reason? ("bad" | "unknown" | "wrong_kind" | "not_owned")
--   equip(skins, kind, id)              canEquip, then sets equipped[kind]
--   canBuy(data, id)                    coin skins only -> ok, reason?, cost?
--                                       ("bad" | "unknown" | "not_for_coins" | "owned" | "coins")
--   grant(skins, id, via)               a skin only from ITS OWN source kind (a Robux product can't
--                                       hand out an achievement skin) -> ok, reason?
--                                       ("bad" | "unknown" | "wrong_source"); already owned = ok, "owned"
--   normalize(skins)                    repair in place: missing tables, non-true owned values,
--                                       equipped ids that are unknown / wrong kind / not owned -> Default.
--                                       Owned ids that are not in Config/Skins are KEPT (a skin removed
--                                       from config and added back must not be lost).
--   effectsFor(kind, id)                slot -> Preset: the kind's Default presets with the skin's on top
--   skinsFromEvent(eventId) / skinsFromAchievement(track, tier)   skin ids a server event grants
-- Coins are never spent here: canBuy only checks; SkinService takes the coins (DataService.addCoins)
-- and calls grant(..., "coins") with no yield in between.

local Shared = script.Parent
local Skins = require(Shared.Config.Skins)

export type SkinData = { owned: { [string]: boolean }, equipped: { rocket: string, drone: string } }

local SkinRules = {}

local KINDS: { [string]: boolean } = { rocket = true, drone = true }
local SOURCES: { [string]: boolean } = { default = true, coins = true, robux = true, achievement = true, event = true }

local function validId(id: any): boolean
	return type(id) == "string" and #id > 0 and #id <= Skins.maxIdLength
end

local function ownedMap(skins: any): { [string]: any }?
	if type(skins) ~= "table" or type(skins.owned) ~= "table" then
		return nil
	end
	return skins.owned
end

function SkinRules.isOwned(skins: any, id: any): boolean
	if id == Skins.DEFAULT_ID then
		return true
	end
	local owned = ownedMap(skins)
	return owned ~= nil and validId(id) and owned[id] == true
end

function SkinRules.canEquip(skins: any, kind: any, id: any): (boolean, string?)
	if type(kind) ~= "string" or not KINDS[kind] or not validId(id) then
		return false, "bad"
	end
	if id == Skins.DEFAULT_ID then
		return true, nil
	end
	local skin = Skins.byId[id]
	if not skin then
		return false, "unknown"
	end
	if skin.kind ~= kind then
		return false, "wrong_kind"
	end
	if not SkinRules.isOwned(skins, id) then
		return false, "not_owned"
	end
	return true, nil
end

function SkinRules.equip(skins: any, kind: any, id: any): (boolean, string?)
	local ok, reason = SkinRules.canEquip(skins, kind, id)
	if not ok then
		return false, reason
	end
	if type(skins.equipped) ~= "table" then
		skins.equipped = { rocket = Skins.DEFAULT_ID, drone = Skins.DEFAULT_ID }
	end
	skins.equipped[kind] = id
	return true, nil
end

function SkinRules.canBuy(data: any, id: any): (boolean, string?, number?)
	if type(data) ~= "table" or not validId(id) then
		return false, "bad", nil
	end
	local skin = Skins.byId[id]
	if not skin then
		return false, "unknown", nil
	end
	local cost = skin.source.cost
	if skin.source.kind ~= "coins" or type(cost) ~= "number" then
		return false, "not_for_coins", nil
	end
	local skins = data.skins
	if type(skins) ~= "table" or type(skins.owned) ~= "table" then
		return false, "bad", cost -- never take coins for a skin that can't be recorded
	end
	if SkinRules.isOwned(skins, id) then
		return false, "owned", cost
	end
	local coins = data.coins
	if type(coins) ~= "number" or coins ~= coins or coins < cost then
		return false, "coins", cost
	end
	return true, nil, cost
end

function SkinRules.grant(skins: any, id: any, via: any): (boolean, string?)
	if type(via) ~= "string" or not SOURCES[via] or not validId(id) then
		return false, "bad"
	end
	local owned = ownedMap(skins)
	if not owned then
		return false, "bad"
	end
	local skin = Skins.byId[id]
	if not skin then
		return false, "unknown"
	end
	if skin.source.kind ~= via then
		return false, "wrong_source"
	end
	if owned[id] == true then
		return true, "owned"
	end
	owned[id] = true
	return true, nil
end

local function fixEquipped(skins: any, kind: "rocket" | "drone")
	local id = skins.equipped[kind]
	if not SkinRules.canEquip(skins, kind, id) then
		skins.equipped[kind] = Skins.DEFAULT_ID
	end
end

-- Returns true when something was repaired.
function SkinRules.normalize(skins: any): boolean
	if type(skins) ~= "table" then
		return false
	end
	local changed = false
	if type(skins.owned) ~= "table" then
		skins.owned = {}
		changed = true
	end
	for id, v in skins.owned do
		if type(id) ~= "string" or v ~= true then
			skins.owned[id] = nil
			changed = true
		end
	end
	if skins.owned[Skins.DEFAULT_ID] ~= true then
		skins.owned[Skins.DEFAULT_ID] = true
		changed = true
	end
	if type(skins.equipped) ~= "table" then
		skins.equipped = { rocket = Skins.DEFAULT_ID, drone = Skins.DEFAULT_ID }
		changed = true
	end
	local rocket, drone = skins.equipped.rocket, skins.equipped.drone
	fixEquipped(skins, "rocket")
	fixEquipped(skins, "drone")
	if skins.equipped.rocket ~= rocket or skins.equipped.drone ~= drone then
		changed = true
	end
	return changed
end

-- string-keyed views of the Skins tables (Luau loses the Slot singleton type when iterating)
local PRESETS: { [string]: { [string]: Skins.Preset } } = Skins.PRESETS :: any
local SLOTS: { [string]: { [string]: boolean } } = Skins.SLOTS :: any
local DEFAULTS: { [string]: { [string]: string } } = Skins.DEFAULTS :: any

function SkinRules.effectsFor(kind: any, id: any): { [string]: Skins.Preset }
	local out: { [string]: Skins.Preset } = {}
	local k = if kind == "rocket" then "rocket" else "drone"
	for slot, presetId in DEFAULTS[k] do
		out[slot] = PRESETS[slot][presetId]
	end
	local skin = if validId(id) then Skins.byId[id] else nil
	if skin and skin.kind == k then
		local effects: { [string]: string } = skin.effects :: any
		for slot, presetId in effects do
			local preset = PRESETS[slot] and PRESETS[slot][presetId]
			if preset and SLOTS[k][slot] then
				out[slot] = preset
			end
		end
	end
	return out
end

function SkinRules.skinsFromEvent(eventId: any): { string }
	local out: { string } = {}
	for _, s in Skins.list do
		if s.source.kind == "event" and s.source.event == eventId then
			table.insert(out, s.id)
		end
	end
	return out
end

function SkinRules.skinsFromAchievement(track: any, tier: any): { string }
	local out: { string } = {}
	for _, s in Skins.list do
		if s.source.kind == "achievement" and s.source.track == track and s.source.tier == tier then
			table.insert(out, s.id)
		end
	end
	return out
end

-- Achievement skins a player already earned: every skin whose track has claimed >= its tier in
-- `achievements` ({ [trackId]: { claimed: number } }). Used to backfill on load.
function SkinRules.skinsFromClaimed(achievements: any): { string }
	local out: { string } = {}
	if type(achievements) ~= "table" then
		return out
	end
	for _, s in Skins.list do
		local track, tier = s.source.track, s.source.tier
		if s.source.kind == "achievement" and track and tier then
			local entry = achievements[track]
			if type(entry) == "table" and type(entry.claimed) == "number" and entry.claimed >= tier then
				table.insert(out, s.id)
			end
		end
	end
	return out
end

return SkinRules
