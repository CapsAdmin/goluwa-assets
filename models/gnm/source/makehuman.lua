-- writes what gnm_body.py needs of the game: the bones of its characters, and our makehuman bodies on them with the coordinates on their
-- textures (lua/body/makehuman.lua, which the game had until December 2026)
--
--	OUT=<file to write> luajit glw lua addons/goluwa-assets/models/gnm/source/makehuman.lua
local json = import("goluwa/codecs/json.lua")
local fs = import("goluwa/filesystem/fs.lua")
local system = import("goluwa/system.lua")
local bodies = import("lua/body/bodies.lua")
local makehuman = import("lua/body/makehuman.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local path = assert(os.getenv("OUT"), "OUT=<file to write>")
local source = bodies.GetSource()
local out = {bodies = {}, bones = {}}

local function get_mesh(faces)
	local ids, count, mesh = {}, 0, {faces = {}, points = {}, uvs = {}}

	for i, face in ipairs(faces) do
		local corners = {}

		for k, vertex in ipairs(face) do
			if not ids[vertex] then
				count = count + 1
				ids[vertex] = count - 1
				mesh.points[count], mesh.uvs[count] = vertex.a, {vertex.u, vertex.v}
			end

			corners[k] = ids[vertex]
		end

		mesh.faces[i] = corners
	end

	return mesh
end

for _, name in ipairs{"male", "female"} do
	local build = makehuman.GetShape(source, {body = name, muscle = 0.5, weight = 0.5}, true)

	if not out.head then
		local layout = makehuman.GetLayout(source, build)
		out.head, out.skin = get_mesh(layout.head), get_mesh(layout.skin)
	end

	local positions, i = {}, 0

	while build.positions[i] do
		local p = build.positions[i]
		positions[i + 1] = {p.x, p.y, p.z}
		i = i + 1
	end

	out.bodies[name], out.bones[name] = positions, body_skeleton.GetModelBones(name)
end

assert(fs.write_file(path, json.encode(out)))
system.ShutDown(0)
