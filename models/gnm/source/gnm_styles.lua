-- makes models/gnm/styles.bin out of heads that nobody could have: each is fitted by a person first, as far as people go, and what that is still off is the style,
-- which lua/gnm/body_model.lua of the addon gnm_head adds to anybody. Run in the folder of the engine:
--
--	python3 gnm_regions.py <gnm_body.npz> <regions.json>
--	REGIONS=<regions.json> luajit glw --3d --background lua ./addons/goluwa-assets/models/gnm/source/gnm_styles.lua
--
-- It also says the `shape` that the outfit of each has to have to look like the head (lua/gnm/figure.lua). HEAD=<name> only does that for one of them, and with
-- OUT=<folder> what it was fitted to and what came out are there as .obj.
--
-- The two meshes have nothing in common, so the points of ours look for the nearest place on the head that faces the same way, again and again while they get closer.
-- What has to end up at the same thing is held by anchors: where the lids lie on the eyeballs, the line between the lips, the nostrils and the ears.
--
-- The file is a line of json with version, the names of the styles in the order of `styles` and how many points each has, and packed with zlib for each style
--	points      uint16, numbers of points of body.bin, also of the eyeballs and their radii
--	moves       int16 times the scale of the style, x y z for each, on the skeleton
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local json = import("goluwa/codecs/json.lua")
local deflate = import("goluwa/codecs/deflate.lua")
local vfs = import("goluwa/vfs.lua")
local system = import("goluwa/system.lua")
local body_model = import("lua/gnm/body_model.lua")
local face = import("lua/gnm/face.lua")
local figure = import("lua/gnm/figure.lua")
local HEADS = {
	{
		name = "masculine",
		path = "local_stuff/cloud_strife/Cloud Strife.dae",
		outfit = "cloud",
	},
	{
		name = "feminine",
		path = "local_stuff/aerith_gainsborough/Aerith Gainsborough.dae",
		outfit = "aerith",
	},
}
-- the materials of the skin of the head and of the eyeballs, and how many meters one of its units is
local HEAD, EYES, UNIT = "Head", "Eyes", 0.1
local OUT = "addons/goluwa-assets/models/gnm/styles.bin"
-- how closely a person has to be on the head, in meters: one after the other until they are not somebody who could exist anymore
local CLOSE = {0.004, 0.003, 0.0025, 0.002, 0.0016, 0.0013, 0.001}
local TURNS = 5
-- how much a point of each part counts
local PARTS = {
	[""] = 0.4,
	forehead = 1,
	brows = 1.5,
	eyes = 1.5,
	nose = 2,
	mouth = 1.5,
	lips = 2,
	chin = 1.5,
	cheeks = 1,
	ears = 0.15,
}
-- together as much as this many points that are independent, and how many of those an anchor is
local SURE, ANCHOR = 300, 25
-- how much it counts where on the surface a point is, of how much it counts to be on it
local ALONG = 0.08
-- the same for the body, which stays that of the outfit
local BODY_CLOSE, BODY_SURE = 0.008, 60
-- how often what is left is evened out over the skin before it is added, less each time
local EVEN = {60, 40, 25, 15, 10, 6, 4, 3}
-- the style ends on the neck, from and to this far below the eyes
local NECK_FROM, NECK_TO = 0.1, 0.135
-- places of the two lips that are closer than this touch
local TOUCH = 0.0015
-- how far away from the middle of the eyeball the lid is that lies on it, in radii
local ON_BALL = 1.007
local sqrt, floor, abs, min, max = math.sqrt, math.floor, math.abs, math.min, math.max
local regions = json.decode(assert(fs.read_file(assert(os.getenv("REGIONS"), "REGIONS=<what gnm_regions.py wrote>"))))
local CELL = 0.006

local function get_normals(points, count, triangles, index_count)
	local out = ffi.new("double[?]", count * 3)

	for i = 0, index_count - 1, 3 do
		local a, b, c = triangles[i] * 3, triangles[i + 1] * 3, triangles[i + 2] * 3
		local ux, uy, uz = points[b] - points[a], points[b + 1] - points[a + 1], points[b + 2] - points[a + 2]
		local vx, vy, vz = points[c] - points[a], points[c + 1] - points[a + 1], points[c + 2] - points[a + 2]
		local x, y, z = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for k = 0, 2 do
			local o = triangles[i + k] * 3
			out[o], out[o + 1], out[o + 2] = out[o] + x, out[o + 1] + y, out[o + 2] + z
		end
	end

	for o = 0, count * 3 - 1, 3 do
		local length = max(sqrt(out[o] ^ 2 + out[o + 1] ^ 2 + out[o + 2] ^ 2), 1e-20)
		out[o], out[o + 1], out[o + 2] = out[o] / length, out[o + 1] / length, out[o + 2] / length
	end

	return out
end

