--!strict
-- Trade / gift UI configuration and copy (Stage 7.5 #231, #670).
-- No instances, no services. Read by Shared/TradeView and TradeController (#671).

local TradeUi = {}

-- The trade / gift entry points stay hidden until the #232 dupe tests pass twice
-- and a two-player test passes; only the lead flips it.
TradeUi.enabled = false

TradeUi.titles = {
	none = "",
	incomingRequest = "Trade Request",
	outgoingRequest = "Trade Request Sent",
	trade = "Trade",
	incomingGift = "Gift Offer",
	outgoingGift = "Gift Sent",
} :: { [string]: string }

TradeUi.buttons = {
	accept = "ACCEPT",
	decline = "DECLINE",
	cancel = "CANCEL",
	confirm = "CONFIRM",
	waiting = "WAITING FOR THEM",
	tradingIn = "TRADING IN %d…",
	trading = "TRADING…",
}

TradeUi.lockReasons = {
	evolving = "Evolving",
	companion = "Buddy",
	habitat = "In aquarium",
	cargo = "On a run",
	robux = "Robux pet",
	offered = "Offered",
} :: { [string]: string }

TradeUi.unknownLockReason = "Unavailable"

TradeUi.giftsLeft = {
	none = "No gifts left today",
	one = "1 gift left today",
	many = "%d gifts left today",
}

TradeUi.genericNotice = "That didn't work. Try again."

-- Cooldown notices formatted when the server reply includes `wait` (whole seconds > 0).
TradeUi.cooldownNotices = {
	trade_cooldown = "Wait %d s before the next trade.",
	target_trade_cooldown = "That player needs to wait %d s before their next trade.",
} :: { [string]: string }

-- Friendly English line per server reason / notice code (never shows the raw code).
TradeUi.notices = {
	-- TradeLocks (other services refusing locked creatures)
	in_trade = "That creature is in an open trade.",
	-- Pair / availability / policy checks (TradeService)
	offline = "That player is no longer in this server.",
	self = "You can't trade with yourself.",
	not_loaded = "Still loading your data. Try again in a moment.",
	target_not_loaded = "The other player is still loading. Try again in a moment.",
	not_allowed = "Trading isn't available for your account.",
	target_not_allowed = "That player can't trade right now.",
	policy = "Trading isn't available for your account.",
	in_run = "Finish your flight before trading.",
	target_in_run = "That player is out on a flight right now.",
	trade_cooldown = "Wait a moment before the next trade.",
	target_trade_cooldown = "That player needs a moment before their next trade.",
	cooldown = "Wait a bit before asking that player again.",
	busy = "Finish your current trade or gift first.",
	target_busy = "That player is busy with another trade right now.",
	-- Storage and creature locks (TradeRules / TradeService)
	storage_full = "Your creature storage is full.",
	target_storage_full = "That player's creature storage is full.",
	robux = "Robux pets can't be traded or gifted.",
	evolving = "Creatures in the Evolution Lab can't be traded.",
	companion = "Unequip your buddy before trading it.",
	habitat = "Remove that creature from your aquarium before trading it.",
	cargo = "Creatures on a flight can't be traded.",
	offered = "That creature is already in an offer.",
	-- Session / prompt lifecycle (TradeService)
	expired = "The offer timed out.",
	declined = "The offer was declined.",
	cancelled = "The offer was cancelled.",
	accepted = "Trade request accepted!",
	done = "All done! Your creatures have been updated.",
	offer_changed = "Offer updated. Both players need to confirm again.",
	reset = "Confirmations reset because a creature changed.",
	item_unavailable = "That creature is no longer available to gift.",
	partner_left = "The other player left the server.",
	left = "The other player left the server.",
	server_closing = "The server is restarting, so this was cancelled.",
	committing = "Almost done — please wait a moment.",
	-- Offer / request validation (TradeService / TradeRules)
	empty_side = "Both players need to offer at least one creature.",
	empty_trade = "Add a creature before trading.",
	gift_limit = "You've reached today's gift limit.",
	too_many = "Too many creatures in one offer.",
	duplicate = "You can't offer the same creature twice.",
	unknown_creature = "One of those creatures is no longer in your storage.",
	bad_offer = "Please pick valid creatures and try again.",
	bad_gift = "Pick one creature to send as a gift.",
	no_request = "That trade request is no longer open.",
	no_trade = "That trade is no longer open.",
	no_gift = "That gift offer is no longer open.",
	nothing_open = "There's no open trade to cancel.",
	invalid = "That request wasn't valid. Try again.",
	-- Commit / store / recovery refusals (TradeStore / TradeCommitRun / TradeRules)
	failed = "That couldn't be completed. Try again.",
	store_error = "Couldn't save the trade right now. Please try again.",
	pending_full = "Too many trades are still saving. Please try again soon.",
	changed = "An offered creature changed before the trade finished.",
	error = "Something interrupted the trade. Nothing was lost.",
	bad_trade_id = "Couldn't verify that trade. Please try again.",
	bad_profile = "Couldn't read a player's data. Please try again.",
	half_applied = "That trade is still finishing up. Please wait.",
	uid_collision = "That creature couldn't be moved right now.",
	already_applied = "That trade already finished.",
	duplicate_id = "That trade was already started. Try again.",
} :: { [string]: string }

return TradeUi
