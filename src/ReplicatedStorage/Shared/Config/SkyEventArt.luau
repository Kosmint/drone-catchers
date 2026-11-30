--!strict
-- Sky Event art (Stage 8 #284), drawn by art/sky_events.py in the flat low-poly look of the flight
-- demo (art/demo_sky.py) and uploaded by the lead. Read by the event visuals (SkyEventController,
-- helper) and the Observatory sky map (#286). Sizes are the image pixels.
--
-- Suggested use per event (the controller decides the details):
--   StarShower     streaks fall diagonally across the sky layer + sparkle particles (Edge of Space)
--   AuroraNight    the aurora ribbon tiles across the upper sky layer, slow horizontal drift
--   CrystalHail    ice shards as particles falling past the drone (Edge of Space)
--   Thunderstorm   storm clouds darken the Sunset Heights sky; a bolt + white screen flash now and then
--   WhaleMigration one or two whales glide slowly across the far sky layer (any zone)
--   RiftStorm      the rift slowly turns far behind the clouds, sparkles drift out of it (any zone)

export type Sprite = { image: string, pxW: number, pxH: number }

local function sprite(id: string, w: number, h: number): Sprite
	return { image = "rbxassetid://" .. id, pxW = w, pxH = h }
end

local SkyEventArt = {}

SkyEventArt.sprites = {
	starStreak = sprite("95139349436978", 320, 64), -- head on the right
	starSpark = sprite("130033040782226", 48, 48),
	aurora = sprite("94361546323830", 1024, 256), -- tiles horizontally
	iceShard = sprite("117769018864888", 64, 128),
	stormCloud = sprite("86038782805471", 512, 256),
	bolt = sprite("136330937348670", 96, 256),
	whale = sprite("112192433445031", 900, 360), -- faces right
	rift = sprite("139333025145442", 512, 512),
} :: { [string]: Sprite }

-- 128 px round badges for the HUD "EVENT ACTIVE" chip and the Observatory, keyed by Config/SkyEvents id
SkyEventArt.icons = {
	StarShower = "rbxassetid://84376664763755",
	AuroraNight = "rbxassetid://121572876730937",
	CrystalHail = "rbxassetid://112341153337427",
	Thunderstorm = "rbxassetid://123379360628438",
	WhaleMigration = "rbxassetid://136050897153765",
	RiftStorm = "rbxassetid://128831152073070",
} :: { [string]: string }

-- one accent colour per event (chip border, sky map glow), matching the art
SkyEventArt.colors = {
	StarShower = Color3.fromRGB(255, 210, 60),
	AuroraNight = Color3.fromRGB(124, 245, 200),
	CrystalHail = Color3.fromRGB(134, 214, 245),
	Thunderstorm = Color3.fromRGB(176, 150, 255), -- storm violet (StarShower keeps the gold)
	WhaleMigration = Color3.fromRGB(127, 168, 232),
	RiftStorm = Color3.fromRGB(164, 76, 255),
} :: { [string]: Color3 }

return SkyEventArt
