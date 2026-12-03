--!nocheck
-- Studio UI overlap check (phone test 2026-12-03): the UI counterpart of scene.luau.
-- Run it in the CLIENT DataModel during Play through the Studio MCP: pass this file's whole text as
-- the `code` of execute_luau (datamodel_type "Client"). It returns a report; the UI work is not done
-- until it says "0 errors" in every state below, on every screen of the matrix.
--
-- States: the base with no window open, each window (station panel, Launch Console, Welcome Back,
-- Observatory, Book, Players, Settings, Potions, sky event card, ...) open, and in flight.
-- Matrix (Device Simulator, ActualResolution): 667x375, 844x390, 932x430, 1024x768, 1920x1080.
-- The simulator can switch devices from the Client DataModel during Play
-- (StudioDeviceSimulatorService:SetDeviceAsync), so one Play session covers the whole matrix.
-- Under a phone device a proximity prompt is a touch button: E does nothing, tap the prompt.
--
-- What it checks, on the live PlayerGui:
--  a. Overlap: two clickable elements (GuiButtons, plus TextBoxes) from DIFFERENT ScreenGuis may not
--     overlap by more than 2 px each way. "Clickable" = Visible itself and every ancestor, its
--     ScreenGui Enabled, not fully transparent (a CanvasGroup at GroupTransparency >= 0.99 hides
--     its children). A HitPad child (PanelLayout.padHit) counts as part of its button.
--     A click catcher (a button, or an Active frame) that fills its gui (>= 90 % of the gui's area: a window's backdrop) is not
--     an overlap partner: it is meant to sit over everything below its window. Instead:
--     An element under a higher gui's backdrop (a window opened over it) can't be tapped: it is
--     left out of every check.
--  a2. Over a backdrop: a clickable element of ANOTHER gui drawn on top of a visible backdrop
--     (DisplayOrder >= the backdrop's gui) is an error: it stays tappable while the window is
--     open (one window at a time). A gui that has its own backdrop is a window stacked on top
--     (e.g. Fusion over the Evolution Lab) and is fine.
--     Every rect is cut to its clipping ancestors (ScrollingFrames, ClipsDescendants frames): a
--     card scrolled out of its list is not on screen, and a half-visible one counts as its visible
--     part (not as a small target).
--  b. Off screen: every clickable element lies inside the screen (2 px slack).
--  c. Safe area: in a ScreenGui with CoreUISafeInsets / DeviceSafeInsets every clickable element
--     lies inside that gui (the safe area; 2 px slack). In a gui that ignores the inset (top bar
--     items, e.g. the sky event chip) an element above the safe area must lie inside
--     GuiService.TopbarInset, i.e. never on the Roblox menu / chat / mic buttons.
--  d. Warning (not an error): a clickable element smaller than 44 x 44 screen px (its HitPad
--     included). Listed so small buttons can be checked against the 44 px rule.
-- Roblox's own guis (TouchGui and anything not under PlayerGui) are ignored, and so is anything
-- inside a BillboardGui / SurfaceGui (proximity prompts, world labels): not screen space.
-- Read-only: it creates one probe ScreenGui to measure the screen and removes it again.

local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")

local SLACK = 2 -- px
local MIN_TARGET = 44 -- px
local BACKDROP_SHARE = 0.9
local IGNORE_GUIS = { TouchGui = true, Freecam = true }

local player = Players.LocalPlayer
local pg = player and player:FindFirstChildOfClass("PlayerGui")
if not pg then
	return "UI overlap check: no PlayerGui (run it in the Client DataModel during Play)"
end

-- the screen in AbsolutePosition space: a probe gui that ignores every inset
local probe = Instance.new("ScreenGui")
probe.Name = "_UiCheckProbe"
probe.IgnoreGuiInset = true
probe.ScreenInsets = Enum.ScreenInsets.None
local full = Instance.new("Frame")
full.Size = UDim2.fromScale(1, 1)
full.BackgroundTransparency = 1
full.Parent = probe
probe.Parent = pg
task.wait()
local screenPos, screenSize = full.AbsolutePosition, full.AbsoluteSize
probe:Destroy()

local function rectOf(o)
	local p, s = o.AbsolutePosition, o.AbsoluteSize
	return { x1 = p.X, y1 = p.Y, x2 = p.X + s.X, y2 = p.Y + s.Y }
end

local function grow(r, o)
	local pad = o:FindFirstChild("HitPad")
	if pad and pad:IsA("GuiObject") and pad.Visible and not o.ClipsDescendants then
		local q = rectOf(pad)
		r.x1, r.y1 = math.min(r.x1, q.x1), math.min(r.y1, q.y1)
		r.x2, r.y2 = math.max(r.x2, q.x2), math.max(r.y2, q.y2)
	end
	return r
end

local function shown(o, sg): boolean
	local node = o
	while node and node ~= sg do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		end
		if node:IsA("CanvasGroup") and node.GroupTransparency >= 0.99 then
			return false
		end
		node = node.Parent
	end
	return true
end

local function inWorldGui(o, sg): boolean
	local node = o.Parent
	while node and node ~= sg do
		if node:IsA("BillboardGui") or node:IsA("SurfaceGui") then
			return true
		end
		node = node.Parent
	end
	return false
end

-- cut r to every clipping ancestor; true when that made it smaller
local function clip(r, o, sg): boolean
	local cut = false
	local node = o.Parent
	while node and node ~= sg do
		if
			node:IsA("GuiObject") and (node.ClipsDescendants or node:IsA("ScrollingFrame") or node:IsA("CanvasGroup"))
		then
			local c = rectOf(node)
			if c.x1 > r.x1 or c.y1 > r.y1 or c.x2 < r.x2 or c.y2 < r.y2 then
				cut = true
				r.x1, r.y1 = math.max(r.x1, c.x1), math.max(r.y1, c.y1)
				r.x2, r.y2 = math.min(r.x2, c.x2), math.min(r.y2, c.y2)
			end
		end
		node = node.Parent
	end
	return cut
end

local function short(o): string
	return (string.gsub(o:GetFullName(), "^.-PlayerGui%.", ""))
end

local function fmt(r): string
	return string.format("(%d,%d)-(%d,%d)", r.x1, r.y1, r.x2, r.y2)
end

local function overlap(a, b): (number, number)
	return math.min(a.r.x2, b.r.x2) - math.max(a.r.x1, b.r.x1), math.min(a.r.y2, b.r.y2) - math.max(a.r.y1, b.r.y1)
end

-- collect the clickable elements
local items = {}
local hasBackdrop = {}
for _, sg in pg:GetChildren() do
	if sg:IsA("ScreenGui") and sg.Enabled and not IGNORE_GUIS[sg.Name] then
		local guiArea = sg.AbsoluteSize.X * sg.AbsoluteSize.Y
		for _, o in sg:GetDescendants() do
			local clickable = (o:IsA("GuiButton") or o:IsA("TextBox")) and o.Name ~= "HitPad" and o.Interactable
			-- an Active frame that fills its gui swallows taps like a backdrop button (e.g. a dim layer)
			local blocker = o:IsA("Frame") and o.Active
			if (clickable or blocker) and shown(o, sg) and not inWorldGui(o, sg) then
				local r = grow(rectOf(o), o)
				local clipped = clip(r, o, sg)
				local w, h = r.x2 - r.x1, r.y2 - r.y1
				local backdrop = w * h >= BACKDROP_SHARE * guiArea
				-- a smaller Active frame is a panel body, not a click target: left out
				if w >= 1 and h >= 1 and (clickable or backdrop) then
					table.insert(items, { o = o, sg = sg, r = r, w = w, h = h, backdrop = backdrop, clipped = clipped })
				end
			end
		end
	end
end

-- drop what sits under a higher gui's backdrop: a window opened over it swallows those taps
do
	local open = {}
	for _, it in items do
		local under = false
		for _, bd in items do
			if bd.backdrop and bd.sg ~= it.sg and bd.sg.DisplayOrder > it.sg.DisplayOrder then
				local ox, oy = overlap(it, bd)
				if ox >= it.w - SLACK and oy >= it.h - SLACK then
					under = true
					break
				end
			end
		end
		if not under then
			table.insert(open, it)
		end
	end
	items = open
	-- a gui counts as a window with its own backdrop only if that backdrop is still in play
	for _, it in items do
		if it.backdrop then
			hasBackdrop[it.sg] = true
		end
	end
end

local errors, warnings = {}, {}

-- a. overlaps between different ScreenGuis
for i = 1, #items do
	local a = items[i]
	for j = i + 1, #items do
		local b = items[j]
		if a.sg ~= b.sg and not a.backdrop and not b.backdrop then
			local ox, oy = overlap(a, b)
			if ox > SLACK and oy > SLACK then
				table.insert(
					errors,
					string.format("overlap %dx%d: %s %s <-> %s %s", ox, oy, short(a.o), fmt(a.r), short(b.o), fmt(b.r))
				)
			end
		end
	end
end

-- a2. clickable over another gui's backdrop
for _, bd in items do
	if bd.backdrop then
		for _, it in items do
			local above = it.sg.DisplayOrder >= bd.sg.DisplayOrder
			if it.sg ~= bd.sg and not it.backdrop and not hasBackdrop[it.sg] and above then
				local ox, oy = overlap(it, bd)
				if ox > SLACK and oy > SLACK then
					table.insert(
						errors,
						string.format(
							"over a window's backdrop: %s %s (order %d) over %s (order %d)",
							short(it.o),
							fmt(it.r),
							it.sg.DisplayOrder,
							short(bd.o),
							bd.sg.DisplayOrder
						)
					)
				end
			end
		end
	end
end

-- b./c. screen, safe area, top bar
local sx1, sy1 = screenPos.X, screenPos.Y
local sx2, sy2 = sx1 + screenSize.X, sy1 + screenSize.Y
local topbar = GuiService.TopbarInset -- screen px from the screen's top-left
local tb = { x1 = sx1 + topbar.Min.X, y1 = sy1 + topbar.Min.Y, x2 = sx1 + topbar.Max.X, y2 = sy1 + topbar.Max.Y }
for _, it in items do
	local r = it.r
	if r.x1 < sx1 - SLACK or r.y1 < sy1 - SLACK or r.x2 > sx2 + SLACK or r.y2 > sy2 + SLACK then
		table.insert(errors, string.format("off screen: %s %s", short(it.o), fmt(r)))
	end
	local insets = it.sg.ScreenInsets
	local safeGui = not it.sg.IgnoreGuiInset
		and (insets == Enum.ScreenInsets.CoreUISafeInsets or insets == Enum.ScreenInsets.DeviceSafeInsets)
	if safeGui then
		local g = rectOf(it.sg)
		if r.x1 < g.x1 - SLACK or r.y1 < g.y1 - SLACK or r.x2 > g.x2 + SLACK or r.y2 > g.y2 + SLACK then
			table.insert(errors, string.format("outside the safe area: %s %s (safe %s)", short(it.o), fmt(r), fmt(g)))
		end
	elseif r.y1 < tb.y2 - SLACK then
		-- in the top bar's band: must stay inside the free part
		if r.x1 < tb.x1 - SLACK or r.x2 > tb.x2 + SLACK or r.y1 < tb.y1 - SLACK then
			table.insert(
				errors,
				string.format("on Roblox's top bar buttons: %s %s (free %s)", short(it.o), fmt(r), fmt(tb))
			)
		end
	end
	-- d. small targets
	if not it.backdrop and not it.clipped and (it.w < MIN_TARGET - 0.5 or it.h < MIN_TARGET - 0.5) then
		table.insert(warnings, string.format("target under %d px: %s %.1fx%.1f", MIN_TARGET, short(it.o), it.w, it.h))
	end
end

local cam = workspace.CurrentCamera
local lines = {
	string.format(
		"UI overlap check: %d errors, %d warnings (%d clickable, viewport %s)",
		#errors,
		#warnings,
		#items,
		cam and tostring(cam.ViewportSize) or "?"
	),
}
for _, e in errors do
	table.insert(lines, "ERROR " .. e)
end
for _, w in warnings do
	table.insert(lines, "warn  " .. w)
end
return table.concat(lines, "\n")
