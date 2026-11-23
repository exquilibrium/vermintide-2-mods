local mod = get_mod("ProximityChat")

local mod_data = {
	name = "ProximityChat",
	description = mod:localize("mod_description"),
	is_togglable = true,
}

mod_data.options = {
	widgets = {
		{
			setting_id = "range",
			type = "numeric",
			tooltip = "range_tooltip",
			default_value = 30,
			decimals_number = 0,
			range = {5, 100},
		},
		{
			setting_id = "hysteresis",
			type = "numeric",
			tooltip = "hysteresis_tooltip",
			default_value = 3,
			decimals_number = 0,
			range = {0, 20},
		},
		{
			setting_id = "falloff",
			type = "checkbox",
			tooltip = "falloff_tooltip",
			default_value = true,
			sub_widgets = {
				{
					setting_id = "falloff_method",
					type = "dropdown",
					tooltip = "falloff_method_tooltip",
					default_value = "reliable",
					options = {
						{text = "falloff_method_reliable", value = "reliable"},
						{text = "falloff_method_engine", value = "engine"},
					},
				},
				{
					setting_id = "min_volume",
					type = "numeric",
					tooltip = "min_volume_tooltip",
					default_value = 15,
					decimals_number = 0,
					range = {0, 100},
				},
			},
		},
		{
			setting_id = "voice_3d",
			type = "checkbox",
			tooltip = "voice_3d_tooltip",
			default_value = false,
		},
		{
			setting_id = "gate_dead",
			type = "checkbox",
			tooltip = "gate_dead_tooltip",
			default_value = true,
		},
	},
}

return mod_data
