--!strict
-- TechUnlockController (Stage 9 #337): the Propulsion Tech unlock cinematic, about 4 s, skippable.
-- WorkshopController calls play(techId) after BuyTech said ok (the server already saved the tech;
-- this is only the show). Camera on the pad rocket (slow orbit + push in), a white flash, the
-- rocket swaps to the tech's model (Config/Tech rocketModel, else rocketFallback) with a pop, a
-- sting (a Config/Celebrations tier sound, no new ids) and a banner "Chapter N unlocked".
-- Any click / tap / key skips to the end. The camera and the pad rocket are always put back.
-- Assets.Rockets.T3 is in the place (lead, Studio v372); rocketFallback (T2) only guards a missing model.
-- After the show the pad rocket stays T3: Config/Rocket gives the tech its own tier (tierFor(engine, tech)).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Tech = require(Shared.Config.Tech)
local Chapters = require(Shared.Config.Chapters)
local Celebrations = require(Shared.Config.Celebrations)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local PlotLocator = require(Controllers.PlotLocator)
local ModalState = require(script.Parent.ModalState)
local UiLayers = require(script.Parent.UiLayers)

local TechUnlockController = {}

local DISPLAY_NAME = "RocketDisplay" -- PadRocketController's pad rocket
local BAR_OUT = 400 -- px the letterbox bars grow past the safe area (notch phones)
local SKIP_AFTER = 0.3 -- seconds before a press counts as a skip (the INSTALL click itself)

local C = {
	fg = Color3.fromRGB(237, 244, 255),
	amber = Color3.fromRGB(255, 184, 77),
	cyan = Color3.fromRGB(57, 213, 255),
	shade = Color3.fromRGB(8, 13, 24),
}

local playing = false

function TechUnlockController.isPlaying(): boolean
	return playing
end

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function rocketTemplate(t: Tech.Tech): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rockets = assets and assets:FindFirstChild("Rockets")
	if not rockets then
		return nil
	end
	local m = rockets:FindFirstChild(t.rocketModel) or rockets:FindFirstChild(t.rocketFallback)
	return if m and m:IsA("Model") then m else nil
end

local function padDisplay(): Model?
	local root = PlotLocator.root()
	local pad = root and root:FindFirstChild("LaunchPad")
	local d = pad and pad:FindFirstChild(DISPLAY_NAME)
	return if d and d:IsA("Model") then d else nil
end

local function setHidden(m: Model, hidden: boolean)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

-- Horizontal direction from the rocket to the launch tower (Studio scenery, no fixed name): the
-- parts around the pad that reach above the rocket's middle, weighted by size. nil = none found.
local function towerDir(display: Model, center: Vector3, height: number): Vector3?
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = { display }
	local char = Players.LocalPlayer.Character
	if char then
		table.insert(exclude, char)
	end
	params.FilterDescendantsInstances = exclude
	local sum = Vector3.zero
	for _, p in workspace:GetPartBoundsInRadius(center, height * 1.2, params) do
		local top = p.Position.Y + p.Size.Y * 0.5
		local off = Vector3.new(p.Position.X - center.X, 0, p.Position.Z - center.Z)
		-- any part above the rocket's middle would block the view (tower beams, a nearby station)
		if top > center.Y and off.Magnitude > 1 then
			sum += off.Unit * math.min(p.Size.X * p.Size.Y * p.Size.Z, 5000)
		end
	end
	return if sum.Magnitude > 1e-3 then sum.Unit else nil
end

local function buildGui(t: Tech.Tech, trove: any): (Frame, TextLabel, TextLabel, Frame)
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	local sg = trove:Add(make("ScreenGui", {
		Name = "TechUnlock",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ClipToDeviceSafeArea = false,
		DisplayOrder = UiLayers.CinematicTop,
	}, pg))
	-- letterbox bars: the inner edge stays at 10 %, the rest grows outward past the safe area
	for _, top in { true, false } do
		make("Frame", {
			AnchorPoint = Vector2.new(0.5, if top then 0 else 1),
			Position = if top then UDim2.new(0.5, 0, 0, -BAR_OUT) else UDim2.new(0.5, 0, 1, BAR_OUT),
			Size = UDim2.new(1, 2 * BAR_OUT, 0.1, BAR_OUT),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BorderSizePixel = 0,
		}, sg)
	end
	local flash = make("Frame", {
		Name = "Flash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 5,
	}, sg)
	local banner = make("Frame", {
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.13),
		Size = UDim2.fromScale(0.8, 0.16),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, sg)
	make("UISizeConstraint", { MaxSize = Vector2.new(760, 140) }, banner)
	local chapter = Chapters.list[t.chapter]
	local title = make("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.6),
		Font = Enum.Font.GothamBlack,
		Text = string.upper(t.name) .. " INSTALLED",
		TextColor3 = C.amber,
		TextScaled = true,
		TextTransparency = 1,
		TextStrokeColor3 = C.shade,
		TextStrokeTransparency = 1,
		ZIndex = 3,
	}, banner)
	local sub = make("TextLabel", {
		Name = "Subtitle",
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0, 0.62),
		Size = UDim2.fromScale(1, 0.38),
		Font = Enum.Font.GothamBold,
		Text = string.format("CHAPTER %d  ·  %s  UNLOCKED", t.chapter, string.upper(chapter and chapter.name or "")),
		TextColor3 = C.cyan,
		TextScaled = true,
		TextTransparency = 1,
		TextStrokeColor3 = C.shade,
		TextStrokeTransparency = 1,
		ZIndex = 3,
	}, banner)
	make("TextLabel", {
		Name = "Skip",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -12),
		Size = UDim2.fromOffset(220, 26),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		Text = if UserInputService.TouchEnabled then "Tap to skip" else "Click to skip",
		TextColor3 = C.fg,
		TextTransparency = 0.35,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 4,
	}, sg)
	return flash, title, sub, banner
