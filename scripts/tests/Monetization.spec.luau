--!strict
-- Config/Monetization consistency (Stage 12 contract, plan/01_ARCHITECTURE.md §4d), run with lune:
--   lune run scripts/tests/Monetization.spec.luau
-- Unique keys, numeric ids, prices are sane proposals, every effect names a real system (shared
-- hook function, potion, skin, cosmetic), luck is shown with odds, random items are flagged, and
-- the paid companion part matches plan/00_GAME_DESIGN.md §5d.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Monetization = mock.require(Shared.Config.Monetization)
local Potions = mock.require(Shared.Config.Potions)
local Skins = mock.require(Shared.Config.Skins)
local Creatures = mock.require(Shared.Config.Creatures)
local Companions = mock.require(Shared.Config.Companions)
local Boosts = mock.require(Shared.Config.Boosts)
local Expansions = mock.require(Shared.Config.Expansions)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function isInt(v: any, lo: number, hi: number): boolean
	return type(v) == "number" and v == v and math.floor(v) == v and v >= lo and v <= hi
end

local function isStr(v: any): boolean
	return type(v) == "string" and #v > 0
end

local function isPos(v: any): boolean
	return type(v) == "number" and v == v and v > 0 and v ~= math.huge
end

----------------------------------------------------------------------------
-- EFFECTS: every shared hook is a real function in ReplicatedStorage.Shared
----------------------------------------------------------------------------
for kind, def in Monetization.EFFECTS do
	check(type(def.kinds) == "table" and next(def.kinds) ~= nil, `effect {kind}: entry kinds`)
	check(isStr(def.server), `effect {kind}: server named`)
	check(isStr(def.note), `effect {kind}: note`)
	if def.shared ~= nil then
		local moduleName, fnName = string.match(def.shared, "^(%w+)%.(%w+)$")
		local node = moduleName and Shared[moduleName]
		check(node ~= nil, `effect {kind}: shared module {tostring(moduleName)} exists`)
		if node then
			local mod = mock.require(node)
			check(type(mod[fnName]) == "function", `effect {kind}: {def.shared} is a function`)
		end
	end
end
for id, text in Monetization.COSMETICS do
	check(isStr(id) and isStr(text), `cosmetic {tostring(id)} described`)
end
for name, attr in Monetization.ATTR do
	check(isStr(attr), `ATTR.{name} is a name`)
end

----------------------------------------------------------------------------
-- entries
----------------------------------------------------------------------------
local seenKey: { [string]: boolean } = {}
local seenId: { [string]: { [number]: boolean } } = { pass = {}, product = {} }
local LUCK_POTION_STATS = { luck = true, modifierChance = true }
local skinProducts: { [string]: number } = {}
local pets: { any } = {}
local petSlotPasses: { any } = {}
local randomCount = 0

