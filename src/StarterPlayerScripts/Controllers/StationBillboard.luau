--!strict
-- StationBillboard: where a station's status card (a BillboardGui such as "READY TO CLAIM!" or the
-- LOCKED banner) floats. The card sits just above the station's Sign: the sign is the one part the
-- scene check proves visible from the spawn, the ramp and the station's own path, so a card above
-- it is in plain view while the player walks up. A card at the chamber or the prompt part ended up
-- under the awning (humans 2026-12-01).
--   StationBillboard.place(bb, from, station)
--       sets bb.Adornee + StudsOffsetWorldSpace. `station` is the station model; its Sign is looked
--       up inside it only (never above it: the plot model holds every station's Sign). Until the
--       Sign is there (streaming), the card floats FALLBACK_LIFT studs above `from` and moves onto
--       the Sign as soon as it streams in.

local StationBillboard = {}

local GAP = 0.8 -- studs between the sign's top edge and the card's bottom edge
local FALLBACK_LIFT = 4.2
StationBillboard.MAX_DISTANCE = 90 -- far enough to read it from the plaza

-- half height of a (possibly rotated) part's box
local function halfY(p: BasePart): number
	local cf, s = p.CFrame, p.Size
	return 0.5 * (math.abs(cf.RightVector.Y) * s.X + math.abs(cf.UpVector.Y) * s.Y + math.abs(cf.LookVector.Y) * s.Z)
end

local function signIn(station: Instance): BasePart?
	local sign = station:FindFirstChild("Sign", true)
	if sign and sign:IsA("BasePart") then
		return sign
	end
	return nil
end

local function onSign(bb: BillboardGui, sign: BasePart)
	bb.Adornee = sign
	bb.StudsOffsetWorldSpace = Vector3.new(0, halfY(sign) + GAP, 0)
	-- the card's bottom edge (not its centre) sits on that point: a pixel-sized card grows in
	-- studs with distance, and centred it would slide down over the sign from far away
	bb.SizeOffset = Vector2.new(0, 0.5)
end

function StationBillboard.place(bb: BillboardGui, from: BasePart, station: Instance)
	bb.MaxDistance = StationBillboard.MAX_DISTANCE
	local sign = signIn(station)
	if sign then
		onSign(bb, sign)
		return
	end
	bb.Adornee = from
	bb.StudsOffsetWorldSpace = Vector3.new(0, FALLBACK_LIFT, 0)
	bb.SizeOffset = Vector2.zero
	-- streaming: move onto the Sign once it arrives; stop listening when the card goes away
	local added: RBXScriptConnection? = nil
	local gone: RBXScriptConnection? = nil
	local function stop()
		if added then
			added:Disconnect()
		end
		if gone then
			gone:Disconnect()
		end
	end
	added = station.DescendantAdded:Connect(function(d: Instance)
		if d.Name == "Sign" and d:IsA("BasePart") and bb.Parent then
			onSign(bb, d)
			stop()
		end
	end)
	gone = bb.AncestryChanged:Connect(function()
		if not bb:IsDescendantOf(game) then
			stop()
		end
	end)
end

return StationBillboard
