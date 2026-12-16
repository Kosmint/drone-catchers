--!strict
-- TutorialController (Stage 10 #473): the first-run tutorial on screen (plan/00_GAME_DESIGN.md §14).
-- A view of data.tutorial (TutorialService decides every step):
--   * one short line at a time in a small card ("STEP 2 / 7" + the text from Config/Tutorial) with
--     a Skip button (asks once more before it skips). At the base it sits just above the launch
--     buttons, so it never covers the station arrows in the upper half of the view (at the top it
--     hid the console's arrow on a phone); in flight it sits above the cargo bay, between the HUD buttons;
--   * at the base a bobbing arrow over the next station (launch console, Market, Galaxy Aquarium,
--     Drone Hangar), placed like the station status cards (StationBillboard: just above the Sign,
--     which is in view from the paths). Only the arrow: the card above already names the station,
--     and a name pill over the console sat behind that card from the spawn. Not AlwaysOnTop: those billboards don't draw in this place
--     (measured 2026-12-04: an AlwaysOnTop test card never showed, the same card without it did);
--     while that station is out of view (the Market is behind the spawn), an arrow beside the
--     card turns toward it;
--   * in flight a glow on the right button (BEAM while catching, RECALL to fly home);
--   * the WalkToConsole step is the only one the client reports (TutorialReport), when the
--     character is near the console.
-- Hidden under any open window at the base (ModalState), shown again when it closes.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local BeamHintText = require(Shared.BeamHintText)
local Net = require(Shared.Net)
local Base = require(Shared.Config.Base)
local EconomyRules = require(Shared.EconomyRules)
local Tutorial = require(Shared.Config.Tutorial)
local TutorialRules = require(Shared.TutorialRules)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local CatchEvents = require(Controllers.CatchEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local InputController = require(Controllers.InputController)
local ModalState = require(Controllers.ModalState)
local PanelLayout = require(Controllers.PanelLayout)
local PlotLocator = require(Controllers.PlotLocator)
local StationBillboard = require(Controllers.StationBillboard)
local UiLayers = require(Controllers.UiLayers)

local player = Players.LocalPlayer

local TutorialController = {}

-- Text must be >= 10.5 real px; the scale floor is 0.65, so no TextSize below 17 (17 * 0.65 = 11).
local TEXT_MIN = 17
local CARD_W = 460
local CARD_TOP = 84 -- logical px: under the sky event chip (only until the HUD's launch buttons exist)
local CARD_GAP = 10 -- real px between the card and the launch buttons under it
local CARD_TOP_FLIGHT = 8 -- fallback in flight when the cargo bay is not there yet
local CARD_MIN_W = 300 -- the narrowest the card gets in flight (it squeezes between the HUD buttons)
local CARD_FLIGHT_GAP = 10 -- real px between the card and the cargo bay under it in flight
local CATCH_GOAL = 3 -- Catch3: creatures to catch (same number as Shared/TutorialRules)
local EDGE_MARGIN = 120 -- real px: a station this close to the screen's side edge counts as out of view
local SIDE_GAP = 14 -- real px between the hint card and the turn arrow beside it
local CONSOLE_REACH = 14 -- studs: close enough to the launch console for WalkToConsole
local BEACON_RANGE = 400 -- studs: the arrow shows from anywhere on the plot

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(160, 180, 212),
	cyan = Color3.fromRGB(57, 213, 255),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
}

-- where each base step points: path under the player's plot to the station prompt's part
local TARGETS: { [string]: { string } } = {
	WalkToConsole = { "LaunchPad", "Console" },
	Launch = { "LaunchPad", "Console" },
	SellOne = { "Market", "Prompt" },
	PlaceOne = { "Aquarium", "Prompt" },
	BuyDroneUpgrade = { "Hangar", "Prompt" },
}
-- SellOne / PlaceOne with no creature to use (#862): the card and the arrow lead to the next flight
local NEEDS_FLIGHT: { [string]: string } = {
	SellOne = "No creature to sell. Press LAUNCH and catch one!",
	PlaceOne = "No creature to place. Press LAUNCH and catch one!",
}
-- which flight HUD button glows (HUD.Flight.<name>)
local GLOW: { [string]: string } = {
	Catch3 = "Beam",
	Recall = "Recall",
}

local stepById: { [string]: number } = {}
for i, s in Tutorial.steps do
	stepById[s.id] = i
end

local gui: ScreenGui? = nil
local card: Frame? = nil
local stepLabel: TextLabel? = nil
local textLabel: TextLabel? = nil
local skipButton: TextButton? = nil
local confirmSkip = false

local beacon: BillboardGui? = nil
local beaconStep: string? = nil
local beaconPart: BasePart? = nil -- the target part (the Adornee may move onto the station's Sign)
local pointerGui: ScreenGui? = nil -- the edge arrow (own ScreenGui: real pixels, no UIScale)
local edgeArrow: TextLabel? = nil
local glowTrove: any = nil
local glowStep: string? = nil
local reported: { [string]: boolean } = {}
local caught = 0 -- server-confirmed catches counted for the Catch3 step ("1 / 3")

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

----------------------------------------------------------------------------
-- state
----------------------------------------------------------------------------
-- the current step id, or nil when the tutorial isn't running
local function currentStep(): (string?, number)
	local data = DataController.get()
	local t = if type(data) == "table" then data.tutorial else nil
	if type(t) ~= "table" or t.started ~= true or t.done == true or t.skipped == true then
		return nil, 0
	end
	local index = (if type(t.step) == "number" then math.floor(t.step) else 0) + 1
	local step = Tutorial.steps[index]
	return if step then step.id else nil, index
end

local function inFlight(): boolean
	return FlightController.state.active == true
end

local function atBase(): boolean
	return ExpeditionController.isAtBase() and not inFlight()
end

local function targetPart(stepId: string): BasePart?
	local path = TARGETS[stepId]
	local node: Instance? = PlotLocator.root()
	if not (path and node) then
		return nil
	end
	for _, name in path do
		node = (node :: Instance):FindFirstChild(name)
		if not node then
			return nil
		end
	end
	local n = node :: Instance
	if n:IsA("BasePart") then
		return n
	elseif n:IsA("Model") then
		return n.PrimaryPart or n:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

----------------------------------------------------------------------------
-- step text
----------------------------------------------------------------------------
-- The beam input of the current device, read from the Beam action's bindings (not hard-coded).
local function beamHint(): string
	local device = InputController.device()
	if device == "touch" then
		return "Hold the BEAM button on 3 creatures to catch them."
	end
	local keys: { string } = {}
	local pad: { string } = {}
	local ok, action = pcall(InputController.action, "Beam")
	if ok then
		for _, b in action:GetChildren() do
			if b:IsA("InputBinding") then
				local name = b.KeyCode.Name
				if
					string.sub(name, 1, 6) == "Button"
					or string.sub(name, 1, 10) == "Thumbstick"
					or string.sub(name, 1, 4) == "DPad"
				then
					table.insert(pad, name)
				elseif name ~= "Unknown" and name ~= "None" and name ~= "Touch" then
					table.insert(keys, name)
				end
			end
		end
	end
	if device == "gamepad" then
		local PAD_NAMES = { ButtonR2 = "RT", ButtonL2 = "LT", ButtonR1 = "RB", ButtonL1 = "LB" }
		local n = pad[1]
		local label = if n then (PAD_NAMES[n] or string.sub(n, 7)) else "the trigger"
		return `Hold {label} on 3 creatures to catch them.`
	end
	return BeamHintText.pcHint(keys, CATCH_GOAL)
end

local function needsFlight(stepId: string): boolean
	return TutorialRules.needsFlight(stepId, DataController.get())
end

-- lowest price among the drone upgrades the Hangar sells (nil when none can be bought)
local function cheapestDroneCost(data: any): number?
	if type(data) ~= "table" then
		return nil
	end
	local best: number? = nil
	for id in Base.forSale.drone do
		local q = EconomyRules.quote(data, "drone", id)
		if q.reason ~= "unknown" and q.reason ~= "max" and (best == nil or q.cost < best) then
			best = q.cost
		end
	end
	return best
end

-- BuyDroneUpgrade without the coins: "SellOne" or "Launch" (also the beacon target), else nil
local function coinDetour(stepId: string): string?
	local data = DataController.get()
	return TutorialRules.coinDetour(stepId, data, cheapestDroneCost(data))
end

-- the card's line for a step: device-aware beam hint, LAUNCH on step 1, "fly again" at the base
local function stepText(stepId: string, index: number, base: boolean): string
	if stepId == "WalkToConsole" then
		return "Press LAUNCH to fly (or walk to the launch console)."
	elseif stepId == "Catch3" then
		if base then
			return `Caught {caught} / {CATCH_GOAL}. Press LAUNCH to fly again!`
		end
		return `{beamHint()}\nCaught {caught} / {CATCH_GOAL}`
	elseif coinDetour(stepId) ~= nil then
		if not base then
			return "Catch creatures, then press Recall to fly home."
		end
		return if coinDetour(stepId) == "SellOne"
			then "Not enough coins yet. Sell a creature at the Market!"
			else "Not enough coins yet. Press LAUNCH and catch more!"
	elseif NEEDS_FLIGHT[stepId] and needsFlight(stepId) then
		return if base then NEEDS_FLIGHT[stepId] else "Catch a creature, then press Recall to fly home."
	end
	return Tutorial.steps[index].text
end

----------------------------------------------------------------------------
-- the hint card
----------------------------------------------------------------------------
local function buildGui(trove: any)
	local sg: ScreenGui = make("ScreenGui", {
		Name = "TutorialUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Hud,
		Enabled = false,
	})
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove)
	local f: Frame = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, CARD_TOP),
		Size = UDim2.fromOffset(CARD_W, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Parent = sg,
	}, {
		corner(14),
		make("UIStroke", { Color = C.cyan, Transparency = 0.3, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	stepLabel = make("TextLabel", {
		Name = "Step",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -96, 0, 20),
		Font = Enum.Font.GothamBlack,
		Text = "",
		TextColor3 = C.cyan,
		TextSize = TEXT_MIN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = f,
	})
	textLabel = make("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.new(1, -96, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Font = Enum.Font.GothamBold,
		Text = "",
		TextColor3 = C.fg,
		TextSize = 20,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = f,
	})
	local skip: TextButton = make("TextButton", {
		Name = "Skip",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(84, 44),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		Text = "Skip",
		TextColor3 = C.muted,
		TextSize = TEXT_MIN,
		Parent = f,
	}, { corner(10) })
	local function onSkip()
		if not confirmSkip then
			confirmSkip = true
			skip.Text = "Sure?"
			skip.TextColor3 = C.danger
			task.delay(3, function()
				if confirmSkip and skip.Parent then
					confirmSkip = false
					skip.Text = "Skip"
					skip.TextColor3 = C.muted
				end
			end)
			return
		end
		confirmSkip = false
		task.spawn(function()
			pcall(Net.invoke, "SkipTutorial")
		end)
	end
	trove:Connect(skip.Activated, onSkip)
	PanelLayout.padHit(skip, onSkip)
	sg.Parent = player:WaitForChild("PlayerGui")
	gui, card, skipButton = sg, f, skip

	local pg: ScreenGui = make("ScreenGui", {
		Name = "TutorialPointer",
		ResetOnSpawn = false,
		IgnoreGuiInset = true, -- viewport pixels, as WorldToViewportPoint gives them
		DisplayOrder = UiLayers.Hud,
		Enabled = false,
	})
	trove:Add(pg)
	edgeArrow = make("TextLabel", {
		Name = "EdgeArrow",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(64, 64),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.12,
		Font = Enum.Font.GothamBlack,
		Text = "▲",
		TextColor3 = C.amber,
		TextSize = 34,
		Visible = false,
		Parent = pg,
	}, {
		corner(32),
		make("UIStroke", { Color = C.amber, Thickness = 3, Transparency = 0.1 }),
	})
	pg.Parent = player:WaitForChild("PlayerGui")
	pointerGui = pg
end

-- every frame while the arrow is up: when the station is out of view (behind the camera or past a
-- side edge), a "turn this way" arrow next to the hint card, on the side to turn to, bobbing that
-- way. Next to the card, not on the screen edge: there it ran into the HUD's button columns on a
-- phone, and the player is reading the card anyway. Only the side matters: a station straight
-- ahead whose own arrow sits up behind the top HUD row is still in view (its building is).
local function updateEdgeArrow()
	local arrow = edgeArrow
	local b = beacon
	local c = card
	if not (arrow and pointerGui and pointerGui.Enabled) then
		return
	end
	local adornee = b and b.Adornee
	local cam = workspace.CurrentCamera
	if not (b and adornee and adornee:IsA("BasePart") and cam and c) then
		arrow.Visible = false
		return
	end
	local world = adornee.Position + b.StudsOffsetWorldSpace
	local p = cam:WorldToViewportPoint(world)
	local width = cam.ViewportSize.X
	if p.Z > 0 and p.X >= EDGE_MARGIN and p.X <= width - EDGE_MARGIN then
		arrow.Visible = false
		return
	end
	local right = cam.CFrame:PointToObjectSpace(world).X >= 0
	-- AbsolutePosition is below the top inset; this gui ignores the inset: add it back
	local inset = GuiService:GetGuiInset()
	local pos, size = c.AbsolutePosition + inset, c.AbsoluteSize
	local half = arrow.AbsoluteSize.X / 2
	local bob = 6 * math.sin(os.clock() * 6)
	local x = if right then pos.X + size.X + SIDE_GAP + half + bob else pos.X - SIDE_GAP - half - bob
	arrow.Position = UDim2.fromOffset(x, pos.Y + size.Y / 2)
	arrow.Rotation = if right then 90 else -90 -- the glyph points up
	arrow.Visible = true
end

local function pop(target: GuiObject)
	local s = target:FindFirstChildOfClass("UIScale") or make("UIScale", { Parent = target })
	s.Scale = 1.08
	TweenService:Create(s, TweenInfo.new(0.3, Enum.EasingStyle.Back), { Scale = 1 }):Play()
end

----------------------------------------------------------------------------
-- the base arrow
----------------------------------------------------------------------------
local function clearBeacon()
	if beacon then
		beacon:Destroy()
		beacon = nil
	end
	beaconStep, beaconPart = nil, nil
end

local function showBeacon(stepId: string, part: BasePart)
	local adornee = beacon and beacon.Adornee
	if beacon and beaconStep == stepId and beaconPart == part and adornee and adornee:IsDescendantOf(workspace) then
		return
	end
	-- (rebuilt when the Sign it sat on streamed out: StationBillboard only follows the first one)
	clearBeacon()
	local b: BillboardGui = make("BillboardGui", {
		Name = "TutorialBeacon",
		LightInfluence = 0,
		ResetOnSpawn = false,
		Size = UDim2.fromOffset(90, 70),
	})
	-- above the station's Sign; the launch pad has no Sign: then just above the console, the
	-- arrow's tip on its top edge
	local root = PlotLocator.root()
	local station: Instance = part
	while root and station.Parent and station.Parent ~= root do
		station = station.Parent :: Instance
	end
	if station.Parent ~= root then
		station = part -- not under the plot: no Sign lookup outside the target
	end
	StationBillboard.place(b, part, station)
	if b.Adornee == part then
		b.StudsOffsetWorldSpace = Vector3.new(0, part.Size.Y / 2 + 0.3, 0)
		b.SizeOffset = Vector2.new(0, 0.5)
	end
	b.MaxDistance = BEACON_RANGE
	local arrow: TextLabel = make("TextLabel", {
		Name = "Arrow",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(90, 62),
		TextYAlignment = Enum.TextYAlignment.Bottom, -- the tip near the card's bottom edge
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		Text = "▼",
		TextColor3 = C.amber,
		TextSize = 72,
		TextStrokeColor3 = C.panel,
		TextStrokeTransparency = 0.2,
		Parent = b,
	})
	TweenService:Create(
		arrow,
		TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Position = UDim2.new(0.5, 0, 0, 8) }
	):Play()
	b.Parent = player:WaitForChild("PlayerGui")
	beacon, beaconStep, beaconPart = b, stepId, part
end

----------------------------------------------------------------------------
-- the flight button glow
----------------------------------------------------------------------------
local function clearGlow()
	if glowTrove then
		glowTrove:Clean()
		glowTrove = nil
	end
	glowStep = nil
end

local function showGlow(stepId: string)
	if glowStep == stepId then
		return
	end
	clearGlow()
	local hud = player:FindFirstChildOfClass("PlayerGui") and player.PlayerGui:FindFirstChild("HUD")
	local flight = hud and hud:FindFirstChild("Flight")
	local btn = flight and flight:FindFirstChild(GLOW[stepId] or "")
	if not (btn and btn:IsA("GuiObject")) then
		return
	end
	local trove = Trove.new()
	local ring: Frame = trove:Add(make("Frame", {
		Name = "TutorialGlow",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 14, 1, 14),
		BackgroundTransparency = 1,
		ZIndex = (btn :: GuiObject).ZIndex + 5,
		Parent = btn,
	}, {
		corner(999),
		make("UIStroke", { Name = "Stroke", Color = C.amber, Thickness = 4, Transparency = 0 }),
	}))
	local stroke = ring:FindFirstChild("Stroke") :: UIStroke
	local tween = TweenService:Create(
		stroke,
		TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Transparency = 0.75, Thickness = 7 }
	)
	tween:Play()
	trove:Add(function()
		tween:Cancel()
	end)
	glowTrove, glowStep = trove, stepId
end

----------------------------------------------------------------------------
-- update
----------------------------------------------------------------------------
local lastShown: string? = nil

-- station prompts on screen (a set, not a counter: a prompt can vanish without PromptHidden)
local shownPrompts: { [ProximityPrompt]: boolean } = {}
local lastPromptAt = -math.huge
local cardAtTop = false -- the place last applied at the base
local cardTween: Tween? = nil
local PROMPT_HOLD = 0.5 -- s without a prompt before the card goes back down
local MOVE_TIME = 0.2

-- true while a prompt is shown, and for PROMPT_HOLD after the last one
local function promptUp(): boolean
	for p in shownPrompts do
		if p.Parent and p:IsDescendantOf(game) and p.Enabled then
			lastPromptAt = os.clock()
			return true
		else
			shownPrompts[p] = nil
		end
	end
	return os.clock() - lastPromptAt < PROMPT_HOLD
end

-- the card's (anchor Y, logical Y): at the base its bottom edge just above the top of the HUD's
-- lower launch group (chapter picker / LAUNCH), measured on screen; in flight at the top
local function cardPlace(flying: boolean, atTop: boolean): (number, number)
	local sg = gui
	if atTop and not flying then
		return 0, CARD_TOP -- a station prompt is on screen: out of its way
	end
	if flying and InputController.device() ~= "touch" then
		-- PC / gamepad: under the sky event chip, clear of the toasts above the cargo bay
		return 0, CARD_TOP
	end
	if flying then
		-- bottom centre just above the cargo bay: the top has the battery / zone panels on a phone
		local fh = player.PlayerGui:FindFirstChild("HUD")
		local fl = fh and fh:FindFirstChild("Flight")
		local bay = fl and fl:FindFirstChild("CargoBay")
		if not (sg and bay and bay:IsA("GuiObject") and bay.Visible) then
			return 0, CARD_TOP_FLIGHT
		end
		local sc = sg:FindFirstChild("PanelScale")
		local sv = if sc and sc:IsA("UIScale") and sc.Scale > 0 then sc.Scale else 1
		return 1, (bay.AbsolutePosition.Y - sg.AbsolutePosition.Y - CARD_FLIGHT_GAP) / sv
	end
	local hud = player.PlayerGui:FindFirstChild("HUD")
	local base = hud and hud:FindFirstChild("Base")
	if not (sg and hud and hud:IsA("ScreenGui") and base and base:IsA("GuiObject")) then
		return 0, CARD_TOP
	end
	local top = math.huge
	for _, c in base:GetChildren() do
		-- the lower half only (the wallet sits in the top corner of the same frame)
		if c:IsA("GuiObject") and c.Visible and c.AbsolutePosition.Y > base.AbsoluteSize.Y * 0.4 then
			top = math.min(top, c.AbsolutePosition.Y)
		end
	end
	local scaleObj = sg:FindFirstChild("PanelScale")
	local scale = if scaleObj and scaleObj:IsA("UIScale") and scaleObj.Scale > 0 then scaleObj.Scale else 1
	if top == math.huge then
		return 0, CARD_TOP
	end
	local real = hud.AbsolutePosition.Y + top - sg.AbsolutePosition.Y - CARD_GAP
	return 1, real / scale
end

-- the card's width: in flight it stays clear of the BEAM / RECALL buttons on the right (same room
-- on the left, so it stays centred over the cargo bay), at the base the usual width
local function cardWidth(flying: boolean): number
	local sg = gui
	if not (flying and sg) then
		return CARD_W
	end
	local hud = player.PlayerGui:FindFirstChild("HUD")
	local fl = hud and hud:FindFirstChild("Flight")
	local left = math.huge
	for _, name in { "Beam", "Recall" } do
		local b = fl and fl:FindFirstChild(name)
		if b and b:IsA("GuiObject") and b.Visible then
			left = math.min(left, b.AbsolutePosition.X)
		end
	end
	if left == math.huge then
		return CARD_W
	end
	local sc = sg:FindFirstChild("PanelScale")
	local sv = if sc and sc:IsA("UIScale") and sc.Scale > 0 then sc.Scale else 1
	local half = left - sg.AbsolutePosition.X - sg.AbsoluteSize.X / 2 - 12
	return math.clamp(2 * half / sv, CARD_MIN_W, CARD_W)
