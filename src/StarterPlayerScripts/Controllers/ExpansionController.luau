--!strict
-- ExpansionController (Stage 7 #270): "For Sale" deed for the next base expansion, the deed card,
-- the build-in animation and the unlock toast.
--   * ExpansionService publishes the deed spot as the plot attribute "Deed_<id>" (the land model
--     itself is hidden until bought). A local invisible Part with a ProximityPrompt + "For Sale"
--     sign stands there for the NEXT expansion only (Config/Expansions order).
--   * The prompt opens a small card: name, bonus, cost, Buy (BuyExpansion). X / Esc / B close it.
--   * When data.base.expansions gains an id (and the land model shows up in the plot):
--     toast, sound, parts rise from 6 studs below with a short stagger, dust burst.
-- Other players only see the land (the server moves the model into their view of the plot).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Expansions = require(Shared.Config.Expansions)
local ExpansionRules = require(Shared.ExpansionRules)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local PanelClose = require(Shared.Util.PanelClose)
local StationRules = require(Shared.StationRules)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local PlotLocator = require(Controllers.PlotLocator)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local ExpansionController = {}

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
}
local FONT = Enum.Font.GothamBold
local FONT_BODY = Enum.Font.GothamMedium

local RISE_DEPTH = 6 -- studs the land rises from
local RISE_TIME = 0.6
local STAGGER = 0.04
local MAX_STAGGER = 0.8

local REASONS: { [string]: string } = {
	coins = "Not enough coins",
	locked = "Reach the Edge of Space first",
	requires = "Buy the previous expansion first",
	busy = "Land first",
	owned = "Already yours",
	not_on_plot = "Go back to your base to do this!",
}

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	inst.Parent = parent
	return inst
end

local function bonusText(id: string): string
	local e = Expansions.byId[id]
	return if e then e.blurb else ""
end

-- state
local deedPart: Part? = nil
local deedId: string? = nil
local signModel: Model? = nil
local prompt: ProximityPrompt? = nil
local known: { [string]: boolean } = {} -- owned ids we have already announced
local fresh: { [string]: boolean } = {} -- bought just now, waiting for the animation
local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local isBuying = false
local statusLabel: TextLabel? = nil
local buyButton: TextButton? = nil
local nameLabel: TextLabel? = nil
local blurbLabel: TextLabel? = nil
local costLabel: TextLabel? = nil
local toastGui: ScreenGui? = nil
local toastLabel: TextLabel? = nil
local toastToken = 0

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

----------------------------------------------------------------------------
-- toast
----------------------------------------------------------------------------
local function showToast(text: string)
	if not toastGui then
		local sg = make("ScreenGui", {
			Name = "ExpansionToast",
			ResetOnSpawn = false,
			DisplayOrder = UiLayers.Card,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		}, player:WaitForChild("PlayerGui"))
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 112),
			Size = UDim2.fromOffset(520, 56),
			BackgroundColor3 = C.panelTop,
			BorderSizePixel = 0,
		}, sg)
		make("UICorner", { CornerRadius = UDim.new(0, 12) }, f)
		make("UIStroke", { Color = C.success, Thickness = 2, Transparency = 0.15 }, f)
		make("UISizeConstraint", { MaxSize = Vector2.new(520, 56) }, f)
		toastLabel = make("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -24, 1, 0),
			Position = UDim2.fromOffset(12, 0),
			Font = FONT,
			TextSize = 20,
			TextWrapped = true,
			TextColor3 = C.fg,
			Text = "",
		}, f)
		toastGui = sg
	end
	local sg = toastGui :: ScreenGui
	if toastLabel then
		toastLabel.Text = text
	end
	sg.Enabled = true
	toastToken += 1
	local mine = toastToken
	task.delay(4, function()
		if mine == toastToken then
			sg.Enabled = false
		end
	end)
end

----------------------------------------------------------------------------
-- build-in animation
----------------------------------------------------------------------------
local function ownFolder(): Instance?
	local root = PlotLocator.root()
	return root and root:FindFirstChild(Expansions.folderName)
end

