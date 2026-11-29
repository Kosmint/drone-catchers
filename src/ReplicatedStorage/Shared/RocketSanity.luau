--!strict
-- RocketSanity: checks that a rocket model's attachments are where the launch code expects them
-- (Assets.Rockets, contract #150 / Studio #151). Added after the exhausts and the drone bay sat on
-- the wrong body axis (the flame came out of the rocket's side, the drone out of its middle).
--
-- Pure: it takes plain data pulled from the model, so the same rules run in a lune spec
-- (scripts/tests/RocketSanity.spec.luau) and in Studio on the real assets (AssetSanityService).
--
-- Rules (all in the rocket's upright pivot frame, Y up):
--   * there is at least one Exhaust* and exactly one DroneBay;
--   * Exhaust1 (the main engine) is at or below the bottom of the Body; other Exhaust* (boosters)
--     are at least on the lower half of the Body (a booster may end higher than the core);
--   * every Exhaust* is inside the rocket's footprint and its -Y axis points down
--     (AscentController emits flame/smoke along the attachment's Bottom);
--   * the DroneBay is on the upper half of the Body and on its surface (not out in the air).

export type AttachmentInfo = { name: string, world: CFrame }
export type Input = {
	pivot: CFrame, -- the model's upright pivot (base of the rocket)
	bodyCFrame: CFrame,
	bodySize: Vector3,
	footprint: number, -- half the rocket's widest horizontal extent (fins/boosters included)
	attachments: { AttachmentInfo },
}

local RocketSanity = {}

local EPS = 0.05

-- the Body's extent in the pivot frame: min/max Y, and its largest horizontal half width
local function bodyExtent(input: Input): (number, number, number)
	local minY, maxY, half = math.huge, -math.huge, 0
	local s = input.bodySize
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local world = input.bodyCFrame:PointToWorldSpace(Vector3.new(sx * s.X / 2, sy * s.Y / 2, sz * s.Z / 2))
				local rel = input.pivot:PointToObjectSpace(world)
				minY = math.min(minY, rel.Y)
				maxY = math.max(maxY, rel.Y)
				half = math.max(half, math.abs(rel.X), math.abs(rel.Z))
			end
		end
	end
	return minY, maxY, half
end

function RocketSanity.check(input: Input): { string }
	local problems: { string } = {}
	local bottom, top, half = bodyExtent(input)
	local centre = (bottom + top) / 2
	local up = input.pivot.UpVector
	local exhausts, bays = 0, 0
	for _, a in input.attachments do
		local rel = input.pivot:PointToObjectSpace(a.world.Position)
		if string.sub(a.name, 1, 7) == "Exhaust" then
			exhausts += 1
			local limit = if a.name == "Exhaust1" then bottom else centre
			if rel.Y > limit + EPS then
				table.insert(
					problems,
					("%s is %.1f studs too high (must be at/below %s)"):format(
						a.name,
						rel.Y - limit,
						if a.name == "Exhaust1" then "the body bottom" else "the body middle"
					)
				)
			end
			if math.abs(rel.X) > input.footprint + EPS or math.abs(rel.Z) > input.footprint + EPS then
				table.insert(problems, ("%s is outside the rocket footprint (%.1f, %.1f)"):format(a.name, rel.X, rel.Z))
			end
			if a.world.UpVector:Dot(up) < 0.9 then
				table.insert(problems, ("%s does not point down (its -Y must be the rocket's down)"):format(a.name))
			end
		elseif a.name == "DroneBay" then
			bays += 1
			if rel.Y < centre - EPS or rel.Y > top + EPS then
				table.insert(
					problems,
					("DroneBay at height %.1f is not on the upper half of the body (%.1f..%.1f)"):format(
						rel.Y,
						centre,
						top
					)
				)
			end
			local horiz = math.max(math.abs(rel.X), math.abs(rel.Z))
			if horiz > half + 0.5 then
				table.insert(problems, ("DroneBay is %.1f studs off the body surface"):format(horiz - half))
			end
		end
	end
	if exhausts == 0 then
		table.insert(problems, "no Exhaust* attachment")
	end
	if bays ~= 1 then
		table.insert(problems, ("%d DroneBay attachments (need exactly 1)"):format(bays))
	end
	return problems
end

return RocketSanity
