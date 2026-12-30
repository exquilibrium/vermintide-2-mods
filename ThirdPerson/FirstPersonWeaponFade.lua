--[[
FIRST PERSON MELEE WEAPON TRANSPARENCY (Vermintide 2, VMF)

Reference code for integrating into a mod. It is not a mod by itself, and it is
not loaded or built where it is now (the ThirdPerson package only includes
scripts/mods/ThirdPerson/*).

STATUS: distilled from an experiment that the user reported as working
perfectly in game (2026-11-28, game FOV 90). This trimmed copy (diagnostics,
chat messages and the 3p test slider removed, fade bookkeeping simplified) has
NOT been run or syntax-checked itself.

------------------------------------------------------------------------------
HOW IT WORKS, AND WHY IT IS THIS COMPLICATED
------------------------------------------------------------------------------
1. The fade: the native "minimum fade" of the fade system (what vanilla uses to
   fade characters near the camera). fade = 1 - opacity. Weapon units have no
   fade extension, so the native EngineOptimizedExtensions functions are called
   directly; FadeSystem:on_add_extension would also write Lua extension data
   onto the unit. See scripts/entity_system/systems/fade/fade_system.lua.

2. The 1p weapon unit can't be faded this way: registering it had no visible
   effect (cause unknown). The 3p weapon unit, a separate unit resource
   (name .. "_3p"), does fade. So: hide the 1p weapon, and draw a faded copy of
   the 3p model in its place. The game's own weapon units are left in place and
   keep working.
   (Side note, for third person: registering the game's real 3p weapon unit the
   same way also works, but it can't be shown less faded than the body.)

3. FOV: a copy sitting exactly on the 1p weapon looked offset from the hand,
   except at game FOV 55. So 1p weapons are evidently drawn with a fixed 55
   degree vertical FOV (inferred, probably their materials; nothing in the Lua
   source sets it), while the 3p copy uses the camera's FOV. To cover the same
   pixels, the copy is stretched in camera space, sideways (x) and up/down (z)
   but not in depth (y, so occlusion with the arms stays right), by
       k = tan(camera_fov / 2) / tan(55 / 2)          (1.92 at FOV 90)
   A fixed position offset can't do this for a rotating weapon.

4. The stretch is along the camera's axes, not the weapon's, so one unit's own
   scale can't express it. It takes two nodes:
       real 1p weapon -> invisible "anchor" unit -> 3p copy
   With R, p = the 1p weapon's rotation and position as the camera sees them,
   and S = scale (k, 1, k):
       anchor local: rotation inverse(R), scale S, position inverse(R) * (S p - p)
       copy local:   rotation R, position zero
   Result: copy vertex = camera * S * (1p vertex in camera space). Linked
   children do inherit the parent's non-uniform scale, shear included.

5. Timing. This took three attempts:
   a. Posing the copy in world space after CameraManager.post_update: reading
      the positions back showed 0.00 cm error, yet on screen it clearly trailed
      while walking and looking around.
   b. Linking the chain to the real 1p weapon, so the engine carries it, and
      still computing R, p in post_update: big lag gone, jitter remained
      (R, p a frame old, error roughly (k - 1) * per-frame motion in view).
   c. Chain as in b, with R, p computed and set BETWEEN the animation update and
      the scene update: works. (Evident rule: transforms Lua changes after the
      world update reach the screen a frame late. That explanation is inferred;
      the three results above were observed.)
   The place in between is ScriptWorld._run_safe_animation_callbacks, see
   ScriptWorld.update in foundation/scripts/util/script_world.lua. At that
   point:
     - The camera unit (player.camera_follow_unit) already has this frame's
       pose: CameraStateHelper.set_local_pose (camera_state_follow.lua) sets it
       during the entity update, from last frame's animation of the rig's
       "camera_node".
     - What CameraManager adds later in post_update (shake, recoil etc.) isn't
       there yet, so last frame's difference between the drawn camera and the
       camera unit is re-applied.
     - World poses aren't computed yet, so the 1p weapon's world pose is put
       together from local poses: weapon node 0, then the rig node it is linked
       to and all that node's parents. Don't use Unit.world_position there.
   Don't "simplify" this back to Unit.world_position in post_update or in
   mod.update; that is attempt a or b again.

------------------------------------------------------------------------------
INTEGRATING
------------------------------------------------------------------------------
- Search for "INTEGRATE" below: mod name, opacity setting (add it to the mod's
  _data and _localization files), per-frame update, disable/unload.
- If the mod already hooks any of these functions, merge the code into the
  existing hook; VMF doesn't let one mod hook the same function twice:
  ScriptWorld.update, ScriptWorld._run_safe_animation_callbacks,
  CameraManager.post_update, UnitSpawner.mark_for_deletion, FadeSystem.destroy.
  (ThirdPerson hooked none of these when this was written, but it does hook
  other CameraManager functions.)
- Third person: copies hide themselves, following inventory._show_first_person.
- Don't use Managers.player:local_player() in the update: mod.update also runs
  before the network exists. local_player_safe() is used here.

------------------------------------------------------------------------------
LIMITS
------------------------------------------------------------------------------
- Not reported individually in game: shields and dual weapons (the left hand
  path), flails, every weapon type, level transitions, disabling the mod.
- Flail chains: in 1p the game links extra nodes (j_link_01..10 in
  scripts/settings/attachment_node_linking.lua) to the rig. The copy only
  follows the weapon's root, so its chain isn't expected to animate.
- Ranged weapons: not tried. The slot filter is in get_wielded_melee_slot_data.
  Ammo units (arrows, bolts) are separate units this code doesn't touch, and
  anything animated inside the 1p weapon unit isn't mirrored on the copy.
- Effects attached to the 1p weapon (trails, particles) stay on the hidden
  unit; how they look wasn't reported.
- Camera shake and recoil offsets are one frame old by design.
- Camera FOV is read before post_update sets it, so it is a frame old during
  FOV transitions.

Useful game source: gear_utils.lua (spawn_inventory_unit, link_units),
simple_inventory_extension.lua (_first_person_unit, _show_first_person),
camera_manager.lua (post_update), camera_state_helper.lua (set_local_pose).
]]

local mod = get_mod("YOUR_MOD_NAME") -- INTEGRATE: mod name

local WEAPON_1P_VERTICAL_FOV = math.rad(55)
-- Any small unit will do as the anchor. The game spawns this one with every 1p
-- weapon (weapon_unit_extension.lua), so it is loaded.
local ANCHOR_UNIT_NAME = "units/weapons/player/wpn_damage/wpn_damage"

local HANDS = {
	{
		name = "right",
		unit_1p_key = "right_unit_1p",
		unit_3p_key = "right_unit_3p",
		wielded_1p_key = "right_hand_wielded_unit",
	},
	{
		name = "left",
		unit_1p_key = "left_unit_1p",
		unit_3p_key = "left_unit_3p",
		wielded_1p_key = "left_hand_wielded_unit",
	},
}

local copies = {} -- 1p weapon unit -> {unit, anchor, world, hand, rig_unit, rig_node}
local wanted_sources = {} -- scratch: 1p weapon unit -> hand
local fade_handle = nil -- native fade system the copies are registered with
local updating_world = nil -- the world ScriptWorld.update is working on
-- The drawn camera's pose relative to the player's camera unit, last frame.
local camera_offset_position = Vector3Box(0, 0, 0)
local camera_offset_rotation = QuaternionBox(Quaternion.identity())

-- INTEGRATE: opacity setting. Returns the fade (0 solid .. 1 invisible), or nil
-- for "off", which uses the game's own 1p weapon. You may want 100 to mean off
-- too, so that no copy is made when nothing needs to be see-through.
local function get_wanted_fade()
	local opacity = mod:get("YOUR_OPACITY_SETTING") -- 0..100

	if not opacity or opacity < 0 then
		return nil
	end

	return 1 - math.clamp(opacity / 100, 0, 1)
end

---------------------------------------------------------------------------
-- Game state
---------------------------------------------------------------------------

local function get_fade_handle()
	local entity_manager = Managers.state and Managers.state.entity
	local fade_system = entity_manager and entity_manager:system("fade_system")

	return fade_system and fade_system.fade_system
end

local function get_local_player()
	local player = Managers.player and Managers.player:local_player_safe()
	local player_unit = player and player.player_unit

	if player_unit and Unit.alive(player_unit) then
		return player
	end
end

local function get_local_inventory()
	local player = get_local_player()

	return player and ScriptUnit.has_extension(player.player_unit, "inventory_system") or nil
end

local function get_camera(player, world)
	return ScriptViewport.camera(ScriptWorld.viewport(world, player.viewport_name))
end

local function get_wielded_melee_slot_data(inventory_extension)
	if not inventory_extension then
		return nil
	end

	local equipment = inventory_extension:equipment()
	local slot_data = equipment.wielded_slot and equipment.slots[equipment.wielded_slot]

	if not slot_data or slot_data.item_data.slot_type ~= "melee" then
		return nil
	end

	return slot_data
end

local function is_usable_unit(unit)
	local unit_spawner = Managers.state.unit_spawner

	return unit and Unit.alive(unit) and not unit_spawner:is_marked_for_deletion(unit)
end

local function set_unit_visible(unit, visible)
	if Unit.has_visibility_group(unit, "normal") then
		Unit.set_visibility(unit, "normal", visible)
	else
		Unit.set_unit_visibility(unit, visible)
	end
end

---------------------------------------------------------------------------
-- Creating and removing copies
---------------------------------------------------------------------------

-- The rig node the game links the 1p weapon's root node (target 0) to. Every
-- first_person.wielded table in attachment_node_linking.lua had such an entry.
local function get_rig_node(item_template, hand, rig_unit)
	local node_linking = item_template[hand.name .. "_hand_attachment_node_linking"]
	local wielded = node_linking and node_linking.first_person.wielded

	for _, attachment_nodes in ipairs(wielded or {}) do
		if attachment_nodes.target == 0 then
			local source = attachment_nodes.source

			return type(source) == "string" and Unit.node(rig_unit, source) or source
		end
	end
end

-- Spawned straight into the world, not through the unit spawner: no game system
-- knows about the copy, and it can be destroyed immediately.
local function create_copy(inventory_extension, slot_data, source, hand)
	-- The game's own 3p weapon unit tells which model to spawn (this covers
	-- illusions/skins that swap the model).
	local model_unit = slot_data[hand.unit_3p_key]
	local unit_name = model_unit and Unit.alive(model_unit) and Unit.get_data(model_unit, "unit_name")
	local item_template = slot_data.item_template
	local rig_unit = inventory_extension._first_person_unit -- the 1p arms rig
	local rig_node = get_rig_node(item_template, hand, rig_unit)

	if not unit_name or not rig_node then
		return
	end

	local world = inventory_extension._world
	local anchor = World.spawn_unit(world, ANCHOR_UNIT_NAME)

	Unit.disable_physics(anchor)
	Unit.set_unit_visibility(anchor, false)

	local copy = World.spawn_unit(world, unit_name)

	-- World.link_unit(world, child, child_node, parent, parent_node)
	World.link_unit(world, anchor, 0, source, 0)
	World.link_unit(world, copy, 0, anchor, 0)
	Unit.set_local_position(copy, 0, Vector3.zero())

	-- Material settings and wield flow, so the copy looks like the real one.
	local skin = slot_data.skin and WeaponSkins.skins[slot_data.skin]
	local material_settings_name = skin and skin.material_settings_name or item_template.material_settings_name

	if material_settings_name then
		GearUtils.apply_material_settings(copy, material_settings_name)
	end

	Unit.set_flow_variable(copy, "is_bot", false)
	Unit.flow_event(copy, "lua_wield")

	EngineOptimizedExtensions.fade_on_add_extension(fade_handle, copy)

	copies[source] = {
		unit = copy,
		anchor = anchor,
		world = world,
		hand = hand,
		rig_unit = rig_unit,
		rig_node = rig_node,
	}
end

-- A unit has to leave the native fade system before it is deleted. With
-- fade_handle nil (that fade system is already gone) no native calls are made.
local function destroy_copy(source)
	local data = copies[source]

	if not data then
		return
	end

	copies[source] = nil

	local copy = data.unit

	if Unit.alive(copy) then
		if fade_handle then
			EngineOptimizedExtensions.fade_set_min_fade(fade_handle, copy, 0)
			EngineOptimizedExtensions.fade_on_remove_extension(fade_handle, copy)
		end

		World.unlink_unit(data.world, copy)
		World.destroy_unit(data.world, copy)
	end

	if Unit.alive(data.anchor) then
		World.unlink_unit(data.world, data.anchor)
		World.destroy_unit(data.world, data.anchor)
	end
end

-- Shows the hidden 1p weapon again, unless the game itself has it hidden: not
-- wielded any more, or 1p weapons not shown (third person, ledges, etc).
local function restore_source(inventory_extension, source, hand)
	if
		inventory_extension
		and inventory_extension._show_first_person
		and inventory_extension:equipment()[hand.wielded_1p_key] == source
		and Unit.alive(source)
	then
		set_unit_visible(source, true)
	end
end

local function remove_copy(inventory_extension, source)
	local hand = copies[source].hand

	destroy_copy(source)
	restore_source(inventory_extension, source, hand)
end

-- Creates and removes copies to match what is wielded, and sets visibility.
local function update_copies(inventory_extension, slot_data)
	table.clear(wanted_sources)

	if slot_data and get_wanted_fade() then
		for _, hand in ipairs(HANDS) do
			local source = slot_data[hand.unit_1p_key]

			if is_usable_unit(source) then
				wanted_sources[source] = hand
			end
		end
	end

	for source in pairs(copies) do
		if not wanted_sources[source] then
			remove_copy(inventory_extension, source)
		end
	end

	for source, hand in pairs(wanted_sources) do
		if not copies[source] then
			create_copy(inventory_extension, slot_data, source, hand)
		end

		local data = copies[source]

		if data then
			-- The game turns the 1p weapon back on at various moments, so hide
			-- it every frame. The copy follows what the game wants.
			set_unit_visible(data.unit, inventory_extension._show_first_person)
			set_unit_visible(source, false)
		end
	end
end

-- Removes all copies and gives the game its weapons back.
local function release_all()
	local inventory_extension = get_local_inventory()

	for source in pairs(copies) do
		remove_copy(inventory_extension, source)
	end
end

-- Removes all copies without touching the game's weapons (level teardown).
local function discard_all()
	for source in pairs(copies) do
		destroy_copy(source)
	end
end

local function update()
	if not mod:is_enabled() then
		return
	end

	local handle = get_fade_handle()

	if handle ~= fade_handle then
		-- New or vanished fade system: old registrations went with it.
		fade_handle = nil
		discard_all()

		fade_handle = handle
	end

	if not handle then
		return
	end

	local inventory_extension = get_local_inventory()

	update_copies(inventory_extension, get_wielded_melee_slot_data(inventory_extension))

	local fade = get_wanted_fade() or 0

	for _, data in pairs(copies) do
		if Unit.alive(data.unit) then
			EngineOptimizedExtensions.fade_set_min_fade(handle, data.unit, fade)
		end
	end
end

---------------------------------------------------------------------------
-- Placing the copies (header points 3 to 5)
---------------------------------------------------------------------------

-- This frame's world pose of the 1p weapon, before the engine has computed it.
local function get_weapon_pose(source, rig_unit, rig_node)
	local node = rig_node
	local pose = Matrix4x4.multiply(Unit.local_pose(source, 0), Unit.local_pose(rig_unit, node))

	while node ~= 0 do
		node = Unit.scene_graph_parent(rig_unit, node)
		pose = Matrix4x4.multiply(pose, Unit.local_pose(rig_unit, node))
	end

	return pose
end

-- A world pose as the camera sees it. Camera axes: x right, y into the view,
-- z up.
local function in_camera_space(position, rotation, camera_position, camera_rotation)
	local to_camera = Quaternion.inverse(camera_rotation)

	return Quaternion.rotate(to_camera, position - camera_position), Quaternion.multiply(to_camera, rotation)
end

-- position, rotation: the 1p weapon as the camera sees it (p and R in the
-- header). Only local poses are set; the engine's scene update applies them.
local function place_copy(data, position, rotation, stretch)
	local anchor = data.anchor
	local from_camera_axes = Quaternion.inverse(rotation)
	local stretched = Vector3(position.x * stretch, position.y, position.z * stretch)

	Unit.set_local_position(anchor, 0, Quaternion.rotate(from_camera_axes, stretched - position))
	Unit.set_local_rotation(anchor, 0, from_camera_axes)
	Unit.set_local_scale(anchor, 0, Vector3(stretch, 1, stretch))
	Unit.set_local_rotation(data.unit, 0, rotation)
end

local function get_local_camera_player()
	local player = get_local_player()
	local camera_unit = player and player.camera_follow_unit

	if camera_unit and Unit.alive(camera_unit) then
		return player
	end
end

local function are_copy_units_alive(source, data)
	return Unit.alive(source) and Unit.alive(data.unit) and Unit.alive(data.anchor) and Unit.alive(data.rig_unit)
end

-- Only to know which world the hook below is being run for.
mod:hook(ScriptWorld, "update", function (func, world, ...)
	updating_world = world

	func(world, ...)

	updating_world = nil
end)

-- Runs after the animations and before the scene update.
mod:hook_safe(ScriptWorld, "_run_safe_animation_callbacks", function ()
	if not next(copies) then
		return
	end

	local player = get_local_camera_player()

	if not player then
		return
	end

	local camera_unit = player.camera_follow_unit
	local camera_position, camera_rotation, stretch

	for source, data in pairs(copies) do
		if data.world == updating_world and are_copy_units_alive(source, data) then
			if not stretch then
				local camera = get_camera(player, data.world)
				local unit_rotation = Unit.local_rotation(camera_unit, 0)

				-- This frame's camera unit plus last frame's offset from it.
				camera_position = Unit.local_position(camera_unit, 0) + Quaternion.rotate(unit_rotation, camera_offset_position:unbox())
				camera_rotation = Quaternion.multiply(unit_rotation, camera_offset_rotation:unbox())
				-- Camera.vertical_fov is in radians.
				stretch = math.tan(Camera.vertical_fov(camera) / 2) / math.tan(WEAPON_1P_VERTICAL_FOV / 2)
			end

			local pose = get_weapon_pose(source, data.rig_unit, data.rig_node)
			local position, rotation = in_camera_space(Matrix4x4.translation(pose), Matrix4x4.rotation(pose), camera_position, camera_rotation)

			place_copy(data, position, rotation, stretch)
		end
	end
end)

-- The camera has its final pose here. Only its difference from the camera unit
-- is recorded, for the next frame. The copies are NOT placed here.
mod:hook_safe(CameraManager, "post_update", function (self, dt, t, viewport_name)
	if not next(copies) then
		return
	end

	local player = get_local_camera_player()

	if not player or player.viewport_name ~= viewport_name then
		return
	end

	local inventory_extension = ScriptUnit.has_extension(player.player_unit, "inventory_system")

	if not inventory_extension or not inventory_extension._show_first_person then
		-- A third person camera is far from the camera unit; don't carry that
		-- over into first person.
		camera_offset_position:store(Vector3.zero())
		camera_offset_rotation:store(Quaternion.identity())

		return
	end

	local camera_unit = player.camera_follow_unit
	local _, data = next(copies)
	local camera = get_camera(player, data.world)
	local position, rotation = in_camera_space(ScriptCamera.position(camera), ScriptCamera.rotation(camera), Unit.local_position(camera_unit, 0), Unit.local_rotation(camera_unit, 0))

	camera_offset_position:store(position)
	camera_offset_rotation:store(rotation)
end)

---------------------------------------------------------------------------
-- Cleanup and entry points
---------------------------------------------------------------------------

-- A copy must not outlive the weapon it stands in for.
mod:hook_safe(UnitSpawner, "mark_for_deletion", function (self, unit)
	destroy_copy(unit)
end)

-- Level end: leave the fade system while it still exists.
mod:hook(FadeSystem, "destroy", function (func, self, ...)
	if self.fade_system == fade_handle then
		discard_all()

		fade_handle = nil
	end

	return func(self, ...)
end)

-- INTEGRATE: per-frame update. mod.update is a single field. If the mod already
-- uses it, call update() from there (ThirdPerson:
-- mod:add_update_function(update)).
mod.update = update

-- INTEGRATE: hooks stop running while the mod is disabled, so let go of
-- everything first. These wrap existing callbacks, so this code must come after
-- their definitions (a later plain assignment would replace the wrapper).
local on_disabled = mod.on_disabled

mod.on_disabled = function (...)
	if on_disabled then
		on_disabled(...)
	end

	release_all()
end

local on_unload = mod.on_unload

mod.on_unload = function (...)
	if on_unload then
		on_unload(...)
	end

	release_all()
end
