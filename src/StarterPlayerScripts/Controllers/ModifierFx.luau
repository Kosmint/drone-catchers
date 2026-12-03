--!strict
-- ModifierFx (Stage 6 #205): reusable visual presets for every creature modifier in
-- Config/Modifiers. Applies material/color overrides, particles, light, highlight aura and
-- gentle animations (<= 3 Hz; Prism cycle >= 2 s) to any creature Model (flight, Catch Card,
-- Galaxy Aquarium) without ever changing part sizes or collisions.
--
-- Usage:
--   local cleanup = ModifierFx.apply(model, "Golden")
--   trove:Add(cleanup) -- or call cleanup() when pooling / removing the model

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Modifiers = require(Shared.Config.Modifiers)
local Quality = require(Shared.Quality)

export type ParticleSpec = {
	name: string,
	texture: string?,
	rate: number,
	lifetimeMin: number,
	lifetimeMax: number,
	speedMin: number,
	speedMax: number,
	spreadX: number,
	spreadY: number,
	acceleration: Vector3,
	drag: number,
	sizeStart: number,
	sizeMid: number?,
	sizeEnd: number,
	transStart: number,
	transEnd: number,
	lightEmission: number,
	colorStart: Color3,
	colorMid: Color3?,
	colorEnd: Color3,
	lockedToPart: boolean?,
	rotSpeedMin: number?,
	rotSpeedMax: number?,
}

export type HighlightSpec = {
	fillColor: Color3,
	fillTransparency: number,
	outlineColor: Color3,
	outlineTransparency: number,
}

export type LightSpec = {
	color: Color3,
	brightness: number,
	range: number,
}

export type AnimSpec = {
	kind: "prism" | "pulse" | "nebula" | "glitch",
	cyclePeriod: number,
	colorA: Color3?,
	colorB: Color3?,
	applyToBody: boolean?,
}

export type Preset = {
	id: string,
	bodyMaterial: Enum.Material?,
	accentMaterial: Enum.Material?,
	bodyColor: Color3?,
	bodyTintAlpha: number,
	accentColor: Color3?,
	accentTintAlpha: number,
	bodyGradientTop: Color3?,
	bodyReflectance: number?,
	accentReflectance: number?,
	bodyTransparency: number?,
	accentTransparency: number?,
	highlight: HighlightSpec?,
	light: LightSpec?,
	particles: { ParticleSpec },
	anim: AnimSpec?,
}

type SavedPart = {
	part: BasePart,
	role: "body" | "accent",
	color: Color3,
	material: Enum.Material,
	reflectance: number,
	transparency: number,
}

type SavedHighlight = {
	instance: Highlight,
	fillColor: Color3,
	fillTransparency: number,
	outlineColor: Color3,
	outlineTransparency: number,
	depthMode: Enum.HighlightDepthMode,
	enabled: boolean,
}

type AnimEntry = {
	preset: Preset,
	t0: number,
	bodyParts: { BasePart },
	accentParts: { BasePart },
	highlight: Highlight?,
	light: PointLight?,
}

local SPARKLE_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local WHITE = Color3.new(1, 1, 1)
local rgb = Color3.fromRGB

local ACCENT_PARTS: { [string]: boolean } = {
	Fin = true,
	TailTop = true,
	TailBot = true,
	Belly = true,
	Tuft1 = true,
	Tuft2 = true,
	Tuft3 = true,
	Tuft4 = true,
}

local function modColor(id: string): Color3
	local m = Modifiers.byId[id]
	return if m then m.color else WHITE
end

local function makePresets(): { [string]: Preset }
	local glossy = modColor("Glossy")
	local frosted = modColor("Frosted")
	local blazing = modColor("Blazing")
	local electric = modColor("Electric")
	local glass = modColor("Glass")
	local molten = modColor("Molten")
	local crimson = modColor("Crimson")
	local golden = modColor("Golden")
	local starlit = modColor("Starlit")
	local shadow = modColor("Shadow")
	local prism = modColor("Prism")
	local nebula = modColor("Nebula")
	local glitched = modColor("Glitched")
	local nullTouched = modColor("NullTouched")

	return {
		Glossy = {
			id = "Glossy",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.SmoothPlastic,
			bodyColor = glossy,
			bodyTintAlpha = 0.28,
			accentColor = WHITE,
			accentTintAlpha = 0.42,
			bodyReflectance = 0.32,
			accentReflectance = 0.42,
			highlight = {
				fillColor = glossy,
				fillTransparency = 0.94,
				outlineColor = WHITE,
				outlineTransparency = 0.35,
			},
			light = {
				color = glossy,
				brightness = 0.65,
				range = 8,
			},
			particles = {
				{
					name = "Sparkles",
					texture = SPARKLE_TEX,
					rate = 7,
					lifetimeMin = 0.5,
					lifetimeMax = 0.9,
					speedMin = 0.4,
					speedMax = 1.2,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, 0.5, 0),
					drag = 2,
					sizeStart = 0.28,
					sizeEnd = 0,
					transStart = 0.1,
					transEnd = 1,
					lightEmission = 1,
					colorStart = WHITE,
					colorEnd = glossy,
					rotSpeedMin = -60,
					rotSpeedMax = 60,
				},
			},
		},
		Frosted = {
			id = "Frosted",
			bodyMaterial = Enum.Material.Ice,
			accentMaterial = Enum.Material.Ice,
			bodyColor = frosted,
			bodyTintAlpha = 0.68,
			accentColor = rgb(225, 245, 255),
			accentTintAlpha = 0.72,
			bodyReflectance = 0.2,
			accentReflectance = 0.28,
			highlight = {
				fillColor = frosted,
				fillTransparency = 0.85,
				outlineColor = rgb(215, 242, 255),
				outlineTransparency = 0.2,
			},
			light = {
				color = frosted,
				brightness = 0.85,
				range = 9,
			},
			particles = {
				{
					name = "Snowflakes",
					texture = SPARKLE_TEX,
					rate = 8,
					lifetimeMin = 0.7,
					lifetimeMax = 1.2,
					speedMin = 0.3,
					speedMax = 1.0,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, -2.2, 0),
					drag = 1.5,
					sizeStart = 0.3,
					sizeEnd = 0.05,
					transStart = 0.1,
					transEnd = 1,
					lightEmission = 0.7,
					colorStart = WHITE,
					colorEnd = frosted,
					rotSpeedMin = -90,
					rotSpeedMax = 90,
				},
				{
					name = "ColdMist",
					rate = 4,
					lifetimeMin = 0.9,
					lifetimeMax = 1.5,
					speedMin = 0.3,
					speedMax = 0.8,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, -0.5, 0),
					drag = 2,
					sizeStart = 0.65,
					sizeEnd = 1.4,
					transStart = 0.72,
					transEnd = 1,
					lightEmission = 0.2,
					colorStart = frosted,
					colorEnd = WHITE,
				},
			},
		},
		Blazing = {
			id = "Blazing",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.Neon,
			bodyColor = blazing,
			bodyTintAlpha = 0.72,
			accentColor = blazing:Lerp(rgb(255, 225, 95), 0.4),
			accentTintAlpha = 0.9,
			bodyReflectance = 0.05,
			accentReflectance = 0,
			highlight = {
				fillColor = blazing,
				fillTransparency = 0.84,
				outlineColor = rgb(255, 205, 80),
				outlineTransparency = 0.15,
			},
			light = {
				color = blazing,
				brightness = 1.25,
				range = 11,
			},
			particles = {
				{
					name = "Flames",
					rate = 11,
					lifetimeMin = 0.4,
					lifetimeMax = 0.75,
					speedMin = 1.0,
					speedMax = 2.4,
					spreadX = 45,
					spreadY = 45,
					acceleration = Vector3.new(0, 5.5, 0),
					drag = 1,
					sizeStart = 0.45,
					sizeEnd = 0,
					transStart = 0.1,
					transEnd = 1,
					lightEmission = 0.95,
					colorStart = rgb(255, 235, 115),
					colorMid = blazing,
					colorEnd = rgb(225, 60, 25),
				},
			},
		},
		Electric = {
			id = "Electric",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.Neon,
			bodyColor = electric,
			bodyTintAlpha = 0.68,
			accentColor = rgb(255, 250, 150),
			accentTintAlpha = 0.92,
			bodyReflectance = 0.18,
			accentReflectance = 0,
			highlight = {
				fillColor = electric,
				fillTransparency = 0.86,
				outlineColor = rgb(255, 252, 165),
				outlineTransparency = 0.12,
			},
			light = {
				color = electric,
				brightness = 1.15,
				range = 10,
			},
			particles = {
				{
					name = "Sparks",
					texture = SPARKLE_TEX,
					rate = 10,
					lifetimeMin = 0.18,
					lifetimeMax = 0.34,
					speedMin = 3.5,
					speedMax = 7.0,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.zero,
					drag = 6,
					sizeStart = 0.28,
					sizeEnd = 0,
					transStart = 0,
					transEnd = 1,
					lightEmission = 1,
					colorStart = WHITE,
					colorEnd = electric,
				},
			},
			anim = {
				kind = "pulse",
				cyclePeriod = 0.65, -- ~1.54 Hz (well below 3 Hz cap)
				colorA = electric,
				colorB = rgb(210, 248, 255),
				applyToBody = false,
			},
		},
		Glass = {
			id = "Glass",
			bodyMaterial = Enum.Material.Glass,
			accentMaterial = Enum.Material.Glass,
			bodyColor = glass,
			bodyTintAlpha = 0.62,
			accentColor = rgb(228, 248, 255),
			accentTintAlpha = 0.72,
			bodyReflectance = 0.22,
			accentReflectance = 0.3,
			bodyTransparency = 0.56,
			accentTransparency = 0.42,
			highlight = {
				fillColor = glass,
				fillTransparency = 0.94,
				outlineColor = rgb(220, 248, 255),
				outlineTransparency = 0.22,
			},
			light = {
				color = glass,
				brightness = 0.6,
				range = 8,
			},
			particles = {
				{
					name = "Glints",
					texture = SPARKLE_TEX,
					rate = 5,
					lifetimeMin = 0.55,
					lifetimeMax = 0.95,
					speedMin = 0.2,
					speedMax = 0.8,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.zero,
					drag = 2,
					sizeStart = 0.26,
					sizeEnd = 0,
					transStart = 0.15,
					transEnd = 1,
					lightEmission = 0.95,
					colorStart = WHITE,
					colorEnd = glass,
				},
			},
		},
		Molten = {
			id = "Molten",
			bodyMaterial = Enum.Material.Slate,
			accentMaterial = Enum.Material.Neon,
			bodyColor = rgb(38, 24, 24),
			bodyTintAlpha = 0.86,
			accentColor = molten,
			accentTintAlpha = 0.96,
			bodyReflectance = 0,
			accentReflectance = 0,
			highlight = {
				fillColor = molten,
				fillTransparency = 0.88,
				outlineColor = molten,
				outlineTransparency = 0.12,
			},
			light = {
				color = molten,
				brightness = 1.3,
				range = 11,
			},
			particles = {
				{
					name = "HeatShimmer",
					rate = 9,
					lifetimeMin = 0.6,
					lifetimeMax = 1.05,
					speedMin = 0.6,
					speedMax = 1.8,
					spreadX = 60,
					spreadY = 60,
					acceleration = Vector3.new(0, 3.6, 0),
					drag = 1.5,
					sizeStart = 0.34,
					sizeEnd = 0.04,
					transStart = 0.15,
					transEnd = 1,
					lightEmission = 1,
					colorStart = rgb(255, 195, 75),
					colorMid = molten,
					colorEnd = rgb(165, 35, 15),
				},
			},
			anim = {
				kind = "pulse",
				cyclePeriod = 1.8, -- calm volcanic glow
				colorA = molten,
				colorB = rgb(255, 175, 55),
				applyToBody = false,
			},
		},
		Crimson = {
			id = "Crimson",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.SmoothPlastic,
			bodyColor = crimson,
			bodyTintAlpha = 0.78,
			accentColor = rgb(255, 65, 90),
			accentTintAlpha = 0.82,
			bodyReflectance = 0.14,
			accentReflectance = 0.22,
			highlight = {
				fillColor = crimson,
				fillTransparency = 0.66,
				outlineColor = rgb(255, 55, 85),
				outlineTransparency = 0.08,
			},
			light = {
				color = crimson,
				brightness = 1.15,
				range = 11,
			},
			particles = {
				{
					name = "CrimsonAura",
					rate = 8,
					lifetimeMin = 0.6,
					lifetimeMax = 1.1,
					speedMin = 0.5,
					speedMax = 1.4,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, 1.0, 0),
					drag = 2,
					sizeStart = 0.36,
					sizeEnd = 0,
					transStart = 0.2,
					transEnd = 1,
					lightEmission = 0.85,
					colorStart = rgb(255, 85, 110),
					colorEnd = crimson,
				},
			},
		},
		Golden = {
			id = "Golden",
			bodyMaterial = Enum.Material.Metal,
			accentMaterial = Enum.Material.Foil,
			bodyColor = golden,
			bodyTintAlpha = 0.88,
			accentColor = rgb(255, 234, 130),
			accentTintAlpha = 0.9,
			bodyReflectance = 0.28,
			accentReflectance = 0.34,
			highlight = {
				fillColor = golden,
				fillTransparency = 0.84,
				outlineColor = rgb(255, 232, 130),
				outlineTransparency = 0.12,
			},
			light = {
				color = rgb(255, 220, 105),
				brightness = 1.5,
				range = 13,
			},
			particles = {
				{
					name = "GoldSparkles",
					texture = SPARKLE_TEX,
					rate = 10,
					lifetimeMin = 0.55,
					lifetimeMax = 1.0,
					speedMin = 0.5,
					speedMax = 1.6,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, 0.8, 0),
					drag = 2,
					sizeStart = 0.36,
					sizeEnd = 0,
					transStart = 0.05,
					transEnd = 1,
					lightEmission = 1,
					colorStart = rgb(255, 248, 200),
					colorEnd = golden,
					rotSpeedMin = -80,
					rotSpeedMax = 80,
				},
			},
		},
		Starlit = {
			id = "Starlit",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.Neon,
			bodyColor = rgb(30, 38, 92),
			bodyTintAlpha = 0.84,
			accentColor = starlit,
			accentTintAlpha = 0.92,
			bodyReflectance = 0.15,
			accentReflectance = 0,
			highlight = {
				fillColor = rgb(55, 75, 175),
				fillTransparency = 0.84,
				outlineColor = starlit,
				outlineTransparency = 0.16,
			},
			light = {
				color = starlit,
				brightness = 1.15,
				range = 11,
			},
			particles = {
				{
					name = "TwinklingStars",
					texture = SPARKLE_TEX,
					rate = 10,
					lifetimeMin = 0.7,
					lifetimeMax = 1.25,
					speedMin = 0.2,
					speedMax = 0.8,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.zero,
					drag = 1.5,
					sizeStart = 0.06,
					sizeMid = 0.36,
					sizeEnd = 0,
					transStart = 0.1,
					transEnd = 1,
					lightEmission = 1,
					colorStart = WHITE,
					colorEnd = starlit,
					rotSpeedMin = -70,
					rotSpeedMax = 70,
				},
			},
			anim = {
				kind = "pulse",
				cyclePeriod = 2.0,
				colorA = starlit,
				colorB = WHITE,
				applyToBody = false,
			},
		},
		Shadow = {
			id = "Shadow",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.ForceField,
			bodyColor = shadow:Lerp(rgb(24, 12, 38), 0.45),
			bodyTintAlpha = 0.9,
			accentColor = rgb(135, 70, 205),
			accentTintAlpha = 0.9,
			bodyReflectance = 0,
			accentReflectance = 0,
			highlight = {
				fillColor = shadow,
				fillTransparency = 0.68,
				outlineColor = rgb(145, 80, 220),
				outlineTransparency = 0.16,
			},
			light = {
				color = rgb(125, 65, 200),
				brightness = 0.85,
				range = 10,
			},
			particles = {
				{
					name = "ShadowSmoke",
					rate = 9,
					lifetimeMin = 0.8,
					lifetimeMax = 1.35,
					speedMin = 0.6,
					speedMax = 1.4,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, 1.4, 0),
					drag = 1.8,
					sizeStart = 0.48,
					sizeEnd = 1.25,
					transStart = 0.35,
					transEnd = 1,
					lightEmission = 0.15,
					colorStart = shadow,
					colorEnd = rgb(95, 45, 145),
				},
			},
		},
		Prism = {
			id = "Prism",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.Neon,
			bodyColor = prism,
			bodyTintAlpha = 0.82,
			accentColor = rgb(130, 235, 255),
			accentTintAlpha = 0.92,
			bodyReflectance = 0.25,
			accentReflectance = 0,
			highlight = {
				fillColor = prism,
				fillTransparency = 0.86,
				outlineColor = prism,
				outlineTransparency = 0.12,
			},
			light = {
				color = prism,
				brightness = 1.25,
				range = 12,
			},
			particles = {
				{
					name = "PrismSparkles",
					texture = SPARKLE_TEX,
					rate = 11,
					lifetimeMin = 0.55,
					lifetimeMax = 1.0,
					speedMin = 0.7,
					speedMax = 1.9,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, 0.6, 0),
					drag = 2,
					sizeStart = 0.34,
					sizeEnd = 0,
					transStart = 0.05,
					transEnd = 1,
					lightEmission = 1,
					colorStart = prism,
					colorMid = rgb(255, 240, 115),
					colorEnd = rgb(105, 230, 255),
					rotSpeedMin = -90,
					rotSpeedMax = 90,
				},
			},
			anim = {
				kind = "prism",
				cyclePeriod = 3.6, -- >= 2 s per full rainbow cycle
				applyToBody = true,
			},
		},
		Nebula = {
			id = "Nebula",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.Neon,
			bodyColor = rgb(58, 86, 222), -- cosmic blue base
			bodyGradientTop = nebula:Lerp(rgb(185, 85, 255), 0.35), -- purple upper gradient
			bodyTintAlpha = 0.86,
			accentColor = nebula,
			accentTintAlpha = 0.92,
			bodyReflectance = 0.14,
			accentReflectance = 0,
			highlight = {
				fillColor = nebula,
				fillTransparency = 0.78,
				outlineColor = rgb(110, 185, 255),
				outlineTransparency = 0.12,
			},
			light = {
				color = nebula,
				brightness = 1.3,
				range = 12,
			},
			particles = {
				{
					name = "NebulaDust",
					rate = 6,
					lifetimeMin = 0.85,
					lifetimeMax = 1.4,
					speedMin = 0.4,
					speedMax = 1.1,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, 0.5, 0),
					drag = 2,
					sizeStart = 0.55,
					sizeEnd = 1.35,
					transStart = 0.5,
					transEnd = 1,
					lightEmission = 0.65,
					colorStart = nebula,
					colorMid = rgb(85, 165, 255),
					colorEnd = rgb(215, 110, 255),
				},
				{
					name = "StarDust",
					texture = SPARKLE_TEX,
					rate = 6,
					lifetimeMin = 0.6,
					lifetimeMax = 1.05,
					speedMin = 0.3,
					speedMax = 0.9,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.zero,
					drag = 2,
					sizeStart = 0.25,
					sizeEnd = 0,
					transStart = 0.1,
					transEnd = 1,
					lightEmission = 1,
					colorStart = WHITE,
					colorEnd = rgb(125, 200, 255),
				},
			},
			anim = {
				kind = "nebula",
				cyclePeriod = 4.0,
				colorA = nebula,
				colorB = rgb(85, 185, 255),
				applyToBody = true,
			},
		},
		Glitched = {
			id = "Glitched",
			bodyMaterial = Enum.Material.ForceField,
			accentMaterial = Enum.Material.Neon,
			bodyColor = glitched,
			bodyTintAlpha = 0.8,
			accentColor = glitched,
			accentTintAlpha = 0.95,
			bodyReflectance = 0,
			accentReflectance = 0,
			highlight = {
				fillColor = glitched,
				fillTransparency = 0.82,
				outlineColor = glitched,
				outlineTransparency = 0.08,
			},
			light = {
				color = glitched,
				brightness = 1.2,
				range = 11,
			},
			particles = {
				{
					name = "GlitchPixels",
					rate = 8,
					lifetimeMin = 0.35,
					lifetimeMax = 0.65,
					speedMin = 1.2,
					speedMax = 2.8,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.zero,
					drag = 4,
					sizeStart = 0.24,
					sizeEnd = 0,
					transStart = 0.05,
					transEnd = 1,
					lightEmission = 1,
					colorStart = glitched,
					colorEnd = rgb(255, 90, 210),
				},
			},
			anim = {
				kind = "glitch",
				cyclePeriod = 0.8, -- 1.25 Hz (well below 3 Hz cap)
				colorA = glitched,
				colorB = rgb(255, 90, 210),
				applyToBody = false,
			},
		},
		NullTouched = {
			id = "NullTouched",
			bodyMaterial = Enum.Material.SmoothPlastic,
			accentMaterial = Enum.Material.Neon,
			bodyColor = rgb(14, 14, 20),
			bodyTintAlpha = 0.96,
			accentColor = nullTouched,
			accentTintAlpha = 0.98,
			bodyReflectance = 0,
			accentReflectance = 0,
			highlight = {
				fillColor = rgb(10, 10, 16),
				fillTransparency = 0.72,
				outlineColor = nullTouched,
				outlineTransparency = 0,
			},
			light = {
				color = nullTouched,
				brightness = 1.4,
				range = 12,
			},
			particles = {
				{
					name = "VoidMotes",
					texture = SPARKLE_TEX,
					rate = 8,
					lifetimeMin = 0.7,
					lifetimeMax = 1.2,
					speedMin = 0.4,
					speedMax = 1.3,
					spreadX = 180,
					spreadY = 180,
					acceleration = Vector3.new(0, 0.6, 0),
					drag = 2,
					sizeStart = 0.3,
					sizeEnd = 0,
					transStart = 0.05,
					transEnd = 1,
					lightEmission = 1,
					colorStart = nullTouched,
					colorEnd = rgb(180, 185, 205),
				},
			},
		},
	}
