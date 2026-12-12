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

`scripts/td/` is BoomerBorder's tower-defense module, copied whole, and
`scripts/ghosts/` its possessed-prop ghost system (section 7). The td module's own
README (`scripts/td/README.md`) is the reference for every class. It names no
type of this game: only `LaneGraph`, which (with `FlowGrid` and `SwarmCore`) was
already in the brick extension, identical to BoomerBorder's.

Changed on the way in:

| What | Why |
|---|---|
| `WaveDirector` → `TDWaveDirector` (file `td_wave_director.gd`) | `scripts/ai/wave_director.gd` is the arena's `WaveDirector` |
| default level path `user://library/defense/<slug>/level.json` | what a player authors goes in their library (Docs/Content.md); `defense` is now a pack folder |
| wave menu config `user://workshop/wave_config.json`, lane author `user://library/defense/` | never the top of `user://` |

`tools/probes/td_probe.gd` runs BoomerBorder's five headless test sets
(`tools/probes/td_checks/`): lane graph, lane walker, defense layer, open layer,
ghosts -- files in `user://dev/`. `--only=<name>` runs one.

## 2. The scene

A 150 m green baseplate, three gates (north, east, west) and a core. North and
east meet at a crossing before the core; west comes round alone. Final legs are
long on purpose: a broken wall must leave time to build again.

| Piece | Made of |
|---|---|
| Player | `FpsRig.make_player` + `PlayerKit` -- the planet's and mine world's rig: pawn, gun, arsenal, HUD -- and a plasma beam held on F (section 7) |
| Enemy | a ghost possessing a brick, or a free spirit (section 7, `DefenseGhosts`) |
| Brick Wall | kinetic, bricks. `TDBlocker`, 8x2 studs, 4 bricks high, must stand on a lane, turned on placing. Holds possessed bricks; spirits walk through |
| Stud Blaster | kinetic, bricks. `TDTurret`, fast and light, 11 m. Breaks bricks, never shoots a spirit |
| Brick Cannon | kinetic, bricks. `TDTurret`, slow, 15 m, splash (half damage round the target) |
| Plasma Ward | plasma. `TDBlocker`, brick posts and a plasma screen, must stand on a lane. Holds spirits; possessed bricks roll through |
| Plasma Trapper | plasma. `TDBlocker` with a `VacuumBeam` and an `AnchorTrap`: burns spirits, chips possessed bricks slowly (plasma, a quarter of kinetic), boxes what it wears down. Stands in a spirit's way only |
| Core | `TDObjective`, 3000 health |

Towers and the core have a `FIXTURE` box: the player stands against them and
shoots into them; enemies stop before them anyway (`stop_gap`).

**Seams used** (module README, "five seams"): the wave director's `factory`
builds a ghost (`DefenseGhosts.make`); `configure` hands it its `LaneAgent`
(`DefenseGhosts.configure`); a turret's `damage_sink` is a kinetic hit through
the game's `DamageSystem` (`DefenseGhosts.kinetic`) -- the same path the
player's gun takes; `TDField.time_source` is `EntityTime.delta_for`.

**Economy**: two purses (section 7). Bricks: 260 to start, a broken brick pays
6 / 10 / 18 by its weight, 40 + 15 x round for a round held, 120 when the wave
breaks through. Plasma: 150 to start, 12 for a spirit burnt out, 30 for one
boxed. Any tower: 65% back for scrapping, 40% salvage when it is broken, in the
purse it was bought with.

**Rounds**: six, built in `DefenseScene._rounds()`: possessed bricks north;
north and east with throwers; free spirits round the west; exploders and the
first specials; all three gates; the haunting. 30 s to build before the first,
18 s after; Enter sends the wave early.

**Keys**: B build -- kinetic; again: plasma; again: off · mouse wheel the next
tower in the section · LMB place (a wall or ward: again to set its facing) ·
RMB scrap · U upgrade the tower looked at · F (held) the plasma beam · Enter
send the wave · R restart after a loss or a win. While building or beaming, the
gun does not fire (and while building the wheel does not swap guns).

## 3. The gate (`-- --gate`)

