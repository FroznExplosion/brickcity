# Mine world: kinetics -- shafts, cogs and what they turn

The user, 2026-12-18: gears, axles and the like, as in the Create mod for
Minecraft, but "no physics gears, axles": they talk to each other in code, not
by touching. A player standing on a spinning gear spins at its rpm; one
standing on a spinning axle is carried off it -- not by physics, by knowing
what is under the feet. And: what else would complete it and work with the
wiring? 2026-12-19: "write up the doc and start on gears and things".

This is the plan (sections 1-6) and what is built (7: K1, 8: K2, 9: K3,
10: K4, 11: K5, 12: K6, 13: what K6 left).

## 1. The idea in one paragraph

A kinetic part is a wiring device (the wiring's grid, its DEVICES table, its
save, its seal), with an **axis**. Parts that touch along their axis are
joined; cogs side by side mesh. Joined and meshed parts make a **network**;
a network's speeds are worked out **once, when something in it changes** (a
part placed or broken, a source switched, a clutch thrown) by walking it from
its sources. Nothing turns in the physics engine and nothing is worked out a
frame: the parts are drawn turning by a shader from their speed and the time,
and what stands on one is moved by a rule (section 4).

## 2. Parts (stage K1 unless said)

Every part is one stud, a brick tall, with a facing; its axis is its facing's
line (x, z, or up: y).

| Part | Does |
|---|---|
| **Shaft** | joins what is before and after it along its axis |
| **Cog** | a shaft with a small gear on it: also meshes with cogs beside it (in the plane across its axis, the same axis): the other way round, the same speed |
| **Large cog** | a gear 3 studs across on one stud: meshes with cogs a diagonal away (the same axis): the cog turns twice as fast, the other way; on an upright axis it is a 3-stud turntable to stand on |
| **Gearbox** | a box joining up to six shafts on its faces, turning the line through right angles; opposite faces turn opposite ways (a bevel cross) |
| **Hand crank** | a source: RMB turns it (32 rpm) for two seconds more; shift + RMB the other way |
| **Motor** | a source, the wiring's way in: powered, it turns at its speed (RMB: 16, 32, 64, 128 rpm; shift + RMB the direction) |
| **Clutch** | a shaft that comes apart while powered |
| **Gearshift** | a shaft that turns what is after it the other way while powered |
| **Speedometer** | a shaft that gives the wiring its speed as a level (256 rpm = 15), out of every side |
| Water wheel (K2) | a source turned by the water running past it (`BrickFluid.flow_at`): speed by the flow |
| Windmill (K3) | a source: drawn sails on a level axle, 16 rpm while nothing stands in their sweep (section 9) |

A network with two sources that disagree (different speeds, or different
ways round at a meeting) **jams**: every part in it stops and shows it
(a red mark, the wrench says "jammed"). So does a loop of cogs that would
have to turn two ways at once.

## 3. How it runs (the performance the user asked for)

- **The graph.** Each part's joins come from its kind, its axis and its
  neighbours' (table in 2): along the axis (ratio 1; a gearbox's faces by
  their side), cogs side by side (-1), a cog a diagonal from a large cog (-2
  one way, -1/2 the other). A clutch's join is cut while powered; a
  gearshift's is -1 while powered.
- **Solved on change only.** The wiring's tick asks the kinetics once
  (`Kinetics.evaluate`): if the parts, or a source's or clutch's state,
  differ from the last solve, every network is walked again from its
  sources (a flood: each part gets its speed from the join it was reached
  by; a part reached twice at two speeds jams its network). Otherwise
  nothing. A quiet machine costs nothing.
- **Drawn by the shader.** A turning part's meshes use one spatial shader
  (`shaders/kinetic_spin.gdshader`) that turns the vertices about the part's
  axis by `a0 + rpm * (t - t0)`: the speed, an angle and a start time are
  instance uniforms set when its speed changes (the angle carried over, so
  it never jumps), and the time is one global uniform set once a frame. A
  thousand turning cogs cost the GPU's vertex work and no CPU.
