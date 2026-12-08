--!strict
-- Unit tests for Shared/ShopCopy (Stage 12 #625), run with lune:
--   lune run scripts/tests/ShopCopy.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Balance = mock.require(Shared.Config.Balance)
local Monetization = mock.require(Shared.Config.Monetization)
local Modifiers = mock.require(Shared.Config.Modifiers)
local Potions = mock.require(Shared.Config.Potions)
local Rifts = mock.require(Shared.Config.Rifts)
local BoostRules = mock.require(Shared.BoostRules)
local MonetizationRules = mock.require(Shared.MonetizationRules)
local RiftOddsView = mock.require(Shared.RiftOddsView)
local RiftRules = mock.require(Shared.RiftRules)
local ShopCopy = mock.require(Shared.ShopCopy)
local NumberFormat = mock.require(Shared.Util.NumberFormat)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function hasKey(list: { any }, key: string): boolean
	for _, entry in list do
		if entry.key == key then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------
-- Tabs & filtering (onSale, id=0, restricted, Instant Recharge excluded)
----------------------------------------------------------------------------
do
	check(#ShopCopy.TABS == 4, "four shop tabs")
	check(ShopCopy.TABS[1].id == "passes" and ShopCopy.TABS[1].label == "Passes", "tab 1 Passes")
	check(ShopCopy.TABS[2].id == "pets" and ShopCopy.TABS[2].label == "Pets", "tab 2 Pets (between Passes and Potions)")
	check(ShopCopy.TABS[3].id == "potions" and ShopCopy.TABS[3].label == "Potions & Luck", "tab 3 Potions & Luck")
	check(ShopCopy.TABS[4].id == "coins" and ShopCopy.TABS[4].label == "Coins", "tab 4 Coins")

	-- Tab labels: unrestricted vs restricted (nil fails closed like MonetizationRules.visibleFor)
	check(ShopCopy.tabLabel("passes", false) == "Passes", "unrestricted passes tab label")
	check(ShopCopy.tabLabel("pets", false) == "Pets", "unrestricted pets tab label")
	check(ShopCopy.tabLabel("potions", false) == "Potions & Luck", "unrestricted potions tab label")
	check(ShopCopy.tabLabel("coins", false) == "Coins", "unrestricted coins tab label")

	check(ShopCopy.tabLabel("potions", true) == "Potions", "restricted=true: potions tab reads Potions")
	check(ShopCopy.tabLabel("passes", true) == "Passes", "restricted=true: passes tab unchanged")
	check(ShopCopy.tabLabel("pets", true) == "Pets", "restricted=true: pets tab unchanged")
	check(ShopCopy.tabLabel("coins", true) == "Coins", "restricted=true: coins tab unchanged")

	check(ShopCopy.tabLabel("potions", nil) == "Potions", "restricted=nil: potions tab reads Potions")
	check(ShopCopy.tabLabel("passes", nil) == "Passes", "restricted=nil: passes tab unchanged")
	check(ShopCopy.tabLabel("pets", nil) == "Pets", "restricted=nil: pets tab unchanged")
	check(ShopCopy.tabLabel("coins", nil) == "Coins", "restricted=nil: coins tab unchanged")

	-- Instant Recharge must NEVER appear in any shop tab, even if onSale becomes true (#650)
	local instantRecharge = table.clone(Monetization.byKey.InstantRecharge)
	instantRecharge.onSale = true
	check(ShopCopy.tabOf(instantRecharge) == nil, "InstantRecharge has no shop tab even when onSale=true")
	for _, tab in ShopCopy.TABS do
		local list = ShopCopy.visibleEntries(tab.id, false, { instantRecharge })
		check(#list == 0, `InstantRecharge excluded from {tab.id}`)
	end

	-- Unrestricted view (paidRandomRestricted = false)
	local passes = ShopCopy.visibleEntries("passes", false)
	local potions = ShopCopy.visibleEntries("potions", false)
	local coins = ShopCopy.visibleEntries("coins", false)

	check(hasKey(passes, "LuckyDrone"), "unrestricted passes shows LuckyDrone")
	check(hasKey(passes, "SuperLuckyDrone"), "unrestricted passes shows SuperLuckyDrone")
	check(hasKey(passes, "DoubleCoins"), "unrestricted passes shows DoubleCoins")
	check(hasKey(passes, "VIP"), "unrestricted passes shows VIP")
	check(hasKey(passes, "PetSlot"), "unrestricted passes shows PetSlot")
	check(hasKey(passes, "PetTrail"), "unrestricted passes shows PetTrail")
	check(#passes == 10, "all 10 on-sale passes visible when unrestricted")

	check(hasKey(potions, "PotionLuck1"), "unrestricted potions shows PotionLuck1")
	check(hasKey(potions, "PotionLuck2"), "unrestricted potions shows PotionLuck2")
	check(hasKey(potions, "PotionModifier"), "unrestricted potions shows PotionModifier")
	check(hasKey(potions, "PotionSpeed"), "unrestricted potions shows PotionSpeed")
	check(hasKey(potions, "ServerLuck"), "unrestricted potions shows ServerLuck")
	check(hasKey(potions, "PotionEvolution"), "unrestricted potions shows PotionEvolution")
	check(hasKey(potions, "PotionResearch"), "unrestricted potions shows PotionResearch")
	check(#potions == 7, "7 on-sale potions & luck items visible when unrestricted")

	check(hasKey(coins, "CoinPackSmall"), "coins shows CoinPackSmall")
	check(hasKey(coins, "CoinPackMedium"), "coins shows CoinPackMedium")
	check(hasKey(coins, "CoinPackLarge"), "coins shows CoinPackLarge")
	check(#coins == 3, "all 3 coin packs visible")

	-- Restricted view (true and nil both fail closed)
	for _, flag: boolean? in { true, nil } do
		local label = if flag == true then "restricted=true" else "restricted=nil"
		local rPasses = ShopCopy.visibleEntries("passes", flag)
		local rPotions = ShopCopy.visibleEntries("potions", flag)
		local rCoins = ShopCopy.visibleEntries("coins", flag)
		local rPets = ShopCopy.visibleEntries("pets", flag)
		check(not hasKey(rPets, "Pet2"), `{label}: Comet (+5% luck pet) hidden`)
		check(hasKey(rPets, "Pet1") and hasKey(rPets, "Pet3"), `{label}: Nimbus and Luna still visible`)

		check(not hasKey(rPasses, "LuckyDrone"), `{label}: LuckyDrone hidden`)
		check(not hasKey(rPasses, "SuperLuckyDrone"), `{label}: SuperLuckyDrone hidden`)
		check(hasKey(rPasses, "DoubleCoins"), `{label}: DoubleCoins still visible`)
		check(#rPasses == 8, `{label}: 8 non-luck passes visible`)

		check(not hasKey(rPotions, "PotionLuck1"), `{label}: PotionLuck1 hidden`)
		check(not hasKey(rPotions, "PotionLuck2"), `{label}: PotionLuck2 hidden`)
		check(not hasKey(rPotions, "ServerLuck"), `{label}: ServerLuck hidden`)
		check(not hasKey(rPotions, "PotionModifier"), `{label}: PotionModifier hidden (changes odds)`)
		check(hasKey(rPotions, "PotionSpeed"), `{label}: PotionSpeed still visible`)
		check(hasKey(rPotions, "PotionEvolution"), `{label}: PotionEvolution still visible`)
		check(hasKey(rPotions, "PotionResearch"), `{label}: PotionResearch still visible`)
		check(#rPotions == 3, `{label}: only Speed, Evolution and Research potions visible`)
		for _, e in Monetization.list do
			check(
				not (e.showsOdds == true and MonetizationRules.visibleFor(e, flag)),
				`{label}: {e.key} shows odds, so hidden`
			)
		end

		check(#rCoins == 3, `{label}: coin packs still visible`)
	end

	-- id = 0 and onSale = false hidden even when unrestricted
	local fakeZeroId = table.clone(Monetization.byKey.DoubleCoins)
	fakeZeroId.id = 0
	local fakeOffSale = table.clone(Monetization.byKey.VIP)
	fakeOffSale.onSale = false
	check(#ShopCopy.visibleEntries("passes", false, { fakeZeroId, fakeOffSale }) == 0, "id=0 and onSale=false hidden")
end

----------------------------------------------------------------------------
-- Prices
----------------------------------------------------------------------------
do
	check(ShopCopy.priceText(149, 99) == "R$ 149", "live price wins over fallback")
	check(ShopCopy.priceText(1250, 99) == "R$ 1,250", "live price gets commas")
	check(ShopCopy.priceText(nil, 249) == "R$ 249", "nil live price falls back to proposal")
	check(ShopCopy.priceText(0 / 0, 199) == "R$ 199", "NaN live price falls back to proposal")
	check(ShopCopy.priceText(-5, 99) == "R$ 99", "negative live price falls back to proposal")
	check(ShopCopy.priceText(nil, nil) == "---", "missing both prices -> ---")
end

----------------------------------------------------------------------------
-- Descriptions & Coin Pack scaling
----------------------------------------------------------------------------
do
	local function formatPct(frac: number): string
		local text = ("%.1f"):format(frac * 100):gsub("%.0$", "")
		return text .. "%"
	end

	local function formatMult(m: number): string
		return "x" .. (("%.2f"):format(m):gsub("0+$", ""):gsub("%.$", ""))
	end

	local function hasEffectKind(entry: any, kind: string): boolean
		for _, fx in entry.effects do
			if fx.kind == kind then
				return true
			end
		end
		return false
	end

	local function checkContains(desc: string, want: string, key: string)
		check(string.find(desc, want, 1, true) ~= nil, `{key} desc includes "{want}" (got "{desc}")`)
	end

	-- Every on-sale shop entry must have a non-empty description whose numbers match Configs
	for _, entry in Monetization.list do
		if ShopCopy.tabOf(entry) ~= nil and entry.onSale then
			local desc = ShopCopy.description(entry)
			check(type(desc) == "string" and #desc > 0, `description non-empty for {entry.key}`)

			for _, fx in entry.effects do
				if fx.kind == "luck" then
					checkContains(desc, `+{formatPct(fx.amount)} luck`, entry.key)
				elseif fx.kind == "coins" then
					local want = if hasEffectKind(entry, "cosmetic")
						then `+{formatPct(fx.amount)} coins`
						else `{formatMult(1 + fx.amount)} coins`
					checkContains(desc, want, entry.key)
				elseif fx.kind == "boostSlots" or fx.kind == "cargo" then
					checkContains(desc, `+{fx.amount}`, entry.key)
				elseif fx.kind == "petSlots" then
					checkContains(desc, `bring {fx.amount} more`, entry.key)
				elseif fx.kind == "storage" then
					checkContains(desc, `+{NumberFormat.commas(fx.amount)}`, entry.key)
				elseif fx.kind == "launchCooldown" then
					checkContains(desc, formatPct(fx.amount), entry.key)
				elseif fx.kind == "potion" then
					local def = Potions.byId[fx.id]
					check(def ~= nil, `{entry.key} potion {tostring(fx.id)} exists`)
					if def then
						checkContains(desc, def.name, entry.key)
						checkContains(desc, tostring(fx.count), entry.key)
						local statWant = if def.once == true
							then "Halve"
							elseif def.stat == "modifierChance" or def.stat == "coin" then formatMult(def.mult)
							else `+{formatPct(def.mult - 1)}`
						checkContains(desc, statWant, entry.key)
						if def.seconds then
							checkContains(desc, `{math.floor(def.seconds / 60)} min`, entry.key)
						end
					end
				elseif fx.kind == "serverLuck" then
					checkContains(desc, `{formatMult(fx.mult)} luck`, entry.key)
					checkContains(desc, `{math.floor(fx.seconds / 60)} min`, entry.key)
					checkContains(desc, `up to {math.floor(fx.maxSeconds / 3600)}h`, entry.key)
				elseif fx.kind == "coinPack" then
					local h = math.floor(fx.incomeSeconds / 3600)
					local hourWant = if h == 1 then "1 hour" else `{h} hours`
					checkContains(desc, hourWant, entry.key)
					checkContains(desc, `min {NumberFormat.short(fx.minCoins)}`, entry.key)
				end
			end
		end
	end

	-- Exact copy regression checks for current Config values
	local EXPECTED_COPY: { [string]: string } = {
		LuckyDrone = "One-time pass: +50% luck on every flight.",
		SuperLuckyDrone = "One-time pass: +100% luck on every flight.",
		DoubleCoins = "One-time pass: x2 coins from habitat income and creature sales.",
		VIP = "One-time pass: VIP tag, base trail, plot decor, and +10% coins.",
		ExtraBoostSlots = "One-time pass: +3 Galaxy Aquarium boost slots.",
		BiggerStorage = "One-time pass: +100 creature storage space.",
		FastLaunch = "One-time pass: launch cooldown cut by 50%.",
		BiggerCargo = "One-time pass: +3 cargo slots on every flight.",
		PetSlot = "One-time pass: bring 1 more buddy along.",
		PetTrail = "One-time pass: a sparkle trail behind your buddies.",
		PotionLuck1 = "Adds 1 Luck Potion I (+100% luck for 60 min) to your potions.",
		PotionLuck2 = "Adds 1 Luck Potion II (+1000% luck for 10 min) to your potions.",
		PotionModifier = "Adds 1 Modifier Potion (x2 modifier chance for 30 min) to your potions.",
		PotionSpeed = "Adds 1 Speed Potion (+30% drone speed for 30 min) to your potions.",
		ServerLuck = "x2 luck for everyone in this server for 15 min (stacks up to 2h, ends when this server closes).",
	}
	for key, want in EXPECTED_COPY do
		local got = ShopCopy.description(Monetization.byKey[key])
		check(got == want, `{key} exact description: got "{got}"`)
	end

	-- Dynamic derivation checks: changing Config numbers changes descriptions automatically
	local function cloneWithEffects(key: string, effects: { any }): any
		local copy = table.clone(Monetization.byKey[key])
		copy.effects = effects
		return copy
	end

	local function checkDesc(entry: any, want: string, label: string, ctx: any)
		local got = ShopCopy.description(entry, ctx)
		check(got == want, `{label}: got "{got}"`)
	end

	checkDesc(
		cloneWithEffects("LuckyDrone", { { kind = "luck", amount = 0.75 } }),
		"One-time pass: +75% luck on every flight.",
		"LuckyDrone derives +75% from effects.amount",
		nil
	)
	checkDesc(
		cloneWithEffects("DoubleCoins", { { kind = "coins", amount = 2.0 } }),
		"One-time pass: x3 coins from habitat income and creature sales.",
		"DoubleCoins derives x3 from effects.amount",
		nil
	)
	checkDesc(
		cloneWithEffects("VIP", {
			{ kind = "coins", amount = 0.25 },
			{ kind = "cosmetic", id = "VipTag" },
			{ kind = "cosmetic", id = "VipTrail" },
			{ kind = "cosmetic", id = "VipDecor" },
		}),
		"One-time pass: VIP tag, base trail, plot decor, and +25% coins.",
		"VIP derives +25% coins from effects.amount",
		nil
	)
	checkDesc(
		cloneWithEffects("ExtraBoostSlots", { { kind = "boostSlots", amount = 1 } }),
		"One-time pass: +1 Galaxy Aquarium boost slot.",
		"ExtraBoostSlots derives count + singular grammar",
		nil
	)
	checkDesc(
		cloneWithEffects("BiggerStorage", { { kind = "storage", amount = 1500 } }),
		"One-time pass: +1,500 creature storage space.",
		"BiggerStorage derives count with commas",
		nil
	)
	checkDesc(
		cloneWithEffects("FastLaunch", { { kind = "launchCooldown", amount = 0.25 } }),
		"One-time pass: launch cooldown cut by 25%.",
		"FastLaunch derives 25% from effects.amount",
		nil
	)
	checkDesc(
		cloneWithEffects("BiggerCargo", { { kind = "cargo", amount = 1 } }),
		"One-time pass: +1 cargo slot on every flight.",
		"BiggerCargo derives count + singular grammar",
		nil
	)
	checkDesc(
		cloneWithEffects("PetSlot", { { kind = "petSlots", amount = 2 } }),
		"One-time pass: bring 2 more buddies along.",
		"PetSlot derives count + plural grammar",
		nil
	)
	checkDesc(
		cloneWithEffects("PotionLuck1", { { kind = "potion", id = "Luck1", count = 3 } }),
		"Adds 3x Luck Potion I (+100% luck for 60 min) to your potions.",
		"Potion product derives multi-count from effects.count",
		nil
	)
	checkDesc(
		cloneWithEffects("PotionSpeed", { { kind = "potion", id = "Battery", count = 1 } }),
		"Adds 1 Battery Potion (+50% battery for 5 runs) to your potions.",
		"Run-based potion derives mult and runs from Config/Potions",
		nil
	)
	checkDesc(
		cloneWithEffects("PotionSpeed", { { kind = "potion", id = "Magnet", count = 1 } }),
		"Adds 1 Magnet Potion (+40% beam range for 20 min) to your potions.",
		"Magnet potion derives mult and duration from Config/Potions",
		nil
	)
	checkDesc(
		cloneWithEffects("PotionSpeed", { { kind = "potion", id = "Coin", count = 1 } }),
		"Adds 1 Coin Potion (x2 coins for 30 min) to your potions.",
		"Coin potion derives multiplier and duration from Config/Potions",
		nil
	)
	checkDesc(
		cloneWithEffects("ServerLuck", {
			{ kind = "serverLuck", mult = 3, seconds = 20 * 60, maxSeconds = 3 * 3600 },
		}),
		"x3 luck for everyone in this server for 20 min (stacks up to 3h, ends when this server closes).",
		"ServerLuck derives mult, seconds, and maxSeconds from effects",
		nil
	)

	-- Dynamic Potion config change test using a temporary synthetic potion def
	Potions.byId.__TestDynamic = {
		id = "__TestDynamic",
		name = "Test Luck Potion",
		stat = "luck",
		mult = 3.5,
		seconds = 45 * 60,
		available = true,
		color = Potions.byId.Luck1.color,
		blurb = "test",
	}
	local dynEntry = cloneWithEffects("PotionLuck1", { { kind = "potion", id = "__TestDynamic", count = 1 } })
	local dynPotionDesc = ShopCopy.description(dynEntry)
	Potions.byId.__TestDynamic = nil
	check(
		dynPotionDesc == "Adds 1 Test Luck Potion (+250% luck for 45 min) to your potions.",
		`Potion description derives mult & duration dynamically from Config/Potions (got "{dynPotionDesc}")`
	)

	local serverLuckDesc = ShopCopy.description(Monetization.byKey.ServerLuck)
	local hasThisServer = string.find(string.lower(serverLuckDesc), "this server", 1, true) ~= nil
	check(hasThisServer, "Server Luck mentions 'this server'")

	local smallMin = ShopCopy.description(Monetization.byKey.CoinPackSmall, { baseIncomePerSec = 0 })
	check(string.find(smallMin, "1K coins", 1, true) ~= nil, "CoinPackSmall shows min 1K coins at 0 income")

	local smallScaled = ShopCopy.description(Monetization.byKey.CoinPackSmall, { baseIncomePerSec = 10 })
	local expected = MonetizationRules.coinPackCoins(Monetization.byKey.CoinPackSmall, 10)
	check(expected == 36000, "sanity: 10/s * 3600 = 36000")
	check(string.find(smallScaled, "36K coins", 1, true) ~= nil, "CoinPackSmall scales with baseIncomePerSec")

	local customPackEntry =
		cloneWithEffects("CoinPackSmall", { { kind = "coinPack", incomeSeconds = 5 * 3600, minCoins = 5000 } })
	checkDesc(
		customPackEntry,
		"Gives 5K coins now (5 hours of your base income, min 5K).",
		"CoinPack derives hours and minCoins from effects",
		{ baseIncomePerSec = 0 }
	)
end

----------------------------------------------------------------------------
-- Odds lines (BoostRules + RiftRules)
----------------------------------------------------------------------------
do
	local anomalyOdds = Rifts.list[1].odds

	-- LuckyDrone at base luck 1 -> 1.5
	local ldLine = ShopCopy.oddsLine(Monetization.byKey.LuckyDrone)
	local baseText = RiftOddsView.oneIn(RiftRules.effectiveOdds(anomalyOdds, 1, Rifts.MIN_ODDS))
	local ldLuck = BoostRules.luck(0, {}, 1, 1.5)
	local ldBoosted = RiftOddsView.oneIn(RiftRules.effectiveOdds(anomalyOdds, ldLuck, Rifts.MIN_ODDS))
	check(ldLine ~= nil, "LuckyDrone has an odds line")
	if ldLine then
		check(string.find(ldLine, baseText, 1, true) ~= nil, "LuckyDrone shows base odds")
		check(string.find(ldLine, ldBoosted, 1, true) ~= nil, "LuckyDrone shows boosted odds")
		check(string.find(ldLine, "x1 -> x1.5", 1, true) ~= nil, "LuckyDrone shows x1 -> x1.5")
	end

	-- SuperLuckyDrone when already owning LuckyDrone (additive pass luck: 1.5 -> 2.5)
	local sldBase, sldBoost = ShopCopy.luckPreview(Monetization.byKey.SuperLuckyDrone, {
		passLuckTotal = 0.5,
		ownsPass = false,
	})
	check(sldBase == 1.5 and sldBoost == 2.5, "SuperLuckyDrone stacks additively with LuckyDrone (1.5 -> 2.5)")

	-- Owned pass still compares without-this-pass vs with-this-pass
	local ownBase, ownBoost = ShopCopy.luckPreview(Monetization.byKey.LuckyDrone, {
		passLuckTotal = 0.5,
		ownsPass = true,
	})
	check(ownBase == 1 and ownBoost == 1.5, "owned LuckyDrone still shows without -> with (1 -> 1.5)")

	-- Luck Potion II (1 -> 11)
	local lp2Line = ShopCopy.oddsLine(Monetization.byKey.PotionLuck2)
	local lp2Boosted = RiftOddsView.oneIn(RiftRules.effectiveOdds(anomalyOdds, 11, Rifts.MIN_ODDS))
	local lp2HasOdds = lp2Line ~= nil and string.find(lp2Line :: string, lp2Boosted, 1, true) ~= nil
	check(lp2HasOdds, "PotionLuck2 shows 1 in 45")

	-- Luck cap respected (Balance.luck.cap = 50)
	local capBase, capBoost = ShopCopy.luckPreview(Monetization.byKey.PotionLuck2, {
		passLuckTotal = 1.5,
		serverLuckMult = 2,
		reactorLevel = 20, -- (1 + 1) * 2.5 * 2 = 10 -> * 11 capped at 50
	})
	check(capBase == 10 and capBoost == Balance.luck.cap, "luckPreview respects Balance.luck.cap")
	local capLine = ShopCopy.oddsLine(Monetization.byKey.PotionLuck2, {
		passLuckTotal = 1.5,
		serverLuckMult = 2,
		reactorLevel = 20,
	})
	local capNoted = capLine ~= nil and string.find(capLine :: string, "luck cap", 1, true) ~= nil
	check(capNoted, "capped luck line notes luck cap")

	-- Modifier Potion uses BoostRules.modifierChance
	local modLine = ShopCopy.oddsLine(Monetization.byKey.PotionModifier, { infuserLevel = 0 })
	check(modLine == "Modifier odds: 4% -> 8% per catch", `PotionModifier odds at infuser 0: got {tostring(modLine)}`)
	local modHigh = ShopCopy.oddsLine(Monetization.byKey.PotionModifier, { infuserLevel = 100 })
	local maxPct = tostring(math.floor(Modifiers.MAX_CHANCE * 100)) .. "%"
	check(
		modHigh ~= nil and string.find(modHigh :: string, maxPct, 1, true) ~= nil,
		"PotionModifier respects Modifiers.MAX_CHANCE"
	)

	-- Server Luck has an odds line
	local slLine = ShopCopy.oddsLine(Monetization.byKey.ServerLuck)
	local slHasOdds = slLine ~= nil and string.find(slLine :: string, "1 in 500 -> 1 in 250", 1, true) ~= nil
	check(slHasOdds, "ServerLuck odds line")

	-- Non-showsOdds items return nil
	check(ShopCopy.oddsLine(Monetization.byKey.DoubleCoins) == nil, "DoubleCoins has no odds line")
	check(ShopCopy.oddsLine(Monetization.byKey.PotionSpeed) == nil, "PotionSpeed has no odds line")
	check(ShopCopy.oddsLine(Monetization.byKey.CoinPackSmall) == nil, "CoinPackSmall has no odds line")
end

----------------------------------------------------------------------------
-- Server Luck status
----------------------------------------------------------------------------
do
	local sl = Monetization.byKey.ServerLuck
	local now = 1_700_000_000

	local idle = ShopCopy.serverLuckStatus(sl, 0, now, 1)
	check(not idle.full and not idle.active and idle.reason == nil and idle.statusLine == nil, "Server Luck idle")

	local active = ShopCopy.serverLuckStatus(sl, now + 900, now, 2)
	check(not active.full and active.active and active.reason == nil, "Server Luck active (15m) not full")
	local activeHasMult = active.statusLine ~= nil
		and string.find(active.statusLine :: string, "x2 luck", 1, true) ~= nil
	check(activeHasMult, "active line shows x2 luck")

	-- maxSeconds = 7200, seconds = 900 -> full when remaining > 6300
	local full = ShopCopy.serverLuckStatus(sl, now + 6400, now, 2)
	check(full.full and full.active, "Server Luck full above ceiling")
	local fullHasReason = full.reason ~= nil
		and string.find(full.reason :: string, "Server Luck is full", 1, true) ~= nil
	check(fullHasReason, "full reason says Server Luck is full")
end

----------------------------------------------------------------------------
-- Honest, kid-friendly copy: no pressure words anywhere
----------------------------------------------------------------------------
do
	local BANNED = {
		"only today",
		"last chance",
		"limited time",
		"hurry",
		"act now",
		"don't miss",
		"dont miss",
		"buy now",
		"expires soon",
		"going fast",
		"best deal",
		"flash sale",
	}
	local samples: { string } = { ShopCopy.FOOTER_NOTE }
	for _, tab in ShopCopy.TABS do
		table.insert(samples, tab.label)
		if tab.restrictedLabel then
			table.insert(samples, tab.restrictedLabel)
		end
		table.insert(samples, ShopCopy.emptyText(tab.id))
	end
	for _, entry in Monetization.list do
		table.insert(samples, ShopCopy.description(entry))
		local odds = ShopCopy.oddsLine(entry)
		if odds then
			table.insert(samples, odds)
		end
	end
	local slFull = ShopCopy.serverLuckStatus(Monetization.byKey.ServerLuck, 7000, 0, 2)
	if slFull.reason then
		table.insert(samples, slFull.reason)
	end
	if slFull.statusLine then
		table.insert(samples, slFull.statusLine)
	end

	for _, text in samples do
		local low = string.lower(text)
		for _, bad in BANNED do
			check(string.find(low, bad, 1, true) == nil, `no pressure phrase "{bad}" in "{text}"`)
		end
	end
end

----------------------------------------------------------------------------
-- PETS tab (#678): exact pet, bonus from the real rule, owned counter
----------------------------------------------------------------------------
do
	local Companions = mock.require(Shared.Config.Companions)
	local Creatures = mock.require(Shared.Config.Creatures)
	local function formatPct(frac: number): string
		return tostring(math.floor(frac * 100 + 0.5))
	end
	local petKeys = { "Pet1", "Pet2", "Pet3" }

	local sold: { any } = {}
	for _, key in petKeys do
		local entry = Monetization.byKey[key]
		check(entry ~= nil and ShopCopy.tabOf(entry) == "pets", `{key} is on the pets tab`)
		local live = table.clone(entry)
		live.onSale = true
		table.insert(sold, live)

		local info = ShopCopy.petInfo(entry)
		check(info ~= nil, `{key} petInfo exists`)
		if info then
			local def = Creatures.byId[info.creatureId]
			check(def ~= nil and info.name == def.name, `{key} name comes from Config/Creatures`)
			check(def ~= nil and info.lore == def.lore and #info.lore > 0, `{key} lore comes from Config/Creatures`)
			local stat, amount = BoostRules.companionBonusOf({ id = info.creatureId, origin = "robux" } :: any)
			check(stat ~= nil and amount == Companions.robuxBonus, `{key} bonus is the robux companion bonus`)
			local want = BoostRules.describe({ [stat :: string] = amount })[1]
			check(info.bonusText == want and #want > 0, `{key} bonus text from the real rule ("{info.bonusText}")`)
			check(
				string.find(info.bonusText, formatPct(Companions.robuxBonus) .. "%", 1, true) ~= nil,
				`{key} bonus text carries the configured percent`
			)
		end
	end

	check(#ShopCopy.visibleEntries("pets", false, sold) == 3, "on-sale pets visible")
	check(
		#ShopCopy.visibleEntries("pets", true, sold) == 2,
		"restricted accounts see the pets that do not sell luck (Comet hidden)"
	)
	local off = table.clone(sold[1])
	off.onSale = false
	check(#ShopCopy.visibleEntries("pets", false, { off }) == 0, "onSale=false pet hidden")
	local noId = table.clone(sold[1])
	noId.id = 0
	check(#ShopCopy.visibleEntries("pets", false, { noId }) == 0, "id 0 pet hidden")
	for _, tabId in { "passes", "potions", "coins" } do
		check(#ShopCopy.visibleEntries(tabId :: any, false, sold) == 0, `pets never show in {tabId}`)
	end

	-- existing products keep their tab
	for _, entry in Monetization.list do
		local isPet = false
		for _, fx in entry.effects do
			if fx.kind == "pet" then
				isPet = true
			end
		end
		if not isPet and entry.kind == "pass" then
			check(ShopCopy.tabOf(entry) == "passes", `{entry.key} still on passes`)
		end
	end
	check(ShopCopy.tabOf(Monetization.byKey.PotionLuck1) == "potions", "PotionLuck1 still on potions")
	check(ShopCopy.tabOf(Monetization.byKey.ServerLuck) == "potions", "ServerLuck still on potions")

	check(ShopCopy.petInfo(Monetization.byKey.LuckyDrone) == nil, "petInfo nil for a pass")
	check(ShopCopy.petInfo(nil) == nil, "petInfo nil for nil")

	local creatures = {
		a = { id = "PetNimbus", origin = "robux" },
		b = { id = "PetNimbus", origin = "robux" },
		c = { id = "PetNimbus" },
		d = { id = "PetNimbus", origin = "caught" },
		e = { id = "PetComet", origin = "robux" },
	}
	check(ShopCopy.petsOwned(creatures, "PetNimbus") == 2, "owned counts only origin=robux copies")
	check(ShopCopy.petsOwned(creatures, "PetComet") == 1, "owned counts other pet")
	check(ShopCopy.petsOwned(creatures, "PetLuna") == 0, "owned zero when none")
	check(ShopCopy.petsOwned(nil, "PetLuna") == 0, "owned zero for nil data")
	check(string.find(ShopCopy.PET_NOTE, "traded", 1, true) ~= nil, "pet note says it can't be traded")
end

print(string.format("ShopCopy.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
