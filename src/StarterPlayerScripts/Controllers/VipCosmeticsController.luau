--!strict
-- VipCosmeticsController (#737): what the VIP pass shows. Cosmetic only; the server decides.
--   * VipTag   : small gold "VIP" billboard above every VIP player's name (Player attribute Pass_VIP)
--   * VipTrail : trail behind the character, at the base only (character attribute VipTrail, set by
--                CreatureService; off while the local player flies)
--   * VipDecor : clone of ReplicatedStorage.Assets.Decor.VipDecor (Model with a PrimaryPart) parented
--                into the VIP owner's plot, pivoted to the plot's VipDecorSpot part (pivot = bottom
--                centre of the model). Since #834 the spot sits on top of the Drone Hangar sign and the
--                model is a small gold crown with two VIP pennants (no ground object). Missing model =
--                nothing placed, one warn. Dies with the plot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local MonetizationRules = require(Shared.MonetizationRules)
local FlightController = require(script.Parent.FlightController)

local TAG_NAME = "VipTag"
local TRAIL_NAME = "VipTrail"
local DECOR_NAME = "VipDecor"
local SPOT_NAME = "VipDecorSpot"
local TRAIL_ATTRIBUTE = "VipTrail"
local GOLD = Color3.fromRGB(255, 205, 60)
local GOLD_DARK = Color3.fromRGB(120, 70, 0)

local player = Players.LocalPlayer
local warnedDecor = false
local warnedSpot = false
local waitingSpot: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local SPOT_WAIT = 15 -- a plot added after start can arrive before its parts

local VipCosmeticsController = {}

local function shows(p: Player, id: string): boolean
	return MonetizationRules.cosmeticsFromAttrs(p:GetAttributes())[id] == true
end

local function applyTag(p: Player)
	local char = p.Character
	local head = char and char:FindFirstChild("Head")
	if not (head and head:IsA("BasePart")) then
		return
	end
	local existing = head:FindFirstChild(TAG_NAME)
	if not shows(p, "VipTag") then
		if existing then
			existing:Destroy()
		end
		return
	end
	if existing then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = TAG_NAME
	gui.Adornee = head
	gui.Size = UDim2.fromOffset(52, 24)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 2.0, 0) -- just above the head
	gui.AlwaysOnTop = false
	gui.MaxDistance = 70
	gui.ResetOnSpawn = false
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = "VIP"
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = GOLD
	label.TextStrokeColor3 = GOLD_DARK
	label.TextStrokeTransparency = 0
	label.Parent = gui
	gui.Parent = head
end

local function ensureTrail(root: BasePart): Trail
	local existing = root:FindFirstChild(TRAIL_NAME)
	if existing and existing:IsA("Trail") then
		return existing
	end
	local a0 = Instance.new("Attachment")
	a0.Name = "VipTrailTop"
	a0.Position = Vector3.new(0, 0.8, 0.4)
	a0.Parent = root
	local a1 = Instance.new("Attachment")
	a1.Name = "VipTrailBottom"
	a1.Position = Vector3.new(0, -0.8, 0.4)
	a1.Parent = root
	local trail = Instance.new("Trail")
	trail.Name = TRAIL_NAME
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Lifetime = 0.6
	trail.MinLength = 0.1
	trail.LightEmission = 0.6
	trail.LightInfluence = 0
	trail.FaceCamera = true
	trail.Color = ColorSequence.new(GOLD, Color3.fromRGB(255, 245, 200))
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0),
	})
	trail.Enabled = false
	trail.Parent = root
	return trail
end

local function applyTrail(p: Player)
	local char = p.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not (char and root and root:IsA("BasePart")) then
		return
	end
	local want = char:GetAttribute(TRAIL_ATTRIBUTE) == true and shows(p, "VipTrail")
	if p == player and FlightController.state.active == true then
		want = false -- base only
	end
	local existing = root:FindFirstChild(TRAIL_NAME)
	if not want then
		if existing and existing:IsA("Trail") then
			existing.Enabled = false
		end
		return
	end
	ensureTrail(root).Enabled = true
