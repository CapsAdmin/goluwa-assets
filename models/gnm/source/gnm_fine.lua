-- compresses what gnm_fine.py left in the folder FINE, see there
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local FOLDER = assert(os.getenv("FINE"), "FINE is the folder that gnm_fine.py wrote to")
local OUT = "addons/goluwa-assets/textures/gnm/"

for _, info in ipairs{{"skin_pored", 512, 512}, {"skin_net", 512, 512}, {"skin_lips", 512, 1024}} do
	local name, width, height = unpack(info)
	local pixels = assert(fs.read_file(FOLDER .. "/" .. name .. ".rgba"))
	local data = texture_compress.Recompress{
		sources = {{pixels = ffi.cast("uint8_t *", pixels), width = width, height = height}},
		format = "bc7",
		kind = "linear",
	}
	assert(fs.write_file(OUT .. name .. ".dds", data))
	logn(name, " ", #data, " bytes")
end

assert(fs.write_file(OUT .. "skin_ways.png", assert(fs.read_file(FOLDER .. "/skin_ways.png"))))
import("goluwa/system.lua").ShutDown(0)
