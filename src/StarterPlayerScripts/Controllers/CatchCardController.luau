--!strict
-- CatchCardController: the Catch Card for Epic+ catches (plan/02_CONTENT.md §1b, tiers T3-T10).
-- T3-T5: a compact "Mission Control" card slides in from the right.
--   T3 (Epic)       normal card
--   T4 (Legendary)  + shine sweep across the card
--   T5 (Mythic+)    bigger card + pulsing glow border, plus the shine
-- T6-T10: a full-screen card (~90% x ~85% inside the safe area) pops in at centre.
--   T6              full-screen card + shine + glow border (6 s)
--   T7              + soft rarity-gradient backdrop (0.35 alpha, 7 s)
--   T8              + darker backdrop (0.6 alpha) + rotating light rays behind creature (7 s)
--   T9              + expanding white ring from card centre (8 s)
--   T10 (Null)      black backdrop, inverted card (white outline, black fill, white rarity),
--                   slow heartbeat scale pulse (1.0 <-> 1.03, 8 s)
-- Input: CatchEvents.CardRequested(info). Output: CatchEvents.CardClosed(info), exactly once
-- per card, when the player taps/clicks the card or after auto-close seconds.
-- Cards queue: a card requested while one is open shows after it closes.
-- The flight never pauses: the card only draws UI, and the sway runs on real time.
-- Every card owns a Trove (gui, model clone, tweens, connections) cleaned when it closes.
-- Creature model: ReplicatedStorage.Assets.Creatures[info.creature.id], falling back to
-- Assets.Creatures.Placeholder (tinted with info.creature.color).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local CatchCardLayout = require(Shared.CatchCardLayout)
local CreatureLook = require(Shared.CreatureLook)
local CreatureIdleRunner = require(script.Parent.CreatureIdleRunner)
local Modifiers = require(Shared.Config.Modifiers)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)

local CameraController = require(script.Parent.CameraController)
local CatchEvents = require(script.Parent.CatchEvents)
local ModifierFx = require(script.Parent.ModifierFx)
local UiLayers = require(script.Parent.UiLayers)

local AUTO_CLOSE = 4 -- seconds a card stays up without a tap
local TAP_GRACE = 0.4 -- ignore taps right after the card appears (no accidental skips)
local SWAY_SPEED = 0.9 -- rad/s of the gentle turn around the flight pose
local SWAY_YAW = math.rad(22) -- the creature turns this far each way, its face always toward us
local FILL_HEIGHT = 0.8 -- creature fills ~4/5 of the viewport height
local FILL_WIDTH = 0.86 -- ...unless that would clip it sideways while it sways
-- the in-flight pose (CreatureSimClient): tilted 10 deg toward the camera, turned 12 deg toward it
local FLIGHT_PITCH = CFrame.Angles(math.rad(10), 0, 0)
local FLIGHT_YAW = math.rad(-12)
-- bright, soft light: high ambient, a warm key light from the upper front
local VP_AMBIENT = Color3.fromRGB(228, 231, 240)
local VP_LIGHT = Color3.fromRGB(255, 248, 236)
local VP_LIGHT_DIR = Vector3.new(-0.6, -1.2, -1)
local EDGE_CLEAR = 76 -- px kept free above and below the card (Recall button: 16 + 46 from the bottom)
local TOUCH_TOP = 0.04 -- touch: the card hangs ~4% below the top edge...
local TOUCH_BOTTOM = 0.5 -- ...and its bottom stays above half the screen (clear of the BEAM button)

local C = {
	panel = Color3.fromRGB(11, 18, 32), -- #0B1220
	cyan = Color3.fromRGB(57, 213, 255), -- #39D5FF
	fg = Color3.fromRGB(233, 238, 248),
	muted = Color3.fromRGB(154, 166, 194),
	dark = Color3.fromRGB(16, 20, 32),
}
local FONT = Enum.Font.GothamBold
local FONT_BODY = Enum.Font.GothamMedium
local SLIDE_IN = TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local SLIDE_OUT = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

local TINT_PARTS = { Body = true, Rear = true, Tuft1 = true, Tuft2 = true, Tuft3 = true, Tuft4 = true }
local FIN_PARTS = { Fin = true, TailTop = true, TailBot = true }

local CatchCardController = {}

local queue: { CatchEvents.CatchInfo } = {}
local showing = false

-- True while a card is open or waiting in the queue (PurchaseNoticeController holds toasts back).
function CatchCardController.isBusy(): boolean
	return showing or #queue > 0
end
local closeCurrent: (() -> ())? = nil

----------------------------------------------------------------------------
-- builders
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

-- Return Instance so child lists passed to make() infer as { Instance }.
local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Center
	return make("TextLabel", props)
end

local function lighten(c: Color3, t: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), t)
end