local function animateBuild(model: Instance)
	local parts: { BasePart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	if #parts == 0 then
		return
	end
	table.sort(parts, function(a, b)
		return a.Position.Y < b.Position.Y
	end)
	local home: { [BasePart]: CFrame } = {}
	local minY, sumPos = math.huge, Vector3.zero
	for _, p in parts do
		home[p] = p.CFrame
		p.CFrame = p.CFrame - Vector3.new(0, RISE_DEPTH, 0)
		minY = math.min(minY, p.Position.Y)
		sumPos += p.Position
	end
	for i, p in parts do
		task.delay(math.min((i - 1) * STAGGER, MAX_STAGGER), function()
			if p.Parent then
				TweenService:Create(p, TweenInfo.new(RISE_TIME, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
					CFrame = home[p],
				}):Play()
			end
		end)
	end
	-- dust / sparkle burst at the land's centre
	local centre = sumPos / #parts
	local fx = make("Part", {
		Name = "ExpansionDust",
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Transparency = 1,
		Size = Vector3.one,
		Position = Vector3.new(centre.X, minY + RISE_DEPTH, centre.Z),
	}, workspace)
	local dust = make("ParticleEmitter", {
		Rate = 0,
		Lifetime = NumberRange.new(0.8, 1.4),
		Speed = NumberRange.new(8, 18),
		SpreadAngle = Vector2.new(180, 60),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.5), NumberSequenceKeypoint.new(1, 0) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) }),
		Color = ColorSequence.new(Color3.fromRGB(235, 220, 190)),
		LightEmission = 0.2,
	}, fx)
	local sparkle = make("ParticleEmitter", {
		Rate = 0,
		Lifetime = NumberRange.new(1, 1.8),
		Speed = NumberRange.new(10, 24),
		SpreadAngle = Vector2.new(180, 90),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) }),
		Color = ColorSequence.new(C.amber),
		LightEmission = 1,
	}, fx)
	dust:Emit(40)
	sparkle:Emit(30)
	task.delay(3, function()
		fx:Destroy()
	end)
end

local function tryBuild(id: string)
	if not fresh[id] then
		return
	end
	local folder = ownFolder()
	local model = folder and folder:FindFirstChild(id)
	if model then
		fresh[id] = nil
		animateBuild(model)
	end
end

----------------------------------------------------------------------------
-- deed card
----------------------------------------------------------------------------
local function setStatus(text: string, color: Color3)
	if statusLabel then
		statusLabel.Text = text
		statusLabel.TextColor3 = color
	end
end

local function refreshCard()
	if not (isOpen and gui and deedId) then
		return
	end
	local e = Expansions.byId[deedId]
	local data = DataController.get()
	if not (e and data) then
		return
	end
	if nameLabel then
		nameLabel.Text = e.name
	end
	if blurbLabel then
		blurbLabel.Text = e.blurb
	end
	local altOk = (
		if type(data.stats) == "table" and type(data.stats.bestAltitude) == "number" then data.stats.bestAltitude else 0
	) >= StationRules.edgeOfSpaceKm
	local ok, reason = ExpansionRules.validateBuy(data, deedId, altOk)
	if costLabel then
		costLabel.Text = NumberFormat.commas(e.cost) .. " coins"
		costLabel.TextColor3 = if reason == "coins" then C.danger else C.amber
	end
	if buyButton then
		local can = ok and not isBuying
		buyButton.Text = if isBuying then "..." else "BUY"
		buyButton.BackgroundColor3 = if can then C.cyan else C.disabled
		buyButton.TextColor3 = if can then C.cyanDark else C.muted
	end
	if not isBuying then
		setStatus(if ok then "" else (REASONS[reason or ""] or ""), if reason == "coins" then C.danger else C.amber)
	end
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	if gui then
		gui.Enabled = false
	end
	ModalState.uncover("expansion")
end

local function onBuyClicked()
	local id = deedId
	local data = DataController.get()
	if isBuying or not id or not data then
		return
	end
	local e = Expansions.byId[id]
	local altOk = (
		if type(data.stats) == "table" and type(data.stats.bestAltitude) == "number" then data.stats.bestAltitude else 0
	) >= StationRules.edgeOfSpaceKm
	local ok, reason = ExpansionRules.validateBuy(data, id, altOk)
	if not ok then
		setStatus(REASONS[reason or ""] or "Can't buy", C.amber)
		return
	end
	isBuying = true
	refreshCard()
	task.spawn(function()
		local okCall, res = pcall(function()
			return Net.invoke("BuyExpansion", id)
		end)
		isBuying = false
		if okCall and type(res) == "table" and res.ok == true then
			setStatus(e.name .. " is yours!", C.success)
			close() -- the toast + build-in come from the data change
		else
			local why = if okCall and type(res) == "table" and type(res.reason) == "string" then res.reason else ""
			setStatus(REASONS[why] or "Try again", C.danger)
		end
		refreshCard()
	end)
end

