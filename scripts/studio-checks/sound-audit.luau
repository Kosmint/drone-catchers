--!nocheck
-- Studio sound audit (lead-loop "Standing rules": sound audit). Run in the CLIENT DataModel during
-- Play through the Studio MCP (pass this file's text to execute_luau). It starts a logger that
-- samples every playing Sound once per second into _G.SoundAudit and returns at once.
--
-- Volumes are the Sound's own Volume (SoundGroup volumes from the player's settings are ignored).
-- Read the log later with a second execute_luau in the Client DataModel:
--   return _G.SoundAudit.report()          -- per sound: first/last second, max volume, TimeLength,
--                                           --   Looped, restarts (TimePosition jumped back)
--   return _G.SoundAudit.timeline(10)      -- the last 10 seconds, one line per second
--   _G.SoundAudit.stop()
-- Rules to check against the report:
--   * effects <= 2 s and celebrations <= 3 s of audible play;
--   * no music track as an effect;
--   * flight music: one id from launch to landing, never restarted;
--   * no footsteps ("Running") while floating in zero-g.

if _G.SoundAudit and _G.SoundAudit.stop then
	_G.SoundAudit.stop()
end

local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Players = game:GetService("Players")

local tracked = {} -- Sound -> true
local conns = {}
local function track(inst)
	if inst:IsA("Sound") then
		tracked[inst] = true
	end
end
for _, root in { workspace, SoundService, Players.LocalPlayer } do
	for _, d in root:GetDescendants() do
		track(d)
	end
	table.insert(conns, root.DescendantAdded:Connect(track))
end

local t0 = os.clock()
local seconds = {} -- [n] = { {key, vol, pos} }
local stats = {} -- key -> { first, last, maxVol, len, looped, restarts, lastPos, where }
local acc = 0
local running = true

table.insert(
	conns,
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < 1 then
			return
		end
		acc = 0
		local n = math.floor(os.clock() - t0 + 0.5)
		local row = {}
		for s in tracked do
			if not s.Parent then
				tracked[s] = nil
			elseif s.IsPlaying then
				-- the Sound's own volume: the player's settings may mute a whole SoundGroup (e.g. music
				-- off), and the audit must still see what would play
				local vol = s.Volume
				if vol > 0.001 then
					local id = string.match(s.SoundId, "%d+") or s.SoundId
					local key = id .. "@" .. s.Name
					table.insert(row, ("%s v=%.2f t=%.1f"):format(key, vol, s.TimePosition))
					local st = stats[key]
					if not st then
						st = {
							first = n,
							last = n,
							maxVol = vol,
							len = s.TimeLength,
							looped = s.Looped,
							restarts = 0,
							lastPos = s.TimePosition,
							where = s.Parent:GetFullName(),
							playedSeconds = 0,
						}
						stats[key] = st
					end
					st.last = n
					st.playedSeconds += 1
					st.maxVol = math.max(st.maxVol, vol)
					st.len = s.TimeLength
					-- a jump back that isn't a loop wrap = a restart
					if s.TimePosition + 0.5 < st.lastPos and not (s.Looped and st.lastPos > s.TimeLength - 2) then
						st.restarts += 1
					end
					st.lastPos = s.TimePosition
				end
			end
		end
		table.sort(row)
		seconds[n] = row
	end)
)

_G.SoundAudit = {
	stop = function()
		running = false
		for _, c in conns do
			c:Disconnect()
		end
	end,
	report = function()
		local keys = {}
		for k in stats do
			table.insert(keys, k)
		end
		table.sort(keys, function(a, b)
			return stats[a].first < stats[b].first
		end)
		local out = {
			("sound audit: %d s, %d sounds, running=%s"):format(math.floor(os.clock() - t0), #keys, tostring(running)),
		}
		for _, k in keys do
			local st = stats[k]
			table.insert(
				out,
				("%s | audible %d s (t%d-%d) | maxVol %.2f | len %.1f | looped %s | restarts %d | %s"):format(
					k,
					st.playedSeconds,
					st.first,
					st.last,
					st.maxVol,
					st.len,
					tostring(st.looped),
					st.restarts,
					st.where
				)
			)
		end
		return table.concat(out, "\n")
	end,
	timeline = function(last)
		local now = math.floor(os.clock() - t0)
		local out = {}
		for n = math.max(0, now - (last or 10)), now do
			if seconds[n] then
				table.insert(out, n .. ": " .. table.concat(seconds[n], " | "))
			end
		end
		return table.concat(out, "\n")
	end,
	stats = stats,
}
return "sound audit started"
