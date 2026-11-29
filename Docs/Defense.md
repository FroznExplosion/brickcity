# Defense — tower defense on a baseplate

`scenes/defense.tscn`, host `scripts/defense/`. Decided 2026-11-28: the tower
defense from BoomerBorder comes into this project (not a new one), first as a
scene of its own.

```
godot --path . res://scenes/defense.tscn
godot --headless --path . --fixed-fps 60 res://scenes/defense.tscn -- --gate
godot --headless --path . --script res://tools/probes/td_probe.gd
```

## 1. What came across

`scripts/td/` is BoomerBorder's tower-defense module, copied whole. Its own
README (`scripts/td/README.md`) is the reference for every class. It names no
type of this game: only `LaneGraph`, which (with `FlowGrid` and `SwarmCore`) was
already in the brick extension, identical to BoomerBorder's.

Changed on the way in:

| What | Why |
|---|---|
| `WaveDirector` → `TDWaveDirector` (file `td_wave_director.gd`) | `scripts/ai/wave_director.gd` is the arena's `WaveDirector` |
| default level path `user://library/defense/<slug>/level.json` | what a player authors goes in their library (Docs/Content.md); `defense` is now a pack folder |
| wave menu config `user://workshop/wave_config.json`, lane author `user://library/defense/` | never the top of `user://` |

`tools/probes/td_probe.gd` runs BoomerBorder's four headless test sets
(`tools/probes/td_checks/`): lane graph, lane walker, defense layer, open layer
-- 611 checks, files in `user://dev/`. `--only=<name>` runs one.

## 2. The scene

A 150 m green baseplate, three gates (north, east, west) and a core. North and
east meet at a crossing before the core; west comes round alone. Final legs are
long on purpose: a broken wall must leave time to build again.

| Piece | Made of |
|---|---|
| Player | `FpsRig.make_player` + `PlayerKit` -- the planet's and mine world's rig: pawn, gun, arsenal, HUD |
| Enemy | `DefenseEnemy`: a `Pawn` (team 2, with a `HealthPool`) in `MobLooks.zombie()`, walked by the module's `LaneAgent` in advisory mode (`drive_body = false`): the agent says where, the Pawn walks. Kinds `walker`, `runner`, `brute` (`DefenseEnemy.KINDS`) |
| Wall | `TDBlocker`, 8x2 studs, 3 bricks high, must stand on a lane, turned on placing |
| Stud Blaster | `TDTurret`, fast and light, 11 m |
| Brick Cannon | `TDTurret`, slow, 15 m, splash (half damage round the target) |
| Core | `TDObjective`, 3000 health |

Towers and the core have a `FIXTURE` box: the player stands against them and
shoots into them; enemies stop before them anyway (`stop_gap`).

**Seams used** (module README, "five seams"): the wave director's `factory`
builds a `DefenseEnemy` body; `configure` hands it its `LaneAgent`; a turret's
`damage_sink` is `HealthPool.apply_impact` on the pawn -- the same pool the
player's gun hits; `TDField.time_source` is `EntityTime.delta_for`.

