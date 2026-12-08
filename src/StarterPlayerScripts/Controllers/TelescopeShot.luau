--!strict
-- TelescopeShot (#354, reworked #806): the Observatory's telescope camera shot. A helper for
-- ObservatoryController (no init/start), everything it makes lives on the caller's trove, so
-- X / Esc / B (the caller cleaning the trove) is a safe exit at any moment.
--   1. close  : the camera eases up behind the eyepiece while a round lens frame (a dark vignette
--               with a circular opening, sized from the shorter screen side) closes in and the
--               screen dims
--   2. open   : at full dim the view cuts to the sky, `onSky` fires (the panel opens), and the lens
--               frame opens straight onto the sky. Total OPEN_SECONDS.
--   3. stars  : an own star layer for this shot (the flight star field never comes to the base):
--               a SurfaceGui card that rides 220 studs in front of the camera (no edges on any
--               screen shape) over an opaque night backdrop. The stars settle quietly in
--               STAR_SETTLE seconds. A ColorCorrection night tint is eased in and removed on close.
--   4. look   : the camera turns with the cursor's offset from the screen centre (dead zone,
--               limited angle, smoothed; the mouse is never locked, the panel stays clickable),
--               with a touch drag (phone) or the right stick (gamepad).
--   5. return : `release(seconds, onCut)`: the lens frame closes and dims, `onCut` puts the
--               player's camera back while it is dark, the frame opens on the room.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local UiLayers = require(script.Parent.UiLayers)

local TelescopeShot = {}

