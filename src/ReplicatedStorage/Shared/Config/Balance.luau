--!strict
-- Global tunables. Flight numbers come from the approved browser demo
-- (plan/PROGRESS.md "Approved movement numbers"), converted at 0.1 studs per
-- demo unit: the demo showed 620 units vertically, the Roblox flight camera
-- shows `flight.viewHeight` (62) studs, so the feel and proportions match.
return {
	flight = {
		origin = Vector3.new(20000, 100, 0), -- world position of altitude 0 on the flight plane (Z = origin.Z)
		accel = 125, -- studs/s^2
		drag = 2.6, -- v *= exp(-drag*dt)
		maxSpeed = 43, -- studs/s (x speed upgrade)
		thinAirAltitude = 400, -- Edge of Space starts here
		thinAirAccelMult = 0.85,
		bobAmplitude = 0.6,
		bobFrequency = 1.3,
		tiltPerSpeed = 0.013, -- rad per stud/s
		maxTilt = 0.45,
		tiltSmoothing = 8,
		halfWidth = 180, -- horizontal flight band (soft wall beyond)
		edgePush = 90,
		floor = 18, -- soft floor above the ground
		floorSpring = 10,
		ceilingSpring = 14, -- rocket limit spring
		deployAltitude = 165, -- demo: the rocket drops the drone at 1650 units (Low Sky, above the mountains)
		deploySpeed = 18,
		-- camera
		fov = 35,
		viewHeight = 62, -- studs visible vertically on the flight plane
		cameraLeadX = 0.35,
		cameraLeadY = 0.25,
		cameraSmoothing = 3.5,
	},
	beam = {
		halfAngle = 0.38, -- rad
		decayPerSecond = 0.55, -- progress lost per second off-beam
		struggleRate = 2.2, -- jerks per second for Rare+
		struggleMinRank = 3, -- Rare
		pullSpeed = 4, -- studs/s toward the drone at full progress
		batteryDrainMult = 1.6,
		swarmMultiPull = 3, -- max creatures of one swarm pulled at once
	},
	-- Epic creatures blink away while being pulled (Shared/EpicBlink). Deterministic per
	-- run seed + spawn id; the server adds the lost progress + re-grab delays to the
	-- minimum catch time.
	epicBlink = {
		rarity = "Epic", -- rarity id that blinks
		minBlinks = 1,
		maxBlinks = 2,
		thresholds = { 0.35, 0.7 }, -- pull progress that triggers blink 1, 2, ... (one per blink)
		minDistance = 11, -- studs from the drone to the blink spot
		maxDistance = 17,
		sideJitter = 0.35, -- rad of random spread around behind / left / right
		keepProgress = 0.1, -- progress left after a blink
		regrabDelay = 0.6, -- seconds it can't be beamed after a blink
		vanishTime = 0.12, -- shrink-out at the old spot (inside regrabDelay)
		appearTime = 0.28, -- pop-in at the new spot (inside regrabDelay)
		edgeMargin = 4, -- keep the spot this far inside the flight band / zone band
		minTimeFactor = 0.85, -- server: accept catches >= this x the ideal minimum (lag slack)
	},
	scanner = {
		-- true = Hidden creatures stay invisible and unbeamable until the scanner reveals them
		-- (CreatureSimClient.reveal).
		hideHidden = true,
	},
	battery = {
		lowThreshold = 0.25,
		criticalThreshold = 0.10,
	},
	spawns = {
		perHundredStuds = 12, -- active creatures per 100 studs of altitude (demo had 7; felt empty in 3D)
		queueFactor = 4, -- spawn list length = active * this (catches activate the next one)
		swarmMin = 3,
		swarmMax = 5,
		skittishRadius = 17,
		skittishTriggerSpeed = 12, -- drone faster than this scares Skittish creatures
		skittishDartSpeed = 20,
	},
	rocket = {
		-- max altitude (studs in the chapter's flight column) at engine level 1 and max
		altitude = {
			[1] = { min = 260, max = 600 },
			[2] = { min = 260, max = 600 },
		},
	},
	-- re-entry descent after Recall (#67, Stage 1 feedback #7): the drone glides home nose-down at a
	-- steady speed (600 studs ≈ 25 s), the player steers left/right to dodge; no catching, no
	-- battery drain (the server stops the battery clock at Recall, StartReturn)
	-- Recall / battery tow exit (#357, replaces the steered descent): the camera holds still, the
	-- drone dives down out of the frame with a re-entry glow, the launch clouds cover the screen,
	-- the world is swapped behind them and they part on the base. Total ~3.05 s, then the results card.
	reentry = {
		diveSeconds = 1.1, -- the dive before the clouds come in
		diveStartSpeed = 22, -- studs/s down at Recall...
		diveAccel = 70, -- ...speeding up by this much per second (out of the frame in ~0.7 s)
		heatPeak = 0.7, -- share of the dive at which the re-entry glow is full
		coverSeconds = 1.0, -- clouds slide in until the screen is covered
		holdSeconds = 0.25, -- at least this long fully covered (the world swap happens here)
		revealSeconds = 0.7, -- clouds part on the base
		maxSeconds = 10, -- safety: close the run even if something stalls
	},
	expedition = {
		-- seconds between launch and battery start on an ungraded launch (the timing report never
		-- landed): countdown 3 + minigame timeout 4 + Rocket.ascentSeconds 7 + 1 slack (#353)
		deployGrace = 15,
		batteryGrace = 6, -- extra seconds before the server assumes the battery died
		timeoutExtra = 60, -- server force-ends a run this long after the battery must be empty
		minCatchGap = 0.25,
		resistGapFactor = 0.85, -- min seconds between catches >= resist / beamStrength * this (lag slack, like epicBlink.minTimeFactor)
		-- reachability (Shared/RunBounds): highest altitude after t seconds =
		-- deployAltitude + maxSpeed * speedMult * reachSpeedSlack * t + reachSlackStuds
		reachSpeedSlack = 1.1,
		reachSlackStuds = 15, -- bobbing, frame steps, creatures drifting a little below their zone
	},
	sizes = {
		enabled = true, -- size roll (plan/02_CONTENT.md §1d) — confirm with user in Stage 6
		list = {
			{ id = "Tiny", mult = 0.8, weight = 15 },
			{ id = "Normal", mult = 1, weight = 67.9 },
			{ id = "Big", mult = 1.3, weight = 15 },
			{ id = "Huge", mult = 1.8, weight = 2 },
			{ id = "Colossal", mult = 3, weight = 0.1 },
		},
	},
	economy = {
		incomeDivisor = 600, -- income/sec = value / 600
		boostSlotIncomeMult = 2,
		offlineRate = 0.5,
		offlineCapSeconds = 2 * 3600,
		maxBoostMult = 4, -- overall cap on (aquarium x research x Coin potion) for income and for sales; High Demand comes on top
		towFee = 0.15,
		explodeKeepFraction = 0.5,
		stageMult = { 1, 2.5, 6, 14 },
		startingCoins = 0,
	},
	launch = {
		cooldownSeconds = 20,
		perfectAltitudeBonus = 0.10,
		badAltitudePenalty = 0.10,
		perfectBatteryBonus = 0.05, -- Perfect Launch: "+ small battery bonus" (design §3.3, #150)
	},
	luck = {
		cap = 50,
	},
	data = {
		autosaveSeconds = 90,
	},
}
