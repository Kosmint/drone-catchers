--!strict
-- Unit tests for Shared/CodeRules (Stage 12 #614, run with lune).
-- Run from the repo root:  lune run scripts/tests/CodeRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CodeRules = mock.require(mock.Shared.CodeRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0

-- constants
do
	check(CodeRules.MAX_LEN == 20, "MAX_LEN is 20")
	check(CodeRules.FAIL_LIMIT == 5, "FAIL_LIMIT is 5")
	check(CodeRules.FAIL_WINDOW == 60, "FAIL_WINDOW is 60")
end

-- normalize
do
	check(CodeRules.normalize(" spring24 ") == "SPRING24", "trims spaces and uppercases")
	check(CodeRules.normalize("MixEd09") == "MIXED09", "mixed case alphanumeric")
	check(CodeRules.normalize("A") == "A", "single char allowed")
	check(CodeRules.normalize("12345678901234567890") == "12345678901234567890", "20 chars allowed")
	check(CodeRules.normalize("123456789012345678901") == nil, "21 chars rejected")
	check(CodeRules.normalize(" 12345678901234567890") == nil, "21 chars before trim rejected")
	check(CodeRules.normalize("SPRING-24") == nil, "hyphen rejected")
	check(CodeRules.normalize("SPRING_24") == nil, "underscore rejected")
	check(CodeRules.normalize("SPRING 24") == nil, "inner space rejected")
	check(CodeRules.normalize("CODE!") == nil, "symbol rejected")
	check(CodeRules.normalize("") == nil, "empty string rejected")
	check(CodeRules.normalize("   ") == nil, "whitespace-only rejected")
	check(CodeRules.normalize("\t \n") == nil, "tabs/newlines-only rejected")
	check(CodeRules.normalize(nil) == nil, "nil rejected")
	for _, junk in { 123, true, {}, nan, math.huge } :: { any } do
		check(CodeRules.normalize(junk) == nil, "non-string rejected: " .. tostring(junk))
	end
end

-- index
do
	local first = { code = " spring24 ", reward = { coins = 100 } }
	local second = { code = "SPRING24", reward = { coins = 999 } }
	local valid = { code = "Launch1", reward = { coins = 50 }, expires = 2000 }
	local byCode = CodeRules.index({
		{ code = "BAD-CODE", reward = { coins = 1 } },
		{ code = "", reward = { coins = 2 } },
		{ code = 123, reward = { coins = 3 } },
		"not-a-table",
		42,
		first,
		second,
		valid,
	})
	check(byCode["SPRING24"] == first, "first duplicate wins")
	check(byCode["LAUNCH1"] == valid, "valid entry indexed under normalized key")
	check(byCode["BAD-CODE"] == nil, "bad code skipped")
	check(byCode[""] == nil, "empty code skipped")
	local count = 0
	for _ in byCode do
		count += 1
	end
	check(count == 2, "only valid unique entries indexed")

	local emptyNil = CodeRules.index(nil)
	check(type(emptyNil) == "table" and next(emptyNil) == nil, "nil list -> empty table")
	for _, junk in { 123, "str", true, nan } :: { any } do
		local empty = CodeRules.index(junk)
		check(type(empty) == "table" and next(empty) == nil, "junk list -> empty: " .. tostring(junk))
	end
end

-- status
do
	local permanent = { code = "forever1", reward = { coins = 100 } }
	local timed = { code = "timed2", reward = { coins = 200 }, expires = 1000 }
	local byCode = CodeRules.index({ permanent, timed })

	-- 1. bad
	local s1, e1 = CodeRules.status(byCode, {}, "BAD-CODE", 500)
	check(s1 == "bad" and e1 == nil, "bad input -> bad")
	local s1b, e1b = CodeRules.status(nil, nil, "", 500)
	check(s1b == "bad" and e1b == nil, "bad wins even when byCode is nil")

	-- 2. unknown
	local s2, e2 = CodeRules.status(byCode, {}, "MISSING", 500)
	check(s2 == "unknown" and e2 == nil, "missing code -> unknown")
	local s2b, e2b = CodeRules.status("not-a-table", {}, "FOREVER1", 500)
	check(s2b == "unknown" and e2b == nil, "non-table byCode -> unknown")

	-- 3. expired (including expired + already used -> expired)
	local s3, e3 = CodeRules.status(byCode, {}, "timed2", 1000)
	check(s3 == "expired" and e3 == nil, "now == expires -> expired")
	local s3b, e3b = CodeRules.status(byCode, {}, "timed2", 1500)
	check(s3b == "expired" and e3b == nil, "now > expires -> expired")
	local s3c, e3c = CodeRules.status(byCode, { TIMED2 = 900 }, "timed2", 1000)
	check(s3c == "expired" and e3c == nil, "expired wins over used")

	-- 4. used
	local s4, e4 = CodeRules.status(byCode, { TIMED2 = 500 }, " timed2 ", 999)
	check(s4 == "used" and e4 == nil, "already redeemed -> used")
	local s4b, e4b = CodeRules.status(byCode, { FOREVER1 = false }, "forever1", 500)
	check(s4b == "used" and e4b == nil, "non-nil redeemed value (false) -> used")

	-- 5. ok
	local s5, e5 = CodeRules.status(byCode, {}, " timed2 ", 999)
	check(s5 == "ok" and e5 == timed, "valid unexpired code -> ok with entry")
	local s5b, e5b = CodeRules.status(byCode, {}, "forever1", 500)
	check(s5b == "ok" and e5b == permanent, "code without expires -> ok with entry")
	local s5c, e5c = CodeRules.status(byCode, "not-a-table", "forever1", 500)
	check(s5c == "ok" and e5c == permanent, "non-table redeemed counts as empty")

	-- junk now: fail closed for expiring codes, still ok for non-expiring codes
	local stExpNil, entExpNil = CodeRules.status(byCode, {}, "timed2", nil)
	check(stExpNil == "expired" and entExpNil == nil, "nil now fails closed on expiring")
	local stPermNil, entPermNil = CodeRules.status(byCode, {}, "forever1", nil)
	check(stPermNil == "ok" and entPermNil == permanent, "nil now ok on non-expiring")
	for _, junkNow in { nan, math.huge, -math.huge, "now", {} } :: { any } do
		local stExp, entExp = CodeRules.status(byCode, {}, "timed2", junkNow)
		check(stExp == "expired" and entExp == nil, "junk now expires timed: " .. tostring(junkNow))
		local stPerm, entPerm = CodeRules.status(byCode, {}, "forever1", junkNow)
		check(stPerm == "ok" and entPerm == permanent, "junk now ok permanent: " .. tostring(junkNow))
	end
end

-- failTracker
do
	local tracker = CodeRules.failTracker()
	local A, B = 101, 202

	check(not tracker:blocked(A, 100), "fresh player not blocked")

	-- 4 failures: not blocked
	tracker:note(A, 100)
	tracker:note(A, 110)
	tracker:note(A, 120)
	tracker:note(A, 130)
	check(not tracker:blocked(A, 130), "4 failures not blocked")

	-- 5th failure: blocked
	tracker:note(A, 140)
	check(tracker:blocked(A, 140), "5 failures blocked")
	check(tracker:blocked(A, 159.9), "still blocked just before FAIL_WINDOW")
	check(not tracker:blocked(B, 140), "other player unaffected")

	-- oldest failure (100) falls out at 100 + 60 = 160 -> only 4 left -> unblocked
	check(not tracker:blocked(A, 160), "blocked clears after FAIL_WINDOW")

	-- adding 1 more at 160 brings count back to 5 (110, 120, 130, 140, 160)
	tracker:note(A, 160)
	check(tracker:blocked(A, 160), "5th active failure blocks again")

	-- forget clears it without touching other players
	tracker:note(B, 160)
	tracker:forget(A)
	check(not tracker:blocked(A, 160), "forget clears block")
	check(tracker.fails[A] == nil, "forget removes player entry")
	check(tracker.fails[B] ~= nil, "forget leaves other players")

	-- memory bound: at most FAIL_LIMIT timestamps stored
	for i = 1, 20 do
		tracker:note(B, 200 + i)
	end
	check(tracker:blocked(B, 220), "still blocked after 20 failures")
	check(tracker.fails[B] ~= nil and #tracker.fails[B] == CodeRules.FAIL_LIMIT, "bounded to FAIL_LIMIT")
	-- oldest kept should be 216 (216..220), so still blocked at 275, clears at 276
	check(tracker:blocked(B, 275), "keeps newest FAIL_LIMIT timestamps")
	check(not tracker:blocked(B, 276), "clears once newest FAIL_LIMIT window expires")

	-- negative userId (Studio test player) works
	for i = 1, 5 do
		tracker:note(-1, 300 + i)
	end
	check(tracker:blocked(-1, 305), "negative userId supported")
	tracker:forget(-1)
	check(not tracker:blocked(-1, 305), "forget works for negative userId")

	-- junk userId / now never error
	local function checkJunk(label: string, junk: any)
		local okNote = pcall(function()
			tracker:note(junk, 500)
			tracker:note(A, junk)
		end)
		check(okNote, "note ignores junk: " .. label)

		local okBlocked, res1 = pcall(function()
			return tracker:blocked(junk, 500)
		end)
		local okBlocked2, res2 = pcall(function()
			return tracker:blocked(A, junk)
		end)
		check(okBlocked and res1 == false, "blocked(junk, now) -> false: " .. label)
		check(okBlocked2 and res2 == false, "blocked(userId, junk) -> false: " .. label)

		local okForget = pcall(function()
			tracker:forget(junk)
		end)
		check(okForget, "forget ignores junk: " .. label)
	end
	checkJunk("nil", nil)
	for _, junk in { nan, math.huge, -math.huge, "user", {}, true } :: { any } do
		checkJunk(tostring(junk), junk)
	end
end

print(string.format("CodeRules: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
