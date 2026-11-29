--!nocheck
-- Studio scene check (lead, after every Studio change; AGENTS.md / .github/agents/lead-loop.md).
-- Run it in the Edit DataModel through the Studio MCP: pass this file's whole text as the `code` of
-- execute_luau. It changes nothing and returns a report. The Studio work is not done until it says
-- "0 errors". Paste the report into the Issue's "Studio change" note.
--
-- Scope = the plot template: Workspace.Base (+ Workspace.Map.Plateau as the ground, SpawnLocation).
-- Invisible parts (Transparency >= 0.95) are ignored everywhere. Spatial queries skip parts with
-- CanQuery = false, so the check turns CanQuery on for the parts that have it off while it runs and
-- restores it afterwards (also when it fails). Things that float on purpose
-- (star points, clouds, particle holders) carry the CollectionService tag "Floating" on themselves or
-- an ancestor and are skipped by (a).
--  a. Support: parts that touch (within 0.2 studs) form groups; a group must reach the ground.
--     A floating group is an error with the gap under its lowest part (raycast down) and the space
--     above it (raycast up).
--  b. Entrance: every Attachment named "Entrance" (on the ground at a station's entrance, LookVector
--     pointing out of the station) gets a 12 x 10 x 12 box in front of it. Any part there that
--     isn't the station's own or a path is an error. A station without one is an error.
--  c. Sight lines: from the spawn (eye height 5) to every station's sign, and from the middle of each
--     station's path to its own sign. Anything in between that isn't that station is an error.
--  d. Paths: nothing but the path, its station and the plaza may stand on a path (path width + edge,
--     0.5 to 7 studs above it).

local CollectionService = game:GetService("CollectionService")

local FLOATING_TAG = "Floating"
local TOUCH_SLACK = 0.2
local EYE = 5
local BOX = Vector3.new(12, 10, 12)
local STATIONS = { "Hangar", "Workshop", "Market", "Storage", "LaunchPad", "Aquarium" }

local base = workspace:FindFirstChild("Base")
local map = workspace:FindFirstChild("Map")
local plateau = map and map:FindFirstChild("Plateau")
local spawnPart = workspace:FindFirstChild("SpawnLocation")
local paths = base and base:FindFirstChild("Paths")

if not (base and plateau) then
	return "SCENE CHECK: cannot run (Workspace.Base or Workspace.Map.Plateau missing)"
