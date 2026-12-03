--!strict
-- Drone tiers (#402), same pattern as Config/Rocket tiers. Models live in
-- ReplicatedStorage.Assets.Drones.<model>. The tier follows the propulsion tech
-- (data.rocket.tech); nothing to buy. A missing model falls back to Tier1.

export type Tier = { id: string, name: string, model: string, fromTech: string? }

local Drone = {}

Drone.tiers = {
	{ id = "Tier1", name = "Scout Drone", model = "Tier1" },
	{ id = "Tier2", name = "Orbital Drone", model = "Tier2", fromTech = "OrbitalBooster" },
} :: { Tier }

Drone.fallbackModel = "Tier1"

-- the tier for a propulsion tech (data.rocket.tech; nil = the starter tech). A tech with its own
-- tier always shows it, in every chapter, once owned.
function Drone.tierFor(tech: string?): Tier
	if tech then
		for _, t in Drone.tiers do
			if t.fromTech == tech then
				return t
			end
		end
	end
	return Drone.tiers[1]
end

-- the tier after `tier` in the list (nil on the last one)
function Drone.nextTier(tier: Tier): Tier?
	for i, t in Drone.tiers do
		if t.id == tier.id then
			return Drone.tiers[i + 1]
		end
	end
	return nil
end

-- the Hangar line for the next tier, e.g. "Unlocks with Orbital Booster" (nil on the last tier).
-- `techName` maps a tech id to its display name.
function Drone.unlockText(tier: Tier, techName: (string) -> string): string?
	local nxt = Drone.nextTier(tier)
	if nxt and nxt.fromTech then
		return "Unlocks with " .. techName(nxt.fromTech)
	end
	return nil
end

local warned: { [string]: boolean } = {}

-- the model for a tier out of the Assets.Drones folder; falls back to Tier1 (warns once)
function Drone.resolveModel(drones: Instance?, tier: Tier): Model?
	if not drones then
		return nil
	end
	local m = drones:FindFirstChild(tier.model)
	if not (m and m:IsA("Model")) then
		if not warned[tier.model] then
			warned[tier.model] = true
			warn(("[Drone] Assets.Drones.%s is missing, using %s"):format(tier.model, Drone.fallbackModel))
		end
		m = drones:FindFirstChild(Drone.fallbackModel)
	end
	return if m and m:IsA("Model") then m else nil
end

return Drone