local CLOSE_SECONDS, OPEN_SECONDS = 0.7, 0.65 -- seconds (the sky is live from the cut: 1.35 s total)
local FOV_ENTRY, FOV_SKY = 55, 62
local STOP_SHORT, CLEARANCE = 3.5, 2 -- studs
local STAR_SETTLE = 0.8 -- seconds for the quiet star settle
local STAR_COUNT, BRIGHT_COUNT = 260, 20
local LENS_MIN = 0.45 -- the closed lens opening, as a share of the shorter screen side
local LENS_MAX = 2.4 -- the open lens opening, as a share of the longer screen side
-- the star card rides in front of the camera (so its edges never show, whatever the screen shape);
-- turning the view slides the star field the other way, by exactly the turned angle at that
-- distance, so the stars read as fixed in the sky
local STAR_DISTANCE = 220
local CARD_W, CARD_H = 780, 310 -- studs: FOV 62 at 220 studs is 264 tall; wide enough for 2.5:1
local FIELD_W, FIELD_H = 1.3, 1.4 -- the field is bigger than the card by the largest slide
local LOOK_YAW, LOOK_PITCH = math.rad(22), math.rad(12) -- how far the view can turn
local DEAD = 0.12 -- cursor dead zone (share of half the screen)
local LOOK_EASE = 6 -- 1/s, how fast the view follows
local DRAG_RATE = 0.004 -- rad per touch pixel
local STICK_RATE = 1.3 -- rad/s at full right stick
local STICK_DEAD = 0.2

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function make(class: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(class)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

-- the lens frame: a dark ring with a round opening (sized from the shorter screen side so it stays
-- round on every aspect ratio) and a full-screen dim under it
type Lens = { set: (open: number, dim: number) -> () }

local function buildLens(trove: any, cam: Camera): Lens
	local sg = trove:Add(make("ScreenGui", {
		Name = "TelescopeLens",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = UiLayers.PanelBackdrop,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	}))
	local dim: Frame = make("Frame", {
		Name = "Dim",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(4, 6, 14),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
	}, sg)
	local iris: Frame = make("Frame", {
		Name = "Iris",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = 1,
		Visible = false,
	}, sg)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, iris)
	make("UIStroke", {
		Color = Color3.fromRGB(6, 8, 18),
		Thickness = 2000, -- everything outside the opening is dark
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, iris)
	local lens: Lens = {
		-- open 1 = the lens is wide open (nothing shows); dim 1 = fully dark
		set = function(open: number, dimmed: number)
			local vp = cam.ViewportSize
			local lo = math.min(vp.X, vp.Y) * LENS_MIN
			local hi = math.max(vp.X, vp.Y) * LENS_MAX
			local d = lo + (hi - lo) * math.clamp(open, 0, 1)
			iris.Size = UDim2.fromOffset(d, d)
			iris.Visible = open < 1
			dim.BackgroundTransparency = 1 - math.clamp(dimmed, 0, 1)
			dim.Visible = dimmed > 0
		end,
	}
	-- start wide open: the stroke is laid out a frame late, so a size-0 iris would flash solid dark
	lens.set(1, 0)
	return lens
end

-- the star layer: a card in front of the camera, a night backdrop and a sliding field of dots
local function buildStars(trove: any): (Part, SurfaceGui, Frame, UIScale)
	local card: Part = trove:Add(make("Part", {
		Name = "TelescopeStars",
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Transparency = 1,
		Size = Vector3.new(CARD_W, CARD_H, 0.05),
		Parent = workspace,
	}))
	local sg: SurfaceGui = make("SurfaceGui", {
		Face = Enum.NormalId.Front,
		LightInfluence = 0,
		Brightness = 1,
		SizingMode = Enum.SurfaceGuiSizingMode.FixedSize,
		CanvasSize = Vector2.new(CARD_W * 3, CARD_H * 3),
		AlwaysOnTop = false,
		ResetOnSpawn = false,
	}, card)
	-- an opaque night backdrop (the same deep blue by day or night): darker overhead, a faint glow
	-- toward the horizon
	local back = make("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
	}, sg)
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(8, 11, 38)),
			ColorSequenceKeypoint.new(0.55, Color3.fromRGB(18, 28, 84)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(38, 58, 128)),
		}),
	}, back)
	local field = make("Frame", {
		Name = "Field",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(FIELD_W, FIELD_H),
		BackgroundTransparency = 1,
	}, sg)
	local scale: UIScale = make("UIScale", { Scale = 1 }, field)
	local rng = Random.new(1354)
	for i = 1, STAR_COUNT do
		local bright = i <= BRIGHT_COUNT
		local px = if bright then rng:NextInteger(6, 10) else rng:NextInteger(2, 4)
		local warm = rng:NextNumber() < 0.18
		local star = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(rng:NextNumber(0.02, 0.98), rng:NextNumber(0.02, 0.98)),
			Size = UDim2.fromOffset(px, px),
			BackgroundColor3 = if warm then Color3.fromRGB(255, 236, 200) else Color3.fromRGB(235, 242, 255),
			BackgroundTransparency = if bright then 0 else rng:NextNumber(0, 0.35),
			BorderSizePixel = 0,
		}, field)
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, star)
		if bright then
			-- a soft four-point sparkle on the brightest ones
			for _, rot in { 0, 90 } do
				make("Frame", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromOffset(px * 5, 1),
					Rotation = rot,
					BackgroundColor3 = Color3.fromRGB(235, 242, 255),
					BackgroundTransparency = 0.45,
					BorderSizePixel = 0,
				}, star)
			end
		end
	end
	return card, sg, field, scale
end

export type Options = {
	cam: Camera,
	trove: any, -- the caller's trove: cleaning it ends the shot at once and puts everything back
	lens: CFrame, -- Lens.SkyCam (looks out of the telescope)
	tubeBack: Vector3?, -- the back end of the tube (else 11 studs behind the lens)
	skyCf: CFrame, -- the final sky view
	onSky: () -> (), -- called once (deferred), once the view cuts to the sky
	panel: (() -> GuiObject?)?, -- the cursor doesn't steer while it is over this (clicking the panel)
}

local function deadZone(v: number): number
	return math.sign(v) * math.clamp((math.abs(v) - DEAD) / (1 - DEAD), 0, 1)
end

local function isGamepad(t: Enum.UserInputType): boolean
	return t.Value >= Enum.UserInputType.Gamepad1.Value and t.Value <= Enum.UserInputType.Gamepad8.Value
end

local function over(g: GuiObject?, m: Vector2): boolean
	if not (g and g.Visible) then
		return false
	end
	local p, sz = g.AbsolutePosition, g.AbsoluteSize
	-- GetMouseLocation includes the top bar inset; the panel's ScreenGui doesn't ignore it
	local inset = game:GetService("GuiService"):GetGuiInset()
	local x, y = m.X - inset.X, m.Y - inset.Y
	return x >= p.X and x <= p.X + sz.X and y >= p.Y and y <= p.Y + sz.Y
end

