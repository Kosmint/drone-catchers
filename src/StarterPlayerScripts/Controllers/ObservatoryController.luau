--!strict
-- ObservatoryController (Stage 8 #286): the Observatory station (plan/00_GAME_DESIGN.md §4b).
-- Walk up to Workspace.Plots.<n>.Observatory (model with a "Prompt" part) or use the eyepiece of the
-- indoor telescope (Interior.Telescope.Eyepiece) -> the camera tweens to the telescope, then up into
-- the sky, and the sky map panel opens:
--   * the zones of the chapter stacked like the flight column (top = Edge of Space), the active
--     Sky Event glows in its zone with the time left
--   * the next SkyEvents.upcomingCount events with countdowns
--   * "Today's rare sighting": the rarest creature an event in the next hour boosts
-- The wall screen (Interior.SkyMapWall > SurfaceGui "SkyMap") shows the same data live.
-- No remotes: the schedule is pure (SkyEventSchedule over workspace:GetServerTimeNow()), so the
-- countdowns match the HUD chip. Closes via X / Esc / B only (PanelClose).
-- Attachments used (all optional): Eyepiece.TelescopeCam, Observatory.Lens.SkyCam,
-- Interior.Telescope.Step.ViewerSpot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local SkyEventArt = require(Shared.Config.SkyEventArt)
local SkyEvents = require(Shared.Config.SkyEvents)
local ObservatoryRules = require(Shared.ObservatoryRules)
local StationRules = require(Shared.StationRules)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)

local player = Players.LocalPlayer

local ObservatoryController = {}

local STATION_ID = "Observatory"
local STATION = Base.stationById[STATION_ID]
local CHAPTER = 1 -- Chapter 1 is the only one with Sky Events so far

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
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local prompts: { ProximityPrompt } = {}
local cameraTrove: any = nil
local savedCamera: { type: Enum.CameraType, cframe: CFrame, fov: number }? = nil
local panelView: any = nil
local wallView: any = nil
local wallFor: SurfaceGui? = nil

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

local function zoneName(zoneId: string): string
	local z = Chapters.zoneById[zoneId]
	return if z then z.name else zoneId
end

----------------------------------------------------------------------------
-- sky map view (used by the panel and the wall screen)
----------------------------------------------------------------------------
type View = { update: (now: number) -> (), destroy: () -> () }

-- Builds the zone bands + upcoming list + rare hint into `parent`. `big` = text scale for the wall.
local function createView(parent: Instance, textScale: number): View
	local root = make("Frame", {
		Name = "SkyMapView",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = parent,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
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
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = bands,
	})
	local zoneRows = ObservatoryRules.zoneRows(CHAPTER, workspace:GetServerTimeNow())
	type Band = { frame: Frame, stroke: UIStroke, icon: ImageLabel, title: TextLabel, timer: TextLabel }
	local bandOf: { [string]: Band } = {}
	for i, row in zoneRows do
		local frame = make("Frame", {
			Name = row.zoneId,
			BackgroundColor3 = ZONE_COLORS[row.zoneId] or C.inset,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 1 / #zoneRows, -4),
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
		label({
			Name = "Zone",
			Text = row.name,
			TextSize = ts(15),
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(0.34, -12, 1, 0),
			Parent = frame,
		})
		local icon = make("ImageLabel", {
			Name = "Icon",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0.36, 0.5),
			Size = UDim2.fromScale(0.5, 0.7),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			Visible = false,
			Parent = frame,
		})
		local title = label({
			Name = "Event",
			Text = "Quiet sky",
			TextSize = ts(14),
			TextColor3 = C.muted,
			Position = UDim2.fromScale(0.36, 0),
			Size = UDim2.fromScale(0.38, 1),
			Parent = frame,
		})
		local timer = label({
			Name = "Timer",
			Text = "",
			TextSize = ts(15),
			TextXAlignment = Enum.TextXAlignment.Right,
			Position = UDim2.fromScale(0.74, 0),
			Size = UDim2.new(0.26, -12, 1, 0),
			Parent = frame,
		})
		bandOf[row.zoneId] = { frame = frame, stroke = stroke, icon = icon, title = title, timer = timer }
	end

	-- upcoming
	label({
		Text = "COMING UP",
		TextSize = ts(12),
		TextColor3 = C.muted,
		Size = UDim2.new(1, 0, 0, ts(16)),
		LayoutOrder = 2,
		Parent = root,
	})
	local listFrame = make("Frame", {
		Name = "Upcoming",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.3),
		LayoutOrder = 3,
		Parent = root,
	})
	make("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = listFrame })
	local count = SkyEvents.upcomingCount
	type UpRow = { frame: Frame, name: TextLabel, timer: TextLabel }
	local upRows: { UpRow } = {}
	for i = 1, count do
		local r = make("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 1 / count, -2),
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
		LayoutOrder = 4,
		Parent = root,
	})

	local upcoming: { any } = {}
	local view: View
	view = {
		update = function(now: number)
			local rows = ObservatoryRules.zoneRows(CHAPTER, now)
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
						b.title.Position = UDim2.new(0.36, ts(30), 0, 0)
					else
						b.title.Text = "Quiet sky"
						b.title.TextColor3 = C.muted
						b.timer.Text = ""
						b.stroke.Color = C.muted
						b.stroke.Thickness = 1
						b.stroke.Transparency = 0.7
						b.icon.Visible = false
						b.title.Position = UDim2.fromScale(0.36, 0)
					end
				end
			end
			upcoming = ObservatoryRules.upcomingList(CHAPTER, now)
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
			local h = ObservatoryRules.rareHint(CHAPTER, now)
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
		end,
		destroy = function()
			root:Destroy()
		end,
	}
	view.update(workspace:GetServerTimeNow())
	return view
