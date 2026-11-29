--!strict
-- Pure logic for SoundscapeController (#70): gap timing, id pick, chevron edge position.
-- No Roblox instances, so it runs under lune (scripts/tests/SoundscapeRules.spec.luau).

local SoundscapeRules = {}

-- u in [0,1) -> seconds until the next distant call
function SoundscapeRules.nextGap(gapMin: number, gapMax: number, u: number): number
	if gapMax < gapMin then
		gapMin, gapMax = gapMax, gapMin
	end
	return gapMin + (gapMax - gapMin) * math.clamp(u, 0, 1)
end

-- u in [0,1) -> a non-empty id, or nil when the list has none (placeholders are "")
function SoundscapeRules.pickId(ids: { string }, u: number): string?
	local n = #ids
	if n == 0 then
		return nil
	end
	local id = ids[math.min(n, math.floor(math.clamp(u, 0, 1) * n) + 1)]
	if id == "" then
		return nil
	end
	return id
end

-- side: 1 = right, -1 = left of the drone. u in [0,1) picks the distance.
function SoundscapeRules.panOffset(minOffset: number, maxOffset: number, side: number, u: number): number
	return (if side < 0 then -1 else 1) * (minOffset + (maxOffset - minOffset) * math.clamp(u, 0, 1))
end

-- Is the point inside the screen rectangle (0..w, 0..h)?
function SoundscapeRules.onScreen(px: number, py: number, w: number, h: number): boolean
	return px >= 0 and px <= w and py >= 0 and py <= h
end

-- Rare call trigger: rank at/above minRank, off-screen, within range, cooldown over, none active
function SoundscapeRules.shouldCall(
	rank: number,
	minRank: number,
	dist: number,
	range: number,
	isOnScreen: boolean,
	cooldownLeft: number,
	chevronActive: boolean
): boolean
	return rank >= minRank and dist <= range and not isOnScreen and cooldownLeft <= 0 and not chevronActive
end

-- Where the chevron sits: the ray from the screen centre (cx, cy) towards the target (tx, ty)
-- clipped to the rectangle inset by `margin` px. Returns x, y, angle (radians, points outward).
function SoundscapeRules.edgePoint(
	cx: number,
	cy: number,
	tx: number,
	ty: number,
	w: number,
	h: number,
	margin: number
): (number, number, number)
	local dx = tx - cx
	local dy = ty - cy
	if math.abs(dx) < 1e-6 and math.abs(dy) < 1e-6 then
		dx, dy = 1, 0
	end
	local hw = math.max(1, w / 2 - margin)
	local hh = math.max(1, h / 2 - margin)
	local sx = if math.abs(dx) > 1e-9 then hw / math.abs(dx) else math.huge
	local sy = if math.abs(dy) > 1e-9 then hh / math.abs(dy) else math.huge
	local s = math.min(sx, sy)
	-- centre of the screen rect, not necessarily (cx, cy): the drone can sit off-centre
	local mx, my = w / 2, h / 2
	local ox = math.clamp(cx + dx * s, mx - hw, mx + hw)
	local oy = math.clamp(cy + dy * s, my - hh, my + hh)
	return ox, oy, math.atan2(dy, dx)
end

return SoundscapeRules
