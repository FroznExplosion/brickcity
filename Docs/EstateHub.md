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

**The story** (Docs/EstateStory.md; brought in line 2026-12-08): the
players are the robbers, trapped on the grounds. The **caretakers are the
homeowners, the couple** (the husband and the wife, names undecided); both,
and their two friends, were pulled into the portal in the prologue. The
caretaker who talks is **the husband**, through the pocket watch and at the
clocks and mirrors (section 9). The **pedestals start empty**: each relic
is taken out of its era by its mission and brought back (section 5). The
story beats are the ghost's **decay** (section 4), and the house **cannot
be restored**, for now. **Ghosts roam the house** Luigi's Mansion-style,
appearing at times while the team is in a room; how they spawn is not
decided (EstateStory.md 6.1).

**Decided (user, 2026-12-04):**

1. **The house never gets worse by time.** No clock, no dice: it changes
   only by story beats we write (section 4).
2. **Progress is never undone.** A stabilised relic stays stabilised, a lit
   wing stays lit; a lost replay takes nothing away. (And the reverse holds
   too, user 2026-12-08: the house is never made whole again, for now.)
3. **Planks are free:** every player always has them. No pile, no cost.
4. The hub scene and the relic loop (section 10, steps 3-4) **wait for the
   Net and House chats**.

The hub runs on the Net chat's EstateNet (section 7) and draws its panels
with the House chat's EstatePanels (section 8), both wired 2026-12-05.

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

## 2. The hub's state: in EstateState, changed by EstateNet commands

Everything the hub remembers lives in the Net chat's `EstateState`
(`net.state`, Docs/EstateNet.md 3) under the prefix `hub/`, and the panels
under House's `panel/` (Docs/EstateHouse.md 9.4). `HubState`
(`scripts/estate/hub/hub_state.gd`) is the hub's view of it: it reads those
keys and turns each change into an EstateNet command. So the save, a late
joiner's welcome and every machine's copy are one thing.

| Key | Value |
|---|---|
| `hub/format` | 1 (a hub has been started or loaded) |
| `hub/visits` | times the team came into the hub |
| `hub/relic/<id>` | `"sealed"` or `"stabilised"` |
| `hub/wing/<id>` | `"dark"` or `"lit"` |
| `hub/fuse/<id>` | `"ok"` or `"blown"` |
| `hub/rot/<id>` | 0..1, rot grown at a window |
| `hub/decay/<wing>` | 0..1, the ghost's decay over a wing; only ever rises (absent: 0), 2026-12-08 |
| `hub/mission` | `{}`, or `{relic, since_seq}` while one runs |
| `hub/said/<key>` | how often a hint was said |
| `hub/beat/<id>` | a story beat that has run (the visit it ran on) |
| `hub/furniture/<id>` | `"broken"` (absent: intact): House's furniture (EstateRooms), 2026-12-06 |
| `panel/<id>` | `"intact"`, `"broken"` or `"boarded"` (EstatePanelState, Docs/EstateNet.md 8.2) |

**Panels: one command for the hub and every mission,** `panel_set [id,
state]` with the state word `"intact"`, `"broken"` or `"boarded"`, owned by
the Net chat's `EstatePanelState` (Docs/EstateNet.md 8.2; HubState holds
one, `hub_state.panel_state`). A window: glass, broken, boards. A rot panel:
`intact` while rot stands over its door, `broken` once burnt off (it starts
`broken`: the door clear). The hub's ops (the story file, the director) may
still say a bool, true breaks and false mends (boards for a window, intact
for anything else); `HubState.panel_word` turns it into the word before the
command. `HubState.panel(id)` reads the word back.

The hub's layout (which panels, fuses, wings and relics there are, and what
kind each panel is) is `content/estate/data/estate_hub.json`.

