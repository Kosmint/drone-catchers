--!strict
-- Catch celebration tiers T0..T10 (plan/02_CONTENT.md §1b). A rarity's tier is
-- Rarities.<id>.tier. CelebrationController reads this table; the numbers here are
-- starting values to tune, the look of each tier lives in CelebrationController.
--
--   toast  : show the catch toast (HUDController.toast); big = the large variant
--   shake  : camera shake amount (CameraController.shake), 0 = none
--   flash  : screen flash strength 0..1 (0 = none)
--   slowmo : { scale, seconds } world slow motion via TimeScale.pulse, or nil
--   card   : request the Catch Card (CatchEvents.CardRequested)
--   sound  : Config/Audio sfx key played for the tier (AudioController.play)
--   length : approximate total celebration length in seconds (grows with the tier)
--   pitch  : optional playback pitch multiplier for `sound` (AudioController.play)
--   zoom   : optional flight camera FOV punch-in in degrees (narrows and returns)
--   tint   : optional seconds of full-screen fade to the rarity colour
--   dim    : optional { amount, seconds } world dim (0..1) for N seconds via ColorCorrection
--   hold   : optional seconds the full-screen Catch Card stays before it can be dismissed
export type Tier = {
	toast: boolean,
	big: boolean,
	shake: number,
	flash: number,
	slowmo: { scale: number, seconds: number }?,
	card: boolean,
	sound: string?,
	length: number,
	pitch: number?,
	zoom: number?,
	tint: number?,
	dim: { amount: number, seconds: number }?,
	hold: number?,
}

-- T3+ show the Catch Card instead of the toast (card = true, toast = false).
local tiers: { [number]: Tier } = {
	[0] = {
		toast = true,
		big = false,
		shake = 0.06,
		flash = 0,
		slowmo = nil,
		card = false,
		sound = "CatchT0",
		length = 0.4,
	},
	[1] = {
		toast = true,
		big = false,
		shake = 0.1,
		flash = 0,
		slowmo = nil,
		card = false,
		sound = "CatchT1",
		length = 0.55,
	},
	[2] = {
		toast = true,
		big = false,
		shake = 0.2,
		flash = 0.15,
		slowmo = nil,
		card = false,
		sound = "CatchT2",
		length = 0.7,
	},
	[3] = {
		toast = false,
		big = true,
		shake = 0.35,
		flash = 0.3,
		slowmo = nil,
		card = true,
		sound = "CatchT3",
		length = 0.9,
	},
	[4] = {
		toast = false,
		big = true,
		shake = 0.45,
		flash = 0.5,
		slowmo = { scale = 0.25, seconds = 0.4 },
		card = true,
		sound = "CatchT4",
		length = 1.1,
	},
	[5] = {
		toast = false,
		big = true,
		shake = 0.6,
		flash = 0.7,
		slowmo = { scale = 0.2, seconds = 0.8 },
		card = true,
		sound = "CatchT5",
		length = 1.3,
	},
	-- T6..T10: rift and late-chapter rarities (Stage 11 #586). Sounds reuse CatchT5 with a lower pitch per tier.
	[6] = {
		toast = false,
		big = true,
		shake = 0.65,
		flash = 0.7,
		slowmo = { scale = 0.2, seconds = 0.8 },
		card = true,
		sound = "CatchT5",
		length = 1.5,
		pitch = 0.92,
		zoom = 5,
	},
	[7] = {
		toast = false,
		big = true,
		shake = 0.7,
		flash = 0.75,
		slowmo = { scale = 0.2, seconds = 1.0 },
		card = true,
		sound = "CatchT5",
		length = 2.0,
		pitch = 0.84,
		zoom = 6,
		tint = 1.5,
		hold = 0.8,
	},
	[8] = {
		toast = false,
		big = true,
		shake = 0.75,
		flash = 0.8,
		slowmo = { scale = 0.16, seconds = 1.2 },
		card = true,
		sound = "CatchT5",
		length = 2.5,
		pitch = 0.76,
		zoom = 6.5,
		tint = 1.8,
		dim = { amount = 0.5, seconds = 2.0 },
		hold = 1.0,
	},
	[9] = {
		toast = false,
		big = true,
		shake = 0.85,
		flash = 0.85,
		slowmo = { scale = 0.1, seconds = 1.4 },
		card = true,
		sound = "CatchT5",
		length = 3.0,
		pitch = 0.68,
		zoom = 7,
		tint = 2.1,
		dim = { amount = 0.6, seconds = 2.4 },
		hold = 1.2,
	},
	[10] = {
		toast = false,
		big = true,
		shake = 0.9,
		flash = 0.75,
		slowmo = { scale = 0.1, seconds = 1.8 },
		card = true,
		sound = "CatchT5",
		length = 3.5,
		pitch = 0.58,
		zoom = 7,
		dim = { amount = 0.5, seconds = 2.8 },
		hold = 1.5,
	},
}

local Celebrations = {}
Celebrations.tiers = tiers
Celebrations.MAX_TIER = 10

-- Tier config for a rarity tier; out-of-range values clamp into 0..MAX_TIER.
function Celebrations.forTier(tier: number): Tier
	local idx = if tier == tier then math.clamp(math.floor(tier), 0, Celebrations.MAX_TIER) else 0
	return tiers[idx]
end

return Celebrations
