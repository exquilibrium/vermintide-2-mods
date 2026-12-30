local mod = get_mod("Ubersreik5")
mod:dofile("scripts/mods/"..mod:get_name().."/version")

-- Party size for adventure mode and Chaos Wastes. Must be set before the
-- settings overrides below run. The AI director and the matchmaking panel stay
-- at 5. See README.md.
MAX_PLAYERS = 8

-- Removed MorePlayers 2 check

-- Resets PlayerScores + vanilla's own native stats on every (re)entry into
-- StateIngame - covers win/loss/restart/next-mission in one hook, since all
-- of them exit and re-enter StateIngame. See README.md.
mod:hook_safe(StateIngame, "on_enter", function (self)
	local game_mode_key = Managers.state.game_mode:game_mode_key()

	if game_mode_key == "inn" or game_mode_key == "inn_deus" or game_mode_key == "adventure" then
		if PlayerScores ~= nil then
			PlayerScores = {}
		end

		if mod.clear_native_stats_snapshot then
			mod:clear_native_stats_snapshot()
		end

		local statistics_db = Managers.venture and Managers.venture.statistics

		if statistics_db then
			statistics_db:reset_session_stats()
		end

		if Managers.mechanism then
			Managers.mechanism.synced_players_session_score = nil
		end
	end
end)

-- Party/lobby/matchmaking capacity. Runs at mod-load time, so MAX_PLAYERS
-- must already be set above.
MechanismSettings.adventure.party_data.heroes.num_slots = MAX_PLAYERS
MatchmakingSettings.MAX_NUMBER_OF_PLAYERS = MAX_PLAYERS
PlayerManager.MAX_PLAYERS = MAX_PLAYERS

-- 4 -> MAX_PLAYERS spawn slots for event light spirits (e.g. Halescourge).
mod:hook(EventLightSpawnerExtension, "init", function (func, self, extension_init_context, unit, extension_init_data)
	local world = extension_init_context.world

	self.world = world
	self.unit = unit
	self.is_server = Managers.player.is_server
	self.unit_spawner = Managers.state.unit_spawner
	self._units = {}
	self._spawn_pool = {}
	self._spawn_pool_timer = 0
	self._spawn_pool_spawn_index = 1
	self._spawn_pool_add_index = 1
	self._num_raycasts = 0
	self._speed = extension_init_data.speed or Unit.get_data(unit, "speed") or 1
	self._respawn_timer = extension_init_data.respawn_timer or Unit.get_data(unit, "respawn_timer") or 10
	self._first_spawn_delay = extension_init_data.first_spawn_delay or Unit.get_data(unit, "first_spawn_delay") or 0
	self._unit_to_spawn = extension_init_data.unit_to_spawn or Unit.get_data(unit, "unit_to_spawn")
	self._light_intensity = Unit.get_data(unit, "light_intensity") or 1
	self._active = false

	Unit.set_unit_visibility(self.unit, false)

	if self.is_server then
		for i = 1, MAX_PLAYERS do
			self._units[i] = {
				speed = self._speed,
				id = i,
				respawn_time = self._respawn_timer - self._first_spawn_delay,
			}
		end
	end
end)

