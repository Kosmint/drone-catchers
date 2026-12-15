--!strict
-- CollectionBookController (Stage 6 #206): base-HUD "Book" button and Mission Control
-- Collection Book panel (plan/00_GAME_DESIGN.md §5).
--   * Own ScreenGui ("CollectionBook") at the left edge under the Settings gear; visible at base only.
--   * Zone tabs for Chapter 1 (Low Sky / Sunset Heights / Edge of Space) with per-zone and total counts.
--   * Caught cards: name, rarity colour, pooled 3D ViewportFrame, times caught, max stage, boost, lore.
--   * Unknown cards: dark 3D silhouette, "???", zone + rarity hint, and sky-event hint if conditional.
--   * Builds cards once per open, pools ViewportFrames for visible cards only, zero per-frame work.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local CollectionRules = require(Shared.CollectionRules)
local Boosts = require(Shared.Config.Boosts)
local CreatureLook = require(Shared.CreatureLook)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local Rifts = require(Shared.Config.Rifts)
local RiftCollectionView = require(Shared.RiftCollectionView)
local SecretCardView = require(Shared.SecretCardView)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local ModalState = require(Controllers.ModalState)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local CollectionBookController = {}

local CHAPTER_ID = 1
local RIFTS_TAB_ID = "__rifts" -- activeZoneId value while the RIFTS tab is open
local STATION_ID = "CollectionBook"
local POOL_SIZE = 12
local VIEWPORT_MARGIN = 48
local FILL_HEIGHT = 0.8
local FILL_WIDTH = 0.92
local MIN_SCREEN_TEXT = 11 -- minimum on-screen text px when PanelScale < 1 (phone readability)
local MIN_SCREEN_HIT = 44 -- minimum on-screen touch target px (tabs, close button)
local PC_CELL_SIZE = UDim2.fromOffset(206, 266)
local PHONE_CELL_SIZE = UDim2.fromOffset(284, 320)
-- the in-flight pose (CreatureSimClient): tilted 10 deg toward the camera, turned 12 deg toward it
local FLIGHT_POSE = CFrame.Angles(math.rad(10), 0, 0) * CFrame.Angles(0, math.rad(-12), 0)
-- bright, soft light: high ambient, a warm key light from the upper front
local VP_AMBIENT = Color3.fromRGB(228, 231, 240)
local VP_LIGHT = Color3.fromRGB(255, 248, 236)
local VP_LIGHT_DIR = Vector3.new(-0.6, -1.2, -1)

-- Mission Control palette (matches SettingsController / StorageController / HUDController)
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
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
	dark = Color3.fromRGB(16, 20, 32),
	silhouette = Color3.fromRGB(10, 15, 28),
	silhouetteBgTop = Color3.fromRGB(34, 48, 76),
	silhouetteBgBot = Color3.fromRGB(18, 27, 46),
	secretBgTop = Color3.fromRGB(16, 18, 30),
	secretBgBot = Color3.fromRGB(6, 7, 14),
}

local SECRET_BAR_COLORS: { Color3 } = {
	Color3.fromRGB(255, 48, 196),
	Color3.fromRGB(48, 238, 255),
	Color3.fromRGB(255, 76, 212),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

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

type PoolSlot = {
	vp: ViewportFrame,
	cam: Camera,
	model: Model?,
	creatureId: string?,
	isSilhouette: boolean?,
	card: CardWidget?,
}

type GlitchWidgets = {
	layer: Frame,
	stripeA: Frame,
	stripeB: Frame,
	bars: { Frame },
}

type CardWidget = {
	creature: Creatures.Creature,
	zoneId: string,
	zoneName: string,
	caught: boolean,
	frame: Frame,
	cardStroke: UIStroke,
	backdropGrad: UIGradient,
	rarityChip: Frame,
	rarityText: TextLabel,
	rarityChipStroke: UIStroke?,
	viewportSlot: Frame,
	glitch: GlitchWidgets?,
	nameLabel: TextLabel,
	nameBasePos: UDim2,
	caughtBox: Frame,
	caughtCountLabel: TextLabel,
	stageLabel: TextLabel,
	boostPill: Frame,
	loreLabel: TextLabel,
	unknownBox: Frame,
	zoneHintLabel: TextLabel,
	rarityHintLabel: TextLabel,
	condPill: Frame?,
	secretHintLabel: TextLabel?,
	poolSlot: PoolSlot?,
}

type RiftSection = {
	frame: Frame,
	head: Frame,
	bar: Frame,
	nameLabel: TextLabel,
	seenLabel: TextLabel,
	progressLabel: TextLabel,
	lockLabel: TextLabel,
	stroke: UIStroke,
}

type TabWidget = {
	zoneId: string,
	zoneName: string,
	button: TextButton,
	stroke: UIStroke,
	titleLabel: TextLabel,
	countLabel: TextLabel,
}

type TextEntry = {
	label: TextLabel,
	basePx: number,
}

type PanelRefs = {
	header: Frame,
	eyebrowLabel: TextLabel,
	titleLabel: TextLabel,
	progBox: Frame,
	progTrack: Frame,
	closeHit: TextButton,
	closeVisual: Frame,
	divider: Frame,
	tabBar: Frame,
	strip: Frame,
	gridScroll: ScrollingFrame,
	riftScroll: ScrollingFrame,
}

-- Persistent base-button ScreenGui state
local rootGui: ScreenGui? = nil
local rootScale: UIScale? = nil
local rootTrove: any = nil
local lifecycleTrove: any = nil
local bookBtn: TextButton? = nil
local badgeLabel: TextLabel? = nil

-- Open-panel state (all owned by openTrove; cleaned completely on close)
local openTrove: any = nil
local isOpen = false
local activeZoneId: string? = nil
local panelRefs: PanelRefs? = nil
local totalProgressLabel: TextLabel? = nil
local totalFillBar: Frame? = nil
local zoneHeaderLabel: TextLabel? = nil
local zoneHintLabel: TextLabel? = nil
local gridScroll: ScrollingFrame? = nil
local riftScroll: ScrollingFrame? = nil
local riftTab: TabWidget? = nil
local riftSections: { RiftSection } = {}
local tabWidgets: { TabWidget } = {}
local cardsByZone: { [string]: { CardWidget } } = {}
local scaledTexts: { TextEntry } = {}
local gridLayouts: { UIGridLayout } = {}
local pool: { PoolSlot } = {}

-- Shared glitch loop state for visible uncaught Secret cards (stopped on close or when none visible)
local glitchConn: RBXScriptConnection? = nil
local visibleSecretCards: { CardWidget } = {}
local glitchStripePhase = 0
local glitchBarElapsed = 0
local glitchNameElapsed = 0
local glitchNameActive = false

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

local function roundCorner(): Instance
	return make("UICorner", { CornerRadius = UDim.new(0.5, 0) })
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

local function bindUiScale(sg: ScreenGui, trove: any): UIScale
	return PanelLayout.bindScale(sg, trove)
end

local function effectiveScale(): number
	local s = rootScale
	if s and s.Scale > 0 then
		return s.Scale
	end
	return 1
end

local function minText(label: TextLabel, basePx: number, scale: number)
	if scale < 1 then
		local safeScale = math.max(scale, 0.25)
		label.TextSize = math.max(basePx, math.ceil(MIN_SCREEN_TEXT / safeScale))
	else
		label.TextSize = basePx
	end
end

local function trackText(label: TextLabel, basePx: number): TextLabel
	table.insert(scaledTexts, { label = label, basePx = basePx })
	return label
end

-- Crisp geometric open-book icon (no external image asset needed)
local function buildBookIcon(parent: Instance)
	local holder: Frame = make("Frame", {
		Name = "BookIcon",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(36, 28),
		ZIndex = 3,
		Parent = parent,
	})
	-- Left page
	make("Frame", {
		Name = "LeftPage",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(2, 2),
		Size = UDim2.fromOffset(15, 22),
		Rotation = -5,
		ZIndex = 3,
		Parent = holder,
	}, {
		corner(3),
		make("Frame", {
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(3, 4),
			Size = UDim2.fromOffset(9, 2),
			ZIndex = 4,
		}),
		make("Frame", {
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(3, 9),
			Size = UDim2.fromOffset(9, 2),
			ZIndex = 4,
		}),
		make("Frame", {
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(3, 14),
			Size = UDim2.fromOffset(7, 2),
			ZIndex = 4,
		}),
	})
	-- Right page
	make("Frame", {
		Name = "RightPage",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(19, 2),
		Size = UDim2.fromOffset(15, 22),
		Rotation = 5,
		ZIndex = 3,
		Parent = holder,
	}, {
		corner(3),
		make("Frame", {
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(3, 4),
			Size = UDim2.fromOffset(9, 2),
			ZIndex = 4,
		}),
		make("Frame", {
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(3, 9),
			Size = UDim2.fromOffset(9, 2),
			ZIndex = 4,
		}),
		make("Frame", {
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(3, 14),
			Size = UDim2.fromOffset(7, 2),
			ZIndex = 4,
		}),
	})
	-- Center spine
	make("Frame", {
		Name = "Spine",
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(3, 24),
		ZIndex = 5,
		Parent = holder,
	}, { corner(2) })
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function currentCollection(): { [string]: any }?
	local data = DataController.get()
	if data and typeof(data.collection) == "table" then
		return data.collection
	end
	return nil
end

----------------------------------------------------------------------------
-- Pooled 3D creature ViewportFrames (only visible cards render)
----------------------------------------------------------------------------
local function cloneCreatureModel(creature: Creatures.Creature, isSilhouette: boolean): Model?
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
	CreatureLook.apply(m, 1)
	m.Name = creature.id
	for _, d in m:GetDescendants() do
		local strip = d:IsA("LuaSourceContainer")
			or d:IsA("Sound")
			or d:IsA("ParticleEmitter")
			or d:IsA("Light")
			or (isSilhouette and (d:IsA("SurfaceAppearance") or d:IsA("Texture") or d:IsA("Decal")))
		if strip then
			d:Destroy()
		end
	end

	if isSilhouette then
		for _, p in m:GetDescendants() do
			if p:IsA("BasePart") then
				p.Color = C.silhouette
				p.Material = Enum.Material.SmoothPlastic
				p.Reflectance = 0
			end
		end
	elseif tpl.Name == "Placeholder" then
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

local function frameModelInViewport(slot: PoolSlot, creature: Creatures.Creature, isSilhouette: boolean, aspect: number)
	if slot.creatureId == creature.id and slot.isSilhouette == isSilhouette and slot.model then
		return
	end
	if slot.model then
		slot.model:Destroy()
		slot.model = nil
	end
	slot.creatureId = creature.id
	slot.isSilhouette = isSilhouette

	local vp = slot.vp
	if isSilhouette then
		vp.ImageColor3 = C.silhouette
		vp.Ambient = Color3.new(1, 1, 1)
		vp.LightColor = Color3.new(0, 0, 0)
	else
		vp.ImageColor3 = Color3.new(1, 1, 1)
		vp.Ambient = VP_AMBIENT
		vp.LightColor = VP_LIGHT
		vp.LightDirection = VP_LIGHT_DIR
	end

	local m = cloneCreatureModel(creature, isSilhouette)
	if not m then
		return
	end
	-- the same angle as in flight; then frame what the camera (looking down -Z) actually sees
	m:PivotTo(FLIGHT_POSE)
	local box, size = m:GetBoundingBox()
	local corners = {}
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				table.insert(corners, box:PointToWorldSpace(Vector3.new(sx, sy, sz) * size / 2))
			end
		end
	end
	local minV, maxV = corners[1], corners[1]
	for _, c in corners do
		minV = minV:Min(c)
		maxV = maxV:Max(c)
	end
	local seen = maxV - minV
	local tanHalf = math.tan(math.rad(slot.cam.FieldOfView / 2))
	local halfY = math.max(seen.Y / 2, 0.25)
	local halfX = math.max(seen.X / 2, 0.25)
	local safeAspect = math.max(aspect, 0.5)
	-- + half the depth: the near side of the model is closer than its centre
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfX / (FILL_WIDTH * tanHalf * safeAspect)) + seen.Z / 2

	m:PivotTo(CFrame.new(-((minV + maxV) / 2)) * FLIGHT_POSE)
	slot.cam.CFrame = CFrame.lookAt(Vector3.new(0, 0, dist), Vector3.zero)
	m.Parent = vp
	slot.model = m
