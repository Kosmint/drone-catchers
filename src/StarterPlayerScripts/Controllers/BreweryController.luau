--!strict
-- BreweryController (Stage 7 #265): Potion Brewery panel (plan/00_GAME_DESIGN.md §11b).
-- Walk up to Workspace.Base.PotionBrewery (model with a "Prompt" part) -> panel:
--   * brew card: potion name, time bar, "Claim" when finished (ClaimBrew)
--   * one recipe card per potion (Config/Brewery): what it does, coins + essence + time, and a
--     Brew button (StartBrew) that is disabled with the reason when the player can't brew
-- The server decides everything; this only asks and redraws from `data`. The cauldron bubbles
-- animate while a job runs. Closes via X / Esc / B only (PanelClose).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Brewery = require(Shared.Config.Brewery)
local Potions = require(Shared.Config.Potions)
local StationRules = require(Shared.StationRules)
local BreweryRules = require(Shared.BreweryRules)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local BreweryController = {}

local STATION_ID = Brewery.stationId
local STATION = Base.stationById[STATION_ID]

local C = {
	panel = Color3.fromRGB(14, 20, 30),
	inset = Color3.fromRGB(22, 32, 46),
	track = Color3.fromRGB(28, 42, 58),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 170, 190),
	green = Color3.fromRGB(94, 214, 120),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	disabled = Color3.fromRGB(36, 52, 70),
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local isBusy = false -- a request is in flight
local prompts: { ProximityPrompt } = {}

local walletLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local jobTitle: TextLabel? = nil
local jobTime: TextLabel? = nil
local jobFill: Frame? = nil
local claimButton: TextButton? = nil
local listScroll: ScrollingFrame? = nil
local brewButtons: { [string]: TextButton } = {}
local brewable: { [string]: boolean } = {}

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

local function potionName(id: string): string
	local def = Potions.byId[id]
	return if def then def.name else id
end

local function friendlyReason(reason: string?): string
	if reason == "not_on_plot" then
		return "Go back to your base to do this!"
	elseif reason == "coins" then
		return "Not enough coins"
	elseif reason == "essence" then
		return "Not enough essence (sell creatures to get some)"
	elseif reason == "busy" then
		return "A brew is already in the cauldron"
	elseif reason == "inrun" then
		return "Land first, then brew"
	elseif reason == "not_ready" then
		return "Not finished yet"
	elseif reason == "locked" then
		return "Locked"
	end
	return "Try again"
end

----------------------------------------------------------------------------
-- cauldron bubbles (local only): animate while a job runs
----------------------------------------------------------------------------
local bubbleBase: { [BasePart]: Vector3 } = {}

local function stationModel(): Instance?
	local container = PlotLocator.root()
	return container and container:FindFirstChild(STATION_ID, true)
end

local function setBrewing(on: boolean)
	local model = stationModel()
	local cauldron = model and model:FindFirstChild("Cauldron", true)
	if not cauldron then
		return
	end
	local liquid = cauldron:FindFirstChild("Liquid")
	local emitter = liquid and liquid:FindFirstChildWhichIsA("ParticleEmitter", true)
	if emitter then
		emitter.Enabled = on
	end
end

local function animateBubbles(now: number)
	local model = stationModel()
	local bubbles = model and model:FindFirstChild("Bubbles", true)
	if not bubbles then
		return
	end
	for i, part in bubbles:GetDescendants() do
		if part:IsA("BasePart") then
			local base = bubbleBase[part]
			if not base then
				base = part.Position
				bubbleBase[part] = base
			end
			part.Position = base + Vector3.new(0, 0.25 + 0.25 * math.sin(now * 3 + i), 0)
		end
	end
end

local function brewingNow(): boolean
	local data = DataController.get() or {}
	return BreweryRules.job(data) ~= nil
end

----------------------------------------------------------------------------
-- requests
----------------------------------------------------------------------------
local function requestStart(id: string)
	if isBusy then
		return
	end
	isBusy = true
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("StartBrew", id)
		end)
		isBusy = false
		if ok and typeof(res) == "table" and res.ok then
			setStatus("Brewing " .. potionName(id) .. "...", C.green)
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
			return Net.invoke("ClaimBrew")
		end)
		isBusy = false
		if ok and typeof(res) == "table" and res.ok then
			AudioController.play("BrewClaim")
			setStatus(potionName(res.potionId) .. " added to your potions!", C.green)
		else
			setStatus(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.amber)
		end
	end)
