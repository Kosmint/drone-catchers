--!strict
-- CreaturePicture (#905): a creature's 3D picture for panels (plan/03_ART_AND_AUDIO.md section 4a
-- "Pictures"): a rounded navy frame with one ViewportFrame + Camera. The pose, light and framing are
-- StorageController.showThumb's: the camera frames what it really sees, so every creature fills
-- the picture. Always 3D, also on the low quality tier (it is static: no per-frame work). An unknown
-- creature shows the Placeholder model, never a letter or an empty frame.
--   local pic = CreaturePicture.new(card, { Size = UDim2.fromOffset(96, 96), LayoutOrder = 1 })
--   pic.set(owned.id, owned.stage)   -- same id + stage again does nothing
--   pic.setAccent(rarity.color)      -- the frame's edge
-- The picture dies with its parent; destroy() removes it earlier.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local CreatureLook = require(Shared.CreatureLook)
local Creatures = require(Shared.Config.Creatures)

local Controllers = script.Parent
local PanelKit = require(Controllers.PanelKit)
local VirtualGrid = require(Controllers.VirtualGrid)

local CreaturePicture = {}

-- StorageController.showThumb's look
local FOV = 34
local FILL_HEIGHT = 0.8
local FILL_WIDTH = 0.92
local FLIGHT_POSE = CFrame.Angles(math.rad(10), 0, 0) * CFrame.Angles(0, math.rad(-12), 0)
local AMBIENT = Color3.fromRGB(228, 231, 240)
local LIGHT = Color3.fromRGB(255, 248, 236)
local LIGHT_DIR = Vector3.new(-0.6, -1.2, -1)
local CORNER = 10
local EDGE = 1.2
local DEFAULT_SIZE = 96

export type Picture = {
	root: Frame,
	set: (creatureId: string, stage: number) -> (),
	setAccent: (color: Color3) -> (),
	clear: () -> (),
	destroy: () -> (),
}

local function make(className: string, props: { [string]: any }): any
	local inst = Instance.new(className)
	VirtualGrid.countInstances(1)
	local parent = props.Parent
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

-- an unknown id still gets a model: VirtualGrid falls back to the Placeholder for a missing asset
local function defOf(creatureId: string): Creatures.Creature
	local def = Creatures.byId[creatureId]
	if def then
		return def
	end
	return { id = creatureId, color = PanelKit.C.muted } :: any
end

-- pose the model and point the camera so what it sees fills FILL_HEIGHT / FILL_WIDTH of the picture
local function frame(m: Model, cam: Camera)
	m:PivotTo(FLIGHT_POSE)
	local box, size = m:GetBoundingBox()
	local minV, maxV = box.Position, box.Position
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local c = box:PointToWorldSpace(Vector3.new(sx, sy, sz) * size / 2)
				minV = minV:Min(c)
				maxV = maxV:Max(c)
			end
		end
	end
	local seen = maxV - minV
	local tanHalf = math.tan(math.rad(FOV / 2))
	local halfY = math.max(seen.Y / 2, 0.25)
	local halfX = math.max(seen.X / 2, 0.25)
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfX / (FILL_WIDTH * tanHalf)) + seen.Z / 2
	m:PivotTo(CFrame.new(-((minV + maxV) / 2)) * FLIGHT_POSE)
	cam.CFrame = CFrame.lookAt(Vector3.new(0, 0, dist), Vector3.zero)
end

function CreaturePicture.new(parent: Instance, props: { [string]: any }?): Picture
	local root: Frame = make("Frame", {
		Name = "Picture",
		BackgroundColor3 = Color3.new(1, 1, 1), -- white: the gradient alone gives the colour
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(DEFAULT_SIZE, DEFAULT_SIZE),
		ClipsDescendants = true,
	})
	make("UICorner", { CornerRadius = UDim.new(0, CORNER), Parent = root })
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(PanelKit.C.pictureTop, PanelKit.C.pictureBot),
		Parent = root,
	})
	local edge: UIStroke = make("UIStroke", {
		Name = "Accent",
		Color = PanelKit.C.muted,
		Transparency = 0.35,
		Thickness = EDGE,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		BorderStrokePosition = Enum.BorderStrokePosition.Inner,
		Parent = root,
	})
	local vp: ViewportFrame = make("ViewportFrame", {
		Name = "Creature",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Ambient = AMBIENT,
		LightColor = LIGHT,
		LightDirection = LIGHT_DIR,
		Parent = root,
	})
	local cam: Camera = make("Camera", { FieldOfView = FOV, Parent = vp })
	vp.CurrentCamera = cam
	if props then
		local parentProp = props.Parent
		for k, v in props do
			if k ~= "Parent" then
				(root :: any)[k] = v
			end
		end
		if parentProp then
			parent = parentProp
		end
	end
	root.Parent = parent

	local model: Model? = nil
	local key: string? = nil

	local function clear()
		if model then
			model:Destroy()
			model = nil
		end
		key = nil
	end

	local function set(creatureId: string, stage: number)
		local s = CreatureLook.clampStage(stage)
		local k = creatureId .. ":" .. tostring(s)
		if k == key and model then
			return
		end
		clear()
		local m = VirtualGrid.clonePreviewModel(defOf(creatureId), s)
		if not m then
			warn("[CreaturePicture] no preview model (ReplicatedStorage.Assets.Creatures missing?) for " .. k)
			return
		end
		frame(m, cam)
		m.Parent = vp
		model = m
		key = k
	end

	return {
		root = root,
		set = set,
		setAccent = function(color: Color3)
			edge.Color = color
		end,
		clear = clear,
		destroy = function()
			clear()
			root:Destroy()
		end,
	}
end

-- the smallest picture on a list card (section 4a: the biggest thing on its card, at least 72 px)
CreaturePicture.MIN_ON_CARD = 72

return CreaturePicture