**Every change is an op**, acted as the EstateNet command `hub_<op>` (the
panel op as EstatePanelState's `panel_set`):

| Op | Args | Who asks | What it does |
|---|---|---|---|
| `panel_set` | id, broken | a story beat (break, rot over a door), player (board, burn rot) | a window broken / boarded, rot over a door or burnt off |
| `fuse_set` | id, state | a story beat (blow), player (fix) | lamps of that circuit off / on |
| `relic_set` | id, state | mission end | sealed -> stabilised, never back |
| `wing_set` | id, state | follows `relic_set` | dark -> lit (bars off, lamps on), never back |
| `rot_set` | id, amount | a story beat | how far rot has grown at a window |
| `decay_set` | wing, amount | a story beat | the wing's decay, only upward (the house cannot be restored); its lamps dimmer and colder |
| `rattle` | relic id | director, after a beat | a stabilised relic shakes (nothing is stored) |
| `mission_start` | relic id | a player at the relic | the whole team goes (section 5) |
| `mission_end` | relic id, won | host, when the mission says so | back to the hub |
| `visit` | — | host, on arriving | counts the visit; the beats due run (section 4) |
| `beat` | beat id | director | marks a story beat run, before its ops |
| `say` | key | host (hints) | the caretaker says a hint; counts it |

- **Host (and solo):** `HubState.commit(op, args)` checks the hub's rules
  (a window that stands cannot be mended, a sealed relic does not rattle,
  progress only goes forward), then `net.act`s the command. EstateNet
  numbers it, sends it to every client and runs its handler on every
  machine; the handlers are the only place the `hub/` keys are set.
- **Client:** `HubState.request(op, args)` is `net.ask("hub_ask", [op,
  args])`: the host judges it exactly like its own and acts the command,
  which comes back. A refused request never happens anywhere.
- `committed(seq, op, args)` fires on every machine after each hub command
  (and each `panel_set` of a hub panel), with EstateNet's `seq`: what the
  scene redraws from and the caretaker speaks from.
- **A new estate** is one command, `hub_load`, with the whole starting state
  (`start_new()`); a save loads the same way (section 3).

What the scene shows (a window's boards, a lamp off, the bars) is redrawn
from the state after each command, never set on its own. Cosmetic things
(bricks flying out of a broken window, the rattle's shake, the caretaker's
line on screen) follow from the command on every machine and are not sent.

## 3. The save

- `user://saves/estate/<slot>.json` (Docs/Content.md 10: `saves/` holds
  worlds, a folder each). One slot to start, `slot1`. Probes write to
  `user://dev/estate_hub_*` instead and never touch `saves/`.
- **Only the host saves**: the hub's keys (`hub/` and its panels'
  `panel/`), plus a `saved_at` time. It saves after a change (at most once a
  second), on `mission_start` and on `mission_end`. `MissionRun` does it
  (`save_path`, set by the hub scene), since it lives through every scene.
- **Loading** is `HubState.load_or_new(path)` on the host: one `hub_load`
  command with the saved keys, so a client already joined gets it too. A
  missing or broken file starts a new estate (everything sealed, every
  panel as the layout starts it, fuses ok, no beats run). A file from a
  newer `format` is not read and must not be saved over: the hub plays it in
  memory only. A layout grown since the save gets its new pieces in their
  starting state.
- What carries over between missions (Estate.md 8, open 1) goes in this
  file too when it is decided: the relics stabilised already do, as the
  campaign's progress. The unlocked towers stay in `profile/` (HauntRun 8.3).

## 4. Story beats: how the house gets worse

The house never gets worse by itself (user, 2026-12-04): no clock, no
dice, nothing while a mission is on. It changes only by **story beats** we
write, in `content/estate/data/estate_story.json` (every pack's, in order),
run by `HubDirector` (`scripts/estate/hub/hub_director.gd`, host only).

**In the story** (EstateStory.md 2.2, 6) the beats are the ghost's
**decay**, after each relic brought back: locks and hinges rust, dust
hangs in the air, wood greys, clocks run backwards, the couple's photos
fade, and the windows, fuses and rot below are how that reaches the
team's hands. It only ever gets worse: the house **cannot be restored**,
for now (user, 2026-12-08; EstateStory.md 9 has the parked restored end
state).

**The shipped beats** (2026-12-08), keyed by how many relics are back
(`relics_back`), not by era, because the eras' order is open:

| Beat | When | Does |
|---|---|---|
| `years_later` | first visit | decay: foyer 0.2, east 0.3 (the house the robbers find) |
| `decay_1` | 1 relic back, on arrival | decay: foyer 0.4, east 0.45; the husband: the dust is thicker, that's him |
| `decay_1_glass` | 1 relic back, 15 s in | the east window breaks (the relic rattles: its wing is lit) |
| `decay_1_fuse` | 1 relic back, 45 s in | the foyer fuse blows (rusted through) |
| `decay_2`, `decay_2_rot` | 2 back; 20 s in | decay 0.6 / 0.65; a foyer window breaks, rot grows from it over the east door |
| `decay_3`, `decay_3_dark` | 3 back; 30 s in | decay 0.8 / 0.85; another window, the east fuse |

With one relic built, only the first four can run. **Decay is drawn** today
only as the lamps of the wing's circuits: dimmer and drained toward a cold
grey-green (`EstateLamps.set_decay`; at 1, half the light). Rust, dust,
greying wood, backward clocks and fading photos need those props in the
house first (the House chat's level). Decay is silent (no line), so an
arrival beat's own line is what is heard.

```
{"id": "first_return",
 "when": {"visit": 2, "won": "brickwell"},   # every condition named must hold
 "after": 20,                                # optional: seconds into the visit
 "ops": [["panel_set", ["foyer_w1", true]], ["fuse_set", ["foyer", "blown"]]]}
```

- A beat runs **once**, when the team arrives (`visit`) and its `when`
  holds, or, with `after`, that many seconds into the visit (a window
  breaking while the team is standing there). The `beat` op marks it in the
  state first, so a save reloaded never runs it again.
- `when` today: `visit` (at least the n-th time in the hub), `won` (that
  relic is stabilised), `relics_back` (at least n relics stabilised, any of
  them; 2026-12-08). More conditions as the story needs them.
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
| **Decays a wing** | `decay_set(wing, amount)`: its lamps dimmer and colder | none: decay never goes back |
| *(later)* mirrors, clocks | — | the husband appears at them (section 9); later they replay the couple's past as hints |

**A relic rattles** when a beat leaves its wing in danger (a broken window,
or rot over 0.5) and it is stabilised: a warning to go and look. It costs
nothing if ignored. A sealed relic never rattles.

**A hint:** something broken and nothing fixed for 60 s, and the caretaker
says what (section 9). That is help, not a cost.

## 5. The relic: a mission for the whole team, and back

**In the story** (EstateStory.md 6): the ghost stole the relics, so the
**pedestals stand empty** from the start, and each pedestal's painting is
the door into its relic's era. A mission takes the relic **out** of the
moment it was first used and brings it back; "stabilised" in the state
means the relic is back on its pedestal. (Until the paintings exist, the
team uses the pedestal itself, as below.)

Interact at the relic -> the caretaker's briefing (a few lines, section 9)
-> hold the interact key 1.5 s to go (any player; it is a request, the
host decides).

`MissionRun` (`scripts/estate/hub/mission_run.gd`) does the trip. It lives
under the tree's root, not in a scene, and holds what must survive the
change of scene: the EstateNet (reparented under it), `HubState` and
`HubDirector`. The hub scene hands them over once (`adopt`) and takes them
from it when it is made again (`MissionRun.of(tree)`). Every machine runs one.

1. The host commits `mission_start(relic)` (and saves); the hub state says
   `mission = {relic, since_seq}`.
2. **Every machine**, on that command, makes the relic's mission scene (the
   layout's `relics[].scene`: `scenes/estate/mission_test.tscn` for the
   Brickwell House), **gives it the hub's own net before it enters the
   tree** (MissionScene and HauntRoomScene take an injected `net`; nothing
   in EstateNet had to change), and makes it the current scene; the hub
   scene goes. One connection throughout, so nobody rejoins.
3. The mission is a **flashback** (Estate.md 8) and runs it itself: its
   `EstateWallets` start fresh flashback pools and the lives pool, and put
   the scores into the relic's chest at the end. The hub does not.
4. **How a mission says it is won**, read without naming the mission's
   classes: its `director` reaching act WON (MissionScene's HauntDirector,
   `act_changed`), or, for the haunt room, its `room` emitting `cleared`.
   Only the host's MissionRun decides: after `RETURN_AFTER` (6 s, so the
   team sees it) it commits `mission_end(relic, true)`, then
   `relic_set(relic, stabilised)` and `wing_set(wing, lit)`.
5. **Every machine**, on `mission_end`, makes the hub scene again (drawn
   from the state); the host's director commits `visit`, which runs the
   story beats now due (section 4), and the caretaker says how the house
   fared.

A mission given up (`MissionRun.give_up()`; a menu choice later) is
`mission_end(relic, false)`: back to the hub, nothing stabilised, nothing
lost.

Known:

- The mission registers its own handlers on the shared net (EstatePlayers,
  EstateWallets, the mission's director, its EstatePanelState's
  `panel_set`). They stay registered after it is freed. The hub scene made
  again registers the hub's again (`HubState.listen()`, its own
  EstatePlayers); `net.handle` overwrites. The hub acts none of the
  mission's other commands.