end

----------------------------------------------------------------------------
-- redraw
----------------------------------------------------------------------------
-- button text, colour, enabled: the reason is shown instead of an error after a press
local function brewState(data: any, id: string, now: number): (string, Color3, boolean)
	local q = BreweryRules.validateStart(data, id, now)
	if q.ok then
		return "BREW", C.panel, true
	elseif q.reason == "locked" then
		return "LOCKED", C.muted, false
	elseif q.reason == "busy" then
		return "BUSY", C.muted, false
	elseif q.reason == "coins" then
		return "NEED COINS", C.danger, false
	elseif q.reason == "essence" then
		return "NEED ESSENCE", C.danger, false
	end
	return "-", C.muted, false
end

local function updateButtons()
	local data = DataController.get() or {}
	local now = workspace:GetServerTimeNow()
	for id, btn in brewButtons do
		if btn.Parent then
			local text, color, can = brewState(data, id, now)
			brewable[id] = can
			btn.Text = text
			btn.BackgroundColor3 = if can then C.green else C.disabled
			btn.TextColor3 = if can then C.panel else color
			btn.AutoButtonColor = can
		end
	end
end

local function buildList()
	local scroll = listScroll
	if not scroll then
		return
	end
	scroll:ClearAllChildren()
	table.clear(brewButtons)
	table.clear(brewable)
	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = scroll,
	})
	local data = DataController.get() or {}
	local now = workspace:GetServerTimeNow()
	for order, recipe in Brewery.recipes do
		local def = Potions.byId[recipe.potionId]
		if def then
			local text, color, can = brewState(data, recipe.potionId, now)
			local row: Frame = make("Frame", {
				Name = recipe.potionId,
				BackgroundColor3 = C.inset,
				BorderSizePixel = 0,
				Size = UDim2.new(1, -6, 0, 72),
				LayoutOrder = order,
				Parent = scroll,
			}, {
				corner(8),
				make("UIStroke", { Color = def.color, Transparency = 0.6, Thickness = 1 }),
			})
			label({
				Text = def.name .. "  -  " .. def.blurb,
				TextSize = 15,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(12, 8),
				Size = UDim2.new(1, -170, 0, 20),
				Parent = row,
			})
			label({
				Text = string.format(
					"%s coins  ·  %s essence  ·  %s",
					NumberFormat.short(recipe.coins),
					NumberFormat.short(recipe.essence),
					formatTime(recipe.seconds)
				),
				Font = Enum.Font.GothamMedium,
				TextSize = 14,
				TextColor3 = C.muted,
				Position = UDim2.fromOffset(12, 34),
				Size = UDim2.new(1, -170, 0, 18),
				Parent = row,
			})
			local btn: TextButton = make("TextButton", {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -10, 0.5, 0),
				Size = UDim2.fromOffset(146, 44),
				BackgroundColor3 = if can then C.green else C.disabled,
				BorderSizePixel = 0,
				AutoButtonColor = can,
				Font = Enum.Font.GothamBlack,
				Text = text,
				TextSize = 14,
				TextColor3 = if can then C.panel else color,
				Parent = row,
			}, { corner(8) })
			brewButtons[recipe.potionId] = btn
			brewable[recipe.potionId] = can
			btn.Activated:Connect(function()
				if brewable[recipe.potionId] then
					requestStart(recipe.potionId)
				end
			end)
		end
	end
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
end

