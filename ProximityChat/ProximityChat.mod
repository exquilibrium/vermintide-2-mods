return {
	run = function()
		fassert(rawget(_G, "new_mod"), "`ProximityChat` mod must be lower than Vermintide Mod Framework in your launcher's load order.")

		new_mod("ProximityChat", {
			mod_script       = "scripts/mods/ProximityChat/ProximityChat",
			mod_data         = "scripts/mods/ProximityChat/ProximityChat_data",
			mod_localization = "scripts/mods/ProximityChat/ProximityChat_localization",
		})
	end,
	packages = {
		"resource_packages/ProximityChat/ProximityChat",
	},
}
