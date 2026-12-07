--!strict
-- MonetizationRules (Stage 12, plan/01_ARCHITECTURE.md §4d): pure pass & product math shared by
-- server services and client UI. Requires only Config/Monetization (no cycles, no Roblox services).
-- Covered by scripts/tests/MonetizationRules.spec.luau.
--
--   owns(data, key)                       -> boolean
--   passTotal(data, effectKind, entries?) -> number
--   luckMult(data)                        -> number  (1 + passTotal(luck))
--   coinMult(data)                        -> number  (1 + passTotal(coins))
--   launchCooldownMult(data, entries?)    -> number  (max(0.25, 1 - passTotal(launchCooldown)))
--   cosmetics(data)                       -> { [string]: boolean }
--   coinPackCoins(entry, baseIncomePerSec)-> number  (floor(max(minCoins, baseIncomePerSec * incomeSeconds)))
--   serverLuckFull(entry, endsAt, now)    -> boolean (endsAt - now > maxSeconds - seconds)
--   rechargeOffer(entry, batteryFraction, rechargesThisRun) -> boolean (Instant Recharge offer rule)
--   visibleFor(entry, paidRandomRestricted, studioLayout?)  -> boolean (shop / service visibility)

local Shared = script.Parent
local Monetization = require(Shared.Config.Monetization)

local MonetizationRules = {}

local LAUNCH_COOLDOWN_FLOOR = 0.25

local function finiteNumber(v: any): number?
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return nil
end

local function passesMap(data: any): { [string]: any }?
	if type(data) ~= "table" then
		return nil
	end
	local passes = data.passes
	if type(passes) ~= "table" then
		return nil
	end
	return passes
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

-- True only when `key` is a pass in Config/Monetization and `data.passes[key]` is a finite number.
function MonetizationRules.owns(data: any, key: any): boolean
	if type(key) ~= "string" then
		return false
	end
	local entry = Monetization.byKey[key]
	if not entry or entry.kind ~= "pass" then
		return false
	end
	local passes = passesMap(data)
	if not passes then
		return false
	end
	return finiteNumber(passes[key]) ~= nil
end

-- Sum of `amount` over owned passes' effects of `effectKind`. Counts only pass entries from
-- `entries` (default Config/Monetization.list); unknown keys and non-number values are ignored.
function MonetizationRules.passTotal(data: any, effectKind: any, entries: { any }?): number
	if type(effectKind) ~= "string" then
		return 0
	end
	local passes = passesMap(data)
	if not passes then
		return 0
	end
	local list: { any } = Monetization.list :: any
	if type(entries) == "table" then
		list = entries
	end
	local total = 0
	for _, entry in list do
		if type(entry) == "table" and entry.kind == "pass" then
			local key = entry.key
			if type(key) == "string" and finiteNumber(passes[key]) ~= nil and type(entry.effects) == "table" then
				for _, fx in entry.effects do
					if type(fx) == "table" and fx.kind == effectKind then
						local amount = finiteNumber(fx.amount)
						if amount ~= nil then
							total += amount
						end
					end
				end
			end
		end
	end
	return total
end

function MonetizationRules.luckMult(data: any): number
	return 1 + MonetizationRules.passTotal(data, "luck")
end

function MonetizationRules.coinMult(data: any): number
	return 1 + MonetizationRules.passTotal(data, "coins")
end

function MonetizationRules.launchCooldownMult(data: any, entries: { any }?): number
	return math.max(LAUNCH_COOLDOWN_FLOOR, 1 - MonetizationRules.passTotal(data, "launchCooldown", entries))
end

