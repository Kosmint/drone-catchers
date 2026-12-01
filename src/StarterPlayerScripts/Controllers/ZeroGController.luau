--!strict
-- ZeroGController (Stage 6 #223): zero-g swimming inside any Galaxy Aquarium dome (yours or a
-- plot you are visiting). Only drives the local character.
--
-- Finds domes at Workspace.Plots[*].Aquarium and Workspace.Base.Aquarium; each has a `Center`
-- part (PrimaryPart) at the sphere centre with attributes `Radius` and `FloorY` (world). The
-- entrance faces world -Z unless the Center has an `EntranceDir` (Vector3) attribute or the
-- aquarium has a descendant part named `Entrance`.
--
-- Walking in eases you into zero-g (~0.6 s: gravity fades, the floor spring lifts you off);
-- swimming back out through the doorway eases you back to walking. Movement is client physics
-- on the HumanoidRootPart (Humanoid.PlatformStand + LinearVelocity + AlignOrientation); all the
-- maths (accel/drag, soft walls, floor, pose) is in Shared/ZeroGRules.
--
-- Controls: move = the normal move input (WASD / stick / thumbstick) relative to the camera;
-- up = Space / gamepad A / R2 / touch ▲; down = Ctrl / gamepad B / L2 / touch ▼.
-- Off during flight and launches (not at the base); input is frozen (you hover) while a
-- station panel or the launch console is open.
--
-- Astronaut float (#352, 2026-12-01): while floating, the default `Animate` script is turned off and
-- its tracks fade out (0.3 s), so the fall animation no longer fights the pose; it comes back on
-- release. The pose is written to Motor6D.Transform in character space and turned into each joint's
-- own frame (Motor6D C0 or AnimationConstraint Attachment0 rotation), so the same pose works on R15,
-- R6 and Roblox's newer AnimationConstraint joints: the body leans forward, elbows and
-- knees stay soft, arms and legs paddle slowly (out of phase), and the body rolls a little when
-- you turn. Speed/heading logic (ZeroGRules.pose, lean/yaw) is unchanged.
--
-- Sounds (character-state rule, 2026-12-01): while floating, Roblox's default character sounds on
-- the HumanoidRootPart (Running footsteps, Landing, FreeFalling, ...) are held at volume 0 every
-- frame and restored on release. Instead a quiet loop (Config/Audio loops.ZeroGGlide) fades in only
-- while the player moves.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Audio = require(Shared.Config.Audio)
local ZeroGRules = require(Shared.ZeroGRules)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)

local player = Players.LocalPlayer

local ZeroGController = {}

local P = ZeroGRules.DEFAULTS
local DEFAULT_RADIUS = 22
local SCAN_INTERVAL = 0.5
local TAG = "ZeroG" -- name prefix of the instances this controller adds to the character
local STICK_DEADZONE = 0.2
local TRAIL_RATE = 16

type DomeRef = {
	center: BasePart,
	aquarium: Instance,
	dome: ZeroGRules.Dome, -- refreshed on every scan (attributes may change)
}

-- sounds ------------------------------------------------------------------------
-- names of the default character sounds (RbxCharacterSounds) that must stay silent while floating
local CHARACTER_SOUNDS = {
	Running = true,
	Landing = true,
	FreeFalling = true,
	Jumping = true,
	GettingUp = true,
	Climbing = true,
	Swimming = true,
	Splash = true,
}
local GLIDE_EASE = 3 -- volume follows the target at this rate (1/s)
local GLIDE_MIN_SPEED = 0.08 -- below this share of max speed the glide stays silent

local muted: { [Sound]: number } = {} -- character sound -> its volume before zero-g
local glide: Sound? = nil
local glideVol = 0

local function muteCharacterSounds(hrp: BasePart)
	for _, s in hrp:GetChildren() do
		if s:IsA("Sound") and CHARACTER_SOUNDS[s.Name] then
			if muted[s] == nil then
				muted[s] = s.Volume
			end
			if s.Volume ~= 0 then
				s.Volume = 0 -- every frame: RbxCharacterSounds may set it again
			end
		end
	end
end