end

local function createPool(trove: any)
	table.clear(pool)
	for i = 1, POOL_SIZE do
		local vp: ViewportFrame = make("ViewportFrame", {
			Name = "PooledViewport_" .. i,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 4,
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
			isSilhouette = nil,
			card = nil,
		}
		trove:Add(function()
			if slot.model then
				slot.model:Destroy()
				slot.model = nil
			end
			vp:Destroy()
		end)
		table.insert(pool, slot)
	end
end

local function releaseSlot(slot: PoolSlot)
	if slot.card then
		slot.card.poolSlot = nil
		slot.card = nil
	end
	slot.vp.Parent = nil
end

local function findFreeSlot(preferredCreatureId: string, preferredSilhouette: boolean): PoolSlot?
	local fallback: PoolSlot? = nil
	for _, slot in pool do
		if slot.card == nil then
			if slot.creatureId == preferredCreatureId and slot.isSilhouette == preferredSilhouette then
				return slot
			end
			if fallback == nil then
				fallback = slot
			end
		end
	end
	return fallback
end

local function isCardVisibleInScroll(card: CardWidget, scroll: ScrollingFrame): boolean
	if not card.frame.Visible then
		return false
	end
	local scrollSize = scroll.AbsoluteSize
	if scrollSize.Y <= 0 or card.frame.AbsoluteSize.Y <= 0 then
		return false
	end
	local top = scroll.AbsolutePosition.Y - VIEWPORT_MARGIN
	local bottom = scroll.AbsolutePosition.Y + scrollSize.Y + VIEWPORT_MARGIN
	local cTop = card.frame.AbsolutePosition.Y
	local cBottom = cTop + card.frame.AbsoluteSize.Y
	return cBottom >= top and cTop <= bottom
end

----------------------------------------------------------------------------
-- Uncaught Secret card TV-static glitch animation (one shared Heartbeat)
----------------------------------------------------------------------------
local function nextRand(): number
	return math.random()
end

local function setGlitchActiveAttr(active: boolean)
	local gui = rootGui
	if gui and gui.Parent then
		gui:SetAttribute("SecretGlitchActive", active)
	end
end

local function updateGlitchBars(g: GlitchWidgets)
	for idx, bar in g.bars do
		local bf = SecretCardView.barFrame(idx, nextRand)
		bar.Position = UDim2.fromScale(bf.x, bf.y)
		bar.Size = UDim2.fromScale(bf.width, bf.height)
		bar.BackgroundTransparency = bf.transparency
	end
end

local function buildStripeTile(name: string, yScale: number, parent: Instance): Frame
	local tile: Frame = make("Frame", {
		Name = name,
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0, yScale),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 16,
		Parent = parent,
	})
	local rows = {
		{ y = 0.03, h = 0.05, t = 0.87, a = 0.15, b = 0.85 },
		{ y = 0.18, h = 0.08, t = 0.91, a = 0.75, b = 0.2 },
		{ y = 0.35, h = 0.04, t = 0.84, a = 0.25, b = 0.9 },
		{ y = 0.51, h = 0.07, t = 0.9, a = 0.8, b = 0.25 },
		{ y = 0.68, h = 0.05, t = 0.86, a = 0.2, b = 0.8 },
		{ y = 0.84, h = 0.08, t = 0.92, a = 0.7, b = 0.3 },
	}
	for idx, r in rows do
		make("Frame", {
			Name = "Stripe_" .. idx,
			BackgroundColor3 = Color3.fromRGB(190, 206, 232),
			BackgroundTransparency = r.t,
			BorderSizePixel = 0,
			Position = UDim2.fromScale(0, r.y),
			Size = UDim2.fromScale(1, r.h),
			ZIndex = 16,
			Parent = tile,
		}, {
			make("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, r.a),
					NumberSequenceKeypoint.new(0.32, r.b),
					NumberSequenceKeypoint.new(0.68, r.a),
					NumberSequenceKeypoint.new(1, r.b),
				}),
			}),
		})
	end
	return tile
end

local function buildGlitchLayer(parent: Instance): GlitchWidgets
	local layer: Frame = make("Frame", {
		Name = "SecretGlitch",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ClipsDescendants = true,
		Visible = false,
		ZIndex = 16,
		Parent = parent,
	})
	local stripeA = buildStripeTile("StripesA", 0, layer)
	local stripeB = buildStripeTile("StripesB", -1, layer)
	local bars: { Frame } = {}
	for i = 1, SecretCardView.BAR_COUNT do
		local color = SECRET_BAR_COLORS[((i - 1) % #SECRET_BAR_COLORS) + 1]
		local bar: Frame = make("Frame", {
			Name = "GlitchBar_" .. i,
			BackgroundColor3 = color,
			BackgroundTransparency = 0.35,
			BorderSizePixel = 0,
			Position = UDim2.fromScale(0, 0.2 * i),
			Size = UDim2.fromScale(0.75, 0.09),
			ZIndex = 17,
			Parent = layer,
		}, {
			make("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.55),
					NumberSequenceKeypoint.new(0.18, 0),
					NumberSequenceKeypoint.new(0.82, 0),
					NumberSequenceKeypoint.new(1, 0.55),
				}),
			}),
		})
		table.insert(bars, bar)
	end
	local widgets: GlitchWidgets = {
		layer = layer,
		stripeA = stripeA,
		stripeB = stripeB,
		bars = bars,
	}
	updateGlitchBars(widgets)
	return widgets
end

local function resetSecretCardName(card: CardWidget)
	if SecretCardView.isHidden(card.creature, card.caught) then
		card.nameLabel.Text = SecretCardView.BASE_NAME
		card.nameLabel.Position = card.nameBasePos
	end
end

local function stopGlitchLoop()
	if glitchConn then
		glitchConn:Disconnect()
		glitchConn = nil
	end
	if glitchNameActive then
		glitchNameActive = false
		for _, card in visibleSecretCards do
			resetSecretCardName(card)
		end
	end
	table.clear(visibleSecretCards)
	glitchStripePhase = 0
	glitchBarElapsed = 0
	glitchNameElapsed = 0
	setGlitchActiveAttr(false)
end

