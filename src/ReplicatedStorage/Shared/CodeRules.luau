--!strict
-- CodeRules (Stage 12 #614): pure redeem-code normalization, lookup, status checks and
-- per-player fail rate-limiting. No Roblox services, no Config requires, no real code list.
-- Covered by scripts/tests/CodeRules.spec.luau (run with lune).
--
--   CodeRules.MAX_LEN = 20
--   CodeRules.FAIL_LIMIT = 5
--   CodeRules.FAIL_WINDOW = 60
--   normalize(raw)                              -> string?
--   index(list)                                 -> { [string]: Entry }
--   status(byCode, redeemed, raw, now)          -> (string, Entry?)
--   failTracker()                               -> FailTracker

export type Entry = {
	code: string,
	reward: any,
	expires: number?,
}

export type FailTracker = {
	fails: { [number]: { number } },
	note: (self: FailTracker, userId: any, now: any) -> (),
	blocked: (self: FailTracker, userId: any, now: any) -> boolean,
	forget: (self: FailTracker, userId: any) -> (),
}

local CodeRules = {}

CodeRules.MAX_LEN = 20
CodeRules.FAIL_LIMIT = 5
CodeRules.FAIL_WINDOW = 60

-- A finite number, or nil for junk (nil, NaN, +/-inf, non-numbers).
local function finiteNumber(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
		return n
	end
	return nil
end

-- Normalizes a raw code input: string of at most MAX_LEN chars before trimming,
-- trimmed of outer whitespace, uppercased, non-empty, and A-Z0-9 only.
function CodeRules.normalize(raw: any): string?
	if type(raw) ~= "string" then
		return nil
	end
	if #raw > CodeRules.MAX_LEN then
		return nil
	end
	local trimmed = string.match(raw, "^%s*(.-)%s*$")
	if trimmed == nil or trimmed == "" then
		return nil
	end
	local upper = string.upper(trimmed)
	if string.match(upper, "[^A-Z0-9]") ~= nil then
		return nil
	end
	return upper
end

-- Builds a lookup table from a list of entries, keyed by normalize(entry.code).
-- Skips entries whose code doesn't normalize; first duplicate wins.
function CodeRules.index(list: any): { [string]: Entry }
	local byCode: { [string]: Entry } = {}
	if type(list) ~= "table" then
		return byCode
	end
	for i = 1, #list do
		local entry = list[i]
		if type(entry) == "table" then
			local key = CodeRules.normalize(entry.code)
			if key ~= nil and byCode[key] == nil then
				byCode[key] = entry :: Entry
			end
		end
	end
	return byCode
end

-- Checks a redeem attempt in order: "bad", "unknown", "expired", "used", "ok".
-- If `now` is junk, an entry with finite `expires` fails closed as "expired",
-- while an entry without `expires` can still be "ok".
function CodeRules.status(byCode: any, redeemed: any, raw: any, now: any): (string, Entry?)
	local code = CodeRules.normalize(raw)
	if code == nil then
		return "bad", nil
	end
	if type(byCode) ~= "table" then
		return "unknown", nil
	end
	local entry = byCode[code]
	if type(entry) ~= "table" then
		return "unknown", nil
	end
	local exp = finiteNumber(entry.expires)
	if exp ~= nil then
		local t = finiteNumber(now)
		if t == nil or t >= exp then
			return "expired", nil
		end
	end
	if type(redeemed) == "table" and redeemed[code] ~= nil then
		return "used", nil
	end
	return "ok", entry :: Entry
end

local function pruneList(list: { number }, now: number)
	local write = 1
	for i = 1, #list do
		if now - list[i] < CodeRules.FAIL_WINDOW then
			list[write] = list[i]
			write += 1
		end
	end
	for i = write, #list do
		list[i] = nil
	end
end

local function note(self: FailTracker, userId: any, now: any)
	local uid = finiteNumber(userId)
	local t = finiteNumber(now)
	if uid == nil or t == nil then
		return
	end
	local list = self.fails[uid]
	if list == nil then
		list = {}
		self.fails[uid] = list
	else
		pruneList(list, t)
	end
	local items = list :: { number }
	table.insert(items, t)
	while #items > CodeRules.FAIL_LIMIT do
		local minIdx = 1
		for i = 2, #items do
			if items[i] < items[minIdx] then
				minIdx = i
			end
		end
		table.remove(items, minIdx)
	end
end

local function blocked(self: FailTracker, userId: any, now: any): boolean
	local uid = finiteNumber(userId)
	local t = finiteNumber(now)
	if uid == nil or t == nil then
		return false
	end
	local list = self.fails[uid]
	if list == nil then
		return false
	end
	pruneList(list, t)
	if #list == 0 then
		self.fails[uid] = nil
		return false
	end
	return #list >= CodeRules.FAIL_LIMIT
end

local function forget(self: FailTracker, userId: any)
	local uid = finiteNumber(userId)
	if uid == nil then
		return
	end
	self.fails[uid] = nil
end

-- Creates a per-player failed-attempt tracker bounded to FAIL_LIMIT timestamps per player.
function CodeRules.failTracker(): FailTracker
	return {
		fails = {},
		note = note,
		blocked = blocked,
		forget = forget,
	}
end

return CodeRules
