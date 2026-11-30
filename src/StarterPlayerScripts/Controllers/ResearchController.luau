--!strict
-- ResearchController (Stage 7 #266): Research Station panel (plan/00_GAME_DESIGN.md §6b).
-- Walk up to Workspace.Base.ResearchStation (model with a "Prompt" part) -> Mission Control panel:
--   * active job card: name, time left bar, "Claim" when finished (ClaimResearch)
--   * tech tree grouped by branch (Config/Research); each node shows effect, cost, time and a
--     Start button (StartResearch), or why it can't start (needs X / not enough coins / busy)
-- The server decides everything; this only asks and redraws from `data.research` + `data.coins`.
-- Closes via X / Esc / B only (PanelClose).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Research = require(Shared.Config.Research)
local StationRules = require(Shared.StationRules)
local ResearchRules = require(Shared.ResearchRules)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)

local player = Players.LocalPlayer

local ResearchController = {}

local STATION_ID = "ResearchStation"
local STATION = Base.stationById[STATION_ID]

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local isBusy = false -- a request is in flight
local prompts: { ProximityPrompt } = {}

local coinsLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local jobTitle: TextLabel? = nil
local jobTime: TextLabel? = nil
local jobFill: Frame? = nil
local claimButton: TextButton? = nil
local treeScroll: ScrollingFrame? = nil
local nodeButtons: { [string]: TextButton } = {}
local startable: { [string]: boolean } = {}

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
	return make("TextLabel", props)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function formatTime(seconds: number): string
	seconds = math.max(0, math.ceil(seconds))
	if seconds >= 3600 then
		return string.format("%dh %02dm", seconds // 3600, (seconds % 3600) // 60)
	elseif seconds >= 60 then
		return string.format("%dm %02ds", seconds // 60, seconds % 60)
	end
	return string.format("%ds", seconds)
end

local function setStatus(text: string, color: Color3)
	if statusLabel then
		statusLabel.Text = text
		statusLabel.TextColor3 = color
	end
end

local function friendlyReason(reason: string?): string
	if reason == "coins" then
		return "Not enough coins"
	elseif reason == "busy" then
		return "A research is already running"
	elseif reason == "inrun" then
		return "Land first, then research"
	elseif reason == "not_ready" then
		return "Not finished yet"
	elseif reason == "locked" then
		return "Locked"
	elseif reason == "soon" then
		return "Coming soon"
	end
	return "Try again"
end

----------------------------------------------------------------------------
-- redraw
----------------------------------------------------------------------------
local function requestStart(id: string)
	if isBusy then
		return
	end
	isBusy = true
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("StartResearch", id)
		end)
		isBusy = false
		if ok and typeof(res) == "table" and res.ok then
			local node = Research.byId[id]
			setStatus("Researching " .. (if node then node.name else id) .. "...", C.success)
		else
			setStatus(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
		end
	end)
end

local function requestClaim()
	if isBusy then
		return
	end
	isBusy = true
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("ClaimResearch")
		end)
		isBusy = false
		if ok and typeof(res) == "table" and res.ok then
			local node = Research.byId[res.id]
			setStatus((if node then node.name else "Research") .. " complete!", C.success)
		else
			setStatus(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.amber)
		end
	end)
end

local function nodeStatusText(data: any, id: string, now: number): (string, Color3, boolean)
	local node = Research.byId[id]
	local st = ResearchRules.status(data, id, now)
	if not StationRules.unlocked(data, STATION_ID) and st ~= "done" then
		return "LOCKED", C.muted, false
	elseif st == "done" then
		return "DONE", C.success, false
	elseif st == "active" then
		return "RESEARCHING", C.cyan, false
	elseif st == "pending" then
		return "COMING SOON", C.muted, false
	elseif st == "locked" then
		for _, req in node.requires do
			if ResearchRules.status(data, req, now) ~= "done" then
				local r = Research.byId[req]
				return "Needs " .. (if r then r.name else req), C.muted, false
			end
		end
		return "LOCKED", C.muted, false
	end
	local busy = ResearchRules.active(data) ~= nil
	local coins = if typeof(data.coins) == "number" then data.coins else 0
	if busy then
		return "BUSY", C.muted, false
	elseif coins < node.cost then
		return NumberFormat.short(node.cost) .. " coins", C.danger, false
	end
	return "START  " .. NumberFormat.short(node.cost), C.panel, true
end

