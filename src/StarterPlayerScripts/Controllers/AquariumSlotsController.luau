--!strict
-- AquariumSlotsController (Stage 6 #222): Galaxy Aquarium boost slots Mission Control panel.
-- Walk up to the plot's Aquarium terminal (`PlotLocator.root().Aquarium.Prompt`) or tap the
-- in-dome "Slots" button to manage which creatures occupy the boost slots:
--   * Top: `data.habitat.slots` cards with pooled 3D ViewportFrames (fallback `Placeholder`),
--     rarity accent, single-creature boost line (`BoostRules.describe`), and Remove button.
--   * Middle: Total boosts grouped by family from `BoostRules.totalsWith` (aquarium + equipped
--     buddy, as the server sums them), marking capped families.
--   * Bottom: Unplaced creatures sorted by boost strength, filtered by the 5 boost families,
--     with Place buttons (disabled as "Slots full" when full) and "earns x2 in a slot" hint.
-- Zero per-frame work; all panel instances, viewports, and connections live in `openTrove`.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local BoostRules = require(Shared.BoostRules)
local Base = require(Shared.Config.Base)
local Boosts = require(Shared.Config.Boosts)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local Net = require(Shared.Net)
local Types = require(Shared.Types)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local CompanionController = require(Controllers.CompanionController)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)

local player = Players.LocalPlayer

local AquariumSlotsController = {}

local STATION_ID = "Aquarium"
local STATION = Base.stationById[STATION_ID]
local DEFAULT_RADIUS = 14
local FILL_HEIGHT = 0.72
local FILL_WIDTH = 0.84

local FAMILY_ORDER: { Boosts.Family } = { "Money", "Protection", "Speed", "Time", "Luck" }
local FAMILY_COLORS: { [string]: Color3 } = Boosts.familyColors :: any

-- Mission Control palette (matches StorageController / CollectionBookController / HUDController)
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(230, 72, 96),
	dangerText = Color3.fromRGB(255, 242, 245),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
	dark = Color3.fromRGB(16, 20, 32),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local PLACE_POP = TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FLASH_OUT = TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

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

type HabitatResult = {
	ok: boolean,
	placed: { string }?,
	reason: string?,
}

type PoolSlot = {
	vp: ViewportFrame,
	cam: Camera,
	model: Model?,
	creatureId: string?,
	inUse: boolean,
}

type CandidateEntry = {
	uid: string,
	owned: Types.OwnedCreature,
	def: Creatures.Creature,
	rarity: Rarities.Rarity,
	family: string,
	familyColor: Color3,
	boostAmount: number,
	boostText: string,
	stage: number,
}

-- Panel state (owned by openTrove; destroyed completely on close)
local isOpen = false
local openTrove: any = nil
local panelGui: ScreenGui? = nil
local panelScale: UIScale? = nil
local slotCountLabel: TextLabel? = nil
local slotCountStroke: UIStroke? = nil
local slotsScroll: ScrollingFrame? = nil
local totalsList: Frame? = nil
local totalsEmptyLabel: TextLabel? = nil
local filterScroll: ScrollingFrame? = nil
local statusLabel: TextLabel? = nil
local gridScroll: ScrollingFrame? = nil
local emptyLabel: TextLabel? = nil

local slotCards: { Instance } = {}
local totalPills: { Instance } = {}
local filterButtons: { Instance } = {}
local candidateCards: { Instance } = {}
local vpPool: { PoolSlot } = {}

-- Interaction state
local selectedFamily = "All"
local busy = false
local statusGen = 0
local lastPlacedUid: string? = nil

-- Station prompt & in-dome "Slots" button state
local prompts: { ProximityPrompt } = {}
local domeBtnGui: ScreenGui? = nil
local domeBtnTrove: any = nil
local domeBtnText: TextLabel? = nil

----------------------------------------------------------------------------
-- UI primitives
----------------------------------------------------------------------------
local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if children then
		for _, c in children do
			c.Parent = inst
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

