--!strict
-- UiIcons (#903): the small panel icons (plan/03_ART_AND_AUDIO.md section 4a), drawn by
-- art/ui_icons.py at 256x256 and shown at 18-40 px. Visual only (no economy data).
-- Use these instead of letters (C / E / P / T) or emoji. Potions use Controllers/PotionIcon,
-- creatures their 3D picture, shop products Config/ShopIcons.

local UiIcons: { [string]: string } = {
	-- currencies and rewards
	Coin = "rbxassetid://77582319182221",
	Essence = "rbxassetid://85708282880767",
	Title = "rbxassetid://92145639740532",
	Gift = "rbxassetid://71026185431745",
	-- drone stats (Hangar, Workshop); Speed and Protection use the family icons above
	Battery = "rbxassetid://133607152850534",
	Beam = "rbxassetid://83787710519713",
	Range = "rbxassetid://133873208999473",
	Cargo = "rbxassetid://136230324259608",
	Scanner = "rbxassetid://76180192113862",
	Hull = "rbxassetid://78365116917152",
	Engine = "rbxassetid://103869405273964",
	-- market, evolution, buddies
	Demand = "rbxassetid://92439702867359",
	Sparkle = "rbxassetid://124564329630781",
	Buddy = "rbxassetid://127204098830569",
	-- achievement groups (All, Collection, Rifts, Skill); Rocket = Engine, Rarity = Sparkle, Economy = Coin
	Trophy = "rbxassetid://121030812798724",
	Book = "rbxassetid://135684154142673",
	Rift = "rbxassetid://121500624922898",
	Target = "rbxassetid://120943287028533",
	-- "before -> after"
	Arrow = "rbxassetid://83711364538941",
	-- the five boost families (Config/Boosts Family)
	Money = "rbxassetid://113959442084938",
	Protection = "rbxassetid://97870609180452",
	Speed = "rbxassetid://77500476508955",
	Time = "rbxassetid://88811273514861",
	Luck = "rbxassetid://71326254296002",
	-- states
	Lock = "rbxassetid://125269038212929",
	Check = "rbxassetid://105716033688708",
}

table.freeze(UiIcons)

return UiIcons