for i, e in Monetization.list do
	local tag = `entry {i} ({tostring(e.key)})`
	check(isStr(e.key), `{tag}: key`)
	check(not seenKey[e.key], `{tag}: key is unique`)
	seenKey[e.key] = true
	check(Monetization.byKey[e.key] == e, `{tag}: byKey`)
	check(e.kind == "pass" or e.kind == "product", `{tag}: kind pass|product`)
	check(isInt(e.id, 0, 2 ^ 53), `{tag}: id is a whole number >= 0 (0 = not created yet)`)
	if e.id ~= 0 and seenId[e.kind] then
		check(not seenId[e.kind][e.id], `{tag}: Roblox id unique within its kind`)
		seenId[e.kind][e.id] = true
		local lookup = if e.kind == "pass" then Monetization.passById else Monetization.productById
		check(lookup[e.id] == e, `{tag}: id lookup`)
	end
	check(isStr(e.name) and isStr(e.blurb), `{tag}: name + blurb`)
	check(isInt(e.priceProposal, 1, Monetization.maxPriceProposal), `{tag}: price proposal 1..max (no absurd items)`)
	check(type(e.priceConfirmed) == "boolean", `{tag}: priceConfirmed flag`)
	check(type(e.random) == "boolean", `{tag}: random flag set`)
	check(type(e.onSale) == "boolean", `{tag}: onSale flag set`)
	if not e.onSale then
		check(isStr(e.waitsFor), `{tag}: not on sale says why (waitsFor)`)
	end
	if e.random then
		randomCount += 1
		check(e.showsOdds == true, `{tag}: a paid random item shows its odds`)
	end
	check(type(e.effects) == "table" and #e.effects > 0, `{tag}: has effects`)

	local sellsLuck = false
	for j, fx in e.effects do
		local ftag = `{tag} effect {j} ({tostring(fx.kind)})`
		local def = Monetization.EFFECTS[fx.kind]
		check(def ~= nil, `{ftag}: known effect kind`)
		if def then
			check(def.kinds[e.kind] == true, `{ftag}: allowed on a {e.kind}`)
			if def.unit == "fraction" then
				check(isPos(fx.amount) and fx.amount <= 1, `{ftag}: fraction in (0, 1]`)
			elseif def.unit == "count" then
				check(isInt(fx.amount, 1, 1000), `{ftag}: whole count >= 1`)
			elseif def.unit == "id" then
				check(isStr(fx.id), `{ftag}: names an id`)
			end
		end
		if fx.kind == "luck" or fx.kind == "serverLuck" then
			sellsLuck = true
		elseif fx.kind == "cosmetic" then
			check(Monetization.COSMETICS[fx.id] ~= nil, `{ftag}: cosmetic {tostring(fx.id)} exists`)
		elseif fx.kind == "potion" then
			local p = Potions.byId[fx.id]
			check(p ~= nil, `{ftag}: potion {tostring(fx.id)} exists in Config/Potions`)
			check(isInt(fx.count, 1, 100), `{ftag}: potion count`)
			if p then
				if LUCK_POTION_STATS[p.stat] then
					sellsLuck = true
				end
				if not p.available then
					check(not e.onSale, `{ftag}: unusable potion ({fx.id}) is not on sale`)
				end
			end
		elseif fx.kind == "skin" then
			local skin = Skins.byId[fx.id]
			check(skin ~= nil, `{ftag}: skin {tostring(fx.id)} exists in Config/Skins`)
			check(skin ~= nil and skin.source.kind == "robux", `{ftag}: skin is a Robux skin`)
			check(skin ~= nil and skin.source.product == e.key, `{ftag}: skin points back to this product`)
			skinProducts[fx.id] = (skinProducts[fx.id] or 0) + 1
		elseif fx.kind == "pet" then
			table.insert(pets, e)
			-- a companion pet whose bonus is luck sells luck too (#729 security review). The game picks
			-- the bonus stat from the boost family (BoostRules.companionBonusOf), so check that.
			local creature = Creatures.byId[fx.id]
			local family = creature and creature.boost and creature.boost.family
			if family ~= nil and Companions.statByFamily[family] == "luck" then
				sellsLuck = true
			end
			if e.onSale then
				check(Creatures.byId[fx.id] ~= nil, `{ftag}: a pet on sale exists in Config/Creatures`)
			end
		elseif fx.kind == "petSlots" then
			table.insert(petSlotPasses, { entry = e, amount = fx.amount })
		elseif fx.kind == "serverLuck" then
			check(isPos(fx.mult) and fx.mult > 1, `{ftag}: mult > 1`)
			check(isPos(fx.seconds), `{ftag}: seconds`)
			check(isPos(fx.maxSeconds) and fx.maxSeconds >= fx.seconds, `{ftag}: maxSeconds >= seconds`)
		elseif fx.kind == "coinPack" then
			check(isPos(fx.incomeSeconds), `{ftag}: incomeSeconds`)
			check(isInt(fx.minCoins, 1, 1e9), `{ftag}: minCoins`)
		elseif fx.kind == "recharge" then
			check(e.perRunMax == 1, `{ftag}: at most one recharge per flight`)
			check(e.onlyWhenBatteryEmpty == true, `{ftag}: offered only when the battery is empty`)
			check(e.autoPrompt == false, `{ftag}: the prompt is never opened automatically`)
		end
	end
	if sellsLuck then
		check(e.showsOdds == true, `{tag}: sells luck, so the shop shows the odds`)
		check(e.hideWhenRestricted == true, `{tag}: sells luck, so it is hidden for restricted accounts`)
	end
	local isServerLuck = false
	for _, fx in e.effects do
		if fx.kind == "serverLuck" then
			isServerLuck = true
		end
	end
	check((e.announce == true) == isServerLuck, `{tag}: announce exactly on Server Luck`)
end
check(Monetization.byKey.AutoCollect == nil, "AutoCollect was removed (#609): the key is never reused")
check(Monetization.EFFECTS.autoCollect == nil, "no autoCollect effect kind")
check(randomCount == 0, "no paid random item in the first catalogue (pets are direct sales, §5d)")

----------------------------------------------------------------------------
-- the catalogue from plan/STAGES.md Stage 12 / plan/00_GAME_DESIGN.md §11 is all there
----------------------------------------------------------------------------
local PASSES = {
	"LuckyDrone",
	"SuperLuckyDrone",
	"DoubleCoins",
	"VIP",
	"ExtraBoostSlots",
	"BiggerStorage",
	"FastLaunch",
	"BiggerCargo",
	"PetSlot",
	"PetTrail",
}
for _, key in PASSES do
	local e = Monetization.byKey[key]
	check(e ~= nil and e.kind == "pass", `pass {key} in the catalogue`)
end
local PRODUCTS = {
	"PotionLuck1",
	"PotionLuck2",
	"PotionModifier",
	"PotionSpeed",
	"PotionEvolution",
	"PotionResearch",
	"ServerLuck",
	"CoinPackSmall",
	"CoinPackMedium",
	"CoinPackLarge",
	"InstantRecharge",
	"Pet1",
	"Pet2",
	"Pet3",
}
for _, key in PRODUCTS do
	local e = Monetization.byKey[key]
	check(e ~= nil and e.kind == "product", `product {key} in the catalogue`)
end

local function amountOf(key: string, kind: string): number?
	local e = Monetization.byKey[key]
	if not e then
		return nil
	end
	for _, fx in e.effects do
		if fx.kind == kind then
			return fx.amount
		end
	end
	return nil
end
-- design numbers (§11, plan/02_CONTENT.md Storage)
check(amountOf("LuckyDrone", "luck") == 0.5, "Lucky Drone +50% luck")
check(amountOf("SuperLuckyDrone", "luck") == 1.0, "Super Lucky Drone +100% luck")
check(amountOf("DoubleCoins", "coins") == 1.0, "2x Coins = +100% coins")
check(amountOf("VIP", "coins") == 0.1, "VIP +10% coins")
check(amountOf("ExtraBoostSlots", "boostSlots") == 3, "Extra Boost Slots +3")
check(amountOf("BiggerStorage", "storage") == 100, "Bigger Storage +100")
check(amountOf("FastLaunch", "launchCooldown") == 0.5, "Fast Launch -50% cooldown")
check(amountOf("BiggerCargo", "cargo") == 3, "Bigger Cargo +3")
-- all launchCooldown passes together stay under 1 (the cooldown never reaches 0; #608 review)
do
	local total = 0
	for _, e in Monetization.list do
		if e.kind == "pass" then
			for _, fx in e.effects do
				if fx.kind == "launchCooldown" then
					total += fx.amount
				end
			end
		end
	end
	check(total < 1, "launchCooldown passes add up to less than 1")
end

-- Extra Boost Slots must fit under the boost slot max with every expansion bought
local expansionSlots = 0
for _, x in Expansions.list do
	expansionSlots += x.boostSlots
end
local extra = amountOf("ExtraBoostSlots", "boostSlots") or 0
check(
	Boosts.slots.start + expansionSlots + extra <= Boosts.slots.max,
	`boost slots: start {Boosts.slots.start} + expansions {expansionSlots} + pass {extra} <= max {Boosts.slots.max}`
)

----------------------------------------------------------------------------
-- companion pets, paid part (§5d)
----------------------------------------------------------------------------
for _, e in Monetization.list do
	check(e.priceConfirmed, `{e.key}: price confirmed by the humans (#609)`)
	local luck = false
	for _, fx in e.effects do
		local isLuckPotion = fx.kind == "potion" and (fx.id == "Luck1" or fx.id == "Luck2")
		if fx.kind == "luck" or fx.kind == "serverLuck" or isLuckPotion then
			luck = true
		end
	end
	check(
		(luck or e.showsOdds == true) == (e.hideWhenRestricted == true),
		`{e.key}: hideWhenRestricted exactly on luck / odds entries`
	)
end
check(#pets == 3, "exactly 3 special pets")
local petIds: { [string]: boolean } = {}
for _, e in pets do
	check(e.priceProposal == 99 and e.priceConfirmed, `{e.key}: 99 Robux, decided by the humans`)
	check(e.onSale == true and e.waitsFor == nil, `{e.key}: on sale (model + creature entry are in)`)
	check(e.random == false, `{e.key}: a direct sale, not random`)
	local id = e.effects[1].id
	check(not petIds[id], `{e.key}: its own pet ({id})`)
	petIds[id] = true
end
check(
	Monetization.byKey.Pet1.name == "Nimbus"
		and Monetization.byKey.Pet2.name == "Comet"
		and Monetization.byKey.Pet3.name == "Luna",
	"special pets are named Nimbus, Comet, Luna"
)
check(
	petIds.PetNimbus == true and petIds.PetComet == true and petIds.PetLuna == true,
	"special pet creature ids are PetNimbus, PetComet, PetLuna"
)
check(#petSlotPasses == 1, "one +1 Pet Slot pass")
local slotPass = petSlotPasses[1]
if slotPass then
	check(slotPass.entry.priceProposal == 199 and slotPass.entry.priceConfirmed, "+1 Pet Slot: 199 Robux, decided")
	-- 1 at the start + 1 from the Chapter 1 Collection Book + the pass = the max (3)
	check(Companions.slots.start + 1 + slotPass.amount == Companions.slots.max, "pet slots reach the max of 3")
end
local trail = Monetization.byKey.PetTrail
check(trail ~= nil and trail.priceProposal == 49 and trail.priceConfirmed, "Pet Trail: 49 Robux, decided")
check(
	trail ~= nil and trail.effects[1].kind == "cosmetic" and trail.effects[1].id == "PetTrail",
	"Pet Trail is cosmetic only"
)

----------------------------------------------------------------------------
-- premium skins: each Robux skin has exactly one product
----------------------------------------------------------------------------
for _, s in Skins.list do
	if s.source.kind == "robux" then
		check(skinProducts[s.id] == 1, `Robux skin {s.id} has exactly one product`)
	end
end

----------------------------------------------------------------------------
-- Coin Packs: bigger packs give more, and only a little better value per Robux
----------------------------------------------------------------------------
local packs = {}
for _, e in Monetization.list do
	for _, fx in e.effects do
		if fx.kind == "coinPack" then
			table.insert(packs, { price = e.priceProposal, seconds = fx.incomeSeconds, min = fx.minCoins })
		end
	end
end
table.sort(packs, function(a, b)
	return a.price < b.price
end)
check(#packs >= 2, "at least two coin packs")
for i = 2, #packs do
	local a, b = packs[i - 1], packs[i]
	check(b.seconds > a.seconds and b.min > a.min, `coin pack {i}: bigger than the one below`)
	local va, vb = a.seconds / a.price, b.seconds / b.price
	check(vb >= va, `coin pack {i}: value per Robux never drops`)
end
if #packs >= 2 then
	local first, last = packs[1], packs[#packs]
	check(
		(last.seconds / last.price) <= 1.5 * (first.seconds / first.price),
		"biggest pack at most 1.5x the value of the smallest (fair, no pressure to buy big)"
	)
end

check(isInt(Monetization.receiptsKeepDays, 30, 3650), "receipt journal kept >= 30 days")
check(isInt(Monetization.receiptsKeepMin, 50, 10000), "receipt journal keeps a minimum count")

-- Live Roblox ids (#609, Kosmint 2026-12-07 13:06Z; checked on Open Cloud 18:52Z). Pinned per key so a
-- swapped id (a pass id in a product slot or two products crossed) fails here. Pass ids and product ids
-- are separate Roblox id spaces; still no number may appear twice anywhere in the catalogue.
do
	local LIVE: { [string]: { kind: string, id: number, price: number } } = {
		LuckyDrone = { kind = "pass", id = 2110014621, price = 149 },
		SuperLuckyDrone = { kind = "pass", id = 2108583924, price = 349 },
		DoubleCoins = { kind = "pass", id = 2109351014, price = 249 },
		VIP = { kind = "pass", id = 2107684123, price = 199 },
		ExtraBoostSlots = { kind = "pass", id = 2110637945, price = 249 },
		BiggerStorage = { kind = "pass", id = 2109267031, price = 99 },
		FastLaunch = { kind = "pass", id = 2110928115, price = 99 },
		BiggerCargo = { kind = "pass", id = 2107768249, price = 149 },
		PetSlot = { kind = "pass", id = 2111008056, price = 199 },
		PetTrail = { kind = "pass", id = 2110160535, price = 49 },
		PotionLuck1 = { kind = "product", id = 3741128494, price = 29 },
		PotionLuck2 = { kind = "product", id = 3741128529, price = 79 },
		PotionModifier = { kind = "product", id = 3741128580, price = 29 },
		PotionSpeed = { kind = "product", id = 3741128634, price = 19 },
		PotionEvolution = { kind = "product", id = 3741128780, price = 29 },
		PotionResearch = { kind = "product", id = 3741128866, price = 29 },
		ServerLuck = { kind = "product", id = 3741128988, price = 99 },
		CoinPackSmall = { kind = "product", id = 3741129084, price = 39 },
		CoinPackMedium = { kind = "product", id = 3741129167, price = 99 },
		CoinPackLarge = { kind = "product", id = 3741129249, price = 299 },
		InstantRecharge = { kind = "product", id = 3741129355, price = 25 },
		Pet1 = { kind = "product", id = 3741129455, price = 99 },
		Pet2 = { kind = "product", id = 3741129539, price = 99 },
		Pet3 = { kind = "product", id = 3741129583, price = 99 },
		SkinCometChaser = { kind = "product", id = 3741129694, price = 99 },
		SkinStarlight = { kind = "product", id = 3741129807, price = 99 },
	}
	local STRAY_SUPER_LUCKY = 2109267047 -- an extra, off-sale "Super Lucky Drone" pass: never used
	local liveCount = 0
	for _ in LIVE do
		liveCount += 1
	end
	check(liveCount == 26 and #Monetization.list == 26, "26 live entries (10 passes + 16 products)")
	local anyId: { [number]: string } = {}
	for _, e in Monetization.list do
		local want = LIVE[e.key]
		check(want ~= nil, `{e.key}: has a live id on #609`)
		check(e.id ~= 0, `{e.key}: id is not 0`)
		check(e.id ~= STRAY_SUPER_LUCKY, `{e.key}: not the stray off-sale Super Lucky pass`)
		check(anyId[e.id] == nil, `{e.key}: id {e.id} appears once in the whole catalogue`)
		anyId[e.id] = e.key
		if want then
			check(e.kind == want.kind, `{e.key}: kind {want.kind}`)
			check(e.id == want.id, `{e.key}: id {want.id} as on #609`)
			check(e.priceProposal == want.price, `{e.key}: price {want.price} R as on #609`)
		end
	end
	check(Monetization.passById[STRAY_SUPER_LUCKY] == nil, "stray Super Lucky pass id not in passById")
	check(Monetization.productById[STRAY_SUPER_LUCKY] == nil, "stray Super Lucky pass id not in productById")
	local Social = mock.require(Shared.Config.Social)
	check(Social.group.id == 106979416, "group reward: Droners group id (#609)")
	check(anyId[Social.group.id] == nil, "group id is not a pass / product id")
end

-- one effect per product: ProcessReceipt applies effects in memory with no partial-grant undo (#647)
for _, e in Monetization.list do
	if e.kind == "product" then
		check(#e.effects == 1, `{e.key}: exactly one effect (no partial grants)`)
	end
end

print(`Monetization: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