local function stroke(color: Color3, transp: number, thickness: number?): UIStroke
	return make("UIStroke", {
		Color = color,
		Transparency = transp,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function makeLabel(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function lighten(c: Color3, t: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), t)
end

local function textOn(bg: Color3): Color3
	local lum = 0.299 * bg.R + 0.587 * bg.G + 0.114 * bg.B
	return if lum > 0.55 then C.dark else C.fg
end

local function addTopSheen(parent: Instance, color: Color3, zIndex: number)
	local bar = make("Frame", {
		Name = "AccentLine",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 0, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.15, 0.15),
			NumberSequenceKeypoint.new(0.85, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bar,
	})
end

local function addCornerTicks(parent: Instance, color: Color3, zIndex: number)
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
end

local function bindUiScale(sg: ScreenGui, trove: any)
	local uiScale: UIScale = make("UIScale", { Parent = sg })
	local camConn: RBXScriptConnection? = nil
	local function rescale()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local vp = cam.ViewportSize
		uiScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
	end
	local function bindCamera()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			camConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
		end
		rescale()
	end
	trove:Add(function()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
	end)
	trove:Connect(workspace:GetPropertyChangedSignal("CurrentCamera"), bindCamera)
	bindCamera()
end

local function clearList(items: { Instance })
	for _, inst in items do
		inst:Destroy()
	end
	table.clear(items)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

----------------------------------------------------------------------------
-- Boost & data helpers
----------------------------------------------------------------------------
local function readHabitat(data: any): ({ [string]: Types.OwnedCreature }, { string }, number)
	local creatures: { [string]: Types.OwnedCreature } = if data and typeof(data.creatures) == "table"
		then data.creatures
		else {}
	local habitat = if data and typeof(data.habitat) == "table" then data.habitat else nil
	local rawSlots = if habitat and typeof(habitat.slots) == "number" then habitat.slots else Boosts.slots.start
	local slots = math.clamp(math.floor(rawSlots), 0, Boosts.slots.max)
	local placed = BoostRules.validPlaced(creatures :: any, if habitat then habitat.placed else nil, slots)
	return creatures, placed, slots
end

local function describeSingleBoost(uid: string, owned: Types.OwnedCreature): string
	local single = { [uid] = owned }
	local t = BoostRules.totals(single :: any, { uid }, 1)
	local lines = BoostRules.describe(t)
	if #lines > 0 then
		return table.concat(lines, ", ")
	end
	local stat, amount = BoostRules.boostOf(owned :: any)
	if stat and amount > 0 then
		local def = Boosts.stats[stat]
		local label = if def then def.label else stat
		return string.format("+%d%% %s (10%% = +1)", math.floor(amount * 100 + 0.5), label)
	end
	return "No boost"
end

local function friendlyReason(reason: string?): string
	if reason == "full" then
		return "All boost slots are full"
	elseif reason == "already" then
		return "Creature is already in a slot"
	elseif reason == "not_owned" then
		return "Creature is no longer in storage"
	elseif reason == "not_placed" then
		return "Creature is not in a slot"
	elseif reason == "no_data" then
		return "Profile is still loading"
	end
	return "Could not update slot"
end

local function setStatus(text: string, color: Color3, resetAfter: number?)
	local lbl = statusLabel
	if not lbl then
		return
	end
	statusGen += 1
	local gen = statusGen
	lbl.Text = text
	lbl.TextColor3 = color
	if resetAfter and resetAfter > 0 then
		task.delay(resetAfter, function()
			if statusGen == gen and statusLabel then
				statusLabel.Text = "Sorted by boost strength"
				statusLabel.TextColor3 = C.muted
			end
		end)
	end
end

local function collectCandidates(creatures: { [string]: Types.OwnedCreature }, placed: { string }): { CandidateEntry }
	local inSlot: { [string]: boolean } = {}
	for _, uid in placed do
		inSlot[uid] = true
	end

	local out: { CandidateEntry } = {}
	for uid, owned in creatures do
		if
			typeof(uid) == "string"
			and not inSlot[uid]
			and typeof(owned) == "table"
			and typeof(owned.id) == "string"
		then
			local def = Creatures.byId[owned.id]
			if def then
				local rarity = Rarities.get(def.rarity)
				local stat, amount = BoostRules.boostOf(owned :: any)
				local statDef = if stat then Boosts.stats[stat] else nil
				local family = if statDef then statDef.family else def.boost.family
				local familyColor = FAMILY_COLORS[family] or C.cyan
				local stage = if typeof(owned.stage) == "number" then owned.stage else 1
				table.insert(out, {
					uid = uid,
					owned = owned,
					def = def,
					rarity = rarity,
					family = family,
					familyColor = familyColor,
					boostAmount = amount,
					boostText = describeSingleBoost(uid, owned),
					stage = stage,
				})
			end
		end
	end

	table.sort(out, function(a: CandidateEntry, b: CandidateEntry): boolean
		if math.abs(a.boostAmount - b.boostAmount) > 1e-9 then
			return a.boostAmount > b.boostAmount
		end
		if a.rarity.rank ~= b.rarity.rank then
			return a.rarity.rank > b.rarity.rank
		end
		if a.stage ~= b.stage then
			return a.stage > b.stage
		end
		if a.def.name ~= b.def.name then
			return a.def.name < b.def.name
		end
		return a.uid < b.uid
	end)

	return out
end

----------------------------------------------------------------------------
-- Pooled 3D ViewportFrames for filled slot cards (fallback `Placeholder`)
----------------------------------------------------------------------------
local function cloneCreatureModel(creature: Creatures.Creature): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Creatures")
	if not folder then
		return nil
	end
	local tpl = folder:FindFirstChild(creature.id) or folder:FindFirstChild("Placeholder")
	if not (tpl and tpl:IsA("Model")) then
		return nil
	end
	local m = tpl:Clone()
	m.Name = creature.id
	for _, d in m:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ParticleEmitter") or d:IsA("Light") then
			d:Destroy()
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
	return m
end

local function frameModelInViewport(slot: PoolSlot, creature: Creatures.Creature)
	if slot.creatureId == creature.id and slot.model then
		return
	end
	if slot.model then
		slot.model:Destroy()
		slot.model = nil
	end
	slot.creatureId = creature.id

	local vp = slot.vp
	vp.ImageColor3 = Color3.new(1, 1, 1)
	vp.Ambient = Color3.fromRGB(205, 210, 225)
	vp.LightColor = Color3.fromRGB(255, 255, 250)
	vp.LightDirection = Vector3.new(-1, -1.4, -1)

	local m = cloneCreatureModel(creature)
	if not m then
		return
	end
	m:PivotTo(CFrame.new())
	local box, size = m:GetBoundingBox()
	local centre = box.Position
	local tanHalf = math.tan(math.rad(slot.cam.FieldOfView / 2))
	local halfY = math.max(size.Y / 2, 0.25)
	local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.25)
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfXZ / (FILL_WIDTH * tanHalf)) + halfXZ * 0.3

	m:PivotTo(CFrame.Angles(0.08, 0.55, 0) * CFrame.new(-centre))
	slot.cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.12, dist), Vector3.zero)
	m.Parent = vp
	slot.model = m
