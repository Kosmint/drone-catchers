--!strict
-- ExpansionPlaques (#430 B3): a small stone plaque on every BOUGHT expansion land saying what it
-- gives ("SKY GARDEN" / "+1 boost slot, +1 h offline earnings cap"), on every plot, so owners and
-- visitors can see what the land is for.
--   * Where: the land's deed spot (plot attribute "Deed_<id>", published by ExpansionService; the
--     "For Sale" sign stands there until the land is bought, ExpansionController / #426), dropped
--     onto the floor below it with a raycast so it never floats or sinks.
--   * Facing: toward the plot's centre, so it reads from the base side of the bridge.
--   * When: ExpansionService moves an owned land model into <plot>.Expansions; the plaque follows
--     that folder's ChildAdded / ChildRemoved (a model there = owned).
--   * Client-only, decorative: anchored, no collision, no queries; text from Config/Expansions.
-- Nothing else edits these parts (the For Sale sign lives in ExpansionController).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Expansions = require(ReplicatedStorage.Shared.Config.Expansions)

local ExpansionPlaques = {}

local STONE = Color3.fromRGB(96, 104, 122)
local STONE_DARK = Color3.fromRGB(70, 76, 92)
local BOARD = Color3.fromRGB(24, 34, 58)
local ACCENT = Color3.fromRGB(57, 213, 255)
local TEXT = Color3.fromRGB(237, 244, 255)
local MUTED = Color3.fromRGB(170, 190, 222)

local BOARD_W, BOARD_H = 6, 3.1 -- studs
local TILT = 22 -- degrees the board leans back, like a museum plaque
local PEDESTAL_H = 2.4
local MAX_DISTANCE = 70 -- the text is hidden beyond this (it is small; far away it is noise)
local FOLDER_NAME = "ExpansionPlaques"

local built: { [Instance]: { [string]: Model } } = {} -- plot -> id -> plaque
local root: Folder? = nil

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	return p
end

local function textLabel(props: { [string]: any }, maxSize: number): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextScaled = true
	l.TextWrapped = true
	l.Font = Enum.Font.GothamBold
	for k, v in props do
		(l :: any)[k] = v
	end
	local c = Instance.new("UITextSizeConstraint")
	c.MaxTextSize = maxSize
	c.MinTextSize = 8
	c.Parent = l
	return l
end

-- floor height under `pos` on this plot (the land model is part of the plot), else pos.Y
local function floorY(plot: Instance, pos: Vector3): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { plot }
	params.IgnoreWater = true
	local hit = workspace:Raycast(pos + Vector3.new(0, 12, 0), Vector3.new(0, -40, 0), params)
	return if hit then hit.Position.Y else pos.Y
end

local function build(plot: Instance, id: string): Model?
	local e = Expansions.byId[id]
	local spot = plot:GetAttribute("Deed_" .. id)
	if not e or typeof(spot) ~= "Vector3" then
		return nil
	end
	local base = Vector3.new(spot.X, floorY(plot, spot), spot.Z)
	-- face the plot centre (horizontal only); a plot model's pivot is its centre
	local centre = if plot:IsA("Model") then plot:GetPivot().Position else base + Vector3.new(0, 0, -1)
	local look = Vector3.new(centre.X - base.X, 0, centre.Z - base.Z)
	if look.Magnitude < 0.1 then
		look = Vector3.new(0, 0, -1)
	end
	local frame = CFrame.lookAt(base, base + look.Unit) -- -Z (LookVector) faces the reader

	local m = Instance.new("Model")
	m.Name = "Plaque_" .. id

	-- pedestal: a wide foot and a slimmer column (low-poly stone)
	part({
		Name = "Foot",
		Size = Vector3.new(BOARD_W + 0.6, 0.4, 2.2),
		CFrame = frame * CFrame.new(0, 0.2, 0),
		Color = STONE_DARK,
		Parent = m,
	})
	part({
		Name = "Column",
		Size = Vector3.new(BOARD_W - 0.6, PEDESTAL_H - 0.4, 1.4),
		CFrame = frame * CFrame.new(0, 0.4 + (PEDESTAL_H - 0.4) / 2, 0),
		Color = STONE,
		Parent = m,
	})
	-- the board leans back on top of the column
	local boardCf = frame
		* CFrame.new(0, PEDESTAL_H + 0.1, 0)
		* CFrame.Angles(math.rad(TILT), 0, 0) -- top edge away from the reader, text tilts up to them
		* CFrame.new(0, BOARD_H / 2, 0)
	local rim = part({
		Name = "Rim",
		Size = Vector3.new(BOARD_W + 0.3, BOARD_H + 0.3, 0.3),
		CFrame = boardCf * CFrame.new(0, 0, 0.1),
		Color = STONE_DARK,
		Parent = m,
	})
	local board = part({
		Name = "Board",
		Size = Vector3.new(BOARD_W, BOARD_H, 0.2),
		CFrame = boardCf * CFrame.new(0, 0, -0.1),
		Color = BOARD,
		Parent = m,
	})
	local _ = rim

	local sg = Instance.new("SurfaceGui")
	sg.Name = "Text"
	sg.Face = Enum.NormalId.Front -- -Z: the side that faces the reader
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 60
	sg.LightInfluence = 0
	sg.Brightness = 1.4
	sg.MaxDistance = MAX_DISTANCE
	sg.ZOffset = 0.1
	sg.Parent = board
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0.05, 0)
	pad.PaddingRight = UDim.new(0.05, 0)
	pad.PaddingTop = UDim.new(0.06, 0)
	pad.PaddingBottom = UDim.new(0.06, 0)
	pad.Parent = sg
	local line = Instance.new("Frame")
	line.Name = "Accent"
	line.BorderSizePixel = 0
	line.BackgroundColor3 = ACCENT
	line.Position = UDim2.fromScale(0.3, 0.36)
	line.Size = UDim2.fromScale(0.4, 0.02)
	line.Parent = sg
	textLabel({
		Name = "Title",
		Text = string.upper(e.name),
		Font = Enum.Font.GothamBlack,
		TextColor3 = TEXT,
		Size = UDim2.fromScale(1, 0.32),
		Parent = sg,
	}, 60)
	textLabel({
		Name = "Gives",
		Text = e.blurb,
		TextColor3 = MUTED,
		Position = UDim2.fromScale(0, 0.42),
		Size = UDim2.fromScale(1, 0.58),
		Parent = sg,
	}, 46)

	m.PrimaryPart = board
	return m
