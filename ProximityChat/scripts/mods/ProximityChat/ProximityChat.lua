local mod = get_mod("ProximityChat")

-- Distance-limited voice chat on top of vanilla Steam VoIP, client-side only.
-- Design, verified engine facts and test history: README.md.

local VOIP_EVENT = "Play_voip"           -- vanilla voice output event (voip.lua)
local VOLUME_PARAM = "voip_bus_volume"   -- vanilla VoIP volume RTPC, 0..100
local HEAD_OFFSET = Vector3Box(0, 0, 1.6)
local REAPPLY_INTERVAL = 2               -- seconds between safety re-asserts
local FADE_NEAR_FRACTION = 0.4           -- part of the range that stays at full volume
local GAIN_SMOOTHING = 10
local GLOBAL_SMOOTHING_DOWN = 30         -- duck fast so a far voice never starts loud
local GLOBAL_SMOOTHING_UP = 4
local TALK_HOLD = 0.6                    -- seconds a peer still counts as talking after audio stops
local MASK_RATIO = 0.5                   -- reliable method: mute talkers below this fraction of the loudest

-- Settings -------------------------------------------------------------------
local settings = {}

local function refresh_settings()
	settings.range = mod:get("range") or 30
	settings.hysteresis = mod:get("hysteresis") or 3
	settings.falloff = mod:get("falloff") ~= false
	settings.method = mod:get("falloff_method") == "engine" and "engine" or "reliable"
	settings.min_volume = mod:get("min_volume") or 15
	settings.voice_3d = mod:get("voice_3d") == true
	settings.gate_dead = mod:get("gate_dead") ~= false
end

refresh_settings()

-- State ----------------------------------------------------------------------
local muted_by_us = {}    -- peer_id -> "range" | "mask" while we hold select_in(false)
local talk_until = {}     -- peer_id -> time until which the peer counts as talking
local last_pos = {}       -- peer_id -> Vector3Box, last known position this level
local own_last_pos = nil
local last_client = nil
local reapply_t = 0
local neutral = true      -- true while everything is at vanilla levels

local sources = {}        -- peer_id -> manual Wwise source carrying that peer's voice
local sources_world = nil -- wwise world those source ids belong to
local peer_gain = {}      -- peer_id -> smoothed per-source gain 0..1
local sent_gain = {}      -- peer_id -> last gain pushed to Wwise
local bind_status = "no voice output started since the mod loaded"
local global_factor = 1
local global_overridden = false
local listener_moved = false

local frame_gain = {}     -- per-frame scratch: peer_id -> target gain
local frame_gated = {}    -- per-frame scratch: peer_id -> beyond range

-- Helpers --------------------------------------------------------------------
local function get_voip()
	local network = Managers.state and Managers.state.network

	if not network then
		return nil
	end

	local server = network.network_server
	local client = network.network_client

	return (server and server.voip) or (client and client.voip)
end

local function base_volume()
	return Application.user_setting("voip_bus_volume") or 100
end

local function unit_position(unit)
	if unit and Unit.alive(unit) then
		return Unit.world_position(unit, 0)
	end
end

local function local_player()
	return Managers.player and Managers.player:local_player()
end

local function own_position(player)
	local pos = unit_position(player and player.player_unit)

	if pos then
		own_last_pos = Vector3Box(pos)

		return pos
	end

	return own_last_pos and own_last_pos:unbox()
end

local function peer_position(peer_id)
	local player = Managers.player and Managers.player:player_from_peer_id(peer_id, 1)
	local pos = unit_position(player and player.player_unit)

	if pos then
		if last_pos[peer_id] then
			last_pos[peer_id]:store(pos)
		else
			last_pos[peer_id] = Vector3Box(pos)
		end

		return pos, true
	end

	if last_pos[peer_id] and settings.gate_dead then
		return last_pos[peer_id]:unbox(), false
	end
end

local function is_talking(peer_id, t)
	return (talk_until[peer_id] or 0) > t
end

-- Per-player sources ----------------------------------------------------------
-- Returns the voip wwise world; drops source ids that belong to a dead world.
local function sources_valid(voip)
	local ww = voip and voip._wwise_world

	if ww ~= sources_world then
		table.clear(sources)
		table.clear(peer_gain)
		table.clear(sent_gain)

		sources_world = ww
		listener_moved = false
	end

	return ww
end

