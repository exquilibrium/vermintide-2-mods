local mod = get_mod("Ubersreik5")

-- End-of-level scoreboard: real panels for extra players + a scrollbar for extra
-- stat columns. See README.md for why this needs full widget recreation
-- rather than just resizing scenegraph nodes.

-- Row capacity to build every score widget with
local WIDGET_ROW_CAPACITY = 25

-- Horizontal layout (UI units on the 1920x1080 "fit" root). One column per
-- player; the label column on the left is fixed and the player columns
-- scroll in whole-column steps when the screen can't show all of them.
local MAX_SCOREBOARD_PLAYERS = 8
local PANEL_WIDTH = 200
local COLUMN_STEP = 250
local LABEL_WIDTH = 350
-- Label's right edge to the first column's left edge
local LABEL_GAP = 75
local SCREEN_SIDE_MARGIN = 60
-- How far off to the side a column starts in vanilla's entrance animation
local ENTRANCE_SLIDE = 400

mod.scores = {}

-- Row layout math mirrors vanilla's own row-height
local BOTTOM_PADDING_ROWS = 1

-- Hoisted to module scope
local TOP_OFFSET = -250

-- Keeps the panel's bottom edge from growing over vanilla's own "return to keep" button
local READY_BUTTON_TOP_EDGE = 150
local BUTTON_MARGIN = 30
-- Floor so a degenerate/extreme aspect ratio still shows a usable board instead of shrinking toward zero (or negative) rows.
local MIN_ROWS = 6

mod.scoreboard = {
	rows_default = 11,
	row_height = 39,
	rows = 11,
	extension = function (self)
		return (self.rows - self.rows_default) * self.row_height
	end,
	player_score_size_default = {
		200,
		80 + (11 + BOTTOM_PADDING_ROWS) * 39,
	},
	player_score_size = function (self)
		return {
			self.player_score_size_default[1],
			self.player_score_size_default[2] + self:extension(),
		}
	end,
	-- Recomputed on every scoreboard build
	fit_rows_to_screen = function (self)
		local screen_size_y = RESOLUTION_LOOKUP.res_h * RESOLUTION_LOOKUP.inv_scale
		local max_panel_height = screen_size_y + TOP_OFFSET - READY_BUTTON_TOP_EDGE - BUTTON_MARGIN
		local rows = math.floor((max_panel_height - 80) / self.row_height) - BOTTOM_PADDING_ROWS

		self.rows = math.clamp(rows, MIN_ROWS, WIDGET_ROW_CAPACITY)
	end,
	-- Horizontal state. Column i of the board is player i; slot = i - column_offset
	-- is its place in the visible window (1..visible_columns).
	num_players = 0,
	max_columns = 5,
	visible_columns = 5,
	column_offset = 0,
	label_x = -700,
	first_column_x = -350,
}

local function block_width(columns)
	return LABEL_WIDTH + LABEL_GAP + PANEL_WIDTH + (columns - 1) * COLUMN_STEP
end

-- Horizontal counterpart of fit_rows_to_screen: how many player columns the
-- screen width has room for next to the label column. Recomputed on every
-- scoreboard build.
mod.scoreboard.fit_columns_to_screen = function (self)
	local screen_size_x = RESOLUTION_LOOKUP.res_w * RESOLUTION_LOOKUP.inv_scale
	local columns = math.floor((screen_size_x - 2 * SCREEN_SIDE_MARGIN - block_width(1)) / COLUMN_STEP) + 1

	self.max_columns = math.clamp(columns, 1, MAX_SCOREBOARD_PLAYERS)

	self:set_players(self.num_players)
end

-- Centers label + visible columns as one block on screen.
mod.scoreboard.set_players = function (self, num_players)
	local columns = math.max(math.min(num_players, self.max_columns), 1)
	local left = -block_width(columns) / 2

	self.num_players = num_players
	self.visible_columns = columns
	self.column_offset = 0
	self.label_x = left + LABEL_WIDTH / 2
	self.first_column_x = left + LABEL_WIDTH + LABEL_GAP + PANEL_WIDTH / 2
end

mod.scoreboard.column_x = function (self, slot)
	return self.first_column_x + (slot - 1) * COLUMN_STEP
end

