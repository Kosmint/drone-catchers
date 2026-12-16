--!strict
-- Flight sky art in the style of the approved Stage 0.5 demo (art/demo_sky.py -> art/out/demo).
-- Sizes are in DEMO UNITS (the demo canvas is 620 units tall = Balance.flight.viewHeight studs).
-- Cloud images are neutral grey shading; SkyController tints them per altitude like the demo.

export type CloudArt = { image: string, unitsW: number, unitsH: number, originU: number, originV: number }

local SkyArt = {}

SkyArt.clouds = {
	{ image = "rbxassetid://125183408553249", unitsW = 265.14, unitsH = 158.52, originU = 0.4851, originV = 0.5816 },
	{ image = "rbxassetid://83477122971234", unitsW = 350.91, unitsH = 200.11, originU = 0.5232, originV = 0.5907 },
	{ image = "rbxassetid://78212555138558", unitsW = 235.76, unitsH = 158.61, originU = 0.5285, originV = 0.6139 },
	{ image = "rbxassetid://138459197346180", unitsW = 318.94, unitsH = 191.19, originU = 0.5202, originV = 0.5751 },
	{ image = "rbxassetid://91804615781905", unitsW = 355.81, unitsH = 211.08, originU = 0.4852, originV = 0.5802 },
	{ image = "rbxassetid://82736910857271", unitsW = 341.09, unitsH = 204.03, originU = 0.5300, originV = 0.5419 },
	{ image = "rbxassetid://128783540978585", unitsW = 346.46, unitsH = 206.98, originU = 0.5201, originV = 0.6641 },
	{ image = "rbxassetid://100740558383842", unitsW = 261.66, unitsH = 147.59, originU = 0.5053, originV = 0.6043 },
} :: { CloudArt }
SkyArt.cloudBaseTone = 0.93 -- grey level of the base faces in the cloud images

