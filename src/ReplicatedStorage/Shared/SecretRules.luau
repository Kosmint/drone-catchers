--!strict
-- SecretRules (Stage 11 #593): pure rules for the Secret creatures in Config/Secrets. No Roblox
-- services. The server asks `eligible` when a flight reaches a zone, then rolls once per flight.
-- Covered by scripts/tests/SecretRules.spec.luau (run with lune).
--
--   eligible(chapter, zoneId, activeEventIds) -> secret id or nil
--   effectiveOdds(odds, luck)                 -> "1 in N" after luck (luck capped at MAX_LUCK, N >= 1)
--   roll(secretId, luck, rng)                 -> boolean (junk input or a bad / throwing rng -> false)

local Shared = script.Parent
local Secrets = require(Shared.Config.Secrets)

local SecretRules = {}

-- A finite number, or nil for junk (nil, NaN, ±inf, non-numbers).
local function finiteNumber(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
		return n
	end
	return nil
end

-- The chapter's secret id when `zoneId` is its zone and its sky event is in `activeEventIds`.
function SecretRules.eligible(chapter: number, zoneId: string, activeEventIds: { string }): string?
	if type(activeEventIds) ~= "table" or type(zoneId) ~= "string" then
		return nil
	end
	local secret = Secrets.byChapter[chapter]
	if not secret or secret.zone ~= zoneId then
		return nil
	end
	for _, id in activeEventIds do
		if id == secret.event then
			return secret.id
		end
	end
	return nil
end

-- "1 in N" after luck. Luck below 1 or junk counts as 1, above MAX_LUCK counts as MAX_LUCK.
-- Junk odds never roll (math.huge); the result is never below 1.
function SecretRules.effectiveOdds(odds: number, luck: number?): number
	local o = finiteNumber(odds)
	if o == nil or o <= 0 then
		return math.huge
	end
	local l = math.clamp(finiteNumber(luck) or 1, 1, Secrets.MAX_LUCK)
	return math.max(o / l, 1)
end

-- One roll for a secret: true when rng() < 1 / effectiveOdds. Unknown or nil id, a non-function
-- rng, an rng that throws, or an rng value outside [0, 1) gives false.
function SecretRules.roll(secretId: string?, luck: number?, rng: () -> number): boolean
	if type(secretId) ~= "string" or type(rng) ~= "function" then
		return false
	end
	local secret = Secrets.byId[secretId]
	if not secret then
		return false
	end
	local ok, value = pcall(rng)
	local r = if ok then finiteNumber(value) else nil
	if r == nil or r < 0 or r >= 1 then
		return false
	end
	return r < 1 / SecretRules.effectiveOdds(secret.odds, luck)
end

return SecretRules
