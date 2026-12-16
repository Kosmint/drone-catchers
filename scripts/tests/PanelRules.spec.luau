--!strict
-- Unit tests for Shared/PanelRules (#905, run with lune).
-- Run from the repo root:  lune run scripts/tests/PanelRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local PanelRules = mock.require(mock.Shared.PanelRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- touch pads of stacked buttons meet in the gap (#944)
do
	check(PanelRules.padSize(44, 8, 68) == 52, "tabs 44 + gap 8: pad 52, not 68")
	check(PanelRules.padSize(44, 40, 68) == 68, "a wide gap: the full 68")
	check(PanelRules.padSize(44, 0, 68) == 44, "no gap: the button's own size")
	check(PanelRules.padSize(80, 8, 68) == 80, "a big button never shrinks")
	for gap = 0, 40 do
		local pad = PanelRules.padSize(44, gap, 68)
		check(pad <= 44 + gap, "pad never reaches the next button at gap " .. gap)
	end
end

-- the message pill stays whole (#944)
do
	check(PanelRules.pillCenterY(500, 30, 40, 4) == 500, "room below: centred on the edge")
	check(PanelRules.pillCenterY(500, 30, 19, 4) == 500, "exactly enough room: on the edge")
	check(PanelRules.pillCenterY(500, 30, 5, 4) == 486, "5 px below: moved up 14")
	check(PanelRules.pillCenterY(500, 30, -3, 4) == 478, "panel past the screen edge: moved up")
	for room = -20, 60 do
		local y = PanelRules.pillCenterY(500, 30, room, 4)
		check(y + 15 <= 500 + room - 4 + 1e-9 or y == 500 and room >= 19, "pill inside the screen at room " .. room)
	end
end

-- list panel size: the values of section 4a / #905
do
	local cases = {
		{ 1154, 499, 1063, 483 },
		{ 1609, 644, 1275, 580 },
		{ 1536, 818, 1229, 736 },
		{ 1280, 887, 1080, 798 },
		{ 1026, 488, 964, 472 },
		{ 1434, 572, 1147, 556 },
	}
	for _, c in cases do
		local w, h = PanelRules.listSizeXY(c[1], c[2])
		check(
			w == c[3] and h == c[4],
			string.format("listSize %dx%d -> %dx%d (got %dx%d)", c[1], c[2], c[3], c[4], w, h)
		)
	end
end

-- the panel always fits the safe area with the margin, and the size never jumps
do
	local lastW, lastH = PanelRules.listSizeXY(300 * 1.9, 300)
	for y = 300, 1400, 7 do
		local w, h = PanelRules.listSizeXY(y * 1.9, y)
		check(h <= y - 2 * PanelRules.MARGIN + 0.5, "height inside the safe area at " .. y)
		check(w <= y * 1.9 * PanelRules.LIST_MAX_WIDTH + 0.5, "width under 94 % at " .. y)
		check(math.abs(h - lastH) <= 8 and math.abs(w - lastW) <= 20, "continuous at " .. y)
		lastW, lastH = w, h
	end
end

-- small panel: follows its content, stops at the safe area and scrolls from there (review #912)
do
	local chrome = PanelRules.HEADER + PanelRules.SECTION + 2 * PanelRules.PAD -- 110
	local w, h, scrolls = PanelRules.smallSizeXY(1280, 720, 520, 200)
	check(w == 520 and h == 200 + chrome and not scrolls, "short content: own height, no scroll")
	-- the phone of the review: 498 logical px safe, six 72 px cards + gaps = 482 px of content
	w, h, scrolls = PanelRules.smallSizeXY(1154, 498, 520, 6 * 72 + 5 * 10)
	check(h == 498 - 2 * PanelRules.MARGIN and scrolls, "phone: stops at the safe area and scrolls (got " .. h .. ")")
	w, h, scrolls = PanelRules.smallSizeXY(400, 720, 560, 100)
	check(w == 400 - 2 * PanelRules.MARGIN and h == 100 + chrome and not scrolls, "narrow screen clamps the width")
	_, h, scrolls = PanelRules.smallSizeXY(1280, 720, 520, 720 - 2 * PanelRules.MARGIN - chrome)
	check(h == 720 - 2 * PanelRules.MARGIN and not scrolls, "content exactly the room: no scroll")
	_, h, scrolls = PanelRules.smallSizeXY(1280, 720, 520, -5)
	check(h == chrome and not scrolls, "no content: header only")
	for yy = 200, 1400, 13 do
		for _, frac in { 0, 0.37, 0.5, 0.92 } do
			local y = yy + frac
			for _, c in { 0, 150, 400, 900, 2000 } do
				local ww, hh, s = PanelRules.smallSizeXY(500 + frac, y, 520, c)
				check(hh <= y - 2 * PanelRules.MARGIN, "small height inside the safe area at " .. y)
				check(ww <= 500 + frac - 2 * PanelRules.MARGIN, "small width inside the safe area at " .. y)
				-- scrolls exactly when the content is cut, never cuts without scrolling
				check(s == (c + chrome > hh), "scrolls only when too tall at " .. y .. " / " .. c)
			end
		end
	end
end

-- compact
do
	check(PanelRules.isCompactY(619) and not PanelRules.isCompactY(620), "compact under 620")
end

-- columns
do
	local cols, cell = PanelRules.columns(1000, 220, 10, 1, 4)
	check(cols == 4 and cell == 242, "1000 / 220 -> 4 x 242 (got " .. cols .. " x " .. cell .. ")")
	cols, cell = PanelRules.columns(400, 220, 10, 1, 4)
	check(cols == 1 and cell == 400, "400 -> 1 column")
	cols, cell = PanelRules.columns(100, 220, 10, 2, 4)
	check(cols == 2 and cell == 45, "minCols wins")
	cols, cell = PanelRules.columns(5000, 220, 10, 1, 3)
	check(cols == 3, "maxCols wins")
	cols = PanelRules.columns(690, 220, 10, 1, 9)
	check(cols == 3, "exactly 3 x 220 + 2 x 10 fits 3")
end

-- text roles
do
	local n = 0
	for role, t in PanelRules.TEXT do
		n += 1
		check(t.size >= PanelRules.MIN_TEXT, role .. " is at least MIN_TEXT")
		check(t.weight == "Black" or t.weight == "Bold" or t.weight == "Medium", role .. " has a known weight")
	end
	check(n == 7, "seven text roles")
	check(PanelRules.TEXT.button.size < PanelRules.TEXT.name.size, "button < name")
	check(PanelRules.TEXT.title.size == 26 and PanelRules.TEXT.eyebrow.size == 14, "title 26, eyebrow 14")
end

-- spacing numbers of section 4a
do
	check(PanelRules.PAD == 20 and PanelRules.SECTION == 14 and PanelRules.CARD_GAP == 10, "PAD / SECTION / CARD_GAP")
	check(PanelRules.SMALL_GAP == 8 and PanelRules.CARD_PAD == 12 and PanelRules.TEXT_PAD == 10, "small spacing")
	check(PanelRules.SCROLL_GUTTER > PanelRules.SCROLL_BAR, "gutter is wider than the bar")
end

print(string.format("PanelRules: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