mod.scoreboard.can_scroll = function (self)
	return self.num_players > self.visible_columns
end

-- Returns true if the visible window moved.
mod.scoreboard.scroll_columns = function (self, delta)
	local new_offset = math.clamp(self.column_offset + delta, 0, math.max(self.num_players - self.visible_columns, 0))
	local changed = new_offset ~= self.column_offset

	self.column_offset = new_offset

	return changed
end

-- Puts the label and every column where the current window says: positions
-- the player panels (and their portrait frames, which are children), hides the
-- ones outside the window, and refreshes the "Players a-b of n" hint.
mod.scoreboard.apply = function (self, end_view_state_score)
	local ui_scenegraph = end_view_state_score.ui_scenegraph
	local hero_widgets = end_view_state_score._hero_widgets
	local score_widgets = end_view_state_score._score_widgets
	local offset = self.column_offset
	local columns = self.visible_columns

	ui_scenegraph.scores_topics.local_position[1] = self.label_x

	for index = 1, MAX_SCOREBOARD_PLAYERS do
		local slot = index - offset
		local shown = index <= self.num_players and slot >= 1 and slot <= columns
		local panel = ui_scenegraph["player_panel_" .. index]

		if panel then
			panel.local_position[1] = self:column_x(slot)
		end

		local hero_widget = hero_widgets[index]

		if hero_widget then
			hero_widget.content.visible = shown
		end

		local score_widget = score_widgets[index]

		if score_widget then
			score_widget.content.visible = shown
		end
	end

	local info_widget = self.info_widget

	if info_widget then
		local can_scroll = self:can_scroll()

		info_widget.content.visible = can_scroll

		if can_scroll then
			info_widget.content.text = string.format("Players %d-%d of %d (Shift+Wheel)", offset + 1, offset + columns, self.num_players)
		end
	end
end

mod.custom_entries = {
	list = {},
	register = function (self, id, text, sort_type, callback, decimals)
		if self:get(id) then
			mod:echo("Entry '" .. id .. "' has already been registered!")

			return false
		end

		self:add(id, text, sort_type, callback, decimals)

		return true
	end,
	add = function (self, id, text, sort_type, callback, decimals)
		self.list[#self.list + 1] = {
			enabled = true,
			id = id,
			text = text,
			type = sort_type,
			callback = callback,
			-- DoT totals (poison/burninating/bleed) accumulate in small fractional increments per tick
			decimals = decimals,
		}
	end,
	get = function (self, id)
		for _, entry in ipairs(self.list) do
			if entry.id == id then
				return entry
			end
		end

		return nil
	end,
}

mod.register_entry = function (self, id, text, sort_type, callback, decimals)
	return self.custom_entries:register(id, text, sort_type, callback, decimals)
end

-- Scrollbar over self._scoreboard_rows. Manual scroll only
mod.scrollbar = {
	start_index = 1,
	total_rows = 0,
	create = function (self, end_view_state_score)
		local size = {
			10,
			mod.scoreboard:player_score_size()[2] - 80,
		}

		self.size = size
		self.widget = UIWidget.init(UIWidgets.create_scrollbar("scrollbar", size), end_view_state_score.ui_renderer)
	end,
	visible_rows = function (self)
		return mod.scoreboard.rows - 1
	end,
	set = function (self, total_rows)
		self.start_index = 1
		self.total_rows = total_rows

		local visible_rows = self:visible_rows()
		local scroll_bar_info = self.widget.content.scroll_bar_info

		if total_rows <= visible_rows then
			self.widget.content.visible = false
			scroll_bar_info.bar_height_percentage = 1
		else
			self.widget.content.visible = true
			scroll_bar_info.bar_height_percentage = visible_rows / total_rows
		end

		scroll_bar_info.value = 0
	end,
	is_hovered = function (self)
		return self.widget.content.scroll_bar_info.is_hover
	end,
	is_held = function (self)
		return self.widget.content.scroll_bar_info.is_held
	end,
	-- Returns true if the visible window changed (caller should re-render).
	update = function (self)
		local total_rows = self.total_rows
		local visible_rows = self:visible_rows()

		if total_rows <= visible_rows then
			return false
		end

		local scroll_bar_info = self.widget.content.scroll_bar_info
		local rows_to_scroll = total_rows - visible_rows
		local new_start_index = math.max(0, math.round(scroll_bar_info.value * rows_to_scroll)) + 1
		local changed = new_start_index ~= self.start_index

		self.start_index = new_start_index

		return changed
	end,
	scroll = function (self, dt, input_service)
		if not self.widget.content.visible then
			return
		end

		local scroll_axis = input_service:get("scroll_axis")

		if scroll_axis and scroll_axis[2] ~= 0 then
			local rows_to_scroll = math.max(self.total_rows - self:visible_rows(), 1)
			local scroll_bar_info = self.widget.content.scroll_bar_info
			local step = 1 / rows_to_scroll
			local new_value = scroll_bar_info.value - scroll_axis[2] * step

			scroll_bar_info.value = math.max(0, math.min(1, new_value))
		end
	end,
}

