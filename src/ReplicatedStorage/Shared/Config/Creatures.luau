--!strict
-- Creature roster (plan/02_CONTENT.md §3). Chapters 1 and 2; others added per stage.
-- boost = { family, stat, amount } — amount is a fraction (0.02 = +2%).
-- A creature's chapter is its zone's chapter (Config/Chapters). Code that loops over the roster
-- must use `upTo(maxChapter)` / `inChapter(chapter)` (maxChapter = Stats.maxChapter(data)), so a
-- player still in Chapter 1 never sees, rolls or counts a later chapter's creature.
export type Boost = { family: string, stat: string, amount: number }
export type Creature = {
	id: string,
	name: string,
	zone: string,
	rarity: string,
	behavior: string,
	resistMult: number?, -- multiplier on rarity resistance (e.g. Heavy)
	boost: Boost,
	condition: string?, -- sky event required to spawn
	lore: string,
	color: Color3, -- body tint (placeholder visuals, UI accents)
	look: string?, -- notes for the Blender creature kit (art/creatures-fable): silhouette, colours vs. zone sky
	rift: string?, -- Config/Rifts id: only spawns inside that rift (RiftSpawns), never in a chapter zone
	pet: boolean?, -- Robux pet (Config/Monetization): bought, never spawns, not in any collection count
	riftWeight: number?, -- pick weight inside its rift (default 1); < 1 = colossal: rare, at most one per rift (RiftSpawns)
}

local Chapters = require(script.Parent.Chapters)

