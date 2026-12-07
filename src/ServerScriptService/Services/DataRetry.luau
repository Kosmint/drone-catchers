--!strict
-- DataRetry: the one retry/backoff helper for DataStore calls (DataService profiles, TradeStore
-- journal, #306). pcall + exponential backoff (1, 2, 4 ... 16 s). No init/start: a plain module.

local DataRetry = {}

-- Runs fn up to `attempts` times. Returns (true, result) on the first success, (false, lastError)
-- when every attempt failed. `label` goes into the warning ("[DataService] save u_1 attempt 1/3").
function DataRetry.withRetry(attempts: number, label: string, fn: () -> any): (boolean, any)
	local waitTime = 1
	local lastErr: any = nil
	for attempt = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		warn(string.format("[DataStore] %s attempt %d/%d failed: %s", label, attempt, attempts, tostring(result)))
		if attempt < attempts then
			task.wait(waitTime)
			waitTime = math.min(waitTime * 2, 16)
		end
	end
	return false, lastErr
end

return DataRetry
