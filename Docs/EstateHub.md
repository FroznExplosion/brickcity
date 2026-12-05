# Estate hub — the house between missions

Planning note, started 2026-12-04 (the Hub chat, Docs/Estate.md stages 4-5).
It grows Estate.md section 5 into what gets built. Section 10 says what is
built.

The hub is the estate itself, played between missions: a few rooms the team
walks around in, a relic for each mission, a caretaker who talks, and a
house that **falls apart between missions as the story says**. Windows
break, fuses blow, rot grows over a door, the stabilised relics rattle when
their wing is in danger. Fixing things is the small calm loop between the
big loud ones.

**Decided (user, 2026-12-04):**

1. **The house never gets worse by time.** No clock, no dice: it changes
   only by story beats we write (section 4).
2. **Progress is never undone.** A stabilised relic stays stabilised, a lit
   wing stays lit; a lost replay takes nothing away.
3. **Planks are free:** every player always has them. No pile, no cost.
4. The hub scene and the relic loop (section 10, steps 3-4) **wait for the
   Net and House chats**.

When this was written neither Docs/EstateNet.md nor Docs/EstateHouse.md
existed yet (both chats had just started). So this doc says what the hub
needs from each (sections 7 and 8) as a proposal, and the hub is built so
that it uses them through one seam each, with placeholders until they land.

## 1. What the hub is, small first

The first hub (stage 4) is three rooms of placeholder boxes, like
`haunt_room_scene.gd` builds today, until the House chat's shell lands:

```
            ┌──────────── WING (sealed) ────────────┐
            │   dark, a chained door, rot on it     │
            └─────────────────┬─────────────────────┘
                     wing door│(bars until its relic is stabilised)
   ┌──────────────────────────┴──────────────────────────┐
   │  FOYER                                              │
   │   window W1        relic on its pedestal      W2    │
   │                    (the Brickwell House)            │
   │                                      caretaker      │
   │                                      (projection)   │
   │   fuse box F1 ── the foyer lamps                    │
   └──────────────────────────┬──────────────────────────┘
                              │ front door (the spawn)
```

- **Foyer:** where everybody spawns. Two windows (panels), a fuse box
  wired to the foyer's lamps, the caretaker, one relic.
- **One wing door:** bars across it until the relic of that wing is
  stabilised; then the bars come off and the wing's lamps come on.
- **One relic:** the haunt room's mission (scenes/estate/haunt_room.tscn)
  until the Mission chat's whole mission is there.

Later (not stage 4 or 5): the central workshop (loadout, Estate.md 5), the
ritual chamber, more wings, mirrors and clocks with the caretakers' past.

## 2. The hub's state: one dictionary, changed by one function each

Everything the hub remembers is one plain dictionary the host owns
(`HubState`, `scripts/estate/hub/hub_state.gd`). It is the hub's part of the
Net chat's `EstateState` (Estate.md 4: one format for save, checkpoint and
late join), under the key `"hub"`, and it is also what the save file holds.

```
{
  "format": 1,
  "visits": 3,            # times the team came back to the hub
  "seq": 41,              # changes committed so far (the order)
  "relics":  {"brickwell": "stabilised"},           # sealed | stabilised
  "wings":   {"east": "lit"},                       # dark | lit
  "panels":  {"foyer_w1": "broken", "foyer_w2": "boarded",
              "east_door_rot": "broken"},           # intact | broken | boarded
  "fuses":   {"foyer": "blown"},                    # ok | blown
  "rot":     {"foyer_w1": 0.4},                     # 0..1 per window
  "mission": {},          # while one runs: {"relic": id, "since_seq": n}
  "said":    {"hint_window": 2},                    # hints said, per key
  "beats":   {"first_return": 2}                    # story beats run (at visit n)
}
```

**A panel is `intact` while its bricks stand.** A window intact is glass; a
rot panel intact is rot grown over its door (it starts `broken`: the door
clear), so burning rot off is breaking that panel. The hub's layout (which
panels, fuses, wings and relics there are, and what kind each panel is) is
`content/estate/data/estate_hub.json`; `HubState.fresh(layout)` makes
a new estate from it.

**Every change is an op**: a name and a few plain values, applied by
exactly one function:

| Op | Args | Who asks | What it does |
|---|---|---|---|
| `panel_set` | id, state | a story beat (break, rot over a door), player (board, burn rot) | a window broken / boarded / mended, rot over a door or burnt off |
| `fuse_set` | id, state | a story beat (blow), player (fix) | lamps of that circuit off / on |
| `relic_set` | id, state | mission end | sealed -> stabilised, never back |
| `wing_set` | id, state | follows `relic_set` | dark -> lit (bars off, lamps on), never back |
| `rot_set` | id, amount | a story beat | how far rot has grown at a window |
| `rattle` | relic id | director, after a beat | a stabilised relic shakes (nothing is stored) |
| `mission_start` | relic id | a player at the relic | the whole team goes (section 5) |
| `mission_end` | relic id, won | host, when the mission says so | back to the hub |
| `visit` | — | host, on arriving | counts the visit; the beats due run (section 4) |
| `beat` | beat id | director | marks a story beat run, before its ops |
| `say` | key | host (hints) | the caretaker says a hint; counts it in `said` |

`HubState.commit(op, args)` checks the op is legal (a boarded window cannot
be boarded again, a sealed relic does not rattle), applies it, bumps `seq`,
and emits `committed(seq, op, args)`. On a client the same op arrives from
the host and goes through `HubState.apply(seq, op, args)`, the same code
without the checks. So:

- **Solo is a host with no clients** (Estate.md 9): `commit` straight away.
- **Co-op:** a client's player at a window calls `request(op, args)`; the
  Net chat's transport sends it to the host, which commits it; every
  machine then applies the committed op in `seq` order.
- **Late join and the save** are the dictionary itself.