-- Only patches EndViewStateScore's scenegraph (checked via its unique
-- player_panel_4 + scores_topics shape) - and doubles as the matchmaking
-- party_slot_5 patch below, since this framework can't chain two hooks on
-- the same (table, method) pair. See README.md.
mod:hook(UISceneGraph, "init_scenegraph", function (func, scenegraph_def, ...)
	if scenegraph_def.player_panel_4 and scenegraph_def.scores_topics then
		mod.scoreboard:fit_rows_to_screen()

		local panel_size = mod.scoreboard:player_score_size()
		-- TOP_OFFSET is a module-level local (see top of file) - "top"
		-- alignment needs no extension()-size compensation, unlike "center"
		-- would. See README.md.

		scenegraph_def.scores_topics.horizontal_alignment = "center"
		scenegraph_def.scores_topics.vertical_alignment = "top"
		scenegraph_def.scores_topics.size[2] = panel_size[2]
		-- Horizontal position is a placeholder here: the player count isn't
		-- known yet, so mod.scoreboard:apply re-centers it once it is.
		mod.scoreboard:fit_columns_to_screen()

		scenegraph_def.scores_topics.position[1] = mod.scoreboard.label_x
		scenegraph_def.scores_topics.position[2] = TOP_OFFSET

		-- scenegraph_def is vanilla's shared module-level table, so add-once
		-- guard the new nodes (each one, so a mod reload that raises the panel
		-- count still adds the missing ones), but keep re-applying
		-- rows/screen-dependent sizing below on every call. See README.md.
		for index = 5, MAX_SCOREBOARD_PLAYERS do
			if not scenegraph_def["player_panel_" .. index] then
				-- vertical_alignment/position are placeholders; the loop below
				-- overwrites them for every panel.
				scenegraph_def["player_panel_" .. index] = {
					vertical_alignment = "center",
					horizontal_alignment = "center",
					parent = "screen",
					size = panel_size,
					position = {
						0,
						0,
						1,
					},
				}
				scenegraph_def["player_frame_" .. index] = {
					vertical_alignment = "top",
					horizontal_alignment = "center",
					parent = "player_panel_" .. index,
					size = {
						0,
						0,
					},
					position = {
						0,
						-15,
						10,
					},
				}
			end
		end

		if not scenegraph_def.scrollbar then
			scenegraph_def.scrollbar = {
				vertical_alignment = "bottom",
				horizontal_alignment = "right",
				parent = "scores_topics",
				size = {
					10,
					panel_size[2] - 80,
				},
				position = {
					-4,
					0,
					5,
				},
			}
		end

		-- "Players a-b of n" hint, just above the label column (+y is up).
		if not scenegraph_def.columns_info then
			scenegraph_def.columns_info = {
				vertical_alignment = "top",
				horizontal_alignment = "center",
				parent = "scores_topics",
				size = {
					LABEL_WIDTH,
					30,
				},
				position = {
					0,
					34,
					5,
				},
			}
		end

		for i = 1, MAX_SCOREBOARD_PLAYERS do
			local panel = scenegraph_def["player_panel_" .. i]

			panel.vertical_alignment = "top"
			panel.size = panel_size
			panel.position[1] = mod.scoreboard:column_x(i)
			panel.position[2] = TOP_OFFSET
		end

		scenegraph_def.scrollbar.size[2] = panel_size[2] - 80
	end

	-- Matchmaking overlay's party_slot_5 node - see MatchmakingPartySlot5.lua
	-- and README.md. Slot 5 takes vanilla's old slot 4 spot (x=135), and
	-- slots 1-4 get squeezed evenly between vanilla's old slot 1 (x=-135)
	-- and that same spot, 67.5 apart, so all 5 are evenly spaced.
	if scenegraph_def.party_slot_4 and scenegraph_def.party_slot_root and not scenegraph_def.party_slot_5 then
		local PARTY_SLOT_Y = -52
		local PARTY_SLOT_X_STEP = 67.5

		scenegraph_def.party_slot_5 = {
			vertical_alignment = "center",
			horizontal_alignment = "center",
			parent = "party_slot_root",
			size = {
				60,
				70,
			},
			position = {
				135,
				PARTY_SLOT_Y,
				1,
			},
		}

		for i = 1, 4 do
			local slot = scenegraph_def["party_slot_" .. i]

			slot.position[1] = -135 + (i - 1) * PARTY_SLOT_X_STEP
			slot.position[2] = PARTY_SLOT_Y
		end
	end

	return func(scenegraph_def, ...)
end)

