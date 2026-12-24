# Estate — co-op ghost containment in a brick house

Planning note, started 2026-12-04. Built: stage 0 (the folders, the
boundary probe, the pack) and what Docs/HauntRun.md section 11 built (the
first haunted room). Section 9 says which chat works where.

A secret order keeps the ghost realm sealed with relics; the estate's
basement portal is its last door, and the caretakers are the homeowners,
**the couple** (the husband and the wife; names undecided). A ghost breaks
in, goes through the portal and steals the relics, hiding each in its own
era; **all four** in the house that night (the couple and two friends) are
pulled into the portal after him. Years later a crew of robbers breaks in,
is trapped on the grounds by the wards, and becomes the players. The
husband guides them from the other side: through his **pocket watch**
anywhere, and as a figure at the house's grandfather clocks and mirrors.
**1 to 4 players, co-op from the start, no AI teammates.** The estate is a
hub that falls apart between missions; each relic is a mission, a memory of
how that relic was first contained, in its own era (past or future), and
the relic is **taken out** of that moment: the pedestals stand empty at the
start. Every relic brought back lights a wing; all of them open the way to
the ghost realm for the finale.

**The story** (2026-12-07, decisions 2026-12-08): Docs/EstateStory.md --
the menu, the prologue as the couple and their friends, the robbers, the
ghost, the ending, the epilogue. Where this doc and it differ, it wins.

This scene lives inside Printed Brick City, uses its systems, and is kept
apart so that it could move to its own project later (section 2).

## 1. How it relates to Docs/HauntRun.md

HauntRun is the **mission**: approach, entry, explore (find three Seal
pieces), the holdout when the Seal is put together, the descent, the final
defense. Estate adds what is around it: the hub, co-op, eras, tools, the
campaign. HauntRun stays the mission's design doc.

What this changes in HauntRun's decisions (sections 7 and 9):

| HauntRun | Estate |
|---|---|
| Solo first, AI teammates and co-op later (7.2) | **Co-op 1-4 from the start, no AI teammates.** Solo is a host with no clients. |
| Nothing carries over except unlocked towers (9.1) | Towers still the only thing a flashback gives besides gold, which is a score there and paid out in the house (section 8). |
| 3 rounds, a boss mission adds round 4 (9.5) | Same shape: four waves, a new lane each round, the boss in the last. |
| The house: rooms from modules, bricks throughout | **Static shell; only furniture, items and marked wall panels break** (section 3). |

## 2. Kept apart: folders and the one-way rule

```
scenes/estate/            the hub, the mission scenes, test rooms
scripts/estate/           hub, director, events, caretaker, net, tools
scripts/estate/mission/   the haunted-room code (moved from scripts/haunt/, incl. WornBuild)
content/estate/           a content pack: furniture, props, towers, eras, rooms
tools/probes/estate_*     its probes
Docs/Estate.md            this
```

- **Estate code may use the project's systems; nothing outside it may use
  estate code.**
- `content/estate/` is a DLC-shaped pack (`pack.json`, `builds/`, `items/`,
  `rooms/`, `data/` ...). `ContentPacks` reads it with no new code, so its
  builds show up in the workshop for editing. A shipped pack is always on, so
  its builds and items are listed in the other modes' catalogues too: give
  estate items their own tags so the city's furnishing never picks them.
- **The boundary probe** (`estate_boundary_probe.gd`) reads every script under
  `scripts/estate/` and fails on any `class_name` of the project's that is not
  on the allowed list below. Adding a dependency is then a decision (add it
  to the list here and in the probe), never an accident. The list is also
  what a move to another project has to take along.

### 2.1 The allowed list (first version)

From what the haunt, ghost and tower-defense scripts use today:

| Group | Classes | To take it elsewhere |
|---|---|---|
| Ghosts, lanes, towers | `BaseGhost`, `GhostBehavior`, `SpecialBehavior`, `VacuumBeam`, `AnchorTrap`, `PossessablePropData`, `GhostPropPool`, `LaneAgent`, `LaneAuthor`, `LaneView`, `SpawnEntry`, `SpawnGroup`, `WaveSpec`, `GhostProjectile` (a possessed tower's bolts, HauntRun.md 13.10), `TD*` | Self-contained already (they came from BoomerBorder as modules). |
| Defense glue | `DefenseBricks`, `DefenseBuild`, `DefenseGhosts`, `DefenseLooks`, `TowerRecipe` | Small; some may be copied into estate instead. |
| Combat | `DamagePacket`, `DamageSystem`, `Element`, `Elements`, `HealthPool`, `EffectivenessMatrix`, `StatusManager`, `EffectDispatch`, `EntityTime` | Small. |
| Player | `FpsRig`, `PlayerKit`, `Pawn`, `PlayerController`, `PlayerCamera`, `PlayerView`, `GunController` | Medium: pulls in the guns and loot. |
| Bricks | `BuildRecipe`, `BrickIsland`, `BodySeparator`, `BuildDoors`, `BrickWorld` | **Needs the brick GDExtension (DLL)**: another project builds it too. |
| House shell | `BrickNear`, `PieceMeshes` (stud meshes and materials, the bevelled box), `MeshMerge` (C++), `BrickMaterials` (the glass pass); the builder: `BrickBench` (the workshop's bench, by its hooks), `StructureSpaces` (the rooms tool's finder, for rooms); the level: `BrickTerrain` and the heightfield scene (`scenes/heightfield_test.tscn`, by path: terrain, water, trees, the terrain editor) | Small, but `BrickNear` is the city's near tier: copy what is used if moving. Docs/EstateHouse.md. |
| Net | `WorldAuthority`, `DamageLog` | Small; section 4. |
| Core | `Layers`, `ContentPacks`, `UserPaths`, `AIServices` | Small. |
| Menu kit (2026-12-08, the main menu) | `MenuTheme`, `MenuModal`, and the `MenuManager` autoload (the options overlay) | The `menu/` folder is written to be ported whole (menu/docs). |

`WornBuild` stays in estate (`scripts/estate/mission/`): it reads
`HauntFurniture`, so in `scripts/ghosts/` it would have been the project using
estate. The ghosts mention it only in comments.

## 3. The house: static shell, breakable parts

The house is **not** a brick structure that can collapse. That keeps it cheap
to draw, needs no stress solve, and makes co-op simple (nothing structural to
agree on).

- **Shell:** rooms built in the workshop (room modules, as today), then baked
  into static meshes with static collision at load. Walls, floors, stairs,
  roof: drawn as bricks, never break.
- **Breakable:**
  - **Furniture and items:** real brick builds (`HauntFurniture`,
    `WornBuild`): possessed or not, they break into bricks.
  - **Panels:** marked spots in a wall, each a small brick chunk sitting in a
    gap left in the shell. A panel is a marker in the room build (like the
    door and stair markers of the room modules) with a kind:

| Panel kind | Breaks by | Comes back by |
|---|---|---|
| window | hub events (dark energy), ghosts | boarding: carried planks laid into it |
| weak wall | kinetic damage (a shortcut) | a rebuild in build mode, from bricks |
| rebuild gap (broken stair, bridge) | starts broken | a rebuild from the mission's bricks |
| rot | starts sealed or grows over a door | burnt back by the beam |
| tool lock | only its tool (torch, freeze, tether) | stays open |

A panel is either intact or broken, and that is what the host decides and
sends (section 4). How its bricks fly is each machine's own.

## 4. Co-op from the start

The project already has the seam for this: `WorldAuthority`
(`scripts/city/world_authority.gd`) and Docs/Multiplayer.md. The rule:
**the host decides, commands are reliable and ordered, physics is cosmetic.**
Single player is a host with no clients, so there is one code path.

| What | Who decides | Stream |
|---|---|---|
| Panel broken / laid, furniture broken, room dormant / awake / cleared, Seal pieces, towers built / sold / upgraded, purses, checkpoints, wave and act changes | host | reliable, ordered commands (`DamageLog` entries) |
| Ghosts (AI, possession, positions) | host runs the AI | unreliable snapshots ~20 Hz, clients interpolate |
| Players' movement | each player's own machine (co-op, no anti-cheat) | unreliable, ~30 Hz |
| A player's hits | the shooter's machine says what it hit; the host applies it | reliable request -> host command |
| Bricks flying off a broken thing | each machine | not sent; rubble is decoration |
| Lights, music, tells | from the commands, on each machine | nothing extra |

- **Transport:** Godot's `ENetMultiplayerPeer`, join by address (LAN / IP)
  first. A Steam lobby later, behind the same `EstateNet` interface.
- **One state format** for the hub save, mission checkpoints and late join:
  `EstateState` (plain dictionaries the host owns). A joining player gets the
  current state, then the commands after it.
- **Testing:** like `loopback_probe.gd`: host and clients in one headless
  process wired by Callables, so every probe is a co-op probe. Two real
  windows only for a final check (and one window per run: the heat rules).
- **Scaling:** one table, `EstateScaling` (in `content/estate/data/`), by
  player count: ghost counts, wave size, tower caps per player, purse
  income.

## 5. The hub

- The estate: wings, each sealed until its relic's mission is done; a central
  workshop (loadout, upgrades); the ritual chamber at the bottom.
- **Hub events** (`HubDirector`, host only; Docs/EstateHub.md 4): windows
  break (panels; planks are free, every player has them), rot grows over
  shortcut doors (panels), fuses blow and lamps go out, stabilised relics
  rattle when their wing is in danger, mirrors and clocks replay the
  caretakers' past (hints). **Only by story beats, never by time, and
  progress is never undone** (user, 2026-12-04). The beats are the ghost's
  **decay** after each mission (rust, dust, backward clocks, the couple's
  photos fading; EstateStory.md 2.2). The house **cannot be restored**, for
  now (user, 2026-12-08).
- **Ghosts roam the house** (user, 2026-12-08), Luigi's Mansion-style: they
  appear at times while the team is in a room. Spawning not decided yet
  (EstateStory.md 6.1).
- **The caretaker -- the husband:** talks through the pocket watch (lines on
  events: a window breaks, "don't let the house fall apart"; hints; the
  mission briefings) and appears as a figure at a grandfather clock or a
  mirror near what he points at. Text and barks first, voice later.
- **Relics:** interact -> the mission for that relic (its era) loads for the
  whole team; finishing it returns to the hub, lights the wing, opens the
  chained chest.
- **Tool gating:** each wing gives a beam attachment (cutting torch, freezing
  nozzle, gravity tether) that opens tool locks in earlier wings.

## 6. The mission additions (on top of HauntRun)

- **Eras:** each relic's era is a set of props (possessable builds), a
  palette, ghost kinds and room modules, in `content/estate/eras/<era>/`.
- **Tug-of-war capture:** a special (guardian) spirit holding a Seal piece
  is not burnt but pulled in: beam against its pull, with several players'
  beams adding up.
- **Persistent resources:** health, ammo, charge and bricks carry through all
  six acts, as HauntRun section 1 says.

## 7. Order of work

Each stage is merged when it works.

0. **Folders and the boundary. DONE 2026-12-04.** `scripts/haunt/` ->
   `scripts/estate/mission/` (with `WornBuild`), `scenes/haunt_room.tscn` ->
   `scenes/estate/haunt_room.tscn`; `content/estate/pack.json`;
   `tools/probes/estate_boundary_probe.gd` 5/0; haunt gate 20/0 (as before
   the move); `content_packs_probe` 46/0.
1. **Net skeleton. DONE 2026-12-04** (Docs/EstateNet.md). `EstateNet`
   (host / join on ENet / loopback), `EstateState`, players per peer
   (`EstatePlayers`), movement synced and interpolated (`EstateTrack`).
2. **Ghosts and rooms over the net. DONE 2026-12-04.** Room states, tells,
   breaks and purses as host commands, ghost snapshots, a client's hits as
   requests; `estate_net_probe` (host + 1-3 clients, 39 checks) and a
   two-process ENet check (`--net-check`).
3. **Static shell and panels.** Bake a room build into static mesh +
   collision; panel markers; window break and board; weak wall break and
   rebuild; all as commands.
4. **The hub, small.** A foyer, one wing door, one relic; `EstateState` save;
   the relic loads the haunt room as a mission and comes back.
5. **The caretaker and the first hub events** (windows, fuses).
6. **The mission director** (HauntDirector's three modes, the six acts),
   the Seal, checkpoints and the shared lives pool. **Built 2026-12-04 in
   placeholder box rooms** (Docs/HauntRun.md 12): every change through
   `HauntDirector.apply`; `estate_mission_probe` 37/0, the mission gate 32/0.
7. **The stand moved in:** lanes per round, four waves, the boss. **Built
   2026-12-04** (`HauntStand`, HauntRun.md 12.4); possessable furniture builds
   in `content/estate/builds/furniture/` (`estate_mission_furniture_probe` 42/0).
8. **Later:** tug-of-war, tools and tool locks, rot, eras, the economy,
   scaling tuned with real players.

## 8. Decided (user, 2026-12-04)

1. **Towers:** unlocked through the story, kept for good, usable in any
   mission after they unlock (the loadout picks from them). That is the only
   thing that carries over from a flashback, besides the gold below.
2. **Gold (currency), each player their own:** spent only in the house.
   Earned in the house, and in flashbacks, where it cannot be spent: there it
   is a score. At the end of a flashback it is put in the chained chest
   beside the relic that started it; each player takes theirs out of the
   chest back in the house.
3. **Bricks and plasma, each player their own, and two separate pools:**
   - **Flashback** bricks and plasma: start fresh in each flashback, carry
     through its six acts, and are gone at its end.
   - **House** bricks and plasma: kept through the whole story. Nothing from
     a flashback is ever added to them.
4. **Lives:** one shared pool (HauntRun 8.2). A downed player comes back by
   a teammate's act that works like a revive but fits the game; two ideas:
   **rebuild** them (they fell apart into bricks) or **clean the slime off**
   them. To choose later; the code calls it a revive.
5. **Multiplayer:** LAN / IP first, Steam soon after. **Split screen** later,
   but set up for it now: a peer can hold more than one local player (input
   device, camera, HUD per player), and nothing assumes one player per
   machine.
6. **The name:** Estate, for now.

Still open: upgrades and blueprints (whether gold buys permanent upgrades,
and whether blueprints exist).

## 9. Chats working at once (2026-12-04)

Each chat has its own worktree, branch and doc, and owns its folders. Shared
files are changed in small, separate commits and merged soon: this doc
(each chat edits only its own row in the table below and its own sections),
the boundary probe's ALLOWED list with 2.1 (add a line, merge the same day),
and HauntRun.md (the mission chat's).

| Chat | Stages | Owns | Its doc |
|---|---|---|---|
| **Net** | 1, 2 | `scripts/estate/net/`, `tools/probes/estate_net_*`; during stage 2 also `haunt_room.gd` and `haunt_room_scene.gd` (the conversion to commands) | Docs/EstateNet.md |
| **House** | 3 (and the building of the house) | `scripts/estate/house/`, `scenes/estate/estate_builder.tscn` (if made), `content/estate/layouts/` and `builds/house/`, `tools/probes/estate_house_*`; small hooks in `BrickBench` (Build mode's area: keep them small) | Docs/EstateHouse.md |
| **Mission** | 6, 7 | new files in `scripts/estate/mission/` (director, Seal, checkpoints, lives, stand), `content/estate/builds/furniture/` and `builds/defense/`, `tools/probes/estate_mission_*` | Docs/HauntRun.md |
| **Capture** | 8 (tug-of-war, tools) | `scripts/estate/capture/`, `tools/probes/estate_capture_*`; may extend `VacuumBeam` (scripts/ghosts/) by hooks, not edits of its behaviour. Built 2026-12-04: the tug-of-war, the four beam modes, tool locks (placeholder), `estate_capture_probe` 32/0 | Docs/EstateCapture.md |
| **Hub** (start after Net stage 1 and House's panels) | 4, 5 | `scripts/estate/hub/`, `scenes/estate/estate_hub.tscn`, `tools/probes/estate_hub_*` | Docs/EstateHub.md |

Rules between them:

- **Every change of game state goes through one function the host runs**
  (`seal_piece_found(id)`, `panel_set(id, broken)`, `room_set(id, state)`),
  never set from several places, so the Net chat can turn each into a
  command without hunting. New code is written this way from the first line.
- **Solo stays a host with no clients:** no system checks "am I online".
- Until the House chat's shell lands, other chats test in placeholder rooms
  (boxes, as `haunt_room_scene.gd` does).
- Every estate probe headless where it can be (the heat rules); a windowed
  check one at a time.

