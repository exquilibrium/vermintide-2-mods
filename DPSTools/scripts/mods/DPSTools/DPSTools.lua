local mod = get_mod("DPSTools")

mod:dofile("scripts/mods/DPSTools/ScoreController")
mod:dofile("scripts/mods/DPSTools/MeterHud")
mod:dofile("scripts/mods/DPSTools/ScoreCollectors")

mod.scoreController = ScoreController:new(mod)
mod.meterHud = MeterHud:new(mod)

local scoreController = mod.scoreController
local meterHud = mod.meterHud

mod.update = function(dt)
    scoreController:update(dt)
end

-- Draws alongside the game's own HUD (health bars, chat, etc.) using its ui_renderer,
-- instead of a separate Imgui overlay window. See MeterHud.lua for why.
--
-- Visibility is driven off the game's own tab/player-list screen (IngamePlayerListUI
-- in PvE, VersusTabUI in Versus) rather than a manual open/close toggle - the meter
-- shows whenever that screen is up, or all the time once pinned (see
-- MeterHud.update_auto_visibility).
--
-- Drawn on the top-most renderer (ui_top_renderer, falling back to ui_renderer) so
-- the meter sits above everything else the game draws.
mod:hook_safe(IngameUI, "post_update", function(self, dt, t)
    local ui_renderer = self.ui_top_renderer or self.ui_renderer

    if not ui_renderer then
        return
    end

    local background_renderer = self.ui_renderer

    local ingame_hud = self.ingame_hud
    local tab_screen_ui = ingame_hud and (ingame_hud:component("IngamePlayerListUI") or ingame_hud:component("VersusTabUI"))
    local tab_screen_active = tab_screen_ui ~= nil and tab_screen_ui:is_active()

    -- The end screen (fade out after the level is won/lost) has no tab screen either,
    -- so it counts as always-visible the same way the scoreboard view does.
    meterHud:update_auto_visibility(tab_screen_active, self:end_screen_active())

    if meterHud:is_visible() then
        meterHud:draw(ui_renderer, background_renderer)
    end
end)

-- The level end scoreboard runs inside StateLoading, after IngameUI is gone, so
-- IngameUI.post_update above never fires there, and none of the ingame renderers
-- exist. Instead the meter gets its own UIRenderer (its own immediate screen gui)
-- created on whatever world the view owns - the same trick Analytical Scoreboard
-- uses - so it lives independently of any one screen's UI. The renderer is cached on
-- the owner object, so it's created once per view and goes away with it.
local METER_RENDERER_KEY = "_dpstools_ui_renderer"

local function get_own_renderer(owner, world)
    local renderer = rawget(owner, METER_RENDERER_KEY)

    if not renderer and world then
        renderer = UIRenderer.create(world, "material", "materials/fonts/gw_fonts")
        rawset(owner, METER_RENDERER_KEY, renderer)
    end

    return renderer
end

-- There is no tab screen on the end view, so the meter just shows whenever it hasn't
-- been closed.
--
-- The game's class() copies a parent's methods into each subclass at definition time,
-- so hooking LevelEndViewBase wouldn't reach the subclasses - each concrete view
-- class the mechanisms pick between has to be hooked itself. Hooked on update (not
-- post_update), same as Analytical Scoreboard.
local function draw_on_level_end_view(self)
    local renderer = get_own_renderer(self, self._world)

    if not renderer then
        return
    end

    meterHud:update_auto_visibility(false, true)

    if meterHud:is_visible() then
        meterHud:draw(renderer)
    end
end

for _, class_name in ipairs({ "LevelEndView", "LevelEndViewWeave", "LevelEndViewDeus", "LevelEndViewVersus" }) do
    local level_end_view_class = rawget(_G, class_name)

    if level_end_view_class then
        mod:hook_safe(level_end_view_class, "update", draw_on_level_end_view)
    end
end

-- Bound via the "meter_show_keybind" mod option (see DPSTools_data.lua). Toggles
-- between shown (pinned, always visible) and hidden (same as the Close button).
mod.on_meter_show_keypressed = function()
    meterHud:toggle_hidden()
end

mod.on_disabled = function()
    scoreController:clear()
end

mod.on_unload = function()
    mod.on_disabled()
end

mod.on_game_state_changed = function(status, state_name)
    if status == "enter" and state_name == "StateLoading" then
        scoreController:finish()
    end
end

mod.SaveDefaultSettings = function ()
    local widgets = mod.data.options.widgets

    local default_settings = {}

    for i = 1, #widgets do
        local widget = widgets[i]
        local setting_id = widget.setting_id
        default_settings[setting_id] = widget.default_value
    end

    mod:set("meter_width_ratio", default_settings.meter_width_ratio, true)
    mod:set("meter_window_x_ratio", default_settings.meter_window_x_ratio, true)
    mod:set("meter_window_y_ratio", default_settings.meter_window_y_ratio, true)
    mod:set("meter_background_alpha", default_settings.meter_background_alpha, true)
    mod:set("meter_rect_alpha", default_settings.meter_rect_alpha, true)
    mod:set("meter_font_scale", default_settings.meter_font_scale, true)
    mod:set("meter_tab_screen_only", default_settings.meter_tab_screen_only, true)
end
