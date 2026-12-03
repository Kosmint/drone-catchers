--!strict
-- TopbarFit (phone test 2026-12-03, E5): where a chip goes in the free part of Roblox's top bar.
-- Pure maths, no Instances: SkyEventChip measures, this decides.
--
--   choose(minX, maxX, centreX, widths) -> (index?, x?)
--     The first width in `widths` (best option first, e.g. the full text, then a short text) that
--     fits between minX and maxX, and the centre x for it: as close to centreX (the screen centre)
--     as the free span allows. nil when none fits (the caller then drops under the top bar).
--
-- Covered by scripts/tests/TopbarFit.spec.luau.

local TopbarFit = {}

local function finite(v: number): boolean
	return v == v and v ~= math.huge and v ~= -math.huge
end

function TopbarFit.choose(minX: number, maxX: number, centreX: number, widths: { number }): (number?, number?)
	if not (finite(minX) and finite(maxX) and finite(centreX)) or maxX <= minX then
		return nil, nil
	end
	for i, w in widths do
		if finite(w) and w > 0 and w <= maxX - minX then
			local lo, hi = minX + w / 2, maxX - w / 2
			-- an exact fit can leave lo a hair above hi after rounding: then it is the middle
			return i, if lo > hi then (minX + maxX) / 2 else math.clamp(centreX, lo, hi)
		end
	end
	return nil, nil
end

return TopbarFit
