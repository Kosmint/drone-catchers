--!strict
-- LaunchConsoleController (Stage 4 #156): the Launch Console at the pad (plan/00_GAME_DESIGN.md §3.1).
-- Walk up to <your plot>.LaunchPad.Console (#151, PlotLocator) -> ProximityPrompt -> a Mission Control panel:
-- chapter cards (locked ones greyed with what unlocks them), the rocket tier for the engine level,
-- a big LAUNCH button -> LaunchEvents.ChapterChosen(chapterId) (ExpeditionController launches).
-- If the console isn't in the place, the base LAUNCH button keeps working as before.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Chapters = require(Shared.Config.Chapters)
local Rocket = require(Shared.Config.Rocket)
local Stats = require(Shared.Stats)
local Trove = require(Shared.Util.Trove)
local PanelClose = require(Shared.Util.PanelClose)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local BaseEvents = require(Controllers.BaseEvents)
local ExpeditionController = require(Controllers.ExpeditionController)
local PlotLocator = require(Controllers.PlotLocator)
local HUDController = require(Controllers.HUDController)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local LaunchConsoleController = {}

-- Mission Control colours (same as HUDController)
local C = {
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	amber = Color3.fromRGB(255, 184, 77),
	disabled = Color3.fromRGB(36, 49, 74),
}
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local gui: ScreenGui? = nil
local cards: { { button: TextButton, stroke: UIStroke, chapter: number, text: string, lockText: string } } = {}
local prompts: { ProximityPrompt } = {}
local tierLabel: TextLabel? = nil
local consoleTrove = Trove.new() -- the panel scale binding (lives as long as the console gui)
local openTrove = Trove.new() -- Esc / B binding, one per opening
local isOpen = false
local STATION_ID = "LaunchConsole"

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function corner(parent: Instance, r: number)
	make("UICorner", { CornerRadius = UDim.new(0, r) }, parent)
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	openTrove:Clean()
	if gui then
		gui.Enabled = false
	end
	ModalState.uncover("launchConsole")
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function engineLevel(): number
	local data = DataController.get()
	local lvl = data and data.rocket and data.rocket.engine
	return if typeof(lvl) == "number" then lvl else 1
end

-- Propulsion Tech (#337): a tech with its own rocket tier (Orbital Booster = T3) shows that model
local function rocketTech(): string?
	local data = DataController.get()
	local tech = data and data.rocket and data.rocket.tech
	return if typeof(tech) == "string" then tech else nil
end

local function refresh()
	local data = DataController.get()
	local unlocked = Stats.maxChapter(data)
	local selected = HUDController.launchChapter() -- one choice for the HUD tabs and the console
	for _, c in cards do
		local open = c.chapter <= unlocked
		local isSel = c.chapter == selected
		c.button.AutoButtonColor = open
		c.button.BackgroundColor3 = if not open then C.disabled elseif isSel then C.cyanDark else C.inset
		c.stroke.Color = if isSel then C.cyan else C.disabled
		c.stroke.Thickness = if isSel then 3 else 1
		c.button.TextColor3 = if open then C.fg else C.muted
		c.button.Text = if open then c.text else c.text .. c.lockText
	end
	local tier = Rocket.tierFor(engineLevel(), rocketTech())
	if tierLabel then
		tierLabel.Text = string.format("Rocket %s  ·  Engine level %d", tier.id, engineLevel())
	end
end

local function build(): ScreenGui
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	local sg = make("ScreenGui", {
		Name = "LaunchConsole",
		ResetOnSpawn = false,
		Enabled = false,
		DisplayOrder = UiLayers.Panel,
	}, pg)
	local panel = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.8),
		BackgroundColor3 = C.panelTop,
		BorderSizePixel = 0,
	}, sg)
	-- the panel scale rule + safe area (phone test K3): the X always on screen, never under the HUD
	PanelLayout.bindScale(sg, consoleTrove)
	PanelLayout.fit(panel, Vector2.new(380, 300), Vector2.new(680, 460))
	corner(panel, 14)
	make("UIStroke", { Color = C.cyan, Thickness = 2, Transparency = 0.3 }, panel)
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(C.panelTop, C.panelBot),
	}, panel)
	make("UIPadding", {
		PaddingTop = UDim.new(0, 16),
		PaddingBottom = UDim.new(0, 16),
		PaddingLeft = UDim.new(0, 18),
		PaddingRight = UDim.new(0, 18),
	}, panel)

	make("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -80, 0, 30),
		Font = FONT_HEAVY,
		Text = "LAUNCH CONSOLE",
		TextColor3 = C.cyan,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	local closeBtn = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(68, 68), -- >= 44 px on a phone (0.65 scale)
		BackgroundColor3 = C.inset,
		Font = FONT,
		Text = "X",
		TextColor3 = C.fg,
		TextScaled = true,
	}, panel)
	corner(closeBtn, 10)
	closeBtn.Activated:Connect(close)

	tierLabel = make("TextLabel", {
		Name = "Tier",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 36),
		Size = UDim2.new(1, -80, 0, 22),
		Font = FONT_BODY,
		Text = "",
		TextColor3 = C.muted,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)

	local list = make("ScrollingFrame", {
		Name = "Chapters",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 76),
		Size = UDim2.new(1, 0, 1, -148),
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		-- more chapters than fit: a visible bar, and the cards keep clear of it
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = C.cyan,
		VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}, panel)
	make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, list)
	table.clear(cards)
	for i, ch in Chapters.list do
		local zoneNames = {}
		for _, z in ch.zones do
			table.insert(zoneNames, z.name)
		end
		local prev = Chapters.list[i - 1]
		local lockText = if prev then string.format("  ·  locked: reach %s first", prev.name) else ""
		local text =
			string.format("  CHAPTER %d  ·  %s\n  %s", i, string.upper(ch.name), table.concat(zoneNames, " · "))
		local btn = make("TextButton", {
			Name = "Chapter" .. i,
			LayoutOrder = i,
			Size = UDim2.new(1, -4, 0, 68),
			BackgroundColor3 = C.inset,
			Font = FONT,
			Text = text,
			TextColor3 = C.fg,
			TextSize = 20, -- 13 px on a phone
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, list)
		corner(btn, 10)
		local stroke =
			make("UIStroke", { Color = C.disabled, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, btn)
		local entry = { button = btn, stroke = stroke, chapter = i, text = text, lockText = lockText }
		table.insert(cards, entry)
		btn.Activated:Connect(function()
			if i <= Stats.maxChapter(DataController.get()) then
				HUDController.setLaunchChapter(i)
				refresh()
			end
		end)
	end

	local launch = make("TextButton", {
		Name = "Launch",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.new(0.6, 0, 0, 56),
		BackgroundColor3 = C.cyan,
		Font = FONT_HEAVY,
		Text = "LAUNCH",
		TextColor3 = C.cyanDark,
		TextScaled = true,
	}, panel)
	corner(launch, 12)
	launch.Activated:Connect(function()
		close()
		LaunchEvents.ChapterChosen:Fire(HUDController.launchChapter())
	end)
	return sg
end

local function open()
	if FlightController.state.active or not ExpeditionController.isAtBase() then
		return -- only at the base (not during the countdown, minigame, ascent, flight or results)
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else build()
	gui = sg
	refresh()
	if isOpen then
		return
	end
	BaseEvents.StationOpened:Fire(STATION_ID) -- closes any other open panel first
	isOpen = true
	PanelClose.bind(openTrove, close)
	sg.Enabled = true
	ModalState.cover("launchConsole") -- the HUD's own LAUNCH + CH picker hide under the console
	LaunchEvents.ConsoleOpened:Fire()
end

local function hookConsole(console: BasePart)
	if console:FindFirstChildOfClass("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Open"
	prompt.ObjectText = "Launch Console"
	prompt.HoldDuration = 0.3
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = PlotLocator.owns(console)
	prompt.Parent = console
	prompt.Triggered:Connect(function()
		if PlotLocator.owns(console) then -- only your own plot's console
			open()
		end
	end)
	table.insert(prompts, prompt)
end

local function isConsole(inst: Instance): boolean
	local pad = inst.Parent
	return inst.Name == "Console" and inst:IsA("BasePart") and pad ~= nil and pad.Name == "LaunchPad"
end

function LaunchConsoleController.start()
	-- hook the console now and whenever it (re)appears (StreamingEnabled can stream it out and in)
	for _, d in workspace:GetDescendants() do
		if isConsole(d) then
			hookConsole(d :: BasePart)
		end
	end
	workspace.DescendantAdded:Connect(function(d: Instance)
		if isConsole(d) then
			hookConsole(d :: BasePart)
		end
	end)
	-- the prompt only shows at the base (not while launching, flying or on the results card) and
	-- only on the player's own plot (other players' consoles do nothing for you)
	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = ExpeditionController.isAtBase() and not FlightController.state.active
			local mine = PlotLocator.root()
			for i = #prompts, 1, -1 do
				local p = prompts[i]
				local parent = p.Parent
				if not parent then
					table.remove(prompts, i)
				else
					local valid = atBase and mine ~= nil and parent:IsDescendantOf(mine)
					if p.Enabled ~= valid then
						p.Enabled = valid
					end
				end
			end
			if not atBase then
				close()
			end
		end
	end)
	-- a launch (from anywhere) closes the panel; data changes refresh an open panel
	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close() -- one window at a time
		end
	end)
	DataController.Changed:Connect(function()
		if gui and gui.Enabled then
			refresh()
		end
	end)
end

return LaunchConsoleController
