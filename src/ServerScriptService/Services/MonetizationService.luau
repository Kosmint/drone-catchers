--!strict
-- MonetizationService (Stage 12, plan/01_ARCHITECTURE.md §4d): the ONLY code that grants anything
-- paid. No remote grants or changes anything here; the client only prompts MarketplaceService.
--
--   * gamepass ownership: sticky data.passes[key] (never removed), Pass_<key> Player attributes,
--     PromptGamePassPurchaseFinished (server event) and a check on join, both confirmed with
--     GetPassOwnershipAsync(...).Owned: a FREE TRIAL is Active but not Owned and is never recorded
--     (free trials stay off on our passes; Config/Monetization header)
--   * ProcessReceipt (set once, here): idempotent, steps 1-9 of §4d (per-player lock, journal,
--     grant then record with no yield, saveNow before PurchaseGranted). Never refuses after payment:
--     a hidden / odd purchase is granted and logged.
--   * grants per effect kind: potion, coinPack (non-earning coins), pet, skin, serverLuck, recharge
--   * Server Luck: server state + ReplicatedStorage attributes + ServerLuckStarted banner
--   * PolicyService: Player attribute PaidRandomRestricted, fail closed
--   * receipt journal pruning on load
--
-- Entries with id 0 are "not on sale": they are never looked up, prompted or granted, and
-- MarketplaceService is never called with 0.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Monetization = require(Shared.Config.Monetization)
local Creatures = require(Shared.Config.Creatures)
local Potions = require(Shared.Config.Potions)
local Skins = require(Shared.Config.Skins)
local MonetizationRules = require(Shared.MonetizationRules)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local PotionService = require(script.Parent.PotionService)
local SkinRules = require(Shared.SkinRules)

local MonetizationService = {}

local ATTR = Monetization.ATTR
local RETRY_WAITS = { 2, 4, 8 } -- seconds between ownership / policy retries
local LOCK_WAIT_SECONDS = 30
local DATA_WAIT_SECONDS = 30
local MAX_PURCHASE_ID_LENGTH = 200

