-- behind everything else, so that any addon can replace a file by having one at the same path
return {
	name = "goluwa-assets",
	priority = -10,
	-- for the scripts in the source folders, which make the files next to them
	dependencies = {"dae_loader", "game", "gnm_head"},
}