end

local function createViewportPool(trove: any)
	table.clear(vpPool)
	for i = 1, Boosts.slots.max do
		local vp: ViewportFrame = make("ViewportFrame", {
			Name = "SlotViewport_" .. tostring(i),
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 7,
		})
		local cam: Camera = make("Camera", {
			FieldOfView = 34,
			Parent = vp,
		})
		vp.CurrentCamera = cam
		local slot: PoolSlot = {
			vp = vp,
			cam = cam,
			model = nil,
			creatureId = nil,
			inUse = false,
		}
		trove:Add(function()
			if slot.model then
				slot.model:Destroy()
				slot.model = nil
			end
			vp:Destroy()
		end)
		table.insert(vpPool, slot)
	end
end

local function releaseAllViewports()
	for _, slot in vpPool do
		slot.inUse = false
		slot.vp.Parent = nil
	end
end

local function acquireViewport(creature: Creatures.Creature): PoolSlot?
	local fallback: PoolSlot? = nil
	for _, slot in vpPool do
		if not slot.inUse then
			if slot.creatureId == creature.id then
				slot.inUse = true
				frameModelInViewport(slot, creature)
				return slot
			end
			if not fallback then
				fallback = slot
			end
		end
	end
	if fallback then
		fallback.inUse = true
		frameModelInViewport(fallback, creature)
	end
	return fallback
end

----------------------------------------------------------------------------
-- Remote actions (Place / Remove)
----------------------------------------------------------------------------
local refresh: () -> ()

local function onPlaceClicked(uid: string, creatureName: string)
	if busy or not isOpen then
		return
	end
	busy = true
	refresh()

	task.spawn(function()
		local ok, res = pcall(Net.invoke, "PlaceInHabitat", uid)
		busy = false
		if not isOpen then
			return
		end
		local reply: HabitatResult? = if ok and typeof(res) == "table" then res else nil
		if reply and reply.ok then
			lastPlacedUid = uid
			setStatus("Placed " .. creatureName .. " in a boost slot!", C.success, 3)
		else
			local reason = if reply then reply.reason else nil
			setStatus(friendlyReason(reason), if reason == "full" then C.amber else C.danger, 3)
		end
		refresh()
	end)
end

local function onRemoveClicked(uid: string, creatureName: string)
	if busy or not isOpen then
		return
	end
	busy = true
	refresh()

	task.spawn(function()
		local ok, res = pcall(Net.invoke, "RemoveFromHabitat", uid)
		busy = false
		if not isOpen then
			return
		end
		local reply: HabitatResult? = if ok and typeof(res) == "table" then res else nil
		if reply and reply.ok then
			setStatus("Removed " .. creatureName .. " from aquarium", C.muted, 3)
		else
			setStatus(friendlyReason(if reply then reply.reason else nil), C.danger, 3)
		end
		refresh()
	end)
end