end

local function folderFor(): Folder
	local f = root
	if f and f.Parent then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = FOLDER_NAME
	nf.Parent = workspace
	root = nf
	return nf
end

-- (re)build the plaques of one plot to match the land models it shows
local function sync(plot: Instance)
	if not plot:IsDescendantOf(workspace) then
		return -- a plot being torn down: dropPlot owns its plaques
	end
	local folder = plot:FindFirstChild(Expansions.folderName)
	local mine = built[plot] or {}
	built[plot] = mine
	for _, id in Expansions.order do
		local owned = folder ~= nil and folder:FindFirstChild(id) ~= nil
		local have = mine[id]
		if owned and not have then
			local m = build(plot, id)
			if m then
				m.Parent = folderFor()
				mine[id] = m
			end
		elseif not owned and have then
			have:Destroy()
			mine[id] = nil
		end
	end
end

local function dropPlot(plot: Instance)
	local mine = built[plot]
	if mine then
		for _, m in mine do
			m:Destroy()
		end
	end
	built[plot] = nil
end

local function watchPlot(plot: Instance)
	local function hookFolder(folder: Instance)
		folder.ChildAdded:Connect(function()
			sync(plot)
		end)
		folder.ChildRemoved:Connect(function()
			sync(plot)
		end)
	end
	local folder = plot:FindFirstChild(Expansions.folderName)
	if folder then
		hookFolder(folder)
	else
		plot.ChildAdded:Connect(function(child: Instance)
			if child.Name == Expansions.folderName then
				hookFolder(child)
				sync(plot)
			end
		end)
	end
	-- the deed spots are published as attributes when the plot is set up
	plot.AttributeChanged:Connect(function(name: string)
		if string.sub(name, 1, 5) == "Deed_" then
			local id = string.sub(name, 6)
			local mine = built[plot]
			if mine and mine[id] then
				mine[id]:Destroy()
				mine[id] = nil
			end
			sync(plot)
		end
	end)
	sync(plot)
end

function ExpansionPlaques.start()
	local plots = workspace:WaitForChild("Plots", 30)
	if not plots then
		return -- Studio place without plots: nothing to label
	end
	plots.ChildAdded:Connect(watchPlot)
	plots.ChildRemoved:Connect(dropPlot)
	for _, plot in plots:GetChildren() do
		watchPlot(plot)
	end
end

return ExpansionPlaques