-- Cosmetic keys from owned passes' `cosmetic` effects (ids declared in Config/Monetization.COSMETICS).
function MonetizationRules.cosmetics(data: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local passes = passesMap(data)
	if not passes then
		return out
	end
	for _, entry in Monetization.list do
		if entry.kind == "pass" and finiteNumber(passes[entry.key]) ~= nil then
			for _, fx in entry.effects do
				local id = fx.id
				if fx.kind == "cosmetic" and type(id) == "string" and Monetization.COSMETICS[id] ~= nil then
					out[id] = true
				end
			end
		end
	end
	return out
end

-- Coins granted by a `coinPack` product entry: floor(max(minCoins, baseIncomePerSec * incomeSeconds)).
-- Junk income (nil, NaN, +/-inf, negative) counts as 0, yielding `minCoins`.
function MonetizationRules.coinPackCoins(entry: any, baseIncomePerSec: any): number
	if type(entry) ~= "table" or entry.kind ~= "product" then
		return 0
	end
	local fx = findEffect(entry, "coinPack")
	if not fx then
		return 0
	end
	local minCoins = finiteNumber(fx.minCoins)
	local incomeSeconds = finiteNumber(fx.incomeSeconds)
	if minCoins == nil or incomeSeconds == nil or minCoins < 0 or incomeSeconds < 0 then
		return 0
	end
	local rawRate = finiteNumber(baseIncomePerSec)
	local rate = if rawRate ~= nil and rawRate > 0 then rawRate else 0
	local scaled = finiteNumber(rate * incomeSeconds) or 0
	return math.floor(math.max(minCoins, scaled))
end

-- True when buying Server Luck now would clip against maxSeconds (endsAt - now > maxSeconds - seconds).
function MonetizationRules.serverLuckFull(entry: any, endsAt: any, now: any): boolean
	if type(entry) ~= "table" or entry.kind ~= "product" then
		return false
	end
	local fx = findEffect(entry, "serverLuck")
	if not fx then
		return false
	end
	local seconds = finiteNumber(fx.seconds)
	local maxSeconds = finiteNumber(fx.maxSeconds)
	local ends = finiteNumber(endsAt)
	local current = finiteNumber(now)
	if seconds == nil or maxSeconds == nil or seconds <= 0 or maxSeconds <= 0 or ends == nil or current == nil then
		return false
	end
	return ends - current > maxSeconds - seconds
end

-- Instant Recharge offer (#609): only when the battery is empty (fraction == 0) and fewer than
-- entry.perRunMax recharges were bought this flight. Never opens a prompt by itself (autoPrompt = false).
-- Bad arguments (non-product, missing rule fields, NaN, negative, out of range) -> false.
function MonetizationRules.rechargeOffer(entry: any, batteryFraction: any, rechargesThisRun: any): boolean
	if type(entry) ~= "table" or entry.kind ~= "product" or findEffect(entry, "recharge") == nil then
		return false
	end
	local perRunMax = finiteNumber(entry.perRunMax)
	if perRunMax == nil or perRunMax < 1 or entry.onlyWhenBatteryEmpty ~= true then
		return false
	end
	local battery = finiteNumber(batteryFraction)
	local used = finiteNumber(rechargesThisRun)
	if battery == nil or used == nil or battery < 0 or battery > 1 or used < 0 then
		return false
	end
	return battery == 0 and used < perRunMax
end

-- Whether the shop / MonetizationService may show or sell `entry`. False when it is not on sale, has
-- Roblox id 0 (unless `studioLayout` is true, to lay out the shop before ids exist), or is random /
-- hideWhenRestricted while `paidRandomRestricted ~= false` (nil counts as restricted: fail closed).
function MonetizationRules.visibleFor(entry: any, paidRandomRestricted: boolean?, studioLayout: boolean?): boolean
	if type(entry) ~= "table" or entry.onSale ~= true then
		return false
	end
	local id = finiteNumber(entry.id)
	if id == nil or (id == 0 and studioLayout ~= true) then
		return false
	end
	if (entry.random == true or entry.hideWhenRestricted == true) and paidRandomRestricted ~= false then
		return false
	end
	return true
end

return MonetizationRules