----------------------------------------------------------------------------
-- Section builders (in-place refresh)
----------------------------------------------------------------------------
local function rebuildSlots(creatures: { [string]: Types.OwnedCreature }, placed: { string }, slots: number)
	local scroll = slotsScroll
	if not scroll then
		return
	end
	releaseAllViewports()
	clearList(slotCards)

	local animateUid = lastPlacedUid
	lastPlacedUid = nil

	for i = 1, slots do
		local uid = placed[i]
		local owned = if uid then creatures[uid] else nil
		local def = if owned then Creatures.byId[owned.id] else nil

		if uid and owned and def then
			local rarity = Rarities.get(def.rarity)
			local boostText = describeSingleBoost(uid, owned)
			local stat = BoostRules.boostOf(owned :: any)
			local statDef = if stat then Boosts.stats[stat] else nil
			local family = if statDef then statDef.family else def.boost.family
			local familyColor = FAMILY_COLORS[family] or C.cyan
			local stage = if typeof(owned.stage) == "number" then owned.stage else 1

			local card: Frame = make("Frame", {
				Name = "Slot_" .. tostring(i),
				LayoutOrder = i,
				Size = UDim2.fromOffset(228, 128),
				BackgroundColor3 = C.inset,
				BorderSizePixel = 0,
				ZIndex = 5,
				Parent = scroll,
			}, {
				corner(10),
				make("UIPadding", {
					PaddingTop = UDim.new(0, 8),
					PaddingBottom = UDim.new(0, 6),
					PaddingLeft = UDim.new(0, 8),
					PaddingRight = UDim.new(0, 8),
				}),
			})
			local cardStroke = stroke(rarity.color, 0.22, 1.6)
			cardStroke.Parent = card
			local cardScale: UIScale = make("UIScale", { Scale = 1, Parent = card })

			-- Top rarity accent strip
			make("Frame", {
				Name = "RarityBar",
				BackgroundColor3 = rarity.color,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(0, -8),
				Size = UDim2.new(1, 0, 0, 3),
				ZIndex = 6,
				Parent = card,
			}, { corner(2) })

			-- 3D ViewportFrame holder
			local vpHolder: Frame = make("Frame", {
				Name = "ViewportHolder",
				Position = UDim2.fromOffset(0, 2),
				Size = UDim2.fromOffset(66, 66),
				BackgroundColor3 = C.panelBot,
				BorderSizePixel = 0,
				ClipsDescendants = true,
				ZIndex = 6,
				Parent = card,
			}, {
				corner(8),
				stroke(rarity.color, 0.45, 1.1),
				make("UIGradient", {
					Rotation = 90,
					Color = ColorSequence.new(rarity.color:Lerp(C.panel, 0.65), rarity.color:Lerp(C.panel, 0.88)),
				}),
			})
			local vpSlot = acquireViewport(def)
			if vpSlot then
				vpSlot.vp.Parent = vpHolder
			end

			-- Creature name + stage
			local displayName = if stage > 1 then string.format("%s (S%d)", def.name, stage) else def.name
			makeLabel({
				Name = "Name",
				Text = displayName,
				Font = FONT_HEAVY,
				TextSize = 14,
				TextColor3 = C.fg,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(74, 2),
				Size = UDim2.new(1, -74, 0, 18),
				ZIndex = 6,
				Parent = card,
			})

			-- Rarity label
			makeLabel({
				Name = "Rarity",
				Text = string.upper(rarity.name),
				Font = FONT,
				TextSize = 11,
				TextColor3 = rarity.color,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(74, 20),
				Size = UDim2.new(1, -74, 0, 14),
				ZIndex = 6,
				Parent = card,
			})

			-- Boost line (from BoostRules.describe)
			makeLabel({
				Name = "Boost",
				Text = boostText,
				Font = FONT,
				TextSize = 12,
				TextColor3 = familyColor,
				TextWrapped = true,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(74, 36),
				Size = UDim2.new(1, -74, 0, 32),
				ZIndex = 6,
				Parent = card,
			})

			-- Remove button
			local removeBtn: TextButton = make("TextButton", {
				Name = "RemoveButton",
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.fromScale(0, 1),
				Size = UDim2.new(1, 0, 0, 38),
				BackgroundColor3 = if busy then C.disabled else C.danger,
				BorderSizePixel = 0,
				Font = FONT_HEAVY,
				Text = if busy then "..." else "REMOVE",
				TextSize = 13,
				TextColor3 = if busy then C.muted else C.dangerText,
				AutoButtonColor = not busy,
				Active = not busy,
				ZIndex = 7,
				Parent = card,
			}, { corner(8) })
			removeBtn.Activated:Connect(function()
				onRemoveClicked(uid, def.name)
			end)

			-- Play "placed" animation on the newly filled slot card
			if animateUid and uid == animateUid then
				cardScale.Scale = 0.86
				TweenService:Create(cardScale, PLACE_POP, { Scale = 1 }):Play()
				card.BackgroundColor3 = Color3.fromRGB(28, 72, 86)
				TweenService:Create(card, FLASH_OUT, { BackgroundColor3 = C.inset }):Play()
				cardStroke.Color = C.success
				TweenService:Create(cardStroke, FLASH_OUT, { Color = rarity.color }):Play()
			end

			table.insert(slotCards, card)
		else
			-- Empty slot card
			local card: Frame = make("Frame", {
				Name = "EmptySlot_" .. tostring(i),
				LayoutOrder = i,
				Size = UDim2.fromOffset(228, 128),
				BackgroundColor3 = C.panelBot,
				BackgroundTransparency = 0.15,
				BorderSizePixel = 0,
				ZIndex = 5,
				Parent = scroll,
			}, {
				corner(10),
				stroke(C.disabled, 0.15, 1.5),
			})

			makeLabel({
				Name = "Plus",
				Text = "+ Empty slot",
				Font = FONT_HEAVY,
				TextSize = 16,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				Position = UDim2.fromOffset(8, 36),
				Size = UDim2.new(1, -16, 0, 24),
				ZIndex = 6,
				Parent = card,
			})
			makeLabel({
				Name = "Sub",
				Text = "Pick a creature below · earns x2",
				Font = FONT_BODY,
				TextSize = 11,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(8, 64),
				Size = UDim2.new(1, -16, 0, 18),
				ZIndex = 6,
				Parent = card,
			})

			table.insert(slotCards, card)
		end
	end
end

