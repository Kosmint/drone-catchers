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
--   cosmeticsFromAttrs(attrs)             -> { [string]: boolean }  (from Player attributes Pass_<key>)
--   coinPackCoins(entry, baseIncomePerSec)-> number  (floor(max(minCoins, baseIncomePerSec * incomeSeconds)))
--   serverLuckFull(entry, endsAt, now)    -> boolean (endsAt - now > maxSeconds - seconds)
--   serverLuckMult(mult, endsAt, now)     -> number  (mult while endsAt > now, else 1)
--   extendServerLuck(entry, endsAt, now)  -> (newEndsAt, clamped)
--   pruneJournal(journal, now, keepDays, keepMin) -> dropped count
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

-- Same as `cosmetics`, but from a Player's attributes (`Player:GetAttributes()`): the server sets
-- Pass_<key> = true for every owned pass, so any client can tell which cosmetics a player shows.
function MonetizationRules.cosmeticsFromAttrs(attrs: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	if type(attrs) ~= "table" then
		return out
	end
	local prefix = Monetization.ATTR.passPrefix
	for _, entry in Monetization.list do
		if entry.kind == "pass" and attrs[prefix .. entry.key] == true then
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

-- Server side of Instant Recharge (#647 review): may a PAID recharge be applied to a live run? Only the
-- per-run limit. "Only when the battery is empty" is the offer rule the client UI enforces
-- (rechargeOffer): the server's battery estimate uses the slowest drain and lags the client's bar, so
-- checking it here would turn most honest purchases into the fallback. Worst case of trusting the
-- UI: a modified client pays 25 R for a refill a little early.
function MonetizationRules.rechargeAllowed(entry: any, rechargesThisRun: any): boolean
	if type(entry) ~= "table" or entry.kind ~= "product" or findEffect(entry, "recharge") == nil then
		return false
	end
	local perRunMax = finiteNumber(entry.perRunMax)
	local used = finiteNumber(rechargesThisRun)
	if perRunMax == nil or perRunMax < 1 or used == nil or used < 0 then
		return false
	end
	return used < perRunMax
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

-- Server Luck multiplier at `now` from the published attributes: `mult` while `endsAt > now`, else 1.
-- Junk (nil, NaN, below 1) counts as 1, so a bad attribute never lowers or inflates luck.
function MonetizationRules.serverLuckMult(mult: any, endsAt: any, now: any): number
	local m = finiteNumber(mult)
	local ends = finiteNumber(endsAt)
	local current = finiteNumber(now)
	if m == nil or ends == nil or current == nil or m < 1 or ends <= current then
		return 1
	end
	return m
end

-- New Server Luck end time after one purchase: max(endsAt, now) + seconds, never more than
-- maxSeconds past now (the server can't refuse after payment, so it clamps). Returns
-- (newEndsAt, clamped). Bad arguments -> (endsAt or 0, false) so nothing extends.
function MonetizationRules.extendServerLuck(entry: any, endsAt: any, now: any): (number, boolean)
	local current = finiteNumber(now)
	local ends = finiteNumber(endsAt) or 0
	local fx = findEffect(entry, "serverLuck")
	local seconds = if fx then finiteNumber(fx.seconds) else nil
	local maxSeconds = if fx then finiteNumber(fx.maxSeconds) else nil
	if current == nil or seconds == nil or maxSeconds == nil or seconds <= 0 or maxSeconds <= 0 then
		return ends, false
	end
	local want = math.max(ends, current) + seconds
	local limit = current + maxSeconds
	if want > limit then
		return limit, true
	end
	return want, false
end

-- Receipt journal pruning (plan §4d): drop entries older than `keepDays`, but only while more than
-- `keepMin` entries remain (the oldest go first). Mutates `journal`, returns how many were dropped.
-- Entries whose value is not a finite number are treated as the oldest.
function MonetizationRules.pruneJournal(journal: any, now: any, keepDays: any, keepMin: any): number
	local current = finiteNumber(now)
	local days = finiteNumber(keepDays)
	local minKeep = finiteNumber(keepMin)
	if type(journal) ~= "table" or current == nil or days == nil or minKeep == nil then
		return 0
	end
	local cutoff = current - days * 86400
	local old: { { id: any, at: number } } = {}
	local total = 0
	for id, at in journal do
		total += 1
		local t = finiteNumber(at)
		if t == nil or t < cutoff then
			table.insert(old, { id = id, at = t or -math.huge })
		end
	end
	table.sort(old, function(a, b)
		return a.at < b.at
	end)
	local dropped = 0
	for _, e in old do
		if total - dropped <= minKeep then
			break
		end
		journal[e.id] = nil
		dropped += 1
	end
	return dropped
end

return MonetizationRules
