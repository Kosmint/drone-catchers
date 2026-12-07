--!strict
-- ShopCopy (Stage 12 #625, plan/01_ARCHITECTURE.md §4d): pure shop tabs, filtering, honest
-- kid-friendly descriptions, live odds lines (from BoostRules / RiftRules), price formatting,
-- and Server Luck status text. No Roblox services, no clock reads: covered by
-- scripts/tests/ShopCopy.spec.luau (run with lune).

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Monetization = require(Shared.Config.Monetization)
local Potions = require(Shared.Config.Potions)
local Rifts = require(Shared.Config.Rifts)
local BoostRules = require(Shared.BoostRules)
local MonetizationRules = require(Shared.MonetizationRules)
local RiftOddsView = require(Shared.RiftOddsView)
local RiftRules = require(Shared.RiftRules)
local NumberFormat = require(Shared.Util.NumberFormat)

export type TabId = "passes" | "potions" | "coins"

export type TabDef = {
	id: TabId,
	label: string,
}

export type OddsContext = {
	baseIncomePerSec: number?, -- base online income/s (without coin passes, potions or events)
	reactorLevel: number?, -- Luck Reactor level (default 0)
	boostTotals: BoostRules.Totals?, -- aquarium + companion boost totals (default {})
	passLuckTotal: number?, -- MonetizationRules.passTotal(data, "luck") (default 0)
	potionLuckMult: number?, -- active luck potion multiplier (default 1)
	serverLuckMult: number?, -- active Server Luck multiplier (default 1)
	groupLuckMult: number?, -- group luck multiplier (default 1)
	infuserLevel: number?, -- Modifier Infuser level (default 0)
	ownsPass: boolean?, -- true when the player already owns this pass entry
	serverLuckEndsAt: number?, -- ReplicatedStorage ServerLuckEndsAt unix timestamp
	now: number?, -- server unix time
}

export type ServerLuckStatus = {
	full: boolean,
	active: boolean,
	secondsLeft: number,
	reason: string?, -- short disabled reason when full
	statusLine: string?, -- active countdown line when running
}

local ShopCopy = {}

ShopCopy.TABS = {
	{ id = "passes", label = "Passes" },
	{ id = "potions", label = "Potions & Luck" },
	{ id = "coins", label = "Coins" },
} :: { TabDef }

ShopCopy.FOOTER_NOTE = "Everything in Drone Catchers can be reached for free. Purchases are optional."

local PASS_DESCRIPTIONS: { [string]: string } = {
	LuckyDrone = "One-time pass: +50% luck on every flight.",
	SuperLuckyDrone = "One-time pass: +100% luck on every flight.",
	DoubleCoins = "One-time pass: x2 coins from habitat income and creature sales.",
	VIP = "One-time pass: VIP tag, base trail, plot decor, and +10% coins.",
	ExtraBoostSlots = "One-time pass: +3 Galaxy Aquarium boost slots.",
	BiggerStorage = "One-time pass: +100 creature storage space.",
	FastLaunch = "One-time pass: launch cooldown cut by 50%.",
	BiggerCargo = "One-time pass: +3 cargo slots on every flight.",
	PetSlot = "One-time pass: bring +1 extra companion pet along.",
	PetTrail = "One-time pass: adds a sparkle trail behind your companions.",
}

local PRODUCT_DESCRIPTIONS: { [string]: string } = {
	PotionLuck1 = "Adds 1 Luck Potion I (+100% luck for 60 min) to your potions.",
	PotionLuck2 = "Adds 1 Luck Potion II (+1000% luck for 10 min) to your potions.",
	PotionModifier = "Adds 1 Modifier Potion (x2 modifier chance for 30 min) to your potions.",
	PotionSpeed = "Adds 1 Speed Potion (+30% drone speed for 30 min) to your potions.",
	ServerLuck = "x2 luck for everyone in this server for 15 min (stacks up to 2h; ends when this server closes).",
}

local function finiteNumber(v: any): number?
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return nil
end

local function positiveMult(v: any): number
	local n = finiteNumber(v)
	if n ~= nil and n >= 1 then
		return n
	end
	return 1
end

local function nonNegNumber(v: any): number
	local n = finiteNumber(v)
	if n ~= nil and n > 0 then
		return n
	end
	return 0
end

local function findEffect(entry: any, kind: string): { [string]: any }?
	if type(entry) ~= "table" or type(entry.effects) ~= "table" then
		return nil
	end
	for _, fx in entry.effects do
		if type(fx) == "table" and fx.kind == kind then
			return fx
		end
	end
	return nil
end

local function formatMult(m: number): string
	return "x" .. (("%.2f"):format(m):gsub("0+$", ""):gsub("%.$", ""))
end

local function formatPercent(frac: number): string
	local pct = math.max(0, frac * 100)
	local text = ("%.1f"):format(pct):gsub("%.0$", "")
	return text .. "%"
end

local function formatHours(seconds: number): string
	if seconds >= 3600 and seconds % 3600 == 0 then
		local h = math.floor(seconds / 3600)
		return if h == 1 then "1 hour" else `{h} hours`
	end
	return NumberFormat.duration(seconds)
end

-- Which shop tab an entry belongs to, or nil if it is never sold in the Shop UI
-- (Instant Recharge is offered only on an empty battery, #650; skins live in the Skin Bay).
function ShopCopy.tabOf(entry: any): TabId?
	if type(entry) ~= "table" then
		return nil
	end
	if entry.kind == "pass" then
		return "passes"
	end
	if entry.kind ~= "product" or type(entry.effects) ~= "table" then
		return nil
	end
	if findEffect(entry, "recharge") ~= nil then
		return nil
	end
	if findEffect(entry, "potion") ~= nil or findEffect(entry, "serverLuck") ~= nil then
		return "potions"
	end
	if findEffect(entry, "coinPack") ~= nil then
		return "coins"
	end
	return nil
end

-- Entries visible in `tabId` for a player with `paidRandomRestricted` (nil counts as restricted).
-- Uses MonetizationRules.visibleFor so onSale=false, id=0, random, and luck items for restricted
-- accounts are always filtered by the single shared rule.
function ShopCopy.visibleEntries(
	tabId: TabId,
	paidRandomRestricted: boolean?,
	entries: { any }?
): { Monetization.Entry }
	local out: { Monetization.Entry } = {}
	local source: { any } = if type(entries) == "table" then entries else (Monetization.list :: any)
	for _, entry in source do
		if ShopCopy.tabOf(entry) == tabId and MonetizationRules.visibleFor(entry, paidRandomRestricted) then
			table.insert(out, entry :: Monetization.Entry)
		end
	end
	return out
end

-- Honest Robux price label. Prefers the live MarketplaceService price when valid; falls back to
-- entry.priceProposal when the live fetch has not completed or failed.
function ShopCopy.priceText(livePrice: number?, fallbackPrice: number?): string
	local live = finiteNumber(livePrice)
	if live ~= nil and live >= 0 then
		return "R$ " .. NumberFormat.commas(math.floor(live + 0.5))
	end
	local fb = finiteNumber(fallbackPrice)
	if fb ~= nil and fb >= 0 then
		return "R$ " .. NumberFormat.commas(math.floor(fb + 0.5))
	end
	return "---"
end

-- Short, honest, kid-friendly description for one shop card.
function ShopCopy.description(entry: any, ctx: OddsContext?): string
	if type(entry) ~= "table" then
		return ""
	end
	local key = if type(entry.key) == "string" then entry.key else ""
	if entry.kind == "pass" then
		local copy = PASS_DESCRIPTIONS[key]
		if copy then
			return copy
		end
	elseif entry.kind == "product" then
		local coinFx = findEffect(entry, "coinPack")
		if coinFx ~= nil then
			local baseIncome = if type(ctx) == "table" then nonNegNumber(ctx.baseIncomePerSec) else 0
			local coins = MonetizationRules.coinPackCoins(entry, baseIncome)
			local hours = formatHours(nonNegNumber(coinFx.incomeSeconds))
			local minCoins = NumberFormat.short(nonNegNumber(coinFx.minCoins))
			return `Gives {NumberFormat.short(coins)} coins now ({hours} of your base income, min {minCoins}).`
		end
		local copy = PRODUCT_DESCRIPTIONS[key]
		if copy then
			return copy
		end
	end
	return if type(entry.blurb) == "string" then entry.blurb else ""
end

-- Base and boosted luck values for a luck-granting entry using BoostRules.luck.
-- Returns (baseLuck, boostedLuck) or (nil, nil) when the entry does not change luck.
function ShopCopy.luckPreview(entry: any, ctx: OddsContext?): (number?, number?)
	if type(entry) ~= "table" then
		return nil, nil
	end
	local reactor = if type(ctx) == "table" then math.floor(nonNegNumber(ctx.reactorLevel)) else 0
	local totals: BoostRules.Totals = if type(ctx) == "table" and type(ctx.boostTotals) == "table"
		then ctx.boostTotals
		else {}
	local passTotal = if type(ctx) == "table" then nonNegNumber(ctx.passLuckTotal) else 0
	local groupMult = if type(ctx) == "table" then positiveMult(ctx.groupLuckMult) else 1
	local serverMult = if type(ctx) == "table" then positiveMult(ctx.serverLuckMult) else 1
	local potionMult = if type(ctx) == "table" then positiveMult(ctx.potionLuckMult) else 1
	local ownsPass = type(ctx) == "table" and ctx.ownsPass == true

	local passFx = findEffect(entry, "luck")
	if entry.kind == "pass" and passFx ~= nil then
		local amount = nonNegNumber(passFx.amount)
		local withoutTotal = if ownsPass then math.max(0, passTotal - amount) else passTotal
		local withTotal = withoutTotal + amount
		local baseExtra = (1 + withoutTotal) * serverMult * groupMult
		local boostedExtra = (1 + withTotal) * serverMult * groupMult
		local baseLuck = BoostRules.luck(reactor, totals, potionMult, baseExtra)
		local boostedLuck = BoostRules.luck(reactor, totals, potionMult, boostedExtra)
		return baseLuck, boostedLuck
	end

	local potionFx = findEffect(entry, "potion")
	if entry.kind == "product" and potionFx ~= nil and type(potionFx.id) == "string" then
		local def = Potions.byId[potionFx.id]
		if def and def.stat == "luck" then
			local extra = (1 + passTotal) * serverMult * groupMult
			local baseLuck = BoostRules.luck(reactor, totals, 1, extra)
			local boostedLuck = BoostRules.luck(reactor, totals, def.mult, extra)
			return baseLuck, boostedLuck
		end
	end

	local serverFx = findEffect(entry, "serverLuck")
	if entry.kind == "product" and serverFx ~= nil then
		local mult = positiveMult(serverFx.mult)
		local baseExtra = (1 + passTotal) * groupMult
		local boostedExtra = (1 + passTotal) * mult * groupMult
		local baseLuck = BoostRules.luck(reactor, totals, potionMult, baseExtra)
		local boostedLuck = BoostRules.luck(reactor, totals, potionMult, boostedExtra)
		return baseLuck, boostedLuck
	end

	return nil, nil
end

-- Honest base -> boosted odds line for entries with `showsOdds = true`, computed from
-- BoostRules and RiftRules. Returns nil for entries without `showsOdds`.
function ShopCopy.oddsLine(entry: any, ctx: OddsContext?): string?
	if type(entry) ~= "table" or entry.showsOdds ~= true then
		return nil
	end

	-- Modifier chance potion: base -> boosted modifier chance from BoostRules.modifierChance
	local potionFx = findEffect(entry, "potion")
	if entry.kind == "product" and potionFx ~= nil and type(potionFx.id) == "string" then
		local def = Potions.byId[potionFx.id]
		if def and def.stat == "modifierChance" then
			local infuser = if type(ctx) == "table" then math.floor(nonNegNumber(ctx.infuserLevel)) else 0
			local base = BoostRules.modifierChance(infuser, 1)
			local boosted = BoostRules.modifierChance(infuser, def.mult)
			return `Modifier odds: {formatPercent(base)} -> {formatPercent(boosted)} per catch`
		end
	end

	-- Luck items (passes, luck potions, Server Luck): base -> boosted Rift odds from RiftRules
	local baseLuck, boostedLuck = ShopCopy.luckPreview(entry, ctx)
	if baseLuck == nil or boostedLuck == nil then
		return nil
	end
	local firstRift = Rifts.list[1]
	local baseOdds = if firstRift
		then RiftRules.effectiveOdds(firstRift.odds, baseLuck, Rifts.MIN_ODDS)
		else math.huge
	local boostedOdds = if firstRift
		then RiftRules.effectiveOdds(firstRift.odds, boostedLuck, Rifts.MIN_ODDS)
		else math.huge
	local baseText = RiftOddsView.oneIn(baseOdds)
	local boostedText = RiftOddsView.oneIn(boostedOdds)
	local luckPart = `{formatMult(baseLuck)} -> {formatMult(boostedLuck)}`
	local capNote = if boostedLuck >= Balance.luck.cap then " (luck cap)" else ""
	return `Rift odds: {baseText} -> {boostedText} (Luck {luckPart}{capNote})`
end

-- Server Luck availability and countdown status, backed by MonetizationRules.serverLuckFull.
function ShopCopy.serverLuckStatus(entry: any, endsAt: any, now: any, mult: any): ServerLuckStatus
	local full = MonetizationRules.serverLuckFull(entry, endsAt, now)
	local ends = finiteNumber(endsAt) or 0
	local current = finiteNumber(now) or 0
	local secondsLeft = math.max(0, math.floor(ends - current))
	local active = secondsLeft > 0
	local m = positiveMult(mult)
	local reason: string? = nil
	if full then
		reason = if active
			then `Server Luck is full ({NumberFormat.duration(secondsLeft)} left)`
			else "Server Luck is full"
	end
	local statusLine: string? = nil
	if active then
		statusLine = `Active in this server: {formatMult(m)} luck ({NumberFormat.duration(secondsLeft)} left)`
	end
	return {
		full = full,
		active = active,
		secondsLeft = secondsLeft,
		reason = reason,
		statusLine = statusLine,
	}
end

function ShopCopy.emptyText(tabId: TabId): string
	if tabId == "passes" then
		return "No passes available right now."
	elseif tabId == "potions" then
		return "No potions or luck boosts available right now."
	end
	return "No coin packs available right now."
end

return ShopCopy