local function rebuildTotals(creatures: { [string]: Types.OwnedCreature }, placed: { string }, slots: number)
	local container = totalsList
	if not container then
		return
	end
	clearList(totalPills)

	-- same sum + caps the server applies: aquarium + equipped buddy (#229)
	local totals = BoostRules.totalsWith(
		creatures :: any,
		placed,
		slots,
		CompanionController.equipped(),
		CompanionController.slots()
	)
	local statsByFamily: { [string]: { string } } = {}
	for stat, v in totals do
		if v > 0 and Boosts.stats[stat] then
			local fam = Boosts.stats[stat].family
			local list = statsByFamily[fam]
			if not list then
				list = {}
				statsByFamily[fam] = list
			end
			table.insert(list, stat)
		end
	end

	local order = 0
	for _, family in FAMILY_ORDER do
		local statList = statsByFamily[family]
		if statList and #statList > 0 then
			table.sort(statList)
			local parts: { string } = {}
			local familyCapped = false
			for _, stat in statList do
				local def = Boosts.stats[stat]
				local val = totals[stat]
				local capped = val >= def.cap - 1e-9
				if capped then
					familyCapped = true
				end
				local described = BoostRules.describe({ [stat] = val })
				local text = if #described > 0
					then described[1]
					else string.format("+%d%% %s", math.floor(val * 100 + 0.5), def.label)
				table.insert(parts, text)
			end

			order += 1
			local famColor = FAMILY_COLORS[family] or C.cyan
			local capTag = if familyCapped then " [CAP]" else ""
			local lineText = string.format("%s %s%s", family, table.concat(parts, " · "), capTag)

			local pill: Frame = make("Frame", {
				Name = "Total_" .. family,
				LayoutOrder = order,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 24),
				BackgroundColor3 = if familyCapped then Color3.fromRGB(44, 34, 18) else C.panelBot,
				BorderSizePixel = 0,
				ZIndex = 5,
				Parent = container,
			}, {
				corner(6),
				stroke(if familyCapped then C.amber else famColor, if familyCapped then 0.1 else 0.4, 1.2),
				make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
			})

			makeLabel({
				Name = "Text",
				Text = lineText,
				Font = if familyCapped then FONT_HEAVY else FONT,
				TextSize = 12,
				TextColor3 = if familyCapped then C.amber else famColor,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromScale(0, 1),
				ZIndex = 6,
				Parent = pill,
			})

			table.insert(totalPills, pill)
		end
	end

	if totalsEmptyLabel then
		totalsEmptyLabel.Visible = order == 0
	end
end

local function rebuildFilters(candidates: { CandidateEntry })
	local scroll = filterScroll
	if not scroll then
		return
	end
	clearList(filterButtons)

	local counts: { [string]: number } = {}
	for _, entry in candidates do
		counts[entry.family] = (counts[entry.family] or 0) + 1
	end

	local options: { string } = { "All" }
	for _, fam in FAMILY_ORDER do
		table.insert(options, fam)
	end

	for idx, key in options do
		local isAll = key == "All"
		local count = if isAll then #candidates else counts[key] or 0
		local active = selectedFamily == key
		local accent = if isAll then C.cyan else FAMILY_COLORS[key] or C.cyan
		local label = string.format("%s (%d)", key, count)

		local btn: TextButton = make("TextButton", {
			Name = "Filter_" .. key,
			LayoutOrder = idx,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Text = "",
			AutoButtonColor = false,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 44),
			ZIndex = 5,
			Parent = scroll,
		})

		local pill: Frame = make("Frame", {
			Name = "Pill",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 34),
			BackgroundColor3 = if active then accent else C.inset,
			BackgroundTransparency = if active then 0.08 else 0,
			BorderSizePixel = 0,
			ZIndex = 5,
			Parent = btn,
		}, {
			corner(8),
			stroke(accent, if active then 0.05 else 0.5, if active then 1.6 else 1.1),
			make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
		})

		makeLabel({
			Name = "Text",
			Text = label,
			Font = if active then FONT_HEAVY else FONT,
			TextSize = 13,
			TextColor3 = if active then textOn(accent) elseif count > 0 or isAll then C.fg else C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			ZIndex = 6,
			Parent = pill,
		})

		btn.Activated:Connect(function()
			if selectedFamily ~= key then
				selectedFamily = key
				refresh()
			end
		end)

		table.insert(filterButtons, btn)
	end
end

