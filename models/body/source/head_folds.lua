-- the parts of head_folds.ts that need the engine: writes the head of MakeHuman, which the game had until December 2026 (lua/body/makehuman.lua), as head.txt into the folder FOLDS, with the place of each vertex on
-- its texture in pixels, and the textures out of the pixels that head_folds.ts left there
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local bodies = import("lua/body/bodies.lua")
local makehuman = import("lua/body/makehuman.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local FOLDER = assert(os.getenv("FOLDS"), "FOLDS is a folder for what is in between")
local HEAD_SIZE, SIZE = 1372, 1024
local source = bodies.GetSource()
local shape = makehuman.GetShape(source, {body = "male", muscle = 0.5, weight = 0.5}, true)
local known, lines = {}, {}

for _, face in ipairs(makehuman.GetLayout(source, shape, {}).head) do
	for _, vertex in ipairs(face) do
		if not known[vertex] then
			known[vertex] = true
			local p = shape.positions[vertex.a]
			table.insert(
				lines,
				string.format("v %.6f %.6f %.6f %.3f %.3f", p.x, p.y, p.z, vertex.u * HEAD_SIZE, vertex.v * HEAD_SIZE)
			)
		end
	end
end

assert(fs.write_file(FOLDER .. "/head.txt", table.concat(lines, "\n")))

for _, name in ipairs{"head_folds", "head_folds_depth"} do
	local pixels = fs.read_file(FOLDER .. "/" .. name .. ".rgba")

	if pixels then
		local data = texture_compress.Recompress{
			sources = {
				{pixels = ffi.cast("uint8_t *", pixels), width = SIZE, height = SIZE},
			},
			format = "bc5",
			kind = "linear",
		}
		assert(fs.write_file("addons/goluwa-assets/textures/body/" .. name .. ".dds", data))
		logn(name, " ", #data, " bytes")
	end
end

import("goluwa/system.lua").ShutDown(0)
