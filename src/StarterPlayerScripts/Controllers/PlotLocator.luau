--!strict
-- PlotLocator (Stage 5 #189): finds the local player's own base (plot).
--   PlotLocator.root(): Instance?   Workspace.Plots["<PlotIndex>"], else Workspace.Base (Studio
--                                   edit mode / before plots exist), else nil
--   PlotLocator.owns(inst): boolean inst is part of the local player's base
--   PlotLocator.Changed(root)       fires when root() changes (PlotIndex attribute, the plot model
--                                   appearing/leaving, Workspace.Base appearing); streaming-safe:
--                                   listeners should (re)scan root when it fires
-- Plots run along +X (BaseService / Shared/PlotRules): index i at x = (i-1) * Base.plotSpacing.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local PlotRules = require(Shared.PlotRules)
local Signal = require(Shared.Util.Signal)

local player = Players.LocalPlayer

local PlotLocator = {}

PlotLocator.Changed = Signal.new() -- (root: Instance?)

function PlotLocator.index(): number?
	return PlotRules.index(player:GetAttribute("PlotIndex"))
end

function PlotLocator.root(): Instance?
	local index = PlotLocator.index()
	if index then
		local plots = workspace:FindFirstChild("Plots")
		local plot = plots and plots:FindFirstChild(tostring(index))
		if plot then
			return plot
		end
	end
	return workspace:FindFirstChild("Base")
end

function PlotLocator.owns(inst: Instance): boolean
	local root = PlotLocator.root()
	return root ~= nil and (inst == root or inst:IsDescendantOf(root))
end

local last: Instance? = PlotLocator.root()
local pending = false

-- deferred so several events in one frame (folder + plot + attribute) fire Changed once
local function check()
	if pending then
		return
	end
	pending = true
	task.defer(function()
		pending = false
		local root = PlotLocator.root()
		if root ~= last then
			last = root
			PlotLocator.Changed:Fire(root)
		end
	end)
end

local plotsConns: { RBXScriptConnection } = {}
local function watchPlots(folder: Instance?)
	for _, c in plotsConns do
		c:Disconnect()
	end
	table.clear(plotsConns)
	if folder then
		table.insert(plotsConns, folder.ChildAdded:Connect(check))
		table.insert(plotsConns, folder.ChildRemoved:Connect(check))
	end
	check()
end

player:GetAttributeChangedSignal("PlotIndex"):Connect(check)
workspace.ChildAdded:Connect(function(child: Instance)
	if child.Name == "Plots" then
		watchPlots(child)
	elseif child.Name == "Base" then
		check()
	end
end)
workspace.ChildRemoved:Connect(function(child: Instance)
	if child.Name == "Plots" then
		watchPlots(workspace:FindFirstChild("Plots"))
	elseif child.Name == "Base" then
		check()
	end
end)
watchPlots(workspace:FindFirstChild("Plots"))

return PlotLocator