end

local function applyDecor(plot: Instance)
	local ownerId = plot:GetAttribute("OwnerUserId")
	local owner = if type(ownerId) == "number" then Players:GetPlayerByUserId(ownerId) else nil
	local existing = plot:FindFirstChild(DECOR_NAME)
	if not (owner and shows(owner, "VipDecor") and plot:IsA("Model")) then
		if existing then
			existing:Destroy()
		end
		return
	end
	if existing then
		return
	end
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Decor")
	local template = folder and folder:FindFirstChild(DECOR_NAME)
	if not (template and template:IsA("Model") and template.PrimaryPart) then
		if not warnedDecor then
			warnedDecor = true
			warn("[VipCosmeticsController] Assets.Decor.VipDecor (Model with PrimaryPart) is missing: no VIP decor")
		end
		return
	end
	local spot = plot:FindFirstChild(SPOT_NAME, true)
	if not spot then
		-- a plot added after start (a player who joins later) can arrive before its parts: wait once
		if not waitingSpot[plot] then
			waitingSpot[plot] = true
			task.spawn(function()
				local found = plot:WaitForChild(SPOT_NAME, SPOT_WAIT)
				waitingSpot[plot] = nil
				if found and plot.Parent then
					applyDecor(plot)
				elseif not found and plot.Parent and not warnedSpot then
					warnedSpot = true
					warn("[VipCosmeticsController] plot has no VipDecorSpot part: no VIP decor")
				end
			end)
		end
		return
	end
	if not spot:IsA("BasePart") then
		if not warnedSpot then
			warnedSpot = true
			warn("[VipCosmeticsController] plot has no VipDecorSpot part: no VIP decor")
		end
		return
	end
	local decor = template:Clone()
	decor.Name = DECOR_NAME
	decor:PivotTo(spot.CFrame)
	decor.Parent = plot
end

local function applyDecorAll()
	local plots = workspace:FindFirstChild("Plots")
	if plots then
		for _, plot in plots:GetChildren() do
			applyDecor(plot)
		end
	end
end

local function watchPlayer(p: Player)
	local function refresh()
		applyTag(p)
		applyTrail(p)
		applyDecorAll()
	end
	p.AttributeChanged:Connect(refresh)
	local function onChar(char: Model)
		char:GetAttributeChangedSignal(TRAIL_ATTRIBUTE):Connect(function()
			applyTrail(p)
		end)
		-- the tag/trail parts may stream in after the character
		task.defer(function()
			local head = char:WaitForChild("Head", 10)
			if head and char.Parent then
				applyTag(p)
			end
			if char:WaitForChild("HumanoidRootPart", 10) and char.Parent then
				applyTrail(p)
			end
		end)
	end
	p.CharacterAdded:Connect(onChar)
	if p.Character then
		onChar(p.Character)
	end
end

function VipCosmeticsController.init()
	for _, p in Players:GetPlayers() do
		watchPlayer(p)
	end
	Players.PlayerAdded:Connect(watchPlayer)

	local function watchPlots(plots: Instance)
		plots.ChildAdded:Connect(function(plot)
			plot:GetAttributeChangedSignal("OwnerUserId"):Connect(function()
				applyDecor(plot)
			end)
			applyDecor(plot)
		end)
		applyDecorAll()
	end
	local plots = workspace:FindFirstChild("Plots")
	if plots then
		watchPlots(plots)
	else
		workspace.ChildAdded:Connect(function(child)
			if child.Name == "Plots" then
				watchPlots(child)
			end
		end)
	end

	-- the local trail stops in flight and returns at the base (no event for the flight state)
	task.spawn(function()
		local wasFlying = false
		while true do
			task.wait(0.25)
			local flying = FlightController.state.active == true
			if flying ~= wasFlying then
				wasFlying = flying
				applyTrail(player)
			end
		end
	end)
end

return VipCosmeticsController
