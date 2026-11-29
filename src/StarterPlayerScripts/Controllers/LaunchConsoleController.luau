--!strict
-- LaunchConsoleController (Stage 4 #156): the Launch Console at the pad (plan/00_GAME_DESIGN.md §3.1).
-- Walk up to Workspace.Base.LaunchPad.Console (#151) -> ProximityPrompt -> a Mission Control panel:
-- chapter cards (locked ones greyed with what unlocks them), the rocket tier for the engine level,
-- a big LAUNCH button -> LaunchEvents.ChapterChosen(chapterId) (ExpeditionController launches).
-- If the console isn't in the place, the base LAUNCH button keeps working as before.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Chapters = require(Shared.Config.Chapters)
local Rocket = require(Shared.Config.Rocket)
local Stats = require(Shared.Stats)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)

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
local cards: { { button: TextButton, stroke: UIStroke, chapter: number } } = {}
local tierLabel: TextLabel? = nil
local selected = 1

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
	if gui then
		gui.Enabled = false
	end
end

local function engineLevel(): number
	local data = DataController.get()
	local lvl = data and data.rocket and data.rocket.engine
	return if typeof(lvl) == "number" then lvl else 1
end

local function refresh()
	local data = DataController.get()
	local unlocked = Stats.maxChapter(data)
	if selected > unlocked then
		selected = unlocked
	end
	for _, c in cards do
		local open = c.chapter <= unlocked
		local isSel = c.chapter == selected
		c.button.AutoButtonColor = open
		c.button.BackgroundColor3 = if not open then C.disabled elseif isSel then C.cyanDark else C.inset
		c.stroke.Color = if isSel then C.cyan else C.disabled
		c.stroke.Thickness = if isSel then 3 else 1
		c.button.TextColor3 = if open then C.fg else C.muted
	end
	local tier = Rocket.tierFor(engineLevel())
	if tierLabel then
		tierLabel.Text = string.format("Rocket %s  ·  Engine level %d", tier.id, engineLevel())
	end
end

local function build(): ScreenGui
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	local sg = make("ScreenGui", {
		Name = "LaunchConsole",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		Enabled = false,
		DisplayOrder = 5,
	}, pg)
	local panel = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.6, 0.7),
		BackgroundColor3 = C.panelTop,
		BorderSizePixel = 0,
	}, sg)
	make("UISizeConstraint", { MinSize = Vector2.new(320, 260), MaxSize = Vector2.new(720, 520) }, panel)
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
		Size = UDim2.new(1, -56, 0, 30),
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
		Size = UDim2.fromOffset(44, 44),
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
		Size = UDim2.new(1, -56, 0, 22),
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
		Position = UDim2.fromOffset(0, 70),
		Size = UDim2.new(1, 0, 1, -140),
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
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
		local btn = make("TextButton", {
			Name = "Chapter" .. i,
			LayoutOrder = i,
			Size = UDim2.new(1, -8, 0, 56),
			BackgroundColor3 = C.inset,
			Font = FONT,
			Text = string.format(
				"  CHAPTER %d  ·  %s\n  %s",
				i,
				string.upper(ch.name),
				table.concat(zoneNames, " · ")
			),
			TextColor3 = C.fg,
			TextSize = 16,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, list)
		corner(btn, 10)
		local stroke =
			make("UIStroke", { Color = C.disabled, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, btn)
		local entry = { button = btn, stroke = stroke, chapter = i }
		table.insert(cards, entry)
		btn:SetAttribute("LockText", lockText)
		btn.Activated:Connect(function()
			if i <= Stats.maxChapter(DataController.get()) then
				selected = i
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
		LaunchEvents.ChapterChosen:Fire(selected)
	end)
	return sg
end

local function open()
	if FlightController.state.active then
		return -- only at the base
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else build()
	gui = sg
	refresh()
	-- locked cards say what unlocks them
	local unlocked = Stats.maxChapter(DataController.get())
	for _, c in cards do
		local lock = c.button:GetAttribute("LockText")
		if c.chapter > unlocked and typeof(lock) == "string" and not string.find(c.button.Text, "locked", 1, true) then
			c.button.Text ..= lock
		end
	end
	sg.Enabled = true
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
	prompt.Parent = console
	prompt.Triggered:Connect(open)
end

function LaunchConsoleController.start()
	task.spawn(function()
		local base = workspace:WaitForChild("Base", 30)
		local pad = base and base:WaitForChild("LaunchPad", 10)
		local console = pad and pad:WaitForChild("Console", 10)
		if console and console:IsA("BasePart") then
			hookConsole(console)
		end
	end)
	-- a launch (from anywhere) closes the panel
	LaunchEvents.ChapterChosen:Connect(close)
end

return LaunchConsoleController