local function refreshJob()
	local data = DataController.get() or {}
	local now = workspace:GetServerTimeNow()
	local j = BreweryRules.job(data)
	if walletLabel then
		walletLabel.Text = string.format(
			"%s coins  ·  %s essence",
			NumberFormat.short(if typeof(data.coins) == "number" then data.coins else 0),
			NumberFormat.short(BreweryRules.essenceOf(data))
		)
	end
	if not (jobTitle and jobTime and jobFill and claimButton) then
		return
	end
	if not j then
		jobTitle.Text = "Cauldron is empty"
		jobTime.Text = "Pick a recipe below"
		jobFill.Size = UDim2.fromScale(0, 1)
		claimButton.Visible = false
		return
	end
	jobTitle.Text = potionName(j.potionId)
	local left = math.max(0, j.endsAt - now)
	local total = math.max(1, j.endsAt - j.startedAt)
	jobFill.Size = UDim2.fromScale(math.clamp(1 - left / total, 0, 1), 1)
	if left <= 0 then
		jobTime.Text = "Ready!"
		claimButton.Visible = true
	else
		jobTime.Text = formatTime(left) .. " left"
		claimButton.Visible = false
	end
end

local function refresh()
	setBrewing(brewingNow())
	if not isOpen then
		return
	end
	refreshJob()
	buildList()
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
		Name = "BreweryUI",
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
		make("UIStroke", { Color = C.green, Transparency = 0.35, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(300, 240), Vector2.new(720, 540)) -- always inside the safe area (phone test K3)

	label({
		Text = "STATION // BREWERY",
		TextSize = 14,
		TextColor3 = C.green,
		Size = UDim2.new(0.6, 0, 0, 16),
		Parent = panel,
	})
	label({
		Text = string.upper(if STATION then STATION.name else "Potion Brewery"),
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(0.6, 0, 0, 32),
		Parent = panel,
	})
	walletLabel = label({
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -60, 0, 14),
		Size = UDim2.fromOffset(240, 30),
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
		TextSize = 14,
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
		BackgroundColor3 = C.green,
		BorderSizePixel = 0,
		Parent = track,
	}, { corner(4) })
	local claim: TextButton = make("TextButton", {
		Name = "Claim",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 10),
		Size = UDim2.fromOffset(130, 40),
		BackgroundColor3 = C.amber,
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
		TextSize = 14,
		Position = UDim2.fromOffset(0, 134),
		Size = UDim2.new(1, 0, 0, 18),
		Parent = panel,
	})
	listScroll = make("ScrollingFrame", {
		Name = "Recipes",
		Position = UDim2.fromOffset(0, 156),
		Size = UDim2.new(1, 0, 1, -156),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		Parent = panel,
	})

	sg.Parent = player:WaitForChild("PlayerGui")

	-- the bar and timer tick while the panel is open (started after parenting: the loop ends once sg has no parent)
	-- the recipe list is rebuilt once, when the brew turns finished (not on every tick after that)
	task.spawn(function()
		local wasFinished = BreweryRules.isFinished(DataController.get() or {}, workspace:GetServerTimeNow())
		while sg.Parent and guiTrove == trove do
			task.wait(0.5)
			local finished = BreweryRules.isFinished(DataController.get() or {}, workspace:GetServerTimeNow())
			if isOpen then
				refreshJob()
				if finished and not wasFinished then
					buildList()
				end
			end
			wasFinished = finished
		end
	end)
	return sg
end

function BreweryController.open()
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

function BreweryController.close()
	close()
end

function BreweryController.isOpen(): boolean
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
	local existing = part:FindFirstChild("BreweryPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "BreweryPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Brew"
	prompt.ObjectText = if STATION then STATION.name else "Potion Brewery"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
	prompt.Triggered:Connect(BreweryController.open)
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
	setBrewing(brewingNow())
end

function BreweryController.start()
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

	-- bubbles bob while a brew runs (a finished brew waiting to be claimed keeps bubbling too)
	RunService.Heartbeat:Connect(function()
		if brewingNow() and isAtBase() then
			animateBubbles(os.clock())
		end
	end)

	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "brewery" then
			refresh()
		elseif (key == "coins" or key == "essence" or key == "stats") and isOpen then
			refreshJob()
			updateButtons()
		end
	end)
	DataController.Loaded:Connect(function()
		setBrewing(brewingNow())
	end)
end

return BreweryController