-- 4 -> MAX_PLAYERS astar-check slots for the beastmen banner/standard aura.
-- (Same idea as the light-spirit hook above.)
mod:hook(BeastmenStandardExtension, "init", function (func, self, extension_init_context, unit, extension_init_data)
	local world = extension_init_context.world

	self.world = world
	self.unit = unit
	self.is_server = Managers.player.is_server

	local self_pos = Unit.local_position(unit, 0)

	self.self_position_boxed = Vector3Box(self_pos)

	local standard_template_name = extension_init_data.standard_template_name
	local standard_template = BeastmenStandardTemplates[standard_template_name]

	self.standard_template = standard_template
	self.standard_template_name = standard_template_name
	self.standard_template_buff_name = standard_template.buff_template_name
	self.standard_bearer_unit = extension_init_data.standard_bearer_unit
	self.side = Managers.state.side.side_by_unit[self.standard_bearer_unit]
	self.apply_buff_frequency = 0.5

	local t = Managers.time:time("game")

	self.next_apply_buff_t = t
	self.affected_units_effects = {}
	self.ai_units_broadphase_result = {}
	self.ai_units_inside = {}
	self.standard_data = {}
	self.standard_data.challenge_time = t + QuestSettings.standard_bearer_alive_seconds
	self.standard_data.is_server = self.is_server
	self.standard_data.standard_bearer_unit = self.standard_bearer_unit

	local side_manager = Managers.state.side
	local side = side_manager.side_by_unit[self.standard_bearer_unit] or side_manager:get_side_from_name("dark_pact")

	side_manager:add_unit_to_side(self.unit, side.side_id)

	if self.is_server then
		self.astar_check_frequency = standard_template.astar_check_frequency or 15
		self.nav_world = Managers.state.entity:system("ai_system"):nav_world()

		local astar_to_players_allowed_layers = {
			bot_poison_wind = 1,
			bot_ratling_gun_fire = 1,
			doors = 1,
			fire_grenade = 1,
			ledges = 1,
			ledges_with_fence = 1,
			planks = 1,
		}
		local player_astar_navtag_layer_cost_table = GwNavTagLayerCostTable.create()

		table.merge(astar_to_players_allowed_layers, NAV_TAG_VOLUME_LAYER_COST_AI)
		AiUtils.initialize_cost_table(player_astar_navtag_layer_cost_table, astar_to_players_allowed_layers)

		local player_astar_traverse_logic = GwNavTraverseLogic.create(self.nav_world, player_astar_navtag_layer_cost_table)

		self.player_astar_navtag_layer_cost_table = player_astar_navtag_layer_cost_table
		self.player_astar_traverse_logic = player_astar_traverse_logic
		self.player_astar_data = {}

		for i = 1, MAX_PLAYERS do
			self.player_astar_data[i] = {
				next_astar_check_t = t + self.astar_check_frequency,
			}
		end

		Managers.state.conflict:add_unit_to_standards(unit)

		self.next_vo_trigger_event_t = t + 15

		LevelHelper:flow_event(self.world, "standard_placed")
	end

	local sfx_placed = standard_template.sfx_placed

	if sfx_placed then
		WwiseUtils.trigger_unit_event(world, sfx_placed, unit, 0)
	end

	local sfx_loop = standard_template.sfx_loop

	if sfx_loop then
		WwiseUtils.trigger_unit_event(world, sfx_loop, unit, 0)
	end
end)