local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	local sg = make("ScreenGui", {
		Name = "ExpansionUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	}, player:WaitForChild("PlayerGui"))
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove) -- the panel scale rule + safe area (phone test K3)
	PanelClose.bind(trove, close)
	local panel = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 300),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		Active = true,
	}, sg)
	make("UICorner", { CornerRadius = UDim.new(0, 14) }, panel)
	make("UIStroke", { Color = C.cyan, Thickness = 2, Transparency = 0.4 }, panel)
	make("UIScale", {}, panel)
	PanelLayout.fit(panel, Vector2.zero, Vector2.new(420, 300)) -- always inside the safe area (phone test K3)
	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 12),
		Size = UDim2.fromOffset(300, 22),
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "LAND FOR SALE",
	}, panel)
	nameLabel = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 36),
		Size = UDim2.new(1, -40, 0, 44),
		Font = FONT,
		TextSize = 34,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
	}, panel)
	blurbLabel = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 88),
		Size = UDim2.new(1, -40, 0, 54),
		Font = FONT_BODY,
		TextSize = 20,
		TextWrapped = true,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Text = "",
	}, panel)
	costLabel = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 150),
		Size = UDim2.new(1, -40, 0, 30),
		Font = FONT,
		TextSize = 26,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
	}, panel)
	statusLabel = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 184),
		Size = UDim2.new(1, -40, 0, 24),
		Font = FONT_BODY,
		TextSize = 18,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
	}, panel)
	local btn = make("TextButton", {
		Name = "Buy",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.fromOffset(240, 52),
		Font = FONT,
		TextSize = 26,
		Text = "BUY",
		BackgroundColor3 = C.cyan,
		TextColor3 = C.cyanDark,
		AutoButtonColor = true,
	}, panel)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, btn)
	trove:Connect(btn.Activated, onBuyClicked)
	buyButton = btn
	local x = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 10),
		Size = UDim2.fromOffset(36, 36),
		Font = FONT,
		TextSize = 22,
		Text = "X",
		BackgroundColor3 = C.panelTop,
		TextColor3 = C.fg,
	}, panel)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, x)
	trove:Connect(x.Activated, close)
	PanelLayout.padHit(x, close) -- a 44 px touch area on phones, look unchanged
	return sg
end

local function open()
	if isOpen or not deedId or not isAtBase() then
		return
	end
	local sg = if gui and gui.Parent then gui else buildGui()
	gui = sg
	isOpen = true
	sg.Enabled = true
	ModalState.cover("expansion")
	refreshCard()
end

----------------------------------------------------------------------------
-- deed sign at the edge of the next expansion
----------------------------------------------------------------------------

-- Real sign post on the land: a post and a board (low-poly parts) with a SurfaceGui on both faces.
local SIGN_SHOW = 60 -- studs: hidden further than this from the player, so it never covers stations
local SIGN_HIDE = 66
local BOARD_W = 7
local BOARD_BOTTOM = 3.4 -- studs above the floor: the board never touches the island
local PX_PER_STUD = 50
local SIGN_WOOD = Color3.fromRGB(110, 78, 52)

local function floorY(pos: Vector3): number
	local root = PlotLocator.root()
	if not root then
		return pos.Y
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { root }
	params.IgnoreWater = true
	local hit = workspace:Raycast(pos + Vector3.new(0, 12, 0), Vector3.new(0, -40, 0), params)
	return if hit then hit.Position.Y else pos.Y
end

local function addFace(board: Part, face: Enum.NormalId, title: string, gives: string?)
	local sg = make("SurfaceGui", {
		Face = face,
		SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
		PixelsPerStud = PX_PER_STUD,
		LightInfluence = 0,
		AlwaysOnTop = false,
	}, board)
	local f = make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = C.panelTop, BorderSizePixel = 0 }, sg)
	make("UIStroke", { Color = C.amber, Thickness = 6 }, f)
	local function label(y: number, h: number, font: Enum.Font, color: Color3, max: number, text: string)
		local l = make("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromScale(0.05, y),
			Size = UDim2.fromScale(0.9, h),
			Font = font,
			TextScaled = true,
			TextWrapped = true,
			TextColor3 = color,
			Text = text,
		}, f)
		make("UITextSizeConstraint", { MaxTextSize = max }, l)
	end
	if gives then
		label(0.05, 0.2, FONT, C.amber, 50, "FOR SALE")
		label(0.27, 0.27, FONT, C.fg, 60, title)
		label(0.57, 0.38, FONT_BODY, C.fg, 36, gives)
	else
		label(0.1, 0.34, FONT, C.amber, 56, "FOR SALE")
		label(0.46, 0.4, FONT, C.fg, 64, title)
	end
end

