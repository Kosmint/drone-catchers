--!strict
-- VirtualGrid (Stage 7 #280): shared client helper for phone-friendly virtualized UI grids,
-- cached creature ViewportFrame preview models (one prepared template per creatureId + stage),
-- and a Studio-only UI instance creation counter (`workspace:GetAttribute("UiInstancesCreated")`).
-- Pure helper module (no init/start): loaded on demand by UI controllers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local CreatureLook = require(Shared.CreatureLook)
local Creatures = require(Shared.Config.Creatures)

local VirtualGrid = {}

local IS_STUDIO = RunService:IsStudio()
local COUNTER_ATTR = "UiInstancesCreated"

if IS_STUDIO and workspace:GetAttribute(COUNTER_ATTR) == nil then
	workspace:SetAttribute(COUNTER_ATTR, 0)
end

local TINT_PARTS: { [string]: boolean } = {
	Body = true,
	Rear = true,
	Tuft1 = true,
	Tuft2 = true,
	Tuft3 = true,
	Tuft4 = true,
}
local FIN_PARTS: { [string]: boolean } = {
	Fin = true,
	TailTop = true,
	TailBot = true,
}

type PreviewTemplate = {
	model: Model,
	center: Vector3,
	size: Vector3,
}

local previewCache: { [string]: PreviewTemplate } = {}

----------------------------------------------------------------------------
-- Studio-only UI instance creation counter
----------------------------------------------------------------------------
function VirtualGrid.countInstances(delta: number?)
	if not IS_STUDIO then
		return
	end
	local add = if delta ~= nil then delta else 1
	if add <= 0 then
		return
	end
	local cur = workspace:GetAttribute(COUNTER_ATTR)
	local n = if typeof(cur) == "number" then cur else 0
	workspace:SetAttribute(COUNTER_ATTR, n + add)
end

function VirtualGrid.countClone(inst: Instance)
	if not IS_STUDIO then
		return
	end
	VirtualGrid.countInstances(1 + #inst:GetDescendants())
end

----------------------------------------------------------------------------
-- Cached creature preview models (one prepared template per creatureId + stage)
----------------------------------------------------------------------------
local function lighten(c: Color3, t: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), t)
end

local function buildPreviewTemplate(creature: Creatures.Creature, stage: number): PreviewTemplate?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = if assets then assets:FindFirstChild("Creatures") else nil
	if not folder then
		return nil
	end
	local tpl = folder:FindFirstChild(creature.id) or folder:FindFirstChild("Placeholder")
	if not (tpl and tpl:IsA("Model")) then
		return nil
	end

	local m = tpl:Clone()
	m.Name = creature.id
	CreatureLook.apply(m, stage)

	for _, d in m:GetDescendants() do
		if
			d:IsA("LuaSourceContainer")
			or d:IsA("Sound")
			or d:IsA("ParticleEmitter")
			or d:IsA("Beam")
			or d:IsA("Light")
		then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end

	if tpl.Name == "Placeholder" then
		local col = creature.color
		local fin = col:Lerp(Color3.new(0, 0, 0), 0.25)
		for _, p in m:GetDescendants() do
			if p:IsA("BasePart") then
				if TINT_PARTS[p.Name] then
					p.Color = col
				elseif FIN_PARTS[p.Name] then
					p.Color = fin
					p.Transparency = 0.1
				elseif p.Name == "Belly" then
					p.Color = lighten(col, 0.5)
				end
			end
		end
	end

	m:PivotTo(CFrame.new())
	local box, size = m:GetBoundingBox()
	m.Parent = nil

	return {
		model = m,
		center = box.Position,
		size = size,
	}
end

function VirtualGrid.clonePreviewModel(creature: Creatures.Creature, stage: number): (Model?, Vector3, Vector3)
	local clamped = CreatureLook.clampStage(stage)
	local key = creature.id .. ":" .. tostring(clamped)
	local cached: PreviewTemplate? = previewCache[key]
	if not cached then
		cached = buildPreviewTemplate(creature, clamped)
		if cached then
			previewCache[key] = cached
		end
	end
	if not cached then
		return nil, Vector3.zero, Vector3.zero
	end
	local cloned = cached.model:Clone()
	VirtualGrid.countClone(cloned)
	return cloned, cached.center, cached.size
end

----------------------------------------------------------------------------
-- Virtualized grid / list (pools only visible rows + slack, recycles on scroll)
----------------------------------------------------------------------------
export type Config<Item, Slot> = {
	scroll: ScrollingFrame,
	trove: any,
	rowHeight: number,
	rowGap: number?,
	colGap: number?,
	minCellWidth: number?,
	minCols: number?,
	maxCols: number?,
	defaultCols: number?,
	scrollBarPad: number?,
	slackRows: number?,
	createSlot: (parent: Frame) -> Slot,
	getRoot: (slot: Slot) -> GuiObject,
	bindSlot: (slot: Slot, item: Item, index: number) -> (),
	unbindSlot: ((slot: Slot) -> ())?,
}

export type Handle<Item> = {
	setItems: (self: Handle<Item>, items: { Item }, resetScroll: boolean?) -> (),
	refreshVisible: (self: Handle<Item>) -> (),
	resetScroll: (self: Handle<Item>) -> (),
	render: (self: Handle<Item>, force: boolean?) -> (),
}

type PoolEntry<Slot> = {
	slot: Slot,
	root: GuiObject,
	boundIndex: number?,
}

function VirtualGrid.new<Item, Slot>(cfg: Config<Item, Slot>): Handle<Item>
	local scroll = cfg.scroll
	local rowHeight = cfg.rowHeight
	local rowGap = cfg.rowGap or 8
	local rowStride = rowHeight + rowGap
	local colGap = cfg.colGap or 8
	local minCellWidth = cfg.minCellWidth or 0
	local minCols = cfg.minCols or 1
	local maxCols = cfg.maxCols or minCols
	local defaultCols = cfg.defaultCols or maxCols
	local scrollBarPad = cfg.scrollBarPad or 10
	local slackRows = cfg.slackRows or 1
	local createSlot = cfg.createSlot
	local getRoot = cfg.getRoot
	local bindSlot = cfg.bindSlot
	local unbindSlot = cfg.unbindSlot

	scroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	scroll.CanvasSize = UDim2.fromOffset(0, 0)

	local content = Instance.new("Frame")
	VirtualGrid.countInstances(1)
	content.Name = "VirtualContent"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(0, 0)
	content.Size = UDim2.new(1, -scrollBarPad, 0, 0)
	content.ZIndex = scroll.ZIndex
	content.Parent = scroll

	local items: { Item } = {}
	local pool: { PoolEntry<Slot> } = {}
	local lastStartIdx = 0
	local lastEndIdx = 0
	local lastCols = 0
	local lastCanvasH = -1
	local isRendering = false

	local function getScale(): number
		local scale = 1
		local cur: Instance? = scroll
		while cur do
			local uiScale = cur:FindFirstChildOfClass("UIScale")
			if uiScale then
				scale *= uiScale.Scale
			end
			if cur:IsA("ScreenGui") then
				break
			end
			cur = cur.Parent
		end
		if scale <= 0.01 then
			return 1
		end
		return scale
	end

	local function computeCols(scale: number): number
		if minCols == maxCols then
			return maxCols
		end
		local rawW = scroll.AbsoluteSize.X
		if rawW > 0 and minCellWidth > 0 then
			local availW = (rawW / scale) - scrollBarPad
			if availW > 0 then
				return math.clamp(math.floor((availW + colGap) / (minCellWidth + colGap)), minCols, maxCols)
			end
		end
		return defaultCols
	end

	local function placeRoot(root: GuiObject, index: number, cols: number)
		local row0 = math.floor((index - 1) / cols)
		local col0 = (index - 1) % cols
		local colScale = 1 / cols
		local leftPad = if col0 == 0 then 0 else colGap * 0.5
		local rightPad = if col0 == cols - 1 then 0 else colGap * 0.5
		root.Position = UDim2.new(col0 * colScale, leftPad, 0, row0 * rowStride)
		root.Size = UDim2.new(colScale, -(leftPad + rightPad), 0, rowHeight)
	end

	local function hideEntry(entry: PoolEntry<Slot>)
		if entry.boundIndex ~= nil then
			entry.boundIndex = nil
			if unbindSlot then
				unbindSlot(entry.slot)
			end
			entry.root.Visible = false
		end
	end

	local function renderImpl(force: boolean?)
		local scale = getScale()
		local cols = computeCols(scale)
		local totalItems = #items
		local totalRows = if totalItems > 0 then math.ceil(totalItems / cols) else 0
		local canvasH = if totalRows > 0 then math.max(0, totalRows * rowStride - rowGap) else 0

		if canvasH ~= lastCanvasH then
			lastCanvasH = canvasH
			scroll.CanvasSize = UDim2.fromOffset(0, canvasH)
			content.Size = UDim2.new(1, -scrollBarPad, 0, canvasH)
		end

		if totalItems == 0 then
			for _, entry in pool do
				hideEntry(entry)
			end
			lastStartIdx = 0
			lastEndIdx = 0
			lastCols = cols
			return
		end

		-- Convert scaled pixel measurements (AbsoluteSize, CanvasPosition) back into
		-- unscaled offset units so row math matches UDim2 offsets at any UIScale (0.65..1.25).
		local viewH = if scroll.AbsoluteSize.Y > 0 then scroll.AbsoluteSize.Y / scale else rowStride * 3
		local maxScrollY = math.max(0, canvasH - viewH)
		local scrollY = math.clamp(scroll.CanvasPosition.Y / scale, 0, maxScrollY)

		local topRow = math.floor(scrollY / rowStride) + 1
		local bottomRow = math.floor((scrollY + viewH) / rowStride) + 1
		local startRow = math.max(1, topRow - slackRows)
		local endRow = math.min(totalRows, bottomRow + slackRows)
		local startIdx = (startRow - 1) * cols + 1
		local endIdx = math.min(totalItems, endRow * cols)

		if not force and startIdx == lastStartIdx and endIdx == lastEndIdx and cols == lastCols then
			return
		end

		local colsChanged = cols ~= lastCols
		local kept: { [number]: PoolEntry<Slot> } = {}
		local freeEntries: { PoolEntry<Slot> } = {}

		for _, entry in pool do
			local idx = entry.boundIndex
			if idx ~= nil and idx >= startIdx and idx <= endIdx then
				kept[idx] = entry
				if colsChanged then
					placeRoot(entry.root, idx, cols)
				end
				if force then
					bindSlot(entry.slot, items[idx], idx)
				end
			else
				hideEntry(entry)
				table.insert(freeEntries, entry)
			end
		end

		for idx = startIdx, endIdx do
			if not kept[idx] then
				local entry: PoolEntry<Slot>
				local freeCount = #freeEntries
				if freeCount > 0 then
					entry = freeEntries[freeCount]
					freeEntries[freeCount] = nil
				else
					local slot = createSlot(content)
					local root = getRoot(slot)
					root.Parent = content
					entry = {
						slot = slot,
						root = root,
						boundIndex = nil,
					}
					table.insert(pool, entry)
				end
				entry.boundIndex = idx
				placeRoot(entry.root, idx, cols)
				bindSlot(entry.slot, items[idx], idx)
				entry.root.Visible = true
			end
		end

		lastStartIdx = startIdx
		lastEndIdx = endIdx
		lastCols = cols
	end

	local handle: Handle<Item>
	handle = {
		render = function(_self: Handle<Item>, force: boolean?)
			if isRendering then
				return
			end
			isRendering = true
			local ok, err = pcall(renderImpl, force)
			isRendering = false
			if not ok then
				warn("[VirtualGrid] render failed:", err)
			end
		end,

		setItems = function(self: Handle<Item>, newItems: { Item }, resetScroll: boolean?)
			items = newItems
			if resetScroll then
				local wasRendering = isRendering
				isRendering = true
				scroll.CanvasPosition = Vector2.zero
				isRendering = wasRendering
			end
			self:render(true)
		end,

		refreshVisible = function(_self: Handle<Item>)
			for _, entry in pool do
				local idx = entry.boundIndex
				if idx ~= nil and items[idx] ~= nil then
					bindSlot(entry.slot, items[idx], idx)
				end
			end
		end,

		resetScroll = function(self: Handle<Item>)
			scroll.CanvasPosition = Vector2.zero
			self:render(false)
		end,
	}

	if cfg.trove then
		cfg.trove:Connect(scroll:GetPropertyChangedSignal("CanvasPosition"), function()
			handle:render(false)
		end)
		cfg.trove:Connect(scroll:GetPropertyChangedSignal("AbsoluteSize"), function()
			handle:render(false)
		end)
	end

	return handle
end

return VirtualGrid
