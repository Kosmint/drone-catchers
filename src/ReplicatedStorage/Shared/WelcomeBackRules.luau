--!strict
-- WelcomeBackRules (#766): when the big "Welcome back" card is worth showing. Short absences
-- (reconnect, server hop) only get a small toast; the server already paid the coins either way.
local WelcomeBackRules = {}

WelcomeBackRules.CARD_MIN_SECONDS = 10 * 60

-- true: show the full card; false: toast only
function WelcomeBackRules.shouldShowCard(seconds: number): boolean
	return seconds >= WelcomeBackRules.CARD_MIN_SECONDS
end

-- toast text for a short absence, or nil when it rounds to under 1 coin
function WelcomeBackRules.toastCoins(coins: number): number?
	local rounded = math.floor(coins + 0.5)
	if rounded < 1 then
		return nil
	end
	return rounded
end

WelcomeBackRules.TOAST_MAX_WIDTH = 560
WelcomeBackRules.TOAST_MIN_WIDTH = 120
WelcomeBackRules.TOAST_GAP = 8

-- #885: width (design px) of the base toast, which stays centred on the screen. Inputs are screen
-- pixels: viewportX, the right edge of the rightmost top-row button (nil: none), the left edge of
-- the wallet (nil: none) and the toast's UIScale. Keeps TOAST_GAP design px clear on each side.
function WelcomeBackRules.toastWidth(
	viewportX: number,
	buttonsRight: number?,
	walletLeft: number?,
	scale: number
): number
	local maxW = WelcomeBackRules.TOAST_MAX_WIDTH
	if scale <= 0 or viewportX <= 0 then
		return maxW
	end
	local center = viewportX / 2
	local gap = WelcomeBackRules.TOAST_GAP * scale
	local half = math.huge
	if buttonsRight then
		half = math.min(half, center - buttonsRight - gap)
	end
	if walletLeft then
		half = math.min(half, walletLeft - center - gap)
	end
	if half == math.huge then
		return maxW
	end
	return math.clamp(2 * half / scale, WelcomeBackRules.TOAST_MIN_WIDTH, maxW)
end

return WelcomeBackRules