end

local ModifierFx = {}
ModifierFx.PRESETS = makePresets()

local activeAnimated: { AnimEntry } = {}
local animConn: RBXScriptConnection? = nil

local function classifyPart(part: BasePart): "eye" | "accent" | "body"
	local lower = string.lower(part.Name)
	if
		string.find(lower, "eye", 1, true)
		or string.find(lower, "pupil", 1, true)
		or string.find(lower, "iris", 1, true)
	then
		return "eye"
	end
	if
		ACCENT_PARTS[part.Name]
		or part.Material == Enum.Material.Neon
		or string.find(lower, "tuft", 1, true)
		or string.find(lower, "fin", 1, true)
		or string.find(lower, "tail", 1, true)
		or string.find(lower, "wing", 1, true)
		or string.find(lower, "horn", 1, true)
		or string.find(lower, "crest", 1, true)
		or string.find(lower, "glow", 1, true)
		or string.find(lower, "accent", 1, true)
	then
		return "accent"
	end
	return "body"
end

function ModifierFx.getPreset(modifierId: string): Preset?
	return ModifierFx.PRESETS[modifierId]
end

-- Nebula drift: violet -> pink -> teal -> violet over u in [0, 1). `depth` < 1 darkens towards
-- deep space (body parts keep a cosmic base, the accents glow at full brightness).
local NEBULA_STOPS = { rgb(140, 90, 255), rgb(255, 110, 200), rgb(70, 220, 215) }
local NEBULA_DEEP = rgb(30, 22, 80)

