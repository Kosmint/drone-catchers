--!strict
-- Config/Skins + Shared/SkinRules (Stage 12 contract, plan/01_ARCHITECTURE.md §4d), run with lune:
--   lune run scripts/tests/Skins.spec.luau
-- Skins are cosmetic only (no stat fields), every effect slot / preset exists, every source points at
-- something real (Monetization product, achievement tier, sky event), and SkinRules' ownership,
-- equip, buy and grant checks.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Skins = mock.require(Shared.Config.Skins)
local Monetization = mock.require(Shared.Config.Monetization)
local Achievements = mock.require(Shared.Config.Achievements)
local SkyEvents = mock.require(Shared.Config.SkyEvents)
local Types = mock.require(Shared.Types)
local SkinRules = mock.require(Shared.SkinRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function isStr(v: any): boolean
	return type(v) == "string" and #v > 0
end

----------------------------------------------------------------------------
-- config
----------------------------------------------------------------------------
local SKIN_FIELDS =
	{ id = true, kind = true, name = true, blurb = true, source = true, tint = true, preview = true, effects = true }
local SOURCE_FIELDS = {
	default = {},
	coins = { cost = true },
	robux = { product = true },
	achievement = { track = true, tier = true },
	event = { event = true },
}

for slot, presets in Skins.PRESETS do
	check(presets.Default ~= nil, `preset slot {slot}: has Default`)
	for id, p in presets do
		check(typeof(p.color) == "Color3" and typeof(p.accent) == "Color3", `preset {slot}.{id}: colours`)
		check(isStr(p.style), `preset {slot}.{id}: style`)
		if slot == "sound" then
			check(type(p.pitch) == "number" and p.pitch > 0, `preset sound.{id}: pitch`)
		end
	end
end
for kind, slots in Skins.SLOTS do
	local defaults = Skins.DEFAULTS[kind]
	check(defaults ~= nil, `kind {kind}: defaults`)
	for slot in slots do
		check(defaults and defaults[slot] == "Default", `kind {kind}: default {slot}`)
	end
	for slot in defaults or {} do
		check(slots[slot] == true, `kind {kind}: default slot {slot} is allowed`)
	end
end

local seen: { [string]: boolean } = {}
local counts = { rocket = 0, drone = 0 }
local sources: { [string]: number } = {}
for i, s in Skins.list do
	local tag = `skin {i} ({tostring(s.id)})`
	for k in s do
		check(SKIN_FIELDS[k] == true, `{tag}: field {tostring(k)} is cosmetic (no stats on skins)`)
	end
	check(isStr(s.id) and #s.id <= Skins.maxIdLength, `{tag}: id`)
	check(s.id ~= Skins.DEFAULT_ID, `{tag}: not the reserved Default id`)
	check(not seen[s.id], `{tag}: id unique across rockets and drones`)
	seen[s.id] = true
	check(Skins.byId[s.id] == s, `{tag}: byId`)
	check(s.kind == "rocket" or s.kind == "drone", `{tag}: kind`)
	if counts[s.kind] then
		counts[s.kind] += 1
	end
	check(isStr(s.name) and isStr(s.blurb), `{tag}: name + blurb`)
	check(typeof(s.tint) == "Color3", `{tag}: tint`)
	check(
		s.preview == nil or (isStr(s.preview) and string.match(s.preview, "^rbxassetid://%d+$") ~= nil),
		`{tag}: preview`
	)
	check(type(s.effects) == "table" and next(s.effects) ~= nil, `{tag}: has at least one effect`)
	for slot, presetId in s.effects do
		check(Skins.SLOTS[s.kind] and Skins.SLOTS[s.kind][slot] == true, `{tag}: slot {slot} allowed on a {s.kind}`)
		check(Skins.PRESETS[slot] ~= nil and Skins.PRESETS[slot][presetId] ~= nil, `{tag}: preset {slot}.{presetId}`)
	end
	local src = s.source
	local allowed = SOURCE_FIELDS[src.kind]
	check(allowed ~= nil and src.kind ~= "default", `{tag}: source kind {tostring(src.kind)}`)
	sources[src.kind] = (sources[src.kind] or 0) + 1
	for k in src do
		check(k == "kind" or (allowed and allowed[k] == true), `{tag}: source field {tostring(k)}`)
	end
	if src.kind == "coins" then
		check(type(src.cost) == "number" and src.cost > 0 and math.floor(src.cost) == src.cost, `{tag}: coin cost`)
	elseif src.kind == "robux" then
		local e = Monetization.byKey[src.product]
		check(e ~= nil and e.kind == "product", `{tag}: product {tostring(src.product)} exists`)
		local grants = false
		for _, fx in (e and e.effects or {}) do
			if fx.kind == "skin" and fx.id == s.id then
				grants = true
			end
		end
		check(grants, `{tag}: its product grants this skin`)
	elseif src.kind == "achievement" then
		local track = Achievements.byId[src.track]
		check(track ~= nil, `{tag}: achievement track {tostring(src.track)} exists`)
		check(
			track ~= nil and type(src.tier) == "number" and src.tier >= 1 and src.tier <= #track.tiers,
			`{tag}: tier within the track`
		)
	elseif src.kind == "event" then
		check(SkyEvents.byId[src.event] ~= nil, `{tag}: sky event {tostring(src.event)} exists`)
	end
end
check(counts.rocket >= 1 and counts.drone >= 1, "starter set has rocket and drone skins")
for _, k in { "coins", "robux", "achievement", "event" } do
	check((sources[k] or 0) >= 1, `starter set covers the {k} source`)
end
-- the Null Rift's "exclusive skin" (§12b) is an achievement skin on Rift_Null
check(#SkinRules.skinsFromAchievement("Rift_Null", 1) == 1, "Null Walker skin on the Rift_Null track")

-- default profile
local prof = Types.DEFAULT_PROFILE
check(prof.skins.owned[Skins.DEFAULT_ID] == true, "profile: Default owned")
check(
	prof.skins.equipped.rocket == Skins.DEFAULT_ID and prof.skins.equipped.drone == Skins.DEFAULT_ID,
	"profile: Default equipped"
)
check(type(prof.passes) == "table" and next(prof.passes) == nil, "profile: passes exists, empty")

----------------------------------------------------------------------------
-- SkinRules
----------------------------------------------------------------------------
local function fresh(): any
	return Types.deepCopy(prof.skins)
end

local sk = fresh()
check(SkinRules.isOwned(sk, "Default"), "Default always owned")
check(not SkinRules.isOwned(sk, "MintScout"), "MintScout not owned at start")
check(not SkinRules.isOwned(nil, "MintScout"), "isOwned(nil) is false")

local ok, why = SkinRules.canEquip(sk, "drone", "MintScout")
check(not ok and why == "not_owned", "equip unowned -> not_owned")
ok, why = SkinRules.canEquip(sk, "boat", "MintScout")
check(not ok and why == "bad", "bad kind -> bad")
ok, why = SkinRules.canEquip(sk, "drone", 5)
check(not ok and why == "bad", "number id -> bad")
ok, why = SkinRules.canEquip(sk, "drone", string.rep("x", 40))
check(not ok and why == "bad", "too long id -> bad")
ok, why = SkinRules.canEquip(sk, "drone", "Nope")
check(not ok and why == "unknown", "unknown id -> unknown")
sk.owned.SunsetStripes = true
ok, why = SkinRules.canEquip(sk, "drone", "SunsetStripes")
check(not ok and why == "wrong_kind", "rocket skin on the drone -> wrong_kind")
ok = SkinRules.equip(sk, "rocket", "SunsetStripes")
check(ok and sk.equipped.rocket == "SunsetStripes", "equip owned rocket skin")
ok = SkinRules.equip(sk, "rocket", "Default")
check(ok and sk.equipped.rocket == "Default", "Default always equips")

-- buy with coins
local data: any = { coins = 20_000, skins = fresh() }
local cost
ok, why, cost = SkinRules.canBuy(data, "MintScout")
check(ok and why == nil and cost == 15_000, "can buy MintScout for 15,000")
ok, why = SkinRules.canBuy(data, "SunsetStripes")
check(not ok and why == "coins", "too few coins -> coins")
ok, why = SkinRules.canBuy(data, "CometChaser")
check(not ok and why == "not_for_coins", "Robux skin -> not_for_coins")
ok, why = SkinRules.canBuy(data, "NullWalker")
check(not ok and why == "not_for_coins", "achievement skin -> not_for_coins")
ok, why = SkinRules.canBuy(data, "Ghost")
check(not ok and why == "unknown", "unknown -> unknown")
ok, why = SkinRules.canBuy(nil, "MintScout")
check(not ok and why == "bad", "no data -> bad")
data.coins = 0 / 0
ok, why = SkinRules.canBuy(data, "MintScout")
check(not ok and why == "coins", "NaN coins -> coins")
data.skins.owned.MintScout = true
data.coins = 1e9
ok, why = SkinRules.canBuy(data, "MintScout")
check(not ok and why == "owned", "already owned -> owned")

-- grant: a source only hands out its own skins
sk = fresh()
ok, why = SkinRules.grant(sk, "CometChaser", "achievement")
check(not ok and why == "wrong_source", "achievement can't grant a Robux skin")
ok, why = SkinRules.grant(sk, "NullWalker", "robux")
check(not ok and why == "wrong_source", "Robux can't grant the Null Walker skin")
ok, why = SkinRules.grant(sk, "CometChaser", "robux")
check(ok and why == nil and sk.owned.CometChaser == true, "Robux grants its skin")
ok, why = SkinRules.grant(sk, "CometChaser", "robux")
check(ok and why == "owned", "second grant is a no-op (owned)")
ok, why = SkinRules.grant(sk, "Aurora", "event")
check(ok and sk.owned.Aurora == true, "event grants the Aurora skin")
ok, why = SkinRules.grant(sk, "Aurora", "magic")
check(not ok and why == "bad", "unknown source -> bad")
ok, why = SkinRules.grant(nil, "Aurora", "event")
check(not ok and why == "bad", "no skins table -> bad")
check(SkinRules.skinsFromEvent("AuroraNight")[1] == "Aurora", "AuroraNight -> Aurora")
check(#SkinRules.skinsFromEvent("Thunderstorm") == 0, "Thunderstorm grants nothing")

-- normalize
local broken: any =
	{ owned = { MintScout = true, Ghost = true, Bad = "yes" }, equipped = { rocket = "MintScout", drone = "Ghost" } }
check(SkinRules.normalize(broken), "normalize reports a repair")
check(broken.owned.Default == true, "normalize: Default owned")
check(broken.owned.Ghost == true, "normalize: unknown owned id kept (never lose a purchase)")
check(broken.owned.Bad == nil, "normalize: non-true value dropped")
check(broken.equipped.rocket == "Default", "normalize: drone skin on the rocket reset")
check(broken.equipped.drone == "Default", "normalize: unknown equipped reset")
local good = fresh()
good.owned.MintScout = true
good.equipped.drone = "MintScout"
check(not SkinRules.normalize(good), "normalize: a clean profile is unchanged")
check(good.equipped.drone == "MintScout", "normalize keeps a valid equip")
local empty: any = {}
SkinRules.normalize(empty)
check(empty.owned.Default == true and empty.equipped.rocket == "Default", "normalize builds missing tables")

-- effects
local fx = SkinRules.effectsFor("drone", "Starlight")
check(fx.beam == Skins.PRESETS.beam.Starlight, "Starlight beam")
check(fx.capture == Skins.PRESETS.capture.Starlight, "Starlight capture")
check(fx.flame == nil, "drones have no flame slot")
local mint = SkinRules.effectsFor("drone", "MintScout")
check(mint.capture == Skins.PRESETS.capture.Default, "unset slot falls back to Default")
local rocket = SkinRules.effectsFor("rocket", "Starlight")
check(rocket.flame == Skins.PRESETS.flame.Default, "a drone skin never restyles the rocket")
check(SkinRules.effectsFor("rocket", "CometChaser").flame == Skins.PRESETS.flame.Comet, "Comet flame")

-- backfill from claimed achievements
local none = SkinRules.skinsFromClaimed({ Catches = { claimed = 3 }, Rift_Null = { claimed = 0 } })
check(#none == 0, "below tier: nothing")
local got = SkinRules.skinsFromClaimed({ Catches = { claimed = 4 }, Rift_Null = { claimed = 1 } })
local set: { [string]: boolean } = {}
for _, id in got do
	set[id] = true
end
check(set.GoldCollector == true and set.NullWalker == true, "claimed tiers give their skins")
check(#SkinRules.skinsFromClaimed("junk") == 0, "junk input: nothing")

print(`Skins: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