local rgb = Color3.fromRGB
local list: { Creature } = {
	-- Low Sky
	{
		id = "CloudPuff",
		color = rgb(243, 246, 251),
		name = "Cloud Puff",
		zone = "LowSky",
		rarity = "Common",
		behavior = "Drifter",
		boost = { family = "Money", stat = "income", amount = 0.02 },
		lore = "Soft as a cloud and twice as lazy.",
	},
	{
		id = "BreezeFin",
		color = rgb(159, 227, 224),
		name = "Breeze Fin",
		zone = "LowSky",
		rarity = "Common",
		behavior = "Swarm",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.02 },
		lore = "Schools of them ride the morning wind.",
	},
	{
		id = "ChimeLark",
		color = rgb(176, 168, 255),
		name = "Chime Lark",
		zone = "LowSky",
		rarity = "Common",
		behavior = "Caller",
		boost = { family = "Luck", stat = "scannerRange", amount = 0.02 },
		lore = "Sings a bright sky chime that calls its friends over for a chat.",
	},
	{
		id = "SkySkipper",
		color = rgb(255, 210, 122),
		name = "Sky Skipper",
		zone = "LowSky",
		rarity = "Uncommon",
		behavior = "Skittish",
		boost = { family = "Speed", stat = "launchCooldown", amount = 0.03 },
		lore = "Darts away the moment it notices you.",
	},
	{
		id = "DewWing",
		color = rgb(189, 240, 214),
		name = "Dew Wing",
		zone = "LowSky",
		rarity = "Uncommon",
		behavior = "Drifter",
		boost = { family = "Time", stat = "offlineCap", amount = 0.05 },
		lore = "Its wings collect morning dew.",
	},
	{
		id = "HaloGlider",
		color = rgb(191, 224, 255),
		name = "Halo Glider",
		zone = "LowSky",
		rarity = "Rare",
		behavior = "Skittish",
		boost = { family = "Luck", stat = "luck", amount = 0.02 },
		lore = "A ring of light follows it everywhere.",
	},
	{
		id = "NimbusWink",
		color = rgb(255, 142, 178),
		name = "Nimbus Wink",
		zone = "LowSky",
		rarity = "Rare",
		behavior = "Mimic",
		boost = { family = "Luck", stat = "scannerRange", amount = 0.03 },
		lore = "Pretends to be a harmless cloud until you get too close.",
	},
	-- Sunset Heights (from the approved demo)
	{
		id = "DuskMoth",
		color = rgb(231, 179, 217),
		name = "Dusk Moth",
		zone = "SunsetHeights",
		rarity = "Common",
		behavior = "Drifter",
		boost = { family = "Protection", stat = "armor", amount = 0.03 },
		lore = "Follows the last warm light of the day.",
	},
	{
		id = "EmberRay",
		color = rgb(255, 154, 122),
		name = "Ember Ray",
		zone = "SunsetHeights",
		rarity = "Uncommon",
		behavior = "Drifter",
		boost = { family = "Protection", stat = "batteryOnCatch", amount = 0.01 },
		lore = "Glides on the heat rising off sunset clouds.",
	},
	{
		id = "PuffMole",
		color = rgb(255, 222, 128),
		name = "Puff Mole",
		zone = "SunsetHeights",
		rarity = "Uncommon",
		behavior = "Burrower",
		boost = { family = "Money", stat = "income", amount = 0.03 },
		lore = "Tucks itself into cozy sunset clouds and pops out to say hello.",
	},
	{
		id = "AmberKite",
		color = rgb(255, 196, 138),
		name = "Amber Kite",
		zone = "SunsetHeights",
		rarity = "Rare",
		behavior = "Skittish",
		boost = { family = "Money", stat = "sellPrice", amount = 0.05 },
		lore = "Rides the golden edge of the clouds.",
	},
	{
		id = "CinderSnout",
		color = rgb(242, 102, 84),
		name = "Cinder Snout",
		zone = "SunsetHeights",
		rarity = "Rare",
		behavior = "Aggressive",
		resistMult = 1.5,
		boost = { family = "Protection", stat = "armor", amount = 0.05 },
		lore = "A grumpy sunset puffer that bonks any drone invading its favourite cloud.",
	},
	{
		id = "DuskManta",
		color = rgb(143, 111, 214),
		name = "Dusk Manta",
		zone = "SunsetHeights",
		rarity = "Epic",
		behavior = "Skittish",
		boost = { family = "Luck", stat = "luck", amount = 0.03 },
		lore = "A shadow with wings, seen only at dusk.",
	},
	{
		-- Conditional (#142): only in the sky during a meteor shower (Shared/EventSpawns)
		id = "PebbleSurfer",
		color = rgb(255, 176, 92),
		name = "Pebble Surfer",
		zone = "SunsetHeights",
		rarity = "Rare",
		behavior = "Conditional",
		condition = "MeteorShower",
		boost = { family = "Luck", stat = "luck", amount = 0.03 },
		lore = "Catches a glowing pebble from every meteor shower and surfs it until the last spark fades.",
	},
	-- Edge of Space
	{
		id = "StarKrill",
		color = rgb(201, 210, 255),
		name = "Star Krill",
		zone = "EdgeOfSpace",
		rarity = "Common",
		behavior = "Swarm",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.02 },
		lore = "Tiny lights that swarm like a galaxy.",
	},
	{
		id = "AuroraWisp",
		color = rgb(143, 240, 200),
		name = "Aurora Wisp",
		zone = "EdgeOfSpace",
		rarity = "Rare",
		behavior = "Hidden",
		boost = { family = "Luck", stat = "scannerRange", amount = 0.05 },
		lore = "Invisible until the aurora touches it.",
	},
	{
		id = "FrostDrifter",
		color = rgb(207, 234, 255),
		name = "Frost Drifter",
		zone = "EdgeOfSpace",
		rarity = "Epic",
		behavior = "Heavy",
		resistMult = 2,
		boost = { family = "Time", stat = "evolveTime", amount = 0.05 },
		lore = "Slow, cold, and incredibly heavy.",
	},
	{
		id = "Skyhorn",
		color = rgb(255, 241, 194),
		name = "Skyhorn",
		zone = "EdgeOfSpace",
		rarity = "Legendary",
		behavior = "Phaser",
		boost = { family = "Money", stat = "income", amount = 0.10 },
		lore = "Its call can be heard for a hundred kilometers.",
	},
	-- Secret creatures (Stage 11 #593/#602, Config/Secrets): never in a zone spawn table (Secret has
	-- no Rarities.spawnWeights entry and SpawnGen skips the rarity); the server adds one to a run
	-- only through the secret roll (Shared/SecretSpawns). Models: art/creatures-fable (#612).
	{
		id = "HushLantern",
		color = rgb(200, 255, 235),
		name = "Hush Lantern",
		zone = "EdgeOfSpace",
		rarity = "Secret",
		behavior = "Drifter",
		boost = { family = "Luck", stat = "luck", amount = 1.0 },
		lore = "A paper-thin lantern that only lights up when the aurora sings.",
		look = "Mint paper lantern lit from inside (glowing lower half) with teal ribs, caps and a ring handle, "
			.. "violet flapping fins and a hanging tassel; reads against the dark Edge of Space sky. Stage 2 adds "
			.. "an aurora ribbon and a bow, Stage 3 a flame in the handle and violet star lights on the paper.",
	},
	-- Chapter 2: Near Space (plan/02_CONTENT.md §3). Zone skies: Low Orbit = black sky over a big
	-- blue Earth; Moon Approach = black sky, grey Moon and dust; Asteroid Belt = brown rocks with a
	-- warm dust glow. Body colours are picked to read against those skies.
	-- Low Orbit
	{
		id = "OrbitMite",
		color = rgb(120, 230, 255),
		name = "Orbit Mite",
		zone = "LowOrbit",
		rarity = "Common",
		behavior = "Swarm",
		boost = { family = "Money", stat = "income", amount = 0.03 },
		lore = "Tiny mites that circle the Earth in neat little rings.",
		look = "Round beetle-bot body with a thin ring around it like a mini planet; cyan body, white ring, "
			.. "Neon dot eyes. Small (swarm), must read as a bright dot against the black sky.",
	},
	{
		id = "SolarLeaf",
		color = rgb(150, 235, 110),
		name = "Solar Leaf",
		zone = "LowOrbit",
		rarity = "Uncommon",
		behavior = "Drifter",
		boost = { family = "Protection", stat = "sunlightRegen", amount = 0.02 },
		lore = "Unfolds its leafy panels to soak up sunshine above the clouds.",
		look = "Flat leaf creature whose leaf blades are solar-panel cells (grid lines); lime green body, "
			.. "gold panel edges. Leaves open and close slowly as it drifts.",
	},
	{
		-- design: Skittish, hides on debris (behaviour detail for the creature/hazard Issues)
		id = "SatCrab",
		color = rgb(230, 230, 240),
		name = "Sat Crab",
		zone = "LowOrbit",
		rarity = "Rare",
		behavior = "Skittish",
		boost = { family = "Speed", stat = "ascentSpeed", amount = 0.05 },
		lore = "Wears an old satellite dish as a shell and hides behind space junk.",
		look = "Crab whose shell is a small satellite dish with one antenna; silver-white shell, orange claws "
			.. "and legs so it separates from grey debris.",
	},
	-- Moon Approach
	{
		id = "CraterMoth",
		color = rgb(200, 190, 175),
		name = "Crater Moth",
		zone = "MoonApproach",
		rarity = "Common",
		behavior = "Drifter",
		boost = { family = "Luck", stat = "creaturesPerZone", amount = 0.02 },
		lore = "Its dusty wings are dotted with tiny moon craters.",
		look = "Fluffy moth with round wings covered in crater spots; warm moon-grey wings, soft yellow "
			.. "antennae tips. Warmer than the Moon so it doesn't vanish in front of it.",
	},
	{
		-- design: Drifter that glows
		id = "LunarJelly",
		color = rgb(190, 215, 255),
		name = "Lunar Jelly",
		zone = "MoonApproach",
		rarity = "Uncommon",
		behavior = "Drifter",
		boost = { family = "Time", stat = "offlineCap", amount = 0.08 },
		lore = "Glows softly like moonlight and drifts without a care.",
		look = "Bell-shaped jellyfish, Glass/Neon pale-blue bell with a glowing core and short ribbon "
			.. "tentacles. Self-lit, so it reads on the black sky.",
	},
	{
		id = "DustSerpent",
		color = rgb(215, 160, 95),
		name = "Dust Serpent",
		zone = "MoonApproach",
		rarity = "Epic",
		behavior = "Aggressive",
		resistMult = 1.5,
		boost = { family = "Protection", stat = "armor", amount = 0.08 },
		lore = "A grumpy dust dragon that guards the road to the Moon.",
		look = "Long segmented serpent with a dusty trail; sandy orange body, darker stripes, a small horn. "
			.. "Cute grumpy face, never scary.",
	},
	{
		id = "GravityPearl",
		color = rgb(240, 225, 255),
		name = "Gravity Pearl",
		zone = "MoonApproach",
		rarity = "Legendary",
		behavior = "Heavy",
		resistMult = 2,
		boost = { family = "Luck", stat = "luck", amount = 0.06 },
		lore = "A heavy, shining pearl with a tiny moon orbiting it.",
		look = "Round pearl creature with a lilac-white pearly body, a tiny orbiting moonlet and a faint "
			.. "ring. Heavy and slow; Legendary gold accents.",
	},
	-- Asteroid Belt
	{
		id = "RockNibbler",
		color = rgb(160, 130, 110),
		name = "Rock Nibbler",
		zone = "AsteroidBelt",
		rarity = "Common",
		behavior = "Swarm",
		boost = { family = "Money", stat = "sellPrice", amount = 0.04 },
		lore = "Nibbles asteroids all day and never gets a tummy ache.",
		look = "Small rocky critter with big front teeth and glowing mint crystal bits on its back; the "
			.. "crystals separate it from the brown rocks.",
	},
	{
		-- design: Skittish and fast
		id = "CometFox",
		color = rgb(110, 200, 255),
		name = "Comet Fox",
		zone = "AsteroidBelt",
		rarity = "Rare",
		behavior = "Skittish",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.06 },
		lore = "Zips between asteroids, leaving a sparkling tail behind.",
		look = "Fox with a long icy-blue comet tail (Neon sparkles); sky-blue body, white chest. Cold "
			.. "colours against the warm belt dust.",
	},
	{
		id = "BeltWarden",
		color = rgb(130, 140, 165),
		name = "Belt Warden",
		zone = "AsteroidBelt",
		rarity = "Epic",
		behavior = "Heavy",
		resistMult = 2,
		boost = { family = "Time", stat = "researchTime", amount = 0.08 },
		lore = "An ancient rocky guardian that keeps the asteroids in line.",
		look = "Big turtle-like guardian with a shell of fitted asteroid plates and purple crystal seams; "
			.. "slate-blue so it reads as a creature, not a rock.",
	},
	{
		-- design: Aggressive + fights back (Mythic)
		id = "VoidOrca",
		color = rgb(40, 35, 70),
		name = "Void Orca",
		zone = "AsteroidBelt",
		rarity = "Mythic",
		behavior = "Aggressive",
		resistMult = 1.5,
		boost = { family = "Money", stat = "income", amount = 0.20 },
		lore = "A star-speckled orca that swims through space and splashes back.",
		look = "Orca with a deep-indigo body full of tiny star specks and a glowing violet belly patch and "
			.. "outline, so it reads on the black sky; Mythic red-orange accents.",
	},
	-- Chapter 2 Secret (#602, Config/Secrets): only through the secret roll, like Hush Lantern.
	{
		id = "RedHollowMoth",
		color = rgb(190, 40, 60),
		name = "Red Hollow Moth",
		zone = "MoonApproach",
		rarity = "Secret",
		behavior = "Drifter",
		boost = { family = "Money", stat = "income", amount = 1.0 },
		lore = "Its hollow wings fill with red light whenever the Blood Moon rises.",
		look = "Dark crimson moth with hollow glowing red forewing frames (the sky shows through), static "
			.. "swallowtail hindwings and a pale glowing crescent on its head; reads against the grey Moon. "
			.. "Stage 2 adds a fluffy blush collar and a tail tuft, Stage 3 a blood-moon eclipse in the "
			.. "crescent and glowing abdomen bands.",
	}, -- Rift creatures (Stage 11 #505, plan/02_CONTENT.md "Rift creatures"): only inside their rift
	-- (Config/Rifts `creatures`, Shared/RiftSpawns), never in a chapter zone. Placeholder look.
	-- R1 Anomaly: glitchy flicker
	{
		id = "GlitchMoth",
		color = rgb(120, 255, 170),
		name = "Glitch Moth",
		zone = "RiftSpace",
		rift = "Anomaly",
		rarity = "Anomalous",
		behavior = "Drifter",
		boost = { family = "Luck", stat = "luck", amount = 0.15 },
		lore = "Its wings skip a frame every time it flaps.",
	},
	{
		id = "StaticKitten",
		color = rgb(255, 90, 210),
		name = "Static Kitten",
		zone = "RiftSpace",
		rift = "Anomaly",
		rarity = "Anomalous",
		behavior = "Skittish",
		boost = { family = "Money", stat = "income", amount = 0.25 },
		lore = "Purrs like a TV between channels. Pet it and your hair stands up.",
	},
	{
		id = "FlickerFish",
		color = rgb(150, 230, 255),
		name = "Flicker Fish",
		zone = "RiftSpace",
		rift = "Anomaly",
		rarity = "Anomalous",
		behavior = "Phaser",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.12 },
		lore = "Swims in and out of the picture like a bad signal.",
	},
	-- R2 Flicker: only visible on light pulses (Phaser)
	{
		id = "StrobeRay",
		color = rgb(255, 240, 120),
		name = "Strobe Ray",
		zone = "RiftSpace",
		rift = "Flicker",
		rarity = "Flickering",
		behavior = "Phaser",
		boost = { family = "Money", stat = "income", amount = 0.35 },
		lore = "Only there when the lights flash. Blink and you miss its wings.",
	},
	{
		id = "BlinkSprite",
		color = rgb(255, 170, 255),
		name = "Blink Sprite",
		zone = "RiftSpace",
		rift = "Flicker",
		rarity = "Flickering",
		behavior = "Skittish",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.18 },
		lore = "Pops up, pops away, giggles somewhere else.",
	},
	-- R3 Static: hidden in the TV snow (Phaser)
	{
		id = "NoiseEel",
		color = rgb(200, 205, 215),
		name = "Noise Eel",
		zone = "RiftSpace",
		rift = "Static",
		rarity = "Static",
		behavior = "Phaser",
		boost = { family = "Luck", stat = "luck", amount = 0.25 },
		lore = "Hums like a TV with no signal and vanishes into the snow.",
	},
	{
		id = "SnowCrab",
		color = rgb(235, 240, 250),
		name = "Snow Crab",
		zone = "RiftSpace",
		rift = "Static",
		rarity = "Static",
		behavior = "Drifter",
		boost = { family = "Money", stat = "income", amount = 0.45 },
		lore = "Sideways-scuttles across the static, hard to tell from the noise.",
	},
	-- R4 Echo: the echo copy comes in a later Issue
	{
		id = "EchoManta",
		color = rgb(110, 200, 255),
		name = "Echo Manta",
		zone = "RiftSpace",
		rift = "Echo",
		rarity = "Echo",
		behavior = "Drifter",
		boost = { family = "Money", stat = "income", amount = 0.6 },
		lore = "Glides in twice, but only one of them is really there.",
	},
	{
		id = "ReverbWisp",
		color = rgb(170, 150, 255),
		name = "Reverb Wisp",
		zone = "RiftSpace",
		rift = "Echo",
		rarity = "Echo",
		behavior = "Skittish",
		boost = { family = "Luck", stat = "luck", amount = 0.35 },
		lore = "Every flutter comes back a moment later, softer.",
	},
	{
		id = "MirrorBat",
		color = rgb(190, 215, 235),
		name = "Mirror Bat",
		zone = "RiftSpace",
		rift = "Echo",
		rarity = "Echo",
		behavior = "Swarm",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.25 },
		lore = "Flies with its own reflection and never bumps into it.",
	},
	-- R5 Mirage: the fake copies come in a later Issue
	{
		id = "HazeSerpent",
		color = rgb(255, 150, 90),
		name = "Haze Serpent",
		zone = "RiftSpace",
		rift = "Mirage",
		rarity = "Mirage",
		behavior = "Drifter",
		boost = { family = "Money", stat = "income", amount = 0.9 },
		lore = "Wavers like heat over sand. Is that its tail, or the air?",
	},
	{
		id = "OasisJelly",
		color = rgb(90, 230, 200),
		name = "Oasis Jelly",
		zone = "RiftSpace",
		rift = "Mirage",
		rarity = "Mirage",
		behavior = "Skittish",
		boost = { family = "Luck", stat = "luck", amount = 0.5 },
		lore = "Looks like water in the desert, until you reach for it.",
	},
	-- R6 Prism: light splits into colours (Skittish / Swarm / Drifter)
	{
		id = "PrismStag",
		color = rgb(255, 190, 235),
		name = "Prism Stag",
		zone = "RiftSpace",
		rift = "Prism",
		rarity = "Prismatic",
		behavior = "Skittish",
		boost = { family = "Money", stat = "income", amount = 0.6 },
		lore = "Its antlers split the light into a rainbow wherever it steps.",
	},
	{
		id = "RefractionSerpent",
		color = rgb(140, 235, 255),
		name = "Refraction Serpent",
		zone = "RiftSpace",
		rift = "Prism",
		rarity = "Prismatic",
		behavior = "Drifter",
		boost = { family = "Luck", stat = "luck", amount = 1.0 },
		lore = "Bends light around itself, so it is never quite where it looks.",
	},
	{
		id = "ShardSwarm",
		color = rgb(210, 190, 255),
		name = "Shard Swarm",
		zone = "RiftSpace",
		rift = "Prism",
		rarity = "Prismatic",
		behavior = "Swarm",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.2 },
		lore = "A cloud of glass slivers that flashes every colour at once.",
	},
	-- R7 Abyssal: deep dark; Deep Leviathan is colossal (Heavy, slow)
	{
		id = "AbyssAngler",
		color = rgb(60, 120, 200),
		name = "Abyss Angler",
		zone = "RiftSpace",
		rift = "Abyssal",
		rarity = "Abyssal",
		behavior = "Skittish",
		boost = { family = "Luck", stat = "luck", amount = 1.3 },
		lore = "Its little lantern is the only light for a very long way.",
	},
	{
		id = "HollowEye",
		color = rgb(120, 90, 190),
		name = "Hollow Eye",
		zone = "RiftSpace",
		rift = "Abyssal",
		rarity = "Abyssal",
		behavior = "Phaser",
		boost = { family = "Money", stat = "income", amount = 0.75 },
		lore = "An eye with nothing behind it. It blinks in and out of the dark.",
	},
	{
		id = "DeepLeviathan",
		color = rgb(30, 70, 130),
		name = "Deep Leviathan",
		zone = "RiftSpace",
		rift = "Abyssal",
		rarity = "Abyssal",
		behavior = "Heavy",
		riftWeight = 0.2, -- ~4-6% of a rift's spawns (spec: 3-10%)
		resistMult = 2,
		boost = { family = "Money", stat = "income", amount = 0.9 },
		lore = "As long as a skyscraper, and it has barely noticed you.",
	},
	-- R8 Hollow: only outlines are left (Phaser for the hidden one)
	{
		id = "OutlineWraith",
		color = rgb(225, 225, 235),
		name = "Outline Wraith",
		zone = "RiftSpace",
		rift = "Hollow",
		rarity = "Hollow",
		behavior = "Phaser",
		boost = { family = "Luck", stat = "luck", amount = 1.6 },
		lore = "Just a drawn line of a creature. You can only catch the outline.",
	},
	{
		id = "EmptyWhale",
		color = rgb(190, 195, 215),
		name = "Empty Whale",
		zone = "RiftSpace",
		rift = "Hollow",
		rarity = "Hollow",
		behavior = "Drifter",
		boost = { family = "Speed", stat = "droneSpeed", amount = 0.25 },
		lore = "A huge whale-shaped gap that sings softly as it passes.",
	},
	-- R9 Null: the end of the picture; The Unmade is the colossal centerpiece (Heavy)
	{
		id = "NullWanderer",
		color = rgb(245, 245, 245),
		name = "Null Wanderer",
		zone = "RiftSpace",
		rift = "Null",
		rarity = "Null",
		behavior = "Drifter",
		boost = { family = "Money", stat = "income", amount = 1.0 },
		lore = "Walks through the Rift as if there were nothing to walk on.",
	},
	{
		id = "NothingMoth",
		color = rgb(170, 170, 185),
		name = "Nothing Moth",
		zone = "RiftSpace",
		rift = "Null",
		rarity = "Null",
		behavior = "Phaser",
		boost = { family = "Luck", stat = "luck", amount = 1.8 },
		lore = "Hidden in the static, it is only there when you stop looking.",
	},
	{
		id = "TheUnmade",
		color = rgb(20, 20, 30),
		name = "The Unmade",
		zone = "RiftSpace",
		rift = "Null",
		rarity = "Null",
		behavior = "Heavy",
		riftWeight = 0.2, -- ~4-6% of a rift's spawns (spec: 3-10%)
		resistMult = 2,
		boost = { family = "Money", stat = "income", amount = 1.0 },
		lore = "Everything it touches goes quiet. It is still being made, or unmade.",
	},
	-- Robux pets (Stage 12 #668, plan/01_ARCHITECTURE.md "Robux pets (§5d)"): zone "Pets" is in no chapter, so upTo/inChapter, SpawnGen,
	-- the Collection Book and every chapter count skip them; rarity Special has no spawn weight.
	-- boost.amount is for display only: the real number is Companions.robuxBonus.
	{
		id = "PetNimbus",
		color = rgb(225, 238, 255),
		name = "Nimbus",
		zone = "Pets",
		rarity = "Special",
		behavior = "Drifter",
		pet = true,
		boost = { family = "Money", stat = "income", amount = 0.05 },
		lore = "A fluffy cloud cub with a lightning-bolt tail that purrs thunder and rains tiny coins.",
		look = "Palm-sized fluffy white-blue cub with cloud puffs, storm tufts and a lightning-bolt tail.",
	},
	{
		id = "PetComet",
		color = rgb(255, 200, 90),
		name = "Comet",
		zone = "Pets",
		rarity = "Special",
		behavior = "Drifter",
		pet = true,
		boost = { family = "Luck", stat = "luck", amount = 0.05 },
		lore = "A golden kitten with a blazing comet tail that leaves lucky sparkles wherever it zooms.",
		look = "Round warm-gold kitten with whiskers, a star mark and a sparkling comet tail.",
	},
	{
		id = "PetLuna",
		color = rgb(200, 185, 255),
		name = "Luna",
		zone = "Pets",
		rarity = "Special",
		behavior = "Drifter",
		pet = true,
		boost = { family = "Protection", stat = "batteryOnCatch", amount = 0.05 },
		lore = "A sleepy moon bunny that glows brighter every time you catch something.",
		look = "Pale violet bunny with crescent-moon marks, half-closed eyes, soft glow.",
	},
}

