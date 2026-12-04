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
}

local npcs: { [Model]: Npc } = {}
local partsBuf: { BasePart } = {}
local cframesBuf: { CFrame } = {}
local acc = 0

local function add(inst: Instance)
	if not inst:IsA("Model") or npcs[inst] then
		return
	end
	local base = inst:GetPivot()
	local parts: { BasePart } = {}
	local offsets: { CFrame } = {}
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
			table.insert(offsets, base:ToObjectSpace(d.CFrame))
		end
	end
	if #parts == 0 then
		return
	end
	npcs[inst] = {
		parts = parts,
		offsets = offsets,
		base = base,
		phase = (#inst:GetFullName() % 7) * 0.9, -- NPCs don't bob in step
		look = 0,
		moved = false,
	}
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
	-- the model left the client's world (its land went back to storage); a returning copy comes
	-- from the server in its built pose and is picked up again by `add`
	npcs[inst :: Model] = nil
end

local function restAll()
	for _, npc in npcs do
		rest(npc)
	end
	flush()
end

-- signed yaw (radians) from the NPC's facing to the player, flat on the ground
local function yawTo(base: CFrame, target: Vector3): number
	local rel = base:PointToObjectSpace(target)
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
