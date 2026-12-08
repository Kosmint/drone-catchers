--!nocheck
-- Studio scene check (lead, after every Studio change; .github/agents/lead-loop.md step 7).
-- Run it in the Edit DataModel through the Studio MCP: pass this file's whole text as the `code` of
-- execute_luau. It returns a report. The Studio work is not done until it says "0 errors"; paste
-- the report into the Issue's "Studio change" note.
--
-- Scope: the plot template, i.e. Workspace.Base. Ground = the visible parts of Workspace.Map.Plateau,
-- the SpawnLocation and Terrain. Blockers in (b)-(d) can be anything in Workspace.
-- Invisible parts (Transparency >= 0.95) never count as support, ground or blockers.
--  a. Support: parts that touch (0.2 studs slack) form groups; every group must reach the ground.
--     World-aligned blocks are compared by their exact box; any other pair (rotated blocks,
--     wedges, cylinders, balls, meshes, unions) is confirmed with GetPartsInPart on a slightly larger
--     copy. That uses each part's collision shape, so a mesh with Box/Hull CollisionFidelity counts
--     as its box/hull.
--     A floating group is an error with the gap under its lowest point. Things that float on purpose
--     (star points, clouds, particle holders) carry the CollectionService tag "Floating" on
--     themselves or an ancestor; the tag only exempts them from (a).
--  b. Entrance: every station (the list below plus any Base child with a part named Prompt or Sign)
--     needs an Attachment named "Entrance" on the ground at its entrance, LookVector pointing out.
--     A 12 x 10 x 12 box in front of it must hold no part of anything else. The station's own parts
--     are allowed (its own planter in its own doorway is a design choice, not checked here).
--     Small stations (humans 2026-12-08, #648): a console or kiosk whose visible parts span at most
--     10 studs across and 5 deep, measured in its Entrance's frame, gets a 6 x 8 x 6 box instead
--     (a bench is used standing right at it, not walked into like a building).
--  c. Sight lines (layout rule, humans 2026-12-01; plan/03_ART_AND_AUDIO.md "Base layout"): from the
--     spawn AND from the ramp (eye height 5: 3 studs in front of the LaunchPad's Entrance) to every
--     station's part named Sign and to its Entrance (3 studs up). Rays go to the sign's centre and
--     both ends (40 % of its width each side) and must reach the sign / the doorway; a station
--     hidden behind another building is an error. Also from the middle of each station's path to its
--     own sign. Screens tagged LeaderboardBoard must be visible from the spawn at six points each.
--  d. Paths: nothing but the path, its station and the Paths model (plaza) stands on a BasePart
--     named Path_<Station> (path width + 0.5 each side, 0.5 to 7 studs above it). Anything but a
--     world-aligned block is confirmed with its real shape (a round pad's bounding box is a square).
--  Expansions (#270): land under Workspace.Base.Expansions.<id> is checked like the rest of the base
--     (Edit shows every expansion). A station inside an expansion is found by its Prompt/Sign part;
--     it sits on its own island, so its sign is checked from its own Path_<Station> (anywhere in
--     that expansion), not from the spawn or the ramp. `<id>_Locked` (the rim pieces that stand only
--     while the land is hidden) gets the support check like everything else, but never blocks its own
--     expansion's station, path or sign: the two never exist at the same time in a live plot.
--     A free station on its own island (Workspace.Base.<Station>Island next to Workspace.Base.<Station>,
--     e.g. the Observatory) is checked from its Path_<Station> (in Workspace.Base.Paths) and from the
--     spawn and the ramp like every plaza station.
--  f. Spacing (layout rule): the footprints of any two stations (plaza and free islands; Aquarium and
--     LaunchPad included) are at least 8 studs apart. A footprint is the 2D convex hull of the
--     station's visible parts (balls and upright cylinders as circles).
--  g. Path axis (humans 2026-12-01): each station's entrance middle (its Mat, else the middle of
--     DoorJambL/DoorJambR, else its Entrance) is within 0.1 stud of the long axis of its
--     Path_<Station> and PathEdge_<Station>, and the path reaches it (stops no more than 1.5 short).
--  h. Plaza joins (humans 2026-12-01): every Path_/PathEdge_ part in Workspace.Base.Paths whose inner
--     end is near the plaza starts at least 0.3 stud inside the Plaza circle (no gap at the rim).
--  e. Creature models (#248): in every ReplicatedStorage.Assets.Creatures template, all visible
--     parts (Stage2/Stage3 extras too) must form one connected piece; a part more than 0.05 stud
--     from the rest is an error. Real shapes are used (SpecialMesh spheres as ellipsoids).
--     Deliberate floaters (sparkles, halos, aura rings) carry the "Floating" tag and are skipped.
-- The check briefly turns CanQuery on for parts that have it off (spatial queries skip those) and
-- makes copies for the geometry test; all of it runs inside a ChangeHistory recording that is
-- cancelled at the end, and is also undone by hand, so the place is left exactly as it was.

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local CollectionService = game:GetService("CollectionService")

local FLOATING_TAG = "Floating"
local TOUCH_SLACK = 0.2
local EYE = 5
local BOX = Vector3.new(12, 10, 12)
local SMALL_BOX = Vector3.new(6, 8, 6)
local SMALL_MAX = Vector2.new(10, 5) -- across x deep, in the Entrance's frame
local KNOWN_STATIONS = { "Hangar", "Workshop", "Market", "Storage", "LaunchPad", "Aquarium" }

local base = workspace:FindFirstChild("Base")
local map = workspace:FindFirstChild("Map")
local plateau = map and map:FindFirstChild("Plateau")
local spawnPart = workspace:FindFirstChild("SpawnLocation")
local paths = base and base:FindFirstChild("Paths")
local expansions = base and base:FindFirstChild("Expansions")

if not (base and plateau) then
	return "SCENE CHECK: cannot run (Workspace.Base or Workspace.Map.Plateau missing)"
end

local switched: { BasePart } = {}
local copies: { Instance } = {}

local function run(): string
	local errors: { string } = {}
	local notes: { [string]: boolean } = {}
	local seen: { [string]: number } = {}
	local function err(kind: string, msg: string)
		local key = ("[%s] %s"):format(kind, msg)
		if seen[key] then
			seen[key] += 1
		else
			seen[key] = 1
			table.insert(errors, key)
		end
	end

	local function isFloatingTagged(inst: Instance): boolean
		local cur: Instance? = inst
		while cur and cur ~= workspace do
			if CollectionService:HasTag(cur, FLOATING_TAG) then
				return true
			end
			cur = cur.Parent
		end
		return false
	end

	local function visible(p: BasePart): boolean
		return p.Transparency < 0.95
	end

	local function label(inst: Instance): string
		local names = {}
		local cur: Instance? = inst
		while cur and cur ~= workspace do
			table.insert(names, 1, cur.Name)
			cur = cur.Parent
		end
		if #names <= 3 then
			return table.concat(names, ".")
		end
		return table.concat({ names[1], names[2], names[#names - 1], names[#names] }, ".")
	end

	local function isGround(p: BasePart): boolean
		if not visible(p) then
			return false
		end
		return p == plateau or p:IsDescendantOf(plateau) or (spawnPart ~= nil and p == spawnPart)
	end

	-- half height of a (possibly rotated) part's box
	local function halfY(p: BasePart): number
		local cf, s = p.CFrame, p.Size
		return 0.5
			* (math.abs(cf.RightVector.Y) * s.X + math.abs(cf.UpVector.Y) * s.Y + math.abs(cf.LookVector.Y) * s.Z)
	end

	-- a block whose axes line up with the world: its box is exactly what the box query sees
	local function isAlignedBlock(p: BasePart): boolean
		if not (p.ClassName == "Part" and (p :: Part).Shape == Enum.PartType.Block) then
			return false
		end
		local function axis(v: Vector3): boolean
			return math.max(math.abs(v.X), math.abs(v.Y), math.abs(v.Z)) > 0.999
		end
		return axis(p.CFrame.RightVector) and axis(p.CFrame.UpVector)
	end

	-- real-geometry contact for everything else: a copy of `p` grown by the slack
	local function preciseTouch(p: BasePart, q: BasePart): boolean
		if isAlignedBlock(p) and isAlignedBlock(q) then
			return true -- the box query was already exact
		end
		local archivable = p.Archivable
		p.Archivable = true
		local probe = p:Clone()
		p.Archivable = archivable
		if not probe then
			return true -- can't test the shape: count it as touching rather than abort the check
		end
		for _, c in probe:GetChildren() do
			c:Destroy()
		end
		probe.Size = p.Size + Vector3.one * (TOUCH_SLACK * 2)
		probe.CFrame = p.CFrame
		probe.Anchored = true
		probe.CanQuery = true
		probe.Transparency = 1
		probe.Parent = workspace
		table.insert(copies, probe)
		local params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { q }
		local hit = #workspace:GetPartsInPart(probe, params) > 0
		probe:Destroy()
		return hit
	end

	----------------------------------------------------------------------------
	-- a. support
	----------------------------------------------------------------------------
	local parts: { BasePart } = {}
	local index: { [BasePart]: number } = {}
	for _, d in base:GetDescendants() do
		if d:IsA("BasePart") and visible(d) and not isFloatingTagged(d) then
			table.insert(parts, d)
			index[d] = #parts
		end
	end
	local parent: { number } = {}
	for i = 1, #parts do
		parent[i] = i
	end
	local function find(i: number): number
		while parent[i] ~= i do
			parent[i] = parent[parent[i]]
			i = parent[i]
		end
		return i
	end

	local grounded: { [number]: boolean } = {}
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	overlap.FilterDescendantsInstances = { base, plateau, spawnPart }
	local terrainRay = RaycastParams.new()
	terrainRay.FilterType = Enum.RaycastFilterType.Include
	terrainRay.FilterDescendantsInstances = { workspace.Terrain }
	for i, p in parts do
		for _, q in workspace:GetPartBoundsInBox(p.CFrame, p.Size + Vector3.one * (TOUCH_SLACK * 2), overlap) do
			if q ~= p then
				local j = index[q]
				if j then
					if find(i) ~= find(j) and preciseTouch(p, q) then
						parent[find(i)] = find(j)
					end
				elseif not grounded[i] and isGround(q) and preciseTouch(p, q) then
					grounded[i] = true
				end
			end
		end
		if not grounded[i] then
			local bottom = p.Position - Vector3.new(0, halfY(p) - 0.05, 0)
			local t = workspace:Raycast(bottom, Vector3.new(0, -(TOUCH_SLACK + 0.1), 0), terrainRay)
			if t then
				grounded[i] = true
			end
		end
	end
	local groupGrounded: { [number]: boolean } = {}
	for i in grounded do
		groupGrounded[find(i)] = true
	end
	local groups: { [number]: { BasePart } } = {}
	for i, p in parts do
		local r = find(i)
		if not groupGrounded[r] then
			groups[r] = groups[r] or {}
			table.insert(groups[r], p)
		end
	end
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	for _, list in groups do
		local lowest, lowestY = list[1], math.huge
		for _, p in list do
			local y = p.Position.Y - halfY(p)
			if y < lowestY then
				lowest, lowestY = p, y
			end
		end
		rayParams.FilterDescendantsInstances = list
		local from = Vector3.new(lowest.Position.X, lowestY, lowest.Position.Z)
		local down = workspace:Raycast(from, Vector3.new(0, -500, 0), rayParams)
		err(
			"floating",
			("%s (%d part%s) at %s: %s"):format(
				label(lowest),
				#list,
				if #list == 1 then "" else "s",
				tostring(Vector3.new(math.floor(from.X), math.floor(from.Y), math.floor(from.Z))),
				if down
					then ("%.1f studs above %s"):format((from - down.Position).Magnitude, label(down.Instance))
					else "nothing below"
			)
		)
	end

	----------------------------------------------------------------------------
	-- stations
	----------------------------------------------------------------------------
	local stations: { Instance } = {}
	local isStation: { [Instance]: boolean } = {}
	for _, name in KNOWN_STATIONS do
		local st = base:FindFirstChild(name)
		if st then
			table.insert(stations, st)
			isStation[st] = true
		else
			notes[name .. " not found in Workspace.Base"] = true
		end
	end
	local function hasStationPart(child: Instance): boolean
		local prompt = child:FindFirstChild("Prompt", true)
		local sign = child:FindFirstChild("Sign", true)
		return (prompt ~= nil and prompt:IsA("BasePart")) or (sign ~= nil and sign:IsA("BasePart"))
	end
	for _, child in base:GetChildren() do
		if not isStation[child] and child ~= paths and child ~= expansions and hasStationPart(child) then
			table.insert(stations, child)
			isStation[child] = true
		end
	end
	-- stations on expansion land: a direct child of Expansions.<id> with a Prompt or Sign part
	local expansionOf: { [Instance]: Instance } = {}
	if expansions then
		for _, land in expansions:GetChildren() do
			if string.sub(land.Name, -7) ~= "_Locked" then
				for _, child in land:GetChildren() do
					if child:IsA("Model") and hasStationPart(child) then
						table.insert(stations, child)
						isStation[child] = true
						expansionOf[child] = land
					end
				end
			end
		end
	end

	-- an expansion station's own `<id>_Locked` sibling is never there together with it
	local function withLocked(st: Instance, list: { Instance }): { Instance }
		local land = expansionOf[st]
		local locked = land and expansions and expansions:FindFirstChild(land.Name .. "_Locked")
		if locked then
			table.insert(list, locked)
		end
		return list
	end

	-- blockers: anything visible in Workspace except the ground under the boxes and invisible parts
	local excludeAlways: { Instance } = { workspace.Terrain }
	for _, d in workspace:GetDescendants() do
		if d:IsA("BasePart") and not visible(d) then
			table.insert(excludeAlways, d)
		end
	end
	local function blockerParams(extra: { Instance }): OverlapParams
		local list = table.clone(excludeAlways)
		for _, e in extra do
			table.insert(list, e)
		end
		local params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = list
		return params
	end

	----------------------------------------------------------------------------
	-- b. entrances
	----------------------------------------------------------------------------
	local entrances = 0
	for _, st in stations do
		local att: Attachment? = nil
		for _, d in st:GetDescendants() do
			if d:IsA("Attachment") and d.Name == "Entrance" then
				att = d
				break
			end
		end
		if not att then
			err("entrance", st.Name .. " has no Entrance attachment")
		else
			entrances += 1
			-- the station's own size in its Entrance's frame: across (X) and deep (Z)
			local frame = att.WorldCFrame
			local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
			for _, d in st:GetDescendants() do
				if d:IsA("BasePart") and visible(d) then
					local h = d.Size / 2
					for _, sx in { -1, 1 } do
						for _, sy in { -1, 1 } do
							for _, sz in { -1, 1 } do
								local c = frame:PointToObjectSpace(d.CFrame * Vector3.new(sx * h.X, sy * h.Y, sz * h.Z))
								minX, maxX = math.min(minX, c.X), math.max(maxX, c.X)
								minZ, maxZ = math.min(minZ, c.Z), math.max(maxZ, c.Z)
							end
						end
					end
				end
			end
			-- no visible part leaves the extents at +/-inf: never "small" then
			local small = maxX >= minX and maxX - minX <= SMALL_MAX.X and maxZ - minZ <= SMALL_MAX.Y
			local box = if small then SMALL_BOX else BOX
			if small then
				local note = ("%s: small station (%.1f x %.1f), %d x %d x %d entrance box"):format(
					st.Name,
					maxX - minX,
					maxZ - minZ,
					SMALL_BOX.X,
					SMALL_BOX.Y,
					SMALL_BOX.Z
				)
				notes[note] = true
			end
			local cf = frame * CFrame.new(0, 0.6 + box.Y / 2, -box.Z / 2)
			local params = blockerParams(withLocked(st, { st, paths, plateau }))
			for _, q in workspace:GetPartBoundsInBox(cf, box, params) do
				err("entrance", ("%s: %s stands in front of the entrance"):format(st.Name, label(q)))
			end
		end
	end

	----------------------------------------------------------------------------
	-- c. sight lines to station signs
	----------------------------------------------------------------------------
	local sightParams = RaycastParams.new()
	sightParams.FilterType = Enum.RaycastFilterType.Exclude
	sightParams.FilterDescendantsInstances = excludeAlways
	local function sight(from: Vector3, st: Instance, fromLabel: string)
		local sign = st:FindFirstChild("Sign", true)
		if not (sign and sign:IsA("BasePart")) then
			notes[st.Name .. " has no part named Sign: sight lines skipped"] = true
			return
		end
		if not visible(sign) then
			notes[st.Name .. ": its Sign part is invisible, so only blockers in front of it are checked"] = true
		end
		-- centre and both ends: a board can clip one end of a wide sign while the centre stays clear
		-- the width is the longer horizontal side (X normally, Z for a sign built turned)
		local along = if sign.Size.X >= sign.Size.Z
			then Vector3.new(sign.Size.X, 0, 0)
			else Vector3.new(0, 0, sign.Size.Z)
		local params = sightParams
		if expansionOf[st] then
			params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = withLocked(st, table.clone(excludeAlways))
		end
		for _, fx in { 0, -0.4, 0.4 } do
			local pt = sign.CFrame:PointToWorldSpace(along * fx)
			local hit = workspace:Raycast(from, pt - from, params)
			if hit and hit.Instance ~= sign and not hit.Instance:IsDescendantOf(sign) then
				err("sight", ("%s → %s sign: blocked by %s"):format(fromLabel, st.Name, label(hit.Instance)))
			end
		end
	end
	-- boards meant to be read from the spawn (parts tagged LeaderboardBoard): six points on each
	-- screen must be visible from the spawn eye
	local boardCount = 0
	if spawnPart then
		local eye = spawnPart.Position + Vector3.new(0, EYE, 0)
		for _, screen in CollectionService:GetTagged("LeaderboardBoard") do
			if screen:IsA("BasePart") and screen:IsDescendantOf(workspace) then
				boardCount += 1
				local owner: Instance = screen.Parent or screen
				local params = RaycastParams.new()
				params.FilterType = Enum.RaycastFilterType.Exclude
				params.FilterDescendantsInstances = excludeAlways
				for _, fx in { -0.35, 0, 0.35 } do
					for _, fy in { -0.3, 0.2 } do
						local pt =
							screen.CFrame:PointToWorldSpace(Vector3.new(fx * screen.Size.X, fy * screen.Size.Y, 0))
						local hit = workspace:Raycast(eye, pt - eye, params)
						if hit and hit.Instance ~= screen and not hit.Instance:IsDescendantOf(screen) then
							err("sight", ("spawn → %s screen: blocked by %s"):format(owner.Name, label(hit.Instance)))
						end
					end
				end
			end
		end
	end
	notes[("%d LeaderboardBoard screen(s) checked from the spawn"):format(boardCount)] = true

	-- the ramp eye: 3 studs in front of the LaunchPad's Entrance, eye height
	local rampEye: Vector3? = nil
	local launchPad = base:FindFirstChild("LaunchPad")
	local lpEntrance = launchPad and launchPad:FindFirstChild("Entrance", true)
	if lpEntrance and lpEntrance:IsA("Attachment") then
		rampEye = lpEntrance.WorldPosition + lpEntrance.WorldCFrame.LookVector * 3 + Vector3.new(0, EYE, 0)
	else
		notes["LaunchPad has no Entrance attachment: ramp sight lines skipped"] = true
	end
	-- the doorway (Entrance + 3 up) must be in plain view too, not only the sign
	local function sightEntrance(from: Vector3, st: Instance, fromLabel: string)
		local ent = st:FindFirstChild("Entrance", true)
		if not (ent and ent:IsA("Attachment")) then
			return
		end
		local to = ent.WorldPosition + Vector3.new(0, 3, 0)
		local hit = workspace:Raycast(from, to - from, sightParams)
		if hit and not hit.Instance:IsDescendantOf(st) and (to - hit.Position).Magnitude > 1.5 then
			err("sight", ("%s → %s entrance: blocked by %s"):format(fromLabel, st.Name, label(hit.Instance)))
		end
	end

	for _, st in stations do
		local land = expansionOf[st]
		-- a free station on its own island (Workspace.Base.<Station>Island, e.g. the Observatory, #286)
		-- is also read from its own Path_<Station>
		local ownIsland = base:FindFirstChild(st.Name .. "Island")
		if not land then
			if spawnPart then
				local eye = spawnPart.Position + Vector3.new(0, EYE, 0)
				sight(eye, st, "spawn")
				sightEntrance(eye, st, "spawn")
			end
			-- the ramp eye stands at the LaunchPad itself: skip only that pair
			if rampEye and st ~= launchPad then
				sight(rampEye, st, "ramp")
				sightEntrance(rampEye, st, "ramp")
			end
		end
		local path = if land
			then land:FindFirstChild("Path_" .. st.Name, true)
			else paths and paths:FindFirstChild("Path_" .. st.Name)
		if land and not (path and path:IsA("BasePart")) then
			err("sight", ("%s on %s has no Path_%s part to check its sign from"):format(st.Name, land.Name, st.Name))
		elseif ownIsland and not (path and path:IsA("BasePart")) then
			err(
				"sight",
				("%s on its own island has no Paths.Path_%s part to check its sign from"):format(st.Name, st.Name)
			)
		end
		if ownIsland then
			notes[st.Name .. ": own island, its sign is also checked from Path_" .. st.Name] = true
		end
		if path and path:IsA("BasePart") then
			sight(path.Position + Vector3.new(0, EYE, 0), st, "Path_" .. st.Name)
		end
	end

	----------------------------------------------------------------------------
	-- d. nothing stands on a path
	----------------------------------------------------------------------------
	-- { path, its station (nil for plaza paths: looked up by name) }
	local pathParts: { { any } } = {}
	if paths then
		for _, d in paths:GetDescendants() do
			table.insert(pathParts, { d, nil })
		end
	end
	for st, land in expansionOf do
		local pth = land:FindFirstChild("Path_" .. st.Name, true)
		if pth then
			table.insert(pathParts, { pth, st })
		end
	end
	do
		for _, pair in pathParts do
			local path, ownStation = pair[1], pair[2]
			if string.sub(path.Name, 1, 5) == "Path_" then
				if not path:IsA("BasePart") then
					notes[path.Name .. " is not a BasePart: path check skipped"] = true
				else
					local st = ownStation or base:FindFirstChild(string.sub(path.Name, 6))
					-- the margin goes on the short horizontal side (the width)
					local s = path.Size
					local size = if s.X <= s.Z then Vector3.new(s.X + 1, 6.5, s.Z) else Vector3.new(s.X, 6.5, s.Z + 1)
					local cf = path.CFrame * CFrame.new(0, s.Y / 2 + 0.5 + size.Y / 2, 0)
					local extra: { Instance } = { plateau }
					if paths then
						table.insert(extra, paths)
					end
					if st then
						table.insert(extra, st)
					end
					if ownStation then
						-- an expansion path: its own trims (PathTrim) and its land's _Locked sibling
						withLocked(ownStation, extra)
						for _, sib in (path.Parent :: Instance):GetChildren() do
							if sib.Name == "PathTrim" then
								table.insert(extra, sib)
							end
						end
					end
					-- the box query sees a part's bounding box (a round pad's square corners); confirm
					-- every other shape against a box probe with its real collision geometry
					local probe: Part? = nil
					for _, q in workspace:GetPartBoundsInBox(cf, size, blockerParams(extra)) do
						local real = isAlignedBlock(q) and isAlignedBlock(path)
						if not real then
							if not probe then
								local pr = Instance.new("Part")
								pr.Anchored = true
								pr.CanCollide = false
								pr.Transparency = 1
								pr.Size = size
								pr.CFrame = cf
								pr.Parent = workspace
								table.insert(copies, pr)
								probe = pr
							end
							local only = OverlapParams.new()
							only.FilterType = Enum.RaycastFilterType.Include
							only.FilterDescendantsInstances = { q }
							real = #workspace:GetPartsInPart(probe :: Part, only) > 0
						end
						if real then
							err("path", ("%s stands on %s"):format(label(q), path.Name))
						end
					end
					if probe then
						probe:Destroy()
					end
				end
			end
		end
	end

	----------------------------------------------------------------------------
	-- f. spacing: station footprints at least MIN_GAP apart (plaza + free islands)
	----------------------------------------------------------------------------
	local MIN_GAP = 8
	-- 2D points of a part's footprint: a circle for balls and upright cylinders, else its 4 corners
	local function footPoints(p: BasePart, out: { Vector2 })
		local cf, h = p.CFrame, p.Size / 2
		local isBall = p:IsA("Part") and (p :: Part).Shape == Enum.PartType.Ball
		local isUprightCyl = p:IsA("Part")
			and (p :: Part).Shape == Enum.PartType.Cylinder
			and math.abs(cf.RightVector.Y) > 0.95
		if isBall or isUprightCyl then
			local r = if isBall then math.min(h.X, h.Y, h.Z) else math.min(h.Y, h.Z)
			for a = 0, 330, 30 do
				local t = math.rad(a)
				table.insert(out, Vector2.new(cf.X + r * math.cos(t), cf.Z + r * math.sin(t)))
			end
			return
		end
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				for _, sy in { -1, 1 } do
					local w = cf:PointToWorldSpace(Vector3.new(sx * h.X, sy * h.Y, sz * h.Z))
					table.insert(out, Vector2.new(w.X, w.Z))
				end
			end
		end
	end
	-- convex hull (monotone chain), then its perimeter sampled every stud
	local function hullSamples(pts: { Vector2 }): { Vector2 }
		table.sort(pts, function(a, b)
			return a.X < b.X or (a.X == b.X and a.Y < b.Y)
		end)
		local function cross(o: Vector2, a: Vector2, b: Vector2): number
			return (a.X - o.X) * (b.Y - o.Y) - (a.Y - o.Y) * (b.X - o.X)
		end
		local lower, upper = {}, {}
		for _, p in pts do
			while #lower >= 2 and cross(lower[#lower - 1], lower[#lower], p) <= 0 do
				table.remove(lower)
			end
			table.insert(lower, p)
		end
		for i = #pts, 1, -1 do
			local p = pts[i]
			while #upper >= 2 and cross(upper[#upper - 1], upper[#upper], p) <= 0 do
				table.remove(upper)
			end
			table.insert(upper, p)
		end
		table.remove(lower)
		table.remove(upper)
		local hull = lower
		for _, p in upper do
			table.insert(hull, p)
		end
		local samples = {}
		for i, a in hull do
			local b = hull[i % #hull + 1]
			local n = math.max(1, math.ceil((b - a).Magnitude * 2)) -- every half stud
			for k = 0, n - 1 do
				table.insert(samples, a:Lerp(b, k / n))
			end
		end
		return samples, hull
	end
	-- the monotone chain gives a counter-clockwise hull: inside = left of every edge
	local function insideHull(hull: { Vector2 }, p: Vector2): boolean
		if #hull < 3 then
			return false
		end
		for i, a in hull do
			local b = hull[i % #hull + 1]
			if (b.X - a.X) * (p.Y - a.Y) - (b.Y - a.Y) * (p.X - a.X) < 0 then
				return false
			end
		end
		return true
	end
	local spaced: { { name: string, pts: { Vector2 }, hull: { Vector2 } } } = {}
	for _, st in stations do
		if not expansionOf[st] then
			local pts = {}
			for _, d in st:GetDescendants() do
				if d:IsA("BasePart") and visible(d) and not isFloatingTagged(d) then
					footPoints(d, pts)
				end
			end
			if #pts >= 3 then
				local samples, hull = hullSamples(pts)
				table.insert(spaced, { name = st.Name, pts = samples, hull = hull })
			end
		end
	end
	for i = 1, #spaced do
		for j = i + 1, #spaced do
			-- one footprint inside (or across) the other: the perimeter distance alone can miss it
			local overlaps = false
			for _, v in spaced[j].hull do
				if insideHull(spaced[i].hull, v) then
					overlaps = true
					break
				end
			end
			if not overlaps then
				for _, v in spaced[i].hull do
					if insideHull(spaced[j].hull, v) then
						overlaps = true
						break
					end
				end
			end
			if overlaps then
				err("spacing", ("%s and %s overlap"):format(spaced[i].name, spaced[j].name))
				continue
			end
			local best = math.huge
			for _, p in spaced[i].pts do
				for _, q in spaced[j].pts do
					local d = (p - q).Magnitude
					if d < best then
						best = d
					end
				end
			end
			if best < MIN_GAP then
				err(
					"spacing",
					("%s and %s are %.1f studs apart (min %d)"):format(spaced[i].name, spaced[j].name, best, MIN_GAP)
				)
			end
		end
	end
	notes[("%d station footprints checked for spacing"):format(#spaced)] = true

	----------------------------------------------------------------------------
	-- g. path axis: each station's entrance middle sits on its path's axis, and the path reaches it
	----------------------------------------------------------------------------
	-- Entrance middle: the station's part named Mat (the doormat), else the middle of DoorJambL and
	-- DoorJambR, else its Entrance attachment. The path's axis is the long horizontal side of
	-- Path_<Station> (and of PathEdge_<Station> when there is one).
	local AXIS_TOL = 0.1
	local REACH_SLACK = 1.5 -- the path may stop at the mat's front edge (mats are 3 deep)
	local function flat(v: Vector3): Vector2
		return Vector2.new(v.X, v.Z)
	end
	local function longAxis(p: BasePart): Vector2
		local v = if p.Size.Z >= p.Size.X then p.CFrame.LookVector else p.CFrame.RightVector
		return flat(v).Unit
	end
	local function entranceMiddle(st: Instance): (Vector2?, string)
		local mat = st:FindFirstChild("Mat", true)
		if mat and mat:IsA("BasePart") and visible(mat) then
			return flat(mat.Position), "mat"
		end
		local jl, jr = st:FindFirstChild("DoorJambL", true), st:FindFirstChild("DoorJambR", true)
		if jl and jr and jl:IsA("BasePart") and jr:IsA("BasePart") then
			return flat((jl.Position + jr.Position) / 2), "door"
		end
		local ent = st:FindFirstChild("Entrance", true)
		if ent and ent:IsA("Attachment") then
			return flat(ent.WorldPosition), "Entrance"
		end
		return nil, ""
	end
	local axesChecked = 0
	for _, st in stations do
		local land = expansionOf[st]
		local root = if land then land else paths
		local path = root and root:FindFirstChild("Path_" .. st.Name, true)
		if path and path:IsA("BasePart") then
			local mid, kind = entranceMiddle(st)
			if mid then
				axesChecked += 1
				local edge = root:FindFirstChild("PathEdge_" .. st.Name, true)
				for _, part in { path, edge } do
					if part and part:IsA("BasePart") then
						local axis = longAxis(part)
						local rel = mid - flat(part.Position)
						local off = math.abs(rel.X * axis.Y - rel.Y * axis.X)
						if off > AXIS_TOL then
							err(
								"path-axis",
								("%s %s is %.2f studs off the axis of %s (max %.1f)"):format(
									st.Name,
									kind,
									off,
									part.Name,
									AXIS_TOL
								)
							)
						end
						local half = math.max(part.Size.X, part.Size.Z) / 2
						local along = math.abs(rel:Dot(axis))
						if part == path and half < along - REACH_SLACK then
							err(
								"path-axis",
								("%s stops %.2f studs before the %s %s"):format(part.Name, along - half, st.Name, kind)
							)
						end
					end
				end
			end
		end
	end
	notes[("%d station path axes checked (entrance middle within %.1f stud)"):format(axesChecked, AXIS_TOL)] = true

	----------------------------------------------------------------------------
	-- h. plaza joins: every path that starts at the plaza starts inside its circle
	----------------------------------------------------------------------------
	local PLAZA_INSET = 0.3
	local plaza = paths and paths:FindFirstChild("Plaza")
	if plaza and plaza:IsA("BasePart") then
		-- an upright cylinder: its radius is the smaller of its Y/Z half sizes
		local radius = math.min(plaza.Size.Y, plaza.Size.Z) / 2
		local centre = flat(plaza.Position)
		local joins = 0
		for _, part in (paths :: Instance):GetDescendants() do
			local isPath = string.sub(part.Name, 1, 5) == "Path_" or string.sub(part.Name, 1, 9) == "PathEdge_"
			if isPath and part:IsA("BasePart") then
				local axis = longAxis(part)
				local half = math.max(part.Size.X, part.Size.Z) / 2
				local a = (flat(part.Position) + axis * half - centre).Magnitude
				local b = (flat(part.Position) - axis * half - centre).Magnitude
				local inner = math.min(a, b)
				if inner < radius + 8 then -- this path is meant to join the plaza
					joins += 1
					if inner > radius - PLAZA_INSET then
						err(
							"plaza-join",
							("%s starts %.2f studs from the plaza centre: must be at least %.1f inside its edge (r %.1f)"):format(
								part.Name,
								inner,
								PLAZA_INSET,
								radius
							)
						)
					end
				end
			end
		end
		notes[("%d plaza path joins checked (at least %.1f inside r %.1f)"):format(joins, PLAZA_INSET, radius)] = true
	else
		notes["Paths.Plaza not found: plaza join check skipped"] = true
	end

	----------------------------------------------------------------------------
	-- e. creature model integrity: every visible part of every creature template is connected
	----------------------------------------------------------------------------
	-- Pure geometry, no spatial queries: creatures are mostly SpecialMesh ellipsoids, and the
	-- collision box of such a part is bigger than what you see, so a tail can look detached while
	-- its box still touches the body. Each part's real shape (ellipsoid, ball, block, cylinder;
	-- meshes count as their box) is sampled on its surface; two parts touch when a sample of one
	-- lies within INTEGRITY_GAP of the other. All visible parts, Stage2/Stage3 extras included,
	-- must form one connected group per model.
	local INTEGRITY_GAP = 0.05
	local creatureFolder = game:GetService("ReplicatedStorage"):FindFirstChild("Assets")
	creatureFolder = creatureFolder and creatureFolder:FindFirstChild("Creatures")
	-- geometry of one part: shape kind, frame (SpecialMesh Offset applied), half extents
	-- (SpecialMesh Scale applied), surface samples and the slack its sample spacing needs
	type Geo = { kind: string, cf: CFrame, h: Vector3, pts: { Vector3 }, slack: number, reach: number }
	local SPACING = 0.15 -- target distance between surface samples
	local function fib(n: number): { Vector3 }
		local dirs = {}
		local golden = math.pi * (3 - math.sqrt(5))
		for i = 0, n - 1 do
			local y = 1 - (i / math.max(1, n - 1)) * 2
			local r = math.sqrt(math.max(0, 1 - y * y))
			table.insert(dirs, Vector3.new(math.cos(golden * i) * r, y, math.sin(golden * i) * r))
		end
		return dirs
	end
	local function geo(p: BasePart): Geo
		local kind = "box"
		local cf = p.CFrame
		local h = p.Size / 2
		local mesh = p:FindFirstChildOfClass("SpecialMesh")
		if mesh then
			h = Vector3.new(h.X * mesh.Scale.X, h.Y * mesh.Scale.Y, h.Z * mesh.Scale.Z)
			cf = cf * CFrame.new(mesh.Offset)
			if mesh.MeshType == Enum.MeshType.Sphere then
				kind = "ellipsoid"
			end
		elseif p:IsA("Part") then
			if p.Shape == Enum.PartType.Ball then
				kind = "ball"
				local r = math.min(h.X, h.Y, h.Z)
				h = Vector3.new(r, r, r)
			elseif p.Shape == Enum.PartType.Cylinder then
				kind = "cylinder"
			end
		end
		local local_: { Vector3 } = { Vector3.zero }
		local spacing = SPACING
		if kind == "ellipsoid" or kind == "ball" then
			-- Knud Thomsen's surface area approximation, one sample per SPACING^2, capped
			local pp = 1.6075
			local area = 4 * math.pi * (((h.X * h.Y) ^ pp + (h.X * h.Z) ^ pp + (h.Y * h.Z) ^ pp) / 3) ^ (1 / pp)
			local n = math.clamp(math.ceil(area / (SPACING * SPACING)), 60, 900)
			spacing = math.sqrt(area / n)
			for _, d in fib(n) do
				table.insert(local_, Vector3.new(d.X * h.X, d.Y * h.Y, d.Z * h.Z))
			end
		elseif kind == "cylinder" then
			local r = math.min(h.Y, h.Z)
			local nx = math.clamp(math.ceil(2 * h.X / SPACING), 1, 40)
			local na = math.clamp(math.ceil(2 * math.pi * r / SPACING), 8, 60)
			for i = 0, nx do
				local x = -h.X + 2 * h.X * i / nx
				for j = 0, na - 1 do
					local t = 2 * math.pi * j / na
					table.insert(local_, Vector3.new(x, math.cos(t) * r, math.sin(t) * r))
				end
			end
			for _, x in { -h.X, h.X } do -- end caps
				for k = 1, 3 do
					local rr = r * k / 4
					for j = 0, 7 do
						local t = 2 * math.pi * j / 8
						table.insert(local_, Vector3.new(x, math.cos(t) * rr, math.sin(t) * rr))
					end
				end
			end
		else
			-- a grid on each of the six faces, edges and corners included
			local function face(axis: number, sign: number)
				local u = if axis == 1 then 2 else 1
				local v = if axis == 3 then 2 else 3
				local hv = { h.X, h.Y, h.Z }
				local nu = math.clamp(math.ceil(2 * hv[u] / SPACING), 1, 30)
				local nv = math.clamp(math.ceil(2 * hv[v] / SPACING), 1, 30)
				for i = 0, nu do
					for j = 0, nv do
						local c = { 0, 0, 0 }
						c[axis] = sign * hv[axis]
						c[u] = -hv[u] + 2 * hv[u] * i / nu
						c[v] = -hv[v] + 2 * hv[v] * j / nv
						table.insert(local_, Vector3.new(c[1], c[2], c[3]))
					end
				end
			end
			for axis = 1, 3 do
				face(axis, 1)
				face(axis, -1)
			end
		end
		local pts = table.create(#local_)
		for i, l in local_ do
			pts[i] = cf:PointToWorldSpace(l)
		end
		return { kind = kind, cf = cf, h = h, pts = pts, slack = spacing / 2, reach = h.Magnitude }
	end
	local function inside(g: Geo, world: Vector3, slack: number): boolean
		local l = g.cf:PointToObjectSpace(world)
		local h = g.h
		if g.kind == "ellipsoid" or g.kind == "ball" then
			return (l.X / (h.X + slack)) ^ 2 + (l.Y / (h.Y + slack)) ^ 2 + (l.Z / (h.Z + slack)) ^ 2 <= 1
		elseif g.kind == "cylinder" then
			return math.abs(l.X) <= h.X + slack and math.sqrt(l.Y * l.Y + l.Z * l.Z) <= math.min(h.Y, h.Z) + slack
		end
		return math.abs(l.X) <= h.X + slack and math.abs(l.Y) <= h.Y + slack and math.abs(l.Z) <= h.Z + slack
	end
	local modelsChecked = 0
	if creatureFolder then
		for _, model in creatureFolder:GetChildren() do
			if model:IsA("Model") then
				modelsChecked += 1
				local list: { BasePart } = {}
				for _, d in model:GetDescendants() do
					-- deliberate floaters (sparkles, halos, aura rings) carry the Floating tag
					if d:IsA("BasePart") and d.Transparency < 0.95 and not isFloatingTagged(d) then
						table.insert(list, d)
					end
				end
				local geos: { Geo } = {}
				for i, p in list do
					geos[i] = geo(p)
				end
				local up: { number } = {}
				for i = 1, #list do
					up[i] = i
				end
				local function root(i: number): number
					while up[i] ~= i do
						up[i] = up[up[i]]
						i = up[i]
					end
					return i
				end
				for i = 1, #list do
					for j = i + 1, #list do
						if root(i) ~= root(j) then
							local ga, gb = geos[i], geos[j]
							if (ga.cf.Position - gb.cf.Position).Magnitude <= ga.reach + gb.reach + INTEGRITY_GAP then
								local touch = false
								for _, q in ga.pts do
									if inside(gb, q, INTEGRITY_GAP + ga.slack) then
										touch = true
										break
									end
								end
								if not touch then
									for _, q in gb.pts do
										if inside(ga, q, INTEGRITY_GAP + gb.slack) then
											touch = true
											break
										end
									end
								end
								if touch then
									up[root(i)] = root(j)
								end
							end
						end
					end
				end
				-- the biggest group is the body; everything else is detached
				local pieces: { [number]: { BasePart } } = {}
				for i, p in list do
					local r = root(i)
					pieces[r] = pieces[r] or {}
					table.insert(pieces[r], p)
				end
				local biggest, biggestN = nil, 0
				for r, g in pieces do
					if #g > biggestN then
						biggest, biggestN = r, #g
					end
				end
				for r, g in pieces do
					if r ~= biggest then
						local names = {}
						for _, p in g do
							local where = if p.Parent and p.Parent ~= model then p.Parent.Name .. "." else ""
							table.insert(names, where .. p.Name)
						end
						err(
							"model",
							("%s: %s not attached to the body (gap > %.2f)"):format(
								model.Name,
								table.concat(names, ", "),
								INTEGRITY_GAP
							)
						)
					end
				end
			end
		end
	else
		notes["ReplicatedStorage.Assets.Creatures not found: model integrity skipped"] = true
	end
	notes[("%d creature model(s) checked for detached parts"):format(modelsChecked)] = true

	----------------------------------------------------------------------------
	local lines = {
		("SCENE CHECK: %d error%s (%d parts checked, %d stations, %d entrances)"):format(
			#errors,
			if #errors == 1 then "" else "s",
			#parts,
			#stations,
			entrances
		),
	}
	for _, e in errors do
		table.insert(lines, "  " .. e .. (if seen[e] > 1 then (" (×%d)"):format(seen[e]) else ""))
	end
	for n in notes do
		table.insert(lines, "  note: " .. n)
	end
	return table.concat(lines, "\n")
end

local recording = ChangeHistoryService:TryBeginRecording("SceneCheck")
for _, root in { base, map } do
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and not d.CanQuery then
			d.CanQuery = true
			table.insert(switched, d)
		end
	end
end
local ok, report = pcall(run)
for _, c in copies do
	if c.Parent then
		c:Destroy()
	end
end
for _, p in switched do
	p.CanQuery = false
end
if recording then
	ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Cancel)
end
if not ok then
	return "SCENE CHECK: failed: " .. tostring(report)
end
return report
