--!strict
-- AquariumCreaturesController (Stage 6 #211): renders the player's habitat-placed creatures
-- swimming inside their plot's Galaxy Aquarium dome using calm 3D boid steering
-- (Shared/AquariumBoids), and opens a Mission Control info card on click/tap with a
-- "Remove from aquarium" button.
--
-- Finds the dome via PlotLocator.root():FindFirstChild("Aquarium") and reads its Center
-- BasePart (PrimaryPart) attributes `Radius` and `FloorY`. Pauses during flight and when the
-- player is more than ACTIVE_RADIUS studs away. Models are pooled per creature id.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local AquariumBoids = require(Shared.AquariumBoids)
local BoostRules = require(Shared.BoostRules)
local Boosts = require(Shared.Config.Boosts)
local ExpansionRules = require(Shared.ExpansionRules)
local CreatureLook = require(Shared.CreatureLook)
local CreatureIdleRunner = require(script.Parent.CreatureIdleRunner)
local Creatures = require(Shared.Config.Creatures)
local Modifiers = require(Shared.Config.Modifiers)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local EconomyRules = require(Shared.EconomyRules)
local Net = require(Shared.Net)
local Quality = require(Shared.Quality)
local Types = require(Shared.Types)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local FlightController = require(Controllers.FlightController)
local PlotLocator = require(Controllers.PlotLocator)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local AquariumCreaturesController = {}

local ACTIVE_RADIUS = 120 -- studs from dome Center; simulation pauses beyond this
local DEFAULT_RADIUS = 14
local HIDDEN = CFrame.new(0, -10000, 0)
local FOLDER_NAME = "AquariumCreatures"
local UID_ATTR = "AquariumUid"
local TAP_MAX_DIST = 14 -- px
local TAP_MAX_TIME = 0.45 -- seconds
local FALLBACK_PICK_PX = 32 -- forgiving tap radius on mobile
local BOB_AMP = 0.14
local BOB_FREQ = 2.1
local BUDGET_INTERVAL = 0.25 -- seconds between nearest-creature Highlight / idle-cap refreshes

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

local SIZE_SCALE: { [string]: number } = {
	Tiny = 0.78,
	Normal = 1.0,
	Big = 1.18,
	Huge = 1.38,
	Colossal = 1.65,
}

local SIZE_COLORS: { [string]: Color3 } = {
	Tiny = Color3.fromRGB(168, 214, 255),
	Normal = Color3.fromRGB(142, 164, 200),
	Big = Color3.fromRGB(111, 219, 130),
	Huge = Color3.fromRGB(255, 192, 77),
	Colossal = Color3.fromRGB(255, 110, 148),
}

-- Mission Control palette (matches HUDController / StorageController / CatchCardController)
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	dark = Color3.fromRGB(16, 20, 32),
	cyan = Color3.fromRGB(57, 213, 255),
	gold = Color3.fromRGB(255, 208, 92),
	success = Color3.fromRGB(102, 212, 156),
	danger = Color3.fromRGB(230, 72, 96),
	dangerText = Color3.fromRGB(255, 242, 245),
	disabled = Color3.fromRGB(48, 58, 78),
}

local FONT = Enum.Font.GothamBold
local FONT_BODY = Enum.Font.GothamMedium
local POP_IN = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

type Entry = {
	uid: string,
	creatureId: string,
	poolKey: string, -- creature id + stage: models differ per stage
	signature: string,
	model: Model,
	scale: number,
	boid: AquariumBoids.Boid,
	highlight: Highlight?,
	light: PointLight?,
	baseOutlineColor: Color3,
	baseOutlineTrans: number,
	idleAttached: boolean,
	distSq: number,
}

type RemoveResult = {
	ok: boolean,
	placed: { string }?,
	reason: string?,
}

-- Dome & plot tracking
local activeRoot: Instance? = nil
local activeAquarium: Instance? = nil
local activeCenter: BasePart? = nil
local activeDome: AquariumBoids.Dome = { radius = DEFAULT_RADIUS, floorY = 0, margin = 2.2 }
local creaturesFolder: Folder? = nil
local rootConns: { RBXScriptConnection } = {}
local aquariumConns: { RBXScriptConnection } = {}
local centerConns: { RBXScriptConnection } = {}

