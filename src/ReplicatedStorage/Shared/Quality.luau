--!strict
-- Quality (client module, Stage 7 #279): exposes the active graphics quality tier
-- ("low" | "mid" | "high") derived from UserSettings().GameSettings.SavedQualityLevel,
-- plus automatic frame-time step-down when SavedQualityLevel is Automatic.
--
-- API:
--   Quality.tier() -> "low" | "mid" | "high"
--   Quality.Changed -> Signal (fires with the new tier)
--   Quality.isLow(), Quality.allowOptionalLights(), Quality.allowNearClouds(),
--   Quality.allowAmbientHighlights(), Quality.particleRate(rate), Quality.particleBurst(n),
--   Quality.maxAquariumIdle()

local Shared = script.Parent
local QualityRules = require(Shared.QualityRules)
local Signal = require(Shared.Util.Signal)

export type Tier = QualityRules.Tier

local Quality = {}
Quality.Changed = Signal.new()

local okRun, runSvc = pcall(function(): RunService
	return game:GetService("RunService")
end)
local RunService: RunService? = if okRun then runSvc else nil

local okInput, inputSvc = pcall(function(): UserInputService
	return game:GetService("UserInputService")
end)
local UserInputService: UserInputService? = if okInput then inputSvc else nil

local function isTouchOnly(): boolean
	if not UserInputService then
		return false
	end
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

local function readSavedLevel(): (number, UserGameSettings?)
	local ok, settingsObj = pcall(function(): UserGameSettings
		return UserSettings():GetService("UserGameSettings")
	end)
	if ok and settingsObj then
		local okLvl, lvl = pcall(function(): Enum.SavedQualitySetting
			return settingsObj.SavedQualityLevel
		end)
		if okLvl and lvl then
			return lvl.Value, settingsObj
		end
		return 0, settingsObj
	end
	return 0, nil
end

local isClient = false
if RunService then
	local okClient, val = pcall(function(): boolean
		return (RunService :: RunService):IsClient()
	end)
	isClient = okClient and val == true
end

local tracker: QualityRules.Tracker
if isClient and RunService then
	local rs = RunService
	local touchOnly = isTouchOnly()
	local levelValue, gameSettings = readSavedLevel()
	tracker = QualityRules.newTracker(levelValue, touchOnly)

	local stepConn: RBXScriptConnection? = nil
	local function syncStepper()
		local need = tracker.isAuto and tracker.tier ~= "low"
		if need and not stepConn then
			stepConn = rs.Heartbeat:Connect(function(dt: number)
				if QualityRules.step(tracker, dt) then
					syncStepper()
					Quality.Changed:Fire(tracker.tier)
				end
			end)
		elseif not need and stepConn then
			stepConn:Disconnect()
			stepConn = nil
		end
	end

	syncStepper()

	if gameSettings then
		pcall(function()
			gameSettings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(function()
				local okLvl, lvl = pcall(function(): Enum.SavedQualitySetting
					return gameSettings.SavedQualityLevel
				end)
				if okLvl and lvl then
					local changed = QualityRules.onSavedLevel(tracker, lvl.Value, isTouchOnly())
					syncStepper()
					if changed then
						Quality.Changed:Fire(tracker.tier)
					end
				end
			end)
		end)
	end
else
	tracker = QualityRules.newTracker(10, false)
end

function Quality.tier(): Tier
	return tracker.tier
end

function Quality.isLow(): boolean
	return tracker.tier == "low"
end

function Quality.allowOptionalLights(): boolean
	return QualityRules.allowOptionalLights(tracker.tier)
end

function Quality.allowNearClouds(): boolean
	return QualityRules.allowNearClouds(tracker.tier)
end

function Quality.allowAmbientHighlights(): boolean
	return QualityRules.allowAmbientHighlights(tracker.tier)
end

function Quality.particleRate(baseRate: number): number
	return QualityRules.particleRate(baseRate, tracker.tier)
end

function Quality.particleBurst(baseCount: number): number
	return QualityRules.particleBurst(baseCount, tracker.tier)
end

function Quality.maxAquariumIdle(): number?
	return QualityRules.maxAquariumIdle(tracker.tier)
end

return Quality