local byId: { [string]: Creature } = {}
local byZone: { [string]: { Creature } } = {}
for _, c in list do
	byId[c.id] = c
	byZone[c.zone] = byZone[c.zone] or {}
	table.insert(byZone[c.zone], c)
end

-- chapter of a creature (its zone's chapter); nil for an unknown creature or zone
local function chapterOf(id: string): number?
	local c = byId[id]
	return if c then Chapters.zoneChapter[c.zone] else nil
end

-- creatures of chapters 1..maxChapter, config order (deterministic); cached per chapter.
-- The returned table is shared and frozen: don't mutate it (copy first).
local upToCache: { [number]: { Creature } } = {}
local function upTo(maxChapter: number): { Creature }
	local key = if type(maxChapter) == "number" and maxChapter == maxChapter then math.floor(maxChapter) else 1
	local cached = upToCache[key]
	if cached then
		return cached
	end
	local out: { Creature } = {}
	for _, c in list do
		local ch = Chapters.zoneChapter[c.zone]
		if ch and ch <= key then
			table.insert(out, c)
		end
	end
	table.freeze(out)
	upToCache[key] = out
	return out
end

-- creatures of exactly this chapter, config order; cached per chapter.
-- The returned table is shared and frozen: don't mutate it (copy first).
local inChapterCache: { [number]: { Creature } } = {}
local function inChapter(chapter: number): { Creature }
	chapter = if type(chapter) == "number" and chapter == chapter then math.floor(chapter) else 1
	local cached = inChapterCache[chapter]
	if cached then
		return cached
	end
	local out: { Creature } = {}
	for _, c in list do
		if Chapters.zoneChapter[c.zone] == chapter then
			table.insert(out, c)
		end
	end
	table.freeze(out)
	inChapterCache[chapter] = out
	return out
end

return {
	list = list,
	byId = byId,
	byZone = byZone,
	chapterOf = chapterOf,
	upTo = upTo,
	inChapter = inChapter,
}
