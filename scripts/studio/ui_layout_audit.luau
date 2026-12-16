--!nocheck
-- Studio UI layout audit (#903): measures the OPEN panel against the layout rule in
-- plan/03_ART_AND_AUDIO.md section 4a. Run it in the CLIENT DataModel during Play through the Studio
-- MCP: pass this file's whole text as the `code` of execute_luau (datamodel_type "Client").
-- Every UI pull request runs it with the panel open, on PC and on a phone (Device Simulator), in at
-- least two player profiles. A panel is not done until it says "0 findings".
-- It does not replace looking at the picture: it can't tell an ugly panel from a nice one.
--
-- What it counts (all sizes in logical px = real px / the UIScale above the element):
--   SIZE     a list panel narrower than 75 % or lower than 85 % of the safe area
--            (panels say what they are with the attribute UiKind = "list" | "small"; PanelKit (#905) sets
--            it. A panel without it is a finding: it isn't built with PanelKit yet)
--   EDGE     something drawn closer than 20 px to the panel's edge
--   CARD     something drawn closer than 12 px to the edge of the card it sits in (boxes >= 60 px high)
--   GAP      two neighbouring boxes closer than 10 px (8 px when one is a small pill or button)
--   TEXT     text that doesn't fit its box (TextFits false, or an ellipsis), or a button / pill text
--            closer than 10 px to the button's left and right side (a one-letter button like X is
--            exempt), or a word that is broken in the middle because its box is too narrow
--   SMALL    text under 9 real px (14 logical px at the 0.65 phone scale)
--   OVERLAP  two texts drawn over each other, or a text under a button
--   CLIP     something cut, or hidden completely, by a frame that isn't scrolling there (strokes
--            included); a list whose first row or first column is cut when it is opened
--   EMPTY    an ImageLabel without a picture (or one that failed to load), an empty ViewportFrame
--   ROWS     a scrolling list that shows fewer than 2 whole rows when it is opened (or not even its
--            only row)
-- Opt out per element with the attribute UiDecor = true (accent bars, glows, full-width strips).
-- Read-only: it changes nothing.

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local TextService = game:GetService("TextService")

local RULE =
	{ edge = 20, card = 12, gap = 10, smallGap = 8, button = 10, text = 9, rows = 2, width = 0.75, height = 0.85 }
local TOL = 1 -- real px of rounding slack
local MAX_LINES = 12 -- lines printed per kind

local pg = Players.LocalPlayer and Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
if not pg then
	return "UI layout audit: no PlayerGui (run it in the Client DataModel during Play)"
end

local function decor(o)
	return o:GetAttribute("UiDecor") == true
end

local function rectOf(o)
	local p, s = o.AbsolutePosition, o.AbsoluteSize
	return { x1 = p.X, y1 = p.Y, x2 = p.X + s.X, y2 = p.Y + s.Y }
end
local function copy(r)
	return { x1 = r.x1, y1 = r.y1, x2 = r.x2, y2 = r.y2 }
end
local function w(r)
	return r.x2 - r.x1
end
local function h(r)
	return r.y2 - r.y1
end

local function visible(o, root)
	local n = o
	while n and n ~= root.Parent do
		if n:IsA("GuiObject") and not n.Visible then
			return false
		end
		if n:IsA("CanvasGroup") and n.GroupTransparency >= 0.95 then
			return false
		end
		n = n.Parent
	end
	return true
end

local function scaleOf(o)
	local s = 1
	local n = o
	while n and not n:IsA("PlayerGui") do
		local u = n:FindFirstChildOfClass("UIScale")
		if u then
			s *= u.Scale
		end
		n = n.Parent
	end
	return s
end

local function borderStroke(o)
	for _, c in o:GetChildren() do
		if c:IsA("UIStroke") and c.Enabled and c.Transparency < 0.97 and c.Thickness > 0 then
			local isText = o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox")
			if not isText or c.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
				return c
			end
		end
	end
	return nil
end

local function isText(o)
	return (o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox"))
		and o.Text ~= ""
		and o.TextTransparency < 0.95
end
local function hasFill(o)
	return o.BackgroundTransparency < 0.95 and o.AbsoluteSize.X > 1 and o.AbsoluteSize.Y > 1
end
local function isBox(o)
	return hasFill(o) or borderStroke(o) ~= nil
end
local function isPicture(o)
	return o:IsA("ImageLabel") or o:IsA("ImageButton") or o:IsA("ViewportFrame")
end

-- how far an outer / centred stroke reaches past the element, in real px
local function strokeReach(o)
	local s = borderStroke(o)
	if not s then
		return 0
	end
	local ok, pos = pcall(function()
		return s.BorderStrokePosition
	end)
	local k = if ok and pos == Enum.BorderStrokePosition.Inner
		then 0
		elseif ok and pos == Enum.BorderStrokePosition.Center then 0.5
		else 1
	return s.Thickness * k * scaleOf(o)
end

-- the rect of the drawn glyphs, not of the (often much larger) label
local function textRect(o, scale)
	local r = rectOf(o)
	local b = o.TextBounds
	local bw, bh = math.min(b.X, w(r)), math.min(b.Y, h(r))
	local pad = o:FindFirstChildOfClass("UIPadding")
	local pl = if pad then pad.PaddingLeft.Offset * scale + pad.PaddingLeft.Scale * w(r) else 0
	local pr = if pad then pad.PaddingRight.Offset * scale + pad.PaddingRight.Scale * w(r) else 0
	local x = if o.TextXAlignment == Enum.TextXAlignment.Left
		then r.x1 + pl
		elseif o.TextXAlignment == Enum.TextXAlignment.Right then r.x2 - pr - bw
		else (r.x1 + pl + r.x2 - pr) / 2 - bw / 2
	local y = if o.TextYAlignment == Enum.TextYAlignment.Top
		then r.y1
		elseif o.TextYAlignment == Enum.TextYAlignment.Bottom then r.y2 - bh
		else (r.y1 + r.y2) / 2 - bh / 2
	return { x1 = x, y1 = y, x2 = x + bw, y2 = y + bh }
end

-- cut r to the clipping ancestors below `root`; returns the clipper that cut it and how
local function clip(r, o, root)
	local n = o.Parent
	local cuts = {}
	while n and n ~= root.Parent do
		if n:IsA("GuiObject") and (n.ClipsDescendants or n:IsA("ScrollingFrame") or n:IsA("CanvasGroup")) then
			local c = rectOf(n)
			local cut = {
				left = c.x1 - r.x1,
				top = c.y1 - r.y1,
				right = r.x2 - c.x2,
				bottom = r.y2 - c.y2,
			}
			if math.max(cut.left, cut.top, cut.right, cut.bottom) > 0 then
				table.insert(cuts, { by = n, cut = cut })
				r.x1, r.y1 = math.max(r.x1, c.x1), math.max(r.y1, c.y1)
				r.x2, r.y2 = math.min(r.x2, c.x2), math.min(r.y2, c.y2)
			end
		end
		n = n.Parent
	end
	return cuts
end

local function scrollsX(s)
	return s.AbsoluteCanvasSize.X > s.AbsoluteWindowSize.X + 1 and s.ScrollingDirection ~= Enum.ScrollingDirection.Y
end
local function scrollsY(s)
	return s.AbsoluteCanvasSize.Y > s.AbsoluteWindowSize.Y + 1 and s.ScrollingDirection ~= Enum.ScrollingDirection.X
end

----------------------------------------------------------------------------
-- the open panels
----------------------------------------------------------------------------
local function screenOf(sg)
	return sg.AbsoluteSize
end

local function findPanels()
	local out = {}
	for _, sg in pg:GetChildren() do
		if sg:IsA("ScreenGui") and sg.Enabled then
			local safe = screenOf(sg)
			local area = safe.X * safe.Y
			local hits = {}
			for _, o in sg:GetDescendants() do
				if
					o:IsA("GuiObject")
					and not decor(o)
					and isBox(o)
					and visible(o, o)
					and o.AbsoluteSize.X <= safe.X * 1.02
					and o.AbsoluteSize.Y <= safe.Y * 1.02
				then
					local tagged = o:GetAttribute("UiKind") ~= nil
					local named = o.Name == "Panel" or o.Name == "Card" or o.Name == "Window" or o.Name == "Popup"
					local a = o.AbsoluteSize.X * o.AbsoluteSize.Y
					if (tagged or (named and o.Active)) and a > area * 0.08 and visible(o, sg) then
						table.insert(hits, o)
					end
				end
			end
			-- a dialog next to / on top of its panel is measured too; a card inside a panel is not a panel
			for _, o in hits do
				local inside = false
				for _, other in hits do
					if o ~= other and o:IsDescendantOf(other) then
						inside = true
					end
				end
				if not inside then
					table.insert(out, { sg = sg, panel = o })
				end
			end
		end
	end
	return out
end

----------------------------------------------------------------------------
-- one panel
----------------------------------------------------------------------------
local function audit(sg, panel)
	local found = {}
	local count = 0
	local function add(kind, o, text)
		found[kind] = found[kind] or {}
		count += 1
		local name = if o == panel
			then panel.Name
			else string.gsub(o:GetFullName(), "^.-" .. string.gsub(panel.Name, "%p", "%%%0") .. "%.", "")
		table.insert(found[kind], string.format("%s: %s", name, text))
	end

	local ps = scaleOf(panel)
	local pr = rectOf(panel)
	local safe = screenOf(sg)
	local shareX, shareY = panel.AbsoluteSize.X / safe.X, panel.AbsoluteSize.Y / safe.Y
	local kind = panel:GetAttribute("UiKind")
	if kind == nil then
		add("SIZE", panel, "no UiKind attribute: not a PanelKit panel, its size was not checked")
	elseif kind == "list" then
		if shareX < RULE.width - 0.005 then
			add("SIZE", panel, string.format("%.0f %% of the safe width (rule %d %%)", shareX * 100, RULE.width * 100))
		end
		if shareY < RULE.height - 0.005 then
			add(
				"SIZE",
				panel,
				string.format("%.0f %% of the safe height (rule %d %%)", shareY * 100, RULE.height * 100)
			)
		end
	end

	-- everything drawn inside the panel
	local items = {}
	for _, o in panel:GetDescendants() do
		if o:IsA("GuiObject") and o.Name ~= "HitPad" and not decor(o) and visible(o, panel) then
			local text, box, pic = isText(o), isBox(o), isPicture(o)
			if text or box or pic then
				local s = scaleOf(o)
				local raw = if text and not box then textRect(o, s) else rectOf(o)
				local reach = strokeReach(o)
				local drawn = { x1 = raw.x1 - reach, y1 = raw.y1 - reach, x2 = raw.x2 + reach, y2 = raw.y2 + reach }
				local shown = copy(drawn)
				local cuts = clip(shown, o, panel)
				local deepest = 0
				for _, c in cuts do
					deepest = math.max(deepest, c.cut.left, c.cut.top, c.cut.right, c.cut.bottom)
				end
				if w(shown) > 1 and h(shown) > 1 then
					table.insert(items, {
						o = o,
						s = s,
						text = text,
						box = box,
						pic = pic,
						raw = raw,
						r = shown,
						cuts = cuts,
						full = deepest <= 3, -- a hairline cut still has its card edges on screen
					})
				elseif #cuts > 0 and w(drawn) > 1 and h(drawn) > 1 then
					-- nothing of it is on screen: fine when a list scrolled it out, else it is lost
					local scrolledOut = false
					for _, c in cuts do
						if c.by:IsA("ScrollingFrame") and (scrollsX(c.by) or scrollsY(c.by)) then
							scrolledOut = true
						end
					end
					if not scrolledOut then
						add("CLIP", o, "completely hidden by " .. cuts[1].by.Name)
					end
				end
			end
		end
	end

	local byObject = {}
	for _, it in items do
		byObject[it.o] = it
	end
	local function boxAbove(o)
		local n = o.Parent
		while n and n ~= panel do
			local it = byObject[n]
			if it and it.box then
				return it
			end
			n = n.Parent
		end
		return nil
	end

	for _, it in items do
		local o = it.o
		-- EDGE: only the outermost drawn things, so one bad card is one finding
		if not boxAbove(o) then
			local e = {
				left = it.r.x1 - pr.x1,
				right = pr.x2 - it.r.x2,
				top = it.r.y1 - pr.y1,
				bottom = pr.y2 - it.r.y2,
			}
			for side, d in e do
				if d < RULE.edge * ps - TOL then
					add("EDGE", o, string.format("%.1f px from the panel's %s edge (rule %d)", d / ps, side, RULE.edge))
				end
			end
		end
		-- CARD
		local holder = boxAbove(o)
		-- a picture may fill its own picture frame
		local fills = holder and it.pic and w(it.raw) * h(it.raw) > 0.7 * w(holder.raw) * h(holder.raw)
		if
			holder
			and not fills
			and h(holder.raw) / holder.s >= 60
			and not holder.o:IsA("GuiButton")
			and it.full
			and holder.full
		then
			local e = {
				left = it.r.x1 - holder.raw.x1,
				right = holder.raw.x2 - it.r.x2,
				top = it.r.y1 - holder.raw.y1,
				bottom = holder.raw.y2 - it.r.y2,
			}
			for side, d in e do
				if d < RULE.card * it.s - TOL then
					add(
						"CARD",
						o,
						string.format("%.1f px from its card's %s edge (rule %d)", d / it.s, side, RULE.card)
					)
				end
			end
		end
		-- TEXT and SMALL
		if it.text then
			local scale = it.s
			if not o.TextFits then
				add("TEXT", o, string.format('"%s" does not fit', string.sub(o.ContentText, 1, 40)))
			elseif o.TextBounds.X > o.AbsoluteSize.X + TOL or o.TextBounds.Y > o.AbsoluteSize.Y + TOL then
				add(
					"TEXT",
					o,
					string.format(
						'"%s" is %dx%d in a %dx%d box',
						string.sub(o.ContentText, 1, 40),
						o.TextBounds.X,
						o.TextBounds.Y,
						o.AbsoluteSize.X,
						o.AbsoluteSize.Y
					)
				)
			end
			-- a word wider than its box is wrapped in the middle ("Refractio / n"); TextFits stays true
			if o.TextWrapped and not o.TextScaled and o.Font ~= Enum.Font.Unknown then
				local pad = o:FindFirstChildOfClass("UIPadding")
				local room = o.AbsoluteSize.X / scale
				if pad then
					room -= pad.PaddingLeft.Offset + pad.PaddingRight.Offset
				end
				for word in string.gmatch(o.ContentText, "%S+") do
					local need = TextService:GetTextSize(word, o.TextSize, o.Font, Vector2.new(10000, 1000)).X
					if need > room + TOL then
						add("TEXT", o, string.format('the word "%s" breaks: %d px in a %d px box', word, need, room))
						break
					end
				end
			end
			-- one letter (X, +) is a sign, not a text
			if it.box and not o.TextWrapped and o.TextFits and utf8.len(o.ContentText) ~= 1 then
				local room = (o.AbsoluteSize.X - o.TextBounds.X) / 2 / scale
				if room < RULE.button - TOL then
					add(
						"TEXT",
						o,
						string.format(
							'"%s" is %.1f px from its button\'s side (rule %d)',
							string.sub(o.ContentText, 1, 40),
							room,
							RULE.button
						)
					)
				end
			end
			local px = if o.TextScaled then o.TextBounds.Y / 1.2 else o.TextSize * scale
			if px < RULE.text - 0.05 then
				add("SMALL", o, string.format('"%s" is %.1f real px', string.sub(o.ContentText, 1, 40), px))
			end
		end
		-- EMPTY
		if o:IsA("ImageLabel") or o:IsA("ImageButton") then
			if o.Image == "" then
				if not it.box then
					add("EMPTY", o, "no picture")
				end
			elseif ContentProvider:GetAssetFetchStatus(o.Image) == Enum.AssetFetchStatus.Failure then
				add("EMPTY", o, "picture failed to load: " .. o.Image)
			end
		elseif o:IsA("ViewportFrame") then
			if not o.CurrentCamera or not o:FindFirstChildWhichIsA("BasePart", true) then
				add("EMPTY", o, "ViewportFrame without a model")
			end
		end
		-- CLIP
		for _, c in it.cuts do
			local by, cut = c.by, c.cut
			local isScroll = by:IsA("ScrollingFrame")
			local sx, sy = isScroll and scrollsX(by), isScroll and scrollsY(by)
			local atLeft = isScroll and by.CanvasPosition.X < 1
			local atTop = isScroll and by.CanvasPosition.Y < 1
			local worst, side = 0, nil
			if cut.left > worst and (not sx or atLeft) then
				worst, side = cut.left, "left"
			end
			if cut.right > worst and not sx then
				worst, side = cut.right, "right"
			end
			if cut.top > worst and (not sy or atTop) then
				worst, side = cut.top, "top"
			end
			if cut.bottom > worst and not sy then
				worst, side = cut.bottom, "bottom"
			end
			if side and worst > 0.6 then
				add("CLIP", o, string.format("%.1f px cut at the %s by %s", worst, side, by.Name))
			end
		end
	end

	-- GAP: neighbours with the same parent
	local groups = {}
	for _, it in items do
		if it.box then
			groups[it.o.Parent] = groups[it.o.Parent] or {}
			table.insert(groups[it.o.Parent], it)
		end
	end
	for _, list in groups do
		for i = 1, #list do
			for j = i + 1, #list do
				local a, b = list[i], list[j]
				local ox = math.min(a.raw.x2, b.raw.x2) - math.max(a.raw.x1, b.raw.x1)
				local oy = math.min(a.raw.y2, b.raw.y2) - math.max(a.raw.y1, b.raw.y1)
				local gap = nil
				if ox > 4 and oy <= 0 then
					gap = -oy
				elseif oy > 4 and ox <= 0 then
					gap = -ox
				end
				local small = math.min(h(a.raw), h(b.raw)) / a.s < 60
				local rule = if small then RULE.smallGap else RULE.gap
				-- thin bars and dots (pips, progress bars) are not neighbours in this sense
				local thin = math.min(h(a.raw), h(b.raw), w(a.raw), w(b.raw)) / a.s < 18
				if gap and gap < rule * a.s - TOL and not thin then
					add("GAP", a.o, string.format("%.1f px to %s (rule %d)", gap / a.s, b.o.Name, rule))
				end
			end
		end
	end

	-- OVERLAP: text over text, text under a button that isn't its own parent
	for i = 1, #items do
		local a = items[i]
		if a.text then
			local ar = textRect(a.o, a.s)
			for j = 1, #items do
				local b = items[j]
				local button = b.o:IsA("GuiButton") and b.box
				if
					a ~= b
					and ((b.text and j > i) or (button and not (b.text and j < i)))
					and not a.o:IsDescendantOf(b.o)
					and not b.o:IsDescendantOf(a.o)
					and a.o ~= b.o
				then
					local br = if b.text and not b.box then textRect(b.o, b.s) else b.raw
					local ox = math.min(ar.x2, br.x2, a.r.x2, b.r.x2) - math.max(ar.x1, br.x1, a.r.x1, b.r.x1)
					local oy = math.min(ar.y2, br.y2, a.r.y2, b.r.y2) - math.max(ar.y1, br.y1, a.r.y1, b.r.y1)
					if ox > 2 and oy > 2 then
						add(
							"OVERLAP",
							a.o,
							string.format('"%s" over %s by %dx%d', string.sub(a.o.ContentText, 1, 30), b.o.Name, ox, oy)
						)
					end
				end
			end
		end
	end

	-- ROWS
	local rowsText = {}
	for _, sc in panel:GetDescendants() do
		if sc:IsA("ScrollingFrame") and visible(sc, panel) and sc.AbsoluteCanvasSize.Y > 1 then
			local win = rectOf(sc)
			local tops, all = {}, {}
			-- the cards of the list: boxes whose containers up to the list draw nothing themselves
			-- (VirtualGrid's content frame, Market's Row frames)
			local function collect(parent)
				for _, c in parent:GetChildren() do
					if c:IsA("GuiObject") and c.Visible then
						if isBox(c) then
							if c.AbsoluteSize.Y >= 40 * ps then
								local r = rectOf(c)
								local key = math.round(r.y1)
								all[key] = true
								if r.y1 >= win.y1 - TOL and r.y2 <= win.y2 + TOL then
									tops[key] = true
								end
							end
						elseif not isText(c) and not isPicture(c) then
							collect(c)
						end
					end
				end
			end
			collect(sc)
			local shown, total = 0, 0
			for _ in tops do
				shown += 1
			end
			for _ in all do
				total += 1
			end
			if total >= 1 then
				table.insert(rowsText, string.format("%s %d", sc.Name, shown))
				if sc.CanvasPosition.Y < 1 and shown < math.min(RULE.rows, total) and scrollsY(sc) then
					add("ROWS", sc, string.format("%d whole row(s) visible (rule %d)", shown, RULE.rows))
				end
			end
		end
	end

	local lines = {}
	table.insert(
		lines,
		string.format(
			"== %s (%s) scale %.2f, %dx%d real px = %.0f %% x %.0f %% of the safe area; whole rows: %s",
			sg.Name,
			tostring(kind or "no UiKind"),
			ps,
			panel.AbsoluteSize.X,
			panel.AbsoluteSize.Y,
			shareX * 100,
			shareY * 100,
			if #rowsText > 0 then table.concat(rowsText, ", ") else "-"
		)
	)
	table.insert(lines, string.format("%d findings", count))
	for _, k in { "SIZE", "EDGE", "CARD", "GAP", "TEXT", "SMALL", "OVERLAP", "CLIP", "EMPTY", "ROWS" } do
		local list = found[k]
		if list then
			table.insert(lines, string.format("%s %d", k, #list))
			for i = 1, math.min(#list, MAX_LINES) do
				table.insert(lines, "  " .. list[i])
			end
			if #list > MAX_LINES then
				table.insert(lines, string.format("  ... and %d more", #list - MAX_LINES))
			end
		end
	end
	return table.concat(lines, "\n"), count
end

local panels = findPanels()
if #panels == 0 then
	return "UI layout audit: no open panel found (open one first; its frame needs the name Panel / Card or a UiKind attribute)"
end
local vp = workspace.CurrentCamera.ViewportSize
local out = { string.format("UI layout audit, viewport %dx%d", vp.X, vp.Y) }
local total = 0
for _, p in panels do
	local text, n = audit(p.sg, p.panel)
	total += n
	table.insert(out, text)
end
table.insert(out, string.format("TOTAL %d findings", total))
return table.concat(out, "\n")