local function restoreCharacterSounds()
	for s, vol in muted do
		if s.Parent then
			s.Volume = vol
		end
	end
	table.clear(muted)
end

local function glideSound(): Sound?
	local def = Audio.loops.ZeroGGlide
	if not def or def.id == "" then
		return nil
	end
	local s = glide
	if s and s.Parent then
		return s
	end
	local made = Instance.new("Sound")
	made.Name = "ZeroGGlide"
	made.SoundId = def.id
	made.Looped = true
	made.Volume = 0
	local group = SoundService:FindFirstChild("SFX")
	if group and group:IsA("SoundGroup") then
		made.SoundGroup = group
	end
	made.Parent = SoundService
	glide = made
	return made
end

local function setGlide(target: number, dt: number)
	local s = glideSound()
	if not s then
		return
	end
	glideVol += (target - glideVol) * math.min(1, dt * GLIDE_EASE)
	if glideVol < 0.002 and target == 0 then
		glideVol = 0
	end
	s.Volume = glideVol
	if glideVol > 0 and not s.IsPlaying then
		s:Resume()
	elseif glideVol == 0 and s.IsPlaying then
		s:Pause() -- pause, so the next swim goes on where this one stopped
	end
end

-- dome scan ------------------------------------------------------------------
local domes: { DomeRef } = {}
local scanTimer = math.huge

local function readDome(center: BasePart, aquarium: Instance): ZeroGRules.Dome
	local rAttr = center:GetAttribute("Radius")
	local radius = if typeof(rAttr) == "number" and rAttr == rAttr and rAttr > 4 then rAttr else DEFAULT_RADIUS
	local fAttr = center:GetAttribute("FloorY")
	local floorWorld = if typeof(fAttr) == "number" and fAttr == fAttr then fAttr else center.Position.Y - radius * 0.4
	local entrance = Vector3.new(0, 0, -1)
	local eAttr = center:GetAttribute("EntranceDir")
	local entrancePart = aquarium:FindFirstChild("Entrance", true)
	if typeof(eAttr) == "Vector3" and Vector3.new(eAttr.X, 0, eAttr.Z).Magnitude > 1e-3 then
		entrance = Vector3.new(eAttr.X, 0, eAttr.Z).Unit
	elseif entrancePart and entrancePart:IsA("BasePart") then
		local off = entrancePart.Position - center.Position
		local flat = Vector3.new(off.X, 0, off.Z)
		if flat.Magnitude > 1e-3 then
			entrance = flat.Unit
		end
	end
	return { radius = radius, floorY = floorWorld - center.Position.Y, entranceDir = entrance }
end

local function centerOf(aquarium: Instance): BasePart?
	if aquarium:IsA("Model") and aquarium.PrimaryPart then
		return aquarium.PrimaryPart
	end
	local c = aquarium:FindFirstChild("Center")
	return if c and c:IsA("BasePart") then c else nil
end

-- refs are kept per Center part so the one you are swimming in sees attribute changes
local refs: { [BasePart]: DomeRef } = {}

local function addDome(parent: Instance?, seen: { [BasePart]: boolean })
	local aquarium = parent and parent:FindFirstChild("Aquarium")
	if not aquarium then
		return
	end
	local center = centerOf(aquarium)
	if not center or seen[center] then
		return
	end
	seen[center] = true
	local ref = refs[center]
	if ref then
		ref.aquarium = aquarium
		ref.dome = readDome(center, aquarium)
	else
		ref = { center = center, aquarium = aquarium, dome = readDome(center, aquarium) }
		refs[center] = ref
	end
	table.insert(domes, ref)
end

local function scanDomes()
	table.clear(domes)
	local seen: { [BasePart]: boolean } = {}
	local plots = workspace:FindFirstChild("Plots")
	if plots then
		for _, plot in plots:GetChildren() do
			addDome(plot, seen)
		end
	end
	addDome(workspace:FindFirstChild("Base"), seen)
	for center in refs do
		if not seen[center] then
			refs[center] = nil
		end
	end
end