-- Other-party-member HUD frames: vanilla's NUM_PARTY_MEMBERS excludes self,
-- so MAX_PLAYERS - 1, not MAX_PLAYERS.
mod:hook(UnitFramesHandler, "_create_party_members_unit_frames", function (func, self)
	local unit_frames = self._unit_frames

	for i = 1, MAX_PLAYERS - 1 do
		unit_frames[#unit_frames + 1] = self:_create_unit_frame_by_type("team", i)
	end

	return true
end)

-- Vanilla stacks teammate frames 220 apart downwards, so 7 run off the screen.
-- Past what fits, they continue in a second column.
local FRAME_SPACING = 220
local FRAME_COLUMN_WIDTH = 300

mod:hook_safe(UnitFramesHandler, "_align_party_member_frames", function (self)
	if self._is_dark_pact then
		return
	end

	local screen_height = RESOLUTION_LOOKUP.res_h * RESOLUTION_LOOKUP.inv_scale
	local rows = math.floor((screen_height - 100) / FRAME_SPACING)
	local count = 0

	for i = 2, #self._unit_frames do
		local unit_frame = self._unit_frames[i]
		local player_data = unit_frame.player_data

		if (player_data.peer_id or player_data.connecting_peer_id) and not player_data.is_enemy then
			local x = 80 + math.floor(count / rows) * FRAME_COLUMN_WIDTH
			local y = -100 - (count % rows) * FRAME_SPACING

			unit_frame.widget:set_position(x, y)

			count = count + 1
		end
	end
end)

-- Duplicate hero/career selection: stub the low-level primitives every
-- higher-level UI/flow function queries, rather than patching each one.
-- See README.md.
--
-- Keeps vanilla's own idempotency check and conditional lobby-data-sync
-- flag (only the "someone else already holds this" block is removed, since
-- allowing that is the entire point of this stub) - a peer re-confirming a
-- pick they already hold (e.g. a retried/duplicate rpc_request_profile,
-- more likely over a weak connection) is a no-op instead of an
-- unconditional clear+rewrite every single call. See README.md.
mod:hook_origin(ProfileSynchronizer, "try_reserve_profile_for_peer", function (self, party_id, peer_id, profile_index, career_index)
	local reserver_peer, persistent_career_index = self._state:get_profile_index_reservation(party_id, profile_index)

	if reserver_peer == peer_id and career_index == persistent_career_index then
		return true
	end

	self:_clear_profile_index_reservation(peer_id)
	self._state:set_profile_index_reservation(party_id, profile_index, career_index, peer_id)

	if reserver_peer == nil then
		self:_request_lobby_data_sync()
	end

	return true
end)
mod:hook_origin(GameMechanismManager, "profile_available_for_peer", function ()
	return true
end)
mod:hook_origin(ProfileSynchronizer, "is_free_in_lobby", function ()
	return true
end)
mod:hook_origin(ProfileSynchronizer, "is_profile_in_use", function ()
	return false
end)

mod._bots_assigned_this_batch = {}

-- There are only 5 heroes: once all are taken, further bots are Slayers.
mod.slayer_bot = function ()
	local profile_index = FindProfileIndex("dwarf_ranger")

	for career_index, career in ipairs(SPProfiles[profile_index].careers) do
		if career.name == "dr_slayer" then
			return profile_index, career_index
		end
	end
end

-- A bot on the host overwrites its hero's saved career. A Slayer bot would do
-- that to a player's own Bardin, so put the player's career back.
mod:hook_safe(ProfileSynchronizer, "assign_full_profile", function (self, peer_id, local_player_id, profile_index, career_index, is_bot)
	local player = is_bot and Managers.player:local_player()

	if player and player:profile_index() == profile_index and player:career_index() ~= career_index then
		local hero_attributes = Managers.backend:get_interface("hero_attributes")

		hero_attributes:set(SPProfiles[profile_index].display_name, "career", player:career_index())
	end
end)

-- Stubbing is_profile_in_use above also blinds vanilla's bot-hero-picker to
-- real usage, so it'd pick the same hero for every bot. Check real usage
-- directly instead of trusting is_profile_in_use. See README.md.
mod:hook(GameModeAdventure, "_get_first_available_bot_profile", function (func, self)
	local available_profiles = self._available_profiles
	local bot_profile_id_to_priority_id = self._bot_profile_id_to_priority_id
	local used_profile_indices = {}

	for _, player in pairs(Managers.player:players()) do
		local profile_index = player:profile_index()

		if profile_index then
			used_profile_indices[profile_index] = true
		end
	end

	-- Belt-and-suspenders against a within-batch timing gap; see README.md.
	for profile_index in pairs(mod._bots_assigned_this_batch) do
		used_profile_indices[profile_index] = true
	end

	local free_profile_indices = {}

	for i = 1, #available_profiles do
		local profile_index = FindProfileIndex(available_profiles[i])

		if not used_profile_indices[profile_index] then
			free_profile_indices[#free_profile_indices + 1] = profile_index
		end
	end

	-- Respect PlayerData.bot_spawn_priority (the user-configured bot hero
	-- priority order, read into self._bot_profile_id_to_priority_id by
	-- _setup_bot_spawn_priority_lookup) instead of picking randomly among
	-- what's free - matches vanilla's own sort-and-take-first, just over
	-- this mod's real-usage-filtered list instead of vanilla's
	-- is_profile_in_use-filtered one. See README.md.
	if #free_profile_indices == 0 then
		return mod.slayer_bot()
	end

	table.sort(free_profile_indices, function (a, b)
		return (bot_profile_id_to_priority_id[a] or math.huge) < (bot_profile_id_to_priority_id[b] or math.huge)
	end)

	local profile_index = free_profile_indices[1]

	mod._bots_assigned_this_batch[profile_index] = true

	local profile = SPProfiles[profile_index]
	local display_name = profile.display_name
	local hero_attributes = Managers.backend:get_interface("hero_attributes")
	local career_index = hero_attributes:get(display_name, "career") or 1
	local bot_career_index = hero_attributes:get(display_name, "bot_career") or career_index or 1

	return profile_index, bot_career_index
end)

-- Bot-fill count: replaces vanilla's "always fill every slot" with the
-- user-configured "numberofbots" setting (read into fillwithbots below).
mod:hook(GameModeAdventure, "_handle_bots", function (func, self, t, dt)
	local in_session = Managers.state.network ~= nil and not Managers.state.network.game_session_shutdown

	if not in_session then
		return
	end

	if script_data.ai_bots_disabled then
		if #self._bot_players > 0 then
			local update_safe = true

			self:_clear_bots(update_safe)
		end

		return
	end

	local party = Managers.party:get_party(1)
	local num_slots = party.num_slots
	local max_bots = fillwithbots or num_slots
	local bot_players = self._bot_players
	local num_bot_players = #bot_players
	local delta = max_bots - num_bot_players

	if delta > 0 then
		local num_used_slots = party.num_used_slots
		local open_slots = num_slots - num_used_slots
		local num_bots_to_add = math.min(delta, open_slots)

		mod._bots_assigned_this_batch = {}

		for i = 1, num_bots_to_add do
			self:_add_bot()
		end
	elseif delta < 0 then
		local num_bots_to_remove = math.abs(delta)

		for i = 1, num_bots_to_remove do
			local update_safe = true

			self:_remove_bot(bot_players[#bot_players], update_safe)
		end
	end
end)

-- Boss-kill achievement tracking hard-crashes the instant a 5th local
-- player exists; silence exactly that assert. See README.md.
mod:hook(_G, "ferror", function (func, message, ...)
	if message == "Sanity check, how did we get above 4 here?" then
		return
	end

	return func(message, ...)
end)

-- Defensive: vanilla's text-draw pass crashes indexing FontHeights with a
-- nil font_type on some widget style shapes. See README.md.
mod:hook(_G, "UIGetFontHeight", function (func, gui, font_name, font_size)
	return func(gui, font_name or "hell_shark", font_size)
end)

-- Nil-guard a slot's game_mode_data against a player disconnect/leave
-- timing race (not player-count-specific, just cheap insurance).
mod:hook(AdventureSpawning, "_assign_data_to_slot", function (func, self, slot, data)
	if not data then
		return
	end

	return func(self, slot, data)
end)
mod:hook(AdventureSpawning, "_unassign_data_from_slot", function (func, self, slot, data)
	if not data then
		slot.game_mode_data = {}

		return
	end

	return func(self, slot, data)
end)

local original_table_is_empty = table.is_empty

table.is_empty = function (t)
	if t == nil then
		return true
	end

	return original_table_is_empty(t)
end

-- Deus/Chaos Wastes board only has 4 authored token poses (baked into
-- level data); don't place a token for slot 5. See README.md.
mod:hook(DeusMapScene, "_place_token", function (func, self, profile_index, slot, node_key)
	if slot > 4 then
		return
	end

	return func(self, profile_index, slot, node_key)
end)

-- Defensive: safe defaults for health fields instead of erroring on an
-- unsynced game object (more likely with more simultaneous peers).
mod:hook(GameSession, "game_object_field", function (func, game, go_id, key)
	if not GameSession.game_object_exists(game, go_id) then
		if key == "current_health" or key == "temporary_health" or key == "current_temporary_health" or key == "max_health" then
			return 0
		end

		return nil
	end

	local value = func(game, go_id, key)

	-- local_player_id 8 (the 8th body) wraps to 0 in the game object.
	if key == "local_player_id" and value == 0 then
		return 8
	end

	return value
end)

-- See README.md for what each of these does and why.
mod:dofile("scripts/mods/Ubersreik5/CustomScoreboard")
mod:dofile("scripts/mods/Ubersreik5/CustomScoreboardScoresFunctions")
mod:dofile("scripts/mods/Ubersreik5/MatchmakingPartySlot5")
mod:dofile("scripts/mods/Ubersreik5/ConflictDirectorClustering")
mod:dofile("scripts/mods/Ubersreik5/NetworkArrayClamp")
mod:dofile("scripts/mods/Ubersreik5/LateHooks") -- before the two late-hooking files below
mod:dofile("scripts/mods/Ubersreik5/ChaosWastesAndWeaves")
mod:dofile("scripts/mods/Ubersreik5/TabScreenScroll")
mod:dofile("scripts/mods/Ubersreik5/FireColour")
-- Kept for archiving.
--mod:dofile("scripts/mods/Ubersreik5/SkipEndOfLevelLoot")

mod.on_all_mods_loaded = function ()
	fillwithbots = mod:get("numberofbots")
end

mod.on_setting_changed = function ()
	fillwithbots = mod:get("numberofbots")
end
