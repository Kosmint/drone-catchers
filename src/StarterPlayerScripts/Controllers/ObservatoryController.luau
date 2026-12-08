--!strict
-- ObservatoryController (Stage 8 #286): the Observatory station (plan/00_GAME_DESIGN.md §4b).
-- Walk into Workspace.Plots.<n>.Observatory and use the indoor Interior.SkyMapWall ("Sky Map"
-- prompt; observing happens only inside, there is no outdoor console) -> the telescope shot (TelescopeShot, #354: through
-- the tube, out of Lens.SkyCam, up into a starry sky you can look around in), and the sky map panel opens:
--   * the zones of the chapter stacked like the flight column (top = Edge of Space), the active
--     Sky Event glows in its zone with the time left; tap a zone to observe it (#401): the
--     eyepiece beside the panel (TelescopeView) shows that zone's sky and its event, live
--   * the chapter: the player's highest open one (Stats.maxChapter); CH 1 / CH 2 tabs when more
--     than one is open
--   * the next SkyEvents.upcomingCount events with countdowns
--   * "Today's rare sighting": the rarest creature an event in the next hour boosts
-- The wall screen (Interior.SkyMapWall > SurfaceGui "SkyMap") is the live event calendar.
-- Interior.ObservationWall > SurfaceGui "RareSightings" (cloned into PlayerGui, Adornee = wall) shows the local player's
-- rarest caught species. Each player sees their own collection on every plot's wall.
-- No remotes: the schedule is pure (SkyEventSchedule over workspace:GetServerTimeNow()), so the
-- countdowns match the HUD chip. Closes via X / Esc / B only (PanelClose).
-- Attachment used (optional): Observatory.Lens.SkyCam.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Chapters = require(Shared.Config.Chapters)
local CollectionRules = require(Shared.CollectionRules)
local CreatureLook = require(Shared.CreatureLook)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local SkyEventArt = require(Shared.Config.SkyEventArt)
local SkyEvents = require(Shared.Config.SkyEvents)
local ObservatoryRules = require(Shared.ObservatoryRules)
local SkyEventSchedule = require(Shared.SkyEventSchedule)
local SkyEventPreview = require(Shared.SkyEventPreview)
local StationRules = require(Shared.StationRules)
local Stats = require(Shared.Stats)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)
local TelescopeShot = require(Controllers.TelescopeShot)
local TelescopeView = require(Controllers.TelescopeView)
local TechUnlockController = require(Controllers.TechUnlockController)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local ObservatoryController = {}

local STATION_ID = "Observatory"
local STATION = Base.stationById[STATION_ID]
-- the chapter the panel shows (#401): the player's highest open one on open, switchable with tabs
local chapter = 1

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	amber = Color3.fromRGB(255, 184, 77),
}

-- band colours of the zones, top to bottom like the flight column (night -> day)
local ZONE_COLORS: { [string]: Color3 } = {
	EdgeOfSpace = Color3.fromRGB(26, 24, 66),
	SunsetHeights = Color3.fromRGB(88, 46, 86),
	LowSky = Color3.fromRGB(38, 92, 138),
	-- Chapter 2 (#401)
	AsteroidBelt = Color3.fromRGB(70, 44, 40),
	MoonApproach = Color3.fromRGB(44, 44, 70),
	LowOrbit = Color3.fromRGB(18, 40, 96),
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local prompts: { ProximityPrompt } = {}
type SavedCamera = { type: Enum.CameraType, cframe: CFrame, fov: number }
local cameraTrove: any = nil
local savedCamera: SavedCamera? = nil
local shotRelease: ((number) -> ())? = nil -- fades the telescope shot out during the return
local fadingTrove: any = nil -- a shot that is still fading out (cleaned at once on a re-open)
local returnConn: RBXScriptConnection? = nil -- the 0.5 s camera return in progress...
local returning: SavedCamera? = nil -- ...and the camera state it is heading back to
-- the way back from the sky into the dome: the lens, then the back of the tube (the shot in reverse)
local returnVia: { Vector3 }? = nil
local returnAxis: Vector3? = nil -- the lens axis (out of the telescope)
-- eased progress at each point, by point count: (sky, lens, tube back, player), (tube, back, player)
local RETURN_KNOTS = { [2] = { 0, 1 }, [3] = { 0, 0.4, 1 }, [4] = { 0, 0.35, 0.6, 1 } }
local RETURN_SECONDS = 0.5
-- panel layout (phone test E2): title + sub line, then the CH tabs row (2+ chapters), then the map
local TABS_Y, TABS_H = 50, 36
local BODY_Y, BODY_Y_TABS = 66, 94
local VIEW_MIN_H = 380 -- below this the map scrolls instead of squeezing its rows
local panelView: any = nil
local wallView: any = nil
local wallFor: SurfaceGui? = nil
local updateRareWall: () -> ()
local eyepiece: TelescopeView.View? = nil -- the round telescope view beside the panel (#401)
local subLabel: TextLabel? = nil
local chapterTabs: { [number]: TextButton } = {}
local wallChapter = 0 -- the chapter the wall screen was built for

local function make(class: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(class)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if children then
		for _, c in children do
			c.Parent = inst
		end
	end
	return inst
end

local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextTruncate = props.TextTruncate or Enum.TextTruncate.AtEnd
	return make("TextLabel", props)
end

-- the width a label() needs for `text` at `size` (GothamBold, the label font)
local function textWidth(text: string, size: number): number
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, Enum.Font.GothamBold, Vector2.new(4000, 200))
	end)
	return math.ceil((if ok then v.X else #text * size * 0.6) + 2)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function eventColor(id: string): Color3
	return SkyEventArt.colors[id] or C.cyan
end

local function eventName(id: string): string
	local e = SkyEvents.byId[id]
	return if e then e.name else id
end

-- the zone rows of a chapter, with the Studio-only SkyEventPreview fake in its zone (like the HUD chip)
local function zoneRowsAt(ch: number, now: number): { ObservatoryRules.ZoneRow }
	local rows = ObservatoryRules.zoneRows(ch, now)
	local fake = SkyEventPreview.occurrence(now)
	if fake and fake.chapter == ch then
		for _, r in rows do
			if r.zoneId == fake.zone then
				r.active = fake
			end
		end
	end
	return rows
end

-- the highest chapter this player has opened (its tech's chapter)
local function openChapter(): number
	return Stats.maxChapter(DataController.get())
end

local function zoneName(zoneId: string): string
	local z = Chapters.zoneById[zoneId]
	return if z then z.name else zoneId
end

----------------------------------------------------------------------------
-- sky map view (used by the panel and the wall screen)
----------------------------------------------------------------------------
type View = { update: (now: number) -> (), destroy: () -> () }

-- Builds the zone bands + upcoming list + rare hint into `parent`. `big` = text scale for the wall.
-- `onSelect(zone, activeEventId?)` (the panel's eyepiece) fires when the observed zone or its event changes.
local function createView(parent: Instance, textScale: number, onSelect: ((string, string?) -> ())?): View
	local root = make("Frame", {
		Name = "SkyMapView",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = parent,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = root,
	})
	make("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		Parent = root,
	})
	local function ts(n: number): number
		return math.floor(n * textScale)
	end

	-- zone bands
	local bands = make("Frame", {
		Name = "Bands",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.46),
		LayoutOrder = 1,
		Parent = root,
	})
	make("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = bands,
	})
	local zoneRows = zoneRowsAt(chapter, workspace:GetServerTimeNow())
	-- quietPos/quietSize: the event column with no icon and no timer; activePos/activeSize: after the
	-- icon and clear of the countdown (refresh switches between them)
	type Band = {
		frame: Frame,
		stroke: UIStroke,
		icon: ImageLabel,
		title: TextLabel,
		timer: TextLabel,
		quietPos: UDim2,
		quietSize: UDim2,
		activePos: UDim2,
		activeSize: UDim2,
	}
	local bandOf: { [string]: Band } = {}
	-- the panel observes a zone at once: the one with an event on, else the highest
	local selectedZone: string? = nil
	if onSelect then
		for _, row in zoneRows do
			if row.active and not selectedZone then
				selectedZone = row.zoneId
			end
		end
		selectedZone = selectedZone or (if zoneRows[1] then zoneRows[1].zoneId else nil)
	end
	local detail: TextLabel
	local refresh: (now: number) -> ()
	for i, row in zoneRows do
		local frame = make("Frame", {
			Name = row.zoneId,
			BackgroundColor3 = ZONE_COLORS[row.zoneId] or C.inset,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 1 / #zoneRows, -8 * (#zoneRows - 1) / #zoneRows),
			LayoutOrder = i,
			Parent = bands,
		}, { corner(8) })
		local stroke = make("UIStroke", {
			Color = C.muted,
			Thickness = 1,
			Transparency = 0.7,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = frame,
		})
		-- (phone test E2) the zone name is never cut: its column is as wide as the name; the event
		-- name takes what is left and shortens first, the timer keeps a fixed column on the right
		local nameW = textWidth(row.name, ts(15))
		local timerW = textWidth("88m 88s left", ts(15))
		local iconW = ts(26)
		label({
			Name = "Zone",
			Text = row.name,
			TextSize = ts(15),
			TextTruncate = Enum.TextTruncate.None,
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(0, nameW, 1, 0),
			Parent = frame,
		})
		local eventX = 12 + nameW + 10
		local icon = make("ImageLabel", {
			Name = "Icon",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, eventX, 0.5, 0),
			Size = UDim2.fromOffset(iconW, iconW),
			Visible = false,
			Parent = frame,
		})
		local quietPos, quietSize = UDim2.fromOffset(eventX, 0), UDim2.new(1, -(eventX + 12), 1, 0)
		local activePos = UDim2.fromOffset(eventX + iconW + 6, 0)
		local activeSize = UDim2.new(1, -(eventX + iconW + 6 + timerW + 18), 1, 0)
		local title = label({
			Name = "Event",
			Text = "Quiet sky",
			TextSize = ts(14),
			TextColor3 = C.muted,
			Position = quietPos,
			Size = quietSize,
			Parent = frame,
		})
		local timer = label({
			Name = "Timer",
			Text = "",
			TextSize = ts(15),
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 0),
			Size = UDim2.new(0, timerW, 1, 0),
			Parent = frame,
		})
		bandOf[row.zoneId] = {
			frame = frame,
			stroke = stroke,
			icon = icon,
			title = title,
			timer = timer,
			quietPos = quietPos,
			quietSize = quietSize,
			activePos = activePos,
			activeSize = activeSize,
		}
		-- tapping a zone selects it (detail line below); it stays selected until another tap
		local hit = make("TextButton", {
			Name = "Select",
			Text = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 5,
			Parent = frame,
		})
		hit.Activated:Connect(function()
			selectedZone = row.zoneId
			refresh(workspace:GetServerTimeNow())
		end)
	end

	detail = label({
		Name = "Detail",
		Text = "",
		TextSize = ts(13),
		TextColor3 = C.cyan,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Size = UDim2.new(1, 0, 0, ts(34)),
		LayoutOrder = 2,
		Parent = root,
	})

	-- upcoming
	label({
		Text = "COMING UP",
		TextSize = ts(12),
		TextColor3 = C.muted,
		Size = UDim2.new(1, 0, 0, ts(16)),
		LayoutOrder = 3,
		Parent = root,
	})
	local listFrame = make("Frame", {
		Name = "Upcoming",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.26),
		LayoutOrder = 4,
		Parent = root,
	})
	make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = listFrame })
	local count = SkyEvents.upcomingCount
	type UpRow = { frame: Frame, name: TextLabel, timer: TextLabel }
	local upRows: { UpRow } = {}
	for i = 1, count do
		local r = make("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 1 / count, -6 * (count - 1) / count),
			LayoutOrder = i,
			Visible = false,
			Parent = listFrame,
		})
		upRows[i] = {
			frame = r,
			name = label({
				Text = "",
				TextSize = ts(14),
				Size = UDim2.fromScale(0.68, 1),
				Parent = r,
			}),
			timer = label({
				Text = "",
				TextSize = ts(14),
				TextXAlignment = Enum.TextXAlignment.Right,
				TextColor3 = C.amber,
				Position = UDim2.fromScale(0.68, 0),
				Size = UDim2.fromScale(0.32, 1),
				Parent = r,
			}),
		}
	end
	local emptyLabel = label({
		Text = "No more events in sight. Check back soon!",
		TextSize = ts(13),
		TextColor3 = C.muted,
		Size = UDim2.fromScale(1, 1),
		Parent = listFrame,
	})

	-- rare sighting hint
	local hint = label({
		Name = "Hint",
		Text = "",
		TextSize = ts(14),
		TextColor3 = C.amber,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Size = UDim2.new(1, 0, 0, ts(34)),
		LayoutOrder = 5,
		Parent = root,
	})

	local upcoming: { any } = {}
	local view: View
	refresh = function(now: number)
		do
			local rows = zoneRowsAt(chapter, now)
			for _, row in rows do
				local b = bandOf[row.zoneId]
				if b then
					local o = row.active
					if o then
						local col = eventColor(o.id)
						b.title.Text = eventName(o.id)
						b.title.TextColor3 = col
						b.timer.Text = ObservatoryRules.countdown(o.endsAt - now) .. " left"
						b.timer.TextColor3 = C.fg
						b.stroke.Color = col
						b.stroke.Thickness = 3
						b.stroke.Transparency = 0.1 + 0.2 * (0.5 + 0.5 * math.sin(now * 3))
						b.icon.Image = SkyEventArt.icons[o.id] or ""
						b.icon.Visible = true
						b.title.Position, b.title.Size = b.activePos, b.activeSize
					else
						b.title.Text = "Quiet sky"
						b.title.TextColor3 = C.muted
						b.timer.Text = ""
						b.stroke.Color = C.muted
						b.stroke.Thickness = 1
						b.stroke.Transparency = 0.7
						b.icon.Visible = false
						b.title.Position, b.title.Size = b.quietPos, b.quietSize
					end
					if row.zoneId == selectedZone then
						b.stroke.Thickness = math.max(b.stroke.Thickness, 3)
						if not o then
							b.stroke.Color = C.cyan
							b.stroke.Transparency = 0.1
						end
					end
				end
			end
			local sel = selectedZone
			if sel == nil then
				detail.Text = "Tap a zone to see its sky events."
			else
				local active: SkyEventSchedule.Occurrence? = nil
				for _, row in rows do
					if row.zoneId == sel then
						active = row.active
					end
				end
				if onSelect then
					onSelect(sel, if active then active.id else nil)
				end
				if active then
					detail.Text = string.format(
						"%s in %s: %s left.",
						eventName(active.id),
						zoneName(sel),
						ObservatoryRules.countdown(active.endsAt - now)
					)
				else
					local nextInZone: SkyEventSchedule.Occurrence? = nil
					for _, o in SkyEventSchedule.upcoming(chapter, now, 20) do
						if o.zone == sel and o.startsAt > now then
							nextInZone = o
							break
						end
					end
					if nextInZone then
						detail.Text = string.format(
							"%s is quiet now. Next: %s in %s.",
							zoneName(sel),
							eventName(nextInZone.id),
							ObservatoryRules.countdown(nextInZone.startsAt - now)
						)
					else
						detail.Text = zoneName(sel) .. " is quiet. No event soon."
					end
				end
			end
			upcoming = ObservatoryRules.upcomingList(chapter, now)
			emptyLabel.Visible = #upcoming == 0
			for i, ur in upRows do
				local o = upcoming[i]
				ur.frame.Visible = o ~= nil
				if o then
					ur.name.Text = eventName(o.id) .. "  ·  " .. zoneName(o.zone)
					ur.name.TextColor3 = eventColor(o.id)
					ur.timer.Text = "in " .. ObservatoryRules.countdown(o.startsAt - now)
				end
			end
			local h = ObservatoryRules.rareHint(chapter, now)
			if h then
				local c = Creatures.byId[h.creatureId]
				local r = if c then Rarities.byId[c.rarity] else nil
				local cname = if c then c.name else h.creatureId
				local rname = if r then r.name else ""
				local when = if h.active then "now" else "in " .. ObservatoryRules.countdown(h.startsAt - now)
				hint.Text = string.format(
					"Today's rare sighting: %s (%s) during %s, %s",
					cname,
					rname,
					eventName(h.eventId),
					when
				)
			else
				hint.Text = "Today's rare sighting: none in the next hour"
			end
		end
	end
	view = {
		update = refresh,
		destroy = function()
			root:Destroy()
		end,
	}
	refresh(workspace:GetServerTimeNow())
	return view
