# Puzzles in the mine world -- plan

Written 2026-12-01. Steps 1 and 2 of section 6 are built (sections 9, 10); the rest is design.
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

Second round (the user, 2026-12-01): all of section 4 is wanted, and

- **Protected until solved** (2.6). **Solved is for good**: once the door is
  open, nothing done to the puzzle shuts it (2.2) -- may differ by place later.
- **Real water** is the aqueduct's answer (4.1).
- Resets: **not decided** (7).
- The note brick must be solvable **deaf or with the sound off**: subtitles
  (2.7, 4.11).
- Add **sliding puzzles like the parking apps** (Rush Hour / Unblock Me),
  bricks instead of cars (4.14); **pressure plate puzzles** (4.15);
  **room-sized puzzles** (4.16).

Third round (the user, 2026-12-01): puzzle subtitles **on by default**, their
own switch (2.7). The parking board's pieces carry an **arrow**: using one
makes it try to slide out along its arrow (4.14); other sliding things are
dragged or pushed, as each puzzle needs. "Yes please begin": step 1 built
(section 9).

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
- **Latched for good** (decided): once solved it stays solved whatever happens
  to the puzzle after -- pieces knocked out, the basins drained, the site
  blown up; breaking the solve brick itself does not shut the door either
  (the door's record keeps "opened by its puzzle"). A per-site `latch`
  option is kept in the record (default on) so a place can differ later
  (a weight that must *stay* on the plate, a door that shuts behind you).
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

### 2.6 Protected until solved (decided)

This game breaks everything; a puzzle door the player can shoot through is
not a puzzle. **Decided: a puzzle and what it guards cannot be broken until
it is solved.** After that, they are ordinary bricks again.

- **What is protected**: every cell the site generated (its pieces, frame,
  walls), the solve brick, and the **guarded boxes** in the site's record: the
  door, the vault's shell, the chest. A guarded box includes the walls,
  floor and roof around the vault, thick enough (2 bricks) that tunnelling
  round the door through the hillside is not a way in either.
- **What is not**: bricks the player places in the site (a shape puzzle is
  built with them; a player's own water channel is allowed, 4.1) -- the
  site keeps the generated cells, so it knows which are its own. The pieces
  still **move** the puzzle's way (turntables turn, blocks slide); only
  breaking, digging, blasts, the collapse, lava and outside pistons are
  refused.
- **How**: one list of protected boxes per loaded region, CPU side. The edit
  paths ask it before they change a cell: the pickaxe and a shot
  (`MineWorld._mine`), blasts, the collapse survey (a protected brick is an
  anchor: never falls, holds what it touches), pistons (refuse a push into or
  out of it), the water (lava does not burn it). A shot that hits it chips
  nothing and shows a spark / "sealed" mark, so the player learns why.
- **On solve**: the boxes leave the list (latched, 2.2). The next shot or
  pickaxe is a normal edit. The collapse survey runs over the boxes once, so
  anything that was only held by the seal comes down now -- worth knowing
  when building a vault.
- **Creative**: a builder's toggle ("edit sealed sites") so a builder can still
  change a site by hand. Off in survival.
- Old open question 1 (unbreakable stone vs. loud) is settled by this: a
  "loud way in" can still be built on purpose, as an ordinary trap outside
  the guarded boxes.

### 2.7 Every puzzle without sound, and without colour

A puzzle may never need only one sense:

- **Sound** always has a **subtitle** and a **light**. Puzzle sounds that carry
  the answer (a note, a click of the right dial notch, a hollow knock) go
  through the subtitles the game already has (`CalloutHud`, the Options
  menu's subtitles switch) as a line like `[note: Blue -- 3rd]`, and the part
  that made it lights or pulses at the same moment. **Decided: their own
  switch, Puzzle Subtitles, on by default** (Options, Gameplay).
- **Colour** always has a **symbol** too (a shape printed on the stud or
  the tile: circle, triangle, square, star ...), so a red-green colour-blind
  player solves every colour puzzle. Clue murals draw both.
- **Timing** puzzles (Simon, timed runs) have a slower setting.

### 2.8 Puzzle wiring is not the player's wiring (decided)

The user, 2026-12-01: a player must not open a puzzle's door by just giving
it power. So what a puzzle opens is **bound** to its site:

- When a site is made (and whenever wiring near it changes, while it is
  unsolved), the receivers on its channel, and the doors, trapdoors, gate
  tiles, droppers, shooters and receivers touching them or the solve brick,
  get the site's id (`bound`, saved). A gate tile bound brings every gate tile
  touching it (a bridge opens as one -- a player's tile joined to it is bound
  too, so it cannot be used as a way in).
- A bound part takes its power **from its site only**: 15 once solved, 0
  before (`PuzzleSites.bound_level`, read by `MineWiring.power_in`, the
  shooters' and droppers' power, and the receivers in `WiringLinks`). A
  player's lever, wire, wire brick or own transmitter on the same channel
  does nothing to it. RMB will not open a bound door or trapdoor, nor change a
  bound receiver's channel ("[it will not move -- its puzzle holds it]").
- It stays bound after solving: solved for good means the player's wiring
  cannot shut it either.
- A **locked chest** opens only to a puzzle's power: a solved solve brick or
  a bound part beside it. A lever of the player's never opens it.
- What is NOT bound: a door a builder wires from the solve brick by a long
  wire (not touching it). Use the channel, or stand the door beside the
  brick.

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
| **Plate grid** | a site device owning N x M pressure plates with lamps under clear tops | pressure tile, lamp | plate puzzles (4.15), Lights Out, memory floor |
| **Sliding board** | a tile floor whose long bricks slide only along their length | the piston's move along a line, on tiles (no hop) | parking puzzle (4.14), 15-puzzle, crate jam |
| **Sealed mark** | not a part: the protected boxes of unsolved sites (2.6) | the edit paths ask one list | every puzzle |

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

**What it needs, checked 2026-12-12 (`scripts/pawn/pawn.gd`):** a jump is
4.2 m/s at a gravity of 20: 0.44 m, one brick. The walk steps up a brick and
3 cm by itself (`STEP_HEIGHT`), and that step is not kept to the ground: it
runs whenever the body is stopped against a wall, in the air too, so a jump
and a step reach about 0.89 m -- **a block two bricks tall (0.84 m) is
climbed**. The body is 0.525 m across (a stud and a half), so the stud gaps
of a 3-stud grid of 2-stud blocks are not walked through. So Sokoban's
blocks and walls want to be **three bricks tall** (1.26 m), its blocks
**not pullable** (the pull of 13 would make it trivial), on the 3-stud grid.
A player can still build stairs of their own bricks in a site -- a clever
answer, as elsewhere. Built 2026-12-15 (section 21). **Since then the pawn
mantles** (a tap of jump and a ledge grab, 1.68 m), so a crate is climbed
after all. That breaks nothing: a push is judged on the model, and a square
stood on from a crate's top is never behind one (21.7).

### 4.10 Statues and rings

- **Point the statues**: four statues on turntables; turn each to face its
  clue (the symbol on the opposite wall, the sunrise, each other). Check:
  each turntable's quarter.
- **Rings**: three concentric rings of 4x4 turntable segments carrying a
  picture; turn until the picture is whole. Generate: a picture, random turns.

### 4.11 Music

Note bricks under pressure tiles: play the tune from the mural (or one a
sequencer plays once). Needs the note brick and a sound per pitch.

**Solvable deaf or with the sound off** (the user; 2.7). Every note is three
things at once, never only a sound:

- a **pitch** (the sound),
- a **colour and a symbol** on the note brick's stud (Blue circle, Red
  triangle ...), the same on the mural, and
- a **place**: notes run low to high left to right, like a keyboard, and the
  brick's height steps up with the pitch (a staircase of plates).

When a note plays -- the tune shown to the player or the player's own step --
its brick **lights and bounces** a plate, and a subtitle names it:
`[note: Blue circle -- 3rd of 7]`. The tune on the mural is the same
symbols in order. So the puzzle is "repeat this order of symbols", which a
deaf player reads and a hearing player can also hear. A wrong note: a dull
`[clunk]` subtitle and the bricks flash grey.

Harder variants keep the rule: "play it backwards", "play it a step higher"
(the next brick up the staircase), "find the tune" (the notes are scattered
murals round the room, numbered).

### 4.12 Circuits (the wiring as the puzzle)

A broken circuit: a lamp, a few levers, an empty slot or two; the chest gives
exactly one AND, one NOT ... make the lamp light only when the right levers
are on. For players who like the wiring; the truth table is from the seed.

### 4.13 Time of day

A door that opens only when the sun stands right: light sensor -> comparator
(already built), or a site that reads the world clock: "come back at noon".
A clue rather than a puzzle on its own; good as the last step of a temple.

### 4.14 Sliding bricks (the parking-app puzzle) -- the user's

The board of *Rush Hour* / *Unblock Me*, made of bricks: a **6 x 6 board of
smooth tiles** with one gap in its frame (the exit). On it, long bricks lying
flat -- 1 x 2 and 1 x 3 board squares -- each slides **only along its own
length**, forward or back, never sideways, and stops at whatever is in the
way. Slide the **gold key brick** out of the exit.

It fits LEGO exactly: a brick **on smooth tiles slides** (MineWiring.md 6.2),
so the board is a tile floor and the pieces glide on it with no hop.

- **Size**: a board square of 3 studs -> 18 x 18 studs + the frame: the 20 x 20
  site. Pieces 3 x 6 and 3 x 9 studs, a brick tall (one placed brick each, so
  they move whole). A board square of 2 studs (14 x 14) for a small table
  version.
- **Moving a piece** (decided): every piece has an **arrow** on its top,
  along its length. **Use it (RMB) and it tries to slide out the way its
  arrow points**: as far as it can go, stopping at the first blocker (or out
  of the exit, for the key). Its arrow can be turned round by using its other
  end (or shift + RMB), so a piece goes both ways. No drag, no aiming.
  Other sliding things (the 15-puzzle's tiles, Sokoban crates, chess
  statues, the crate jam) are **dragged or pushed, as each puzzle needs**.
- **The board owns its pieces**: one site device holds where each piece is
  (a small array), moves them, and writes the cells. The checker is one
  line: the key piece is at the exit.
- **Generate**: random boards graded by a solver. The board is small (6 x 6,
  up to ~14 pieces), so a breadth-first search finds the fewest moves in well
  under a second on a worker thread (`is_task_completed` next tick, never a
  wait: CLAUDE.md). Keep boards whose answer is at least N moves for the
  difficulty asked. Better still, **a generator in `tools/make/`** writes a
  table of graded boards to `content/base/puzzles/sliding_boards.json` once;
  the seed picks one and mirrors / flips it. Play never waits on a solver.
- **Variants**:
  - **Walls**: fixed 1 x 1 bricks on the board (a pillar can't be moved).
  - **Two keys**, two exits; or the key carries the **spout** -- slide the
    water's channel into line (with 4.1).
  - **Remote board**: the pieces are too heavy to push; buttons on the rim
    move a whole row or column one step, by pistons under the floor.
  - **Room-sized** (4.16): the pieces are crates as tall as you, the player is
    inside the board, and the exit is the room's way out.
  - **15-puzzle**: one square missing, square tiles that slide into the gap;
    the picture on them is the clue mural. Generated by moving the gap from
    the solved picture, so it is always solvable (half of the random
    shuffles are not).

### 4.15 Pressure plate puzzles -- the user's

The pressure tile is built (and creatures press it, MineWiring.md 21). Plate
puzzles are a **plate grid** site device: N x M plates it owns and reads, its
own lamps under clear tops, so 25 plates are not 25 wires. Kinds:

| Puzzle | Rule | Generate / check |
|---|---|---|
| **Light every plate once** | stepping a plate lights it; stepping a lit plate or leaving the grid unlights all; light every plate | a random path through every square of a grid with a few holes (a Hamiltonian path, found by a search from the solution) |
| **Safe path** (memory floor, 4.5) | only the marked path holds; the rest are trapdoors | a random walk across |
| **Hold them down** | more plates than players: put weight on them -- a pushable block, a statue, a dropped item stack, **a lured zombie** | given blocks = plates; check all pressed at once |
| **Order** | step the plates in the order of the clue (numbers, symbols, the order a sequencer lights them) | a random order from the seed |
| **Sum** | each plate shows a number; stand on plates that add up to the target (one person + blocks) | a random subset gives the target |
| **Toggle** (Lights Out on the floor) | a plate flips itself and its neighbours | random presses from all-lit |
| **Timed run** | the first plate opens the door for N seconds (a sequencer); reach it | the distance and N; slower in the accessibility setting (2.7) |
| **Heavy plate** | only enough weight presses it: a weight plate (3) with a threshold | the given blocks' weight |
| **Pair plates** | two plates far apart, pressed at the same time: one by the player, one by a block slid there (4.14, 4.9) or a creature | -- |

Wrong steps fire the site's trap, or only reset the grid, per kind (open
question 5).

### 4.16 Room-sized puzzles -- the user's

A site can be a **whole room**: 32 x 32 or 48 x 48 studs (11 or 17 m),
several bricks high, the player **inside** the puzzle. The site rules are the
same; what changes is scale:

- **Crate jam**: Rush Hour (4.14) with crates as tall as the player, the
  player one of the things in the way. The way out is the exit.
- **Water levels**: a tall room with ledges and doors at several heights;
  valves fill or drain it (real water, still and conserved), the player swims
  up to reach a high door, drains to walk the floor. The order of levels is
  the puzzle; finite water in tanks means you cannot just flood it all.
- **Lava hall**: the aqueduct (4.1) at room size; the troughs are the floor
  you walk on, and turning them sends lava away from your path and onto the
  plates you need dead.
- **Beam hall**: mirrors (4.4) across a hall and up a balcony, the beam over
  several levels.
- **Moving-wall maze**: levers shift wall sections with pistons; each lever
  changes several walls. Generated as a maze plus wall states solved by search.
- **Be the knight**: an 8 x 8 board of 4 x 4 plates; you may only land a
  knight's move from where you stood (other plates drop: trapdoors) -- 4.3
  where the player is the piece.
- **Statue gallery**: statues on turntables (4.10) round a hall, each to face
  its clue somewhere in the room.
- **Crusher corridor**: ceiling pistons on a sequencer; the puzzle is timing
  (with the slower setting, 2.7).
- **The clue room**: the code (4.6) is the room -- the count of lamps, the
  statues' facing, a mural lit only by the beam.

What room size costs, and the rules for it:

- **Stamping**: tens of thousands of cells. Written before the player is near
  (as towns are), a slice per frame, never during play near the player.
- **Moves**: a big piece is many cells -- the piston's limit of 12 bricks and
  4 pushes a tick. A crate of one placed brick is one move; a moving wall is
  kept to a few placed bricks, or moved as one stand-in body and written when
  it stops.
- **Turning the room** itself (a rotating floor of the whole hall) is too much
  rebaking for now; turntables stay at 4 x 4 to 8 x 8 studs.
- **Checking**: still only on change, inside the site's box.
- **Protection** (2.6): the whole room's shell is a guarded box.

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

1. **Site + solve brick (latched for good) + protection (2.6) +
   check-on-change** (`scripts/puzzles/`), **dial**, **locked chest**; the
   first kind: **combination lock** (4.6). Proves: generate in a box, sealed,
   solved, unsealed, saved, the wireless door, the swap. A probe
   (`puzzle_probe`, headless: generate, solve by the solution, check, a shot
   and a blast refused while sealed and allowed after, save round trip, a new
   seed keeps the box) and a gate pass.
2. **Plate grid** -> pressure plate puzzles (4.15) and Lights Out, memory floor,
   Simon (4.5): cheap on what exists, and the subtitles/symbol rule (2.7)
   is built here first.
3. **Sliding along a line on tiles** -> the parking-app board (4.14) with its
   board table from `tools/make/`. The same move gives the pushable block.
   **Built 2026-12-11 (section 13).**
4. **Turntable** (the piston's move as a turn) -> **aqueduct** with real water
   (4.1), with the spout and drain. Then the lava variant.
   **Built 2026-12-12 (section 15).**
5. **Shape / mould** (4.2): the cell checker and the clue tile.
   **Built 2026-12-12 (section 16).**
6. **Statue** -> **chess** (knight's path, queens), Sokoban,
   point-the-statues. Mate-in-one from the Lichess set later.
   **Built 2026-12-12 (section 17); Sokoban 2026-12-15 (section 21).**
7. **Beams and mirrors** (4.4) on the turntable.
   **Built 2026-12-12 on the wiring's lasers (section 18).**
8. **Weight plate** (scales, heavy plates), **water jugs**, **note brick**
   (with its subtitles, 4.11), circuits.
   **Built 2026-12-13 (sections 19, 20).**
9. **Room-sized** (4.16): crate jam, water levels, be the knight first --
   they reuse 3, 4 and 2.
10. **Temples in the world** (section 5), with the traps for wrong answers
   (MineWiring.md 10, point 8: "traps the world generates").

## 7. Open questions for the user

Decided 2026-12-01: 1 protected until solved (2.6); 2 solved for good,
may differ by place later (2.2); 3 real water (4.1).

4. **Reset -- decided 2026-12-11: b + d, built (section 14).** The options were:
   - **a. No reset**: the puzzle can be stuck (water spilled the wrong way,
     a block in a corner) -- bad unless the kind cannot get stuck.
   - **b. A reset lever by the site, free**: puts the pieces back to the
     same start. Simplest, the Great Circle way.
   - **c. Reset costs** something (an item, a wait, or it fires the trap).
   - **d. Reset by leaving**: the site resets itself when no player is near
     for a while (and is still unsolved).
   - Leaning: **b, with d as well** for world temples; the kinds that can be
     stuck (sliding, Sokoban, the aqueduct's water, jugs) need one of them.
     A new puzzle in the same place (reroll) is a builder's tool, not a
     player's.
5. Wrong answers: punish (traps) or just nothing happens? Per kind?
6. A hint system (the wrench shows one step of the solution in survival)?
7. Site size: fixed sizes (12, 20, 32 studs) or any? (Recommended: a few
   fixed sizes, so kinds can be swapped between sites of one size.)
8. ~~Chess~~: decided 2026-12-12, **the board moves it**: RMB a statue to
   pick it up, RMB a square (section 17).
9. ~~Puzzle subtitles~~: decided, their own switch, on by default.
10. ~~Parking board~~: decided, an arrow on each piece; using it slides it out.

## 9. Step 1, built (2026-12-01)

`scripts/puzzles/puzzle_sites.gd` (`PuzzleSites`, static, `w` untyped, the
WiringLinks way), hooked into `MineWiring` at the device table, place, use,
remove, shot, blast, the tick (step 3e, before the links), the look, the
readout and saving. Items in `content/base/data/items/wiring.json`, recipes in
`content/base/data/recipes/wiring.json`, a **Puzzles** group in the wiring
guide (E > Wiring).

- **Solve brick** (`solve_brick`, a gold 2x2 brick, two antennas): placed by a
  player it makes a **site** in front of it: 20 x 20 studs, 12 plates of air
  cleared, a course of stone laid as its floor, and a puzzle of the first kind
  laid on it. It takes a channel no other transmitter or solve brick uses. It
  gives 15 out of every side once solved and its channel sends 15 (the
  receivers on it). RMB / shift + RMB step the antenna colours; the wrench's
  RMB lays a **new puzzle** in the same box (a builder's tool; not once
  solved); the wrench's readout shows kind, seed, sealed or solved and the
  answer. In creative, taking an unsolved solve brick back (wrench, shift +
  RMB) takes its puzzle with it.
- **Combination lock** (4.6), the first kind: 3-5 **dials** (3 + difficulty;
  a placed brick makes difficulty 1: four) in a row 4 studs in, facing the
  solve brick, each with a coloured **symbol** on top (red circle, blue
  triangle, yellow square, green diamond, white cross, purple hexagon: a
  shape for every colour, 2.7), started wrong. A **clue tablet** per dial at a
  random spot in the far part of the site: "BLUE TRIANGLE = 7", or, more
  often the harder the puzzle, "BLUE TRIANGLE is 2 MORE than RED CIRCLE"
  -- always leaning on a dial whose number can already be found, so the
  clues always solve. Same seed, same puzzle. (It read "= RED CIRCLE + 2"
  until 2026-12-22: a player read "= WHITE CROSS - 3" as 3 taken off the
  cross's own dial and thought the lock could not be solved.)
- **Dial** (`dial`): RMB +1, shift + RMB -1, 0-9 round; a subtitle "[click]
  RED CIRCLE dial: 4". Gives its number as power (a builder's own lock can
  read it with a comparator).
- **Clue tablet** (`clue_tile`): RMB reads it out as a subtitle. One a player
  places shows a symbol (RMB steps it); a site's tablets carry their text.
- **Solved is for good** (2.2): the check runs only when a part of the site
  was used; solved, the subtitle "[a heavy click -- the seal opens]", the seal
  lifts, and nothing after shuts it: a dial turned, the solve brick broken --
  the site's channel keeps sending (`MineWiring.puzzle_chan`, merged into the
  links' channels).
- **The seal** (2.6): while unsolved, the site's floor, its parts, the solve
  brick, the receivers on its channel and the door / trapdoor / gate tile /
  dropper / shooter beside them (and beside the solve brick), and a stud of
  **frame** round a door and a course over it, are sealed. Turned away: shots
  and blasts (`MineWorld._land_break_job`, `_break_from_box`), the pickaxe and
  a hand break (`MineBuilder`), a falling group or sand column with a sealed
  brick in it (`ground_collapse.gd`: held whole), pistons ("sealed by a
  puzzle"), taking, shooting or blasting a sealed part (`MineWiring`). A
  player's own bricks in the site break as usual. A refusal says "[sealed --
  solve the puzzle first]" (once in 1.5 s).
- **Locked chest** (`locked_chest`, a chest with iron bands and a padlock):
  will not open ("[rattle -- the chest is locked]") or break until a
  puzzle's power touches it (2.8, since step 2); then it is open for good
  (saved).
  `MineChests.lock_fn`, `PuzzleSites.powered_beside`.
- **Puzzle subtitles**: a line at the bottom of the screen
  (`MineWiring.say`), the Options' **Puzzle Subtitles** switch (Gameplay, on).
- **Saved** with the wiring (`"puzzles"`: each site's record) and on each part
  (`site`, `sym`, `text`); the seal is rebuilt on load.

Not yet: a windowed gate pass (`-- --gate=puzzles`) -- built and probed
headless only, so the look (the symbols, the tablets' text, the gold brick)
has not been seen in a picture; world temples (step 10); a builder's own
"guarded box" (today a builder's vault is guarded through the door's frame
only -- a temple generator will seal its whole shell).

Tests: `tools/probes/puzzle_probe.gd` (headless) -- 88 ok: the site, 120
generated puzzles whose clue texts alone give the answer, the seal (runs
filtered, parts, receiver, door and frame), solving, solved for good, the
subtitles, a new seed, the save round trip, the locked chest, the items.
After the change: `wiring_probe` 201 ok, `inventory_probe` 166 ok,
`inventory_layout_probe` 33 ok, `game_ui_probe` 10 ok. `wiring_traps_probe`
has 3 release-brick failures that are there without this change too (run on
Linux, 2026-12-01; worth a run on the main machine).

## 10. Step 2, built (2026-12-01): plate puzzles, and bound wiring

The user: "continue with step 2", and puzzle wiring kept apart from the
player's so power given to a door does not bypass a puzzle -- section 2.8,
built with it.

`scripts/puzzles/puzzle_plates.gd` (`PuzzlePlates`, static, `w` untyped):
the plate kinds, ticked by `PuzzleSites.evaluate` while unsolved.

- **Puzzle plate** (`puzzle_plate`, a 2x2-stud stone plate with a clear top
  that lights): pressed by anyone standing on it (the player or a creature,
  `MineWiring._pressed`). In a site it does what the site's puzzle says;
  laid alone it is a lit pressure plate (15 out of every side while pressed).
  A step is a plate newly pressed: standing still on one is one step.
- Kinds (all solvable by how they are laid, section 2.4):
  - **lights_out**: a 3x3 / 4x4 / 5x5 grid (difficulty 0-2); a step flips the
    plate and the four beside it; light them all. Laid by pressing 2-6
    plates of an all-lit grid: those presses are the answer.
  - **light_once**: plates where a random walk went over a 4x4 or 5x5 grid
    (Warnsdorff's rule, long walks: at least 60 / 75% of the squares; the
    rest are holes); light every plate, each step beside the last. A lit
    plate stepped on, or a jump, starts again from that plate ("[the plates
    go dark]").
  - **order**: six plates, one per symbol, scattered on a 4x4 grid; a
    tablet lists 4-7 symbols ("1 RED CIRCLE ..."); a right step lights its
    plate ("[chime] RED CIRCLE (2 of 5)"), a wrong one puts them all out.
  - **simon**: four plates with symbols, a tablet saying how; step on one and
    the floor plays a tune: each plate lights in turn and a subtitle names it
    ("[tone 2 of 3] BLUE TRIANGLE") -- solvable deaf or with the sound off.
    Play it back; each round adds a note (3 up to 4 + difficulty); a wrong
    note buzzes and the round plays again. `PuzzlePlates.slow` plays it at
    half speed (not in the Options yet).
  - Solved: every plate lights for good.
- **Kinds**: a solve brick a player places now lays a kind **at random** of
  the five; the wrench's RMB lays the **next** kind, new (so a builder picks
  one by clicking through). `PuzzleSites.place_kind` fixes it (probes).
- **Bound wiring** (2.8): what a site opens listens to the site only.

Not in this step (they need parts from step 3): "hold them down" and "sum"
plates (a block or a statue on a plate -- blocks cannot be laid on a plate
yet), pair plates, the heavy plate, the timed run.

Tests: `puzzle_probe` 135 ok -- step 1's, and: a player's lever beside the
door, a wire to it, their own transmitter on the channel, RMB on the door and
the receiver: none opens it; a bound bridge of gate tiles (and a player's
tile joined to it) stays shut until solved; the player's levers turned off
after: the door stays open; a locked chest is not opened by a lever or a
wire, only by a solved solve brick; lights out (18 puzzles solved by their
presses, a step flips five once); light each once (12 walks solve, a lit
plate or a jump starts again); order (the tablet, a wrong step, solved,
lit for good); simon (three named notes, the plates light, played back round
by round, a wrong note, the slow setting); a plate alone; a plate puzzle
saved; the wrench steps through every kind and round. `wiring_probe` 201 ok,
`inventory_probe` 166 ok; `wiring_traps_probe` the same 3 old release-brick
failures as before (section 9).

Windows check (2026-12-01): `puzzle_probe` 135, `wiring_probe` 201,
`wiring_traps_probe` 113 (0 fail: the 3 release-brick failures are Linux
only), `inventory_probe` 166, `inventory_layout_probe` 33,
`content_packs_probe` 46 -- all pass.

## 11. Later: puzzles in the defense scene too (the user, 2026-12-01)

The mine world (`terrain_test.tscn`) is where puzzles are made to work now.
Later they may be changed to work in `defense.tscn`, which has **no
destructible terrain** and no `MineWiring` (its ghosts and builds are its own,
`scripts/defense/`). So, while building the next steps, keep the two halves
apart:

- **Portable**: a kind's generator and checker (`_make_*`, `_check_*`), its
  seed, the plate logic (`PuzzlePlates`), the subtitles, the solved-for-good
  latch. These should need only "lay these boxes", "a device here", "is this
  plate pressed", "say this" -- calls a defense host could answer too.
- **Mine-world only**: the seal (2.6) -- in a scene where nothing breaks it
  is not needed; the solve brick clearing and levelling ground (9); bound
  wiring (2.8) and the receivers/doors it binds; the collapse survey hooks.
- Today `PuzzleSites` / `PuzzlePlates` reach everything through `w` (the
  wiring: `w.devices`, `w.sites`, `w._add_box`, `w.lay_fn`, `w._mat`,
  `w._show_device` ...). A defense host would offer that same small surface,
  or the kinds move behind a narrower one first. Decide when the defense
  work starts; until then, new kinds should not reach past `w` into
  `MineWorld` or `BrickTerrain` directly.

## 12. The windowed gate (2026-12-01)

`-- --gate=puzzles` (`scripts/puzzles/puzzles_gate.gd`, preloaded by
`mine_world.gd`) runs the puzzles in the real mine world, the player's way:
the builder's RMB lays the solve brick, a receiver + door + locked chest +
the player's own lever behind it, then a real shot, a pickaxe, a blast and a
shot at the door (all refused, the "sealed" subtitle shown), standing on
plates (lights out flips its cross, three steps of light-once light three,
simon plays a named note), the wrench through every kind, a tablet read out,
and the dials turned with RMB to solve it (door open, chest unlocked, seal
gone). 43 checks; it clears a 64 x 52 stud patch and fells the trees on it.

Pictures, `user://dev/puzzles_*.png`: lights_out (+ _step), light_once
(+ _lit), order (+ _tablet), simon (+ _playing), combination, dials, tablet,
sealed, solved, door_chest, icons.

What the pictures showed:
- Looks as meant: the gold brick and its antennas, dial numbers and symbols,
  tablet text (readable close up), the plate glow, the subtitles, the item
  icons (padlock bands on the locked chest).
- **Fixed**: the subtitle line sat on the hotbar's upper row; it is now just
  over the hotbar's caption line (`MineWiring.set_hud`, from `HotbarHud`'s
  sizes).
- **Fixed**: rocks and grass tufts (the terrain's scatter, not the detail
  layer) stood on a site's levelled floor -- one on the middle of the plate
  grid. The scatter now keeps to ground as generated, as the detail layer
  does (TerrainRegions.md 14.2), and `_level` clears the floor's course
  before laying it, so every floor cell is an edit even where the ground was
  stone at that height already.

## 13. Step 3, built (2026-12-11): sliding bricks, the pushable block, weighing plates

The handoff: "continue with step 3" -- the parking board (4.14), the
pushable block that comes with it, and the plate kinds that were waiting
for it (section 10, "Not in this step").

**Pieces are devices, not placed terrain bricks.** A piece is a wiring
device (`slide_piece` 3 x 6 studs, `slide_piece_long` 3 x 9, the gold
`slide_key` 3 x 6; a brick tall; laid along its facing, which is its
arrow). Why: RMB already reaches devices, a device has its collider and its
look, the seal already covers a site's devices (2.6), and a move is a
device laid again (`PuzzleSites.relay`: the same record, the same place in
its site's parts, its look gliding there) -- no terrain rebake per slide, and
it keeps the kind portable to the defense scene (11: "a device here"). The
board floor is the site's own stone course; the pieces never touch the
ground's studs, so no tile floor is needed for them to glide.

- **The board** (`scripts/puzzles/puzzle_slide.gd`, `PuzzleSlide`): 6 x 6
  squares of 3 studs inside a frame of stone a course high, one square of
  the frame left open at the key's row on its exit side. The site owns its
  pieces: `s.data.pieces` = `[i, j, length, axis]` each (piece 0 the key),
  the devices are laid from it, a slide moves both. Checker: the key at the
  exit.
- **Moving a piece** (decided in 4.14): RMB slides it the way its arrow
  points **as far as it goes** -- to the board's edge, another piece, or in
  the world the frame, anything laid on the board, someone standing there.
  RMB on its **back end** turns the arrow round and slides it that way
  (`PuzzleSites.use_at`, the builder's hit point); **shift + RMB** only turns
  the arrow. A blocked piece says `[thunk -- it will not slide that way]`.
  A piece laid alone (no site) slides stud by stud over open ground, up to 24
  studs, to the first thing in its way or the edge of what holds it up.
- **The boards**: `tools/make/make_sliding_boards.gd` writes
  `content/base/puzzles/sliding_boards.json` (`ContentPacks.resolve`: a mod
  can ship its own). The game's move is not classic Rush Hour's -- a piece
  cannot stop half way -- so the boards are searched with **the game's own
  move**: random boards, everything reachable from each, then backwards from
  the boards with the key out (the move does not undo itself, so on the
  reversed edges) to every board's fewest moves; kept is the reachable
  board that needs the most, with its answer. Graded `PuzzleSlide.GRADES`:
  difficulty 0 = 4-9 moves, 1 = 10-17, 2 = 18+. The seed picks a board of
  its grade and mirrors and/or flips it (the exit moves with the key).
  Play never runs a solver.
- **Pushable block** (`push_block`, `scripts/puzzles/puzzle_blocks.gd`,
  `PuzzleBlocks`): a 2 x 2 stone block a brick tall. RMB pushes it a step
  (3 studs, the plate grids' pitch) away from the player, along the side the
  player stands at; **shift + RMB pulls it a step towards the player** --
  so a block in a corner is never stuck (no reset needed for blocks) -- but
  not onto them (`[step back to pull it]`). It steps up onto a puzzle plate
  or a pressure tile and down off one; its weight presses them
  (`PuzzleBlocks.weighs_on`, in `MineWiring._pressed`). Not into ground, not
  where nothing holds it up (`[it will not budge]`).
- **Hold them down** (`hold_down`, PuzzlePlates): 2-4 plates (2 +
  difficulty) and as many blocks on a 4 x 4 grid; every plate pressed at
  once solves it (blocks, or the player on one).
- **Sum** (`sum`): 5-7 plates with numbers 1-9 cut into them, 2-3 blocks, a
  tablet "WEIGH THE PLATES TO n": the pressed plates must add up to n and
  stay so for a second (`PuzzlePlates.HOLD`: a walk across is not an
  answer). The target is a few plates' sum (the player on one, a block on
  each other), never one plate's number alone nor all of them.
- **Solvable by construction (2.4)** for both: the blocks start on grid
  squares without a plate, and a plan of single pushes (each from the free
  square behind the block, onto a free square ahead) that brings a block
  onto each plate that needs one is found when the site is laid
  (`PuzzlePlates.plan_pushes`); a layout with none is laid again. The plan
  is the answer (the wrench shows it).
- **Kinds**: `PuzzleSites.KINDS` now ends `... simon, sliding, hold_down,
  sum`; the wrench's RMB steps through them (sum -> combination).
- Items and recipes for the four parts, in the wiring guide's Puzzles group,
  with icons.
- **Fixed on the way**: a plate puzzle loaded from a save stopped the tick
  (a plate's `down` was not saved; now read as up).

**Not built (decisions for the user):**
- ~~Reset~~: built, section 14. Was: **Reset of a stuck puzzle** (7, question 4). The board can in principle
  get stuck: a piece slides as far as it goes, so a move cannot always be
  undone, and a board from which the key never gets out may be reachable.
  Measured (2026-12-11, every 6th table board, the 60 boards a player
  reaches first from each): none was a dead end -- rare near the start, not
  proven absent. The blocks cannot get stuck (the pull). Leaning stays b + d (a free reset lever by
  the site, and a reset when no one is near for a while); asked, not built.
- Walls on the board (fixed 1 x 1 pillars), two keys, the remote board, the
  room-sized crate jam (4.14 variants); pair plates, the heavy plate and the
  timed run (4.15).

Tests: `puzzle_probe` 180 ok -- step 1's and 2's, and: the board table (every
grade has boards; every answer, played with the game's move, brings the key
out in exactly its graded moves; a search finds none shorter; mirrored or
flipped still solves), 24 boards laid in the world over every difficulty
(unsolved, every piece's device where the board says) solved by RMB with
shift + RMB to turn arrows, a blocked piece, someone in the way, the back
end aimed at, the seal, save and load (and solved after), a lone piece on
open ground and against a lever; the block (push, a pull refused onto the
player and allowed when they step back, up onto a plate and pressing it,
off again, a pressure tile, not into ground); 24 hold-down and 24 sum
puzzles solved by their plans, not before the last push, a sum only when
held. `--gate=puzzles` adds the board, its answer played with the builder's
RMB short of the last move, pushes from behind with the player standing
there, the sum's numbers; pictures `puzzles_sliding*.png`,
`puzzles_hold_down*.png`, `puzzles_sum*.png`. Gate passes (2026-12-11).

What the pictures showed: arrows, the gold key, the frame's gap, blocks on
the grid and the plates' numbers look as meant. Fixed after: KEY sat under
the arrow's shaft (now beside it); a 6 and a 9 read alike from the far
side (now "6." and "9.").

The gate itself, after main's new generator (2026-12-11): gravel from
higher ground came down on the cleared patch where the locked chest goes
(the patch is now cleared 180 plates up, and the spot behind the solve
brick cleared again just before); and the pickaxe, swung from the
picture spot, took a detail piece on its ray instead of the floor (it now
stands over the floor cell looking down).

## 14. Reset (2026-12-11): the free lever, and a site left alone

The user picked 7 q4 options **b + d**: "yes please" to a free reset lever
plus a site that resets itself when no one is near.

- **Reset lever** (`reset_lever`, a stone post, a red-knobbed handle, RESET
  on both faces): every site lays one beside its solve brick (its left, or
  its right when the left is taken), sealed with the puzzle. RMB: the puzzle
  is laid again **as it started** -- the same kind and seed, the floor
  levelled again (so bricks a player put on the board go too), every part
  back: board pieces, pushed blocks, turned dials, lit plates. Free, as
  often as wanted; "[a deep rumble -- the puzzle sets itself back]". Once
  solved it does nothing ("[click -- it stays solved]"). A lever of no site
  says so. `PuzzleSites.reset`.
- **Left alone** (`_tend_reset`, every tick): a site that was **played**
  (`moved`: a piece slid, a block pushed, a dial turned, a plate stepped on)
  and is unsolved resets itself once the player has been more than
  `AWAY_M` (24 m) from it for `AWAY_TICKS` (600 ticks = 60 s). It waits
  until the player is within `LOADED_M` (96 m) again so its ground is
  loaded. A site never played never resets. `moved` is saved; the countdown
  starts again after a load. While a site waits, the wiring keeps ticking
  (`PuzzleSites.waiting` in `MineWiring._live`).
- Item, recipe, wiring-guide entry, icon.

Tests: `puzzle_probe` 200 ok -- every kind lays its lever, sealed; a played
board reset by RMB is back as it started and its answer still solves it;
free and again; not once solved; a pushed block and a turned dial come back;
left alone: never played -> no reset, a player near -> waits, gone 59 s ->
not yet, 60 s -> reset, too far to be loaded -> waits, back in range ->
resets, saved part way -> still played after a load. `--gate=puzzles`
passes with RMB on the lever after the board is played (picture
`puzzles_reset_lever.png`).

## 15. Step 4, built (2026-12-12): the aqueduct, water and lava

The user: "please continue" -- step 4 of the build order (section 6).
`scripts/puzzles/puzzle_aqueduct.gd` (`PuzzleAqueduct`), kinds `aqueduct`
and `lava_aqueduct`.

- **Layout** (4.1, a size down): a **4 x 4 grid of 4-stud tiles** inside a
  stone **rim** two studs wide (4.1 drew 5 x 5 with no rim; the rim keeps the
  water in the 20 x 20 site). Each tile: a channel two studs wide walled a
  brick high in **sandstone** (on the stone floor: the channels read from
  above; their height says it too), a straight, bend, T or cross. A
  **spout** notch in the rim's left side, **2 basins** (3 at difficulty 2):
  a notch in the rim's inner stud with a pit a course deep under it.
- **Turning** (4.1's turntables, without a device): **RMB on any brick of a
  tile** -- its walls or its channel's floor -- turns it a quarter right;
  shift + RMB left (`PuzzleSites.use_cell`, asked by the builder before a
  brick is placed). The walls are placed bricks turned by the wiring's own
  mover (`w._move` with a turn, MineWiring.md 37: the stand-in swings).
  Not while someone stands in the tile ("[step off it to turn it]") or
  something that is not its own is in it (a brick of the player's: "[it
  will not turn -- something is in the way]"; the reset lever clears it). A
  quick second click lands the first turn at once.
- **The water** (decided 2026-12-01: real water). A single spout's water
  runs only **5 studs** (MineWater.md 4.1, `flow_level`), not across 16. So
  the site keeps a **SOURCE in every channel cell joined to the spout**:
  as tiles turn, channels fill or run dry as far as they are joined, and the
  water spills on into the basins' pits as real flowing water. The lava
  variant pours lava (a picture: lava in the channels). A floor off the
  course is raised to the next one (water lives in courses).
- **Check**: every basin joined to the spout through the channels -- the
  site's model, CPU only (`reach`). This is the one departure from 4.1,
  which read the basins' fluid sensors: a player's own channel or a bucket
  poured into a basin does not solve it. Real water is still what the
  player sees reach the basins.
- **Generate** (solvable by construction, 2.4): a random spanning tree of
  the grid from the spout's tile (Prim's); the paths from it to each basin
  give their tiles' pieces; the other tiles get decoys; every tile turned at
  random, never already solved. The answer: the turns each path tile
  needs (`s.data.turns` their sum).
- **Reset**: the lever and the self-reset (14) take the site's sources and
  lay it as it started; a new kind there (the wrench) takes them too.
- Not built: the drain gate tile (4.1's reset parts: the reset lever does
  it), a piece turned only while a lever is on, row turners, water wheels,
  mixing lava and water as a puzzle (the channels of one kind hold one
  fluid).

Tests: `puzzle_probe` 215 ok -- 36 aqueducts (water and lava, every
difficulty) laid unsolved with walls where the model says and water (a
probe's own fluid) in exactly the joined cells, turned by RMB on their cells
by their answer -- walls and water following every turn -- and solved;
right then left; the floor turns it; someone in it, a player's brick in it;
sealed; saved and loaded; reset; the next kind takes the water; a floor off
the course. `--gate=puzzles` lays the aqueduct and the lava one (pictures),
then a second solve brick's aqueduct solved by the builder's RMB on its
tiles' bricks, and **real water stands in every basin's pit**
(BrickFluid.cell_info); pictures `puzzles_aqueduct*.png`,
`puzzles_lava_aqueduct.png`. The gate's first run found the quick second
click refused mid-swing (fixed above).

## 16. Step 5, built (2026-12-12): shape / mould

The user: "next please". `scripts/puzzles/puzzle_shape.gd` (`PuzzleShape`),
kind `shape`.

- **Frame**: N x N studs (6; 8 at difficulty 2) in the middle of the site,
  ringed by an inlay of dark stone in the floor's top plate (flush: nothing
  to trip on, nothing the checker reads).
- **Mural**: a clue tablet at the site's far end facing the solve brick, the
  shape raised in gold on a dark face, centred; its right is the site's
  right, its top the far end. RMB reads "BUILD THIS SHAPE IN THE FRAME, ONE
  BRICK HIGH. ANY TURN WILL DO." (or "TURNED AS SHOWN.").
- **Check** (CPU, `w._solid`): the frame's studs with a brick on the floor
  (the course's bottom plate solid) are the shape's studs -- moved anywhere
  in the frame, and nothing else on that course. What stands on top does not
  count. Difficulty 0-1: any of the 4 turns; 2: as shown. Never mirrored. No
  colour (2.7). It runs when the ground in the site changes:
  `MineWiring.check` (every terrain edit) calls `PuzzleSites.ground_changed`,
  which marks the site dirty -- and played, for the self-reset (14).
- **Generate**: a random polyomino grown stud by stud (connected): 4-5 studs,
  6-8, 9-12 by difficulty. The answer (wrench): those studs.
- The frame's studs are the player's (not sealed); the floor under them is.
  The reset lever (14) clears a half-built shape (the site is levelled).
- Not built: keyhole, pieces given (tangram), mirror shape, rebuild what you
  saw, 3D stacks, colour that matters (4.2 variants).

Found and fixed on the way:
- **The ground under a solve brick was not sealed** (2.6 protects the
  brick): the gate's blast dug it out, leaving the brick hanging. The course
  under an unsolved site's solve brick is sealed now (`reseal`).
- **Aqueduct water left behind** (15): taking the sources left the water
  running from them, which turns still and spreads (MineWater.md 4.1.6). Now
  a drain takes every fluid cell in the site's channel and pit courses, and
  a refresh takes the water standing in tiles cut off.

The gate, 2026-12-12: the spawn of main's new generator sits under a
**generated lake's top**; the lake's water is not stored until a cell is
disturbed, and the aqueducts' water woke it and filled the patch. The gate
now moves its patch along +x until no lake stands over it
(`BrickFluid.lake_top`; it moved 9 times), lays the patch's stone 8 courses
deep, and re-lays the ground under the first site before laying the shape
puzzle there (its own blast had dug under that sealed floor, which fell when
the seal lifted -- 2.6 working).

Tests: `puzzle_probe` 226 ok -- 24 shapes (the mural carries the shape, not
solved a stud short, solved built in the frame), turned (0-1 yes, 2 no
unless the turn is the same shape), a stud more, the frame not sealed and
the floor under it sealed, building counts as playing, saved, the reset
lever clears it, built moved to the frame's far corner with a second course
on top solves it; the ground under a solve brick sealed. `--gate=puzzles`:
the wrench lays a shape (pictures `puzzles_shape.png`,
`puzzles_shape_mural.png`), then the first site is taken away and a shape
puzzle laid there is built through the terrain's own edit path: a stud
short not solved, whole solved (`puzzles_shape_building.png`,
`puzzles_shape_solved.png`); the floor dry where the aqueducts were.

## 17. Step 6, built (2026-12-12): statues -- knight's path, queens, point the statues

The user: "please continue", and picked how a chess statue moves (7 q8):
**the board moves it**. `scripts/puzzles/puzzle_statues.gd`
(`PuzzleStatues`), part `statue` (2 x 2 studs, two bricks tall, on a
plinth: a knight, a queen, or an idol with a gold arm pointing to its
front), kinds `knight`, `queens`, `point`.

- **Moving**: RMB a chess statue to pick it up (it rises a little and
  glows); RMB a square of the board's floor (`PuzzleSites.use_cell`) puts it
  there if its piece may go there; RMB it again sets it down where it is. A
  refused square leaves it held, to try another (a load keeps it held). An
  idol turns instead: RMB a quarter right, shift + RMB left, on its square.
- **Knight's path**: an 8 x 8 board of 2-stud squares (6 x 6 at difficulty
  0). Safe squares stone, the others **sunk a plate** into dark stone
  (height, not only colour: 2.7), the goal gold. Knight's moves only ("[a
  knight moves in an L ...]"); landing on a sunk square sends it back to its
  start. Generated as a random knight's walk (3 / 5 / 7 moves) made safe,
  plus decoy safe squares; laid again if the decoys give a short cut. The
  answer: the fewest moves over the safe squares (a search).
- **N queens**: an n x n chequered board (5, 6, 8), one queen fixed to it
  (two at difficulty 2, dark, "[it is fixed to the floor]"), the others on a
  bench before it. Place them all with no two in a row, column or diagonal;
  a queen goes to any empty square (the board lifts it: the placing is the
  puzzle). Generated from a random answer (a search), the fixed ones taken
  from it.
- **Point the statues**: 3 / 4 / 6 idols in a row, each with a symbol on its
  plinth; a tablet with a symbol in the middle of each of the site's four
  sides. Turn each idol to face the tablet with its symbol.
- Item, recipe, wiring guide, icon (a knight).
- Found on the way: **obsidian draws magenta** on the ground (the terrain
  shader has no texture set for it); the sunk squares use dark stone.

**Not built: Sokoban** (4.9). With the pull (13) a block never sticks, so
Sokoban needs blocks that cannot be pulled -- easy -- but also a player who
cannot simply jump or climb over a block a brick tall, or step round it
through the gaps; that needs a look at the player's jump and step heights
first (taller blocks, or walls), not guessed here. Mate in one, guard the
board, rings: later.

Tests: `puzzle_probe` 249 ok -- 54 statue puzzles (each kind, every
difficulty) laid unsolved and solved the player's way (RMB statue, RMB
square; RMB idols); the knight's answer is the fewest moves; a non-L move
refused; a sunk square sends it back; sunk squares are lower; statues
sealed; a fixed queen will not lift; a taken square refused; saved and
loaded (queens still queens, the fixed one fixed, the held one held) and
solved after; an idol right then left as it was; four tablets with symbols.
`--gate=puzzles` passes: the wrench lays each kind, the knight is walked by
the builder's clicks to a move short of the gold, a queen lifted and set
down, an idol turned (pictures `puzzles_knight*.png`, `puzzles_queens*.png`,
`puzzles_point*.png`). The gate's "no aqueduct water left" check now counts
only sources and still water: a spring's running water beyond the site had
reached one corner (the world's, not the puzzles').

## 18. Step 7, built (2026-12-12): mirrors, on the wiring's lasers

The user: "please check the things for sokoban then build step 7" (Sokoban:
4.9 has the findings). While this step was under way the wiring area merged
its own **laser, mirror and laser receiver** (`WiringLaser`, MineWiring.md
42.4: 1 x 1 parts, a mirror "/" or "\" that RMB flips, a receiver lit while
a beam ends on it, a body cuts the beam, glass passes it). A second set of
beam parts would have been a duplicate, so the puzzle is laid with theirs
and this step adds only the site kind: `scripts/puzzles/puzzle_mirrors.gd`
(`PuzzleMirrors`), kind `mirrors`.

- **Board**: an 8 x 8 grid of points two studs apart; a laser before its
  near row shining in, a receiver where its path ends; two of each at
  difficulty 2 (paths never share a point).
- **Generate** (2.4): straight runs of 1-3 points and 2-4 quarter turns from
  each laser, a mirror at each turn set to turn the beam the path's way,
  decoy mirrors off the paths (2 / 3 / 5); every mirror flipped at random,
  never laid solved. The answer: each path mirror's setting.
- **Check**: every receiver of the site lit at once. The wiring traces the
  beams every tick, so a mirrors site is checked every tick; a flip (the
  wiring's own RMB) counts as playing it, for the self-reset (14).
- What 4.4 asked that is not here: mirrors on turntables (a flip is the
  wiring's mirror), catchers in a colour order, a beam through rings.

Tests: `puzzle_probe` 260 ok -- 24 mirror puzzles (every difficulty: one or
two lasers and receivers) laid unsolved and solved by RMB on their mirrors;
all but the last mirror right is not solved; someone standing in the beam
keeps it unsolved, stepping out solves it; a flip counts as playing; the
parts sealed until solved; saved and loaded, solved after. Checked over 120
seeds: with the last path mirror wrong no decoy ever routes the beam to a
receiver. `--gate=puzzles` lays it (pictures `puzzles_mirrors.png`,
`puzzles_mirrors_beam.png`), sets every mirror right by RMB but the last --
made wrong first: righting the others first can pass a moment with all of
them right, which solves the site for good (the gate's first run did) --
and the beam is drawn and does not end on the receiver.

## 19. Step 8, built (2026-12-13): jugs on weight plates, the note brick

The user, 2026-12-12: merge weight plates and jugs -- "based off the weight
on a plate is how much power the plate outputs", a jug half full for a
little power, full for all, **players give half power**, weights as a code;
sand jugs too. The note brick: the basics, one procedural sound, "play note
when powered and buzz when continually powered".

- **The weight plate is the wiring's** (`WiringSense`, MineWiring.md 42.2,
  already merged: a stud square giving 0-15 by the weight on it, a dropped
  stack 1). Two small changes there: a body now weighs **7** (half of 15;
  was 5 -- the user's call), and a part standing on it counts by its own
  weight (`PuzzleWeights.on_top`; a pushable block or a statue as a body, as
  before). `wiring_medium_probe`'s two body checks now read the constant.
  Its comparator tip still holds (two bodies 14 >= 10, one 7 < 10).
- **Jug** (`jug`, a stud square, a brick tall; `scripts/puzzles/
  puzzle_weights.gd`): water or sand by halves -- RMB with a bucket pours a
  brick of water in (three of its nine tiles), RMB with sand puts one in
  (used up), shift + RMB tips it out; never both. Weighs: empty 1, half
  water 5, full water 9, half sand 8, full sand 15 (and it shows the figure
  and W / S over it: 2.7). It stands on the ground or on a plate. The
  builder hands the part the item in the hand and takes back what it used
  (`PuzzleSites.use_hand`, `hand_result`).
- **Site "weights"**: 2 / 3 / 4 weight plates in a row, a jug on each but
  perhaps one left bare for the player ("STAND HERE"), the wiring's number
  display beside each showing its weight, a tablet behind it with the
  weight it wants; a well (a water source in a pit) and a heap of sand to
  dig. Weigh every plate to its number at once and hold it a second. The
  player brings a bucket (the tablet says so). Generated from a chosen
  filling (2.4).
- **Note brick** (`note_brick`, `puzzle_note.gd`): reads the power at its
  sides like a lamp. Power on: one bell-like note (660 Hz and its octave,
  a fast strike, a long fade), its top lights and bounces, "[note]". Kept
  on: after a second, a buzz (a low 110 Hz rasp) every second, "[buzz]".
  Both sounds are made in code (AudioStreamWAV), one pitch.
- Not built: tunes (4.11), circuits (4.12: asked the user what they want).

Tests: `puzzle_probe` 294 ok -- a plate's levels (nothing 0, a body 7, a jug
1 / 5 / 9 / 8 / 15, a block 7, at most 15), the jug from a bucket (3 tiles
a half, the bucket left with less, too little refused) and sand (one used),
never mixed, full is full, tipped out, saved; 24 weights sites solved by
their plan the player's way, not before a second; the well's water and its
reset; the note brick (a note on, buzzes held on, quiet off, a note again);
the wiring's and the jug's body weight agree. `wiring_medium_probe` 81,
`wiring_parts_probe` 115, `wiring_probe` 201, `wiring_traps_probe` 113 ok.
`--gate=puzzles`: a jug filled from a real bucket by RMB reads 5 on its
plate, tipped out and sand put in 8 (`puzzles_weights*.png`); a note brick
on a lever plays and then buzzes (`puzzles_note.png`).

## 20. Circuits, built (2026-12-13): read the circuit, fix the circuit

The user picked from four ideas (19's message): "read the circuit" first,
then "fix the circuit" ("yes please" to that order). Timing locks and
weigh-and-compare are still ideas. `scripts/puzzles/puzzle_circuits.gd`
(`PuzzleCircuits`), kinds `circuit_read` and `circuit_fix`, laid with the
wiring's own levers, cables, AND / OR / XOR / NOT gates and a lamp.

- **The circuit** is a tree: 3 / 4 / 5 lettered levers (a tablet with A, B,
  C ... below each), gates over them, the lamp at the far end. A gate faces
  the far end; a two-input gate reads its left and right sides, a NOT its
  back. Each output's wire runs up and across to the input it feeds, laid
  so that no two wires touch (one net each) and nothing sits at a gate's
  unused side. A legend tablet names the gates by colour.
- **Read**: switch the levers so the lamp lights. Generated so the lamp is
  dark with every lever off and lit for between one and a quarter of the
  settings; solved when the levers' settings make the circuit true.
- **Fix**: one socket (two at difficulty 2) -- a two-input gate on a gold
  inlay whose gate RMB changes (AND -> OR -> XOR); a tablet names the
  settings the lamp must light for ("ABC / BD ONLY"). Wrong to start with;
  solved when the circuit lights for exactly those, every setting.
- **The check reads the model** (the levers, the sockets' gates), not the
  lamp: a wire cut, or a player's own wire to the lamp, neither cheats nor
  breaks it; the lamp shows the circuit working. A sealed gate or lever is
  not turned by the wrench any more ("[it will not move ...]": a turned
  gate would break its circuit), and the parts cannot be taken until it is
  solved.
- Colour is how the gates are told apart (the wiring's look), so the legend
  says the colours; the wrench names each gate too. Worth a symbol on the
  gates one day (2.7).

Tests: `puzzle_probe` 304 ok -- 30 circuits (both kinds, every difficulty)
laid so the REAL lamp, the wiring's gates ticked, lights for exactly the
lever settings the model says, every setting thrown by RMB; read: dark with
the levers off, its lit setting solves it; fix: solved by setting its
sockets by RMB; a sealed gate not turned by the wrench; a socket's gate
changed by RMB; saved and loaded, solved after. `--gate=puzzles` lays both
(pictures `puzzles_circuit_*.png`): a lever thrown by the builder's RMB, the
lamp as the logic says; a socket clicked to the next gate.

## 21. Sokoban and the room puzzles (from 2026-12-15)

### 21.1 What the user decided (2026-12-15)

Asked what comes after step 8 and the circuits:

- **Sokoban first**, then step 9's room puzzles. The circuit ideas
  (timing lock, weigh-and-compare, 20) wait.
- **Crate jam: you are the key.** No gold crate: you stand inside the board
  and walk out of the exit, pushing crates from their ends.
- **Be the knight: jump, and the rest drop.** When you land, every square
  that is not a knight's move away drops open; you run-jump (the gap is
  about 1.4 m) to a safe square.
- **Water levels: puzzle sluices.** Site-owned gates move real water fast (a
  course in a few seconds); the water is still conserved.

### 21.2 The plan: one merge each

1. **Sokoban** (21.3), a 20-stud site.
2. **Room sites and be the knight.** Each kind gets its own site size and
   clearance (`size_of`, `clear_of`); room kinds share one fixed room size,
   36 studs (7 q7: kinds swappable within a size). A room lays a shell:
   walls 4 bricks tall with an entrance by the solve brick, one guarded box
   (2.6). A placed solve brick lays only 20-stud kinds; rooms come from the
   wrench (and later temples). The knight room: 8 x 8 knight tiles of 4 x 4
   studs (a trapdoor-like device) over a pit 2 bricks deep; on a landing
   every tile not a knight's move away opens; a bad landing drops you; in
   the pit the board stays open until you climb back to the entrance.
   The knight room goes first of the three because it is the simplest:
   it carries the room plumbing, and each later step adds one new thing. **Built 2026-12-16 (21.4).**
3. **Crate jam**, a 36-stud room: 6 x 6 squares of 5 studs, crates 5 x 10 and
   5 x 15 studs, 4 bricks tall, pushed from the square behind an end, as far
   as they go. A table from `tools/make/make_crate_jam.gd` whose solver
   counts the player as a piece; solved when you stand on the exit square.
   **Built 2026-12-16 (21.5)**, with one change: a push moves a crate one
   square, not as far as it goes (21.5 says why).
4. **Water levels**, its design shown to the user before it is built: a
   chamber with ledges at several heights, tanks and a cistern of real still
   water, lever-worked sluices, the player swimming up; generated by a
   search over the vessels' water, the heights reachable and the levers.
   **Built 2026-12-16 (21.6)**, judged on the water, not on heights (a room
   cannot keep the pawn from any height).

### 21.3 Step 1, built (2026-12-15): Sokoban

4.9's findings set the rules: crates and walls **three bricks tall** (a
jump and a step reach 0.89 m), **no pulling**, on the
3-stud grid. `scripts/puzzles/puzzle_sokoban.gd` (`PuzzleSokoban`), kind
`sokoban`, part `sokoban_crate`.

- **The board**: 6 x 6 cells of 3 studs inside a wall a stud thick and three
  bricks tall, with an **entrance** gap a cell wide in its near side (a
  column away from the solve brick and its lever). Inner walls are whole
  cells, as tall. The targets are **gold inlaid** in the floor's top plate,
  flush (the knight's goal's gold ore). Walls and floor are sealed (2.6).
- **Stone crate** (`sokoban_crate`, a 2 x 2 stone block three bricks tall, a
  dark band a brick up and a brick from the top): it stands in its cell's
  near corner, so between crates and walls there are 1-stud gaps the player
  (1.5 studs across) cannot pass. **RMB pushes it a cell, only from the cell
  right behind it** (standing beside it is behind it for a push across);
  anywhere else "[push it from right behind]". Shift + RMB never pulls
  ("[it is too heavy to pull]"). Into a wall, a crate, a brick of the
  player's or someone standing there: "[it will not budge]".
- **Never shut in**: a push that would leave the player unable to walk back
  to the entrance is refused ("[it would shut you in]"). Pushes only ever
  move a crate away from the player, but one can still close the last way
  round; with this rule nobody is ever walled into the board. A crate alone
  (no site, or its site solved) is pushed a step away like a pushable
  block, never pulled.
- **The levels** come from a table, as the sliding boards do:
  `tools/make/make_sokoban.gd` writes `content/base/puzzles/sokoban_levels.json`
  (`ContentPacks.resolve`). Random walls (3-10, every free cell joined) and
  2 or 3 targets; from the solved board every board reachable by **pulls**,
  each the exact undoing of a legal push under the game's rules (the
  player's place is the entrance's region, so the state is the crates
  alone), with its fewest pushes; kept the farthest, at most one crate
  starting on a target, with its answer. 120 levels, 40 a grade
  (`PuzzleSokoban.GRADES`: 4-9, 10-17, 18+ pushes; the hardest 30), made in
  about 5 seconds. The seed picks one of its grade and may mirror it. Play
  never runs a solver.
- **Check**: every target holds a crate, from the model (`s.data.crates`).
  The wrench shows the answer ([crate, way] pushes). The reset lever and the
  self-reset (14) set a stuck level back.
- The rules (`why_not`, `region`, `solve`, `play`) are on cell numbers and
  shared by the game, the maker and the probe.
- Small changes on the way: `PuzzleBlocks._fits` takes the block's own size
  (the crate is taller), `PuzzleBlocks.build` takes a colour, a crate on a
  plate presses it (`weighs_on`). Item, recipe (20 stone), guide entry and
  tip; the icon is the block's.

Tests: `puzzle_probe` 332 ok (304 before; 3 of them the circuit wires: kept on
the site, the same after a reset, none left by the next kind) -- the table (every answer, pushed
by the game's rules, solves its level in its graded pushes; a search finds
none shorter; mirrored still solves); the rules (shut in, blocked, nowhere
to stand behind, a legal push); 24 levels laid in the world over every
difficulty (walls where the model says and three bricks tall, the entrance
open, crates where the model says), solved by RMB from right behind, not
before the last push; a crate sealed, the walls sealed; from a diagonal
refused, never pulled; saved part way and loaded, the rest of the answer
solves it; the reset lever puts the crates back; a crate alone pushed, not
pulled; the wrench steps through `sokoban` (now after `circuit_fix`).

**The gate (`--gate=puzzles`)** now has a Sokoban stop after "fix the
circuit". The wrench lays a level, the wall is three bricks tall and open at
the entrance, and every push of the answer but the last is played with the
player flown into the cell behind each crate and the builder's RMB. It is not
solved yet, and the last push would solve it. Pictures: `puzzles_sokoban.png`,
`puzzles_sokoban_played.png`, `puzzles_sokoban_crate.png`.

**Fixed in the gate on the way:** its "fix the circuit" stop clicks a
socket's gate once. From a wrong gate, that click lands on the answer half
the time, and a solved site is solved for good. When it did, the wrench
could lay no next kind and the stop after it failed: "wrench -> combination"
on main, run on 2026-12-15. The gate now lays the same kind again with a new
seed until the click is not the answer.

### 21.4 Step 2, built (2026-12-16): room sites, and be the knight

**Room sites.** A site's size now comes from its kind (`PuzzleSites.size_of`,
`clear_of`). Every kind so far is 20 studs with 12 plates of air. The room
kinds (`ROOM_KINDS`, only `knight_room` for now) are 36 studs with 30
plates of air: one fixed room size, so room kinds can swap within it (7 q7).
`_box` works the box out from the solve brick, its facing and the kind.

- **Placing.** A solve brick a player places lays only 20-stud kinds.
  Rooms come from the wrench, and later from temples.
- **The wrench.** It still steps through every kind. Into or out of a room,
  the old kind's parts go first. What stood over its floor is cleared (a
  room's walls) and its pit is filled with stone (`fill`). Then the site gets
  its new box.
- **The shell.** `PuzzleSites.room_shell` lays walls 2 studs thick round the
  edge, from under the floor up to the height the kind asks for. All of it
  is sealed.
  - The entrance is a gap in the near wall.
  - In front of it is a step 2 studs deep at the floor's height, with the
    air cleared over it. It is outside the site and not sealed. In the gate,
    an earlier blast had left a crater where the entrance opened, 1.68 m
    down, and the walk in failed there.
- **The cost.** Laying a knight room by the wrench takes 27.6 ms in the RMB.
  The worst frame of the 16 after it is 17.2 ms. A circuit costs 33 ms, so
  there is no need to spread a room over frames. The gate logs this for
  every kind, with the editor closed and no other runs going.

**Be the knight** (`scripts/puzzles/puzzle_knight_room.gd`, kind
`knight_room`, part `knight_tile`):

- **The board.** 8 x 8 knight tiles of 4 x 4 studs (1.4 m), a plate thick,
  over a pit 2 bricks deep (0.84 m) with a stone floor. The walls are 4 bricks
  tall.
  - Safe tiles are stone. Tiles that give way are dark with a red cross. The
    goal is gold with studs, and the start is ringed in gold.
  - A tile is a new device kind, `ktile`. Its two leaves are hinged at its
    left and right edges and swing down into the pit (exactly the pit's
    depth). While it is shut it has a collider. The room holds it up
    (`_supported`); a builder's own tile needs ground under it.
- **The start.** It is on the front row, in column 1 or 6, so the entrance
  is clear of the solve brick and its reset lever. The rule tablet stands in
  a niche in the front wall, left of the entrance.
- **A landing.** The site's tick reads the player's feet. A landing is
  standing (within 0.12 m of the tiles' top) on a shut tile you were not
  already on.
  - It is legal if it is the start, coming from the entrance, or a safe tile
    a knight's move from the last one. Then every tile but yours and the
    knight's moves from it drops open.
  - Anything else opens under you: a cross, or a tile you walked onto.
  - In the pit (more than 0.3 m under the tiles) the whole board stays open.
  - Back at floor level off the board (the entrance, the wall's top) every
    tile shuts, and you start again.
- **Solved.** A legal landing on the gold tile. The board shuts for good.
- **What cannot cheat it.** Every landing is judged against the last tile
  you stood on, so a grapple or a builder's own bricks in the pit skip
  nothing. Creatures are not read.
- **Generation.** The statue knight's walk (17) at 8 x 8 from the start:
  3 / 5 / 7 moves by difficulty, decoys added, laid again if they give a
  short cut.
- **The wiring keeps ticking** while an unsolved knight room has the player
  within 8 studs of it (`PuzzleKnightRoom.live`; since 21.5
  `PuzzleSites.room_live`, for every room kind).
- Item (Knight tile, 8 stone), recipe, guide entry and tip; the icon is the
  plate's.

**Measured with the real pawn** (the gate):
- A sprint and a tap of jump carry 3.17 m from take-off to landing. That
  clears the open tile (1.40 m) and lands a (1, 2) or (2, 1) knight's move
  from near the start's middle.
- **By a side wall the pawn wall-runs and flies on.** A jump from (1, 0) to
  (0, 2), along the left wall, went 4.08 m and overshot the tile. For a
  player that makes the edge columns harder. **The user, 2026-12-16: a
  challenge, kept** (21.7).
- From the pit (0.84 m) a jump at the entrance's edge mantles out.

Tests: `puzzle_probe` 356 ok (332 before).
- A room's box, walls, entrance, the step in front, the pit and its floor,
  and the seal.
- The landings, by feet:
  - laid along the answer, only the knight's moves stay shut each time, and
    the gold solves it and shuts the board;
  - 12 seeds over every difficulty, each answer safe knight's moves that
    solve it when landed;
  - from the entrance only the start holds;
  - a cross a knight's move away gives way;
  - fallen in, the board stays open until the entrance, then it shuts.
- Saved part way and loaded, the rest of the answer solves it. The reset
  lever.
- 40 solve bricks placed with no room among them. The wrench into a room and
  out of it (its walls gone, its pit filled).

**The gate (`--gate=puzzles`)** has a knight room stop after Sokoban:
- The wrench lays a room, laid again until the start is in column 1 and the
  first jump is not along a side wall.
- On foot, walked in from the step through the entrance onto the start.
  The knight's moves stay shut and the rest open; flown over it, the board
  is as it was.
- A real sprint and jump onto the answer's next tile. The take-off is timed
  from the measured speed.
- Off that tile into the pit: every tile opens, 0.84 m down. Then climbed
  out by the entrance: the tiles shut.
- Pictures: `puzzles_knight_room.png`, `puzzles_knight_room_open.png` (from
  above, round the start) and `puzzles_knight_room_pit.png`.
- On this PC (no heat log here), runs one at a time.

**The gate's pawn driving (for the next room steps):** `w.player.drive_uncaptured
= true`, `Input.action_press` for `move_forward` and `sprint`, and
`FpsRig.face` to turn. A jump starts on its press, an input event that
`action_press` does not send, so set `w.pawn.intents.jump = true`. A
picture taken on foot shows the pawn's eyes: fly (`set_on_foot(false)`) for
an overview.

### 21.5 Step 3, built (2026-12-16): crate jam -- you are the key

**Crate jam** (`scripts/puzzles/puzzle_crate_jam.gd`, kind `crate_jam`, a
36-stud room; parts `jam_crate` 5 x 10 studs and `jam_crate_long` 5 x 15):

- **The room.** The board is 6 x 6 squares of 5 studs (1.75 m), from stud 3
  to 32. Round it are the room's walls (`room_shell`, 4 bricks tall) and a
  stud of wall inside them, so no gap is left beside the board.
  - The entrance is in the near wall, in front of the entrance square
    (column 0, 1, 4 or 5, clear of the solve brick and its lever). Its floor
    is inlaid in dark stone.
  - The exit is a gap in the far wall behind the exit square, which is
    inlaid in gold. Outside it is a step like the entrance's.
  - The rule tablet stands in a niche beside the entrance.
- **The crates.** They are wooden crates 12 plates tall (four bricks, as tall
  as you), with dark slats and pale end caps: the faces you push. Each lies
  along a row or a column. They are devices of the sliding bricks' kind
  (`slide`, laid along their facing). The pieces are `PuzzleSlide`'s
  `[i, j, length, axis]` on the same 6 x 6 board, so `reach`, `moved` and
  `occupancy` are shared.
- **A push.** RMB with your feet on the floor in the square right behind one
  of the crate's ends: it moves a square away from you along its length.
  - From anywhere else it says "[push it from its end]", from on top of the
    crates too. Shift + RMB never pulls it.
  - A push is refused if it would leave you unable to walk back to the
    entrance ("[it would shut you away from the entrance]"). So the square
    you stand on is always in the entrance's region. The player's place is
    no part of the puzzle's state: only the crates are, as in Sokoban (21.3).
  - A brick laid on the floor, or someone standing in the way, stops it.
- **What cannot cheat it.** A tap of jump clears four bricks, so the crates
  can be climbed. Where you may push from and whether the way is open are
  read from the model (the entrance's region over the crates), never from
  where your feet got to. Climbing over to the exit does nothing ("[nothing
  -- the way from the entrance is not open on foot]").
- **Solved.** Your feet on the floor on the exit square (or in its gap)
  while the exit is in the entrance's region. The wiring keeps ticking while
  an unsolved room has the player near (`PuzzleSites.room_live`, which
  replaces 21.4's `PuzzleKnightRoom.live`).
- **A crate alone** (not a site's, or its site solved) slides along its
  length away from a player off one of its ends, as a lone sliding brick.
- Items (Jam crate, 12 wood; Long jam crate, 18 wood), recipes, guide
  entries and tips; the icon is the sliding brick's.

**One square a push, not as far as it goes (changed from 21.2).** With "as
far as it goes" and pushes only from behind, the boards were shallow:
- searched forward from random boards, at most 4 pushes;
- searched backward from open boards (pulls), at most 6, and the set of
  boards behind an open one held a median of 4.

The slide that cannot be stopped makes most boards unreachable. One square a
push (a heavy crate, as in Sokoban) gave backward depths up to 14. Fixed stone
pillars on the board made it shallower, not deeper, so there are none.

**The boards** (`content/base/puzzles/crate_jam_boards.json`, 120, written by
`tools/make/make_crate_jam.gd` in about 2.5 minutes):
1. A random OPEN board: the entrance in column 0 or 1 of row 0 (the game
   mirrors it), the exit anywhere on row 5. A random walk between them is
   kept free, with 9-13 crates of 2 or 3 squares laid round it.
2. Every board some pushes before it, by pulls (each the exact undoing of a
   legal push), breadth first.
3. The farthest few that are not open, each solved forward for its true
   fewest pushes (another open board may be nearer than the one it came
   from). The hardest is kept with that answer.
4. One of 5 pushes or more is climbed: a crate added, taken away or moved a
   square, each change kept if the board is still shut at the start,
   solvable and no easier. That took the deepest from 9 pushes to 10.

Grades (`PuzzleCrateJam.GRADES`): 4-5, 6-7 and 8+ pushes, 40 boards each;
the hardest is 10. Few pushes, but each means walking round a room-sized
board, and a wrong push can leave it unsolvable (the reset lever). The
seed picks a board of its grade and may mirror it; play never runs a
solver.

Tests: `puzzle_probe` 390 ok (356 before).
- The table: every answer, pushed by the game's rules, opens the exit in
  its graded pushes. A search finds none shorter, none starts open, and
  mirrored it still works. Every grade is filled.
- The rules on boards of the probe's own: shut, behind (the edge, or walled
  off), blocked, a square a push.
- Laid in the world:
  - the walls, the margin, the entrance and exit gaps, the step outside the
    exit, the two inlays and the tablet;
  - the crates where the model says, sealed.
- Refused from beside the crate, from on top and as a pull. The exit stood
  on while shut (climbed over) does nothing and says why.
- Saved part way and loaded: the rest of the answer opens the way. It is
  not solved in the air over the exit, only on its floor.
- The reset lever.
- 12 seeds over every difficulty, pushed by RMB from behind: solved on the
  exit after the last push, not one push sooner.
- A shutting push, found by random legal pushes, refused in the world.
- A crate alone.
- The wrench now goes knight room, then crate jam (the knight's pit filled,
  its tiles gone), then back to 20 studs.

**The gate (`--gate=puzzles`)** has a crate jam stop after the knight room:
- The wrench lays it in the same room size, after the knight room. Laying
  it costs 29-31 ms in the RMB; the worst frame after is 23-27 ms. That is
  about a knight room's, so nothing is spread over frames.
- The walls, the entrance and the exit are open, its crates laid, and the
  way shut at the start.
- The answer is pushed by the builder's RMB with the player flown into the
  square behind each crate's end (6 of 6 pushes on both runs). The way is
  then open, but not solved.
- On foot (the pawn driven), from the step outside the entrance, square by
  square along the opened way (8 and 11 squares) to the exit square: solved.
  Then out through the exit's gap onto the step.
- The gate then sets the site back unsolved. A solved site keeps its kind
  for good (the wrench refuses it), and the combination stop that follows
  uses the same solve brick.
- Pictures: `puzzles_crate_jam.png`, `puzzles_crate_jam_crate.png` (the end
  caps), `puzzles_crate_jam_open.png` (from above, the way open) and
  `puzzles_crate_jam_out.png` (the gold exit square and the gap).
- On this PC there is no heat log; the gate runs one at a time, never beside
  another chat's windowed run.


### 21.6 Step 4, built (2026-12-16): water levels

The user saw the design (a sketch, the rules below) and said build it. What
changed from that design is marked **(changed)**.

**What the room cannot do.** A height in a room keeps no one out. The
pawn's grapple reaches 32 m. Its jump clears 1.68 m, and its ledge grab then
hangs from a lip 2.43 m over the feet, so it reaches about 4.1 m. A 36-stud
room has 30 plates (4.2 m) of air. So, as in the knight room and the crate
jam, the puzzle is judged on the WATER (the site's model), not on where the
player got to. Swimming is how the room feels, not a gate.

**The room** (`scripts/puzzles/puzzle_water_levels.gd`, kind `water_levels`,
a room kind; parts `sluice_wheel` and `water_gauge`):
- **Three tanks** along the far wall, each 8 x 8 studs inside, on stone
  plinths, with glass fronts:
  - HIGH, its floor 4 courses up, 3 deep;
  - MIDDLE, 2 up, 3 deep;
  - LOW, on the floor, 4 deep (1.68 m: swum in).
  The floors sit on whole courses (the base course B, the first over the
  room's floor top), as the water's cells do.
- **The cistern**, under the low tank: a stone box dug 5 courses deep with a
  course of roof. It is filled with stone again when the site goes (`fill`).
- **Five wheels** on the walkway in front, each named on its front: four
  sluices and the pump.
  - The sluices join HIGH-MIDDLE, MIDDLE-LOW, HIGH-LOW and LOW-CISTERN, each
    at a sill height from the seed.
  - The pump lifts a course from the cistern into the high tank.
  - The low-cistern sill is the low tank's floor, so it drains it whole.
- **A gauge per vessel** (a stone tablet) reads its depth in numbers, of
  how many, and its gold mark (2.7: never only a colour). The marks are also
  gold plates in the glass at each end, at the mark's top. **(Changed:)**
  there is no float brick. `WiringFloat` reads the water with
  `BrickFluid.cell_info`, which waits on the fluid's worker every tick it
  asks (CLAUDE.md: no waiting on a worker during play), and the gauges show
  the same thing.
- The rule tablet stands in a niche right of the entrance.

**A run.** RMB on a wheel: the water goes from the vessel whose top is
higher to the other until:
- the tops are level (a course of difference stays, as still water's own
  rule);
- the higher one is down to the sill (below the sill, water falls into
  the lower vessel);
- or the lower one is full.
It cannot be stopped part way: each turn is one whole move, as a jug's pour.
A wheel turned while water runs says "[the water is still running]". One
that would move nothing says so and does nothing.

**Real water, conserved.**
- The model holds the four depths in **whole courses**. Still water one
  tile deep dries (MineWater.md 4.2.3), so a depth of a tile would leak
  away; a course never does.
- A run moves the water itself: every 6 ticks a tile over the whole
  footprint, taken from the giving vessel's top (`BrickFluid.remove`) and
  laid on the other's (`place`). That is a course in 1.8 s. Both tops stay
  flat, so the fluid's still-water rules have nothing to move.
- `place` and `remove` are commands queued for the fluid's worker; the main
  thread never waits on it. **Play never reads the water back**
  (`cell_info` locks against the worker): the model is the truth.
- **(Changed:)** the sluice opens no hole in the walls. Real water through a
  hole would run on its own and drift from the model, so the water moves
  only by the site, and the wheels and gauges show it.
- While unsolved, the tanks' and cistern's insides are the site's **water
  boxes** (`PuzzleSites.water_boxes`). The builder refuses a block or a
  bucket's pour there, and a bucket's scoop from there (`water_sealed`, in
  `mine_builder.gd`). Solved, they open.
- Moving the water on: the reset lever lays it again from the start. The
  wrench's next kind drains it first (by the data, since the kind has
  changed by then), then clears the room and fills the cistern.

**Generation** (2.4, solvable by construction), when the site is laid: the
sills and a start fill from the seed, then a breadth-first search over the
four depths (at most 4 x 4 x 5 x 6 states) by the five moves. The goal is
the low tank's depth (at difficulty 2, the low and middle tanks' together)
whose fewest moves fall in the grade: 3-4, 5-7 or 8+ (`GRADES`). The answer
is the wheels in order. A Python mock-up first measured what grades the
rules give: the low tank alone up to 11 moves, the pair up to 12.

**Wiring.** The wiring keeps ticking while a run goes, whoever is near
(`PuzzleSites.room_live`). Items (Sluice wheel, 4 stone and an iron ingot;
Water gauge, 6 stone), recipes, guide entries and tips.

Tests: `puzzle_probe` 415 ok (390 before). The probe's fluid is a stand-in
counting tiles per water cell.
- The rules: levelling with a course left, the sill, full, falling in below
  the sill, the pump.
- 36 generated rooms over every difficulty: each answer reaches the gold in
  the fewest moves, in its grade, not at the goal to start, and conserves
  the water.
- Laid: the tanks, the plinths, the glass fronts, the gold mark, the cistern
  dug and sealed; the water laid as the model says, flat.
- The answer by RMB on the wheels: each run moves the water the model says,
  none lost, solved only by the last.
- A wheel while water runs; a wheel that moves nothing.
- The tanks closed to a block and a bucket until solved.
- Saved part way and loaded. The reset lever. The site taken away takes its
  water.
- The wrench from the crate jam into water levels and on (its water taken,
  its cistern filled).

**The gate (`--gate=puzzles`)** has a water levels stop after the crate
jam, with the real fluid. It reads the water back with `cell_info` (a gate
may; play must not).
- The wrench lays it: 16-21 ms in the RMB, the worst frame after 18 ms. It
  is laid again until the low tank's goal is 3 courses or more (deep enough
  to swim).
- The real water once laid is as the model says, flat in every vessel.
- The answer by the builder's RMB on the wheels. After every run the real
  water is read back: the model's depths in all four vessels, flat, none
  lost (2688 units from first to last on the second run).
- A run moves a course in 1.7-1.8 s.
- Two seconds after the last run nothing has moved and **0 fluid cells are
  awake**: the full, flat tanks cost nothing a tick.
- Solved by the last run. The pawn put in the full low tank (1.68 m) swims.
- Then the site is set back unsolved for the combination stop.
- Pictures: `puzzles_water_levels.png`, `_gauge.png` (a gauge and the
  pump's wheel, legible), `_run.png` and `_solved.png`.
- The pale blue bricks on the walkway at the left in the pictures are the
  gate's own lake water from earlier stops, under the room's footprint (a
  site's `_level` clears the ground, not the water layer). That is true of
  every kind, not this one. Fixed in 21.8: `_level` drains the box.

### 21.7 The open points (2026-12-16)

The handoff after 21.6 left four points open; the user said to fix them.
Three are fixed; the water is not.

- **The wall-run in the knight room is a challenge** (the user,
  2026-12-16). The pawn's movement is unchanged. A jump along a side wall
  turns into a wall-run and carries about 4.1 m, past a knight's move. The
  knight tile's tip says so: let go of forward, or crouch, to land short
  (a wall-run starts only while moving forward along the flight, and a
  crouch ends it). The gate still avoids those jumps: it tests the landings,
  not the player.
- **The Sokoban crate's text.** "Too tall to climb" is gone from its item
  description: the pawn mantles 1.68 m, and the crate is 1.26 m. Climbing on
  top gets you nowhere, since a push is judged on the model (4.9's note).
- **Water standing in a site's box: tried, taken out, still open.**
  `_level` clears the ground but not the fluid. The first try queued a
  `BrickFluid.remove` for every cell of the cleared box after the clear (a
  room: 36 x 36 studs x 11 courses, about 14 000 removes). `puzzle_probe`
  passed, and the gate's pictures had no water left on the walkway, but the
  gate failed at water levels in both runs: the tanks were still empty when
  the gate read them 30 frames after the lay.
  - A remove reaches its cell through `wcell`, which makes the cell and fills
    in its column's generated fluid (springs, lakes, cave pools). 14 000 of
    them, and the water they woke, kept the fluid's worker behind: 68 825
    cells were still awake 2 s after the last run. The tanks' own `place`
    commands waited behind them.
  - Drying a box only once (on the first lay, not on each of the gate's up
    to 40 re-lays) failed the same way: 68 887 awake. The single dry at the
    knight room was enough.
  - Without the drying the same gate passed (the tanks as the model says on
    the first read) with 25 520 cells awake 2 s after the last run, against
    0 on 2026-12-16. The water round this patch is busier than it was.
  - The fix that would work: a fluid command that drains a box in one go,
    on the fluid's worker, touching only the cells that hold water (no
    `wcell` for a dry cell). That is C++ in `brick_fluid.cpp` (the terrain
    and water area), and every folder's library must be rebuilt for it, the
    main folder's too. It waits for the user's go-ahead.
- **`inventory_layout_probe`** failed at 640 x 400: the editor tab's right
  panel grew 10 px. The recipe editor's three lists (station, tab, load a
  recipe) were as wide as their longest entry, and the recipe names grow
  with the content. They now take the room they are given and clip their
  text (`RecipeEditorPanel._narrow`). This is not a puzzles file; it is a
  small fix in the inventory.

Tests: `puzzle_probe` 415 ok, `inventory_layout_probe` 33 ok, 0 failed;
`wiring_probe`, `wiring_traps_probe`, `wiring_medium_probe`,
`wiring_dungeon_probe`, `inventory_probe`, `content_packs_probe`,
`place_probe` pass. The puzzles gate passes without the drying.

### 21.8 The box drain (2026-12-18)

The user said to build the box drain 21.7 left open.

- **`BrickFluid.drain_box(lo, hi, fluid = 0)`** (`brick_fluid.cpp`, the
  terrain and water area's code): one command, cells (stud, course, stud)
  inclusive, `fluid` 0 both, 1 water, 2 lava. It runs on the fluid's worker
  with the next tick, in queue order with the other commands.
  - Only sections that exist are read. A section never made (and not
    parked) holds only generated fluid, and the ground's edit for the same
    box has already made its sections. A section with no wet cells, its
    columns all read, is skipped whole.
  - Only wet cells are written: no `wcell`, no `remove`, no wake inside the
    box.
  - Then the wet cells in the shell round the box (its six faces) wake, so
    water outside runs in as into any hole.
- **`PuzzleSites._level`** queues it after the clear and the floor's lay,
  over the cleared box in courses, when there is a host (not in the
  headless probe). The kind's own water (a water-levels room's tanks) is
  placed after it, so it comes later in the queue.
- **`fluid_probe`**, a new section "drain": half a walled pool drained. A
  lava drain leaves the water; the drained half is dry after one tick; 252
  cells awake after that tick (the 31 edge cells and what they wake as they
  run in); the rest keeps its water once settled (2790 of 2790 units); a
  dry box with no sections wakes nothing.

Tests: `fluid_probe` 90 ok; `puzzle_probe` 415 ok; `wiring_probe`,
`wiring_traps_probe`, `wiring_medium_probe`, `wiring_dungeon_probe`,
`mine_world_probe` pass. The puzzles gate passes with the drain: the tanks
as the model says, and **16 319 fluid cells awake** 2 s after the last run
(25 520 without the drain, 68 825 with the cell-by-cell removes). The
walkway in `puzzles_water_levels.png` has no water left on it.

### 21.9 Timing locks, built (2026-12-18)

The user, 2026-12-18: all three of the waiting ideas (timing lock,
weigh-and-compare, temples), the timing lock as **both** versions, two
kinds. `scripts/puzzles/puzzle_timing.gd` (`PuzzleTiming`), laid with the
wiring's own parts; no new items.

- **Beat the timer** (`timing_run`) is a **room** (36 studs, in
  `ROOM_KINDS`). The builder's RMB reaches 6 m and a 20-stud site is 7 m
  across: in one you could throw every lever from the middle.
  - A start button by the entrance runs a timer brick, its seconds over it,
    a lamp on its front (it lights at 0).
  - 3 / 4 / 5 levers round the room, at least 12 studs apart and 10 from
    the start. At difficulty 1 and 2, one or two low walls (two bricks, a
    jump) across the room.
  - Throw every lever before 0: the timer stops, solved. At 0 the levers
    fall back off ("[a bell -- time is up ...]"). The button starts it
    afresh, and turns off any lever thrown before the start.
  - The seconds: the shortest walk from the button round the levers (every
    order tried) at a walk (2.8 m/s), a second a lever and a hurdle, and 2
    to start. **The slower setting** (2.7: `PuzzlePlates.slow`, Simon's)
    doubles them. A seed's room in the gate: 15 s for 4 levers.
  - The timer keeps its own seconds (`secs`; `WiringLogic.seconds` reads
    it), not one of the brick's steps (5, 10, 15, 30 ...: too coarse).
- **Meet the pulse** (`timing_pulse`), a 20-stud site.
  - Two buttons, A and B (three at difficulty 2), each into a pulse gate
    (5 ticks; 10 with the slower setting) and a chain of four delay gates
    (1-10 ticks each) up to one AND gate with a lamp. A lamp beside every
    link of each chain: the pulse is seen running up it.
  - Press the buttons so the pulses meet at the AND: the chains' sums
    differ by 0.8-3 s (8-30 ticks), so the button with the shorter chain is
    pressed later by the difference.
  - The check is the model: each button's last press plus its chain's sum,
    all within a pulse of each other; solved at the tick they meet.
- **Held parts.** A sealed puzzle's timer, delays, pulse gates (and 21.10's
  comparators) refuse RMB ("[it will not move -- its puzzle holds it]"):
  their settings are the puzzle. The flag is `held` on the device
  (`MineWiring.use_device`), saved.
- The checks read the model (the timer's count and the levers; the
  buttons' presses and the chains' sums), never a lamp: a player's wire
  into a chain does not cheat it.

### 21.10 Weigh and compare, built (2026-12-18)

The user: **both** layouts. One kind, `weigh_compare`
(`scripts/puzzles/puzzle_compare.gd`, `PuzzleCompare`), its layout by the
seed (even: chain, odd: balance). Plates and jugs are the weights site's
(19), the comparator and NOT gate the wiring's (MineWiring 31). The well and
the sand heap are now `PuzzleWeights.supplies`, shared.

- **Chain**: 3 weight plates in a row (4 at difficulty 2), an empty jug on
  each, a number display in front of each. A wire from each plate up to:
  - one comparator between each two neighbours: on while the plate at its
    back weighs something and at least as much as the one at its side;
  - one comparator alone (two at difficulty 2): on while its plate weighs
    at least the number over it;
  - some of them through a NOT; a lamp at the end of each.
  - Light every lamp and hold it a second. Generated so that 1 to 6 / 3 / 2
    fillings (by difficulty) light them all, and the empty jugs do not.
  - The wires are laid apart: a stub and a branch a stud from each other,
    each comparator's other side empty, so each wire is one plate's.
- **Balance**: 1 / 2 / 3 pairs of plates side by side (diagonal neighbours,
  the comparators beside them, no wires but a stud to each lamp).
  - One plate of a pair holds a **sealed jug**: its weight hidden ("?"),
    RMB refused. The other an empty jug of yours, or once at most nothing
    ("NO JUG HERE": you weigh 7, the sealed side too).
  - Two comparators per pair, back to back: the lamp behind lights while
    the sealed side is at least as heavy, the lamp in front while yours is;
    both lit, balanced. Balance every pair and hold it a second.
  - A sealed jug is a jug with `w` (its weight) in its record:
    `PuzzleWeights.device_weight` reads it.
- The check reads the plates' weights (the wiring's sensors) against the
  model, never a lamp.

Tests for both: `puzzle_probe` 434 ok:
- meet the pulse over 15 sites: the buttons pressed by RMB at the plan's
  ticks, the REAL AND lamp lights and it is solved; one press late by a
  pulse, neither; a held delay not stepped.
- beat the timer over 12 rooms: every lever after the button solves it and
  stops the timer; a lever thrown before the start falls back; one short at
  0, all fall back, the bell said; a held timer not stepped; saved and
  loaded with its own seconds, then solved; the slower setting about twice
  the seconds.
- chain over 18 sites: few answers, none with the jugs empty; the REAL
  lamps as the model for random fillings; its answer filled by RMB solves
  it once held, not before; a held comparator not stepped.
- balance over 15 sites: the lamps as the scale says for every filling, the
  sealed jug refuses a bucket, its answer (or standing on the bare plate)
  solves it.

`--gate=puzzles` (2026-12-18), all three by the builder's RMB:
- meet the pulse pressed with one button late: a pulse seen running up its
  lamps, the gate dark, not solved;
- the chain with a jug filled from a bucket (5), every lamp as its
  comparator says; the balance's sealed jug refusing a bucket, yours half
  water against a sealed 8: the lamp behind lit, the one in front dark;
- beat the timer started by the button, a lever thrown, the levers back off
  at 0, not solved.
- Pictures: `puzzles_timing_pulse*.png`, `puzzles_compare_*.png`,
  `puzzles_timing_run.png`, `puzzles_timing_timer.png`.

### 21.11 Temples, built (2026-12-18)

Step 10 (section 5). The user, 2026-12-18: temples **both** on the surface
and underground (a shrine above, the rooms below); a wrong answer **does
nothing for now but gives a wiring signal**, for traps later.
`scripts/puzzles/puzzle_temple.gd` (`PuzzleTemple`).

- **The shape** (from one seed, along one line, facing one way):
  - a **shrine** on the surface: stone, 10 x 6 studs inside, a doorway 4
    wide; its floor a course over the highest ground under it, with two
    steps up to it, so water running on the ground never runs in;
  - a **stair** out of its back, 4 wide, a course down every 2 studs, 12
    courses (5 m): a room's 30 plates of air and its roof stay under the
    ground;
  - **2-4 halls**, each a puzzle site (`PuzzleSites.make_site`) with an
    aisle round it, walls 2 studs, a roof; harder deeper in (difficulty
    `3j / n`); the kinds drawn from the small kinds that lay on a plain
    floor (no aqueduct, no weights: water), and at most one room
    (knight room, crate jam, beat the timer), the last hall;
  - in the wall after each hall a **door** and a receiver on the hall's
    site's channel in a niche beside it (the dungeon vault's way,
    MineWiring.md 46.9): solved, the door opens;
  - past the last hall the **chamber**: the **locked chest**, a receiver
    on the last site's channel touching it, the loot the dungeon vault's
    table (`WiringDungeon.roll_loot`, more for more halls).
- **The seal**: each site guards what lies past it (`guard`: the next
  hall's shell, or the chamber's). Nothing past the first unsolved hall can
  be dug into; solving a hall opens its door and lifts the next hall's seal.
- **Wrong answers** (`PuzzleSites.wrong`): each temple site has a **trap
  channel** of its own (`trap`), on for a second (WRONG_TICKS) when a wrong
  move is made there: a plate out of order (light once, order, simon), a
  knight room tile that gives way, the knight statue back to its start,
  the timer at 0, pulses that missed. A receiver on it and a lamp stand in
  each hall's far left corner: the place to wire a trap to. Nothing else
  happens. Any site counts its `wrongs`; only a site with a trap channel
  sends.
- **Laid a piece a call**, never in one frame: the shrine, the stair, each
  hall's shell, then its site and the door into it, the chamber's shell,
  then its chest. A queue (`PuzzleTemple.queue`), saved with the world.
- **In the world** as towns are (`tend_world`, MineBuildings.tend_towns):
  at most one temple in a 1024-stud region, 35 % of regions, near the
  region's middle, laid when the player comes within 200 studs; not over
  the sea nor on ground that climbs more than 15 plates under the shrine.
  The regions done are saved (`temples` in the world file).
- **A world setting**, "Temples (puzzle halls under a shrine)" under Towns
  in the world menu, saved as `temples`. **Off for a world that does not
  say**, as towns are: a world from before never has a temple stamped over
  what its player built.
- **Fixed on the way**: `PuzzleSites.reseal` bound every door any site
  touched to the LAST site it walked (`devs` was all sites'); each site now
  binds only its own (`mine`). Two sites with doors in one world (a temple,
  or a vault beside a placed site) opened each other's doors.
- The halls are dark: no light comes in (as the dungeon vault's chamber).
  (Lit since 21.12.)
- **What the real world taught** (the gate, 2026-12-18):
  - The stair laid as thin walls and a roof a course thick, a bridge where
    the ground dips, lost its walls and roof to the terrain's collapse (its
    stress rules, TerrainCollapse.md) a moment after it was laid, and the
    ground's water ran down it into the first hall. Now the stair is cut out
    of one block of stone as wide as the shrine and as high as its roof, and
    the shrine, the steps up to it and the stair stand on stone down to the
    halls' level: one mass on the ground. The gate checks the stair's steps
    and every hall's floor are dry.
  - Every cleared box is dried with `BrickFluid.drain_box` (21.8).
- **The aqueduct's drain** (every site with water: aqueducts, a weights or
  weigh-and-compare well) queued a remove for each of its site's 800 cells
  at each reset or new seed. The gate re-lays weigh and compare a few times,
  and the fluid fell behind: water levels' tanks read empty 30 frames after
  they were laid (21.7's failure) in five runs in a row. It is one
  `drain_box` now; water levels passes, 0 cells awake after it.
- **Laying cost** (this desktop, 2026-12-18; the first measured here): the
  pieces of a two-hall temple (combination, meet the pulse) took 28, 4, 5,
  20, 137, 155, 31 and 16 ms. The meet-the-pulse hall's shell and its
  contents are the dear ones (its site alone lays in 118 ms by the wrench:
  ~40 parts); worth a look later.

Tests: `puzzle_probe` 446 ok, the temple group's 12: the plan over 40
seeds (same seed same temple, 2-4 halls, never easier deeper, a room only
last); laid with three-ish combination halls: the shrine's floor, the stair
walled and roofed a course down every 2 studs, a site in each hall inside it
with a trap channel of its own, a door after each hall shut and bound, the
first hall open and every hall past it and the chamber sealed; a wrong move
puts the trap receiver on and off; the first hall solved opens its door and
lifts the second hall's seal, the chamber's stays; saved and loaded the
same; the queue lays two pieces a hall and four more, saved part way.
`wiring_dungeon_probe` 121, `wiring_probe`, `wiring_traps_probe`,
`wiring_medium_probe` pass (the reseal fix). `--gate=puzzles` passes (187
checks): a temple laid by the queue beside the patch (combination, meet the
pulse), dry, the second hall sealed, a wrong move lights the trap lamp, the
first hall solved by RMB on its dials opens its door and lifts the seal, the
chest locked with loot; pictures `puzzles_temple_shrine.png`, `_stair.png`,
`_hall.png`, `_door.png`. The crate jam's walk out of its exit onto the step
failed in 2 of 14 runs (a walk on foot; not touched here).

**The solve brick's channel is fixed in a temple or dungeon (2026-12-22).**
RMB on a solve brick steps its channel (a builder's own puzzle), and the
site followed it. In a temple hall the next door's receiver was laid on the
first channel, so a hall whose brick was clicked opened nothing when solved
(the user: every dial right, the door shut). `PuzzleSites.fixed_channel`
(a site with `temple` or `guard`): RMB is refused with a subtitle, and the
brick is held on the site's channel. A site retuned before this gets its
channel back from the receiver first bound to it (`_mend_channel`, once per
site after a load). puzzle_probe "fixed channel".

### 21.12 Temples on by default, their traps and light (2026-12-21)

The user, 2026-12-21: "please decide on your own and yes temples are on by
default". What was decided and built:

- **On by default.** Every shipped world preset (`content/base/worldgen/*.json`)
  says `"temples": true`. The game makes its world from the Default preset
  each start, so the player's own world has temples from now on; a preset of
  the player's own that does not say stays off (`Presets.complete`), and the
  `plain` probe world has them off. **Never over a player's build**:
  `PuzzleTemple.built_on` looks for placed bricks (`BrickTerrain.placed_rect`)
  under the whole temple's line, every other stud, from a course under the
  ground's lowest to two over its highest; a region whose temple would
  cover any is passed over for good (`done`). Digging is not seen, only
  placed bricks.
- **The traps** (on each hall's trap channel, harder deeper in, the hall's
  difficulty):
  | difficulty | trap |
  |---|---|
  | 0 | two **smoke vents**, one in each side wall: the hall fills with smoke (blinding, harmless) |
  | 1 | two **arrow shooters** (16 arrows each), one in each side wall at a course over the floor, across the aisle: an arrow each per wrong move |
  | 2 | four shooters (two a side, near each end) and an **alarm** in the far wall behind the trap receiver: it calls the hostile creatures near |
  Each is set into the inner layer of the wall facing in, with a receiver on
  the trap channel behind it in the outer layer. The corner's receiver and
  lamp stay (the warning light). The shooters can be dug out once the hall
  before is solved (its seal lifts): disarming a hall, and taking its
  arrows, is allowed.
- **Light.** Four lamps a hall (both side walls, a quarter and three
  quarters along, three courses up) and two in the chamber, each kept lit
  by a NOT gate behind it in the wall (nothing at its back: always on). Real
  lamp lights (the wiring's pool, the nearest lit lamps).
- **A piece of its own**: a hall's traps and lamps are a dozen devices,
  ~60 ms; laid as their own queue piece after the chamber (three a hall
  now, `pieces`), so the slowest piece stays where it was (152 ms, the
  meet-the-pulse hall's site) and a queue saved before keeps its numbers.

Tests: `puzzle_probe` 464 ok (the traps by depth and the shooters loaded;
10 of 12 lamps lit -- the two trap lamps dark; a wrong move in a shooters'
hall fires one arrow from each; the queue three pieces a hall). `--gate=puzzles`
PASS: a wrong move in the first hall fills it with smoke, its four wall
lamps lit, a placed brick on a temple's ground makes `built_on` true;
pictures `puzzles_temple_hall.png` (lit), `puzzles_temple_smoke.png`. The
knight room's real run-jump fell short once (3.09 m) and passed the next run
(3.17 m): a walk on foot, as the crate jam's (not touched here).

### 21.13 Laying cost, the guard, the gate's walks (2026-12-21)

The user, 2026-12-21: "please do all these" (the list 21.12 left).

- **Laying cost**, measured step by step in the gate (`PuzzleTemple.prof`,
  the gate prints each piece's): the dear pieces were two things.
  - A device's sky-lit materials (`MineWiring._light_device`): ~3 ms a
    device in the world (0.1 ms headless), so the timing-pulse hall's 40
    parts cost 121 of its 156 ms. While a temple lays, `defer_light` is on:
    the devices are given their materials later, `LIGHT_LATER_US` (4 ms) of
    them a frame (`_light_some`).
  - A hall's shell where the ground's tiles were cold: the second hall's
    `fill_box` took 138 ms for the same boxes the first took 5 in. A shell
    is now laid a SLAB (5 studs along the line) a call (`lay_piece`'s
    `part`; the queue puts an unfinished piece back at its front, its part
    saved), dried after the last.
  The slowest call went from 156 ms to 45 ms (a slab in cold ground: the
  cost there is mostly per call); a two-hall temple is 22 calls, half a
  second apart in the world. The count of temples laid (`laid`) had been
  counting each hall's fit-out since 21.12: it counts the last piece again.
- **The guard sees digging** (`built_on`): it reads the world's edits
  (`BrickTerrain.get_region_edits`: every cell an edit holds, placed or dug)
  in the temple's whole box, from two courses under its halls' floor to two
  over the shrine's roof. A cellar or tunnel there passes the region over,
  as a placed brick does. The gate: the temple's own ground free before it
  is laid and built on after; a fresh spot free, then a hole a stud wide
  dug: built on.
- **The gate's walks.** Five runs, then a sixth: the knight room's run-jump
  missed twice in six, both times landing ON the right tile (3.30 m along,
  the tile's middle at 3.13 m, 1.4 m wide) -- the check stopped 1.5 s into
  the run, before the room's next tick counted the landing. It now waits up
  to a second after the landing. The crate jam's walk out did not fail in
  those six runs; when it does, the gate prints where the walk stopped and
  why (feet, floor, velocity).

Tests: `puzzle_probe` 464 ok (the queue a piece or a slab a call, saved part
way). `--gate=puzzles` PASS, the slowest temple call 45 ms.

### 21.14 Finding a temple (2026-12-21)

The user, 2026-12-21: "couldnt find a temple or other places".

- **Why**: `tools/probes/temple_sites_probe.gd` (headless, the Default
  world's own terrain) mapped them. At 1024-stud regions, 35 % with one,
  laid only within 200 studs: the nearest to the Default world's start was
  210 m off and the next 619 m, each laid (seen) only from 70 m, with
  nothing pointing to it.
- **Now**: regions of 768 studs, half with a temple, laid from 320 studs
  (112 m: the shrine stands on the horizon as you come). The Default world:
  78 laid in the 13 x 13 regions round the start, the nearest 157, 183 and
  203 m from it (one every ~380 m).
- **The F3 readout** has a line for it: "temple  157 m north-east (-z
  north), at X 121 Z -100 m" (+ "laid" once laid; `PuzzleTemple.readout`,
  the nearest within two regions, each region's ground looked at once and
  kept, `_sites`). "temple  off in this world" when the world's setting is.
- A world that laid temples under the old regions keeps them; its `done`
  regions were the old grid's, so a new temple may come near an old one --
  never over it (`built_on`: its edits).
- **The other places** (not this area's): towns and trap dungeons are OFF
  in every shipped preset; the world menu (M, Towns) turns them on.

Tests: `temple_sites_probe` PASS (the map above; the readout at the start
names the nearest). `puzzle_probe` 464 ok, `--gate=puzzles` PASS.

### 21.15 Waypoints (2026-12-21)

The user, 2026-12-21: "how could we find structures, maybe a button that
marks with waypoints the structures" (and the world reset to start fresh:
the old save moved aside to `user://saves/mine_world_backup_2026-12-21`).

- **N** (the `waypoints` action, rebindable: "Mine: Waypoints On / Off" in
  the controls) turns them on and off; a line says what was found
  ("Waypoints on: 10 temples").
- On, the structures within 1.5 km are marked, the nearest ten, built yet
  or not: a beam of light 90 m tall standing on the spot (a colour a
  kind), and a label over it seen through the ground, "Temple 164 m".
  Looked at again every second as the player moves.
- What it marks, from the seed alone (each kind's own tests): temples
  (`PuzzleTemple.sites_near`: dry, not too steep), towns (`MineBuildings.
  town_at`'s middle) and dungeons (`DungeonWorld.site_at` where
  `DungeonWorld.place` finds room) -- the last two only in a world that has
  them on (the world menu, M: Towns). A region's answer is kept (with the
  seed in its key: another world, other spots).
- `scripts/terrain/world_waypoints.gd` (`WorldWaypoints`, a child of the
  mine world), `MineWorld.toggle_waypoints`, the action in
  `InputDefaults` and its name in the controls menu.

Tests: `--gate=puzzles`: N in the gate's world marks the 10 nearest temples
(164 m to 754 m), each labelled with its distance; N again takes them away.
Picture `puzzles_waypoints.png` (from over the player toward the nearest).

### 21.16 The knight room becomes "remember the way" (2026-12-21)

The user, 2026-12-21: "the knights either i dont understand or its bugged
... eventually your asked to do a impossable jump or touch a x mark and
fail. maybe needs better marking so the jumps are plauseable or more of a
memnory game where the path is set and can be memorized then once the
player jumps to next square all turn grey instead of x marks."

Why it failed: every landing opened all but the knight's moves, so each move
was a sprint-jump of 3.1 m over open tiles from a single 1.4 m tile -- at the
edge of what the pawn can do -- and decoy safe tiles could lead to a tile
with no makeable move. The kind keeps its id (`knight_room`: saves, the
wrench, temple halls); its rules are new (`PuzzleKnightRoom`):

- **The way**: a random walk of plain steps (ahead, back, to a side; never a
  corner) from the start (front row, ringed in gold) to the goal (gold), 6 /
  9 / 12 steps by difficulty, never beside itself (one way to read it).
- **Shown, then faded**: before you step off the start the way's tiles are
  pale gold, each with its number over it; stepping onto the first tile of
  the way fades every mark -- the floor all grey but the goal.
- **Landings**: the start from the entrance, then any tile of the way (back
  along it too); any other tile gives way under you (a wrong move: the
  hall's trap channel), into the pit. Out by the entrance: the board shuts
  and the marks show again. No tile opens on a right step: it is walked.
- The tablet: "REMEMBER THE WAY. THE MARKED TILES ARE SAFE, 1 TO n. STEP
  OFF THE START: THE MARKS FADE. ANY OTHER TILE GIVES WAY."

Tests: `puzzle_probe` 466 ok (the room's 21: marked before, faded off the
start, back along the way safe, walked it solves; 12 seeds x 3 difficulties:
plain steps never touching, 6 / 9 / 12 long; off the way gives way, the pit,
out again marked; saved part way). `--gate=puzzles` PASS: on foot, walked
onto the start (marks shown), onto the first tile (faded), a step off the
way into the pit, climbed out (shut, marked again), the whole way walked:
solved. Pictures `puzzles_knight_room.png` (marked), `_faded.png`, `_pit.png`.

**2026-12-22: caught by the hands.** Beside a wall the pawn's ledge grab caught
the wall's top (4 bricks, in reach) as the tile gave way: hanging over the pit,
never fallen, the board half open. Over a tile that gave way for `CATCH_TICKS`
(0.8 s) now counts as the fall; stepping back onto a shut tile before that saves
you, as it did. The gate waits by time, not frames (30 frames are 0.1 s at 300
fps: it read the fall half way down, and the water rooms' water still sloshing).
`--gate=puzzles --walks=N`: the knight room, crate jam and water levels alone, N
boards each.

### 21.17 Temple roofs, the lamps' flicker (2026-12-21)

The user, 2026-12-21: "the roofs of the temples collapse nearly all the
time and theres a light flicking in the temples thats buggy".

- **Roofs**: the terrain's collapse let go every unsupported mass no puzzle
  seal held -- the first hall's roof (never sealed) and every hall's once
  the hall before was solved (its seal lifted). Each temple now keeps the
  stone it lays (`PuzzleTemple.stone`, plate boxes, saved), and the collapse
  leaves standing any loose group touching it (`PuzzleTemple.holds`, asked
  by `MineWiring.holds`, the pistons' way): the roof and the ground over it.
  Temples laid before this keep no stone list (the user's world was reset).
- **Flicker**: lamps get real lights only the nearest few (8), picked again
  every 0.25 s by distance alone and handed out in that order: in a temple
  hall's ring of lamps at much the same distance, the lights jumped between
  lamps as the player moved. A lamp that has a light now keeps it until
  another is 1 m nearer (`LAMP_KEEP_M`), and a kept lamp keeps its own
  light (`place_lamp_lights`).

Tests: `--gate=puzzles`: every hall's roof still up 3 s after the first
hall is solved (its seal off). `wiring_probe` 202 ok (the eye moving a
little between lamps as near: no light changes lamp; failed on the old
code, which swapped two lamps' lights as their order swapped).


### 21.18 Hints (2026-12-22)

The user, 2026-12-22: "for the puzzles would we have a system to give
hints?" Decided here (the user had said "please decide on your own" for
the temples):

- **A hint stone** (`hint_stone`, `PuzzleHints`) stands beside every site's
  solve brick, laid with the reset lever (on its other side). A stone post,
  "? HINT" on both faces, a gem on top that glows while a hint is ready.
- **RMB reads the next hint**, said whatever the subtitles switch says:
  1. *How it works*: the rule in plain words (one per kind). At once.
  2. *A tip*: how to think about it (one per kind). After 2 minutes spent
     within 10 m of the unsolved site, or 3 wrong moves there.
  3. and on, *the next step*: worked out from the puzzle **as it stands**,
     said, and shown by gold marks (a pin and a label, through walls) over
     the parts for 40 s: the dial and its digit, the mirror to flip, the
     crate to push and the square it goes to (sokoban and the crate jam
     searched again from where the crates are now), the plate to step on
     (lights out: the fewest presses from the plates' lights now), the
     wheel to turn, the peg and what it should be, where to stand to push
     the ball and where it stops, the stone to lift and where it goes; the
     knight room's marks lit again. Each after 1 minute near or 3 more
     wrong moves. A board that cannot be solved from where it is says so:
     use the reset lever.
- **The price**: hints 1 and 2 are free everywhere, and so is every hint at
  a builder's own puzzle. In a temple, each step (hint 3 on) takes the last
  stack out of the temple's chest (`PuzzleTemple.hint_cost`), and says so.
- The count is the site's (`s.hint`, saved), kept through a reset: the tips
  do not come free again by resetting.

Tests: `puzzle_probe` "hints": every kind has its stone beside its solve
brick, a rule, a tip and a step (marked, but for simon -- a sequence said
-- and the knight room -- its own marks lit); wrong moves bring the next
sooner; time near counts, time away does not; the count outlives a reset
and is saved; the combination's step names a right digit; following the
steps solves stacking stones, a sokoban, a rolling ball and the mirrors.
`--gate=puzzles`: the stone read three times by the builder's RMB, the
marks pictured (`puzzles_hint_marks.png`).

### 21.19 Two new kinds: stacking stones, roll the ball (2026-12-22)

The user asked for new puzzles for the temples. Neither is like a kind
already here (the gear lock and the mirrors were already in temples), and
both are in `PuzzleTemple.SMALL`, so temple halls draw them too; the wrench
steps to them after the wheel aqueduct.

- **Stacking stones** (`stones`, `PuzzleStones`): three plinths
  (`stone_plinth`), round stones of 3 / 4 / 5 sizes by difficulty, never a
  bigger on a smaller. RMB a plinth lifts its top stone (it floats over it,
  glowing); RMB another sets it down; the same plinth or shift+RMB puts it
  back. A bigger stone on a smaller is refused and is a wrong move (a
  temple's traps fire). Solved: all on the gold plinth. The start is a
  spread of the stones 4-7 / 8-15 / 16-31 moves from the goal (every spread
  searched), never all on one plinth (the textbook start).
- **Roll the ball** (`rolling_ball`, `PuzzleRoll`): a 6 / 7 / 8 square board,
  rimmed a brick high, low stone blocks on some squares, a gold hole, a stone
  ball (`roll_ball`). RMB the ball: it rolls away from you along the
  board's nearer axis until a block or the rim stops it; passing over the
  hole it drops in (solved). The hole is 3-4 / 5-6 / 7-12 rolls from the
  ball (every square tried). A roll that leaves the hole out of reach is a
  wrong move, and says "reset".

Tests: `puzzle_probe` "stones", "rolling ball": every difficulty and 6
seeds each, the start in its band, the same seed the same puzzle, the
answer played by RMB solves it; the wrong move refused; the plinth's pile
saved; RMB from behind rolls the ball the way the model says.
`--gate=puzzles`: both laid by the wrench in the world and solved by the
builder's RMB (the ball from the square behind it, the player flown
there), pictured.

### 21.20 Temple rewards (2026-12-22)

- **Their own loot**: `content/base/data/loot/temple_chest.json`
  (`PuzzleTemple.roll_loot`), richer than the dungeon vault's (which they
  used before): gold and cogs always; 3 draws and 2 more a hall from a pool
  of metals, kinetic parts (shafts, cogs, belts, motors), a bow and arrows,
  growing things, a backpack; from 3 halls the deeper finds (hinge bearing,
  windmill, drill, saw, teleport pads, the large backpack), from 4 a pair of
  portals and the mega pickaxe. Same temple, same loot.
- **Records** (`PuzzleTemple.records`, saved): each temple's chest key and
  halls. The hints' price takes from that chest.
- **Waypoints** show a laid temple's progress: "Temple 164 m - 1 of 3
  halls", and once every hall is solved "- solved", the label and beam
  greyed.

Tests: `puzzle_probe` "temple loot": more for more halls (20 seeds), the
deepest finds never in a 2-hall temple, the same loot again, gold always;
the free hints take nothing from the chest and a step takes one stack; the
status counts solved halls; the records saved.
