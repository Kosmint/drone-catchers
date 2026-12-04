--!strict
-- Stage10View (Stage 10): pure display helpers for the three Stage 10 panels — the
-- Achievement Board, the daily/weekly missions and the daily login streak. Nothing here
-- reads the clock or the world: every value is passed in, so the UI controllers stay thin
-- and this logic is unit-tested in scripts/tests/Stage10View.spec.luau.
--
--   rewardText(reward)                                    -> "500 coins + 2 Luck potions" (+ title)
--   progressText(progress, goal)                          -> ("37 / 100", 0.37)
--   resetIn(nowSeconds, "daily" | "weekly")               -> "5h 12m" | "2d 4h" | "< 1m"
--   achievementRows(tracks, achievements, derived, cat)   -> one row per track, claim first
--   streakTiles(rewards, loginStreak, lastRewardDay, day) -> the 7 day tiles
--   badgeCount(tracks, achievements, derived)             -> number of claimable rows
--
-- Shapes follow the Stage 10 contract #463: a reward has coins, essence, potions (sorted
-- by id for display) and an optional title. A track reads its progress either from
-- `achievements[track.id].progress` or, when `track.derived` is set, from
-- `derived[track.stat]` (#464).

local NumberFormat = require(script.Parent.Util.NumberFormat)

export type PotionReward = {
	id: string,
	count: number,
	name: string?, -- short display name (e.g. "Luck"); falls back to `id` when absent
}

export type Reward = {
	coins: number?,
	essence: number?,
	potions: { PotionReward }?,
	title: string?,
}

export type Track = {
	id: string,
	name: string,
	category: string,
	stat: string,
	derived: boolean?, -- true = read progress from derived[stat], else achievements[id].progress
	tiers: { { goal: number, reward: Reward? } },
}

export type AchievementProgress = {
	progress: number?,
	claimedTier: number?,
}

export type Achievements = { [string]: AchievementProgress }

export type Derived = { [string]: number }

export type Row = {
	id: string,
	name: string,
	tierIndex: number,
	tierCount: number,
	progressText: string,
	fraction: number,
	rewardText: string,
	state: "claim" | "progress" | "done",
}

export type StreakTile = {
	day: number,
	rewardText: string,
	state: "claimed" | "today" | "locked",
}

local Stage10View = {}

local DAY = 86400

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function atLeastOne(n: any): boolean
	return finite(n) and (n :: number) >= 1
end

-- "500 coins + 2 Luck potions"; parts are coins, essence, potions (sorted by id), title.
function Stage10View.rewardText(reward: Reward?): string
	if type(reward) ~= "table" then
		return ""
	end
	local parts: { string } = {}

	if atLeastOne(reward.coins) then
		table.insert(parts, NumberFormat.short(reward.coins :: number) .. " coins")
	end
	if atLeastOne(reward.essence) then
		table.insert(parts, NumberFormat.short(reward.essence :: number) .. " essence")
	end

	local potions = reward.potions
	if type(potions) == "table" then
		local entries: { PotionReward } = {}
		for _, p in potions do
			if type(p) == "table" and type(p.id) == "string" and atLeastOne(p.count) then
				table.insert(entries, p)
			end
		end
		table.sort(entries, function(a: PotionReward, b: PotionReward)
			return a.id < b.id
		end)
		for _, p in entries do
			local name = if type(p.name) == "string" and p.name ~= "" then p.name else p.id
			local count = NumberFormat.short(p.count)
			local word = if p.count < 2 then "potion" else "potions"
			table.insert(parts, count .. " " .. name .. " " .. word)
		end
	end

	if type(reward.title) == "string" and reward.title ~= "" then
		table.insert(parts, 'Title "' .. reward.title .. '"')
	end

	return table.concat(parts, " + ")
end

-- "37 / 100" plus a 0..1 fraction. NaN, inf or goal <= 0 give ("0 / 0", 0).
function Stage10View.progressText(progress: number, goal: number): (string, number)
	if not finite(progress) or not finite(goal) then
		return "0 / 0", 0
	end
	local g = math.floor(goal)
	if g <= 0 then
		return "0 / 0", 0
	end
	local p = math.floor(math.clamp(progress, 0, g))
	local fraction = math.clamp(progress / g, 0, 1)
	return tostring(p) .. " / " .. tostring(g), fraction
end

local function formatReset(seconds: number): string
	if seconds < 60 then
		return "< 1m"
	end
	local total = math.floor(seconds)
	local days = math.floor(total / DAY)
	local hours = math.floor((total % DAY) / 3600)
	local minutes = math.floor((total % 3600) / 60)
	if days > 0 then
		return string.format("%dd %dh", days, hours)
	elseif hours > 0 then
		return string.format("%dh %dm", hours, minutes)
	end
	return string.format("%dm", minutes)
end

-- Time until the next UTC midnight (daily) or Monday 00:00 UTC (weekly).
-- 1970-01-01 was a Thursday, so the Monday offset is derived arithmetically (no calendar).
function Stage10View.resetIn(nowSeconds: number, kind: string?): string
	local now = if finite(nowSeconds) then math.max(0, nowSeconds) else 0
	if kind == "weekly" then
		local days = math.floor(now / DAY)
		local dow = (days + 4) % 7 -- 0 = Sunday .. 6 = Saturday
		local sinceMonday = (dow - 1) % 7 -- 0 = Monday .. 6 = Sunday
		local secondsSinceMondayMidnight = sinceMonday * DAY + (now % DAY)
		return formatReset(7 * DAY - secondsSinceMondayMidnight)
	end
	return formatReset(DAY - (now % DAY))
end

local STATE_RANK = { claim = 0, progress = 1, done = 2 }

local function rowFor(track: Track, achievements: Achievements?, derived: Derived?): Row
	local progress = 0
	local claimed = 0
	local entry = if achievements then achievements[track.id] else nil
	if entry then
		if finite(entry.progress) then
			progress = entry.progress :: number
		end
		if finite(entry.claimedTier) then
			claimed = math.floor(entry.claimedTier :: number)
		end
	end
	if track.derived and derived then
		local d = derived[track.stat]
		if finite(d) then
			progress = d
		end
	end

	local tiers = track.tiers
	local tierCount = #tiers
	claimed = math.clamp(claimed, 0, tierCount)

	local met = 0
	for _, tier in tiers do
		if progress >= tier.goal then
			met += 1
		end
	end

	local state: "claim" | "progress" | "done"
	local tierIndex: number
	if claimed < met then
		state = "claim"
		tierIndex = claimed + 1
	elseif claimed >= tierCount then
		state = "done"
		tierIndex = tierCount
	else
		state = "progress"
		tierIndex = claimed + 1
	end

	local progressStr: string
	local fraction: number
	local rewardStr: string
	if tierCount == 0 then
		progressStr, fraction = Stage10View.progressText(progress, 0)
		rewardStr = ""
		state = "done"
		tierIndex = 0
	else
		local tier = tiers[tierIndex]
		progressStr, fraction = Stage10View.progressText(progress, tier.goal)
		rewardStr = Stage10View.rewardText(tier.reward)
	end

	return {
		id = track.id,
		name = track.name,
		tierIndex = tierIndex,
		tierCount = tierCount,
		progressText = progressStr,
		fraction = fraction,
		rewardText = rewardStr,
		state = state,
	}
end

-- One row per track in `category`, in config order. Claimable rows sort first, then
-- in-progress, then done (stable within each group).
function Stage10View.achievementRows(
	tracks: { Track },
	achievements: Achievements?,
	derived: Derived?,
	category: string
): { Row }
	local withOrder: { { row: Row, order: number } } = {}
	for i, track in tracks do
		if track.category == category then
			table.insert(withOrder, { row = rowFor(track, achievements, derived), order = i })
		end
	end
	table.sort(withOrder, function(a: { row: Row, order: number }, b: { row: Row, order: number })
		local ra = STATE_RANK[a.row.state]
		local rb = STATE_RANK[b.row.state]
		if ra ~= rb then
			return ra < rb
		end
		return a.order < b.order
	end)
	local rows: { Row } = {}
	for _, e in withOrder do
		table.insert(rows, e.row)
	end
	return rows
end

-- The 7 daily-login tiles. `loginStreak` is the current streak length, `lastRewardDay`
-- the epoch day of the last claim and `today` the current epoch day.
function Stage10View.streakTiles(
	rewards: { Reward? },
	loginStreak: number,
	lastRewardDay: number,
	today: number
): { StreakTile }
	local streak = if finite(loginStreak) then math.max(0, math.floor(loginStreak)) else 0
	local lastDay = if finite(lastRewardDay) then math.floor(lastRewardDay) else 0
	local nowDay = if finite(today) then math.floor(today) else 0

	local position = streak % 7
	local claimedUpTo = 0
	local todayDay: number? = nil
	if streak >= 1 and lastDay == nowDay then
		claimedUpTo = ((streak - 1) % 7) + 1
	elseif lastDay == nowDay - 1 then
		todayDay = position + 1
		claimedUpTo = position
	else
		todayDay = 1
	end

	local tiles: { StreakTile } = {}
	for day = 1, 7 do
		local state: "claimed" | "today" | "locked"
		if day <= claimedUpTo then
			state = "claimed"
		elseif todayDay == day then
			state = "today"
		else
			state = "locked"
		end
		table.insert(tiles, {
			day = day,
			rewardText = Stage10View.rewardText(rewards[day]),
			state = state,
		})
	end
	return tiles
end

-- Number of claimable achievement rows across every category (the badge on the board).
function Stage10View.badgeCount(tracks: { Track }, achievements: Achievements?, derived: Derived?): number
	local count = 0
	local seen: { [string]: boolean } = {}
	for _, track in tracks do
		if seen[track.id] then
			continue
		end
		seen[track.id] = true
		if rowFor(track, achievements, derived).state == "claim" then
			count += 1
		end
	end
	return count
end

return Stage10View