-- character state --------------------------------------------------------------
-- m: a Motor6D (classic rigs) or an AnimationConstraint (Roblox's newer avatar joints); both have Transform.
-- rot = the joint frame's rotation in Part0 space (Motor6D.C0 / AnimationConstraint.Attachment0.CFrame)
type Joint = { m: Instance, rot: CFrame, inv: CFrame }
type Rig = {
	hum: Humanoid,
	hrp: BasePart,
	attach: Attachment,
	lv: LinearVelocity,
	ao: AlignOrientation,
	trail: ParticleEmitter,
	joints: { [string]: Joint },
	animate: LocalScript?, -- the character's default Animate script, turned off while floating
	animateWasEnabled: boolean,
}

local rig: Rig? = nil
local current: DomeRef? = nil
local alpha = 0
local target = 0
local vel = Vector3.zero
local lastOut = Vector3.zero
local yaw = 0
local clock = 0

local openPanels: { [string]: boolean } = {}
local touchUp: InputObject? = nil
local touchDown: InputObject? = nil

-- touch buttons -----------------------------------------------------------------
local buttonsGui: ScreenGui? = nil

local function makeButton(name: string, text: string): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.AnchorPoint = Vector2.new(0.5, 1)
	b.BackgroundColor3 = Color3.fromRGB(15, 22, 42)
	b.BackgroundTransparency = 0.35
	b.AutoButtonColor = true
	b.Text = text
	b.TextColor3 = Color3.fromRGB(235, 245, 255)
	b.TextScaled = true
	b.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = b
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = Color3.fromRGB(140, 220, 255)
	s.Transparency = 0.35
	s.Thickness = 2
	s.Parent = b
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0.24, 0)
	pad.PaddingBottom = UDim.new(0.24, 0)
	pad.Parent = b
	return b
end

-- place the buttons stacked above the default touch jump button (same maths as Roblox's
-- TouchJump: 70 px on small screens, 120 px otherwise)
local function layoutButtons()
	local gui = buttonsGui
	local cam = workspace.CurrentCamera
	if not gui or not cam then
		return
	end
	local vp = cam.ViewportSize
	local small = math.min(vp.X, vp.Y) <= 500
	local jump = if small then 70 else 120
	local size = if small then 46 else 60
	local gap = if small then 8 else 12
	local jumpTop = if small then jump + 20 else jump * 1.75
	local centerFromRight = jump * 1.5 - 10 - jump / 2
	local up = gui:FindFirstChild("Up") :: TextButton?
	local down = gui:FindFirstChild("Down") :: TextButton?
	if down then
		down.Size = UDim2.fromOffset(size, size)
		down.Position = UDim2.new(1, -centerFromRight, 1, -(jumpTop + gap))
	end
	if up then
		up.Size = UDim2.fromOffset(size, size)
		up.Position = UDim2.new(1, -centerFromRight, 1, -(jumpTop + gap * 2 + size))
	end
end

local function hookHold(button: TextButton, isUp: boolean)
	button.InputBegan:Connect(function(input: InputObject)
		local t = input.UserInputType
		if t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1 then
			if isUp then
				touchUp = input
			else
				touchDown = input
			end
		end
	end)
end

local function buildButtons(): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = "ZeroGButtons"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	gui.Enabled = false
	local up = makeButton("Up", "▲")
	up.Parent = gui
	local down = makeButton("Down", "▼")
	down.Parent = gui
	hookHold(up, true)
	hookHold(down, false)
	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

local function setButtonsVisible(visible: boolean)
	local want = visible and UserInputService.TouchEnabled
	if want and not buttonsGui then
		buttonsGui = buildButtons()
		layoutButtons()
	end
	local gui = buttonsGui
	if gui and gui.Enabled ~= want then
		gui.Enabled = want
		if not want then
			touchUp, touchDown = nil, nil
		end
	end
end

-- input --------------------------------------------------------------------------
local function typing(): boolean
	return UserInputService:GetFocusedTextBox() ~= nil
end

local function padDown(key: Enum.KeyCode): boolean
	return UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, key)
end

