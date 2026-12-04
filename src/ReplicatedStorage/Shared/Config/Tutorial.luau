--!strict
-- First-run tutorial (Stage 10 contract #463, plan/00_GAME_DESIGN.md §14). Data only.
-- Ordered steps; data.tutorial.step = how many are done. Only `client = true` steps are reported
-- by the client (TutorialReport); every other step moves on from a ProgressEvents event
-- (Shared/TutorialRules). Old players (stats.totalRuns > 0) skip it (ProgressDataRules).

export type Step = { id: string, text: string, client: boolean? }

local Tutorial = {}

Tutorial.steps = {
	{ id = "WalkToConsole", text = "Walk to the launch console.", client = true },
	{ id = "Launch", text = "Launch your rocket! Tap when the bar hits the green." },
	{ id = "Catch3", text = "Hold the beam on 3 creatures to catch them." },
	{ id = "Recall", text = "Press Recall to fly home with your catch." },
	{ id = "SellOne", text = "Sell a creature at the Market." },
	{ id = "PlaceOne", text = "Put a creature in the Galaxy Aquarium." },
	{ id = "BuyDroneUpgrade", text = "Buy your first drone upgrade in the Hangar." },
} :: { Step }

return Tutorial
