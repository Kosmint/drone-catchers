--!strict
-- TelescopeShot (#354): the Observatory's telescope camera shot. A helper for ObservatoryController
-- (no init/start), everything it makes lives on the caller's trove, so X / Esc / B (the caller
-- cleaning the trove) is a safe exit at any moment.
--   1. intro  : the camera lines up behind the back of the telescope tube, looking along it
--   2. rush   : it shoots along the tube and out of the lens. The FOV narrows, then opens; a dark
--               iris (a ring with a round opening) and speed lines make it feel like a narrow, dark
--               corridor (a part's inside faces don't render, so the tube is sold in screen space)
--   3. rise   : out of the lens and up to the sky view; `onSky` fires (the panel opens)
--   4. stars  : an own star layer for this shot (the flight star field never comes to the base):
--               a SurfaceGui card that rides 220 studs in front of the camera (no edges on any
--               screen shape) over an opaque night backdrop. The stars flare first
--               (big, SurfaceGui Brightness + a Lighting.ExposureCompensation kick, both chosen so
--               the flare also reads by day), then settle in STAR_SETTLE seconds (eyes adjusting).
--               A ColorCorrection night tint is eased in during the shot and removed on close.
--   5. look   : the camera turns with the cursor's offset from the screen centre (dead zone,
--               limited angle, smoothed; the mouse is never locked, the panel stays clickable),
--               with a touch drag (phone) or the right stick (gamepad).

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local UiLayers = require(script.Parent.UiLayers)

local TelescopeShot = {}

local INTRO, RUSH, RISE = 0.6, 0.55, 1.0 -- seconds
local FOV_ENTRY, FOV_RUSH, FOV_SKY = 55, 42, 62
local STAR_SETTLE = 1.2 -- seconds for the flare to settle
local STAR_COUNT, BRIGHT_COUNT = 260, 20
-- the star card rides in front of the camera (so its edges never show, whatever the screen shape);
-- turning the view slides the star field the other way, by exactly the turned angle at that
-- distance, so the stars read as fixed in the sky
local STAR_DISTANCE = 220
local CARD_W, CARD_H = 780, 310 -- studs: FOV 62 at 220 studs is 264 tall; wide enough for 2.5:1
local FIELD_W, FIELD_H = 1.3, 1.4 -- the field is bigger than the card by the largest slide
local RISE_DRIFT = 0.08 -- the stars sink this share of the card while the camera rises
local LOOK_YAW, LOOK_PITCH = math.rad(22), math.rad(12) -- how far the view can turn
local DEAD = 0.12 -- cursor dead zone (share of half the screen)
local LOOK_EASE = 6 -- 1/s, how fast the view follows
local DRAG_RATE = 0.004 -- rad per touch pixel
local STICK_RATE = 1.3 -- rad/s at full right stick
local STICK_DEAD = 0.2
local SPEED_LINES = 22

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

-- screen overlay: the iris (a dark ring with a round opening) and radial speed lines
type Line = { frame: Frame, angle: number, phase: number }

