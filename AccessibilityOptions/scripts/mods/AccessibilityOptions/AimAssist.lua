local mod = get_mod("AccessibilityOptions")

--[[

	Aim Assist

	Three toggles (Specials / Elites / Other enemies). Only active while a RANGED weapon is wielded
	(slot_ranged); with a melee weapon nothing happens. While any toggle is on, every frame the local
	player's view is checked for the best enemy head inside a cone around the crosshair:

	  - candidates: living enemies (Managers.state.side:is_enemy, so pets and allies are never picked)
	    whose category toggle is on, with a head node, within MAX_DISTANCE, inside the cone
	    (setting "aim_assist_angle", degrees from the crosshair) and with a clear line of sight to the
	    head (static geometry only);
	  - the winner is the best category first (Special > Elite > Boss > everything else), then the
	    smallest angle to the crosshair, i.e. the closest head to where you are aiming;
	  - it gets the same red outline as the Dangerous Enemy Marker (Lift staff / Necromancer staff /
	    Waystalker...: OutlineSettings.templates.target_enemy with the "Dangerous Enemy" color group, so
	    the color setting there applies) as a preview whenever a ranged weapon is out.

	Bosses and everything that is not a Special or Elite are covered by the "Other enemies" toggle; the
	priority order only matters when several categories are enabled at once.

	Lock-on: pressing and holding right click (input "action_two_hold", i.e. aim down sights) snaps the
	view instantly onto the target's head and keeps it there while the button is held. The target is
	picked on the press and stays locked (the cone no longer matters) until it dies, goes out of range
	or loses line of sight, in which case the best target in the cone is picked again. Releasing right
	click frees the view. The snap is skipped while the game forces the camera (forced_look_rotation,
	e.g. dodge/ability camera moves) and does nothing when the player is dead.

	The outline uses priority 9 like target_enemy, so it shows over a player tag (ping, 8) and over the
	Visual Aid outlines (7).

]]

local MAX_DISTANCE = 50
-- Distance a static-geometry hit may be in front of the head before the head counts as hidden.
local LOS_TOLERANCE = 0.3

local RANK_SPECIAL, RANK_ELITE, RANK_BOSS, RANK_OTHER = 1, 2, 3, 4

local tracked_units = {} -- unit -> { breed = breed, confirmed = bool }
local target_unit = nil
local target_outline_id = nil
local locked_unit = nil -- the target held while right click is down

local function setting_enabled(setting_id)
	return mod:get(setting_id) == true
end

local function any_toggle_enabled()
	return setting_enabled("aim_assist_specials") or setting_enabled("aim_assist_elites") or setting_enabled("aim_assist_others")
end

local function get_cone_cos()
	local degrees = mod:get("aim_assist_angle")

	if type(degrees) ~= "number" then
		degrees = 6
	end

	return math.cos(math.degrees_to_radians(math.clamp(degrees, 1, 30)))
end

-- Priority rank of a breed, nil when it is excluded by the toggles.
local function rank_for_breed(breed)
	if breed.special then
		return setting_enabled("aim_assist_specials") and RANK_SPECIAL or nil
	end

	if breed.boss then
		return setting_enabled("aim_assist_others") and RANK_BOSS or nil
	end

	if breed.elite then
		return setting_enabled("aim_assist_elites") and RANK_ELITE or nil
	end

	return setting_enabled("aim_assist_others") and RANK_OTHER or nil
end

local function get_head_position(unit)
	local node

	if Unit.has_node(unit, "c_head") then
		node = Unit.node(unit, "c_head")
	elseif Unit.has_node(unit, "j_head") then
		node = Unit.node(unit, "j_head")
	end

	return node and Unit.world_position(unit, node) or nil
end

local function get_physics_world()
	if not Managers.world:has_world("level_world") then
		return nil
	end

	return World.get_data(Managers.world:world("level_world"), "physics_world")
end

local function has_line_of_sight(physics_world, from, to)
	local offset = to - from
	local distance = Vector3.length(offset)

	if distance < 0.01 then
		return true
	end

	local hit, _, hit_distance = PhysicsWorld.immediate_raycast(physics_world, from, offset / distance, distance, "closest", "types", "statics", "collision_filter", "filter_ai_line_of_sight_check")

	return not hit or hit_distance >= distance - LOS_TOLERANCE
end

local function clear_target_outline()
	if target_unit and target_outline_id and Unit.alive(target_unit) then
		local outline_extension = ScriptUnit.has_extension(target_unit, "outline_system")

		if outline_extension then
			outline_extension:remove_outline(target_outline_id)
		end
	end

	target_unit = nil
	target_outline_id = nil
end

local function set_target(unit)
	if unit == target_unit then
		return
	end

	clear_target_outline()

	if not unit then
		return
	end

	local outline_extension = ScriptUnit.has_extension(unit, "outline_system")

	if not outline_extension then
		return
	end

	local template = OutlineSettings.templates.target_enemy

	target_unit = unit
	target_outline_id = outline_extension:add_outline({
		method = "ai_alive",
		priority = template.priority,
		outline_color = template.outline_color,
		flag = template.flag,
	})
end