-- Instant Recharge paid for a run that can no longer take it (run over, recalled or the per-run limit
-- reached: a race or a modified client). The receipt is never lost: the buyer gets one Coin Pack
-- instead (lead decision on #647: worth more than the 25 R paid, and not a random item).
local RECHARGE_FALLBACK_KEY = "CoinPackSmall"

local DECISION = Enum.ProductPurchaseDecision

-- Server Luck is server state, not profile data
local serverLuck = { mult = 1, endsAt = 0 }
local locks: { [number]: boolean } = {} -- per-UserId receipt lock

-- Studio-only QA: make the next N saveNow calls of a receipt fail (gate test "failed save")
local failSaves = 0

local function log(msg: string)
	warn("[MonetizationService] " .. msg)
end

local function saveNow(player: Player): boolean
	if RunService:IsStudio() and failSaves > 0 then
		failSaves -= 1
		return false
	end
	return DataService.saveNow(player)
end

----------------------------------------------------------------------------
-- gamepass ownership (sticky)
----------------------------------------------------------------------------
-- Records a confirmed pass once. Never removes anything. In memory only: the caller decides when
-- to save.
local function recordPass(player: Player, data: any, entry: Monetization.Entry)
	if type(data.passes) ~= "table" then
		data.passes = {}
	end
	if type(data.passes[entry.key]) ~= "number" then
		data.passes[entry.key] = os.time()
		DataService.changed(player, "passes")
	end
	player:SetAttribute(ATTR.passPrefix .. entry.key, true)
	-- a pass can change the companion slots (PetSlot): re-clean and push at once (lazy require: no cycle)
	local ok, err = pcall(function()
		local creatureService = script.Parent:FindFirstChild("CreatureService")
		if creatureService and creatureService:IsA("ModuleScript") then
			local refresh = (require(creatureService) :: any).refreshCompanions
			if type(refresh) == "function" then
				refresh(player)
			end
		end
	end)
	if not ok then
		warn("[MonetizationService] companion refresh failed:", err)
	end
end

local function grantPass(player: Player, entry: Monetization.Entry)
	local data = DataService.waitFor(player, DATA_WAIT_SECONDS)
	if not data then
		return
	end
	local had = type((data :: any).passes) == "table" and type((data :: any).passes[entry.key]) == "number"
	recordPass(player, data, entry)
	if not had then
		task.spawn(saveNow, player) -- keep the new pass even if the server dies soon
	end
end

local function checkOwnership(player: Player, entry: Monetization.Entry): boolean
	if entry.id == 0 then
		return false -- never call MarketplaceService with id 0
	end
	for attempt = 1, #RETRY_WAITS + 1 do
		-- Owned = bought; Active alone = a free trial (never recorded: the record is permanent)
		local ok, ownership = pcall(function()
			return MarketplaceService:GetPassOwnershipAsync(player, entry.id)
		end)
		if ok then
			return type(ownership) == "table" and (ownership :: any).Owned == true
		end
		local wait = RETRY_WAITS[attempt]
		if wait == nil or not player.Parent then
			break
		end
		task.wait(wait)
		if not player.Parent then
			break
		end
	end
	return false -- a failed or "no" check changes nothing (sticky)
end

local function onLoaded(player: Player, data: any)
	-- passes already in the profile: show them to other players, and prune the journal
	if type(data.passes) ~= "table" then
		data.passes = {}
	end
	for _, entry in Monetization.list do
		if entry.kind == "pass" and type(data.passes[entry.key]) == "number" then
			player:SetAttribute(ATTR.passPrefix .. entry.key, true)
		end
	end
	local purchases = data.purchases
	if type(purchases) == "table" and type(purchases.processedReceiptIds) == "table" then
		MonetizationRules.pruneJournal(
			purchases.processedReceiptIds,
			os.time(),
			Monetization.receiptsKeepDays,
			Monetization.receiptsKeepMin
		)
	end
	-- passes owned on the website / another server (yields: runs in its own thread)
	task.spawn(function()
		for _, entry in Monetization.list do
			if entry.kind == "pass" and entry.id ~= 0 and player.Parent then
				if type(data.passes[entry.key]) ~= "number" and checkOwnership(player, entry) then
					if DataService.get(player) == data then
						recordPass(player, data, entry)
					end
				end
			end
		end
	end)
end

local function onGamePassFinished(player: Player, passId: number, wasPurchased: boolean)
	-- fired by the engine on the server: trustworthy (a client's copy never is)
	if wasPurchased ~= true or type(passId) ~= "number" then
		return
	end
	local entry = Monetization.passById[passId]
	if not entry then
		return
	end
	-- wasPurchased is also true when a free trial starts: record only a confirmed purchase
	task.spawn(function()
		if checkOwnership(player, entry) then
			grantPass(player, entry)
		elseif player.Parent then
			log(`{player.Name}: pass {entry.key} prompt finished but not Owned (free trial?): not recorded`)
		end
	end)
end

----------------------------------------------------------------------------
-- PolicyService: paid random items (fail closed)
----------------------------------------------------------------------------
local function checkPolicy(player: Player)
	local restricted = true -- stays true when the call fails
	for attempt = 1, #RETRY_WAITS + 1 do
		local ok, info = pcall(function()
			return PolicyService:GetPolicyInfoForPlayerAsync(player)
		end)
		if ok and type(info) == "table" then
			restricted = (info :: any).ArePaidRandomItemsRestricted ~= false
			break
		end
		local wait = RETRY_WAITS[attempt]
		if wait == nil or not player.Parent then
			break
		end
		task.wait(wait)
		if not player.Parent then
			return
		end
	end
	if player.Parent then
		player:SetAttribute(ATTR.randomRestricted, restricted)
	end
end

----------------------------------------------------------------------------
-- Server Luck
----------------------------------------------------------------------------
local function publishServerLuck()
	local active = serverLuck.endsAt > os.time()
	ReplicatedStorage:SetAttribute(ATTR.serverLuckMult, if active then serverLuck.mult else 1)
	ReplicatedStorage:SetAttribute(ATTR.serverLuckEndsAt, if active then serverLuck.endsAt else 0)
end

local function startServerLuck(player: Player, entry: Monetization.Entry, fx: Monetization.Effect): (() -> ())?
	local now = os.time()
	local newEnds, clamped = MonetizationRules.extendServerLuck(entry, serverLuck.endsAt, now)
	if clamped then
		log(`Server Luck bought by {player.Name} was clamped to the {fx.maxSeconds} s ceiling (paid in full)`)
	end
	-- one Server Luck product today; a second one with another multiplier keeps the higher one
	local active = serverLuck.endsAt > now
	serverLuck.mult = if active then math.max(serverLuck.mult, fx.mult or 1) else (fx.mult or 1)
	serverLuck.endsAt = newEnds
	publishServerLuck()
	local ends = newEnds
	task.delay(math.max(0, ends - now) + 1, function()
		if serverLuck.endsAt == ends then
			publishServerLuck() -- expired: back to 1 / 0
		end
	end)
	if entry.announce == true then
		-- returned, not fired: the caller fires it after the receipt is recorded
		local payload = {
			name = player.DisplayName,
			mult = serverLuck.mult,
			seconds = fx.seconds or 0,
			endsAt = serverLuck.endsAt,
		}
		return function()
			Net.fireAll("ServerLuckStarted", payload)
		end
	end
	return nil
end

----------------------------------------------------------------------------
-- grants per effect kind
----------------------------------------------------------------------------
-- Step 6: can every effect of this product be applied? false = nothing is recorded.
local function canApply(entry: Monetization.Entry): boolean
	if #entry.effects == 0 then
		return false
	end
	for _, fx in entry.effects do
		local kind = fx.kind
		if kind == "potion" then
			if type(fx.id) ~= "string" or Potions.byId[fx.id] == nil or type(fx.count) ~= "number" or fx.count < 1 then
				return false
			end
		elseif kind == "coinPack" then
			-- the amount is worked out at grant time; the config must be sound
			if MonetizationRules.coinPackCoins(entry, 0) <= 0 then
				return false
			end
		elseif kind == "pet" then
			if type(fx.id) ~= "string" or Creatures.byId[fx.id] == nil then
				return false
			end
		elseif kind == "skin" then
			local skin = if type(fx.id) == "string" then Skins.byId[fx.id] else nil
			if skin == nil or skin.source.kind ~= "robux" then
				return false
			end
		elseif kind == "serverLuck" then
			if type(fx.mult) ~= "number" or fx.mult < 1 or type(fx.seconds) ~= "number" or fx.seconds <= 0 then
				return false
			end
		elseif kind == "recharge" then
			-- always accepted: a run that can't take it gets the fallback (never lost)
			continue
		else
			return false -- a pass effect on a product, or an unknown kind
		end
	end
	return true
end

-- Step 7 (no yield): apply every effect in memory. Only called after canApply. Returns announcements
-- to fire AFTER the receipt is recorded (an error there must not leave a granted, unrecorded receipt).
local function applyEffects(player: Player, data: any, entry: Monetization.Entry): { () -> () }
	local after: { () -> () } = {}
	local petEquipped: boolean? = nil
	local coinsGranted: number? = nil
	for _, fx in entry.effects do
		local kind = fx.kind
		if kind == "potion" then
			if not PotionService.give(player, fx.id :: string, fx.count :: number) then
				error("potion grant failed: " .. tostring(fx.id))
			end
		elseif kind == "coinPack" then
			local coins = MonetizationRules.coinPackCoins(entry, EconomyService.baseIncomePerSecond(player))
			if not DataService.addPurchasedCoins(player, coins) then
				error("coin pack grant failed")
			end
			coinsGranted = coins
		elseif kind == "pet" then
			local uid = HttpService:GenerateGUID(false)
			data.creatures[uid] = {
				id = fx.id,
				stage = 1,
				caughtAt = os.time(),
				modifiers = {},
				size = "Normal",
				origin = "robux",
			}
			DataService.changed(player, "creatures")
			-- best effort (#769): a free buddy slot takes it; a failure or full slots never stop the grant
			local equippedOk, equippedNow = pcall(function(): boolean
				local cs = script.Parent:FindFirstChild("CreatureService")
				if cs == nil or not cs:IsA("ModuleScript") then
					return false
				end
				return (require(cs) :: any).tryEquipInMemory(player, data, uid) == true
			end)
			petEquipped = equippedOk and equippedNow == true
			if not equippedOk then
				warn("[MonetizationService] pet auto-equip failed:", equippedNow)
			end
			if petEquipped then
				table.insert(after, function()
					local cs = script.Parent:FindFirstChild("CreatureService")
					if cs ~= nil and cs:IsA("ModuleScript") then
						(require(cs) :: any).refreshCompanions(player)
					end
				end)
			end
		elseif kind == "skin" then
			-- SkinRules directly on the profile we hold (not SkinService.grant, which can't tell "no
			-- data yet" from a permanent refusal): any refusal errors -> NotProcessedYet, never lost
			local ok, why = SkinRules.grant(data.skins, fx.id, "robux")
			if not ok then
				error("skin grant failed: " .. tostring(why))
			end
			if why == "owned" then
				log(`{player.Name} bought skin {tostring(fx.id)} already owned: nothing new (support)`)
			end
			DataService.changed(player, "skins")
		elseif kind == "serverLuck" then
			local announce = startServerLuck(player, entry, fx)
			if announce then
				table.insert(after, announce)
			end
		elseif kind == "recharge" then
			local applied, why = ExpeditionService.applyRecharge(player, entry)
			if not applied then
				log(`Instant Recharge for {player.Name} could not apply ({why}): granting a Coin Pack instead`)
				local pack = Monetization.byKey[RECHARGE_FALLBACK_KEY]
				local coins = if pack
					then MonetizationRules.coinPackCoins(pack, EconomyService.baseIncomePerSecond(player))
					else 0
				if coins <= 0 or not DataService.addPurchasedCoins(player, coins) then
					error("recharge fallback grant failed")
				end
				coinsGranted = coins
			end
		end
	end
	-- tell the buyer, after the receipt is recorded (a retried receipt never gets here)
	table.insert(after, function()
		Net.fire(player, "PurchaseGranted", { key = entry.key, equipped = petEquipped, coins = coinsGranted })
	end)
	return after
end

----------------------------------------------------------------------------
-- ProcessReceipt
----------------------------------------------------------------------------
-- Steps 4-8, with the per-player lock already held.
local function processLocked(
	player: Player,
	entry: Monetization.Entry,
	purchaseId: string
): Enum.ProductPurchaseDecision
	-- 4: fetch the profile again: the player may have left while we waited for the lock
	local data: any = DataService.get(player)
	if not data then
		return DECISION.NotProcessedYet
	end
	if type(data.purchases) ~= "table" then
		data.purchases = { processedReceiptIds = {} }
	end
	if type(data.purchases.processedReceiptIds) ~= "table" then
		data.purchases.processedReceiptIds = {}
	end
	local journal: { [string]: number } = data.purchases.processedReceiptIds

	-- 5: already granted (a duplicate, or a grant whose save failed earlier): only confirm the save
	if journal[purchaseId] ~= nil then
		return if saveNow(player) then DECISION.PurchaseGranted else DECISION.NotProcessedYet
	end

	-- 6: can it be applied?
	if not canApply(entry) then
		log(`product {entry.key} cannot be applied; receipt {purchaseId} left for a retry`)
		return DECISION.NotProcessedYet
	end

	-- a hidden / not-on-sale item bought anyway (modified client): granted, never refused, logged
	local restricted = player:GetAttribute(ATTR.randomRestricted)
	if not MonetizationRules.visibleFor(entry, if type(restricted) == "boolean" then restricted else nil) then
		log(`{player.Name} bought {entry.key} while it was hidden for them: granted anyway (receipt {purchaseId})`)
	end

	-- 7: grant, then record, with no yield in between; announcements only after the record
	local after = applyEffects(player, data, entry)
	journal[purchaseId] = os.time()
	for _, fn in after do
		local ok, err = pcall(fn :: () -> any)
		if not ok then
			log("announcement failed: " .. tostring(err))
		end
	end

	-- 8: PurchaseGranted only when the save landed
	return if saveNow(player) then DECISION.PurchaseGranted else DECISION.NotProcessedYet
end

local function processInner(info: any): Enum.ProductPurchaseDecision
	if type(info) ~= "table" then
		return DECISION.NotProcessedYet
	end
	local userId, productId, purchaseId = info.PlayerId, info.ProductId, info.PurchaseId
	if type(userId) ~= "number" or type(productId) ~= "number" then
		return DECISION.NotProcessedYet
	end
	if type(purchaseId) ~= "string" or #purchaseId == 0 or #purchaseId > MAX_PURCHASE_ID_LENGTH then
		log("receipt without a usable PurchaseId")
		return DECISION.NotProcessedYet
	end
	-- 1: only products we know (a later config fix still grants it)
	local entry = Monetization.productById[productId]
	if not entry or entry.kind ~= "product" then
		log(`unknown product {productId}: receipt {purchaseId} left for a retry`)
		return DECISION.NotProcessedYet
	end
	-- 2: the player must be in this server (Roblox retries when they join)
	local player = Players:GetPlayerByUserId(userId)
	if not player then
		return DECISION.NotProcessedYet
	end
	-- 3: the profile
	if not DataService.waitFor(player, DATA_WAIT_SECONDS) then
		return DECISION.NotProcessedYet
	end
	-- 4: one receipt at a time per player
	local waited = 0
	while locks[userId] do
		if waited >= LOCK_WAIT_SECONDS then
			return DECISION.NotProcessedYet
		end
		task.wait(0.1)
		waited += 0.1
	end
	locks[userId] = true
	local ok, result = pcall(processLocked, player, entry, purchaseId)
	locks[userId] = nil -- released on every path
	if not ok then
		error(result, 0)
	end
	return result
end

-- 9: any error -> NotProcessedYet
function MonetizationService.processReceipt(info: any): Enum.ProductPurchaseDecision
	local ok, result = pcall(processInner, info)
	if not ok then
		warn("[MonetizationService] ProcessReceipt failed: " .. tostring(result))
		return DECISION.NotProcessedYet
	end
	return result :: Enum.ProductPurchaseDecision
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
-- Studio QA hooks (nil on live servers): force a failed save for the gate tests.
if RunService:IsStudio() then
	(MonetizationService :: any).Internal = {
		failNextSaves = function(n: number)
			failSaves = math.max(0, math.floor(n))
		end,
	}
end

-- Studio-only QA commands (never registered on a live server): Studio refuses scripted clicks on the
-- purchase prompt, so the gate tests drive the real ProcessReceipt / pass paths from here.
--   receipt "<productKey> [purchaseId]"  -> ProcessReceipt with a fake receipt (same id = a retry)
--   pass "<passKey>"                     -> record the pass as if GetPassOwnershipAsync said Owned
--   pass clear                            -> forget the Studio profile's passes (`reset` keeps them), for
--                                            new-player tests; passes the account really owns come back
--                                            on the next join
--   failsaves <n>                         -> the next n receipt saves fail (NotProcessedYet path)
local function registerStudioCommands()
	if not RunService:IsStudio() then
		return
	end
	local DebugService = require(script.Parent.DebugService) :: any
	DebugService.commands.receipt = function(player: Player, arg: any): string
		local key, purchaseId = string.match(tostring(arg or ""), "^(%w+)%s*(%S*)$")
		local entry = key and Monetization.byKey[key]
		if not entry or entry.kind ~= "product" or entry.id == 0 then
			return 'usage: receipt "<productKey> [purchaseId]" (a product with a real id)'
		end
		local id = if purchaseId and purchaseId ~= "" then purchaseId else HttpService:GenerateGUID(false)
		local decision = MonetizationService.processReceipt({
			PlayerId = player.UserId,
			ProductId = entry.id,
			PurchaseId = id,
			CurrencySpent = entry.priceProposal,
		})
		return `receipt {key} {id}: {decision.Name}`
	end
	DebugService.commands.pass = function(player: Player, arg: any): string
		if arg == "clear" then
			local data: any = DataService.get(player)
			if not data then
				return "no data"
			end
			data.passes = {}
			for _, e in Monetization.list do
				if e.kind == "pass" then
					player:SetAttribute(ATTR.passPrefix .. e.key, nil)
				end
			end
			DataService.changed(player, "passes")
			return "passes cleared (Studio QA)"
		end
		local entry = Monetization.byKey[tostring(arg or "")]
		if not entry or entry.kind ~= "pass" then
			return "usage: pass <passKey | clear>"
		end
		grantPass(player, entry)
		return `pass {entry.key} recorded (Studio QA)`
	end
	DebugService.commands.failsaves = function(_player: Player, arg: any): string
		local n = tonumber(arg)
		if not n or n < 0 or n ~= n then
			return "usage: failsaves <n>"
		end
		failSaves = math.floor(n)
		return `next {failSaves} receipt save(s) fail`
	end
end

function MonetizationService.init()
	-- the only place ProcessReceipt is set
	MarketplaceService.ProcessReceipt = MonetizationService.processReceipt
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(onGamePassFinished)
	DataService.Loaded:Connect(onLoaded)
	publishServerLuck()
	registerStudioCommands()

	local function watch(player: Player)
		task.spawn(checkPolicy, player)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
		local data = DataService.get(player)
		if data then
			onLoaded(player, data)
		end
	end
end

return MonetizationService
