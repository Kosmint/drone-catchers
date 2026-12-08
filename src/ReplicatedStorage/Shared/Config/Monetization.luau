--!strict
-- Monetization (Stage 12 contract, plan/00_GAME_DESIGN.md §11 + §5d, plan/01_ARCHITECTURE.md §4d).
-- The shop catalogue as data: every gamepass and developer product, what it does, and where that
-- effect plugs into the systems that already exist. Data only; MonetizationService (server) grants,
-- the shop UI only shows and prompts. Owned passes are recorded in data.passes[key] (Types, sticky,
-- replicated), so the pure rules (EconomyRules, ExpansionRules, Stats, BoostRules) read pass effects
-- from `data` on the server and the client alike.
--
-- PRICES ARE CONFIRMED. The humans confirmed every `priceProposal` on 2026-12-07 (#609); each entry
-- has `priceConfirmed = true`. The real price lives in the Creator Dashboard; the shop shows the live
-- price (MarketplaceService GetProductInfo) and uses the config number only as a fallback label.
--
-- ROBLOX IDS: created by Kosmint in the Creator Dashboard (#609, 2026-12-07) and pinned per key in
-- scripts/tests/Monetization.spec.luau. An entry with id 0 is never prompted and never granted. Pass
-- ids and product ids are separate Roblox id spaces, so the lookups below are per kind.
-- Never enable free trials on these passes (a trial looks like a purchase; #647 review).
--
-- Fields:
--   key            stable string id (saved in data.passes for passes, logs, UI); never rename one
--   kind           "pass" (one-time gamepass) | "product" (repeatable developer product)
--   id             Roblox GamePassId / DeveloperProductId (0 = not created yet)
--   effects        what the purchase does, as data (kinds in EFFECTS below)
--   random         true = the buyer gets a RANDOM outcome for Robux (a paid random item). Hidden
--                  and refused for players whose PolicyService ArePaidRandomItemsRestricted is true
--                  (or unknown: fail closed), and needs `showsOdds`. None of the current entries is
--                  random: pets are direct sales (§5d option A), luck buys odds, not an item.
--   showsOdds      the shop must show the odds it changes (§11 "odds always displayed")
--   announce       the server announces the buyer (Server Luck only)
--   hideWhenRestricted  true = sells luck or changes odds (Modifier Potion): hidden and refused for players whose PolicyService
--                  ArePaidRandomItemsRestricted is true or unknown (fail closed); see
--                  MonetizationRules.visibleFor
--   perRunMax      (Instant Recharge) most purchases per flight
--   onlyWhenBatteryEmpty  (Instant Recharge) offered only while the battery is empty
--   autoPrompt     false = the purchase prompt is never opened automatically (only by a tap)
--   onSale         false = not offered yet even with a real id (`waitsFor` says why)

export type Kind = "pass" | "product"

export type EffectKind =
	"luck"
	| "coins"
	| "boostSlots"
	| "storage"
	| "cargo"
	| "launchCooldown"
	| "petSlots"
	| "cosmetic"
	| "potion"
	| "serverLuck"
	| "coinPack"
	| "recharge"
	| "pet"
	| "skin"

export type Effect = {
	kind: EffectKind,
	amount: number?, -- fraction (0.5 = +50 %) or count, see EFFECTS[kind].unit
	id: string?, -- potion id / skin id / creature id / cosmetic id
	count: number?, -- potions given
	mult: number?, -- serverLuck multiplier
	seconds: number?, -- serverLuck duration per purchase
	maxSeconds: number?, -- serverLuck stacking ceiling
	incomeSeconds: number?, -- coinPack: this many seconds of the buyer's current online income...
	minCoins: number?, -- ...but never fewer coins than this
}

export type Entry = {
	key: string,
	kind: Kind,
	id: number,
	name: string,
	blurb: string,
	priceProposal: number, -- Robux, PROPOSAL until the humans confirm
	priceConfirmed: boolean,
	effects: { Effect },
	random: boolean,
	showsOdds: boolean?,
	announce: boolean?,
	hideWhenRestricted: boolean?, -- sells luck: hidden for restricted accounts
	perRunMax: number?,
	onlyWhenBatteryEmpty: boolean?,
	autoPrompt: boolean?,
	onSale: boolean,
	waitsFor: string?, -- why onSale is false
}

-- Where each effect kind plugs in. `shared` names a pure function in ReplicatedStorage.Shared that
-- the effect feeds (scripts/tests/Monetization.spec.luau checks it exists); `server` names the
-- service that applies it. A pass or product only ever changes server-side numbers; the client
-- shows them. `kinds` = which entry kinds may carry this effect.
export type EffectDef = {
	kinds: { [Kind]: boolean },
	unit: "fraction" | "count" | "id" | "custom",
	shared: string?,
	server: string,
	note: string,
}

local PASS: { [Kind]: boolean } = { pass = true }
local PRODUCT: { [Kind]: boolean } = { product = true }

local EFFECTS: { [EffectKind]: EffectDef } = {
	luck = {
		kinds = PASS,
		unit = "fraction",
		shared = "BoostRules.luck",
		server = "ExpeditionService",
		note = "paid-pass luck category: x(1 + sum of pass luck), multiplied onto BoostRules.luck, then Balance.luck.cap",
	},
	coins = {
		kinds = PASS,
		unit = "fraction",
		shared = "EconomyRules.capBoost",
		server = "EconomyService",
		note = "income (online + offline) and sales x(1 + sum of pass coins), applied AFTER EconomyRules.capBoost",
	},
	boostSlots = {
		kinds = PASS,
		unit = "count",
		shared = "ExpansionRules.slotsFor",
		server = "CreatureService",
		note = "added to the aquarium boost slots, still clamped to Config/Boosts.slots.max",
	},
	storage = {
		kinds = PASS,
		unit = "count",
		shared = "EconomyRules.storageCap",
		server = "EconomyService",
		note = "added to the storage cap (plan/02_CONTENT.md Storage: +100)",
	},
	cargo = {
		kinds = PASS,
		unit = "count",
		shared = "Stats.drone",
		server = "ExpeditionService",
		note = "added to the drone's cargo slots at launch (run.stats.cargo)",
	},
	launchCooldown = {
		kinds = PASS,
		unit = "fraction",
		shared = "BoostRules.launchCooldown",
		server = "ExpeditionService",
		note = "launch cooldown x(1 - amount), on top of the boost-capped cooldown",
	},
	petSlots = {
		kinds = PASS,
		unit = "count",
		shared = "BoostRules.companionSlots",
		server = "CreatureService",
		note = "the `extra` argument of BoostRules.companionSlots (max stays Config/Companions.slots.max)",
	},
	cosmetic = {
		kinds = PASS,
		unit = "id",
		server = "MonetizationService",
		note = "a look only (COSMETICS below); never a number in any formula",
	},
	potion = {
		kinds = PRODUCT,
		unit = "id",
		shared = "PotionRules.give",
		server = "PotionService",
		note = "adds `count` potions of Config/Potions `id` to data.potions.owned",
	},
	serverLuck = {
		kinds = PRODUCT,
		unit = "custom",
		server = "MonetizationService",
		note = "this server only: luck x mult for everyone for `seconds`, stacks duration up to maxSeconds",
	},
	coinPack = {
		kinds = PRODUCT,
		unit = "custom",
		server = "EconomyService",
		note = "max(minCoins, online income/s x incomeSeconds) coins, computed by the server; granted through the non-earning addCoins variant (§4d), so Robux coins are NOT 'coins earned'",
	},
	recharge = {
		kinds = PRODUCT,
		unit = "custom",
		server = "ExpeditionService",
		note = "refill the drone battery, only when it is empty, at most once per flight (entry perRunMax); never auto-prompted",
	},
	pet = {
		kinds = PRODUCT,
		unit = "id",
		server = "CreatureService",
		note = "one special pet (Config/Creatures id) into data.creatures with origin = 'robux' (§5d)",
	},
	skin = {
		kinds = PRODUCT,
		unit = "id",
		shared = "SkinRules.grant",
		server = "SkinService",
		note = "a Robux skin (Config/Skins, source.kind = 'robux') into data.skins.owned",
	},
}

-- Cosmetic ids a `cosmetic` effect may name (what the client draws).
local COSMETICS: { [string]: string } = {
	VipTag = "VIP tag above the player's name (others see it)",
	VipTrail = "VIP trail behind the character at the base",
	VipDecor = "VIP decoration on the player's plot",
	PetTrail = "a sparkle trail behind the player's companions",
}

-- Player / ReplicatedStorage attributes the server sets and the client reads (no remotes needed).
local ATTR = {
	-- Player attribute Pass_<key> = true, for passes OTHER players must see (VIP tag / trail, Pet
	-- Trail); the owner's own client reads data.passes
	passPrefix = "Pass_",
	randomRestricted = "PaidRandomRestricted", -- Player: true = hide paid random items (fail closed)
	serverLuckMult = "ServerLuckMult", -- ReplicatedStorage: current Server Luck multiplier (1 = none)
	serverLuckEndsAt = "ServerLuckEndsAt", -- ReplicatedStorage: os.time() it ends (0 = none)
}

local MIN = 60
local HOUR = 3600

local list: { Entry } = {
	----------------------------------------------------------------------------------------------
	-- Gamepasses (one-time), plan/00_GAME_DESIGN.md §11
	----------------------------------------------------------------------------------------------
	{
		key = "LuckyDrone",
		kind = "pass",
		id = 2110014621,
		name = "Lucky Drone",
		blurb = "+50% luck on every flight",
		priceProposal = 149,
		priceConfirmed = true,
		effects = { { kind = "luck", amount = 0.5 } },
		random = false,
		showsOdds = true,
		hideWhenRestricted = true,
		onSale = true,
	},
	{
		key = "SuperLuckyDrone",
		kind = "pass",
		id = 2108583924,
		name = "Super Lucky Drone",
		blurb = "+100% luck on every flight",
		priceProposal = 349,
		priceConfirmed = true,
		effects = { { kind = "luck", amount = 1.0 } },
		random = false,
		showsOdds = true,
		hideWhenRestricted = true,
		onSale = true,
	},
	{
		key = "DoubleCoins",
		kind = "pass",
		id = 2109351014,
		name = "2x Coins",
		blurb = "Double coins from income and sales",
		priceProposal = 249,
		priceConfirmed = true,
		effects = { { kind = "coins", amount = 1.0 } },
		random = false,
		onSale = true,
	},
	{
		key = "VIP",
		kind = "pass",
		id = 2107684123,
		name = "VIP",
		blurb = "VIP tag, plot decoration, trail and +10% coins",
		priceProposal = 199,
		priceConfirmed = true,
		effects = {
			{ kind = "coins", amount = 0.1 },
			{ kind = "cosmetic", id = "VipTag" },
			{ kind = "cosmetic", id = "VipTrail" },
			{ kind = "cosmetic", id = "VipDecor" },
		},
		random = false,
		onSale = true,
	},
	{
		key = "ExtraBoostSlots",
		kind = "pass",
		id = 2110637945,
		name = "Extra Boost Slots",
		blurb = "+3 Galaxy Aquarium boost slots",
		priceProposal = 249,
		priceConfirmed = true,
		effects = { { kind = "boostSlots", amount = 3 } },
		random = false,
		onSale = true,
	},
	{
		key = "BiggerStorage",
		kind = "pass",
		id = 2109267031,
		name = "Bigger Storage",
		blurb = "+100 storage space",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "storage", amount = 100 } },
		random = false,
		onSale = true,
	},
	-- "AutoCollect" was removed (humans, #609, 2026-12-07). It was never sold and never saved, so there
	-- is nothing to migrate. Never reuse the key.
	{
		key = "FastLaunch",
		kind = "pass",
		id = 2110928115,
		name = "Fast Launch",
		blurb = "Launch cooldown -50%",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "launchCooldown", amount = 0.5 } },
		random = false,
		onSale = true,
	},
	{
		key = "BiggerCargo",
		kind = "pass",
		id = 2107768249,
		name = "Bigger Cargo",
		blurb = "+3 cargo slots on your drone",
		priceProposal = 149,
		priceConfirmed = true,
		effects = { { kind = "cargo", amount = 3 } },
		random = false,
		onSale = true,
	},
	-- companion pets, paid part (§5d; prices decided by the humans 2026-11-29)
	{
		key = "PetSlot",
		kind = "pass",
		id = 2111008056,
		name = "+1 Pet Slot",
		blurb = "Bring one more companion along",
		priceProposal = 199,
		priceConfirmed = true,
		effects = { { kind = "petSlots", amount = 1 } },
		random = false,
		onSale = true,
	},
	{
		key = "PetTrail",
		kind = "pass",
		id = 2110160535,
		name = "Pet Trail",
		blurb = "A sparkle trail behind your companions",
		priceProposal = 49,
		priceConfirmed = true,
		effects = { { kind = "cosmetic", id = "PetTrail" } },
		random = false,
		onSale = true,
	},

	----------------------------------------------------------------------------------------------
	-- Developer products (repeatable), plan/00_GAME_DESIGN.md §11 + §11b
	----------------------------------------------------------------------------------------------
	{
		key = "PotionLuck1",
		kind = "product",
		id = 3741128494,
		name = "Luck Potion I",
		blurb = "+100% luck for 60 min",
		priceProposal = 29,
		priceConfirmed = true,
		effects = { { kind = "potion", id = "Luck1", count = 1 } },
		random = false,
		showsOdds = true,
		hideWhenRestricted = true,
		onSale = true,
	},
	{
		key = "PotionLuck2",
		kind = "product",
		id = 3741128529,
		name = "Luck Potion II",
		blurb = "+1000% luck for 10 min",
		priceProposal = 79,
		priceConfirmed = true,
		effects = { { kind = "potion", id = "Luck2", count = 1 } },
		random = false,
		showsOdds = true,
		hideWhenRestricted = true,
		onSale = true,
	},
	{
		key = "PotionModifier",
		kind = "product",
		id = 3741128580,
		name = "Modifier Potion",
		blurb = "x2 modifier chance for 30 min",
		priceProposal = 29,
		priceConfirmed = true,
		effects = { { kind = "potion", id = "Modifier", count = 1 } },
		random = false,
		showsOdds = true,
		hideWhenRestricted = true,
		onSale = true,
	},
	{
		key = "PotionSpeed",
		kind = "product",
		id = 3741128634,
		name = "Speed Potion",
		blurb = "+30% drone speed for 30 min",
		priceProposal = 19,
		priceConfirmed = true,
		effects = { { kind = "potion", id = "Speed", count = 1 } },
		random = false,
		onSale = true,
	},
	{
		key = "PotionEvolution",
		kind = "product",
		id = 3741128780,
		name = "Evolution Potion",
		blurb = "Halve the remaining evolution time",
		priceProposal = 29,
		priceConfirmed = true,
		effects = { { kind = "potion", id = "Evolution", count = 1 } },
		random = false,
		onSale = true, -- use path #731 / #733, Studio-tested 2026-12-08
	},
	{
		key = "PotionResearch",
		kind = "product",
		id = 3741128866,
		name = "Research Potion",
		blurb = "Halve the remaining research time",
		priceProposal = 29,
		priceConfirmed = true,
		effects = { { kind = "potion", id = "Research", count = 1 } },
		random = false,
		onSale = true, -- use path #731 / #733, Studio-tested 2026-12-08
	},
	{
		key = "ServerLuck",
		kind = "product",
		id = 3741128988,
		name = "Server Luck",
		blurb = "x2 luck for everyone in this server for 15 min",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "serverLuck", mult = 2, seconds = 15 * MIN, maxSeconds = 2 * HOUR } },
		random = false,
		showsOdds = true,
		announce = true,
		hideWhenRestricted = true,
		onSale = true,
	},
	-- Coin Packs, progress-scaled (§11): bigger packs are a little better value, never a lot
	{
		key = "CoinPackSmall",
		kind = "product",
		id = 3741129084,
		name = "Coin Pack",
		blurb = "1 hour of your income",
		priceProposal = 39,
		priceConfirmed = true,
		effects = { { kind = "coinPack", incomeSeconds = 1 * HOUR, minCoins = 1_000 } },
		random = false,
		onSale = true,
	},
	{
		key = "CoinPackMedium",
		kind = "product",
		id = 3741129167,
		name = "Coin Crate",
		blurb = "3 hours of your income",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "coinPack", incomeSeconds = 3 * HOUR, minCoins = 3_000 } },
		random = false,
		onSale = true,
	},
	{
		key = "CoinPackLarge",
		kind = "product",
		id = 3741129249,
		name = "Coin Vault",
		blurb = "10 hours of your income",
		priceProposal = 299,
		priceConfirmed = true,
		effects = { { kind = "coinPack", incomeSeconds = 10 * HOUR, minCoins = 10_000 } },
		random = false,
		onSale = true,
	},
	{
		key = "InstantRecharge",
		kind = "product",
		id = 3741129355,
		name = "Instant Recharge",
		blurb = "Refill your drone battery mid-flight",
		priceProposal = 25,
		priceConfirmed = true,
		effects = { { kind = "recharge", amount = 1 } },
		random = false,
		-- rules (#609): offered only when the battery is empty, next to the free Emergency Tow; at
		-- most once per flight; the purchase prompt is never opened automatically
		perRunMax = 1,
		onlyWhenBatteryEmpty = true,
		autoPrompt = false,
		onSale = true, -- recharge path #647 + offer #658, Studio-tested 2026-12-05
	},
	-- special pets (§5d option A: you see the exact pet and buy that pet; no loot boxes). Names decided
	-- (#609); creature ids are prefixed Pet so they never clash with sky events (Comet Pass).
	{
		key = "Pet1",
		kind = "product",
		id = 3741129455,
		name = "Nimbus",
		blurb = "A sky cub companion (+5% bonus)",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "pet", id = "PetNimbus" } },
		random = false,
		onSale = true, -- model + creature entry in (#673, #674)
	},
	{
		key = "Pet2",
		kind = "product",
		id = 3741129539,
		name = "Comet",
		blurb = "A sky cub companion (+5% bonus)",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "pet", id = "PetComet" } },
		random = false,
		showsOdds = true, -- companion bonus is +5% luck (Config/Creatures PetComet)
		hideWhenRestricted = true, -- sells luck: hidden for restricted accounts (#609 decision)
		onSale = true, -- model + creature entry in (#673, #674)
	},
	{
		key = "Pet3",
		kind = "product",
		id = 3741129583,
		name = "Luna",
		blurb = "A space cub companion (+5% bonus)",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "pet", id = "PetLuna" } },
		random = false,
		onSale = true, -- model + creature entry in (#673, #674)
	},
	-- premium skins hook: one product per Robux skin in Config/Skins (spec checks the pairing)
	{
		key = "SkinCometChaser",
		kind = "product",
		id = 3741129694,
		name = "Comet Chaser Rocket",
		blurb = "Rocket skin: blue comet flame and trail",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "skin", id = "CometChaser" } },
		random = false,
		onSale = true, -- Skin Bay buy button (#730, #732), skin effects in SkinFx
	},
	{
		key = "SkinStarlight",
		kind = "product",
		id = 3741129807,
		name = "Starlight Drone",
		blurb = "Drone skin: starry beam and capture sparkle",
		priceProposal = 99,
		priceConfirmed = true,
		effects = { { kind = "skin", id = "Starlight" } },
		random = false,
		onSale = true, -- Skin Bay buy button (#730, #732), skin effects in SkinFx
	},
}

local byKey: { [string]: Entry } = {}
local passById: { [number]: Entry } = {}
local productById: { [number]: Entry } = {}
for _, e in list do
	byKey[e.key] = e
	if e.id ~= 0 then
		if e.kind == "pass" then
			passById[e.id] = e
		else
			productById[e.id] = e
		end
	end
end

return {
	list = list,
	byKey = byKey,
	passById = passById, -- Roblox GamePassId -> entry (only entries with a real id)
	productById = productById, -- Roblox DeveloperProductId -> entry (only entries with a real id)
	EFFECTS = EFFECTS,
	COSMETICS = COSMETICS,
	ATTR = ATTR,
	-- ProcessReceipt journal (data.purchases.processedReceiptIds): an entry is pruned only when it is
	-- older than this AND the journal holds more than receiptsKeepMin entries.
	receiptsKeepDays = 90,
	receiptsKeepMin = 200,
	maxPriceProposal = 499, -- "no absurd passes" (§11): the spec refuses a proposal above this
}