local function stepSecretGlitch(dt: number)
	if not isOpen or #visibleSecretCards == 0 then
		stopGlitchLoop()
		return
	end

	glitchStripePhase = (glitchStripePhase + dt * SecretCardView.STRIPE_SCROLL_SPEED) % 1
	local yA = glitchStripePhase
	local yB = glitchStripePhase - 1
	for _, card in visibleSecretCards do
		local g = card.glitch
		if g and SecretCardView.isHidden(card.creature, card.caught) then
			g.stripeA.Position = UDim2.fromScale(0, yA)
			g.stripeB.Position = UDim2.fromScale(0, yB)
		end
	end

	glitchBarElapsed += dt
	if glitchBarElapsed >= SecretCardView.BAR_INTERVAL then
		glitchBarElapsed %= SecretCardView.BAR_INTERVAL
		for _, card in visibleSecretCards do
			local g = card.glitch
			if g and SecretCardView.isHidden(card.creature, card.caught) then
				updateGlitchBars(g)
			end
		end
	end

	if glitchNameActive then
		glitchNameActive = false
		for _, card in visibleSecretCards do
			resetSecretCardName(card)
		end
	end
	glitchNameElapsed += dt
	if glitchNameElapsed >= SecretCardView.NAME_INTERVAL then
		glitchNameElapsed %= SecretCardView.NAME_INTERVAL
		glitchNameActive = true
		for _, card in visibleSecretCards do
			if SecretCardView.isHidden(card.creature, card.caught) then
				card.nameLabel.Text = SecretCardView.glitchName(SecretCardView.BASE_NAME, nextRand)
				local dx, dy = SecretCardView.glitchOffset(nextRand)
				local base = card.nameBasePos
				card.nameLabel.Position = UDim2.new(base.X.Scale, base.X.Offset + dx, base.Y.Scale, base.Y.Offset + dy)
			end
		end
	end
end

local function startGlitchLoop()
	if glitchConn or not isOpen or #visibleSecretCards == 0 then
		return
	end
	glitchConn = RunService.Heartbeat:Connect(stepSecretGlitch)
	setGlitchActiveAttr(true)
end

local function syncVisibleViewports()
	if not isOpen then
		return
	end
	local scroll = if activeZoneId == RIFTS_TAB_ID then riftScroll else gridScroll
	if not scroll then
		stopGlitchLoop()
		return
	end

	-- 1. Release slots from cards that are no longer visible (or hidden Secret, or in another zone tab)
	for _, slot in pool do
		local c = slot.card
		if c and (not isCardVisibleInScroll(c, scroll) or SecretCardView.isHidden(c.creature, c.caught)) then
			releaseSlot(slot)
		end
	end

	-- 2. Assign slots to visible cards in the active zone; hidden Secrets skip pooling and join the glitch loop
	local prevVisible = table.clone(visibleSecretCards)
	table.clear(visibleSecretCards)

	local activeCards = if activeZoneId then cardsByZone[activeZoneId] else nil
	if activeCards then
		for _, card in activeCards do
			if isCardVisibleInScroll(card, scroll) then
				if SecretCardView.isHidden(card.creature, card.caught) then
					table.insert(visibleSecretCards, card)
				else
					local wantSilhouette = not card.caught
					local slot = card.poolSlot
					if not slot then
						slot = findFreeSlot(card.creature.id, wantSilhouette)
						if slot then
							slot.card = card
							card.poolSlot = slot
						end
					end
					if slot then
						local sz = card.viewportSlot.AbsoluteSize
						local aspect = if sz.Y > 0 then sz.X / sz.Y else 1.7
						frameModelInViewport(slot, card.creature, wantSilhouette, aspect)
						if slot.vp.Parent ~= card.viewportSlot then
							slot.vp.Parent = card.viewportSlot
						end
					end
				end
			end
		end
	end

	for _, card in prevVisible do
		if table.find(visibleSecretCards, card) == nil then
			resetSecretCardName(card)
		end
	end

	if #visibleSecretCards > 0 then
		startGlitchLoop()
	else
		stopGlitchLoop()
	end
end

----------------------------------------------------------------------------
-- Card & tab rendering (in-place refresh; cards built once per open)
----------------------------------------------------------------------------
local function applyCardState(card: CardWidget, entry: CollectionRules.CollectionEntry?)
	local caught = entry ~= nil
	local hidden = SecretCardView.isHidden(card.creature, caught)
	card.caught = caught
	local rarity = Rarities.get(card.creature.rarity)

	if hidden then
		card.rarityChip.BackgroundColor3 = Color3.new(0, 0, 0)
		card.rarityChip.BackgroundTransparency = 0
		card.rarityText.Text = SecretCardView.CHIP_TEXT
		card.rarityText.TextColor3 = Color3.new(1, 1, 1)
		if card.rarityChipStroke then
			card.rarityChipStroke.Enabled = true
		end
	else
		card.rarityChip.BackgroundColor3 = rarity.color
		card.rarityChip.BackgroundTransparency = 0.08
		card.rarityText.Text = string.upper(rarity.name)
		card.rarityText.TextColor3 = textOn(rarity.color)
		if card.rarityChipStroke then
			card.rarityChipStroke.Enabled = false
		end
	end

	if caught and entry then
		card.cardStroke.Color = rarity.color
		card.cardStroke.Transparency = 0.35
		card.backdropGrad.Color = ColorSequence.new(rarity.color:Lerp(C.panel, 0.56), rarity.color:Lerp(C.panel, 0.86))
		card.nameLabel.Text = card.creature.name
		card.nameLabel.TextColor3 = C.fg
		card.nameLabel.Position = card.nameBasePos
		card.caughtCountLabel.Text = "Caught: " .. tostring(entry.caught)
		card.stageLabel.Text = "Max Stage: " .. tostring(entry.maxStage)
		card.caughtBox.Visible = true
		card.unknownBox.Visible = false
	elseif hidden then
		card.cardStroke.Color = C.disabled
		card.cardStroke.Transparency = 0.3
		card.backdropGrad.Color = ColorSequence.new(C.secretBgTop, C.secretBgBot)
		card.nameLabel.Text = SecretCardView.BASE_NAME
		card.nameLabel.TextColor3 = C.fg
		card.nameLabel.Position = card.nameBasePos
		card.caughtBox.Visible = false
		card.unknownBox.Visible = true
		card.zoneHintLabel.Visible = false
		card.rarityHintLabel.Visible = false
		if card.condPill then
			card.condPill.Visible = false
		end
		if card.secretHintLabel then
			card.secretHintLabel.Visible = true
		end
	else
		card.cardStroke.Color = C.disabled
		card.cardStroke.Transparency = 0.3
		card.backdropGrad.Color = ColorSequence.new(C.silhouetteBgTop, C.silhouetteBgBot)
		card.nameLabel.Text = "???"
		card.nameLabel.TextColor3 = C.muted
		card.nameLabel.Position = card.nameBasePos
		card.caughtBox.Visible = false
		card.unknownBox.Visible = true
		card.zoneHintLabel.Visible = true
		card.rarityHintLabel.Visible = true
		if card.condPill then
			card.condPill.Visible = true
		end
		if card.secretHintLabel then
			card.secretHintLabel.Visible = false
		end
	end

	if hidden then
		local slot = card.poolSlot
		if slot then
			releaseSlot(slot)
		end
		card.viewportSlot.Visible = false
		if card.glitch then
			if not card.glitch.layer.Visible then
				updateGlitchBars(card.glitch)
			end
			card.glitch.layer.Visible = true
		end
	else
		card.viewportSlot.Visible = true
		if card.glitch then
			card.glitch.layer.Visible = false
		end
		-- If this card already owns a pooled viewport, update it immediately (e.g. silhouette -> caught)
		local slot = card.poolSlot
		if slot then
			local sz = card.viewportSlot.AbsoluteSize
			local aspect = if sz.Y > 0 then sz.X / sz.Y else 1.7
			frameModelInViewport(slot, card.creature, not caught, aspect)
		end
	end
end

