--!strict
-- EconomyService (Stage 5 contract): selling creatures at the Market, and (helper Issues) online
-- income ticks, offline earnings on join and storage overflow.
--
-- Remote (contract, done here):
--   SellCreatures(uids: { string }) -> { ok, coins?, sold?, reason? }
--     Sells owned creatures at EconomyRules.sellPrice with the High Demand board of the current
--     rotation slot (server clock). Every uid is checked: string, owned, listed once; at most
--     Market.maxPerSale. All-or-nothing: one bad uid rejects the whole sale. Sold creatures also
--     leave the habitat. Refused during a run (sell at the base). An equipped companion can't be
--     sold (#229): unequip it first. Reasons: "bad", "no_data", "too_many", "not_owned", "busy",
--     "equipped", "in_habitat" (a creature placed in the Aquarium can't be sold, #422),
--     "not_on_plot" (character is not on its own plot, #278).
--
-- API for other services (contract):
--   EconomyService.sellValue(player, uid) -> number?   price the server would pay right now
--   EconomyService.board() -> { DemandEntry }          the current High Demand board
--   EconomyService.autoSell(player, uids) -> number    sells without the remote's checks (storage
--                                                       overflow, Base.overflow = "autoSell")
--   EconomyService.enforceStorage(player) -> number    storage overflow (#176): sells the
--                                                       lowest-value creatures beyond the cap
--
-- Income (#176):
--   * online: every Base.incomeTickSeconds each loaded player earns
--     EconomyRules.incomePerSecond x elapsed; the fraction carries over per player, so small
--     incomes still add up; whole coins only (DataService.addCoins)
--   * offline: once per load, EconomyRules.offlineEarnings(now - lastOnline) is paid and the client
--     gets "OfflineEarnings"(coins, seconds, capSeconds) for the Welcome back card. lastOnline is moved to now
--     right away, so nothing in this session can pay the same time twice.
--
-- Aquarium boosts (Stage 6 #208, Shared/BoostRules), read live from the saved habitat:
--   income x incomeMult, every sale (remote and auto-sell) x sellMult, offline cap via
--   offlineCapSeconds. The placed list is trimmed to the slot count first (same rule as
--   CreatureService), so a longer saved list never pays extra.
-- Companions (#229): their bonus adds into the same totals under the same caps
--   (CreatureService.totals / BoostRules.totalsWith). Auto-sell and storage overflow skip
--   equipped companions. Overflow never picks a creature placed in the Aquarium (if only those are
--   over the cap nothing is sold); autoSell drops placed uids (#422) and
--   trade-locked ones (#306) too.
--
-- Pure helpers (scripts/tests/EconomyService.spec.luau): EconomyService.accrue, .overflowPick.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Market = require(Shared.Config.Market)
local Base = require(Shared.Config.Base)
local EconomyRules = require(Shared.EconomyRules)
local BoostRules = require(Shared.BoostRules)
local ExpansionRules = require(Shared.ExpansionRules)
local Expansions = require(Shared.Config.Expansions)
local PotionRules = require(Shared.PotionRules)
local ResearchRules = require(Shared.ResearchRules)
local NumberFormat = require(Shared.Util.NumberFormat)
local EvolutionRules = require(Shared.EvolutionRules)
local BreweryRules = require(Shared.BreweryRules)
local DataService = require(script.Parent.DataService)
local CreatureService = require(script.Parent.CreatureService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local TradeLocks = require(script.Parent.TradeLocks)
local BaseService = require(script.Parent.BaseService)
local ProgressEvents = require(script.Parent.ProgressEvents)
local MonetizationRules = require(Shared.MonetizationRules)

local EconomyService = {}

type SellResult = { ok: boolean, coins: number?, sold: number?, reason: string? }
export type OverflowEntry = { uid: string, price: number, placed: boolean, caughtAt: number }

-- online income state per loaded player
local lastTick: { [Player]: number } = {} -- os.clock() of the last income payment
local carry: { [Player]: number } = {} -- fraction of a coin not paid yet (0 <= carry < 1)
local offlineDone: { [Player]: boolean } = {} -- offline earnings handled for this session

----------------------------------------------------------------------------
-- pure helpers
----------------------------------------------------------------------------
local function finite(n: number): boolean
	return n == n and math.abs(n) ~= math.huge
end

-- Income for `seconds` at `perSecond`, plus the fraction carried from earlier ticks.
-- Returns (whole coins to pay now, new carry in [0, 1)).
function EconomyService.accrue(prevCarry: number, perSecond: number, seconds: number): (number, number)
	local c = if finite(prevCarry) and prevCarry > 0 then prevCarry else 0
	if not finite(perSecond) or perSecond <= 0 or not finite(seconds) or seconds <= 0 then
		return 0, c
	end
	local total = c + perSecond * seconds
	local whole = math.floor(total)
	return whole, math.clamp(total - whole, 0, 1)
end

-- Which creatures storage overflow sells: the `extra` cheapest. Creatures in the aquarium are
-- never picked (B5): if only they are over the cap, nothing is sold. Ties: the newest catch,
-- then uid (so the pick is always the same).
function EconomyService.overflowPick(entries: { OverflowEntry }, extra: number): { string }
	local list: { OverflowEntry } = {}
	for _, e in entries do
		if not e.placed then
			table.insert(list, e)
		end
	end
	table.sort(list, function(a, b)
		if a.price ~= b.price then
			return a.price < b.price
		end
		if a.caughtAt ~= b.caughtAt then
			return a.caughtAt > b.caughtAt
		end
		return a.uid < b.uid
	end)
	local out: { string } = {}
	for i = 1, math.min(math.max(0, math.floor(extra)), #list) do
		out[i] = list[i].uid
	end
	return out
end

----------------------------------------------------------------------------
-- aquarium boosts (same rule as CreatureService.totals; computed from the profile so this
-- works on DataService.Loaded too)
----------------------------------------------------------------------------
local function slotsOf(data: any): number
	return ExpansionRules.slotsFor(data) -- habitat.slots + base expansion bonus (#270)
end

local function placedOf(data: any): { string }
	return BoostRules.validPlaced(data.creatures, data.habitat and data.habitat.placed, slotsOf(data))
end

local function equippedSet(data: any): { [string]: boolean }
	local set: { [string]: boolean } = {}
	for _, uid in EconomyRules.equippedOf(data) do
		set[uid] = true
	end
	return set
end

-- aquarium boosts + companion bonuses, capped (same as CreatureService.totals)
local function boostsOf(data: any, excluded: { [string]: boolean }?): BoostRules.Totals
	return EconomyRules.boostTotals(data, excluded)
end

-- Coin potion (Stage 7): x coins on income and sales while it runs (strongest, never stacked)
local function coinMult(data: any): number
	return EconomyRules.coinMult(data, os.time())
end

-- aquarium (sold uids removed) x research x Coin potion, capped; shared with the Market preview
local function sellMultOf(data: any, excluded: { [string]: boolean }?): number
	return EconomyRules.sellMultFor(data, excluded, os.time())
end

local function offlineCapOf(data: any): number
	return BoostRules.offlineCapSeconds(boostsOf(data))
		+ ResearchRules.offlineCapAdd(ResearchRules.effects(data))
		+ ExpansionRules.offlineCapBonus(data) -- Sky Garden +1 h (#430)
end

function EconomyService.board(): { EconomyRules.DemandEntry }
	return EconomyRules.demandBoard(EconomyRules.slotAt(workspace:GetServerTimeNow()))
end

function EconomyService.sellValue(player: Player, uid: string): number?
	local data = DataService.get(player)
	local owned = data and data.creatures[uid]
	if not owned then
		return nil
	end
	return EconomyRules.sellPrice(
		owned,
		EconomyService.board(),
		sellMultOf(data, { [uid] = true }),
		MonetizationRules.coinMult(data)
	)
end

-- Removes the creatures and pays for them. Caller has validated the uids. Equipped companions
-- are never sold (skipped here as a last guard; the remote rejects them first).
-- Returns the coins paid and how many sold creatures got a High Demand bonus.
local function sell(player: Player, data: any, uids: { string }): (number, number)
	local board = EconomyService.board()
	local leaving: { [string]: boolean } = {}
	for _, uid in uids do
		leaving[uid] = true
	end
	-- the sold creatures don't count toward their own sell bonus (#288); read before they leave
	local sellMult = sellMultOf(data, leaving)
	local equipped = equippedSet(data)
	local total = 0
	local essence = 0 -- Potion Brewery currency: rarity only, so fancy creatures can't be farmed
	local removed: { [string]: boolean } = {}
	local demandCount = 0
	for _, uid in uids do
		local owned = data.creatures[uid]
		if owned and not equipped[uid] and owned.origin ~= "robux" then -- Robux pets are never sold (#634)
			total += EconomyRules.sellPrice(owned, board, sellMult, MonetizationRules.coinMult(data))
			if EconomyRules.demandBonus(owned, board) > 0 then
				demandCount += 1
			end
			essence += BreweryRules.essenceForCreature(owned.id)
			data.creatures[uid] = nil
			removed[uid] = true
		end
	end
	-- sold creatures leave the habitat too
	local placed = data.habitat and data.habitat.placed
	local habitatChanged = false
	if placed then
		for i = #placed, 1, -1 do
			if removed[placed[i]] then
				table.remove(placed, i)
				habitatChanged = true
			end
		end
	end
	DataService.changed(player, "creatures")
	if habitatChanged then
		DataService.changed(player, "habitat")
	end
	CreatureService.refreshCompanions(player)
	if total > 0 then
		DataService.addCoins(player, total)
	end
	if essence > 0 then
		data.essence = BreweryRules.essenceOf(data) + essence
		DataService.changed(player, "essence")
	end
	return total, demandCount
end

function EconomyService.autoSell(player: Player, uids: { string }): number
	local data = DataService.get(player)
	if not data then
		return 0
	end
	local placed: { [string]: boolean } = {}
	for _, uid in placedOf(data) do
		placed[uid] = true
	end
	local filtered: { string } = {}
	for _, uid in uids do
		-- never a placed creature (#422) or one offered in an open trade / gift (#306)
		local owned = data.creatures[uid]
		if
			not placed[uid]
			and not TradeLocks.isLocked(player, uid)
			and not (type(owned) == "table" and owned.origin == "robux")
		then
			table.insert(filtered, uid)
		end
	end
	return (sell(player, data, filtered))
end

----------------------------------------------------------------------------
-- storage overflow
----------------------------------------------------------------------------
function EconomyService.enforceStorage(player: Player): number
	local data = DataService.get(player)
	if not data then
		return 0
	end
	local extra = EconomyRules.creatureCount(data.creatures) - EconomyRules.storageCap(data)
	if extra <= 0 then
		return 0
	end
	-- #430 fail safe: a Sky Garden owner's kept storage is not worked out yet (ExpansionService
	-- settles it on load); sell nothing rather than sell what the old +25 storage covered
	local base = (data :: any).base
	if
		ExpansionRules.owned(data, Expansions.keptStorageId)
		and type(base) == "table"
		and base.skyGardenStorageKept == nil
	then
		return 0
	end
	local inHabitat: { [string]: boolean } = {}
	for _, uid in placedOf(data) do
		inHabitat[uid] = true
	end
	local board = EconomyService.board()
	local sellMult = sellMultOf(data)
	local equipped = equippedSet(data)
	local entries: { OverflowEntry } = {}
	local evolvingSet = EvolutionRules.evolvingUidSet(data)
	for uid, owned in data.creatures do
		if equipped[uid] then
			continue -- equipped companions are never auto-sold
		end
		if TradeLocks.isLocked(player, uid) then
			continue -- offered in an open trade / gift (#306)
		end
		if (owned :: any).origin == "robux" then
			continue -- Robux pets are never auto-sold (#634)
		end
		local caughtAt = (owned :: any).caughtAt
		if evolvingSet[uid] then
			continue -- never auto-sell a creature that is evolving
		end
		table.insert(entries, {
			uid = uid,
			price = EconomyRules.sellPrice(owned, board, sellMult, MonetizationRules.coinMult(data)),
			placed = inHabitat[uid] == true,
			caughtAt = if type(caughtAt) == "number" then caughtAt else 0,
		})
	end
	local uids = EconomyService.overflowPick(entries, extra)
	if #uids == 0 then
		return 0 -- only aquarium creatures are over the cap: the player keeps them
	end
	local coins = sell(player, data, uids)
	if player.Parent then
		Net.fire(
			player,
			"Notify",
			string.format(
				"Storage full: %d creature%s sold for %s coins",
				#uids,
				if #uids == 1 then "" else "s",
				NumberFormat.commas(coins)
			)
		)
	end
	return #uids
end

----------------------------------------------------------------------------
-- income
----------------------------------------------------------------------------
-- offline = true: the potion is not counted (its clock may have run out while away) unless
-- `potionMult` gives the time-weighted Coin potion factor. The x4 cap covers the whole product.
local function boostedIncomeOf(data: any, offline: boolean?, potionMult: number?): number
	local base = EconomyRules.incomePerSecond(data.creatures, placedOf(data))
	return base
		* EconomyRules.capBoost(
			BoostRules.incomeMult(boostsOf(data))
				* ResearchRules.incomeMult(ResearchRules.effects(data))
				* (if offline then (potionMult or 1) else coinMult(data))
		)
end

-- Coins per second with the paid 2x Coins / VIP multiplier on top of the capped boosts (#620).
local function incomeOf(data: any, offline: boolean?, potionMult: number?): number
	return boostedIncomeOf(data, offline, potionMult) * MonetizationRules.coinMult(data)
end

-- Online income/s for one-off coin grants (coin packs, codes): the placed creatures with the
-- aquarium and research boosts after capBoost, WITHOUT coinMult, timed potions or events, so a
-- pass owner or a fresh Coin potion can't double a grant.
function EconomyService.baseIncomePerSecond(player: Player): number
	local data: any = DataService.get(player)
	if not data then
		return 0
	end
	local base = EconomyRules.incomePerSecond(data.creatures, placedOf(data))
	local rate = base
		* EconomyRules.capBoost(
			BoostRules.incomeMult(boostsOf(data)) * ResearchRules.incomeMult(ResearchRules.effects(data))
		)
	return if finite(rate) and rate > 0 then rate else 0
end

local incomeFailed: { [Player]: boolean } = {} -- players already warned about

local function payIncome(player: Player, now: number)
	local prev = lastTick[player]
	local data = DataService.get(player)
	if not prev or not data then
		return
	end
	lastTick[player] = now
	-- a stalled server never pays more than a few ticks at once
	local elapsed = math.clamp(now - prev, 0, Base.incomeTickSeconds * 3)
	local whole, rest = EconomyService.accrue(carry[player] or 0, incomeOf(data), elapsed)
	carry[player] = rest
	if whole > 0 then
		DataService.addCoins(player, whole)
	end
end

-- Once per load: pay what the creatures earned while the player was away.
local function onLoaded(player: Player, data: any)
	if offlineDone[player] then
		return
	end
	offlineDone[player] = true
	lastTick[player] = os.clock()
	carry[player] = 0
	local now = os.time()
	local last = data.lastOnline
	data.lastOnline = now
	if type(last) ~= "number" or last <= 0 then
		return -- new player: nothing to pay
	end
	local seconds = math.max(0, now - last) -- clock skew between servers never goes negative
	local cap = offlineCapOf(data)
	-- Coin potion: x mult only while its clock ran (from the last visit until endsAt), read
	-- before the Loaded prune drops it (PotionService defers its prune for this)
	local counted = math.min(seconds, cap)
	local mult, endsAt = PotionRules.timedBoost(data.potions, "coin", last)
	local potionMult = 1
	if endsAt and counted > 0 then
		local boosted = math.clamp(math.min(endsAt, now) - last, 0, counted)
		potionMult = 1 + (mult - 1) * boosted / counted
	end
	local rate = incomeOf(data, true, potionMult)
	local coins = EconomyRules.offlineEarnings(seconds, rate, cap)
	if coins <= 0 then
		return
	end
	if DataService.addCoins(player, coins) and player.Parent then
		-- a RemoteEvent queues until the client connects its listener, so the card is never missed
		Net.fire(player, "OfflineEarnings", coins, seconds, cap)
	end
end

local function onSellCreatures(player: Player, uids: unknown): SellResult
	if type(uids) ~= "table" then
		return { ok = false, reason = "bad" }
	end
	local list = uids :: { any }
	local n = #list
	if n == 0 then
		return { ok = false, reason = "bad" }
	end
	if n > Market.maxPerSale then
		return { ok = false, reason = "too_many" }
	end
	-- only an array of strings: no holes, no extra keys
	local count = 0
	for _ in list do
		count += 1
	end
	if count ~= n then
		return { ok = false, reason = "bad" }
	end
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "busy" }
	end
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" } -- #278: stations work at home only
	end
	local equipped = equippedSet(data)
	local inHabitat: { [string]: boolean } = {}
	for _, placedUid in placedOf(data) do
		inHabitat[placedUid] = true
	end
	local seen: { [string]: boolean } = {}
	local clean: { string } = {}
	local evolving = EvolutionRules.evolvingUidSet(data) -- a creature in the Evolution Lab can't be sold
	for i = 1, n do
		local uid = list[i]
		if type(uid) ~= "string" or #uid > 64 or seen[uid] then
			return { ok = false, reason = "bad" }
		end
		if not data.creatures[uid] then
			return { ok = false, reason = "not_owned" }
		end
		if evolving[uid] then
			return { ok = false, reason = "evolving" }
		end
		if equipped[uid] then
			return { ok = false, reason = "equipped" }
		end
		if (data.creatures[uid] :: any).origin == "robux" then
			return { ok = false, reason = "robux" } -- Robux pets are never sold (#634)
		end
		if TradeLocks.isLocked(player, uid) then
			return { ok = false, reason = TradeLocks.REASON }
		end
		if inHabitat[uid] then
			return { ok = false, reason = "in_habitat" } -- aquarium creatures are protected like buddies
		end
		seen[uid] = true
		table.insert(clean, uid)
	end
	local coins, demandCount = sell(player, data, clean)
	ProgressEvents.fire(
		player,
		"sell",
		#clean,
		{ count = #clean, highDemand = demandCount > 0, demandCount = demandCount, coins = coins }
	)
	return { ok = true, coins = coins, sold = #clean }
end

function EconomyService.init()
	Net.on("SellCreatures", onSellCreatures)
	DataService.Loaded:Connect(onLoaded)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastTick[player] = nil
		carry[player] = nil
		offlineDone[player] = nil
		incomeFailed[player] = nil
	end)
	-- players whose profile loaded before this service connected
	for _, player in Players:GetPlayers() do
		local data = DataService.get(player)
		if data then
			onLoaded(player, data)
		end
	end
end

-- One income tick for everyone. Each player is isolated: a throw for one profile is logged and
-- skipped, never ends the loop for the rest of the server (audit M1, #276).
function EconomyService.tick(now: number)
	for player in lastTick do
		local ok, err = pcall(function(): any
			payIncome(player, now)
			return nil
		end)
		if not ok then
			if not incomeFailed[player] then
				incomeFailed[player] = true
				warn(`[EconomyService] income failed for {player.Name}: {err}`)
			end
		else
			incomeFailed[player] = nil
		end
	end
end

function EconomyService.start()
	while true do
		task.wait(Base.incomeTickSeconds)
		EconomyService.tick(os.clock())
	end
end

return EconomyService
