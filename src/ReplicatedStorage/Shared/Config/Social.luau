--!strict
-- Social layer (Stage 5, plan/00_GAME_DESIGN.md §5c, #216): plot visits and preset reactions.
-- Kids' game: reactions are these presets only. There is no free text anywhere.
-- SocialService (server) enforces the limits; SocialController (client) shows the buttons.

export type Reaction = {
	id: string,
	emoji: string,
	name: string,
	color: Color3,
	attribute: string, -- plot attribute with the owner's saved total (read by the plot sign)
}

local Social = {}

Social.reactions = {
	{ id = "Heart", emoji = "❤️", name = "Heart", color = Color3.fromRGB(255, 99, 132), attribute = "ReactHeart" },
	{ id = "Star", emoji = "⭐", name = "Star", color = Color3.fromRGB(255, 205, 77), attribute = "ReactStar" },
	{ id = "Clap", emoji = "👏", name = "Clap", color = Color3.fromRGB(102, 212, 156), attribute = "ReactClap" },
} :: { Reaction }

Social.reactionById = {} :: { [string]: Reaction }
for _, r in Social.reactions do
	Social.reactionById[r.id] = r
end

Social.reactionCooldownSeconds = 3 -- per sender, any target, any reaction
Social.sameTargetTypeSeconds = 600 -- each reaction type once per target per 10 min (per sender)
Social.visitCooldownSeconds = 5 -- between VisitPlot / ReturnHome requests

-- Group reward (Stage 12 #623, plan/01_ARCHITECTURE.md §4d): +luck while the player is in the game's
-- Roblox group, and a one-time gift on joining. Group "Droners" (owner Kosmint, #609); id 0 = off.
Social.group = { id = 106979416, luck = 0.05, giftPotion = "Luck1" }
-- Player attribute RetentionService sets from IsInGroup (server-set; ExpeditionService reads it for luck)
Social.memberAttribute = "GroupMember"

return Social