-- Cheap pass for coin changes: only recolor the existing buttons (no rebuild).
local function updateButtons()
	local data = DataController.get() or {}
	local now = workspace:GetServerTimeNow()
	for id, btn in nodeButtons do
		if btn.Parent then
			local text, color, canStart = nodeStatusText(data, id, now)
			startable[id] = canStart
			btn.Text = text
			btn.BackgroundColor3 = if canStart then C.cyan else C.disabled
			btn.TextColor3 = if canStart then C.panel else color
			btn.AutoButtonColor = canStart
		end
	end
end

local function buildTree()
	local scroll = treeScroll
	if not scroll then
		return
	end
	scroll:ClearAllChildren()
	table.clear(nodeButtons)
	table.clear(startable)
	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = scroll,
	})
	local data = DataController.get() or {}
	local now = workspace:GetServerTimeNow()
	local order = 0
	for _, branch in Research.branches do
		order += 1
		label({
			Text = string.upper(branch.name),
			TextSize = 14,
			TextColor3 = branch.color,
			Size = UDim2.new(1, 0, 0, 22),
			LayoutOrder = order,
			Parent = scroll,
		})
		for _, node in Research.nodes do
			if node.branch == branch.id then
				order += 1
				local text, color, canStart = nodeStatusText(data, node.id, now)
				local row: Frame = make("Frame", {
					Name = node.id,
					BackgroundColor3 = C.inset,
					BorderSizePixel = 0,
					Size = UDim2.new(1, -6, 0, 64),
					LayoutOrder = order,
					Parent = scroll,
				}, {
					corner(8),
					make("UIStroke", { Color = branch.color, Transparency = 0.7, Thickness = 1 }),
				})
				label({
					Text = node.name,
					TextSize = 16,
					Position = UDim2.fromOffset(12, 6),
					Size = UDim2.new(1, -170, 0, 20),
					Parent = row,
				})
				label({
					Text = string.format("%s  ·  %s", node.desc, formatTime(node.seconds)),
					Font = Enum.Font.GothamMedium,
					TextSize = 13,
					TextColor3 = C.muted,
					Position = UDim2.fromOffset(12, 28),
					Size = UDim2.new(1, -170, 0, 18),
					Parent = row,
				})
				local btn: TextButton = make("TextButton", {
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.new(1, -10, 0.5, 0),
					Size = UDim2.fromOffset(146, 44),
					BackgroundColor3 = if canStart then C.cyan else C.disabled,
					BorderSizePixel = 0,
					AutoButtonColor = canStart,
					Font = Enum.Font.GothamBlack,
					Text = text,
					TextSize = 13,
					TextColor3 = if canStart then C.panel else color,
					TextWrapped = true,
					Parent = row,
				}, { corner(8) })
				nodeButtons[node.id] = btn
				btn.Activated:Connect(function()
					if startable[node.id] then
						requestStart(node.id)
					end
				end)
				startable[node.id] = canStart
			end
		end
	end
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
end

local function refreshJob()
	local data = DataController.get() or {}
	local now = workspace:GetServerTimeNow()
	local a = ResearchRules.active(data)
	if coinsLabel then
		coinsLabel.Text = NumberFormat.short(if typeof(data.coins) == "number" then data.coins else 0) .. " coins"
	end
	if not (jobTitle and jobTime and jobFill and claimButton) then
		return
	end
	if not a then
		jobTitle.Text = "No research running"
		jobTime.Text = "Pick one below"
		jobFill.Size = UDim2.fromScale(0, 1)
		claimButton.Visible = false
		return
	end
	local node = Research.byId[a.id]
	jobTitle.Text = if node then node.name else a.id
	local left = math.max(0, a.endsAt - now)
	local total = if node then node.seconds else 1
	jobFill.Size = UDim2.fromScale(math.clamp(1 - left / math.max(1, total), 0, 1), 1)
	if left <= 0 then
		jobTime.Text = "Ready!"
		claimButton.Visible = true
	else
		jobTime.Text = formatTime(left) .. " left"
		claimButton.Visible = false
	end
end

local function refresh()
	if not isOpen then
		return
	end
	refreshJob()
	buildTree()
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	if gui then
		gui.Enabled = false
	end
	BaseEvents.StationClosed:Fire(STATION_ID)
end