-- dark text on light chips, light text on dark ones
local function textOn(bg: Color3): Color3
	local lum = 0.299 * bg.R + 0.587 * bg.G + 0.114 * bg.B
	return if lum > 0.55 then C.dark else C.fg
end

local function chip(
	text: string,
	color: Color3,
	filled: boolean,
	order: number,
	parent: Instance,
	height: number?,
	textSize: number?,
	inverted: boolean?
)
	local h = height or 26
	local ts = textSize or 14
	local inv = inverted == true
	local bg = if filled then color else if inv then Color3.new(0, 0, 0) else C.panel
	local strokeColor = if inv and not filled then Color3.new(1, 1, 1) else color
	local txtColor = if filled then textOn(color) else if inv then Color3.new(1, 1, 1) else color
	local f = make("Frame", {
		Name = "Chip",
		BackgroundColor3 = bg,
		BackgroundTransparency = if filled then 0.05 else 0.2,
		BorderSizePixel = 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, h),
		LayoutOrder = order,
		Parent = parent,
	}, {
		corner(math.floor(h / 2)),
		make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
		make("UIStroke", {
			Color = strokeColor,
			Thickness = 1.5,
			Transparency = if filled then 0.6 else 0.1,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})
	label({
		Text = string.upper(text),
		TextSize = ts,
		TextColor3 = txtColor,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		Parent = f,
	})
end

----------------------------------------------------------------------------
-- creature model for the viewport
----------------------------------------------------------------------------
local function cloneCreature(info: CatchEvents.CatchInfo): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Creatures")
	if not folder then
		return nil
	end
	local tpl = folder:FindFirstChild(info.creature.id) or folder:FindFirstChild("Placeholder")
	if not (tpl and tpl:IsA("Model")) then
		return nil
	end
	local m = tpl:Clone()
	CreatureLook.apply(m, 1)
	m.Name = info.creature.id
	-- the viewport only needs the visuals
	for _, d in m:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ParticleEmitter") then
			d:Destroy()
		end
	end
	if tpl.Name == "Placeholder" then
		local col = info.creature.color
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

-- Puts the creature in the viewport and sways it around its flight pose. Returns nothing; all cleanup goes to trove.
-- aspect = viewport width / height
local function fillViewport(vp: ViewportFrame, info: CatchEvents.CatchInfo, trove: any, aspect: number)
	local m = cloneCreature(info)
	if not m then
		return
	end
	trove:Add(m)
	local cam = trove:Add(make("Camera", { FieldOfView = 34, Parent = vp }))
	vp.CurrentCamera = cam

	m:PivotTo(CFrame.new())
	local box, size = m:GetBoundingBox()
	local centre = box.Position -- sway around the model's visual centre
	local radius = math.max(size.Magnitude / 2, 0.5)
	-- fit what the camera sees across the whole sway (the flight pose +- SWAY_YAW)
	local tanHalf = math.tan(math.rad(cam.FieldOfView / 2))
	local halfX, halfY, depth = 0.25, 0.25, 0
	for _, a in { -SWAY_YAW, 0, SWAY_YAW } do
		local pose = FLIGHT_PITCH * CFrame.Angles(0, FLIGHT_YAW + a, 0)
		for _, sx in { -1, 1 } do
			for _, sy in { -1, 1 } do
				for _, sz in { -1, 1 } do
					local w = pose:PointToWorldSpace(box:PointToWorldSpace(Vector3.new(sx, sy, sz) * size / 2) - centre)
					halfX = math.max(halfX, math.abs(w.X))
					halfY = math.max(halfY, math.abs(w.Y))
					depth = math.max(depth, w.Z)
				end
			end
		end
	end
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfX / (FILL_WIDTH * tanHalf * aspect)) + depth
	cam.CFrame = CFrame.lookAt(Vector3.new(0, 0, dist), Vector3.zero)
	m.Parent = vp
	CreatureIdleRunner.attach(m, info.creature.id .. tostring(os.clock()), true)
	trove:Add(function()
		CreatureIdleRunner.detach(m)
	end)

	local firstModifier = info.modifiers[1]
	if firstModifier then
		trove:Add(ModifierFx.apply(m, firstModifier))
	end

	local t0 = os.clock()
	trove:Connect(RunService.RenderStepped, function()
		local t = os.clock() - t0
		local sway = FLIGHT_PITCH * CFrame.Angles(0, FLIGHT_YAW + math.sin(t * SWAY_SPEED) * SWAY_YAW, 0)
		local bob = CFrame.new(0, math.sin(t * 2.2) * radius * 0.04, 0)
		m:PivotTo(bob * sway * CFrame.new(-centre))
	end)
end

