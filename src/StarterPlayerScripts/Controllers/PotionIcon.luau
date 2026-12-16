--!strict
-- PotionIcon: draws a small potion bottle from Frames (neck, body, coloured liquid, highlight)
-- (plus an optional effect glyph) scaled to `size` px and centred inside `parent`. Shared by the HUD flask button
-- (PotionsController) and shop potion rows (ShopController).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Potions = require(ReplicatedStorage.Shared.Config.Potions)

local PotionIcon = {}

local BASE_H = 42
local GLASS = Color3.fromRGB(237, 244, 255)
local HIGHLIGHT = Color3.fromRGB(255, 255, 255)

local function addCorner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

-- One glyph per effect (def.stat) on the bottle, so potions never differ by colour alone.
local GLYPHS: { [string]: string } = {
	luck = "★",
	modifierChance = "◆",
	droneSpeed = "»",
	battery = "⚡",
	beamRange = "◎",
	coin = "$",
	evolution = "▲",
	research = "?",
}

local TIER_TEXT = { "I", "II", "III", "IV", "V" }

-- Tier (1 = weakest) of a potion among the potions sharing its stat, or nil when it has no
-- stronger/weaker sibling (Luck I = 1, Luck II = 2; Speed = nil).
function PotionIcon.tierOf(potionId: string): number?
	local def = Potions.byId[potionId]
	if not def then
		return nil
	end
	local rank, siblings = 1, 1
	for _, other in Potions.list do
		if other.id ~= def.id and other.stat == def.stat then
			siblings += 1
			if other.mult < def.mult then
				rank += 1
			end
		end
	end
	return if siblings > 1 then rank else nil
end

-- `stat` (Potions.Def.stat) is optional: without it the bottle has no glyph (HUD flask button).
-- `tier` (PotionIcon.tierOf) is optional: when set, a small roman-numeral badge marks the strength.
function PotionIcon.build(parent: GuiObject, color: Color3, size: number, stat: string?, tier: number?): Frame
	local scale = math.max(size, 1) / BASE_H
	local function px(n: number): number
		return math.max(1, math.round(n * scale))
	end

	local root = Instance.new("Frame")
	root.Name = "PotionIcon"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromOffset(size, size)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.ZIndex = parent.ZIndex + 1
	root.Parent = parent

	local neck = Instance.new("Frame")
	neck.Name = "Neck"
	neck.AnchorPoint = Vector2.new(0.5, 0)
	neck.Position = UDim2.fromScale(0.5, 0)
	neck.Size = UDim2.fromOffset(px(12), px(14))
	neck.BackgroundColor3 = GLASS
	neck.BorderSizePixel = 0
	neck.ZIndex = 1
	neck.Parent = root
	addCorner(neck, px(3))

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.AnchorPoint = Vector2.new(0.5, 0)
	body.Position = UDim2.new(0.5, 0, 0, px(10))
	body.Size = UDim2.fromOffset(px(34), px(32))
	body.BackgroundColor3 = GLASS
	body.BackgroundTransparency = 0.25
	body.BorderSizePixel = 0
	body.ZIndex = 2
	body.Parent = root
	addCorner(body, px(14))

	local inset = px(3)
	local liquid = Instance.new("Frame")
	liquid.Name = "Liquid"
	liquid.AnchorPoint = Vector2.new(0.5, 1)
	liquid.Position = UDim2.new(0.5, 0, 1, -inset)
	liquid.Size = UDim2.new(1, -inset * 2, 0, px(17))
	liquid.BackgroundColor3 = color
	liquid.BorderSizePixel = 0
	liquid.ZIndex = 3
	liquid.Parent = body
	addCorner(liquid, px(10))

	local highlight = Instance.new("Frame")
	highlight.Name = "Highlight"
	highlight.Position = UDim2.fromOffset(px(6), px(5))
	highlight.Size = UDim2.fromOffset(px(5), px(10))
	highlight.BackgroundColor3 = HIGHLIGHT
	highlight.BackgroundTransparency = 0.55
	highlight.BorderSizePixel = 0
	highlight.ZIndex = 4
	highlight.Parent = body
	addCorner(highlight, px(3))

	local glyph = if stat then GLYPHS[stat] else nil
	if glyph then
		local label = Instance.new("TextLabel")
		label.Name = "Glyph"
		label.BackgroundTransparency = 1
		label.AnchorPoint = Vector2.new(0.5, 0.5)
		label.Position = UDim2.new(0.5, 0, 0.5, px(2))
		label.Size = UDim2.fromOffset(px(26), px(22))
		label.Font = Enum.Font.GothamBlack
		label.Text = glyph
		label.TextColor3 = Color3.fromRGB(11, 18, 32)
		label.TextSize = math.max(8, px(17))
		label.ZIndex = 5
		label.Parent = body
	end

	local tierText = if tier then TIER_TEXT[tier] else nil
	if tierText and size <= 44 and tier ~= nil and tier <= 2 then
		-- small icons: text would be under 14 px, so tier I / II is drawn as one or two upright bars on
		-- the same light pill, lower-left corner (#948)
		local barW, barH, gap, pad, padY, offset = 3, 9, 3, 4, 3, 4
		if size <= 30 then
			-- tiny chips: smaller pill kept inside the chip, clear of the star
			barW, barH, gap, pad, padY, offset = 2, 6, 2, 2, 2, 0
		end
		local pill = Instance.new("Frame")
		pill.Name = "Tier"
		pill.AnchorPoint = Vector2.new(0, 1)
		pill.Position = UDim2.new(0, -offset, 1, offset)
		pill.Size = UDim2.fromOffset(tier * barW + (tier - 1) * gap + pad * 2, barH + padY * 2)
		pill.BackgroundColor3 = HIGHLIGHT
		pill.BorderSizePixel = 0
		pill.ZIndex = 6
		pill.Parent = root
		addCorner(pill, math.floor((barH + padY * 2) / 2))
		local stroke = Instance.new("UIStroke")
		stroke.Color = color
		stroke.Thickness = 1.5
		stroke.Parent = pill
		for i = 1, tier do
			local bar = Instance.new("Frame")
			bar.Name = "Bar" .. i
			bar.BackgroundColor3 = Color3.fromRGB(11, 18, 32)
			bar.BorderSizePixel = 0
			bar.Position = UDim2.fromOffset(pad + (i - 1) * (barW + gap), padY)
			bar.Size = UDim2.fromOffset(barW, barH)
			bar.ZIndex = 7
			bar.Parent = pill
		end
	elseif tierText then
		local textSize = math.max(12, px(15))
		local badge = Instance.new("TextLabel")
		badge.Name = "Tier"
		badge.AnchorPoint = Vector2.new(0, 1)
		badge.Position = UDim2.new(0, -px(2), 1, px(2))
		badge.Size = UDim2.fromOffset(math.round(#tierText * textSize * 0.65) + 8, textSize + 4)
		badge.BackgroundColor3 = HIGHLIGHT
		badge.BorderSizePixel = 0
		badge.Font = Enum.Font.GothamBlack
		badge.Text = tierText
		badge.TextColor3 = Color3.fromRGB(11, 18, 32)
		badge.TextSize = textSize
		badge.ZIndex = 6
		badge.Parent = root
		addCorner(badge, math.floor((textSize + 4) / 2))
		local stroke = Instance.new("UIStroke")
		stroke.Color = color
		stroke.Thickness = 2
		stroke.Parent = badge
	end

	return root
end

return PotionIcon