end

-- Plays the unlock show for `techId`; returns when it ends (or was skipped).
function TechUnlockController.play(techId: string)
	local t = Tech.byId[techId]
	if not t or playing then
		return
	end
	playing = true
	local trove = Trove.new()
	local cfg = Tech.cinematic
	local cam = workspace.CurrentCamera
	local saved = { type = cam.CameraType, cf = cam.CFrame, fov = cam.FieldOfView, subject = cam.CameraSubject }

	local savedTouch = GuiService.TouchControlsEnabled

	local display: Model? = nil
	-- the show runs in a pcall: whatever happens, the cleanup below restores camera + pad rocket
	local showOk, showErr = pcall(function()
		display = padDisplay()
		ModalState.cover("techUnlock")
		GuiService.TouchControlsEnabled = false
		local tpl = rocketTemplate(t)
		local pivot: CFrame? = if display then display:GetPivot() else nil
		local size = if display then display:GetExtentsSize() else Vector3.new(10, 30, 10)
		local height = math.max(size.Y, 8)
		local center = if pivot then pivot.Position + Vector3.new(0, height * 0.45, 0) else nil

		local flash, title, sub = buildGui(t, trove)

		local swapped = false
		local newRocket: Model? = nil
		local function swap()
			if swapped then
				return
			end
			swapped = true
			AudioController.play(Celebrations.forTier(cfg.stingTier).sound)
			flash.BackgroundTransparency = 0.1
			TweenService:Create(flash, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 }):Play()
			for _, lbl in { title, sub } do
				TweenService:Create(lbl, TweenInfo.new(0.4), { TextTransparency = 0, TextStrokeTransparency = 0.4 })
					:Play()
			end
			if display and tpl and pivot then
				setHidden(display, true)
				local m = tpl:Clone()
				for _, d in m:GetDescendants() do
					if d:IsA("BasePart") then
						d.Anchored = true
						d.CanCollide = false
						d.CanQuery = false
						d.CanTouch = false
					end
				end
				m.Name = "TechUnlockRocket"
				m:PivotTo(pivot)
				m.Parent = workspace
				trove:Add(m)
				newRocket = m
				-- pop in: small -> overshoot -> 1 (Model:ScaleTo keeps the pivot)
				local okScale = pcall(function()
					m:ScaleTo(0.7)
				end)
				if okScale then
					local start = os.clock()
					trove:Connect(RunService.RenderStepped, function()
						local k = math.clamp((os.clock() - start) / 0.45, 0, 1)
						local s = if k < 0.6
							then 0.7 + 0.45 * smooth(k / 0.6)
							else 1.15 - 0.15 * smooth((k - 0.6) / 0.4)
						if newRocket and newRocket.Parent then
							pcall(function()
								(newRocket :: Model):ScaleTo(s)
							end)
						end
					end)
				end
			end
		end

		-- camera: slow orbit around the pad rocket while pushing in (only when the rocket is there)
		local startedAt = os.clock()
		if center then
			cam.CameraType = Enum.CameraType.Scriptable
			local radius0, radius1 = height * 2.2, height * 1.5
			-- orbit on the side away from the launch tower so it never stands in front of the rocket;
			-- no tower found: start from where the player's camera was
			local tower = if display then towerDir(display, center, height) else nil
			local yaw0 = if tower
				then math.atan2(-tower.X, -tower.Z) - 0.45
				else math.atan2(saved.cf.Position.X - center.X, saved.cf.Position.Z - center.Z)
			trove:Connect(RunService.RenderStepped, function()
				local k = (os.clock() - startedAt) / cfg.seconds
				local e = smooth(k)
				local yaw = yaw0 + 0.9 * e
				local r = radius0 + (radius1 - radius0) * e
				local eye = center + Vector3.new(math.sin(yaw) * r, height * (0.15 + 0.2 * (1 - e)), math.cos(yaw) * r)
				cam.CFrame = CFrame.lookAt(eye, center + Vector3.new(0, height * 0.1 * e, 0))
				cam.FieldOfView = 55 - 8 * e
			end)
		end

		local skipped = false
		-- any press skips, movement keys (WASD) too, on purpose: a player who wants to move on is not
		-- held in a cutscene (the result is shown for a moment anyway, see below)
		trove:Connect(UserInputService.InputBegan, function(input: InputObject)
			if os.clock() - startedAt < SKIP_AFTER then
				return
			end
			local ty = input.UserInputType
			if
				ty == Enum.UserInputType.MouseButton1
				or ty == Enum.UserInputType.Touch
				or ty == Enum.UserInputType.Keyboard
				or ty == Enum.UserInputType.Gamepad1
			then
				skipped = true
			end
		end)

		while not skipped and os.clock() - startedAt < cfg.seconds do
			if not swapped and os.clock() - startedAt >= cfg.swapAt then
				swap()
			end
			task.wait()
		end
		if not swapped then
			swap() -- a skip still shows the result (sting + banner) for a moment
			task.wait(0.6)
		end
	end)
	if not showOk then
		warn("[TechUnlock] cinematic failed:", showErr)
	end

	-- put everything back: camera, pad rocket (PadRocketController rebuilds it from the data).
	-- Each step is protected so one error can't leave `playing` stuck or the camera Scriptable.
	local function step(fn: () -> ())
		local ok = pcall(fn)
		if not ok then
			warn("[TechUnlock] restore step failed")
		end
	end
	step(function()
		trove:Clean()
	end)
	step(function()
		if display and display.Parent then
			setHidden(display, false)
		end
	end)
	step(function()
		ModalState.uncover("techUnlock")
	end)
	step(function()
		GuiService.TouchControlsEnabled = savedTouch
	end)
	step(function()
		cam.CameraType = saved.type
		-- a respawn during the show destroys the saved Humanoid: follow the current character instead
		local subject = saved.subject
		if not subject or not subject:IsDescendantOf(game) then
			local char = Players.LocalPlayer.Character
			subject = char and char:FindFirstChildOfClass("Humanoid")
		end
		cam.CameraSubject = subject
		cam.FieldOfView = saved.fov
		if saved.type == Enum.CameraType.Scriptable then
			cam.CFrame = saved.cf
		end
	end)
	playing = false
end

return TechUnlockController
