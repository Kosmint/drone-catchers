--!strict
-- Unit tests for Shared/MonetizationRules (Stage 12, plan/01_ARCHITECTURE.md §4d), run with lune:
--   lune run scripts/tests/MonetizationRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Monetization = mock.require(Shared.Config.Monetization)
local Types = mock.require(Shared.Types)
local MonetizationRules = mock.require(Shared.MonetizationRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function approx(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

local function countKeys(t: { [string]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local function withPasses(passes: { [any]: any }): { passes: { [any]: any } }
	return { passes = passes }
end

----------------------------------------------------------------------------
-- No passes (empty table and default profile)
----------------------------------------------------------------------------
local empty = withPasses({})
for _, profile in { empty, Types.DEFAULT_PROFILE } do
	for _, entry in Monetization.list do
		if entry.kind == "pass" then
			check(not MonetizationRules.owns(profile, entry.key), `no passes: does not own {entry.key}`)
		end
	end
	for _, kind in { "luck", "coins", "boostSlots", "storage", "cargo", "launchCooldown", "petSlots" } do
		check(MonetizationRules.passTotal(profile, kind) == 0, `no passes: passTotal({kind}) == 0`)
	end
	check(MonetizationRules.luckMult(profile) == 1, "no passes: luckMult == 1")
	check(MonetizationRules.coinMult(profile) == 1, "no passes: coinMult == 1")
	check(MonetizationRules.launchCooldownMult(profile) == 1, "no passes: launchCooldownMult == 1")
	check(countKeys(MonetizationRules.cosmetics(profile)) == 0, "no passes: cosmetics empty")
end

----------------------------------------------------------------------------
-- Single pass each
----------------------------------------------------------------------------
do
	local lucky = withPasses({ LuckyDrone = 1_700_000_000 })
	check(MonetizationRules.owns(lucky, "LuckyDrone"), "owns LuckyDrone")
	check(not MonetizationRules.owns(lucky, "SuperLuckyDrone"), "does not own SuperLuckyDrone")
	check(approx(MonetizationRules.passTotal(lucky, "luck"), 0.5), "LuckyDrone luck total 0.5")
	check(approx(MonetizationRules.luckMult(lucky), 1.5), "LuckyDrone luckMult 1.5")
	check(MonetizationRules.coinMult(lucky) == 1, "LuckyDrone coinMult 1")
	check(MonetizationRules.launchCooldownMult(lucky) == 1, "LuckyDrone launchCooldownMult 1")
	check(countKeys(MonetizationRules.cosmetics(lucky)) == 0, "LuckyDrone cosmetics empty")

	-- timestamp 0 is still a finite number
	local zeroTime = withPasses({ SuperLuckyDrone = 0 })
	check(MonetizationRules.owns(zeroTime, "SuperLuckyDrone"), "timestamp 0 counts as owned")
	check(approx(MonetizationRules.luckMult(zeroTime), 2.0), "SuperLuckyDrone luckMult 2.0")

	local doubleCoins = withPasses({ DoubleCoins = 100 })
	check(MonetizationRules.owns(doubleCoins, "DoubleCoins"), "owns DoubleCoins")
	check(approx(MonetizationRules.passTotal(doubleCoins, "coins"), 1.0), "DoubleCoins coins total 1.0")
	check(approx(MonetizationRules.coinMult(doubleCoins), 2.0), "DoubleCoins coinMult 2.0")

	local vip = withPasses({ VIP = 200 })
	check(MonetizationRules.owns(vip, "VIP"), "owns VIP")
	check(approx(MonetizationRules.passTotal(vip, "coins"), 0.1), "VIP coins total 0.1")
	check(approx(MonetizationRules.coinMult(vip), 1.1), "VIP coinMult 1.1")
	local vipCos = MonetizationRules.cosmetics(vip)
	check(vipCos.VipTag == true and vipCos.VipTrail == true, "VIP cosmetics: VipTag and VipTrail")
	check(vipCos.VipDecor == true and countKeys(vipCos) == 3, "VIP cosmetics: VipDecor and count 3")

	local petTrail = withPasses({ PetTrail = 300 })
	check(MonetizationRules.owns(petTrail, "PetTrail"), "owns PetTrail")
	local trailCos = MonetizationRules.cosmetics(petTrail)
	check(trailCos.PetTrail == true and countKeys(trailCos) == 1, "PetTrail cosmetic only")

	local fastLaunch = withPasses({ FastLaunch = 400 })
	check(MonetizationRules.owns(fastLaunch, "FastLaunch"), "owns FastLaunch")
	check(approx(MonetizationRules.passTotal(fastLaunch, "launchCooldown"), 0.5), "FastLaunch total 0.5")
	check(approx(MonetizationRules.launchCooldownMult(fastLaunch), 0.5), "FastLaunch launchCooldownMult 0.5")

	check(MonetizationRules.passTotal(withPasses({ ExtraBoostSlots = 1 }), "boostSlots") == 3, "ExtraBoostSlots +3")
	check(MonetizationRules.passTotal(withPasses({ BiggerStorage = 1 }), "storage") == 100, "BiggerStorage +100")
	check(MonetizationRules.passTotal(withPasses({ BiggerCargo = 1 }), "cargo") == 3, "BiggerCargo +3")
	check(MonetizationRules.passTotal(withPasses({ PetSlot = 1 }), "petSlots") == 1, "PetSlot +1")

	check(not MonetizationRules.owns(withPasses({ AutoCollect = 1 }), "AutoCollect"), "AutoCollect no longer exists")
end

----------------------------------------------------------------------------
-- Stacking passes together
----------------------------------------------------------------------------
do
	local bothLuck = withPasses({ LuckyDrone = 10, SuperLuckyDrone = 20 })
	check(approx(MonetizationRules.passTotal(bothLuck, "luck"), 1.5), "Lucky + Super Lucky total 1.5")
	check(approx(MonetizationRules.luckMult(bothLuck), 2.5), "Lucky + Super Lucky luckMult 2.5")

	local bothCoins = withPasses({ DoubleCoins = 10, VIP = 20 })
	check(approx(MonetizationRules.passTotal(bothCoins, "coins"), 1.1), "2x Coins + VIP total 1.1")
	check(approx(MonetizationRules.coinMult(bothCoins), 2.1), "2x Coins + VIP coinMult 2.1")

	local allCos = MonetizationRules.cosmetics(withPasses({ VIP = 10, PetTrail = 20 }))
	check(allCos.VipTag == true and allCos.VipTrail == true, "VIP + PetTrail: VipTag and VipTrail")
	check(allCos.VipDecor == true and allCos.PetTrail == true, "VIP + PetTrail: VipDecor and PetTrail")
	check(countKeys(allCos) == 4, "VIP + PetTrail gives all 4 cosmetics")
end

----------------------------------------------------------------------------
-- Unknown keys, product keys and non-number values ignored
----------------------------------------------------------------------------
do
	local dirty = withPasses({
		UnknownPass = 123,
		InstantRecharge = 456, -- product with amount = 1, must never count as a pass
		ServerLuck = 789,
		CoinPackSmall = 999,
		LuckyDrone = true,
		SuperLuckyDrone = "1700000000",
		DoubleCoins = {},
		VIP = 0 / 0,
		FastLaunch = math.huge,
		BiggerStorage = -math.huge,
	})
	check(not MonetizationRules.owns(dirty, "UnknownPass"), "unknown pass key is not owned")
	check(not MonetizationRules.owns(dirty, "InstantRecharge"), "product key is not a pass")
	check(not MonetizationRules.owns(dirty, "ServerLuck"), "ServerLuck product is not a pass")
	check(not MonetizationRules.owns(dirty, "LuckyDrone"), "boolean pass value ignored")
	check(not MonetizationRules.owns(dirty, "SuperLuckyDrone"), "string pass value ignored")
	check(not MonetizationRules.owns(dirty, "DoubleCoins"), "table pass value ignored")
	check(not MonetizationRules.owns(dirty, "VIP"), "NaN pass value ignored")
	check(not MonetizationRules.owns(dirty, "FastLaunch"), "+inf pass value ignored")
	check(not MonetizationRules.owns(dirty, "BiggerStorage"), "-inf pass value ignored")
	check(MonetizationRules.passTotal(dirty, "recharge") == 0, "product entry ignored by passTotal")
	check(MonetizationRules.passTotal(dirty, "storage") == 0, "-inf ignored by passTotal")
	check(MonetizationRules.luckMult(dirty) == 1, "dirty passes: luckMult == 1")
	check(MonetizationRules.coinMult(dirty) == 1, "dirty passes: coinMult == 1")
	check(MonetizationRules.launchCooldownMult(dirty) == 1, "dirty passes: launchCooldownMult == 1")
	check(countKeys(MonetizationRules.cosmetics(dirty)) == 0, "dirty passes: cosmetics empty")

	-- valid pass alongside bad ones still counts
	local mixed = withPasses({ LuckyDrone = 50, SuperLuckyDrone = true, FakePass = 50 })
	check(approx(MonetizationRules.luckMult(mixed), 1.5), "valid pass counts while bad entries are ignored")
end

----------------------------------------------------------------------------
-- launchCooldownMult 0.25 floor (via fake config entries, Config untouched)
----------------------------------------------------------------------------
do
	local fakeEntries = {
		{ key = "FastA", kind = "pass", effects = { { kind = "launchCooldown", amount = 0.6 } } },
		{ key = "FastB", kind = "pass", effects = { { kind = "launchCooldown", amount = 0.4 } } },
		{ key = "FastC", kind = "pass", effects = { { kind = "launchCooldown", amount = 0.5 } } },
		{ key = "FastD", kind = "pass", effects = { { kind = "launchCooldown", amount = 0.75 } } },
	}
	local sumOne = withPasses({ FastA = 1, FastB = 2 })
	local sumOver = withPasses({ FastA = 1, FastB = 2, FastC = 3 })
	check(
		approx(MonetizationRules.launchCooldownMult(sumOne, fakeEntries), 0.25),
		"launchCooldownMult floor holds when sum == 1.0"
	)
	check(
		approx(MonetizationRules.launchCooldownMult(sumOver, fakeEntries), 0.25),
		"launchCooldownMult floor holds when sum == 1.5 (>= 1)"
	)
	check(
		approx(MonetizationRules.launchCooldownMult(withPasses({ FastD = 1 }), fakeEntries), 0.25),
		"launchCooldownMult exact 0.25 at sum == 0.75"
	)
	check(
		approx(MonetizationRules.launchCooldownMult(withPasses({ FastC = 1 }), fakeEntries), 0.5),
		"launchCooldownMult 0.5 below floor"
	)
	check(approx(MonetizationRules.launchCooldownMult(sumOne), 1), "default call still reads real Config/Monetization")
end

----------------------------------------------------------------------------
-- coinPackCoins for every coin pack in Config
----------------------------------------------------------------------------
do
	local packCount = 0
	local badIncomes: { any } = { 0 / 0, math.huge, -math.huge, -50, "100", {}, true }
	for _, entry in Monetization.list do
		local fx: any = nil
		for _, e in entry.effects do
			if e.kind == "coinPack" then
				fx = e
			end
		end
		if fx then
			packCount += 1
			local tag = entry.key
			check(MonetizationRules.coinPackCoins(entry, 0) == fx.minCoins, `{tag}: 0 income -> minCoins`)
			check(MonetizationRules.coinPackCoins(entry, 0.01) == fx.minCoins, `{tag}: tiny income -> minCoins`)
			check(MonetizationRules.coinPackCoins(entry, nil) == fx.minCoins, `{tag}: nil income -> minCoins`)

			local largeRate = 1_000
			local expectedLarge = math.floor(largeRate * fx.incomeSeconds)
			check(MonetizationRules.coinPackCoins(entry, largeRate) == expectedLarge, `{tag}: large income`)

			local fracRate = 10.0001
			local fracCoins = MonetizationRules.coinPackCoins(entry, fracRate)
			local expectedFrac = math.floor(math.max(fx.minCoins, fracRate * fx.incomeSeconds))
			check(fracCoins == expectedFrac, `{tag}: fractional product floored to integer`)
			check(math.floor(fracCoins) == fracCoins, `{tag}: result is an integer`)

			for _, badIncome in badIncomes do
				check(
					MonetizationRules.coinPackCoins(entry, badIncome) == fx.minCoins,
					`{tag}: junk income ({tostring(badIncome)}) -> minCoins`
				)
			end
		end
	end
	check(packCount == 3, "checked all 3 coin packs in Config")

	-- non-coinPack entries return 0
	check(MonetizationRules.coinPackCoins(Monetization.byKey.ServerLuck, 1_000) == 0, "ServerLuck is not a coin pack")
	check(MonetizationRules.coinPackCoins(Monetization.byKey.LuckyDrone, 1_000) == 0, "pass is not a coin pack")
end

----------------------------------------------------------------------------
-- serverLuckFull on both sides of the limit
----------------------------------------------------------------------------
do
	local serverLuck = Monetization.byKey.ServerLuck
	local fx = serverLuck.effects[1]
	local limit = fx.maxSeconds - fx.seconds -- 7200 - 900 = 6300
	local now = 1_700_000_000

	check(not MonetizationRules.serverLuckFull(serverLuck, 0, now), "serverLuckFull: inactive (0) -> false")
	check(not MonetizationRules.serverLuckFull(serverLuck, now, now), "serverLuckFull: expired -> false")
	check(not MonetizationRules.serverLuckFull(serverLuck, now + limit - 1, now), "serverLuckFull: 1 s below limit")
	check(
		not MonetizationRules.serverLuckFull(serverLuck, now + limit, now),
		"serverLuckFull: exact boundary (endsAt - now == maxSeconds - seconds) -> false"
	)
	check(MonetizationRules.serverLuckFull(serverLuck, now + limit + 0.01, now), "serverLuckFull: 0.01 s over limit")
	check(MonetizationRules.serverLuckFull(serverLuck, now + limit + 1, now), "serverLuckFull: 1 s over limit")
	check(MonetizationRules.serverLuckFull(serverLuck, now + fx.maxSeconds, now), "serverLuckFull: at maxSeconds")
	check(
		MonetizationRules.serverLuckFull(serverLuck, now + fx.maxSeconds + 600, now),
		"serverLuckFull: above maxSeconds"
	)

	-- non-serverLuck entry
	check(
		not MonetizationRules.serverLuckFull(Monetization.byKey.CoinPackSmall, now + fx.maxSeconds, now),
		"serverLuckFull: non-serverLuck product -> false"
	)
	check(
		not MonetizationRules.serverLuckFull(Monetization.byKey.LuckyDrone, now + fx.maxSeconds, now),
		"serverLuckFull: pass -> false"
	)

	-- junk endsAt / now (including explicit nil)
	check(not MonetizationRules.serverLuckFull(serverLuck, nil, now), "serverLuckFull: nil endsAt -> false")
	check(
		not MonetizationRules.serverLuckFull(serverLuck, now + fx.maxSeconds, nil),
		"serverLuckFull: nil now -> false"
	)
	local badTimes: { any } = { 0 / 0, math.huge, -math.huge, "9999999999", {}, false }
	for _, bad in badTimes do
		local tag = tostring(bad)
		check(not MonetizationRules.serverLuckFull(serverLuck, bad, now), `serverLuckFull: junk endsAt ({tag})`)
		check(
			not MonetizationRules.serverLuckFull(serverLuck, now + fx.maxSeconds, bad),
			`serverLuckFull: junk now ({tag})`
		)
	end
end

----------------------------------------------------------------------------
-- Junk input never errors for any function
----------------------------------------------------------------------------
do
	local function checkJunk(bad: any)
		local tag = tostring(bad)
		check(not MonetizationRules.owns(bad, "LuckyDrone"), `junk data owns ({tag})`)
		check(not MonetizationRules.owns(empty, bad), `junk key owns ({tag})`)
		check(MonetizationRules.passTotal(bad, "luck") == 0, `junk data passTotal ({tag})`)
		check(MonetizationRules.passTotal(empty, bad) == 0, `junk effectKind passTotal ({tag})`)
		check(MonetizationRules.luckMult(bad) == 1, `junk data luckMult ({tag})`)
		check(MonetizationRules.coinMult(bad) == 1, `junk data coinMult ({tag})`)
		check(MonetizationRules.launchCooldownMult(bad) == 1, `junk data launchCooldownMult ({tag})`)
		check(MonetizationRules.launchCooldownMult(empty, bad) == 1, `junk entries launchCooldownMult ({tag})`)
		check(countKeys(MonetizationRules.cosmetics(bad)) == 0, `junk data cosmetics ({tag})`)
		check(MonetizationRules.coinPackCoins(bad, 1_000) == 0, `junk entry coinPackCoins ({tag})`)
		check(not MonetizationRules.serverLuckFull(bad, 10_000, 0), `junk entry serverLuckFull ({tag})`)
	end

	checkJunk(nil)
	local junkValues: { any } = {
		false,
		true,
		42,
		0 / 0,
		math.huge,
		-math.huge,
		"not a table",
		{},
		{ passes = "not a table" },
		{ passes = 123 },
		{ passes = true },
		{ passes = 0 / 0 },
	}
	for _, bad in junkValues do
		checkJunk(bad)
	end
end

----------------------------------------------------------------------------
-- 2x Coins applies AFTER EconomyRules.capBoost: coinMult is a plain 1 + sum, it never caps
----------------------------------------------------------------------------
check(approx(MonetizationRules.coinMult(withPasses({ DoubleCoins = 1 })), 2), "2x Coins: coinMult 2 (after capBoost)")
check(approx(MonetizationRules.coinMult(withPasses({ DoubleCoins = 1, VIP = 1 })), 2.1), "2x Coins + VIP: 2.1")

----------------------------------------------------------------------------
-- rechargeOffer
----------------------------------------------------------------------------
do
	local r = Monetization.byKey.InstantRecharge
	check(MonetizationRules.rechargeOffer(r, 0, 0), "recharge: battery empty, none used -> offer")
	check(not MonetizationRules.rechargeOffer(r, 0.01, 0), "recharge: battery > 0 -> no offer")
	-- server side: only the per-run limit (the UI enforces "battery empty")
	check(MonetizationRules.rechargeAllowed(r, 0), "rechargeAllowed: none used -> ok")
	check(not MonetizationRules.rechargeAllowed(r, r.perRunMax), "rechargeAllowed: limit reached -> no")
	check(not MonetizationRules.rechargeAllowed(r, 0 / 0), "rechargeAllowed: NaN count -> no")
	check(not MonetizationRules.rechargeAllowed(r, -1), "rechargeAllowed: negative count -> no")
	check(
		not MonetizationRules.rechargeAllowed({ kind = "product", effects = {} }, 0),
		"rechargeAllowed: not a recharge product"
	)
	check(not MonetizationRules.rechargeAllowed(nil, 0), "rechargeAllowed: nil entry")
	check(not MonetizationRules.rechargeOffer(r, 1, 0), "recharge: full battery -> no offer")
	check(not MonetizationRules.rechargeOffer(r, 0, 1), "recharge: one already used -> no offer")
	check(not MonetizationRules.rechargeOffer(r, 0, 5), "recharge: more than max used -> no offer")
	check(not MonetizationRules.rechargeOffer(nil, 0, 0), "recharge: nil entry")
	check(not MonetizationRules.rechargeOffer("x", 0, 0), "recharge: string entry")
	check(not MonetizationRules.rechargeOffer(Monetization.byKey.LuckyDrone, 0, 0), "recharge: not a product")
	check(not MonetizationRules.rechargeOffer(Monetization.byKey.PotionSpeed, 0, 0), "recharge: other product")
	local noRule = { kind = "product", effects = { { kind = "recharge" } } }
	check(not MonetizationRules.rechargeOffer(noRule, 0, 0), "recharge: no rule fields")
	for _, bad in { 0 / 0, -1, 2, math.huge, -math.huge, "0", true } do
		check(not MonetizationRules.rechargeOffer(r, bad, 0), "recharge: bad battery value")
	end
	for _, bad in { 0 / 0, -1, math.huge, "0", true } do
		check(not MonetizationRules.rechargeOffer(r, 0, bad), "recharge: bad used count")
	end
	check(not MonetizationRules.rechargeOffer(r, nil, nil), "recharge: nil numbers")
end

----------------------------------------------------------------------------
-- visibleFor
----------------------------------------------------------------------------
do
	local function e(over: { [string]: any }): any
		local base: { [string]: any } = { id = 5, onSale = true, random = false }
		for k, v in over do
			base[k] = v
		end
		return base
	end
	local vis = MonetizationRules.visibleFor
	check(vis(e({}), false), "visible: plain entry")
	check(vis(e({}), true), "visible: plain entry, restricted account")
	check(vis(e({}), nil), "visible: plain entry, unknown policy")
	check(not vis(e({ onSale = false }), false), "hidden: not on sale")
	check(not vis(e({ id = 0 }), false), "hidden: id 0")
	check(vis(e({ id = 0 }), false, true), "visible: id 0 with studioLayout")
	check(not vis(e({ id = 0, onSale = false }), false, true), "hidden: studioLayout does not show off-sale")
	check(not vis(e({ id = 0, hideWhenRestricted = true }), nil, true), "hidden: studioLayout keeps the policy")
	check(vis(e({ hideWhenRestricted = true }), false), "visible: luck item, not restricted")
	check(not vis(e({ hideWhenRestricted = true }), true), "hidden: luck item, restricted")
	check(not vis(e({ hideWhenRestricted = true }), nil), "hidden: luck item, unknown (fail closed)")
	check(vis(e({ random = true }), false), "visible: random item, not restricted")
	check(not vis(e({ random = true }), true), "hidden: random item, restricted")
	check(not vis(e({ random = true }), nil), "hidden: random item, unknown (fail closed)")
	check(not vis(nil, false), "hidden: nil entry")
	check(not vis("x", false), "hidden: string entry")
	check(not vis(e({ id = 0 / 0 }), false, true), "hidden: NaN id")
	local luck = Monetization.byKey.LuckyDrone
	check(not vis(luck, true, true), "real Lucky Drone hidden when restricted")
	check(vis(luck, false, true), "real Lucky Drone shown when allowed (studioLayout)")
end

----------------------------------------------------------------------------
-- serverLuckMult / extendServerLuck / pruneJournal (#639)
----------------------------------------------------------------------------
do
	check(MonetizationRules.serverLuckMult(2, 200, 100) == 2, "serverLuckMult: active")
	check(MonetizationRules.serverLuckMult(2, 100, 100) == 1, "serverLuckMult: ended")
	check(MonetizationRules.serverLuckMult(nil, 200, 100) == 1, "serverLuckMult: nil mult")
	check(MonetizationRules.serverLuckMult(0.5, 200, 100) == 1, "serverLuckMult: below 1 ignored")
	check(MonetizationRules.serverLuckMult(0 / 0, 200, 100) == 1, "serverLuckMult: NaN")
	check(MonetizationRules.serverLuckMult(2, "x", 100) == 1, "serverLuckMult: junk endsAt")

	local entry: any = {
		kind = "product",
		effects = { { kind = "serverLuck", mult = 2, seconds = 900, maxSeconds = 7200 } },
	}
	local ends, clamped = MonetizationRules.extendServerLuck(entry, 0, 1000)
	check(ends == 1900 and not clamped, "extend: fresh starts from now")
	ends, clamped = MonetizationRules.extendServerLuck(entry, 1500, 1000)
	check(ends == 2400 and not clamped, "extend: adds to the time left")
	ends, clamped = MonetizationRules.extendServerLuck(entry, 1000 + 7000, 1000)
	check(ends == 1000 + 7200 and clamped, "extend: clamped at maxSeconds ahead")
	ends, clamped = MonetizationRules.extendServerLuck({ kind = "product", effects = {} }, 5, 1000)
	check(ends == 5 and not clamped, "extend: no serverLuck effect changes nothing")
	ends = MonetizationRules.extendServerLuck(entry, 0, nil)
	check(ends == 0, "extend: bad now changes nothing")

	local day = 86400
	local now = 1_000_000_000
	local j: { [string]: number } = {}
	for i = 1, 5 do
		j["old" .. i] = now - 100 * day - i -- 100 days old
	end
	for i = 1, 3 do
		j["new" .. i] = now - day
	end
	check(MonetizationRules.pruneJournal(j, now, 90, 200) == 0, "prune: nothing while at or below keepMin")
	check(MonetizationRules.pruneJournal(j, now, 90, 4) == 4, "prune: stops at keepMin")
	local left = 0
	for _ in j do
		left += 1
	end
	check(left == 4, "prune: keepMin entries remain")
	check(j.new1 ~= nil and j.new2 ~= nil and j.new3 ~= nil, "prune: recent entries are kept")
	check(j.old1 ~= nil, "prune: the newest old entry is the one kept")
	local j2: { [string]: any } = { a = now - 100 * day, b = "junk", c = now }
	check(MonetizationRules.pruneJournal(j2, now, 90, 1) == 2, "prune: junk counts as oldest")
	check(j2.c ~= nil, "prune: recent kept next to junk")
	check(MonetizationRules.pruneJournal(nil, now, 90, 1) == 0, "prune: nil journal")
end

do
	-- cosmeticsFromAttrs (#737): what other clients see from Player attributes
	local vip = MonetizationRules.cosmeticsFromAttrs({ Pass_VIP = true })
	check(vip.VipTag == true and vip.VipTrail == true and vip.VipDecor == true, "attrs: VIP shows tag, trail, decor")
	check(vip.PetTrail == nil, "attrs: VIP has no pet trail")
	check(countKeys(MonetizationRules.cosmeticsFromAttrs({})) == 0, "attrs: none owned")
	check(countKeys(MonetizationRules.cosmeticsFromAttrs({ Pass_VIP = "yes" })) == 0, "attrs: only true counts")
	check(countKeys(MonetizationRules.cosmeticsFromAttrs(nil)) == 0, "attrs: nil")
	check(MonetizationRules.cosmeticsFromAttrs({ Pass_PetTrail = true }).PetTrail == true, "attrs: pet trail")
end

print(`MonetizationRules: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
