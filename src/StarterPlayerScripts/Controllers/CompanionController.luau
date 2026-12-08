--!strict
-- CompanionController (Stage 6 #229, plan/00_GAME_DESIGN.md §5d): renders companions and owns the
-- equip / unequip calls.
--   * At the base: every player's companions follow them (smooth damped follow beside the
--     shoulder, gentle bob, facing where they walk). Read from the character attribute
--     "Companions" (comma-separated "<creatureId>:<stage>", set by the server), so no remote is
--     needed. Each clone gets its stage look (CreatureLook.apply) and stage size (scaleFor).
--     Other players' companions render only within Config/Companions.view.baseRadius studs.
--   * In flight: your own companions float beside the drone on the 2.5D plane, behind and above
--     it and a little behind the plane, so they never cover the beam.
--   * Base HUD chip ("Buddy 1/1 · +1% income"); the equip button lives on the Storage card
--     (StorageController calls CompanionController.toggle).
-- Models are pooled per creature id + stage (Assets.Creatures[id], else the tinted Placeholder).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage.Shared
local BoostRules = require(Shared.BoostRules)
local CreatureLook = require(Shared.CreatureLook)
local Companions = require(Shared.Config.Companions)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local Net = require(Shared.Net)
local Quality = require(Shared.Quality)
local Signal = require(Shared.Util.Signal)
local Spring = require(Shared.Util.Spring)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local CompanionController = {}
CompanionController.Changed = Signal.new() -- equipped list or slots changed (UI refresh)

local V = Companions.view
local ATTRIBUTE = "Companions"
local TRAIL_ATTRIBUTE = "PetTrail" -- set by the server while the owner has the Pet Trail pass
local TRAIL_LIFETIME = 0.35
local TRAIL_COLOR = Color3.fromRGB(255, 232, 170) -- soft white-gold
local FOLDER_NAME = "Companions"
local HIDDEN = CFrame.new(0, -10000, 0)
local POOL_MAX = 4 -- spare models kept per creature id + stage
local FOLLOW_K = 7 -- damping rate of the base follow
local FLIGHT_K = 9
local TURN_K = 6
local TELEPORT_DIST = 40 -- farther than this from the target: snap (respawn, visit teleport)
local CAM_PITCH = CFrame.Angles(math.rad(10), 0, 0) -- same 3/4 tilt as flight creatures
local YAW_RIGHT = math.rad(-12)
local YAW_LEFT = -math.pi + math.rad(12)
local FACE_X = CFrame.Angles(0, math.pi / 2, 0) -- creature models face +X; lookAt faces -Z

local TINT_PARTS: { [string]: boolean } =
	{ Body = true, Rear = true, Tuft1 = true, Tuft2 = true, Tuft3 = true, Tuft4 = true }
local FIN_PARTS: { [string]: boolean } = { Fin = true, TailTop = true, TailBot = true }

-- slot offsets at the base, in the root part's space (x right, y up, z back)
local BASE_SLOTS: { Vector3 } = {
	V.shoulder,
	Vector3.new(-V.shoulder.X, V.shoulder.Y, V.shoulder.Z),
	Vector3.new(0, V.shoulder.Y + 1.4, V.shoulder.Z + V.spread),
}

-- Mission Control palette (matches StorageController / HUDController)
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	pink = Color3.fromRGB(255, 120, 190),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
}

type Pet = {
	key: string, -- pool key "<id>:<stage>"
	model: Model,
	unitScale: number, -- model scale that makes the longest side 1 stud, times the stage size
	pos: Vector3,
	yaw: number,
	mode: string, -- "base" | "flight" (scale + snap on change)
	phase: number,
	outline: Highlight, -- pink in flight, the model's own look at the base
	baseOutline: Color3,
	baseOutlineOn: boolean,
	light: PointLight?,
	badge: BillboardGui, -- ★ above it, flight only
	trail: Trail,
	sparkles: ParticleEmitter, -- a few tiny sparkles; off on the low tier
	trailHold: boolean, -- a teleport happened: trail stays off until the next frame (after PivotTo)
}