local function verticalInput(): number
	local u = 0
	if touchUp then
		u += 1
	end
	if touchDown then
		u -= 1
	end
	if not typing() then
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
			u += 1
		end
		if
			UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
		then
			u -= 1
		end
	end
	if UserInputService.GamepadEnabled then
		if padDown(Enum.KeyCode.ButtonA) or padDown(Enum.KeyCode.ButtonR2) then
			u += 1
		end
		if padDown(Enum.KeyCode.ButtonB) or padDown(Enum.KeyCode.ButtonL2) then
			u -= 1
		end
	end
	return math.clamp(u, -1, 1)
end

-- (forward, right) in -1..1: the Humanoid's MoveDirection (set by the default controls for
-- keyboard, gamepad and the touch thumbstick), else WASD / left stick read directly
local function moveInput(hum: Humanoid, cam: Camera): (number, number)
	local md = hum.MoveDirection
	if md.Magnitude > 0.01 then
		local look = cam.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 1e-3 then
			local upv = cam.CFrame.UpVector
			flat = Vector3.new(upv.X, 0, upv.Z)
		end
		if flat.Magnitude < 1e-3 then
			return 0, 0
		end
		flat = flat.Unit
		local right = Vector3.new(-flat.Z, 0, flat.X)
		return md:Dot(flat), md:Dot(right)
	end
	local f, r = 0, 0
	if not typing() then
		if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then
			f += 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then
			f -= 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then
			r += 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then
			r -= 1
		end
	end
	if f == 0 and r == 0 and UserInputService.GamepadEnabled then
		for _, s in UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1) do
			if s.KeyCode == Enum.KeyCode.Thumbstick1 and s.Position.Magnitude > STICK_DEADZONE then
				f, r = s.Position.Y, s.Position.X
			end
		end
	end
	return f, r
end

local function inputFrozen(): boolean
	if next(openPanels) ~= nil then
		return true
	end
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local console = pg and pg:FindFirstChild("LaunchConsole")
	return console ~= nil and console:IsA("ScreenGui") and console.Enabled
end

-- astronaut float pose (R15 + R6) -----------------------------------------------
-- logical joint -> { R15 part, R15 motor } / { R6 part, R6 motor }
local R15_JOINTS: { [string]: { string } } = {
	root = { "LowerTorso", "Root" },
	waist = { "UpperTorso", "Waist" },
	neck = { "Head", "Neck" },
	lShoulder = { "LeftUpperArm", "LeftShoulder" },
	rShoulder = { "RightUpperArm", "RightShoulder" },
	lElbow = { "LeftLowerArm", "LeftElbow" },
	rElbow = { "RightLowerArm", "RightElbow" },
	lHip = { "LeftUpperLeg", "LeftHip" },
	rHip = { "RightUpperLeg", "RightHip" },
	lKnee = { "LeftLowerLeg", "LeftKnee" },
	rKnee = { "RightLowerLeg", "RightKnee" },
}
local R6_JOINTS: { [string]: { string } } = {
	root = { "HumanoidRootPart", "RootJoint" },
	neck = { "Torso", "Neck" },
	lShoulder = { "Torso", "Left Shoulder" },
	rShoulder = { "Torso", "Right Shoulder" },
	lHip = { "Torso", "Left Hip" },
	rHip = { "Torso", "Right Hip" },
}

local BODY_TILT = 0.32 -- rad: the body leans forward like an astronaut, not upright
local ROLL_PER_YAW = 0.16 -- rad of roll per rad/s of turning
local ROLL_MAX = 0.32
local ROLL_EASE = 4

local function findJoints(char: Model): { [string]: Joint }
	local out: { [string]: Joint } = {}
	local hum = char:FindFirstChildOfClass("Humanoid")
	local map: { [string]: { string } } = if hum and hum.RigType == Enum.HumanoidRigType.R6
		then R6_JOINTS
		else R15_JOINTS
	for key, where in map do
		local part = char:FindFirstChild(where[1])
		local m = part and part:FindFirstChild(where[2])
		local rot: CFrame? = nil
		if m and m:IsA("Motor6D") then
			rot = m.C0.Rotation
		elseif m and m:IsA("AnimationConstraint") then
			local a0 = m.Attachment0
			rot = if a0 then a0.CFrame.Rotation else CFrame.identity
		end
		if m and rot then
			out[key] = { m = m, rot = rot, inv = rot:Inverse() }
		end
	end
	return out
