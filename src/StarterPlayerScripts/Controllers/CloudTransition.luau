--!strict
-- CloudTransition: the rocket climbs into a cloud layer at the end of the ascent, so the switch
-- from the base sky to the flight sky happens behind the clouds instead of in one frame.
--   * AscentStart: build the cloud cards once (flat low-poly demo clouds from Config/SkyArt, tinted
--     like the Low Sky clouds) in an own ScreenGui, all off-screen; also start easing the base
--     atmosphere toward the Low Sky colours at the deploy altitude (so the reveal matches).
--   * AscentProgress 0.86 -> 0.92: a few wisps drift in from the edges;
--     0.92 -> 0.99: the cards slide in and grow until the screen is fully covered (soft, no flash);
--     ExpeditionController swaps the world (SkyController.begin, lighting, camera blend) after
--     alpha 1, i.e. while covered.
--   * Deployed: the clouds part outward and fade (~0.3 s), then everything is destroyed.
--   * A launch that never deploys (server closed the run) clears the clouds after a few seconds.
--   * The flight exit (#357) uses the same clouds the other way round, on a clock: exitCover(s)
--     slides them in, ExpeditionController swaps back to the base while covered, exitReveal(s)
--     parts them on the base. The base light is not touched there (FlightController.finish
--     already puts it back); the launch path above is unchanged.
-- No white frames: the cards are pastel and only their position/size/alpha change smoothly.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local SkyArt = require(Shared.Config.SkyArt)
local ZoneLighting = require(Shared.Config.ZoneLighting)

local LaunchEvents = require(script.Parent.LaunchEvents)
local UiLayers = require(script.Parent.UiLayers)

local CloudTransition = {}

-- (#353) the curtain only starts once the rocket is above the 3D cloud layer (AscentController)
-- and covers over ~0.5 s of the 7 s ascent instead of ~0.3 s: softer, never an instant cut
local WISP_FROM, COVER_FROM, COVER_AT = 0.86, 0.92, 0.99
local REVEAL_SECONDS = 0.3
local ABORT_SECONDS = 4 -- after alpha 1 without Deployed
local CARD_COUNT = 12
local DISPLAY_ORDER = UiLayers.CloudTransition -- above the world, under the HUD panels and toasts
local CENTRE = Vector2.new(0.5, 0.5)

type Card = { label: ImageLabel, home: Vector2, from: Vector2, size: number, wisp: boolean }

local gui: ScreenGui? = nil
local cards: { Card } = {}
local cover = 0 -- 0..1 how far the clouds are in
local revealing = false
local revealT = 0
local revealSeconds = REVEAL_SECONDS
local exitT: number? = nil -- seconds into an exit cover (nil = the launch path drives `cover`)
local exitSeconds = 1
local abortAt: number? = nil
local renderConn: RBXScriptConnection? = nil
local atmosFrom: { color: Color3, decay: Color3, density: number }? = nil
local atmosTo: { color: Color3, decay: Color3, density: number }? = nil
type LightState = { clock: number, brightness: number, ambient: Color3, outdoor: Color3 }
local lightFrom: LightState? = nil
local lightTo: LightState? = nil

-- the flight sky colour at an altitude in demo units (same keys as SkyController)
local function skyAt(a: number): (Color3, Color3)
	local keys = SkyArt.sky
	for i = 1, #keys - 1 do
		local k, n = keys[i], keys[i + 1]
		if a <= n.a then
			local t = math.clamp((a - k.a) / (n.a - k.a), 0, 1)
			return k.top:Lerp(n.top, t), k.bot:Lerp(n.bot, t)
		end
	end
	local last = keys[#keys]
	return last.top, last.bot
end

local DEPLOY_UNITS = Balance.flight.deployAltitude / (Balance.flight.viewHeight / 620)

local function cleanup()
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	if gui then
		gui:Destroy()
		gui = nil
	end
	table.clear(cards)
	cover, revealing, revealT, abortAt = 0, false, 0, nil
	revealSeconds, exitT = REVEAL_SECONDS, nil
	atmosFrom, atmosTo = nil, nil
	lightFrom, lightTo = nil, nil
end

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function build(captureLight: boolean)
	cleanup()
	local player = Players.LocalPlayer
	local sg = Instance.new("ScreenGui")
	sg.Name = "LaunchClouds"
	sg.IgnoreGuiInset = true
	sg.ScreenInsets = Enum.ScreenInsets.None
	sg.ResetOnSpawn = false
	sg.DisplayOrder = DISPLAY_ORDER
	-- the Low Sky cloud tint at the deploy altitude, like SkyController: mix(white, sky bottom, .28)
	local _, bot = skyAt(DEPLOY_UNITS)
	local tint = Color3.new(1, 1, 1):Lerp(bot, 0.42)
	local rng = Random.new(os.time())
	for i = 1, CARD_COUNT do
		local art = SkyArt.clouds[(i - 1) % #SkyArt.clouds + 1]
		local wisp = i <= 4
		-- home: a loose grid that fully covers the screen once the cards are big
		local col = (i - 1) % 4
		local row = math.floor((i - 1) / 4)
		local home =
			Vector2.new((col + 0.5) / 4 + rng:NextNumber(-0.06, 0.06), (row + 0.5) / 3 + rng:NextNumber(-0.06, 0.06))
		-- start just outside the nearest edge
		local dx, dy = home.X - 0.5, home.Y - 0.5
		local len = math.max(math.abs(dx), math.abs(dy), 0.05)
		local from = Vector2.new(0.5 + dx / len * 0.95, 0.5 + dy / len * 0.95)
		local l = Instance.new("ImageLabel")
		l.Name = "Cloud"
		l.BackgroundTransparency = 1
		l.Image = art.image
		l.ImageColor3 = tint
		l.ImageTransparency = 1
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.ScaleType = Enum.ScaleType.Fit
		l.ZIndex = if wisp then 1 else 2
		l.Parent = sg
		table.insert(cards, { label = l, home = home, from = from, size = rng:NextNumber(0.55, 0.75), wisp = wisp })
	end
	sg.Parent = player:WaitForChild("PlayerGui")
	gui = sg

	if not captureLight then
		return -- the exit: the flight sets its own light, FlightController.finish restores the base's
	end
	-- ease the base atmosphere toward the Low Sky colours during the climb
	local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmos then
		local top, bottom = skyAt(DEPLOY_UNITS)
		atmosFrom = { color = atmos.Color, decay = atmos.Decay, density = atmos.Density }
		atmosTo = { color = bottom, decay = top, density = math.max(atmos.Density, 0.38) }
	end
	-- and the light itself toward the Low Sky preset (a night launch climbs into morning light)
	local low = ZoneLighting.presets.LowSky
	if low then
		lightFrom = {
			clock = Lighting.ClockTime,
			brightness = Lighting.Brightness,
			ambient = Lighting.Ambient,
			outdoor = Lighting.OutdoorAmbient,
		}
		lightTo = {
			clock = low.clockTime,
			brightness = low.brightness,
			ambient = low.ambient,
			outdoor = low.outdoorAmbient,
		}
	end
end

local function render(dt: number)
	if not gui then
		return
	end
	local et = exitT
	if et and not revealing then
		-- the exit cover on a clock: wisps first (0 -> 0.35 over the first 40 %), then full cover
		et += dt
		exitT = et
		local u = math.clamp(et / exitSeconds, 0, 1)
		cover = if u < 0.4 then (u / 0.4) * 0.35 else 0.35 + 0.65 * ((u - 0.4) / 0.6)
	end
	if revealing then
		revealT += dt
		if revealT >= revealSeconds then
			cleanup()
			return
		end
	elseif abortAt and os.clock() >= abortAt then
		revealing, revealT = true, 0
	end
	if cover <= 0 and not revealing then
		return -- nothing on screen yet (until WISP_FROM of the climb)
	end
	local out = if revealing then smooth(revealT / revealSeconds) else 0
	for _, c in cards do
		-- wisps lead (they start at WISP_FROM), the rest follow during the cover
		local k = if c.wisp then smooth(cover * 1.6) else smooth(cover)
		local pos = c.from:Lerp(c.home, k)
		if out > 0 then
			-- part outward (away from the centre) while fading
			pos = pos + (pos - CENTRE) * out * 0.9
		end
		local s = c.size * (0.6 + 0.65 * k)
		c.label.Position = UDim2.fromScale(pos.X, pos.Y)
		c.label.Size = UDim2.fromScale(s * 1.6, s * 1.6) -- Fit keeps the cloud's aspect
		c.label.ImageTransparency = 1 - (math.min(1, k * 1.4)) * (1 - out)
	end
end

local function onProgress(alpha: number)
	if not gui or typeof(alpha) ~= "number" then
		return
	end
	-- wisps from WISP_FROM, full cover by COVER_AT
	if alpha < COVER_FROM then
		cover = math.clamp((alpha - WISP_FROM) / (COVER_FROM - WISP_FROM), 0, 1) * 0.35
	else
		cover = 0.35 + 0.65 * math.clamp((alpha - COVER_FROM) / (COVER_AT - COVER_FROM), 0, 1)
	end
	local from, to = atmosFrom, atmosTo
	local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmos and from and to then
		local t = smooth((alpha - 0.3) / 0.7)
		atmos.Color = from.color:Lerp(to.color, t)
		atmos.Decay = from.decay:Lerp(to.decay, t)
		atmos.Density = from.density + (to.density - from.density) * t
	end
	local lf, lt = lightFrom, lightTo
	if lf and lt then
		local t = smooth((alpha - 0.2) / 0.8)
		-- the clock takes the short way round (e.g. 22:00 -> 08:36 goes through midnight)
		local d = (lt.clock - lf.clock + 12) % 24 - 12
		Lighting.ClockTime = (lf.clock + d * t) % 24
		Lighting.Brightness = lf.brightness + (lt.brightness - lf.brightness) * t
		Lighting.Ambient = lf.ambient:Lerp(lt.ambient, t)
		Lighting.OutdoorAmbient = lf.outdoor:Lerp(lt.outdoor, t)
	end
	if alpha >= 1 and not abortAt then
		abortAt = os.clock() + ABORT_SECONDS
	end
end

-- Put the base's own light and atmosphere back (the climb eased them toward the Low Sky look).
-- ExpeditionController calls this while the screen is covered, right before FlightController.begin
-- snapshots the lighting, so the base looks like itself again after landing.
function CloudTransition.restoreBase()
	local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
	local af = atmosFrom
	if atmos and af then
		atmos.Color, atmos.Decay, atmos.Density = af.color, af.decay, af.density
	end
	local lf = lightFrom
	if lf then
		Lighting.ClockTime = lf.clock
		Lighting.Brightness = lf.brightness
		Lighting.Ambient = lf.ambient
		Lighting.OutdoorAmbient = lf.outdoor
	end
	atmosFrom, atmosTo, lightFrom, lightTo = nil, nil, nil, nil
end

-- The launch was cancelled (the server closed the run): base look back, clouds part at once.
function CloudTransition.abort()
	CloudTransition.restoreBase()
	if gui then
		revealing, revealT = true, 0
	end
end

-- true while the launch clouds exist (BaseDayNightController leaves the lighting alone then)
function CloudTransition.isActive(): boolean
	return gui ~= nil
end

function CloudTransition.isCovered(): boolean
	return gui ~= nil and cover >= 0.999 and not revealing
end

-- Flight exit (#357): the launch clouds slide in over `seconds` until the screen is covered.
function CloudTransition.exitCover(seconds: number)
	build(false)
	exitSeconds = math.max(seconds, 0.1)
	exitT = 0
	renderConn = RunService.RenderStepped:Connect(render)
end

-- Flight exit (#357): the clouds part outward and fade over `seconds`, then everything is gone.
function CloudTransition.exitReveal(seconds: number)
	if gui then
		cover = 1
		revealSeconds = math.max(seconds, 0.1)
		revealing, revealT = true, 0
	end
end

function CloudTransition.init()
	LaunchEvents.AscentStart:Connect(function()
		build(true)
		renderConn = RunService.RenderStepped:Connect(render)
	end)
	LaunchEvents.AscentProgress:Connect(onProgress)
	LaunchEvents.Deployed:Connect(function()
		if gui then
			cover = 1
			revealing, revealT = true, 0
		end
	end)
end

return CloudTransition