local function buildCreatureCard(
	parent: Instance,
	creature: Creatures.Creature,
	zoneId: string,
	zoneName: string,
	layoutOrder: number
): CardWidget
	local rarity = Rarities.get(creature.rarity)
	local familyColors: { [string]: Color3 } = Boosts.familyColors :: any
	local boostFamily, boostEffect = CollectionRules.formatBoost(creature.boost)
	local boostColor = familyColors[boostFamily] or C.cyan
	local condHint = CollectionRules.conditionHint(creature.condition)

	local frame: Frame = make("Frame", {
		Name = "Card_" .. creature.id,
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		LayoutOrder = layoutOrder,
		Visible = false,
		ZIndex = 13,
		Parent = parent,
	}, {
		corner(8),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(Color3.fromRGB(20, 32, 56), Color3.fromRGB(11, 18, 32)),
		}),
	})
	local cardStroke = stroke(C.disabled, 0.3, 1.4)
	cardStroke.Parent = frame

	-- Viewport backdrop
	local backdrop: Frame = make("Frame", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 108),
		ClipsDescendants = true,
		ZIndex = 14,
		Parent = frame,
	}, {
		corner(6),
	})
	local backdropGrad: UIGradient = make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(C.silhouetteBgTop, C.silhouetteBgBot),
		Parent = backdrop,
	})

	local viewportSlot: Frame = make("Frame", {
		Name = "ViewportSlot",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 15,
		Parent = backdrop,
	})

	local isSecret = creature.rarity == SecretCardView.RARITY
	local glitch: GlitchWidgets? = if isSecret then buildGlitchLayer(backdrop) else nil

	-- Rarity chip in top-right of backdrop (shown for both caught and unknown as rarity hint)
	local rarityChip: Frame = make("Frame", {
		Name = "RarityChip",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		BackgroundColor3 = rarity.color,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		ZIndex = 18,
		Parent = backdrop,
	}, {
		roundCorner(),
		make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	})
	local rarityChipStroke: UIStroke? = nil
	if isSecret then
		local chipStroke = stroke(Color3.new(1, 1, 1), 0.72, 1)
		chipStroke.Enabled = false
		chipStroke.Parent = rarityChip
		rarityChipStroke = chipStroke
	end
	local rarityText = trackText(
		makeLabel({
			Name = "RarityText",
			Text = string.upper(rarity.name),
			Font = FONT_HEAVY,
			TextSize = 10,
			TextColor3 = textOn(rarity.color),
			TextXAlignment = Enum.TextXAlignment.Center,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			ZIndex = 19,
			Parent = rarityChip,
		}),
		10
	)

	-- Creature name ("???" when unknown)
	local nameLabel = trackText(
		makeLabel({
			Name = "CreatureName",
			Text = "???",
			Font = FONT_HEAVY,
			TextSize = 16,
			TextColor3 = C.muted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(10, 122),
			Size = UDim2.new(1, -20, 0, 22),
			ZIndex = 14,
			Parent = frame,
		}),
		16
	)

	-- Caught details container
	local caughtBox: Frame = make("Frame", {
		Name = "CaughtBox",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 146),
		Size = UDim2.new(1, -20, 1, -154),
		Visible = false,
		ZIndex = 14,
		Parent = frame,
	})
	local caughtCountLabel = trackText(
		makeLabel({
			Name = "TimesCaught",
			Text = "Caught: 0",
			Font = FONT,
			TextSize = 12,
			TextColor3 = C.cyan,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.new(0.5, 0, 0, 18),
			ZIndex = 14,
			Parent = caughtBox,
		}),
		12
	)
	local stageLabel = trackText(
		makeLabel({
			Name = "MaxStage",
			Text = "Max Stage: 1",
			Font = FONT,
			TextSize = 12,
			TextColor3 = C.amber,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromScale(0.5, 0),
			Size = UDim2.new(0.5, 0, 0, 18),
			ZIndex = 14,
			Parent = caughtBox,
		}),
		12
	)

	-- Boost pill (family + "+3% income" style)
	local boostPill: Frame = make("Frame", {
		Name = "BoostPill",
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 0, 24),
		ZIndex = 14,
		Parent = caughtBox,
	}, {
		corner(5),
		stroke(boostColor, 0.55, 1),
	})
	make("Frame", {
		Name = "Dot",
		BackgroundColor3 = boostColor,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 7, 0.5, 0),
		Size = UDim2.fromOffset(7, 7),
		ZIndex = 15,
		Parent = boostPill,
	}, { roundCorner() })
	trackText(
		makeLabel({
			Name = "BoostText",
			Text = string.format("%s · %s", boostFamily, boostEffect),
			Font = FONT,
			TextSize = 11,
			TextColor3 = boostColor,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(19, 0),
			Size = UDim2.new(1, -24, 1, 0),
			ZIndex = 15,
			Parent = boostPill,
		}),
		11
	)

	-- Lore line
	local loreLabel = trackText(
		makeLabel({
			Name = "Lore",
			Text = creature.lore,
			Font = FONT_BODY,
			TextSize = 11,
			TextColor3 = C.muted,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(0, 52),
			Size = UDim2.new(1, 0, 1, -52),
			ZIndex = 14,
			Parent = caughtBox,
		}),
		11
	)

	-- Unknown details container (zone + rarity hint only, plus sky-event hint if conditional)
	local unknownBox: Frame = make("Frame", {
		Name = "UnknownBox",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(10, 146),
		Size = UDim2.new(1, -20, 1, -154),
		Visible = true,
		ZIndex = 14,
		Parent = frame,
	})
	local zoneHintLbl = trackText(
		makeLabel({
			Name = "ZoneHint",
			Text = "Zone: " .. zoneName,
			Font = FONT_BODY,
			TextSize = 12,
			TextColor3 = C.muted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(0, 2),
			Size = UDim2.new(1, 0, 0, 18),
			ZIndex = 14,
			Parent = unknownBox,
		}),
		12
	)
	local rarityHintLbl = trackText(
		makeLabel({
			Name = "RarityHint",
			Text = "Rarity: " .. rarity.name,
			Font = FONT,
			TextSize = 12,
			TextColor3 = RarityText.color(rarity),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(0, 22),
			Size = UDim2.new(1, 0, 0, 18),
			ZIndex = 14,
			Parent = unknownBox,
		}),
		12
	)

	local condPill: Frame? = nil
	if condHint then
		local pill: Frame = make("Frame", {
			Name = "ConditionHint",
			BackgroundColor3 = Color3.fromRGB(48, 34, 16),
			BackgroundTransparency = 0.15,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(0, 48),
			Size = UDim2.new(1, 0, 0, 38),
			ZIndex = 14,
			Parent = unknownBox,
		}, {
			corner(6),
			stroke(C.amber, 0.35, 1),
		})
		trackText(
			makeLabel({
				Name = "Text",
				Text = condHint,
				Font = FONT,
				TextSize = 11,
				TextColor3 = C.amber,
				TextWrapped = true,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Center,
				Position = UDim2.fromOffset(6, 2),
				Size = UDim2.new(1, -12, 1, -4),
				ZIndex = 15,
				Parent = pill,
			}),
			11
		)
		condPill = pill
	end

	local secretHintLabel: TextLabel? = nil
	if isSecret then
		secretHintLabel = trackText(
			makeLabel({
				Name = "SecretHint",
				Text = SecretCardView.HINT_TEXT,
				Font = FONT_BODY,
				TextSize = 12,
				TextColor3 = C.muted,
				TextWrapped = true,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(0, 4),
				Size = UDim2.new(1, 0, 1, -4),
				Visible = false,
				ZIndex = 14,
				Parent = unknownBox,
			}),
			12
		)
	end

	return {
		creature = creature,
		zoneId = zoneId,
		zoneName = zoneName,
		caught = false,
		frame = frame,
		cardStroke = cardStroke,
		backdropGrad = backdropGrad,
		rarityChip = rarityChip,
		rarityText = rarityText,
		rarityChipStroke = rarityChipStroke,
		viewportSlot = viewportSlot,
		glitch = glitch,
		nameLabel = nameLabel,
		nameBasePos = UDim2.fromOffset(10, 122),
		caughtBox = caughtBox,
		caughtCountLabel = caughtCountLabel,
		stageLabel = stageLabel,
		boostPill = boostPill,
		loreLabel = loreLabel,
		unknownBox = unknownBox,
		zoneHintLabel = zoneHintLbl,
		rarityHintLabel = rarityHintLbl,
		condPill = condPill,
		secretHintLabel = secretHintLabel,
		poolSlot = nil,
	}
end

local function updateButtonBadge()
	local lbl = badgeLabel
	if not lbl then
		return
	end
	local summary = CollectionRules.chapterSummary(CHAPTER_ID, currentCollection())
	lbl.Text = string.format("%d/%d", summary.caught, summary.total)
end

