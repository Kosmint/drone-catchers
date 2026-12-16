--!strict
-- TelescopeView (#401): the Observatory's eyepiece. A round view beside the sky map panel that
-- shows what the telescope sees in the zone the player picked: that zone's sky (the flight sky
-- colours at the zone's height), its landmarks (clouds and sun, the ringed planet, the Earth and the
-- station, the big Moon, the asteroid dust band) and, if a Sky Event is on there right now, the
-- event itself, animated (Thunderstorm lightning, a Comet Pass crossing, the aurora drifting...).
-- No new art: Config/SkyArt + Config/SkyEventArt, the same images the flight uses.
-- A helper for ObservatoryController: new(parent) -> view; view.show(chapter, zone, eventId?),
-- view.hide(), view.destroy(). Everything runs on one RenderStepped connection while shown.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Chapters = require(Shared.Config.Chapters)
local SkyArt = require(Shared.Config.SkyArt)
local SkyEventArt = require(Shared.Config.SkyEventArt)
local SkyEvents = require(Shared.Config.SkyEvents)

local TelescopeView = {}

-- space events drawn behind the zone's landmarks, as in flight (#814): the nebula / flare / comet /
-- eclipse behind the Earth, big Moon and station. Atmosphere events (aurora, #825) are in front.
local BEHIND_LANDMARKS: { [string]: boolean } = {
	NebulaBloom = true,
	SolarFlare = true,
	CometPass = true,
	Eclipse = true,
}

export type View = {
	frame: Frame,
	show: (chapter: number, zoneId: string, eventId: string?) -> (),
	hide: () -> (),
	destroy: () -> (),
	-- keep the eyepiece in the room left of `panel` (shrinks on narrow screens); returns a disconnect
	fitBeside: (panel: GuiObject) -> () -> (),
}

type Mover = (t: number, dt: number) -> ()

local RING = Color3.fromRGB(57, 213, 255)
local INK = Color3.fromRGB(237, 244, 255)
local MUTED = Color3.fromRGB(142, 164, 200)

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

-- an image at a centre (scale of the eyepiece), `w` wide (scale), kept at the image's aspect
local function image(
	parent: Instance,
	id: string,
	cx: number,
	cy: number,
	w: number,
	aspect: number,
	props: { [string]: any }?
): ImageLabel
	local img = make("ImageLabel", {
		BackgroundTransparency = 1,
		Image = id,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(cx, cy),
		Size = UDim2.fromScale(w, w / aspect),
		ScaleType = Enum.ScaleType.Stretch,
	}, parent)
	if props then
		for k, v in props do
			(img :: any)[k] = v
		end
	end
	return img
end

local function lerpColor(a: Color3, b: Color3, t: number): Color3
	return a:Lerp(b, math.clamp(t, 0, 1))
end

-- the flight sky colours (top, bottom) at a height in demo units (SkyArt.sky / SkyArt.ch2.sky)
local function skyAt(keys: { any }, a: number): (Color3, Color3)
	if a <= keys[1].a then
		return keys[1].top, keys[1].bot
	end
	for i = 1, #keys - 1 do
		local k0, k1 = keys[i], keys[i + 1]
		if a <= k1.a then
			local t = (a - k0.a) / (k1.a - k0.a)
			return lerpColor(k0.top, k1.top, t), lerpColor(k0.bot, k1.bot, t)
		end
	end
	local last = keys[#keys]
	return last.top, last.bot
end

local function luminance(c: Color3): number
	return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
end

local function sprite(key: string): (string, number)
	local s = SkyEventArt.sprites[key]
	if not s or s.image == "" then
		return "", 1
	end
	return s.image, s.pxW / s.pxH
end

----------------------------------------------------------------------------
-- landmarks per zone
----------------------------------------------------------------------------
local function landmarks(layer: Frame, zoneId: string, movers: { Mover }, rng: Random)
	if zoneId == "LowSky" or zoneId == "SunsetHeights" then
		local sunset = zoneId == "SunsetHeights"
		image(layer, SkyArt.sunGlow, 0.72, if sunset then 0.78 else 0.26, 0.9, 1, {
			ImageColor3 = if sunset then Color3.fromRGB(255, 176, 120) else Color3.fromRGB(255, 246, 220),
			ImageTransparency = 0.15,
		})
		local tint = if sunset then Color3.fromRGB(255, 196, 196) else Color3.new(1, 1, 1)
		for i = 1, 4 do
			local art = SkyArt.clouds[(i - 1) % #SkyArt.clouds + 1]
			local cy = 0.58 + 0.1 * i
			local w = 0.55 + rng:NextNumber(0, 0.3)
			local cloud = image(layer, art.image, 0, cy, w, art.unitsW / art.unitsH, { ImageColor3 = tint })
			local x0, speed = rng:NextNumber(0, 1.6), 0.012 + 0.006 * i
			table.insert(movers, function(t: number)
				local x = (x0 + t * speed) % 1.8 - 0.4
				cloud.Position = UDim2.fromScale(x, cy)
			end)
		end
	elseif zoneId == "EdgeOfSpace" then
		local p = SkyArt.planet
		local planet = image(layer, p.image, 0.64, 0.4, 0.62, p.pxW / p.pxH)
		image(layer, SkyArt.moon.image, 0.26, 0.26, 0.16, 1)
		table.insert(movers, function(t: number)
			planet.Position = UDim2.fromScale(0.64 + math.sin(t * 0.15) * 0.02, 0.4)
		end)
	elseif zoneId == "LowOrbit" then
		-- the flight's Earth (#404): the ground tiles side by side, the cloud tiles over them
		local e = SkyArt.ch2.earth
		local earthW = 1.8
		local function tiles(images: { string }, pxW: number, pxH: number)
			local tileW = earthW / #images
			for i, id in images do
				image(layer, id, 0.5 - earthW / 2 + (i - 0.5) * tileW, 0.87, tileW, pxW / #images / pxH)
			end
		end
		tiles(e.images, e.pxW, e.pxH)
		tiles(e.clouds, e.cloudsPxW, e.cloudsPxH)
		local st = SkyArt.ch2.station
		local station = image(layer, st.image, 0.5, 0.32, 0.55, st.pxW / st.pxH)
		local sat = SkyArt.ch2.satellites[1]
		local satImg = image(layer, sat.image, 0.2, 0.5, 0.24, sat.pxW / sat.pxH)
		table.insert(movers, function(t: number)
			station.Position = UDim2.fromScale(0.5 + math.sin(t * 0.2) * 0.03, 0.32)
			satImg.Position = UDim2.fromScale((0.1 + t * 0.03) % 1.4 - 0.2, 0.5)
		end)
	elseif zoneId == "MoonApproach" then
		local m = SkyArt.ch2.moon
		local moon = image(layer, m.image, 0.55, 0.55, 0.95, m.pxW / m.pxH)
		table.insert(movers, function(t: number)
			moon.Rotation = math.sin(t * 0.1) * 2
		end)
	elseif zoneId == "AsteroidBelt" then
		local g = SkyArt.ch2.dustGlow
		image(layer, g.image, 0.5, 0.6, 1.5, g.pxW / g.pxH, { ImageTransparency = 0.1 })
		for i = 1, 6 do
			local rock = image(layer, SkyArt.ch2.rocks[(i - 1) % #SkyArt.ch2.rocks + 1], 0, 0, 0.08 + 0.05 * (i % 3), 1)
			local x0, y = rng:NextNumber(0, 1.4), 0.35 + rng:NextNumber(0, 0.5)
			local speed, spin = 0.02 + rng:NextNumber(0, 0.03), rng:NextNumber(-20, 20)
			table.insert(movers, function(t: number)
				rock.Position = UDim2.fromScale((x0 + t * speed) % 1.4 - 0.2, y)
				rock.Rotation = t * spin
			end)
		end
	end
end

----------------------------------------------------------------------------
-- the event, animated
----------------------------------------------------------------------------
local function eventLayer(layer: Frame, eventId: string, movers: { Mover }, rng: Random, flash: Frame)
	if eventId == "StarShower" then
		local img, aspect = sprite("starStreak")
		for i = 1, 6 do
			local s = image(layer, img, 0, 0, 0.32, aspect, { Rotation = 28 })
			local offset, speed = rng:NextNumber(0, 1), 0.45 + rng:NextNumber(0, 0.25)
			table.insert(movers, function(t: number)
				local u = (offset + t * speed) % 1.3
				s.Position = UDim2.fromScale(-0.2 + u, -0.15 + u * 0.55 + i * 0.07)
			end)
		end
	elseif eventId == "AuroraNight" then
		-- one ribbon (#814): both tiles sit in one container that carries the sway, and share one
		-- brightness, so the seam never breaks; the tiles only scroll sideways (seamless wrap)
		local img, aspect = sprite("aurora")
		local strip = make("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
		}, layer) :: Frame
		local tiles = {}
		for i = 1, 2 do
			tiles[i] = image(strip, img, 0, 0.32, 1.3, aspect)
		end
		table.insert(movers, function(t: number)
			strip.Position = UDim2.fromScale(0.5, 0.5 + math.sin(t * 0.6) * 0.02)
			local glow = 0.15 + 0.2 * (0.5 + 0.5 * math.sin(t * 1.3))
			for i, a in tiles do
				a.Position = UDim2.fromScale(((i - 1) * 1.3 + t * 0.03) % 2.6 - 0.65, 0.32)
				a.ImageTransparency = glow
			end
		end)
	elseif eventId == "CrystalHail" then
		local img, aspect = sprite("iceShard")
		for _ = 1, 9 do
			local s = image(layer, img, 0, 0, 0.06, aspect)
			local x, offset, speed = rng:NextNumber(0.05, 0.95), rng:NextNumber(0, 1), 0.5 + rng:NextNumber(0, 0.4)
			table.insert(movers, function(t: number)
				s.Position = UDim2.fromScale(x, ((offset + t * speed) % 1.3) - 0.15)
			end)
		end
	elseif eventId == "Thunderstorm" then
		local img, aspect = sprite("stormCloud")
		image(layer, img, 0.3, 0.2, 0.9, aspect)
		image(layer, img, 0.78, 0.26, 0.8, aspect)
		local bimg, baspect = sprite("bolt")
		local bolt = image(layer, bimg, 0.5, 0.55, 0.16, baspect, { Visible = false })
		local nextAt = 0.6
		table.insert(movers, function(t: number)
			if t >= nextAt then
				nextAt = t + 1.2 + rng:NextNumber(0, 1.6)
				bolt.Position = UDim2.fromScale(rng:NextNumber(0.25, 0.75), 0.6)
				bolt.Visible = true
				flash.BackgroundTransparency = 0.45
				TweenService:Create(flash, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
				task.delay(0.16, function()
					bolt.Visible = false
				end)
			end
		end)
	elseif eventId == "WhaleMigration" then
		local img, aspect = sprite("whale")
		local whale = image(layer, img, 0, 0.45, 0.6, aspect, { ImageTransparency = 0.15 })
		table.insert(movers, function(t: number)
			whale.Position = UDim2.fromScale((t * 0.05) % 1.8 - 0.4, 0.45 + math.sin(t * 0.5) * 0.03)
		end)
	elseif eventId == "RiftStorm" then
		local img = sprite("rift")
		local rift = image(layer, img, 0.5, 0.45, 0.7, 1)
		table.insert(movers, function(t: number)
			rift.Rotation = t * 12
			rift.ImageTransparency = 0.1 + 0.15 * (0.5 + 0.5 * math.sin(t * 1.7))
		end)
	elseif eventId == "NebulaBloom" then
		local img, aspect = sprite("nebula")
		for i = 1, 2 do
			local n = image(layer, img, 0, 0.4, 1.0, aspect)
			table.insert(movers, function(t: number)
				n.Position = UDim2.fromScale(0.3 + 0.4 * (i - 1) + math.sin(t * 0.2 + i) * 0.05, 0.35 + 0.2 * (i - 1))
				n.ImageTransparency = 0.2 + 0.2 * (0.5 + 0.5 * math.sin(t * 0.9 + i * 2))
			end)
		end
	elseif eventId == "SolarFlare" then
		local img = sprite("flare")
		local flare = image(layer, img, 0.78, 0.24, 0.6, 1)
		local warm = make("Frame", {
			BackgroundColor3 = Color3.fromRGB(255, 170, 90),
			BackgroundTransparency = 0.82,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
		}, layer)
		table.insert(movers, function(t: number)
			local k = 0.5 + 0.5 * math.sin(t * 2.2)
			flare.Size = UDim2.fromScale(0.55 + 0.1 * k, 0.55 + 0.1 * k)
			warm.BackgroundTransparency = 0.78 + 0.1 * k
		end)
	elseif eventId == "CometPass" then
		local img, aspect = sprite("comet")
		local comet = image(layer, img, 0, 0.36, 0.7, aspect, { Rotation = -8 })
		table.insert(movers, function(t: number)
			local u = (t * 0.09) % 1.6
			comet.Position = UDim2.fromScale(-0.4 + u, 0.42 - u * 0.12)
		end)
	elseif eventId == "Eclipse" then
		make("Frame", {
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
		}, layer)
		local img = sprite("eclipse")
		local disc = image(layer, img, 0.5, 0.42, 0.55, 1)
		table.insert(movers, function(t: number)
			disc.ImageTransparency = 0.05 * (0.5 + 0.5 * math.sin(t * 1.4))
		end)
	elseif eventId == "BloodMoon" then
		make("Frame", {
			BackgroundColor3 = Color3.fromRGB(150, 20, 24),
			BackgroundTransparency = 0.7,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
		}, layer)
		local img = sprite("bloodMoon")
		local moon = image(layer, img, 0.55, 0.5, 0.8, 1)
		table.insert(movers, function(t: number)
			moon.Rotation = math.sin(t * 0.12) * 3
		end)
	end
end

----------------------------------------------------------------------------
-- the eyepiece
----------------------------------------------------------------------------
function TelescopeView.new(parent: Instance): View
	local frame: Frame = make("Frame", {
		Name = "Eyepiece",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.27, 0.54),
		Size = UDim2.fromScale(0.62, 0.62),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		BackgroundTransparency = 1,
		Visible = false,
	}, parent)
	make("UISizeConstraint", { MaxSize = Vector2.new(560, 560) }, frame)
	-- the round view: a CanvasGroup clips its children to the rounded (circular) corner
	local lens: CanvasGroup = make("CanvasGroup", {
		Name = "Lens",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		GroupTransparency = 1,
	}, frame)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, lens)
	local ring: Frame = make("Frame", {
		Name = "Ring",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, frame)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, ring)
	make("UIStroke", { Color = RING, Thickness = 5, Transparency = 0.15 }, ring)
	local caption: TextLabel = make("TextLabel", {
		Name = "Caption",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 1, 8),
		Size = UDim2.new(1.2, 0, 0, 22),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextScaled = true,
		TextColor3 = INK,
		TextStrokeTransparency = 0.5,
		Text = "",
	}, frame)
	make("UITextSizeConstraint", { MaxTextSize = 20 }, caption)

	local scene: Frame? = nil
	local conn: RBXScriptConnection? = nil
	local shownKey = ""

	local function clear()
		if conn then
			conn:Disconnect()
			conn = nil
		end
		if scene then
			scene:Destroy()
			scene = nil
		end
	end

	local view: View
	view = {
		frame = frame,
		show = function(chapter: number, zoneId: string, eventId: string?)
			local key = string.format("%d/%s/%s", chapter, zoneId, eventId or "")
			if key == shownKey and frame.Visible then
				return
			end
			shownKey = key
			clear()
			local zone = Chapters.zoneById[zoneId]
			local mid = if zone then (zone.from + zone.to) / 2 * 10 else 0 -- demo units
			local keys = if chapter >= 2 then SkyArt.ch2.sky else SkyArt.sky
			local top, bot = skyAt(keys, mid)
			local s: Frame = make("Frame", {
				Name = "Scene",
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = Color3.new(1, 1, 1),
				BorderSizePixel = 0,
			}, lens)
			make("UIGradient", { Rotation = 90, Color = ColorSequence.new(top, bot) }, s)
			scene = s
			local seed = chapter
			for i = 1, #key do
				seed = (seed * 31 + string.byte(key, i)) % 2147483647
			end
			local rng = Random.new(seed)
			local movers: { Mover } = {}
			-- a few stars when the sky is dark enough
			if luminance(top) < 0.35 then
				for _ = 1, 26 do
					local px = rng:NextInteger(2, 4)
					local star = make("Frame", {
						AnchorPoint = Vector2.new(0.5, 0.5),
						Position = UDim2.fromScale(rng:NextNumber(0.05, 0.95), rng:NextNumber(0.05, 0.7)),
						Size = UDim2.fromOffset(px, px),
						BackgroundColor3 = Color3.fromRGB(235, 242, 255),
						BackgroundTransparency = rng:NextNumber(0, 0.4),
						BorderSizePixel = 0,
					}, s)
					make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, star)
				end
			end
			local layer: Frame =
				make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 2 }, s)
			landmarks(layer, zoneId, movers, rng)
			local flash: Frame = make("Frame", {
				Name = "Flash",
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = Color3.new(1, 1, 1),
				BackgroundTransparency = 1,
				BorderSizePixel = 0,
				ZIndex = 4,
			}, s)
			if eventId then
				-- same order as the flight (SkyEventFx OFFSET vs SkyController DEPTH): far events behind the
				-- landmarks (moon, planet, Earth, station), near ones in front of them
				local z = if BEHIND_LANDMARKS[eventId] then 1 else 3
				local ev: Frame =
					make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = z }, s)
				eventLayer(ev, eventId, movers, rng, flash)
			end
			local zName = if zone then zone.name else zoneId
			local ev = if eventId then SkyEvents.byId[eventId] else nil
			caption.Text = if ev then string.format("%s  ·  %s", zName, ev.name) else zName .. "  ·  calm sky"
			caption.TextColor3 = if ev then (SkyEventArt.colors[eventId :: string] or INK) else MUTED
			-- refocus: the view swims in from a soft zoom
			frame.Visible = true
			lens.GroupTransparency = 0.6
			s.Size = UDim2.fromScale(1.12, 1.12)
			s.Position = UDim2.fromScale(-0.06, -0.06)
			TweenService:Create(lens, TweenInfo.new(0.35), { GroupTransparency = 0 }):Play()
			TweenService:Create(s, TweenInfo.new(0.5, Enum.EasingStyle.Quad), {
				Size = UDim2.fromScale(1, 1),
				Position = UDim2.fromScale(0, 0),
			}):Play()
			local t = 0
			conn = RunService.RenderStepped:Connect(function(dt: number)
				t += dt
				for _, m in movers do
					m(t, dt)
				end
			end)
		end,
		hide = function()
			shownKey = ""
			clear()
			frame.Visible = false
		end,
		destroy = function()
			clear()
			frame:Destroy()
		end,
		fitBeside = function(panel: GuiObject): () -> ()
			local limit = frame:FindFirstChildOfClass("UISizeConstraint")
			local function fit()
				local sg = frame:FindFirstAncestorOfClass("ScreenGui")
				if not sg or not limit or panel.AbsoluteSize.X < 1 or sg.AbsoluteSize.X < 1 then
					return
				end
				local uiScale = sg:FindFirstChildOfClass("UIScale")
				local s = if uiScale then math.max(uiScale.Scale, 0.01) else 1
				local room = panel.AbsolutePosition.X - sg.AbsolutePosition.X -- px left of the panel
				local margin = 16 * s
				-- centred in that room; diameter (logical): 66 % of the screen height (room for the
				-- caption under it), at most the room's width minus margins, at most 560
				frame.Position = UDim2.fromScale((room / 2) / sg.AbsoluteSize.X, 0.5)
				local byHeight = 0.66 * sg.AbsoluteSize.Y / s
				local byRoom = (room - 2 * margin) / s
				local d = math.floor(math.max(40, math.min(560, byHeight, byRoom)))
				frame.SizeConstraint = Enum.SizeConstraint.RelativeXY
				frame.Size = UDim2.fromOffset(d, d)
				limit.MaxSize = Vector2.new(560, 560)
			end
			local conns: { RBXScriptConnection } = {
				panel:GetPropertyChangedSignal("AbsolutePosition"):Connect(fit),
				panel:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit),
				frame:GetPropertyChangedSignal("Visible"):Connect(fit),
				frame:GetPropertyChangedSignal("Parent"):Connect(fit),
			}
			local sg0 = frame:FindFirstAncestorOfClass("ScreenGui")
			if sg0 then
				table.insert(conns, sg0:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit))
			end
			fit()
			return function()
				for _, c in conns do
					c:Disconnect()
				end
			end
		end,
	}
	return view
end

return TelescopeView