local function rebuildCandidates(candidates: { CandidateEntry }, slotsFull: boolean)
	local scroll = gridScroll
	if not scroll then
		return
	end
	clearList(candidateCards)

	local shown = 0
	for idx, entry in candidates do
		if selectedFamily == "All" or entry.family == selectedFamily then
			shown += 1
			local card: Frame = make("Frame", {
				Name = "Candidate_" .. tostring(idx),
				LayoutOrder = idx,
				BackgroundColor3 = C.inset,
				BorderSizePixel = 0,
				ZIndex = 5,
				Parent = scroll,
			}, {
				corner(10),
				stroke(entry.rarity.color, 0.35, 1.3),
			})

			-- Left rarity accent strip
			make("Frame", {
				Name = "Strip",
				BackgroundColor3 = entry.rarity.color,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(0, 6),
				Size = UDim2.new(0, 4, 1, -12),
				ZIndex = 6,
				Parent = card,
			}, { corner(2) })

			-- Body color swatch
			make("Frame", {
				Name = "Swatch",
				BackgroundColor3 = entry.def.color,
				BorderSizePixel = 0,
				Position = UDim2.fromOffset(12, 10),
				Size = UDim2.fromOffset(20, 20),
				ZIndex = 6,
				Parent = card,
			}, {
				make("UICorner", { CornerRadius = UDim.new(1, 0) }),
				stroke(entry.rarity.color, 0.25, 1.1),
			})

			-- Name + optional stage
			local displayName = if entry.stage > 1
				then string.format("%s (S%d)", entry.def.name, entry.stage)
				else entry.def.name
			makeLabel({
				Name = "Name",
				Text = displayName,
				Font = FONT_HEAVY,
				TextSize = 14,
				TextColor3 = C.fg,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(38, 8),
				Size = UDim2.new(1, -130, 0, 18),
				ZIndex = 6,
				Parent = card,
			})

			-- Rarity + Family
			makeLabel({
				Name = "Sub",
				Text = string.format("%s · %s", entry.rarity.name, entry.family),
				Font = FONT_BODY,
				TextSize = 11,
				TextColor3 = entry.rarity.color,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(38, 26),
				Size = UDim2.new(1, -130, 0, 15),
				ZIndex = 6,
				Parent = card,
			})

			-- Boost line
			makeLabel({
				Name = "Boost",
				Text = entry.boostText,
				Font = FONT,
				TextSize = 12,
				TextColor3 = entry.familyColor,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(12, 47),
				Size = UDim2.new(1, -104, 0, 16),
				ZIndex = 6,
				Parent = card,
			})

			-- x2 income hint
			makeLabel({
				Name = "IncomeHint",
				Text = "Earns x2 in a slot",
				Font = FONT_BODY,
				TextSize = 11,
				TextColor3 = C.amber,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(12, 66),
				Size = UDim2.new(1, -104, 0, 14),
				ZIndex = 6,
				Parent = card,
			})

			-- Place button (disabled with "Slots full" when full)
			local canPlace = not slotsFull and not busy
			local placeBtn: TextButton = make("TextButton", {
				Name = "PlaceButton",
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -8, 0.5, 0),
				Size = UDim2.fromOffset(82, 48),
				BackgroundColor3 = if canPlace then C.cyan else C.disabled,
				BorderSizePixel = 0,
				Font = FONT_HEAVY,
				Text = if slotsFull then "Slots full" elseif busy then "..." else "PLACE",
				TextSize = if slotsFull then 11 else 13,
				TextColor3 = if canPlace then C.cyanDark else C.muted,
				TextWrapped = true,
				AutoButtonColor = canPlace,
				Active = canPlace,
				ZIndex = 7,
				Parent = card,
			}, {
				corner(8),
				make("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }),
			})
			if canPlace then
				placeBtn.Activated:Connect(function()
					onPlaceClicked(entry.uid, entry.def.name)
				end)
			end

			table.insert(candidateCards, card)
		end
	end

	if emptyLabel then
		if #candidates == 0 then
			emptyLabel.Text = "No spare creatures in storage. Catch more creatures in flight!"
			emptyLabel.Visible = true
		elseif shown == 0 then
			emptyLabel.Text = string.format("No unplaced %s creatures available.", selectedFamily)
			emptyLabel.Visible = true
		else
			emptyLabel.Visible = false
		end
	end
end

