-- makes models/gnm/muscles.bin: how the skin of a bodybuilder is further out than that of the typical man or woman. The people GNM is made of are ordinary ones,
-- so nobody it has gets there. It is what our makehuman bodies did, which are on the same skeleton. Run in the folder of the engine:
--
--	MUSCLES=<what makehuman_muscles.lua wrote> luajit glw --cli lua ./addons/goluwa-assets/models/gnm/source/gnm_muscles.lua
--
-- The file is as styles.bin (gnm_styles.lua), with "male" and "female".
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local json = import("goluwa/codecs/json.lua")
local deflate = import("goluwa/codecs/deflate.lua")
local system = import("goluwa/system.lua")
local figure = import("lua/gnm/figure.lua")
local bodies = import("lua/body/bodies.lua")
local OUT = "addons/goluwa-assets/models/gnm/muscles.bin"
-- a point goes along with those of the other body around the nearest one, in meters
local AROUND = 0.008
-- how often what they do is evened out over the skin
local EVEN = 6
-- the head and the feet stay as they are, and so do the hands, from and to this far along the forearm. The neck gets thicker up to these heights from the joint
-- of the head, which are lower in front, below the chin, than at the nape
local NECK_FROM, NECK_TO, NECK_TILT = -0.07, 0.01, 0.5
local FOOT_FROM, FOOT_TO = 0.16, 0.08
local WRIST_FROM, WRIST_TO = 0.55, 0.95
-- the legs do not grow toward each other where they are close already: from none in the middle to all of it this far to the side, below this height
local LEGS_APART, LEGS_FROM, LEGS_TO = 0.07, 0.9, 0.98
local source = json.decode(
	assert(
		fs.read_file(assert(os.getenv("MUSCLES"), "MUSCLES=<what makehuman_muscles.lua wrote>"))
	)
)