end

----------------------------------------------------------------------------
-- wall screen view: simpler layout, big text, readable from the bench
----------------------------------------------------------------------------
local function createWallView(parent: Instance): View
	-- fixed text size (no TextScaled) so every row matches; derived from the SurfaceGui height
	local height = 230
	if parent:IsA("SurfaceGui") and parent.AbsoluteSize.Y > 0 then
		height = parent.AbsoluteSize.Y
	end
	local rowSize = math.clamp(math.floor(height * 0.085), 8, 100)
	local titleSize = math.clamp(math.floor(height * 0.13), 8, 100)
	local root = make("Frame", {
		Name = "SkyMapWallView",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = parent,
	})
	label({
		Text = "SKY MAP",
		TextSize = titleSize,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = C.cyan,
		Size = UDim2.fromScale(1, 0.15),
		Parent = root,
	})
	local wallCh = openChapter()
	wallChapter = wallCh
	local zoneRows = ObservatoryRules.zoneRows(wallCh, workspace:GetServerTimeNow())
	type Band = { frame: Frame, title: TextLabel }
	local bandOf: { [string]: Band } = {}
	-- flat full-width layers, no corners or strokes: nothing here may look clickable
	for i, row in zoneRows do
		local frame = make("Frame", {
			Name = row.zoneId,
			BackgroundColor3 = ZONE_COLORS[row.zoneId] or C.inset,
			BorderSizePixel = 0,
			Position = UDim2.fromScale(0, 0.16 + (i - 1) * 0.18),
			Size = UDim2.fromScale(1, 0.17),
			Parent = root,
		})
		label({
			Text = row.name,
			TextSize = rowSize,
			TextTruncate = Enum.TextTruncate.None,
			Position = UDim2.fromScale(0.03, 0),
			Size = UDim2.fromScale(0.45, 1),
			Parent = frame,
		})
		local title = label({
			Text = "Quiet sky",
			TextSize = rowSize,
			TextTruncate = Enum.TextTruncate.None,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Right,
			Position = UDim2.fromScale(0.48, 0),
			Size = UDim2.fromScale(0.49, 1),
			Parent = frame,
		})
		bandOf[row.zoneId] = { frame = frame, title = title }
	end
	local upRows: { TextLabel } = {}
	for i = 1, 2 do
		upRows[i] = label({
			Text = "",
			TextSize = rowSize,
			TextTruncate = Enum.TextTruncate.None,
			TextColor3 = C.amber,
			Position = UDim2.fromScale(0.03, 0.72 + (i - 1) * 0.13),
			Size = UDim2.fromScale(0.94, 0.12),
			Parent = root,
		})
	end
	return {
		update = function(now: number)
			for _, row in ObservatoryRules.zoneRows(wallCh, now) do
				local b = bandOf[row.zoneId]
				if b then
					local base = ZONE_COLORS[row.zoneId] or C.inset
					local o = row.active
					if o then
						local col = eventColor(o.id)
						b.title.Text = eventName(o.id) .. " · " .. ObservatoryRules.countdown(o.endsAt - now)
						b.title.TextColor3 = col
						b.frame.BackgroundColor3 = base:Lerp(col, 0.18 + 0.1 * math.sin(now * 3))
					else
						b.title.Text = "Quiet sky"
						b.title.TextColor3 = C.muted
						b.frame.BackgroundColor3 = base
					end
				end
			end
			local upcoming = ObservatoryRules.upcomingList(wallCh, now)
			for i, l in upRows do
				local o = upcoming[i]
				if o then
					l.Text = eventName(o.id) .. " · in " .. ObservatoryRules.countdown(o.startsAt - now)
					l.TextColor3 = eventColor(o.id)
				else
					l.Text = if i == 1 then "No more events soon" else ""
					l.TextColor3 = C.muted
				end
			end
		end,
		destroy = function()
			root:Destroy()
		end,
	}