refresh = function()
	if not isOpen or not panelGui then
		return
	end
	local data = DataController.get()
	local creatures, placed, slots = readHabitat(data)
	local slotsFull = #placed >= slots

	if slotCountLabel then
		slotCountLabel.Text = string.format("%d / %d SLOTS", #placed, slots)
		slotCountLabel.TextColor3 = if slotsFull then C.amber else C.cyan
	end
	if slotCountStroke then
		slotCountStroke.Color = if slotsFull then C.amber else C.cyan
	end

	rebuildSlots(creatures, placed, slots)
	rebuildTotals(creatures, placed, slots)

	local candidates = collectCandidates(creatures, placed)
	rebuildFilters(candidates)
	rebuildCandidates(candidates, slotsFull)
end

----------------------------------------------------------------------------
-- Open / Close & Panel Construction
----------------------------------------------------------------------------
local function close()
	if not isOpen then
		return
	end
	isOpen = false
	busy = false
	lastPlacedUid = nil
	releaseAllViewports()
	clearList(slotCards)
	clearList(totalPills)
	clearList(filterButtons)
	clearList(candidateCards)
	table.clear(vpPool)

	if openTrove then
		openTrove:Destroy()
		openTrove = nil
	end
	panelGui = nil
	panelScale = nil
	slotCountLabel = nil
	slotCountStroke = nil
	slotsScroll = nil
	totalsList = nil
	totalsEmptyLabel = nil
	filterScroll = nil
	statusLabel = nil
	gridScroll = nil
	emptyLabel = nil

	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function buildPanel()
	local trove = Trove.new()
	openTrove = trove

	createViewportPool(trove)

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "AquariumSlotsUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 15,
	})
	trove:Add(sg)
	panelGui = sg
	bindUiScale(sg, trove)

	-- Dimmed backdrop (tap outside to close)
	local backdrop: TextButton = make("TextButton", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
		Parent = sg,
	})
	trove:Connect(backdrop.Activated, close)

	-- Escape key to close (only connected while open)
	trove:Connect(UserInputService.InputBegan, function(input: InputObject, gameProcessed: boolean)
		if not gameProcessed and input.KeyCode == Enum.KeyCode.Escape then
			close()
		end
	end)

	-- Main Mission Control panel (780x540 max -> fits 750x381 phone at 0.65 UIScale)
	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.92),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 2,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(460, 340), MaxSize = Vector2.new(780, 540) }),
		corner(12),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.35, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	addTopSheen(panel, C.cyan, 3)
	addCornerTicks(panel, C.cyan, 3)
	panelScale = make("UIScale", { Scale = 1, Parent = panel })

	-- Header (height 64; Close button is 64x64 -> 41.6px at 0.65, let's use 68x64 or 68x68)
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 68),
		ZIndex = 3,
		Parent = panel,
	})
	makeLabel({
		Name = "Subtitle",
		Text = "STATION // GALAXY AQUARIUM",
		Font = FONT,
		TextSize = 12,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 4),
		Size = UDim2.new(0.52, 0, 0, 16),
		ZIndex = 4,
		Parent = header,
	})
	makeLabel({
		Name = "Title",
		Text = "BOOST SLOTS",
		Font = FONT_HEAVY,
		TextSize = 26,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(0.52, 0, 0, 32),
		ZIndex = 4,
		Parent = header,
	})

	-- Slot count pill
	local countPill: Frame = make("Frame", {
		Name = "SlotCountPill",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -80, 0.5, 0),
		Size = UDim2.fromOffset(146, 38),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(8),
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	slotCountStroke = stroke(C.cyan, 0.4, 1.3)
	if slotCountStroke then
		slotCountStroke.Parent = countPill
	end
	slotCountLabel = makeLabel({
		Name = "SlotCount",
		Text = "0 / 2 SLOTS",
		Font = FONT_HEAVY,
		TextSize = 15,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = countPill,
	})

	-- Close button (68x68 logical px -> >= 44px physical at 0.65 UIScale)
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(68, 68),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 22,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(10),
		stroke(C.cyan, 0.45, 1.4),
	})
	trove:Connect(closeBtn.Activated, close)

	-- Top section: Active Boost Slots (horizontal scroll, y = 72, height = 136)
	local sScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "SlotsStrip",
		Position = UDim2.fromOffset(0, 72),
		Size = UDim2.new(1, 0, 0, 136),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 4,
		Parent = panel,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = sScroll,
	})
	slotsScroll = sScroll

	-- Middle section: Total Boosts summary bar (y = 212, height = 56)
	local totalsCard: Frame = make("Frame", {
		Name = "TotalsCard",
		Position = UDim2.fromOffset(0, 212),
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.cyan, 0.45, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 5),
			PaddingBottom = UDim.new(0, 5),
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
		}),
	})
	makeLabel({
		Name = "TotalsHeader",
		Text = "TOTAL BOOSTS",
		Font = FONT,
		TextSize = 11,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.5, 0, 0, 14),
		ZIndex = 4,
		Parent = totalsCard,
	})
	makeLabel({
		Name = "DoubleIncomeBadge",
		Text = "Placed creatures earn x2 income",
		Font = FONT,
		TextSize = 11,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.5, 0, 0, 14),
		ZIndex = 4,
		Parent = totalsCard,
	})

	local tScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "TotalsScroll",
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		ZIndex = 4,
		Parent = totalsCard,
	})
	local tList: Frame = make("Frame", {
		Name = "TotalsList",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 4,
		Parent = tScroll,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = tList,
	})
	totalsList = tList

	totalsEmptyLabel = makeLabel({
		Name = "TotalsEmpty",
		Text = "No active boosts yet — place a creature in a slot above!",
		Font = FONT_BODY,
		TextSize = 12,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 26),
		Visible = false,
		ZIndex = 5,
		Parent = totalsCard,
	})

	-- Family Filter Chips (y = 272, height = 44)
	local fScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "FilterBar",
		Position = UDim2.fromOffset(0, 272),
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		ZIndex = 4,
		Parent = panel,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = fScroll,
	})
	filterScroll = fScroll

	-- Status / Toast Row (y = 318, height = 18)
	statusLabel = makeLabel({
		Name = "Status",
		Text = "Sorted by boost strength",
		Font = FONT_BODY,
		TextSize = 12,
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(0, 318),
		Size = UDim2.new(1, 0, 0, 18),
		ZIndex = 4,
		Parent = panel,
	})

	-- Bottom section: Available Creatures Grid (y = 338 to bottom)
	local gridWrap: Frame = make("Frame", {
		Name = "GridContainer",
		Position = UDim2.fromOffset(0, 338),
		Size = UDim2.new(1, 0, 1, -338),
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.disabled, 0.35, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
		}),
	})

	local gScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "CreatureGrid",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 4,
		Parent = gridWrap,
	})
	make("UIGridLayout", {
		CellSize = UDim2.fromOffset(234, 86),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = gScroll,
	})
	gridScroll = gScroll

	emptyLabel = makeLabel({
		Name = "EmptyState",
		Text = "",
		Font = FONT_BODY,
		TextSize = 14,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0.85, 0, 0, 44),
		Visible = false,
		ZIndex = 5,
		Parent = gridWrap,
	})

	sg.Parent = pg
