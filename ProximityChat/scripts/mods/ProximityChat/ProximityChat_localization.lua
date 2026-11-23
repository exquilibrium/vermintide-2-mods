return {
	mod_description = {
		en = "Proximity voice chat: teammates fade out with distance and are muted beyond your hearing range. Client-side, built on the vanilla Steam VoIP.",
	},
	range = {
		en = "Hearing range (m)",
	},
	range_tooltip = {
		en = "Teammates further away than this are muted for you.",
	},
	hysteresis = {
		en = "Edge margin (m)",
	},
	hysteresis_tooltip = {
		en = "A muted teammate must come this much closer than the range before they are heard again. Prevents flickering at the edge.",
	},
	falloff = {
		en = "Volume falloff",
	},
	falloff_tooltip = {
		en = "Fade voices with distance instead of a hard cut-off.",
	},
	falloff_method = {
		en = "Volume method",
	},
	falloff_method_tooltip = {
		en = "Reliable: the voice volume follows whoever is talking, by their distance. When several talk at once, much quieter (further) talkers are muted until the nearer one stops.\nEngine per-voice: every teammate's voice gets its own volume directly in the audio engine. Experimental - if voices don't fade with this, switch back to Reliable.",
	},
	falloff_method_reliable = {
		en = "Reliable",
	},
	falloff_method_engine = {
		en = "Engine per-voice (experimental)",
	},
	min_volume = {
		en = "Volume at max range (%)",
	},
	min_volume_tooltip = {
		en = "How loud a voice still is right at the edge of the range, before it cuts off.",
	},
	voice_3d = {
		en = "3D voice (experimental)",
	},
	voice_3d_tooltip = {
		en = "Place each teammate's voice at their character, so it comes from their direction. Only works if the game plays voices as 3D sound - earlier tests suggest it may not. Turn off if voices sound wrong.",
	},
	gate_dead = {
		en = "Use last position for dead players",
	},
	gate_dead_tooltip = {
		en = "Dead or respawning teammates keep being heard based on where they were last seen. Disable to hear them from anywhere.",
	},
}