----------------------------------------------------------------------------
-- panel
----------------------------------------------------------------------------
local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	local sg: ScreenGui = make("ScreenGui", {
		Name = "ResearchUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 15,
		Enabled = false,
	})
	trove:Add(sg)
	make("Frame", {
		Name = "Dim",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Parent = sg,
	})
	PanelClose.bind(trove, close)

	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.92),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		Active = true,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(300, 240), MaxSize = Vector2.new(720, 540) }),
		corner(12),
		make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})

	label({
		Text = "STATION // RESEARCH",
		TextSize = 12,
		TextColor3 = C.cyan,
		Size = UDim2.new(0.6, 0, 0, 16),
		Parent = panel,
	})
	label({
		Text = string.upper(if STATION then STATION.name else "Research Station"),
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(0.6, 0, 0, 32),
		Parent = panel,
	})
	coinsLabel = label({
		Text = "0 coins",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -60, 0, 14),
		Size = UDim2.fromOffset(150, 30),
		Parent = panel,
	})
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 20,
		Parent = panel,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, close)

	-- active job card
	local job: Frame = make("Frame", {
		Name = "Job",
		Position = UDim2.fromOffset(0, 56),
		Size = UDim2.new(1, 0, 0, 74),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Parent = panel,
	}, { corner(10) })
	jobTitle = label({
		Text = "",
		TextSize = 17,
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -170, 0, 22),
		Parent = job,
	})
	jobTime = label({
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(14, 30),
		Size = UDim2.new(1, -170, 0, 18),
		Parent = job,
	})
	local track: Frame = make("Frame", {
		Position = UDim2.new(0, 14, 1, -18),
		Size = UDim2.new(1, -28, 0, 8),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Parent = job,
	}, { corner(4) })
	jobFill = make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Parent = track,
	}, { corner(4) })
	local claim: TextButton = make("TextButton", {
		Name = "Claim",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 10),
		Size = UDim2.fromOffset(130, 40),
		BackgroundColor3 = C.success,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = "CLAIM",
		TextColor3 = C.panel,
		TextSize = 15,
		Visible = false,
		Parent = job,
	}, { corner(8) })
	claimButton = claim
	trove:Connect(claim.Activated, requestClaim)

	statusLabel = label({
		Text = "",
		TextSize = 13,
		Position = UDim2.fromOffset(0, 134),
		Size = UDim2.new(1, 0, 0, 18),
		Parent = panel,
	})
	treeScroll = make("ScrollingFrame", {
		Name = "Tree",
		Position = UDim2.fromOffset(0, 156),
		Size = UDim2.new(1, 0, 1, -156),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		Parent = panel,
	})

	-- the job bar and timer tick while the panel is open
	task.spawn(function()
		while sg.Parent and guiTrove == trove do
			task.wait(0.5)
			if isOpen then
				local before = ResearchRules.isFinished(DataController.get() or {}, workspace:GetServerTimeNow())
				refreshJob()
				if before then
					buildTree()
				end
			end
		end
	end)

	sg.Parent = player:WaitForChild("PlayerGui")
	return sg
end

function ResearchController.open()
	if not isAtBase() then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
	if StationRules.unlocked(DataController.get(), STATION_ID) then
		setStatus("", C.muted)
	else
		setStatus(StationRules.lockedHint(STATION_ID), C.amber)
	end
	refresh()
end

function ResearchController.close()
	close()
end

function ResearchController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- station discovery
----------------------------------------------------------------------------
local function isStationPromptPart(inst: Instance): boolean
	if not (inst:IsA("BasePart") and inst.Name == "Prompt") then
		return false
	end
	local model = inst.Parent
	if not (model and model:IsA("Model") and model.Name == STATION_ID) then
		return false
	end
	local container = PlotLocator.root()
	return container ~= nil and inst:IsDescendantOf(container)
end

local function hookPrompt(part: BasePart)
	local existing = part:FindFirstChild("ResearchPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ResearchPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Research"
	prompt.ObjectText = if STATION then STATION.name else "Research Station"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
	prompt.Triggered:Connect(ResearchController.open)
	table.insert(prompts, prompt)
end

local function scanPrompts()
	local container = PlotLocator.root()
	if not container then
		return
	end
	for _, d in container:GetDescendants() do
		if isStationPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end
end

function ResearchController.start()
	scanPrompts()
	workspace.DescendantAdded:Connect(function(d: Instance)
		if isStationPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)
	PlotLocator.Changed:Connect(scanPrompts)

	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = isAtBase()
			local container = PlotLocator.root()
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
				end
			end
			if not atBase and isOpen then
				close()
			end
		end
	end)

	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "research" then
			refresh()
		elseif key == "coins" and isOpen then
			refreshJob() -- coins label
			updateButtons()
		end
	end)
end

return ResearchController
