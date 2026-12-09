--!nocheck
-- Drone support check (#816): run in Studio (Edit) with the MCP execute_luau tool after EVERY
-- change to a drone model (ReplicatedStorage.Assets.Drones.*) or to the drone upgrade kit.
-- An overlap test (GetPartsInPart) only finds parts that sink into each other; it cannot see a
-- part that hangs in the air. This check looks UNDER each part:
--   * 9 samples on the part's bottom face (3 x 3 grid at -40 %, 0, +40 % of X and Z);
--   * each sample casts down from 0.15 studs inside the part, 0.15 + TOL long, against every other
--     part of the model: exact triangles for MeshParts (EditableMesh), workspace:Raycast for
--     primitive parts (their collision shape is exact);
--   * RESTS    centre sample supported, or at least half of the samples supported;
--   * OVERHANG some samples supported but not the centre and fewer than half, and no other part
--              holds it: it sits on an edge with most of it in the air -> FAIL;
--   * ASSEMBLY partly supported, and it touches another non-body part that holds it (a segment
--              of a hoop): fine;
--   * SIDE     nothing under it, but it touches or overlaps another non-body part (blades on a
--              hub, side-mounted kit parts): fine, listed for information;
--   * FLOAT    nothing under it and touching nothing but the body (or nothing) -> FAIL.
-- Rotors get one more rule (ROTOR): each Rotors.RotorN.Hub must sit centred on its motor socket on
-- the arms mesh: hub centre within ALIGN studs of the socket boss (the highest arm vertices near the
-- hub) and the hub's base within TOL of the socket's top face. A hub can touch the arm beside its
-- socket and still "rest" by the generic rule; this rule catches that (the #816 bug).
-- The body meshes (`body` model) are the base and are not checked themselves.
--
-- Usage (MCP): execute_luau, datamodel Edit, code = this file's text followed by
--   return check(game.ReplicatedStorage.Assets.Drones.Tier1)
-- The file also leaves the function in _G.droneSupportCheck for later calls in the same session.
-- `check(model, withKit)` with withKit = { speed = 20, armor = 20, ... } also attaches the upgrade
-- kit (DroneUpgradeKit.attachFromLevels, anchored) to a temporary clone and checks the kit parts.

local AssetService = game:GetService("AssetService")

local TOL = 0.06 -- studs: a gap up to this counts as touching
local START = 0.15 -- studs inside the bottom face the down-ray starts
local ALIGN = 0.05 -- studs: max hub-centre offset from its socket centre

local meshCache = {}

-- triangles of a MeshPart in world space
local function meshTriangles(mp)
	local key = mp.MeshId
	local data = meshCache[key]
	if not data then
		local em = AssetService:CreateEditableMeshAsync(Content.fromUri(mp.MeshId))
		local pos = {}
		local mn, mx = Vector3.one * 1e9, -Vector3.one * 1e9
		for _, id in em:GetVertices() do
			local p = em:GetPosition(id)
			pos[id] = p
			mn, mx = mn:Min(p), mx:Max(p)
		end
		local faces = {}
		for _, f in em:GetFaces() do
			local v = em:GetFaceVertices(f)
			table.insert(faces, { pos[v[1]], pos[v[2]], pos[v[3]] })
		end
		data = { faces = faces, mn = mn, mx = mx }
		meshCache[key] = data
	end
	local sc = mp.Size / (data.mx - data.mn)
	local ctr = (data.mn + data.mx) / 2
	local cf = mp.CFrame
	local tris = {}
	for _, f in data.faces do
		table.insert(tris, {
			cf:PointToWorldSpace((f[1] - ctr) * sc),
			cf:PointToWorldSpace((f[2] - ctr) * sc),
			cf:PointToWorldSpace((f[3] - ctr) * sc),
		})
	end
	return tris
end

-- Moller-Trumbore; returns the hit distance along dir or nil
local function rayTri(o, d, a, b, c)
	local e1, e2 = b - a, c - a
	local p = d:Cross(e2)
	local det = e1:Dot(p)
	if math.abs(det) < 1e-9 then
		return nil
	end
	local inv = 1 / det
	local s = o - a
	local u = s:Dot(p) * inv
	if u < 0 or u > 1 then
		return nil
	end
	local q = s:Cross(e1)
	local v = d:Dot(q) * inv
	if v < 0 or u + v > 1 then
		return nil
	end
	local t = e2:Dot(q) * inv
	return if t >= 0 then t else nil
end

-- the model is cloned into a scratch folder in workspace so primitive raycasts work
local function check(model, withKit)
	local scratch = Instance.new("Folder")
	scratch.Name = "__SupportCheck"
	local m = model:Clone()
	m.Parent = scratch
	scratch.Parent = workspace
	m:PivotTo(CFrame.new(0, 5000, 0)) -- out of the way of the map
	if withKit then
		local kit = require(game.StarterPlayer.StarterPlayerScripts.Controllers.DroneUpgradeKit)
		kit.attachFromLevels(m, withKit, { anchored = true })
	end
	local root = m.PrimaryPart or m:FindFirstChild("Root")
	local up = root.CFrame.UpVector
	local body = m:FindFirstChild("body")

	local parts, meshes = {}, {}
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanQuery = true -- the clone only: rotor and kit parts are CanQuery = false in the game
			table.insert(parts, d)
			if d:IsA("MeshPart") then
				meshes[d] = meshTriangles(d)
			end
		end
	end

	-- down-ray hit distance against every part except `self`
	local function castDown(self, origin, len)
		local best = nil
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		local list = {}
		for _, p in parts do
			if p ~= self and not p:IsA("MeshPart") then
				table.insert(list, p)
			end
		end
		params.FilterDescendantsInstances = list
		local r = workspace:Raycast(origin, -up * len, params)
		if r then
			best = r.Distance
		end
		for mp, tris in meshes do
			if mp ~= self then
				for _, t in tris do
					local h = rayTri(origin, -up, t[1], t[2], t[3])
					if h and h <= len and (best == nil or h < best) then
						best = h
					end
				end
			end
		end
		return best
	end

	local report, fails = {}, 0
	for _, p in parts do
		if p == root or (body and p:IsDescendantOf(body)) or p.Transparency >= 1 then
			continue
		end
		local half = p.Size / 2
		-- the part's face that points most downward (model space) is its bottom
		local cf = p.CFrame
		local axes = { cf.RightVector, cf.UpVector, cf.LookVector }
		local ext = { half.X, half.Y, half.Z }
		local bi, bdot = 1, 0
		for i, a in axes do
			if math.abs(a:Dot(up)) > math.abs(bdot) then
				bi, bdot = i, a:Dot(up)
			end
		end
		local n = axes[bi] * (if bdot > 0 then -1 else 1) -- outward normal of the bottom face
		local depth = ext[bi]
		local u1 = axes[bi % 3 + 1]
		local u2 = axes[(bi + 1) % 3 + 1]
		local e1 = ext[bi % 3 + 1]
		local e2 = ext[(bi + 1) % 3 + 1]
		local hits, centre = 0, false
		for i = -1, 1 do
			for j = -1, 1 do
				local s = cf.Position + n * depth + u1 * (i * 0.4 * e1) + u2 * (j * 0.4 * e2)
				local o = s + up * START
				local h = castDown(p, o, START + TOL)
				if h then
					hits += 1
					if i == 0 and j == 0 then
						centre = true
					end
				end
			end
		end
		local verdict
		if centre or hits >= 5 then
			verdict = "RESTS"
		else
			-- touching another part that is not the body: part of an assembly (a hoop of segments,
			-- blades on a hub) held by its neighbours
			local op = OverlapParams.new()
			op.FilterType = Enum.RaycastFilterType.Exclude
			op.FilterDescendantsInstances = if body then { p, body } else { p }
			local inAssembly = #workspace:GetPartBoundsInBox(cf, p.Size + Vector3.one * (2 * TOL), op) > 0
			if hits > 0 then
				verdict = if inAssembly then "ASSEMBLY" else "OVERHANG"
			else
				verdict = if inAssembly then "SIDE" else "FLOAT"
			end
		end
		if verdict == "OVERHANG" or verdict == "FLOAT" then
			fails += 1
		end
		table.insert(
			report,
			string.format(
				"%-8s %s  under %d/9%s",
				verdict,
				p:GetFullName():gsub("^Workspace%.__SupportCheck%.", ""),
				hits,
				if centre then " (centre)" else ""
			)
		)
	end
	-- ROTOR rule: socket = highest arm vertices within 0.6 of the hub (boss), pad = ring top around it
	local arms = body and body:FindFirstChild("arms", true)
	local rotors = m:FindFirstChild("Rotors")
	if arms and rotors and meshes[arms] then
		local verts = {}
		for _, t in meshes[arms] do
			for k = 1, 3 do
				table.insert(verts, root.CFrame:PointToObjectSpace(t[k]))
			end
		end
		for _, r in rotors:GetChildren() do
			local hub = r:FindFirstChild("Hub")
			if not hub then
				continue
			end
			local h = root.CFrame:PointToObjectSpace(hub.Position)
			local h2 = Vector2.new(h.X, h.Z)
			local top = -math.huge
			for _, q in verts do
				if (Vector2.new(q.X, q.Z) - h2).Magnitude < 0.6 then
					top = math.max(top, q.Y)
				end
			end
			local sx, sz, n = 0, 0, 0
			for _, q in verts do
				if (Vector2.new(q.X, q.Z) - h2).Magnitude < 0.6 and q.Y > top - 0.015 then
					sx, sz, n = sx + q.X, sz + q.Z, n + 1
				end
			end
			local c = Vector2.new(sx / n, sz / n)
			local pad = -math.huge
			for _, q in verts do
				local d = (Vector2.new(q.X, q.Z) - c).Magnitude
				if d > 0.14 and d < 0.3 then
					pad = math.max(pad, q.Y)
				end
			end
			local off = (h2 - c).Magnitude
			local gap = (h.Y - hub.Size.Y / 2) - pad
			local ok = off <= ALIGN and math.abs(gap) <= TOL
			if not ok then
				fails += 1
			end
			table.insert(
				report,
				string.format(
					"%-8s %s.Hub  centre off socket %.3f, base %+.3f from socket top",
					if ok then "ROTOR ok" else "ROTOR !!",
					r.Name,
					off,
					gap
				)
			)
		end
	end
	scratch:Destroy()
	table.sort(report)
	return string.format("%s: %d parts checked, %d FAIL\n", model.Name, #report, fails) .. table.concat(report, "\n")
end

-- selene: allow(global_usage)
_G.droneSupportCheck = check
