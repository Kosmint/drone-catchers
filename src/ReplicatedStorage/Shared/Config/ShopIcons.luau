--!strict
-- ShopIcons: uploaded 512x512 card art for the Shop, keyed by Monetization entry `key`.
-- Visual only (no economy data). An entry without an id here falls back to the glyph / potion
-- bottle drawn by ShopController.

local ShopIcons: { [string]: string } = {
	-- Passes
	LuckyDrone = "rbxassetid://106509115654114",
	SuperLuckyDrone = "rbxassetid://94863292794719",
	DoubleCoins = "rbxassetid://113512493193116",
	VIP = "rbxassetid://138201606300784",
	ExtraBoostSlots = "rbxassetid://86012965992343",
	BiggerStorage = "rbxassetid://114710794371686",
	FastLaunch = "rbxassetid://71654362590478",
	BiggerCargo = "rbxassetid://136919397676711",
	PetSlot = "rbxassetid://83099631498503",
	PetTrail = "rbxassetid://85654438971967",
	-- Potions and luck
	PotionLuck1 = "rbxassetid://132106501488580",
	PotionLuck2 = "rbxassetid://80558839430486",
	PotionModifier = "rbxassetid://127624383345428",
	PotionSpeed = "rbxassetid://71352535692265",
	PotionEvolution = "rbxassetid://119280958739986",
	PotionResearch = "rbxassetid://82823348537766",
	ServerLuck = "rbxassetid://106156577663681",
	-- Coins and misc
	CoinPackSmall = "rbxassetid://134821019316149",
	CoinPackMedium = "rbxassetid://91807277603034",
	CoinPackLarge = "rbxassetid://74639432519190",
	InstantRecharge = "rbxassetid://129407217440441",
	-- Pets and skins
	Pet1 = "rbxassetid://140351722266542",
	Pet2 = "rbxassetid://116982330269179",
	Pet3 = "rbxassetid://73426914589537",
	SkinCometChaser = "rbxassetid://131418595490279",
	SkinStarlight = "rbxassetid://137138140606054",
}

table.freeze(ShopIcons)

return ShopIcons
