--!strict
-- ServerLuckController (#770): what a Server Luck purchase looks like to everyone in the server.
--   * ServerLuckStarted (fired to all): a big toast "<name> gave everyone 2x Luck for 15 min!"
--     (HUDController.toast, so it works with the Shop closed, at the base and in flight);
--   * a small chip "2x Luck 14:32" while ReplicatedStorage ServerLuckEndsAt > now. It follows the
--     attributes, so a player who joins later sees it too. Left edge, vertically centred: the top
--     centre holds the sky-event chip, the top left the buttons and wallet, the top right the credits.
-- The payload is display only (ServerLuckFormat clamps it). Not clickable. Pure logic:
-- Shared/ServerLuckFormat (spec: scripts/tests/ServerLuckFormat.spec.luau).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Monetization = require(Shared.Config.Monetization)
local Net = require(Shared.Net)
local ServerLuckFormat = require(Shared.ServerLuckFormat)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local HUDController = require(Controllers.HUDController)
local PanelLayout = require(Controllers.PanelLayout)
local UiLayers = require(Controllers.UiLayers)

local ServerLuckController = {}

local GREEN = Color3.fromRGB(110, 224, 140)
local PANEL = Color3.fromRGB(11, 18, 32)
local FG = Color3.fromRGB(237, 244, 255)

local trove = Trove.new()
local chip: Frame? = nil
local chipLabel: TextLabel? = nil

local function ensureChip()
	if chip then
		return
	end
	local sg = Instance.new("ScreenGui")
	sg.Name = "ServerLuckChip"
	sg.ResetOnSpawn = false
	sg.DisplayOrder = UiLayers.HudChips
	sg.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove)

	local f = Instance.new("Frame")
	f.Name = "Chip"
	f.AnchorPoint = Vector2.new(0, 0.5)
	f.Position = UDim2.new(0, 8, 0.5, 0)
	f.Size = UDim2.fromOffset(0, 30)
	f.AutomaticSize = Enum.AutomaticSize.X
	f.BackgroundColor3 = PANEL
	f.BackgroundTransparency = 0.14
	f.BorderSizePixel = 0
	f.Visible = false
	f.Parent = sg
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = f
	local stroke = Instance.new("UIStroke")
	stroke.Color = GREEN
	stroke.Transparency = 0.45
	stroke.Thickness = 1.3
	stroke.Parent = f
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = f
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(0, 1)
	l.AutomaticSize = Enum.AutomaticSize.X
	l.Font = Enum.Font.GothamBold
	l.TextSize = 16
	l.TextColor3 = FG
	l.Text = ""
	l.Parent = f
	chip = f
	chipLabel = l
end

local function refresh()
	local mult = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckMult)
	local endsAt = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckEndsAt)
	local text = ServerLuckFormat.chipText(mult, endsAt, os.time())
	if text == nil then
		if chip then
			(chip :: Frame).Visible = false
		end
		return false
	end
	ensureChip()
	if chip and chipLabel then
		(chipLabel :: TextLabel).Text = "🍀 " .. text;
		(chip :: Frame).Visible = true
	end
	return true
end

function ServerLuckController.init()
	Net.on("ServerLuckStarted", function(payload: any)
		if type(payload) ~= "table" then
			return
		end
		HUDController.toast(ServerLuckFormat.announce(payload.name, payload.mult, payload.seconds), GREEN, true)
		refresh()
	end)
	local attrs = { Monetization.ATTR.serverLuckMult, Monetization.ATTR.serverLuckEndsAt }
	for _, a in attrs do
		trove:Connect(ReplicatedStorage:GetAttributeChangedSignal(a), refresh)
	end
	-- one tick a second while it is on (no per-frame work); idles when it is off
	task.spawn(function()
		while true do
			if refresh() then
				task.wait(1)
			else
				task.wait(5)
			end
		end
	end)
	refresh()
end

return ServerLuckController
