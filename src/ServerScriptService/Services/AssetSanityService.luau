--!strict
-- AssetSanityService: in Studio only, checks the Studio-built assets the code relies on and warns
-- loudly in the Output when one is off, so a broken model is seen on the next playtest instead of
-- by a player. Today: rocket attachments (Shared/RocketSanity) for every Assets.Rockets model.
-- Live servers skip it (no cost for players).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local RocketSanity = require(ReplicatedStorage.Shared.RocketSanity)

local AssetSanityService = {}

local function rocketInput(m: Model): RocketSanity.Input?
	local body = m:FindFirstChild("Body")
	if not (body and body:IsA("BasePart")) then
		return nil
	end
	local pivot = m:GetPivot()
	-- footprint: widest horizontal extent of every part, in the pivot frame
	local footprint = 0
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			local rel = pivot:PointToObjectSpace(d.Position)
			local r = math.max(d.Size.X, d.Size.Y, d.Size.Z) / 2
			footprint = math.max(footprint, math.abs(rel.X) + r, math.abs(rel.Z) + r)
		end
	end
	local atts: { RocketSanity.AttachmentInfo } = {}
	for _, d in m:GetDescendants() do
		if d:IsA("Attachment") then
			table.insert(atts, { name = d.Name, world = d.WorldCFrame })
		end
	end
	return {
		pivot = pivot,
		bodyCFrame = body.CFrame,
		bodySize = body.Size,
		footprint = footprint,
		attachments = atts,
	}
end

function AssetSanityService.checkRockets(): number
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rockets = assets and assets:FindFirstChild("Rockets")
	if not rockets then
		warn("[AssetSanity] ReplicatedStorage.Assets.Rockets is missing")
		return 1
	end
	local bad = 0
	for _, m in rockets:GetChildren() do
		if m:IsA("Model") then
			local input = rocketInput(m)
			local problems: { string } = { "no Body part" }
			if input then
				problems = RocketSanity.check(input)
			end
			for _, p in problems do
				warn(("[AssetSanity] Rockets.%s: %s"):format(m.Name, p))
			end
			bad += #problems
		end
	end
	return bad
end

function AssetSanityService.start()
	if not RunService:IsStudio() then
		return
	end
	local bad = AssetSanityService.checkRockets()
	if bad == 0 then
		print("[AssetSanity] rockets OK")
	end
end

return AssetSanityService