function ModifierFx.nebulaColor(u: number, depth: number): Color3
	local x = (u % 1) * #NEBULA_STOPS
	local i = math.floor(x)
	local a = NEBULA_STOPS[i % #NEBULA_STOPS + 1]
	local b = NEBULA_STOPS[(i + 1) % #NEBULA_STOPS + 1]
	return NEBULA_DEEP:Lerp(a:Lerp(b, x - i), math.clamp(depth, 0, 1))
end

-- Pure color sampler for animated presets at elapsed time t (seconds).
-- Returns (bodyColor, accentColor); either may be nil if that channel is static.
function ModifierFx.sampleColor(preset: Preset, t: number, phase: number?): (Color3?, Color3?)
	local anim = preset.anim
	if not anim or anim.cyclePeriod <= 0 then
		return nil, nil
	end
	local u = (t / anim.cyclePeriod + (phase or 0)) % 1
	if anim.kind == "nebula" then
		return ModifierFx.nebulaColor(u, 0.55), ModifierFx.nebulaColor((u + 0.33) % 1, 1)
	end
	if anim.kind == "prism" then
		local bodyCol = Color3.fromHSV(u, 0.62, 0.98)
		local accentCol = Color3.fromHSV((u + 0.16) % 1, 0.72, 1)
		return bodyCol, accentCol
	end
	local colA = anim.colorA or preset.accentColor or WHITE
	local colB = anim.colorB or WHITE
	local wave = 0.5 + 0.5 * math.sin(u * math.pi * 2)
	local blended = colA:Lerp(colB, wave)
	local bodyCol: Color3? = if anim.applyToBody then blended else nil
	return bodyCol, blended
end

local function stepAnimated()
	local now = os.clock()
	for _, entry in activeAnimated do
		local bodyCol, accentCol = ModifierFx.sampleColor(entry.preset, now - entry.t0)
		if bodyCol then
			local swirl = entry.preset.anim ~= nil and entry.preset.anim.kind == "nebula"
			local n = #entry.bodyParts
			for i, p in entry.bodyParts do
				if p.Parent ~= nil then
					if swirl then
						-- every body part drifts a little out of step: a swirl, not a flat tint
						p.Color = (
							ModifierFx.sampleColor(entry.preset, now - entry.t0, (i - 1) / math.max(n, 1) * 0.6)
						) :: Color3
					else
						p.Color = bodyCol
					end
				end
			end
		end
		if accentCol then
			for _, p in entry.accentParts do
				if p.Parent ~= nil then
					p.Color = accentCol
				end
			end
			if entry.highlight and entry.highlight.Parent ~= nil then
				entry.highlight.OutlineColor = accentCol
			end
			if entry.light and entry.light.Parent ~= nil then
				entry.light.Color = accentCol
			end
		end
	end
end

local function registerAnimated(entry: AnimEntry)
	table.insert(activeAnimated, entry)
	if not animConn then
		animConn = RunService.RenderStepped:Connect(stepAnimated)
	end
end

local function unregisterAnimated(entry: AnimEntry)
	local idx = table.find(activeAnimated, entry)
	if idx then
		table.remove(activeAnimated, idx)
	end
	if #activeAnimated == 0 and animConn then
		animConn:Disconnect()
		animConn = nil
	end
end

local function buildEmitter(spec: ParticleSpec, host: BasePart): ParticleEmitter
	local em = Instance.new("ParticleEmitter")
	em.Name = "ModifierFx_" .. spec.name
	if spec.texture then
		em.Texture = spec.texture
	end
	em.Rate = Quality.particleRate(spec.rate)
	em.Lifetime = NumberRange.new(spec.lifetimeMin, spec.lifetimeMax)
	em.Speed = NumberRange.new(spec.speedMin, spec.speedMax)
	em.SpreadAngle = Vector2.new(spec.spreadX, spec.spreadY)
	em.Acceleration = spec.acceleration
	em.Drag = spec.drag
	em.LightEmission = spec.lightEmission
	em.LightInfluence = 0
	em.LockedToPart = spec.lockedToPart == true
	if spec.rotSpeedMin and spec.rotSpeedMax then
		em.RotSpeed = NumberRange.new(spec.rotSpeedMin, spec.rotSpeedMax)
	end
	if spec.sizeMid then
		em.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, spec.sizeStart),
			NumberSequenceKeypoint.new(0.5, spec.sizeMid),
			NumberSequenceKeypoint.new(1, spec.sizeEnd),
		})
	else
		em.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, spec.sizeStart),
			NumberSequenceKeypoint.new(1, spec.sizeEnd),
		})
	end
	em.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, spec.transStart),
		NumberSequenceKeypoint.new(1, spec.transEnd),
	})
	if spec.colorMid then
		em.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, spec.colorStart),
			ColorSequenceKeypoint.new(0.5, spec.colorMid),
			ColorSequenceKeypoint.new(1, spec.colorEnd),
		})
	else
		em.Color = ColorSequence.new(spec.colorStart, spec.colorEnd)
	end
	em.Parent = host
	local burst = Quality.particleBurst(math.clamp(math.floor(spec.rate * 0.5), 2, 5))
	pcall(function()
		em:Emit(burst)
	end)
	return em
