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