local function destroy_source(ww, peer_id)
	local source = sources[peer_id]

	if source then
		sources[peer_id] = nil
		peer_gain[peer_id] = nil
		sent_gain[peer_id] = nil

		pcall(WwiseWorld.destroy_manual_source, ww, source)
	end
end

-- Destroy sources whose voice output vanilla has stopped.
local function prune_sources(voip)
	local ww = sources_valid(voip)

	if not ww then
		return
	end

	local playing = voip._peer_playing_id or {}

	for peer_id in pairs(table.clone(sources)) do
		if not playing[peer_id] then
			destroy_source(ww, peer_id)
		end
	end
end

-- Push a gain to every per-source volume lever we have: the VoIP RTPC and the
-- source's dry (output) level. Whichever the engine honours does the work.
local function push_source_gain(ww, peer_id, gain, force)
	local last = sent_gain[peer_id]

	if force or not last or math.abs(last - gain) > 0.005 then
		local source = sources[peer_id]

		sent_gain[peer_id] = gain

		pcall(WwiseWorld.set_source_parameter, ww, source, VOLUME_PARAM, math.clamp(base_volume() * gain, 0, 100))
		pcall(WwiseWorld.set_dry_environment_for_source, ww, source, gain)
	end
end

local function update_source(ww, peer_id, target_gain, pos, dt, force)
	local gain = peer_gain[peer_id] or 1

	gain = gain + (target_gain - gain) * math.min(dt * GAIN_SMOOTHING, 1)
	peer_gain[peer_id] = gain

	push_source_gain(ww, peer_id, gain, force)

	if settings.voice_3d and pos then
		pcall(WwiseWorld.set_source_position, ww, sources[peer_id], pos + HEAD_OFFSET:unbox())
	end
end

local function reset_positions(ww)
	pcall(WwiseWorld.set_listener, ww, 0, Matrix4x4.identity())

	for _, source in pairs(sources) do
		pcall(WwiseWorld.set_source_position, ww, source, Vector3.zero())
	end

	listener_moved = false
end

local function update_listener(ww, player)
	if settings.voice_3d then
		local camera = Managers.state.camera
		local viewport_name = player and player.viewport_name

		if camera and viewport_name then
			local ok, pose = pcall(camera.listener_pose, camera, viewport_name)

			if ok and pose then
				pcall(WwiseWorld.set_listener, ww, 0, pose)

				listener_moved = true
			end
		end
	elseif listener_moved then
		reset_positions(ww)
	end
end

-- Muting ---------------------------------------------------------------------
local function set_select_in(voip, peer_id, on)
	if voip._own_voip_client then
		pcall(SteamVoipClient.select_in, voip._own_voip_client, on, peer_id)
	end
end

-- reason: nil = audible, "range" = beyond hearing range, "mask" = drowned out.
local function set_muted(voip, peer_id, reason, reapply)
	local was = muted_by_us[peer_id]

	if reason then
		muted_by_us[peer_id] = reason

		if not was or reapply then
			set_select_in(voip, peer_id, false)
		end
	elseif was then
		muted_by_us[peer_id] = nil

		-- Never override a manual mute from the player list.
		if not (voip._muted_peers and voip._muted_peers[peer_id]) then
			set_select_in(voip, peer_id, true)
		end
	end
end

-- Volume -----------------------------------------------------------------------
local function distance_gain(dist)
	local range = settings.range
	local near = range * FADE_NEAR_FRACTION

	if dist <= near then
		return 1
	end

	local f = math.clamp((dist - near) / math.max(range - near, 0.01), 0, 1)

	return 1 - f * (1 - settings.min_volume / 100)
end

local function restore_global(voip)
	if global_overridden and voip and voip._wwise_world then
		pcall(voip.set_volume, voip, base_volume())
	end

	global_overridden = false
	global_factor = 1
end

-- Shared VoIP volume follows the loudest current talker (reliable method).
local function update_global_volume(voip, dt, target_gain)
	if not settings.falloff then
		restore_global(voip)

		return
	end

	local target = target_gain or 1
	local rate = target < global_factor and GLOBAL_SMOOTHING_DOWN or GLOBAL_SMOOTHING_UP

	global_factor = global_factor + (target - global_factor) * math.min(dt * rate, 1)

	if global_factor < 0.999 then
		global_overridden = true

		pcall(voip.set_volume, voip, math.clamp(base_volume() * global_factor, 0, 100))
	else
		restore_global(voip)
	end
