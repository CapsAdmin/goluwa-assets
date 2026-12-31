-- makes the files of models/hair out of the cards of the hair of a collada model (strips.Convert in addons/gnm_head/lua/hair/strips.lua), run in the
-- folder of the engine:
--   luajit glw --3d --background lua ./addons/goluwa-assets/models/hair/source/hair.lua
local hair = import("lua/hair/hair.lua")
local strips = import("lua/hair/strips.lua")

for name, info in pairs{
	spikes = {folder = "local_stuff/cloud_strife/", model = "Cloud Strife.dae", painting = "PC0000_00_Hair_A.png"},
	braid = {folder = "local_stuff/aerith_gainsborough/", model = "Aerith Gainsborough.dae", painting = "PC0003_00_Hair_A.png"},
} do
	strips.Convert(
		{
			path = info.folder .. info.model,
			painting = info.folder .. info.painting,
			unit = 0.1,
			hair = "Hair",
			head = "Head",
			eyes = "Eyes",
			like = hair.Skulls.layered_cut,
		},
		"addons/goluwa-assets/models/hair/" .. name .. ".bin"
	)
	logn(name)
end

import("goluwa/system.lua").ShutDown(0)
