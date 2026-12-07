--!strict
-- Unit tests for Shared/RiftHitPips (Stage 11 #577, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftHitPips.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftHitPips = mock.require(mock.Shared.RiftHitPips)
local RiftRules = mock.require(mock.Shared.RiftRules)
local Rifts = mock.require(mock.Shared.Config.Rifts)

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
local inf = math.huge

-- expected text for a hits-left count (never called with 0)
local function hitsLeftText(left: number): string
	return if left == 1 then "1 hit left" else string.format("%d hits left", left)
end

-- every tier's maxHits with hits 0..maxHits+2: pip count, order, left, text, danger, agreement
do
	for _, r in Rifts.list do
		local maxHits = r.maxHits
		for hits = 0, maxHits + 2 do
			local row = RiftHitPips.row(hits, maxHits)
			local left = math.clamp(maxHits - hits, 0, maxHits)
			check(#row.pips == maxHits, string.format("%s hits=%d: %d pips", r.id, hits, maxHits))
			check(row.left == left, string.format("%s hits=%d: left %d", r.id, hits, left))
			check(
				RiftRules.ejected(hits, maxHits) == (row.left == 0),
				string.format("%s hits=%d: left==0 agrees with ejected", r.id, hits)
			)

			-- pips: `hits` (clamped) × "lost", then one "next" if left > 0, then "full"
			local lost = math.clamp(hits, 0, maxHits)
			for i = 1, maxHits do
				local expected: string
				if i <= lost then
					expected = "lost"
				elseif left > 0 and i == lost + 1 then
					expected = "next"
				else
					expected = "full"
				end
				check(row.pips[i] == expected, string.format("%s hits=%d: pip %d is %s", r.id, hits, i, expected))
			end

			if left == 0 then
				check(row.text == "Ejected", string.format("%s hits=%d: text Ejected", r.id, hits))
			else
				check(row.text == hitsLeftText(left), string.format("%s hits=%d: text %q", r.id, hits, row.text))
			end
			check(row.danger == (left <= 1), string.format("%s hits=%d: danger %s", r.id, hits, tostring(left <= 1)))
		end
	end
end

-- singular / plural / ejected text
do
	check(RiftHitPips.row(0, 4).text == "4 hits left", "0 hits, 4 max -> '4 hits left'")
	check(RiftHitPips.row(1, 4).text == "3 hits left", "1 hit, 4 max -> '3 hits left'")
	check(RiftHitPips.row(3, 4).text == "1 hit left", "3 hits, 4 max -> '1 hit left' (singular)")
	check(RiftHitPips.row(4, 4).text == "Ejected", "4 hits, 4 max -> 'Ejected'")
	check(RiftHitPips.row(5, 4).text == "Ejected", "5 hits, 4 max -> 'Ejected'")
	check(RiftHitPips.row(0, 1).text == "1 hit left", "0 hits, 1 max -> '1 hit left' (singular)")
	check(RiftHitPips.row(1, 1).text == "Ejected", "1 hit, 1 max -> 'Ejected'")
end

-- danger: true only when one hit (or none) is left
do
	check(RiftHitPips.row(0, 4).danger == false, "4 left -> not danger")
	check(RiftHitPips.row(2, 4).danger == false, "2 left -> not danger")
	check(RiftHitPips.row(3, 4).danger == true, "1 left -> danger")
	check(RiftHitPips.row(4, 4).danger == true, "0 left -> danger")
	check(RiftHitPips.row(5, 4).danger == true, "past max -> danger")
end

-- fractional values are floored
do
	local row = RiftHitPips.row(2.9, 4)
	check(
		row.left == 2 and #row.pips == 4 and row.pips[1] == "lost" and row.pips[2] == "lost" and row.pips[3] == "next",
		"2.9 hits floors to 2"
	)
	check(RiftHitPips.row(1.5, 4.9).left == 3, "4.9 maxHits floors to 4, 1.5 hits floors to 1")
end

-- negative hits clamp to full
do
	local row = RiftHitPips.row(-2, 4)
	check(row.left == 4 and row.text == "4 hits left", "negative hits -> full")
	check(row.pips[1] == "next", "negative hits -> first pip is next")
	check(#row.pips == 4 and row.pips[4] == "full", "negative hits -> 4 pips, rest full")
	check(RiftHitPips.row(-2.9, 4).left == 4, "-2.9 hits floors to -3, clamps to full")
end

-- maxHits capped at 10
do
	local row = RiftHitPips.row(0, 12)
	check(#row.pips == 10, "maxHits 12 caps to 10 pips")
	check(row.left == 10 and row.text == "10 hits left", "maxHits 12 caps to 10 left")
end

-- junk input never errors and follows the contract
do
	local ok, err = pcall(function()
		local function isEmpty(row: any): boolean
			return type(row) == "table"
				and type(row.pips) == "table"
				and #row.pips == 0
				and row.left == 0
				and row.text == ""
				and row.danger == false
		end
		check(isEmpty(RiftHitPips.row(2, nil)), "nil maxHits -> empty row")
		check(isEmpty(RiftHitPips.row(2, nan)), "NaN maxHits -> empty row")
		check(isEmpty(RiftHitPips.row(2, inf)), "inf maxHits -> empty row")
		check(isEmpty(RiftHitPips.row(2, -inf)), "-inf maxHits -> empty row")
		check(isEmpty(RiftHitPips.row(2, "x" :: any)), "string maxHits -> empty row")
		check(isEmpty(RiftHitPips.row(2, 0)), "0 maxHits -> empty row")
		check(isEmpty(RiftHitPips.row(2, -3)), "negative maxHits -> empty row")
		check(isEmpty(RiftHitPips.row(2, {} :: any)), "table maxHits -> empty row")

		-- hits junk -> 0
		local full = RiftHitPips.row(nil, 4)
		check(full.left == 4 and full.text == "4 hits left" and #full.pips == 4, "nil hits -> 0")
		check(RiftHitPips.row(nan, 4).left == 4, "NaN hits -> 0")
		check(RiftHitPips.row(inf, 4).left == 4, "inf hits -> 0")
		check(RiftHitPips.row(-inf, 4).left == 4, "-inf hits -> 0")
		check(RiftHitPips.row("x" :: any, 4).left == 4, "string hits -> 0")
		check(RiftHitPips.row({} :: any, 4).left == 4, "table hits -> 0")
	end)
	check(ok, "junk input never errors: " .. tostring(err))
end

print(string.format("RiftHitPips: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
