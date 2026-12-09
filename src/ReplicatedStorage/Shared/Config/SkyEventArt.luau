--!strict
-- Sky Event art (Stage 8 #284), drawn by art/sky_events.py in the flat low-poly look of the flight
-- demo (art/demo_sky.py) and uploaded by the lead. Read by the event visuals (SkyEventController,
-- helper) and the Observatory sky map (#286). Sizes are the image pixels.
--
-- Suggested use per event (the controller decides the details):
--   StarShower     streaks fall diagonally across the sky layer + sparkle particles (Edge of Space)
--   AuroraNight    the northern-lights curtain tiles across the upper sky layer, slow horizontal drift
--   CrystalHail    ice shards as particles falling past the drone (Edge of Space)
--   Thunderstorm   storm clouds darken the Sunset Heights sky; a bolt + white screen flash now and then
--   WhaleMigration one or two whales glide slowly across the far sky layer (any zone)
--   RiftStorm      the rift slowly turns far behind the clouds, sparkles drift out of it (any zone)

export type Sprite = { image: string, pxW: number, pxH: number }

-- an empty id = not uploaded yet: the image stays "" (nothing to preload, nothing drawn)
local function sprite(id: string, w: number, h: number): Sprite
	return { image = if id == "" then "" else "rbxassetid://" .. id, pxW = w, pxH = h }
end

local SkyEventArt = {}

SkyEventArt.sprites = {
	starStreak = sprite("95139349436978", 320, 64), -- head on the right
	starSpark = sprite("130033040782226", 48, 48),
	aurora = sprite("104998638184636", 1024, 256), -- tiles horizontally; northern-lights curtain (#826)
	iceShard = sprite("117769018864888", 64, 128),
	stormCloud = sprite("86038782805471", 512, 256),
	bolt = sprite("136330937348670", 96, 256),
	whale = sprite("112192433445031", 900, 360), -- faces right
	rift = sprite("139333025145442", 512, 512),
	-- Chapter 2 (#341, art/sky_events.py); ids are filled in by the lead after the upload
	--   NebulaBloom gas clouds drift over the sky (any Chapter 2 zone)
	--   SolarFlare  a flare starburst low in a corner, pulsing, warm tint over the sky
	--   CometPass   a comet crosses the sky slowly, head right
	--   Eclipse     the dark disc + corona hangs in the sky, the sky darkens
	--   BloodMoon   a big red Moon rises over the Moon Approach sky, red tint
	nebula = sprite("103100195266638", 512, 320),
	flare = sprite("120475698614086", 512, 512),
	comet = sprite("132707435437827", 640, 160), -- head on the right
	eclipse = sprite("131314193299789", 512, 512),
	bloodMoon = sprite("80176756218880", 512, 512),
} :: { [string]: Sprite }

-- 128 px round badges for the HUD "EVENT ACTIVE" chip and the Observatory, keyed by Config/SkyEvents id
SkyEventArt.icons = {
	StarShower = "rbxassetid://84376664763755",
	AuroraNight = "rbxassetid://80998299829691",
	CrystalHail = "rbxassetid://112341153337427",
	Thunderstorm = "rbxassetid://123379360628438",
	WhaleMigration = "rbxassetid://136050897153765",
	RiftStorm = "rbxassetid://128831152073070",
	-- Chapter 2 (uploaded by the lead, 2026-12-02)
	NebulaBloom = "rbxassetid://96535994870724",
	SolarFlare = "rbxassetid://112335012885954",
	CometPass = "rbxassetid://137271782021692",
	Eclipse = "rbxassetid://115348274429477",
	BloodMoon = "rbxassetid://95627725314520",
} :: { [string]: string }

-- one accent colour per event (chip border, sky map glow), matching the art
SkyEventArt.colors = {
	StarShower = Color3.fromRGB(255, 210, 60),
	AuroraNight = Color3.fromRGB(124, 245, 200),
	CrystalHail = Color3.fromRGB(134, 214, 245),
	Thunderstorm = Color3.fromRGB(176, 150, 255), -- storm violet (StarShower keeps the gold)
	WhaleMigration = Color3.fromRGB(127, 168, 232),
	RiftStorm = Color3.fromRGB(164, 76, 255),
	NebulaBloom = Color3.fromRGB(255, 122, 217),
	SolarFlare = Color3.fromRGB(255, 154, 60),
	CometPass = Color3.fromRGB(143, 216, 255),
	Eclipse = Color3.fromRGB(255, 200, 74),
	BloodMoon = Color3.fromRGB(229, 72, 63),
} :: { [string]: Color3 }

return SkyEventArt
