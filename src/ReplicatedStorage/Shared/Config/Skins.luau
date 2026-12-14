--!strict
-- Skins (Stage 12 contract, plan/00_GAME_DESIGN.md §5b, plan/01_ARCHITECTURE.md §4d): rocket and
-- drone skins for the Skin Bay. COSMETIC ONLY: a skin never changes a number in any formula (no
-- stats, no luck, no coins); the spec refuses any field outside the ones below.
--
-- Data: data.skins = { owned = { [skinId] = true }, equipped = { rocket = skinId, drone = skinId } }
-- (already in Types.DEFAULT_PROFILE). Skin ids are unique across both kinds; "Default" is the
-- built-in look of both and is always owned. Rules: Shared/SkinRules; server: SkinService.
--
-- Effect slots (what a skin may restyle):
--   beam     drone: suction beam colour / particles          (BeamController)
--   trail    both:  drone steering trail / rocket smoke trail (FlightController, LaunchFx)
--   capture  drone: the catch pop / swirl                    (CatchCardController / BeamController)
--   flame    rocket: launch flame and smoke colour           (LaunchFx, PadRocketController)
--   sound    both:  rocket launch / drone catch sound accent (AudioController)
-- A slot the skin leaves out uses the Default preset of that kind.
--
-- Sources (how a player gets it):
--   default      always owned
--   coins        bought in the Skin Bay for `cost` coins (BuySkin remote, SkinService)
--   robux        the developer product `product` (Config/Monetization key, skin effect)
--   achievement  claiming tier `tier` of Config/Achievements track `track` (Rewards gains `skin`)
--   event        the first catch while sky event `event` (Config/SkyEvents id) is on (the catch
--                ProgressEvent carries skyEvent)
-- Coin costs are first guesses for the balance pass; Robux prices live in Config/Monetization.

export type SkinKind = "rocket" | "drone"
export type Slot = "beam" | "trail" | "capture" | "flame" | "sound"
export type SourceKind = "default" | "coins" | "robux" | "achievement" | "event"

export type Source = {
	kind: SourceKind,
	cost: number?, -- coins
	product: string?, -- robux: Config/Monetization key
	track: string?, -- achievement: Config/Achievements track id
	tier: number?, -- achievement: tier index (1-based)
	event: string?, -- event: Config/SkyEvents id
}

export type Skin = {
	id: string,
	kind: SkinKind,
	name: string,
	blurb: string,
	source: Source,
	tint: Color3, -- main body accent the art uses (Skin Bay card colour too)
	preview: string?, -- optional rbxassetid:// picture for the Skin Bay card (nil = flat swatch)
	effects: { [Slot]: string }, -- slot -> preset id in PRESETS[slot]
}

-- One look for one slot. `style` names how the controller draws it; `pitch` is for sound only.
export type Preset = {
	color: Color3,
	accent: Color3,
	style: string,
	pitch: number?,
}

local DEFAULT_ID = "Default"

-- Which slots each kind may restyle.
local SLOTS: { [SkinKind]: { [Slot]: boolean } } = {
	rocket = { flame = true, trail = true, sound = true },
	drone = { beam = true, trail = true, capture = true, sound = true },
}

local PRESETS: { [Slot]: { [string]: Preset } } = {
	beam = {
		Default = { color = Color3.fromRGB(79, 216, 255), accent = Color3.fromRGB(220, 250, 255), style = "solid" },
		Mint = { color = Color3.fromRGB(94, 230, 170), accent = Color3.fromRGB(230, 255, 240), style = "solid" },
		Starlight = { color = Color3.fromRGB(150, 140, 255), accent = Color3.fromRGB(255, 245, 200), style = "sparkle" },
		Aurora = { color = Color3.fromRGB(90, 255, 180), accent = Color3.fromRGB(200, 120, 255), style = "ribbon" },
		Gold = { color = Color3.fromRGB(255, 205, 80), accent = Color3.fromRGB(255, 250, 220), style = "sparkle" },
	},
	trail = {
		Default = { color = Color3.fromRGB(235, 240, 255), accent = Color3.fromRGB(180, 200, 230), style = "smoke" },
		Sunset = { color = Color3.fromRGB(255, 150, 90), accent = Color3.fromRGB(255, 90, 140), style = "smoke" },
		Comet = { color = Color3.fromRGB(110, 190, 255), accent = Color3.fromRGB(240, 250, 255), style = "ribbon" },
		Void = { color = Color3.fromRGB(70, 40, 110), accent = Color3.fromRGB(190, 120, 255), style = "ribbon" },
		Mint = { color = Color3.fromRGB(150, 245, 200), accent = Color3.fromRGB(240, 255, 250), style = "sparkle" },
		Starlight = { color = Color3.fromRGB(170, 160, 255), accent = Color3.fromRGB(255, 245, 200), style = "sparkle" },
		Aurora = { color = Color3.fromRGB(90, 255, 180), accent = Color3.fromRGB(200, 120, 255), style = "ribbon" },
	},
	capture = {
		Default = { color = Color3.fromRGB(255, 255, 255), accent = Color3.fromRGB(79, 216, 255), style = "pop" },
		Starlight = { color = Color3.fromRGB(255, 245, 200), accent = Color3.fromRGB(150, 140, 255), style = "burst" },
		Aurora = { color = Color3.fromRGB(90, 255, 180), accent = Color3.fromRGB(200, 120, 255), style = "swirl" },
		Gold = { color = Color3.fromRGB(255, 205, 80), accent = Color3.fromRGB(255, 255, 255), style = "burst" },
	},
	flame = {
		Default = { color = Color3.fromRGB(255, 170, 60), accent = Color3.fromRGB(255, 240, 180), style = "classic" },
		Sunset = { color = Color3.fromRGB(255, 110, 80), accent = Color3.fromRGB(255, 200, 120), style = "classic" },
		Comet = { color = Color3.fromRGB(90, 170, 255), accent = Color3.fromRGB(230, 245, 255), style = "plasma" },
		Void = { color = Color3.fromRGB(140, 70, 255), accent = Color3.fromRGB(20, 10, 40), style = "void" },
	},
	sound = {
		Default = {
			color = Color3.fromRGB(255, 255, 255),
			accent = Color3.fromRGB(255, 255, 255),
			style = "none",
			pitch = 1,
		},
		Comet = {
			color = Color3.fromRGB(110, 190, 255),
			accent = Color3.fromRGB(240, 250, 255),
			style = "whoosh",
			pitch = 1.1,
		},
		Void = { color = Color3.fromRGB(140, 70, 255), accent = Color3.fromRGB(20, 10, 40), style = "hum", pitch = 0.8 },
		Starlight = {
			color = Color3.fromRGB(255, 245, 200),
			accent = Color3.fromRGB(150, 140, 255),
			style = "chime",
			pitch = 1.2,
		},
	},
}