end

----------------------------------------------------------------------------
-- wall screen view: simpler layout, big text, readable from the bench
----------------------------------------------------------------------------
local function bigLabel(props: { [string]: any }): TextLabel
	props.TextScaled = true
	props.TextTruncate = Enum.TextTruncate.None
	local l = label(props)
	make("UITextSizeConstraint", { MaxTextSize = 120, Parent = l })
	return l
end

local function createWallView(parent: Instance): View
	local root = make("Frame", {
		Name = "SkyMapWallView",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = parent,
	}, {
		make("UIPadding", {
			PaddingTop = UDim.new(0.04, 0),
			PaddingBottom = UDim.new(0.04, 0),
			PaddingLeft = UDim.new(0.03, 0),
			PaddingRight = UDim.new(0.03, 0),
		}),
	})
	bigLabel({
		Text = "SKY MAP",
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = C.cyan,
		Size = UDim2.fromScale(1, 0.17),
		Parent = root,
	})
	local zoneRows = ObservatoryRules.zoneRows(CHAPTER, workspace:GetServerTimeNow())
	type Band = { stroke: UIStroke, title: TextLabel, timer: TextLabel }
	local bandOf: { [string]: Band } = {}
	for i, row in zoneRows do
		local frame = make("Frame", {
			Name = row.zoneId,
			BackgroundColor3 = ZONE_COLORS[row.zoneId] or C.inset,
			BorderSizePixel = 0,
			Position = UDim2.fromScale(0, 0.19 + (i - 1) * 0.185),
			Size = UDim2.fromScale(1, 0.17),
			Parent = root,
		}, { corner(12) })
		local stroke = make("UIStroke", {
			Color = C.muted,
			Thickness = 2,
			Transparency = 0.7,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = frame,
		})
		bigLabel({
			Text = row.name,
			Position = UDim2.fromScale(0.02, 0.12),
			Size = UDim2.fromScale(0.4, 0.76),
			Parent = frame,
		})
		local title = bigLabel({
			Text = "Quiet sky",
			TextColor3 = C.muted,
			Position = UDim2.fromScale(0.44, 0.12),
			Size = UDim2.fromScale(0.34, 0.76),
			Parent = frame,
		})
		local timer = bigLabel({
			Text = "",
			TextXAlignment = Enum.TextXAlignment.Right,
			Position = UDim2.fromScale(0.79, 0.12),
			Size = UDim2.fromScale(0.19, 0.76),
			Parent = frame,
		})
		bandOf[row.zoneId] = { stroke = stroke, title = title, timer = timer }
	end
	local upRows: { TextLabel } = {}
	for i = 1, 2 do
		upRows[i] = bigLabel({
			Text = "",
			TextColor3 = C.amber,
			Position = UDim2.fromScale(0.02, 0.76 + (i - 1) * 0.12),
			Size = UDim2.fromScale(0.96, 0.11),
			Parent = root,
		})
	end
	return {
		update = function(now: number)
			for _, row in ObservatoryRules.zoneRows(CHAPTER, now) do
				local b = bandOf[row.zoneId]
				if b then
					local o = row.active
					if o then
						local col = eventColor(o.id)
						b.title.Text = eventName(o.id)
						b.title.TextColor3 = col
						b.timer.Text = ObservatoryRules.countdown(o.endsAt - now)
						b.stroke.Color = col
						b.stroke.Thickness = 5
						b.stroke.Transparency = 0.1 + 0.2 * (0.5 + 0.5 * math.sin(now * 3))
					else
						b.title.Text = "Quiet sky"
						b.title.TextColor3 = C.muted
						b.timer.Text = ""
						b.stroke.Color = C.muted
						b.stroke.Thickness = 2
						b.stroke.Transparency = 0.7
					end
				end
			end
			local upcoming = ObservatoryRules.upcomingList(CHAPTER, now)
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

local function tweenCamera(cam: Camera, cf: CFrame, seconds: number, style: Enum.EasingStyle?): Tween
	local tw = TweenService:Create(
		cam,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
		{ CFrame = cf }
	)
	tw:Play()
	return tw
end

local function restoreCamera(animated: boolean)
	if cameraTrove then
		cameraTrove:Clean()
		cameraTrove = nil
	end
	local saved = savedCamera
	savedCamera = nil
	local cam = workspace.CurrentCamera
	if not (saved and cam) then
		return
	end
	local function finish()
		cam.CameraType = saved.type
		cam.FieldOfView = saved.fov
	end
	if animated and cam.CameraType == Enum.CameraType.Scriptable then
		local tw = tweenCamera(cam, saved.cframe, 0.5)
		tw.Completed:Once(finish)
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
	local eye = attachmentCFrame(obs, { "Interior", "Telescope", "Eyepiece", "TelescopeCam" })
	local lens = attachmentCFrame(obs, { "Lens", "SkyCam" })
	if not (eye or lens) then
		onSky()
		return
	end
	local trove = Trove.new()
	cameraTrove = trove
	savedCamera = { type = cam.CameraType, cframe = cam.CFrame, fov = cam.FieldOfView }
	cam.CameraType = Enum.CameraType.Scriptable

	local cancelled = false
	trove:Add(function()
		cancelled = true
	end)
	task.spawn(function()
		if eye then
			local tw = tweenCamera(cam, eye, 0.9)
			trove:Add(function()
				tw:Cancel()
			end)
			tw.Completed:Wait()
			if cancelled then
				return
			end
		end
		local look = lens or eye :: CFrame
		-- out along the lens, then up into the sky above the island
		local tw1 = tweenCamera(cam, look, if eye then 0.8 else 0.9)
		trove:Add(function()
			tw1:Cancel()
		end)
		tw1.Completed:Wait()
		if cancelled then
			return
		end
		local skyCf = look * CFrame.new(0, 0, -6) * CFrame.Angles(math.rad(20), 0, 0) + Vector3.new(0, 24, 0)
		local tw2 = tweenCamera(cam, skyCf, 1.4)
		trove:Add(function()
			tw2:Cancel()
		end)
		onSky()
		tw2.Completed:Wait()
	end)

	-- walk the character to the viewing spot, if the Studio part provided one
	local spot = attachmentCFrame(obs, { "Interior", "Telescope", "Step", "ViewerSpot" })
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if spot and hum and hum.Health > 0 and not hum.Sit then
		hum:MoveTo(spot.Position)
	end
end

----------------------------------------------------------------------------
-- panel
----------------------------------------------------------------------------
local function close()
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
	restoreCamera(true)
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
		DisplayOrder = 15,
		Enabled = false,
	})
	trove:Add(sg)
	PanelClose.bind(trove, close)

	-- the camera is the backdrop: only a soft vignette strip behind the panel, no full dim
	local panel = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.54), -- centred: clears the HUD on both sides
		Size = UDim2.fromScale(0.46, 0.74),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.08,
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
	label({
		Name = "Title",
		Text = "SKY MAP",
		TextSize = 22,
		Size = UDim2.new(1, -52, 0, 28),
		Parent = panel,
	})
	label({
		Name = "Sub",
		Text = Chapters.get(CHAPTER).name .. " · live, same for every player",
		TextSize = 12,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, -52, 0, 16),
		Parent = panel,
	})
	local closeBtn = make("TextButton", {
		Name = "Close",
		Text = "X",
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = C.fg,
		BackgroundColor3 = C.inset,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(40, 40), -- phone-friendly touch target
		Parent = panel,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, close)

	local body = make("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 54),
		Size = UDim2.new(1, 0, 1, -54),
		Parent = panel,
	})
	trove:Add(body)

	-- countdowns tick while the panel is open
	task.spawn(function()
		while sg.Parent and guiTrove == trove do
			task.wait(0.25)
			if isOpen and panelView then
				panelView.update(workspace:GetServerTimeNow())
			end
		end
	end)

	sg.Parent = player:WaitForChild("PlayerGui")
	return sg
