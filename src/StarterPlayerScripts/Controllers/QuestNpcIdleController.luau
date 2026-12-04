--!strict
-- QuestNpcIdleController (#472): a gentle idle for the four quest NPCs at the base.
-- The NPC bodies are Part models built in Studio, tagged `QuestNpcModel` (attribute NpcId); the
-- talk prompt sits on a separate `QuestNpc` anchor and never moves. Each NPC bobs a little and sways
-- left/right; when the local player stands close it turns a bit toward them.
-- Cheap on purpose: only NPCs within IDLE_RADIUS of the camera move, at most STEP_RATE times a
-- second, all in one workspace:BulkMoveTo. On Quality.isLow() nothing moves and every NPC is put
-- back in its built pose. Purely visual and client-side.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Quality = require(ReplicatedStorage.Shared.Quality)

local QuestNpcIdleController = {}

local TAG = "QuestNpcModel"
local IDLE_RADIUS = 80 -- studs from the camera
local STEP_RATE = 30 -- updates per second
local BOB_HEIGHT = 0.12 -- studs
local BOB_PERIOD = 2.4 -- seconds
local SWAY_ANGLE = math.rad(4)
local SWAY_PERIOD = 5.3
local LOOK_RADIUS = 14 -- the NPC turns toward a player this close
local LOOK_MAX = math.rad(25)
local LOOK_SPEED = 3 -- how fast the turn follows (per second)

type Npc = {
	parts: { BasePart },
	offsets: { CFrame },
	base: CFrame,
	phase: number,
	look: number,
	moved: boolean,
	conns: { RBXScriptConnection },
}

local npcs: { [Model]: Npc } = {}
local partsBuf: { BasePart } = {}
local cframesBuf: { CFrame } = {}
local acc = 0

-- a small stable number per NPC so they don't bob in step
local function phaseOf(model: Model): number
	local id = model:GetAttribute("NpcId")
	local key = if type(id) == "string" then id else model.Name
	local h = 0
	for i = 1, #key do
		h = (h * 31 + string.byte(key, i)) % 997
	end
	return (h % 13) * 0.37
end

-- the pose the part should have right now (late parts join at their place in the built pose)
local function trackPart(npc: Npc, part: BasePart, pivotNow: CFrame)
	if table.find(npc.parts, part) then
		return
	end
	table.insert(npc.parts, part)
	table.insert(npc.offsets, pivotNow:ToObjectSpace(part.CFrame))
end

local function untrackPart(npc: Npc, part: BasePart)
	local i = table.find(npc.parts, part)
	if i then
		table.remove(npc.parts, i)
		table.remove(npc.offsets, i)
	end
end

local function add(inst: Instance)
	if not inst:IsA("Model") or npcs[inst] then
		return
	end
	local model = inst :: Model
	local base = model:GetPivot()
	local npc: Npc = {
		parts = {},
		offsets = {},
		base = base,
		phase = phaseOf(model),
		look = 0,
		moved = false,
		conns = {},
	}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			trackPart(npc, d, base)
		end
	end
	-- parts that replicate after the model (or are added later) join in the built pose: their
	-- offset is taken against the base pivot while the NPC is at rest (late parts arrive unmoved)
	table.insert(
		npc.conns,
		model.DescendantAdded:Connect(function(d)
			if d:IsA("BasePart") then
				trackPart(npc, d, npc.base)
			end
		end)
	)
	table.insert(
		npc.conns,
		model.DescendantRemoving:Connect(function(d)
			if d:IsA("BasePart") then
				untrackPart(npc, d)
			end
		end)
	)
	npcs[model] = npc
end

local function queue(npc: Npc, pivot: CFrame)
	for i, p in npc.parts do
		table.insert(partsBuf, p)
		table.insert(cframesBuf, pivot * npc.offsets[i])
	end
end

local function flush()
	if #partsBuf > 0 then
		workspace:BulkMoveTo(partsBuf, cframesBuf, Enum.BulkMoveMode.FireCFrameChanged)
		table.clear(partsBuf)
		table.clear(cframesBuf)
	end
end

local function rest(npc: Npc)
	if npc.moved then
		npc.moved = false
		npc.look = 0
		queue(npc, npc.base)
	end
end

local function remove(inst: Instance)
	-- the model left the client's world (its land went back to storage). Put its parts back in the
	-- built pose first, so a returning instance is picked up again by `add` without drift.
	local npc = npcs[inst :: Model]
	if not npc then
		return
	end
	npcs[inst :: Model] = nil
	for _, c in npc.conns do
		c:Disconnect()
	end
	for i, p in npc.parts do
		p.CFrame = npc.base * npc.offsets[i]
	end
end

local function restAll()
	for _, npc in npcs do
		rest(npc)
	end
	flush()
end

-- signed yaw (radians) from the NPC's facing (-Z of the model pivot) to the player, flat on the
-- ground; 0 when the player is behind the NPC (the sign of atan2 flips there and it would twitch)
local function yawTo(base: CFrame, target: Vector3): number
	local rel = base:PointToObjectSpace(target)
	if rel.Z > 0 then
		return 0
	end
	return math.atan2(-rel.X, -rel.Z)
end

local function step(dt: number)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local rootPos = if root and root:IsA("BasePart") then root.Position else nil
	local t = os.clock()
	for _, npc in npcs do
		local basePos = npc.base.Position
		if (basePos - camPos).Magnitude > IDLE_RADIUS then
			rest(npc)
		else
			local target = 0
			if rootPos and (rootPos - basePos).Magnitude < LOOK_RADIUS then
				target = math.clamp(yawTo(npc.base, rootPos), -LOOK_MAX, LOOK_MAX)
			end
			npc.look += (target - npc.look) * math.min(1, dt * LOOK_SPEED)
			local bob = math.sin((t + npc.phase) * 2 * math.pi / BOB_PERIOD) * BOB_HEIGHT
			local sway = math.sin((t + npc.phase) * 2 * math.pi / SWAY_PERIOD) * SWAY_ANGLE
			npc.moved = true
			queue(npc, npc.base * CFrame.new(0, bob, 0) * CFrame.Angles(0, npc.look + sway, 0))
		end
	end
	flush()
end

function QuestNpcIdleController.start()
	-- ClientMain starts controllers before the place has fully replicated: wait, so every NPC model
	-- arrives with all its parts (late parts are still picked up by DescendantAdded)
	if not game:IsLoaded() then
		game.Loaded:Wait()
	end
	for _, inst in CollectionService:GetTagged(TAG) do
		add(inst)
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(add)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(remove)
	Quality.Changed:Connect(function()
		if Quality.isLow() then
			restAll()
		end
	end)
	RunService.Heartbeat:Connect(function(dt: number)
		if Quality.isLow() then
			return
		end
		acc += dt
		if acc < 1 / STEP_RATE then
			return
		end
		local elapsed = acc
		acc = 0
		step(elapsed)
	end)
end

return QuestNpcIdleController
