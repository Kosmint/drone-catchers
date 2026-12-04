--!strict
-- Quality (client module, Stage 7 #279): exposes the active graphics quality tier
-- ("low" | "mid" | "high") derived from UserSettings().GameSettings.SavedQualityLevel,
-- plus automatic frame-time step-down when SavedQualityLevel is Automatic.
--
-- API:
--   Quality.tier() -> "low" | "mid" | "high"
--   Quality.Changed -> Signal (fires with the new tier)
--   Quality.isLow(), Quality.allowOptionalLights(), Quality.allowNearClouds(), Quality.allowPostFx(),
--   Quality.allowAmbientHighlights(), Quality.particleRate(rate), Quality.particleBurst(n),
--   Quality.maxAquariumIdle(), Quality.highlightBudget(),
--   Quality.reportHighlights(source, distSqs, alwaysOn?), Quality.highlightCutoff(),
--   Quality.markDataLoaded()
--   Studio only: workspace attribute "QualityOverride" = "low" | "mid" | "high" forces a tier.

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
	return UserInputService.TouchEnabled
		and not (UserInputService.KeyboardEnabled or UserInputService.MouseEnabled or UserInputService.GamepadEnabled)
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
local override: Tier? = nil -- Studio-only test override (workspace attribute "QualityOverride")

local function effectiveTier(): Tier
	return override or tracker.tier
end

local dataLoaded = false
local armHook: (() -> ())? = nil

local lastTier: Tier
local function announce()
	local tier: Tier = effectiveTier()
	if tier ~= lastTier then
		lastTier = tier
		print("[Quality] tier ->", tier)
		Quality.Changed:Fire(tier)
	end
end

if isClient and RunService then
	local rs = RunService
	local levelValue, gameSettings = readSavedLevel()
	tracker = QualityRules.newTracker(levelValue, isTouchOnly())
	lastTier = tracker.tier

	local stepConn: RBXScriptConnection? = nil
	local function syncStepper()
		local need = QualityRules.needsStepper(tracker)
		if need and not stepConn then
			stepConn = rs.Heartbeat:Connect(function(dt: number)
				if QualityRules.step(tracker, dt) then
					syncStepper()
					announce()
				end
			end)
		elseif not need and stepConn then
			stepConn:Disconnect()
			stepConn = nil
		end
	end

	syncStepper()

	-- the stepper counts nothing until the game has loaded and the first data snapshot arrived
	-- (Quality.markDataLoaded), then waits QualityRules.GRACE_SECONDS more
	local function tryArm()
		if dataLoaded and not tracker.armed and game:IsLoaded() then
			QualityRules.arm(tracker)
		end
	end
	armHook = tryArm
	if not game:IsLoaded() then
		game.Loaded:Once(tryArm)
	end

	if gameSettings then
		pcall(function()
			gameSettings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(function()
				local okLvl, lvl = pcall(function(): Enum.SavedQualitySetting
					return gameSettings.SavedQualityLevel
				end)
				if okLvl and lvl then
					QualityRules.onSavedLevel(tracker, lvl.Value, isTouchOnly())
					syncStepper()
					announce()
				end
			end)
		end)
	end

	-- Studio-only: SavedQualityLevel can't be set from tests, so workspace:SetAttribute("QualityOverride",
	-- "low" | "mid" | "high") forces a tier (any other value clears it).
	local okStudio, studio = pcall(function(): boolean
		return rs:IsStudio()
	end)
	if okStudio and studio then
		local function readOverride()
			override = QualityRules.parseOverride(workspace:GetAttribute("QualityOverride"))
			announce()
		end
		workspace:GetAttributeChangedSignal("QualityOverride"):Connect(readOverride)
		override = QualityRules.parseOverride(workspace:GetAttribute("QualityOverride"))
		lastTier = effectiveTier()
	end
	print("[Quality] tier ->", lastTier)
else
	tracker = QualityRules.newTracker(10, false)
	lastTier = tracker.tier
end

-- Called once the client's first data snapshot has arrived (DataController.Loaded).
function Quality.markDataLoaded()
	dataLoaded = true
	if armHook then
		armHook()
	end
end

function Quality.tier(): Tier
	return effectiveTier()
end

function Quality.isLow(): boolean
	return effectiveTier() == "low"
end

function Quality.allowOptionalLights(): boolean
	return QualityRules.allowOptionalLights(effectiveTier())
end

function Quality.allowNearClouds(): boolean
	return QualityRules.allowNearClouds(effectiveTier())
end

function Quality.allowPostFx(): boolean
	return QualityRules.allowPostFx(effectiveTier())
end

function Quality.allowAmbientHighlights(): boolean
	return QualityRules.allowAmbientHighlights(effectiveTier())
end

function Quality.particleRate(baseRate: number): number
	return QualityRules.particleRate(baseRate, effectiveTier())
end

function Quality.particleBurst(baseCount: number): number
	return QualityRules.particleBurst(baseCount, effectiveTier())
end

function Quality.maxAquariumIdle(): number?
	return QualityRules.maxAquariumIdle(effectiveTier())
end

-- Ambient outlines allowed in total (aquarium + base + flight), nearest first.
function Quality.highlightBudget(): number
	return QualityRules.highlightBudget(effectiveTier())
end

-- Shared outline budget (aquarium + base + flight). A source reports the squared distances of its
-- ambient outline candidates (an empty list when it has none) and how many always-on Highlights
-- it shows outside the budget (drone, catch targets / intake, the selected aquarium creature, and
-- own buddies in flight on mid/high only; on low they have no outline). The ambient budget shrinks so the total stays under Roblox's 31 cap. A
-- source that stops reporting (e.g. flight after landing) drops out after HIGHLIGHT_STALE seconds.
local HIGHLIGHT_STALE = 1
local highlightSources: { [string]: { number } } = {}
local highlightAlwaysOn: { [string]: number } = {}
local highlightReportedAt: { [string]: number } = {}
local freshSources: { [string]: { number } } = {}
local cutoffScratch: { number } = {}

function Quality.reportHighlights(source: string, distSqs: { number }, alwaysOn: number?)
	local list = highlightSources[source]
	if not list then
		list = {}
		highlightSources[source] = list
	end
	table.clear(list)
	table.move(distSqs, 1, #distSqs, 1, list)
	highlightAlwaysOn[source] = alwaysOn or 0
	highlightReportedAt[source] = os.clock()
end

-- Squared-distance cutoff: a candidate is outlined when `distSq < cutoff`; -1 = none.
function Quality.highlightCutoff(): number
	local now = os.clock()
	local alwaysOn = 0
	table.clear(freshSources)
	for source, list in highlightSources do
		if now - (highlightReportedAt[source] or 0) <= HIGHLIGHT_STALE then
			freshSources[source] = list
			alwaysOn += highlightAlwaysOn[source] or 0
		end
	end
	local budget = QualityRules.ambientBudget(Quality.highlightBudget(), alwaysOn)
	return QualityRules.highlightCutoff(freshSources, budget, cutoffScratch)
end

return Quality
