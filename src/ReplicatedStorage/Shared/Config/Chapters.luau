--!strict
-- Chapters and zones (plan/02_CONTENT.md §2).
-- Flight altitude is VIRTUAL: `from`/`to` are world studs inside the chapter's
-- flight column (200 studs per zone = 2000 units of the approved demo); `km` is
-- what the HUD shows. Only Chapter 1 is fully specified now.
export type Zone = {
	id: string,
	name: string,
	from: number, -- studs (bottom of zone in flight space)
	to: number, -- studs (top)
	kmFrom: number,
	kmTo: number,
	baseValue: number, -- creature value base for this zone
	sunlight: boolean?, -- true = no air blocks the sun: BoostRules.sunlightDrainMult applies here (#428)
}

export type Chapter = {
	id: number,
	name: string,
	tech: string, -- propulsion tech required
	zones: { Zone },
}

local chapters: { Chapter } = {
	{
		id = 1,
		name = "Earth",
		tech = "Chemical",
		zones = {
			-- same layers and km as the approved demo (km = demo units / 57); later chapters stretch far higher
			{ id = "LowSky", name = "Low Sky", from = 0, to = 200, kmFrom = 0, kmTo = 35, baseValue = 10 },
			{
				id = "SunsetHeights",
				name = "Sunset Heights",
				from = 200,
				to = 400,
				kmFrom = 35,
				kmTo = 70,
				baseValue = 25,
			},
			{
				id = "EdgeOfSpace",
				name = "Edge of Space",
				from = 400,
				to = 600,
				kmFrom = 70,
				kmTo = 105,
				baseValue = 60,
			},
		},
	},
	{
		id = 2,
		name = "Near Space",
		tech = "OrbitalBooster",
		zones = {
			{
				id = "LowOrbit",
				name = "Low Orbit",
				from = 0,
				to = 200,
				kmFrom = 100,
				kmTo = 2000,
				baseValue = 150,
				sunlight = true,
			},
			{
				id = "MoonApproach",
				name = "Moon Approach",
				from = 200,
				to = 400,
				kmFrom = 2000,
				kmTo = 380000,
				baseValue = 400,
				sunlight = true,
			},
			{
				id = "AsteroidBelt",
				name = "Asteroid Belt",
				from = 400,
				to = 600,
				kmFrom = 380000,
				kmTo = 500000,
				baseValue = 1000,
				sunlight = true,
			},
		},
	},
}

local zoneById: { [string]: Zone } = {}
local zoneChapter: { [string]: number } = {}
for _, ch in chapters do
	for _, z in ch.zones do
		zoneById[z.id] = z
		zoneChapter[z.id] = ch.id
	end
end

local Chapters = {
	list = chapters,
	zoneById = zoneById,
	zoneChapter = zoneChapter,
}

function Chapters.get(id: number): Chapter
	local ch = chapters[id]
	assert(ch, "Unknown chapter: " .. tostring(id))
	return ch
end

-- Which zone of a chapter contains this flight-space altitude (studs).
function Chapters.zoneAt(chapterId: number, y: number): Zone
	local zones = Chapters.get(chapterId).zones
	for _, z in zones do
		if y < z.to then
			return z
		end
	end
	return zones[#zones]
end

-- Studs -> displayed km (linear inside each zone).
function Chapters.toKm(chapterId: number, y: number): number
	local z = Chapters.zoneAt(chapterId, y)
	local t = math.clamp((y - z.from) / (z.to - z.from), 0, 1)
	return z.kmFrom + (z.kmTo - z.kmFrom) * t
end

return Chapters