What the scene shows (a window's boards, a lamp off, the bars) is redrawn
from the state after each op, never set on its own. Cosmetic things (bricks
flying out of a broken window, the rattle's shake, the caretaker's line on
screen) follow from the op on every machine and are not sent.

## 3. The save

- `user://saves/estate/<slot>.json` (Docs/Content.md 10: `saves/` holds
  worlds, a folder each). One slot to start, `slot1`. Probes write to
  `user://dev/estate_hub_*` instead and never touch `saves/`.
- **Only the host saves**, the whole `HubState` dictionary plus a
  `saved_at` time. It saves after every op that changes the state (at most
  once a second), on `mission_start` and on `mission_end`.
- A missing or broken file starts a new estate (everything sealed, every
  panel intact, fuses ok, no beats run). A file from a newer `format` is not
  overwritten: the hub says so and starts in memory only.
- What carries over between missions (Estate.md 8, open 1) goes in this
  file too when it is decided: the relics stabilised already do, as the
  campaign's progress. The unlocked towers stay in `profile/` (HauntRun 8.3).

## 4. Story beats: how the house gets worse

The house never gets worse by itself (user, 2026-12-04): no clock, no
dice, nothing while a mission is on. It changes only by **story beats** we
write, in `content/estate/data/estate_story.json` (every pack's, in order),
run by `HubDirector` (`scripts/estate/hub/hub_director.gd`, host only):

```
{"id": "first_return",
 "when": {"visit": 2, "won": "brickwell"},   # every condition named must hold
 "after": 20,                                # optional: seconds into the visit
 "ops": [["panel_set", ["foyer_w1", "broken"]], ["fuse_set", ["foyer", "blown"]]]}
```

- A beat runs **once**, when the team arrives (`visit`) and its `when`
  holds, or, with `after`, that many seconds into the visit (a window
  breaking while the team is standing there). The `beat` op marks it in the
  state first, so a save reloaded never runs it again.
- `when` today: `visit` (at least the n-th time in the hub), `won` (that
  relic is stabilised). More conditions as the story needs them.
- An op that no longer makes sense (the fuse is already blown) is refused
  and skipped; the rest of the beat runs.
- A beat may have a caretaker line: `beat_<id>` in the lines (section 9).
- Beats can break things; nothing can take back progress (`relic_set` and
  `wing_set` only go forward).

What a beat can do, and the team's answer:

| A beat does | Ops | The team's answer |
|---|---|---|
| **Breaks a window** | `panel_set(id, broken)` | lay planks in (every player always has them): `panel_set(id, boarded)` |
| **Grows rot** at a window, over its door | `rot_set(id, amount)`, `panel_set(<door>_rot, intact)` | board the window; the beam burns rot off the door (later, Estate.md 3): `panel_set(<door>_rot, broken)` |
| **Blows a fuse** | `fuse_set(id, blown)`: that circuit's lamps go out | at the fuse box, hold the interact key 2 s: `fuse_set(id, ok)` |
| *(later)* mirrors, clocks | — | replay the caretakers' past as hints |

**A relic rattles** when a beat leaves its wing in danger (a broken window,
or rot over 0.5) and it is stabilised: a warning to go and look. It costs
nothing if ignored. A sealed relic never rattles.

**A hint:** something broken and nothing fixed for 60 s, and the caretaker
says what (section 9). That is help, not a cost.

## 5. The relic: a mission for the whole team, and back

Interact at the relic -> the caretaker's briefing (a few lines, section 9)
-> hold the interact key 1.5 s to go (any player; it is a request, the
host decides).

1. The host commits `mission_start(relic)`, saves, and sets
   `mission = {relic, since_seq}`.
2. **Every machine** (the op tells them) changes scene to the relic's
   mission (the layout's `relics`: id, name, era, mission scene, wing). A small `MissionRun` node, added to the tree's root so it
   survives the change of scene, waits for the mission to say it is over.
3. **How a mission says it is over**, without the hub's code in it: the
   mission's root node has a signal `mission_over(won: bool)`. The haunt
   room has none yet, so for it `MissionRun` uses a fallback: the scene's
   `room` emitting `cleared` counts as a win. The Mission chat adds the
   signal to its director, and then the fallback goes.
4. Only the host's `MissionRun` decides: it commits `mission_end(relic,
   won)`. A win also commits `relic_set(relic, stabilised)` and
   `wing_set(wing, lit)`; a loss takes nothing away (a relic already
   stabilised stays so). Every machine goes back to the hub scene, which
   is built again from `HubState` (the state lives in a static holder,
   `EstateSession`, across the change of scene, and in the save).
5. The `visit` op runs the story beats now due (section 4), and the
   caretaker says how the house fared.

A mission given up (a menu choice later; in testing a key) is
`mission_end(relic, false)`: back to the hub, nothing stabilised, nothing
lost.

## 6. The scaling table

`content/estate/data/estate_scaling.json`, read by `EstateScaling`
(`scripts/estate/hub/estate_scaling.gd`) from every pack in order
(`ContentPacks.every`). One column per player count; the
missions and the hub read it, nobody keeps their own numbers. First guess,
to tune with real players (Estate.md 7, stage 8):

| Key | 1 | 2 | 3 | 4 | Read by |
|---|---|---|---|---|---|
| `ghost_count` (× the mission's) | 1.0 | 1.5 | 2.0 | 2.4 | mission: residents per room, wanderers |
| `ghost_health` (×) | 1.0 | 1.15 | 1.3 | 1.45 | mission, defense |
| `wave_size` (×) | 1.0 | 1.6 | 2.1 | 2.6 | defense rounds |
| `tower_cap_per_player` | 8 | 6 | 5 | 4 | defense: towers each player may stand |
| `purse_income` (× each player's) | 1.0 | 0.8 | 0.7 | 0.6 | bricks and plasma paid |
| `lives` | 3 | 4 | 5 | 6 | HauntRun 8.2's shared pool |
| `revive_seconds` | — | 4 | 4 | 4 | a downed teammate (Estate.md 8, open 3) |

- More players kill faster than linearly (crossfire, revives), so ghosts
  grow faster than 1× per player at first and slower later; each player's
  income shrinks so a team of four is not rich (Estate.md 8, open 2: if the
  purse is one team purse, `purse_income` becomes the team's multiplier).
- `EstateScaling.value(key, players)` gives a number; a player count past
  4 reads the column for 4, under 1 reads 1; a key missing from the file
  reads the built-in default above, so a mod's table may name only what it
  changes. A key the table names that nobody reads is reported by the probe.

## 7. What the hub needs from the Net chat (proposal)

The hub uses the network through one seam, `HubState.request(op, args)` on
a client and `committed(seq, op, args)` on the host. What it asks of
`EstateNet` (Docs/EstateNet.md when written):

1. **A reliable, ordered channel for ops** (host -> all, client -> host):
   `[seq, op, args]` with plain values. The hub's ops are not `DamageLog`
   entries (those name blocks and chunks); either EstateNet carries both,
   or `EstateState` is the one log and the hub's ops are a kind in it.
2. **`EstateState["hub"]` is `HubState.data`**, sent whole to a late
   joiner, then the ops after its `seq`.
3. **A scene change for everyone:** `mission_start` makes every machine
   load the mission; the players re-spawn there per peer (the Net chat's
   spawner), and again in the hub after `mission_end`.
4. **The player count** (`EstateNet.player_count()`, solo 1) for the
   scaling table; read when a mission starts, so a player joining mid-
   mission does not change its numbers until the next one.

Until it lands: solo, `HubState` with no clients, and the probe wires a
host and a client together by Callables as `loopback_probe.gd` does.

## 8. What the hub needs from the House chat (proposal)

The hub uses the house through one seam too. From `EstateHouse.md` (when
written) it needs:

1. **Panels by id, with a kind** (window, weak wall, rot, ...), read from
   the hub's build, each with a world position and the room it is in.
2. **A panel's look set from state:** `intact`, `broken`, `boarded` (the
   hub never moves a panel's bricks itself). The House chat's host-run
   `panel_set(id, broken)` and the hub's op are the same thing: the hub
   calls the house's after it has committed, and the house does not keep a
   second copy of the state.
3. **Lamps by circuit:** the hub's fuses switch every lamp of a circuit
   (a group name on the lamp in the build), using the lighting rig.
4. **The bars on a wing door** as a panel the hub opens with `wing_set`
   (a new kind, or a `tool lock` opened by a relic instead of a tool).

Until it lands: placeholder boxes, panels as a box with three looks
(glass, hole, boards), lamps as `OmniLight3D` in groups.

## 9. The caretaker

A projection bound to the house (Estate.md, the opening): a pale glowing figure by the
relic, text first, voice later.

- **Lines** live in `content/estate/data/estate_caretaker.json`
  (`HubCaretaker`), keyed by what happened: `arrive_first`, `arrive`,
  `window_broke`, `window_boarded`, `window_mended`, `fuse_blew`,
  `fuse_fixed`, `rot_grew`, `door_sealed`, `rot_burnt`, `relic_rattled`,
  `wing_lit`, `mission_won`, `mission_lost`, `hint_*`, `brief_<relic>`,
  and `beat_<id>` for a story beat that has its own line.
  Each key has a few lines. An event's line is picked by its op's `seq`, a
  hint's by how often it was said (`said`), so every machine shows the same
  line and the line itself is never sent.
- **When:** on the op that matches (every machine, from the op); a
  **hint** after 60 s with nothing fixed while something is broken (the
  host commits a `say` op with the hint key, so all see it); the **briefing**
  at the relic.
- **On screen:** a subtitle at the bottom, the caretaker's name, 4 s (longer
  lines longer); a new line replaces the old. No line during a mission.
- `say` is the one op that changes only `said`.

## 10. Order of work

Each step merged when it works, probes headless.

1. **The doc** (this). DONE 2026-12-04.
2. **State, save, scaling, caretaker lines, director. DONE 2026-12-04.**
   `HubState` (ops, save), `EstateScaling`, `HubCaretaker`, `HubDirector`
   in `scripts/estate/hub/`; `estate_hub.json`, `estate_scaling.json`,
   `estate_caretaker.json`, `estate_story.json` in `content/estate/data/`.
   Probe (50/0): `estate_hub_probe` (headless): every op legal / illegal,
   progress never undone, the save round trip, a host and a client by
   Callables ending with the same state, story beats once each (also after
   a reload) and nothing worse by time, the scaling table read and clamped,
   the caretaker the same on every machine.
3. **The hub scene** (`scenes/estate/estate_hub.tscn`) **waiting for Net
   and House** (user, 2026-12-04): foyer, windows, fuse box, relic, wing
   door, caretaker; interact key; the scene redrawn from the state. Gate:
   `estate_hub.tscn -- --gate` headless (board a window, fix a fuse, see
   the lamps, a story beat breaking a window).
4. **The relic loop** (waiting too): `MissionRun`, `EstateSession`, haunt room as the
   mission, back with the relic stabilised and the wing lit. Gate: the
   same scene, start -> mission -> its room cleared by script -> back.
5. **Net and House**: the hub's ops over `EstateNet`, panels and lamps
   from the house's shell. When those two land.

## 11. Open

1. What carries over between missions (Estate.md 8, open 1): the save has room
   for it; the hub only keeps the relics today.
2. One save slot or several (co-op: the host's estate is the one played).
3. The story beats themselves: `estate_story.json` holds three placeholders
   until the campaign's story is written.