end

function AquariumSlotsController.open()
	if not isAtBase() then
		return
	end
	if isOpen then
		refresh()
		return
	end
	isOpen = true
	busy = false
	buildPanel()
	refresh()
	if panelScale then
		panelScale.Scale = 0.92
		TweenService:Create(panelScale, POP, { Scale = 1 }):Play()
	end
	if domeBtnGui then
		domeBtnGui.Enabled = false
	end
	BaseEvents.StationOpened:Fire(STATION_ID)
end

function AquariumSlotsController.close()
	close()
end

function AquariumSlotsController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- In-dome fallback "Slots" button (visible only while standing inside dome)
----------------------------------------------------------------------------
local function buildDomeButton(): ScreenGui
	if domeBtnTrove then
		domeBtnTrove:Clean()
	end
	local trove = Trove.new()
	domeBtnTrove = trove

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "AquariumSlotsButton",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 5,
		Enabled = false,
	})
	trove:Add(sg)
	bindUiScale(sg, trove)

	-- 176x68 logical px -> >= 44px physical touch target at 0.65 UIScale
	local btn: TextButton = make("TextButton", {
		Name = "SlotsButton",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -24),
		Size = UDim2.fromOffset(176, 68),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = true,
		ZIndex = 2,
		Parent = sg,
	}, {
		corner(12),
		stroke(C.cyan, 0.2, 1.8),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
	})
	addTopSheen(btn, C.cyan, 3)

	domeBtnText = makeLabel({
		Name = "Label",
		Text = "BOOST SLOTS",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = btn,
	})

	trove:Connect(btn.Activated, AquariumSlotsController.open)
	sg.Parent = pg
	return sg
end

local function isStandingInDome(): boolean
	local root = PlotLocator.root()
	if not root then
		return false
	end
	local aquarium = root:FindFirstChild(STATION_ID)
	if not aquarium then
		return false
	end
	local center: Instance? = if aquarium:IsA("Model") and aquarium.PrimaryPart
		then aquarium.PrimaryPart
		else aquarium:FindFirstChild("Center")
	if not (center and center:IsA("BasePart")) then
		return false
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not (hrp and hrp:IsA("BasePart")) then
		return false
	end
	local rAttr = center:GetAttribute("Radius")
	local radius = if typeof(rAttr) == "number" and rAttr == rAttr and rAttr > 1 then rAttr else DEFAULT_RADIUS
	return (hrp.Position - center.Position).Magnitude <= radius
end

local function updateDomeButton(atBase: boolean)
	local show = atBase and not isOpen and isStandingInDome()
	if not show then
		if domeBtnGui then
			domeBtnGui.Enabled = false
		end
		return
	end
	local existing = domeBtnGui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildDomeButton()
	domeBtnGui = sg

	local data = DataController.get()
	if domeBtnText and data then
		local _, placed, slots = readHabitat(data)
		domeBtnText.Text = string.format("SLOTS (%d/%d)", #placed, slots)
	end
	sg.Enabled = true
end

----------------------------------------------------------------------------
-- Station discovery & ProximityPrompt
----------------------------------------------------------------------------
local function isAquariumPromptPart(inst: Instance): boolean
	if not (inst:IsA("BasePart") and inst.Name == "Prompt") then
		return false
	end
	local model = inst.Parent
	if not (model and (model:IsA("Model") or model:IsA("Folder")) and model.Name == STATION_ID) then
		return false
	end
	local container = PlotLocator.root()
	return container ~= nil and inst:IsDescendantOf(container)
end

local function hookPrompt(part: BasePart)
	local existing = part:FindFirstChild("AquariumSlotsPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "AquariumSlotsPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Boost Slots"
	prompt.ObjectText = if STATION then STATION.name else "Galaxy Aquarium"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
	prompt.Triggered:Connect(AquariumSlotsController.open)
	table.insert(prompts, prompt)
end

local function scanPrompts()
	local container = PlotLocator.root()
	if not container then
		return
	end
	for _, d in container:GetDescendants() do
		if isAquariumPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end
end

function AquariumSlotsController.start()
	scanPrompts()

	workspace.DescendantAdded:Connect(function(d: Instance)
		if isAquariumPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)

	PlotLocator.Changed:Connect(scanPrompts)

	-- Poll every 0.25s (zero per-frame work): keep prompts & in-dome button synced, close on launch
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
			updateDomeButton(atBase)
		end
	end)

	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Loaded:Connect(function()
		if isOpen then
			refresh()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "habitat" or key == "creatures" or key == "companions" then
			if isOpen then
				refresh()
			end
		end
	end)
end

return AquariumSlotsController