The build sections first: B opens kinetic, the wheel steps wall, blaster,
cannon and round to the wall, B opens plasma (ward, trapper), B closes (real
input events through the handlers). Then round 1 down the north lane at a brick
wall built across it, with a plasma ward and a trapper on the last leg: ghosts
come out in bricks, stop at the wall and hit it; two blasters behind it break
the bricks, which pays bricks; the spirits walk through the brick wall, and the
trapper burns or boxes them, which pays plasma; the round ends with the wall
standing. The bricks (section 6): the six builds are the shipped files, laid and
solid; half a fresh wall's health takes bricks out and it stands; a blaster with
its top course gone is destroyed; one beaten down falls in pieces and leaves the
field. Last, the player's own gun breaks a ghost's brick and cannot hurt the
spirit; the player's plasma beam burns that spirit, wears a special down
without killing it, burns plasma while on and stays off with none. 44 checks.
Headless works.

## 4. Next

In rough order; nothing here is started.

1. **Towers are brick builds that break** -- built, section 6.
2. **The player's plasma** -- the beam is built (section 7). Left: a thrown
   `AnchorTrap` (BoomerBorder's, on G there; G is a grenade here), and whether
   the beam should cost plasma or overheat.
3. **The wave editor in the scene** (`WaveConfigMenu`, `LaneAuthor`): author
   lanes and rounds in game, saved as `user://library/defense/<slug>/level.json`;
   ship levels as `content/base/defense/<slug>/level.json`.
4. **Open ground** (`TDFunnel`, `TDRouteNet`): the player's walls shape the path
   instead of authored lanes.
5. **The horde** (`TDHordeBridge` + `SwarmCore` ST_LANE): hundreds per wave;
   BoomerBorder's outbreak waves are spirits as swarm rows.
6. **Mine world nights**: the same module on terrain, walls as placed bricks.
7. **Co-op**: the module is local and immediate like the weapons were
   (Docs/Reference/boomer-border.md 0): build and damage become host requests.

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

## 7. Ghosts, bricks and plasma

Decided 2026-11-29: the enemies are BoomerBorder's ghosts (`scripts/ghosts/`,
copied whole), the things they possess are bricks for now, and there are two
kinds of tower paid from two purses.

