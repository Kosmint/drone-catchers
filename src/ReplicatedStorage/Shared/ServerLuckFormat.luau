--!strict
-- ServerLuckFormat (#770): display text for Server Luck. The payload of ServerLuckStarted and the
-- ReplicatedStorage attributes are only ever used for display, so every number is clamped and the
-- name is capped here.
local ServerLuckFormat = {}

ServerLuckFormat.MAX_NAME = 20
ServerLuckFormat.MAX_MULT = 99
ServerLuckFormat.MAX_SECONDS = 24 * 3600

local function num(v: any): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return 0
	end
	return v
end

function ServerLuckFormat.cleanName(name: any): string
	if type(name) ~= "string" then
		return "Someone"
	end
	local s = string.gsub(name, "[%c]", "")
	s = string.match(s, "^%s*(.-)%s*$") or ""
	if s == "" then
		return "Someone"
	end
	if utf8.len(s) == nil then
		return "Someone"
	end
	if (utf8.len(s) :: number) > ServerLuckFormat.MAX_NAME then
		local cut = utf8.offset(s, ServerLuckFormat.MAX_NAME + 1) :: number
		s = string.sub(s, 1, cut - 1)
	end
	return s
end

-- "2" or "1.5"
function ServerLuckFormat.multText(mult: any): string
	local m = math.clamp(num(mult), 1, ServerLuckFormat.MAX_MULT)
	local r = math.floor(m * 10 + 0.5) / 10
	if r == math.floor(r) then
		return tostring(math.floor(r))
	end
	return string.format("%.1f", r)
end

-- whole minutes, at least 1
function ServerLuckFormat.minutes(seconds: any): number
	local s = math.clamp(num(seconds), 0, ServerLuckFormat.MAX_SECONDS)
	return math.max(1, math.floor(s / 60 + 0.5))
end

-- "mm:ss" (or "h:mm:ss" from one hour)
function ServerLuckFormat.clock(seconds: any): string
	local s = math.floor(math.clamp(num(seconds), 0, ServerLuckFormat.MAX_SECONDS))
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s % 60)
	end
	return string.format("%d:%02d", m, s % 60)
end

function ServerLuckFormat.announce(name: any, mult: any, seconds: any): string
	return string.format(
		"%s gave everyone %sx Luck for %d min!",
		ServerLuckFormat.cleanName(name),
		ServerLuckFormat.multText(mult),
		ServerLuckFormat.minutes(seconds)
	)
end

-- chip text, or nil when it is not active (mult <= 1 or ended)
function ServerLuckFormat.chipText(mult: any, endsAt: any, now: any): string?
	local left = num(endsAt) - num(now)
	if left <= 0 or num(mult) <= 1 then
		return nil
	end
	return `{ServerLuckFormat.multText(mult)}x Luck {ServerLuckFormat.clock(math.ceil(left))}`
end

return ServerLuckFormat
