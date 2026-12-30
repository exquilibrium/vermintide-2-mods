-- Scrollable Tab screen when the hero rows don't all fit. The Tab screen (IngamePlayerListUI) stacks
-- one 160-high row per hero, 20 apart, from 370 below the top of the screen: 4 rows fit at 1080 UI
-- units, so there the 5th is off screen. Then a scrollbar appears: mouse wheel (with the cursor shown,
-- so the wheel doesn't swap weapons) or click its upper/lower half. Nothing changes when every row
-- fits, such as at 1440p with UI scaling off. Needs LateHooks.lua.
-- Rows out of view are hidden with content.visible = false rather than taken out of self._players,
-- so other mods hooking the Tab screen still see every hero.
local mod = get_mod("Ubersreik5")

local feature = {}

local ROW_HEIGHT = 160
local ROW_SPACING = 20
local ROW_STEP = ROW_HEIGHT + ROW_SPACING
local LIST_TOP = 370 -- below the top of the screen (player_list scenegraph node)
local LIST_LEFT = 20
local LIST_WIDTH = 620
local BAR_GAP = 8
local BAR_WIDTH = 10
local Z = 900

local COLOR_TRACK = { 120, 30, 30, 30 }
local COLOR_THUMB = { 230, 192, 92, 39 }
local COLOR_TEXT = { 255, 180, 180, 180 }

local function screen_height()
	return RESOLUTION_LOOKUP.res_h * RESOLUTION_LOOKUP.inv_scale
end

-- How many whole rows fit below LIST_TOP: 4 at 1080 UI units, 6 at 1440.
local function visible_rows()
	return math.floor((screen_height() - LIST_TOP + ROW_SPACING) / ROW_STEP)
end

feature.max_scroll = function (num_players)
	return math.max(0, (num_players or 0) - visible_rows())
end

feature.clamp_scroll = function (list_ui)
	local scroll = math.clamp(list_ui._u5_scroll or 0, 0, feature.max_scroll(list_ui._num_players))

	list_ui._u5_scroll = scroll

	return scroll
end

local function set_row_visible(player_data, visible)
	local value = false

	if visible then
		value = nil
	end

	for _, key in ipairs({ "widget", "portrait_widget", "insignia_widget" }) do
		local widget = player_data[key]

		if widget and widget.content then
			widget.content.visible = value
		end
	end
end

-- Moves every row (and its portrait and insignia) up by the scroll amount and hides the rows
-- outside the ones that fit. When all fit, every row is shown as vanilla.
feature.apply_offsets = function (list_ui)
	local players = list_ui._players

	if not players then
		return
	end

	local num_players = list_ui._num_players or 0
	local rows = visible_rows()
	local scrolling = num_players > rows and feature.enabled()
	local scroll = scrolling and feature.clamp_scroll(list_ui) or 0

	if not scrolling then
		list_ui._u5_scroll = 0
	end

	for i = 1, num_players do
		local player_data = players[i]
		local widget = player_data and player_data.widget

		if widget then
			local row = i - scroll

			if scroll > 0 then
				local y = -(ROW_STEP * (row - 1))

				widget.offset[2] = y

				if player_data.portrait_widget then
					player_data.portrait_widget.offset[2] = y
				end

				if player_data.insignia_widget then
					player_data.insignia_widget.offset[2] = y
				end
			end

			set_row_visible(player_data, not scrolling or row >= 1 and row <= rows)
		end
	end
end

feature.enabled = function ()
	local more_players = get_mod("MorePlayers2")

	return not (more_players and (more_players.is_enabled == nil or more_players:is_enabled()))
end

-- The scrollbar's box in UI units (origin bottom left).
feature.bar_box = function ()
	local top = screen_height() - LIST_TOP
	local rows = visible_rows()
	local height = rows * ROW_HEIGHT + (rows - 1) * ROW_SPACING

	return LIST_LEFT + LIST_WIDTH + BAR_GAP, top - height, BAR_WIDTH, height
end

local function wheel_delta()
	local ok, value = pcall(function ()
		return Mouse.axis(Mouse.axis_index("wheel"))
	end)

	return ok and value and value.y or 0
end

feature.handle_input = function (list_ui)
	if not list_ui._cursor_active then
		return
	end

	local scroll = list_ui._u5_scroll or 0
	local wheel = wheel_delta()

	if wheel > 0 then
		scroll = scroll - 1
	elseif wheel < 0 then
		scroll = scroll + 1
	end

	local input_manager = list_ui._input_manager
	local input_service = input_manager and input_manager:get_service("player_list_input")

	if input_service and input_service:get("left_press") then
		local cursor = UIInverseScaleVectorToResolution(input_service:get("cursor"))
		local x, y, w, h = feature.bar_box()

		if cursor and cursor[1] >= x - 6 and cursor[1] <= x + w + 6 and cursor[2] >= y and cursor[2] <= y + h then
			scroll = cursor[2] > y + h / 2 and scroll - 1 or scroll + 1
		end
	end

	list_ui._u5_scroll = scroll

	feature.clamp_scroll(list_ui)
end

feature.draw_bar = function (list_ui)
	local renderer = list_ui._ui_top_renderer
	local num_players = list_ui._num_players or 0
	local scroll = list_ui._u5_scroll or 0

	if not renderer then
		return
	end

	local x, y, w, h = feature.bar_box()
	local rows = visible_rows()
	local thumb_h = h * rows / num_players
	local thumb_y = y + h - thumb_h - (h - thumb_h) * scroll / math.max(1, feature.max_scroll(num_players))

	UIRenderer.draw_rect(renderer, Vector3(x, y, Z), { w, h }, COLOR_TRACK)
	UIRenderer.draw_rect(renderer, Vector3(x, thumb_y, Z + 1), { w, thumb_h }, COLOR_THUMB)

	local hidden = num_players - rows
	local text = list_ui._cursor_active and string.format("Scroll for more heroes (%d more)", hidden) or string.format("Right-click, then scroll: %d more heroes", hidden)
	local font = Fonts and Fonts.hell_shark

	if font then
		UIRenderer.draw_text(renderer, text, font[1], 18 * RESOLUTION_LOOKUP.scale, font[3], Vector3(LIST_LEFT + LIST_WIDTH - 330, y + h + 6, Z), COLOR_TEXT)
	end
end

mod.hook_late("IngamePlayerListUI", "_update_dynamic_widget_information", function (func, self, ...)
	feature.apply_offsets(self)

	return func(self, ...)
end)

-- Scroll input, then the vanilla draw (hidden rows skip themselves), then the scrollbar.
mod.hook_late("IngamePlayerListUI", "_draw", function (func, self, dt)
	local scrolling = (self._num_players or 0) > visible_rows() and self._players and feature.enabled()

	if scrolling then
		feature.handle_input(self)
	end

	func(self, dt)

	if scrolling then
		pcall(feature.draw_bar, self)
	end
end)