- **Colliders stay still.** A part's collider is round across its axis (a
  cylinder) or its box, and never turns: a turning round thing has the same
  shape at every angle.
- **Stress (K2).** Sources give stress capacity, users take some (a fan, a
  millstone); a network asking more than it has stops. One sum a network,
  worked out with the walk.

## 4. Standing on what turns (K1)

No physics: the wiring's floor rule (the glue and ice tiles' way,
MineWiring.md 42.8) asks what part is under each pawn's feet.

- On a part with an **upright axis** (a cog, a large cog): the pawn is
  carried round the axis: its feet move at `w x r` (r from the axis to the
  feet) and it turns at `w` (the player's view turns with it).
- On a part with a **level axis** (a shaft, a cog on its side): its top
  moves at `w * radius` across the axis, and the pawn is carried that way --
  off it, unless it walks against it.
- `Pawn.floor_move` (m/s) and `Pawn.floor_turn` (rad/s) carry it; the
  wiring sets them each tick and clears them when the pawn steps off. The
  pawn moves by `move_and_collide` (walls stop it); the player's camera
  turns by `floor_turn`.

## 5. With the wiring

- **In**: the motor (power turns it), the clutch, the gearshift. A
  sequencer running a gearshift is a machine that runs back and forth.
- **Out**: the speedometer's level (a comparator on it: "only when it runs
  fast"); later a stress gauge (K2) and a rotation sensor (a pulse a turn).
- The parts are wiring devices: placed, broken, saved, sealed in a puzzle
  site and moved by pistons like any other.

## 6. Stages

- **K1** (this): the graph, shaft, cog, large cog, gearbox, hand crank,
  motor, clutch, gearshift, speedometer; the shader; standing on them; the
  items, recipes, the guide's "Motion" group; `kinetic_probe`; a gate.
- **K2**: stress; the water wheel (real water); users: **fan** (pushes
  bodies and items along its axis, blows smoke), **millstone** (ore to
  dust, a slow recipe), **mechanical saw and drill** (the breaker's edit
  path, turned), **mechanical press**; a stress gauge.
- **K3**: **belts** (carry what stands on them along, as section 4 in a
  line), the **windmill**, the **bearing** (turns a structure of placed
  bricks: the turntable's move, kept turning), the **rope pulley** (the
  winch's), a **pump** that drives the hydraulics (MineWiring 32).
- **K4**: puzzles: a gear-ratio lock (make the last shaft turn at exactly N:
  a speedometer on a comparator), a water wheel that runs only once an
  aqueduct is solved, temple halls with machines.

Not here: free-moving gears, chains as physics, tooth-perfect meshing (the
cogs are drawn half a tooth apart when they mesh, and turn in step).

## 7. K1, built (2026-12-19)

Code: `scripts/kinetics/kinetics.gd` (`Kinetics`, static, `w` untyped), the
shader `shaders/kinetic_spin.gdshader` and its global `kinetic_time`
(`project.godot`), hooks in `MineWiring` (DEVICES kind "kinetic", build,
show, RMB, readout, `_live`, save; `Kinetics.evaluate` in `_evaluate` before
the nets' levels), `Pawn.floor_move` / `floor_turn` and the player's view
turn (`PlayerController`). The parts are items with workbench recipes and a
"Shafts and cogs" group in the wiring guide.

- **The parts as section 2 says.** Turned meshes are merged into one mesh a
  colour, centred on the axis (the shader turns a mesh about its own
  origin). A wrench turn steps a part +x, +z, -x, -z, up, as a piston's, and
  builds it again (its colliders follow).
- **Gearbox sign**: a part on a + face of the box turns as the box, on a -
  face the other way. So straight through a gearbox the turn reverses about
  the axis (a bevel cross), and round a corner it depends on the faces.
- **The speeds** are solved when the signature changes (the parts, their
  facings, the sources' speeds, the clutches' and gearshifts' power): a
  quiet machine solves nothing (the probe: 20 ticks, 0 solves).
- **Jammed**: a red "JAMMED" over every part of the network, the wrench says
  so.
- **Carry**: the cell under the feet, or an upright large cog whose disc
  reaches the feet (its collider is a cylinder 1.45 studs round). On an
  upright part: moved at w x r and turned at w; on a level one: moved across
  its axis at w r. The pawn moves by `move_and_collide` while on the floor;
  the player's camera turns by `add_look`.

Cost (this desktop, 2026-12-19): a line of 2000 shafts on one motor, the
tick that solves it 40 ms, a tick with nothing new 20 ms, of which the
kinetics' change check is 2.7 ms -- the rest is the wiring's own tick over
2000 devices, which runs every tick while anything turns. Cheaper change
checks (a version the wiring bumps on a placed or broken part) when it
matters.

Tests: `kinetic_probe` 30 ok -- the crank (RMB, winds down, the other way);
cogs side by side and a brick over, not across axes; a large cog's diagonal
cog twice as fast the other way, not one right beside it; the gearbox's
faces, two gearboxes do not join; clutch and gearshift powered and not; two
motors that disagree jam, turned round they run; a speedometer's level
lights a lamp; quiet ticks solve nothing; the carry's numbers on an upright
large cog and a level shaft; saved and loaded; 2000 shafts; the items and
the guide. `--gate=kinetic` (`scripts/kinetics/kinetics_gate.gd`, a window):
in the world a lever by RMB turns a motor under an upright large cog (16
rpm) and its diagonal cog (-32), a speedometer at 128 rpm gives 8 and lights
its lamp; the player on foot on the disc is carried 95 degrees in a second
(the cog 96) at the same distance from the middle (0.40 -> 0.46 m) and the
view turns 96 degrees; the lever off, it stops and the player stands still.
Pictures `kinetic_gears.png` and `kinetic_gears_later.png` (0.4 s apart: the
teeth moved), `kinetic_ride.png`. The wiring, puzzle, inventory (layout
too: the guide's group name kept short), content and place probes pass.

## 8. K2, built (2026-12-20)

Code: `scripts/kinetics/kinetic_machines.gd` (`KineticMachines`: the wheel's
water, what each machine does a tick, their looks), stress in
`Kinetics.solve`, `Pawn.air_push` (the fan's wind), the drill's and saw's
bite through the breaker's (`WiringBore.act`), the recipe table
`content/base/data/processing/base.json`, dust smelting
`content/base/data/smelting/kinetics.json`. Seven parts and two items, the
guide's "Machines" group.

- **Stress.** A source drives up to its capacity in stress units (SU): hand
  crank 256, motor 1024, water wheel 512, at any speed. A machine takes its
  impact a rpm: fan 2, millstone 4, drill 4, saw 4, press 8 (so a crank at
  32 rpm drives one millstone, 128, but not a millstone and a press, 384).
  The sum is worked out with each solve (one a network, nothing a tick).
  Over: the whole network stops, a red "OVERSTRESSED", the wrench says so.
  Shafts, cogs and gearboxes take nothing.
- **Stress gauge**: a shaft that gives the wiring the share of its network's
  capacity in use (ceil(use / capacity x 15); over: 15); its label "use /
  capacity SU".
- **Water wheel** (level axis only; it cannot be stood up): each wiring tick
  it reads `BrickFluid.flow_at` on the four cells round it (above, below,
  the two across its axis) and turns at the torque `r x v` about its axis,
  8 rpm a m/s, at most 32, rounded to whole rpm (so a ripple is no new
  solve). Water falling past one side (2 m/s) gives 16; a stream under it
  (1.2 m/s) 10; both, the right way round, add. It keeps the wiring ticking,
  as a sensor does (four `flow_at` calls a tick a wheel).
- **Fan**: blows along its axis the way it turns (+rpm toward +axis; a
  gearshift turns it round), out to a column of `rpm / 8` studs (2 to 16;
  ground or a part cuts it short), pushing at `2 m/s x rpm / 32` (at most
  6). Pawns in the column get `Pawn.air_push`: along the ground it moves
  them (walls stop them; one walks against a 32 rpm fan); up it lifts them
  at that speed (a fan lift). Drops in it are thrown that way. Standing on
  a fan does not carry you round (it is not a floor that turns).
- **Millstone / mechanical press**: nine slots (RMB: the chest screen, as a
  dispenser's); drops landing on its top go in if it works them. It works
  the first slot it has a recipe and enough for, the recipe's time at 32 rpm
  (twice as fast at 64), and puts what it made back into its slots; full,
  it waits. Taken, what it held falls out. The table, a pack's
  `data/processing/*.json` (`milling` and `pressing`, the smelting table's
  shape): stone to gravel, gravel or sandstone to sand, a brick of iron or
  gold ore to two dusts (a dust smelts to an ingot: twice the ingots from
  ore); sand to sandstone, snow to ice, two bricks of leaves to compost.
- **Mechanical drill / saw** (level only): the breaker's bite
  (`WiringBore.bite` / `_break`: a placed brick whole, the world's own
  brick as the pickaxe takes it, never bedrock or a sealed puzzle's), one
  every second at 32 rpm (the saw two, and only wood and leaves). Queued as
  the breaker's act (`trap_edits`), so never mid-tick or mid-move.

Not yet: fans blowing smoke, the millstone fed by a dropper or belt (K3's
belts), the press's head moving (its brass disc turns), a drill facing up
or down.

Tests: `kinetic_probe` 55 ok (K2: stress, the gauge's 8 and 15, the press
taken and it runs again; the wheel's 16 rpm either way, dry it stops; the
fan's reach, its push on a pawn, ground cutting the column; the mill's
gravel after 2 s and not 1.5, ore to dust faster at 64 rpm, slots saved;
the press; the drill's bite in a second; the saw leaves stone, cuts wood;
the tables, items, guide). `--gate=kinetic` adds: a real waterfall turning
a wheel, a fan lifting the player, a millstone taking a dropped brick of
stone and grinding it, a drill breaking the world's stone.

Next: K3 (section 6): belts, the windmill, the bearing, the rope pulley,
a pump for the hydraulics -- built, section 9.

## 9. K3, built (2026-12-20)

Code: `scripts/kinetics/kinetic_machines.gd` (the belt's drops, the
windmill's sweep, the bearing's and pulley's moves `movers`, `pump_level`,
their looks), `Kinetics` (the kinds, belts joined end to end, the bearing's
join, `held`), hooks in `MineWiring` (`_supported` asks `Kinetics.held`;
`_held_cells` holds a bearing's top and a pulley's rope; `movers` runs after
the winches) and `WiringPipes` (the mechanical pump is its pump). Five parts,
the guide's "Moving things" group, workbench recipes.

- **Held** (all parts, a K1 gap found here): a part stood only on ground
  before, so a cog on an upright shaft, or anything on a motor, broke at the
  next edit near it. Now a part is held by ground or another kinetic part
  under any stud of it, or by a kinetic part on its axle either side (a
  shaft across a gap hangs on what it joins). A bearing needs ground or a
  part under it.
- **Belt** (a plate high, laid facing the way it runs: its axis lies across
  that): a shaft at its side turns it; belts end to end (the same axis) join
  and run as one; side by side they join along the axis too (a wide belt).
  What stands on it is carried as on a level shaft (section 4: its top's
  speed, radius 0.3 stud: 1 stud a second at 32 rpm). Drops on it ride at
  that speed (moved each tick, stopped by ground); one riding into a
  millstone or press at its end goes into its slots if it works it. 0.5 SU
  a rpm.
- **Windmill** (level axle only): a source of 16 rpm, 512 SU, while nothing
  -- ground or another part -- stands in its sails' sweep: the stud in
  front of it, 2 studs across that, as many courses up and down as that
  reaches (so it stands on a tower, its shaft out of its back); shift +
  RMB the other way.
  It watches the sweep every tick, as the wheel watches the water. The
  sails are drawn, not placed bricks (a turn about a level axle is not a
  move on the stud grid); not faster higher up yet.
- **Mechanical bearing** (2 x 2, laid as a turntable): joined to an upright
  part (or a gearbox) under any of its studs. For each quarter turn of that
  shaft it turns the bricks clutched on its top a quarter -- the turntable's
  group, checks and mover (`WiringTurns.group`, `_move` with a turn), so 12
  bricks at most, ground in the way stalls it; + rpm (anticlockwise from
  above) turns left. One move at a time; a fast shaft is not caught up
  (at most two quarters owed). What stands on it is held up. 2 SU a rpm.
- **Rope pulley** (laid facing over a ledge, its rope down the column in
  front, the winch's way; its axle across that): each half turn winds the
  brick its rope hooks, and all clutched to it, a course up (+ rpm) or lets
  it a course down (- rpm), with `WiringWinch.hook`/`group`; wound in at its
  own course, 16 courses of rope, stalls on the ground. What hangs on it is
  held. A gearshift on a lever turns a lift round. 4 SU a rpm.
- **Mechanical pump**: `WiringPipes`' pump in every way (still water
  touching it, feeding pipes and outlets), but its pressure comes from its
  speed, a level every 8 rpm (15 at 120), not from a wire. 4 SU a rpm.

Not yet: belts up or down a slope, a belt feeding a chest or a placer,
windmill sails of placed bricks (and more speed higher up), a bearing
turning things on a level axle (a drawbridge: a turn off the stud grid),
the hose reel turned by a shaft.

Tests: `kinetic_probe` 79 ok (K3: three belts at the motor's speed,
carried +z, a drop ridden into a millstone; the windmill's 16 rpm (not blocked by its own tower), a brick
in the sweep stops it, the other way round; a bearing's 2x1 turned a quarter
left after a quarter turn of its 16 rpm motor, held, still once the motor
is off; a pulley winding a brick up a course and down, held, stalling on
the ground; the pump's 4 at 32 rpm and 8 at 64, 0 stopped; parts held on
parts and on axles, one alone in the air broken). `--gate=kinetic` adds a
row of the K3 parts in the real world (section 9 of the gate's header).


## 10. K4, built (2026-12-20): puzzles with machines

Two new puzzle kinds, laid with the kinetics' own parts and turned by them
for real. Code: `scripts/puzzles/puzzle_gears.gd` (`PuzzleGears`) and the
aqueduct's wheel in `scripts/puzzles/puzzle_aqueduct.gd`; hooks in
`PuzzleSites` (KINDS, make, tend, check, solution) and one line in
`MineWiring.use_device` (a kinetic part with `slot` is a gear lock's peg).
The wrench's order: ..., weigh_compare, **gear_lock, wheel_aqueduct**,
sokoban, ...

- **Gear lock** (`gear_lock`, a 20-stud site). N upright columns in a
  zigzag, each a diagonal from the one before (3, 5, 6 by difficulty): the
  MOTOR under the first (sealed, its speed held, powered by a held lever
  beside it), a SPEEDOMETER under the last with a number display in front,
  a shaft under the rest, and over each two PEGS, a lower and an upper
  layer, all one axle. RMB on a peg turns it shaft -> cog -> large cog
  (shift + RMB back): `PuzzleSites.relay_item`, the circuits' socket way.
  Between two columns only a large cog and a cog on the same layer mesh (the
  cog twice as fast); two layers meshing two ways JAM the train; none
  leaves the rest still. The tablet asks for the last shaft at T rpm, the
  motor's times 2^2 (3 columns), 2^2 (5), 2^3 (6, two pegs fixed from an
  answer), up or down, within 8-256 rpm. Held a second (10 ticks), solved.
  - A column is driven on one layer and drives on the other, so no more
    than two doublings run in a row: three columns' worth of doublings in a
    row has no answer. The sizes are chosen so every target is reachable
    (`puzzle_probe` counts them: 8, 200 and 56 answers).
  - The check is the site's model of the pegs (`out_rpm`), never the meter;
    `puzzle_probe` checks the real kinetics turn the meter at exactly the
    model's speed for random pegs at every size. The answer kept (for the
    probes) is the one with the fewest gears.
  - The large cogs are drawn as in K1: two large cogs side by side on a
    layer overlap (they do not mesh). Not yet: the way round as part of the
    goal (an arrow), comparators reading the meter as the clue.
- **Wheel aqueduct** (`wheel_aqueduct`): the water aqueduct, with a WATER
  WHEEL standing in the first basin's pit (its first stud), its axle out
  through the rim to a SPEEDOMETER set in it (`PuzzleAqueduct.wheel_cells`).
  That basin's notch is shut by a SLUICE (a brick of the tiles' sandstone):
  the water reaching it before the rest are joined stands against it.
  Solved, the sluice is cut away (`PuzzleAqueduct.on_solved`, from
  `PuzzleSites.evaluate`), the water pours into the pit past the wheel's
  side and it turns for good (16 rpm, 512 SU). The check is the
  aqueduct's own; the wheel is what solving it is for: once the seal lifts
  the meter's cell is where a player takes the power on.
- **Temple halls with machines**: `gear_lock` is one of the kinds a hall
  may hold (`PuzzleTemple.SMALL`); the wheel aqueduct is not (water, as the
  other aqueducts).

Tests: `puzzle_probe` 459 ok (gear lock: the search against every setting,
jams, 15 sites at every difficulty -- an answer, not the motor's speed, the
REAL meter as the model for random pegs, a fixed peg unchanged, its answer
solves it only once held; the held motor and lever, shift + RMB, the wrench
refused, sealed. Wheel aqueduct: in every aqueduct check, and 6 sites with
the wheel in a basin pit and its meter on its axle, sealed, still while
dry, 16 rpm with water falling past it; its sluice shut until solved, open
after). `--gate=puzzles` PASS, twice: a gear lock set by the builder's RMB
(6 pegs, 9 RMBs), the REAL meter at the tablet's 8 rpm from a 32 rpm motor,
solved once held; a wheel aqueduct solved by RMB on its tiles, its wheel at
0 rpm through every turn before the last, then real water through the cut
sluice turns it at 16 rpm, and the meter with it, still 16 rpm 5 s later
(the pit full, the water still falling). Laying either: ~20 ms in the RMB.
Pictures: `puzzles_gear_lock*.png`, `puzzles_wheel_aqueduct*.png`.

## 11. K5, built (2026-12-21): what K3 and K4 left

- **A belt feeds a chest.** A drop riding a belt into a chest (or a backpack
  put down) at its end goes into its slots, any item; a locked chest or a
  furnace takes nothing (a furnace's slots mean fuel and ore). What does not
  fit stays on the belt. (`KineticMachines._belt`, through
  `MineWiring._chests`.)
- **Windmills faster higher up.** 16 rpm at the sea and up to 16 m over it,
  24 from 16 m, 32 from 32 m (the windmill's middle, over
  `BrickFluid.get_sea_level`); its readout says the speed where it stands.
  `wind_rpm_at`.
- **Clean gate pictures.** `--gate=kinetic` and `--gate=puzzles` hide every
  HUD layer and the pawn's gun and arms for a picture (the player's view
  shows the gun again every frame, so it is hidden on `frame_pre_draw`).
- Left out on purpose: the hose reel turned by a shaft. The reel already
  drops its hose to the bottom by itself; a shaft would only set how deep,
  which nobody has asked for.

Still not built: belts up or down a slope, windmill sails of placed bricks,
a bearing on a level axle (a drawbridge), the gear lock's way round as part
of its goal -- all four built in K6, section 12.

Tests: `kinetic_probe` 80 ok (a windmill 3, 17, 33 and 80 m over the sea:
16 / 24 / 32 / 32 rpm); `--gate=kinetic` PASS (7 stone on a belt into a
chest in 3.0 s; the gate's windmill, on a tower high over the sea, 32 rpm).

## 12. K6, built (2026-12-21): slopes, swings and the way round

The user, 2026-12-21: "please do all these" -- the four K5 left.

- **Sloped belt** (`belt_slope`, two plates tall, kind "belt": every belt
  rule holds). It rises a plate a stud toward its facing (about 22 degrees;
  three climb a course), drawn and collided as the flat band tilted about
  its axis (`Kinetics.axis_basis`; a tilted slab to walk on). Belts join
  end to end where their tops meet (`Kinetics.belt_ends`: the top at each
  end, so a flat belt, slopes and a flat belt a course up run as one);
  side by side only with the same slope. What stands on it is carried up
  (or down) it (`motion_at`: the climb added to the belt's speed); a drop
  on it rides on its top (held there while on it, `rest`), off its end it
  falls onto the next belt. A belt going up feeds a millstone or press a
  plate up at its end. Its own item (two belts at the workbench), so
  nothing about the flat belt changed.
- **Off the grid: `KineticSwing`** (`scripts/kinetics/kinetic_swing.gd`).
  A turn about a level axle (or an upright one) is not a move on the stud
  grid, so the bricks are taken OUT of it while turned: the bricks on the
  part's front and all clutched to them, up or down (32 at most; only
  bricks: something standing on them, a wire, a chest stalls it; never the
  world's ground or a sealed puzzle's) are lifted (`MineWiring._lift`, the
  piston's way), drawn and collided as one stand-in (`_standin`, an
  AnimatableBody) turned about the axle each frame, and laid again (one
  brick each, `lay_fn` + `mark_fn`) only where the grid holds them: where
  they were taken, or -- a level axle through a course's middle -- half a
  turn round, mirrored. Down (or still) they are held by the part: the
  collapse leaves them (`_held_cells`). Saved lifted (the bricks and the
  angle in the part's save) and built again on load; the part taken away,
  they are laid back where they were (what has no room there is lost).
- **Hinge bearing** (`hinge_bearing`, a drawbridge). Its axle is its
  facing's line (laid on its side; stood up it swings a door). It turns
  its bricks with its shaft, as fast, a quarter turn at most either way,
  and holds them there while the shaft turns on; turned back to 0 they are
  laid as bricks again. A turn that would put a brick into the ground or a
  part stops short ("stalled: in the way at ..."), and so does a return to
  a place since filled. 2 SU a rpm. The drawbridge: a deck of lapped
  courses on its front, a motor and a gearshift behind, a lever each --
  lever on, up; off, down.
- **Windmill sails of bricks.** Bricks on a windmill's front are its sails:
  lifted and turned at the wind's speed while it turns (the drawn sails
  hidden). Their sweep is the disc they reach, in the courses along the
  axle they fill, kept clear as the drawn sails' is. Strength 32 SU a stud
  of sail (128 to 2048; a cross of 11 studs drives 352). Stopped (blocked,
  jammed, overstressed) they turn on to the next half turn at 16 rpm and
  are laid there (mirrored if half), on to the next if that is taken.
- **The gear lock's way round** (`PuzzleGears`). The tablet names a way:
  "CLOCKWISE" or "ANTICLOCKWISE SEEN FROM ABOVE", and the check is the
  signed speed. Every gap is one mesh and reverses the next column, so the
  last column turns the motor's way with an odd number of columns and
  against it with an even one: the player sets the motor (its speed still
  held; shift + RMB on it turns it round, `MineWiring.use_device` lets that
  through for a sealed motor) and the half of the time it starts wrong,
  the right pegs alone do not solve it. `solution` gives `[-1, dir]` first
  for the motor's way.

Limits: the stand-in collides but does not carry: a player on a rising deck
is pushed by it, not ridden up (carried since 13). (Said here at first: the
brick sails' print lines slide over a turning sail. Wrong -- the brick
shader reads them in the stand-in's own frame, `v_local`, so they turn with
the bricks; 13's close-up pictures show it.)

Tests: `kinetic_probe` 101 ok (K6: the belt ends; a flat belt, three slopes
and a flat one a course up at 32 rpm as one; carried up a plate a stud; a
drop rides up on its top and back down when turned round; a slope whose end
misses a belt's top not joined. The hinge: its deck held down; turned into
the ground it stalls; the other way lifted, a quarter turn and it stops
there, the shaft still turning; saved raised and loaded raised; coming down
into a brick stopped short; cleared, laid as the same bricks. The sails: a
half turn maps a brick onto the grid; bricks on the front lifted and
turned, 12 studs = 384 SU; something in the sweep stops it and they are
laid at a half turn). `puzzle_probe` 461 ok (15 gear locks: the signed
meter as the model, 8 started the wrong way round and did not solve until
turned; shift + RMB turns the held motor, its speed kept; the tablet names
the way). `--gate=kinetic` PASS: on foot on a sloped belt carried 0.23 m
along and 0.09 m up; a dropped brick of stone rode up three slopes to the
top in 3.3 s; a real drawbridge (three lapped bricks over a pit) up a
quarter turn in 0.8 s by its levers, down again as the same three placed
bricks; a windmill with a cross of 11 studs of brick sails turning at 32
rpm, 352 SU, stopped by a stone column in its sweep and laid again in 0.7
s. Pictures `kinetic_slope.png`, `kinetic_drawbridge.png`,
`kinetic_sails.png`, `kinetic_sails_later.png`. `--gate=puzzles` PASS: the
gear lock's motor put the wrong way round, the pegs right: the meter at
-64 and not solved; shift + RMB: +64 anticlockwise, solved. The wiring
(201), wiring parts (115), wiring turn (38), content packs (46), inventory
(166) and layout (33) probes pass.

## 13. What K6 left (2026-12-21)

The user, 2026-12-21: "please do all these".

- **Riding a turning deck.** A player standing on bricks a hinge (or a
  windmill) turns RIDES them: their feet taken back to where the bricks
  were taken and found on a brick's top, they are held fast at that point of
  the bricks while it turns, put exactly where it has moved each physics
  step, their fall stopped (`KineticSwing._carry`); let go once the bricks
  stop, or when half a metre off that point. What it took (the gate,
  measured step by step): the swings are posed in the wiring's
  `_physics_process` (a drawn frame in the gate is 2-4 physics steps), the
  wiring's physics runs before the pawns' (`process_physics_priority`), and
  a lifted swing waits for the ground's tiles to let its bricks go (a
  piston's move waits so too) before it turns. Carried by the pawn's own
  moving floor (`floor_move`, the cogs' carry) a pawn on a tilting deck
  slid down it as fast as it rose; shoved by the turn, likewise. Near
  upright, the deck is a wall: the rider falls off.
- **Large cogs side by side.** Large cogs a stud or a diagonal apart, the
  same axle line, do not mesh; drawn whole they ran into each other. Each
  that has such a neighbour is drawn thin (0.3) at one of four heights along
  its axle (by its place: no two neighbours share one), its axle whole
  (`Kinetics._stagger`; the neighbours drawn again when one is placed or
  taken). A large cog alone is drawn as before.
- **The part taken while turned.** The bricks with no room where they came
  from drop as their blocks (survival; the breaker's way), not lost.
- **Brick sails' print lines**: no change needed (section 12's note was
  wrong).

Tests: `kinetic_probe` 104 ok (13: the hinge taken while raised: the deck
laid back, the brick with no room dropped; two large cogs a diagonal apart
thin at two heights, their axles whole; one alone whole). `--gate=kinetic`
PASS: the player standing on the deck is carried 0.87 m up as it rises
(27 frames ridden); close-ups `kinetic_sails_close.png` and
`_later.png` (a quarter turn apart: the lines along each arm both times).