type Rec = {
	sig: string, -- attribute value the pets were built for
	trail: boolean, -- the owner has the Pet Trail pass (character attribute)
	pets: { Pet },
}

local folder: Folder? = nil
local pools: { [string]: { Pet } } = {}
local records: { [Player]: Rec } = {}
local busy = false
local heading = 1 -- 1 = the drone last moved right (+x), -1 = left; the companion trails behind
local warned = false

----------------------------------------------------------------------------
-- data helpers (client copy; the server decides)
----------------------------------------------------------------------------
function CompanionController.slots(): number
	local data = DataController.get()
	return if data then BoostRules.companionSlotsOf(data) else BoostRules.companionSlots(nil)
end

function CompanionController.equipped(): { string }
	local data = DataController.get()
	if not data or typeof(data.creatures) ~= "table" then
		return {}
	end
	local comp = data.companions
	local list = if typeof(comp) == "table" and typeof(comp.equipped) == "table" then comp.equipped else nil
	return BoostRules.validCompanions(data.creatures, list, CompanionController.slots())
end

function CompanionController.isEquipped(uid: string): boolean
	return table.find(CompanionController.equipped(), uid) ~= nil
end

-- short bonus lines of the equipped companions alone ("+1% income")
function CompanionController.describe(): { string }
	local data = DataController.get()
	if not data or typeof(data.creatures) ~= "table" then
		return {}
	end
	local t = BoostRules.totalsWith(data.creatures, {}, 0, CompanionController.equipped(), CompanionController.slots())
	return BoostRules.describe(t)
end

-- the bonus one creature would give as a companion ("+1% income"), or ""
function CompanionController.bonusText(uid: string): string
	local data = DataController.get()
	local owned = data and typeof(data.creatures) == "table" and data.creatures[uid]
	if typeof(owned) ~= "table" then
		return ""
	end
	local stat, amount = BoostRules.companionBonusOf(owned :: any)
	if not stat then
		return ""
	end
	local lines = BoostRules.describe({ [stat] = amount })
	return lines[1] or ""
end

local REASONS: { [string]: string } = {
	full = "All buddy slots are used. Unequip one first",
	already = "Already your buddy",
	not_owned = "You don't own that creature",
	not_equipped = "Not your buddy",
}