-- Checks one tracked unit: category enabled, enemy of the player, head within range and (unless
-- cone_cos is nil) inside the cone, head not behind static geometry. Returns rank, head position and
-- the cosine of the angle to the crosshair, or nil.
local function evaluate_unit(unit, entry, player_unit, side_manager, physics_world, camera_position, camera_forward, cone_cos)
	local rank = rank_for_breed(entry.breed)

	if not rank or not side_manager:is_enemy(player_unit, unit) then
		return nil
	end

	local head = get_head_position(unit)

	if not head then
		return nil
	end

	local offset = head - camera_position
	local distance = Vector3.length(offset)

	if distance <= 0.01 or distance > MAX_DISTANCE then
		return nil
	end

	local cos_angle = Vector3.dot(camera_forward, offset / distance)

	if cone_cos and cos_angle < cone_cos then
		return nil
	end

	if not has_line_of_sight(physics_world, camera_position, head) then
		return nil
	end

	return rank, head, cos_angle
end

-- Returns the winning unit and its head position, or nil. With a preferred (locked) unit, that unit
-- wins as long as it is still valid, wherever it is relative to the crosshair.
local function find_target(player_unit, camera_position, camera_forward, preferred_unit)
	local side_manager = Managers.state.side
	local physics_world = get_physics_world()

	if not side_manager or not physics_world then
		return nil
	end

	local preferred_entry = preferred_unit and tracked_units[preferred_unit]

	if preferred_entry and Unit.alive(preferred_unit) and HEALTH_ALIVE[preferred_unit] then
		local rank, head = evaluate_unit(preferred_unit, preferred_entry, player_unit, side_manager, physics_world, camera_position, camera_forward, nil)

		if rank then
			return preferred_unit, head
		end
	end

	local cone_cos = get_cone_cos()
	local best_unit, best_head, best_rank, best_cos

	for unit, entry in pairs(tracked_units) do
		if not Unit.alive(unit) then
			tracked_units[unit] = nil
		elseif HEALTH_ALIVE[unit] then
			entry.confirmed = true

			local rank, head, cos_angle = evaluate_unit(unit, entry, player_unit, side_manager, physics_world, camera_position, camera_forward, cone_cos)

			if rank and (not best_rank or rank < best_rank or (rank == best_rank and cos_angle > best_cos)) then
				best_unit, best_head, best_rank, best_cos = unit, head, rank, cos_angle
			end
		elseif entry.confirmed then
			tracked_units[unit] = nil
		end
	end

	return best_unit, best_head
end

local function snap_view(first_person_extension, camera_position, head_position)
	local rotation = Quaternion.look(head_position - camera_position, Vector3.up())
	local yaw = Quaternion.yaw(rotation)
	local max_pitch = first_person_extension.MAX_MIN_PITCH
	local pitch = math.clamp(Quaternion.pitch(rotation), -max_pitch, max_pitch)
	local look_rotation = Quaternion.multiply(Quaternion(Vector3.up(), yaw), Quaternion(Vector3.right(), pitch))

	first_person_extension.look_rotation:store(look_rotation)

	local is_recoiling, recoil_offset = Managers.state.camera:is_recoiling()

	if is_recoiling and recoil_offset then
		look_rotation = Quaternion.multiply(look_rotation, recoil_offset:unbox())
	end

	Unit.set_local_rotation(first_person_extension.first_person_unit, 0, look_rotation)
end

-- {{{1 Tracking enemies.
----------------------------------------------------------------------------------------------------
mod:add_ai_extension_init_function(function (self, extension_init_context, unit, extension_init_data)
	local breed = self._breed

	if breed and breed.race ~= "critter" then
		tracked_units[unit] = { breed = breed, confirmed = false }
	end
end)

-- {{{1 Per-frame aim handling.
----------------------------------------------------------------------------------------------------
-- Re-aims after the base game applied the player's own look this frame, so the snap always wins
-- while right click is held.
mod:hook_safe(PlayerUnitFirstPerson, "update_rotation", function (self, t, dt)
	local local_player = Managers.player and Managers.player:local_player()

	if not local_player or local_player.player_unit ~= self.unit then
		return
	end

	-- Ranged weapons only; any other wielded slot (melee, healing, ...) switches the assist off.
	if not any_toggle_enabled() or not HEALTH_ALIVE[self.unit] or self.inventory_extension:get_wielded_slot_name() ~= "slot_ranged" then
		clear_target_outline()

		locked_unit = nil

		return
	end

	local aiming = self.input_extension:get("action_two_hold") and true or false
	local camera_position, camera_rotation = self:camera_position_rotation()
	local unit, head = find_target(self.unit, camera_position, Quaternion.forward(camera_rotation), aiming and locked_unit or nil)

	locked_unit = aiming and unit or nil

	set_target(unit)

	if unit and aiming and self.forced_look_rotation == nil then
		snap_view(self, camera_position, head)
	end
end)

-- Clears the outline when the hook above stops running (player died / left the level) or the toggles
-- are turned off.
mod:add_update_function(function (dt)
	if not target_unit then
		return
	end

	local local_player = Managers.player and Managers.player:local_player()
	local player_unit = local_player and local_player.player_unit

	if not player_unit or not Unit.alive(player_unit) or not HEALTH_ALIVE[player_unit] or not any_toggle_enabled() or not HEALTH_ALIVE[target_unit] then
		clear_target_outline()
	end
end)

mod:add_setting_changed_function(function ()
	-- Re-evaluated next frame by the hook; drop a target that a just-disabled toggle no longer covers.
	clear_target_outline()
end)

mod:add_game_state_changed_function(function (status, state_name)
	if status == "enter" and state_name == "StateIngame" then
		tracked_units = {}
		target_unit = nil
		target_outline_id = nil
		locked_unit = nil
	end
end)
