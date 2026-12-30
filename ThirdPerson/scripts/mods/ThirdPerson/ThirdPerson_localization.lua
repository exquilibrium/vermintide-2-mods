return {
	mod_description = {
		en = "Play Vermintide 2 in third person. Bind a key to switch between first and third person view.",
	},

	MUC_fail = {
		en = "%s: Failed to check the Steam Workshop for updates.",
	},
	last_build = {
		en = "Last Build: 2026-12-30 21:44 UTC",
	},
	MUC_out_of_date = {
		en = "%s: A newer version is available on the Steam Workshop. Please update it.",
	},
	toggle_third_person_keybind = {
		en = "Toggle third person",
	},
	toggle_third_person_keybind_tooltip = {
		en = "Switch between first person and third person camera."
			.."\nUses the game's own built-in over-the-shoulder third person camera, which keeps working correctly through attacking, aiming, and blocking."
			.."\nDefault: Mouse Middle",
	},

	toggle_shoulder_side_keybind = {
		en = "Toggle shoulder side",
	},
	toggle_shoulder_side_keybind_tooltip = {
		en = "Switch the third person camera between the left and right shoulder."
			.."\nIf the Default Camera Position below is currently set to Center, this switches it to the right shoulder."
			.."\nDefault: None (unbound)",
	},

	model_opacity = {
		en = "Model Opacity",
	},
	model_opacity_tooltip = {
		-- %% because mod localization strings go through string.format
		en = "How visible your own character model is in third person (100%% = fully visible, 0%% = invisible). Does nothing in first person."
			.."\nDefault: 100%%",
	},
	model_opacity_unit = {
		en = "%%",
	},

	camera_settings_group = {
		en = "Camera Settings",
	},

	camera_shoulder_side = {
		en = "Default Camera Position",
	},
	camera_shoulder_side_tooltip = {
		en = "Which side of the character the third person camera sits on by default."
			.."\nDefault: Right shoulder",
	},
	camera_shoulder_side_left = {
		en = "Left shoulder",
	},
	camera_shoulder_side_right = {
		en = "Right shoulder",
	},
	camera_shoulder_side_center = {
		en = "Center",
	},

	camera_x_position = {
		en = "X Offset",
	},
	camera_x_position_tooltip = {
		en = "How far to the side of the character the camera sits."
			.."\nHas no effect while the default shoulder is set to Center."
			.."\nDefault: 0.75",
	},

	camera_y_position = {
		en = "Y Offset",
	},
	camera_y_position_tooltip = {
		en = "How high or low the camera sits. Negative values move it down, positive values move it up."
			.."\nDefault: 0.5",
	},

	camera_turn_horizontal = {
		en = "Yaw Offset",
	},
	camera_turn_horizontal_tooltip = {
		en = "Rotates the camera's view left/right."
			.."\nThis only changes which way the camera looks, not where it sits."
			.."\nDefault: 12",
	},

	camera_turn_vertical = {
		en = "Pitch Offset",
	},
	camera_turn_vertical_tooltip = {
		en = "Rotates the camera's view up/down, independent of the character's facing direction."
			.."\nThis only changes which way the camera looks, not where it sits."
			.."\nDefault: -7",
	},

	camera_distance = {
		en = "Distance from player",
	},
	camera_distance_tooltip = {
		en = "How far behind the character the camera sits. Negative values move the camera closer than the default position."
			.."\nDefault: 0.65",
	},

	zoom_settings_group = {
		en = "Zoom Settings",
	},

	camera_zoom_speed = {
		en = "Zoom Speed",
	},
	camera_zoom_speed_tooltip = {
		en = "How long the FOV takes to transition between zoom states (unzoomed, zoomed, weapon special zoom), in seconds."
			.."\nLower values transition faster."
			.."\nDefault: 0.2",
	},

	camera_fov_unzoomed = {
		en = "Unzoomed FOV",
	},
	camera_fov_unzoomed_tooltip = {
		en = "Vertical field of view, in degrees, used while not aiming a ranged weapon."
			.."\nDefault: 65",
	},

	camera_fov_zoomed = {
		en = "Zoomed FOV",
	},
	camera_fov_zoomed_tooltip = {
		en = "Vertical field of view, in degrees, used while aiming a ranged weapon (regular zoom)."
			.."\nLower values look more zoomed in."
			.."\nDefault: 30",
	},

	camera_fov_extra_zoomed = {
		en = "Extra Zoomed FOV",
	},
	camera_fov_extra_zoomed_tooltip = {
		en = "Vertical field of view, in degrees, used while the weapon's special zoom is active."
			.."\nLower values look more zoomed in."
			.."\nDefault: 15",
	},
}