-- Equip if not equipped, else unequip. Returns (ok, message).
function CompanionController.toggle(uid: string): (boolean, string)
	if busy then
		return false, "..."
	end
	local equipping = not CompanionController.isEquipped(uid)
	busy = true
	local okInvoke, reply = pcall(Net.invoke, if equipping then "EquipCompanion" else "UnequipCompanion", uid)
	busy = false
	if not okInvoke or typeof(reply) ~= "table" then
		return false, "Try again in a moment"
	end
	local r = reply :: any
	if r.ok ~= true then
		return false, REASONS[tostring(r.reason)] or "Unavailable"
	end
	-- update the local copy at once (the server's DataChanged follows)
	local data = DataController.get()
	if data and typeof(r.equipped) == "table" then
		data.companions = data.companions or { slots = CompanionController.slots(), equipped = {} }
		data.companions.equipped = r.equipped
	end
	CompanionController.Changed:Fire()
	return true, if equipping then "Buddy equipped!" else "Buddy unequipped"
end

----------------------------------------------------------------------------
-- models (pooled)
----------------------------------------------------------------------------
local function ensureFolder(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = FOLDER_NAME
	nf.Parent = workspace
	folder = nf
	return nf
end

local function buildModel(def: Creatures.Creature, stage: number): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local creatures = assets and assets:FindFirstChild("Creatures")
	local tpl = creatures and (creatures:FindFirstChild(def.id) or creatures:FindFirstChild("Placeholder"))
	if not (tpl and tpl:IsA("Model")) then
		return nil
	end
	local m = tpl:Clone()
	CreatureLook.apply(m, stage) -- drop the Stage2/Stage3 folders above this creature's stage
	m.Name = "Companion_" .. def.id
	local first: BasePart? = nil
	for _, d in m:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			first = first or d
			d.Anchored = true
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = false -- never blocks clicks / aquarium taps
			d.CastShadow = false
		end
	end
	if not m.PrimaryPart and first then
		m.PrimaryPart = first
	end
	if not m.PrimaryPart then
		m:Destroy()
		return nil
	end
	if tpl.Name == "Placeholder" then
		local col = def.color
		for _, p in m:GetDescendants() do
			if p:IsA("BasePart") then
				if TINT_PARTS[p.Name] then
					p.Color = col
				elseif FIN_PARTS[p.Name] then
					p.Color = col:Lerp(Color3.new(0, 0, 0), 0.25)
					p.Transparency = 0.1
				elseif p.Name == "Belly" then
					p.Color = col:Lerp(Color3.new(1, 1, 1), 0.5)
				end
			end
		end
		local hl = m:FindFirstChildOfClass("Highlight")
		if hl then
			hl.OutlineColor = col:Lerp(Color3.new(0, 0, 0), 0.45)
		end
	end
	local rarity = Rarities.byId[def.rarity]
	if rarity and rarity.rank >= 3 then
		local light = Instance.new("PointLight")
		light.Name = "CompanionGlow"
		light.Color = rarity.color
		light.Range = 6
		light.Brightness = 0.6
		light.Shadows = false
		light.Enabled = Quality.allowOptionalLights()
		light.Parent = m.PrimaryPart
	end
	return m
end

type Entry = { id: string, stage: number }

local function acquire(entry: Entry): Pet?
	local key = entry.id .. ":" .. entry.stage
	local pool = pools[key]
	if pool and #pool > 0 then
		local pet = table.remove(pool) :: Pet
		pet.outline.Enabled = false
		if pet.light then
			pet.light.Enabled = Quality.allowOptionalLights()
		end
		pet.model.Parent = ensureFolder()
		return pet
	end
	local def = Creatures.byId[entry.id]
	if not def then
		return nil
	end
	local m = buildModel(def, entry.stage)
	if not m then
		return nil
	end
	local ext = m:GetExtentsSize()
	local longest = math.max(ext.X, ext.Y, ext.Z, 0.01)

	-- reuse the model's own Highlight (Placeholder has one) so there's never two on one model
	local hl = m:FindFirstChildOfClass("Highlight")
	local baseOutlineOn = hl ~= nil and hl.Enabled
	if not hl then
		local nh = Instance.new("Highlight")
		nh.FillTransparency = 1
		nh.OutlineTransparency = 0
		nh.DepthMode = Enum.HighlightDepthMode.Occluded
		nh.Enabled = false
		nh.Parent = m
		hl = nh
	end
	local outline = hl :: Highlight
	local baseOutline = outline.OutlineColor
	outline.Enabled = false -- enabled by the nearest-pet Highlight budget in step()

	local primary = m.PrimaryPart :: BasePart
	local glowLight = primary:FindFirstChild("CompanionGlow")
	local light: PointLight? = if glowLight and glowLight:IsA("PointLight") then glowLight else nil
	if light then
		light.Enabled = Quality.allowOptionalLights()
	end

	local badge = Instance.new("BillboardGui")
	badge.Name = "BuddyBadge"
	badge.Size = UDim2.fromOffset(V.badgeSize, V.badgeSize)
	badge.StudsOffsetWorldSpace = Vector3.new(0, 2.2 * CreatureLook.scaleFor(entry.stage), 0) -- above the head at flightScale
	badge.AlwaysOnTop = true
	badge.LightInfluence = 0
	badge.Enabled = false
	badge.Adornee = primary -- checked above
	local star = Instance.new("TextLabel")
	star.BackgroundTransparency = 1
	star.Size = UDim2.fromScale(1, 1)
	star.Font = Enum.Font.GothamBlack
	star.TextScaled = true
	star.Text = "★"
	star.TextColor3 = V.flightOutline
	star.TextStrokeTransparency = 0.4
	star.TextStrokeColor3 = Color3.fromRGB(60, 10, 40)
	star.Parent = badge
	badge.Parent = m

	local a0 = Instance.new("Attachment")
	a0.Name = "TrailTop"
	a0.Position = Vector3.new(0, 0.35, 0)
	a0.Parent = primary
	local a1 = Instance.new("Attachment")
	a1.Name = "TrailBottom"
	a1.Position = Vector3.new(0, -0.35, 0)
	a1.Parent = primary
	local trail = Instance.new("Trail")
	trail.Name = "PetTrail"
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Lifetime = TRAIL_LIFETIME
	trail.MinLength = 0.1
	trail.LightEmission = 0.6
	trail.LightInfluence = 0
	trail.FaceCamera = true
	trail.Color = ColorSequence.new(TRAIL_COLOR, def.color:Lerp(Color3.new(1, 1, 1), 0.4))
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0),
	})
	trail.Enabled = false
	trail.Parent = primary
	local sparkles = Instance.new("ParticleEmitter")
	sparkles.Name = "PetTrailSparkles"
	sparkles.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparkles.Color = ColorSequence.new(TRAIL_COLOR)
	sparkles.LightEmission = 0.6
	sparkles.LightInfluence = 0
	sparkles.Size = NumberSequence.new(0.25, 0)
	sparkles.Lifetime = NumberRange.new(0.3, 0.5)
	sparkles.Speed = NumberRange.new(0.2, 0.6)
	sparkles.SpreadAngle = Vector2.new(180, 180)
	sparkles.Rate = 0
	sparkles.Enabled = false
	sparkles.Parent = primary

	m:PivotTo(HIDDEN)
	m.Parent = ensureFolder()
	return {
		key = key,
		model = m,
		-- the stage size stacks on the companion size, like the aquarium creatures
		unitScale = m:GetScale() / longest * CreatureLook.scaleFor(entry.stage),
		pos = HIDDEN.Position,
		yaw = 0,
		mode = "",
		phase = math.random() * math.pi * 2,
		outline = outline,
		baseOutline = baseOutline,
		baseOutlineOn = baseOutlineOn,
		light = light,
		badge = badge,
		trail = trail,
		sparkles = sparkles,
		trailHold = false,
	}
