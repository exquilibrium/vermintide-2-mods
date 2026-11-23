# ProximityChat - (3D AUDIO NOT WORK USING LUA ONLY)

Proximity voice chat for Vermintide 2, built on the vanilla Steam VoIP. Client-side only:
nothing is networked, and the host does not need the mod. Load the mod **before** joining a
lobby; voices that started earlier are not re-bound.

## How it works

Vanilla puts every co-op player in one voice room (`scripts/network/voip.lua`), so everyone
hears everyone. Every frame the mod measures the distance from you to each voice-room member.

**Range gate (all methods).** Beyond *Hearing range*, a peer's incoming voice is muted with
`SteamVoipClient.select_in(client, false, peer_id)`. They are heard again once they come
within *range minus Edge margin* (hysteresis). Confirmed firing in-game (2026-11-22 log).

**Distance gain.** Full volume up to 40% of the range, then linear down to *Volume at max range*
at the edge.

### Volume method: Reliable (default)

Uses only levers verified to work: the shared `voip_bus_volume` (the same one the in-game
slider sets) and per-peer `select_in`.

- The shared volume follows the **loudest current talker's** distance gain. With one person
  talking, that is exact per-player volume.
- When several talk at once, talkers whose gain is below 50% of the loudest are **muted
  until the loudest stops** ("mask"). A quiet distant voice under a near one is mostly
  inaudible anyway, so this keeps the audible result close to true per-player volume.
- A muted peer sends no audio, so talking is only sampled for audible peers, with a 0.6 s hold.
  The shared volume ducks fast (a far voice never starts loud) and recovers slowly.

### Volume method: Engine per-voice (experimental)

`Voip.room_member_added` is hooked so each peer's voice starts on its own manual Wwise source:
`start_voip_output(ww, "Play_voip", source)`. The engine routes the peer's audio to the
returned playing id. Every frame the peer's gain is pushed to **both** per-source levers:

- `set_source_parameter(ww, source, "voip_bus_volume", base * gain)`: tested 2026-11-22, no effect
- `set_dry_environment_for_source(ww, source, gain)`: the source's dry/output level, added
  2026-11-22, **not yet tested**

Peers whose binding failed fall back to the Reliable behaviour.

### 3D voice (experimental, off by default)

Sets the voip world's listener to your camera listener pose and each peer's source to their
head position. Only has an effect if `Play_voip` is a 3D sound *and* the voice really plays on
our source.

Manual mutes from the player list (`voip._muted_peers`) are never overridden. Disabling the mod
or changing a setting releases all mutes and restores all volumes.

## Engine facts (verified)

From the game source and the engine binaries (`vermintide2.exe`,
`plugins/wwise_pluginw64_release.dll`):

- `SteamVoipClient` has no per-peer volume, only `select_in`/`select_out`, `audio_level`,
  `audio_recording`, `broken_host`, `room_id`, `members`.
- `WwiseWorld` has no per-playing-id parameter call. Per-object control only goes through
  sources: `set_source_parameter`, `set_dry_environment_for_source`, `set_source_position`,
  `set_obstruction_and_occlusion(ww, listener, source, obs, occ)`.
- The engine dispatches `room_member_added` by name at call time
  (`network_event_delegate.lua`), so hooking it works.

## Test history

**2026-11-22**, joined a lobby with one teammate (console log `console-2026-11-22-22.14.04-*`):

- The binding reported success (`source 20`, no fallback, voice audible), so
  `start_voip_output` accepts the source argument without error.
- `test_volume 0` (per-source `voip_bus_volume`) had no audible effect.
- `test_distance 200` (source moved 200 m away) had no audible effect.
- The range gate muted and un-muted the teammate as they moved past the range and back.

Most likely the engine ignores the source argument and plays the voice on its own internal
object, which would make every per-source lever (including dry level and 3D) ineffective.
Possible alternatives: `voip_bus_volume` is bus-scoped and `Play_voip` is 2D, in which case
the dry level can still work. The Engine method's next test settles this. The test commands
were removed in favour of the method setting.

## How to check the Engine method

With a teammate talking at a distance (e.g. 20 m with the default 30 m range):

1. *Volume method* = **Engine per-voice**. If their voice gets quieter than at close range,
   per-source levers work. Try *3D voice* next.
2. If there's no difference, switch back to **Reliable**.

`/proximitychat_probe` prints the method, binding status, and each peer's distance, mute
reason (`range`/`mask`), talking state, gain and source id.

## Known limits

- Reliable: with simultaneous talkers of similar distance (within 2x gain), both play at the
  loudest one's volume.
- Changing any setting briefly un-mutes everyone for a frame before re-applying.
- Dragging the in-game VoIP slider mid-fade may be overridden; the mod reads the saved value.
- Hooks use the class name `"Voip"`; a non-Steam (LAN) build lacks the room methods and VMF
  will log hook errors.

## Changelog

- 2026-11-19: Distance gate, global falloff, probe command.
- 2026-11-19: Review fixes: stale positions across levels, lazy hook binding, fade pumping.
- 2026-11-19: Per-player sources, experimental 3D, test commands.
- 2026-11-22: Finalized: *Reliable* method (shared volume follows loudest talker plus masking of
  quieter talkers), *Engine per-voice* adds the dry-level lever, test commands removed.
