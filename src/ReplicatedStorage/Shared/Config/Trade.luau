--!strict
-- Trade / gift config (Stage 7.5, plan/00_GAME_DESIGN.md §12d). Read by TradeRules.
local Trade = {}

-- Server kill switch: while false, TradeService refuses every trade / gift remote (TradeCancel excepted)
-- and pushes canTrade = false. Only the lead flips it, together with Config/TradeUi.enabled, after the
-- #232 two-player dupe test passes.
Trade.enabled = false

Trade.giftsPerDay = 5 -- gifts one player may send per UTC day
Trade.giftPromptSeconds = 60 -- how long a gift offer waits for the receiver
Trade.countdownSeconds = 5 -- both-confirmed countdown before a trade is applied
Trade.afterTradeCooldown = 20 -- seconds both players wait after a finished trade / gift (DataStore budget)
Trade.maxOfferItems = 9 -- creatures per side in one offer
Trade.recordsKept = 20 -- visible trade records kept per profile
Trade.appliedKept = 200 -- applied trade ids kept per profile (replay guard; outlives the records)

return Trade
