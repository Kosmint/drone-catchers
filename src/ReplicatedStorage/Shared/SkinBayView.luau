--!strict
-- SkinBayView (Stage 12 #622): pure card model for the Skin Bay panel. No instances.
--   cards(data, kind)        -> { Card } in display order: Default first, then owned, then the rest
--   Card.state               "equipped" | "owned" | "buy" | "locked" | "robux" | "soon"
--   Card.action              what the button does: "none" | "equip" | "buy" | "robux"
--   Card.label / hint        button text and the small source line (readable, never an id)
--   reasonText(reason)       readable message for every EquipSkin / BuySkin reply reason
-- Robux skins stay "soon" (disabled COMING SOON) while their Config/Monetization product is off sale
-- (`onSale ~= true`) or has id 0; on sale they get action "robux" (R$ N BUY, #730): the controller
-- opens the Roblox checkout on a tap, MonetizationService grants the skin.
--   productId(skin)          the Roblox product id of a ready Robux skin, else nil

local Shared = script.Parent
local Skins = require(Shared.Config.Skins)
local Monetization = require(Shared.Config.Monetization)
local Achievements = require(Shared.Config.Achievements)
local SkyEvents = require(Shared.Config.SkyEvents)
local SkinRules = require(Shared.SkinRules)
local NumberFormat = require(Shared.Util.NumberFormat)

export type EffectChip = {
	slot: string,
	label: string,
	color: Color3,
	accent: Color3,
	style: string,
}

export type Card = {
	id: string,
	kind: string,
	name: string,
	blurb: string,
	tint: Color3,
	preview: string?,
	chips: { EffectChip },
	state: string,
	action: string,
	label: string,
	hint: string,
	enabled: boolean,
	cost: number?,
	equipped: boolean,
	owned: boolean,
}

local SkinBayView = {}

local SLOT_ORDER: { string } = { "flame", "beam", "trail", "capture", "sound" }
local SLOT_LABELS: { [Skins.Slot]: string } = {
	flame = "Flame",
	beam = "Beam",
	trail = "Trail",
	capture = "Pop",
	sound = "Sound",
}

function SkinBayView.effectChips(skin: Skins.Skin): { EffectChip }
	local allowed = Skins.SLOTS[skin.kind]
	if not allowed then
		return {}
	end
	local isDefault = skin.id == Skins.DEFAULT_ID
	local defaults = Skins.DEFAULTS[skin.kind]
	local out: { EffectChip } = {}
	for _, rawSlot in SLOT_ORDER do
		local slot: Skins.Slot = rawSlot :: any
		if allowed[slot] then
			local presetId: string? = nil
			if isDefault then
				presetId = if defaults then defaults[slot] else Skins.DEFAULT_ID
			elseif skin.effects then
				local id = skin.effects[slot]
				if id and id ~= Skins.DEFAULT_ID then
					presetId = id
				end
			end
			if presetId then
				local slotPresets = Skins.PRESETS[slot]
				local preset = if slotPresets then slotPresets[presetId] else nil
				if preset then
					table.insert(out, {
						slot = rawSlot,
						label = SLOT_LABELS[slot],
						color = preset.color,
						accent = preset.accent,
						style = preset.style,
					})
				end
			end
		end
	end
	return out
end

local REASONS: { [string]: string } = {
	not_ready = "The Skin Bay isn't open yet. Try again soon!",
	bad = "Something went wrong. Try again.",
	no_data = "Still loading your data. Try again.",
	unknown = "That skin isn't available.",
	wrong_kind = "That skin doesn't fit here.",
	not_owned = "You don't own that skin yet.",
	not_for_coins = "That skin can't be bought with coins.",
	owned = "You already own that skin.",
	coins = "Not enough coins.",
	busy = "One moment...",
}

function SkinBayView.reasonText(reason: any): string
	if type(reason) == "string" and REASONS[reason] then
		return REASONS[reason]
	end
	return "Try again."
end

local function sourceHint(skin: Skins.Skin): string
	local s = skin.source
	if s.kind == "default" then
		return "Starter look"
	elseif s.kind == "coins" then
		return "Buy with coins"
	elseif s.kind == "robux" then
		return "Premium skin"
	elseif s.kind == "event" then
		local ev = if s.event then SkyEvents.byId[s.event] else nil
		return "Catch something during " .. (if ev then ev.name else "a sky event")
	elseif s.kind == "achievement" then
		local track = if s.track then Achievements.byId[s.track] else nil
		return "Achievement: " .. (if track then track.name else "a milestone")
	end
	return ""
end

function SkinBayView.robuxReady(skin: Skins.Skin): boolean
	local key = skin.source.product
	local entry = if key then Monetization.byKey[key] else nil
	return entry ~= nil and entry.onSale == true and type(entry.id) == "number" and entry.id > 0
end

function SkinBayView.productId(skin: Skins.Skin): number?
	if not SkinBayView.robuxReady(skin) then
		return nil
	end
	local key = skin.source.product
	local entry = if key then Monetization.byKey[key] else nil
	return if entry then entry.id else nil
end

local function robuxPrice(skin: Skins.Skin): number?
	local key = skin.source.product
	local entry = if key then Monetization.byKey[key] else nil
	return if entry then entry.priceProposal else nil
end

function SkinBayView.card(data: any, skin: Skins.Skin): Card
	local skins = if type(data) == "table" then data.skins else nil
	local coins = if type(data) == "table" and type(data.coins) == "number" then data.coins else 0
	local owned = SkinRules.isOwned(skins, skin.id)
	local equippedId = if type(skins) == "table" and type(skins.equipped) == "table"
		then skins.equipped[skin.kind]
		else Skins.DEFAULT_ID
	local equipped = owned and (equippedId or Skins.DEFAULT_ID) == skin.id
	local c: Card = {
		id = skin.id,
		kind = skin.kind,
		name = skin.name,
		blurb = skin.blurb,
		tint = skin.tint,
		preview = skin.preview,
		chips = SkinBayView.effectChips(skin),
		state = "locked",
		action = "none",
		label = "LOCKED",
		hint = sourceHint(skin),
		enabled = false,
		cost = skin.source.cost,
		equipped = equipped,
		owned = owned,
	}
	if equipped then
		c.state, c.label = "equipped", "EQUIPPED"
	elseif owned then
		c.state, c.action, c.label, c.enabled = "owned", "equip", "EQUIP", true
	elseif skin.source.kind == "coins" then
		local cost = skin.source.cost or 0
		c.state, c.action, c.label = "buy", "buy", "BUY  " .. NumberFormat.short(cost)
		c.enabled = coins >= cost
		if not c.enabled then
			c.hint = "Needs " .. NumberFormat.coins(cost)
		end
	elseif skin.source.kind == "robux" then
		local price = robuxPrice(skin)
		local priceText = if price then string.format("R$ %d  ", price) else ""
		if SkinBayView.robuxReady(skin) then
			-- a tap opens the Roblox checkout (SkinBayController); MonetizationService grants the skin
			c.state, c.action, c.label, c.enabled = "robux", "robux", priceText .. "BUY", true
		else
			c.state, c.label = "soon", priceText .. "COMING SOON"
		end
	end
	return c
end

-- Default look of a kind as a card too (always owned)
local function defaultSkin(kind: string): Skins.Skin
	return {
		id = Skins.DEFAULT_ID,
		kind = kind :: any,
		name = "Standard",
		blurb = "The classic look",
		source = { kind = "default" },
		tint = Color3.fromRGB(200, 215, 235),
		preview = Skins.DEFAULT_PREVIEW[kind :: any],
		effects = {},
	}
end

function SkinBayView.cards(data: any, kind: string): { Card }
	local out: { Card } = { SkinBayView.card(data, defaultSkin(kind)) }
	local rest: { Card } = {}
	local list: { Skins.Skin } = (Skins.byKind :: any)[kind]
	for _, skin in list do
		table.insert(rest, SkinBayView.card(data, skin))
	end
	local rank: { [string]: number } = { equipped = 1, owned = 1, buy = 2, locked = 3, robux = 4, soon = 4 }
	local index: { [string]: number } = {}
	for i, c in rest do
		index[c.id] = i
	end
	table.sort(rest, function(a, b)
		local ra, rb = rank[a.state] or 9, rank[b.state] or 9
		if ra ~= rb then
			return ra < rb
		end
		return index[a.id] < index[b.id]
	end)
	for _, c in rest do
		table.insert(out, c)
	end
	return out
end

return SkinBayView
