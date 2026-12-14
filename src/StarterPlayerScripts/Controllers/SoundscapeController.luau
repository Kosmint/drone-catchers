--!strict
-- SoundscapeController (Stage 3, #70): the sky feels alive while flying.
--   - Distant calls: every few seconds a one-shot from Config/Soundscape plays on a pooled 3D
--     Sound 60-90 studs left or right of the drone, so it pans (Ambience SoundGroup).
--   - Rare creature call: an Epic-or-rarer creature that is live, off-screen and within range
--     calls out (SFX SoundGroup, from its position) and a small chevron pulses on the screen
--     edge pointing at it for ~2.5 s. Cooldown >= 20 s, at most one at a time. No mood change.
-- Runs only while FlightController.state.active. Sounds and chevron are pooled/built once;
-- no per-frame Instance.new. Chapter 1 has birdsong / chimes / sparkles (#844), Chapter 2 distant
-- metallic echoes (#403); zone ids must be set, an empty rare-call id stays silent (the chevron still shows). Volumes follow the SoundGroups AudioController owns.
-- Giant silhouettes are NOT here (#162).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage").Shared
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local Rarities = require(Shared.Config.Rarities)
local Soundscape = require(Shared.Config.Soundscape)
local SoundscapeRules = require(Shared.SoundscapeRules)
local CreatureSimClient = require(script.Parent.CreatureSimClient)
local FlightController = require(script.Parent.FlightController)
local UiLayers = require(script.Parent.UiLayers)

local SoundscapeController = {}

local ORIGIN = Balance.flight.origin
local EDGE_MARGIN = 64 -- px from the screen edge; keeps the chevron clear of the HUD corners
local CHEVRON_SIZE = 44
local C_DARK = Color3.fromRGB(11, 18, 32)

type PooledSound = { part: Part, sound: Sound, cutToken: number }

local rng = Random.new()
local pool: { PooledSound } = {}
local gui: ScreenGui? = nil
local holder: Frame? = nil
local arms: { Frame } = {}

local wasActive = false
local callTimer = 0
local cooldownLeft = 0
local chevronLeft = 0
local chevronTarget: CreatureSimClient.Live? = nil
local alreadyCalled: { [CreatureSimClient.Live]: boolean } = {}

local function group(name: string): SoundGroup?
	local g = SoundService:FindFirstChild(name)
	if g and g:IsA("SoundGroup") then
		return g
	end
	return nil
end

local function buildPool()
	local folder = Instance.new("Folder")
	folder.Name = "SoundscapePool"
	folder.Parent = Workspace
	for i = 1, math.max(Soundscape.pan.pool, 2) do
		local part = Instance.new("Part")
		part.Name = "SoundscapeEmitter" .. i
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 1
		part.Size = Vector3.new(0.5, 0.5, 0.5)
		part.CFrame = CFrame.new(0, -500, 0)
		part.Parent = folder
		local sound = Instance.new("Sound")
		sound.RollOffMode = Enum.RollOffMode.Linear
		sound.RollOffMinDistance = 20
		sound.RollOffMaxDistance = Soundscape.pan.maxDistance
		sound.Parent = part
		table.insert(pool, { part = part, sound = sound, cutToken = 0 })
	end
end

-- Plays an id on a free pooled emitter at `pos`. Empty id or a busy pool = silently nothing.
-- `maxDuration`/`fadeOut` (optional): the clip is faded out and stopped at maxDuration (long source clips).
local function playAt(
	id: string,
	pos: Vector3,
	volume: number,
	groupName: string,
	maxDuration: number?,
	fadeOut: number?
)
	if id == "" then
		return
	end
	for _, p in pool do
		if not p.sound.IsPlaying then
			p.part.CFrame = CFrame.new(pos)
			p.sound.SoundId = id
			p.sound.Volume = volume
			p.sound.SoundGroup = group(groupName)
			p.sound:Play()
			p.cutToken += 1
			if maxDuration and maxDuration > 0 then
				local token = p.cutToken
				local fade = math.min(fadeOut or 0.5, maxDuration * 0.5)
				task.delay(maxDuration - fade, function()
					if p.cutToken ~= token or not p.sound.IsPlaying then
						return
					end
					local tween = TweenService:Create(p.sound, TweenInfo.new(fade), { Volume = 0 })
					tween.Completed:Once(function()
						if p.cutToken == token then
							p.sound:Stop()
						end
					end)
					tween:Play()
				end)
			end
			return
		end
	end
end

local function stopAll()
	for _, p in pool do
		p.sound:Stop()
		p.part.CFrame = CFrame.new(0, -500, 0)
	end
end

local function buildChevron()
	local g = Instance.new("ScreenGui")
	g.Name = "SoundscapeChevron"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.DisplayOrder = UiLayers.ScreenFx
	g.Enabled = false
	local h = Instance.new("Frame")
	h.Name = "Chevron"
	h.AnchorPoint = Vector2.new(0.5, 0.5)
	h.Size = UDim2.fromOffset(CHEVRON_SIZE, CHEVRON_SIZE)
	h.BackgroundTransparency = 1
	h.Parent = g
	for _, rot in { 40, -40 } do
		local arm = Instance.new("Frame")
		arm.Name = "Arm"
		arm.AnchorPoint = Vector2.new(1, 0.5)
		arm.Position = UDim2.fromScale(0.85, 0.5)
		arm.Size = UDim2.fromOffset(CHEVRON_SIZE * 0.62, 6)
		arm.Rotation = rot
		arm.BorderSizePixel = 0
		arm.Parent = h
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = arm
		local stroke = Instance.new("UIStroke")
		stroke.Color = C_DARK
		stroke.Thickness = 1.5
		stroke.Transparency = 0.3
		stroke.Parent = arm
		table.insert(arms, arm)
	end
	local player = Players.LocalPlayer
	g.Parent = player:WaitForChild("PlayerGui")
	gui = g
	holder = h
end

local function hideChevron()
	chevronLeft = 0
	chevronTarget = nil
	if gui then
		gui.Enabled = false
	end
end

local function resetRun()
	stopAll()
	hideChevron()
	table.clear(alreadyCalled)
	cooldownLeft = 0
end

-- the zone's calls; before the first flight step sets zoneId, the chapter's first zone (#403)
local function zoneCalls(state: FlightController.State): Soundscape.ZoneCalls
	local id = state.zoneId
	if id == "" then
		local ch = Chapters.list[state.chapter]
		id = if ch and ch.zones[1] then ch.zones[1].id else "LowSky"
	end
	return Soundscape.zones[id] or Soundscape.zones.LowSky
end

local function scheduleCall(state: FlightController.State)
	local z = zoneCalls(state)
	callTimer = SoundscapeRules.nextGap(z.gap.min, z.gap.max, rng:NextNumber())
end

local function distantCall(state: FlightController.State)
	local z = zoneCalls(state)
	local id = SoundscapeRules.pickId(z.ids, rng:NextNumber())
	if not id then
		return
	end
	local pan = Soundscape.pan
	local side = if rng:NextNumber() < 0.5 then -1 else 1
	local dx = SoundscapeRules.panOffset(pan.minOffset, pan.maxOffset, side, rng:NextNumber())
	local pos = FlightController.toWorld(state.x + dx, state.y + rng:NextNumber(-25, 25))
	playAt(id, pos, pan.volume, "Ambience", z.maxDuration, z.fadeOut)
end

local function viewportPoint(cam: Camera, x: number, y: number): (number, number, boolean)
	local p = cam:WorldToViewportPoint(Vector3.new(ORIGIN.X + x, ORIGIN.Y + y, ORIGIN.Z))
	return p.X, p.Y, p.Z > 0
end

local function rareCheck(state: FlightController.State, cam: Camera)
	local rc = Soundscape.rareCall
	local minRank = Rarities.byId[rc.minRarity].rank
	local size = cam.ViewportSize
	local best: CreatureSimClient.Live? = nil
	local bestDist = math.huge
	for _, l in CreatureSimClient.list() do
		if l.caught or l.done or l.leaving > 0 or not l.revealed or alreadyCalled[l] then
			continue
		end
		if l.rarity.rank < minRank then
			continue
		end
		local dx, dy = l.x - state.x, l.y - state.y
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist >= bestDist then
			continue
		end
		local px, py, front = viewportPoint(cam, l.x, l.y)
		local onScreen = front and SoundscapeRules.onScreen(px, py, size.X, size.Y)
		if SoundscapeRules.shouldCall(l.rarity.rank, minRank, dist, rc.range, onScreen, cooldownLeft, false) then
			best = l
			bestDist = dist
		end
	end
	if best then
		alreadyCalled[best] = true
		cooldownLeft = rc.cooldown
		chevronTarget = best
		chevronLeft = rc.chevronTime
		playAt(rc.id, FlightController.toWorld(best.x, best.y), rc.volume, "SFX", rc.maxDuration, rc.fadeOut)
	end
end

local function updateChevron(dt: number, state: FlightController.State, cam: Camera)
	local target = chevronTarget
	if not target or not gui or not holder then
		return
	end
	chevronLeft -= dt
	local size = cam.ViewportSize
	local tx, ty, front = viewportPoint(cam, target.x, target.y)
	if
		chevronLeft <= 0
		or target.caught
		or target.done
		or SoundscapeRules.onScreen(tx, ty, size.X, size.Y) and front
	then
		hideChevron()
		return
	end
	local dx, dy = target.x - state.x, target.y - state.y
	local cx, cy, _ = viewportPoint(cam, state.x, state.y)
	if not front then
		-- behind the camera (should not happen with the side camera): point by flight-plane direction
		tx, ty = cx + dx * 100, cy - dy * 100
	end
	local ex, ey, ang = SoundscapeRules.edgePoint(cx, cy, tx, ty, size.X, size.Y, EDGE_MARGIN)
	local pulse = 0.5 + 0.5 * math.sin(os.clock() * 9)
	local fade = math.clamp(chevronLeft / 0.4, 0, 1) -- fade out over the last 0.4 s
	holder.Position = UDim2.fromOffset(ex, ey)
	holder.Rotation = math.deg(ang)
	local s = CHEVRON_SIZE * (0.9 + 0.2 * pulse)
	holder.Size = UDim2.fromOffset(s, s)
	local col = target.rarity.color
	for _, arm in arms do
		arm.BackgroundColor3 = col
		arm.BackgroundTransparency = (0.45 - 0.4 * pulse) + (1 - fade)
	end
	gui.Enabled = true
end

local function tick(dt: number)
	local state = FlightController.state
	if not state.active then
		if wasActive then
			wasActive = false
			resetRun()
		end
		return
	end
	if not wasActive then
		wasActive = true
		resetRun()
		scheduleCall(state)
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end

	callTimer -= dt
	if callTimer <= 0 then
		distantCall(state)
		scheduleCall(state)
	end

	cooldownLeft = math.max(0, cooldownLeft - dt)
	if not chevronTarget then
		rareCheck(state, cam)
	end
	updateChevron(dt, state, cam)
end

function SoundscapeController.init()
	buildPool()
	buildChevron()
end

function SoundscapeController.start()
	RunService.Heartbeat:Connect(tick)
end

return SoundscapeController
