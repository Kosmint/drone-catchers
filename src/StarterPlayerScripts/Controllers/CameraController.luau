--!strict
-- CameraController: base camera (Roblox default) and the 2.5D side-view flight
-- camera (Scriptable, narrow FOV, lead + exponential smoothing, shake).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Balance = require(ReplicatedStorage.Shared.Config.Balance)
local Rocket = require(ReplicatedStorage.Shared.Config.Rocket)
local DataController = require(script.Parent.DataController)

local F = Balance.flight

local CameraController = {}

local inFlight = false
local focus = Vector3.zero -- smoothed look target on the flight plane
local shakeAmount = 0
local rng = Random.new()
local savedFov = 70

local function distance(): number
	-- distance at which `viewHeight` studs fill the screen vertically
	return (F.viewHeight / 2) / math.tan(math.rad(F.fov / 2))
end

local function shakeEnabled(): boolean
	local data = DataController.get()
	return not (data and data.settings and data.settings.shake == false)
end

function CameraController.enterFlight(target: Vector3)
	local cam = workspace.CurrentCamera
	inFlight = true
	focus = target
	shakeAmount = 0
	savedFov = cam.FieldOfView
	cam.CameraType = Enum.CameraType.Scriptable
	cam.FieldOfView = F.fov
	CameraController.updateFlight(0, target)
end

-- target = drone position + velocity lead (computed by the caller)
function CameraController.updateFlight(dt: number, target: Vector3)
	if not inFlight then
		return
	end
	local cam = workspace.CurrentCamera
	local k = 1 - math.exp(-F.cameraSmoothing * dt)
	focus = focus:Lerp(target, if dt == 0 then 1 else k)

	local offset = Vector3.zero
	if shakeAmount > 0 then
		if shakeEnabled() then
			local s = shakeAmount * 1.4
			offset = Vector3.new(rng:NextNumber(-s, s), rng:NextNumber(-s, s), 0)
		end
		shakeAmount = math.max(0, shakeAmount - dt * 1.6)
	end

	local look = focus + offset
	-- slightly above the plane so tops of models read (style guide: tilt toward camera)
	local eye = look + Vector3.new(0, distance() * 0.06, distance())
	cam.CFrame = CFrame.lookAt(eye, look)
end

function CameraController.shake(amount: number)
	shakeAmount = math.max(shakeAmount, amount)
end

