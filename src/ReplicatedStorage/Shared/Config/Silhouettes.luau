--!strict
-- Giant sky silhouettes (Stage 3, #162): 1-2 friendly giants glide far behind the flight sky per
-- run, "something big out there". Art: art/silhouettes.py -> art/out/silhouettes (uploaded by the
-- lead). Both images face right; the controller mirrors them for a right-to-left glide.
-- Sizes and the vertical band are in DEMO SCREEN UNITS (the view is 620 units tall, like SkyArt).

export type Shape = { name: string, image: string, pxW: number, pxH: number, unitsW: number }

local Silhouettes = {}

-- pxW/pxH must match the uploaded PNG exactly: the right-to-left glide mirrors the image with
-- ImageRectOffset/ImageRectSize in pixels (re-export the art -> update these numbers)
Silhouettes.shapes = {
	{ name = "Whale", image = "rbxassetid://71920520260786", pxW = 1024, pxH = 512, unitsW = 600 },
	{ name = "RibbonFish", image = "rbxassetid://75062401037594", pxW = 1024, pxH = 384, unitsW = 720 },
} :: { Shape }

Silhouettes.count = { min = 1, max = 2 } -- per run
-- when each giant starts (seconds after deploy): the first early, the second later in the run
Silhouettes.startWindows = { { 6, 24 }, { 34, 70 } }
Silhouettes.glideSeconds = { min = 22, max = 30 } -- time to cross the whole view
Silhouettes.scale = { min = 0.8, max = 1.15 }
Silhouettes.band = { min = 0.24, max = 0.5 } -- centre height, fraction of the view from the top
Silhouettes.bob = { units = 10, period = 9 } -- slow up/down drift while gliding
Silhouettes.fadeSeconds = 3 -- fade in at the start, out at the end
Silhouettes.parallax = 0.04 -- how much the drone's sideways travel shifts them (far away = small)

-- altitude (#815, same rule as the sky events): a giant lives in the zone it started in. Climbing
-- slides it down the screen by `altRate` demo units per unit of altitude, and it fades out over
-- `edgeFade` units at a zone border (not at the ground or the flight ceiling, which are not exits).
Silhouettes.zoneUnits = 2000 -- zone height in demo units (200 studs)
Silhouettes.zoneCount = 3 -- zones per chapter: the ceiling is zoneUnits * zoneCount
Silhouettes.altRate = 0.02
Silhouettes.edgeFade = 80 -- 8 studs

-- tint: dark navy at low alpha in the day sky, pale lavender up in space (navy is invisible on black)
Silhouettes.tintLow = Color3.fromRGB(28, 40, 92)
Silhouettes.alphaLow = 0.18
Silhouettes.tintHigh = Color3.fromRGB(196, 186, 240)
Silhouettes.alphaHigh = 0.13
-- camera altitude (demo units, like SkyController) where the tint blends from low to high
Silhouettes.tintAltStart = 2600
Silhouettes.tintAltEnd = 4200

return Silhouettes