end

local function release(pet: Pet)
	local pool = pools[pet.key]
	if not pool then
		pool = {}
		pools[pet.key] = pool
	end
	if #pool >= POOL_MAX then
		pet.model:Destroy()
		return
	end
	pet.model:PivotTo(HIDDEN)
	pet.model.Parent = nil
	pet.mode = ""
	pet.badge.Enabled = false
	pet.trail.Enabled = false
	pet.trail:Clear()
	pet.sparkles.Enabled = false
	pet.trailHold = false
	pet.outline.OutlineColor = pet.baseOutline
	pet.outline.Enabled = false
	table.insert(pool, pet)
end

local function clearRec(rec: Rec)
	for _, pet in rec.pets do
		release(pet)
	end
	table.clear(rec.pets)
	rec.sig = ""
	rec.trail = false
end

-- Pet Trail pass: a short soft trail (+ a few sparkles above the low tier) on every companion
local function applyTrail(rec: Rec, on: boolean)
	for _, pet in rec.pets do
		-- the single place that decides on/off; a pet in a teleport hold stays off
		local petOn = on and not pet.trailHold
		local sparkle = petOn and not Quality.isLow()
		if pet.trail.Enabled ~= petOn then
			if petOn then
				pet.trail:Clear() -- no streak from the hidden pool position
			end
			pet.trail.Enabled = petOn
		end
		local rate = if sparkle then Quality.particleRate(6) else 0
		if pet.sparkles.Enabled ~= sparkle then
			pet.sparkles.Enabled = sparkle
		end
		if pet.sparkles.Rate ~= rate then
			pet.sparkles.Rate = rate
		end
	end