local function buildSign(title: string, gives: string?, pos: Vector3): Model
	local base = Vector3.new(pos.X, floorY(pos), pos.Z)
	-- face the plot centre (horizontal only); the front (-Z) is what the player reads
	local root = PlotLocator.root()
	local centre = if root and root:IsA("Model") then root:GetPivot().Position else base + Vector3.new(0, 0, -1)
	local look = Vector3.new(centre.X - base.X, 0, centre.Z - base.Z)
	if look.Magnitude < 0.1 then
		look = Vector3.new(0, 0, -1)
	end
	local frame = CFrame.lookAt(base, base + look.Unit)
	local boardH = if gives then 4.8 else 3
	local function solid(name: string, size: Vector3, cf: CFrame, color: Color3): Part
		return make("Part", {
			Name = name,
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Material = Enum.Material.Plastic,
			Color = color,
			Size = size,
			CFrame = cf,
		}, nil)
	end
	local m = make("Model", { Name = "ForSaleSign" }, nil)
	local postH = BOARD_BOTTOM + boardH * 0.5
	solid("Post", Vector3.new(0.7, postH, 0.7), frame * CFrame.new(0, postH * 0.5, 0.3), SIGN_WOOD).Parent = m
	solid("Foot", Vector3.new(1.8, 0.4, 1.8), frame * CFrame.new(0, 0.2, 0.3), C.disabled).Parent = m
	local board = solid(
		"Board",
		Vector3.new(BOARD_W, boardH, 0.4),
		frame * CFrame.new(0, BOARD_BOTTOM + boardH * 0.5, 0),
		C.panelTop
	)
	board.Parent = m
	addFace(board, Enum.NormalId.Front, title, gives)
	addFace(board, Enum.NormalId.Back, title, gives)
	return m
end

local function removeDeed()
	if signModel then
		signModel:Destroy() -- may be unparented (hidden far away)
	end
	if deedPart then
		deedPart:Destroy()
	end
	deedPart, deedId, prompt, signModel = nil, nil, nil, nil
	close()
end

local function updateDeed()
	local data = DataController.get()
	local root = PlotLocator.root()
	local id = if data then ExpansionRules.nextId(data) else nil
	local pos = if id and root then root:GetAttribute("Deed_" .. id) else nil
	if not (id and typeof(pos) == "Vector3") then
		if deedPart then
			removeDeed()
		end
		return
	end
	if deedPart and deedId == id and deedPart.Position == pos then
		return
	end
	removeDeed()
	local e = Expansions.byId[id]
	local part = make("Part", {
		Name = "ExpansionDeed",
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Transparency = 1,
		Size = Vector3.new(2, 2, 2),
		Position = pos,
	}, workspace)
	-- the sign says what the land gives (#788: the only place besides the deed card; there is no
	-- plaque after the purchase any more)
	local gives = e.blurb
	local sign = buildSign(e.name, gives, pos)
	sign.Parent = part
	signModel = sign
	local pp = make("ProximityPrompt", {
		ActionText = "View Land",
		ObjectText = e.name,
		HoldDuration = 0.2,
		MaxActivationDistance = 14,
		RequiresLineOfSight = false,
		Enabled = isAtBase(),
	}, part)
	pp.Triggered:Connect(open)
	deedPart, deedId, prompt = part, id, pp
end

----------------------------------------------------------------------------
-- data changes
----------------------------------------------------------------------------
local function syncOwned(announce: boolean)
	local data = DataController.get()
	if not data then
		return
	end
	for _, id in ExpansionRules.ownedList(data) do
		if not known[id] then
			known[id] = true
			if announce then
				fresh[id] = true
				local e = Expansions.byId[id]
				showToast(e.name .. " unlocked: " .. bonusText(id) .. "!")
				AudioController.play(Expansions.audioKey)
				tryBuild(id)
			end
		end
	end
	updateDeed()
	refreshCard()
end

function ExpansionController.isOpen(): boolean
	return isOpen
end

function ExpansionController.start()
	BaseEvents.StationOpened:Connect(close) -- one window at a time
	local function watchFolder()
		local folder = ownFolder()
		if folder then
			folder.ChildAdded:Connect(function(child: Instance)
				tryBuild(child.Name)
			end)
		end
	end
	watchFolder()
	PlotLocator.Changed:Connect(function()
		watchFolder()
		updateDeed()
	end)
	if DataController.get() then
		syncOwned(false)
	end
	DataController.Loaded:Connect(function()
		syncOwned(false)
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "base" then
			syncOwned(true)
		elseif key == "coins" or key == "stats" then
			refreshCard()
		end
	end)
	-- the deed attribute can arrive after the plot (streaming) and prompts only work at the base
	task.spawn(function()
		while true do
			task.wait(0.5)
			updateDeed()
			local sm, dp = signModel, deedPart
			local hrp = if player.Character then player.Character:FindFirstChild("HumanoidRootPart") else nil
			if sm and dp and hrp and hrp:IsA("BasePart") then
				local dist = (hrp.Position - dp.Position).Magnitude
				if sm.Parent and dist > SIGN_HIDE then
					sm.Parent = nil
				elseif not sm.Parent and dist < SIGN_SHOW then
					sm.Parent = dp
				end
			end
			if prompt then
				local at = isAtBase()
				if prompt.Enabled ~= at then
					prompt.Enabled = at
				end
			end
			if isOpen and not isAtBase() then
				close()
			end
		end
	end)
end

return ExpansionController