- MissionScene's R (restart) is `reload_current_scene()`: from the hub it
  would reload the mission without the hub's net. For the Mission chat: R
  should ask MissionRun (or be off) when the scene was given a net.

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

## 7. On the Net chat's EstateNet (done)

Docs/EstateNet.md 8 is the API; the hub uses it like this:

1. **Commands:** every hub change is `net.act("hub_<op>", args)` from the
   host, its handler registered by `HubState` (`net.handle`) on every
   machine. Ordered and numbered by EstateNet; the hub keeps no log or
   numbering of its own.
2. **Requests:** a client's player at a window or the relic asks
   (`net.ask("hub_ask", [op, args])`); the host runs it through `commit`.
3. **State and late join:** the hub's keys are in `net.state`, so the
   welcome carries them; nothing extra.
4. **Across a change of scene:** the EstateNet is reparented under
   `MissionRun` (at the root) and handed to each scene before it is ready
   (section 5), so the link survives hub -> mission -> hub with no change
   to EstateNet. The team's size for the scaling table:
   `HubDirector.team_size()` (player ids, split screen counted).

The probe runs a host, a client and a late joiner on `EstateNet.loopback`.

## 8. On the House chat's level and panels (wired)

House's `EstatePanels` (scripts/estate/house/, Docs/EstateHouse.md 5 and
9.4) keeps **no state**: it lays each panel's bricks, throws them when
broken, lays boards, and says it "belongs to whoever commits the game's
state (HubState in the hub)". So in the hub:

- **The state is the hub's, the command the Net's:** `panel_set [id,
  state]` and its `panel/<id>` key are `EstatePanelState`'s (Docs/EstateNet.md
  8.2), held by `HubState`; the hub's rules (`HubState.legal`) are checked
  before it.
- **The look is House's:** `HubState.attach_panels(panels)` makes the
  panels' requests (break, board, a hit that breaks) go through
  `HubState.request` (the host judges), and `EstatePanelState` shows every
  committed `panel_set` on them (`show_state`) on every machine; a late
  joiner calls `show_panels()` after the welcome.

The probe checks the wiring (requests through the hub, glass that cannot be
boarded refused); House's own probes check the looks.

What House gave the hub (2026-12-06, EstateHouse.md 9.11), all used by
`HubScene`:

0. **Play mode:** `level.play = true` before it enters the tree; no
   terrain editor, no dev keys, its free camera never current; terrain,
   water and trees follow the node given to `level.set_view` (the player's
   camera). The player stands at `level.spawn_point()`.
1. **The hub's build** (`layouts/hub.json`, build `house/hub`, a stand-in made
   by `tools/make/estate_hub_build.gd` until the real one is built): the
   layout's panel ids, `panels.room(id)`, `level.panels_with(id)`, and named
   points `level.point(id)`: `relic_brickwell`, `fuse_foyer`, `fuse_east`,
   `spawn`.
2. **Lamps by circuit:** `level.set_circuit(circuit, on)`; circuit ids are
   the fuse ids. The state stays the hub's: a circuit is on when its fuse is
   ok and its wing lit or always lit (`HubState.circuit_on`).
3. **Bars:** a panel kind `bars` (`east_door_bars`) that no hit opens. The
   hub's rule (`HubState.panel_rule`, set as EstatePanelState's `check`, so
   a bare `panel_ask` is held to it too): bars only come off, and only when
   their wing is lit. `HubDirector.end_mission` takes a wing's bars off
   right after `wing_set lit`.
