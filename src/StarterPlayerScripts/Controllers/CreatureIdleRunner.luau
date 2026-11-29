--!strict
-- CreatureIdleRunner (#256): client-only idle animation for creature clones.
--
-- attach(model, seed, always?) animates the named parts (Fin, Wing, TailTop, ...) of a clone with
-- the motion table in Shared/CreatureIdle; detach(model) puts them back at rest. The templates in
-- ReplicatedStorage.Assets are never touched: only clones are animated.
--
-- Unanchored parts (flight clones; welded to the anchored Root) get their WeldConstraint swapped
-- for a Weld whose C0 is animated. Anchored parts (aquarium clones) get their CFrame written
-- relative to Root. The hinge is the end of the part nearest the body.
--
-- One shared PreRender loop (runs after the controllers' Heartbeat pose updates). Models beyond
-- CULL_DISTANCE studs or off screen are skipped, unless `always` (viewport cards).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CreatureIdle = require(ReplicatedStorage.Shared.CreatureIdle)

local CULL_DISTANCE = 120
local SCREEN_MARGIN = 0.25 -- fraction of the viewport kept animating beyond the edges
local JOINT_NAME = "IdleJoint"

type Joint = {
	part: BasePart,
	name: string,
	relPos: Vector3, -- part position in Root space at scale0
	relRot: CFrame, -- part rotation in Root space
	hinge: Vector3, -- hinge point in part space at scale0
	axis: Vector3, -- rotation axis in Root space
	sign: number,
	weld: Weld?, -- nil = anchored part, written directly
}

type State = {
	model: Model,
	root: BasePart,
	joints: { Joint },
	scale0: number,
	phase: number,
	always: boolean,
}

local CreatureIdleRunner = {}

local built: { [Model]: State } = setmetatable({}, { __mode = "k" }) :: any -- joints cached per clone
local active: { [Model]: State } = {}
local activeCount = 0
local conn: RBXScriptConnection? = nil

local function isFloatingFx(part: BasePart): boolean
	return part.Name == "Floating"
		or part:GetAttribute("Floating") == true
		or CollectionService:HasTag(part, "Floating")
end

-- end of the part nearest the body, in part space
local function hingeOf(part: BasePart, relPos: Vector3, relRot: CFrame): Vector3
	local toBody = relRot:Inverse() * -relPos
	local ax, ay, az = math.abs(toBody.X), math.abs(toBody.Y), math.abs(toBody.Z)
	local half = part.Size / 2
	if math.max(ax, ay, az) < 1e-4 then
		return Vector3.zero
	end
	if ax >= ay and ax >= az then
		return Vector3.new(math.sign(toBody.X) * half.X, 0, 0)
	elseif ay >= az then
		return Vector3.new(0, math.sign(toBody.Y) * half.Y, 0)
	end
	return Vector3.new(0, 0, math.sign(toBody.Z) * half.Z)
end

local function findWeld(part: BasePart, root: BasePart): WeldConstraint?
	for _, c in part:GetChildren() do
		if c:IsA("WeldConstraint") and (c.Part0 == root or c.Part1 == root) then
			return c
		end
	end
	for _, c in root:GetChildren() do
		if c:IsA("WeldConstraint") and c.Part1 == part then
			return c
		end
	end
	return nil
end

local function build(model: Model, seed: string | number, always: boolean): State?
	local root = model.PrimaryPart
	if not root then
		return nil
	end
	local joints: { Joint } = {}
	local rootCF = root.CFrame
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= root and not isFloatingFx(d) then
			local axis = CreatureIdle.axisOf(d.Name)
			if axis then
				local rel = rootCF:ToObjectSpace(d.CFrame)
				local relPos = rel.Position
				local relRot = rel - relPos
				local weld: Weld? = nil
				local ok = true
				if not d.Anchored then
					local wc = findWeld(d, root)
					if wc then
						wc.Enabled = false
						local w = Instance.new("Weld")
						w.Name = JOINT_NAME
						w.Part0 = root
						w.Part1 = d
						w.C0 = rel
						w.Parent = d
						weld = w
					else
						ok = false -- loose part: leave it still rather than fight physics
					end
				end
				if ok then
					table.insert(joints, {
						part = d,
						name = d.Name,
						relPos = relPos,
						relRot = relRot,
						hinge = hingeOf(d, relPos, relRot),
						axis = axis,
						sign = if CreatureIdle.mirrors(d.Name) and relPos.Z < 0 then -1 else 1,
						weld = weld,
					})
				end
			end
		end
	end
	return {
		model = model,
		root = root,
		joints = joints,
		scale0 = math.max(model:GetScale(), 1e-3),
		phase = CreatureIdle.phaseFor(seed),
		always = always,
	}
end

local function pose(state: State, t: number, rest: boolean)
	local k = math.max(state.model:GetScale(), 1e-3) / state.scale0
	local rootCF = state.root.CFrame
	for _, j in state.joints do
		local relPos = j.relPos * k
		local rel0 = CFrame.new(relPos) * j.relRot
		local rel = rel0
		if not rest then
			local ang = CreatureIdle.angleAt(j.name, t, state.phase) * j.sign
			local p = relPos + j.relRot * (j.hinge * k)
			rel = CFrame.new(p) * CFrame.fromAxisAngle(j.axis, ang) * CFrame.new(-p) * rel0
		end
		local weld = j.weld
		if weld then
			weld.C0 = rel
		else
			j.part.CFrame = rootCF * rel
		end
	end
end

local function visible(state: State, cam: Camera): boolean
	local pos = state.root.Position
	if (pos - cam.CFrame.Position).Magnitude > CULL_DISTANCE then
		return false
	end
	local v = cam:WorldToViewportPoint(pos)
	if v.Z <= 0 then
		return false
	end
	local vp = cam.ViewportSize
	local mx, my = vp.X * SCREEN_MARGIN, vp.Y * SCREEN_MARGIN
	return v.X >= -mx and v.X <= vp.X + mx and v.Y >= -my and v.Y <= vp.Y + my
end

local function step()
	local t = os.clock()
	local cam = workspace.CurrentCamera
	for model, state in active do
		if model.Parent == nil or state.root.Parent == nil then
			active[model] = nil
			activeCount -= 1
		elseif state.always or (cam and visible(state, cam)) then
			pose(state, t, false)
		end
	end
	if activeCount <= 0 and conn then
		conn:Disconnect()
		conn = nil
	end
end

-- Start animating a clone. `seed` (uid or spawn id) gives it its own phase. Call after
-- CreatureLook.apply and after the model is parented.
function CreatureIdleRunner.attach(model: Model, seed: string | number, always: boolean?)
	if active[model] then
		return
	end
	local cached = built[model]
	local state: State
	if cached then
		state = cached
		state.phase = CreatureIdle.phaseFor(seed)
		state.always = always == true
	else
		local fresh = build(model, seed, always == true)
		if not fresh then
			return
		end
		state = fresh
		built[model] = state
	end
	if #state.joints == 0 then
		return
	end
	active[model] = state
	activeCount += 1
	if not conn then
		conn = RunService.PreRender:Connect(step)
	end
end

-- Stop animating and put the parts back at rest (pooled models are reused).
function CreatureIdleRunner.detach(model: Model)
	local state = active[model]
	if not state then
		return
	end
	active[model] = nil
	activeCount -= 1
	if state.root.Parent then
		pose(state, 0, true)
	end
end

return CreatureIdleRunner