end

-- Back to vanilla: everyone audible, every volume at the user's VoIP setting.
local function neutralize(voip)
	if not voip then
		table.clear(muted_by_us)

		return
	end

	for peer_id in pairs(table.clone(muted_by_us)) do
		set_muted(voip, peer_id, nil)
	end

	local ww = sources_valid(voip)

	if ww then
		for peer_id in pairs(sources) do
			peer_gain[peer_id] = 1

			push_source_gain(ww, peer_id, 1, true)
		end

		if listener_moved then
			reset_positions(ww)
		end
	end

	restore_global(voip)

	neutral = true
end

-- Core -------------------------------------------------------------------------
local function update_proximity(voip, dt, t)
	local client = voip._own_voip_client

	if not client then
		table.clear(muted_by_us)

		last_client = nil

		return
	end

	if client ~= last_client then
		table.clear(muted_by_us)

		last_client = client
		reapply_t = 0
	end

	local player = local_player()
	local own_pos = own_position(player)

	if not own_pos then
		if not neutral then
			neutralize(voip)
		end

		return
	end

	neutral = false

	local ww = sources_valid(voip)

	if ww then
		update_listener(ww, player)
	end

	local reapply = t >= reapply_t

	if reapply then
		reapply_t = t + REAPPLY_INTERVAL
	end

	local engine = settings.falloff and settings.method == "engine"
	local release_range = math.max(settings.range - settings.hysteresis, 0)
	local own_peer_id = voip._own_peer_id
	local members = SteamVoipClient.members(client)

	table.clear(frame_gain)
	table.clear(frame_gated)

	-- Pass 1: distance, gating decision, talk detection, per-source levers.
	for _, peer_id in pairs(members) do
		if peer_id ~= own_peer_id then
			local pos = peer_position(peer_id)
			local gain = 1
			local gated = false

			if pos then
				local dist = Vector3.length(pos - own_pos)
				local limit = muted_by_us[peer_id] == "range" and release_range or settings.range

				gated = dist > limit
				gain = gated and settings.min_volume / 100 or distance_gain(dist)
			end

			frame_gated[peer_id] = gated
			frame_gain[peer_id] = settings.falloff and gain or 1

			-- A peer we have muted sends no audio, so only sample the audible ones.
			if not muted_by_us[peer_id] and voip:is_talking(peer_id) then
				talk_until[peer_id] = t + TALK_HOLD
			end

			if ww and sources[peer_id] then
				update_source(ww, peer_id, engine and frame_gain[peer_id] or 1, pos, dt, reapply)
			end
		end
	end

	-- Pass 2 (reliable method): the loudest talker sets the shared volume, and
	-- talkers much quieter than them are muted until they stop talking.
	local leader, leader_gain = nil, 0

	if settings.falloff then
		for peer_id, gated in pairs(frame_gated) do
			local handled_by_engine = engine and sources[peer_id]

			if not gated and not handled_by_engine and is_talking(peer_id, t) and frame_gain[peer_id] > leader_gain then
				leader, leader_gain = peer_id, frame_gain[peer_id]
			end
		end
	end

	for peer_id, gated in pairs(frame_gated) do
		local reason = nil

		if gated then
			reason = "range"
		elseif leader and peer_id ~= leader and not (engine and sources[peer_id]) and frame_gain[peer_id] < leader_gain * MASK_RATIO then
			if is_talking(peer_id, t) or muted_by_us[peer_id] == "mask" then
				reason = "mask"
			end
		end

		set_muted(voip, peer_id, reason, reapply)
	end

	-- Forget peers that left the room.
	for peer_id in pairs(muted_by_us) do
		if frame_gated[peer_id] == nil then
			muted_by_us[peer_id] = nil
		end
	end

	for peer_id in pairs(talk_until) do
		if frame_gated[peer_id] == nil then
			talk_until[peer_id] = nil
		end
	end

	update_global_volume(voip, dt, leader and leader_gain or nil)
end

mod.update = function(dt)
	local voip = get_voip()

	if not voip or not voip._voip_set_up then
		return
	end

	local t = Managers.time and Managers.time:time("main") or 0
	local ok, err = pcall(update_proximity, voip, dt, t)

	if not ok and not mod._warned then
		mod._warned = true

		mod:error("update failed: %s", tostring(err))
	end
end