local function smoothstep(from, to, x)
	local t = math.max(math.min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function flatten(points)
	local out = ffi.new("double[?]", #points * 3)

	for i, p in ipairs(points) do
		out[i * 3 - 3], out[i * 3 - 2], out[i * 3 - 1] = p[1], p[2], p[3]
	end

	return out, #points
end

local function get_normals(points, count, faces)
	local out = ffi.new("double[?]", count * 3)

	for i = 1, #faces, 4 do
		local a, b, c, d = faces[i] * 3, faces[i + 1] * 3, faces[i + 2] * 3, faces[i + 3] * 3
		local ux, uy, uz = points[c] - points[a], points[c + 1] - points[a + 1], points[c + 2] - points[a + 2]
		local vx, vy, vz = points[d] - points[b], points[d + 1] - points[b + 1], points[d + 2] - points[b + 2]
		local x, y, z = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for k = 0, 3 do
			local o = faces[i + k] * 3
			out[o], out[o + 1], out[o + 2] = out[o] + x, out[o + 1] + y, out[o + 2] + z
		end
	end

	-- they point out of the body, whichever way around the faces are
	local out_of, top = 1, 0

	for i = 0, count - 1 do
		if points[i * 3 + 1] > points[top * 3 + 1] and out[i * 3 + 1] ~= 0 then
			top = i
		end
	end

	if out[top * 3 + 1] < 0 then out_of = -1 end

	for o = 0, count * 3 - 1, 3 do
		local length = math.max(math.sqrt(out[o] ^ 2 + out[o + 1] ^ 2 + out[o + 2] ^ 2), 1e-20) * out_of
		out[o], out[o + 1], out[o + 2] = out[o] / length, out[o + 1] / length, out[o + 2] / length
	end

	return out
end

local function get_moves(body)
	local typical = figure.GetTypical(body)
	local model = typical.person.model
	local count = model.skin_count
	local from, others = flatten(source.bodies[body].typical)
	local to = flatten(source.bodies[body].muscular)
	local normals = get_normals(from, others, source.faces)
	local near, moves = ffi.new("double[?]", others), ffi.new("double[?]", count * 3)
	local used = {}

	for i = 0, others - 1 do
		if normals[i * 3] ^ 2 + normals[i * 3 + 1] ^ 2 + normals[i * 3 + 2] ^ 2 > 0.5 then
			used[#used + 1] = i
		end
	end

	local furthest, far_sum = 0, 0

	for i = 0, count - 1 do
		local p, n = typical.positions[i], typical.normals[i]
		local nearest = math.huge

		for _, j in ipairs(used) do
			local o = j * 3
			local x, y, z = from[o] - p.x, from[o + 1] - p.y, from[o + 2] - p.z
			local facing = normals[o] * n.x + normals[o + 1] * n.y + normals[o + 2] * n.z
			-- one that faces another way is as if it was further away
			local d = x * x + y * y + z * z + (1 - facing) * 0.0012
			near[j] = d
			nearest = math.min(nearest, d)
		end

		local x, y, z, total = 0, 0, 0, 0

		for _, j in ipairs(used) do
			local d = near[j] - nearest

			if d < 9 * AROUND * AROUND then
				local share, o = math.exp(-d / (2 * AROUND * AROUND)), j * 3
				x, y, z = x + (to[o] - from[o]) * share,
				y + (to[o + 1] - from[o + 1]) * share,
				z + (to[o + 2] - from[o + 2]) * share
				total = total + share
			end
		end

		moves[i * 3], moves[i * 3 + 1], moves[i * 3 + 2] = x / total, y / total, z / total
		far_sum = far_sum + math.sqrt(nearest)
		furthest = math.max(furthest, math.sqrt(nearest))
	end

	logn(
		(
			"%s: %.1f mm from the other body, at most %.1f"
		):format(body, far_sum / count * 1000, furthest * 1000)
	)
	-- both sides the same
	local mirror, even = model.mirror, ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		local o, other = i * 3, mirror[i] * 3
		even[o], even[o + 1], even[o + 2] = (moves[o] + moves[other]) / 2,
		(moves[o + 1] + moves[other + 1]) / 2,
		(moves[o + 2] - moves[other + 2]) / 2
	end

	for _ = 1, EVEN do
		local sum, shares = ffi.new("double[?]", count * 3), ffi.new("double[?]", count)

		for first = 0, model.header.quads * 4 - 1, 4 do
			for k = 0, 3 do
				local a, b = model.corners[model.quads[first + k]], model.corners[model.quads[first + (k + 1) % 4]]
				shares[a], shares[b] = shares[a] + 1, shares[b] + 1

				for axis = 0, 2 do
					sum[a * 3 + axis] = sum[a * 3 + axis] + even[b * 3 + axis]
					sum[b * 3 + axis] = sum[b * 3 + axis] + even[a * 3 + axis]
				end
			end
		end

		for i = 0, count - 1 do
			if shares[i] > 0 then
				for o = i * 3, i * 3 + 2 do
					even[o] = (even[o] + sum[o] / shares[i]) / 2
				end
			end
		end
	end

	-- the axes of body_model.lua, whose x is their left and z forward
	local out = ffi.new("double[?]", count * 3)
	local wrist, elbow = 0, 0
	local head = bodies.Get(body).Joints.head

	for i = 0, count - 1 do
		wrist = math.max(wrist, typical.positions[i].z)
	end

	-- the fingers end at the furthest place to the side, and the arm goes straight there from the elbow
	elbow, wrist = wrist * 0.62, wrist * 0.86

	for i = 0, count - 1 do
		local p, o = typical.positions[i], i * 3
		local above = p.y - head[2] + (p.x - head[1]) * NECK_TILT
		local share = (1 - smoothstep(NECK_FROM, NECK_TO, above)) * smoothstep(FOOT_TO, FOOT_FROM, p.y)
		share = share * (
				1 - smoothstep(WRIST_FROM, WRIST_TO, (math.abs(p.z) - elbow) / (wrist - elbow))
			)
		local side = even[o + 2]

		if side * p.z < 0 then
			side = side * (
					1 - (
						1 - smoothstep(0, LEGS_APART, math.abs(p.z))
					) * (
						1 - smoothstep(LEGS_FROM, LEGS_TO, p.y)
					)
				)
		end

		out[o], out[o + 1], out[o + 2] = -side * share, even[o + 1] * share, even[o] * share
	end

	return out, count
end

local function pack(name, moves, count)
	local used, most = {}, 0

	for i = 0, count - 1 do
		local far = math.max(math.abs(moves[i * 3]), math.abs(moves[i * 3 + 1]), math.abs(moves[i * 3 + 2]))

		if far > 0.00001 then
			used[#used + 1] = i
			most = math.max(most, far)
		end
	end

	logn(("%s: %i points, at most %.1f mm"):format(name, #used, most * 1000))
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

local header, data = {version = 1, styles = {}}, {}

for i, body in ipairs{"male", "female"} do
	header.styles[i], data[i] = pack(body, get_moves(body))
end

local all = table.concat(data)
assert(
	fs.write_file(
		OUT,
		json.encode(header) .. "\n" .. deflate.Encode(ffi.cast("const uint8_t *", all), #all, 4)
	)
)
logn("wrote ", OUT)
system.ShutDown(0)