end

----------------------------------------------------------------------------
-- camera
----------------------------------------------------------------------------
local function findObservatory(): Model?
	local container = PlotLocator.root()
	local m = container and container:FindFirstChild(STATION_ID)
	return if m and m:IsA("Model") then m else nil
end

local function attachmentCFrame(obs: Model, path: { string }): CFrame?
	local inst: Instance? = obs
	for _, name in path do
		inst = inst and inst:FindFirstChild(name)
	end
	if inst and inst:IsA("Attachment") then
		return inst.WorldCFrame
	end
	return nil
end

local function restoreCamera(animated: boolean)
	local trove, release = cameraTrove, shotRelease
	cameraTrove, shotRelease = nil, nil
	local saved = savedCamera
	savedCamera = nil
	local cam = workspace.CurrentCamera
	local tweened = animated and saved ~= nil and cam ~= nil and cam.CameraType == Enum.CameraType.Scriptable
	if trove then
		if tweened and release then
			-- the night sky, tint and exposure fade out during the return (the shot cleans its trove);
			-- if the fade can't start, drop everything at once and put the camera straight back
			fadingTrove = trove
			local rel: (number) -> () = release
			local ok, err = pcall(function()
				rel(RETURN_SECONDS)
			end)
			if not ok then
				warn("[Observatory] return fade failed:", err)
				fadingTrove = nil
				trove:Clean()
				tweened = false
			end
		else
			trove:Clean()
		end
	end
	if not (saved and cam) then
		return
	end
	local function finish()
		cam.CameraType = saved.type
		cam.FieldOfView = saved.fov
	end
	if tweened then
		-- back the way the shot came: sky -> lens -> tube back -> the player's view (a straight line
		-- would cut through the dome's shell and the telescope); the FOV comes back with it
		local from, fromFov = cam.CFrame, cam.FieldOfView
		local to = saved.cframe
		local pts: { Vector3 } = { from.Position }
		local via, axis = returnVia, returnAxis
		if via and axis then
			for _, p in via do
				-- only the points the camera already passed (closed mid-intro: straight back; mid-rush:
				-- back down the tube only)
				if (from.Position - p):Dot(axis) > 0 then
					table.insert(pts, p)
				end
			end
		end
		table.insert(pts, to.Position)
		local knots = RETURN_KNOTS[#pts]
		local t = 0
		local conn: RBXScriptConnection
		conn = RunService.RenderStepped:Connect(function(dt: number)
			t += dt
			local u = math.clamp(t / RETURN_SECONDS, 0, 1)
			local e = u * u * (3 - 2 * u)
			local pos = pts[#pts]
			for i = 1, #pts - 1 do
				if e <= knots[i + 1] then
					pos = pts[i]:Lerp(pts[i + 1], (e - knots[i]) / (knots[i + 1] - knots[i]))
					break
				end
			end
			cam.CFrame = CFrame.new(pos) * from.Rotation:Lerp(to.Rotation, e)
			cam.FieldOfView = fromFov + (saved.fov - fromFov) * e
			if u >= 1 then
				conn:Disconnect()
				returnConn, returning = nil, nil
				finish()
			end
		end)
		returnConn, returning = conn, saved
	else
		finish()
	end
end

-- Runs the telescope shot; calls `onSky` once the camera looks at the sky.
local function playTelescopeCamera(onSky: () -> ())
	local cam = workspace.CurrentCamera
	local obs = findObservatory()
	if not (cam and obs) then
		onSky()
		return
	end
	local lens = attachmentCFrame(obs, { "Lens", "SkyCam" })
	if not lens then
		onSky()
		return
	end
	-- re-opened during the return: stop it and the fade, and keep the camera it was heading back to
	local prior, rc = returning, returnConn
	returnConn, returning = nil, nil
	if rc then
		rc:Disconnect()
	end
	if fadingTrove then
		fadingTrove:Clean()
		fadingTrove = nil
	end
	local trove = Trove.new()
	cameraTrove = trove
	savedCamera = prior or { type = cam.CameraType, cframe = cam.CFrame, fov = cam.FieldOfView }
	cam.CameraType = Enum.CameraType.Scriptable

	-- through the tube, out of the lens and up into the sky above the island (#354)
	local axis = lens.LookVector
	local tube = obs:FindFirstChild("Telescope", true)
	local tubeBack: Vector3? = nil
	if tube and (tube:IsA("BasePart") or tube:IsA("Model")) then
		-- the tube's farthest extent behind the lens, measured along the lens axis (whatever the
		-- part's own axes or the model's shape): the shot starts on the axis at that point
		local cf: CFrame, size: Vector3
		if tube:IsA("Model") then
			cf, size = tube:GetBoundingBox()
		else
			cf, size = (tube :: BasePart).CFrame, (tube :: BasePart).Size
		end
		local extent = math.abs(cf.RightVector:Dot(axis)) * size.X / 2
			+ math.abs(cf.UpVector:Dot(axis)) * size.Y / 2
			+ math.abs(cf.LookVector:Dot(axis)) * size.Z / 2
		local backAlong = (cf.Position - lens.Position):Dot(axis) - extent
		if backAlong < -1 then
			tubeBack = lens.Position + axis * backAlong
		end
	end
	returnVia = { lens.Position, (tubeBack or (lens.Position - axis * 11)) - axis * 2.5 }
	returnAxis = axis
	local ok, result = pcall(TelescopeShot.play, {
		cam = cam,
		trove = trove,
		lens = lens,
		tubeBack = tubeBack,
		skyCf = lens * CFrame.new(0, 0, -6) * CFrame.Angles(math.rad(20), 0, 0) + Vector3.new(0, 24, 0),
		onSky = onSky,
		panel = function(): GuiObject?
			local g = gui
			return if g then g:FindFirstChild("Panel") :: GuiObject? else nil
		end,
	})
	if ok then
		shotRelease = result
	else
		-- never leave the camera stuck (a phone has no X before the panel opens)
		warn("[Observatory] telescope shot failed:", result)
		restoreCamera(false)
		onSky()
	end
end

----------------------------------------------------------------------------
-- panel
----------------------------------------------------------------------------
-- `animated` false = put the camera back at once (respawn); the X / Esc / B pass something else
local function close(animated: any?)
	if not isOpen then
		return
	end
	isOpen = false
	if gui then
		gui.Enabled = false
	end
	if panelView then
		panelView.destroy()
		panelView = nil
	end
	if eyepiece then
		eyepiece.hide()
	end
	restoreCamera(animated ~= false)
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	local sg: ScreenGui = make("ScreenGui", {
		Name = "ObservatoryUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove) -- the panel scale rule + safe area (phone test K3)
	PanelClose.bind(trove, close)

	-- the camera is the backdrop: only a soft vignette strip behind the panel, no full dim
	local panel = make("Frame", {
		Name = "Panel",
		Active = true, -- sinks touches: a drag on the panel doesn't turn the sky behind it
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.71, 0.5), -- right of centre: the eyepiece (#401) sits on the left
		Size = UDim2.fromScale(0.46, 0.9), -- PanelLayout.fit keeps it inside the safe area
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Parent = sg,
	}, {
		corner(14),
		make("UIStroke", { Color = C.cyan, Thickness = 2, Transparency = 0.4 }),
		make("UISizeConstraint", { MinSize = Vector2.new(300, 300), MaxSize = Vector2.new(520, 560) }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 14),
			PaddingBottom = UDim.new(0, 14),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(300, 300), Vector2.new(520, 560)) -- always inside the safe area (phone test K3)
	label({
		Name = "Title",
		Text = "SKY MAP",
		TextSize = 22,
		Size = UDim2.new(1, -72, 0, 28),
		Parent = panel,
	})
	subLabel = label({
		Name = "Sub",
		Text = "",
		TextSize = 14,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, -72, 0, 16),
		Parent = panel,
	})
	-- chapter tabs (only when more than one chapter is open): their own row under the title, so the
	-- title and the sub line keep the full width (phone test E2)
	table.clear(chapterTabs)
	for i = 1, #Chapters.list do
		local tab = make("TextButton", {
			Name = "Chapter" .. i,
			Text = "CH " .. i,
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			TextColor3 = C.muted,
			BackgroundColor3 = C.inset,
			AutoButtonColor = true,
			Position = UDim2.fromOffset((i - 1) * 72, TABS_Y),
			Size = UDim2.fromOffset(64, TABS_H),
			Visible = false,
			Parent = panel,
		}, { corner(10) })
		chapterTabs[i] = tab
		trove:Connect(tab.Activated, function()
			ObservatoryController.showChapter(i)
		end)
	end
	local closeBtn = make("TextButton", {
		Name = "Close",
		Text = "X",
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = C.fg,
		BackgroundColor3 = C.inset,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(60, 60), -- >= 39 px on a phone (0.65 scale)
		Parent = panel,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, close)
	PanelLayout.padHit(closeBtn, close) -- a 44 px touch area on phones, look unchanged

	-- the sky map scrolls when the panel is shorter than the map needs (phone test K3/E2)
	local body: ScrollingFrame = make("ScrollingFrame", {
		Name = "Body",
		Active = true,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, BODY_Y),
		Size = UDim2.new(1, 0, 1, -BODY_Y),
		CanvasSize = UDim2.fromOffset(0, VIEW_MIN_H),
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
		Parent = panel,
	})
	trove:Add(body)
	local function fitCanvas()
		local s = PanelLayout.logicalSize(sg)
		local scale = if s.Y > 0 then sg.AbsoluteSize.Y / s.Y else 1
		local h = body.AbsoluteSize.Y / math.max(scale, 0.01)
		-- offsets only: a scale CanvasSize under the UIScale is scaled twice (measured: 547 px window, 665 px canvas)
		body.CanvasSize = UDim2.fromOffset(0, math.max(math.floor(h), VIEW_MIN_H))
	end
	trove:Connect(body:GetPropertyChangedSignal("AbsoluteSize"), fitCanvas)
	fitCanvas()

	-- the eyepiece: what the telescope sees in the picked zone (#401)
	local ep = TelescopeView.new(sg)
	eyepiece = ep
	-- on a narrow screen the eyepiece shrinks into the room left of the panel, never under it
	trove:Add(ep.fitBeside(panel))
	trove:Add(function()
		ep.destroy()
		if eyepiece == ep then
			eyepiece = nil
		end
	end)

	sg.Parent = player:WaitForChild("PlayerGui")

	-- countdowns tick while the panel is open (started after parenting: the loop ends once sg has no parent)
	task.spawn(function()
		while sg.Parent and guiTrove == trove do
			task.wait(0.25)
			if isOpen and panelView then
				local view = panelView
				local ok, err = pcall(function()
					view.update(workspace:GetServerTimeNow())
				end)
				if not ok then
					warn("[Observatory] panel update failed:", err)
				end
			end
		end
	end)
	return sg
end

function ObservatoryController.open()
	if isOpen or not isAtBase() or TechUnlockController.isPlaying() then
		return -- not during the Propulsion Tech show (it owns the camera and LAUNCH)
	end
	if not StationRules.unlocked(DataController.get(), STATION_ID) then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	isOpen = true
	chapter = openChapter()
	-- StationOpened covers the base (ModalState): LAUNCH and the picker hide under the panel
	BaseEvents.StationOpened:Fire(STATION_ID)
	playTelescopeCamera(function()
		if not isOpen then
			return
		end
		-- the panel must appear, or the player is left on the sky with no X (phone): on any error,
		-- close at once (camera straight back)
		local ok, err = pcall(function()
			ObservatoryController.showChapter(chapter)
			sg.Enabled = true
		end)
		if not ok then
			warn("[Observatory] panel failed:", err)
			close(false)
		end
	end)
end

-- (Re)build the panel's sky map for chapter `ch` (the open panel's tabs call it too).
function ObservatoryController.showChapter(ch: number)
	local sg = gui
	if not (sg and isOpen) then
		return
	end
	local maxCh = openChapter()
	chapter = math.clamp(math.floor(ch), 1, maxCh)
	local panel = sg:FindFirstChild("Panel")
	local body = panel and panel:FindFirstChild("Body")
	if panelView then
		panelView.destroy()
		panelView = nil
	end
	if body then
		local ep = eyepiece
		panelView = createView(body, 1, function(zoneId: string, eventId: string?)
			if ep then
				-- an eyepiece error must never stop the panel's countdowns
				local show: (number, string, string?) -> () = ep.show
				local shownCh = chapter
				local ok, err = pcall(function()
					show(shownCh, zoneId, eventId)
				end)
				if not ok then
					warn("[Observatory] eyepiece failed:", err)
				end
			end
		end)
	end
	local sub = subLabel
	if sub then
		sub.Text = Chapters.get(chapter).name .. " · live, same for every player"
	end
	-- the tabs row only takes room when it shows
	local withTabs = maxCh >= 2
	if body then
		local y = if withTabs then BODY_Y_TABS else BODY_Y
		local b = body :: GuiObject
		b.Position = UDim2.fromOffset(0, y)
		b.Size = UDim2.new(1, 0, 1, -y)
	end
	for i, tab in chapterTabs do
		tab.Visible = withTabs and i <= maxCh
		local sel = i == chapter
		tab.BackgroundColor3 = if sel then C.cyan else C.inset
		tab.TextColor3 = if sel then C.panel else C.muted
	end
end

function ObservatoryController.close()
	close()
end

function ObservatoryController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- wall screen (Interior.SkyMapWall > SurfaceGui "SkyMap")
----------------------------------------------------------------------------
local function updateWall()
	local obs = findObservatory()
	local interior = obs and obs:FindFirstChild("Interior")
	local wall = interior and interior:FindFirstChild("SkyMapWall")
	local sgui = wall and wall:FindFirstChild("SkyMap")
	if not (sgui and sgui:IsA("SurfaceGui") and wall and wall:IsA("BasePart")) then
		return
	end
	local cam = workspace.CurrentCamera
	if cam and (cam.CFrame.Position - wall.Position).Magnitude > 150 then
		return -- too far to see it: save the work
	end
	if wallFor ~= sgui or not wallView or wallChapter ~= openChapter() then
		if wallView then
			wallView.destroy()
		end
		for _, child in sgui:GetChildren() do
			child:Destroy() -- clear the Studio placeholder
		end
		wallFor = sgui
		wallView = createWallView(sgui)
	end
	wallView.update(workspace:GetServerTimeNow())
end

----------------------------------------------------------------------------
-- rare sightings wall (Interior.ObservationWall > SurfaceGui "RareSightings" > Slots.Slot1..6)
-- The local player's rarest caught species: rarity rank (high first), then first catch (early first).
----------------------------------------------------------------------------
local RARE_SLOTS = 6
-- ViewportFrames don't render in a SurfaceGui that lives on a Workspace part, so the wall's
-- SurfaceGui is cloned into PlayerGui (Adornee = the wall) and the original is hidden locally.
local rareGui: SurfaceGui? = nil
local rareWall: BasePart? = nil
local rareDirty = true

local function rarestSpecies(): { Creatures.Creature }
	local data = DataController.get()
	local collection = if data and typeof(data.collection) == "table" then data.collection else nil
	local found: { { creature: Creatures.Creature, rank: number, first: number } } = {}
	for _, c in Creatures.list do
		local entry = if c.pet then nil else CollectionRules.entryOf(collection, c.id)
		if entry then
			local r = Rarities.byId[c.rarity]
			table.insert(found, { creature = c, rank = if r then r.rank else 0, first = entry.firstCaughtAt })
		end
	end
	table.sort(found, function(a, b)
		if a.rank ~= b.rank then
			return a.rank > b.rank
		end
		if a.first ~= b.first then
			return a.first < b.first
		end
		return a.creature.id < b.creature.id
	end)
	local out: { Creatures.Creature } = {}
	for i = 1, math.min(RARE_SLOTS, #found) do
		out[i] = found[i].creature
	end
	return out
end

local function buildCreatureViewport(parent: GuiObject, creature: Creatures.Creature)
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Creatures")
	local tpl = folder and (folder:FindFirstChild(creature.id) or folder:FindFirstChild("Placeholder"))
	if not (tpl and tpl:IsA("Model")) then
		return
	end
	local vp = make("ViewportFrame", {
		Name = "RS_Viewport",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.68),
		Position = UDim2.fromScale(0, 0.02),
		Ambient = Color3.fromRGB(205, 210, 225),
		LightColor = Color3.fromRGB(255, 255, 250),
		LightDirection = Vector3.new(-1, -1.4, -1),
		Parent = parent,
	})
	local cam = make("Camera", { FieldOfView = 34, Parent = vp })
	vp.CurrentCamera = cam
	local m = tpl:Clone()
	CreatureLook.apply(m, 1)
	for _, d in m:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ParticleEmitter") or d:IsA("Light") then
			d:Destroy()
		end
	end
	if tpl.Name == "Placeholder" then
		for _, p in m:GetDescendants() do
			if p:IsA("BasePart") and p.Name == "Body" then
				p.Color = creature.color
			end
		end
	end
	m:PivotTo(CFrame.new())
	local box, size = m:GetBoundingBox()
	local tanHalf = math.tan(math.rad(cam.FieldOfView / 2))
	local halfY = math.max(size.Y / 2, 0.25)
	local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.25)
	local dist = math.max(halfY / (0.8 * tanHalf), halfXZ / (0.8 * tanHalf)) + halfXZ * 0.3
	m:PivotTo(CFrame.Angles(0.08, 0.55, 0) * CFrame.new(-box.Position))
	cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.12, dist), Vector3.zero)
	m.Parent = vp
end

local function fillRareWall(sgui: SurfaceGui)
	local slots = sgui:FindFirstChild("Slots")
	if not slots then
		return
	end
	local species = rarestSpecies()
	-- one fixed TextSize for all six names (never TextScaled, so "Skyhorn" and "Dusk Manta" match)
	local nameSize = 24
	local first = slots:FindFirstChild("Slot1")
	if first and first:IsA("GuiObject") and first.AbsoluteSize.Y > 0 then
		-- sized for this chapter's roster plus whatever is shown, so a later chapter's long name
		-- never shrinks the text for a Chapter 1 player (#336)
		local longest = 8
		for _, c in Creatures.upTo(openChapter()) do
			longest = math.max(longest, #c.name)
		end
		for _, c in species do
			longest = math.max(longest, #c.name)
		end
		local byHeight = first.AbsoluteSize.Y * 0.17
		local byWidth = first.AbsoluteSize.X * 0.92 / (longest * 0.55)
		nameSize = math.clamp(math.floor(math.min(byHeight, byWidth)), 8, 100)
	end
	for i = 1, RARE_SLOTS do
		local slot = slots:FindFirstChild("Slot" .. i)
		if slot and slot:IsA("GuiObject") then
			for _, child in slot:GetChildren() do
				if string.sub(child.Name, 1, 3) == "RS_" then
					child:Destroy()
				end
			end
			local c = species[i]
			for _, child in slot:GetChildren() do
				if child:IsA("TextLabel") then
					child.Visible = c == nil -- the faint ✦ only on empty slots
				end
			end
			if c then
				local rarity = Rarities.get(c.rarity)
				buildCreatureViewport(slot, c)
				label({
					Name = "RS_Name",
					Text = c.name,
					TextSize = nameSize,
					TextTruncate = Enum.TextTruncate.None,
					TextXAlignment = Enum.TextXAlignment.Center,
					TextColor3 = RarityText.color(rarity),
					Position = UDim2.fromScale(0.04, 0.72),
					Size = UDim2.fromScale(0.92, 0.24),
					Parent = slot,
				})
			end
		end
	end
end

local function clearRareGui()
	if rareGui then
		rareGui:Destroy()
		rareGui = nil
	end
	rareWall = nil
end

function updateRareWall()
	local obs = findObservatory()
	local interior = obs and obs:FindFirstChild("Interior")
	local wall = interior and interior:FindFirstChild("ObservationWall")
	local template = wall and wall:FindFirstChild("RareSightings")
	if not (template and template:IsA("SurfaceGui") and wall and wall:IsA("BasePart")) then
		clearRareGui() -- plot or wall is gone
		return
	end
	local cam = workspace.CurrentCamera
	if cam and (cam.CFrame.Position - wall.Position).Magnitude > 150 then
		return
	end
	if rareWall ~= wall or not rareGui or not rareGui.Parent then
		clearRareGui()
		local clone = template:Clone()
		clone.Name = "RareSightingsView"
		clone.Adornee = wall
		clone.Face = Enum.NormalId.Front
		clone.ResetOnSpawn = false
		clone.Enabled = true
		clone.Parent = player:WaitForChild("PlayerGui")
		template.Enabled = false -- the PlayerGui copy replaces the Workspace one (local only)
		rareGui = clone
		rareWall = wall
		rareDirty = true
	end
	if rareDirty and rareGui then
		rareDirty = false
		fillRareWall(rareGui)
	end
end

----------------------------------------------------------------------------
-- station discovery
----------------------------------------------------------------------------
local function isObservatoryModel(inst: Instance?): boolean
	return inst ~= nil and inst:IsA("Model") and inst.Name == STATION_ID
end

-- only the indoor SkyMapWall opens the view: observing happens inside the dome (humans 2026-12-01)
local function isPromptPart(inst: Instance): boolean
	if not (inst:IsA("BasePart") and inst.Name == "SkyMapWall") then
		return false
	end
	local container = PlotLocator.root()
	if not (container and inst:IsDescendantOf(container)) then
		return false
	end
	local obs = inst:FindFirstAncestor(STATION_ID)
	return isObservatoryModel(obs)
end

-- The prompt hangs on a point in the room in front of the wall, not on the wall itself: the wall
-- stands about 2 studs inside the dome's back wall, so a prompt on it could be reached from
-- outside. PROMPT_POINT is 2.85 studs from the dome's centre; a player standing outside is at
-- least 9.5 studs from the centre, so 6.65 from the point, more than PROMPT_DISTANCE on every side.
-- The middle of the room and the wall front are in reach. RequiresLineOfSight on top of that, so
-- the point sits above the bench backs (top 3.9) or they hide it from the camera.
-- (Measured in Studio 2026-12-01: 16 directions outside the wall + the doorstep: no prompt.)
local PROMPT_POINT = CFrame.new(0, -0.6, -4.5) -- wall space: 4.8 studs up (above the benches), 4.5 into the room
local PROMPT_DISTANCE = 6

local function hookPrompt(part: BasePart)
	local existing = part:FindFirstChild("ObservatoryPrompt", true)
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local point = Instance.new("Attachment")
	point.Name = "SkyMapPromptPoint"
	point.CFrame = PROMPT_POINT
	point.Parent = part
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ObservatoryPrompt"
	local action = "Sky Map"
	prompt:SetAttribute("Action", action)
	prompt.ActionText = action
	prompt.ObjectText = if STATION then STATION.name else "Observatory"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = PROMPT_DISTANCE
	prompt.RequiresLineOfSight = true
	prompt.Enabled = isAtBase()
	prompt.Parent = point
	prompt.Triggered:Connect(ObservatoryController.open)
	table.insert(prompts, prompt)
end

local function scanPrompts()
	local container = PlotLocator.root()
	if not container then
		return
	end
	for _, d in container:GetDescendants() do
		if isPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end
end

function ObservatoryController.start()
	scanPrompts()
	workspace.DescendantAdded:Connect(function(d: Instance)
		if isPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)
	PlotLocator.Changed:Connect(scanPrompts)
	-- a reset / death mid-shot: no tween back into the dome, the camera follows the new character
	player.CharacterRemoving:Connect(function()
		close(false)
	end)

	task.spawn(function()
		local tick = 0
		while true do
			task.wait(0.25)
			tick += 1
			local atBase = isAtBase()
			local container = PlotLocator.root()
			local unlocked = StationRules.unlocked(DataController.get(), STATION_ID)
			for i = #prompts, 1, -1 do
				local p = prompts[i]
				local parent = p.Parent
				if not parent then
					table.remove(prompts, i)
				else
					local valid = atBase and container ~= nil and parent:IsDescendantOf(container)
					if p.Enabled ~= valid then
						p.Enabled = valid
					end
					local base = p:GetAttribute("Action")
					local action = if unlocked
						then (if typeof(base) == "string" then base elseif STATION then STATION.prompt else "Stargaze")
						else StationRules.lockedHint(STATION_ID)
					if p.ActionText ~= action then
						p.ActionText = action
					end
				end
			end
			if not atBase and isOpen then
				close()
			end
			if tick % 4 == 0 then -- wall screen: once a second
				pcall(updateWall)
				pcall(updateRareWall)
			end
		end
	end)

	DataController.Changed:Connect(function(key: string)
		if key == "collection" then
			rareDirty = true
		end
	end)
	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
end

return ObservatoryController
