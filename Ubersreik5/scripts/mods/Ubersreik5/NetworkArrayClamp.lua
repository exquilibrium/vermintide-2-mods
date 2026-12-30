local mod = get_mod("Ubersreik5")

-- Vote and end-of-level RPCs carry per-player arrays that vanilla's
-- global.network_config sizes for 4. Mods can't change that resource, so with
-- 5 entries the arrays are clamped to 4 on send (same approach as MorePlayers2).
-- The clamp only engages when an array is longer than 4, so 4-player games are
-- unchanged. The host keeps its full local data; only the copy sent to clients
-- loses the 5th entry (vote list: 5th voter not shown on clients; end screen:
-- 5th hero's path percentage missing).
local MAX_ARRAY = 4

-- rpc name -> arg indices (after the rpc name) that must be clamped together.
-- Arrays that are parallel (end conditions) are sliced to the same length.
local CLAMPED_RPCS = {
	rpc_client_start_vote_peer_id = { 3 },
	rpc_client_start_vote_lookup = { 3 },
	rpc_client_start_vote_deed = { 3 },
	rpc_update_voters_list = { 1 },
	rpc_gm_event_end_conditions_met = { 3, 4, 5 },
}

local function slice(t)
	local out = {}

	for i = 1, MAX_ARRAY do
		out[i] = t[i]
	end

	return out
end

mod:hook(NetworkTransmit, "send_rpc_clients", function (func, self, rpc_name, ...)
	local indices = CLAMPED_RPCS[rpc_name]

	if not indices then
		return func(self, rpc_name, ...)
	end

	local n = select("#", ...)
	local args = { ... }

	for i = 1, #indices do
		local index = indices[i]
		local array = args[index]

		if index <= n and type(array) == "table" and #array > MAX_ARRAY then
			args[index] = slice(array)
		end
	end

	return func(self, rpc_name, unpack(args, 1, n))
end)

-- Hot-join re-sends the running vote's voter list straight through RPC[...],
-- bypassing NetworkTransmit. Swap in a clamped list for the duration of the call.
mod:hook(VoteManager, "hot_join_sync", function (func, self, peer_id)
	local active_voting = self.active_voting
	local voters = active_voting and active_voting.voters

	if not voters or #voters <= MAX_ARRAY then
		return func(self, peer_id)
	end

	active_voting.voters = slice(voters)

	local ok, err = pcall(func, self, peer_id)

	active_voting.voters = voters

	if not ok then
		error(err, 0)
	end
end)