end

function ObservatoryController.open()
	if isOpen or not isAtBase() then
		return
	end
	if not StationRules.unlocked(DataController.get(), STATION_ID) then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	isOpen = true
	BaseEvents.StationOpened:Fire(STATION_ID)
	playTelescopeCamera(function()
		if not isOpen then
			return
		end
		local panel = sg:FindFirstChild("Panel")
		local body = panel and panel:FindFirstChild("Body")
		if body and not panelView then
			panelView = createView(body, 1)
		end
		sg.Enabled = true
	end)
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
	if wallFor ~= sgui or not wallView then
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
-- station discovery
----------------------------------------------------------------------------
local function isObservatoryModel(inst: Instance?): boolean
	return inst ~= nil and inst:IsA("Model") and inst.Name == STATION_ID
end

-- the outdoor console ("Prompt") and the indoor "Eyepiece" both open the view
local function isPromptPart(inst: Instance): boolean
	if not inst:IsA("BasePart") then
		return false
	end
	local container = PlotLocator.root()
	if not (container and inst:IsDescendantOf(container)) then
		return false
	end
	if inst.Name == "Prompt" then
		return isObservatoryModel(inst.Parent)
	elseif inst.Name == "Eyepiece" then
		return inst:FindFirstAncestor(STATION_ID) ~= nil
	end
	return false
end

local function hookPrompt(part: BasePart)
	local existing = part:FindFirstChild("ObservatoryPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ObservatoryPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Stargaze"
	prompt.ObjectText = if STATION then STATION.name else "Observatory"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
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
					local action = if unlocked
						then (if STATION then STATION.prompt else "Stargaze")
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
			end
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