**Economy**: one purse, bricks. 260 to start, a bounty per kill (8 / 10 / 35),
40 + 15 x round for a round held, 65% back for scrapping, 40% salvage when a
tower is broken, 120 when the wave breaks through (the module's comeback rules).

**Rounds**: six, built in `DefenseScene._rounds()`: walkers north; north and
east; runners west; the first brutes; all three gates; the horde. 30 s to build
before the first, 18 s after; Enter sends the wave early.

**Keys**: B build (again: next item, then off) · LMB place (a wall: again to set
its facing) · RMB scrap · U upgrade the tower looked at · Enter send the wave ·
R restart after a loss or a win. While building, the gun does not fire.

## 3. The gate (`-- --gate`)

Round 1 down the north lane at a wall built across it: zombies come out and stop
at the wall and hit it. Two blasters go up behind the wall: they fire, kill,
kills pay, the round ends. The bricks (section 6): the builds are the shipped
files, laid and solid; half a wall's health takes bricks out; a blaster with its
top course gone is destroyed; one beaten down falls in pieces and leaves the
field. Then the player's own gun kills a zombie. 24 checks. Headless works.

## 4. Next

In rough order; nothing here is started.

1. **Towers are brick builds that break** -- built, section 6.
2. **The wave editor in the scene** (`WaveConfigMenu`, `LaneAuthor`): author
   lanes and rounds in game, saved as `user://library/defense/<slug>/level.json`;
   ship levels as `content/base/defense/<slug>/level.json`.
3. **Open ground** (`TDFunnel`, `TDRouteNet`): the player's walls shape the path
   instead of authored lanes.
4. **The horde** (`TDHordeBridge` + `SwarmCore` ST_LANE): hundreds per wave.
5. **Mine world nights**: the same module on terrain, walls as placed bricks.
6. **Co-op**: the module is local and immediate like the weapons were
   (Docs/Reference/boomer-border.md 0): build and damage become host requests.

Not yet looked at in a window (2026-11-28: the machine was held back by heat and
another chat's windowed gate).

## 6. Brick towers

Walls, towers and the core are real bricks: builds in the content pack, laid
into the scene's own `BrickWorld`, that lose bricks where they are hit and fall
the way any brick structure does (stress, then whatever no longer reaches the
ground leaves as a rigid piece).

**Where the builds are.** `content/base/builds/defense/<id>.json` (`wall`,
`blaster`, `cannon`, `core`), ordinary `BuildRecipe` buildings, so the building
workshop opens and edits them. Read in this order: the player's own
(`user://library/builds/defense/<id>.json`), a content pack's (a mod over the
game, `ContentPacks.resolve`), else `DefenseBuilds`' recipe in code.
`tools/make/make_defense_builds.gd` writes the shipped ones. A build's origin is
the middle of its footprint on the ground.

**`DefenseBricks`** (one per scene): the `BrickWorld`, its palette, the brick
material, every laid build and every falling piece. Per physics tick it runs one
collapse step for each build that was hit (`solve_stress`,
`find_detached_groups`, at most a few pieces split off a tick), keeps pieces'
chunks in step with their bodies, freezes settled ones and clears rubble after
`RUBBLE_SECONDS` (a cap on how many pieces stand at once, oldest first).

**`DefenseBuild`** (a child of the TD blocker / turret / objective): the bricks
of one build, and the module's health delegate -- it has `apply_impact`,
`is_dead`, `total_current` and `died`, so `TDDamageable` hands it every swing.
Health stays a number (the module's threat forecast and the HUD read it), and
the bricks follow the number: as health falls, bricks are knocked out until the
standing share matches it, each knock at the attacker's chest height on the side
it stands. A build dies when its health is gone, when fewer than `dead_share`
of its bricks stand, or (a turret) when its top course is gone -- the gun has
nothing to stand on. Dead, its bottom course is cut and the rest comes down as
pieces. An upgrade raises its health, not its bricks.

**The turret's gun is not bricks.** A head that turns cannot be part of a
static chunk; it stays the block-out head (`DefenseLooks`) on top of the brick
column, and falls with the column's top course.

**Placing.** The preview while placing is still the block-out (cheap, see-through).
Bricks are laid when the build is bought.

**Not yet**: the player's shots do not break their own towers (on purpose);
rubble does not block the lane for pathing (zombies walk round or over it as
pawns do); a build cannot be repaired (TDRepair skips a delegate).

### State (2026-11-29, later)

Built and merged: `DefenseBricks`, `DefenseBuild`, `DefenseBuilds`, the four
shipped builds, `tools/make/make_defense_builds.gd`; a fallen turret's gun
comes off whole and tumbles. Gate 26/26 (headless and windowed), td_probe 611.

Tuning since the first cut: bricks KNOCKED OUT follow health (those that fall
after a knock do not count), and a build dies under `dead_share` 0.25 of its
bricks. Measured: half a wall's health leaves 70% of its bricks (was 20%).

Seen in a window (`-- --gate --shot`, pictures in `user://dev/defense_*.png`):
bricks lay where they should, gun heads sit on their columns, a fallen blaster
lies in pieces with its gun beside it.

Open:

1. **Colours: matched, not yet seen.** Bricks draw their filament colour
   straight into ALBEDO (brick.gdshader, every scene alike), so they read lighter
   than a StandardMaterial3D of the same number, which is taken as sRGB. The
   block-outs (previews, gun heads, gates, scenery, the baseplate) now use the
   filament numbers through `DefenseLooks.as_brick` (`linear_to_srgb`), and the
   zombies' MobLooks copies go through `match_bricks`, so they draw as bricks
   do. Merged without a look in a window (2026-11-29: machine held back, another
   chat's windowed gate running); `-- --gate --shot` shows it.
2. Play a full night and tune the numbers (health, prices, rounds).
