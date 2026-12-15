--!strict
-- Pure text for the Hull ("hits") upgrade row (#861): right singular/plural, and when the next
-- level adds no hit, the level where the next hit comes instead of "1 hits -> 1 hits".
local HitsText = {}

-- "1 hit", "2 hits"
function HitsText.count(n: number): string
	return if n == 1 then "1 hit" else `{n} hits`
end

-- first level above `level` (up to maxLevel) whose value is higher than the value at `level`
function HitsText.nextGainLevel(value: (number) -> number, level: number, maxLevel: number): number?
	local cur = value(level)
	for l = level + 1, maxLevel do
		if value(l) > cur then
			return l
		end
	end
	return nil
end

-- the row text for buying the next level
function HitsText.change(value: (number) -> number, level: number, maxLevel: number): string
	local cur = value(level)
	if level >= maxLevel then
		return HitsText.count(cur)
	end
	local nextVal = value(level + 1)
	if nextVal > cur then
		return `{HitsText.count(cur)} -> {HitsText.count(nextVal)}`
	end
	local gain = HitsText.nextGainLevel(value, level, maxLevel)
	if gain then
		return `{HitsText.count(cur)} · next hit at Lv {gain}`
	end
	return HitsText.count(cur)
end

return HitsText