-- Mood (#59): narrow (negative) or widen the flight FOV by `deg` on top of Balance.flight.fov.
-- Ignored outside flight (the base camera keeps its own FOV).
function CameraController.setFovOffset(deg: number)
	if not inFlight then
		return
	end
	workspace.CurrentCamera.FieldOfView = F.fov + math.clamp(deg, -10, 10)
end

-- Stage 4 ascent camera (contract #150, #154). AscentController calls enterAscent when the
-- rocket lifts off, updateAscent every frame (focus = rocket, then the separated drone; during
-- the blend = the flight camera target), and ExpeditionController calls blendToFlight at deploy.
-- The ascent shot is side-on like the flight camera: it eases in from the base camera, follows
-- the rocket up, narrows the FOV and the framed height toward the flight view, and the blend
-- carries the camera's framing of the drone into the flight scene (no cut), then enterFlight.
local ASCENT_INTRO = 0.9 -- s: base camera -> ascent shot
local ASCENT_END_FOV = 40 -- the blend narrows the rest of the way to F.fov
local ASCENT_FOLLOW = 8 -- focus smoothing (1/s); AscentController already leads the focus
local ASCENT_TILT = -0.16 -- view direction Y for the whole climb (camera low, looking up)
-- (#801) one fixed, close frame on the rocket for the whole climb (no pull-back, no look-down);
-- the rocket sits in the upper part of the frame with its flame and smoke trail below it
local ASCENT_AIM_DROP = 0.16 -- fraction of the frame the aim point sits below the rocket
local ASCENT_NOSE_MARGIN = 0.08 -- fraction of the visible height kept free above the rocket's nose

local ascent = {
	active = false,
	blending = false,
	t = 0, -- s since enterAscent
	duration = Rocket.ascentSeconds, -- ascent length (frame/FOV ramps)
	yaw = 0, -- rad: side the camera films from (0 = +Z, like the flight camera)
	padY = 0, -- pad top Y (rocket base at lift-off)
	rocket = nil :: Model?,
	camD = 60, -- camera distance, fixed in enterAscent (the safety cast only pulls it in)
	fov = 40, -- FOV that keeps the frame height at camD
	frame0 = 40, -- studs framed vertically at lift-off (from the rocket's height)
	vis = 40, -- studs really visible vertically with the chosen camD and FOV
	noseFromPivot = 0, -- rocket nose height above its pivot
	fromCF = CFrame.identity, -- base camera at enterAscent
	fromFov = 70,
	baseFov = 70, -- restored by exitAscent / exitFlight
	baseType = Enum.CameraType.Custom,
	focus = Vector3.zero, -- smoothed look target
	raw = Vector3.zero, -- last focus passed in
	-- blend
	blendT = 0,
	blendDur = 1.2,
	blendEye = Vector3.zero, -- eye/look/FOV at the blend start, relative to `blendAnchor`
	blendLook = Vector3.zero,
	blendFov = 40,
	blendAnchor = Vector3.zero, -- flight target at the blend start
}

local function smooth01(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- aim point for a target at `look`; the aim drop eases in as it clears the pad
local function ascentAim(look: Vector3, frame: number, noseY: number?): Vector3
	local w = smooth01((look.Y - ascent.padY) / (frame * 0.6))
	local drop = frame * ASCENT_AIM_DROP * w
	if noseY then
		-- noseY is the rocket's real nose height (follow lag included); keep it at least
		-- ASCENT_NOSE_MARGIN of the frame below the top edge (the aim may rise above `look`)
		drop = math.min(drop, (0.5 - ASCENT_NOSE_MARGIN) * frame - (noseY - look.Y))
	end
	return look - Vector3.yAxis * drop
end

local function visibleHeight(camD: number, fov: number): number
	return 2 * camD * math.tan(math.rad(fov / 2))
end

-- the wanted eye direction and length from `aim`, lifted above the pad BEFORE any obstruction
-- test, so the plaza floor is never on the cast line
local function ascentEyeVector(aim: Vector3, yaw: number, d: number): (Vector3, number)
	local dir = Vector3.new(math.sin(yaw), ASCENT_TILT, math.cos(yaw)).Unit
	local wantEye = aim + dir * d
	local minY = ascent.padY + 4
	if wantEye.Y < minY then
		wantEye = Vector3.new(wantEye.X, minY, wantEye.Z)
	end
	local toEye = wantEye - aim
	return toEye.Unit, toEye.Magnitude
end

-- distance from `aim` along `dir` (up to `len`) to the first visible base part; `len` if clear
local function clearDistance(aim: Vector3, dir: Vector3, len: number, radius: number?): number
	local params = RaycastParams.new()
	-- non-collide decor (boards, signs) counts too; only near-invisible parts are skipped below
	local ignore: { Instance } = {}
	local rocket = ascent.rocket
	if rocket then
		-- the rocket's folder also holds its effects and the cloud layer
		table.insert(ignore, rocket.Parent or rocket)
	end
	local char = Players.LocalPlayer.Character
	if char then
		table.insert(ignore, char)
	end
	for _ = 1, 8 do
		params.FilterDescendantsInstances = ignore
		-- fat cast: the near plane can't clip a board edge
		local hit = workspace:Spherecast(aim, radius or 1.5, dir * len, params)
		if not hit then
			return len
		end
		if hit.Instance.Transparency < 0.6 then
			return math.max(4, hit.Distance - 0.5)
		end
		table.insert(ignore, hit.Instance) -- see-through part: look past it
	end
	return len
end

-- true if a visible part sits within `radius` of `eye` (a clear neighbourhood, not just a clear line)
local function eyeCrowded(eye: Vector3, radius: number): boolean
	local ignore: { Instance } = {}
	local rocket = ascent.rocket
	if rocket then
		table.insert(ignore, rocket.Parent or rocket)
	end
	local char = Players.LocalPlayer.Character
	if char then
		table.insert(ignore, char)
	end
	local params = OverlapParams.new()
	params.FilterDescendantsInstances = ignore
	params.FilterType = Enum.RaycastFilterType.Exclude
	for _, part in workspace:GetPartBoundsInRadius(eye, radius, params) do
		if part.Transparency < 0.6 then
			return true
		end
	end
	return false
end

-- the side-on ascent pose around `look`: one fixed distance and FOV for the whole climb (chosen in
-- enterAscent). The per-frame cast is only a safety net: it pulls in at once, never eases out.
local function ascentPose(look: Vector3): (CFrame, number)
	local rk = ascent.rocket
	local noseY = if rk and rk.Parent then rk:GetPivot().Position.Y + ascent.noseFromPivot else nil
	local aim = ascentAim(look, ascent.vis, noseY)
	local dir, fullD = ascentEyeVector(aim, ascent.yaw, ascent.camD)
	local clear = clearDistance(aim, dir, fullD)
	if clear < fullD then
		ascent.camD = math.max(4, ascent.camD * clear / fullD)
		-- keep the frame height: raise the FOV as the distance shrinks
		ascent.fov = math.clamp(math.deg(2 * math.atan((ascent.frame0 / 2) / ascent.camD)), ASCENT_END_FOV, 70)
		ascent.vis = visibleHeight(ascent.camD, ascent.fov)
	end
	return CFrame.lookAt(aim + dir * math.min(fullD, clear), aim), ascent.fov
end

-- Pick the framing once: try yaws around CameraYaw at several rocket heights; keep the yaw whose
-- smallest clear distance is largest (ties: first = closest to CameraYaw).
-- Returns yaw, camD, fov (fov raised when camD < d so the frame height stays the same).
-- Only small yaws (<= 45 degrees: the flight blend comes from the default side). Crowding is solved by
-- moving the camera in (down to 0.45 d), not by turning. Best smallest clear distance wins; near-ties
-- (within 10 %) go to the yaw closest to CameraYaw (the list is ordered closest first).
local CANDIDATE_YAWS = { 0, 15, -15, 30, -30, 45, -45 }
local CANDIDATE_HEIGHTS = { 0, 10, 20, 40, 80 }
local FRAMING_RADIUS = 3
local MIN_FRAMING = 0.45
local function chooseFraming(pivot: Vector3, baseYaw: number, frame: number): (number, number, number)
	local d = (frame / 2) / math.tan(math.rad(ASCENT_END_FOV / 2))
	local floorD = d * MIN_FRAMING
	local function minClearFor(yaw: number): number
		local minClear = d
		for _, h in CANDIDATE_HEIGHTS do
			local aim = ascentAim(pivot + Vector3.yAxis * h, frame)
			local dir, fullD = ascentEyeVector(aim, yaw, d)
			-- wide probe (r 3), then shorten until the eye has a clear neighbourhood
			local clear = clearDistance(aim, dir, fullD, FRAMING_RADIUS)
			while clear > floorD and eyeCrowded(aim + dir * clear, FRAMING_RADIUS) do
				clear -= 2
			end
			if clear < floorD or eyeCrowded(aim + dir * clear, FRAMING_RADIUS) then
				return 0 -- blocked even at the closest allowed distance
			end
			minClear = math.min(minClear, clear * d / fullD)
		end
		return minClear
	end
	local baseMin = minClearFor(baseYaw)
	local bestYaw, bestMin = baseYaw, baseMin
	-- the default yaw wins unless it is blocked
	if baseMin < d * 0.9 then
		local mins: { number } = {}
		local top = 0
		for i, off in CANDIDATE_YAWS do
			mins[i] = if off == 0 then baseMin else minClearFor(baseYaw + math.rad(off))
			top = math.max(top, mins[i])
		end
		if top >= floorD then
			for i, off in CANDIDATE_YAWS do
				if mins[i] >= top * 0.9 then
					bestYaw, bestMin = baseYaw + math.rad(off), mins[i]
					break
				end
			end
		end
	end
	-- nothing within 45 degrees reaches 0.45 d: default yaw at 0.45 d, the safety cast does the rest
	local camD = if bestMin >= floorD then math.clamp(bestMin - 0.5, floorD, d) else floorD
	local fov = math.clamp(math.deg(2 * math.atan((frame / 2) / camD)), ASCENT_END_FOV, 70)
	return bestYaw, camD, fov
end

-- pad top (the models' pivots sit at the base, so use the bounding-box bottom) and lift-off frame
local function rocketGeometry(rocket: Model): (number, number, number)
	local cf, size = rocket:GetBoundingBox()
	return cf.Position.Y - size.Y / 2, math.clamp(size.Y * 2.2, 24, 90), size.Y
end

type Chosen = { rocket: Model, yaw: number, camD: number, fov: number }
local chosen: Chosen? = nil

-- Pick the framing for a rocket standing on its pad, before anything reads the camera side
-- (cloud layer, debris). Writes the rocket's CameraYaw attribute (degrees) and returns it.
function CameraController.chooseAscentFraming(rocket: Model): number
	ascent.rocket = rocket
	ascent.padY, ascent.frame0 = rocketGeometry(rocket)
	local base = rocket:GetAttribute("CameraYaw")
	local baseYaw = math.rad(if typeof(base) == "number" then base else 0)
	local yaw, camD, fov = chooseFraming(rocket:GetPivot().Position, baseYaw, ascent.frame0)
	chosen = { rocket = rocket, yaw = yaw, camD = camD, fov = fov }
	rocket:SetAttribute("CameraYaw", math.deg(yaw))
	return math.deg(yaw)
end

-- (#803) hide the local character while the ascent camera is close to it (otherwise the head
-- fills the screen); fully hidden within 4 studs, fully shown beyond 8
local hiddenChar: Model? = nil
local function setCharHidden(amount: number)
	local char = Players.LocalPlayer.Character
	if hiddenChar and hiddenChar ~= char then
		for _, d in hiddenChar:GetDescendants() do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = 0
			end
		end
		hiddenChar = nil
	end
	if not char or (amount == 0 and hiddenChar == nil) then
		return
	end
	hiddenChar = if amount > 0 then char else nil
	for _, d in char:GetDescendants() do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = amount
		end
	end
end

local function hideCharNearCamera(eye: Vector3)
	local char = Players.LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		setCharHidden(1 - math.clamp(((root.Position - eye).Magnitude - 4) / 4, 0, 1))
	end
end

function CameraController.enterAscent(rocket: Model?)
	local cam = workspace.CurrentCamera
	if not ascent.active then
		ascent.baseFov = cam.FieldOfView
		ascent.baseType = cam.CameraType
	end
	ascent.active = true
	ascent.blending = false
	ascent.t = 0
	ascent.fromCF = cam.CFrame
	ascent.fromFov = cam.FieldOfView
	ascent.frame0 = 40
	ascent.vis = 40
	ascent.noseFromPivot = 0
	ascent.camD, ascent.fov = 60, ASCENT_END_FOV
	ascent.yaw = 0
	ascent.rocket = rocket
	ascent.padY = -1e9
	if rocket then
		-- AscentController picks the framing before building the clouds; pick here if it didn't
		if not (chosen and chosen.rocket == rocket) then
			CameraController.chooseAscentFraming(rocket)
		end
		local c = chosen :: Chosen
		ascent.padY, ascent.frame0 = rocketGeometry(rocket)
		ascent.yaw, ascent.camD, ascent.fov = c.yaw, c.camD, c.fov
		-- the real visible height at the chosen framing (camD < d with the FOV capped at 70)
		ascent.vis = visibleHeight(c.camD, c.fov)
		local bbCF, bbSize = rocket:GetBoundingBox()
		ascent.noseFromPivot = bbCF.Position.Y + bbSize.Y / 2 - rocket:GetPivot().Position.Y
		local secs = rocket:GetAttribute("AscentSeconds")
		if typeof(secs) == "number" and secs > 0 then
			ascent.duration = secs
		end
		ascent.focus = rocket:GetPivot().Position
	else
		ascent.focus = cam.Focus.Position
	end
	ascent.raw = ascent.focus
	cam.CameraType = Enum.CameraType.Scriptable
end

-- target = what to film this frame (rocket / drone; during the blend: the flight camera target)
function CameraController.updateAscent(dt: number, target: Vector3)
	if not ascent.active or inFlight then
		return
	end
	local cam = workspace.CurrentCamera
	if ascent.blending then
		ascent.blendT += dt
		local s = smooth01(ascent.blendT / ascent.blendDur)
		-- start = the ascent framing carried along with the target; end = the flight pose
		local d = distance()
		local endEye = target + Vector3.new(0, d * 0.06, d)
		local delta = target - ascent.blendAnchor
		local eye = (ascent.blendEye + delta):Lerp(endEye, s)
		local look = (ascent.blendLook + delta):Lerp(target, s)
		cam.CFrame = CFrame.lookAt(eye, look)
		cam.FieldOfView = ascent.blendFov + (F.fov - ascent.blendFov) * s
		if ascent.blendT >= ascent.blendDur then
			-- exitFlight restores the base FOV that enterFlight saves here
			ascent.active, ascent.blending = false, false
			cam.FieldOfView = ascent.baseFov
			CameraController.enterFlight(target)
		end
		return
	end

	ascent.t += dt
	ascent.raw = target
	local k = 1 - math.exp(-ASCENT_FOLLOW * dt)
	ascent.focus = ascent.focus:Lerp(target, k)
	local shot, fov = ascentPose(ascent.focus)
	local intro = smooth01(ascent.t / ASCENT_INTRO)
	if intro < 1 then
		-- ease out of the base camera (position, rotation and FOV) so lift-off never pops
		cam.CFrame = ascent.fromCF:Lerp(shot, intro)
		cam.FieldOfView = ascent.fromFov + (fov - ascent.fromFov) * intro
	else
		cam.CFrame = shot
		cam.FieldOfView = fov
	end
	hideCharNearCamera(cam.CFrame.Position)
	-- shake (ignition, a coughing engine): a small camera-space jitter that fades out
	if shakeAmount > 0 then
		if shakeEnabled() then
			local s = shakeAmount * 1.4
			cam.CFrame *= CFrame.new(rng:NextNumber(-s, s), rng:NextNumber(-s, s), 0)
		end
		shakeAmount = math.max(0, shakeAmount - dt * 1.6)
	end
end

-- Carry the ascent framing into the flight camera over `seconds` (Rocket.blendSeconds). The
-- drone keeps its spot on screen when the camera moves from the launch pad sky to the flight
-- plane; AscentController keeps calling updateAscent(dt, flight target) until it is done.
function CameraController.blendToFlight(seconds: number, flightTarget: Vector3)
	setCharHidden(0)
	if not ascent.active or seconds <= 0 then
		local cam = workspace.CurrentCamera
		if ascent.active then
			ascent.active = false
			cam.FieldOfView = ascent.baseFov
		end
		CameraController.enterFlight(flightTarget)
		return
	end
	local cam = workspace.CurrentCamera
	-- the ascent camera relative to the drone it was filming, moved onto the flight target
	local shift = flightTarget - ascent.raw
	ascent.blending = true
	ascent.blendT = 0
	ascent.blendDur = seconds
	ascent.blendAnchor = flightTarget
	ascent.blendEye = cam.CFrame.Position + shift
	ascent.blendLook = ascent.focus + shift
	-- the teleport into flight space happens under the cloud deck: start at most at the end FOV,
	-- a wider view would show past the edges of the flight backdrop
	ascent.blendFov = math.min(cam.FieldOfView, ASCENT_END_FOV)
	CameraController.updateAscent(0, flightTarget)
end

function CameraController.isAscent(): boolean
	return ascent.active
end

function CameraController.isAscentBlending(): boolean
	return ascent.active and ascent.blending
end

-- The ascent is over. In flight: make sure exitFlight restores the base FOV (not the ascent
-- one). Otherwise (the launch was aborted): hand the camera back to the character.
function CameraController.exitAscent()
	setCharHidden(0)
	if not ascent.active and not inFlight then
		return
	end
	local wasActive = ascent.active
	ascent.active, ascent.blending = false, false
	if inFlight then
		if wasActive then
			savedFov = ascent.baseFov
		end
		return
	end
	local cam = workspace.CurrentCamera
	cam.FieldOfView = ascent.baseFov
	cam.CameraType = ascent.baseType
	local char = Players.LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum then
		cam.CameraSubject = hum
	end
end

-- the smoothed flight look target (the exit dive holds the camera exactly here, #357)
function CameraController.flightFocus(): Vector3
	return focus
end

function CameraController.exitFlight()
	if not inFlight then
		return
	end
	inFlight = false
	local cam = workspace.CurrentCamera
	cam.FieldOfView = savedFov
	cam.CameraType = Enum.CameraType.Custom
	local char = Players.LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum then
		cam.CameraSubject = hum
	end
end

function CameraController.isFlight(): boolean
	return inFlight
end

return CameraController