-- Active creatures + model pool
local activeEntries: { [string]: Entry } = {}
local entryList: { Entry } = {}
local boidList: { AquariumBoids.Boid } = {}
local distOrder: { Entry } = {}
local hlDists: { number } = {} -- reused: outline candidates' squared distances for Quality's budget
local NO_DISTS: { number } = {}
local modelPool: { [string]: { Model } } = {}
local budgetAcc = BUDGET_INTERVAL

-- Input tap state
local tapStartPos = Vector3.zero
local tapStartTime = 0
local tapType: Enum.UserInputType? = nil

-- Info card state
local selectedUid: string? = nil
local removing = false
local cardGui: ScreenGui? = nil
local cardTrove: any = nil

----------------------------------------------------------------------------
-- UI helpers
----------------------------------------------------------------------------
local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function textOn(bg: Color3): Color3
	local lum = 0.299 * bg.R + 0.587 * bg.G + 0.114 * bg.B
	return if lum > 0.55 then C.dark else C.fg
end

local function makeChip(text: string, color: Color3, filled: boolean, order: number, parent: Instance)
	local frame = make("Frame", {
		Name = "Chip",
		BackgroundColor3 = if filled then color else C.inset,
		BackgroundTransparency = if filled then 0.08 else 0.12,
		BorderSizePixel = 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24),
		LayoutOrder = order,
		Parent = parent,
	}, {
		corner(12),
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
		make("UIStroke", {
			Color = color,
			Thickness = 1.25,
			Transparency = if filled then 0.55 else 0.18,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	make("TextLabel", {
		BackgroundTransparency = 1,
		Font = FONT,
		Text = string.upper(text),
		TextSize = 11,
		TextColor3 = if filled then textOn(color) else color,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Parent = frame,
	})
end

local function formatIncome(perSec: number): string
	if perSec < 10 then
		local text = string.format("%.2f", perSec)
		text = text:gsub("0+$", ""):gsub("%.$", "")
		return "+" .. text .. " coins/s"
	end
	return "+" .. NumberFormat.short(perSec) .. " coins/s"
end

local function describeSingleBoost(uid: string, owned: Types.OwnedCreature): string
	local singleMap = { [uid] = owned }
	local totals = BoostRules.totals(singleMap :: any, { uid }, 1)
	local lines = BoostRules.describe(totals)
	if #lines > 0 then
		return table.concat(lines, ", ")
	end
	-- Fallback for "hits" boosts whose single-creature amount is < 1 full hit (e.g. +3% armor progress).
	local stat, amount = BoostRules.boostOf(owned :: any)
	if stat and amount > 0 then
		local def = Boosts.stats[stat]
		local label = if def then def.label else stat
		return string.format("+%d%% %s progress", math.floor(amount * 100 + 0.5), label)
	end
	return "No active boost"
end

----------------------------------------------------------------------------
-- Creature model helpers (pooled)
----------------------------------------------------------------------------
local function creatureSignature(owned: Types.OwnedCreature): string
	local mods = if owned.modifiers and #owned.modifiers > 0 then table.concat(owned.modifiers, ",") else ""
	return string.format("%s|%d|%s|%s", owned.id, owned.stage or 1, owned.size or "Normal", mods)
end

local function computeScale(rarity: Rarities.Rarity, sizeId: string, domeRadius: number, stage: number): number
	local base = 0.62 + math.min(rarity.rank - 1, 8) * 0.045
	local sizeMult = SIZE_SCALE[sizeId] or 1.0
	local maxScale = math.clamp(domeRadius / 10, 0.9, 1.8)
	-- the stage factor goes inside the clamp so a big Stage 3 creature still fits the dome
	return math.clamp(base * sizeMult * CreatureLook.scaleFor(stage), 0.45, maxScale)
end

local function buildCreatureModel(def: Creatures.Creature, rarity: Rarities.Rarity, stage: number): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Creatures")
	if not folder then
		return nil
	end
	local tpl = folder:FindFirstChild(def.id) or folder:FindFirstChild("Placeholder")
	if not (tpl and tpl:IsA("Model")) then
		return nil
	end

	local m = tpl:Clone()
	m.Name = def.id
	CreatureLook.apply(m, stage)

	local firstPart: BasePart? = nil
	for _, d in m:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			if not firstPart then
				firstPart = d
			end
			d.Anchored = true
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = true
			d.CastShadow = false
		end
	end

	if not m.PrimaryPart and firstPart then
		m.PrimaryPart = firstPart
	end
	if not m.PrimaryPart then
		m:Destroy()
		return nil
	end

	if tpl.Name == "Placeholder" then
		local col = def.color
		local fin = col:Lerp(Color3.new(0, 0, 0), 0.25)
		local belly = col:Lerp(Color3.new(1, 1, 1), 0.5)
		for _, p in m:GetDescendants() do
			if p:IsA("BasePart") then
				if TINT_PARTS[p.Name] then
					p.Color = col
				elseif FIN_PARTS[p.Name] then
					p.Color = fin
					p.Transparency = 0.1
				elseif p.Name == "Belly" then
					p.Color = belly
				end
			end
		end
		local hl = m:FindFirstChildOfClass("Highlight")
		if hl then
			hl.OutlineColor = col:Lerp(Color3.new(0, 0, 0), 0.45)
		end
	end

	if rarity.rank >= 2 then
		local root = m.PrimaryPart
		if root and not root:FindFirstChild("AquariumGlow") then
			local light = Instance.new("PointLight")
			light.Name = "AquariumGlow"
			light.Color = rarity.color
			light.Range = 5 + math.min(rarity.rank, 6) * 1.5
			light.Brightness = 0.5 + math.min(rarity.rank, 6) * 0.2
			light.Shadows = false
			light.Parent = root
		end
		local hl = m:FindFirstChildOfClass("Highlight")
		if hl and rarity.rank >= 3 then
			hl.OutlineColor = rarity.color
			hl.OutlineTransparency = 0.3
		end
	end

	return m
end

local function poolKeyOf(id: string, stage: number): string
	return id .. "|" .. tostring(stage)
end

local function acquireModel(def: Creatures.Creature, rarity: Rarities.Rarity, stage: number): Model?
	local pool = modelPool[poolKeyOf(def.id, stage)]
	if pool and #pool > 0 then
		return table.remove(pool)
	end
	return buildCreatureModel(def, rarity, stage)
end

local function releaseEntry(entry: Entry)
	local m = entry.model
	if entry.highlight then
		entry.highlight.OutlineColor = entry.baseOutlineColor
		entry.highlight.OutlineTransparency = entry.baseOutlineTrans
		entry.highlight.Enabled = false
	end
	if entry.idleAttached then
		CreatureIdleRunner.detach(m)
		entry.idleAttached = false
	end
	m:SetAttribute(UID_ATTR, nil)
	if math.abs(entry.scale - 1) > 1e-3 then
		m:ScaleTo(1)
	end
	m:PivotTo(HIDDEN)
	m.Parent = nil
	local pool = modelPool[entry.poolKey]
	if not pool then
		pool = {}
		modelPool[entry.poolKey] = pool
	end
	table.insert(pool, m)
end

local function getRefPosition(): Vector3?
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp.Position
	end
	local cam = workspace.CurrentCamera
	return if cam then cam.CFrame.Position else nil
end

-- true once everything is switched off for the idle state (far away / in flight), so the
-- per-frame loop doesn't re-walk the entries every frame; cleared when the active branch runs
local highlightsCleared = false

local function disableAllHighlights()
	if highlightsCleared then
		return
	end
	highlightsCleared = true
	Quality.reportHighlights("aquarium", NO_DISTS)
	for _, entry in entryList do
		if entry.highlight and entry.highlight.Enabled then
			entry.highlight.Enabled = false
		end
	end
end

local function sortByDistSq(a: Entry, b: Entry): boolean
	if a.distSq ~= b.distSq then
		return a.distSq < b.distSq
	end
	return a.uid < b.uid
end

local function applyQualityAndBudgets(refPos: Vector3?, near: boolean)
	local allowLights = Quality.allowOptionalLights()
	local allowHighlights = near and Quality.allowAmbientHighlights()
	local maxIdle = Quality.maxAquariumIdle()
	local centerPos = if activeCenter then activeCenter.Position else nil

	table.clear(hlDists)
	for _, entry in entryList do
		if entry.light and entry.light.Enabled ~= allowLights then
			entry.light.Enabled = allowLights
		end
		if refPos and centerPos then
			local dx = centerPos.X + entry.boid.pos.X - refPos.X
			local dy = centerPos.Y + entry.boid.pos.Y - refPos.Y
			local dz = centerPos.Z + entry.boid.pos.Z - refPos.Z
			entry.distSq = dx * dx + dy * dy + dz * dz
		else
			entry.distSq = math.huge
		end
		if allowHighlights and entry.highlight and entry.distSq < math.huge and entry.uid ~= selectedUid then
			table.insert(hlDists, entry.distSq)
		end
	end

	-- Highlight budget shared with companions and flight (Quality.highlightCutoff: nearest 24 on
	-- high, 8 on mid, none on low). The creature whose card is open keeps its cyan selection outline.
	local sel = if near and selectedUid then activeEntries[selectedUid] else nil
	Quality.reportHighlights("aquarium", hlDists, if sel and sel.highlight then 1 else 0)
	local cutoff = Quality.highlightCutoff()
	for _, entry in entryList do
		if entry.highlight then
			local want = entry == sel or (allowHighlights and entry.distSq < math.huge and entry.distSq < cutoff)
			if entry.highlight.Enabled ~= want then
				entry.highlight.Enabled = want
			end
		end
	end

	-- CreatureIdle cap on low tier: nearest 4 only; 8 on mid; unlimited on high.
	if maxIdle == nil then
		for _, entry in entryList do
			if not entry.idleAttached then
				CreatureIdleRunner.attach(entry.model, entry.uid)
				entry.idleAttached = true
			end
		end
	else
		table.clear(distOrder)
		for _, entry in entryList do
			table.insert(distOrder, entry)
		end
		table.sort(distOrder, sortByDistSq)
		for i, entry in distOrder do
			local wantIdle = i <= maxIdle
			if wantIdle and not entry.idleAttached then
				CreatureIdleRunner.attach(entry.model, entry.uid)
				entry.idleAttached = true
			elseif not wantIdle and entry.idleAttached then
				CreatureIdleRunner.detach(entry.model)
				entry.idleAttached = false
			end
		end
	end
end

local function setEntrySelected(uid: string?, selected: boolean)
	if not uid then
		return
	end
	local entry = activeEntries[uid]
	if not entry or not entry.highlight then
		return
	end
	if selected then
		entry.highlight.OutlineColor = C.cyan
		entry.highlight.OutlineTransparency = 0
	else
		entry.highlight.OutlineColor = entry.baseOutlineColor
		entry.highlight.OutlineTransparency = entry.baseOutlineTrans
	end
end

local function rebuildEntryLists()
	table.clear(entryList)
	table.clear(boidList)
	for _, entry in activeEntries do
		table.insert(entryList, entry)
	end
	table.sort(entryList, function(a: Entry, b: Entry)
		return a.uid < b.uid
	end)
	for _, entry in entryList do
		table.insert(boidList, entry.boid)
	end
end

local function releaseAllEntries()
	for uid, entry in activeEntries do
		releaseEntry(entry)
		activeEntries[uid] = nil
	end
	table.clear(entryList)
	table.clear(boidList)
end

----------------------------------------------------------------------------
-- Info card UI
----------------------------------------------------------------------------
local function closeCard()
	if selectedUid then
		setEntrySelected(selectedUid, false)
		selectedUid = nil
		budgetAcc = BUDGET_INTERVAL
	end
	removing = false
	if cardTrove then
		cardTrove:Destroy()
		cardTrove = nil
	end
	if cardGui then
		cardGui:Destroy()
		cardGui = nil
	end
end

local function openCard(uid: string)
	local data = DataController.get()
	if not data or typeof(data.creatures) ~= "table" then
		return
	end
	local owned: Types.OwnedCreature? = data.creatures[uid]
	if not owned then
		return
	end
	local def = Creatures.byId[owned.id]
	if not def then
		return
	end
	local rarity = Rarities.byId[def.rarity] or Rarities.list[1]

	closeCard()
	selectedUid = uid
	setEntrySelected(uid, true)
	applyQualityAndBudgets(getRefPosition(), true)

	local trove = Trove.new()
	cardTrove = trove

	local playerGui = player:WaitForChild("PlayerGui")
	local gui = make("ScreenGui", {
		Name = "AquariumCreatureCard",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		DisplayOrder = UiLayers.Popup,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = playerGui,
	}) :: ScreenGui
	cardGui = gui

	local card = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.fromOffset(312, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Parent = gui,
	}, {
		corner(14),
		make("UISizeConstraint", { MaxSize = Vector2.new(330, 340) }),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		make("UIStroke", {
			Color = rarity.color,
			Thickness = 2,
			Transparency = 0.15,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	}) :: Frame

	local scale = make("UIScale", { Scale = 0.9, Parent = card }) :: UIScale
	TweenService:Create(scale, POP_IN, { Scale = 1 }):Play()

	-- Rarity accent bar across top
	make("Frame", {
		Name = "AccentBar",
		Size = UDim2.new(1, 0, 0, 4),
		BackgroundColor3 = rarity.color,
		BorderSizePixel = 0,
		Parent = card,
	}, { corner(4) })

	local body = make("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = card,
	}, {
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
		}),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 8),
		}),
	}) :: Frame

	-- Header: Creature Name + Stage + Close button
	local header = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 44),
		LayoutOrder = 1,
		Parent = body,
	}) :: Frame

	local titleCol = make("Frame", {
		Name = "TitleCol",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -50, 1, 0),
		Parent = header,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 2),
		}),
	}) :: Frame

	local stage = CreatureLook.clampStage(owned.stage)
	local titleText = if stage > 1 then string.format("%s  (Stage %d)", def.name, stage) else def.name
	make("TextLabel", {
		Name = "CreatureName",
		BackgroundTransparency = 1,
		Font = FONT,
		Text = titleText,
		TextSize = 18,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 22),
		LayoutOrder = 1,
		Parent = titleCol,
	})

	make("TextLabel", {
		Name = "RarityLabel",
		BackgroundTransparency = 1,
		Font = FONT,
		Text = string.upper(rarity.name),
		TextSize = 12,
		TextColor3 = RarityText.color(rarity),
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 15),
		LayoutOrder = 2,
		Parent = titleCol,
	})

	local closeBtn = make("TextButton", {
		Name = "CloseButton",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(44, 44),
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Font = FONT,
		Text = "X",
		TextSize = 16,
		TextColor3 = C.muted,
		AutoButtonColor = true,
		Parent = header,
	}, {
		corner(10),
		make("UIStroke", {
			Color = C.cyan,
			Thickness = 1,
			Transparency = 0.65,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	}) :: TextButton
	trove:Add(closeBtn.Activated:Connect(closeCard))

	-- Chips row: Size + Modifiers
	local chipsRow = make("Frame", {
		Name = "ChipsRow",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = body,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Wraps = true,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 6),
		}),
	}) :: Frame

	local chipOrder = 1
	local sizeId = owned.size or "Normal"
	makeChip("Size: " .. sizeId, SIZE_COLORS[sizeId] or C.muted, false, chipOrder, chipsRow)
	chipOrder += 1

	if owned.modifiers then
		for _, modId in owned.modifiers do
			local modDef = Modifiers.byId[modId]
			if modDef then
				makeChip(modDef.name, modDef.color, true, chipOrder, chipsRow)
				chipOrder += 1
			end
		end
	end

	-- Stats box: Income/s (EconomyRules) + Boost line (BoostRules.describe)
	local statsBox = make("Frame", {
		Name = "StatsBox",
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 3,
		Parent = body,
	}, {
		corner(10),
		make("UIStroke", {
			Color = C.cyan,
			Thickness = 1,
			Transparency = 0.72,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 10),
		}),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 4),
		}),
	}) :: Frame

	local incomePerSec = EconomyRules.incomePerSecond({ [uid] = owned :: any }, { uid })
	local boostLine = describeSingleBoost(uid, owned)

	make("TextLabel", {
		Name = "IncomeLabel",
		BackgroundTransparency = 1,
		Font = FONT,
		Text = "Income: " .. formatIncome(incomePerSec) .. " (2x)",
		TextSize = 14,
		TextColor3 = C.gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 18),
		LayoutOrder = 1,
		Parent = statsBox,
	})

	make("TextLabel", {
		Name = "BoostLabel",
		BackgroundTransparency = 1,
		Font = FONT_BODY,
		Text = "Boost: " .. boostLine,
		TextSize = 13,
		TextColor3 = C.success,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 18),
		LayoutOrder = 2,
		Parent = statsBox,
	})

	-- Status feedback (errors only)
	local statusLabel = make("TextLabel", {
		Name = "StatusLabel",
		BackgroundTransparency = 1,
		Font = FONT_BODY,
		Text = "",
		TextSize = 12,
		TextColor3 = C.danger,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 16),
		Visible = false,
		LayoutOrder = 4,
		Parent = body,
	}) :: TextLabel

	-- Remove from aquarium button (>= 44px touch target)
	local removeBtn = make("TextButton", {
		Name = "RemoveButton",
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundColor3 = C.danger,
		BorderSizePixel = 0,
		Font = FONT,
		Text = "Remove from aquarium",
		TextSize = 14,
		TextColor3 = C.dangerText,
		AutoButtonColor = true,
		LayoutOrder = 5,
		Parent = body,
	}, {
		corner(10),
	}) :: TextButton

	trove:Add(removeBtn.Activated:Connect(function()
		if removing or selectedUid ~= uid then
			return
		end
		removing = true
		removeBtn.Active = false
		removeBtn.AutoButtonColor = false
		removeBtn.BackgroundColor3 = C.disabled
		removeBtn.Text = "Removing..."
		statusLabel.Visible = false

		task.spawn(function()
			local ok, res = pcall(Net.invoke, "RemoveFromHabitat", uid)
			if selectedUid ~= uid then
				return
			end
			local reply: RemoveResult? = if ok and typeof(res) == "table" then res else nil
			if reply and reply.ok then
				closeCard()
				return
			end
			removing = false
			if removeBtn.Parent then
				removeBtn.Active = true
				removeBtn.AutoButtonColor = true
				removeBtn.BackgroundColor3 = C.danger
				removeBtn.Text = "Remove from aquarium"
			end
			if statusLabel.Parent then
				statusLabel.Text = "Could not remove (" .. tostring(if reply then reply.reason else "error") .. ")"
				statusLabel.Visible = true
			end
		end)
	end))