-- Plays the shot. Returns `release(seconds, onCut)`: stop steering; the lens frame closes and dims,
-- `onCut` (the caller puts the player's camera back) runs while it is dark, the night sky, tint and
-- exposure go away, and the frame opens on the room. The caller still owns the trove (cleaning it
-- ends everything at once, also mid-return).
function TelescopeShot.play(o: Options): (number, () -> ()) -> ()
	local cam, trove = o.cam, o.trove
	local axis = o.lens.LookVector
	local back = o.tubeBack or (o.lens.Position - axis * 11)
	local fromCf, fromFov = cam.CFrame, cam.FieldOfView
	-- the camera eases toward the eyepiece, looking AT it (level horizon), and stops short of it and
	-- of any part on the way (a raycast keeps it >= CLEARANCE studs from geometry)
	local fromPos = fromCf.Position
	local toEye = back - fromPos
	local dist = toEye.Magnitude
	local dir = if dist > 0.01 then toEye / dist else axis
	local stopDist = math.max(dist - STOP_SHORT, 0)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	local ch = Players.LocalPlayer.Character
	rp.FilterDescendantsInstances = if ch then { ch } else {}
	local hit = workspace:Raycast(fromPos, dir * stopDist, rp)
	if hit then
		stopDist = math.max(hit.Distance - CLEARANCE, 0)
	end
	local entryCf = CFrame.lookAt(fromPos + dir * stopDist, back)
	local skyCf = o.skyCf

	local rawLens = buildLens(trove, cam)
	local lastOpen, lastDim = 1, 0
	local lens: Lens = {
		set = function(open: number, dim: number)
			lastOpen, lastDim = open, dim
			rawLens.set(open, dim)
		end,
	}
	local starCard, stars, starField, starScale = buildStars(trove)
	stars.Enabled = false

	-- light: a night tint for the shot and a small exposure kick; both put back on clean
	local cc: ColorCorrectionEffect = trove:Add(make("ColorCorrectionEffect", {
		Name = "TelescopeTint",
		TintColor = Color3.new(1, 1, 1),
		Brightness = 0,
		Contrast = 0,
	}, Lighting))
	local baseExposure = Lighting.ExposureCompensation
	trove:Add(function()
		Lighting.ExposureCompensation = baseExposure
	end)

	local t = 0
	local looking = false -- look-around is live (once the sky is open)

	-- look-around input
	local dragYaw, dragPitch = 0, 0
	local stick = Vector2.zero
	local inputConn = trove:Connect(UserInputService.InputChanged, function(input: InputObject, processed: boolean)
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			stick = Vector2.new(input.Position.X, input.Position.Y)
		elseif looking and input.UserInputType == Enum.UserInputType.Touch and not processed then
			dragYaw = math.clamp(dragYaw - input.Delta.X * DRAG_RATE, -LOOK_YAW, LOOK_YAW)
			dragPitch = math.clamp(dragPitch - input.Delta.Y * DRAG_RATE, -LOOK_PITCH, LOOK_PITCH)
		end
	end)
	trove:Connect(UserInputService.GamepadDisconnected, function()
		stick = Vector2.zero
	end)
	local yaw, pitch = 0, 0
	local view = cam.CFrame

	local function placeStars()
		-- the star card faces the camera; the field slides against the turn
		starCard.CFrame = view * CFrame.new(0, 0, -STAR_DISTANCE) * CFrame.Angles(0, math.pi, 0)
		starField.Position = UDim2.fromScale(
			-- a left turn (yaw > 0) moves the sky right on screen; looking up (pitch > 0) moves it down
			0.5 + math.tan(yaw) * STAR_DISTANCE / CARD_W,
			0.5 + math.tan(pitch) * STAR_DISTANCE / CARD_H
		)
	end

	local skyFired = false
	local panelFired = false
	local sinceSky = 0
	local renderConn: RBXScriptConnection
	renderConn = trove:Connect(RunService.RenderStepped, function(dt: number)
		t += dt
		if t < CLOSE_SECONDS then
			-- 1. the camera eases up behind the eyepiece; the lens closes and the screen dims
			local u = smooth(t / CLOSE_SECONDS)
			cam.CFrame = fromCf:Lerp(entryCf, u)
			cam.FieldOfView = fromFov + (FOV_ENTRY - fromFov) * u
			lens.set(1 - u, smooth((u - 0.4) / 0.35)) -- fully dark before the camera is close
			cc.Brightness = -0.1 * u
			cc.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(170, 185, 255), u)
			return
		end
		if not skyFired then
			-- the cut, under full dim: straight to the sky view
			skyFired = true
			stars.Enabled = true
			cam.FieldOfView = FOV_SKY
			looking = true
		end
		sinceSky = t - CLOSE_SECONDS
		if not panelFired and sinceSky >= OPEN_SECONDS * 0.2 then
			panelFired = true -- the panel opens as the sky starts to show, not over black
			task.defer(o.onSky) -- builds the panel: not inside this frame
		end
		-- 2. the lens opens onto the sky
		local u = smooth(sinceSky / OPEN_SECONDS)
		lens.set(u, 1 - smooth(sinceSky / (OPEN_SECONDS * 0.7)))
		-- 3. the stars settle quietly
		local k = smooth(sinceSky / STAR_SETTLE)
		stars.Brightness = 2 - k
		starScale.Scale = 1.15 - 0.15 * k
		Lighting.ExposureCompensation = baseExposure + 0.4 * (1 - k)
		cc.Brightness = -0.1 - 0.08 * k
		-- 4. look around (mouse offset from the centre, touch drag, right stick)
		local mouseYaw, mousePitch = 0, 0
		-- the cursor steers on any PC (also right after the E key opened the panel); a phone or a
		-- gamepad as the last input leaves it alone (a stray cursor would fight the drag/stick).
		-- Over the panel it holds still, so reaching for a button doesn't swing the view.
		local last = UserInputService:GetLastInputType()
		if UserInputService.MouseEnabled and last ~= Enum.UserInputType.Touch and not isGamepad(last) then
			local m = UserInputService:GetMouseLocation()
			local panel = o.panel and o.panel()
			if not over(panel, m) then
				local vp = cam.ViewportSize
				local nx = (m.X - vp.X / 2) / math.max(vp.X / 2, 1)
				local ny = (m.Y - vp.Y / 2) / math.max(vp.Y / 2, 1)
				mouseYaw = -deadZone(nx) * LOOK_YAW
				mousePitch = -deadZone(ny) * LOOK_PITCH
			end
		end
		if stick.Magnitude > STICK_DEAD then
			dragYaw = math.clamp(dragYaw - stick.X * STICK_RATE * dt, -LOOK_YAW, LOOK_YAW)
			dragPitch = math.clamp(dragPitch + stick.Y * STICK_RATE * dt, -LOOK_PITCH, LOOK_PITCH)
		end
		local ty = math.clamp(mouseYaw + dragYaw, -LOOK_YAW, LOOK_YAW)
		local tp = math.clamp(mousePitch + dragPitch, -LOOK_PITCH, LOOK_PITCH)
		local f = 1 - math.exp(-LOOK_EASE * dt)
		yaw += (ty - yaw) * f
		pitch += (tp - pitch) * f
		-- turn in the view's own frame (the view looks steeply up, so a world-Y turn would mostly roll)
		view = skyCf * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
		cam.CFrame = view
		placeStars()
	end)

	-- the return: the lens closes and dims, the camera is the caller's again (onCut) while it is
	-- dark, then the lens opens on the room. Works at any moment, also before the sky was reached.
	local released = false
	return function(seconds: number, onCut: () -> ())
		if released then
			return
		end
		released = true
		renderConn:Disconnect()
		inputConn:Disconnect()
		local half = math.max(seconds, 0.1) / 2
		local fromOpen, fromDim = lastOpen, lastDim
		local r = 0
		local cut = false
		trove:Connect(RunService.RenderStepped, function(dt: number)
			r += dt
			if r < half then
				local u = smooth(r / half)
				lens.set(fromOpen * (1 - u), fromDim + (1 - fromDim) * u)
				return
			end
			if not cut then
				cut = true
				stars.Enabled = false
				cc.Brightness = 0
				cc.TintColor = Color3.new(1, 1, 1)
				Lighting.ExposureCompensation = baseExposure
				local ok = pcall(onCut)
				if not ok then
					warn("[TelescopeShot] return cut failed")
				end
			end
			local u = smooth((r - half) / half)
			lens.set(u, 1 - u)
			if r >= half * 2 then
				trove:Clean()
			end
		end)
	end
end

return TelescopeShot