-- the meshes with a material in a model: points that are at the same place are one
local function read_meshes(path)
	local found = {}

	import("lua/model_decoders/dae.lua").Decode(
		path,
		vfs.GetAbsolutePath(path),
		function(polygon, material)
			local name = material:GetName()

			if name ~= HEAD and name ~= EYES then return end

			local from, index = polygon.mesh.vertex_buffer, polygon.mesh.index_buffer
			local ids, places, numbers = {}, {}, {}

			for i = 0, from:GetVertexCount() - 1 do
				local v = ffi.cast("const float *", from.data + i * from.stride)
				local x, y, z = v[0] * UNIT, v[1] * UNIT, v[2] * UNIT
				local key = ("%.6f %.6f %.6f"):format(x, y, z)

				if not ids[key] then
					ids[key] = #places / 3
					table.insert(places, x)
					table.insert(places, y)
					table.insert(places, z)
				end

				numbers[i] = ids[key]
			end

			local triangles = ffi.new("int32_t[?]", index.index_count)

			for i = 0, index.index_count - 1 do
				triangles[i] = numbers[index.indices[i]]
			end

			found[name] = {
				count = #places / 3,
				points = ffi.new("double[?]", #places, places),
				triangles = triangles,
				index_count = index.index_count,
			}
		end,
		nil,
		function() end
	)

	return assert(found[HEAD], "no head"), assert(found[EYES], "no eyes")
end

-- the triangles have to be counterclockwise seen from outside
local function face_outside(mesh)
	local volume, p = 0, mesh.points

	for i = 0, mesh.index_count - 1, 3 do
		local a, b, c = mesh.triangles[i] * 3, mesh.triangles[i + 1] * 3, mesh.triangles[i + 2] * 3
		local y, z = p[1], p[2]
		volume = volume + p[a] * ((p[b + 1] - y) * (p[c + 2] - z) - (p[b + 2] - z) * (p[c + 1] - y)) - (
				p[a + 1] - y
			) * (
				p[b] * (p[c + 2] - z) - (p[b + 2] - z) * p[c]
			) + (
				p[a + 2] - z
			) * (
				p[b] * (p[c + 1] - y) - (p[b + 1] - y) * p[c]
			)
	end

	if volume < 0 then
		for i = 0, mesh.index_count - 1, 3 do
			mesh.triangles[i + 1], mesh.triangles[i + 2] = mesh.triangles[i + 2], mesh.triangles[i + 1]
		end
	end
end

-- gauss, for a few unknowns
local function solve_small(m, n)
	for i = 1, n do
		local best = i

		for r = i, n do
			if abs(m[r][i]) > abs(m[best][i]) then best = r end
		end

		m[i], m[best] = m[best], m[i]

		for r = 1, n do
			if r ~= i then
				local by = m[r][i] / m[i][i]

				for c = i, n + 1 do
					m[r][c] = m[r][c] - by * m[i][c]
				end
			end
		end
	end

	local out = {}

	for i = 1, n do
		out[i] = m[i][n + 1] / m[i][i]
	end

	return out
end

-- the ball of the eyes on a side: x, y, z and radius, without the cornea in front of it
local function get_ball(eyes, side)
	local all = {}

	for i = 0, eyes.count - 1 do
		local o = i * 3

		if eyes.points[o] * side > 0 then
			all[#all + 1] = {eyes.points[o], eyes.points[o + 1], eyes.points[o + 2]}
		end
	end

	local middle, used, ball = all[1], all, nil

	for _ = 1, 12 do
		local m = {{0, 0, 0, 0, 0}, {0, 0, 0, 0, 0}, {0, 0, 0, 0, 0}, {0, 0, 0, 0, 0}}

		for _, p in ipairs(used) do
			local x, y, z = p[1] - middle[1], p[2] - middle[2], p[3] - middle[3]
			local row = {2 * x, 2 * y, 2 * z, 1, x * x + y * y + z * z}

			for a = 1, 4 do
				for b = 1, 5 do
					m[a][b] = m[a][b] + row[a] * row[b]
				end
			end
		end

		local found = solve_small(m, 4)
		ball = {found[1] + middle[1], found[2] + middle[2], found[3] + middle[3]}
		ball.radius = sqrt(found[4] + found[1] ^ 2 + found[2] ^ 2 + found[3] ^ 2)

		local function get_off(p)
			return abs(
				sqrt((p[1] - ball[1]) ^ 2 + (p[2] - ball[2]) ^ 2 + (p[3] - ball[3]) ^ 2) - ball.radius
			)
		end

		used = table.copy(all)

		table.sort(used, function(a, b)
			return get_off(a) < get_off(b)
		end)

		for i = #used, floor(#used * 0.7), -1 do
			used[i] = nil
		end
	end

	return ball
end

-- where the lids lie on a ball
local function get_lid_curve(head, ball)
	local function get(point)
		local o = point * 3
		local p = {head.points[o], head.points[o + 1], head.points[o + 2]}
		return p,
		sqrt((p[1] - ball[1]) ^ 2 + (p[2] - ball[2]) ^ 2 + (p[3] - ball[3]) ^ 2) / ball.radius - ON_BALL
	end

	local out = {}

	for i = 0, head.index_count - 1, 3 do
		for k = 0, 2 do
			local p, off = get(head.triangles[i + k])
			local q, other = get(head.triangles[i + (k + 1) % 3])

			if off * other < 0 and p[3] > ball[3] then
				local t = off / (off - other)
				out[#out + 1] = {p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t, p[3] + (q[3] - p[3]) * t}
			end
		end
	end

	assert(#out > 20, "the lids do not lie on the eyeballs")
	return out
end

-- the line between the lips: where the front is deepest with something in front of it above and below
local function get_lip_curve(head, eye_height)
	local function get_front(x, y)
		local best, p = -9, head.points

		for i = 0, head.index_count - 1, 3 do
			local a, b, c = head.triangles[i] * 3, head.triangles[i + 1] * 3, head.triangles[i + 2] * 3
			local ax, ay = p[a], p[a + 1]

			if abs(x - ax) < 0.012 and abs(y - ay) < 0.012 then
				local ux, uy, vx, vy = p[b] - ax, p[b + 1] - ay, p[c] - ax, p[c + 1] - ay
				local det = ux * vy - vx * uy

				if det > 1e-13 then
					local s, t = ((x - ax) * vy - vx * (y - ay)) / det, (ux * (y - ay) - (x - ax) * uy) / det

					if s >= -1e-6 and t >= -1e-6 and s + t <= 1.000001 then
						best = max(best, p[a + 2] * (1 - s - t) + p[b + 2] * s + p[c + 2] * t)
					end
				end
			end
		end

		return best
	end

	local out = {}

	for i = -27, 27 do
		local x, front, deepest, at = i * 0.001, {}, 0.0006, nil

		for k = 0, 64 do
			front[k] = get_front(x, eye_height - 0.04 - k * 0.0006)
		end

		for k = 8, 56 do
			local above, below = -9, -9

			for off = 1, 8 do
				above, below = max(above, front[k - off]), max(below, front[k + off])
			end

			local depth = min(above, below) - front[k]

			if depth > deepest and depth < 0.05 then deepest, at = depth, k end
		end

		if at then
			out[#out + 1] = {x, eye_height - 0.04 - at * 0.0006, front[at]}
		end
	end

	assert(#out > 20, "no line between the lips")

	-- it was looked for in steps
	for _ = 1, 3 do
		local even = {}

		for i, p in ipairs(out) do
			local a, b = out[max(i - 1, 1)], out[min(i + 1, #out)]
			even[i] = {p[1], (a[2] + p[2] * 2 + b[2]) / 4, (a[3] + p[3] * 2 + b[3]) / 4}
		end

		out = even
	end

	return out
end

-- the points of the nostril on a side: those that look at skin right in front of them, on the lower half of the nose
local function find_nostril(points, normals, triangles, index_count, count, side, eye)
	local tip, tip_height = -9, 0

	for i = 0, count - 1 do
		local o = i * 3

		if abs(points[o]) < 0.008 and points[o + 1] < eye[2] - 0.02 and points[o + 1] > eye[2] - 0.055 and points[o + 2] > tip then
			tip, tip_height = points[o + 2], points[o + 1]
		end
	end

	local function is_near(o)
		return points[o] * side > 0.0005 and
			points[o] * side < 0.02 and
			abs(points[o + 1] - tip_height) < 0.012 and
			points[o + 2] > tip - 0.028
	end

	local near, out = {}, {}

	for i = 0, index_count - 1, 3 do
		if is_near(triangles[i] * 3) then near[#near + 1] = i end
	end

	for point = 0, count - 1 do
		local o = point * 3

		if is_near(o) then
			local dx, dy, dz = normals[o], normals[o + 1], normals[o + 2]
			local ox, oy, oz = points[o] + dx * 0.0003, points[o + 1] + dy * 0.0003, points[o + 2] + dz * 0.0003

			for _, i in ipairs(near) do
				local a, b, c = triangles[i] * 3, triangles[i + 1] * 3, triangles[i + 2] * 3
				local ux, uy, uz = points[b] - points[a], points[b + 1] - points[a + 1], points[b + 2] - points[a + 2]
				local vx, vy, vz = points[c] - points[a], points[c + 1] - points[a + 1], points[c + 2] - points[a + 2]
				local px, py, pz = dy * vz - dz * vy, dz * vx - dx * vz, dx * vy - dy * vx
				local det = ux * px + uy * py + uz * pz

				if abs(det) > 1e-16 then
					local tx, ty, tz = ox - points[a], oy - points[a + 1], oz - points[a + 2]
					local s = (tx * px + ty * py + tz * pz) / det
					local qx, qy, qz = ty * uz - tz * uy, tz * ux - tx * uz, tx * uy - ty * ux
					local t = (dx * qx + dy * qy + dz * qz) / det
					local far = (vx * qx + vy * qy + vz * qz) / det

					if s >= 0 and t >= 0 and s + t <= 1 and far > 0 and far < 0.009 then
						out[#out + 1] = point

						break
					end
				end
			end
		end
	end

	return out
end

-- the point of an ear that is furthest out, the highest and the lowest of what is about as far out
local function find_ear(points, first, last, side, is_allowed)
	local out, high, low

	for i = first, last do
		if is_allowed(i) and (not out or points[i * 3] * side > points[out * 3] * side) then out = i end
	end

	local x, y = points[out * 3] * side, points[out * 3 + 1]

	for i = first, last do
		local o = i * 3

		if is_allowed(i) and points[o] * side > x - 0.012 and abs(points[o + 1] - y) < 0.06 then
			if not high or points[o + 1] > points[high * 3 + 1] then high = i end

			if not low or points[o + 1] < points[low * 3 + 1] then low = i end
		end
	end

	return {out, high, low}
end

local function get_middle(points, list)
	local out = {0, 0, 0}

	for _, point in ipairs(list) do
		for axis = 1, 3 do
			out[axis] = out[axis] + points[point * 3 + axis - 1] / #list
		end
	end

	return out
end

local function write_obj(path, points, count, triangles, index_count, is_clockwise)
	local out = {}

	for i = 0, count - 1 do
		out[#out + 1] = ("v %.6f %.6f %.6f"):format(points[i * 3], points[i * 3 + 1], points[i * 3 + 2])
	end

	for i = 0, index_count - 1, 3 do
		local a, b, c = triangles[i] + 1, triangles[i + 1] + 1, triangles[i + 2] + 1

		if is_clockwise then b, c = c, b end

		out[#out + 1] = ("f %d %d %d"):format(a, b, c)
	end

	assert(fs.write_file(path, table.concat(out, "\n") .. "\n"))
end

-- the head as it is placed next to a person: larger, turned around x and moved
local Target = {}
Target.__index = Target

local function new_target(path)
	local head, eyes = read_meshes(path)
	face_outside(head)
	local self = setmetatable({head = head, eyes = {get_ball(eyes, 1), get_ball(eyes, -1)}}, Target)
	local middle = {0, (self.eyes[1][2] + self.eyes[2][2]) / 2, (self.eyes[1][3] + self.eyes[2][3]) / 2}
	self.lids = {get_lid_curve(head, self.eyes[1]), get_lid_curve(head, self.eyes[2])}
	self.lips = get_lip_curve(head, middle[2])
	local normals = get_normals(head.points, head.count, head.triangles, head.index_count)
	self.nostrils, self.ears = {}, {}

	for index, side in ipairs{1, -1} do
		local nostril = find_nostril(head.points, normals, head.triangles, head.index_count, head.count, side, middle)
		self.nostrils[index] = #nostril > 5 and get_middle(head.points, nostril) or false
		self.ears[index] = {}

		for i, point in ipairs(find_ear(head.points, 0, head.count - 1, side, function(point)
			return head.points[point * 3 + 1] > middle[2] - 0.08
		end)) do
			self.ears[index][i] = get_middle(head.points, {point})
		end
	end

	self.around = {}

	for i = 0, head.count - 1 do
		self.around[i] = {}
	end

	for i = 0, head.index_count - 1 do
		table.insert(self.around[head.triangles[i]], i - i % 3)
	end

	self.points = ffi.new("double[?]", head.count * 3)
	self.middle, self.to, self.size, self.angle = middle, middle, 1, 0
	return self
end

function Target:Place(p)
	local x, y, z = p[1] - self.middle[1], p[2] - self.middle[2], p[3] - self.middle[3]
	local c, s = math.cos(self.angle) * self.size, math.sin(self.angle) * self.size
	return {x * self.size + self.to[1], y * c - z * s + self.to[2], y * s + z * c + self.to[3]}
end

function Target:Update()
	local head = self.head
	self.grid = {}

	for i = 0, head.count - 1 do
		local o = i * 3
		local p = self:Place{head.points[o], head.points[o + 1], head.points[o + 2]}
		self.points[o], self.points[o + 1], self.points[o + 2] = p[1], p[2], p[3]
		local key = floor(p[1] / CELL) * 1000003 + floor(p[2] / CELL) * 1009 + floor(p[3] / CELL)
		self.grid[key] = self.grid[key] or {}
		table.insert(self.grid[key], i)
	end

	self.normals = get_normals(self.points, head.count, head.triangles, head.index_count)
end

-- the nearest place that faces about the same way: x, y, z, its normal and how far it is
function Target:Find(x, y, z, nx, ny, nz)
	local points, normals = self.points, self.normals
	local cx, cy, cz = floor(x / CELL), floor(y / CELL), floor(z / CELL)
	local least, nearest = math.huge, nil

	for ring = 0, 4 do
		for i = -ring, ring do
			for j = -ring, ring do
				for k = -ring, ring do
					if max(abs(i), abs(j), abs(k)) == ring then
						for _, point in ipairs(self.grid[(cx + i) * 1000003 + (cy + j) * 1009 + cz + k] or {}) do
							local o = point * 3

							if normals[o] * nx + normals[o + 1] * ny + normals[o + 2] * nz > 0.3 then
								local far = (points[o] - x) ^ 2 + (points[o + 1] - y) ^ 2 + (points[o + 2] - z) ^ 2

								if far < least then least, nearest = far, point end
							end
						end
					end
				end
			end
		end

		if nearest and sqrt(least) < ring * CELL then break end
	end

	if not nearest then return end

	local o = nearest * 3
	local px, py, pz, mx, my, mz = points[o], points[o + 1], points[o + 2], normals[o], normals[o + 1], normals[o + 2]

	for _, first in ipairs(self.around[nearest]) do
		local t = self.head.triangles
		local a, b, c = t[first] * 3, t[first + 1] * 3, t[first + 2] * 3

		for i = 0, 6 do
			for j = 0, 6 - i do
				local s, r = i / 6, j / 6
				local q = 1 - s - r
				local ax = points[a] * q + points[b] * s + points[c] * r
				local ay = points[a + 1] * q + points[b + 1] * s + points[c + 1] * r
				local az = points[a + 2] * q + points[b + 2] * s + points[c + 2] * r
				local far = (ax - x) ^ 2 + (ay - y) ^ 2 + (az - z) ^ 2

				if far < least then
					least, px, py, pz = far, ax, ay, az
					mx = normals[a] * q + normals[b] * s + normals[c] * r
					my = normals[a + 1] * q + normals[b + 1] * s + normals[c + 1] * r
					mz = normals[a + 2] * q + normals[b + 2] * s + normals[c + 2] * r
				end
			end
		end
	end

	local length = max(sqrt(mx * mx + my * my + mz * mz), 1e-20)
	return px, py, pz, mx / length, my / length, mz / length, sqrt(least)
end

-- the size, the turn and the place with which the pairs {from the head, of the person} are closest
function Target:Align(pairs_of)
	local count, from, to = #pairs_of, {0, 0, 0}, {0, 0, 0}

	for _, pair in ipairs(pairs_of) do
		for axis = 1, 3 do
			from[axis] = from[axis] + pair[1][axis] / count
			to[axis] = to[axis] + pair[2][axis] / count
		end
	end

	local across, along, turned, square = 0, 0, 0, 0

	for _, pair in ipairs(pairs_of) do
		local x, y, z = pair[1][1] - from[1], pair[1][2] - from[2], pair[1][3] - from[3]
		local u, v, w = pair[2][1] - to[1], pair[2][2] - to[2], pair[2][3] - to[3]
		across, along, turned = across + x * u, along + y * v + z * w, turned + y * w - z * v
		square = square + x * x + y * y + z * z
	end

	local angle, size = math.atan2(turned, along), (across + sqrt(along * along + turned * turned)) / square
	local x, y, z = self.to[1] - from[1], self.to[2] - from[2], self.to[3] - from[3]
	local c, s = math.cos(angle) * size, math.sin(angle) * size
	self.to = {x * size + to[1], y * c - z * s + to[2], y * s + z * c + to[3]}
	self.angle, self.size = self.angle + angle, self.size * size
	self:Update()
end

local function get_nearest(list, x, y, z)
	local least, nearest = math.huge, nil

	for _, p in ipairs(list) do
		local far = (p[1] - x) ^ 2 + (p[2] - y) ^ 2 + (p[3] - z) ^ 2

		if far < least then least, nearest = far, p end
	end

	return nearest
end

local function fit(info)
	local outfit = import("lua/body/outfits/" .. info.outfit .. ".lua")
	local build = table.copy(outfit.build)
	build.body, build[figure.Shape] = outfit.body, nil
	local plain = figure.GetWeights(build)
	local model = body_model.Get(outfit.body)
	local person = face.New(model)
	-- styles go with both sides being the same
	person:SetStyle({even = 1})
	person:SetWeights(plain)
	local target = new_target(info.path)
	local count, points = model.count, person.points
	local wanted = ffi.new("float[?]", model.point_count * 3)
	ffi.copy(wanted, points, ffi.sizeof(wanted))
	-- with the turns of the triangles of the head
	local triangles = ffi.new("int32_t[?]", model.index_count)

	for i = 0, model.index_count - 1, 3 do
		triangles[i], triangles[i + 1], triangles[i + 2] = model.triangles[i], model.triangles[i + 2], model.triangles[i + 1]
	end

	local parts, names = regions.parts, regions.names
	assert(#parts == model.skin_count, "the regions are of another file")
	local eyes = {model.left_eye, model.right_eye}

	local function get_place(point)
		return {points[point * 3], points[point * 3 + 1], points[point * 3 + 2]}
	end

	do
		local a, b = get_place(eyes[1]), get_place(eyes[2])
		target.to = {0, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2}
		target.size = (a[1] - b[1]) / (target.eyes[1][1] - target.eyes[2][1])
		target:Update()
	end

	local eye_height = get_place(eyes[1])[2]
	local samples, total, body = {}, 0, {}
	local is_ear = {}

	for i = 0, model.skin_count - 1 do
		local part, other = names[parts[i + 1] + 1], model.mirror[i]
		local height = points[i * 3 + 1] - eye_height
		is_ear[i] = part == "ears"

		-- both sides alike
		if min(i, other) % (part == "" and 6 or 3) == 0 and part and height > -0.1 then
			samples[#samples + 1] = {i, PARTS[part]}
			total = total + PARTS[part]
		elseif height < -0.2 and min(i, other) % 23 == 0 then
			body[#body + 1] = i
		end
	end

	local rows = {}

	local function get_row(point, axis)
		local key = point * 3 + axis

		if not rows[key] then
			rows[key] = ffi.new("double[?]", count)
			model:AddRow(point, axis, 1, rows[key], 1)
		end

		return rows[key]
	end

	local matrix, vector = ffi.new("double[?]", count * count), ffi.new("double[?]", count)
	local row = ffi.new("double[?]", count)

	-- the mean of some points along a direction has to go this far from where it is without weights
	local function add(list, nx, ny, nz, goal, weight)
		ffi.fill(row, ffi.sizeof(row))

		for _, point in ipairs(list) do
			local x, y, z = get_row(point, 0), get_row(point, 1), get_row(point, 2)
			local o = point * 3
			goal = goal - (model.mean[o] * nx + model.mean[o + 1] * ny + model.mean[o + 2] * nz) / #list

			for k = 0, count - 1 do
				row[k] = row[k] + (x[k] * nx + y[k] * ny + z[k] * nz) / #list
			end
		end

		for i = 0, count - 1 do
			local by, o = row[i] * weight, i * count
			vector[i] = vector[i] + by * goal

			for j = 0, i do
				matrix[o + j] = matrix[o + j] + by * row[j]
			end
		end
	end

	local function add_place(list, p, weight)
		add(list, 1, 0, 0, p[1], weight)
		add(list, 0, 1, 0, p[2], weight)
		add(list, 0, 0, 1, p[3], weight)
	end

	local nostrils = {}

	for index, side in ipairs{1, -1} do
		nostrils[index] = find_nostril(
			model.mean,
			get_normals(model.mean, model.skin_count, triangles, model.index_count),
			triangles,
			model.index_count,
			model.skin_count,
			side,
			{0, model.mean[eyes[1] * 3 + 1], 0}
		)
	end

	-- one step closer: what the head is matched with goes to pairs_of
	local function step(close)
		local normals, pairs_of = get_normals(points, model.skin_count, triangles, model.index_count), {}
		ffi.fill(matrix, ffi.sizeof(matrix))
		ffi.fill(vector, ffi.sizeof(vector))

		for k = 0, count - 1 do
			matrix[k * count + k] = 1
		end

		for _, sample in ipairs(samples) do
			local o = sample[1] * 3
			local x, y, z, nx, ny, nz, far = target:Find(
				points[o],
				points[o + 1],
				points[o + 2],
				normals[o],
				normals[o + 1],
				normals[o + 2]
			)

			if x and far < 0.02 then
				local weight, list = SURE / total * sample[2] / (close * close), {sample[1]}
				add(list, nx, ny, nz, nx * x + ny * y + nz * z, weight)
				add_place(list, {x, y, z}, weight * ALONG)

				if not is_ear[sample[1]] then
					pairs_of[#pairs_of + 1] = {{x, y, z}, get_place(sample[1])}
				end
			end
		end

		local anchor = ANCHOR / (close * close)

		-- each point of one to the nearest of the other, and the other way around
		local function add_curve(list, curve)
			for _, point in ipairs(list) do
				local p = get_place(point)
				add_place({point}, get_nearest(curve, p[1], p[2], p[3]), anchor / #list)
			end

			for _, p in ipairs(curve) do
				local least, nearest = math.huge, nil

				for _, point in ipairs(list) do
					local q = get_place(point)
					local far = (p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2

					if far < least then least, nearest = far, point end
				end

				add_place({nearest}, p, anchor / #curve)
			end
		end

		local function place_all(list)
			local out = {}

			for i, p in ipairs(list) do
				out[i] = target:Place(p)
			end

			return out
		end

		for index, eye in ipairs(eyes) do
			local ball = target.eyes[index]
			add_curve(model.lids[index].inner, place_all(target.lids[index]))
			add_place({eye}, target:Place(ball), anchor / 5)

			if target.nostrils[index] and #nostrils[index] > 5 then
				add_place(nostrils[index], target:Place(target.nostrils[index]), anchor / 5)
			end

			for i, point in ipairs(find_ear(points, 0, model.skin_count - 1, index == 1 and 1 or -1, function(i)
				return is_ear[i]
			end)) do
				add_place({point}, target:Place(target.ears[index][i]), anchor / 40)
			end
		end

		add_curve(regions.lips, place_all(target.lips))

		for _, point in ipairs(body) do
			local o = point * 3
			add_place(
				{point},
				{wanted[o], wanted[o + 1], wanted[o + 2]},
				BODY_SURE / #body / BODY_CLOSE ^ 2
			)
		end

		face.Factor(matrix, count)
		face.Solve(matrix, count, vector)
		person:SetWeights(vector)
		target:Align(pairs_of)
	end

	local function report(name)
		local normals, all, sums = get_normals(points, model.skin_count, triangles, model.index_count), {}, {}

		for i = 0, model.skin_count - 1 do
			local part, o = names[parts[i + 1] + 1], i * 3

			if part and part ~= "" and part ~= "ears" then
				local x, _, _, _, _, _, far = target:Find(
					points[o],
					points[o + 1],
					points[o + 2],
					normals[o],
					normals[o + 1],
					normals[o + 2]
				)

				for _, key in ipairs(x and {"all", part} or {}) do
					sums[key] = sums[key] or {}
					table.insert(sums[key], far * 1000)
				end
			end
		end

		local out, most = {}, 0

		for key, list in pairs(sums) do
			local sum = 0

			for _, far in ipairs(list) do
				sum = sum + far / #list
			end

			out[#out + 1] = ("%s %.2f"):format(key, sum)
		end

		table.sort(out)

		for k = 0, count - 1 do
			most = max(most, abs(person.weights[k]))
		end

		logf(
			"%s, %s: %.0f%% of how unusual somebody can be, at most %.1f in one way, the head is %.3f as large and turned by %.1f. Millimeters off: %s\n",
			info.name,
			name,
			person:GetLength() / person:GetMostLength() * 100,
			most,
			target.size,
			math.deg(target.angle),
			table.concat(out, ", ")
		)
	end

	local best

	for _, close in ipairs(CLOSE) do
		for _ = 1, TURNS do
			step(close)
		end

		local most = 0

		for k = 0, count - 1 do
			most = max(most, abs(person.weights[k]))
		end

		if best and (person:GetLength() > person:GetMostLength() or most > face.Limit) then
			break
		end

		best = {person:CopyWeights(), target.to, target.size, target.angle, close}
	end

	person:SetWeights(best[1])
	target.to, target.size, target.angle = best[2], best[3], best[4]
	target:Update()
	report(("a person, %.1f mm"):format(best[5] * 1000))
	local own = ffi.new("double[?]", count)

	for k = 0, count - 1 do
		own[k] = best[1][k] - plain[k]
	end

	logn(info.outfit, " shape = \"", figure.Encode(own, count), "\"")
	-- what is left, as a move of each point
	local moves, human = ffi.new("double[?]", model.point_count * 3), ffi.new("float[?]", model.point_count * 3)
	ffi.copy(human, points, ffi.sizeof(human))
	local near, is_listed = {}, {}

	for i = 0, model.skin_count - 1 do
		near[i], is_listed[i] = {}, {}
	end

	for quad = 0, model.header.quads - 1 do
		for k = 0, 3 do
			local a = model.corners[model.quads[quad * 4 + k]]
			local b = model.corners[model.quads[quad * 4 + (k + 1) % 4]]

			if a ~= b and not is_listed[a][b] then
				is_listed[a][b], is_listed[b][a] = true, true
				table.insert(near[a], b)
				table.insert(near[b], a)
			end
		end
	end

	-- how much of the style a point has, and those that are only between others
	local shares, is_between, curves = {}, {}, {}

	for index in ipairs(eyes) do
		for _, point in ipairs(model.lids[index].inner) do
			curves[point] = {}

			for i, p in ipairs(target.lids[index]) do
				curves[point][i] = target:Place(p)
			end
		end
	end

	for i = 0, model.skin_count - 1 do
		local t = math.clamp((eye_height - human[i * 3 + 1] - NECK_FROM) / (NECK_TO - NECK_FROM), 0, 1)
		shares[i] = 1 - t * t * (3 - 2 * t)
		is_between[i] = not curves[i] and shares[i] > 0 and (parts[i + 1] < 0 or is_ear[i])
	end

	-- both sides the same
	local function mirror()
		for i = 0, model.point_count - 1 do
			local other = model.mirror[i]

			if other >= i and i ~= model.radii then
				local a, b = i * 3, other * 3
				local x, y, z = (moves[a] - moves[b]) / 2, (moves[a + 1] + moves[b + 1]) / 2, (moves[a + 2] + moves[b + 2]) / 2
				moves[a], moves[a + 1], moves[a + 2] = x, y, z
				moves[b], moves[b + 1], moves[b + 2] = -x, y, z
			end
		end
	end

	local function show()
		mirror()

		for i = 0, model.point_count * 3 - 1 do
			points[i] = human[i] + moves[i]
		end
	end

	local lip_line = {}

	for i, p in ipairs(target.lips) do
		lip_line[i] = target:Place(p)
	end

	-- where the two lips touch, and the skin around that. What touches moves alike, so that they stay as closed as they are
	local touching, around_lips = {}, {}

	do
		local normals = get_normals(human, model.skin_count, triangles, model.index_count)
		local uppers, lowers, is_touching = {}, {}, {}
		local low, high = lip_line[1], lip_line[#lip_line]

		for i = 0, model.skin_count - 1 do
			local o = i * 3
			local part = names[parts[i + 1] + 1]

			if (part == "lips" or part == "mouth") and human[o] > low[1] and human[o] < high[1] then
				around_lips[#around_lips + 1] = i

				if normals[o + 1] < -0.2 then uppers[#uppers + 1] = i end

				if normals[o + 1] > 0.2 then lowers[#lowers + 1] = i end
			end
		end

		for _, upper in ipairs(uppers) do
			for _, lower in ipairs(lowers) do
				local a, b = upper * 3, lower * 3

				if
					(human[a] - human[b]) ^ 2 + (human[a + 1] - human[b + 1]) ^ 2 + (human[a + 2] - human[b + 2]) ^ 2 < TOUCH ^ 2
				then
					is_touching[upper], is_touching[lower] = true, true
				end
			end
		end

		for _, point in ipairs(regions.lips) do
			if human[point * 3] > low[1] and human[point * 3] < high[1] then is_touching[point] = true end
		end

		local other = {}

		for _, point in ipairs(around_lips) do
			if not is_touching[point] then other[#other + 1] = point end
		end

		around_lips = other

		for point in pairs(is_touching) do
			touching[#touching + 1] = point
		end

		table.sort(touching)
		logf("%s: %d points of the lips touch\n", info.name, #touching)
	end

	local function move_lips(by)
		for _, point in ipairs(touching) do
			local x, up, forward = points[point * 3], 0, 0
			local sum, total = 0, 0

			for _, other in ipairs(touching) do
				local weight = math.exp(-((points[other * 3] - x) / 0.002) ^ 2)
				sum, total = sum + points[other * 3 + 1] * weight, total + weight
			end

			for i = 2, #lip_line do
				local a, b = lip_line[i - 1], lip_line[i]

				if x <= b[1] or i == #lip_line then
					up = a[2] + (b[2] - a[2]) * math.clamp((x - a[1]) / (b[1] - a[1]), 0, 1) - sum / total

					break
				end
			end

			sum, total = 0, 0

			for _, other in ipairs(around_lips) do
				local weight = math.exp(-((points[other * 3] - x) / 0.003) ^ 2)
				sum, total = sum + by[other * 3 + 2] * weight, total + weight
			end

			by[point * 3], by[point * 3 + 1], by[point * 3 + 2] = 0, up, sum / total
		end
	end

	for _, passes in ipairs(EVEN) do
		local normals = get_normals(points, model.skin_count, triangles, model.index_count)
		local by = ffi.new("double[?]", model.skin_count * 3)

		for i = 0, model.skin_count - 1 do
			local o = i * 3

			if shares[i] > 0 and not is_between[i] then
				local x, y, z, _, far

				if curves[i] then
					local p = get_nearest(curves[i], points[o], points[o + 1], points[o + 2])
					x, y, z, far = p[1], p[2], p[3], 0
				else
					x, y, z, _, _, _, far = target:Find(
						points[o],
						points[o + 1],
						points[o + 2],
						normals[o],
						normals[o + 1],
						normals[o + 2]
					)
				end

				if x and far < 0.012 then
					by[o] = (x - points[o]) * shares[i]
					by[o + 1] = (y - points[o + 1]) * shares[i]
					by[o + 2] = (z - points[o + 2]) * shares[i]
				end
			end
		end

		move_lips(by)

		for _ = 1, passes do
			local even = ffi.new("double[?]", model.skin_count * 3)

			for i = 0, model.skin_count - 1 do
				if shares[i] > 0 then
					for axis = 0, 2 do
						local sum, used = 0, 0

						for _, other in ipairs(near[i]) do
							if not is_between[other] then
								sum, used = sum + by[other * 3 + axis], used + 1
							end
						end

						even[i * 3 + axis] = used > 0 and
							not is_between[i] and
							(
								by[i * 3 + axis] + sum / used
							) / 2 or
							0
					end
				end
			end

			by = even
			move_lips(by)
		end

		for i = 0, model.skin_count * 3 - 1 do
			moves[i] = moves[i] + by[i]
		end

		show()
	end

	-- the ears, the sockets and the inside of the mouth go along with what is around them
	for _ = 1, 600 do
		for i = 0, model.skin_count - 1 do
			if is_between[i] and #near[i] > 0 then
				for axis = 0, 2 do
					local sum = 0

					for _, other in ipairs(near[i]) do
						sum = sum + moves[other * 3 + axis]
					end

					moves[i * 3 + axis] = moves[i * 3 + axis] * -0.6 + sum / #near[i] * 1.6
				end
			end
		end
	end

	for index, eye in ipairs(eyes) do
		local p = target:Place(target.eyes[index])

		for axis = 0, 2 do
			moves[eye * 3 + axis] = p[axis + 1] - human[eye * 3 + axis]
		end

		moves[model.radii * 3 + index - 1] = target.eyes[index].radius * target.size - human[model.radii * 3 + index - 1]
	end

	show()
	report("with the style")
	logf(
		"%s: the eyeballs are %.2f mm in radius, those of the person %.2f, nostrils of %d and %d points\n",
		info.name,
		points[model.radii * 3] * 1000,
		human[model.radii * 3] * 1000,
		#nostrils[1],
		#nostrils[2]
	)

	if os.getenv("OUT") then
		local folder = os.getenv("OUT") .. "/" .. info.name
		write_obj(folder .. "_wanted.obj", target.points, target.head.count, target.head.triangles, target.head.index_count)
		write_obj(folder .. "_person.obj", human, model.skin_count, model.triangles, model.head_index_count, true)
		write_obj(folder .. "_style.obj", points, model.skin_count, model.triangles, model.head_index_count, true)
	end

	return moves, model.point_count
end

local function pack(name, moves, count)
	local used, most = {}, 0

	for i = 0, count - 1 do
		local far = max(abs(moves[i * 3]), abs(moves[i * 3 + 1]), abs(moves[i * 3 + 2]))

		if far > 0.00001 then
			used[#used + 1] = i
			most = max(most, far)
		end
	end

	local scale = most / 32767
	local points, packed = ffi.new("uint16_t[?]", #used, used), ffi.new("int16_t[?]", #used * 3)

	for i, point in ipairs(used) do
		for axis = 0, 2 do
			packed[(i - 1) * 3 + axis] = math.round(moves[point * 3 + axis] / scale)
		end
	end

	return {name = name, points = #used, scale = scale},
	ffi.string(points, ffi.sizeof(points)) .. ffi.string(packed, ffi.sizeof(packed))
end

local ok, message = xpcall(
	function()
		local header, data, only = {version = 1, styles = {}}, {}, os.getenv("HEAD")

		for _, info in ipairs(HEADS) do
			if not only or only == info.name then
				local moves, count = fit(info)
				table.insert(header.styles, (select(1, pack(info.name, moves, count))))
				table.insert(data, (select(2, pack(info.name, moves, count))))
			end
		end

		if not only then
			local all = table.concat(data)
			assert(fs.write_file(OUT, json.encode(header) .. "\n" .. deflate.Encode(ffi.cast("const uint8_t *", all), #all, 4)))
			logn("wrote ", OUT)
		end
	end,
	debug.traceback
)

if not ok then logn("failed: ", message) end

system.ShutDown(ok and 0 or 1)