end

-- writes a rotation given in the parent part's axes (X right, Y up, -Z forward: the torso for the
-- shoulders/hips, the upper limb for elbows/knees) into the joint's own frame
local function setJoint(jt: Joint?, rx: number, ry: number, rz: number)
	if jt then
		(jt.m :: any).Transform = jt.inv * CFrame.Angles(rx, ry, rz) * jt.rot
	end
end

local roll = 0
local lastYaw: number? = nil

local function applyPose(r: Rig, k: number, t: number, speedT: number, dt: number)
	local j = r.joints
	-- slow, out-of-phase paddling; a bit bigger while swimming
	local paddle = math.sin(t * 1.3) * (0.16 + 0.24 * speedT)
	local kick = math.sin(t * 1.9 + 0.8) * (0.08 + 0.18 * speedT)
	local arm = 0.75 - 0.35 * speedT -- arms out to the sides, swept back a little when fast
	local breathe = math.sin(t * 0.8)

	-- turning wobble: roll into the turn, eased
	local yawRate = 0
	if lastYaw and dt > 0 then
		local dy = (yaw - lastYaw + math.pi) % (2 * math.pi) - math.pi
		yawRate = dy / dt
	end
	lastYaw = yaw
	local rollTarget = math.clamp(yawRate * ROLL_PER_YAW, -ROLL_MAX, ROLL_MAX)
	roll += (rollTarget - roll) * math.min(1, dt * ROLL_EASE)

	-- forward lean + slow sway (root), the head looks up to keep facing forward
	local tilt = BODY_TILT + 0.04 * breathe
	setJoint(j.root, -tilt * k, 0, (roll + math.sin(t * 0.7) * 0.05) * k)
	setJoint(j.waist, 0.04 * breathe * k, math.sin(t * 0.6) * 0.06 * k, 0)
	setJoint(j.neck, tilt * 0.7 * k, 0, 0)

	setJoint(j.lShoulder, (0.15 + paddle) * k, 0, -arm * k)
	setJoint(j.rShoulder, (0.15 - paddle) * k, 0, arm * k)
	setJoint(j.lElbow, (0.35 + 0.12 * math.sin(t * 1.3 + 0.6)) * k, 0, 0)
	setJoint(j.rElbow, (0.35 - 0.12 * math.sin(t * 1.3 + 0.6)) * k, 0, 0)

	setJoint(j.lHip, (0.25 + kick) * k, 0, -0.08 * k)
	setJoint(j.rHip, (0.1 - kick) * k, 0, 0.08 * k)
	setJoint(j.lKnee, (-0.55 - 0.1 * math.sin(t * 1.9 + 0.8)) * k, 0, 0)
	setJoint(j.rKnee, (-0.35 + 0.1 * math.sin(t * 1.9 + 0.8)) * k, 0, 0)
end

local function clearPose(r: Rig)
	for _, jt in r.joints do
		if jt.m.Parent then
			(jt.m :: any).Transform = CFrame.identity
		end
	end
end

-- the default Animate script would play the fall animation over the pose: off while floating
local function holdAnimate(r: Rig, char: Model)
	local anim = char:FindFirstChild("Animate")
	if anim and anim:IsA("LocalScript") then
		r.animate = anim
		r.animateWasEnabled = anim.Enabled
		anim.Enabled = false
	end
	local animator = r.hum:FindFirstChildOfClass("Animator")
	if animator then
		for _, track in animator:GetPlayingAnimationTracks() do
			track:Stop(0.3)
		end
	end
end

local function restoreAnimate(r: Rig)
	local anim = r.animate
	r.animate = nil
	if anim and anim.Parent and r.animateWasEnabled then
		anim.Enabled = true -- the script restarts and picks up the walking state
	end
end

