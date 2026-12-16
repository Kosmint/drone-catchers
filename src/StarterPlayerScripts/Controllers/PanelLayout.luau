--!strict
-- PanelLayout (phone test 2026-12-03, K3): one sizing rule for every panel.
--   * bindScale(sg, trove): the ScreenGui keeps to the Roblox safe area (CoreUISafeInsets: under
--     the top bar, clear of the notch) and gets a UIScale of
--     clamp(min(vp.X / 1280, vp.Y / 720), 0.65, 1.25): the HUD's rule, so 1 logical px is the same
--     on every screen.
--   * fit(panel, minSize, maxSize, margin?): the panel's UISizeConstraint, clamped so the panel
--     always fits inside the safe area at the current scale. With a UIScale on the ScreenGui its
--     children see a logical screen of safe / scale, so MaxSize = min(maxSize, safe / scale - 2 *
--     margin) and MinSize never beats MaxSize. A panel that ends up smaller than its design
--     scrolls its content (each panel's body is a ScrollingFrame).
--   * fitTo(panel, sizeOf) (#905): the panel's Size in offset = sizeOf(logical safe area), now and on
--     every refit (no UISizeConstraint); returns a refresh for content-driven sizes. PanelKit uses it
--     with PanelRules.listSize (list) and PanelRules.smallSizeXY (small).
--   * padHit(button, onActivated, minSize?, grow?): a small button keeps its look but gets an
--     invisible touch area of at least minSize logical px (68 -> 44 real px at the 0.65 floor),
--     centred, or grown only up / down when a neighbour sits right next to it.
-- Both follow viewport changes (rotation, window resize) until the trove is cleaned.

local GuiService = game:GetService("GuiService")

local PanelLayout = {}

PanelLayout.DESIGN = Vector2.new(1280, 720)
PanelLayout.MIN_SCALE = 0.65
PanelLayout.MAX_SCALE = 1.25
PanelLayout.MARGIN = 8 -- logical px kept free around a panel
PanelLayout.MIN_HIT = 68 -- logical px: 44 real px at the 0.65 scale floor

-- Full-screen dim behind a panel (#860). A ScreenGui in CoreUISafeInsets ends at the safe area, so a
-- backdrop sized (1, 1) leaves the top bar / notch / side strips bright. A backdrop that is huge and
-- centred on the ScreenGui spills past the safe area on every side (GuiObjects aren't clipped by
-- their ScreenGui), so it covers the whole screen; the panel keeps its safe-area place. Spread the
-- three into the backdrop's properties: AnchorPoint, Position, Size.
-- The full cover relies on Roblox's default ScreenGui.SafeAreaCompatibility = FullscreenExtension
-- (with None the side strips come back): don't turn it off.
-- Never parent a panel sized by scale to a cover: it would grow to its max size. Put the cover on a
-- child backdrop and keep the panel's parent at (1, 1).
PanelLayout.COVER_ANCHOR = Vector2.new(0.5, 0.5)
PanelLayout.COVER_POSITION = UDim2.fromScale(0.5, 0.5)
PanelLayout.COVER_SIZE = UDim2.fromOffset(8000, 8000) -- logical px: 5200 real px even at the 0.65 floor

type TroveLike = any

type Fitted = { panel: GuiObject, constraint: UISizeConstraint, min: Vector2, max: Vector2, margin: number }
type Sized = { panel: GuiObject, sizeOf: (safe: Vector2) -> Vector2 }
type Entry = { scale: UIScale, fitted: { Fitted }, sized: { Sized } }

local entries: { [ScreenGui]: Entry } = setmetatable({}, { __mode = "k" }) :: any

function PanelLayout.scaleFor(vp: Vector2): number
	return math.clamp(
		math.min(vp.X / PanelLayout.DESIGN.X, vp.Y / PanelLayout.DESIGN.Y),
		PanelLayout.MIN_SCALE,
		PanelLayout.MAX_SCALE
	)
end

-- the logical size a child of `sg` can use (safe area / scale)
function PanelLayout.logicalSize(sg: ScreenGui): Vector2
	local e = entries[sg]
	local s = if e then e.scale.Scale else 1
	local size = sg.AbsoluteSize
	if size.X < 1 or size.Y < 1 then
		-- not in PlayerGui yet: the viewport until AbsoluteSize arrives (refit runs again then)
		local cam = workspace.CurrentCamera
		size = if cam then cam.ViewportSize else PanelLayout.DESIGN
	end
	return size / math.max(s, 0.01)
end

local function refit(sg: ScreenGui, f: Fitted)
	local room = PanelLayout.logicalSize(sg) - Vector2.new(2 * f.margin, 2 * f.margin)
	local maxX = math.max(1, math.min(f.max.X, room.X))
	local maxY = math.max(1, math.min(f.max.Y, room.Y))
	-- MinSize first to zero, so a MaxSize below the old MinSize is never refused
	f.constraint.MinSize = Vector2.zero
	f.constraint.MaxSize = Vector2.new(maxX, maxY)
	f.constraint.MinSize = Vector2.new(math.min(f.min.X, maxX), math.min(f.min.Y, maxY))
end

local function resize(sg: ScreenGui, z: Sized)
	local size = z.sizeOf(PanelLayout.logicalSize(sg))
	z.panel.Size = UDim2.fromOffset(math.max(1, size.X), math.max(1, size.Y))
end

local function refitAll(sg: ScreenGui)
	local e = entries[sg]
	if not e then
		return
	end
	for i = #e.fitted, 1, -1 do
		local f = e.fitted[i]
		if f.panel.Parent then
			refit(sg, f)
		else
			table.remove(e.fitted, i) -- a rebuilt panel's old entry
		end
	end
	for i = #e.sized, 1, -1 do
		local z = e.sized[i]
		if z.panel.Parent then
			resize(sg, z)
		else
			table.remove(e.sized, i)
		end
	end
end

function PanelLayout.bindScale(sg: ScreenGui, trove: TroveLike): UIScale
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	local existing = entries[sg]
	if existing then
		return existing.scale
	end
	local uiScale = Instance.new("UIScale")
	uiScale.Name = "PanelScale"
	uiScale.Parent = sg
	entries[sg] = { scale = uiScale, fitted = {}, sized = {} }
	trove:Add(uiScale)

	local camConn: RBXScriptConnection? = nil
	local function rescale()
		local cam = workspace.CurrentCamera
		if cam then
			uiScale.Scale = PanelLayout.scaleFor(cam.ViewportSize)
		end
		refitAll(sg)
	end
	local function bindCamera()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			camConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
		end
		rescale()
	end
	trove:Add(function()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		entries[sg] = nil
	end)
	trove:Connect(workspace:GetPropertyChangedSignal("CurrentCamera"), bindCamera)
	-- the safe area moves on its own too (top bar, rotation): refit on every size change
	trove:Connect(sg:GetPropertyChangedSignal("AbsoluteSize"), function()
		refitAll(sg)
	end)
	bindCamera()
	return uiScale
end

-- Clamp `panel` (a child of a bindScale'd ScreenGui, any depth) to fit the safe area. Reuses the
-- panel's UISizeConstraint when it has one.
function PanelLayout.fit(panel: GuiObject, minSize: Vector2, maxSize: Vector2, margin: number?): UISizeConstraint
	local constraint = panel:FindFirstChildOfClass("UISizeConstraint")
	if not constraint then
		local c = Instance.new("UISizeConstraint")
		c.Parent = panel
		constraint = c
	end
	local cons = constraint :: UISizeConstraint
	local sg = panel:FindFirstAncestorOfClass("ScreenGui")
	local f: Fitted =
		{ panel = panel, constraint = cons, min = minSize, max = maxSize, margin = margin or PanelLayout.MARGIN }
	if sg then
		local e = entries[sg]
		if e then
			table.insert(e.fitted, f)
			panel.Destroying:Once(function()
				local i = table.find(e.fitted, f)
				if i then
					table.remove(e.fitted, i)
				end
			end)
		else
			warn("[PanelLayout] fit before bindScale: " .. panel:GetFullName())
		end
		refit(sg, f)
	else
		warn("[PanelLayout] fit on a panel outside a ScreenGui: " .. panel:GetFullName())
		cons.MinSize, cons.MaxSize = minSize, maxSize
	end
	return cons
end

-- Size `panel` (a child of a bindScale'd ScreenGui, any depth) in offset from the logical safe area:
-- panel.Size = sizeOf(safe), now and on every viewport / rotation / safe-area change, until the
-- panel or the ScreenGui's trove goes. sizeOf must already keep the panel inside `safe`.
-- Returns a function that sizes the panel again now (for a sizeOf that also depends on its content).
function PanelLayout.fitTo(panel: GuiObject, sizeOf: (safe: Vector2) -> Vector2): () -> ()
	local sg = panel:FindFirstAncestorOfClass("ScreenGui")
	if not sg then
		warn("[PanelLayout] fitTo on a panel outside a ScreenGui: " .. panel:GetFullName())
		return function() end
	end
	local screen = sg :: ScreenGui
	local z: Sized = { panel = panel, sizeOf = sizeOf }
	local e = entries[sg]
	if e then
		table.insert(e.sized, z)
		panel.Destroying:Once(function()
			local i = table.find(e.sized, z)
			if i then
				table.remove(e.sized, i)
			end
		end)
	else
		warn("[PanelLayout] fitTo before bindScale: " .. panel:GetFullName())
	end
	resize(screen, z)
	return function()
		if panel.Parent then
			resize(screen, z)
		end
	end
end

-- Give a small button a touch area of at least `minSize` logical px without changing its look: an
-- invisible button centred on top of it fires `onActivated`. Use for close buttons that can't grow
-- (a header too short for a 68 px X).
-- `grow` picks where a short button's pad goes when a neighbour sits right next to it: "up" keeps
-- the bottom edge (the pad grows upwards only), "down" keeps the top edge. Default: centred.
function PanelLayout.padHit(
	button: GuiButton,
	onActivated: (...any) -> (),
	minSize: (number | Vector2)?,
	grow: ("up" | "down")?
): TextButton
	-- a Vector2 sets the pad's minimum width and height apart (stacked buttons: PanelRules.padSize)
	local minV: Vector2 = if typeof(minSize) == "Vector2"
		then minSize
		else Vector2.new(minSize or PanelLayout.MIN_HIT, minSize or PanelLayout.MIN_HIT)
	local m = minV.Y
	local pad = Instance.new("TextButton")
	pad.Name = "HitPad"
	pad.Text = ""
	pad.BackgroundTransparency = 1
	pad.AutoButtonColor = false
	pad.Selectable = false -- no extra invisible gamepad stop
	-- With a grow side and an offset-sized button, the pad is only the extra strip above / below,
	-- so the button keeps its own taps and press feedback (tint, pop).
	local extra = m - button.Size.Y.Offset
	if grow and button.Size.Y.Scale == 0 and extra > 0 then
		pad.AnchorPoint = Vector2.new(0.5, if grow == "up" then 1 else 0)
		-- the button's UIPadding (if any) also insets the pad: undo it, so the strip spans the
		-- button's full width and touches its real top / bottom edge
		local inset = button:FindFirstChildOfClass("UIPadding")
		local l = if inset then inset.PaddingLeft.Offset else 0
		local r = if inset then inset.PaddingRight.Offset else 0
		local t = if inset then inset.PaddingTop.Offset else 0
		local b = if inset then inset.PaddingBottom.Offset else 0
		pad.Size = UDim2.new(1, l + r, 0, extra)
		pad.Position = UDim2.new(0.5, (r - l) / 2, if grow == "up" then 0 else 1, if grow == "up" then -t else b)
		pad.ZIndex = button.ZIndex
		pad.Parent = button
		pad.Activated:Connect(onActivated)
		return pad
	end
	pad.AnchorPoint = Vector2.new(0.5, 0.5)
	pad.Position = UDim2.fromScale(0.5, 0.5)
	pad.Size = UDim2.fromScale(1, 1)
	pad.ZIndex = button.ZIndex + 1
	local minimum = Instance.new("UISizeConstraint")
	minimum.MinSize = minV
	minimum.Parent = pad
	pad.Parent = button
	pad.Activated:Connect(onActivated)
	return pad
end

-- Named screen areas (phone test E5): each has exactly one owner, so nothing else is placed there
-- later. Add a row here before putting something new in one of these places.
PanelLayout.AREAS = {
	-- the free part of Roblox's top bar (GuiService.TopbarInset): never over the menu / chat / mic
	TopbarFree = "SkyEventChip",
} :: { [string]: string }

function PanelLayout.claimArea(area: string, owner: string)
	local o = PanelLayout.AREAS[area]
	if o ~= owner then
		warn(string.format("[PanelLayout] %s wants area %s, which belongs to %s", owner, area, tostring(o)))
	end
end

-- The free part of Roblox's top bar in screen pixels (a ScreenGui with IgnoreGuiInset = true and
-- ScreenInsets = None), shrunk by `marginX` / `marginY`. Changes with the visible Roblox buttons:
-- listen to GuiService:GetPropertyChangedSignal("TopbarInset").
function PanelLayout.topbarFree(marginX: number, marginY: number): Rect
	local r = GuiService.TopbarInset
	return Rect.new(r.Min.X + marginX, r.Min.Y + marginY, r.Max.X - marginX, r.Max.Y - marginY)
end

return PanelLayout