local function refreshOpenPanel()
	if not isOpen then
		return
	end
	local collection = currentCollection()
	local summary = CollectionRules.chapterSummary(CHAPTER_ID, collection)

	if totalProgressLabel then
		totalProgressLabel.Text = string.format("%d / %d caught", summary.caught, summary.total)
	end
	if totalFillBar then
		local frac = if summary.total > 0 then math.clamp(summary.caught / summary.total, 0, 1) else 0
		totalFillBar.Size = UDim2.fromScale(frac, 1)
		totalFillBar.BackgroundColor3 = if summary.caught >= summary.total and summary.total > 0
			then C.success
			else C.cyan
	end

	local activeZoneSummary: CollectionRules.ZoneSummary? = nil
	for idx, zs in summary.zones do
		local tab = tabWidgets[idx]
		local isSelected = zs.zone.id == activeZoneId
		if isSelected then
			activeZoneSummary = zs
		end
		if tab then
			tab.countLabel.Text = string.format("%d / %d", zs.caught, zs.total)
			tab.button.BackgroundColor3 = if isSelected then Color3.fromRGB(22, 42, 70) else C.inset
			tab.stroke.Color = if isSelected then C.cyan else C.disabled
			tab.stroke.Transparency = if isSelected then 0.1 else 0.45
			tab.titleLabel.TextColor3 = if isSelected then C.fg else C.muted
			tab.countLabel.TextColor3 = if zs.caught >= zs.total and zs.total > 0
				then C.success
				elseif isSelected then C.cyan
				else C.muted
		end

		local cards = cardsByZone[zs.zone.id]
		if cards then
			for _, card in cards do
				card.frame.Visible = isSelected
				applyCardState(card, CollectionRules.entryOf(collection, card.creature.id))
			end
		end
	end

	if activeZoneSummary then
		if zoneHeaderLabel then
			zoneHeaderLabel.Text = string.format(
				"%s · %d / %d caught",
				activeZoneSummary.zone.name,
				activeZoneSummary.caught,
				activeZoneSummary.total
			)
		end
		if zoneHintLabel then
			if activeZoneSummary.caught >= activeZoneSummary.total and activeZoneSummary.total > 0 then
				zoneHintLabel.Text = "Zone complete!"
				zoneHintLabel.TextColor3 = C.success
			else
				zoneHintLabel.Text = "Explore this layer to uncover silhouettes"
				zoneHintLabel.TextColor3 = C.muted
			end
		end
	end

	local riftsActive = activeZoneId == RIFTS_TAB_ID
	if gridScroll then
		gridScroll.Visible = not riftsActive
	end
	if riftScroll then
		riftScroll.Visible = riftsActive
	end

	-- RIFTS tab: pages from the shared view module; "caught" is the same test as the zone cards
	local owned: { [string]: boolean } = {}
	for id in Creatures.byId do
		owned[id] = CollectionRules.entryOf(collection, id) ~= nil
	end
	local data = DataController.get()
	local riftsData = if data and typeof(data.rifts) == "table" then data.rifts else nil
	local pages = RiftCollectionView.pages(
		Rifts.list,
		Creatures.byId,
		owned,
		if riftsData and typeof(riftsData.seen) == "table" then riftsData.seen else nil
	)
	local riftSummary = RiftCollectionView.summary(pages)
	local enteredText = string.match(riftSummary, "(%d+ / %d+) entered") or "0 / 0"

	local rt = riftTab
	if rt then
		rt.countLabel.Text = enteredText .. " entered"
		rt.button.BackgroundColor3 = if riftsActive then Color3.fromRGB(22, 42, 70) else C.inset
		rt.stroke.Color = if riftsActive then C.cyan else C.disabled
		rt.stroke.Transparency = if riftsActive then 0.1 else 0.45
		rt.titleLabel.TextColor3 = if riftsActive then C.fg else C.muted
		rt.countLabel.TextColor3 = if riftsActive then C.cyan else C.muted
	end
	for idx, page in pages do
		local sec = riftSections[idx]
		if sec then
			local rarity = Rarities.get(page.rarity)
			local barColor = if rarity.color.R * 0.299 + rarity.color.G * 0.587 + rarity.color.B * 0.114 < 0.2
				then (rarity.color2 or C.fg)
				else rarity.color
			sec.bar.BackgroundColor3 = barColor
			sec.stroke.Color = barColor
			sec.stroke.Transparency = if page.locked then 0.8 else 0.45
			sec.nameLabel.Text = page.name
			sec.nameLabel.TextColor3 = if page.locked then C.muted else C.fg
			sec.seenLabel.Text = page.seenText
			sec.progressLabel.Text = page.progressText
			sec.progressLabel.TextColor3 = if page.total > 0 and page.caught >= page.total then C.success else C.cyan
			sec.lockLabel.Visible = page.locked
			sec.bar.BackgroundTransparency = if page.locked then 0.65 else 0
			local cards = cardsByZone[RIFTS_TAB_ID]
			if cards then
				for _, card in cards do
					if card.zoneId == page.id then
						card.frame.Visible = riftsActive
						applyCardState(card, CollectionRules.entryOf(collection, card.creature.id))
					end
				end
			end
		end
	end
	if riftsActive then
		if zoneHeaderLabel then
			zoneHeaderLabel.Text = riftSummary
		end
		if zoneHintLabel then
			zoneHintLabel.Text = "Rolled Rifts only. A forced Rift is not counted."
			zoneHintLabel.TextColor3 = C.muted
		end
	end

	task.defer(syncVisibleViewports)
end

local function selectZone(zoneId: string)
	if activeZoneId == zoneId then
		return
	end
	activeZoneId = zoneId
	if gridScroll then
		gridScroll.CanvasPosition = Vector2.zero
	end
	if riftScroll then
		riftScroll.CanvasPosition = Vector2.zero
	end
	refreshOpenPanel()
end

----------------------------------------------------------------------------
-- Responsive text & touch-target sizing (phone readability; PC unchanged)
----------------------------------------------------------------------------
local function applyCardLayout(card: CardWidget, compact: boolean, minPx: number)
	if not compact then
		card.rarityChip.Size = UDim2.fromOffset(0, 20)
		card.nameBasePos = UDim2.fromOffset(10, 122)
		card.nameLabel.Position = card.nameBasePos
		card.nameLabel.Size = UDim2.new(1, -20, 0, 22)
		card.caughtBox.Position = UDim2.fromOffset(10, 146)
		card.caughtBox.Size = UDim2.new(1, -20, 1, -154)
		card.caughtCountLabel.Position = UDim2.fromOffset(0, 0)
		card.caughtCountLabel.Size = UDim2.new(0.5, 0, 0, 18)
		card.stageLabel.Position = UDim2.fromScale(0.5, 0)
		card.stageLabel.Size = UDim2.new(0.5, 0, 0, 18)
		card.boostPill.Position = UDim2.fromOffset(0, 22)
		card.boostPill.Size = UDim2.new(1, 0, 0, 24)
		card.loreLabel.Position = UDim2.fromOffset(0, 52)
		card.loreLabel.Size = UDim2.new(1, 0, 1, -52)
		card.unknownBox.Position = UDim2.fromOffset(10, 146)
		card.unknownBox.Size = UDim2.new(1, -20, 1, -154)
		card.zoneHintLabel.Position = UDim2.fromOffset(0, 2)
		card.zoneHintLabel.Size = UDim2.new(1, 0, 0, 18)
		card.rarityHintLabel.Position = UDim2.fromOffset(0, 22)
		card.rarityHintLabel.Size = UDim2.new(1, 0, 0, 18)
		if card.condPill then
			card.condPill.Position = UDim2.fromOffset(0, 48)
			card.condPill.Size = UDim2.new(1, 0, 0, 38)
		end
		return
	end

	local lineH = math.max(18, minPx + 5)
	local nameH = math.max(22, math.max(16, minPx) + 7)
	local boxTop = 120 + nameH + 4
	local boostY = lineH + 6
	local boostH = math.max(24, minPx + 11)
	local loreY = boostY + boostH + 6

	card.rarityChip.Size = UDim2.fromOffset(0, math.max(20, minPx + 8))
	card.nameBasePos = UDim2.fromOffset(10, 120)
	card.nameLabel.Position = card.nameBasePos
	card.nameLabel.Size = UDim2.new(1, -20, 0, nameH)

	card.caughtBox.Position = UDim2.fromOffset(10, boxTop)
	card.caughtBox.Size = UDim2.new(1, -20, 1, -(boxTop + 8))
	card.caughtCountLabel.Position = UDim2.fromOffset(0, 0)
	card.caughtCountLabel.Size = UDim2.new(0.5, -2, 0, lineH)
	card.stageLabel.Position = UDim2.new(0.5, 2, 0, 0)
	card.stageLabel.Size = UDim2.new(0.5, -2, 0, lineH)
	card.boostPill.Position = UDim2.fromOffset(0, boostY)
	card.boostPill.Size = UDim2.new(1, 0, 0, boostH)
	card.loreLabel.Position = UDim2.fromOffset(0, loreY)
	card.loreLabel.Size = UDim2.new(1, 0, 1, -loreY)

	card.unknownBox.Position = UDim2.fromOffset(10, boxTop)
	card.unknownBox.Size = UDim2.new(1, -20, 1, -(boxTop + 8))
	card.zoneHintLabel.Position = UDim2.fromOffset(0, 2)
	card.zoneHintLabel.Size = UDim2.new(1, 0, 0, lineH)
	card.rarityHintLabel.Position = UDim2.fromOffset(0, lineH + 6)
	card.rarityHintLabel.Size = UDim2.new(1, 0, 0, lineH)
	if card.condPill then
		card.condPill.Position = UDim2.fromOffset(0, lineH * 2 + 14)
		card.condPill.Size = UDim2.new(1, 0, 0, math.max(38, lineH * 2 + 10))
	end
end

local function applyTabLayout(tab: TabWidget, compact: boolean, tabH: number, tabLineH: number)
	if not compact then
		tab.titleLabel.Position = UDim2.fromOffset(6, 7)
		tab.titleLabel.Size = UDim2.new(1, -12, 0, 18)
		tab.countLabel.Position = UDim2.fromOffset(6, 28)
		tab.countLabel.Size = UDim2.new(1, -12, 0, 16)
		return
	end
	local topPad = math.max(4, math.floor((tabH - (tabLineH * 2 + 4)) / 2))
	tab.titleLabel.Position = UDim2.fromOffset(6, topPad)
	tab.titleLabel.Size = UDim2.new(1, -12, 0, tabLineH)
	tab.countLabel.Position = UDim2.fromOffset(6, topPad + tabLineH + 4)
	tab.countLabel.Size = UDim2.new(1, -12, 0, tabLineH)
end

local function applyRiftSectionLayout(sec: RiftSection, compact: boolean, minPx: number)
	if not compact then
		sec.head.Size = UDim2.new(1, 0, 0, 56)
		sec.nameLabel.Position = UDim2.fromOffset(22, 6)
		sec.nameLabel.Size = UDim2.new(0.55, -22, 0, 22)
		sec.seenLabel.Position = UDim2.fromOffset(22, 30)
		sec.seenLabel.Size = UDim2.new(0.55, -22, 0, 18)
		sec.progressLabel.Position = UDim2.fromScale(0.55, 0)
		sec.progressLabel.Size = UDim2.new(0.45, -12, 0, 28)
		sec.lockLabel.Position = UDim2.new(0.55, 0, 0, 30)
		sec.lockLabel.Size = UDim2.new(0.45, -12, 0, 18)
		return
	end
	local rowH = math.max(22, minPx + 5)
	local headH = math.max(56, rowH * 2 + 20)
	sec.head.Size = UDim2.new(1, 0, 0, headH)
	sec.nameLabel.Position = UDim2.fromOffset(22, 6)
	sec.nameLabel.Size = UDim2.new(0.55, -28, 0, rowH + 2)
	sec.seenLabel.Position = UDim2.fromOffset(22, rowH + 12)
	sec.seenLabel.Size = UDim2.new(0.55, -28, 0, rowH)
	sec.progressLabel.Position = UDim2.new(0.55, 0, 0, 6)
	sec.progressLabel.Size = UDim2.new(0.45, -12, 0, rowH + 2)
	sec.lockLabel.Position = UDim2.new(0.55, 0, 0, rowH + 12)
	sec.lockLabel.Size = UDim2.new(0.45, -12, 0, rowH)
