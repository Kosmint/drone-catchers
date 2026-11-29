--!strict
-- CreatureLook (#236): the evolution-stage look of a creature model cloned from
-- ReplicatedStorage.Assets.Creatures.<Id>.
--
-- Contract for the Studio templates: a Model whose PrimaryPart `Root` is anchored and invisible,
-- every other part welded to it, head toward +X, a Highlight child. The template carries the
-- Stage 1 look plus optional Folders `Stage2` and `Stage3` holding the extra parts of those
-- stages (crest, glow spots, aura, a PointLight in a `Glow` part). A Stage 3 creature shows the
-- Stage2 folder too.
--
-- apply(model, stage) removes the folders above `stage` from a fresh clone. Callers that scale
-- the model multiply their own scale by scaleFor(stage), so the stage size stacks with rarity
-- and the size roll instead of overwriting them.

local CreatureLook = {}

CreatureLook.MAX_STAGE = 3
CreatureLook.SCALE = { 1, 1.15, 1.3 }

function CreatureLook.clampStage(stage: unknown): number
	if typeof(stage) ~= "number" or stage ~= stage then
		return 1
	end
	return math.clamp(math.floor(stage :: number), 1, CreatureLook.MAX_STAGE)
end

function CreatureLook.scaleFor(stage: unknown): number
	return CreatureLook.SCALE[CreatureLook.clampStage(stage)]
end

function CreatureLook.apply(model: Model, stage: unknown)
	local s = CreatureLook.clampStage(stage)
	for n = s + 1, CreatureLook.MAX_STAGE do
		local folder = model:FindFirstChild("Stage" .. n)
		if folder then
			folder:Destroy()
		end
	end
end

return CreatureLook
