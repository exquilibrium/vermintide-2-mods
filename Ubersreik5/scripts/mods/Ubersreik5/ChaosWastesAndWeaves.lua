-- Bots in Chaos Wastes and Weaves. Ubersreik5.lua sets up normal missions only (the "adventure"
-- mechanism and GameModeAdventure); these are the same fixes for the other two modes.
local mod = get_mod("Ubersreik5")

-- ---------------------------------------------------------------------------------------------
-- 5 party slots in Chaos Wastes
-- ---------------------------------------------------------------------------------------------
-- Chaos Wastes is the "deus" mechanism, with its own party size of 4. Parties are rebuilt from this
-- setting when the game switches to Chaos Wastes.
local function apply_deus_slots()
	local settings = rawget(_G, "MechanismSettings")
	local deus = settings and settings.deus
	local heroes = deus and deus.party_data and deus.party_data.heroes

	if heroes then
		heroes.num_slots = MAX_PLAYERS
	end
end

apply_deus_slots()

-- Chaos Wastes fills every open slot with bots. This makes it follow "Number of bots" instead,
-- through the game's own bot cap (script_data.cap_num_bots), only for this call.
mod:hook("GameModeDeus", "_handle_bots", function (func, self, ...)
	apply_deus_slots()

	local cap = tonumber(fillwithbots)

	if not cap then
		return func(self, ...)
	end

	local old_cap = script_data.cap_num_bots

	script_data.cap_num_bots = old_cap and math.min(old_cap, cap) or cap

	local ok, result = pcall(func, self, ...)

	script_data.cap_num_bots = old_cap

	if not ok then
		error(result)
	end

	return result
end)

-- ---------------------------------------------------------------------------------------------
-- A different hero for every bot in Chaos Wastes and Weaves
-- ---------------------------------------------------------------------------------------------
-- is_profile_in_use always answers "free" with this mod, and GameModeDeus and GameModeWeave pick
-- bot heroes with it, so every bot came out as the top-priority hero. Their pick now sees real
-- usage: every player's hero, plus heroes handed to bots in the last few seconds (a new bot's hero
-- may not show on its player yet). With every hero taken, the bot is a Slayer.
local RECENT_PICK_TIME = 3
local recent_picks = {} -- profile_index -> time picked

local function real_profiles_in_use(t)
	local used = {}

	for _, player in pairs(Managers.player:players()) do
		local profile_index = player:profile_index()

		if profile_index then
			used[profile_index] = true
		end
	end

	for profile_index, picked_t in pairs(recent_picks) do
		if t - picked_t < RECENT_PICK_TIME then
			used[profile_index] = true
		else
			recent_picks[profile_index] = nil
		end
	end

	return used
end

local function pick_with_real_usage(func, self, ...)
	local synchronizer = self._profile_synchronizer

	if not synchronizer or not self._available_profiles then
		return func(self, ...)
	end

	local t = Managers.time:time("main") or os.clock()
	local used = real_profiles_in_use(t)
	local any_free = false

	for i = 1, #self._available_profiles do
		local profile_index = FindProfileIndex(self._available_profiles[i])

		if profile_index and not used[profile_index] then
			any_free = true
		end
	end

	if not any_free then
		return mod.slayer_bot()
	end

	local proxy = setmetatable({
		is_profile_in_use = function (_, profile_index)
			return used[profile_index] == true
		end,
	}, { __index = synchronizer })

	self._profile_synchronizer = proxy

	local ok, profile_index, career_index = pcall(func, self, ...)

	self._profile_synchronizer = synchronizer

	if not ok then
		return func(self, ...)
	end

	if profile_index then
		recent_picks[profile_index] = t
	end

	return profile_index, career_index
end

for _, class_name in ipairs({ "GameModeDeus", "GameModeWeave" }) do
	mod:hook(class_name, "_get_first_available_bot_profile", pick_with_real_usage)
end
