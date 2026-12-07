--!strict
-- TradeCommitRun: the guarded commit step of a trade or gift (#306). Pure, no Roblox services.
--
-- run(act, steps) marks the activity committing, tells both players (steps.notify), commits
-- (steps.commit) and ends the activity (steps.finish). Every step runs in its own pcall, so an error
-- in any of them can never leave `committing` stuck at true (that would keep the offered creatures
-- locked `in_trade` and both players "busy" until they rejoin):
--   * notify errors are logged and ignored (it is only a UI update);
--   * a commit error counts as (false, "failed"); the store side (TradeStore.commit) already
--     cancels or finishes the journal entry on its own errors;
--   * `committing` is cleared before finish runs; a finish error is logged.
-- Returns what the commit returned (or false, "failed").

local TradeCommitRun = {}

export type Steps = {
	notify: () -> (),
	commit: () -> (boolean, string?),
	finish: (ok: boolean, reason: string?) -> (),
	log: ((string) -> ())?,
}

function TradeCommitRun.run(act: { committing: boolean }, steps: Steps): (boolean, string?)
	local log: (string) -> () = steps.log or function(msg: string)
		warn(msg)
	end
	act.committing = true
	local okNotify, notifyErr = pcall(function()
		steps.notify()
	end)
	if not okNotify then
		log(`[TradeCommitRun] notify errored: {notifyErr}`)
	end
	local okCall, ok, reason = pcall(function(): (boolean, string?)
		return steps.commit()
	end)
	if not okCall then
		log(`[TradeCommitRun] commit errored: {ok}`)
		ok, reason = false, "failed"
	end
	local done = ok == true
	local why: string? = if done then reason else (if typeof(reason) == "string" then reason else "failed")
	act.committing = false
	local okFinish, finishErr = pcall(function()
		steps.finish(done, why)
	end)
	if not okFinish then
		log(`[TradeCommitRun] finish errored: {finishErr}`)
	end
	return done, why
end

return TradeCommitRun