end

local function noop() end

-- Applies a modifier's visual preset to any creature Model and returns an idempotent
-- cleanup function (Trove-friendly) that restores every modified part/highlight and
-- destroys all added instances.
function ModifierFx.apply(model: Model, modifierId: string): () -> ()
	local preset = ModifierFx.PRESETS[modifierId]
	if not preset then
		return noop
	end

	local bodyParts: { BasePart } = {}
	local accentParts: { BasePart } = {}
	local savedParts: { SavedPart } = {}
	local hostPart: BasePart? = model.PrimaryPart
	local minY = math.huge
	local maxY = -math.huge

	for _, desc in model:GetDescendants() do
		if desc:IsA("BasePart") then
			if not hostPart then
				hostPart = desc
			end
			local role = classifyPart(desc)
			if role ~= "eye" then
				local partRole: "body" | "accent" = if role == "body" then "body" else "accent"
				local y = desc.Position.Y
				if y < minY then
					minY = y
				end
				if y > maxY then
					maxY = y
				end
				table.insert(savedParts, {
					part = desc,
					role = partRole,
					color = desc.Color,
					material = desc.Material,
					reflectance = desc.Reflectance,
					transparency = desc.Transparency,
				})
				if partRole == "body" then
					table.insert(bodyParts, desc)
				else
					table.insert(accentParts, desc)
				end
			end
		end
	end

	if not hostPart then
		return noop
	end

	local spanY = maxY - minY
	for _, sp in savedParts do
		local p = sp.part
		if sp.role == "body" then
			if preset.bodyMaterial then
				p.Material = preset.bodyMaterial
			end
			if preset.bodyColor then
				local targetCol = preset.bodyColor
				if preset.bodyGradientTop then
					local gradT = if spanY > 1e-3 then math.clamp((p.Position.Y - minY) / spanY, 0, 1) else 0.5
					targetCol = targetCol:Lerp(preset.bodyGradientTop, gradT)
				end
				p.Color = sp.color:Lerp(targetCol, preset.bodyTintAlpha)
			end
			if preset.bodyReflectance ~= nil then
				p.Reflectance = preset.bodyReflectance
			end
			if preset.bodyTransparency ~= nil then
				p.Transparency = math.max(sp.transparency, preset.bodyTransparency)
			end
		else
			if preset.accentMaterial then
				p.Material = preset.accentMaterial
			end
			if preset.accentColor then
				p.Color = sp.color:Lerp(preset.accentColor, preset.accentTintAlpha)
			end
			if preset.accentReflectance ~= nil then
				p.Reflectance = preset.accentReflectance
			end
			if preset.accentTransparency ~= nil then
				p.Transparency = math.max(sp.transparency, preset.accentTransparency)
			end
		end
	end

	local created: { Instance } = {}
	local savedHl: SavedHighlight? = nil
	local activeHl: Highlight? = nil

	if preset.highlight then
		local hlSpec = preset.highlight
		local existing = model:FindFirstChildOfClass("Highlight")
		if existing then
			savedHl = {
				instance = existing,
				fillColor = existing.FillColor,
				fillTransparency = existing.FillTransparency,
				outlineColor = existing.OutlineColor,
				outlineTransparency = existing.OutlineTransparency,
				depthMode = existing.DepthMode,
				enabled = existing.Enabled,
			}
			activeHl = existing
		else
			local hl = Instance.new("Highlight")
			hl.Name = "ModifierHighlight"
			hl.Adornee = model
			hl.Parent = model
			table.insert(created, hl)
			activeHl = hl
		end
		if activeHl then
			activeHl.FillColor = hlSpec.fillColor
			activeHl.FillTransparency = hlSpec.fillTransparency
			activeHl.OutlineColor = hlSpec.outlineColor
			activeHl.OutlineTransparency = hlSpec.outlineTransparency
			activeHl.DepthMode = Enum.HighlightDepthMode.Occluded
			activeHl.Enabled = true
		end
	end

	local activeLight: PointLight? = nil
	if preset.light and Quality.allowOptionalLights() then
		local lightSpec = preset.light
		local light = Instance.new("PointLight")
		light.Name = "ModifierLight"
		light.Color = lightSpec.color
		light.Brightness = lightSpec.brightness
		light.Range = lightSpec.range
		light.Shadows = false
		light.Parent = hostPart
		table.insert(created, light)
		activeLight = light
	end

	for _, emSpec in preset.particles do
		table.insert(created, buildEmitter(emSpec, hostPart))
	end

	local animEntry: AnimEntry? = nil
	if preset.anim then
		local entry: AnimEntry = {
			preset = preset,
			t0 = os.clock(),
			bodyParts = bodyParts,
			accentParts = accentParts,
			highlight = activeHl,
			light = activeLight,
		}
		animEntry = entry
		registerAnimated(entry)
	end

	local cleaned = false
	return function()
		if cleaned then
			return
		end
		cleaned = true
		local entryToRemove = animEntry
		if entryToRemove then
			unregisterAnimated(entryToRemove)
			animEntry = nil
		end
		for i = #created, 1, -1 do
			local inst = created[i]
			if inst.Parent ~= nil then
				inst:Destroy()
			end
		end
		table.clear(created)
		local hlSaved = savedHl
		if hlSaved and hlSaved.instance.Parent ~= nil then
			local hl = hlSaved.instance
			hl.FillColor = hlSaved.fillColor
			hl.FillTransparency = hlSaved.fillTransparency
			hl.OutlineColor = hlSaved.outlineColor
			hl.OutlineTransparency = hlSaved.outlineTransparency
			hl.DepthMode = hlSaved.depthMode
			hl.Enabled = hlSaved.enabled
		end
		for _, sp in savedParts do
			if sp.part.Parent ~= nil then
				sp.part.Color = sp.color
				sp.part.Material = sp.material
				sp.part.Reflectance = sp.reflectance
				sp.part.Transparency = sp.transparency
			end
		end
	end
end

return ModifierFx
