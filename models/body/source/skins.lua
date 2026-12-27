-- compresses the images made by skins.py into textures/body/skin_*.dds, with the encoder of the engine:
-- SKINS=<folder of the images> luajit glw --3d --background --exit-on-error --no-audio lua addons/goluwa-assets/models/body/source/skins.lua
local fs = import("goluwa/filesystem/fs.lua")
local codec = import("goluwa/codec.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local OUT = "addons/goluwa-assets/textures/body/"
fs.create_directory_recursive(OUT)

for name, config in pairs{
	skin_male = {format = "bc7", kind = "srgb"},
	skin_female = {format = "bc7", kind = "srgb"},
	skin_normal = {format = "bc5", kind = "normal"},
} do
	local path = os.getenv("SKINS") .. "/" .. name .. ".png"
	local image = assert(codec.DecodeData(path, assert(fs.read_file(path))))
	local data = texture_compress.Recompress{
		sources = {{pixels = image.buffer:GetBuffer(), width = image.width, height = image.height}},
		format = config.format,
		kind = config.kind,
	}
	assert(fs.write_file(OUT .. name .. ".dds", data))
	logn(name, " ", image.width, "x", image.height, " ", #data, " bytes")
end

import("goluwa/system.lua").ShutDown(0)
