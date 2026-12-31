-- writes what gnm_muscles.lua needs of our makehuman bodies, which the game had until December 2026: the typical ones and those of a bodybuilder. Run in a folder
-- with the engine as it was in 414f22182^ and models/body of goluwa-assets as in ebc6b76^:
--
--	OUT=<file to write> luajit glw --cli lua makehuman_muscles.lua
local json = import("goluwa/codecs/json.lua")
local fs = import("goluwa/filesystem/fs.lua")
local system = import("goluwa/system.lua")
local bodies = import("lua/body/bodies.lua")
local makehuman = import("lua/body/makehuman.lua")
local path = assert(os.getenv("OUT"), "OUT=<file to write>")
local BUILDS = {
	typical = {muscle = 0.5, weight = 0.5},
	muscular = {
		muscle = 1,
		weight = 0.75,
		torso_neck = 0.8,
		torso_shoulders = 0.8,
		torso_v_shape = 0.9,
		torso_back = 0.9,
		torso_pectorals = 0.9,
		torso_waist = -0.5,
		torso_belly = -0.5,
		torso_tone = 0.6,
		arms_upper = 1,
		legs_thighs = 0.6,
		legs_calves = 0.5,
	},
}
local source = bodies.GetSource()
local out = {faces = {}, bodies = {}}

for i = 0, source.header.faces.body * 4 - 1 do
	out.faces[i + 1] = tonumber(source.faces[i])
end

for _, body in ipairs{"male", "female"} do
	out.bodies[body] = {}

	for name, build in pairs(BUILDS) do
		build.body = body
		local positions, points, i = makehuman.GetShape(source, build, true).positions, {}, 0

		while positions[i] do
			local p = positions[i]
			points[i + 1] = {p.x, p.y, p.z}
			i = i + 1
		end

		out.bodies[body][name] = points
	end
end

assert(fs.write_file(path, json.encode(out)))
system.ShutDown(0)