-- Replaces vanilla's entrance-animation rest spots (hard-coded for 4 panels)
-- with the current layout: each visible column slides in from its own side
-- and lands on its slot. The edge columns are the "outer" ones, everything
-- between them the "inner" ones. See README.md.
local function slide_columns(ui_scenegraph, progress, outer)
	local anim_progress = math.easeInCubic(1 - progress)
	local board = mod.scoreboard
	local columns = board.visible_columns

	for slot = 1, columns do
		if (slot == 1 or slot == columns) == outer then
			local panel = ui_scenegraph["player_panel_" .. slot + board.column_offset]

			if panel then
				local side = slot < (columns + 1) / 2 and -1 or 1

				panel.local_position[1] = board:column_x(slot) + side * ENTRANCE_SLIDE * anim_progress
			end
		end
	end
end

local function move_inner_panels(ui_scenegraph, scenegraph_definition, widgets, progress, params)
	slide_columns(ui_scenegraph, progress, false)
end

local function move_outer_panels(ui_scenegraph, scenegraph_definition, widgets, progress, params)
	slide_columns(ui_scenegraph, progress, true)
end

-- The victory parading screen only guarantees 4 hero spots; TeamPreviewer
-- reads one per hero and crashes on a 5th (Vector3Aux.unbox(nil)). With more
-- heroes, all are spread evenly on the same line, at most 1.5x as wide. See
-- README.md.
mod:hook(LevelEndView, "_gather_hero_locations", function (func, self)
	local locations = func(self)
	local num_heroes = #self._team_heroes

	if num_heroes <= 4 then
		return locations
	end

	local first, last, widest = locations[1], locations[1], 0

	for i = 1, 4 do
		for j = i + 1, 4 do
			local p, q = locations[i], locations[j]
			local dx, dy = p[1] - q[1], p[2] - q[2]

			if dx * dx + dy * dy > widest then
				first, last, widest = p, q, dx * dx + dy * dy
			end
		end
	end

	local stretch = math.min((num_heroes - 1) / 3, 1.5)
	local spots = {}

	for index = 1, num_heroes do
		-- 0 = the line's first end, 1 = its last, centred when stretched
		local along = 0.5 + ((index - 1) / (num_heroes - 1) - 0.5) * stretch

		spots[index] = {
			first[1] + (last[1] - first[1]) * along,
			first[2] + (last[2] - first[2]) * along,
			first[3],
		}
	end

	return spots
end)

-- The Chaos Wastes end screen copied the unhooked method when the game loaded
-- it, so point it at the hooked one (it can have 5 heroes too).
LevelEndViewDeus._gather_hero_locations = LevelEndView._gather_hero_locations