end

local function applyResponsiveLayout()
	if not isOpen then
		return
	end
	local refs = panelRefs
	if not refs then
		return
	end

	local scale = effectiveScale()
	local compact = scale < 1
	local safeScale = math.max(scale, 0.25)
	local minPx = if compact then math.ceil(MIN_SCREEN_TEXT / safeScale) else 0
	local minHit = if compact then math.ceil(MIN_SCREEN_HIT / safeScale) else 0

	for _, entry in scaledTexts do
		minText(entry.label, entry.basePx, scale)
	end

	local tabH = 52
	local tabLineH = 18
	if not compact then
		refs.header.Position = UDim2.fromOffset(18, 10)
		refs.header.Size = UDim2.new(1, -36, 0, 64)
		refs.eyebrowLabel.Position = UDim2.fromOffset(0, 4)
		refs.eyebrowLabel.Size = UDim2.new(0.5, 0, 0, 16)
		refs.titleLabel.Position = UDim2.fromOffset(0, 22)
		refs.titleLabel.Size = UDim2.new(0.5, 0, 0, 28)
		refs.progBox.Position = UDim2.new(1, -116, 0.5, 0)
		refs.progBox.Size = UDim2.fromOffset(186, 44)
		if totalProgressLabel then
			totalProgressLabel.Position = UDim2.fromOffset(8, 5)
			totalProgressLabel.Size = UDim2.new(1, -16, 0, 18)
		end
		refs.progTrack.Position = UDim2.fromOffset(10, 28)
		refs.closeHit.Size = UDim2.fromOffset(104, 68)
		refs.closeVisual.Size = UDim2.fromOffset(100, 44)
		refs.divider.Position = UDim2.fromOffset(18, 76)
		refs.tabBar.Position = UDim2.fromOffset(18, 84)
		refs.tabBar.Size = UDim2.new(1, -36, 0, 52)
		refs.strip.Position = UDim2.fromOffset(20, 142)
		refs.strip.Size = UDim2.new(1, -40, 0, 22)
		refs.gridScroll.Position = UDim2.fromOffset(18, 168)
		refs.gridScroll.Size = UDim2.new(1, -36, 1, -184)
		refs.riftScroll.Position = UDim2.fromOffset(18, 168)
		refs.riftScroll.Size = UDim2.new(1, -36, 1, -184)
	else
		local closeW = math.max(104, minHit)
		local closeH = math.max(68, minHit)
		local eyebrowH = math.max(16, minPx + 4)
		local titleH = math.max(28, math.max(23, minPx) + 5)
		local headerH = math.max(64, closeH, eyebrowH + titleH + 14)
		local headerY = 8
		local progH = math.max(44, minPx + 32)

		refs.header.Position = UDim2.fromOffset(18, headerY)
		refs.header.Size = UDim2.new(1, -36, 0, headerH)
		refs.eyebrowLabel.Position = UDim2.fromOffset(0, 4)
		refs.eyebrowLabel.Size = UDim2.new(1, -(closeW + 210), 0, eyebrowH)
		refs.titleLabel.Position = UDim2.fromOffset(0, 6 + eyebrowH)
		refs.titleLabel.Size = UDim2.new(1, -(closeW + 210), 0, titleH)
		refs.progBox.Position = UDim2.new(1, -(closeW + 12), 0.5, 0)
		refs.progBox.Size = UDim2.fromOffset(186, progH)
		if totalProgressLabel then
			totalProgressLabel.Position = UDim2.fromOffset(8, 4)
			totalProgressLabel.Size = UDim2.new(1, -16, 0, minPx + 5)
		end
		refs.progTrack.Position = UDim2.fromOffset(10, minPx + 15)
		refs.closeHit.Size = UDim2.fromOffset(closeW, closeH)
		refs.closeVisual.Size = UDim2.fromOffset(math.max(100, closeW - 4), math.max(44, math.min(closeH - 12, 54)))

		local dividerY = headerY + headerH + 2
		refs.divider.Position = UDim2.fromOffset(18, dividerY)

		local tabY = dividerY + 7
		tabLineH = math.max(18, minPx + 4)
		tabH = math.max(52, minHit, tabLineH * 2 + 18)
		refs.tabBar.Position = UDim2.fromOffset(18, tabY)
		refs.tabBar.Size = UDim2.new(1, -36, 0, tabH)

		local stripY = tabY + tabH + 6
		local stripH = math.max(22, minPx + 7)
		refs.strip.Position = UDim2.fromOffset(20, stripY)
		refs.strip.Size = UDim2.new(1, -40, 0, stripH)

		local scrollY = stripY + stripH + 5
		refs.gridScroll.Position = UDim2.fromOffset(18, scrollY)
		refs.gridScroll.Size = UDim2.new(1, -36, 1, -(scrollY + 12))
		refs.riftScroll.Position = UDim2.fromOffset(18, scrollY)
		refs.riftScroll.Size = UDim2.new(1, -36, 1, -(scrollY + 12))
	end

	for _, tab in tabWidgets do
		applyTabLayout(tab, compact, tabH, tabLineH)
	end
	if riftTab then
		applyTabLayout(riftTab, compact, tabH, tabLineH)
	end

	local cellSize = if compact then PHONE_CELL_SIZE else PC_CELL_SIZE
	for _, grid in gridLayouts do
		grid.CellSize = cellSize
	end

	for _, list in cardsByZone do
		for _, card in list do
			applyCardLayout(card, compact, minPx)
		end
	end
	for _, sec in riftSections do
		applyRiftSectionLayout(sec, compact, minPx)
	end

	task.defer(syncVisibleViewports)
end

