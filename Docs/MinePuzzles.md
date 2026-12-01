# Puzzles in the mine world -- plan

Written 2026-12-01. Design only: nothing here is built.
Scene: `scenes/terrain_test.tscn` (the mine world, Docs/MineWorld.md), on top of
the wiring (Docs/MineWiring.md, stages 1-7 and sections 28-31, all built).

## 0. What the user asked

- Look at what the terrain test scene has (wiring, traps ...) and plan puzzle
  pieces, puzzles and new parts.
- Ideas given: a **water/lava puzzle** -- rotate path pieces to send the liquid
  to several places, powering each, then a door opens; a **shape puzzle** --
  build the right shape and the door opens; **chess?**
- In the spirit of *Indiana Jones and the Great Circle*: physical,
  environmental puzzles in old places.
- "Open door" can be open a chest, give an item, etc.
- Can a puzzle be **generated**, or **swapped** for another, in a fixed place
  (say a 20 x 20 stud patch of ground), keep a **solved** mark, and open a door
  through the **wireless** wiring?

## 1. What the scene already gives a puzzle

The wiring is most of a puzzle kit already. What each puzzle needs, and who has it:

| A puzzle needs | Already there (MineWiring.md) |
|---|---|
| Inputs the player works | lever, button, pressure tile, trip hook |
| Reading the world | motion, light, **fluid** sensor (a level 0-15), observer |
| Logic: "all of these", "in this order", "this many" | AND / OR / XOR / NOT, latch, delay, pulse, **counter**, **comparator**, **sequencer** |
| Showing progress | lamp, number display |
| The reward / the way on | door, trapdoor, **gate tile** (a vanishing bridge), **dropper** (give an item), dispenser |
| A wrong answer punished | dispenser of arrows, release brick (the real collapse), trapdoor, alarm (zombies) |
| Far links, no wire to follow | **wire transmitter / receiver**, 64 channels (two antenna colours), no range limit in the loaded world |
| Moving bricks | piston, sticky piston (hop over studs, clutch carries what's on top, limit 12 bricks) |
| Liquid | `BrickFluid`: water (10 Hz) and lava (2 Hz), still water a conserved volume, lava + water -> obsidian / stone |
| Saved state | devices are keyed records with `on`, `setting`, `program` in the world file |

So a lot of puzzles can be **hand-built today** from these parts: a lever
combination (levers -> AND, with NOTs on the wrong ones), a pressure-tile
sequence (sequencer / counter), a flood-to-open (fluid sensor -> comparator ->
door). Three things are missing:

1. A **puzzle as one thing**: a place, a "solved" mark, a reset, a generator.
2. Parts that **move in place**: a turntable (rotate), a pushable block, a dial.
3. A few **readers**: weight, a light beam, "is this shape here".

## 2. The core: a puzzle site and its solve brick

### 2.1 The site

A **puzzle site** is a box of ground (e.g. 20 x 20 studs = 7 x 7 m, a few
bricks tall) with one record:

```
site = { id, origin, size (w, d, h), kind, seed, difficulty,
         state: "unsolved" | "solved", solved_at, channel, reset_rule }
```

- **kind** picks a generator and a checker (2.3). **seed** makes the layout,
  the same everywhere (multiplayer, save, a reload).
- Saved beside the wiring and the chests, the same way: a keyed record.
- **Swapping a puzzle** = clear the box, set a new kind or seed, generate again.
  Everything outside the box (the door, the chest, the wire to them) is not
  touched, so the same doorway can be guarded by an aqueduct today and a chess
  board tomorrow.

### 2.2 The solve brick (new part, the contract)

One device in or beside every site: **the solve brick** (a gold 2x2 brick with a
printed seal and a lamp on top).

- Gives **15 while the site is solved**, out of every side (like a receiver),
  and **sends on its own channel** (two antenna colours, as a transmitter). So
  what it opens is wired *or* wireless, whichever the builder picks.
- **Latched**: once solved it stays solved, even if the player then knocks the
  pieces out of place (Great Circle puzzles stay open). A per-kind option for
  puzzles that should un-solve (a weight that must *stay* on the plate).
- Inputs: **reset** at its back (a lever or the site's own reset rule):
  same puzzle, scrambled again; or **reroll**: new seed.
- Wrench readout: kind, seed, solved or not, and for builders the solution.

Everything after it is the existing wiring, so "open the door" is just *what
the receiver is wired to*:

| Reward | Built from |
|---|---|
| A door, trapdoor, a wall that lifts | door / pistons (hidden door, MineWiring.md 8) |
| A bridge that appears | gate tiles (powered = passable, so a NOT in front: solid when solved) |
| A chest opens | **locked chest** (new, small: a chest that will not open unpowered) |
| An item given | dropper (already) |
| The next puzzle starts | the next site's spout / reset input -- chains are free |
| Light, a cutscene beat | lamps, a sequencer running a light show |

### 2.3 A puzzle kind is a generator and a checker

```
class_name PuzzleKind  (scripts/puzzles/, one script per kind)
  generate(site, rng) -> Layout   # the bricks, devices and pieces to write
  check(site, world)  -> bool     # read the world, CPU side only
  scramble(site, rng)             # for reset: move pieces, don't rebuild
  solution(site)      -> Array    # for the wrench, probes, a hint system
```

- **Layout** is written with what the ground already has: `fill_box` /
  `mark_placed` for bricks (one placed brick, so it breaks and moves whole),
  `MineWiring` device records for parts. The same path as `MineBuildings.stamp`.
- **check** runs in the wiring tick (10 Hz), **only when something inside the
  site changed**: an edit's box overlapping it (`terrain_edited`), a device in
  it changing, a fluid sensor's level changing. A quiet site costs nothing,
  the wiring's own rule. It reads only CPU state (`solid_at`, materials,
  `cell_info`, device records): no renderer read-backs (CLAUDE.md).
- **Kinds are content**: `content/base/puzzles/<kind>.json` (size, parts,
  difficulty table, materials, the trap on a wrong answer), listed through
  `ContentPacks`, so a mod adds a kind or tunes one. Code in `scripts/puzzles/`.
- A kind can also be **authored**: a workshop build stamped into the site plus a
  checker that compares the site to a saved target. A designer builds the
  Great-Circle set piece by hand; the generator is for the endless world.

### 2.4 Solvable by construction

Generated puzzles must never be unsolvable. The rule for every kind:
**build the solved state first, then scramble it with legal moves** (rotate a
tile, slide a block, toggle a lamp). Undoing those moves solves it, so a
solution always exists. Then:

- A small **solver** (BFS over moves, for the small kinds) gives the fewest
  moves. That number is the **difficulty**, and a scramble that solves in 0-1
  moves is thrown away.
- The scramble is from the seed, so the same seed = the same puzzle.

### 2.5 Where sites come from

- **Placed by a builder**: a "puzzle site" item (a 2x2 corner stone): place it,
  RMB to pick a kind and size, it stamps there. Creative first.
- **The world makes them** (later): ruins and temples in some regions, stamped
  when the player first comes near, as towns are (`MineBuildings.tend_towns`).
  A temple = a few sites in a row, each solve brick powering the next
  site's spout or door, the last one opening the treasure chest.

### 2.6 Can a player cheat by digging?

This game breaks everything; a puzzle door the player can shoot through is
not a puzzle. Choices (open question 1):

- **a.** Temple stone: a material the player cannot break (bedrock-like)
  for the shell, door and solve brick; puzzle pieces breakable but put back by
  reset.
- **b.** Everything breaks, but breaking in costs: the door is behind
  release bricks that drop the roof, an observer sets off the alarm.
  Shooting your way in is an *answer*, just a loud one.
- **c.** Both by place: temples in the world use **a**, a builder's own sites
  use whatever they're built of.

Recommended: **c**.

## 3. New parts

| Part | Does | Built on | Used by |
|---|---|---|---|
| **Solve brick** | 15 while solved, own channel, reset/reroll inputs | a device + the link code | every puzzle |
| **Turntable** (LEGO's 4x4 turntable; 2x2 too) | RMB (or a pulse) turns what stands on it 90 degrees: the placed bricks on its top lift a plate, turn, set down | the piston's move (clear, fill, stand-in sliding), a rotation instead of a shift | aqueduct, mirrors, statues, rings |
| **Trough piece** | a 4x4 tile with an open channel moulded in: straight, bend, T, cross, blank | placed bricks shaped so `BrickFluid` runs in the channel | aqueduct |
| **Spout / valve** | a water or lava source that a signal turns on and off | `BrickFluid.place` / `remove` (MineWiring.md 5 already lists the valve) | aqueduct, flood rooms, resets |
| **Drain** | a gate tile in a basin's floor: opens on reset, the basin empties | gate tile | aqueduct reset |
| **Pushable block** | a placed brick the player shoves 2 studs by walking into it (the piston's hop) | the piston's move | sliding / Sokoban, chess |
| **Statue** | a pushable block with a kind and a facing: a knight, a rook, an idol | pushable block + a model | chess, "point the statues" |
| **Dial** | RMB steps 0-9 (or symbols); gives its number as a level | a device with a `setting`, number display's digits | combination locks |
| **Weight plate** | gives a level from how many brick cells / items sit on it | cells over it (`solid_at`), dropped items | scales |
| **Beam emitter, mirror, beam catcher** | a light beam stepped through the cells; a mirror (on a turntable) turns it 90 degrees; the catcher gives 15 when hit | a CPU ray over `solid_at`, recomputed when an edit or a turn touches it | mirror puzzles |
| **Note brick** | plays a note when powered; a pitch setting | a device + a sound | music puzzles |
| **Clue tile / mural** | a printed tile showing a pattern, a symbol, a number, a board | a texture made at load or generate time (not read back) | shape, combination, chess, memory floor |
| **Locked chest** | will not open unless a net beside it is on | `MineChests` + one check | rewards |

The **turntable** and the **pushable block** are the two that open most puzzles.
Both are the piston's move with a different path, so most of the cost is
already paid (MineWiring.md 18, 27: the stand-in, the hop over studs, the
clutch that carries whatever stands on top).

## 4. Puzzles

Each: the idea, how it is checked, how it is generated, new parts needed.

### 4.1 Aqueduct (water / lava routing) -- the user's

A 20 x 20 site is a **5 x 5 grid of 4x4 turntables**, each carrying a trough
piece. A spout on one edge, **2-4 basins** on the others. Turn the pieces so
the water reaches every basin. Each basin fills, its fluid sensor's
comparator lights a lamp over the door. All lamps lit (AND) = solved.

```
   top view, 5 x 5 tiles, S spout, A/B/C basins
        S
   +--+--+--+--+--+
   |  |╗ |║ |  |  |
   +--+--+--+--+--+
   |══╝  ╠═ |  |  |B
   +--+--+--+--+--+
   ...
  A                  C
```

- **Check**: the basins' fluid sensors (real water is the answer). A player who
  builds their own channel with bricks also solves it: Great Circle allows
  clever answers, and this is a game where you can.
- **Generate**: pick the basins; grow a random tree of paths on the 5 x 5 grid
  from the spout to each basin; set each tile to the piece its path needs;
  fill the other tiles with decoy pieces; turn every tile a random 0-3
  quarter turns. Solvable by construction (2.4); the solver counts the turns.
- **Harder**: 7 x 7 of 2x2 trough pieces in a larger site; a piece that only
  turns when a lever beside the grid is on; tiles turned by a pulse in a fixed
  order (row turners), so you plan instead of click.
- **"Powering" each location**: each basin's sensor also runs something on its
  own: a **water wheel** (later) turning a lamp on, a door, a lift -- or a
  basin that feeds the *next* puzzle's spout.
- **Lava variant**: the same pieces, the spout gives lava. Slower (2 Hz), and
  it burns. **Mixing** is a puzzle on its own: lava meeting water makes
  obsidian -- a variant where you must make an obsidian bridge across a pit
  by meeting the two at the right tile, or where you must *not* let them meet
  (the obsidian plugs the channel; reset drains and clears it).
- **Reset**: the spout shuts, the drains open, the tiles scramble.
- **Watch for**: water standing in a tile when it turns (the turn clears the
  fluid in its cells, `terrain_changed` already tells the water); the flow's
  cost in a 20 x 20 site (small: the water ticks only what moves).
- **New parts**: turntable, trough pieces, spout, drain.

### 4.2 Shape / mould -- the user's

A **frame** on the floor (or a wall) and a **clue**: a mural showing a shape,
a shadow, or the shape cut into a stone door like a keyhole. Build that shape
in the frame with bricks; the door opens.

- **Check**: read the cells in the frame (CPU `solid_at` and material) against
  the target. Options per puzzle: colour matters or not; the 4 turns count
  as the same or not; exact or "at least".
- **Generate**: a random polyomino of N studs (or a stack of N bricks, for a
  3D shape), connected, from the seed. The mural is drawn from the same data.
- **Variants**:
  - **Keyhole**: one hole in a door, the right brick (size, colour) fits.
  - **Pieces given**: a chest has exactly the bricks needed (a tangram /
    pentomino fill of the frame): the generator cuts the target into pieces.
  - **Mirror shape**: the mural shows half; build the mirrored whole.
  - **Rebuild what you saw**: the clue is in another room (memory).
- **New parts**: clue tile; the frame is plain bricks.

### 4.3 Chess -- the user's question: yes

Giant statues on an 8 x 8 board (2x2 or 4x4 studs a square: 16 or 32 studs a
side). The statues are **pushable blocks**; a pressure tile under each square
tells the checker what stands where.

Kinds, easiest first:

| Puzzle | Check | Generate |
|---|---|---|
| **Knight's path**: walk the knight statue to the gold square, landing only on safe squares (others are trapdoors) | its square = the target | pick a path of knight moves, mark it safe, the rest traps |
| **N queens**: place 4-8 queen statues so none attacks another | no two share a row, column, diagonal | known solutions + random board size / pre-placed queens |
| **Guard the board**: place given pieces so every marked square is attacked | attacked set covers the marks | from a placed solution |
| **Mate in one**: a real position, push your piece to the mating square | move = the answer | the **Lichess puzzle database** (CC0, millions of real positions with ratings): a curated slice as content data, picked by the seed |

- Mate-in-one needs a small move generator to check legal moves (a few hundred
  lines of GDScript), or just "this piece on this square" for a curated
  position. Start with knight's path and queens: no chess engine at all.
- Moving a statue: the player shoves it (pushable block), or the board's own
  rule: **stand on a statue's square and press the target square's tile**,
  the statue slides there by pistons under the floor. The second is cleaner
  (no pushing through other statues) and very Great Circle.
- Wrong move: the square's trapdoor, or arrows from the walls.

### 4.4 Light beams and mirrors

An emitter on one wall, catchers around the room, mirrors on turntables.
Turn the mirrors so the beam hits every catcher (or the catchers in a colour
order). The classic old-temple puzzle.

- **Check**: the catchers' outputs (each 15 while hit) into an AND.
- **Beam**: a ray stepped stud by stud through the cells (`solid_at`): a mirror
  turns it, a glass brick lets it on, any other brick stops it. Recomputed
  only when an edit or a turn touches its path; drawn as a thin glowing beam.
  Players can block it with their own bricks -- or use their own glass.
- **Generate**: the same as the aqueduct (a path on a grid, mirrors at its
  bends, decoys, then random turns).
- Uses the turntable again: build it once, two puzzles get it.

### 4.5 Lights Out / the memory floor

- **Lights Out**: a 5 x 5 of lamps over pressure tiles; stepping on one toggles
  it and its four neighbours; make them all lit. Generate by pressing random
  tiles from all-lit (always solvable). Built as one site device that owns
  the grid (a gate per tile would be 25 XORs and a mess of wire).
- **Memory floor**: a path across gate tiles over a pit; the clue mural (or a
  lamp sequence played by a sequencer) shows the path; a wrong tile drops.
  Generate a random walk across.
- **Simon**: a sequencer plays lamps; repeat the order on buttons. The sequence
  from the seed, longer each round (a counter).
- New parts: none for Simon and memory floor (all built); the Lights Out grid
  device and clue tiles for the others.

### 4.6 Combination lock

Three or four **dials**; the code is somewhere in the place: numbers on murals,
the count of lamps in a room, the number of statues facing the door, a
display that only lights at night (light sensor). Generate the code from the
seed and scatter its clues in the site and the rooms beside it.

- **Check**: every dial's setting = its digit (a comparator per dial would do
  it in wiring, but the site checker is simpler).
- The cheapest kind with the new site + dial: **build it first** to prove the
  whole loop (generate, check, solved, wireless to a door, reset, reroll).

### 4.7 Scales and weights

Two pans (weight plates); bricks or items given in a chest; make them balance,
or make one weigh exactly what the mural says. Check with a comparator pair
(on while equal: A >= B and B >= A), or the site checker. Generate the target
from a subset of the given weights (subset-sum, so a solution exists).
Swapping the idol for a bag of sand is the obvious nod, and a weight plate that
must *stay* loaded is the one un-latched puzzle.

### 4.8 Water jugs (measuring)

Two or three basins of different sizes, a spout, drains; fill the target basin
to exactly its mark (the comparator window: at least 8 and not at least 9).
**Still water is conserved** in `BrickFluid` (MineWater.md 4.2), so the
classic jug puzzle works in real water: pour (open a gate between basins),
empty (a drain), fill (the spout). Generate: sizes and target that have a
solution (BFS over jug states, tiny).

### 4.9 Sliding blocks (Sokoban)

Push blocks onto the pressure tiles; walls make it a puzzle. Generate by
reverse play (pull blocks off the targets from a solved state). Pushable
block only.

### 4.10 Statues and rings

- **Point the statues**: four statues on turntables; turn each to face its
  clue (the symbol on the opposite wall, the sunrise, each other). Check:
  each turntable's quarter.
- **Rings**: three concentric rings of 4x4 turntable segments carrying a
  picture; turn until the picture is whole. Generate: a picture, random turns.

### 4.11 Music

Note bricks under pressure tiles: play the tune from the mural (or one a
sequencer plays once). Needs the note brick and a sound per pitch.

### 4.12 Circuits (the wiring as the puzzle)

A broken circuit: a lamp, a few levers, an empty slot or two; the chest gives
exactly one AND, one NOT ... make the lamp light only when the right levers
are on. For players who like the wiring; the truth table is from the seed.

### 4.13 Time of day

A door that opens only when the sun stands right: light sensor -> comparator
(already built), or a site that reads the world clock: "come back at noon".
A clue rather than a puzzle on its own; good as the last step of a temple.

## 5. A temple

How sites combine into one place:

```
entrance --(memory floor)--> hall --(combination lock)--> aqueduct room
   aqueduct's basins power three lamps over the vault door AND the mirror room's emitter
   mirror room solved --> vault door --> locked chest (reward), dropper (relic)
   any wrong step --> that room's trap (arrows, trapdoor, cave-in, alarm)
```

Every link is a solve brick's channel to a receiver, so a generated temple is a
list of sites + which feeds which. A seed for the temple, one for each site.

## 6. Build order (proposed)

1. **Site + solve brick + check-on-change + reset/reroll** (`scripts/puzzles/`),
   **dial**, **locked chest**; the first kind: **combination lock** (4.6).
   Proves: generate in a box, solved, latched, saved, the wireless door, the
   swap. A probe (`puzzle_probe`, headless: generate, scramble, solve by the
   solution, check, save round trip, reroll keeps the box) and a gate pass.
2. **Turntable** (the piston's move as a turn) -> **aqueduct** with water
   (4.1), with the spout and drain. Then the lava variant.
3. **Shape / mould** (4.2): the cell checker and the clue tile.
4. **Lights Out, memory floor, Simon** (4.5): cheap on what exists.
5. **Pushable block + statue** -> **chess** (knight's path, queens), Sokoban,
   point-the-statues. Mate-in-one from the Lichess set later.
6. **Beams and mirrors** (4.4) on the turntable.
7. **Weight plate** (scales), **water jugs**, **note brick**, circuits.
8. **Temples in the world** (section 5), with the traps for wrong answers
   (MineWiring.md 10, point 8: "traps the world generates").

## 7. Open questions for the user

1. Digging and shooting through a puzzle (2.6): unbreakable temple stone,
   loud-but-allowed, or both by place? (Recommended: both by place.)
2. Solved stays solved (latched) by default? (Recommended: yes, per-kind off.)
3. The aqueduct's answer: real water reaching the basins (a player's own
   channel counts too), or only the tile graph? (Recommended: real water.)
4. Reset: free, or costs something / only from a lever outside the site?
5. Wrong answers: punish (traps) or just nothing happens? Per kind?
6. A hint system (the wrench shows one step of the solution in survival)?
7. Site size: fixed sizes (12, 20, 32 studs) or any? (Recommended: a few
   fixed sizes, so kinds can be swapped between sites of one size.)
8. Chess: statues pushed by the player, or moved by the board (stand + press)?
