--!strict
-- Stage10View (Stage 10): pure display helpers for the three Stage 10 panels — the
-- Achievement Board, the daily/weekly missions and the daily login streak. Nothing here
-- reads the clock or the world: every value is passed in, so the UI controllers stay thin
-- and this logic is unit-tested in scripts/tests/Stage10View.spec.luau.
--
--   rewardText(reward)                                    -> "500 coins + 2x Luck Potion I" (+ title)
--   progressText(progress, goal)                          -> ("37 / 100", 0.37)
--   resetIn(nowSeconds, "daily" | "weekly")               -> "5h 12m" | "2d 4h" | "< 1m"
--   achievementRows(tracks, achievements, derived, cat)   -> one row per track, claim first
--   streakTiles(rewards, rewardDay, claimedToday)         -> the 7 day tiles
--   badgeCount(tracks, achievements, derived)             -> number of claimable rows
--
-- Shapes follow the Stage 10 contract (#479): a reward is { coins?, essence?,
-- potions? = { [potionId] = n }, title? }; potion names come from Config/Potions and title
-- names from Config/Achievements.titles. Progress and the claimable tier come from
-- AchievementRules (derived tracks read `derived[track.stat]`, others
-- `achievements[track.id].progress`; `claimed` = highest tier claimed).

local AchievementRules = require(script.Parent.AchievementRules)
local NumberFormat = require(script.Parent.Util.NumberFormat)
local Potions = require(script.Parent.Config.Potions)
local Achievements = require(script.Parent.Config.Achievements)

export type Reward = {
	coins: number?,
	essence: number?,
	potions: { [string]: number }?,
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
	claimed: number?,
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

local titleNames: { [string]: string } = {}
for _, t in Achievements.titles do
	titleNames[t.id] = t.name
end

-- "500 coins + 2x Luck Potion I"; parts are coins, essence, potions (sorted by id), title.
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
		local ids: { string } = {}
		for id, n in potions do
			if type(id) == "string" and atLeastOne(n) then
				table.insert(ids, id)
			end
		end
		table.sort(ids)
		for _, id in ids do
			local def = Potions.byId[id]
			local name = if def and type(def.name) == "string" then def.name else id
			local n = math.floor((potions :: any)[id])
			table.insert(parts, if n == 1 then name else NumberFormat.short(n) .. "x " .. name)
		end
	end

	if type(reward.title) == "string" and reward.title ~= "" then
		table.insert(parts, 'Title "' .. (titleNames[reward.title] or reward.title) .. '"')
	end

	return table.concat(parts, " + ")
end

-- Short number: exact below 1000, then "12K", "1.2M" style (one decimal only when < 10).
local function short(n: number): string
	if n < 1000 then
		return tostring(n)
	end
	local scales = { 1e9, 1e6, 1e3 }
	local suffixes = { "B", "M", "K" }
	for i, scale in scales do
		if n >= scale then
			local v = math.floor(n / scale * 10) / 10
			if v >= 10 or v == math.floor(v) then
				return tostring(math.floor(v)) .. suffixes[i]
			end
			return string.format("%.1f", v) .. suffixes[i]
		end
	end
	return tostring(n)
end

-- "37 / 100" plus a 0..1 fraction. Long numbers are shortened ("50K / 50K"). NaN, inf or goal <= 0 give ("0 / 0", 0).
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
	return short(p) .. " / " .. short(g), fraction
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
	local entry = if achievements then achievements[track.id] else nil
	local progress = AchievementRules.progressOf(track :: any, entry :: any, derived)
	local tiers = track.tiers
	local tierCount = #tiers
	local claimed =
		math.clamp(if entry and finite(entry.claimed) then math.floor(entry.claimed :: number) else 0, 0, tierCount)

	local state: "claim" | "progress" | "done"
	local tierIndex: number
	local claimable = AchievementRules.claimableTier(track :: any, entry :: any, derived)
	if claimable then
		state = "claim"
		tierIndex = claimable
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

-- The 7 daily-login tiles. `rewardDay` is the 1..7 slot the player is on today
-- (StreakRules.rewardIndex(loginStreak, 7)); `claimedToday` = not StreakRules.canClaim(...).
-- Days before it are claimed, it is "today" (or claimed once taken), later days are locked.
function Stage10View.streakTiles(rewards: { Reward? }, rewardDay: number, claimedToday: boolean): { StreakTile }
	local current = if finite(rewardDay) then math.clamp(math.floor(rewardDay), 1, 7) else 1
	local tiles: { StreakTile } = {}
	for day = 1, 7 do
		local state: "claimed" | "today" | "locked"
		if day < current or (day == current and claimedToday == true) then
			state = "claimed"
		elseif day == current then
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
