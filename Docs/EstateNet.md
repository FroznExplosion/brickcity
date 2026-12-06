# EstateNet — co-op for the estate, 1 to 4 players

Built 2026-12-04 (Docs/Estate.md 7, stages 1 and 2). The Net chat's doc: what
crosses the wire, and the API the other estate chats call.

```
godot --headless --path . --fixed-fps 60 --script tools/probes/estate_net_probe.gd [-- --clients=1..3]
godot --headless --path . --fixed-fps 60 res://scenes/estate/haunt_room.tscn -- --gate     (solo, 20 checks)
godot --path . res://scenes/estate/haunt_room.tscn -- --host[=port]                        (play, hosting)
godot --path . res://scenes/estate/haunt_room.tscn -- --join=127.0.0.1[:port]              (play, joining)
... -- --host --net-check   and   ... -- --join=127.0.0.1 --net-check                      (two processes, scripted)
```

Code: `scripts/estate/net/`.

| Class | What |
|---|---|
| `EstateNet` | The link (a Node in the scene). Host / join on ENet, or `loopback` in one process. Commands, requests, streams; peers; the welcome. |
| `EstateState` | The game state as plain dictionaries the host owns: save, checkpoint and late join in one format. |
| `EstatePlayers` | One player per peer: this machine's own (the scene's FpsRig) and a `Puppet` for each other; movement; damage to players. |
| `EstateTrack` | Smooth motion from an unreliable stream (players, ghosts). |
| `EstateLink`, `EstateENetLink`, `EstateLoopLink` | Transports under EstateNet. A Steam lobby later is one more `EstateLink`. |
| `EstateNetCheck` | The two-process check (`--net-check`). |

## 1. The rule

**The host decides; everyone else asks. Solo is a host with no clients.** No
code checks "am I online": `net.decides()` is true in solo and on the host,
false on a client, and every state change goes through `net.act(...)` whatever
the mode. In solo `act` applies at once, so the solo gate runs the same code
the co-op probe does.

The split is Docs/Multiplayer.md's: **state travels as reliable, ordered
commands; motion as unreliable snapshots; physics and rubble are each
machine's own.** Bricks flying off a broken table are not sent: every machine
breaks its own copy of the table when the command says it broke.

## 2. What crosses the wire

Three kinds of message (`EstateNet`):

| Kind | Call | Route | Guarantee | For |
|---|---|---|---|---|
| **command** | `net.act(name, args)` | host: given the next `seq`, sent to every client, applied (its handler runs) on every machine. Client: sent to the host as a request, if the command allows it (`from_clients`); applied when the host's command comes back | reliable, ordered, applied in `seq` order (an early one waits for the gap) | every game-state change |
| **request** | `net.ask(name, args)` | client -> host; the host runs the handler (on the host itself: at once) | reliable | what a player DID that the host judges: a hit on a ghost |
| **merged request** | `net.ask_merged(name, args, key, sum_at)` | as a request, but a client holds it: asks with the same key until the next send (every 0.1 s) become one row, `args[sum_at]` summed, the rest the newest; all rows go as one packet (8.3) | reliable | what happens every tick: a beam's hits, its pull on a guard |
| **stream** | `net.stream(kind, data)` | client -> host (and on to the others if the kind relays); host -> every client | unreliable, newest wins | movement (~30 Hz), ghost snapshots (~15-20 Hz) |

Plus the **welcome**: when a peer joins, the host first commits `peer`
`[id, true]` (the others learn of it), then sends the joiner
`[its id, the next seq, state.to_data()]`, then every command after. That is
the whole of late join, and it is the same thing as loading a save.

On ENet: channel 0 reliable (commands, requests, the welcome), channel 1
unreliable (streams). Messages are `var_to_bytes` of plain arrays (never
objects); the loopback serialises them the same way, so a probe tests the
real format.

### 2.1 Measured