end

-- "<id>:<stage>" entries (a bare "<id>" = stage 1); unknown ids skipped, stage clamped to 1..3
local function parseEntries(value: any): { Entry }
	local out: { Entry } = {}
	if type(value) ~= "string" or #value > 200 then
		return out
	end
	for item in string.gmatch(value, "[^,]+") do
		if #out >= Companions.slots.max then
			break
		end
		local id, stageText = string.match(item, "^(%w+):?(%d*)$")
		if id and Creatures.byId[id] then
			table.insert(out, { id = id, stage = CreatureLook.clampStage(tonumber(stageText)) })
		end
	end
	return out
end

-- (re)build the pets of one record when the attribute changed
local function syncRec(rec: Rec, value: string)
	-- built for this value already (even if no model could be built: never rebuild every frame)
	if rec.sig == value then
		return
	end
	clearRec(rec)
	rec.sig = value
	for _, entry in parseEntries(value) do
		local pet = acquire(entry)
		if pet then
			table.insert(rec.pets, pet)
		end
	end
end

-- a teleport (mode switch or snap) must not draw a streak across the world. Clear() alone only
-- drops existing segments, so switch the emitters off too; step() lifts the hold next frame,
-- after the model was moved (applyTrail then decides whether they come back on).
local function clearTrail(pet: Pet)
	pet.trailHold = true
	pet.trail.Enabled = false
	pet.trail:Clear()
	pet.sparkles.Enabled = false
	pet.sparkles:Clear()
end

local function setMode(pet: Pet, mode: string, target: Vector3)
	if pet.mode == mode then
		return
	end
	pet.mode = mode
	pet.pos = target -- snap when switching between base and flight
	clearTrail(pet)
	local flight = mode == "flight"
	local size = if flight then V.flightScale else V.scale
	pet.model:ScaleTo(math.max(0.05, pet.unitScale * size))
	-- flight: pink outline + ★ so it never reads as a wild creature; base: the model's own look
	-- Highlight.Enabled is controlled per-frame by the nearest-pet Highlight budget in step().
	pet.badge.Enabled = flight
	pet.outline.OutlineColor = if flight then V.flightOutline else pet.baseOutline
end