----------------------------------------------------------------------------
-- full-screen card (T6-T10)
----------------------------------------------------------------------------
local function buildFullScreenCard(
	info: CatchEvents.CatchInfo,
	spec: CatchCardLayout.TierSpec,
	trove: any,
	onClosed: () -> ()
): () -> ()
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	assert(playerGui, "no PlayerGui")
	local rarity = info.rarity
	local c1 = rarity.color
	local c2 = rarity.color2 or lighten(c1, 0.45)
	local inverted = spec.inverted

	local tweens: { Tween } = {}
	local function tween(inst: Instance, ti: TweenInfo, goal: { [string]: any }): Tween
		local tw = TweenService:Create(inst, ti, goal)
		table.insert(tweens, tw)
		tw:Play()
		return tw
	end
	trove:Add(function()
		for _, tw in tweens do
			tw:Cancel()
			tw:Destroy()
		end
		table.clear(tweens)
	end)

	local gui = trove:Add(make("ScreenGui", {
		Name = "CatchCard",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = UiLayers.Card,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}))

	local function computeLayout(): CatchCardLayout.FullScreenLayout
		local cam = workspace.CurrentCamera
		local v = if cam then cam.ViewportSize else Vector2.new(1280, 720)
		local topLeft, botRight = GuiService:GetGuiInset()
		return CatchCardLayout.fullScreenLayout(v.X, v.Y, topLeft.Y, botRight.Y, topLeft.X, botRight.X)
	end

	local layout = computeLayout()

	-- T7-T10: full-screen backdrop fading in behind the card
	local backdropBg: TextButton? = nil
	if spec.backdropAlpha > 0 then
		local bg: TextButton = make("TextButton", {
			Name = "ScreenBackdrop",
			Text = "",
			AutoButtonColor = false,
			Size = UDim2.fromScale(1, 1),
			Position = UDim2.fromScale(0, 0),
			BackgroundColor3 = if spec.backdropBlack then Color3.new(0, 0, 0) else Color3.new(1, 1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 0,
			Selectable = false,
			Parent = gui,
		})
		if not spec.backdropBlack then
			make("UIGradient", {
				Color = ColorSequence.new(c1, c2),
				Rotation = 45,
				Parent = bg,
			})
		end
		backdropBg = bg
	end

	local holder = make("Frame", {
		Name = "Holder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(layout.centerX, layout.centerY),
		Size = UDim2.fromOffset(layout.cardW, layout.cardH),
		ZIndex = 1,
		Parent = gui,
	})
	local holderScale = make("UIScale", { Scale = 0.86, Parent = holder })

	-- T6-T10: pulsing glow halo behind the card
	local halo = make("Frame", {
		Name = "Glow",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 32, 1, 32),
		BackgroundColor3 = if inverted then Color3.new(1, 1, 1) else c1,
		BackgroundTransparency = if inverted then 0.8 else 0.7,
		BorderSizePixel = 0,
		ZIndex = 1,
		Parent = holder,
	}, {
		corner(layout.cornerRadius + 10),
	})
	if not inverted then
		make("UIGradient", {
			Color = ColorSequence.new(c1, c2),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.2),
				NumberSequenceKeypoint.new(0.5, 0.6),
				NumberSequenceKeypoint.new(1, 0.2),
			}),
			Rotation = 90,
			Parent = halo,
		})
	end
	tween(halo, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
		BackgroundTransparency = if inverted then 0.92 else 0.88,
		Size = UDim2.new(1, 46, 1, 46),
	})

	-- the card itself (whole card is a dismiss target)
	local card: TextButton = make("TextButton", {
		Name = "Card",
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 2,
		BackgroundColor3 = if inverted then Color3.new(0, 0, 0) else C.panel,
		BackgroundTransparency = if inverted then 0 else 0.03,
		BorderSizePixel = 0,
		Selectable = true,
		Parent = holder,
	}, { corner(layout.cornerRadius) })

	local border = make("UIStroke", {
		Color = Color3.new(1, 1, 1),
		Thickness = layout.strokeThickness,
		Transparency = 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = card,
	})
	if not inverted then
		local borderGrad = make("UIGradient", {
			Color = ColorSequence.new(c1, c2),
			Rotation = 35,
			Parent = border,
		})
		tween(
			borderGrad,
			TweenInfo.new(2.4, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
			{ Rotation = 395 }
		)
	end

	-- T10 (Null): slow heartbeat scale pulse (1.0 <-> 1.03)
	if spec.hasHeartbeat then
		local cardScale = make("UIScale", { Scale = 1, Parent = card })
		tween(cardScale, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			Scale = 1.03,
		})
	end

	-- dedicated close button (>= 44x44 px on screen)
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		Text = "X",
		Font = FONT,
		TextSize = 18,
		TextColor3 = if inverted then Color3.new(1, 1, 1) else C.fg,
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(layout.closeSize, layout.closeSize),
		BackgroundColor3 = if inverted then Color3.new(0, 0, 0) else C.panel,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ZIndex = 8,
		Selectable = true,
		Parent = card,
	}, {
		corner(8),
		make("UIStroke", {
			Color = if inverted then Color3.new(1, 1, 1) else C.muted,
			Thickness = 1.5,
			Transparency = 0.3,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	})

	-- large creature viewport backdrop
	local vpBackdrop = make("Frame", {
		Name = "Backdrop",
		Position = UDim2.fromOffset(layout.vpX, layout.vpY),
		Size = UDim2.fromOffset(layout.vpW, layout.vpH),
		BackgroundColor3 = if inverted then Color3.new(0, 0, 0) else Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 2,
		Parent = card,
	}, { corner(math.max(8, layout.cornerRadius - 4)) })
	if inverted then
		make("UIStroke", {
			Color = Color3.new(1, 1, 1),
			Thickness = 1.5,
			Transparency = 0.65,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = vpBackdrop,
		})
	else
		make("UIGradient", {
			Color = ColorSequence.new(c1:Lerp(C.panel, 0.5), c1:Lerp(C.panel, 0.85)),
			Rotation = 90,
			Parent = vpBackdrop,
		})
	end

	-- T8-T10: slow rotating light rays behind the creature (no external assets)
	local rays: Frame? = nil
	if spec.hasRays then
		local rayDiag = math.ceil(math.sqrt(layout.vpW * layout.vpW + layout.vpH * layout.vpH))
		local raysFrame: Frame = make("Frame", {
			Name = "LightRays",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(rayDiag, rayDiag),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 2,
			Parent = vpBackdrop,
		})
		local rayColor = if inverted then Color3.new(1, 1, 1) else lighten(c2, 0.45)
		local rayTrans = if inverted then 0.72 else 0.55
		local rayThick = math.max(18, math.floor(rayDiag * 0.08))
		for i = 0, 5 do
			make("Frame", {
				Name = "Ray" .. tostring(i + 1),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.new(1, 0, 0, rayThick),
				Rotation = i * 30,
				BackgroundColor3 = rayColor,
				BackgroundTransparency = rayTrans,
				BorderSizePixel = 0,
				ZIndex = 2,
				Parent = raysFrame,
			}, {
				make("UIGradient", {
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 1),
						NumberSequenceKeypoint.new(0.25, 0.55),
						NumberSequenceKeypoint.new(0.5, 0.2),
						NumberSequenceKeypoint.new(0.75, 0.55),
						NumberSequenceKeypoint.new(1, 1),
					}),
				}),
			})
		end
		trove:Connect(RunService.RenderStepped, function(dt: number)
			raysFrame.Rotation = (raysFrame.Rotation + dt * 14) % 360
		end)
		rays = raysFrame
	end

	local vp: ViewportFrame = make("ViewportFrame", {
		Name = "Creature",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Ambient = VP_AMBIENT,
		LightColor = VP_LIGHT,
		LightDirection = VP_LIGHT_DIR,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = vpBackdrop,
	})
	fillViewport(vp, info, trove, layout.vpW / math.max(1, layout.vpH))

	-- info column/stack: header, accent, name, rarity, chips, value
	local infoFrame = make("Frame", {
		Name = "Info",
		Position = UDim2.fromOffset(layout.infoX, layout.infoY),
		Size = UDim2.fromOffset(layout.infoW, layout.infoH),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = card,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, math.max(5, math.floor(layout.pad * 0.4))),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	local accentColor = if inverted then Color3.new(1, 1, 1) else C.cyan
	label({
		Name = "Header",
		Text = spec.header,
		Font = FONT,
		TextSize = layout.headerSize,
		TextColor3 = accentColor,
		Size = UDim2.new(1, 0, 0, layout.headerSize + 4),
		LayoutOrder = 1,
		ZIndex = 3,
		Parent = infoFrame,
	})
	make("Frame", {
		Name = "Accent",
		Size = UDim2.new(0.8, 0, 0, 2),
		BackgroundColor3 = accentColor,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		LayoutOrder = 2,
		ZIndex = 3,
		Parent = infoFrame,
	}, {
		make("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	local nameLabel = label({
		Name = "CreatureName",
		Text = info.creature.name,
		Font = FONT,
		TextSize = layout.nameSize,
		TextScaled = true,
		TextWrapped = false,
		TextColor3 = if inverted then Color3.new(1, 1, 1) else C.fg,
		Size = UDim2.new(1, 0, 0, layout.nameSize + 8),
		LayoutOrder = 3,
		ZIndex = 3,
		Parent = infoFrame,
	})
	make("UITextSizeConstraint", { MinTextSize = 11, MaxTextSize = layout.nameSize, Parent = nameLabel })

	local rarityLabel = label({
		Name = "Rarity",
		Text = string.upper(rarity.name),
		Font = FONT,
		TextSize = layout.raritySize,
		TextScaled = true,
		TextWrapped = false,
		TextColor3 = Color3.new(1, 1, 1),
		Size = UDim2.new(1, 0, 0, layout.raritySize + 6),
		LayoutOrder = 4,
		ZIndex = 3,
		Parent = infoFrame,
	})
	make("UITextSizeConstraint", { MinTextSize = 11, MaxTextSize = layout.raritySize, Parent = rarityLabel })
	if not inverted then
		make("UIGradient", { Color = ColorSequence.new(c1, c2), Parent = rarityLabel })
	end

	-- chips (only added when non-empty)
	local hasSizeChip = info.size ~= "" and info.size ~= "Normal"
	local validMods: { { name: string, color: Color3 } } = {}
	for _, id in info.modifiers do
		local mod = Modifiers.byId[id]
		if mod then
			table.insert(validMods, { name = mod.name, color = mod.color })
		end
	end
	if #validMods > 0 or hasSizeChip then
		local chips = make("Frame", {
			Name = "Chips",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, layout.chipH),
			LayoutOrder = 5,
			ZIndex = 3,
			Parent = infoFrame,
		}, {
			make("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 6),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		for i, mod in validMods do
			chip(mod.name, mod.color, true, i, chips, layout.chipH, layout.chipTextSize, inverted)
		end
		if hasSizeChip then
			chip(info.size, accentColor, false, 100, chips, layout.chipH, layout.chipTextSize, inverted)
		end
	end

	if info.value > 0 then
		label({
			Name = "Value",
			Text = "+" .. NumberFormat.coins(info.value),
			Font = FONT_BODY,
			TextSize = layout.valueSize,
			TextColor3 = if inverted then Color3.new(1, 1, 1) else Color3.fromRGB(255, 214, 102),
			Size = UDim2.new(1, 0, 0, layout.valueSize + 4),
			LayoutOrder = 6,
			ZIndex = 3,
			Parent = infoFrame,
		})
	end

	-- footer: hint + timer bar
	local hintLabel = label({
		Name = "Hint",
		Text = "Tap to continue",
		Font = FONT_BODY,
		TextSize = layout.hintSize,
		TextColor3 = if inverted then Color3.fromRGB(200, 200, 210) else C.muted,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -(layout.timerH + 8)),
		Size = UDim2.new(1, 0, 0, layout.hintSize + 4),
		ZIndex = 4,
		Parent = card,
	})
	local timer = make("Frame", {
		Name = "Timer",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.new(1, -layout.pad * 2, 0, layout.timerH),
		BackgroundColor3 = accentColor,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = card,
	}, { corner(math.max(2, math.floor(layout.timerH / 2))) })

	-- shine sweep across the full-screen card
	local shine = make("Frame", {
		Name = "Shine",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = if inverted then Color3.new(1, 1, 1) else lighten(c2, 0.6),
		BackgroundTransparency = if inverted then 0.65 else 0.45,
		BorderSizePixel = 0,
		ZIndex = 5,
		Active = false,
		Parent = card,
	}, { corner(layout.cornerRadius) })
	local sweep = make("UIGradient", {
		Rotation = 25,
		Offset = Vector2.new(-1.2, 0),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.42, 1),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(0.58, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = shine,
	})
	tween(
		sweep,
		TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, -1, false, 0.5),
		{ Offset = Vector2.new(1.2, 0) }
	)

	-- T9-T10: one expanding white ring from the card centre when it appears
	if spec.hasRing then
		local ringDiag = math.ceil(math.sqrt(layout.cardW * layout.cardW + layout.cardH * layout.cardH))
		local burstRing = make("Frame", {
			Name = "BurstRing",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(24, 24),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 6,
			Parent = holder,
		}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
		local ringStroke = make("UIStroke", {
			Color = Color3.new(1, 1, 1),
			Thickness = 4,
			Transparency = 0,
			Parent = burstRing,
		})
		tween(
			burstRing,
			TweenInfo.new(0.85, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
			{ Size = UDim2.fromOffset(ringDiag, ringDiag) }
		)
		tween(
			ringStroke,
			TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Transparency = 1, Thickness = 1 }
		)
	end

	-- keep full-screen card fitted if viewport resizes while open
	local function relayout()
		local nextL = computeLayout()
		holder.Position = UDim2.fromOffset(nextL.centerX, nextL.centerY)
		holder.Size = UDim2.fromOffset(nextL.cardW, nextL.cardH)
		vpBackdrop.Position = UDim2.fromOffset(nextL.vpX, nextL.vpY)
		vpBackdrop.Size = UDim2.fromOffset(nextL.vpW, nextL.vpH)
		infoFrame.Position = UDim2.fromOffset(nextL.infoX, nextL.infoY)
		infoFrame.Size = UDim2.fromOffset(nextL.infoW, nextL.infoH)
		closeBtn.Size = UDim2.fromOffset(nextL.closeSize, nextL.closeSize)
		hintLabel.Position = UDim2.new(0, 0, 1, -(nextL.timerH + 8))
		hintLabel.Size = UDim2.new(1, 0, 0, nextL.hintSize + 4)
		hintLabel.TextSize = nextL.hintSize
		if rays then
			local d = math.ceil(math.sqrt(nextL.vpW * nextL.vpW + nextL.vpH * nextL.vpH))
			rays.Size = UDim2.fromOffset(d, d)
		end
	end
	if workspace.CurrentCamera then
		trove:Connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), relayout)
	end

	-- open
	gui.Parent = playerGui
	if backdropBg then
		tween(
			backdropBg,
			TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ BackgroundTransparency = 1 - spec.backdropAlpha }
		)
	end
	tween(holderScale, SLIDE_IN, { Scale = 1 })
	tween(timer, TweenInfo.new(spec.autoClose, Enum.EasingStyle.Linear), { Size = UDim2.fromOffset(0, layout.timerH) })

	-- close (exactly once)
	local openedAt = os.clock()
	local closing = false
	local function close()
		if closing then
			return
		end
		closing = true
		for _, tw in tweens do
			tw:Cancel()
		end
		local out = TweenService:Create(holderScale, SLIDE_OUT, { Scale = 0.84 })
		trove:Add(out)
		if backdropBg then
			local bgOut = TweenService:Create(backdropBg, SLIDE_OUT, { BackgroundTransparency = 1 })
			trove:Add(bgOut)
			bgOut:Play()
		end
		local done = false
		local function finish()
			if done then
				return
			end
			done = true
			trove:Clean()
			onClosed()
		end
		out.Completed:Once(finish)
		out:Play()
		task.delay(SLIDE_OUT.Time + 0.3, finish) -- safety net if Completed never fires
	end

	local function tryDismiss()
		if os.clock() - openedAt >= spec.tapGrace then
			close()
		end
	end
	trove:Connect(card.Activated, tryDismiss)
	trove:Connect(closeBtn.Activated, tryDismiss)
	if backdropBg then
		trove:Connect(backdropBg.Activated, tryDismiss)
	end
	trove:Add(task.delay(spec.autoClose, close))
	return close