`estate_net_probe` (haunt room, a full fight, loopback with the bytes ENet
would carry, minus ENet's own headers):

| | 1 client (12.6 s) | 3 clients (11.6 s) |
|---|---|---|
| host sends | 8.1 KB/s: movement 4.8, ghosts 3.1, all commands together ~0.2 | 32.8 KB/s: movement 23.8 (its own + relaying three), ghosts 8.5, commands ~0.4 |
| a client sends | 3.1 KB/s: movement 2.9, hits 0.2 | 2.9 KB/s |

Movement is ~95 B a sample; a ghost snapshot ~60 B a ghost. Commands are
tens of bytes and a few a second: they do not matter. The beam used to send
one hit request a physics tick while on a ghost; since 8.3 its hits are summed
and sent ~10 times a second, all of a machine's in one packet.

## 3. EstateState

`net.state` (an `EstateState`): a `Dictionary` of plain values. Only command
handlers call `set_value`, on every machine in the host's order, so every
machine holds the same state (`digest()` compares them; the probe does).
`to_data()` / `from_data()` are the save and the welcome.

Keys are short paths; each system owns its prefix:

| Key | Value | Owner |
|---|---|---|
| `peers` | `{peer_id: true}` (the host is 1) | EstateNet (`peer` command) |
| `players` | `{pid: [peer, slot]}`: a player id is `peer * 16 + slot`; a machine may hold up to 4 local players (split screen, Estate.md 8.5) | EstatePlayers (`player`) |
| `wallet/<pid>` | `{gold, score, fb_bricks, fb_plasma, house_bricks, house_plasma}` (Estate.md 8.2-8.3) | EstateWallets (`wallet`, `flashback`, `flashback_end`, `chest_take`) |
| `lives` | the shared pool (8.4) | EstateWallets (`lives`) |
| `flashback` | `{relic, bricks, plasma}` while one runs | EstateWallets |
| `chest/<relic>/<pid>` | a flashback's score, waiting in the house | EstateWallets |
| `hub/...` | the hub: visits, relics, wings, fuses, rot, mission, hints said, story beats run (Docs/EstateHub.md 2) | HubState (`hub_<op>`, `hub_load`; requests `hub_ask`) |
| `panel/<id>` | `"intact"`, `"broken"` or `"boarded"` (8.2) | EstatePanelState (`panel_set`, requests `panel_ask`); HubState holds it in the hub; House's EstatePanels draws it |
| `room/<name>` | `[state, why]` (HauntRoom.State) | HauntRoom (`room_set`) |
| `ghost/<id>` | 1 exposed, 2 gone | HauntRoomScene |

A new system adds its keys here.

## 4. Motion: streams and EstateTrack

Each sample is stamped with the sender's game clock (`EstateNet.clock()`:
physics frames / ticks per second). The receiver keeps the smallest
(its time - stamp) seen as the clock offset, and draws `EstateTrack.DELAY`
(0.1 s) behind that, blending between the two samples either side. A lost
sample is bridged by the next; past the newest it extrapolates up to 0.25 s,
then holds. Late or duplicate samples are dropped.

Physics here runs at 30 ticks a second (project.godot), so "30 Hz" movement
is one sample a tick and the ghost stream (`GHOST_HZ` 20) is every second
tick, 15 Hz.

## 5. Players (EstatePlayers)

- This machine's player is the scene's own FpsRig: it moves itself (co-op,
  no anti-cheat). `EstatePlayers` streams `[clock, feet, yaw, pitch, flags]`
  at 30 Hz; the host relays it to the others.
- Every other peer is a `Puppet`: a capsule with a visor, drawn from its
  track. It has `aim_center()` and `is_dead()`, so `GhostBehavior` can chase
  it like the player (`target_source`), and room triggers see it.
