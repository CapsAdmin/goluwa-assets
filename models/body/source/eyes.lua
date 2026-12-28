-- the part of eyes.ts that needs the engine: writes the textures out of the pixels it left in the folder EYES
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local FOLDER = assert(os.getenv("EYES"), "EYES is the folder with the pixels")

for name, size in pairs{eye_iris = {2048, 512}, eye_veins = {1024, 1024}} do
	local pixels = assert(fs.read_file(FOLDER .. "/" .. name .. ".rgba"))
	local data = texture_compress.Recompress{
		sources = {
			{pixels = ffi.cast("uint8_t *", pixels), width = size[1], height = size[2]},
		},
		format = "bc7",
		kind = "linear",
	}
	assert(fs.write_file("addons/goluwa-assets/textures/body/" .. name .. ".dds", data))
	logn(name, " ", #data, " bytes")
end

import("goluwa/system.lua").ShutDown(0)
