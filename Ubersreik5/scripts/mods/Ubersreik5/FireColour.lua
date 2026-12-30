-- A 5-hero party can hold two Siennas. The game colours every Bright Wizard's fire through one
-- global shader flag, set each time a Sienna spawns: a Necromancer bot spawning after a player's
-- Unchained turned that player's fire blue. If you play Sienna yourself, the flag now follows your
-- own career; otherwise the game's behaviour is unchanged. Needs LateHooks.lua.
local mod = get_mod("Ubersreik5")

local function fix_fire_colour(career_extension)
	if DEDICATED_SERVER or career_extension._profile_name ~= "bright_wizard" then
		return
	end

	local player_manager = Managers.player
	local own = player_manager and player_manager:local_player()

	if not own or career_extension.player == own or not own.profile_display_name then
		return
	end

	if own:profile_display_name() ~= "bright_wizard" then
		return
	end

	local flags = rawget(_G, "GlobalShaderFlags")

	if flags and flags.set_global_shader_flag then
		flags.set_global_shader_flag("NECROMANCER_CAREER_REMAP", own:career_name() == "bw_necromancer")
	end
end

mod.hook_late("CareerExtension", "init", function (func, self, ...)
	local result = func(self, ...)

	pcall(fix_fire_colour, self)

	return result
end)