-- engage / release -------------------------------------------------------------
local function makeTrail(attach: Attachment): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = TAG .. "Trail"
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.Color = ColorSequence.new(Color3.fromRGB(150, 230, 255), Color3.fromRGB(205, 160, 255))
	e.LightEmission = 1
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.28),
		NumberSequenceKeypoint.new(1, 0),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Lifetime = NumberRange.new(0.8, 1.4)
	e.Speed = NumberRange.new(0.3, 0.9)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Drag = 2
	e.Rate = 0
	e.LockedToPart = false
	e.Parent = attach
	return e
end

local function engage(ref: DomeRef, char: Model, hum: Humanoid, hrp: BasePart): Rig
	local attach = Instance.new("Attachment")
	attach.Name = TAG .. "Attachment"
	attach.Parent = hrp

	local lv = Instance.new("LinearVelocity")
	lv.Name = TAG .. "Velocity"
	lv.Attachment0 = attach
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	lv.MaxForce = math.max(hrp.AssemblyMass, 1) * 450 -- > gravity, < enough to shove through walls
	lv.VectorVelocity = hrp.AssemblyLinearVelocity
	lv.Parent = hrp

	local ao = Instance.new("AlignOrientation")
	ao.Name = TAG .. "Align"
	ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
	ao.Attachment0 = attach
	ao.RigidityEnabled = false
	ao.Responsiveness = 9
	ao.MaxTorque = 1e6
	ao.MaxAngularVelocity = 5
	ao.Parent = hrp

	local look = hrp.CFrame.LookVector
	yaw = math.atan2(-look.X, -look.Z)
	ao.CFrame = CFrame.fromEulerAnglesYXZ(0, yaw, 0)

	local r: Rig = {
		hum = hum,
		hrp = hrp,
		attach = attach,
		lv = lv,
		ao = ao,
		trail = makeTrail(attach),
		joints = findJoints(char),
		animate = nil,
		animateWasEnabled = false,
	}
	holdAnimate(r, char)
	roll, lastYaw = 0, nil
	rig = r
	current = ref
	vel = hrp.AssemblyLinearVelocity
	lastOut = vel
	alpha = 0
	target = 1
	hum.PlatformStand = true
	return r
end

local function release()
	local r = rig
	rig = nil
	current = nil
	alpha, target = 0, 0
	setButtonsVisible(false)
	restoreCharacterSounds()
	glideVol = 0
	local g = glide
	if g and g.IsPlaying then
		g.Volume = 0
		g:Pause()
	end
	if not r then
		return
	end
	if r.hum.Parent then
		r.hum.PlatformStand = false -- before Animate restarts, so it starts from a clean state
	end
	restoreAnimate(r)
	roll, lastYaw = 0, nil
	clearPose(r)
	r.trail.Enabled = false
	r.lv:Destroy()
	r.ao:Destroy()
	local trail = r.trail
	trail.Parent = nil
	r.attach:Destroy()
	trail:Destroy()
	if r.hum.Parent then
		r.hum.PlatformStand = false
	end
end

-- per frame -----------------------------------------------------------------------
local function blocked(hrp: BasePart): boolean
	return FlightController.state.active or not ExpeditionController.isAtBase() or hrp.Anchored
end

local function findDomeAt(pos: Vector3): DomeRef?
	for _, ref in domes do
		local c = ref.center
		if c.Parent and ZeroGRules.isInside(pos - c.Position, ref.dome, P) then
			return ref
		end
	end
	return nil
end

