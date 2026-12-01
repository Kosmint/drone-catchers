--!strict
-- StationBillboard: where a station's status card (a BillboardGui such as "READY TO CLAIM!" or the
-- LOCKED banner) floats. The card sits just above the station's Sign: the sign is the one part the
-- scene check proves visible from the spawn, the ramp and the station's own path, so a card above
-- it is in plain view while the player walks up. A card at the chamber or the prompt part ended up
-- under the awning (humans 2026-12-01).
--   StationBillboard.place(bb, from)  sets bb.Adornee + StudsOffsetWorldSpace; `from` is any part
--                                     of the station (or the station model). Falls back to `from`
--                                     itself (FALLBACK_LIFT studs up) when the station has no Sign.

local StationBillboard = {}

local GAP = 0.8 -- studs between the sign's top edge and the card's bottom edge
local FALLBACK_LIFT = 4.2
StationBillboard.MAX_DISTANCE = 90 -- far enough to read it from the plaza

-- half height of a (possibly rotated) part's box
local function halfY(p: BasePart): number
	local cf, s = p.CFrame, p.Size
	return 0.5 * (math.abs(cf.RightVector.Y) * s.X + math.abs(cf.UpVector.Y) * s.Y + math.abs(cf.LookVector.Y) * s.Z)
end

-- the nearest ancestor model (or `from` itself) that holds a BasePart named Sign
function StationBillboard.signOf(from: Instance): BasePart?
	local node: Instance? = from
	while node and node ~= workspace do
		if node:IsA("Model") then
			local sign = node:FindFirstChild("Sign", true)
			if sign and sign:IsA("BasePart") then
				return sign
			end
		end
		node = node.Parent
	end
	return nil
end

function StationBillboard.place(bb: BillboardGui, from: Instance)
	local sign = StationBillboard.signOf(from)
	if sign then
		bb.Adornee = sign
		bb.StudsOffsetWorldSpace = Vector3.new(0, halfY(sign) + GAP, 0)
		-- the card's bottom edge (not its centre) sits on that point: a pixel-sized card grows in
		-- studs with distance, and centred it would slide down over the sign from far away
		bb.SizeOffset = Vector2.new(0, 0.5)
	elseif from:IsA("BasePart") then
		bb.Adornee = from
		bb.StudsOffsetWorldSpace = Vector3.new(0, FALLBACK_LIFT, 0)
	end
	bb.MaxDistance = StationBillboard.MAX_DISTANCE
end

return StationBillboard
