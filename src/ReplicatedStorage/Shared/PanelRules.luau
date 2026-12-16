--!strict
-- PanelRules (#905): the numbers of the panel layout rule (plan/03_ART_AND_AUDIO.md section 4a) and
-- the sizing math, pure (no Roblox services) so lune can test it. Every spacing number a panel uses
-- comes from here, never a literal in the panel. All sizes are logical px (before PanelLayout's UIScale).
-- A panel never reads this directly for its frame: Controllers/PanelKit builds the window with it.
--   local w = PanelRules.listSize(PanelLayout.logicalSize(gui)) -- the list panel's size
--   local cols, cellW = PanelRules.columns(innerW, 220, PanelRules.CARD_GAP, 1, 4)
-- Vector2 versions (isCompact, listSize) are for the client; lune uses the *XY ones (plain numbers).

local PanelRules = {}

-- spacing (section 4a "Spacing")
PanelRules.PAD = 20 -- panel edge to anything, all four sides
PanelRules.SECTION = 14 -- between sections (header / body / footer, left / right column)
PanelRules.CARD_GAP = 10 -- between cards
PanelRules.SMALL_GAP = 8 -- between pills, tabs, small buttons
PanelRules.CARD_PAD = 12 -- card edge to its content
PanelRules.TEXT_PAD = 10 -- pill or button edge to its text

-- parts ("One look")
PanelRules.HEADER = 56
PanelRules.CLOSE = 52 -- the X button (touch area PanelLayout.MIN_HIT = 68)
PanelRules.BUTTON_H = 44
PanelRules.TAB_H = 44
PanelRules.PILL_H = 30
PanelRules.SCROLL_BAR = 8
PanelRules.SCROLL_GUTTER = 14 -- the bar + room next to it, so the bar is never over the content
PanelRules.PANEL_CORNER = 16
PanelRules.CARD_CORNER = 12
PanelRules.BUTTON_CORNER = 10
PanelRules.PANEL_STROKE = 1.8
PanelRules.CARD_STROKE = 1.5
PanelRules.EDGE_INSET = 4 -- a message pill stays at least this far inside the screen (its border included)

-- panel size ("Panel size")
PanelRules.MARGIN = 8 -- kept free above / below a panel on a phone
PanelRules.COMPACT_HEIGHT = 620 -- a logical safe height under this is a compact (phone) layout
PanelRules.LIST_HEIGHT = 0.90
PanelRules.LIST_MIN_HEIGHT = 560
PanelRules.LIST_WIDTH = 0.80
PanelRules.LIST_MIN_WIDTH = 1080
PanelRules.LIST_MAX_WIDTH = 0.94
PanelRules.LIST_MAX_ASPECT = 2.2

PanelRules.MIN_TEXT = 14 -- no text is ever smaller (9 real px at the 0.65 phone scale)

export type Weight = "Black" | "Bold" | "Medium"
export type TextRole = { size: number, weight: Weight }
export type TextRoles = {
	title: TextRole,
	section: TextRole,
	name: TextRole,
	button: TextRole,
	body: TextRole,
	note: TextRole,
	eyebrow: TextRole,
}
export type Role = "title" | "section" | "name" | "button" | "body" | "note" | "eyebrow"

local function role(size: number, weight: Weight): TextRole
	return table.freeze({ size = size, weight = weight })
end

-- text roles ("Text roles"); fonts are mapped in PanelKit (GothamBlack / GothamBold / GothamMedium)
PanelRules.TEXT = table.freeze({
	title = role(26, "Black"), -- panel title
	section = role(18, "Black"), -- column and group headings, prices
	name = role(17, "Black"), -- creature, item, upgrade
	button = role(16, "Black"), -- always smaller than the name next to it
	body = role(15, "Bold"), -- what it does, values
	note = role(14, "Medium"), -- rarity line, hints, small print
	eyebrow = role(14, "Bold"), -- the line above the title (accent colour)
}) :: TextRoles

local function round(x: number): number
	return math.floor(x + 0.5)
end

function PanelRules.isCompactY(safeY: number): boolean
	return safeY < PanelRules.COMPACT_HEIGHT
end

-- `safe` is always the logical safe area (PanelLayout.logicalSize)
function PanelRules.isCompact(safe: Vector2): boolean
	return PanelRules.isCompactY(safe.Y)
end

-- The list panel's size: one continuous formula, rounded only at the very end.
function PanelRules.listSizeXY(safeX: number, safeY: number): (number, number)
	local h =
		math.min(safeY - 2 * PanelRules.MARGIN, math.max(PanelRules.LIST_HEIGHT * safeY, PanelRules.LIST_MIN_HEIGHT))
	local w = math.min(
		PanelRules.LIST_MAX_WIDTH * safeX,
		math.max(PanelRules.LIST_WIDTH * safeX, PanelRules.LIST_MIN_WIDTH),
		PanelRules.LIST_MAX_ASPECT * h
	)
	return math.max(0, round(w)), math.max(0, round(h))
end

function PanelRules.listSize(safe: Vector2): Vector2
	local w, h = PanelRules.listSizeXY(safe.X, safe.Y)
	return Vector2.new(w, h)
end

-- A small panel's size (review #912): `width` clamped to the safe area, height = the body's content
-- + header + SECTION + 2 * PAD, never taller than the safe area less MARGIN above and below. The
-- third result says whether the body has to scroll (its content is taller than the room left).
function PanelRules.smallSizeXY(
	safeX: number,
	safeY: number,
	width: number,
	contentH: number
): (number, number, boolean)
	-- the caps round down, so a fractional logical safe area never gains a pixel
	local maxW = math.floor(safeX - 2 * PanelRules.MARGIN)
	local maxH = math.floor(safeY - 2 * PanelRules.MARGIN)
	local full = round(math.max(0, contentH) + PanelRules.HEADER + PanelRules.SECTION + 2 * PanelRules.PAD)
	local w = math.min(round(width), maxW)
	local h = math.min(full, maxH)
	return math.max(0, w), math.max(0, h), full > maxH
end

-- The touch pad height of a button that has a neighbour `gap` px away (a column / row of tabs):
-- `minHit` for a standalone button, but never more than button + gap, so two pads meet in the middle
-- of the gap and neither covers the other button.
function PanelRules.padSize(buttonSize: number, gap: number, minHit: number): number
	return math.max(buttonSize, math.min(minHit, buttonSize + math.max(0, gap)))
end

-- Where the message pill's centre sits, as an offset from the panel's top: on the bottom edge when
-- there is room (`roomBelow` = logical px between the panel's bottom and the screen's bottom, can be
-- negative), otherwise moved up just enough to stay `inset` px inside the screen.
function PanelRules.pillCenterY(panelH: number, pillH: number, roomBelow: number, inset: number): number
	return math.min(panelH, panelH + roomBelow - inset - pillH / 2)
end

-- How many cells of at least `minCell` fit in `innerWidth` with `gap` between them (clamped to
-- minCols..maxCols), and the width of each so the row is filled exactly.
function PanelRules.columns(
	innerWidth: number,
	minCell: number,
	gap: number,
	minCols: number,
	maxCols: number
): (number, number)
	local lo = math.max(1, math.floor(minCols))
	local hi = math.max(lo, math.floor(maxCols))
	local fit = math.floor((innerWidth + gap) / math.max(1, minCell + gap))
	local cols = math.clamp(fit, lo, hi)
	local cell = math.max(0, (innerWidth - (cols - 1) * gap) / cols)
	return cols, math.floor(cell)
end

return table.freeze(PanelRules)