end

----------------------------------------------------------------------------
-- Aquarium & creature syncing
----------------------------------------------------------------------------
local function readDome(center: BasePart): AquariumBoids.Dome
	local rAttr = center:GetAttribute("Radius")
	local radius = if typeof(rAttr) == "number" and rAttr == rAttr and rAttr > 1 then rAttr else DEFAULT_RADIUS
	local fAttr = center:GetAttribute("FloorY")
	local floorWorldY = if typeof(fAttr) == "number" and fAttr == fAttr then fAttr else center.Position.Y
	local margin = math.clamp(radius * 0.16, 1.5, 2.5)
	return {
		radius = radius,
		floorY = floorWorldY - center.Position.Y,
		margin = margin,
	}
end

local function ensureFolder(): Folder?
	if not activeAquarium then
		return nil
	end
	if creaturesFolder and creaturesFolder.Parent == activeAquarium then
		return creaturesFolder
	end
	local existing = activeAquarium:FindFirstChild(FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		creaturesFolder = existing
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = activeAquarium
	creaturesFolder = folder
	return folder
end

local function syncCreatures()
	if not activeCenter or not activeAquarium then
		releaseAllEntries()
		closeCard()
		return
	end
	local data = DataController.get()
	if not data or typeof(data.creatures) ~= "table" then
		releaseAllEntries()
		closeCard()
		return
	end

	local habitat = if typeof(data.habitat) == "table" then data.habitat else nil
	local slots = ExpansionRules.slotsFor(data)
	local placed: { string } = if habitat then BoostRules.validPlaced(data.creatures, habitat.placed, slots) else {}
	local wanted: { [string]: Types.OwnedCreature } = {}
	for _, uid in placed do
		local owned = data.creatures[uid]
		if owned then
			wanted[uid] = owned
		end
	end

	-- Release entries that were removed or whose creature data changed.
	for uid, entry in activeEntries do
		local owned = wanted[uid]
		if not owned or creatureSignature(owned) ~= entry.signature then
			releaseEntry(entry)
			activeEntries[uid] = nil
			if selectedUid == uid then
				closeCard()
			end
		end
	end

	local folder = ensureFolder()
	if not folder then
		rebuildEntryLists()
		return
	end

	local centerPos = activeCenter.Position
	for _, uid in placed do
		if not activeEntries[uid] then
			local owned = wanted[uid]
			local def = if owned then Creatures.byId[owned.id] else nil
			if owned and def then
				local rarity = Rarities.byId[def.rarity] or Rarities.list[1]
				local stage = CreatureLook.clampStage(owned.stage)
				local model = acquireModel(def, rarity, stage)
				if model then
					local scale = computeScale(rarity, owned.size or "Normal", activeDome.radius, stage)
					model:ScaleTo(scale)
					model:SetAttribute(UID_ATTR, uid)

					local boid = AquariumBoids.spawn(uid, activeDome, AquariumBoids.seedFromUid(uid))
					local worldPos = centerPos + boid.pos
					local cf = CFrame.new(worldPos) * CFrame.Angles(0, boid.yaw, 0) * CFrame.Angles(0, 0, boid.pitch)
					model:PivotTo(cf)
					model.Parent = folder

					local hl = model:FindFirstChildOfClass("Highlight")
					if hl then
						hl.Enabled = false
					end
					local rootPart = model.PrimaryPart
					local glowLight = if rootPart then rootPart:FindFirstChild("AquariumGlow") else nil
					local light: PointLight? = if glowLight and glowLight:IsA("PointLight") then glowLight else nil
					if light then
						light.Enabled = Quality.allowOptionalLights()
					end
					activeEntries[uid] = {
						uid = uid,
						creatureId = def.id,
						poolKey = poolKeyOf(def.id, stage),
						signature = creatureSignature(owned),
						model = model,
						scale = scale,
						boid = boid,
						highlight = hl,
						light = light,
						baseOutlineColor = if hl then hl.OutlineColor else Color3.new(0, 0, 0),
						baseOutlineTrans = if hl then hl.OutlineTransparency else 0,
						idleAttached = false,
						distSq = math.huge,
					}
				end
			end
		end
	end

	rebuildEntryLists()
	budgetAcc = BUDGET_INTERVAL
	local refPos = getRefPosition()
	local near = refPos ~= nil and (refPos - centerPos).Magnitude <= ACTIVE_RADIUS and not FlightController.state.active
	applyQualityAndBudgets(refPos, near)
end

local function clearConns(list: { RBXScriptConnection })
	for _, conn in list do
		conn:Disconnect()
	end
	table.clear(list)
end

local function findCenterPart(aquarium: Instance): BasePart?
	if aquarium:IsA("Model") and aquarium.PrimaryPart then
		return aquarium.PrimaryPart
	end
	local c = aquarium:FindFirstChild("Center")
	if c and c:IsA("BasePart") then
		return c
	end
	return nil
end

local function bindCenter(center: BasePart?)
	if center == activeCenter then
		return
	end
	clearConns(centerConns)
	activeCenter = center
	if center then
		activeDome = readDome(center)
		local function onAttrChanged()
			if activeCenter == center then
				activeDome = readDome(center)
			end
		end
		table.insert(centerConns, center:GetAttributeChangedSignal("Radius"):Connect(onAttrChanged))
		table.insert(centerConns, center:GetAttributeChangedSignal("FloorY"):Connect(onAttrChanged))
	end
	syncCreatures()
end

local function bindAquarium(aquarium: Instance?)
	if aquarium == activeAquarium then
		return
	end
	releaseAllEntries()
	closeCard()
	clearConns(aquariumConns)
	clearConns(centerConns)
	activeCenter = nil
	creaturesFolder = nil
	activeAquarium = aquarium

	if aquarium then
		table.insert(
			aquariumConns,
			aquarium.ChildAdded:Connect(function()
				if activeAquarium == aquarium then
					bindCenter(findCenterPart(aquarium))
				end
			end)
		)
		table.insert(
			aquariumConns,
			aquarium.ChildRemoved:Connect(function()
				if activeAquarium == aquarium then
					bindCenter(findCenterPart(aquarium))
				end
			end)
		)
		bindCenter(findCenterPart(aquarium))
	end
end

local function bindPlot(root: Instance?)
	if root == activeRoot then
		return
	end
	clearConns(rootConns)
	activeRoot = root
	if root then
		table.insert(
			rootConns,
			root.ChildAdded:Connect(function(child: Instance)
				if activeRoot == root and child.Name == "Aquarium" then
					bindAquarium(child)
				end
			end)
		)
		table.insert(
			rootConns,
			root.ChildRemoved:Connect(function(child: Instance)
				if activeRoot == root and child == activeAquarium then
					bindAquarium(root:FindFirstChild("Aquarium"))
				end
			end)
		)
		bindAquarium(root:FindFirstChild("Aquarium"))
	else
		bindAquarium(nil)
	end
end

----------------------------------------------------------------------------
-- Proximity & picking
----------------------------------------------------------------------------
local function isNearAquarium(): boolean
	local center = activeCenter
	if not center or not center.Parent then
		return false
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	local refPos: Vector3? = nil
	if hrp and hrp:IsA("BasePart") then
		refPos = hrp.Position
	else
		local cam = workspace.CurrentCamera
		if cam then
			refPos = cam.CFrame.Position
		end
	end
	if not refPos then
		return false
	end
	return (refPos - center.Position).Magnitude <= ACTIVE_RADIUS
end

local function uidFromInstance(inst: Instance?): string?
	local cur: Instance? = inst
	while cur and cur ~= creaturesFolder do
		if cur:IsA("Model") then
			local attr = cur:GetAttribute(UID_ATTR)
			if typeof(attr) == "string" then
				return attr
			end
		end
		cur = cur.Parent
	end
	return nil
end

local function pickCreatureAt(screenPos: Vector3): string?
	local cam = workspace.CurrentCamera
	local folder = creaturesFolder
	local center = activeCenter
	if not cam or not folder or not center or #entryList == 0 then
		return nil
	end

	-- 1. Raycast with Include filter on creaturesFolder so the glass dome never blocks taps.
	local ray = cam:ScreenPointToRay(screenPos.X, screenPos.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { folder }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * (ACTIVE_RADIUS + 40), params)
	if hit then
		local uid = uidFromInstance(hit.Instance)
		if uid and activeEntries[uid] then
			return uid
		end
	end

	-- 2. Forgiving screen-space fallback for small moving creatures on touch screens.
	local centerPos = center.Position
	local bestUid: string? = nil
	local bestDist = FALLBACK_PICK_PX
	for _, entry in entryList do
		local worldPos = centerPos + entry.boid.pos
		local sp, onScreen = cam:WorldToScreenPoint(worldPos)
		if onScreen and sp.Z > 0 and sp.Z <= ACTIVE_RADIUS + 40 then
			local dx = sp.X - screenPos.X
			local dy = sp.Y - screenPos.Y
			local d = math.sqrt(dx * dx + dy * dy)
			if d < bestDist then
				bestDist = d
				bestUid = entry.uid
			end
		end
	end
	return bestUid
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
function AquariumCreaturesController.init()
	DataController.Loaded:Connect(function()
		syncCreatures()
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "habitat" or key == "creatures" or key == "base" then
			syncCreatures()
		end
	end)
	PlotLocator.Changed:Connect(function(root: Instance?)
		bindPlot(root)
	end)
	BaseEvents.StationOpened:Connect(function()
		closeCard()
	end)
	Quality.Changed:Connect(function()
		budgetAcc = BUDGET_INTERVAL
		local center = activeCenter
		local refPos = getRefPosition()
		local near = center ~= nil
			and center.Parent ~= nil
			and refPos ~= nil
			and (refPos - center.Position).Magnitude <= ACTIVE_RADIUS
			and not FlightController.state.active
		applyQualityAndBudgets(refPos, near)
	end)
end

function AquariumCreaturesController.start()
	bindPlot(PlotLocator.root())

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed then
			return
		end
		if input.KeyCode == Enum.KeyCode.Escape and selectedUid ~= nil then
			closeCard()
			return
		end
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			tapStartPos = input.Position
			tapStartTime = os.clock()
			tapType = input.UserInputType
		end
	end)

	UserInputService.InputEnded:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed then
			return
		end
		if tapType ~= input.UserInputType then
			return
		end
		tapType = nil
		if FlightController.state.active or not isNearAquarium() then
			return
		end
		local elapsed = os.clock() - tapStartTime
		local moved = (input.Position - tapStartPos).Magnitude
		if elapsed <= TAP_MAX_TIME and moved <= TAP_MAX_DIST then
			local uid = pickCreatureAt(input.Position)
			if uid then
				openCard(uid)
			end
		end
	end)

	RunService.Heartbeat:Connect(function(dt: number)
		if FlightController.state.active then
			if selectedUid then
				closeCard()
			end
			disableAllHighlights()
			return
		end
		local center = activeCenter
		if not center or not center.Parent or #entryList == 0 then
			return
		end
		local refPos = getRefPosition()
		if not refPos or (refPos - center.Position).Magnitude > ACTIVE_RADIUS then
			if selectedUid then
				closeCard()
			end
			disableAllHighlights()
			return
		end

		highlightsCleared = false
		AquariumBoids.step(boidList, activeDome, dt)

		local centerPos = center.Position
		for _, entry in entryList do
			local b = entry.boid
			local bob = math.sin(b.phase * BOB_FREQ) * BOB_AMP
			local worldPos = centerPos + b.pos + Vector3.new(0, bob, 0)
			local cf = CFrame.new(worldPos)
				* CFrame.Angles(0, b.yaw, 0)
				* CFrame.Angles(0, 0, b.pitch)
				* CFrame.Angles(b.bank, 0, 0)
			entry.model:PivotTo(cf)
		end

		budgetAcc += dt
		if budgetAcc >= BUDGET_INTERVAL then
			budgetAcc = 0
			applyQualityAndBudgets(refPos, true)
		end
	end)
end

return AquariumCreaturesController