- Flags: `BEAM` (the beam is on: the host burns the team's plasma for it),
  `DOWN` (no target).
- Damage to a player is the host's (ghosts run there):
  `players.hurt(body, amount)` hurts the host's own pawn, or commits
  `player_hurt [peer, amount, element]`, which that player's machine applies
  to its own pawn. Each machine owns its player's health.
- Puppets follow `state["peers"]`: a joiner sees everyone at once, a leaver's
  puppet goes.

## 6. The haunt room over the net (stage 2)

`haunt_room.gd` and `haunt_room_scene.gd` converted; the solo gate still
passes 20/0, unchanged.

| What | Who | How |
|---|---|---|
| Room wakes / clears | host (triggers read every player's body; a hit on a resident; the last one down) | command `room_set [room, state, why]` -> `HauntRoom.apply_state` on every machine: the door bars laid, the lights, the residents un-dormant |
| A tell (a jolt) | host picks one and the turn | command `room_tell [room, ghost id, turn]` -> `apply_tell` |
| Ghost minds | host only | `GhostBehavior` runs on the host; on a client its node is disabled |
| Ghost positions, health | host | stream `ghosts [clock, [[id, pos, yaw, shell, ecto], ...]]`; a client interpolates and mirrors the two health numbers without signals (so `WornBuild` sheds bricks as the shell wears), the shell kept above zero until the break command |
| Furniture breaks / spirit gone | host (its pool) | commands `ghost_exposed [id]` -> `break_shell()`, `ghost_gone [id]` -> `banish()` on every machine: each breaks its own bricks |
| A client's hit | the shooter's machine says what it hit | a client ghost's `takes_packet` meta is a `HitProxy`: `DamageSystem.resolve` on it sends request `ghost_hit [id, amount, element, ratio, crit, crit mult, melee, dir]`; the host resolves it on its ghost. Gun and beam both go through it untouched |
| A ghost hits a player | host | `players.hurt` (section 5) |
| Purses (bricks, plasma) | host: `_pay()` is the one place they change; every player's beam burns the team's plasma | command `purse [bricks, plasma]`, at most every 0.2 s while it changes |

A ghost is named by its **id**: its index in `ghost_by_id`, the order the
scene made it in. Every machine makes the same ghosts in the same order from
the same seed, so the id is the same everywhere (and never a node path or
instance id).

A joiner's `_catch_up()` applies the room state (quietly: no banners, no
tells), breaks the exposed ghosts' furniture, removes the gone, and takes the
purses.

## 7. Probes

**`estate_net_probe`** (headless, one process, ~1 min), 39 checks with 2
clients:

- *the link*: EstateNet alone over a loopback wire (reliable 2 ticks late;
  unreliable up to 2 more, 15% lost): commands arrive whole and in order on
  every machine; a client's command comes back as the host's; a request runs
  on the host; a client cannot act a host-only command; a late joiner starts
  from the host's state; movement is relayed through lost samples and drawn
  within 0.15 m of where it should be; leaving, and the host ending it.
- *ENet*: the same over real ENet on 127.0.0.1 in one process.
- *the room*: the haunt room as a host and N clients (`--clients=1..3`), each
  in its own world (a `SubViewport` with `own_world_3d`): a client's player
  wakes the room; the doors lock (a ray in each world hits bricks) and only
  the host's ghosts think; the ghosts are drawn within 1.5 m of the host's
  (0.44 m seen); a client's hits break the table on every machine and pay the
  team purse; another client's beam burns the spirit and the team's plasma;
  a ghost's hit on a remote player lands on their machine; a late joiner
  (with fewer than 3 clients) gets the room as it is; the room clears and
  opens everywhere; every machine ends with the same state digest; a leaver
  is gone everywhere.

**`--net-check`**: two real processes over ENet, host 4 checks, client 5
(the commands at the top). Passes headless and in two windows (2026-12-04,
peak 88 C, not held back).

## 8. The API for the other estate chats

Every state change is one host-run function that acts a command; the
command's handler is what every machine does. Write new code this way from the
first line (Docs/Estate.md 9):

```gdscript
# once, where the system starts (net is the scene's EstateNet):
net.handle(&"panel_set", func(args: Array, _from: int) -> void:
	var id := String(args[0])
	net.state.set_value("panel/" + id, bool(args[1]))
	_show_panel(id, bool(args[1])))      # bricks fly, or the boards go in: each machine its own

# the one host-run function:
func panel_set(id: String, broken: bool) -> void:
	if net.decides():
		net.act(&"panel_set", [id, broken])
```

- **Decide only on the host** (`net.decides()`): triggers, AI, timers,
  anything read from physics. A client's `act` of a host-only command is
  dropped with a warning; inside a handler a client's `act` is dropped
  silently (the host sends its own cascade).
- **A player's action the host must judge**: `net.ask(&"name", args)` and
  `net.on_request(&"name", fn)`; the host then acts commands.
- **A command a client may send as is** (rare: chat, a ready flag):
  `net.handle(name, fn, true)`.
- **Args are plain values** (numbers, strings, vectors, arrays,
  dictionaries) and names that are the same on every machine (ids, never node
  paths or instance ids).
- **State in `net.state`** under your own prefix, set only in handlers;
  catch a joiner up from it on `net.joined`.
- **Motion** that only looks right: `net.stream` + `EstateTrack`.
- **Tests**: `EstateNet.loopback(host_net, client_net, wire)` before the
  scene enters the tree (`scene.net = net`), each scene in its own
  `SubViewport` world, as `estate_net_probe` does.

## 8.1 Players and wallets (added 2026-12-04, Estate.md 8)

- Nothing assumes one player per machine: `EstatePlayers.add_local(slot, body, look, flags, hurt, sources)`
  per local player; ids by `pid_of(peer, slot)`; hits credited by `pid_of_source(packet.source)`.
- `EstateWallets` host-run: `add`, `spend`, `earn_gold` (score in a flashback, gold in the house),
  `lose_life`, `flashback_start(relic, bricks, plasma, lives)`, `flashback_end()` (scores into the
  chest, flashback pools gone), `take_chest(pid, relic)`. Small changes are sent at most every 0.2 s.
- The haunt room is a flashback: each player's breaks pay them, their beam burns their own plasma,
  a player going down costs the shared pool a life.
- Transport: `EstateLink`; Steam is one more link (`EstateSteamLink`), nothing above it changes.

## 8.2 Panels (added 2026-12-05)

One command for the hub and every mission: `panel_set [id, state]`, state
`"intact"`, `"broken"` or `"boarded"` (HubState's and EstatePanels' words; no
bool on the wire). `EstatePanelState` (net folder) owns it:

- `add(id, kind, start)` for each panel; state key `panel/<id>` = the word.
- Host: `panel_set(id, state)` checks the rules (broken from anything not
  broken; boarded only a broken window; intact from anything not intact;
  plus the owner's `check`) and acts it. A client: `request(id, state)`, asked
  of the host as `panel_ask`.
- Every machine, in the command: the state set, then
  `EstatePanels.show_state(id, state)`, then the signal `changed`.
- `attach(panels)`: House's requests (break, board, hit) go through it; a late
  joiner calls it after the welcome and sees the panels as they are.
- HubState uses it (`hub_state.panel_state`); its ops may still say a bool
  (true breaks, false mends: boards for a window), turned into the word
  before the command. Old saves with the bool and `/was` keys are read into
  the word.
- Two on one net (the hub's waits while a mission's runs) share the
  command name, so the last made holds it. `listen()` registers it again:
  the hub scene calls it, through `HubState.listen()`, when it comes back
  (Docs/EstateHub.md 5; added by the Hub chat 2026-12-06).

## 8.3 Every-tick requests: beam hits and guard pulls (added 2026-12-06)

`ask_merged` (above) is for a request made every tick. A client keeps one row
per `key`; every `MERGE_EVERY` (0.1 s) all its rows leave as ONE packet
(`M_REQS`), and the host runs each row's request handler once, as if asked
once. On the host it runs at once, like `ask`. `merged_rows` counts them.

- **Beam hits** (`ghost_drain`, haunt room and mission): VacuumBeam marks its
  packet (`meta beam`). The scene sends `[gid, total, element, energy, crit,
  mult, melee, dir, pid]` keyed by ghost, element and player, total and
  energy summed (the energy share changes tick to tick, so it is summed as an
  amount, not a ratio). The host turns energy back into a ratio and runs the
  usual `ghost_hit`. Gun hits stay plain `ghost_hit` asks, at once.
- **Guard pulls** (`guard_pull [gid, weight, to]`, mission): on a client, a
  guard's copy has `pull_sink` set; its `apply_pull` (what every VacuumBeam
  holding it calls, grip zone and counter included) sends
  `CaptureTug.weight(step, counter)` instead of touching the copy. Weights sum
  exactly. The host applies the sum to its guard's tug. A puppet with the BEAM
  flag still pulls by its synced aim, but only while its machine has sent no
  `guard_pull` for `PULL_FRESH` (0.4 s), so a beam is never counted twice.

Measured (probes): 60 drain asks over one second for two ghosts left as 10
packets (1840 B); a client's 45 ticks of pull on a guard arrived as 15 rows
and moved the host's bar 0.30 -> 0.57.

## 9. Not yet

1. **Played by people**: only scripted so far. Two windows on one PC is
   enough to try it (`--host` in one, `--join=127.0.0.1` in the other).
2. **Host migration**: the host leaving ends the game (`lost` on clients).
3. **A lobby / UI**: join by the command line only. Steam lobbies (Estate.md
   8.4) are one more `EstateLink`.
4. **Thrown props, specials**: `apply_pull` hauling an ordinary ghost or a
   special runs on whichever machine's beam it is; the host's snapshot wins.
   A guard's tug is the host's (8.3). capture_room_scene is not networked.
5. **Rubble is per machine** by design; pieces settle differently on each.
   Nothing may depend on where a brick landed (Multiplayer.md 1).
6. ~~Beam hits one request a tick~~: summed (8.3).
7. **Respawn** is each machine's own (4 s); the shared lives pool
   (HauntRun 8.2) should be a command when the Mission chat builds it.