-- Calls vanilla's create_ui_elements first, then rebuilds scores_topics and
-- the score widgets at this mod's size/row-capacity.
mod:hook(EndViewStateScore, "create_ui_elements", function (func, self, params)
	func(self, params)

	for _, anim in ipairs(self.ui_animator._animation_definitions.transition_enter) do
		if anim.name == "move_inner_panels" then
			anim.update = move_inner_panels
		elseif anim.name == "move_outer_panels" then
			anim.update = move_outer_panels
		end
	end

	local panel_size = mod.scoreboard:player_score_size()
	-- Matches vanilla's own topics_hover_length formula
	-- (scripts/ui/views/level_end/states/definitions/end_view_state_score_definitions.lua).
	local topics_hover_length = 1400 + panel_size[1]

	self._widgets_by_name.scores_topics = UIWidget.init(UIWidgets.create_score_topics("scores_topics", {
		350,
		panel_size[2],
	}, topics_hover_length, WIDGET_ROW_CAPACITY), self.ui_renderer)

	for index, widget in ipairs(self._widgets) do
		if widget.content.num_rows then
			self._widgets[index] = self._widgets_by_name.scores_topics

			break
		end
	end

	-- Odd panels get the "left" variant, same alternation as vanilla's 1-4.
	self._score_widgets = {}

	for index = 1, MAX_SCOREBOARD_PLAYERS do
		local alignment = index % 2 == 1 and "left" or nil

		self._score_widgets[index] = UIWidget.init(UIWidgets.create_score_entry("player_panel_" .. index, panel_size, WIDGET_ROW_CAPACITY, alignment), self.ui_renderer)
	end

	mod.scrollbar:create(self)

	mod.scoreboard.info_widget = UIWidget.init(UIWidgets.create_simple_text("", "columns_info", nil, nil, {
		font_size = 20,
		font_type = "hell_shark",
		horizontal_alignment = "center",
		vertical_alignment = "center",
		localize = false,
		use_shadow = true,
		word_wrap = false,
		text_color = Colors.get_color_table_with_alpha("font_default", 255),
		offset = {
			0,
			0,
			2,
		},
	}), self.ui_renderer)

	mod.scoreboard.info_widget.content.visible = false
end)

-- A player whose profile hasn't finished syncing yet (still connecting/
-- loading - e.g. a weak connection right as the mission ends) makes
-- ProfileSynchronizer.profile_by_peer return nil, nil by design (it's not
-- in get_peers_with_full_profiles() yet). ScoreboardHelper.
-- get_grouped_topic_statistics never guards against that nil and does
-- SPProfiles[profile_index].careers[career_index] unconditionally while
-- building EVERY player's data in one loop - so one still-connecting player
-- hard-crashes the whole thing before any player's native topics or hero
-- portrait get built, not just that one player's. This is vanilla's own
-- gap (adventure mode has no get_players_session_score override, so this
-- is the only function that ever builds this data - see README.md), but a
-- 5th real player means more simultaneous connections at end-of-level and
-- so a higher chance one hasn't finished syncing in time. See README.md.
mod:hook(ScoreboardHelper, "get_grouped_topic_statistics", function (func, statistics_db, profile_synchronizer, saved_scoreboard_data)
	if not profile_synchronizer then
		return func(statistics_db, profile_synchronizer, saved_scoreboard_data)
	end

	local original_profile_by_peer = profile_synchronizer.profile_by_peer

	-- Instance-level override (not a class-level hook) - only affects calls
	-- made through this specific profile_synchronizer object, and only
	-- while this function runs (restored below).
	profile_synchronizer.profile_by_peer = function (self, peer_id, local_player_id)
		local profile_index, career_index = original_profile_by_peer(self, peer_id, local_player_id)
		local profile = profile_index and SPProfiles[profile_index]
		local careers = profile and profile.careers

		if careers and careers[career_index] then
			return profile_index, career_index
		end

		-- Not in get_peers_with_full_profiles() yet (still connecting), but
		-- the host already knows what they picked - try_reserve_profile_for_
		-- peer writes this same peer's persistent_hero_reservation as a side
		-- effect (NetworkState.set_profile_index_reservation) at lobby
		-- character-select time, well before the later full-profile RPC
		-- round-trip this player hasn't finished yet. Vanilla's own
		-- versus-mode equivalent (ScoreboardHelper.get_versus_stats) already
		-- falls back to this same persistent record for this same reason -
		-- get_grouped_topic_statistics (adventure mode) just never got the
		-- same treatment. 0/0 is the documented "never reserved anything"
		-- sentinel (network_state_spec.lua). See README.md.
		local persistent_profile_index, persistent_career_index = self:get_persistent_profile_index_reservation(peer_id)

		profile = persistent_profile_index ~= 0 and SPProfiles[persistent_profile_index]
		careers = profile and profile.careers

		if persistent_career_index ~= 0 and careers and careers[persistent_career_index] then
			return persistent_profile_index, persistent_career_index
		end

		-- Genuinely never reserved anything - generic portrait instead of a
		-- crash. Corrects itself once their profile actually finishes
		-- syncing.
		return 1, 1
	end

	local ok, result = pcall(func, statistics_db, profile_synchronizer, saved_scoreboard_data)

	profile_synchronizer.profile_by_peer = original_profile_by_peer

	if ok then
		return result
	end

	mod:warning("[Ubersreik5] get_grouped_topic_statistics still failed after the profile fallback: %s", tostring(result))

	return {}
end)