**A ghost in a brick.** `BaseGhost` is one body with two health layers: the
brick it wears (`object`) and the ghost itself (`ectoplasm`). Kinetic damage --
the blaster, the cannon, the player's gun -- lands on the brick and breaks it;
it never hurts the spirit. Plasma (the trapper's `VacuumBeam`, the `energy`
element) chips the brick at a quarter of kinetic's rate and burns the spirit
only once the brick is broken (Docs/HauntRun.md 8.1, 2026-12-01; it used to
reach the spirit through the brick).
A broken brick lets the spirit out, still walking the lane. A free `spirit`
(a wave kind) comes in wearing nothing. Specials (a group's `elite_chance`)
cannot be burnt out, only boxed by a trapper's `AnchorTrap`.

**Two purses.** A broken brick pays BRICKS (scrap): the kinetic half pays for
the kinetic half. A spirit put down pays PLASMA, more when boxed: the plasma
half pays for itself, but only if spirits are being dealt with at all.

**Two kinds of tower.** KINETIC (bricks): Brick Wall, Stud Blaster, Brick
Cannon. PLASMA (plasma): Plasma Ward, Plasma Trapper. Walls split by the lane
agent's channel, which turns from `object` to `spirit` the moment the brick
breaks: a brick wall holds possessed bricks and a spirit walks through it; a
ward holds spirits and a possessed brick rolls through it. Kinetic towers aim
only at bricks. Neither half alone holds a wave (BoomerBorder's "Breakers and
Trappers", measured there: a line of kinetic towers alone puts down nothing).

**Where it lives.** `DefenseGhosts` (`scripts/defense/defense_ghosts.gd`) is the
wiring behind the module's seams, as BoomerBorder's own defense bed
(`test/td_test.gd` there) does it: the brick props, the factory and configure,
the behaviour (targets, damage sink), the crowd separator, the trapper's beam
and box. Build mode has two sections (`DefenseScene.SECTIONS`); B steps
through them, the wheel through a section's towers (`_input`, before the
arsenal's wheel swap).

**The player's plasma beam.** BoomerBorder's `VacuumBeam` -- the same beam a
trapper runs -- on the player's camera, held on F (`DefenseScene.BEAM_KEY`,
read by the scene: F is the mech order elsewhere and there is no mech here; a
new input action would mean `project.godot`). It burns a spirit, and chips a possessed
brick slowly (Docs/HauntRun.md 8.1); it hauls an exposed spirit in front of the player
(the lane lets go of it while held); a special it wears down to its floor and
never kills, so the player drags that one into a trapper's box. The gun holds
fire while it is on. It burns 6 plasma a second from the purse while on
(`BEAM_PLASMA_PER_SECOND`); with the purse empty it will not come on. A common
burnt pays 12 and a special boxed 30, so putting spirits down pays for it and
hosing the air does not.

**Changed on the way in** (scripts/ghosts):

| What | Why |
|---|---|
| `BaseGhost` takes hits through `DamageSystem`'s `takes_packet` hook (`take_packet`): kinetic on the top layer, an element on the object while possessed and on its tuned layer once exposed | BoomerBorder's split routing sent plasma through the brick to the spirit; since 2026-12-01 the brick must break first (Docs/HauntRun.md 8.1) |
| `_filter_damage` gives plain bullets 0 on the spirit | brick city's HealthPool counts an empty element as 1.0 without asking the ghost's table |

**The defense's own rules over the module's** (`DefenseGhosts.targets_for`,
the separator's obstacles): a ghost swings only at what can hold it, and only
what holds every ghost pushes the crowd. BoomerBorder's behaviour asks only "is
it on my lane", so a spirit walking through a brick wall hit it on the way past
-- the wall fell in round 1.

`td_probe --only=ghost` is BoomerBorder's ghost test, all passing (one check
read a field the beam no longer has, `_aim_point`: now the grip's point).

### State (2026-11-29)

Built: the player's plasma beam on F; ghosts in bricks (2x2, 1x2, 2x4, a tall 4x4 for the heavies, a round
brick only exploders wear), free spirits, specials; the ward and the trapper as
brick builds (`content/base/builds/defense/ward.json`, `trapper.json`); two
purses; build sections on B and the wheel; the zombies (`DefenseEnemy`) are
gone. Gate 44/44 headless, td_probe all five sets.

2026-12-11: the defense follows the Estate's rule (plasma chips a possessed brick at
0.25 and reaches the spirit only once it breaks, f633a9c5); gate 44/44 and td_probe
pass on it unchanged, because in round 1 the blasters break the bricks and the
trapper burns the spirits that come out. Decided with the user the same day: the
defense keeps this rule, and the trapper is the FINISHER -- it burns exposed spirits
and boxes specials; breaking bricks is the kinetic towers' job. A trapper alone on a
possessed brick chips it at about 54 a second (130 x 0.25, raised by the beam's
counter bonus at the trapper's `base_counter` 0.55): a common's 104-health brick
lasts about 2 s, then the common burns as it breaks. The gate checks this (rate
under half the trapper's output, spirit untouched while the brick holds). The gate's quit
had segfaulted (exit 139) since the Mire ring's static mesh cache (8343eec1); the
cache hangs on the world node now. Gate 46/46.

Open:

1. Seen in a window (`-- --gate --shot`, 2026-11-29): the ward's plasma screen
   between its posts, the trapper and its box's vortex, possessed 2x4 bricks
   coming down the lane. The player's beam is not in a picture yet.
2. **The player's beam costs plasma** (6 a second, 2026-11-29) but is still
   strong: a common burns in 0.2 s (200 a second, x1.6 on
   ectoplasm). Tune the cost or its damage after a night's play.
3. **Throwers, exploders and specials** are in the rounds but only round 1 is
   in the gate; play a night and tune (ghost speed 1.6-2.4 m/s, damage about a
   zombie's 15 a second, the trapper's 130 a second).

