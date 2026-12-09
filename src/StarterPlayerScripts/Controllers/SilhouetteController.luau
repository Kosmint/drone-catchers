--!strict
-- SilhouetteController (#162): 1-2 giant, friendly silhouettes (a sky whale, a ribbon fish) glide
-- far behind the flight sky each run: "something big out there", calm, never scary.
--   * schedule from the run seed (Shared/SilhouettePlan), art and tuning in Config/Silhouettes;
--   * camera-locked screen cards like SkyController's, just behind the mountains' depth, so they
--     sit behind every cloud and the drone but in front of the sky gradient, sun, moon and Earth;
--   * a small pool (one card per possible giant), built once and reused; hidden between runs.
-- ExpeditionController calls begin(seed) at deploy, update(dt) after SkyController.update, and
-- finish() when the flight ends.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Silhouettes = require(Shared.Config.Silhouettes)
local Chapters = require(Shared.Config.Chapters)
local SilhouettePlan = require(Shared.SilhouettePlan)
local FlightController = require(script.Parent.FlightController)

local F = Balance.flight
local ORIGIN = F.origin
local VIEW_UNITS = 620 -- demo canvas height in units (as SkyController)
local UNIT = F.viewHeight / VIEW_UNITS
local TAN = math.tan(math.rad(F.fov / 2))
local CAM_DIST = (F.viewHeight / 2) / TAN
-- just behind the far mountains (CAM_DIST / 0.3) and in front of SkyController's Earth card (+5)
local DEPTH = CAM_DIST / 0.3 + 3
local FADE_SECONDS = 0.6 -- rift suppress fade duration (#582)

local SilhouetteController = {}

type Card = {
	part: Part,
	gui: SurfaceGui,
	label: ImageLabel,
	lastW: number,
	lastH: number,
	started: boolean, -- altitude and zone recorded (#815)
	startAlt: number,
	zFrom: number,
	zTo: number,
}

local folder: Folder? = nil
local cards: { Card } = {}
local plan: { SilhouettePlan.Giant } = {}
local clock = 0
local running = false
local suppressed = false
local visibility = 1 -- 1 = normal look, 0 = hidden while suppressed (#582)

local function newCard(parent: Instance): Card
	local p = Instance.new("Part")
	p.Name = "Silhouette"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.new(1, 1, 0.05)
	p.Parent = parent
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Back -- the camera looks down -Z and sees the +Z face
	g.LightInfluence = 0
	g.Brightness = 1
	g.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	g.CanvasSize = Vector2.new(512, 256)
	g.Enabled = false
	g.Parent = p
	local l = Instance.new("ImageLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(1, 1)
	l.ScaleType = Enum.ScaleType.Stretch
	l.Parent = g
	return { part = p, gui = g, label = l, lastW = -1, lastH = -1, started = false, startAlt = 0, zFrom = 0, zTo = 0 }
end

local function ensurePool(): Folder
	local f = folder
	if f then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = "SkySilhouettes"
	for _ = 1, Silhouettes.count.max do
		table.insert(cards, newCard(nf))
	end
	folder = nf
	return nf
end

local function hideAll()
	for _, c in cards do
		if c.gui.Enabled then
			c.gui.Enabled = false
		end
	end
end

-- set up a card for giant g: its image, mirrored when it glides right to left
local function dress(c: Card, g: SilhouettePlan.Giant)
	local shape = Silhouettes.shapes[g.shape]
	c.label.Image = shape.image
	c.gui.CanvasSize = Vector2.new(512, math.floor(512 * shape.pxH / shape.pxW))
	if g.dir == 1 then
		c.label.ImageRectOffset = Vector2.zero
		c.label.ImageRectSize = Vector2.zero -- whole image
	else
		c.label.ImageRectOffset = Vector2.new(shape.pxW, 0)
		c.label.ImageRectSize = Vector2.new(-shape.pxW, shape.pxH) -- mirrored: faces left
	end
end

function SilhouetteController.suppress(on: boolean)
	suppressed = on
end

function SilhouetteController.begin(seed: number)
	SilhouetteController.finish()
	local f = ensurePool()
	plan = SilhouettePlan.build(seed)
	for i, g in plan do
		local c = cards[i]
		if c then
			c.started = false
			dress(c, g)
		end
	end
	clock = 0
	running = true
	suppressed = false
	visibility = 1
	f.Parent = workspace:FindFirstChild("FlightSpace") or workspace
end

function SilhouetteController.finish()
	running = false
	suppressed = false
	visibility = 1
	hideAll()
	table.clear(plan)
	if folder then
		folder.Parent = nil -- pooled: kept for the next run, out of the world meanwhile
	end
end

function SilhouetteController.update(dt: number)
	if not running then
		return
	end
	clock += dt
	local target = if suppressed then 0 else 1
	if visibility ~= target then
		local step = math.max(0, dt) / FADE_SECONDS
		if visibility < target then
			visibility = math.min(target, visibility + step)
		else
			visibility = math.max(target, visibility - step)
		end
	end
	local cam = workspace.CurrentCamera
	local camCF = cam.CFrame
	local vp = cam.ViewportSize
	local aspect = if vp.Y > 0 then vp.X / vp.Y else 16 / 9
	local wUnits = VIEW_UNITS * aspect
	local camPos = camCF.Position
	local alt = (camPos.Y - ORIGIN.Y) / UNIT
	local cx = (camPos.X - ORIGIN.X) / UNIT

	local S = Silhouettes
	local k = math.clamp((alt - S.tintAltStart) / (S.tintAltEnd - S.tintAltStart), 0, 1)
	local tint = S.tintLow:Lerp(S.tintHigh, k)
	local alpha = S.alphaLow + (S.alphaHigh - S.alphaLow) * k
	local st = FlightController.state
	local altStuds = st.y
	local unit = 2 * TAN * DEPTH / VIEW_UNITS -- studs per screen unit at the card's depth

	for i, g in plan do
		local c = cards[i]
		if not c then
			continue
		end
		local x, y, w, h, a = SilhouettePlan.at(g, clock, wUnits, VIEW_UNITS)
		if x == nil or a <= 0 or visibility <= 0 then
			if c.gui.Enabled then
				c.label.ImageTransparency = 1
				c.gui.Enabled = false
			end
			continue
		end
		if not c.started then
			-- first frame of the glide: remember the altitude and the zone it appears in (#815)
			local z = Chapters.zoneAt(st.chapter or 1, altStuds)
			c.started, c.startAlt, c.zFrom, c.zTo = true, altStuds, z.from, z.to
		end
		local py, band = SilhouettePlan.place(altStuds, c.startAlt, c.zFrom, c.zTo, y, S.altRate)
		if band <= 0 then
			if c.gui.Enabled then
				c.label.ImageTransparency = 1
				c.gui.Enabled = false
			end
			continue
		end
		if not c.gui.Enabled then
			c.gui.Enabled = true
		end
		local sx = x - cx * S.parallax
		local sw, sh = math.min(w * unit, 2040), math.min(h * unit, 2040)
		if math.abs(sw - c.lastW) > 1e-4 or math.abs(sh - c.lastH) > 1e-4 then
			c.part.Size = Vector3.new(sw, sh, 0.05)
			c.lastW, c.lastH = sw, sh
		end
		c.part.CFrame = camCF * CFrame.new((sx - wUnits / 2) * unit, (VIEW_UNITS / 2 - py) * unit, -DEPTH)
		c.label.ImageColor3 = tint
		c.label.ImageTransparency = 1 - alpha * a * band * visibility
	end
end

return SilhouetteController