local function update(dt: number)
	clock += dt
	scanTimer += dt
	if scanTimer >= SCAN_INTERVAL then
		scanTimer = 0
		scanDomes()
	end

	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local hrpInst = char and char:FindFirstChild("HumanoidRootPart")
	local hrp = if hrpInst and hrpInst:IsA("BasePart") then hrpInst else nil
	if not hum or not hrp or hum.Health <= 0 or blocked(hrp) then
		release()
		return
	end

	local r = rig
	if r and (r.hrp ~= hrp or not r.lv.Parent or not r.ao.Parent) then
		release() -- new character or something removed our constraints
		r = nil
	end
	local ref = current
	if ref and not ref.center.Parent then
		release()
		r, ref = nil, nil
	end

	if not r or not ref then
		local found = findDomeAt(hrp.Position)
		if not found then
			return
		end
		r, ref = engage(found, char :: Model, hum, hrp), found
	end
	local rg: Rig, dm: DomeRef = r :: Rig, ref :: DomeRef

	local d = dm.dome
	local rel = hrp.Position - dm.center.Position
	if rel.Magnitude > d.radius + 1 or rel.Y < d.floorY - 1 then
		release() -- clearly outside (e.g. teleported by the server): back to walking at once
		return
	end
	if target > 0 and ZeroGRules.shouldExit(rel, d, P) then
		target = 0
	elseif target == 0 and ZeroGRules.isInside(rel, d, P) then
		target = 1
	end
	alpha = ZeroGRules.stepAlpha(alpha, target, dt, P)
	if alpha <= 0 and target == 0 then
		release()
		return
	end
	setButtonsVisible(target > 0)

	-- if physics stopped us (a wall, another player), follow the real velocity
	local actual = hrp.AssemblyLinearVelocity
	if (actual - lastOut).Magnitude > 4 then
		vel = actual
	end

	local wish = Vector3.zero
	local cam = workspace.CurrentCamera
	if cam and not inputFrozen() then
		local f, rr = moveInput(hum, cam)
		wish = ZeroGRules.wish(cam.CFrame.LookVector, cam.CFrame.RightVector, f, rr, verticalInput())
	end
	vel = ZeroGRules.step(vel, wish, rel, d, dt, alpha, P)
	local speed = vel.Magnitude
	local out = vel + Vector3.yAxis * ZeroGRules.bob(clock, speed, alpha, P)
	rg.lv.VectorVelocity = out
	lastOut = out

	local lean
	yaw, lean = ZeroGRules.pose(vel, yaw, alpha, P)
	rg.ao.CFrame = CFrame.fromEulerAnglesYXZ(-lean, yaw, 0)

	-- the avatar can finish loading after a respawn and replace the limbs: re-find the joints
	if scanTimer == 0 then
		local stale = next(rg.joints) == nil
		for _, jt in rg.joints do
			if not jt.m.Parent then
				stale = true
				break
			end
		end
		if stale then
			clearPose(rg)
			rg.joints = findJoints(char :: Model)
		end
	end
	local k = ZeroGRules.ease(alpha)
	local speedT = math.clamp(speed / P.maxSpeed, 0, 1)
	applyPose(rg, k, clock, speedT, dt)
	rg.trail.Rate = TRAIL_RATE * speedT * k

	-- no footsteps while floating; a soft glide only while moving
	muteCharacterSounds(hrp)
	local def = Audio.loops.ZeroGGlide
	local glideTarget = if def and speedT > GLIDE_MIN_SPEED then def.volume * speedT * k else 0
	setGlide(glideTarget, dt)
end

-- lifecycle ---------------------------------------------------------------------
function ZeroGController.init()
	BaseEvents.StationOpened:Connect(function(id: string)
		openPanels[id] = true
	end)
	BaseEvents.StationClosed:Connect(function(id: string)
		openPanels[id] = nil
	end)
end

function ZeroGController.start()
	scanDomes()
	scanTimer = 0

	UserInputService.InputEnded:Connect(function(input: InputObject)
		if input == touchUp then
			touchUp = nil
		end
		if input == touchDown then
			touchDown = nil
		end
	end)
	player.CharacterAdded:Connect(function()
		release()
	end)
	player.CharacterRemoving:Connect(function()
		release()
	end)
	local viewportConn: RBXScriptConnection? = nil
	local function bindCamera()
		if viewportConn then
			viewportConn:Disconnect()
			viewportConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			viewportConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutButtons)
		end
		layoutButtons()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
	bindCamera()

	-- before physics, so the constraints use this frame's targets
	local warned = false
	RunService.PreSimulation:Connect(function(dt: number)
		local ok, err = pcall(update :: any, dt)
		if not ok then
			if not warned then
				warned = true
				warn("[ZeroGController] " .. tostring(err))
			end
			pcall(release)
		end
	end)
end

return ZeroGController
