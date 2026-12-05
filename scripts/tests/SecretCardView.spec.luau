--!strict
-- Unit tests for Shared/SecretCardView (Stage 11 #594, run with lune).
-- Run from the repo root:  lune run scripts/tests/SecretCardView.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local SecretCardView = mock.require(mock.Shared.SecretCardView)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function makeSeqRng(values: { number }): () -> number
	local idx = 0
	return function(): number
		idx += 1
		if idx > #values then
			idx = 1
		end
		return values[idx]
	end
end

local function isGlyph(ch: string): boolean
	return string.find(SecretCardView.GLYPHS, ch, 1, true) ~= nil
end

local function countDiffs(a: string, b: string): number
	local n = 0
	for i = 1, math.max(#a, #b) do
		if string.sub(a, i, i) ~= string.sub(b, i, i) then
			n += 1
		end
	end
	return n
end

-- constants
do
	check(SecretCardView.RARITY == "Secret", "rarity constant is Secret")
	check(SecretCardView.BASE_NAME == "???", "base name is ???")
	check(SecretCardView.CHIP_TEXT == "???", "chip text is ???")
	check(SecretCardView.GLYPHS == "#%&@?!", "glyphs match spec")
	check(SecretCardView.HINT_TEXT == "Some say it only appears under special skies...", "hint text matches spec")
	check(SecretCardView.BAR_COUNT >= 2 and SecretCardView.BAR_COUNT <= 3, "bar count is 2-3")
	check(SecretCardView.BAR_INTERVAL > 0 and SecretCardView.BAR_INTERVAL <= 0.25, "bar interval ~0.15 s")
	check(SecretCardView.NAME_INTERVAL > 0 and SecretCardView.NAME_INTERVAL <= 0.3, "name interval ~0.2 s")
	check(SecretCardView.NAME_SHIFT_PX == 2, "name shift is 2 px")
end

-- isHidden: true only for uncaught Secret creatures
do
	local secret = { id = "SkyGhost", rarity = "Secret" }
	local common = { id = "CloudPuff", rarity = "Common" }
	local legendary = { id = "Skyhorn", rarity = "Legendary" }
	local nullRift = { id = "TheUnmade", rarity = "Null" }

	check(SecretCardView.isHidden(secret, false) == true, "uncaught Secret is hidden")
	check(SecretCardView.isHidden(secret, true) == false, "caught Secret is not hidden")
	check(SecretCardView.isHidden(common, false) == false, "uncaught Common is not hidden")
	check(SecretCardView.isHidden(common, true) == false, "caught Common is not hidden")
	check(SecretCardView.isHidden(legendary, false) == false, "uncaught Legendary is not hidden")
	check(SecretCardView.isHidden(nullRift, false) == false, "uncaught Null is not hidden")
	check(SecretCardView.isHidden({ rarity = "secret" }, false) == false, "rarity match is case-sensitive")
	check(SecretCardView.isHidden(nil, false) == false, "nil creature is not hidden")
	check(SecretCardView.isHidden("Secret" :: any, false) == false, "non-table creature is not hidden")
	check(SecretCardView.isHidden({}, false) == false, "missing rarity is not hidden")
end

-- glitchName: swaps 1 or 2 chars with glyphs from GLYPHS
do
	-- 1-swap branch (first rng < 0.5)
	local one = SecretCardView.glitchName("???", makeSeqRng({ 0.1, 0.0, 0.0 }))
	check(#one == 3, "1-swap preserves length")
	check(countDiffs("???", one) == 1, "1-swap changes exactly 1 char: " .. one)
	check(isGlyph(string.sub(one, 1, 1)), "swapped char is from GLYPHS")
	check(string.sub(one, 2, 3) == "??", "unchanged chars stay ?")

	-- 2-swap branch (first rng >= 0.5)
	local two = SecretCardView.glitchName("???", makeSeqRng({ 0.8, 0.0, 0.2, 0.0, 0.6 }))
	check(#two == 3, "2-swap preserves length")
	check(countDiffs("???", two) == 2, "2-swap changes exactly 2 distinct chars: " .. two)
	for i = 1, 3 do
		local ch = string.sub(two, i, i)
		if ch ~= "?" then
			check(isGlyph(ch), "2-swap char " .. i .. " is from GLYPHS")
		end
	end

	-- Deterministic output for same rng sequence
	local detA = SecretCardView.glitchName("???", makeSeqRng({ 0.7, 0.4, 0.3, 0.9, 0.1 }))
	local detB = SecretCardView.glitchName("???", makeSeqRng({ 0.7, 0.4, 0.3, 0.9, 0.1 }))
	check(detA == detB, "glitchName is deterministic for a deterministic rng")

	-- Over many deterministic samples, both 1-swap and 2-swap occur and every swap uses GLYPHS
	local seen1, seen2 = false, false
	local state = 1337
	local function lcg(): number
		state = (state * 1103515245 + 12345) % 2147483648
		return state / 2147483648
	end
	for i = 1, 100 do
		local out = SecretCardView.glitchName("???", lcg)
		local diffs = countDiffs("???", out)
		check(#out == 3, "sample " .. i .. " keeps length 3")
		check(diffs == 1 or diffs == 2, "sample " .. i .. " swaps 1-2 chars (got " .. diffs .. ")")
		if diffs == 1 then
			seen1 = true
		elseif diffs == 2 then
			seen2 = true
		end
		for j = 1, 3 do
			local ch = string.sub(out, j, j)
			if ch ~= "?" then
				check(isGlyph(ch), "sample " .. i .. " pos " .. j .. " is a valid glyph")
			end
		end
	end
	check(seen1 and seen2, "both 1-char and 2-char swaps occur")
end

-- glitchName: edge cases & junk inputs
do
	check(SecretCardView.glitchName("", makeSeqRng({ 0.5 })) == "", "empty string returns empty")
	local single = SecretCardView.glitchName("?", makeSeqRng({ 0.9, 0.0, 0.0 }))
	check(#single == 1 and single ~= "?" and isGlyph(single), "1-char string swaps its single char")
	check(SecretCardView.glitchName(nil :: any, makeSeqRng({ 0.5 })) == "", "nil base returns empty")

	local nan = 0 / 0
	local badRngOut = SecretCardView.glitchName("???", makeSeqRng({ nan, -5, math.huge, 2.5 }))
	check(#badRngOut == 3 and countDiffs("???", badRngOut) >= 1, "bad rng outputs are clamped safely")
end

-- glitchOffset: within +/- NAME_SHIFT_PX and non-zero
do
	local state = 42
	local function lcg(): number
		state = (state * 1103515245 + 12345) % 2147483648
		return state / 2147483648
	end
	for i = 1, 60 do
		local dx, dy = SecretCardView.glitchOffset(lcg)
		check(math.abs(dx) <= 2 and math.abs(dy) <= 2, "offset " .. i .. " within +/-2 px")
		check(dx == math.floor(dx) and dy == math.floor(dy), "offset " .. i .. " is integer px")
		check(dx ~= 0 or dy ~= 0, "offset " .. i .. " is non-zero")
	end
	-- Forced center (0.5 -> 0, 0.5 -> 0) still produces non-zero shift
	local dx0, dy0 = SecretCardView.glitchOffset(makeSeqRng({ 0.5, 0.5, 0.2 }))
	check(dx0 ~= 0 or dy0 ~= 0, "center roll falls back to non-zero shift")
	check(math.abs(dx0) <= 2 and math.abs(dy0) <= 2, "fallback shift stays within +/-2 px")
end

-- barFrame: normalized bounds and vertical band separation
do
	local b1 = SecretCardView.barFrame(1, makeSeqRng({ 0.2, 0.5, 0.3, 0.4, 0.6 }))
	local b2 = SecretCardView.barFrame(2, makeSeqRng({ 0.2, 0.5, 0.3, 0.4, 0.6 }))
	local b3 = SecretCardView.barFrame(3, makeSeqRng({ 0.2, 0.5, 0.3, 0.4, 0.6 }))
	check(b1.y < b2.y and b2.y < b3.y, "bars spread vertically across bands")
	for idx, b in { b1, b2, b3 } do
		check(b.y >= 0 and b.y + b.height <= 1, "bar " .. idx .. " fits vertically")
		check(b.width > 0.5 and b.width <= 1, "bar " .. idx .. " has sensible width")
		check(b.transparency >= 0 and b.transparency < 1, "bar " .. idx .. " transparency is visible")
	end
end

print(string.format("SecretCardView: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