-- The Default look of each kind (every slot that kind has, all "Default").
local DEFAULTS: { [SkinKind]: { [Slot]: string } } = {
	rocket = { flame = "Default", trail = "Default", sound = "Default" },
	drone = { beam = "Default", trail = "Default", capture = "Default", sound = "Default" },
}

-- Starter set (names are proposals; the humans may rename or swap any of them).
local list: { Skin } = {
	-- rocket
	{
		id = "SunsetStripes",
		kind = "rocket",
		name = "Sunset Stripes",
		blurb = "A warm sunset flame and trail",
		source = { kind = "coins", cost = 25_000 },
		tint = Color3.fromRGB(255, 140, 90),
		preview = "rbxassetid://107931638728899",
		effects = { flame = "Sunset", trail = "Sunset" },
	},
	{
		id = "CometChaser",
		kind = "rocket",
		name = "Comet Chaser",
		blurb = "A blue comet flame with a ribbon trail",
		source = { kind = "robux", product = "SkinCometChaser" },
		tint = Color3.fromRGB(100, 180, 255),
		preview = "rbxassetid://111482358335356",
		effects = { flame = "Comet", trail = "Comet", sound = "Comet" },
	},
	{
		id = "NullWalker",
		kind = "rocket",
		name = "Null Walker",
		blurb = "Only for those who entered the Null Rift",
		source = { kind = "achievement", track = "Rift_Null", tier = 1 },
		tint = Color3.fromRGB(60, 30, 100),
		preview = "rbxassetid://127482883155623",
		effects = { flame = "Void", trail = "Void", sound = "Void" },
	},
	-- drone
	{
		id = "MintScout",
		kind = "drone",
		name = "Mint Scout",
		blurb = "A fresh mint beam and sparkle trail",
		source = { kind = "coins", cost = 15_000 },
		tint = Color3.fromRGB(110, 230, 180),
		preview = "rbxassetid://115422344577830",
		effects = { beam = "Mint", trail = "Mint" },
	},
	{
		id = "Starlight",
		kind = "drone",
		name = "Starlight",
		blurb = "A starry beam and a sparkling catch",
		source = { kind = "robux", product = "SkinStarlight" },
		tint = Color3.fromRGB(150, 140, 255),
		preview = "rbxassetid://119003116950947",
		effects = { beam = "Starlight", trail = "Starlight", capture = "Starlight", sound = "Starlight" },
	},
	{
		id = "Aurora",
		kind = "drone",
		name = "Aurora",
		blurb = "Caught something during an Aurora Night",
		source = { kind = "event", event = "AuroraNight" },
		tint = Color3.fromRGB(90, 240, 190),
		preview = "rbxassetid://99714808422134",
		effects = { beam = "Aurora", trail = "Aurora", capture = "Aurora" },
	},
	{
		id = "GoldCollector",
		kind = "drone",
		name = "Gold Collector",
		blurb = "For a true Master Catcher (10,000 catches)",
		source = { kind = "achievement", track = "Catches", tier = 4 },
		tint = Color3.fromRGB(255, 200, 80),
		preview = "rbxassetid://120095192043448",
		effects = { beam = "Gold", capture = "Gold" },
	},
}

local byId: { [string]: Skin } = {}
local byKind: { [SkinKind]: { Skin } } = { rocket = {}, drone = {} }
for _, s in list do
	byId[s.id] = s
	table.insert(byKind[s.kind], s)
end

return {
	DEFAULT_ID = DEFAULT_ID,
	SLOTS = SLOTS,
	PRESETS = PRESETS,
	DEFAULTS = DEFAULTS,
	-- Skin Bay picture of the Default look per kind (rbxassetid://..., nil until uploaded)
	DEFAULT_PREVIEW = {
		rocket = "rbxassetid://110198862280738",
		drone = "rbxassetid://73931382350953",
	} :: { [SkinKind]: string? },
	list = list,
	byId = byId,
	byKind = byKind,
	maxIdLength = 32, -- remote guard (SkinService)
}