-- ringed planet: image 512x300, planet radius 120 px (demo radius 70 units)
SkyArt.planet = { image = "rbxassetid://90963176051461", pxW = 512, pxH = 300, radiusPx = 120 }
-- moon: image 240x240, radius 110 px
SkyArt.moon = { image = "rbxassetid://91573281865447", pxW = 240, pxH = 240, radiusPx = 110 }
-- Earth cap: faceted low-poly globe in two tiles (left, right) of 990x607 px; together they cover
-- 2642 x 810 units, the curve top sits 90 units below the image top (rim glow above).
-- As altitude climbs from altStart to altEnd, the Earth sinks from filling fillStart of the
-- screen height down to fillEnd and shrinks from scaleStart to scaleEnd so the curve looks rounder.
SkyArt.earth = {
	images = { "rbxassetid://131693576054567", "rbxassetid://125587510005507" },
	pxW = 1980,
	pxH = 607,
	unitsW = 2642.5,
	unitsH = 810,
	topU = 90,
	radius = 1500,
	altStart = 3700,
	altEnd = 6000,
	fillStart = 0.37,
	fillEnd = 0.20,
	scaleStart = 1.0,
	scaleEnd = 0.72,
}
SkyArt.sunGlow = "rbxassetid://72749050278410"
-- rift landmarks (#530 part 2, art/rift_sky.py -> art/out/rift): one far, horizontally tileable
-- layer per rift tier (1024x400 px). anchor "bottom" sits on the bottom of the screen, "top" hangs
-- from the top, just under the drone-feed header (topOffset units). heightFrac = card height as a
-- share of the screen height; parallax = scroll factor; alpha = max opacity (a tier may override
-- heightFrac and alpha).
SkyArt.riftLandmarks = {
	pxW = 1024,
	pxH = 400,
	heightFrac = 0.42,
	parallax = 0.12,
	topOffset = 40,
	alpha = 0.7, -- at most: a far, hazy layer, so rift creatures in front of it stay readable
	tiers = {
		{ image = "rbxassetid://128302630736140", anchor = "bottom" }, -- 1 Anomaly: broken cubes
		{ image = "rbxassetid://95543855677089", anchor = "bottom", pulse = true }, -- 2 Flicker: bolt spires
		{ image = "rbxassetid://74642863425287", anchor = "bottom" }, -- 3 Static: banded slabs
		{ image = "rbxassetid://135141106522894", anchor = "bottom", heightFrac = 0.62 }, -- 4 Echo: echoing range (low peaks: taller card so they clear the cargo bar)
		{ image = "rbxassetid://132090857838684", anchor = "top", alpha = 0.9 }, -- 5 Mirage: hanging desert
		{ image = "rbxassetid://80276663392691", anchor = "bottom" }, -- 6 Prism: crystal prisms, rainbow bands
		{ image = "rbxassetid://135877045486816", anchor = "bottom" }, -- 7 Abyssal: dark trench, glowing points
		{ image = "rbxassetid://127121391916040", anchor = "bottom" }, -- 8 Hollow: outline-only arches
		{ image = "rbxassetid://95780959672164", anchor = "top", alpha = 0.9 }, -- 9 Null: a few white fragments with dark edges (read on the white-to-black sky)
	},
}

-- far mountains (demo depth 0.3): 4 tiles of 1300 units from x = -2600, heights +380 .. -340 units
SkyArt.mountains = {
	images = {
		"rbxassetid://131659522168320",
		"rbxassetid://127716657159557",
		"rbxassetid://130803215536282",
		"rbxassetid://82375967419236",
	},
	x0 = -2600,
	tileW = 1300,
	top = 380,
	bottom = -340,
	depth = 0.3,
}

-- demo sky gradient keyframes (altitude in demo units: 10 per stud)
SkyArt.sky = {
	{ a = 0, top = Color3.fromRGB(118, 196, 240), bot = Color3.fromRGB(255, 226, 198) },
	{ a = 2200, top = Color3.fromRGB(146, 128, 214), bot = Color3.fromRGB(255, 178, 140) },
	{ a = 4200, top = Color3.fromRGB(42, 36, 92), bot = Color3.fromRGB(124, 92, 172) },
	{ a = 6000, top = Color3.fromRGB(8, 10, 30), bot = Color3.fromRGB(36, 38, 88) },
}

-- Chapter 2 (Near Space, #338): art from art/ch2_sky.py and art/ch2_earth.py (ids in
-- art/out/ch2/assets.json).
-- SkyController uses it when the run's chapter is 2: a black-navy sky, no clouds or mountains,
-- the Earth below Low Orbit, satellites and a station, the big Moon (Moon Approach), and a
-- dust band with faceted rocks (Asteroid Belt).
SkyArt.ch2 = {
	sky = {
		{ a = 0, top = Color3.fromRGB(6, 8, 22), bot = Color3.fromRGB(22, 34, 78) },
		{ a = 2200, top = Color3.fromRGB(8, 6, 24), bot = Color3.fromRGB(34, 26, 66) },
		{ a = 4200, top = Color3.fromRGB(10, 8, 20), bot = Color3.fromRGB(46, 30, 40) },
		{ a = 6000, top = Color3.fromRGB(8, 6, 16), bot = Color3.fromRGB(40, 26, 34) },
	},
	-- the Earth below Low Orbit (#404): ground in three tiles, clouds in two, both unitsW x unitsH
	-- units with the globe's top topU units below the image top. Placed by Shared/OrbitEarth.
	earth = {
		images = { "rbxassetid://100795788170839", "rbxassetid://99221558100911", "rbxassetid://76530452742144" },
		pxW = 3072,
		pxH = 810,
		clouds = { "rbxassetid://111517847239972", "rbxassetid://109617294495507" },
		cloudsPxW = 2048,
		cloudsPxH = 540,
		unitsW = 1994.44,
		unitsH = 526,
		topU = 56,
		radius = 1200,
	},
	moon = { image = "rbxassetid://139542223215973", pxW = 1000, pxH = 1000, radiusPx = 470.0 },
	station = { image = "rbxassetid://124849816735178", pxW = 1024, pxH = 512 },
	satellites = {
		{ image = "rbxassetid://127164416946532", pxW = 512, pxH = 256 },
		{ image = "rbxassetid://136097880712705", pxW = 512, pxH = 256 },
	},
	dustGlow = { image = "rbxassetid://84135858255191", pxW = 1024, pxH = 256 },
	rocks = {
		"rbxassetid://126670523997016",
		"rbxassetid://115144095513936",
		"rbxassetid://96915284802162",
		"rbxassetid://94764351157427",
		"rbxassetid://82000401989725",
		"rbxassetid://80116469802479",
	},
}

return SkyArt
