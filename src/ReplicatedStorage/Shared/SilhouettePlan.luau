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

-- Altitude parallax (#815, same rule as the sky events, #812): a giant stays in the zone it appeared
-- in. alt / startAlt / zFrom / zTo are flight altitudes in studs; baseY is the planned screen y
-- (demo units from the top). Climbing moves it down the screen at `rate` demo units per demo unit of
-- altitude (0.1 studs = 1 demo unit). Returns the screen y and an alpha factor: 0 once the drone is
-- outside the zone. The band is the whole zone, so both of its edges lie on the zone border and do
-- not fade (the scene change covers it).
function SilhouettePlan.place(
	alt: number,
	startAlt: number,
	zFrom: number,
	zTo: number,
	baseY: number,
	rate: number
): (number, number)
	local y = baseY + (alt - startAlt) * Silhouettes.unitsPerStud * rate
	if alt < zFrom or alt >= zTo then
		return y, 0
	end
	return y, 1
end

return SilhouettePlan