----------------------------------------------------------------------------
-- Open / Close modal panel (builds cards once per open; cleans all on close)
----------------------------------------------------------------------------
local function close()
	if not isOpen then
		return
	end
	isOpen = false
	if openTrove then
		openTrove:Clean()
		openTrove = nil
	end
	panelRefs = nil
	totalProgressLabel = nil
	totalFillBar = nil
	zoneHeaderLabel = nil
	zoneHintLabel = nil
	gridScroll = nil
	riftScroll = nil
	riftTab = nil
	table.clear(riftSections)
	table.clear(tabWidgets)
	table.clear(cardsByZone)
	table.clear(scaledTexts)
	table.clear(gridLayouts)
	table.clear(pool)
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function open()
	if isOpen or not isAtBase() then
		return
	end
	local gui = rootGui
	if not gui or not gui.Parent then
		return
	end

	isOpen = true
	table.clear(scaledTexts)
	table.clear(gridLayouts)
	local trove = Trove.new()
	openTrove = trove
	trove:Add(stopGlitchLoop)

	local summary = CollectionRules.chapterSummary(CHAPTER_ID, currentCollection())
	if not activeZoneId and summary.zones[1] then
		activeZoneId = summary.zones[1].zone.id
	end

	-- Modal overlay
	local overlay: Frame = make("Frame", {
		Name = "BookOverlay",
		BackgroundColor3 = Color3.fromRGB(6, 10, 20),
		BackgroundTransparency = 0.42,
		BorderSizePixel = 0,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 10,
		Parent = gui,
	})
	trove:Add(overlay)

	make("TextButton", {
		Name = "Backdrop",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 10,
		Parent = overlay,
	})
	PanelClose.bind(trove, close)

	-- Responsive Mission Control card
	local card: Frame = make("Frame", {
		Name = "BookPanel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.88),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.05,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 11,
		Parent = overlay,
	}, {
		make("UISizeConstraint", {
			MaxSize = Vector2.new(940, 600),
			MinSize = Vector2.new(360, 320),
		}),
		corner(10),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.42, 1.5),
	})
	PanelLayout.fit(card, Vector2.new(360, 320), Vector2.new(940, 600)) -- always inside the safe area (phone test K3)
	addTopSheen(card, C.cyan, 12)
	addCornerTicks(card, C.cyan, 12)

	local cardScale: UIScale = make("UIScale", { Scale = 0.92, Parent = card })
	local popTween = TweenService:Create(cardScale, POP, { Scale = 1 })
	trove:Add(function()
		popTween:Cancel()
		popTween:Destroy()
	end)
	popTween:Play()

	-- Header
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 10),
		Size = UDim2.new(1, -36, 0, 64),
		ZIndex = 12,
		Parent = card,
	})
	local eyebrowLabel = trackText(
		makeLabel({
			Name = "Eyebrow",
			Text = string.upper(string.format("CHAPTER %d · %s", summary.chapter.id, summary.chapter.name)),
			Font = FONT,
			TextSize = 12,
			TextColor3 = C.cyan,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(0, 4),
			Size = UDim2.new(0.5, 0, 0, 16),
			ZIndex = 12,
			Parent = header,
		}),
		12
	)
	local titleLabel = trackText(
		makeLabel({
			Name = "Title",
			Text = "COLLECTION BOOK",
			Font = FONT_HEAVY,
			TextSize = 23,
			TextColor3 = C.fg,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(0, 22),
			Size = UDim2.new(0.5, 0, 0, 28),
			ZIndex = 12,
			Parent = header,
		}),
		23
	)

	-- Total progress box (left of Close button)
	local progBox: Frame = make("Frame", {
		Name = "TotalProgress",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -116, 0.5, 0),
		Size = UDim2.fromOffset(186, 44),
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		ZIndex = 12,
		Parent = header,
	}, {
		corner(7),
		stroke(C.cyan, 0.65, 1),
	})
	totalProgressLabel = trackText(
		makeLabel({
			Name = "Count",
			Text = "0 / 0 caught",
			Font = FONT_HEAVY,
			TextSize = 14,
			TextColor3 = C.fg,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(8, 5),
			Size = UDim2.new(1, -16, 0, 18),
			ZIndex = 13,
			Parent = progBox,
		}),
		14
	)
	local progTrack: Frame = make("Frame", {
		Name = "Track",
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(10, 28),
		Size = UDim2.new(1, -20, 0, 8),
		ZIndex = 13,
		Parent = progBox,
	}, { corner(4) })
	totalFillBar = make("Frame", {
		Name = "Fill",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 14,
		Parent = progTrack,
	}, { corner(4) })

	-- Close button: 68px tall hit target (>= 44px on phone at 0.65 UIScale) wrapping a crisp pill
	local closeHit: TextButton = make("TextButton", {
		Name = "Close",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(104, 68),
		ZIndex = 13,
		Parent = header,
	})
	local closeVisual: Frame = make("Frame", {
		Name = "Pill",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(100, 44),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		ZIndex = 13,
		Parent = closeHit,
	}, {
		corner(8),
		stroke(Color3.fromRGB(165, 238, 255), 0.3, 1.5),
	})
	trackText(
		makeLabel({
			Text = "CLOSE",
			Font = FONT_HEAVY,
			TextSize = 15,
			TextColor3 = C.cyanDark,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 14,
			Parent = closeVisual,
		}),
		15
	)
	trove:Connect(closeHit.Activated, close)

	-- Divider
	local divider: Frame = make("Frame", {
		Name = "Divider",
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.78,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(18, 76),
		Size = UDim2.new(1, -36, 0, 1),
		ZIndex = 12,
		Parent = card,
	})

	-- Zone tabs
	local tabBar: Frame = make("Frame", {
		Name = "ZoneTabs",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 84),
		Size = UDim2.new(1, -36, 0, 52),
		ZIndex = 12,
		Parent = card,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Left,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	table.clear(tabWidgets)
	local zoneCount = math.max(1, #summary.zones) + 1 -- + the RIFTS tab
	local gapTotal = 8 * (zoneCount - 1)
	for idx, zs in summary.zones do
		local tabBtn: TextButton = make("TextButton", {
			Name = "Tab_" .. zs.zone.id,
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = C.inset,
			BackgroundTransparency = 0.08,
			BorderSizePixel = 0,
			Size = UDim2.new(1 / zoneCount, -gapTotal / zoneCount, 1, 0),
			LayoutOrder = idx,
			ZIndex = 12,
			Parent = tabBar,
		}, { corner(8) })
		local tabStroke = stroke(C.disabled, 0.45, 1.4)
		tabStroke.Parent = tabBtn

		local titleLbl = trackText(
			makeLabel({
				Name = "ZoneName",
				Text = zs.zone.name,
				Font = FONT_HEAVY,
				TextSize = 14,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(6, 7),
				Size = UDim2.new(1, -12, 0, 18),
				ZIndex = 13,
				Parent = tabBtn,
			}),
			14
		)
		local countLbl = trackText(
			makeLabel({
				Name = "ZoneCount",
				Text = string.format("%d / %d", zs.caught, zs.total),
				Font = FONT,
				TextSize = 12,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(6, 28),
				Size = UDim2.new(1, -12, 0, 16),
				ZIndex = 13,
				Parent = tabBtn,
			}),
			12
		)

		local targetZoneId = zs.zone.id
		trove:Connect(tabBtn.Activated, function()
			selectZone(targetZoneId)
		end)

		table.insert(tabWidgets, {
			zoneId = zs.zone.id,
			zoneName = zs.zone.name,
			button = tabBtn,
			stroke = tabStroke,
			titleLabel = titleLbl,
			countLabel = countLbl,
		})
	end

	-- RIFTS tab (after the zone tabs)
	do
		local tabBtn: TextButton = make("TextButton", {
			Name = "Tab_Rifts",
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = C.inset,
			BackgroundTransparency = 0.08,
			BorderSizePixel = 0,
			Size = UDim2.new(1 / zoneCount, -gapTotal / zoneCount, 1, 0),
			LayoutOrder = #summary.zones + 1,
			ZIndex = 12,
			Parent = tabBar,
		}, { corner(8) })
		local tabStroke = stroke(C.disabled, 0.45, 1.4)
		tabStroke.Parent = tabBtn
		local titleLbl = trackText(
			makeLabel({
				Name = "ZoneName",
				Text = "Rifts",
				Font = FONT_HEAVY,
				TextSize = 14,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(6, 7),
				Size = UDim2.new(1, -12, 0, 18),
				ZIndex = 13,
				Parent = tabBtn,
			}),
			14
		)
		local countLbl = trackText(
			makeLabel({
				Name = "ZoneCount",
				Text = "0 / 0 entered",
				Font = FONT,
				TextSize = 12,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(6, 28),
				Size = UDim2.new(1, -12, 0, 16),
				ZIndex = 13,
				Parent = tabBtn,
			}),
			12
		)
		trove:Connect(tabBtn.Activated, function()
			selectZone(RIFTS_TAB_ID)
		end)
		riftTab = {
			zoneId = RIFTS_TAB_ID,
			zoneName = "Rifts",
			button = tabBtn,
			stroke = tabStroke,
			titleLabel = titleLbl,
			countLabel = countLbl,
		}
	end

	-- Zone progress strip
	local strip: Frame = make("Frame", {
		Name = "ZoneStrip",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 142),
		Size = UDim2.new(1, -40, 0, 22),
		ZIndex = 12,
		Parent = card,
	})
	zoneHeaderLabel = trackText(
		makeLabel({
			Name = "ZoneProgress",
			Text = "",
			Font = FONT_HEAVY,
			TextSize = 14,
			TextColor3 = C.fg,
			Size = UDim2.new(0.5, -6, 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 12,
			Parent = strip,
		}),
		14
	)
	zoneHintLabel = trackText(
		makeLabel({
			Name = "ZoneHint",
			Text = "",
			Font = FONT_BODY,
			TextSize = 12,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Right,
			Position = UDim2.new(0.5, 6, 0, 0),
			Size = UDim2.new(0.5, -6, 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 12,
			Parent = strip,
		}),
		12
	)

	-- Scrollable creature grid
	local mainGridLayout: UIGridLayout = make("UIGridLayout", {
		CellSize = PC_CELL_SIZE,
		CellPadding = UDim2.fromOffset(12, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
	})
	table.insert(gridLayouts, mainGridLayout)
	local scroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "CreatureGrid",
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(18, 168),
		Size = UDim2.new(1, -36, 1, -184),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ClipsDescendants = true,
		ZIndex = 12,
		Parent = card,
	}, {
		corner(8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 14),
		}),
		mainGridLayout,
	})
	gridScroll = scroll

	-- Build cards once per open & create pooled viewports
	createPool(trove)
	table.clear(cardsByZone)
	for _, zs in summary.zones do
		local list: { CardWidget } = {}
		for order, creature in zs.creatures do
			table.insert(list, buildCreatureCard(scroll, creature, zs.zone.id, zs.zone.name, order))
		end
		cardsByZone[zs.zone.id] = list
	end

	-- RIFTS page: one section per rift (header + that rift's cards), same scroll look as the zones
	local rScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "RiftGrid",
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(18, 168),
		Size = UDim2.new(1, -36, 1, -184),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ClipsDescendants = true,
		Visible = false,
		ZIndex = 12,
		Parent = card,
	}, {
		corner(8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 14),
		}),
		make("UIListLayout", {
			Padding = UDim.new(0, 14),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
		}),
	})
	riftScroll = rScroll
	table.clear(riftSections)
	local riftCards: { CardWidget } = {}
	for idx, tier in Rifts.list do
		local rarity = Rarities.get(tier.rarity)
		local section: Frame = make("Frame", {
			Name = "Rift_" .. tier.id,
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.fromScale(1, 0),
			LayoutOrder = idx,
			ZIndex = 13,
			Parent = rScroll,
		}, {
			make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
		})
		local head: Frame = make("Frame", {
			Name = "Header",
			BackgroundColor3 = C.inset,
			BackgroundTransparency = 0.08,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, 56),
			LayoutOrder = 0,
			ZIndex = 13,
			Parent = section,
		}, { corner(8) })
		local headStroke = stroke(rarity.color, 0.45, 1.4)
		headStroke.Parent = head
		local bar: Frame = make("Frame", {
			Name = "RarityBar",
			BackgroundColor3 = rarity.color,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(8, 8),
			Size = UDim2.new(0, 5, 1, -16),
			ZIndex = 14,
			Parent = head,
		}, { corner(3) })
		local nameLbl = trackText(
			makeLabel({
				Name = "RiftName",
				Text = tier.name,
				Font = FONT_HEAVY,
				TextSize = 17,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(22, 6),
				Size = UDim2.new(0.55, -22, 0, 22),
				ZIndex = 14,
				Parent = head,
			}),
			17
		)
		local seenLbl = trackText(
			makeLabel({
				Name = "Entered",
				Text = "Never entered",
				Font = FONT_BODY,
				TextSize = 12,
				TextColor3 = C.muted,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(22, 30),
				Size = UDim2.new(0.55, -22, 0, 18),
				ZIndex = 14,
				Parent = head,
			}),
			12
		)
		local progLbl = trackText(
			makeLabel({
				Name = "Progress",
				Text = "",
				Font = FONT_HEAVY,
				TextSize = 13,
				TextColor3 = C.cyan,
				TextXAlignment = Enum.TextXAlignment.Right,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromScale(0.55, 0),
				Size = UDim2.new(0.45, -12, 0, 28),
				ZIndex = 14,
				Parent = head,
			}),
			13
		)
		local lockLbl = trackText(
			makeLabel({
				Name = "Locked",
				Text = "Find this Rift to unlock",
				Font = FONT_BODY,
				TextSize = 12,
				TextColor3 = C.amber,
				TextXAlignment = Enum.TextXAlignment.Right,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.new(0.55, 0, 0, 30),
				Size = UDim2.new(0.45, -12, 0, 18),
				Visible = false,
				ZIndex = 14,
				Parent = head,
			}),
			12
		)
		local cardHolder: Frame = make("Frame", {
			Name = "Creatures",
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.fromScale(1, 0),
			LayoutOrder = 1,
			ZIndex = 13,
			Parent = section,
		})
		local riftGridLayout: UIGridLayout = make("UIGridLayout", {
			CellSize = PC_CELL_SIZE,
			CellPadding = UDim2.fromOffset(12, 12),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Parent = cardHolder,
		})
		table.insert(gridLayouts, riftGridLayout)
		local order = 0
		for _, creatureId in tier.creatures do
			local creature = Creatures.byId[creatureId]
			if creature and creature.rift == tier.id then
				order += 1
				table.insert(riftCards, buildCreatureCard(cardHolder, creature, tier.id, tier.name, order))
			end
		end
		table.insert(riftSections, {
			frame = section,
			head = head,
			bar = bar,
			nameLabel = nameLbl,
			seenLabel = seenLbl,
			progressLabel = progLbl,
			lockLabel = lockLbl,
			stroke = headStroke,
		})
	end
	cardsByZone[RIFTS_TAB_ID] = riftCards

	panelRefs = {
		header = header,
		eyebrowLabel = eyebrowLabel,
		titleLabel = titleLabel,
		progBox = progBox,
		progTrack = progTrack,
		closeHit = closeHit,
		closeVisual = closeVisual,
		divider = divider,
		tabBar = tabBar,
		strip = strip,
		gridScroll = scroll,
		riftScroll = rScroll,
	}

	trove:Connect(scroll:GetPropertyChangedSignal("CanvasPosition"), syncVisibleViewports)
	trove:Connect(scroll:GetPropertyChangedSignal("AbsoluteSize"), syncVisibleViewports)
	trove:Connect(rScroll:GetPropertyChangedSignal("CanvasPosition"), syncVisibleViewports)
	trove:Connect(rScroll:GetPropertyChangedSignal("AbsoluteSize"), syncVisibleViewports)
	if rootScale then
		trove:Connect(rootScale:GetPropertyChangedSignal("Scale"), applyResponsiveLayout)
	end

	applyResponsiveLayout()
	BaseEvents.StationOpened:Fire(STATION_ID)
	refreshOpenPanel()