end

----------------------------------------------------------------------------
-- the card (T3-T5 compact; routes T6-T10 to full-screen)
----------------------------------------------------------------------------
local function buildCard(info: CatchEvents.CatchInfo, trove: any, onClosed: () -> ()): () -> ()
	local spec = CatchCardLayout.tierSpec(info.rarity.tier)
	if spec.fullScreen then
		return buildFullScreenCard(info, spec, trove, onClosed)
	end
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	assert(playerGui, "no PlayerGui")
	local rarity = info.rarity
	local tier = rarity.tier
	local c1 = rarity.color
	local c2 = rarity.color2 or lighten(c1, 0.45)
	local big = tier >= 5
	local w, h = if big then 340 else 300, if big then 432 else 396

	local tweens: { Tween } = {}
	local function tween(inst: Instance, ti: TweenInfo, goal: { [string]: any }): Tween
		local tw = TweenService:Create(inst, ti, goal)
		table.insert(tweens, tw)
		tw:Play()
		return tw
	end
	trove:Add(function()
		for _, tw in tweens do
			tw:Cancel()
			tw:Destroy()
		end
		table.clear(tweens)
	end)

	local gui = trove:Add(make("ScreenGui", {
		Name = "CatchCard",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = UiLayers.Card,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}))
	-- touch devices: top-right, so the bottom-right touch buttons (BEAM, Recall) stay free
	local touch = UserInputService.TouchEnabled
	-- same scale rule as the HUD, so the card reads the same on a phone and a desktop
	local uiScale = make("UIScale", { Parent = gui })
	local function rescale()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local v = cam.ViewportSize
		if touch then
			-- top-right: the bottom must stay above TOUCH_BOTTOM of the screen; this cap beats the 0.5 floor
			local cap = (TOUCH_BOTTOM - TOUCH_TOP) * v.Y / h
			uiScale.Scale = math.min(math.clamp(math.min(v.X / 1280, v.Y / 720), 0.5, 1.35), cap)
		else
			-- vertically centred, so keep EDGE_CLEAR free top and bottom (clear of the Recall button)
			local fit = (v.Y - 2 * EDGE_CLEAR) / (h + 40)
			uiScale.Scale = math.clamp(math.min(v.X / 1280, v.Y / 720, fit), 0.5, 1.35)
		end
	end
	rescale()
	if workspace.CurrentCamera then
		trove:Connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), rescale)
	end

	-- right side, off the centre: the flight camera centres the drone, so the middle stays free.
	-- desktop: vertically centred; touch: top-right. Slides in from the right either way.
	local anchorY = if touch then 0 else 0.5
	local posY = if touch then TOUCH_TOP else 0.5
	local shown = UDim2.fromScale(0.97, posY)
	local hidden = UDim2.new(1, w + 60, posY, 0) -- off the right edge (incl. the T5 halo)

	-- holder slides; the glow (T5) sits behind the card inside it
	local holder = make("Frame", {
		Name = "Holder",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, anchorY),
		Position = hidden,
		Size = UDim2.fromOffset(w, h),
		Parent = gui,
	})
	-- the whole card is the dismiss button
	local card: TextButton = make("TextButton", {
		Name = "Card",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 2,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.03, -- nearly opaque: the world must not show through
		BorderSizePixel = 0,
		Selectable = true,
		Parent = holder,
	}, { corner(8) })
	local border = make("UIStroke", {
		Color = Color3.new(1, 1, 1),
		Thickness = if big then 3 else 1.5,
		Transparency = if big then 0 else 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = card,
	})
	local borderGrad = make("UIGradient", {
		Color = ColorSequence.new(c1, c2),
		Rotation = 35,
		Parent = border,
	})

	-- T5: soft glow halo behind the card, pulsing
	if big then
		local halo = make("Frame", {
			Name = "Glow",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, 28, 1, 28),
			BackgroundColor3 = c1,
			BackgroundTransparency = 0.72,
			BorderSizePixel = 0,
			ZIndex = 1,
			Parent = holder,
		}, {
			corner(18),
			make("UIGradient", {
				Color = ColorSequence.new(c1, c2),
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.2),
					NumberSequenceKeypoint.new(0.5, 0.6),
					NumberSequenceKeypoint.new(1, 0.2),
				}),
				Rotation = 90,
			}),
		})
		tween(halo, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			BackgroundTransparency = 0.88,
			Size = UDim2.new(1, 40, 1, 40),
		})
		tween(
			borderGrad,
			TweenInfo.new(2.4, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
			{ Rotation = 395 }
		)
	end

	-- header + thin cyan accent line
	label({
		Name = "Header",
		Text = if big then "INCREDIBLE CATCH!" elseif tier >= 4 then "AMAZING CATCH!" else "GREAT CATCH!",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 12),
		Size = UDim2.new(1, 0, 0, 16),
		ZIndex = 3,
		Parent = card,
	})
	make("Frame", {
		Name = "Accent",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 33),
		Size = UDim2.new(1, -48, 0, 1),
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = card,
	}, {
		make("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	-- creature viewport on a solid, dark rarity-tinted backdrop (opaque: nothing from the world behind)
	local vpSize = if big then 222 else 190
	local vpWidth = vpSize + 40
	local backdrop = make("Frame", {
		Name = "Backdrop",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 42),
		Size = UDim2.fromOffset(vpWidth, vpSize),
		BackgroundColor3 = Color3.new(1, 1, 1), -- the gradient below gives the colour
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = card,
	}, {
		corner(8),
		make("UIGradient", {
			Color = ColorSequence.new(c1:Lerp(C.panel, 0.55), c1:Lerp(C.panel, 0.85)),
			Rotation = 90,
		}),
	})
	local vp: ViewportFrame = make("ViewportFrame", {
		Name = "Creature",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Ambient = VP_AMBIENT,
		LightColor = VP_LIGHT,
		LightDirection = VP_LIGHT_DIR,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = backdrop,
	})
	fillViewport(vp, info, trove, vpWidth / vpSize)

	-- name + rarity
	local y = 42 + vpSize + 8
	label({
		Name = "CreatureName",
		Text = info.creature.name,
		Font = FONT,
		TextSize = if big then 32 else 28,
		TextScaled = false,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(16, y),
		Size = UDim2.new(1, -32, 0, 34),
		ZIndex = 3,
		Parent = card,
	})
	y += 34
	local rarityLabel = label({
		Name = "Rarity",
		Text = string.upper(rarity.name),
		Font = FONT,
		TextSize = 20,
		TextColor3 = Color3.new(1, 1, 1),
		Position = UDim2.fromOffset(16, y),
		Size = UDim2.new(1, -32, 0, 24),
		ZIndex = 3,
		Parent = card,
	})
	make("UIGradient", { Color = ColorSequence.new(c1, c2), Parent = rarityLabel })
	y += 30

	-- chips: modifiers (filled, modifier colour) + size (outlined, cyan); "Normal" size hidden
	local chips = make("Frame", {
		Name = "Chips",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, y),
		Size = UDim2.new(1, -24, 0, 26),
		ZIndex = 3,
		Parent = card,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local nChips = 0
	for i, id in info.modifiers do
		local mod = Modifiers.byId[id]
		if mod then
			chip(mod.name, mod.color, true, i, chips)
			nChips += 1
		end
	end
	if info.size ~= "" and info.size ~= "Normal" then
		chip(info.size, C.cyan, false, 100, chips)
		nChips += 1
	end
	if nChips > 0 then
		y += 32
	end

	-- coin value (hidden when 0, e.g. FakeCatch)
	if info.value > 0 then
		label({
			Name = "Value",
			Text = "+" .. NumberFormat.coins(info.value),
			Font = FONT_BODY,
			TextSize = 16,
			TextColor3 = Color3.fromRGB(255, 214, 102),
			Position = UDim2.fromOffset(16, y),
			Size = UDim2.new(1, -32, 0, 20),
			ZIndex = 3,
			Parent = card,
		})
	end

	-- footer: hint + timer bar that drains until auto-close
	label({
		Name = "Hint",
		Text = "Tap to continue",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -12),
		Size = UDim2.new(1, 0, 0, 16),
		ZIndex = 3,
		Parent = card,
	})
	local timer = make("Frame", {
		Name = "Timer",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.new(1, -16, 0, 3),
		BackgroundColor3 = C.cyan,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = card,
	}, { corner(2) })

	-- T4+: shine sweep, a bright diagonal band crossing the card every ~1.6 s
	if tier >= 4 then
		local shine = make("Frame", {
			Name = "Shine",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = lighten(c2, 0.6),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			ZIndex = 5,
			Active = false,
			Parent = card,
		}, { corner(8) })
		local sweep = make("UIGradient", {
			Rotation = 25,
			Offset = Vector2.new(-1.2, 0),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.42, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.58, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = shine,
		})
		tween(
			sweep,
			TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, -1, false, 0.5),
			{ Offset = Vector2.new(1.2, 0) }
		)
	end

	-- open
	gui.Parent = playerGui
	tween(holder, SLIDE_IN, { Position = shown })
	tween(timer, TweenInfo.new(AUTO_CLOSE, Enum.EasingStyle.Linear), { Size = UDim2.fromOffset(0, 3) })

	-- close (exactly once)
	local openedAt = os.clock()
	local closing = false
	local function close()
		if closing then
			return
		end
		closing = true
		for _, tw in tweens do
			tw:Cancel()
		end -- stop the slide-in if it is still running
		local out = TweenService:Create(holder, SLIDE_OUT, { Position = hidden })
		trove:Add(out)
		local done = false
		local function finish()
			if done then
				return
			end
			done = true
			trove:Clean()
			onClosed()
		end
		out.Completed:Once(finish)
		out:Play()
		task.delay(SLIDE_OUT.Time + 0.3, finish) -- safety net if Completed never fires
	end
	trove:Connect(card.Activated, function()
		if os.clock() - openedAt >= TAP_GRACE then
			close()
		end
	end)
	trove:Add(task.delay(AUTO_CLOSE, close))
	return close
