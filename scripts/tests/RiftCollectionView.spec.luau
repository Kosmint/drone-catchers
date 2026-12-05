--!strict
-- Unit tests for Shared/RiftCollectionView (Stage 11 #514, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftCollectionView.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftCollectionView = mock.require(mock.Shared.RiftCollectionView)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0

-- Fake creature defs in the Config/Creatures.byId shape. StrayMoth has the wrong rift, GhostMoth
-- and VoidOrca are deliberately missing from the defs (the spec builds its own inputs).
local creatureDefs = {
	GlitchMoth = { id = "GlitchMoth", name = "Glitch Moth", rift = "Anomaly" },
	StaticKitten = { id = "StaticKitten", name = "Static Kitten", rift = "Anomaly" },
	FlickerFish = { id = "FlickerFish", name = "Flicker Fish", rift = "Anomaly" },
	StrayMoth = { id = "StrayMoth", name = "Stray Moth", rift = "Flicker" },
}

local tiers = {
	{ id = "Null", index = 9, name = "Null Rift", rarity = "Null", creatures = { "VoidOrca" } },
	{ id = "Flicker", index = 2, name = "Flicker Rift", rarity = "Flickering", creatures = {} },
	{
		id = "Anomaly",
		index = 1,
		name = "Anomaly",
		rarity = "Anomalous",
		creatures = { "GlitchMoth", "StaticKitten", "FlickerFish", "StrayMoth", "GhostMoth" },
	},
}

-- ordering: tiers arrive out of order, pages come back sorted by index
do
	local pages = RiftCollectionView.pages(tiers, creatureDefs, {}, {})
	check(#pages == 3, "three tiers -> three pages")
	check(pages[1].id == "Anomaly" and pages[1].index == 1, "Anomaly sorts first")
	check(pages[2].id == "Flicker" and pages[2].index == 2, "Flicker sorts second")
	check(pages[3].id == "Null" and pages[3].index == 9, "Null sorts last")
end

-- mismatched / missing defs are skipped; creatures keep tier order
do
	local pages = RiftCollectionView.pages(tiers, creatureDefs, {}, {})
	local anomaly = pages[1]
	check(anomaly.total == 3, "StrayMoth (wrong rift) and GhostMoth (missing) are skipped")
	check(#anomaly.creatures == 3, "three creature entries remain")
	check(anomaly.creatures[1].id == "GlitchMoth", "GlitchMoth first")
	check(anomaly.creatures[2].id == "StaticKitten", "StaticKitten second")
	check(anomaly.creatures[3].id == "FlickerFish", "FlickerFish third")
	check(anomaly.creatures[1].name == "Glitch Moth", "def name used")
	check(pages[3].total == 0, "Null has a missing def -> empty")
	check(pages[3].progressText == "No creatures yet", "empty tier text")
end

-- "???" until caught; caught flips shownName and the per-page caught count
do
	local pages = RiftCollectionView.pages(tiers, creatureDefs, {}, {})
	local anomaly = pages[1]
	check(anomaly.creatures[1].shownName == "???", "unowned -> ???")
	check(anomaly.creatures[1].caught == false, "unowned -> not caught")
	check(anomaly.caught == 0, "nothing caught")

	local owned = { GlitchMoth = true, StaticKitten = true }
	local pages2 = RiftCollectionView.pages(tiers, creatureDefs, owned, {})
	local a2 = pages2[1]
	check(a2.caught == 2, "two caught")
	check(a2.creatures[1].caught == true and a2.creatures[1].shownName == "Glitch Moth", "owned shows name")
	check(a2.creatures[2].caught == true and a2.creatures[2].shownName == "Static Kitten", "owned shows name")
	check(a2.creatures[3].caught == false and a2.creatures[3].shownName == "???", "unowned stays ???")
	check(a2.progressText == "2 / 3 caught", "progress text")
end

-- seenText: singular / plural / never
do
	local seen = { Anomaly = 1, Flicker = 3 }
	local pages = RiftCollectionView.pages(tiers, creatureDefs, {}, seen)
	check(pages[1].seenCount == 1, "Anomaly seen once")
	check(pages[1].seenText == "Entered 1 time", "singular")
	check(pages[2].seenCount == 3, "Flicker seen three times")
	check(pages[2].seenText == "Entered 3 times", "plural")
	check(pages[3].seenCount == 0, "Null never entered")
	check(pages[3].seenText == "Never entered", "never entered")
end

-- locked: never entered AND nothing caught
do
	local pages = RiftCollectionView.pages(tiers, creatureDefs, {}, {})
	check(pages[1].locked == true, "never entered + nothing caught -> locked")
	check(pages[3].locked == true, "empty tier never entered -> locked")

	local entered = RiftCollectionView.pages(tiers, creatureDefs, {}, { Anomaly = 1 })
	check(entered[1].locked == false, "entered once -> unlocked even with nothing caught")

	local caught = RiftCollectionView.pages(tiers, creatureDefs, { GlitchMoth = true }, {})
	check(caught[1].locked == false, "caught something -> unlocked even with no visits")
end

-- junk input: every function survives
do
	check(#RiftCollectionView.pages(nil, creatureDefs, {}, {}) == 0, "nil tiers -> empty")
	check(#RiftCollectionView.pages("x" :: any, creatureDefs, {}, {}) == 0, "string tiers -> empty")
	check(#RiftCollectionView.pages({} :: any, creatureDefs, {}, {}) == 0, "empty tiers -> empty")
	check(
		#RiftCollectionView.pages({ "junk", 123, nil, { name = "no id" } }, creatureDefs, {}, {}) == 0,
		"bad tier entries skipped"
	)

	local junk = RiftCollectionView.pages(
		{ { id = "X", index = nan, name = 5, rarity = 7, creatures = { 42, "GlitchMoth" } } },
		{ GlitchMoth = { id = "GlitchMoth", name = "Glitch Moth", rift = "X" } },
		{ GlitchMoth = "yes" },
		{ X = nan }
	)
	check(#junk == 1, "tier with string id is kept")
	check(junk[1].index == 0, "NaN index -> 0")
	check(junk[1].name == "X", "non-string name falls back to id")
	check(junk[1].rarity == "", "non-string rarity -> empty")
	check(junk[1].seenCount == 0 and junk[1].seenText == "Never entered", "NaN visits -> never entered")
	check(junk[1].total == 1 and junk[1].caught == 0, "non-string creature id skipped; non-true owned not caught")
	check(junk[1].creatures[1].shownName == "???", "non-true owned still ???")
	check(junk[1].progressText == "0 / 1 caught", "0 / 1 caught")

	check(
		#RiftCollectionView.pages(tiers, nil, nil, nil) == 3,
		"nil defs/owned/seen are treated as empty (defs gone -> all skipped)"
	)
end

-- summary text
do
	local pages = RiftCollectionView.pages(
		tiers,
		creatureDefs,
		{ GlitchMoth = true, StaticKitten = true },
		{ Anomaly = 3 }
	)
	check(RiftCollectionView.summary(pages) == "Rifts: 1 / 3 entered · 2 / 3 creatures", "summary text")

	check(RiftCollectionView.summary(nil) == "Rifts: 0 / 0 entered · 0 / 0 creatures", "summary nil")
	check(
		RiftCollectionView.summary({ "junk", nil, 123 } :: any) == "Rifts: 0 / 0 entered · 0 / 0 creatures",
		"summary junk entries"
	)

	local all = RiftCollectionView.pages(tiers, creatureDefs, {}, { Anomaly = 2, Flicker = 1, Null = 1 })
	check(RiftCollectionView.summary(all) == "Rifts: 3 / 3 entered · 0 / 3 creatures", "summary entered all")
end

if failures > 0 then
	print(("RiftCollectionView: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("RiftCollectionView: %d passed"):format(passed))