end

----------------------------------------------------------------------------
-- Base HUD "Book" button (own ScreenGui at left edge under Settings gear)
----------------------------------------------------------------------------
local function buildRootGui()
	if rootTrove then
		rootTrove:Clean()
	end
	local trove = Trove.new()
	rootTrove = trove

	local gui: ScreenGui = make("ScreenGui", {
		Name = "CollectionBook",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.PanelLow,
	})
	trove:Add(gui)
	local uiScale = bindUiScale(gui, trove)
	rootScale = uiScale
	trove:Add(function()
		rootScale = nil
	end)

	-- Positioned directly under SettingsController's GearButton (x=16, y=12, h=70 -> y=94)
	-- 70x70 logical = 45.5px at 0.65 mobile UIScale (>= 44px touch target)
	local btn: TextButton = make("TextButton", {
		Name = "BookButton",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 94),
		Size = UDim2.fromOffset(70, 70),
		ZIndex = 2,
		Parent = gui,
	}, {
		corner(16),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.35, 1.8),
	})
	local btnScale: UIScale = make("UIScale", { Scale = 1, Parent = btn })
	buildBookIcon(btn)

	makeLabel({
		Name = "Label",
		Text = "BOOK",
		Font = FONT_HEAVY,
		TextSize = 11,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.new(1, -6, 0, 13),
		ZIndex = 4,
		Parent = btn,
	})

	-- Compact progress badge on top-right corner of the Book button
	local badgeCorner: UICorner = make("UICorner", { CornerRadius = UDim.new(0, 9) })
	local badgePad: UIPadding = make("UIPadding", { PaddingLeft = UDim.new(0, 5), PaddingRight = UDim.new(0, 5) })
	local badge: Frame = make("Frame", {
		Name = "Badge",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -4, 0, 4),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		ZIndex = 6,
		Parent = btn,
	}, {
		badgeCorner :: Instance,
		badgePad :: Instance,
		stroke(C.panel, 0, 1.5),
	})
	local countLabel: TextLabel = makeLabel({
		Name = "Count",
		Text = "0/18",
		Font = FONT_HEAVY,
		TextSize = 10,
		TextColor3 = C.cyanDark,
		TextXAlignment = Enum.TextXAlignment.Center,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 7,
		Parent = badge,
	})
	badgeLabel = countLabel

	local function applyBadgeScale()
		local sc = uiScale.Scale
		local textSize = if sc < 1 then math.max(10, math.ceil(MIN_SCREEN_TEXT / math.max(sc, 0.25))) else 10
		countLabel.TextSize = textSize
		if textSize > 10 then
			local h = math.max(18, textSize + 7)
			local shiftY = math.min(2, math.floor((h - 18) / 3))
			badge.AnchorPoint = Vector2.new(1, 0.5)
			badge.Position = UDim2.new(1, 10, 0, 4 - shiftY)
			badge.Size = UDim2.fromOffset(0, h)
			badgeCorner.CornerRadius = UDim.new(0, math.ceil(h / 2))
			badgePad.PaddingLeft = UDim.new(0, 6)
			badgePad.PaddingRight = UDim.new(0, 6)
		else
			badge.AnchorPoint = Vector2.new(0.5, 0.5)
			badge.Position = UDim2.new(1, -4, 0, 4)
			badge.Size = UDim2.fromOffset(0, 18)
			badgeCorner.CornerRadius = UDim.new(0, 9)
			badgePad.PaddingLeft = UDim.new(0, 5)
			badgePad.PaddingRight = UDim.new(0, 5)
		end
	end
	applyBadgeScale()
	trove:Connect(uiScale:GetPropertyChangedSignal("Scale"), applyBadgeScale)

	trove:Connect(btn.MouseButton1Down, function()
		btnScale.Scale = 0.92
		TweenService:Create(btnScale, POP, { Scale = 1 }):Play()
	end)
	trove:Connect(btn.Activated, function()
		if isOpen then
			close()
		else
			open()
		end
	end)

	bookBtn = btn
	rootGui = gui
	gui:SetAttribute("SecretGlitchActive", false)
	gui.Parent = player:WaitForChild("PlayerGui")

	updateButtonBadge()
	btn.Visible = isAtBase()
end

----------------------------------------------------------------------------
-- Public API & Lifecycle
----------------------------------------------------------------------------
function CollectionBookController.open()
	open()
end

function CollectionBookController.close()
	close()
end

function CollectionBookController.isOpen(): boolean
	return isOpen
end

function CollectionBookController.init()
	if lifecycleTrove then
		lifecycleTrove:Clean()
	end
	lifecycleTrove = Trove.new()

	buildRootGui()

	lifecycleTrove:Connect(DataController.Loaded, function()
		updateButtonBadge()
		if isOpen then
			refreshOpenPanel()
		end
	end)
	lifecycleTrove:Connect(DataController.Changed, function(key: string)
		if key == "collection" then
			updateButtonBadge()
			if isOpen then
				refreshOpenPanel()
			end
		end
	end)
	lifecycleTrove:Connect(LaunchEvents.ChapterChosen, close)
	lifecycleTrove:Connect(BaseEvents.StationOpened, function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
end

function CollectionBookController.start()
	-- the button hides under any open window, the Book's own included (see
	-- SettingsController.updateVisibility)
	local function refreshButton()
		local btn = bookBtn
		local show = isAtBase() and not ModalState.isCovered()
		if btn and btn.Visible ~= show then
			btn.Visible = show
		end
	end
	ModalState.Changed:Connect(refreshButton)
	refreshButton() -- a window may already be open (Welcome Back at join)
	-- Low-frequency base visibility check (no per-frame Heartbeat/RenderStepped work)
	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = isAtBase()
			refreshButton()
			if not atBase and isOpen then
				close()
			end
		end
	end)
end

return CollectionBookController
