--!nocheck
-- Studio UI overlap check (phone test 2026-12-03): the UI counterpart of scene.luau.
-- Run it in the CLIENT DataModel during Play through the Studio MCP: pass this file's whole text as
-- the `code` of execute_luau (datamodel_type "Client"). It returns a report; the UI work is not done
-- until it says "0 errors" in every state below, on every screen of the matrix.
--
-- States: the base with no window open, each window (station panel, Launch Console, Welcome Back,
-- Observatory, ...) open, and in flight.
-- Matrix (Device Simulator, ActualResolution): 667x375, 844x390, 932x430, 1024x768, 1920x1080.
--
-- What it checks, on the live PlayerGui:
--  a. Overlap: two clickable elements (GuiButtons, plus TextBoxes) from DIFFERENT ScreenGuis may not
--     overlap by more than 2 px each way. "Clickable" = Visible itself and every ancestor, its
--     ScreenGui Enabled, not fully transparent (a CanvasGroup at GroupTransparency >= 0.99 hides
--     its children). A HitPad child (PanelLayout.padHit) counts as part of its button.
--     A full-screen click catcher (>= 90 % of the screen, e.g. a modal backdrop) is skipped: it is
--     meant to sit over everything below its window.
--  b. Off screen: every clickable element lies inside the screen (2 px slack).
--  c. Safe area: in a ScreenGui with CoreUISafeInsets / DeviceSafeInsets every clickable element
--     lies inside that gui (the safe area; 2 px slack). In a gui that ignores the inset (top bar
--     items, e.g. the sky event chip) an element above the safe area must lie inside
--     GuiService.TopbarInset, i.e. never on the Roblox menu / chat / mic buttons.
--  d. Warning (not an error): a clickable element smaller than 44 x 44 screen px (its HitPad
--     included). Listed so close buttons can be checked against the 44 px rule.
-- Roblox's own guis (TouchGui and anything not under PlayerGui) are ignored.
-- Read-only: it creates one probe ScreenGui to measure the screen and removes it again.

local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")

local SLACK = 2
local MIN_TARGET = 44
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

local function rectOf(o: GuiObject)
	local p, s = o.AbsolutePosition, o.AbsoluteSize
	return { x1 = p.X, y1 = p.Y, x2 = p.X + s.X, y2 = p.Y + s.Y }
end

local function grow(r, o: GuiObject)
	local pad = o:FindFirstChild("HitPad")
	if pad and pad:IsA("GuiObject") and pad.Visible then
		local q = rectOf(pad)
		r.x1, r.y1 = math.min(r.x1, q.x1), math.min(r.y1, q.y1)
		r.x2, r.y2 = math.max(r.x2, q.x2), math.max(r.y2, q.y2)
	end
	return r
end

local function shown(o: GuiObject, sg: ScreenGui): boolean
	local node: Instance? = o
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

local function short(o: Instance): string
	return (string.gsub(o:GetFullName(), "^.-PlayerGui%.", ""))
end

-- collect the clickable elements
local items = {}
local screenArea = screenSize.X * screenSize.Y
for _, sg in pg:GetChildren() do
	if sg:IsA("ScreenGui") and sg.Enabled and not IGNORE_GUIS[sg.Name] then
		for _, o in sg:GetDescendants() do
			if (o:IsA("GuiButton") or o:IsA("TextBox")) and o.Name ~= "HitPad" and shown(o, sg) then
				local r = grow(rectOf(o), o)
				local w, h = r.x2 - r.x1, r.y2 - r.y1
				if w >= 1 and h >= 1 then
					table.insert(items, {
						o = o,
						sg = sg,
						r = r,
						w = w,
						h = h,
						backdrop = w * h >= BACKDROP_SHARE * screenArea,
					})
				end
			end
		end
	end
end

local errors, warnings = {}, {}
local function err(s: string)
	table.insert(errors, s)
end
local function warnLine(s: string)
	table.insert(warnings, s)
end

local function fmt(r): string
	return string.format("(%d,%d)-(%d,%d)", r.x1, r.y1, r.x2, r.y2)
end

-- a. overlaps between different ScreenGuis
for i = 1, #items do
	local a = items[i]
	for j = i + 1, #items do
		local b = items[j]
		if a.sg ~= b.sg and not a.backdrop and not b.backdrop then
			local ox = math.min(a.r.x2, b.r.x2) - math.max(a.r.x1, b.r.x1)
			local oy = math.min(a.r.y2, b.r.y2) - math.max(a.r.y1, b.r.y1)
			if ox > SLACK and oy > SLACK then
				err(
					string.format(
						"overlap %dx%d: %s %s  <->  %s %s",
						ox,
						oy,
						short(a.o),
						fmt(a.r),
						short(b.o),
						fmt(b.r)
					)
				)
			end
		end
	end
end

-- b./c. screen, safe area, top bar
local sx1, sy1 = screenPos.X, screenPos.Y
local sx2, sy2 = sx1 + screenSize.X, sy1 + screenSize.Y
local topbar = GuiService.TopbarInset -- screen px from the screen's top-left
local tb = {
	x1 = sx1 + topbar.Min.X,
	y1 = sy1 + topbar.Min.Y,
	x2 = sx1 + topbar.Max.X,
	y2 = sy1 + topbar.Max.Y,
}
for _, it in items do
	local r = it.r
	if r.x1 < sx1 - SLACK or r.y1 < sy1 - SLACK or r.x2 > sx2 + SLACK or r.y2 > sy2 + SLACK then
		err(
			string.format(
				"off screen: %s %s (screen %s)",
				short(it.o),
				fmt(r),
				fmt({ x1 = sx1, y1 = sy1, x2 = sx2, y2 = sy2 })
			)
		)
	end
	local insets = it.sg.ScreenInsets
	local safeGui = not it.sg.IgnoreGuiInset
		and (insets == Enum.ScreenInsets.CoreUISafeInsets or insets == Enum.ScreenInsets.DeviceSafeInsets)
	if safeGui then
		local g = rectOf(it.sg)
		if r.x1 < g.x1 - SLACK or r.y1 < g.y1 - SLACK or r.x2 > g.x2 + SLACK or r.y2 > g.y2 + SLACK then
			err(string.format("outside the safe area: %s %s (safe %s)", short(it.o), fmt(r), fmt(g)))
		end
	elseif r.y1 < tb.y2 - SLACK then
		-- in the top bar's band: must stay inside the free part
		if r.x1 < tb.x1 - SLACK or r.x2 > tb.x2 + SLACK or r.y1 < tb.y1 - SLACK then
			err(string.format("on Roblox's top bar buttons: %s %s (free %s)", short(it.o), fmt(r), fmt(tb)))
		end
	end
	-- d. small targets
	if not it.backdrop and (it.w < MIN_TARGET - 0.5 or it.h < MIN_TARGET - 0.5) then
		warnLine(string.format("target under %d px: %s %dx%d", MIN_TARGET, short(it.o), it.w, it.h))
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
