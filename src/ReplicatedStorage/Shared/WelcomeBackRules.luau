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

return WelcomeBackRules
