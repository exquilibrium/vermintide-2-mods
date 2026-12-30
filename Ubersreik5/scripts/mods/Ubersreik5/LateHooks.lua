-- Hooks for game classes that aren't loaded yet when mods load (end-of-level screen, Tab screen).
-- mod.hook_late waits for the class, and hooks it again if the game reloads it.
local mod = get_mod("Ubersreik5")

local late_hooks = {} -- { class_name, method, hook, hooked_in }

local function apply_late_hooks()
	for _, entry in ipairs(late_hooks) do
		local class = rawget(_G, entry.class_name)

		if type(class) == "table" and entry.hooked_in ~= class and rawget(class, entry.method) then
			mod:hook(class, entry.method, entry.hook)
			entry.hooked_in = class
		end
	end
end

mod.hook_late = function (class_name, method, hook)
	late_hooks[#late_hooks + 1] = { class_name = class_name, method = method, hook = hook }
	apply_late_hooks()
end

mod.on_update = mod.on_update or {} -- functions to run every frame

mod.update = function (dt)
	apply_late_hooks()

	for _, update in ipairs(mod.on_update) do
		update(dt)
	end
end