4. **Furniture state** (added 2026-12-06 by the House chat, taking over this
   doc's open item): the op `furniture_set [id, "intact" | "broken"]`, key
   `hub/furniture/<id>` (saved with the hub). House's `EstateRooms` asks it
   when a laid piece loses bricks (`level.set_furniture_commit`, wired in
   `HubScene._take`; the panels keep `attach_panels`'s own hook); every
   machine shows the committed state (`level.show_furniture`), and a new hub
   scene shows the broken pieces after a load or a welcome
   (`HubScene._show_furniture`). A broken piece is not laid again when its
   room streams back in. `estate_hub_scene_probe` 26/0 (a hit table broken
   through the hub, still broken in the next hub scene).

## 9. The caretaker

**The caretakers are the homeowners, the couple** (user, 2026-12-08); the
one who talks to the team is **the husband**, from the other side of the
portal (EstateStory.md 5.2):

- **The pocket watch** is his radio: the robbers picked it up in the
  intro, and he speaks through it anywhere (the house, the eras, the
  finale).
- **Grandfather clocks and mirrors** are where he can appear: near a new
  wing or a puzzle the nearest clock chimes and his figure stands by it to
  point at a locked door, a lever, a window to board. (Not built: no clocks
  or mirrors in the house yet.)
- He never fights. Text first, voice later. His name is undecided: the
  screen says "The Husband" until it is.

(Before the story it was a projection by the relic, "The Caretaker". The
class keeps its name: `HubCaretaker` is whoever the caretaker is.)

- **Lines** live in `content/estate/data/estate_caretaker.json`
  (`HubCaretaker`), keyed by what happened: `arrive_first`, `arrive`,
  `window_broke`, `window_boarded`, `fuse_blew`,
  `fuse_fixed`, `rot_grew`, `door_sealed`, `rot_burnt`, `relic_rattled`,
  `wing_lit`, `mission_won`, `mission_lost`, `hint_*`, `brief_<relic>`,
  and `beat_<id>` for a story beat that has its own line (`decay_set` speaks under `decay_grew`, which has no lines: decay is silent).
  Each key has a few lines. An event's line is picked by its op's `seq`, a
  hint's by how often it was said (`said`), so every machine shows the same
  line and the line itself is never sent.
- **When:** on the op that matches (every machine, from the op); a
  **hint** after 60 s with nothing fixed while something is broken (the
  host commits a `say` op with the hint key, so all see it); the **briefing**
  at the relic.
- **On screen:** a subtitle at the bottom, the speaker's name (`HubCaretaker.NAME`, "The Husband" until named) before the line, 4 s (longer
  lines longer); a new line replaces the old. No line during a mission.
- `say` is the one op that changes only `said`.

## 10. Order of work

Each step merged when it works, probes headless.

1. **The doc** (this). DONE 2026-12-04.
2. **State, save, scaling, caretaker lines, director. DONE 2026-12-04.**
   `HubState` (ops, save), `EstateScaling`, `HubCaretaker`, `HubDirector`
   in `scripts/estate/hub/`; `estate_hub.json`, `estate_scaling.json`,
   `estate_caretaker.json`, `estate_story.json` in `content/estate/data/`.
   Probe (50/0 then; 53/0 on EstateNet, step 5): `estate_hub_probe` (headless): every op legal / illegal,
   progress never undone, the save round trip, a host and a client by
   Callables ending with the same state, story beats once each (also after
   a reload) and nothing worse by time, the scaling table read and clamped,
   the caretaker the same on every machine.
3. **The hub scene. DONE 2026-12-06:** `scenes/estate/hub.tscn`
   (`HubScene`, scripts/estate/hub/hub_scene.gd). House's level in play
   mode with the hub's build, the player (FpsRig, PlayerKit, EstatePlayers),
   the panels attached, the lamps by circuit, the caretaker's line on the
   screen, and E at a thing: the relic's pedestal (the mission), a blown
   fuse box (mended), a broken window (planks). The first hub of a session
   makes the net, state and director and hands them to `MissionRun`; one
   made again takes them back, re-registers the hub's handlers
   (`HubState.listen`: a mission's EstatePanelState had taken `panel_set`
   over) and redraws. `--host` / `--join=` as the mission. Probe:
   `estate_hub_scene_probe` (headless, 24/0): boot and first visit, the
   level and panels drawn, lamps and a fuse mended by E, a window boarded
   by E, the bars refused while dark, E at the relic to the mission and
   back by giving up (panels drawn, the command the hub's), a win back with
   the wing lit, bars off, lamps on, the caretaker speaking, the save.
4. **The relic loop. DONE 2026-12-05** (section 5): `MissionRun`, with the
   real mission scene and the haunt room. Probe: `estate_hub_run_probe`
   (headless, 11/0): the net under the root, the mission handed the hub's
   net and starting its flashback, a win back after the pause with the
   relic stabilised and the wing lit, give up, the haunt room's fallback.
5. **Net and House.** Net DONE 2026-12-05: the hub's state in
   `net.state`, every change an EstateNet command, a client's through
   `hub_ask`. House's panels wired 2026-12-05 (`attach_panels`, section 8;
   the Net chat then moved the panel command into `EstatePanelState`,
   state words). `estate_hub_probe` 53/0 (host, client and late joiner on
   the loopback). House's play mode, hub build, lamps and bars used by
   the hub scene (step 3, section 8).

## 11. Open

1. What carries over between missions (Estate.md 8, open 1): the save has room
   for it; the hub only keeps the relics today.
2. One save slot or several (co-op: the host's estate is the one played).
3. ~~The story beats themselves~~: the decay beats (section 4), 2026-12-08.
4. Ghosts roaming the house (EstateStory.md 6.1): how they spawn, and
   whether they may break things (today only beats do).

## 12. The main menu (built 2026-12-08)

EstateStory.md 3 made real, as far as the house allows today.
`scenes/estate/menu.tscn` (`EstateMenu`, scripts/estate/hub/estate_menu.gd):

```
godot --path . res://scenes/estate/menu.tscn
godot --path . res://scenes/estate/menu.tscn -- --host[=port]
godot --path . res://scenes/estate/menu.tscn -- --join=address[:port]
godot --path . res://scenes/estate/menu.tscn -- --menu-shot [--look=abandoned]
```

- **The live estate behind the buttons:** the hub's own level (House's
  `EstateLevel`, layout `hub`, play mode) seen by a fixed camera from the
  grounds in front of the house: 15 m out from the relic's room on the
  spawn's side, the house right of the middle (the buttons are on the left),
  unless the hub build marks `menu_camera` and `menu_look` points (there is
  no front gate in the build yet). **Evening**: the grounds' sun low and
  warm, the sky dark (its direction kept: the terrain's shadows are baked
  for it). The grounds' water and trees move as in play. Pictures:
  `-- --menu-shot [--look=kept|abandoned]` (user://dev/estate_menu_*.png;
  not `--shot`, which is the grounds scene's own). On the placeholder hub
  build the two looks differ only through the doorway: this side has no
  windows yet.
- **Kept or abandoned**, drawn on that level as a look only (nothing in the
  hub's state changes): **kept** (no save): every lamp lit, windows whole,
  no decay, a lamp blinking off now and then; **abandoned** (a save): lamps
  dark, windows boarded, decay 1, now and then a lamp coming on, dim and
  cold. Not yet: overgrowth, the gate's padlock (props the house does not
  have). A restored house after the ending is parked (section 4).
- **Buttons**, as the story's table: no save: Start, Invite Players,
  Options, Quit; a save: Resume, New Game, Invite Players, Options, Quit;
  a friend who joined: Leave, Options, Quit (the host starts). New Game asks
  "Start over? This erases the estate." (`MenuModal`), then fades to black,
  shows the house kept, fades in and starts as Start. Options is the game's
  options overlay (`MenuManager.open_options_overlay`).
- **The session starts in the menu:** every machine makes its EstateNet,
  HubState and HubDirector when the menu opens and hands them to MissionRun
  (section 5), so a friend can join before Start and every handler is there
  before the host's first command. The host loads its save at once (a friend
  who joins is welcomed with it). **Start** and **New Game**
  start the estate new (`start_new`, saved at once over the old one);
  **Resume** plays the loaded one. Then `MissionRun.enter(where)`: the host
  acts `estate_enter`, and every machine changes scene together. Start and
  New Game go to the **story scenes** in order (`MissionRun.STORY`: the
  prologue, then the robbers; EstateStory.md 4.1, 5.3); Resume goes on with
  the first one the save has not finished (its beat not marked), or to the
  hub scene (the same `_go_hub` as a mission's end, the host's director
  counting the visit). A save with a visit is past them all. A story
  scene's end (`MissionRun.story_done(id)`) marks the beat of its id and
  sends the team to the next one, or the hub. The state keeps
  `estate/in_game` and `estate/in_story`, so a friend joining later is sent
  straight into the hub, the story scene, or the mission running
  (`MissionRun.catch_up`).
- **The house shown** is the host's command `estate_menu_look` (state
  `estate/menu_look`), so a friend sees the host's house, not their own.
- **Invite Players** is LAN / IP for now (Estate.md 8.5): "Open my game to
  friends" hosts on the default port and shows this machine's addresses; an
  address field joins one. The team list shows the host and every friend
  (up to 4). Steam invites later.
- The story scenes and the hub are made fresh behind a "Loading..." screen
  (the story wants the exterior to keep moving while the interior loads:
  that needs the level made in parts, later).
- `hub.tscn` on its own still works as before (its own net, `--host` /
  `--join`), for testing.

Probe: `estate_menu_probe` (headless, 22/0): the session in MissionRun; the
kept house and its buttons with no save; Start into the prologue (the save
written, no visit yet), the prologue's end into the robbers; Resume of that
save into the robbers, their end into the hub (both beats marked, the first
visit counted); the abandoned house and its buttons with a save, loaded
in the menu; Resume going on from it; New Game starting over; a friend in
the lobby on the team list, seeing the host's house, reached by Start; a
friend joining after Start told the team is in the game.