----------------------------------------------------------------------------
-- per-frame placement
----------------------------------------------------------------------------
local function placeAtBase(pet: Pet, index: number, root: BasePart, t: number, dt: number)
	local offset = BASE_SLOTS[index] or BASE_SLOTS[#BASE_SLOTS]
	local rootCf = root.CFrame
	local target = rootCf:PointToWorldSpace(offset)
	setMode(pet, "base", target)
	if (pet.pos - target).Magnitude > TELEPORT_DIST then
		pet.pos = target
		clearTrail(pet)
	end
	local prev = pet.pos
	pet.pos = Spring.dampVector(pet.pos, target, FOLLOW_K, dt)
	-- face where it moves, else where the player looks
	local move = pet.pos - prev
	local dir = if move.Magnitude > 0.02 * math.max(dt * 60, 1) then move else rootCf.LookVector
	local flat = Vector3.new(dir.X, 0, dir.Z)
	if flat.Magnitude > 1e-3 then
		local want = math.atan2(-flat.X, -flat.Z)
		local diff = (want - pet.yaw + math.pi) % (2 * math.pi) - math.pi
		pet.yaw += diff * (1 - math.exp(-TURN_K * dt))
	end
	local bob = math.sin(t * V.bobSpeed + pet.phase) * V.bobHeight
	local tilt = math.sin(t * V.bobSpeed * 0.5 + pet.phase) * 0.08
	pet.model:PivotTo(
		CFrame.new(pet.pos + Vector3.new(0, bob, 0)) * CFrame.Angles(0, pet.yaw, 0) * FACE_X * CFrame.Angles(tilt, 0, 0)
	)
end

local function placeInFlight(pet: Pet, index: number, drone: Vector3, t: number, dt: number)
	local o = V.flightOffset
	local k = index - 1
	-- o.X < 0 = behind a drone heading right; flipped when it heads left
	local offset = Vector3.new(o.X * heading * (1 + 0.55 * k), o.Y + (if k % 2 == 1 then -2.2 else 1.1 * k), o.Z)
	local target = drone + offset
	setMode(pet, "flight", target)
	if (pet.pos - target).Magnitude > TELEPORT_DIST then
		pet.pos = target
		clearTrail(pet)
	end
	pet.pos = Spring.dampVector(pet.pos, target, FLIGHT_K, dt)
	local wantYaw = if heading > 0 then YAW_RIGHT else YAW_LEFT -- faces the way the drone flies
	local diff = (wantYaw - pet.yaw + math.pi) % (2 * math.pi) - math.pi
	pet.yaw += diff * (1 - math.exp(-TURN_K * dt))
	local bob = math.sin(t * V.bobSpeed * 1.3 + pet.phase) * V.bobHeight * 1.4
	pet.model:PivotTo(CFrame.new(pet.pos + Vector3.new(0, bob, 0)) * CAM_PITCH * CFrame.Angles(0, pet.yaw, 0))
end

local function rootOf(p: Player): BasePart?
	local char = p.Character
	local r = char and char:FindFirstChild("HumanoidRootPart")
	return if r and r:IsA("BasePart") then r else nil
end

local playerList: { Player } = {} -- kept by PlayerAdded / PlayerRemoving (no GetPlayers() per frame)

local hlDists: { number } = {} -- reused: base pets' squared distances for Quality's outline budget
local petDistSq: { [Pet]: number } = {} -- reused: outline candidates this frame (-1 = always on)

local function step(dt: number)
	local t = os.clock()
	local flying = FlightController.state.active == true
	local myRoot = rootOf(player)
	local cam = workspace.CurrentCamera
	local refPos: Vector3? = nil
	if flying then
		refPos = FlightController.dronePosition()
		local vx = FlightController.state.vx
		if type(vx) == "number" and math.abs(vx) > 1 then
			heading = if vx > 0 then 1 else -1
		end
	elseif myRoot then
		refPos = myRoot.Position
	elseif cam then
		refPos = cam.CFrame.Position
	end

	local allowHighlights = Quality.allowAmbientHighlights()
	table.clear(hlDists)
	table.clear(petDistSq)

	for _, p in playerList do
		local rec = records[p]
		if not rec then
			rec = { sig = "", trail = false, pets = {} }
			records[p] = rec
		end
		local char = p.Character
		local value = if char then char:GetAttribute(ATTRIBUTE) else nil
		if (type(value) ~= "string" or value == "") and #rec.pets == 0 then
			continue -- no pets equipped and none shown: nothing to do for this player
		end
		local root = rootOf(p)
		local show: boolean
		if p == player then
			show = flying or root ~= nil
		else
			show = not flying
				and root ~= nil
				and myRoot ~= nil
				and ((root :: BasePart).Position - (myRoot :: BasePart).Position).Magnitude <= V.baseRadius
		end
		if not show or type(value) ~= "string" or value == "" then
			if #rec.pets > 0 then
				clearRec(rec)
			end
			continue
		end
		syncRec(rec, value :: string)
		local wantTrail = char ~= nil and char:GetAttribute(TRAIL_ATTRIBUTE) == true
		local released = false
		for _, pet in rec.pets do
			if pet.trailHold then
				pet.trailHold = false -- the pet was moved last frame
				released = true
			end
		end
		if rec.trail ~= wantTrail or released then
			rec.trail = wantTrail
			applyTrail(rec, wantTrail)
		end
		if p == player and flying then
			local drone = FlightController.dronePosition()
			for i, pet in rec.pets do
				placeInFlight(pet, i, drone, t, dt)
				-- own buddies in flight: always outlined on mid/high ("this is mine"), outside the budget
				if allowHighlights then
					petDistSq[pet] = -1
				end
			end
		elseif root then
			for i, pet in rec.pets do
				placeAtBase(pet, i, root, t, dt)
				if allowHighlights and pet.baseOutlineOn and refPos then
					local d = pet.pos - refPos
					local dSq = d.X * d.X + d.Y * d.Y + d.Z * d.Z
					petDistSq[pet] = dSq
					table.insert(hlDists, dSq)
				end
			end
		end
	end

	-- Highlight budget shared with the aquarium and flight (nearest 24 on high, 8 on mid, none on low;
	-- less when the always-on outlines would pass Roblox's 31 cap).
	local alwaysOn = 0
	for _, dSq in petDistSq do
		if dSq < 0 then
			alwaysOn += 1
		end
	end
	Quality.reportHighlights("companions", hlDists, alwaysOn)
	local cutoff = Quality.highlightCutoff()
	for _, rec in records do
		for _, pet in rec.pets do
			local dSq = petDistSq[pet]
			local want = dSq ~= nil and (dSq < 0 or dSq < cutoff)
			if pet.outline.Enabled ~= want then
				pet.outline.Enabled = want
			end
		end
	end
end

local function onPlayerAdded(p: Player)
	if not table.find(playerList, p) then
		table.insert(playerList, p)
	end
end

local function onPlayerRemoving(p: Player)
	local i = table.find(playerList, p)
	if i then
		table.remove(playerList, i)
	end
	local rec = records[p]
	if rec then
		clearRec(rec)
		records[p] = nil
	end
end

----------------------------------------------------------------------------
-- base HUD chip
----------------------------------------------------------------------------
local chipGui: ScreenGui? = nil
local CHIP_SIZE = Vector2.new(236, 44)
local CHIP_LABEL_INSET = 40 -- icon (32) + right margin (8)
local chipLabel: TextLabel? = nil
local chipStroke: UIStroke? = nil

local function buildChip()
	local sg = Instance.new("ScreenGui")
	sg.Name = "CompanionChipUI"
	sg.ResetOnSpawn = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.DisplayOrder = UiLayers.HudChips
	sg.Enabled = false

	local scale = Instance.new("UIScale")
	scale.Parent = sg
	local function rescale()
		local cam = workspace.CurrentCamera
		if cam then
			local vp = cam.ViewportSize
			scale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
		end
	end
	rescale()
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	end

	-- top-right, under the Wallet (y 12..100) and the Storage chip (y 108..148)
	local chip = Instance.new("TextButton")
	chip.Name = "CompanionChip"
	chip.AnchorPoint = Vector2.new(1, 0)
	chip.Position = UDim2.new(1, -16, 0, 156)
	chip.Size = UDim2.fromOffset(CHIP_SIZE.X, CHIP_SIZE.Y)
	chip.BackgroundColor3 = C.panel
	chip.BackgroundTransparency = 0.14
	chip.BorderSizePixel = 0
	chip.AutoButtonColor = true
	chip.Text = ""
	chip.Parent = sg
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = chip
	local grad = Instance.new("UIGradient")
	grad.Rotation = 90
	grad.Color = ColorSequence.new(C.panelTop, C.panelBot)
	grad.Parent = chip
	local st = Instance.new("UIStroke")
	st.Color = C.pink
	st.Transparency = 0.25
	st.Thickness = 1.6
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	st.Parent = chip

	local icon = Instance.new("TextLabel")
	icon.BackgroundTransparency = 1
	icon.Position = UDim2.fromOffset(8, 0)
	icon.Size = UDim2.new(0, 24, 1, 0)
	icon.Font = Enum.Font.GothamBlack
	icon.TextSize = 20
	icon.TextColor3 = C.pink
	icon.Text = "★"
	icon.Parent = chip

	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Position = UDim2.fromOffset(32, 0)
	lbl.Size = UDim2.new(1, -CHIP_LABEL_INSET, 1, 0)
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 16
	lbl.TextColor3 = C.fg
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextWrapped = true
	lbl.Text = "Buddy 0/1"
	lbl.Parent = chip

	local function explain()
		if #CompanionController.equipped() == 0 then
			HUDController.toast("Tap + BUDDY on a creature in the Storage Vault to bring a buddy along", C.pink)
		else
			local lines = CompanionController.describe()
			HUDController.toast("Buddy bonus: " .. (if #lines > 0 then table.concat(lines, ", ") else "none"), C.pink)
		end
	end
	chip.Activated:Connect(explain)
	-- 44 logical is 28 px at the phone scale: a 44 px pad, grown downwards (the Storage chip is above)
	PanelLayout.padHit(chip, explain, nil, "down")

	sg.Parent = player:WaitForChild("PlayerGui")
	chipGui, chipLabel, chipStroke = sg, lbl, st
end

local function refreshChip()
	local data = DataController.get()
	local show = data ~= nil
		and ExpeditionController.isAtBase()
		and not FlightController.state.active
		and not ModalState.isCovered() -- hidden under any open window (phone test K2)
	if not show then
		if chipGui then
			chipGui.Enabled = false
		end
		return
	end
	if not chipGui or not chipGui.Parent then
		buildChip()
	end
	local n, slots = #CompanionController.equipped(), CompanionController.slots()
	local lines = CompanionController.describe()
	if chipLabel then
		-- "Buddy 2/2" on the first line, every bonus below it; the chip grows with the text
		local text = if n == 0
			then string.format("Buddy %d/%d · pick one!", n, slots)
			elseif #lines > 0 then string.format("Buddy %d/%d\n%s", n, slots, table.concat(lines, ", "))
			else string.format("Buddy %d/%d", n, slots)
		chipLabel.Text = text
		local chip = chipLabel.Parent :: GuiObject
		local width = CHIP_SIZE.X - CHIP_LABEL_INSET
		local fit = TextService:GetTextSize(text, chipLabel.TextSize, chipLabel.Font, Vector2.new(width, 1e4))
		chip.Size = UDim2.fromOffset(CHIP_SIZE.X, math.max(CHIP_SIZE.Y, math.ceil(fit.Y) + 14))
	end
	if chipStroke then
		chipStroke.Color = if n > 0 then C.pink else C.muted
	end
	if chipGui then
		chipGui.Enabled = true
	end
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
function CompanionController.init()
	DataController.Changed:Connect(function(key: string)
		if key == "companions" or key == "creatures" or key == "collection" then
			CompanionController.Changed:Fire()
		end
	end)
	DataController.Loaded:Connect(function()
		Quality.markDataLoaded()
		CompanionController.Changed:Fire()
	end)
	if DataController.get() ~= nil then
		Quality.markDataLoaded()
	end
	CompanionController.Changed:Connect(refreshChip)
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, p in Players:GetPlayers() do
		onPlayerAdded(p)
	end
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	Quality.Changed:Connect(function()
		local allowLights = Quality.allowOptionalLights()
		local allowHl = Quality.allowAmbientHighlights()
		for _, rec in records do
			rec.trail = false -- re-applied next frame (the sparkles follow the tier)
			for _, pet in rec.pets do
				if pet.light and pet.light.Enabled ~= allowLights then
					pet.light.Enabled = allowLights
				end
				if not allowHl and pet.outline.Enabled then
					pet.outline.Enabled = false
				end
			end
		end
	end)
end

function CompanionController.start()
	RunService.RenderStepped:Connect(function(dt: number)
		local ok, err = pcall(step :: any, math.min(dt, 0.1))
		if not ok and not warned then
			warned = true -- once, never a warning every frame
			warn("[CompanionController] " .. tostring(err))
		end
	end)
	ModalState.Changed:Connect(refreshChip)
	-- chip visibility follows base / flight; cheap check twice a second
	local wasAtBase: boolean? = nil
	while true do
		local atBase = ExpeditionController.isAtBase() and not FlightController.state.active
		if atBase ~= wasAtBase then
			wasAtBase = atBase
			refreshChip()
		end
		task.wait(0.5)
	end
end

return CompanionController