-- Hooks ------------------------------------------------------------------------
local function force_reapply()
	reapply_t = 0
end

-- Vanilla starts each peer's voice here and the engine routes that peer's audio to
-- the returned playing id. Start it on a per-peer source instead so the engine
-- method can address each voice; any failure falls back to the vanilla call.
mod:hook("Voip", "room_member_added", function(func, self, room_id, peer_id)
	local ww = self._wwise_world

	if ww and peer_id then
		sources_valid(self)
		destroy_source(ww, peer_id)

		local ok, source = pcall(WwiseWorld.make_manual_source, ww, Vector3.zero())

		if ok and source then
			local ok_start, playing_id = pcall(WwiseWorld.start_voip_output, ww, VOIP_EVENT, source)

			if ok_start and playing_id and playing_id ~= 0 then
				self._added_members[peer_id] = true
				self._peer_playing_id[peer_id] = playing_id
				sources[peer_id] = source
				bind_status = "voices bound to per-player sources"

				force_reapply()

				return playing_id
			end

			pcall(WwiseWorld.destroy_manual_source, ww, source)

			bind_status = "start_voip_output refused a source (" .. tostring(playing_id) .. ")"
		else
			bind_status = "make_manual_source failed (" .. tostring(source) .. ")"
		end
	end

	return func(self, room_id, peer_id)
end)

mod:hook_safe("Voip", "room_member_removed", function(self)
	prune_sources(self)
end)

mod:hook_safe("Voip", "_ensure_left_voip_room", function(self)
	prune_sources(self)
end)

-- The voip world is gone after destroy; just forget the ids.
mod:hook_safe("Voip", "destroy", function()
	table.clear(sources)
	table.clear(peer_gain)
	table.clear(sent_gain)

	sources_world = nil
	listener_moved = false
end)

-- Vanilla re-enables select_in on these; re-assert our muting next frame.
mod:hook_safe("Voip", "unmute_member", force_reapply)
mod:hook_safe("Voip", "rpc_voip_room_to_join", function()
	table.clear(muted_by_us)
	force_reapply()
end)

-- Last-known positions are level-local.
mod.on_game_state_changed = function(status, state_name)
	if state_name == "StateIngame" then
		last_pos = {}
		own_last_pos = nil

		table.clear(muted_by_us)
		table.clear(talk_until)
		force_reapply()
	end
end

mod.on_setting_changed = function()
	refresh_settings()

	-- Switching method: release everything once, the next frame re-applies cleanly.
	neutralize(get_voip())
	force_reapply()
end

mod.on_disabled = function()
	neutralize(get_voip())
end

mod.on_unload = function()
	mod.on_disabled()
end

-- Diagnostics ------------------------------------------------------------------
mod:command("proximitychat_probe", "Show ProximityChat state: method, binding, peers, distances, volumes.", function()
	local voip = get_voip()

	mod:echo("method: %s | falloff %s | 3D voice %s | binding: %s",
		settings.method, tostring(settings.falloff), tostring(settings.voice_3d), bind_status)

	if not voip then
		mod:echo("No voip instance (not in a game, or no Steam).")

		return
	end

	mod:echo("voip set up: %s, room: %s, push-to-talk: %s",
		tostring(voip._voip_set_up), tostring(voip._own_voip_room_id), tostring(voip._push_to_talk))

	if not voip._own_voip_client then
		return
	end

	local t = Managers.time and Managers.time:time("main") or 0
	local own_pos = own_position(local_player())

	for _, peer_id in pairs(SteamVoipClient.members(voip._own_voip_client)) do
		if peer_id ~= voip._own_peer_id then
			local pos, alive = peer_position(peer_id)
			local dist = pos and own_pos and Vector3.length(pos - own_pos)

			mod:echo("%s: dist %s%s | muted %s | talking %s | gain %s | source %s",
				(rawget(_G, "Steam") and Steam.user_name(peer_id)) or tostring(peer_id),
				dist and string.format("%.1f", dist) or "?",
				alive == false and " (last known)" or "",
				tostring(muted_by_us[peer_id] or "no"),
				tostring(is_talking(peer_id, t)),
				frame_gain[peer_id] and string.format("%.2f", frame_gain[peer_id]) or "-",
				tostring(sources[peer_id]))
		end
	end

	mod:echo("shared volume %.2f of base %s", global_factor, tostring(base_volume()))
end)