local function buildOverlay(trove: any): (Frame, UIStroke, { Line })
	local sg = trove:Add(make("ScreenGui", {
		Name = "TelescopeTube",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = UiLayers.PanelBackdrop,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	}))
	local iris: Frame = make("Frame", {
		Name = "Iris",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.2, 0.2),
		BackgroundTransparency = 1,
		Visible = false,
	}, sg)
	make("UIAspectRatioConstraint", { AspectRatio = 1, DominantAxis = Enum.DominantAxis.Height }, iris)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, iris)
	local ring: UIStroke = make("UIStroke", {
		Color = Color3.fromRGB(6, 8, 18),
		Thickness = 2000, -- everything outside the opening is dark
		Transparency = 0.04,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, iris)
	local lines: { Line } = {}
	for i = 1, SPEED_LINES do
		local a = (i / SPEED_LINES) * math.pi * 2 + (i % 3) * 0.07
		local l = make("Frame", {
			Name = "SpeedLine",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(0.18, 0, 0, 2),
			Rotation = math.deg(a),
			BackgroundColor3 = Color3.fromRGB(205, 225, 255),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, sg)
		table.insert(lines, { frame = l, angle = a, phase = (i * 0.37) % 1 })
	end
	return iris, ring, lines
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
	onSky: () -> (), -- called once (deferred), when the camera leaves the lens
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

-- Plays the shot. Returns `release(seconds)`: stop steering and fade the night sky, tint and
-- exposure out over `seconds` while the caller tweens the camera back; the caller still owns the
-- trove (cleaning it ends everything at once, also mid-fade).
function TelescopeShot.play(o: Options): (number) -> ()
	local cam, trove = o.cam, o.trove
	local axis = o.lens.LookVector
	local back = o.tubeBack or (o.lens.Position - axis * 11)
	local fromCf, fromFov = cam.CFrame, cam.FieldOfView
	local entryCf = CFrame.lookAt(back - axis * 2.5, back + axis)
	local exitCf = CFrame.lookAt(o.lens.Position + axis * 8, o.lens.Position + axis * 20)
	local skyCf = o.skyCf

	local iris, ring, lines = buildOverlay(trove)
	local starCard, stars, starField, starScale = buildStars(trove)
	stars.Enabled = false

	-- light: a night tint for the shot and the exposure kick of the flare; both put back on clean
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
	local since = 0 -- seconds since the camera left the lens
	local looking = false -- look-around is live (from 60 % of the rise)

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

	local function placeStars(rise: number)
		-- the star card faces the camera; the field slides against the turn (and sinks as we rise)
		starCard.CFrame = view * CFrame.new(0, 0, -STAR_DISTANCE) * CFrame.Angles(0, math.pi, 0)
		starField.Position = UDim2.fromScale(
			-- a left turn (yaw > 0) moves the sky right on screen; looking up (pitch > 0) moves it down
			0.5 + math.tan(yaw) * STAR_DISTANCE / CARD_W,
			0.5 + math.tan(pitch) * STAR_DISTANCE / CARD_H - RISE_DRIFT * rise
		)
	end

	local skyFired = false
	local settled = false
	local renderConn: RBXScriptConnection
	renderConn = trove:Connect(RunService.RenderStepped, function(dt: number)
		t += dt
		if t < INTRO then
			-- 1. behind the tube
			local u = smooth(t / INTRO)
			cam.CFrame = fromCf:Lerp(entryCf, u)
			cam.FieldOfView = fromFov + (FOV_ENTRY - fromFov) * u
			iris.Visible = u > 0.6
			iris.Size = UDim2.fromScale(1.6 - 1.4 * u, 1.6 - 1.4 * u)
			ring.Transparency = 1 - 0.96 * smooth((u - 0.6) / 0.4)
			cc.Brightness = -0.1 * u
			cc.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(170, 185, 255), u)
			return
		end
		if t < INTRO + RUSH then
			-- 2. the rush down the tube (ease-in: it speeds up)
			local u = (t - INTRO) / RUSH
			local e = u * u
			view = entryCf:Lerp(exitCf, e)
			cam.CFrame = view
			cam.FieldOfView = if u < 0.5
				then FOV_ENTRY + (FOV_RUSH - FOV_ENTRY) * smooth(u / 0.5)
				else FOV_RUSH + (FOV_SKY - FOV_RUSH) * smooth((u - 0.5) / 0.5)
			iris.Visible = true
			local opening = 0.2 + 1.6 * e * e -- the lens opening rushes at you
			iris.Size = UDim2.fromScale(opening, opening)
			-- the dark ring fades over the last 30 % (its corners would pop off on a wide screen)
			ring.Transparency = 0.04 + 0.96 * smooth((u - 0.7) / 0.3)
			-- the night sky is already out there: the tube hides the card until the lens
			if u > 0.5 and not stars.Enabled then
				stars.Enabled = true
			end
			if stars.Enabled then
				placeStars(1)
				stars.Brightness = 5
				starScale.Scale = 1.7
			end
			local aspect = cam.ViewportSize.Y / math.max(cam.ViewportSize.X, 1)
			for _, l in lines do
				local phase = (l.phase + u * 2.2) % 1
				local r = 0.06 + phase * 0.5
				l.frame.Position = UDim2.fromScale(0.5 + math.cos(l.angle) * r * aspect, 0.5 + math.sin(l.angle) * r)
				l.frame.BackgroundTransparency = 0.25 + 0.75 * phase
			end
			return
		end
		if not skyFired then
			skyFired = true
			iris.Visible = false
			for _, l in lines do
				l.frame.BackgroundTransparency = 1
			end
			stars.Enabled = true
			task.defer(o.onSky) -- builds the panel: not inside this frame
		end
		since = t - INTRO - RUSH
		-- 3. rise to the sky view
		local base = if since < RISE then exitCf:Lerp(skyCf, smooth(since / RISE)) else skyCf
		if since < RISE then
			cam.FieldOfView = FOV_SKY
		end
		-- 4. stars flare, then settle (eyes adjusting)
		if not settled then
			local k = smooth(since / STAR_SETTLE)
			stars.Brightness = 5 - 4 * k
			starScale.Scale = 1.7 - 0.7 * k
			Lighting.ExposureCompensation = baseExposure + 1.2 * (1 - k)
			cc.Brightness = -0.1 - 0.08 * k
			settled = k >= 1
		end
		-- 5. look around (mouse offset from the centre, touch drag, right stick)
		looking = since > RISE * 0.6
		if looking then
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
		end
		-- turn in the view's own frame (the view looks steeply up, so a world-Y turn would mostly roll)
		view = base * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
		cam.CFrame = view
		placeStars(if since < RISE then 1 - smooth(since / RISE) else 0)
	end)

	-- the close: the camera is the caller's again; the night card rides along and fades out with the
	-- tint and the exposure, so the return opens onto the day instead of cutting to it
	local released = false
	return function(seconds: number)
		if released then
			return
		end
		released = true
		renderConn:Disconnect()
		inputConn:Disconnect()
		iris.Visible = false
		for _, l in lines do
			l.frame.BackgroundTransparency = 1
		end
		local fromExposure = Lighting.ExposureCompensation
		local fromCc = cc.Brightness
		local tintFrom = cc.TintColor
		-- a night veil over the screen (under the HUD) while the camera comes back through the lens and
		-- the tube (ObservatoryController): no day-sky flash, no clipping frames; it dissolves onto the
		-- room on the last, clear stretch. Only if the sky was reached (else we are still indoors).
		local veil: Frame? = nil
		if stars.Enabled then
			local sg = trove:Add(make("ScreenGui", {
				Name = "TelescopeVeil",
				IgnoreGuiInset = true,
				ResetOnSpawn = false,
				DisplayOrder = UiLayers.TelescopeVeil,
				Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
			}))
			local v: Frame = make("Frame", {
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = Color3.new(1, 1, 1),
				BorderSizePixel = 0,
			}, sg)
			make("UIGradient", {
				Rotation = 90,
				Color = ColorSequence.new({
					ColorSequenceKeypoint.new(0, Color3.fromRGB(6, 8, 28)),
					ColorSequenceKeypoint.new(1, Color3.fromRGB(26, 40, 96)),
				}),
			}, v)
			veil = v
		end
		stars.Enabled = false
		local r = 0
		trove:Connect(RunService.RenderStepped, function(dt: number)
			r = math.min(1, r + dt / math.max(seconds, 0.05))
			local k = smooth(r)
			if veil then
				veil.BackgroundTransparency = smooth((r - 0.72) / 0.28)
			end
			cc.Brightness = fromCc * (1 - k)
			cc.TintColor = tintFrom:Lerp(Color3.new(1, 1, 1), k)
			Lighting.ExposureCompensation = fromExposure + (baseExposure - fromExposure) * k
			if r >= 1 then
				trove:Clean()
			end
		end)
	end
end

return TelescopeShot
