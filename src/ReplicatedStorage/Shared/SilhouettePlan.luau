--!strict
-- SilhouettePlan (#162): pure, deterministic schedule of the giant sky silhouettes for one run,
-- from the run seed, and where a gliding giant sits at a given moment. No instances here, so it
-- is covered by scripts/tests/SilhouettePlan.spec.luau.

local Silhouettes = require(script.Parent.Config.Silhouettes)

export type Giant = {
	shape: number, -- index into Silhouettes.shapes
	startAt: number, -- seconds after deploy
	duration: number, -- seconds to cross the view
	dir: number, -- 1 = left to right, -1 = right to left (the art is mirrored)
	band: number, -- centre height, fraction of the view from the top
	scale: number,
	bobPhase: number,
}

local SilhouettePlan = {}

function SilhouettePlan.build(seed: number): { Giant }
	local rng = Random.new(math.floor(seed) % 2147483647 + 162)
	local S = Silhouettes
	local count = rng:NextInteger(S.count.min, math.min(S.count.max, #S.startWindows))
	local giants: { Giant } = {}
	local firstShape = rng:NextInteger(1, #S.shapes)
	for i = 1, count do
		local w = S.startWindows[i]
		table.insert(giants, {
			-- a second giant is the other shape, so a run never shows the same one twice
			shape = (firstShape + i - 2) % #S.shapes + 1,
			startAt = rng:NextNumber(w[1], w[2]),
			duration = rng:NextNumber(S.glideSeconds.min, S.glideSeconds.max),
			dir = if rng:NextNumber() < 0.5 then 1 else -1,
			band = rng:NextNumber(S.band.min, S.band.max),
			scale = rng:NextNumber(S.scale.min, S.scale.max),
			bobPhase = rng:NextNumber(0, math.pi * 2),
		})
	end
	return giants
end

-- Where giant g is at time t (seconds after deploy), for a view wUnits wide and viewUnits tall:
-- centre x, y in screen units from the top-left, width, height, and alpha factor 0..1 (fades).
-- Returns nil when it is not on its glide (before its start or after it crossed the view).
function SilhouettePlan.at(
	g: Giant,
	t: number,
	wUnits: number,
	viewUnits: number
): (number?, number, number, number, number)
	local u = (t - g.startAt) / g.duration
	if u < 0 or u > 1 then
		return nil, 0, 0, 0, 0
	end
	local shape = Silhouettes.shapes[g.shape]
	local w = shape.unitsW * g.scale
	local h = w * shape.pxH / shape.pxW
	-- from fully off one edge to fully off the other
	local fromX = -w / 2
	local toX = wUnits + w / 2
	local x = if g.dir == 1 then fromX + (toX - fromX) * u else toX - (toX - fromX) * u
	local bob = Silhouettes.bob
	local y = viewUnits * g.band + math.sin((t / bob.period) * math.pi * 2 + g.bobPhase) * bob.units
	local fade = Silhouettes.fadeSeconds / g.duration
	local a = math.clamp(math.min(u / fade, (1 - u) / fade), 0, 1)
	return x, y, w, h, a
end

-- Altitude placement (#815). startAlt = camera altitude (demo units) when the giant appeared,
-- alt = now. Returns the screen-y shift (units, positive = down) and an alpha factor 0..1: the
-- giant belongs to the zone it started in, slides down as the drone climbs, and fades over
-- edgeFade units at the zone borders. The ground and the flight ceiling are not borders.
function SilhouettePlan.altitude(startAlt: number, alt: number): (number, number)
	local S = Silhouettes
	local zoneIdx = math.clamp(math.floor(startAlt / S.zoneUnits), 0, S.zoneCount - 1)
	local from = zoneIdx * S.zoneUnits
	local to = from + S.zoneUnits
	local a = 1
	if alt < from then
		a = 0
	elseif zoneIdx > 0 then
		a = math.min(a, (alt - from) / S.edgeFade)
	end
	if zoneIdx < S.zoneCount - 1 then
		a = math.min(a, (to - alt) / S.edgeFade)
	end
	return (alt - startAlt) * S.altRate, math.clamp(a, 0, 1)
end

return SilhouettePlan