end

local function update()
	local stepId, index = currentStep()
	local sg = gui
	if not sg then
		return
	end
	if not stepId then
		sg.Enabled = false
		if pointerGui then
			pointerGui.Enabled = false
		end
		clearBeacon()
		clearGlow()
		lastShown = nil
		return
	end
	local flying = inFlight()
	local base = atBase()
	local covered = base and ModalState.isCovered()
	sg.Enabled = (flying or base) and not covered
	if card then
		local wantTop = base and promptUp()
		local anchorY, y = cardPlace(flying, wantTop)
		local moving = cardTween ~= nil and cardTween.PlaybackState == Enum.PlaybackState.Playing
		if base and wantTop ~= cardAtTop and sg.Enabled and not moving then
			-- same screen position, new anchor, then slide to the new place
			local sc = sg:FindFirstChild("PanelScale")
			local sv = if sc and sc:IsA("UIScale") and sc.Scale > 0 then sc.Scale else 1
			local h = card.AbsoluteSize.Y / sv
			local topEdge = card.Position.Y.Offset - card.AnchorPoint.Y * h
			card.AnchorPoint = Vector2.new(0.5, anchorY)
			card.Position = UDim2.new(0.5, 0, 0, topEdge + anchorY * h)
			local tw = TweenService:Create(
				card,
				TweenInfo.new(MOVE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Position = UDim2.new(0.5, 0, 0, y) }
			)
			cardTween = tw
			tw:Play()
		elseif not moving then
			card.AnchorPoint = Vector2.new(0.5, anchorY)
			card.Position = UDim2.new(0.5, 0, 0, y)
		end
		cardAtTop = wantTop
		card.Size = UDim2.fromOffset(cardWidth(flying), 0)
	end
	if stepLabel and textLabel then
		stepLabel.Text = `STEP {index} / {#Tutorial.steps}`
		textLabel.Text = stepText(stepId, index, base)
	end
	if lastShown ~= stepId then
		lastShown = stepId
		caught = 0
		table.clear(reported) -- a step shown again (e.g. after `tutorial reset`) may report again
		confirmSkip = false
		if skipButton then
			skipButton.Text = "Skip"
			skipButton.TextColor3 = C.muted
		end
		if card and sg.Enabled then
			pop(card)
		end
	end
	-- arrow at the base, glow in flight
	local target = coinDetour(stepId) or (if needsFlight(stepId) then "Launch" else stepId)
	local part = if base and not covered then targetPart(target) else nil
	if part then
		showBeacon(target, part)
	else
		clearBeacon()
	end
	if pointerGui then
		pointerGui.Enabled = part ~= nil
	end
	if flying and GLOW[stepId] then
		showGlow(stepId)
	else
		clearGlow()
	end
	-- the one client step: near the launch console
	if stepId == "WalkToConsole" and base and not reported[stepId] then
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local console = targetPart("WalkToConsole")
		if root and root:IsA("BasePart") and console then
			local d = (root.Position - console.Position) * Vector3.new(1, 0, 1)
			if d.Magnitude <= CONSOLE_REACH then
				reported[stepId] = true
				task.spawn(function()
					local ok, res = pcall(Net.invoke, "TutorialReport", stepId)
					if
						ok
						and typeof(res) == "table"
						and (res.ok or res.reason == "wrong_step" or res.reason == "inactive")
					then
						return -- done, or the server has already moved on: DataChanged brings the new step
					end
					-- no reply (rate limit, network): try again in a moment, not every tick
					task.wait(2)
					reported[stepId] = nil
				end)
			end
		end
	end
end

function TutorialController.start()
	buildGui(Trove.new())
	DataController.Changed:Connect(function(key: string)
		if key == "tutorial" or key == "coins" or key == "creatures" then
			update()
		end
	end)
	ModalState.Changed:Connect(update)
	ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
		shownPrompts[prompt] = true
		update()
	end)
	ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
		shownPrompts[prompt] = nil
		lastPromptAt = os.clock()
	end)
	CatchEvents.Caught:Connect(function(info: any)
		-- a server-confirmed catch (test catches don't count); the count restarts with the step
		if currentStep() == "Catch3" and not (type(info) == "table" and info.isTest) then
			caught = math.min(caught + 1, CATCH_GOAL)
			update()
		end
	end)
	RunService.RenderStepped:Connect(updateEdgeArrow)
	task.spawn(function()
		while true do
			task.wait(0.25)
			update()
		end
	end)
end

return TutorialController
