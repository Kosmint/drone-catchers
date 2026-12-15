--!strict
-- ResearchController (Stage 7 #266): Research Station panel (plan/00_GAME_DESIGN.md §6b).
-- Walk up to Workspace.Base.ResearchStation or the Lab Wing bench (models with a "Prompt" part) ->
-- Mission Control panel:
--   * "Slots: used / total" (Lab Wing adds one); every running job has its own card: name, time
--     left bar, "Claim" when finished (ClaimResearch(id))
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
local EvolutionRules = require(Shared.EvolutionRules)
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
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local ResearchController = {}

local STATION_ID = "ResearchStation"
-- the Lab Wing's second research bench (#430 B3, Workspace.Base.Expansions.LabWing.ResearchBench2):
-- its "Prompt" part opens the same panel
local BENCH2_ID = "ResearchBench2"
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
local slotsLabel: TextLabel? = nil
local jobsScroll: ScrollingFrame? = nil
local jobSignature = ""
type JobRow = { time: TextLabel, fill: Frame, claim: TextButton, endsAt: number, seconds: number }
local jobRows: { [string]: JobRow } = {}
local JOB_ROW_HEIGHT = 62
local JOB_ROW_GAP = 6
local JOB_ROWS_SHOWN = 2 -- 1 + the Lab Wing slot (ResearchRules.slots); more would scroll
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

-- Job length with the researchTime boost: the same helper the server uses (display only; the
-- server sets the real endsAt).
local function shownSeconds(data: any, base: number): number
	return ResearchRules.effectiveSeconds(base, EvolutionRules.boostTotalsExcluding(data, nil))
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
	if reason == "not_on_plot" then
		return "Go back to your base to do this!"
	elseif reason == "coins" then
		return "Not enough coins"
	elseif reason == "busy" then
		return "All research slots busy (Lab Wing adds one)"
	elseif reason == "running" then
		return "Already researching that"
	elseif reason == "no_job" then
		return "No such research"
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

local function requestClaim(id: string)
	if isBusy then
		return
	end
	isBusy = true
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("ClaimResearch", id)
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
	local busy = #ResearchRules.jobs(data) >= ResearchRules.slots(data)
	local coins = if typeof(data.coins) == "number" then data.coins else 0
	if busy then
		return "BUSY", C.muted, false
	elseif coins < node.cost then
		return NumberFormat.coins(node.cost, true), C.danger, false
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
					Text = string.format("%s  ·  %s", node.desc, formatTime(shownSeconds(data, node.seconds))),
					Font = Enum.Font.GothamMedium,
					TextSize = 14,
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
					TextSize = 14,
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

-- which land a slot comes from (#430 B3): slot 1 is the Research Station's, slot 2 the Lab Wing's
local function slotTitle(i: number): string
	return if i == 2 then "Slot 2 · Lab Wing" else "Slot " .. tostring(i)
end

-- an empty slot card under the running jobs: free (pick a research) or locked (Lab Wing adds it)
local function slotCard(scroll: Instance, order: number, free: boolean)
	local row: Frame = make("Frame", {
		Name = if free then "FreeSlot" else "LockedSlot",
		LayoutOrder = order,
		Size = UDim2.new(1, -6, 0, JOB_ROW_HEIGHT),
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
		Parent = scroll,
	}, { corner(10) })
	label({
		Text = slotTitle(order) .. (if free then " · Free" else " · Locked"),
		TextSize = 16,
		TextColor3 = if free then C.cyan else C.muted,
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(1, -28, 0, 20),
		Parent = row,
	})
	label({
		Text = if free then "Pick a research below to start it." else "The Lab Wing expansion adds a second slot.",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(14, 32),
		Size = UDim2.new(1, -28, 0, 16),
		Parent = row,
	})
end

local function buildJobRows(jobs: { ResearchRules.Job }, total: number)
	local scroll = jobsScroll
	if not scroll then
		return
	end
	scroll:ClearAllChildren()
	table.clear(jobRows)
	make("UIListLayout", {
		Padding = UDim.new(0, JOB_ROW_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = scroll,
	})
	for i, j in jobs do
		local node = Research.byId[j.id]
		local row: Frame = make("Frame", {
			Name = j.id,
			LayoutOrder = i,
			Size = UDim2.new(1, -6, 0, JOB_ROW_HEIGHT),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Parent = scroll,
		}, { corner(10) })
		label({
			-- no slot name here: jobs are a plain list on the server, so a running job has no fixed
			-- bench; the Free/Locked cards below say which slot the Lab Wing adds
			Text = if node then node.name else j.id,
			TextSize = 16,
			Position = UDim2.fromOffset(14, 6),
			Size = UDim2.new(1, -170, 0, 20),
			Parent = row,
		})
		local timeLabel = label({
			Text = "",
			Font = Enum.Font.GothamMedium,
			TextSize = 14,
			TextColor3 = C.muted,
			Position = UDim2.fromOffset(14, 26),
			Size = UDim2.new(1, -170, 0, 16),
			Parent = row,
		})
		local track: Frame = make("Frame", {
			Position = UDim2.new(0, 14, 1, -14),
			Size = UDim2.new(1, -28, 0, 8),
			BackgroundColor3 = C.track,
			BorderSizePixel = 0,
			Parent = row,
		}, { corner(4) })
		local fill: Frame = make("Frame", {
			Size = UDim2.fromScale(0, 1),
			BackgroundColor3 = C.cyan,
			BorderSizePixel = 0,
			Parent = track,
		}, { corner(4) })
		local claim: TextButton = make("TextButton", {
			Name = "Claim",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 6),
			Size = UDim2.fromOffset(130, 36),
			BackgroundColor3 = C.success,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBlack,
			Text = "CLAIM",
			TextColor3 = C.panel,
			TextSize = 15,
			Visible = false,
			Parent = row,
		}, { corner(8) })
		claim.Activated:Connect(function()
			requestClaim(j.id)
		end)
		jobRows[j.id] = {
			time = timeLabel,
			fill = fill,
			claim = claim,
			endsAt = j.endsAt,
			seconds = if node then shownSeconds(DataController.get() or {}, node.seconds) else 1,
		}
	end
	for i = #jobs + 1, JOB_ROWS_SHOWN do
		slotCard(scroll, i, i <= total)
	end
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
end

-- Timers, claim buttons and the slot counter; rebuilds the job cards when the job set changes.
local function refreshJob()
	local data = DataController.get() or {}
	local now = workspace:GetServerTimeNow()
	local jobs = ResearchRules.jobs(data)
	if coinsLabel then
		coinsLabel.Text = NumberFormat.short(if typeof(data.coins) == "number" then data.coins else 0) .. " coins"
	end
	local total = ResearchRules.slots(data)
	if slotsLabel then
		-- the empty slot cards below say what a free or locked slot is for
		slotsLabel.Text = string.format("Slots: %d / %d", #jobs, total)
	end
	local ids = {}
	for _, j in jobs do
		table.insert(ids, `{j.id}:{j.endsAt}`)
	end
	local signature = table.concat(ids, ",") .. `|{total}`
	if signature ~= jobSignature then
		jobSignature = signature
		buildJobRows(jobs, total)
	end
	for _, r in jobRows do
		local left = math.max(0, r.endsAt - now)
		r.fill.Size = UDim2.fromScale(math.clamp(1 - left / math.max(1, r.seconds), 0, 1), 1)
		if left <= 0 then
			r.time.Text = "Ready!"
			r.claim.Visible = true
		else
			r.time.Text = formatTime(left) .. " left"
			r.claim.Visible = false
		end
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
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove) -- the panel scale rule + safe area (phone test K3)
	make("Frame", {
		Name = "Dim",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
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
	PanelLayout.fit(panel, Vector2.new(300, 240), Vector2.new(720, 540)) -- always inside the safe area (phone test K3)

	label({
		Text = "STATION // RESEARCH",
		TextSize = 14,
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
	PanelLayout.padHit(closeBtn, close) -- a 44 px touch area on phones, look unchanged

	-- slot counter + one card per running job
	slotsLabel = label({
		Text = "",
		TextSize = 14,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 56),
		Size = UDim2.new(1, 0, 0, 18),
		Parent = panel,
	})
	jobSignature = ""
	-- tall enough for both slots (Lab Wing): a second job and its timer were hidden below the fold
	local jobsHeight = JOB_ROW_HEIGHT * JOB_ROWS_SHOWN + JOB_ROW_GAP * (JOB_ROWS_SHOWN - 1) + 4
	local treeTop = 78 + jobsHeight + 26
	jobsScroll = make("ScrollingFrame", {
		Name = "Jobs",
		Position = UDim2.fromOffset(0, 78),
		Size = UDim2.new(1, 0, 0, jobsHeight),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		Parent = panel,
	})

	statusLabel = label({
		Text = "",
		TextSize = 14,
		Position = UDim2.fromOffset(0, treeTop - 22),
		Size = UDim2.new(1, 0, 0, 18),
		Parent = panel,
	})
	treeScroll = make("ScrollingFrame", {
		Name = "Tree",
		Position = UDim2.fromOffset(0, treeTop),
		Size = UDim2.new(1, 0, 1, -treeTop),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		Parent = panel,
	})

	sg.Parent = player:WaitForChild("PlayerGui")

	-- the job bar and timer tick while the panel is open (started after parenting: the loop ends once sg has no parent)
	task.spawn(function()
		while sg.Parent and guiTrove == trove do
			task.wait(0.5)
			if isOpen then
				refreshJob()
			end
		end
	end)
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
	if not (model and model:IsA("Model") and (model.Name == STATION_ID or model.Name == BENCH2_ID)) then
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
	local isBench2 = part.Parent ~= nil and part.Parent.Name == BENCH2_ID
	prompt.ObjectText = if isBench2 then "Lab Wing Bench" elseif STATION then STATION.name else "Research Station"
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
				if not parent or not parent:IsDescendantOf(workspace) then
					p.Enabled = false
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