end

----------------------------------------------------------------------------
-- queue
----------------------------------------------------------------------------
local pump: () -> ()

local function show(info: CatchEvents.CatchInfo)
	local trove = Trove.new()
	local closed = false
	local function onClosed()
		if closed then
			return
		end
		closed = true
		showing = false
		closeCurrent = nil
		CatchEvents.CardClosed:Fire(info)
		pump()
	end
	local ok, result = pcall(buildCard, info, trove, onClosed)
	if not ok then
		-- never block the flow: a broken card is cleaned up and counts as closed
		warn("[CatchCardController] card failed: " .. tostring(result))
		trove:Clean()
		onClosed()
	elseif not closed and typeof(result) == "function" then
		closeCurrent = result :: () -> ()
	end
end

function pump()
	if showing or #queue == 0 then
		return
	end
	showing = true
	show(table.remove(queue, 1) :: CatchEvents.CatchInfo)
end

local function clearQueueAndClose()
	table.clear(queue)
	if closeCurrent then
		local close = closeCurrent
		closeCurrent = nil
		close()
	end
end

function CatchCardController.init()
	CatchEvents.CardRequested:Connect(function(info: CatchEvents.CatchInfo)
		if not info.isTest and not CameraController.isFlight() then
			return
		end
		table.insert(queue, info)
		pump()
	end)

	-- run end / leaving flight: drop queued cards and slide out any open card
	local camConn: RBXScriptConnection? = nil
	local function hookCamera()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		camConn = cam:GetPropertyChangedSignal("CameraType"):Connect(function()
			if not CameraController.isFlight() then
				clearQueueAndClose()
			end
		end)
	end
	hookCamera()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(hookCamera)
end

return CatchCardController