-- Captures the per-player stats_id list, in vanilla's own widget-index
-- order (must run BEFORE calling through - see README.md for why sorting
-- this breaks player-to-column attribution), then nils out unused trailing
-- hero/score widget slots so no empty panel renders. See README.md.
mod:hook(EndViewStateScore, "_setup_player_scores", function (func, self, players_session_scores)
	local stats_ids = {}

	for stats_id in pairs(players_session_scores) do
		stats_ids[#stats_ids + 1] = stats_id
	end

	self._stats_id_by_widget_index = stats_ids

	local result = func(self, players_session_scores)
	local num_players = #stats_ids

	for index = num_players + 1, #self._hero_widgets do
		self._hero_widgets[index] = nil
	end

	for index = num_players + 1, #self._score_widgets do
		self._score_widgets[index] = nil
	end

	-- Now that the player count is known: center the label + visible
	-- columns and hide whatever doesn't fit on screen.
	mod.scoreboard:set_players(num_players)
	mod.scoreboard:apply(self)

	return result
end)

-- Appends the mod's custom entries as scrollable rows after vanilla's own
-- native rows.
mod:hook_safe(EndViewStateScore, "_setup_score_panel", function (self, score_panel_scores, player_names)
	local num_players = #self._stats_id_by_widget_index
	local native_row_count = 1

	for _, group_data in pairs(score_panel_scores) do
		native_row_count = native_row_count + #group_data
	end

	local rows = {}

	for _, group_data in pairs(score_panel_scores) do
		for _, score_data in ipairs(group_data) do
			rows[#rows + 1] = {
				topic_text = Localize(score_data.display_text),
				scores = score_data.player_scores,
				lowest_is_best = score_data.stat_name == "damage_taken",
			}
		end
	end

	for _, entry in ipairs(mod.custom_entries.list) do
		if entry.enabled then
			local scores = {}

			for player_index = 1, num_players do
				scores[player_index] = entry.callback(mod, self._stats_id_by_widget_index[player_index], entry.id)
			end

			rows[#rows + 1] = {
				topic_text = entry.text,
				scores = scores,
				lowest_is_best = entry.type == "lowest",
				decimals = entry.decimals,
			}
		end
	end

	self._scoreboard_rows = rows
	self._scoreboard_native_row_count = native_row_count

	mod.scrollbar:set(#rows)
	self:_render_scoreboard_rows(1)
end)

EndViewStateScore._render_scoreboard_rows = function (self, start_index)
	local rows = self._scoreboard_rows
	local score_widgets = self._score_widgets
	local visible_rows = mod.scrollbar:visible_rows()

	for offset = 0, visible_rows - 1 do
		local screen_row = offset + 2
		local line_suffix = "_" .. screen_row
		local score_text_name = "score_text" .. line_suffix
		local row_name = "row_bg" .. line_suffix
		local row = rows[start_index + offset]

		if row then
			local best_score, best_player_index

			for player_index, player_score in pairs(row.scores) do
				if not row.decimals then
					player_score = math.round(player_score)
				end

				if not best_score or (row.lowest_is_best and player_score < best_score) or (not row.lowest_is_best and player_score > best_score) then
					best_score = player_score
					best_player_index = player_index
				end
			end

			for player_index, player_score in pairs(row.scores) do
				local widget = score_widgets[player_index]

				if widget then
					local row_content = widget.content[row_name]

					row_content[score_text_name] = row.decimals and string.format("%.2f", player_score) or math.round(player_score)
					row_content.has_background = screen_row % 2 == 0
					row_content.has_highscore = player_index == best_player_index and best_score ~= 0
					row_content.has_score = true
				end
			end

			self:_set_score_topic_by_row(screen_row, row.topic_text)
		else
			for player_index = 1, #self._stats_id_by_widget_index do
				local widget = score_widgets[player_index]

				if widget then
					local row_content = widget.content[row_name]

					row_content[score_text_name] = ""
					row_content.has_score = false
					row_content.has_highscore = false
				end
			end

			self:_set_score_topic_by_row(screen_row, "")
		end
	end
end

-- Raw key lookups for horizontal scrolling (the end_of_level input service has
-- no left/right scroll action). Resolved once; a missing key name just
-- disables that key.
local SHIFT_KEY, LEFT_KEY, RIGHT_KEY
local keys_resolved = false

local function resolve_key(name)
	local ok, index = pcall(Keyboard.button_index, name)

	return ok and index or nil
end

-- Returns the column step requested this frame (-1, 0, 1) and whether Shift
-- is held, so Shift+wheel doesn't also scroll the rows.
local function horizontal_scroll_input(input_service)
	if not keys_resolved then
		keys_resolved = true
		SHIFT_KEY = resolve_key("left shift")
		LEFT_KEY = resolve_key("left")
		RIGHT_KEY = resolve_key("right")
	end

	local shift_held = SHIFT_KEY ~= nil and Keyboard.button(SHIFT_KEY) > 0
	local scroll_axis = input_service:get("scroll_axis")
	local delta = 0

	if scroll_axis and scroll_axis[1] ~= 0 then
		delta = scroll_axis[1] > 0 and 1 or -1
	elseif scroll_axis and shift_held and scroll_axis[2] ~= 0 then
		delta = scroll_axis[2] > 0 and -1 or 1
	elseif LEFT_KEY and Keyboard.pressed(LEFT_KEY) then
		delta = -1
	elseif RIGHT_KEY and Keyboard.pressed(RIGHT_KEY) then
		delta = 1
	end

	return delta, shift_held
end

mod:hook_safe(EndViewStateScore, "update", function (self, dt, t)
	if not self._scoreboard_rows then
		return
	end

	local input_service = self.input_manager:get_service("end_of_level")
	local board = mod.scoreboard
	local column_delta, shift_held = 0, false

	if board:can_scroll() then
		column_delta, shift_held = horizontal_scroll_input(input_service)
	end

	if not shift_held then
		mod.scrollbar:scroll(dt, input_service)
	end

	if column_delta ~= 0 and board:scroll_columns(column_delta) then
		board:apply(self)
	end

	if mod.scrollbar:update() then
		self:_render_scoreboard_rows(mod.scrollbar.start_index)
	end
end)

-- Own begin_pass/end_pass: vanilla's pass has already ended by the time
-- hook_safe runs, so a bare draw_widget call here would crash.
mod:hook_safe(EndViewStateScore, "draw", function (self, input_service, dt)
	if not self._scoreboard_rows then
		return
	end

	local ui_renderer = self.ui_renderer

	UIRenderer.begin_pass(ui_renderer, self.ui_scenegraph, input_service, dt, nil, self.render_settings)
	UIRenderer.draw_widget(ui_renderer, mod.scrollbar.widget)

	if mod.scoreboard.info_widget then
		UIRenderer.draw_widget(ui_renderer, mod.scoreboard.info_widget)
	end

	UIRenderer.end_pass(ui_renderer)
end)

-- While actively scrolling, don't let vanilla's own hover-highlight logic
-- react to rows sliding under a stationary mouse cursor.
mod:hook(EndViewStateScore, "_update_entry_hover", function (func, self, ...)
	if mod.scrollbar.widget and (mod.scrollbar:is_hovered() or mod.scrollbar:is_held()) then
		local widgets_by_name = self._widgets_by_name
		local topics_widget = widgets_by_name and widgets_by_name.scores_topics

		if topics_widget then
			local num_rows = topics_widget.content.num_rows

			for i = 1, num_rows do
				local hotspot = topics_widget.content["hotspot_" .. i]

				if hotspot then
					hotspot.is_hover = false
				end
			end
		end

		return
	end

	return func(self, ...)
end)