end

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

	-- "Base.Station.Model" for a part: its station plus the nearest model below it (short and stable)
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

	local function stationOf(inst: Instance): Instance?
		local cur: Instance? = inst
		while cur and cur.Parent and cur.Parent ~= base do
			cur = cur.Parent
		end
		return if cur and cur.Parent == base then cur else nil
	end

	local function isGround(p: Instance): boolean
		return p:IsDescendantOf(plateau) or p == workspace.Terrain or (spawnPart ~= nil and p == spawnPart)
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
	overlap.FilterDescendantsInstances = { base, plateau, workspace.Terrain, spawnPart }
	overlap.MaxParts = 200
	for i, p in parts do
		for _, q in workspace:GetPartBoundsInBox(p.CFrame, p.Size + Vector3.one * (TOUCH_SLACK * 2), overlap) do
			if q ~= p then
				local j = index[q]
				if j then
					local ra, rb = find(i), find(j)
					if ra ~= rb then
						parent[ra] = rb
					end
				elseif isGround(q) then
					grounded[i] = true
				end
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
		local lowest = list[1]
		for _, p in list do
			if p.Position.Y - p.Size.Y / 2 < lowest.Position.Y - lowest.Size.Y / 2 then
				lowest = p
			end
		end
		rayParams.FilterDescendantsInstances = list
		local from = lowest.Position - Vector3.new(0, lowest.Size.Y / 2, 0)
		local down = workspace:Raycast(from, Vector3.new(0, -200, 0), rayParams)
		local up = workspace:Raycast(lowest.Position, Vector3.new(0, 200, 0), rayParams)
		err(
			"floating",
			("%s (%d part%s) at %s: %.1f studs above %s%s"):format(
				label(lowest),
				#list,
				if #list == 1 then "" else "s",
				tostring(Vector3.new(math.floor(from.X), math.floor(from.Y), math.floor(from.Z))),
				if down then (from - down.Position).Magnitude else math.huge,
				if down then label(down.Instance) else "nothing",
				if up then (", %.1f below %s"):format(up.Distance, label(up.Instance)) else ""
			)
		)
	end

	----------------------------------------------------------------------------
	-- b. entrances
	----------------------------------------------------------------------------
	local entrances = 0
	local boxParams = OverlapParams.new()
	boxParams.FilterType = Enum.RaycastFilterType.Include
	boxParams.FilterDescendantsInstances = { base }
	boxParams.MaxParts = 500
	for _, d in base:GetDescendants() do
		if d:IsA("Attachment") and d.Name == "Entrance" then
			entrances += 1
			local station = stationOf(d)
			local cf = d.WorldCFrame * CFrame.new(0, 0.6 + BOX.Y / 2, -BOX.Z / 2)
			for _, q in workspace:GetPartBoundsInBox(cf, BOX, boxParams) do
				if
					visible(q)
					and not (station and q:IsDescendantOf(station))
					and not (paths and q:IsDescendantOf(paths))
					and not isFloatingTagged(q)
				then
					err(
						"entrance",
						("%s: %s stands in front of the entrance"):format(station and station.Name or "?", label(q))
					)
				end
			end
		end
	end
	for _, name in STATIONS do
		local st = base:FindFirstChild(name)
		if st and not st:FindFirstChild("Entrance", true) then
			err("entrance", name .. " has no Entrance attachment")
		end
	end

	----------------------------------------------------------------------------
	-- c. sight lines to station signs
	----------------------------------------------------------------------------
	local function sight(from: Vector3, name: string, fromLabel: string)
		local st = base:FindFirstChild(name)
		local sign = st and st:FindFirstChild("Sign", true)
		if not (st and sign and sign:IsA("BasePart")) then
			if st then
				notes[name .. " has no part named Sign: sight lines skipped"] = true
			end
			return
		end
		local ignore: { Instance } = {}
		for _ = 1, 40 do
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = ignore
			local hit = workspace:Raycast(from, sign.Position - from, params)
			if not hit or hit.Instance:IsDescendantOf(st) then
				return
			end
			local p = hit.Instance
			if p:IsA("BasePart") and (not visible(p) or isFloatingTagged(p)) then
				table.insert(ignore, p)
			else
				err("sight", ("%s → %s sign: blocked by %s"):format(fromLabel, name, label(p)))
				return
			end
		end
	end
	if spawnPart then
		for _, name in STATIONS do
			sight(spawnPart.Position + Vector3.new(0, EYE, 0), name, "spawn")
		end
	end
	for _, name in STATIONS do
		local path = paths and paths:FindFirstChild("Path_" .. name)
		if path and path:IsA("BasePart") then
			sight(path.Position + Vector3.new(0, EYE, 0), name, "Path_" .. name)
		end
	end

	----------------------------------------------------------------------------
	-- d. nothing stands on a path
	----------------------------------------------------------------------------
	local pathParams = OverlapParams.new()
	pathParams.FilterType = Enum.RaycastFilterType.Include
	pathParams.FilterDescendantsInstances = { base }
	pathParams.MaxParts = 500
	if paths then
		for _, path in paths:GetChildren() do
			if path:IsA("BasePart") and string.sub(path.Name, 1, 5) == "Path_" then
				local station = base:FindFirstChild(string.sub(path.Name, 6))
				local size = Vector3.new(path.Size.X + 1, 6.5, path.Size.Z)
				local cf = path.CFrame * CFrame.new(0, path.Size.Y / 2 + 0.5 + size.Y / 2, 0)
				for _, q in workspace:GetPartBoundsInBox(cf, size, pathParams) do
					if
						visible(q)
						and not q:IsDescendantOf(paths)
						and not (station and q:IsDescendantOf(station))
						and not isFloatingTagged(q)
					then
						err("path", ("%s stands on %s"):format(label(q), path.Name))
					end
				end
			end
		end
	end

	----------------------------------------------------------------------------
	local lines = {
		("SCENE CHECK: %d error%s (%d parts checked, %d entrances)"):format(
			#errors,
			if #errors == 1 then "" else "s",
			#parts,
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

local unqueryable: { BasePart } = {}
for _, d in base:GetDescendants() do
	if d:IsA("BasePart") and not d.CanQuery then
		d.CanQuery = true
		table.insert(unqueryable, d)
	end
end
local ok, report = pcall(run)
for _, p in unqueryable do
	p.CanQuery = false
end
if not ok then
	return "SCENE CHECK: failed: " .. tostring(report)
end
return report
