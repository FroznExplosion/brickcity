# Wiring, pistons and traps in the mine world -- theory

Written 2026-11-25. Design only: nothing here is built.

**Decided 2026-11-25 (the user): the mix of section 3.3** -- visible cable
tiles, conductive bricks, a view tool, wireless bricks by antenna colour.
**Hydraulics** (water pressure through pipes) is part of the same system:
section 11. Defaults for the open questions: section 9.
Scene: `scenes/terrain_test.tscn` (the mine world, Docs/MineWorld.md).

## 0. What the user asked

- Look at the mine world's brick ground, research Minecraft's redstone and
  other games with wiring, and work out what wiring would be on this ground.
- What traps it would make, and its machines: pistons, dispensers and so on.
- **Visible wires laid in the world (redstone dust) or invisible wires made
  with a tool (Hytale is said to be working on one)?** The pros and cons of each.
- **Can the ground today have a brick pushed by a piston?** And a brick
  pushed sideways off a studded brick would look wrong: what to do about it.

## 1. What the ground is (the facts the design must fit)

| Fact | Where | What it means for wiring |
|---|---|---|
| The ground is **plate cells** on a stud x plate x stud grid (0.35 x 0.14 x 0.35 m), a material byte each, the generator plus sparse edits | MineWorld.md 2, 9 | a wire or a device has a grid to sit on, finer than Minecraft's 1 m block |
| A **brick** in the ground is the bond's rectangle (`bond_rect`, 2x4 in rock, 2x2/1x1 elsewhere); a block the player places is **one brick** (`mark_placed`) | TerrainBond.md 1 | "the brick a piston pushes" already has an answer: the same brick a shot breaks |
| An edit is `fill_box` / `clear_runs` + a tile rebake on a worker: **37 ms** from edit to drawn for one brick, 58 ms for three | MineWorld.md 9 | the field can move a brick, but it moves by a jump with a short delay, not a slide |
| Every edit is **surveyed**: what loses its support falls as pieces, sand falls as columns | TerrainCollapse.md | a pushed or pulled brick that leaves something hanging brings it down for free |
| **Stud joints** hold bricks together (the buildings' `solve_structure`, `BrickStrength.tension()`) | TerrainCollapse.md 1 | joints are what the push rule (section 6) has to respect |
| **Water and lava** are a layer of their own (`BrickFluid`), same lattice, own sparse store, own mesher, a 10 Hz tick on a worker, only changed cells awake | MineWater.md 1, 6 | the pattern a wire layer copies |
| **Chests** are nodes on the block lattice, not terrain material (`MineChests`): placed on a face, held from under, broken by what holds them going (`check` on `terrain_edited`), saved by key | Inventory.md stage 5 | the pattern every device (lever, piston, dispenser) copies |
| Flat plates are laid as smooth **tiles** 22% of the time; a piece can carry an overlay course (a tile or a studded plate) | `TILE_CHANCE`, `Piece.overlay` in brick_terrain.h | the ground already draws studless tiles: a wire can be one |
| The generator already places **`MAT_REDSTONE`** ore | brick_terrain.h | an ore to make wire from (name it something else in game, section 9) |
| Grenades break bricks, guns shoot whole bricks out, AI garrisons exist, the day turns | Inventory.md, MineWorld.md 10 | traps can use all of it |

## 2. What the other games do (research)

| Game | Wire | Signal | Lessons |
|---|---|---|---|
| **Minecraft (redstone)** | dust laid on top of blocks, one block per cell | 0-15, loses 1 a block; repeaters restore it; components update neighbours up to 2 away | Visible and tactile, everyone can read a circuit. Its oddities -- quasi-connectivity (pistons powered as if one block higher), block update detectors, update order that changes with location -- began as bugs and became features players depend on. The wiki and the bug tracker list them. Do not copy them. |
| **Minecraft mods: Create, Vintage Story's mechanical power** | axles, gears, belts: power you can SEE turn | speed and load (stress) | Moving parts read as machines. Rotation suits LEGO Technic better than electricity does. |
| **Terraria** | four colours of wire, laid with a wrench through any tile, cut with a cutter; shown only while a wiring tool is held | a toggle, not a level | Wires run through walls (hidden for free) yet can be shown; colours let nets cross. Actuators switch a block solid or passable: the cheapest trap door there is. Its logic is limited (toggles only). |
| **Brickadia** (a brick game, the closest to ours) | wires between bricks' ports, drawn as lines in the editor; hidden "microchips" hold whole circuits | many data types; "Wires V2" orders every gate in one dependency graph a step; exec wires; custom events received anywhere | Wires as an explicit graph make the update order deterministic and cheap. Very powerful, but it is a programming tool, not a survival-game material. |
| **Scrap Mechanic, Starbound, Garry's Mod Wiremod** | invisible links, made by clicking an output then an input with a connect tool | on/off (Scrap), values (Wiremod) | Clean builds, any distance. Scrap Mechanic's players asked for mod tools (parallel connect, connect by colour) because linking dozens of gates one click at a time is slow. |
| **Hytale** | no official wiring found (2026-11). There is no official roadmap; a fan site lists "logic, automation, conveyors" as possible. Mods (Logica: copper wire with Minecraft-like decay, gold wire without, pistons, observers) | -- | The "tool-wired" Hytale idea is not confirmed. |
| **LEGO itself** | Power Functions and Powered Up: real cables between battery box, motors and lights | -- | In LEGO the wire is a PART you can see. That matters for section 3. |

## 3. Visible wires or invisible wires

### 3.1 Placeable wire (redstone dust)

| Pros | Cons |
|---|---|
| **You can read a circuit by looking at it**; you learn by copying what you see | Spaghetti: wires take room and look messy |
| **It is physical, so it can be destroyed.** This is a destruction game: a shot, a grenade or a collapse cuts a wire. "Shoot the wire to stop the trap" is gameplay the invisible kind cannot have without inventing rules | Hiding a trap means burying the wire, which is work |
| In multiplayer an alert player can **spot and counter** a trap | Routing up walls and crossing two wires need special pieces |
| Fits the grid and a sparse layer like water's; the sim is cheap | Accidental connections: dust joins whatever is next to it |
| Familiar to anyone who played Minecraft | Distance decay and repeaters are busywork (and on our grid a stud is 0.35 m: 15 cells would only be 5 m) |

### 3.2 Invisible links made with a tool (Scrap Mechanic, Starbound, Brickadia's editor)

| Pros | Cons |
|---|---|
| Clean builds; any distance; hidden traps are trivial | **You cannot see what is wired**: debugging needs a tool view |
| Explicit output-to-input: nothing joins by accident | Not physical: no shot can cut it, so it does not belong to the destruction game. Explosions need an invented rule ("a link breaks when an end breaks") |
| A graph: deterministic order, cheap to sim, easy to save and to send over the network | In multiplayer, traps nobody can see or counter feel unfair |
| Logic gates become simple bricks with ports | Many links, one click each, is slow (the Scrap Mechanic complaint) |
| | "Action at a distance" fights the look of the game: everything else here is a brick you can see and break |

### 3.3 Recommendation: physical wire as real LEGO-style parts, plus a tool to see it and a few wireless parts

1. **Wire is a part, not dust:** a 1x1 **cable tile**: smooth, one plate tall,
   with a cable printed or moulded on top. It sits on studs the way a real tile
   does (the ground already draws tiles). Laid by the stud, it joins its four
   neighbours in a straight line or a bend, like dust, but you see a cable.
   1x2 and 1x4 lengths are the same cells, packed for looks.
2. **Conductive brick:** a brick material variant with a copper stripe. A wall or
   floor of them carries the signal through itself. This is Terraria's "wire
   through the wall": **traps are hidden by building the wire INTO the wall**,
   and a shot that breaks that brick still cuts the circuit. Vertical runs need
   no riser piece.
3. **A tool shows it all:** holding any wiring item (or a meter) draws every net
   within ~16 m through walls, powered nets lit, a net's devices outlined
   (Terraria shows wires only while a wiring tool is held). That covers the
   invisible system's one real strength, a clean view.
4. **Wireless only as parts:** a transmitter and a receiver brick, **the channel
   is the colour of the 1x1 round antenna on top** (LEGO's colours; Terraria's
   four wire colours). Long distance and hidden links exist, but each end is a
   brick you can find and shoot.

This keeps "everything is a brick you can see and break" and still gives tidy,
hideable circuits.

## 4. How the signal works

Do not copy redstone's rules (section 2). Brickadia's graph is the better model:

- **Nets.** Cable tiles and conductive bricks that touch form a **net**. A
  net's value is the highest of its drivers (on/off at first; a level 0-15
  later for sensors that measure). The whole net changes at once: **no decay,
  no repeaters.**
- **Devices** (levers, gates, pistons) read the nets beside their input faces
  and drive the nets beside their output faces. A gate is **one brick** (AND,
  OR, NOT, latch, delay, pulse), not a torch-and-dust puzzle. The puzzle is the
  machine, not the wiring syntax.
- **A tick at 10 Hz**, with the water (MineWater.md 6), in a fixed order
  (devices by id). Every device takes one tick; a delay brick takes 1-10.
  The same inputs give the same result anywhere, which multiplayer needs (MineWater.md 11.5).
- **Only what changed runs.** A net whose drivers changed wakes the devices
  on it; a quiet circuit costs nothing (the water's rule).
- **Nets are rebuilt when a wire changes** (placed, broken, shot, fallen): a
  flood fill over the touched cells on a worker, never a wait on the main
  thread (CLAUDE.md, WhereWorkRuns.md).
- **Past the sim ring a circuit is frozen** with its pending wakes, and resumes
  when someone comes back. A clock does not run where nobody is.
- **Store:** cable tiles as a sparse layer by region (like water sections and
  the edit regions); devices as keyed records with their state (like chests).
- **Drawing:** a lit net must not rebake ground tiles. Cable tiles are their
  own instanced mesh (one MultiMesh per tile of ground); powered is an instance
  colour set from the CPU's own record (no renderer read-backs). Conductive
  bricks show a stripe that glows the same way.

## 5. Devices

| Device | Does | Leans on |
|---|---|---|
| Lever, button, pressure tile | inputs | chest-style nodes |
| **Trip string** between two hook bricks | on when something crosses it | a LEGO string piece, a ray each tick |
| Sensors: motion (pawns and AI in a box), daylight, water/lava (`BrickFluid` query), **observer** (a brick in front changed) | inputs | `terrain_edited` already reports every change |
| Gates: AND, OR, NOT, XOR, latch, delay, pulse, counter | logic | -- |
| Lamp (a clear brick that lights) | output | the lighting rig's Glow and Lamp lights |
| Door, trapdoor, **gate tile** (a tile that turns passable when powered: Terraria's actuator) | output | device nodes |
| **Piston / lifter**, sticky piston | moves bricks | section 6 |
| **Dispenser** | fires the item in it: arrows, grenades, a gun's round, a bucket's water or lava | the weapons, grenades, buckets that exist |
| Dropper | drops items | `DroppedItems` |
| **Valve** | opens or shuts a water/lava source | `BrickFluid` sources |
| **Release brick** | lets go of the stud joints of the bricks touching it | the collapse survey (section 7) |
| Alarm | calls the nearest AI garrison | per-world AI, town garrisons |
| Speaker / note brick | sound | -- |
| Transmitter / receiver | wireless by colour | section 3.3 |

## 6. Pistons on this ground

### 6.1 Does the ground support it today?

**The data does; the motion does not yet.**

- Moving a brick in the field is possible now: read its cells, `clear_runs`,
  `fill_box` at the new place, `mark_placed` so it stays one brick. Falling sand
  does exactly this (cleared, drawn moving, written back where it lands).
- What is missing:
  1. **Motion.** The edit lands 37 ms later as a jump. A piston needs a stand-in
     brick drawn sliding (~0.15-0.25 s), with the cells written at the start and
     the stand-in hidden when the new tile swaps in (`TerrainStreamer._swaps`
     already swaps a finished tile in one frame).
  2. **Pushing the player.** The moving brick needs a short-lived kinematic
     body so it carries or shoves whoever stands there.
  3. **What moves with it** (6.3) and **what may not move**: bedrock, and
     ground too large to move (the push limit).
  4. **Cost.** Each push is a terrain edit and a tile rebake (9-14 ms on a
     worker). A few pistons are free; a fast clock driving forty is not. Limit
     pushes per tick, or keep a brick that keeps moving as a node until it stops.
- Chests and other devices are nodes: pushing them moves the node.
- After a push the collapse survey runs as for any edit, so a pulled support
  brings down what it held: that is free, and it is the best trap in section 8.

### 6.2 The studs: sliding a brick across studs looks wrong (it would)

In real LEGO a brick on studs cannot slide: its underside grips the studs. It
comes **off upward** (you pull it up), and a brick resting on **smooth tiles**
slides freely. So the rule falls out of LEGO itself:

| Push | What happens | Looks |
|---|---|---|
| **Up** | the brick lets go of the studs under it and rises: LEGO's natural way apart | right |
| **Down** | onto studs: it presses on and clicks | right |
| **Sideways, on smooth tiles** (or hanging free) | slides | right: tiles are a slide |
| **Sideways, on studs** | **hop**: lift one plate (off the studs), slide, set down and press, in ~0.2 s | right: what a hand does |

```
   side view, a sideways push over studs (the hop)

   1. rest          2. lift 1 plate     3. slide            4. press down
       ___              ___                     ___                 ___
   ]==|___|         ]==|___|           ]======|___|        ]======|___|
   n n n n n        n n n n n          n n n n n           n n n n n
```

Options considered:

- **Hop (recommended).** Works on any surface, reads as "popped off and
  re-seated", and the piston head (a 2x2 plate with anti-studs) can show the
  lift with a small tilt.
- **Slide only on tiles; stall on studs.** The most physical. Tile runs become
  "tracks" a builder lays, which is a nice idea, but most of the generated
  ground is studded (78% of flat plates), so pistons in the wild would mostly
  fail. Could be the rule for the **sticky** piston's pull only.
- **Ram (a second kind of piston).** Pushes hard enough to break the joints:
  the brick is knocked off as a falling piece (`PlanetPieces`), tumbles and
  breaks where it lands. Very good for traps; not a building block.

### 6.3 Clutch is slime

Minecraft needs slime blocks so a piston moves a group. In LEGO, **stud joints
already are the slime**: a brick pushed up takes everything clutched on top of
it. The group is the collapse's own joint graph (`find_detached_groups` with
the piston's brick cut loose). Rules:

- Push **up**: the brick and everything clutched above it rise; its joints
  below let go. Limit: **N bricks** (Minecraft's limit is 12; here 12 bricks,
  or about 96 studs of footprint), or the piston stalls.
- Push **sideways**: the brick and what is clutched above it hop together;
  what holds it at the sides (bonded neighbours) stalls the push, unless it
  is a ram.
- **Ground bonded into the hillside** is one huge group: a piston cannot move
  it. **Placed blocks, loose sand and gravel, and fallen pieces** move. This is
  Minecraft's "obsidian does not move", and it comes from the brick rule, not a list.
- **Sticky piston:** the head has studs; it clutches the brick in front and
  pulls it back (with the same group and limit).

### 6.4 Step size

A builder block is 2x2 studs by a brick, so a piston moves **2 studs**
sideways or **1 brick** up. The grid allows 1 stud and 1 plate, so a "fine
piston" is possible later (plate-high lifts, a door that moves 1 stud).

## 7. The release brick (the trap only this game can have)

When powered it **lets go of the stud joints** of the bricks it touches (in
the survey's terms: those joints are cut). The collapse survey then decides
what falls. A bridge built on release bricks drops as real pieces; a ceiling
of rock held by them comes down as rubble; a floor turns into a pit. No
special animation: it is the destruction system the game already has, started
by a wire.

## 8. Traps

| Trap | Built from | Countered by |
|---|---|---|
| **Collapsing floor / bridge** | pressure tile -> release bricks under the floor | spotting the stripe of conductive brick, shooting the wire, jumping |
| **Cave-in** | trip string -> release bricks in a cave roof; the collapse drops real rock | seeing the string; shooting it from a distance |
| **Sand drop** | trip -> piston pulls a support from under a sand store (sand falls as columns) | -- |
| **Arrow / gun wall** | trip or motion sensor -> dispensers loaded with arrows or a gun's rounds | breaking the dispenser; the wire is in the wall: shoot through |
| **Grenade chute** | pressure tile -> dropper of primed grenades (they break bricks) | outrun it |
| **Spike pit** | pressure tile -> pistons push spike bricks (LEGO cones and horns) up out of the floor | -- |
| **Crusher** | timer -> sticky pistons in a corridor ceiling, push down and pull back | timing |
| **Flood room** | door shuts (gate tiles) -> valve opens a water or lava source | breaking the valve or a wall: water flows out (BrickFluid) |
| **Trapdoor drop** | gate tiles go passable over a shaft | -- |
| **Ram wall** | rams knock wall bricks out at the player as falling pieces | cover |
| **Alarm** | observer sees a broken brick (the player digging in) -> alarm -> AI garrison comes | breaking the observer first |
| **Hidden door** | lever behind a painting brick -> pistons lift a wall section (the clutch moves it as one) | -- |
| **Lamp lure** | daylight sensor -> lamps on at night over a pressure-tile path | -- |

The theme: **traps use the game's own systems** (collapse, sand, water, lava,
grenades, guns, AI), and **the player's own weapons disarm them** because
the wire is a brick.

## 9. Open questions for the user

**Decided 2026-11-26 (the user):** in game it is **wire / wiring**: the
cable tile item is named "Wire" (id `cable` kept, so saves stand), the
generated `redstone ore` shows as "Wire ore" (`data/items/wiring.json`;
`MAT_REDSTONE` stays in code), the wrench says "Wire -- level ...".
Technic-style rotating power and other new systems are **parked**: finish
the build order (section 10) first, then plan whether they are still wanted.

**Defaults taken until the user says otherwise (2026-11-25):** the wire is
the section 3.3 mix (decided); nets carry a **level 0-15** (hydraulic
pressure needs one, section 11); pistons **hop** over studs, slide on tiles;
an electric piston pushes **12 bricks**, a hydraulic one by its pressure;
names still open; rotation later.

1. **Wire: visible part (section 3.3) or invisible links?** The recommendation
   is visible cable tiles + conductive bricks + a view tool + coloured
   wireless bricks.
2. **On/off only, or levels 0-15** (needed only for measuring sensors and comparators)?
3. **Sideways push over studs: hop, tiles only, or both** (hop for pistons,
   tiles-only for sticky pull)?
4. **Push limit:** 12 bricks like Minecraft, or by weight (studs of footprint)?
5. **Names.** "Redstone", "repeater", "observer" are Minecraft's words (see
   Docs/printed-brick-city-legal-brief.md for the project's line on look-alikes).
   `MAT_REDSTONE` can stay in code; the ore and items want their own names
   (e.g. copper wire, signal ore, cable tile).
6. Rotation (Technic axles, gears) as a second power later, for windmills
   and conveyors? It suits LEGO and Vintage Story/Create show it plays well.

## 10. Build order (decided; hydraulics added as stage 6b)

Small stages, each with a probe and a gate, each merged:

1. Cable tile layer (store, nets on a worker, own mesh, saved) + lever + lamp.
   **Built 2026-11-25** (section 13).
2. Button, pressure tile, trip string; gates, delay, pulse; the view tool
   (also the wrench: look, turn, take; section 12). **Built 2026-11-25**
   (section 14). The Ponder-style dioramas moved to their own stage, 2b.
2b. Ponder-style dioramas: a little animated scene per part, played from
   the inventory (section 12).
3. Door, trapdoor, gate tile; observer (from `terrain_edited`); sequencer
   brick; number tile. **Door, trapdoor, observer built 2026-11-25** (section
   15); gate tile, sequencer, number display **built 2026-11-26** (section 16).
4. Piston (plan in section 17): up first (unclutch + group + limit), then sideways with the hop,
   the stand-in slide, the kinematic shove; sticky piston. Moving groups are
   contraptions (section 12): one body, riders carried by contact.
4b. Turntable brick and winch (the same contraption mover).
5. Dispenser and dropper (items, arrows, grenades, gun rounds, buckets). **Built
   2026-11-27** (section 19; no arrows in the game: guns' rounds).
5b. Placer and breaker bricks. **Built 2026-12-11** (section 39).
5c. The cheap parts of section 40 (logic, keys, floor traps, charge brick,
   secret wall and button, loose ends). **Built 2026-12-11** (section 41).
5d. The medium parts of section 40 (crusher, blade, sensors, turret, laser
   and mirrors, float brick, smoke, boulder, glue and ice, pipe pieces, bow
   and primed grenades). Planned 2026-12-11 (40.3). Teleporters and
   minecarts: parked, to talk over.
6. Release brick (collapse), alarm (AI). **Built 2026-11-27** (section 19).
6b. Hydraulics (section 11), finite water only: pipes as a second medium of
   the same nets, hydraulic budget (12), hose reel,
   intake, pump, valve, outlet, pressure sensor, hydraulic piston. **Part a
   built 2026-12-08** (section 32: pipes, intake, valve, pressure sensor);
   **part b built 2026-12-08** (section 33: pump, hydraulic piston); **part
   c built 2026-12-08** (section 34: outlets, jets, leaks, lava pipes);
   **the pipe brick built 2026-12-09** (section 35); **the budget and the
   hose reel built 2026-12-09** (section 36). Stage 6b is done.
7. Transmitter/receiver, channel = two antenna colours; conductive brick variants.
8. Later: traps the world generates (dungeons, towers stamped into the field).

## 11. Hydraulics: water pressure as part of the wiring

### 11.1 What the water system gives today

- `BrickFluid` (MineWater.md) is cells of 1 stud x 1 brick with a level in
  half tiles, kinds source / flowing / falling / still. **Still water is a
  conserved volume** (whole units, never made or lost except by drying);
  sources are infinite (the sea, lakes, rivers, springs).
- It has **no pressure**: water does not rise up the far side of a U-bend
  (MineWater.md 4.5, "STA's compression term could add it later").
- From outside it offers what a hydraulic part needs, all CPU side and
  thread-safe: `cell_info(cell)` (fluid, kind, amount, capacity),
  `surface_at(p)`, `fluid_at(p)`, `place(cell, fluid, kind, amount)`,
  `remove(cell, amount)`, and `terrain_changed` when bricks move. Commands
  are applied with the next tick; queries read the last applied state.

So hydraulics do **not** need pressure inside the water sim. They need it in
the pipes, and the pipes are a wiring net.

### 11.2 The idea: a pipe is a wire whose level is pressure

- **Pipe parts** are a second medium in the same sparse layer and the same
  net code as cable tiles: a 1x1 hose tile laid on studs, a pipe brick that
  carries through a wall (as a conductive brick does), bends and T's. LEGO's
  own Technic pneumatics (pump, switch valve, cylinder, hose) are the look:
  real parts, seen and shot. A pipe never joins a cable: they are two nets.
- A pipe net's level is its **pressure, 0-15**, the same number a wire net
  carries, so every device that reads a level reads either.
- **Pressure comes from head**, read from the water, not simulated in the
  pipe: an **intake** brick under water reads its cell and the surface above
  it; pressure = the water's depth over the intake in bricks (0.42 m), capped
  at 15 (6.3 m).
- **Only finite water has pressure** (the user, 2026-11-25). An intake counts
  only STILL water (MineWater.md 4.2: a conserved volume). Sources -- the sea,
  lakes, rivers, springs, a source bucket's water -- give **0**: an intake
  dropped in the ocean does nothing. Pressure is something the player
  gathers: buckets carried up a hill, rain caught in a cistern (rain lands as
  still water, MineWater.md R10), a pond dug and filled. It falls as the
  water is used, and a pond's intake falls as the pond drains. A net with several intakes takes the
  highest. A reservoir built up a hill is a **battery you can see**: the dam
  is the charge, and a shot that breaches it empties it (the water runs out
  by its own rules).
- **A pump** is the bridge from the electric side: powered by a wire, it
  gives full pressure from any STILL water touching it, whatever the head
  (it moves a finite volume; next to a source it does nothing).
- **A valve** (a gate brick on a pipe, opened by a wire) joins or cuts two
  pipe nets. A **pressure sensor** turns pressure into a wire signal of the
  same level (hydraulic to electric).
- **Closed parts use no water.** A hydraulic piston or ram only reads the
  pressure (Technic cylinders are a closed system). Its push limit is its
  pressure: 1 brick per level (a 6 m head pushes 15 bricks, a puddle pushes
  none). Hydraulic pistons are the strong ones; electric ones push 12.
- **Open parts move real water.** An **outlet** brick on a pressured net
  `place`s water in front of it and the net `remove`s the same amount from
  an intake's cell, so still water is conserved: draining a pond into a room
  floods it by exactly the pond's volume. There is no infinite outlet: a
  pipe never carries source water. A **jet** is an outlet with force: it pushes
  bodies along its line (fountains, a trap that blows the player off a ledge).
- **A broken pipe leaks.** When a shot, a grenade or a collapse breaks a
  pipe cell of a pressured net, the break becomes an outlet: water sprays
  out until the net is valved off or the source is dry. Shooting a pipe is
  how you stop (or start) a hydraulic machine.
- **Lava pipes:** same rules, lava's tick (2 Hz). Lava burns wooden pipes
  (`material_burns`).

### 11.3 Why not real pressure in the water sim

Water rising through a U-bend, communicating vessels and pressure pushing
through gaps would need a pressure term in every cell (STA's compression),
woken over whole bodies. That is a change to the water's core rules, its
cost (a lake would never sleep) and its saves, for an effect players mostly
meet inside pipes. Pipes as nets read the water's state once a tick at
their intakes and cost nothing while still. If one day the water gets real
pressure, the intake reads it instead of the head; nothing else changes.

### 11.4 How it runs

- In the wiring tick (10 Hz): each pipe net whose intakes' cells changed is
  read again (`cell_info` at the intake, the water's last applied state);
  its pressure changes the devices on it as any level does.
- Outlets and leaks hand `place` / `remove` commands to the water for its
  next tick, at most a few units an outlet a tick (so a burst pipe gushes but
  cannot empty a lake in a frame), conserving still water.
- A pipe placed or broken rebuilds its net like a wire.
- Saved with the wire layer; the water saves its own cells as now.

### 11.5 Traps and machines it adds

| | Built from |
|---|---|
| Flood room | pressure plate -> valve -> outlets from a cistern's intake (the room fills by the cistern's volume) |
| Lava chute | trip string -> valve on a lava pipe -> outlet over a corridor |
| Water jet | motion sensor -> pump -> jet: blows the player off a bridge |
| Hydraulic crusher / gate | a reservoir's pressure drives rams that push 15 bricks; drain the reservoir (shoot the dam) to stop them |
| Drain trap | a valve opens a pipe under a pool: the water runs out and what floated sinks |
| Fountain, irrigation | outlets on a cistern net, refilled by rain (farming: Docs/MineFarming.md) |
| Leak sabotage | shoot an enemy base's pipe: it sprays and its machines lose pressure |

## 12. What Create (the Minecraft mod) teaches this plan (2026-11-25)

The user asked what in Create would help. Create's power is rotation
(axles, cogs) measured in stress units; its big idea is the **contraption**.
What carries over, what changes, what does not:

| Create | What it is there | Here | Stage |
|---|---|---|---|
| **Contraptions** | a mover (piston, bearing, rope pulley, gantry) turns a group of blocks into ONE moving entity, places them back as blocks when it stops; size has a limit | exactly section 6.1's stand-in, made general: the moving group is laid into a chunk (as the collapse's pieces are) and drawn and collided as one body, then written back into the field. One mover type gives pistons, lifts, gantries and turntables | 4 |
| **Super glue, chassis** | say which blocks move together | not needed: **stud clutch picks the group** (6.3). The inverse is the builder's tool: **a smooth tile does not clutch**, so a course of tiles is where a moving part ends (a door on a tile sill comes away from the frame) | 4 |
| **Mechanical bearing** | rotates a contraption: windmills, doors, drawbridges | a **turntable brick** (LEGO has turntables and hinges) turning a group in 90-degree steps on the stud grid, animated between. Drawbridge trap, rotating wall, revolving secret door | 4b |
| **Rope pulley, elevator** | lifts a group on a rope | a **winch**: a lift, a dropping cage, a portcullis | 4b |
| **Riding contraptions** | players stand on moving ones | the project's carried-by-contact rule (Hulls.md 7b.3): touching a moving group makes you its passenger | 4 |
| **Stress units, overstress** | sources give capacity, machines use it; over the limit the WHOLE network stops; one number to read | the **hydraulic budget**: a pipe net's pressure is its capacity, each ram moving takes its load (bricks pushed); over it, every ram on the net stalls until load falls or pressure rises. Simple, readable, and it makes the cistern's height matter | 6b |
| **Engineer's goggles** | look at a part: speed, stress, overstressed | the **view tool** (3.3) shows a net's level, pressure, load / capacity. Lesson from Create's add-ons (Stethoscope, Kinetic Lens): show the **whole net's** sum, not one part | 2 |
| **Wrench** | turn a part's facing, pick it up without breaking it | the same tool as the view tool: one hand for "look, turn, take" | 2 |
| **Redstone Link** | wireless, the channel is a PAIR of items in two slots | the antenna channel is **two colours** (two 1x1 rounds on top): many channels, hard to guess, each end still a brick | 7 |
| **Sequenced gearshift** | a small program: turn 90, wait, turn back | a **sequencer brick**: steps of "extend n / wait t / retract" set in a small panel. Crushers, airlocks, staged doors without a clock circuit | 3 |
| **Deployer, drill, saw** | a part that uses an item, breaks blocks, rides a contraption | a **placer** (lays a block from its slots) and a **breaker** (breaks the brick in front, as a pickaxe). On a piston: a wall that seals behind you, a tunnel bore | 5 |
| **Hose pulley** | lowers a hose to drain or fill a fluid body | a **hose reel**: an intake on a hose lowered into a pond or cistern; reads and draws STILL water only (11.2) | 6b |
| **Fluid tank** | stores fluid, multi-block | not a block: a cistern of bricks with real water in it is the tank (seen, shot, leaked). A compact tank brick only if play asks for it | -- |
| **Ponder** | hold a key over an item: a little animated scene shows how it works | **worth copying**: wiring is the hardest thing in the game to learn. A tiny diorama per part (lever -> cable -> lamp; piston hop; cistern -> ram) played in the inventory | 2+ |
| **Display link, nixie tubes** | show numbers from machines | a **number tile** (printed 1x2 tile) shows a net's level: counters, pressure gauges | 3 |
| Belts, funnels, chutes, trains, schematicannon | item logistics, transport, printing builds | out of scope for wiring; belts and funnels later with the inventory | -- |
| Rotation as the power itself | axles, cogs, RPM | **hydraulics take that role** (gathered finite water, a budget, sources you can see and break). Rotation stays a "maybe later" (9.6) | -- |

Create's warnings worth keeping: contraptions are entities and each costs,
so cap how many move at once (as PlanetPieces caps pieces); and its size
limit is a config number, as our push limit is.

## 13. Stage 1, built (2026-11-25)

`scripts/wiring/mine_wiring.gd` (`MineWiring`, a child of the mine world,
terrain frame, like the chests), items in `content/base/data/items/wiring.json`.

- **Cable tile** (`cable`, kind `wire`): RMB on the ground's top lays one in
  the plate cell over it (air, ground under). Drawn as a dark smooth tile
  with a cable on top, arms toward its linked neighbours; a powered net's
  cable glows orange, an unpowered one is dull copper. Two MultiMeshes for
  every cable, one small shader (instance colour, its alpha the glow);
  rebuilt whole when anything changes (fine at stage 1's counts; per terrain
  tile when big builds need it). No collider.
- **Links**: four sides, up or down a step of up to 3 plates (a brick), so a
  run climbs a placed block. Devices never join nets.
- **Lever** (`lever`, kind `device`): 1 stud x 1 brick, stands on ground;
  RMB turns it (whatever is in the hand); on, it drives 15. **Lamp**: lit
  while a net beside it is above 0 or a lever touches it; a clear brick that
  glows, an OmniLight (4.5 m, no shadow) while lit, a collider on WORLD.
- **The tick**: 10 Hz in `_process`, and only does work when something
  changed: changed cables re-flood only the nets they touched
  (`last_flooded`), then levels, then the drawing. Main thread for now: the
  flood is small; a worker when a large build shows a cost.
- **Breaking**: LMB on a cable (the builder aims at a cable lying on the top
  it looks at, and LMB takes it, not the ground) or a device; a shot at a
  cable's spot cuts it (`MineWorld._mine` asks the wiring after the chests); a
  grenade's blast clears its radius; `terrain_edited` runs `check` over the
  edit's box (a cell filled, or the ground under it gone). Survival drops
  the item. A block is not placed into a device; placed over a cable, the
  cable breaks.
- **Saved** in the world file beside the chests: `"wiring": {"cables": [x, y,
  z, ...], "devices": {"x,y,z": {"item", "on"}}}`.
- **The kit**: not added automatically (the kit's storage must start empty
  for `--gate=inventory`); in creative take them from the catalog (E,
  Storage).
- **Not yet**: the view tool, conductive bricks, sky light on the cables and
  devices in caves (they are lit as outdoors), lamps' lights are one
  OmniLight each (fine for tens, not hundreds).

Tests: `tools/probes/wiring_probe.gd` (headless, its own ground: nets,
climbing, devices not conducting, power, a cut, support, shots, blasts, the
partial re-flood, save round trip, items) -- 39 ok. `-- --gate=wiring`
(`scripts/wiring/wiring_gate.gd`): laid with the builder's RMB, aimed and
taken with LMB, the lever lights both lamps (one up a climb), a real shot
cuts a run (its lamp dark, the other branch lit), dug-out ground breaks a
cable, generated again: all back. Pictures `user://dev/wiring_on.png`,
`wiring_cut.png`.

## 14. Stage 2, built (2026-11-25)

All in `MineWiring` (DEVICES is the table: kind, height, omni, facing);
items in `content/base/data/items/wiring.json`.

| Device | Height | Drives | Does |
|---|---|---|---|
| button | brick | every side | RMB: 15 for 10 ticks (1 s) |
| pressure tile | plate | every side | 15 while a body's feet are on its top (and 5 ticks after) |
| trip hook | brick | every side | pairs with the first hook in FRONT of it within 12 studs that faces back, nothing solid or a device on the string's line; while a body crosses the string both hooks give 15 (and 5 ticks after) |
| AND / OR / XOR / NOT gate | brick | its front only | inputs at the back, left, right: AND = every side with something at it on; OR = any; XOR = an odd number; NOT = the back off |
| latch | brick | front | left sets, right resets (reset wins) |
| delay | brick | front | the back, 1-10 ticks later (RMB steps it; default 2) |
| pulse | brick | front | the back turning on gives 2/5/10/20 ticks (RMB steps; default 5) |

- **Facing.** A device that faces is laid facing away from the player (the
  camera's horizontal direction, `facing_of`); the wrench turns it a
  quarter to the right. Its output reaches only the net and the device in
  front of it -- so an OR is also a one-way joint. Gates show a white arrow
  at the front and a light on top while their output is on.
- **The tick.** Sensors, then drivers' outputs, then net levels, then
  lamps, then every gate's next output from what it reads, applied together
  -- each gate is one tick, and a NOT feeding its own back flips every tick
  (a 5 Hz clock), never a hang. The tick works only while something can
  change: a sensor, a gate, a running timer, or something changed.
- **The wrench** (`wrench`, kind `wrench`): in the hand in build mode, every
  cable is drawn again through walls (the same MultiMeshes, an unshaded
  material with no depth test), and a readout beside the cross-hair says
  what is looked at: a cable's whole net (level, cables, devices on it -- the
  Create lesson: the net's sum, not one part), a device's output, facing,
  inputs, its delay or pulse, its string, a lamp's state. RMB turns a
  facing device; shift + RMB takes any device back (into the inventory in
  survival).
- **Held RMB** repeats placing; a device is now used only on the press
  (`MineBuilder.rmb_repeat`): stage 1 turned a lever every 0.22 s while the
  button was held.
- **Bodies** are the player's feet (`player_feet_local`); AI pawns do not
  press tiles or trip strings yet (creatures do since section 21).
- Saved: each device's facing and setting beside its item and state.

Tests: `wiring_probe` 82 ok (stage 2: the button's second, the tile on and
off and not from above, the string paired / crossed / not from far above /
blocked by ground / unpaired by a turn / too far, every gate's truth
table, the latch remembering, delay 3 = on in the 4th tick, pulse 5 = 5
ticks, the clock, the OR as a one-way joint, the wrench readouts, facing
and settings saved). `--gate=wiring` stage 2 section in the real world:
a NOT laid by the builder faces away from the camera and lights its lamp,
the button darkens it for its second, the wrench's readout and x-ray, the
wrench turning a gate, a held RMB not turning a lever, the player standing
on a tile and crossing a string, all saved. Picture
`user://dev/wiring_gates.png`.

## 15. Stage 3a, built (2026-11-25): door, trapdoor, observer

- **Devices of more than one stud.** A DEVICES entry may have `w` (studs to
  the right of its facing) and `d` (studs to its front); `footprint` gives
  its bottom cells, `cells_of` every plate cell it fills, and an occupancy
  map (`_occupied`, cell -> its device) answers "what is here" for cables,
  devices and strings. `device_box` covers the footprint. Support per kind
  (`_supported`): a trapdoor by ground under or beside any of its cells,
  everything else by ground under every bottom cell. A multi-stud device is
  not turned by the wrench (taken up and laid again instead).
- **Door**: 2 studs wide (to the right of its facing), 14 plates tall (the
  room modules' door height), laid across the player's view. A wooden panel
  with a window and a handle hangs from a hinge at its left edge with its
  collider (WORLD): open, the hinge turns 90 degrees to the front, collider
  and all. Power from any side of its two studs turning on opens it,
  turning off shuts it (`power_in`); RMB opens or shuts it by hand between.
- **Trapdoor**: 2 x 2 studs, a plate thick, hinged at its back edge; open,
  it swings down (collider too), so whoever stood on it falls. Held by the
  ground beside it, so it lies over a pit. The same power and hand rules.
- **Observer**: a brick facing a way; it watches the stud in front of it,
  its height. Ground edits there (`check`'s edit box, from
  `terrain_edited`), a cable laid or taken there, a device's cells placed or
  taken there: 15 out of its BACK for 2 ticks (`OBSERVER_TICKS`). Not for a
  whole check, and not for loading a world.
- Saved: a door's or trapdoor's open state is its `on`.

Tests: `wiring_probe` 102 ok (stage 3a: the door's cells, no cable in it,
power open/shut, RMB, no wrench turn, breaking when its ground goes; the
trapdoor over a pit, not in mid-air, opened by a lever a step up; the
observer's 2-tick pulse at its back only, nothing for an edit elsewhere, a
pulse for a cable laid in front, none for a load). `--gate=wiring`: a door
laid by the builder faces across the view and a lever swings its panel and
collider open and shut; a real ground edit flashes an observer's lamp; a
trapdoor over a dug pit opens from a lever; all back after a reload.

## 16. Stage 3b, built (2026-11-26): gate tile, sequencer, number display

- **Gate tile** (`gate_tile`, Terraria's actuator): a 1-stud brick with a
  stud and a collider (WORLD). Powered, it turns see-through and passable
  (collider off). Gate tiles touching side by side or stacked a brick apart
  are one GROUP, open while any of them is powered (a flood over the group
  each tick) -- so a lever at one end opens a whole wall, or drops a whole
  bridge. Held by ground under it or by another gate tile under or beside it
  (a bridge hangs off one that stands; a gate tile does not yet fall when
  the one holding it goes -- it does since section 24).
- **Sequencer** (`sequencer`, a facing gate, Create's sequenced gearshift):
  its back turning on starts a program of steps out of its front -- ticks
  on, off, on, ... -- and a turn-on while it runs is ignored. RMB steps
  through `PROGRAMS` ([5,5,5], [10], [2,2,2,2,2], [20,10,20], seven 3s,
  [10,30,10]); the wrench shows the program. A program editor panel: section 25.
- **Number display** (`number_display`): a 2-stud brick facing a way with
  the level (0-15) of what touches it printed on its front (a Label3D). It
  drives nothing.
- Cable MultiMeshes are out of physics interpolation (they never move; it
  warned once when changed outside the physics tick).

Tests: `wiring_probe` 115 ok (stage 3b: a stacked and side-held wall is one
group, opened by a lever and shut again, a tile one stud apart its own
group, none in mid-air; the sequencer's pattern 11111000001111100000 with
its back held on, RMB picks the next program, saved; the display's 0 and
15, its label, driving nothing). `--gate=wiring`: a 6-tile wall opened and
shut by a lever with its colliders off and on, a display laid by the
builder reading 15, a sequencer's lamp lit-dark-lit-dark in the real tick,
all back after a reload.

## 17. Stage 4 plan: pistons (written 2026-11-26, before building)

What the code has to do, from what the ground gives (section 6, 1):

- **The unit that moves is a placed brick** (`BrickTerrain.mark_placed`,
  TerrainBond.md 1): a course of 1-15 x 1-15 studs, its cells in `g_placed`
  with their offset and size (`placed_at`, brick_terrain.cpp). Generated
  ground is bonded into the hillside and never moves (the piston stalls);
  sand and gravel (loose, 1x1 columns) may be moved one column at a time
  later.
- **C++ first (small):** bind `BrickTerrain.placed_rect(x, course, z)` ->
  `Vector4i(rx, rz, sx, sz)` or `(0,0,0,0)` (a wrapper over `placed_at`), so
  a script finds the brick in front of a piston without reading every placed
  cell (`get_placed` is the whole table). Needs the godot-cpp junction and
  SCons in the worktree (CLAUDE.md "Building"); build alone.
- **The group (clutch is slime, 6.3):** the brick in front, then every placed
  brick standing on a group brick's top studs (a placed cell in the course
  above any of its cells), repeated; for an UP push only the bricks above
  come along; for a sideways push the same, and a placed brick beside it in
  the push direction is pushed too (Minecraft's line). Limit 12 bricks
  (section 9); any generated ground, bedrock, a device or a chest in the way
  of the moved cells stalls the push.
- **The move:** read each brick's cells (material per plate via `solid_at`),
  `fill_box` air over all of them, `fill_box` them at the new place (one
  course up, or one stud sideways a push, so bricks stay on the stud
  lattice), `mark_placed` each brick again, one `terrain_edited` over the
  union (collapse survey, water, observers all follow). Pull (sticky) is the
  same backwards.
- **The look (6.1, 6.2):** the move is written at once; a stand-in (the
  group's bricks as boxes in one MultiMesh, the falling-sand way) animates
  from the old place to the new in 0.2 s -- straight up, or the HOP sideways
  (up a plate, across, down) -- and is hidden when the rebaked tiles swap in
  (~40-60 ms) or the animation ends, whichever is later.
- **The player:** a moving group shoves or lifts a body in its way: during
  the animation, the player's feet inside the group's box are moved with it
  (the carried-by-contact rule, Hulls.md 7b.3, kept simple: lifted on top,
  pushed when beside).
- **Devices:** a piston is a facing device that may also face UP (a fifth
  facing; the builder gives UP when the camera looks steeply down). Its head
  shows extended while powered; power rising pushes, falling retracts (a
  sticky piston pulls the brick back). A chest or device in front stalls it
  (moving those is later).
- **Cost:** one push = one terrain edit (a tile rebake on a worker, 9-14
  ms); at most 4 pushes a tick, the rest wait a tick.
- **Tests:** wiring_probe can test the group and limit rules only against the
  real field (placed bricks are C++ state), so a probe on a flat generated
  world or `--gate=wiring` checks: a placed brick pushed up one course and
  still one brick; a stack of 3 rides along; 13 stalls; generated ground
  stalls; sideways push lands one stud over, the brick beside pushed too;
  sticky pull brings it back; the collapse survey drops what a pulled support
  held; the player on a pushed brick is lifted.

Order: C++ binding -> group + move + stall (no animation) with tests -> the
stand-in animation and hop -> the player shove -> sticky piston.

## 18. Stage 4, built (2026-11-26): pistons

- **C++:** `BrickTerrain.placed_rect(x, course, z)` -> `Vector4i(rx, rz, sx,
  sz)`, the placed brick holding that cell, or zeros (over `placed_at`).
- **Piston** (`piston`) and **sticky piston** (`sticky_piston`), kind
  `piston` in `DEVICES`: a 1-stud brick with a collider. It faces a way or
  **up** (`FACE_UP` = 4, a fifth facing); the builder lays it facing up when
  the camera looks steeply down (`facing_for`, y < -0.75); the wrench turns
  +x, +z, -x, -z, up, +x (not while out). Power from any side but its front
  (`piston_power`); facing up, every side.
- **The push** (`_piston_push`, step 3a of the tick): power rising pushes
  what the head meets (`head_cells`, the stud in front at its height, or the
  course above). Air in front: the head goes out anyway. The group
  (`piston_group`): the placed bricks the head meets, every placed brick
  clutched on a group brick's top studs (repeated), and every placed brick
  in the way. It **stalls** (the head stays in, `last_stall` / the
  wrench's readout says why, and it tries again each tick) for generated
  ground in front or in any cell the group moves into (bedrock is generated
  ground), a cable or device there, a chest there, a move under way there,
  or more than 12 bricks. A step is **1 stud** sideways or **1 course** up
  (the plan's "2 studs" of 6.4 was for 2-stud blocks; 1 stud keeps any
  brick on the lattice). At most 4 pushes start in a tick
  (`PUSHES_PER_TICK`); the rest wait one.
- **The move** (`_move`, `_land`): the group's cells cleared at once
  (`clear_fn`, the edit marked `anchored` so the collapse waits); a stand-in
  (`_standin`: the bricks as boxes in one MultiMesh, studs on their tops in
  another, a kinematic body of the same boxes to stand on) waits until the
  tiles have rebuilt without the bricks (`tiles_fresh`, at most 0.35 s),
  then slides 0.2 s -- straight up or down, straight across when hanging,
  the **hop** (up a plate, across, pressed down) when it rests on studs --
  then the bricks are laid (`lay_fn`), marked one brick each again
  (`mark_fn`), and ONE `terrain_edited` covers the old and new places
  (collapse, water, observers, `check` all follow). The stand-in goes when
  the tiles show the new place (at most 0.35 s). Two edits, not the plan's
  one: written at once, the old tile and the stand-in drew the brick twice
  for 0.15 s; cleared first, it is never twice and never missing.
  A save (`to_save`) lays any move under way first (`finish_moves`): no
  brick is lost to a save mid-slide. Without a host (the probe) a move is
  written at once.
- **Held up by the piston:** the collapse leaves a loose group standing
  when one of its bricks rests on a piston's top or on its head's top while
  out (`MineWiring.holds`, asked by `ground_collapse.gd` for each group a
  survey lets go). Without it a brick laid on a piston, or pushed up by one,
  fell at once (a device is not ground). Held means anywhere in the chain:
  the brick on the piston's top (or its out head's), and every brick
  clutched on those, repeated (`_held_cells`) -- the survey handed back a
  1x2 laid on a 2x2 on a piston as a group of its own, and it fell. When the head comes in, a survey
  over what it held is queued (`_survey`): a plain piston that lifted a
  brick lets it fall. That is the trap of 6.1.
- **The player** (`_carry`, each frame of the slide): feet on the moving
  group's top are carried along and kept on it (lifted with it); beside it
  as it moves across, shoved by the same step; inside a rising group's box,
  lifted onto it. `MineWorld.shove_player_local(by)` moves the pawn or the
  walker. AI pawns are not moved.
- **Sticky** (`_piston_pull`): power falling, the brick past the head (and
  what is clutched on it, no line) comes back a step; if it will not (a
  device or ground in the way, too many), the head comes in alone.
- Items `piston`, `sticky_piston` (`wiring.json`, model `piston`: a grey
  body, the head plate in the item's colour). Saved: facing (4 for up) and
  `on` (out).
- **What rides along** (added the same day, the user's "not built yet"
  list): wires and devices standing on a moved group's tops come with it
  (`_shift_riders` moves them to their new cells as it lands; `check`
  leaves them be while they slide, `_riding`; their nodes slide with the
  stand-in). A **chest** on a group rides a move up or down
  (`MineChests.move`, `MineChests.riding`); a sideways push under a chest
  stalls, since chests keep to their 2-stud grid. **Sand, red sand and
  gravel** filling a whole course of a stud move as a 1x1 unit
  (`_loose_at`) and are laid loose again (not marked), so they still fall
  as sand does; part sand, part other is ground and stalls.
- **The head's stud:** while out, the stud in front is kept: no wire, no
  device, no block is put there (`_in_head`, `overlaps`), and no other
  piston pushes into it.
- **Hop or slide:** a sideways move hops only over studs (`hops`,
  `studded` = brick_terrain.h `material_studded`: road, farmland and glass
  are smooth tiles); on those, or hanging free, it slides plainly.
- **Lit where it is:** the stand-in uses the falling sand's sky-lit
  material, its sky and lava levels asked once just over the group's top,
  so it is dark in a cave.
- **Not yet:** fallen pieces (physics bodies) are not pushed -- that would
  be an impulse, the ram of 6.2, not a move; the stand-in is plain boxes
  with studs, not the bevelled bricks; a device riding is moved even if
  only one of its studs stood on the group (then `check` breaks it if it
  is no longer held).

Tests: `wiring_probe` 151 ok (stage 4, on placed bricks of the
probe's own -- `rect_fn`, `clear_fn`, `lay_fn`, `mark_fn` are the probe's
ground: up a course and still one brick; a plain piston leaves it; a stack
of 3 rides, a brick under an overhang does not; 12 move and 13 stall and it
retries; generated ground on the top or over the head stalls; sideways the
brick in its line goes too and a cable left without ground breaks; a lamp
in the way stalls; power at the front does not count; sticky pulls back
sideways and down; 4 pushes a tick then the fifth; facing up when looking
down, a gate never; the wrench's turn order; saved; a lamp, a wire and a lever ride up on a
lifted brick and still work; an out head's stud takes no wire, device or
block; hop on studs, slide on road; a course of sand moves and stays
loose, part sand stalls). `--gate=wiring` stage
4, real placed bricks (79 ok in all, 2026-11-27): laid with the builder
looking straight down it faces up; a 2x2 placed brick on it stands; the
lever pushes it a course up, still one placed brick, still standing on the
head; off, the head comes in and the brick falls; a stack of 3 rides up
with the player on top (lifted 0.42 m); 13 bricks stall; ground of the
world in front stalls a sideways one; sideways the brick in its line goes
too; a sticky one pulls its brick and the one on it back; a chest on a
lifted brick rides up, a chest on a brick pushed sideways stalls it; after
a reload the pistons are back (one facing up) and the pushed bricks are
where they were pushed. Picture `user://dev/wiring_pistons.png`.
Not seen in a test: the slide and hop as drawn (the gate checks where
things end, not how they move), a player shoved sideways, the stand-in's
cave light.
## 19. Stages 5 and 6, built (2026-11-27): shooter, dropper, release brick, alarm

The traps kit. Its code is `scripts/wiring/wiring_traps.gd` (`WiringTraps`,
static); MineWiring keeps the four in DEVICES and calls the kit at a few
hooks (placing, taking, the tick, the look, the readout, saving, `check`), so
the earlier devices and the kit stay apart.

| Device | Size | Powered by | Does |
|---|---|---|---|
| shooter (id `dispenser`, kept for saves) | 1 stud, a brick, faces | its back and sides (not its front) | 9 slots (RMB: the chest screen). Power turning on shoots ONE thing out of the front, the first slot that holds something (see below). Held on, nothing more. |
| dropper | the same | the same | drops one item of the first slot out of its front as a pickup (`DroppedItems`), whatever it is -- even a grenade or an arrow: it never shoots |
| release brick | 1 stud, a brick | any side | a real brick of the ground; powered, its cells turn to air and the collapse survey drops what it alone held; grips again 20 ticks (2 s) after the power goes |
| alarm | 1 stud, a brick | any side | a siren, a turning red light, and every zombie within 48 m called to it; again every 2 s while on |

**What a shooter shoots** (the user, 2026-11-27: the dropper only drops
pickups; the shooter shoots arrows, bullets and grenades that do damage, and
shoots anything else a distance as an item). Weapons do damage:

- **An arrow** (`arrow`, a new item, kind `arrow`): flies (`WiringArrow`,
  scripts/wiring/wiring_arrow.gd) at 30 m/s with gravity and a little lift
  (flat for ~10 m), a ray each physics step against what guns hit. A body
  with health takes 0.35 melee (21 at level 1: two arrows drop a zombie)
  through `DamageSystem.resolve`, as a round does; the ground or a wall stops
  it and it lies there as an arrow to pick up again. Arrows break no bricks.
  One used a turn-on. The damage is a placeholder: not in the Armory Ledger.
- **A gun**: one round through the weapon system. The dispenser makes its own
  `GunController` (the first time, again when the gun in it changes), aimed by
  a muzzle node at its front, the gun itself mounted there; `on_structure_hit`
  is the mine world's (a round breaks a whole brick, Docs/MineWorld.md 10),
  bodies take its damage, crits and all. The gun stays in the slot; its
  magazine is the stack's `ammo` and reloads by itself when empty, as the
  player's guns do (a pulse during the reload fires nothing).
- **A grenade**: thrown out of the front, as far as 17 studs or short of the
  first solid stud, onto the ground there (`Grenade.throw` with the player's
  services; its blast breaks bricks and hurts bodies). One used up.
- **A bucket**: a brick of its water (3 of its 9 tiles) poured as still water
  into the stud in front. **A source bucket**: its water or lava, as one brick
  of STILL fluid, never a spring -- finite only, as asked.
- **Anything else** (food, blocks, wire) is LAUNCHED: 9 m/s out of the front
  and a little up, a pickup where it comes down (dropped items slow as they
  fly: it lands about 2-4 m out). It hurts nobody.

**The release brick: why turning to air.** Section 7 says it "lets go of the
stud joints of the bricks it touches". The survey (Docs/TerrainCollapse.md
2-3) has no stored joints to cut: it packs the cells it looks at into virtual
bricks and solves them. So the simplest real mechanism is that the release
brick IS ground and stops being ground: a 1x1 brick, 3 plates, laid into the
field (`fill_box` + `mark_placed`, one brick) in a building colour (the
filament nearest a warning yellow, `MAT_FIL_BASE + f`), so **no new terrain
material and no C++**. Powered, its cells are cleared and `terrain_edited`
runs: the survey solves the box, and what was held only through the release
brick comes back as a loose group and falls -- a bridge, a floor, a cave roof,
as real pieces. A wire band with a copper stripe round it (glowing while let
go) and a yellow ghost while it is air show where it is.

- **Grip again**: 20 ticks after the power goes, if its cells are still air
  and nobody stands in them (else it tries again every second). The survey
  must see it gone first: an edit is surveyed after 0.1 s and on a worker, so
  a shorter hold could fill the hole back before the survey reads the field.
- **Edits at the end of the tick.** An edit runs `check` at once, which takes
  devices away; so the kit queues its ground edits (`trap_edits`) and makes
  them at the end of `tick()`, never while the tick or a check walks the
  devices. A just-laid release brick is `pending` until then (check leaves it).
- **It sits on the courses** (a laid block's lattice): placed on a top that is
  not a course's, it goes up to the next course that is all air (`snap`).
- **Held** by ground, or another release brick, against any of its faces --
  it may hang under a ledge or stand beside a cliff, as a block may.
- **Broken** when a cell of it is not solid while it holds (shot, blown,
  fallen with what held it): it is gone. Taken by LMB (it is aimed before the
  ground under the cross-hair), its cells go too. RMB with a block or a device
  in hand builds on its face, like any brick; the wrench's shift + RMB takes it
  back.
- Its cells are reserved while let go (`overlaps`): no block is laid into the
  hole.

**The alarm.** The mine world has no AI garrison (no AI world, Docs/MineWorld.md;
the planets' garrisons are elsewhere), so it calls the hostile creatures it
has: every zombie within 48 m gets `MobZombie.call_to(at)` -- it walks to the
alarm for up to 30 s unless it sees the player within 8 m first (then it
chases as ever) or gets there. Herds hear it as a loud noise (`MineMobs.noise`).
The siren is synthesised once (two tones, looped; the project ships no audio
files). Wolves and boars are not called yet.

**Not yet.** (Placer and breaker bricks: section 39.) A shooter that aims; a recipe
for arrows (creative catalog only); a bow; primed grenades (the grenade chute
of section 8: a dropper drops grenades as pickups, a shooter throws them);
creatures press tiles and trip strings since section 21 (the mine world has
no AI pawns); the alarm calls zombies only.

Tests: `tools/probes/wiring_traps_probe.gd` (headless, its own ground) -- 53
ok: arrows shot one a turn-on, other items launched, a dropper dropping even
an arrow; one item a turn-on, nothing held on or from the front, the throw's 17
studs and the wall stop, the bucket's 3 tiles, the gun staying, empty, the
dropper, RMB; the release brick's snap, its laying (one edit, a building
colour), letting go, the 2 s hold, waiting for a body to step out, shot out,
taken, stacked; the alarm's first call, its repeat and quiet; slots and a
let-go brick saved; the items and models. `-- --gate=wiring` ends with the
kit's section (`scripts/wiring/wiring_traps_gate.gd`; `--traps` runs it
alone): a dispenser laid and opened with the builder, a pressure tile -> a
shooter with a kit gun breaking a wall brick, a lever -> a shooter of arrows
hurting a zombie walking down its line, a button -> a shooter launching a
wire that lands as a pickup, a button -> a grenade that
breaks a wall, a lever -> a bucket and a dropper, a trip string -> four release
bricks under a bridge over a trench that falls by the collapse, then grip
again, an observer -> pulse -> alarm calling a zombie that walks to it (before the
trench is dug: a zombie stood at the trench's edge, its way over the fallen
bridge -- unverified, the creatures' nav), all
back after generating again. Pictures `user://dev/wiring_traps.png`,
`wiring_bridge.png`, `wiring_bridge_fell.png`.

## 20. Stage 7, built (2026-11-27): wireless links and wire bricks

`scripts/wiring/wiring_links.gd` (`WiringLinks`, static, `w` untyped as the
traps kit's), hooked into `MineWiring` at links, side nets, the rebuild,
`check`, the tick (step 3e), use, the look, the readout, drawing and saving.

- **Wire brick** (3.3 point 2): a terrain material, `MAT_WIRE_BRICK` (42),
  appended to the C++ `Material` enum (append only; name "wire brick", the
  dark grey filament, the constant bound). That is the whole C++ change:
  `ItemCatalog` makes every material a block item, so `wire_brick` ("Wire
  brick", the override in `wiring.json`) is laid by the builder, bonded,
  shot, dug and dropped like any brick, and a piston moves it. The terrain
  shader is not touched: an unknown material draws plain (no PBR set).
  - **In the nets:** a stud of a course of it is one node (`wires`, keyed
    by its bottom plate cell; a cable never shares a cell with it, as the
    wire brick is solid). It links to the wire bricks at its sides, over
    and under it, the cable on its top and the cables at its sides (any of
    its three plates); a cable to the wire brick it lies on and those at
    its sides; a device reads and drives the wire bricks at its sides (at
    any of its plates), not the one it stands on.
  - **Found and lost** by `WiringLinks.scan` over every edit's box
    (`check`, from `terrain_edited`): it reads the cells on the CPU
    (`solid_at`), so a shot, a pickaxe, a blast, the collapse or a piston
    moving one changes the net the next tick. A whole-world check (a box
    over 400,000 course-studs) does not scan.
  - **Drawn** with a copper band round each node's middle (one MultiMesh
    with the cables' shader): dull copper, glowing while its net is on. No
    tile rebakes for power.
  - Saved in the wiring's record (`"wires"`), trusted on load and set right
    by the next check over them.
- **Wire transmitter / wire receiver** (`wire_transmitter`,
  `wire_receiver`): a brick (a collider: found and shot) with two round
  antennas on top. Their two colours are the **channel** -- red, blue,
  yellow, green, white, black, orange, purple: 8 x 8 = 64 (Create's
  Redstone Link pair, 12); `setting` = first x 8 + second. RMB steps the
  first colour, **shift + RMB** the second (the builder sends "use2"); the
  wrench shows "channel red + blue" and what it sends or gets. A
  transmitter reads the level at its sides (a receiver of its own channel
  aside, or a pair side by side would hold itself on); each receiver gives
  the highest of its channel out of every side, a tick later (as a gate's
  output). **Range: every link the wiring has, the whole loaded world -- no
  distance limit.** A light on top shows sending / getting. Saved: the
  channel is the device's `setting`.
- Items and icons: `wire_transmitter`, `wire_receiver` (model `link`: a
  brick, two antennas).
- **Standing on a wire brick** (built the same day, from the user's "not
  built yet"): a device reads and drives the wire brick right under it --
  a lever on a wire wall powers it, a lamp, door, piston or link on one
  follows it. Gates and observers do not: their inputs and output have
  sides (`WiringLinks.side_nets`, `under`).
- **No latch through a wire:** a transmitter reading a net its own
  channel's receivers also drive leaves their part out
  (`net_level_without`), so a receiver wired back to its transmitter goes
  off with the lever. A loop through a gate is still a loop (a clock or a
  latch, as any gate loop is).
- **Left as they are, on purpose:** the band glows per node, not per face
  (the look only); links do not reach past the loaded world (a far circuit
  is frozen, section 4).

Tests: `wiring_probe` 170 ok (stage 7: the material; a check over an
edit finds three wire bricks as one net; a lever lights a lamp up and along
a wire-brick wall; the wrench reads a wire brick's net; one broken cuts it;
a cable on a wire brick's top joins it; saved; a receiver 40 studs away
follows its channel, another channel stays dark, RMB / shift+RMB step the
colours, the readout names the channel, no latch beside its own
transmitter, the channel saved; the wire brick is a block item named Wire
brick; the link models; a lamp on a powered wire brick lit, a NOT gate on
one not reading it, a lever on one driving it; a receiver wired back to its
transmitter goes off -- wiring_probe 201 ok with the gaps' checks).
`--gate=wiring` stage 7 (148 ok in all on 2026-11-28, a lever standing on
a wire brick lighting a lamp beside it included): a wire brick laid with
the builder (a 2x2 block: four nodes) is known to the wiring; a wall of wire
bricks, one up a course, carries a lever's power to a lamp; a real shot
breaking its lower brick cuts it; a receiver 14 studs off lights its lamp
from its transmitter, RMB on it steps its channel (dark), the transmitter
stepped too (lit), a shot breaking the transmitter darkens it; the wire
bricks and the receiver's channel back after a reload (`--gate=wiring` 120
ok in all, the traps kit's sections included, 2026-11-27). Picture
`user://dev/wiring_wire_bricks.png`. Not seen in a test: the copper band's
look and glow, the antennas' colours.

## 21. Creatures press tiles (2026-11-27)

Pressure tiles and trip strings read every body's feet (`bodies_fn`); in the
mine world that was only the player's. Now `_host_bodies` adds every living
creature of `MineMobs` (zombies, pigs, the herds' kinds): `creature_feet`
skips the dead and the held, and counts a far creature (its pawn asleep,
MineMobs' far tier) where it was last (`last_feet`). The mine world has no AI
pawns of its own (section 19), so creatures are all there is to add. A
zombie walking onto a pressure tile springs the trap; the alarm (19) calling
zombies onto one makes a loop the player can build.

Tests: `wiring_probe` (gaps): a creature's feet light a tile's lamp, a dead
one and a held one do not, a far one counts at `last_feet`. `--gate=wiring`
(gaps): a real zombie spawned on a pressure tile lights its lamp; killed, the
tile lets go.

## 22. Sky light on wires and devices (2026-11-27)

Section 13's "not yet": wires and devices were lit as outdoors, so in a dark
cave they glowed against black walls. They now take the sky light of their
cell the way chests and drops do (Docs/MineWorld.md 19), only in the mine
world and only with sky light on (`MineSkyLit` exists).

- **Wires** (tiles, wires, trip strings) are three MultiMeshes, so the level
  is per instance, the falling sand's way: `INSTANCE_CUSTOM.r` the sky level,
  `.g` the lava's block level (0..1). The wire shader is now a file,
  `shaders/wiring.gdshader`; with `#define SKY_LIT` in front (`wire_shader`)
  it includes `sky_lit.gdshaderinc` and writes AO, SPECULAR and the sun's
  share as `sky_lit_item.gdshader` does. A powered wire's glow stays (light
  of its own). The wrench's x-ray is unshaded and unchanged.
- **Asking**: `cell_light` keeps each wire cell's levels, asked through
  `light_fn` (MineSkyLit `levels_at`, its frame budget) when a wire is laid,
  and again for every wire within 16 studs and 16 courses of a ground edit
  (`check`'s box: light reaches 15), and once more 0.6 s later
  (`LIGHT_AGAIN`), with MineSkyLit's `dirty_box` for the devices: the sky
  level reads the tiles' baked tops, which lag an edit until the tile is
  rebuilt (the gate's first run read a fresh closed room as open sky). Not
  asked yet: drawn at the eye's level.
  A level that changed redraws on the next tick. The lava's own relighting
  (`lava_relit`) does not reach the wires (only an edit does): small.
- **Devices** are tracked by MineSkyLit like chests (`_light_device`): their
  StandardMaterial3Ds swapped for its sky-lit copies, shared per look. A
  mesh whose glow or see-through changes (a lamp's glass, a gate's light, a
  gate tile, the kit's glows) gets a copy of its own, and those changes now go
  through `set_glow` / `set_alpha`, which work on either material
  (`wiring_traps.gd` calls them through its `w`: it never names MineWiring),
  and a stage 7 link's antenna colours go through `set_colour` (its antennas
  get copies of their own too).
- Without a MineSkyLit (other scenes, `--no-sky-light`, the probe's
  wirings) nothing changes.

Tests: `wiring_probe`: wires laid with a light source of the probe's own take
its levels (15 open, 0 roofed), draw with the SKY_LIT shader and per-instance
data, and an edit asks the cells near it again; `set_glow` and `set_alpha` on
both materials. `--gate=wiring`: in a closed room (stone walls on the
patch, one 6 x 6 placed brick for its roof) a wire and a lamp are at sky
level 0, a wire outside at 15 (2026-11-27). The room took three tries: a
roof course of loose stone over it fell to the collapse (a course is held
through studs, not by its sides), and a pocket dug in the ground filled with
the gravel over it.

## 23. Lamp lights: the nearest few, the rest glow (2026-11-27)

Each lamp had its own OmniLight3D: fine for tens, not hundreds (section 13).
Now no lamp owns a light. The wiring keeps a pool of OmniLight3Ds (4.5 m, no
shadow, the old values), made once each as needed and never freed, and
`place_lamp_lights` hangs them on the lit lamps nearest the eye: when a lamp
lights or goes dark, when one is taken, and every 0.25 s while any light is
out (the eye moves). The rest of the lit lamps glow (their glass's emission,
as before) and light nothing.

How many: `lamp_light_cap()` -- `lamp_lights` if set, else Options > Video >
Lamp Lights (`BrickGridLight.near_max`: Off, 2, 4, 8) times two: 8 by
default, none with the option Off. The lighting rig's near lamps (Docs/
Lighting.md 6.5) work on the city's brick grid, which the mine world does not
have, so this is the same idea (the nearest N real, the rest a cheaper look)
on the setting the player already has. The eye is the mine world's `_eye`
(walking or flying). No frame times taken: the change only takes lights
away.

Tests: `wiring_probe`: of 12 lit lamps only the 4 nearest a probe eye (cap 4)
have lights, the eye moved moves them, all dark shows none, Off hangs none,
no lamp node holds a light. `--gate=wiring`: 12 lamps lit by a lever, as many
lights as the cap (8 at the test window's default settings), on the 8 nearest
the camera; the lamps taken, none.

## 24. Gate tiles fall when nothing holds them (2026-11-27)

Section 16 left a bridge of gate tiles hanging after the one holding it went.
Now `drop_unheld_gatetiles` floods support over every gate tile: held are
those standing on ground (and those riding a piston's move), then any gate
tile touching a held one -- on it, under it, or with cells beside its cells --
through any chain. The rest break (`remove_device`: their item drops in
survival). It runs at the end of every `check` (any ground edit) and on the
tick after any gate tile is taken (LMB, a shot, a blast, the wrench), so
breaking the tile that joins a bridge to its standing end drops the rest.
Placing is unchanged (`_supported`: ground under, or a gate tile under or
beside).

Tests: `wiring_probe`: a bridge of four tiles and one stacked on its far end
hang off the one that stands; taking the second tile drops the three past it
the next tick and keeps the standing one; with all five again, digging the
standing one's ground drops all five in one `check`. `--gate=wiring`: a
5-tile bridge over a dug trench falls whole when the ground under its
standing end is dug out.

## 25. The sequencer's program editor (2026-11-27)

RMB on a sequencer now opens a panel (`scripts/wiring/sequencer_panel.gd`,
`SequencerPanel`) instead of stepping to the next preset -- with anything in
the hand but the wrench, whose RMB still turns it (and shift + RMB still takes
it back). The key: RMB, because it is the device's own use (a delay and a
pulse step their setting on RMB too) and no other key is free in build mode.

- The panel: a row of number boxes, ticks on, off, on, ... (10 ticks = 1 s),
  each 1-100 (`STEP_MAX`), up to 16 steps (`PROGRAM_STEPS`); "+ step" adds a
  5, "- step" takes the last (never below one); a button for each of the six
  presets (`PROGRAMS`); "Done" or Escape closes it (Escape is taken before the
  pause menu sees it). Every change is the sequencer's at once
  (`MineWiring.set_program`; a run under way stops). The title says whether it
  runs its own program or a preset, and how long it is.
- While it is open the mouse is free, the walker held, and the builder takes
  no clicks (`MineWorld.inventory_open` is true); closing puts the mouse back.
  A sequencer broken while it is open closes it.
- **Saved**: a program of its own is the device's `program` (beside its
  setting) in the world file; `program_of` is it, else the preset. A
  sequencer given a preset again (a preset button, or `use_device`'s step,
  still there for scripts) drops its own program. The wrench's readout says
  "own program" or "program".

Tests: `wiring_probe`: an own program 2 on, 3 off, 1 on runs exactly
1100010000; steps are kept to 1..100 and 16; saved and restored; the preset
step drops it; the panel shows a preset's steps, typed 3, 7 and "+ step"
gives 3, 7, 5, "- step" stops at one, a preset button sets it, Done closes
it. `--gate=wiring`: the builder's RMB on a sequencer (a wire in the hand)
opens the panel with the mouse free and the builder held; a typed program
3, 4, 3 runs out of its front in the real tick; a real Escape key closes it
and does not pause; after generating the world again the program is kept.

## 26. Trapdoor: a player on it falls (2026-11-27)

A gate check only: section 15 tested that a trapdoor opens, not that it
drops anyone. `--gate=wiring` (gaps) digs a 2 x 2 pit 3 courses deep, lays a
trapdoor over it (held by the ground beside it) and a lever, puts the player
ON FOOT on the trapdoor (feet on its top), and turns the lever: the trapdoor
opens and the player's feet end up below the trapdoor's plate, in the pit.
The pawn (radius 0.26 m) fits past the hanging panel (0.56 m left of the
0.7 m pit).

## 27. Pistons: the stand-in as bricks, fallen pieces shoved (2026-11-27)

Section 18's two "not yet"s that were small:

- **The stand-in as the bevelled bricks.** A sliding group was drawn as
  plain boxes in a vertex-colour material. Now its bricks are one MultiMesh
  of `BrickNear.bevel_box_mesh()` with the mine world's brick material
  (`brick.gdshader`, the collapse pieces' look, its MineSkyLit copy with sky
  light on), each instance its brick's colour (PLA, material 0) and its
  middle in the custom data, as `brick_boxed.gdshaderinc` reads a box a
  brick; its sky and lava levels painted on the instance, asked once over the
  group's top as before. The studs on its tops stay the sky-lit cylinders.
  Without the mine world's brick material (a scene of its own) it is the
  plain boxes still (`standin_brick_material`).
- **Fallen pieces shoved.** A push now finds the collapse pieces
  (`host.collapse.pieces`, PlanetPieces bodies) in or touching the cells it
  moves into -- the group's, or the head's when it goes out into the air --
  wakes one that had settled, and gives it an impulse of the push's speed (a
  step in 0.2 s: 1.75 m/s sideways with 1.2 m/s of lift so it rides over
  studs, 2.1 m/s up). A piece resting on a lifted brick is thrown up a
  little rather than carried. `pieces_shoved` counts them.
- Still not done: a device riding is moved even if only one of its studs stood
  on the group (18); the head's own collider does not push the player.

Tests: `--gate=wiring` (gaps): a real push's stand-in is the bevelled box
with the brick material; a 2 x 2 brick dropped from 5 courses lands as a
piece in front of a piston, and the head going out wakes and moves it.

**All seven (21-27), 2026-11-27:** with stage 7 merged in, `wiring_probe` 196
ok, `wiring_traps_probe` 49 ok, `inventory_probe` 164 ok, `-- --gate=wiring`
143 ok (its gaps section,
`scripts/wiring/wiring_gaps_gate.gd`, runs before the traps kit; `--gaps`
alone). The gaps section starts flying (the save section before it ends on
foot) on a patch of its own 60 studs west of the eye.

## 28. Sensors and the counter, built (2026-11-27)

The user, after stage 7: sensors first (before generated traps, hydraulics,
placer and breaker). The traps so far could only be set off by a pressure tile,
a trip string or an observer. Code in `scripts/wiring/wiring_traps.gd` with the
traps kit (section 19); MineWiring has them in DEVICES and three one-line hooks
(RMB, the counter's `_gate_next` and RMB step).

| Device | Size | Gives | Does |
|---|---|---|---|
| motion sensor | 1 stud, a brick, faces | 15 out of every side | a body's feet (the player, a creature: the bodies the pressure tiles use, section 21) in the box in front: 1..reach studs out, a stud to each side, from a little under its feet to 1.2 m over them; the reach stops at the first solid stud in front (walls hide). RMB: reach 6, 10, 3 studs. Holds 5 ticks after the last body leaves. |
| light sensor | 1 stud, a plate | a LEVEL 0-15, every side | the sky light over it (`BrickTerrain.sky_light_at`, how open it is to the sky) times the daylight from the mine world's hour (the sun's height, the same curve as the sky), rounded. RMB: a night sensor (15 minus). Looks again every 10 ticks. |
| fluid sensor | 1 stud, a brick, faces | a level, every side | the water or lava in the stud in front, its course (`BrickFluid.cell_info`), 5 a tile, so 5/10/15. RMB: any, water only, lava only. Looks again every 5 ticks. |
| counter | a gate, faces | 15 out of its front for 5 ticks | its back turning on counts; at N (RMB: 2..10, default 3) it pulses and starts again; its right side turning on sets the count to 0. Count and N saved. |

- **Levels are real.** The light and fluid sensors give a level, not just on or
  off: a number display shows it, and anything that reads "above 0" (a lamp, a
  door, a shooter) reacts to any light or any fluid. Comparing levels (only at
  10 or more) needs a comparator gate: not built.
- **Always live.** A sensor keeps its timer above 0, so the wiring's tick keeps
  running while one is placed (section 14's "only what changes runs" does not
  hold for them). A motion sensor checks every tick (the bodies are a short
  list); the light and fluid sensors every 10 and 5 ticks.
- **Traps it makes:** a motion sensor beside an arrow shooter (an arrow wall
  with nothing on the floor to spot); a night sensor turning on lamps over a
  pressure-tile path (section 8's lamp lure); a fluid sensor at the bottom of a
  room that shuts its doors as it fills; a counter that lets two people over a
  release-brick bridge and drops the third.
- **Disarmed** like the rest: shoot the sensor, cut its wire, or walk round the
  motion sensor's box (it sees only in front, 3 studs wide).

Not yet: a comparator (level against a setting), a sensor that tells the player
from a creature, a counter's level output (its count as a level).

Tests: `wiring_traps_probe` 90 ok (the motion sensor's box: in front yes,
behind / beside / past its reach / past a wall no, the longer reach, the hold,
a lamp beside it; the light sensor's 15 / 0 / 8 and night 7; the fluid sensor's
10, water-only, lava-only 0, lava 15; the counter's 001, its short pulse, the
reset, RMB's N, all saved). `--gate=wiring` sensors section in the real world:
the player in front of a motion sensor lights its lamp, a zombie walking into
view sets off the arrow shooter beside it; a light sensor reads 12 or more at
noon on a number display, less under a roof, 0 at midnight; water poured in
front of a fluid sensor lights its lamp; a button pressed three times through
a counter flashes its lamp on the third only. Picture `user://dev/wiring_sensors.png`.

## 29. The wiring guide in the game (2026-11-27)

The user: instructions for the wiring like the farming guide. Built as the
inventory screen's **Wiring tab** (a lever icon, beside Farming; E opens the
screen): `scripts/wiring/wiring_guide.gd` (`WiringGuide`, the same shape as
`FarmGuide`).

- **How it works**, eight lines: getting the parts (creative catalog: there
  are no recipes yet), laying wire and what one circuit is, what gives and
  what uses power, levels 0-15, facing (placed facing away from you; gates'
  inputs and output), the wrench, ticks, breaking and disarming.
- **Every part by what it does**, each with its icon: wire and tools,
  switches, sensors, logic, shows and opens, moves bricks, traps, wireless.
  A part's lines are its item's own description (wiring.json) plus a tip
  where one helps (`TIPS`), so the guide never says something the item does not.
- **Traps to build**: arrow wall, collapsing bridge, cave-in, grenade nest,
  vault alarm, flood room, lamp lure, the third step -- each with how to
  disarm it where that is not obvious.
- A new wiring device must be added to `WiringGuide.GROUPS`:
  `wiring_traps_probe` fails when one in `MineWiring.DEVICES` is missing.
- Fixed with it: the sequencer's item text (RMB opens its program, section 25)
  and the wire's (no doc name in a player's text).

Tests: `wiring_traps_probe` 93 ok (the guide lists every device, every part
is an item, the page builds); `inventory_layout_probe` 33 ok (the Wiring tab
keeps the screen's size at 1280x720, 800x450, 640x400); `--gate=wiring`
opens E > Wiring: pictures `user://dev/wiring_guide.png`, `wiring_guide_2.png`.

## 30. Recipes for the wiring (2026-11-28)

The user picked recipes next, so survival can wire (until now every part came
from the creative catalog). Data only: `content/base/data/recipes/wiring.json`
and `content/base/data/smelting/wiring.json` (both folders are read whole
through ContentPacks, so the files just add).

- **Wire**: wire ore (the generated `MAT_REDSTONE`; breaking it gives the
  `redstone_ore` block item) smelts in a furnace, a 2x2 brick (12 cells) into
  16 wire.
- **By hand** (2x2 grid): lever (wood 3 + stone 3 + wire), button (stone 3 +
  wire), pressure tile (stone 6 + wire). The first trap needs no workbench.
- **At a workbench**, everything else, from wire with stone, wood, glass
  (smelted sand), iron and gold ingots; the cleverer the part, the dearer:
  gates 2-4 wire; latch, delay, pulse a material more; counter, sequencer,
  motion sensor and the wireless pair a gold ingot; piston wood + stone + an
  iron ingot, sticky piston = piston + 12 leaves (sap); shooter stone + wood +
  2 iron ingots; arrows 8 for wood 3 + an iron ingot; trip hooks come as a
  pair, gate tiles as 4, release bricks as 2, wire brick as 12 cells; the
  wrench is 2 iron ingots. Material counts are plate cells (3 = one 1x1 brick).
- The numbers are a first pass, not balanced against play: change them in
  the file (or the in-game recipe editor) freely.
- The guide's first line now says where parts come from (section 29).

Tests: `wiring_traps_probe` 97 ok (every part in the guide has a recipe, wire
ore smelts into wire, every wiring recipe is read and none is replaced by
another of its name, the three hand recipes have no station);
`inventory_probe` 164 ok, `inventory_layout_probe` 33 ok, `farm_probe` 208 ok
(the recipe book and furnace with the new tables).

## 31. The comparator, built (2026-11-28)

The user picked it next: the light and fluid sensors give levels (section 28)
but every part read "above 0" as on, so a lamp lit at the faintest dusk and an
alarm at the first drop of water. A gate (`comparator`, op `compare`, in
`wiring_traps.gd` with one hook each in `_gate_next` and the RMB step):

- **Alone**: its front gives 15 while the level at its BACK is at least its
  threshold, 1-15 (default 8). RMB +1, shift + RMB -1 (the builder's "use2",
  stage 7), round. The threshold floats over it as a number (a billboard
  Label3D) and is in the wrench readout ("needs 8").
- **Against a side**: with a wire or a part at its left or right, it compares
  the back against the higher of those instead: on while the back is above 0
  and at least the side's level -- two sensors against each other, or a
  number set by another circuit. The readout says "against its side: n".
- One tick, like every gate; its threshold is its `setting` (saved).
- Recipe: stone 3 + wire 3 + glass 3 at a workbench. In the guide's Logic
  group with a tip (a daylight-only door; an alarm at two tiles deep).

Tests: `wiring_traps_probe` 113 ok (15 over 8 on, 5 off, 8 on its threshold;
RMB 9 off, shift + RMB 8 on; round 1 <-> 15; the readout and the floating
number; a lever's 15 at its left against a back of 8 off, of 15 on; nothing at
the back off; saved). `--gate=wiring`: a light sensor -> comparator -> lamp,
lit at noon, RMB x7 to 15 shown over it, dark just after sunrise.

## 32. Hydraulics, part a: pipes, intake, valve, pressure sensor (2026-12-08)

The first of three steps of stage 6b (section 11; HandoffWiring.md 3): the
pipe nets and what reads and joins them. Pumps and the hydraulic piston are
part b; outlets, jets, leaks and lava pipes part c. Code:
`scripts/wiring/wiring_pipes.gd` (`WiringPipes`, static, `w` untyped, like
the traps kit), with small hooks in `MineWiring`.

- **Pipe** (item `pipe`, kind `wire`): a hose tile laid like a wire, on the
  top of the ground, joining pipes at its sides and up or down a brick. It
  is a cable cell of the same sparse layer that is also in `pipes`, so
  placing, breaking, shots, blasts, the ground going, riding a piston and
  saving are the wire's. A pipe **never joins a wire or a wire brick**: the
  flood follows one medium (`links`), and a net remembers which (`pipe`).
- **A pipe net's level is its pressure, 0-15**, drawn as a blue glow that
  grows with it. Electric parts never see pipe nets and hydraulic parts never
  see wire nets: `side_nets(c, s, pipe)` takes the medium, the wire one by
  default, so nothing built before changes. The pressure sensor is the
  bridge.
- **Intake** (a brick): pressure = the STILL water standing over it, in
  whole bricks (a course of water, 6 half tiles), from its own course up to
  the first course that is not full, 15 at most (6.3 m). Water only; a source,
  running or falling water in its course gives 0 -- the sea, a lake, a
  river, a spring or a source bucket has no pressure (section 11.2). It reads
  the water again every 5 ticks (the water's last applied state,
  `BrickFluid.cell_info`), and drives the pipe nets at its four sides.
- **Valve** (a brick): open while powered by a wire or a part beside it, or
  opened and shut by hand (RMB) between -- the door's rule. Open, it joins
  the pipe nets at its sides, and an intake right beside it: they all take
  the highest pressure among them. Shut, they are apart. It reads its power
  from the tick before (a valve takes a tick, as a gate does).
- **Pressure sensor** (a brick): the highest pressure of the pipe nets at its
  sides (and an intake right beside it), given as a wire level out of every
  side. A comparator, a number display or a lamp then reads pressure.
- One tick: intakes read, valves turn from their power, the pipe nets'
  pressures are worked out over the open valves, the sensors take theirs,
  then the wire nets as before.
- In the guide's new group **Water pressure** (and a ninth how-to line),
  with recipes at a workbench: pipes (8 from an iron ingot and glass), intake,
  valve, pressure sensor. First-pass numbers.

Tests: `tools/probes/wiring_pipes_probe.gd` (headless, its own ground and
water) -- 46 ok: pipes one net, never joined to a wire, climbing a brick;
the intake's 2 for 2.5 bricks, 15 at most, 0 for a puddle, a source, running
or falling water and still lava, the still courses under a source counted,
read again within 5 ticks; a lamp beside a pipe dark, a lever beside one no
pressure, a cut; the valve shut / powered / unpowered / by hand, an intake
beside it, two in a row; the sensor's wire level, a lamp, a comparator
against it, drained to 0, an intake beside it; the readouts; saved.
`wiring_probe` 201 ok, `wiring_traps_probe` 113 ok, `puzzle_probe` 135 ok
(unchanged). `--gate=wiring` (`--pipes` alone, `wiring_pipes_gate.gd`): a
stone cistern in the real world, still water poured 3 bricks deep with
`BrickFluid.place`, a lever outside opening the valve through a wire brick
in the wall, the sensor lighting a lamp outside through another; drained a
course; a shot cutting the pipe. Picture `user://dev/wiring_pipes.png`.

## 33. Hydraulics, part b: pump and hydraulic piston (2026-12-08)

The second step of stage 6b (section 11). In `wiring_pipes.gd`, plus the
piston's two hooks in `MineWiring`.

- **Pump** (a brick): while a wire (or a part) powers it and STILL water
  touches it -- in its own course, a course beside it or the one over it --
  it gives **full pressure, 15**, to the pipes beside it, however shallow the
  water: the bridge from electric to hydraulic, where the pressure sensor is
  the way back. Water from a source (the sea, a lake, a spring), running or
  falling gives nothing. It reads the water every 5 ticks, its power each
  tick (the tick before's wires, as a valve). An open valve or a hydraulic
  piston right beside a pump takes its 15, as with an intake. In part b it
  uses no water; the budget of section 12 (pumps and rams drawing on a finite
  volume) is for later.
- **Hydraulic piston** (item `hydraulic_piston`): a piston in every way
  (facing up or sideways, the group, the hop, riders, the stand-in, the
  collapse hook), whose power is the **pipe pressure** at its sides but its
  front (and an intake or pump right beside it there), never a wire. Its
  push limit is that pressure: **a brick a level**, so a puddle pushes
  nothing and a cistern 15 deep pushes 15 bricks, past a wired piston's 12
  (`piston_limit`; `piston_group` takes the limit). Too heavy for the
  pressure, it stalls ("more than 5 bricks") and tries again each tick, so
  filling the cistern starts it. The pressure gone, it comes in. A steel ram
  on a blue-grey body. Closed: it uses no water (section 11.2).
- Recipes at a workbench; both in the guide's Water pressure group with a
  tip.

Tests: `wiring_pipes_probe` 66 ok -- the pump: unpowered 0, powered beside a
puddle 15, dry 0, water beside or over it 15, only source water round it 0,
the lever off 0, feeding through a valve beside it; the hydraulic piston on
the probe's own placed bricks: no pressure (a lever beside it does nothing),
5 pushes a stack of 5, drained it comes in, a stack of 6 stalls at 5 and goes
at 6, 15 pushes 13, a pump drives it, the readout. `wiring_probe` 201,
`wiring_traps_probe` 113, `puzzle_probe` 135 ok (unchanged). `--gate=wiring
--pipes`, in the cistern of section 32: a hydraulic piston with 3 real placed
bricks on it stalls at pressure 2, pushes them a course up when a course of
water is poured in, comes in when the cistern is emptied; a pump on its pipe,
powered from outside through a wire brick, with a little still water round
it, sends it out again. Picture `user://dev/wiring_pipes_ram.png`.

## 34. Hydraulics, part c: outlets, jets, leaks, lava (2026-12-08)

The third step of stage 6b (section 11.2's open parts). In `wiring_pipes.gd`
(`flow`, run at the end of the pipes' tick), with small hooks in `MineWiring`.

- **Outlet** (a brick facing a way, or up): while the pipes at its sides
  but the front have pressure, it moves **a tile of real water a tick** out
  of its front (the stud in front at its course, or the course over it
  facing up), with `BrickFluid.place`, and takes the same tile from the
  net's feed with `BrickFluid.remove`: still water is conserved -- draining a
  cistern into a room floods it by exactly the cistern's volume, and a pipe
  never carries a source's water. The **feed** of a pipe net is the intakes
  and pumps giving it pressure, joined over open valves (`w.pipe_feed`,
  worked out each tick); the tile comes from the feed with the most
  pressure: an intake's column from its real top down (climbing past a
  stale top first), a pump's puddle. A full cell in front (still water on
  flat ground spreads slowly) piles the pour into the course over it, as
  `BrickFluid.place` piles a bucket (`STACK`, 2 courses); nothing goes into a
  solid stud, into the other fluid or running water; two moves before the
  water's next tick are never taken from (or given to) one tile
  (`w.fluid_seen`: the moves at a cell whose commands the water has not done,
  by `BrickFluid.commands_sent` / `commands_landed`; it once went by the cell's
  level, and a pond filled again in the same tick gave no more).
  A valve before it is its tap.
- **Water jet** (a brick facing a way, or up): an outlet with force. It
  pushes whoever stands in front of it -- `REACH0 + p / 3` studs out (2 at no
  pressure to speak of, 7 at 15), a stud wide, ended by the first wall --
  along its line at `2 + 0.6 p` m/s with 2 m/s of lift; facing up it throws
  them up. The push is the pawn's own `shove` (the tornado's), so the player
  and creatures still collide and it fades by itself. It sprays a tile every
  3 ticks.
- **Leaks**: a pipe of a pressured net broken by a shot, a blast or the
  ground going (`remove_cable(c, drop, leak)`; never one taken by hand)
  becomes a leak (`w.leaks`): its cell pours like an outlet while a pipe
  beside it has pressure, from that net's feed, until the net is valved off
  or runs dry. A pipe laid there again, or a device, mends it; the cell
  filled, or no pipe left beside it, ends it. Saved; while there are leaks
  the wiring keeps ticking.
- **Lava pipes**: an intake or a pump in still lava gives lava pressure by
  the same rules (the intake reads whichever fluid its own course holds; the
  column stops at the other); outlets, jets and leaks then pour lava, at
  lava's pace -- a tile every 5 ticks (2 Hz). Pipes are iron: nothing burns
  (section 11.2's wooden pipes do not exist).
- Recipes at a workbench; both in the guide's Water pressure group with
  tips, and the guide's ninth line says outlets, jets, leaks and lava.

Tests: `wiring_pipes_probe` 97 ok, its water moved by the probe's own place
and remove -- the outlet's tile a tick with the still water's total kept,
piling into the course over a full cell, stopping when both are full and
going on when they drain, a shut
valve, a wall, lava in front, facing up, a pump's puddle used up and then 0;
still lava's pressure and an outlet pouring lava every 5 ticks; a shot pipe
leaking with the total kept, saved, mended by a pipe, none when taken by hand
or with no pressure; the jet pushing a body in front (not behind, past its
reach or past a wall), farther at 15, up when facing up, spraying.
`wiring_probe` 201, `wiring_traps_probe` 113, `puzzle_probe` 135 ok
(unchanged). `--gate=wiring --pipes`, in the real world: a pond dug into the
ground, its pipe climbing two steps out, a jet pushing the player on foot
away, an outlet behind a valve pouring real water onto the ground until the
pond's pressure falls, and a shot pipe leaking. Picture
`user://dev/wiring_pipes_out.png`.

## 35. The pipe brick (2026-12-09)

Section 11.2's "pipe brick that carries through a wall": until now a pipe
could not leave a cistern (the tests of 32-34 had to put every part inside
the tank, or dig a pond with steps for the pipe to climb out). The user
picked it after part c.

- **Terrain material `MAT_PIPE_BRICK` = 43** ("pipe brick"), appended in C++
  after the wire brick, the same way (name, filament dark grey, the bound
  constant; nothing else in C++ treats it differently). ItemCatalog makes it
  the block item `pipe_brick` ("Pipe brick" via the override in
  wiring.json), laid by the builder as any block. Solid to water, players,
  edits, collapse: water never passes it, which is the point.
- **The wire brick's machinery, in the pipes' medium**: its course-studs are
  nodes in `wires` (keyed by their bottom plate cell) that are also in
  `pipes`. `WiringLinks.scan` runs once a material (`_scan_one`; a node of
  the other medium is the other scan's), so a wire brick dug and a pipe
  brick laid in its place swaps the node's medium. `links` and `side_nets`
  keep one medium: a pipe brick joins pipe bricks beside, over and under it,
  pipe tiles on its top or at its sides, and the hydraulic parts beside it
  (or standing on it); a wire brick beside it, a wire on it and a lamp
  beside it never see it. Drawn with the wire brick's band, blue, glowing
  with the pressure; the wrench reads "Pipe brick -- pressure n".
- **Leaks**: a pipe brick lost out of a pressured net with its cell now air
  (a shot, a pickaxe, a blast, a piston moving it away) leaks there (34),
  pouring while a pipe or pipe brick beside, over or under it has pressure.
- **Saving**: pipe tiles stay in `pipes`, the bricks' nodes in a separate
  `pipe_bricks` list beside `wires` (the ground keeps the bricks; the next
  check over them sets the nodes right anyway).
- Recipe at a workbench (stone 12 + pipe 4 -> 12); in the guide's Water
  pressure group with a tip.

Tests: `wiring_pipes_probe` 110 ok -- the library's material 43, a node of
both sets, pipes either side one net through a stone wall (4 past it), the
readout, a stacked one joining, a wire brick beside it and a wire on it
apart, a lamp beside it dark, a pressure sensor beside it reading 4, saved
as pipe bricks and back, dug out pressured: a leak and the far side 0, a
wire brick laid in its place a wire node. `wiring_probe` 201,
`wiring_traps_probe` 113, `puzzle_probe` 135, `inventory_probe` 166 ok.
`--gate=wiring --pipes`: the builder lays one (a pipe node); a stone tank
with a pipe brick in its wall at the intake's course (intake, pipe, the
brick, pipe, sensor) holds its water while the pressure sensor outside reads
the intake's 3 through the wall and lights a lamp; dug out, it leaks. (A
pipe brick with only devices beside it, no pipe, leaves no leak when dug:
a leak pours from a pipe beside it -- the first try of this gate had none.) Picture `user://dev/wiring_pipe_brick.png`. Main's
DLL needs an SCons rebuild after this merge (C++).

## 36. Hydraulics: the budget and the hose reel (2026-12-09)

The last two parts of stage 6b, as section 12 has them.

- **The budget** (Create's stress units): a pipe net's pressure is its
  capacity; each hydraulic piston that is out holds its **load**, the bricks
  it pushed (1 for a head pushed into air). A set of pipe nets joined over
  open valves is one budget. A new push goes only if the net's load plus the
  bricks it moves is at most the pressure ("over budget: 6 + 6 > 10"); a
  piston's limit is now its pressure minus the load the others hold. When the
  pressure falls below the load held (the cistern drains, a pump stops, the
  dam is shot), the net is **overloaded and every piston on it comes in**,
  dropping what it held -- section 11.5's "drain the reservoir to stop
  them". Pistons fed by the same intake or pump right beside them (no pipe)
  share its budget. The wrench reads a piston's load and the net's "load n
  of p"; a pipe's readout says the load too. The load is saved.
- **Hose reel** (a brick facing a way): its hose goes down the stud column
  in front of it, through air and water, to the bottom (at most 16 courses),
  and its end is an intake there: the still water standing over the end, in
  whole bricks, is its pressure (sources, running or falling water: 0), and
  outlets on its net draw from that column. Set one on a pond's bank or a
  cistern's rim: no pipe through the wall, no intake to sink. It drives the
  pipes at its sides; the hose is drawn as a thin dark line to its end.
- A piston that comes in leaves what it pushed where it was (non-sticky, as
  ever); in the game the collapse then drops it as pieces, so its head may go
  out again into the gap below -- 1 of the budget, which fits.
- Code: `WiringPipes.budget` (run last in the pipes' tick), `ram_budget`,
  `load_of_others`; `MineWiring.piston_limit` takes the others' load off;
  `pipe_group` / `pipe_load` on the wiring. The hose reel's end is read by
  `head_from` (the intake's head from any course cell); `FEEDERS` (intake,
  pump, reel) is what feeds a net, a valve, a sensor or an outlet.
- Recipe at a workbench (wood 6, iron 2, pipe 8); in the guide's Water
  pressure group with a tip; the hydraulic piston's tip says the budget.

Tests: `wiring_pipes_probe` 124 ok -- two pistons on one net at 10 with
stacks of 6 and 6: one pushes, the other stalls ("more than 4"), the
readouts' "load 6 of 10"; the cistern down to 5: the one out comes in (its
stack left), the other still stalls; 4 and 4 both go (8 of 10); the load
saved; two pistons on one intake beside them share it. The reel: its hose 4
courses down a pit, 3 over its end on the pipe behind it, an outlet on its
pipe drawing from the pit with the total kept, source water 0, no room in
front 0. `wiring_probe` 201, `wiring_traps_probe` 113, `puzzle_probe` 135,
`inventory_probe` 166 ok. `--gate=wiring` (`--pipes`): a real pit, a reel on
its edge reading 4, two pistons under three real bricks each -- one pushes,
one stalls -- and the pit drained to 2 brings the one out in. Picture
`user://dev/wiring_reel.png`.

## 37. Stage 4b: the turntable (2026-12-10)

Section 12's "turntable brick turning a group in 90-degree steps on the stud
grid": the mechanical bearing of Create, LEGO's turntable plate. The winch
(the rope pulley) is the next step.

- **Turntable** (item `turntable`, a 2 x 2 device a brick tall, laid in
  front-right of where it is placed as a trapdoor is). What it turns: the
  placed bricks clutched on its top studs and everything clutched on those --
  the piston's group (`piston_group` with no step: the stud clutch picks the
  group, 12 bricks at most, a chest on it stalls), with the wires and devices
  standing on them riding along (a device's facing turns with it). It turns
  **a quarter about its middle** (the corner where its four studs meet); a
  brick's rectangle turns with it (a 2 x 4 becomes a 4 x 2), so any shape
  turns, also one hanging past the turntable's edge.
- **Power**: RMB steps its mode -- step right, step left (each time its
  power comes on it turns a quarter that way: a revolving wall, a rotating
  bridge), swing right, swing left (it turns a quarter while powered and back
  when the power goes: a revolving secret door). A turn that cannot be made
  (ground, a device or another move in the way of where a brick would go, too
  many bricks) stalls and is tried again each tick, as a piston's push is.
- **The move**: the piston's mover made general. A move is a step OR a turn
  (`_move(g, step, turn, pivot)`): its cells map through `_map` (a step adds;
  a turn rotates about the pivot), `_land` lays each brick's turned rectangle
  and marks it, `_shift_riders` turns the wires and devices (and rebuilds a
  device's node for its new facing), and the stand-in is rotated about the
  pivot over the move's 0.2 s instead of slid; the player standing on it is
  turned with it.
- **Held up**: the collapse leaves what rests on a turntable's top standing,
  as on a piston's (`_held_cells`).
- **Bricks on top**: the builder lays a block in the hand ON a piston's or a
  turntable's top when that top is looked at (until now a device's face only
  took RMB as "use", so nothing could be built on a piston by hand). Any
  other hand still uses it there.
- **Saving**: its mode, how far it has turned, a swing's state and its power
  as last seen (`prev`) -- without that last, loading a world whose lever is
  on counted as a turn-on and turned it a quarter more (the probe caught it).
- Code: `scripts/wiring/wiring_turntable.gd` (`WiringTurns`: the geometry
  `turn_cell` / `turn_rect` / `turn_facing`, `pivot`, `group`, `evaluate`,
  the look); in `MineWiring`, `_move(g, step, turn, pivot)`, `_map`,
  `_boxes_moved`, `_carry_turn`, `_held_from`. Recipe at a workbench (stone
  12, iron 2, wire 2); in the guide's "Moves bricks" group with a tip.

Tests: `tools/probes/wiring_turn_probe.gd` (headless, its own placed bricks)
-- 26 ok: the geometry (right then left home, four rights home, a 2x1's
turned rectangles, facings as `right_of`); step right on and off, again,
step left; a clutched brick turning with it, a 4x1 hanging past the edge, a
NOT gate and a wire riding (the gate's facing turned); swing out and back;
ground in the way stalls and it goes once that is gone, 13 bricks stall; a
brick on it held up for the collapse; an empty one turning its disc; mode
and turns saved, no turn on loading. `wiring_probe` 201, `wiring_pipes_probe`
124, `wiring_traps_probe` 113, `puzzle_probe` 135, `inventory_probe` 166 ok.
`--gate=wiring` (`--turns`, `scripts/wiring/wiring_turn_gate.gd`): the
builder lays a turntable, then a stone block ON its top (aimed at, laid,
standing); a real 2x1 brick on it turns a quarter on a lever, still one
placed brick; swing right out and back. Picture
`user://dev/wiring_turntable.png`.

## 38. Stage 4b: the winch (2026-12-10)

Section 12's "winch: a lift, a dropping cage, a portcullis" -- Create's rope
pulley.

- **Winch** (item `winch`, a brick facing a way): it stands on a ledge or a
  wall's top; its rope goes down the stud column in front of it, from its own
  course, to the first solid course -- if that is a placed brick (or a course
  of loose sand or gravel), the rope hooks it; ground of the world: nothing
  to lift. At most 16 courses down.
- **What it lifts**: the hooked brick and everything clutched to it, ABOVE
  and BELOW (a portcullis's bars hang under its top bar; a lift's floor and
  what is built on it) -- real clutch both ways, 12 bricks at most, a chest on
  it stalls. The world's own ground is never part of it, so bars resting on
  the floor simply lift off it; a placed floor brick a group stands on is
  clutched to it and comes too (end such a group on a smooth tile or a gap).
  Wires and devices standing on it ride, as on a piston.
- **Power**: RMB sets its travel, 1-8 courses (default 3). Powered, it
  winches the group up one course at a time (the piston's mover, a step of a
  course up, one move after another) until it is that far up; unpowered, it
  lets it down the same way to where it started. Blocked (a brick over it, the
  ground under it), it stalls and tries again each tick. One winch moves while
  no other move is under way.
- **Held up**: the group hangs on the rope -- the collapse leaves everything
  clutched to the hooked brick standing (`_held_cells`), raised or not.
- **The look**: a drum on a frame; the rope a thin line from the drum over
  the front edge down to the hooked brick's top.
- A "dropping cage" is a winch's group with a release brick (section 19) in
  it, or a winch lowering fast: not a part of its own.
- The rope is wound in when the hooked brick reaches the winch's own course:
  a travel longer than that stalls there ("wound in") and keeps trying, as a
  stalled piston does.
- Saved: its travel (`setting`) and how far up it is (`raised`); its power is
  a level, not an edge, so loading a powered one moves nothing.
- Code: `scripts/wiring/wiring_winch.gd` (`WiringWinch`: `hook`, `clutched`
  -- both ways, `group` -- the piston's group of that set with its checks
  for a step of a course, `evaluate`, `held_cells`, the rope's look).
  Recipe at a workbench (wood 6, iron 2, wire 2); in the guide's "Moves
  bricks" group with a tip.

Tests: `tools/probes/wiring_turn_probe.gd` (now the turntable and the winch)
-- 38 ok, the winch's 12: a 1x1 hooked from a pillar's top; on, up 3 courses
one at a time, held up for the collapse; off, back down; a stack of 3 hooked
by its top lifted whole; a lamp on the lifted brick riding; ground over a
2x1's other stud stopping it a course up; a rope on the ground hooking
nothing; 13 clutched bricks stalling; RMB's travel; saved, no move on
loading. `wiring_probe` 201, `wiring_pipes_probe` 124, `wiring_traps_probe`
113, `puzzle_probe` 135, `inventory_probe` 166 ok. `--gate=wiring`
(`--turns`): a stone ledge, a winch on it, a portcullis of three real placed
bricks hooked under its rope, lifted two courses on a lever and still hanging
a second later, lowered back onto the ground. Picture
`user://dev/wiring_winch.png`.

## 39. Stage 5b: the placer and the breaker (2026-12-11)

Section 12's "a **placer** (lays a block from its slots) and a **breaker**
(breaks the brick in front, as a pickaxe). On a piston: a wall that seals
behind you, a tunnel bore" -- Create's deployer and drill.

- **Placer** (item `placer`, a brick facing a way): 9 slots, RMB opens them
  in the chest screen as a shooter's do (`WiringTraps.has_slots`). Each time
  the power at its back or sides turns on it lays ONE 1x1 brick (a course,
  3 plates) of the first block in its slots into the stud in front -- a
  placed brick (`lay_fn` + `mark_fn`, `BrickTerrain.mark_placed`), one brick
  as a block the builder lays, so it is drawn, broken and moved whole. It
  uses 3 of the stack (the plate cells, as the builder counts them); a slot
  with fewer than 3 is passed over. Its colour is the block's own (the first
  of its colours). Only into air: not into ground, a part, a chest or a body
  ("no room in front", "a part in front", "someone in front"). Items that are
  no block (arrows, wire, tools) stay in the slots.
- **Breaker** (item `breaker`, a brick facing a way, no slots): each power
  turning on breaks the brick in front, as the pickaxe does: a placed brick
  whole (every stud of its rectangle), loose sand or gravel a course of its
  stud, the world's own ground the brick `find_brick_cell` finds from the
  bitten cell (the pickaxe's main-thread path) with a sealed puzzle's runs
  left out (`PuzzleSites.filter_runs`). Never bedrock ("too hard"). A part is
  not bitten: a lamp is no brick, and a release brick (ground AND a part) is
  left. In survival what it breaks drops as one pickup of its block item; in
  creative nothing, as the pickaxe gives nothing.
- **Which course**: both work on the stud in front at the course holding
  their middle plate (`WiringBore.front`), so on a built floor (courses) the
  brick lines up with them; the breaker bites the first solid plate of that
  course, middle first.
- **Breaker reach** (RMB): 1 course, or 2 -- its own and the one under it.
  Standing on a brick in front of a piston, a reach of 2 clears the way for
  that brick too, so the piston can push both into the hole.
- **Riding**: both ride a piston's group, a turntable or a winch as any part
  does (`_shift_riders` moves the whole device, slots and all). A breaker or
  placer that has been switched on while a move is under way waits: the power edge
  arms it (`armed`, `timer` 1 keeps the wiring ticking), and it acts once no
  move is under way -- a moving group's bricks are in no cell while they
  slide.
- **At the end of the tick**: the act is queued on `trap_edits` (an entry
  `["bore", cell]`) and made in `WiringTraps.flush`, as the release brick's
  edits are: an edit runs `check` at once, which takes devices away, never
  while the tick walks them.
- **Saving**: the slots (a placer), the reach (`setting`) and the power as
  last seen (`prev`): loading a powered one is no turn-on (it would lay or
  break again on every load).
- **Traps** (the guide's list): SEALED BEHIND -- a pressure tile inside a
  doorway, a delay, placers in the wall beside it facing into it: whoever
  walks in is bricked in. BORE STEP -- a breaker of reach 2 on a brick in
  front of a piston, on one sequencer: breaker on, then piston out.
- **Not yet**: a bore that walks on by itself (a piston does not follow what
  it pushed; that needs Create's gantry or a mover that carries its own
  piston); a placer that lays pieces (slopes, tiles), chests or fluids (the
  shooter pours buckets); a placer in a chosen colour; a breaker that takes
  parts or detail pieces; breaking takes no time (no hardness, as the
  pickaxe).
- Code: `scripts/wiring/wiring_bore.gd` (`WiringBore`: `front`, `place`,
  `dig`, `bite`, `evaluate`, `act`, the looks and readout); the traps kit
  routes their power edge (`WiringTraps.evaluate`), slots, readout and saving.
  Recipes at a workbench: placer (stone 12, wood 3, iron 1, wire 2), breaker
  (stone 6, iron 3, wire 2). In the guide's new "Lays and breaks" group with
  tips, and two traps.

Tests: `tools/probes/wiring_bore_probe.gd` (headless, its own ground and
placed bricks, `WiringBore.pick_fn` for the world's ground) -- 38 ok: a placer
lays one placed brick a turn-on and uses 3, nothing more held on, no room,
laid again, too few, an arrow is no block, a body or a part in front; RMB
opens its slots; a breaker breaks a placed brick, a 1x2 whole, the world's
ground, nothing in air, leaves a release brick, a reach of 2 breaks both
courses; a breaker of reach 2 on a piston's brick clears the rock so the
piston pushes it in, a placer riding lays at its new front; slots, reach and
last power saved, no turn-on on loading; items and the guide. `wiring_probe`
201, `wiring_traps_probe` 113, `wiring_pipes_probe` 124, `wiring_turn_probe`
38, `puzzle_probe` 135, `inventory_probe` 166 ok. `--gate=wiring` (`--bore`,
`scripts/wiring/wiring_bore_gate.gd`): RMB lays a placer; loaded with stone it
lays a real placed brick; a breaker facing it breaks it, the placer lays it
again; a breaker bites a wall of the world's stone and in survival drops one
pickup; the piston bore step. Pictures `user://dev/wiring_bore.png`,
`wiring_bore_ride.png`. The whole `--gate=wiring`: 224 ok.

## 40. More parts for traps and puzzles: the list and the plan (2026-12-11)

After stage 5b the user asked for more kinds of parts for traps and puzzles,
then: "write every suggestion into the doc and plan to implement all of
them, all the cheap ones, then the medium ones; then we talk about the big
two". This section is that list and that plan. Nothing in it is built yet.

How the parts are sorted:

- **cheap**: mostly parts that already exist (a piston head, the grenade's
  blast, the shooter's slots, the number display), a new device in an
  afternoon.
- **medium**: a new device with new behaviour: something new hurts, moves,
  sees or is drawn.
- **big**: a new system. Parked until the user talks them over.

Every new device follows the rules that hold now: in `WiringGuide.GROUPS`
with a tip and a recipe (`wiring_traps_probe` fails otherwise), a probe
group, a part of `--gate=wiring`, saved, a ride on movers checked, and a
line in this doc as it is built (40.x below says "built" then).

### 40.1 The list

**Traps**

| Part | What it does | Cost | Built on |
|---|---|---|---|
| Spike strip | a floor tile; powered, spikes come up out of it and hurt whoever stands on it (again every second while up); down again when the power goes | cheap | the piston head's look, `DamageSystem.resolve` as the arrow hurts |
| Crumble tile | a plate tile that cracks when stepped on and falls a second later (a loose piece, as the trapdoor's drop); no wire. It does not grow back | cheap | the pressure tile's `_pressed`, the release brick's "turn to air" |
| Charge brick | a brick of explosive; powered (or shot, or caught in another blast) it goes off with the grenade's blast: bricks broken, bodies hurt. A mining tool too | cheap | `Grenade`'s blast, the shooter's `_throw_grenade` services |
| Spring tile | stepped on (or powered, a setting), throws the body up, or up and forward along its facing | cheap | the water jet's push (section 34) |
| Crusher | a piston, winch or turntable moving a brick INTO a body hurts it (today the move only shoves fallen pieces and carries riders). A ceiling that comes down | medium | the mover (`_move`), the stand-in's box against bodies |
| Swinging blade | a blade part on a turntable or a swinging arm: it turns back and forth while powered and hurts what its sweep touches | medium | the turntable's swing, the crusher's "hurt on contact" |
| Rolling boulder | a round brick: let go (a release brick under it, a piston behind it) on a slope it rolls as a physics body, hurts by its speed, breaks bricks it hits hard, stops as a piece | medium | the collapse's fallen pieces (physics bodies), a sphere |
| Smoke vent | powered, fills the room in front with smoke for a while: the player sees little, and motion sensors and turrets do not see through it | medium | a local `FogVolume`; the motion sensor's line test |
| Glue tile, ice tile | a floor tile: glue slows whoever walks on it (and holds a creature a few seconds); ice slides them on | medium | the walker's ground friction (outside the wiring: a hook in the player and the creatures' movement) |
| Turret | a shooter that turns to aim at the nearest body its motion box sees (line of sight checked), then fires its slot as the shooter does. Closes "the shooter does not aim" | medium | the shooter (`fire`), the motion sensor (`sees`) |

**Sensors and logic**

| Part | What it does | Cost | Built on |
|---|---|---|---|
| Keyhole brick and keys | keys are items in colours (as the antenna colours); a keyhole gives 15 while a key of its colour is in it (RMB puts the key in hand in / takes it out). "Find the key", doors only a key opens | cheap | the shooter's slots (one slot), the wireless colours |
| Item detector | faces a chest, shooter, dropper or placer: 15 while that holds the item it is set to (RMB with the item in hand sets it), or a level by how full it is. "Put the idol on the altar" | cheap | chests' contents, `WiringTraps.has_slots` |
| Toggle | a gate: each time its back turns on, its front flips on or off. One button opens and shuts a door | cheap | the gates (`op`) |
| Dice brick | a gate: each time its back turns on it gives out a random level 1-15 (or, set, a random one of its sides): roulette traps, doors that cannot be predicted | cheap | the gates |
| Timer brick | a gate with a number on top: powered, it counts down from its setting (5-120 s, RMB) showing the seconds left, and gives a pulse at 0. "Solve it before the room floods" | cheap | the number display's digits, the pulse |
| Counter level | the counter (section 28) also gives its count as a level out of its left side | cheap | the counter |
| Weight plate | a pressure tile that gives a level by what stands on it: a body 5, a pushable block 5, a dropped stack 1, loose bricks by count. Two plates and a comparator: a balance | medium | `_pressed`, `PuzzleBlocks.weighs_on` (MinePuzzles.md 13) |
| Sound sensor | hears gunfire, explosions, breaking bricks and a sprinting player within its range (RMB): sneak past, or the vault wakes | medium | `MineMobs.noise` (the noises the herds already hear), a hook where shots and blasts happen |
| Player or creature | a setting (RMB) on the motion sensor and the pressure tile: anyone / players only / creatures only. Closes "no sensor tells the player from a creature" | medium | `bodies_fn` giving what each body is |

**Puzzles**

| Part | What it does | Cost | Built on |
|---|---|---|---|
| False wall | looks like a brick of the wall round it (takes its colour when laid) but has no collider: walk through it. Secret rooms | cheap | a device drawn as a brick, no body |
| Hidden button | a button that looks like the wall's brick it is set into; RMB presses it | cheap | the button, the false wall's look |
| Rising water or lava room | a recipe of parts, not a part: the timer brick, a valve, outlets in the ceiling, a door on a NOT gate. Goes in the guide's traps with the timer | cheap | the timer brick, hydraulics |
| Laser and mirrors | an emitter sends a visible beam along the stud grid; a receiver gives 15 while the beam hits it; a mirror brick turns it 90 degrees (the wrench turns the mirror). Bodies cut the beam: a tripwire of light. Glass lets it through | medium | the wire's nets for the change test, a beam traced once per change, drawn as a thin glowing box |
| Float brick | a placed brick that rises with the still water round it and sinks as it drains, carrying what is clutched to it (as the winch does). Fill and drain rooms to move platforms | medium | the mover (`_move`), BrickFluid's still water, the winch's group |
| Pipe routing | elbow, straight and tee pipe pieces that join only on their openings; the wrench turns them. A puzzle kind: turn them until water reaches the outlet | medium | the pipes (section 32), the puzzle sites for the kind |

**Loose ends of what is built** (from the handoff's open items)

| Item | Cost |
|---|---|
| The alarm calls wolves and boars too (not only zombies) | cheap |
| Arrows get a row in the Armory Ledger (the damage is a placeholder): proposed to the user, who edits the ledger | cheap |
| A bow (the player shoots the arrows the shooter does) | medium |
| Primed grenades (a grenade that goes off by itself after a fuse: the grenade chute of section 8) | medium |

**Big (parked: to talk over with the user)**

| Part | What it does |
|---|---|
| Teleporter pads | pads in pairs on one channel (the wireless colours): step on one, come out of the other |
| Minecart rails | carts on tracks: transport, chases, a cart that triggers things it passes |

### 40.2 The plan: stage 5c, the cheap parts

In this order, each step merged on its own (small and often). The order puts
what later steps use first.

1. **Logic**: toggle, dice brick, timer brick, the counter's level. Gates
   (`op`) in MineWiring + WiringTraps; the timer's digits from the number
   display. Probe: a new group in `wiring_traps_probe` (each flips/rolls/
   counts on edges only, saved, no turn-on on loading). Guide: "Logic".
2. **Keys**: key items (one item per colour, `data.colour` as the antenna
   colours), keyhole brick (one slot), item detector. Probe: a key turns its
   keyhole on and the wrong colour does not; the detector sees an item go
   into and out of a chest and a shooter. Guide: a new group "Keys and
   detectors". Recipes: keys at a workbench (iron + a dye or a colour).
3. **Floor traps**: spike strip, crumble tile, spring tile. Damage numbers
   are placeholders as the arrow's are (proposed for the Armory Ledger in step 6).
   Probe: a body on the strip hurt once a second while up; the crumble tile
   falls a second after a step and stays gone; the spring tile's push.
   Gate: a zombie walked over a spike strip; the player on a crumble tile.
4. **Charge brick**: powered, shot or blasted it goes off with the
   grenade's blast (a chain of charges goes off one after another, a tick
   apart). Probe: powered and chained; the gate breaks a wall with one.
5. **Secret**: false wall, hidden button. They take the colour of the brick
   they are laid against. Probe: no collider, the look's colour; the gate
   walks the player through one.
6. **Loose ends**: the alarm calls wolves and boars; the rising-room recipe
   in the guide's traps (with the timer); the arrow's ledger row proposed.

Stage 5c is done when all six are merged; then the guide's TRAPS list gets
the traps they make (key vault, spike corridor, crumbling bridge, blasting
the wall).

### 40.3 The plan: stage 5d, the medium parts

1. **Hurt on contact**: the crusher (a mover's bricks moving into a body hurt it, then push it aside, as the stand-in already shoves pieces) and the swinging blade (a turntable mode "blade"
   plus the blade part). One helper for "this box swept into that body".
2. **Sensors**: player or creature (settings), weight plate, sound sensor.
   The noise hook goes where shots, blasts and breaks already happen in the
   mine world (a small change outside the wiring: say which in the commit).
3. **Turret**: the shooter that aims (turns its muzzle node and its facing
   for the throw; a ray for line of sight).
4. **Laser and mirrors**: emitter, receiver, mirror brick; the beam traced
   when something on its path changes (cells, devices, bodies crossing are
   checked each tick only along the traced line, not the world).
5. **Float brick**: the mover's step driven by the water level in its
   column; the winch's group and budget.
6. **Smoke vent**: a FogVolume box in front, for its setting's seconds; the
   motion sensor and the turret ask "is there smoke between" (boxes, not the
   renderer: no read-backs, CLAUDE.md).
7. **Rolling boulder**: a round brick part; let go, a physics body (as the
   collapse's pieces), damage by speed, rests as a piece to pick up.
8. **Glue and ice tiles**: a friction hook in the player's walker and the
   creatures' movement (outside the wiring area: small, said in the commit).
9. **Pipe routing**: elbow/straight/tee pipe pieces in the wiring; the
   puzzle KIND (a site that lays them shuffled) is the puzzles area's
   (scripts/puzzles/, another chat): offered to them, not built here.
10. **Bow and primed grenades**: weapons are the weapons area's
    (`scripts/guns/`, `scripts/combat/`). The wiring side (the shooter
    shooting a primed grenade, the dropper dropping one) here; the bow
    item and the fuse asked of that area or the user first.

### 40.4 After them

Then the build order goes on as it was: **8, generated traps** (rooms the
world stamps in, using these parts: key vaults, spike corridors, crumbling
bridges, laser halls), then **2b, the Ponder-style dioramas**. The big two
(teleporters, minecarts) wait for the user.

Open questions for the user, asked when their step comes (defaults in
brackets): damage of spikes, blade, crusher, boulder and charge [placeholder
numbers, as the arrow's]; does a crumble tile grow back [no]; keys used up
in a keyhole [no: they stay until taken]; does a false wall show itself to
the wrench's x-ray [yes].

## 41. Stage 5c, built: the cheap parts (from 2026-12-11)

Section 40.2's plan, step by step, with the user's go-ahead and the
defaults of 40.4 ("use your defaults"). Code of new parts that are not
traps kit devices: `scripts/wiring/wiring_logic.gd` (`WiringLogic`). Probe:
`tools/probes/wiring_parts_probe.gd` (all of 5c).

### 41.1 Step 1, logic (2026-12-11)

- **Toggle** (item `toggle`, a gate): each time its back turns on its front
  flips (on, off, on). RMB flips it by hand. Its state is the device's `on`
  (saved), and its back's power as last seen is saved too, so loading a
  powered one does not flip it.
- **Dice brick** (`dice_brick`, a gate): each time its back turns on it
  rolls. Mode "level" (default): its front gives a random level 1-15; mode
  "coin" (RMB): on or off. The roll holds until the next one and shows over
  it. (40.1's "or a random one of its sides" became the coin: a gate drives
  only its front, and a coin behind a NOT gate or two dice cover the same
  traps.)
- **Timer brick** (`timer_brick`, a gate): its back turning on starts a
  count down from its setting (5, 10, 15, 30, 60, 90 or 120 s; RMB up,
  shift + RMB down), the seconds left over it; at 0 its front gives a pulse
  of 5 ticks. A turn-on while it runs is ignored. Its right side turning on
  stops it -- the puzzle solved in time. What it has left is saved.
- **The counter's level**: the counter (section 28) now also drives its
  LEFT side with its count so far (0 up to N - 1): a wire there carries it,
  a number display shows it, a comparator reads it. Gates drove only their
  front until now: `_drive_sides` gives the counter two sides, and the level
  a device gives out of a side is `WiringLogic.side_out`.
- The guide's Logic group has the three with tips; the traps list has the
  RISING ROOM (a timer, a latch, a valve on a cistern, outlets in the
  ceiling; the puzzle's answer at the timer's right side). Recipes at a
  workbench: toggle (stone 3, wire 3), dice brick (stone 3, wire 2, glass 1),
  timer brick (stone 3, wire 3, glass 3).

Tests: `wiring_parts_probe` -- 38 ok: the toggle's flips, held, RMB; the
dice's rolls (the probe's `WiringLogic.roll_fn`), held, coin mode, twenty
real rolls in 1..15; the timer's setting, start, ignored turn-on, the pulse
at 0 (about 300 ticks for 30 s), stopped by its right side; the counter's
level at its left; all three saved, no turn-on on loading. `wiring_probe`
201, `wiring_traps_probe` 113, `wiring_pipes_probe` 124, `wiring_turn_probe`
38, `wiring_bore_probe` 38, `puzzle_probe` 180 ok.

### 41.2 Step 2, keys (2026-12-11)

- **Keys**: eight items, `key_red` .. `key_purple` -- the wireless antenna
  colours (`WiringLinks.COLOUR_NAMES`), a new item kind `key`. Separate items,
  not one item with a colour in its data: the recipe book, the creative
  catalog and the icons then show each colour. Recipe at a workbench: one
  iron ingot each.
- **Keyhole brick** (item `keyhole`, a brick, out of every side): a coloured
  ring on top, red at first; shift + RMB steps its colour (not while a key is
  in). RMB with a key of its colour puts the key in (taken from the hand):
  15 while it is there; RMB again gives it back (to the inventory, else
  dropped). Another colour does not fit and an empty hand is told what it
  wants. Taken or broken, its key falls out. Saved with its key. Default of
  40.4 kept: a key is not used up.
- **Item detector** (item `item_detector`, a brick facing a way, out of every
  side): looks at what is in front -- a part with slots (shooter, dropper,
  placer) or a chest (`MineChests.at_point`) -- every 5 ticks. RMB with an
  item in hand sets the item it watches for: 15 while that is in there. RMB
  with an empty hand clears it: then a level by how full it is (slots
  holding something of all slots, 1-15). Saved with its item.
- The builder hands its held item to these two (`MineBuilder._use_hand_part`,
  `WiringKeys.use_hand`); with the wrench they behave as other parts.
- **Fixed on the way**: a shooter or dropper did not save its power as last
  seen, so a powered one fired once more on every load. They now save it, as
  the placer and breaker do.
- Guide: a new group "Keys and detectors" with tips, the KEY VAULT trap.
  Recipes: keyhole (stone 3, iron 1, wire 2), detector (stone 3, glass 1,
  wire 2).

Tests: `wiring_parts_probe` -- 61 ok, the keys' 12: what an empty hand and a
wrong key are told, the red key in and a lamp lit, no colour change with a
key in, the key back and the lamp dark, the colour stepped, saved with its
key; the key items' colours. The detector's 10: a shooter's fullness, set
to arrows (0, then 15), saved, cleared, nothing in front, a chest (the
probe's `WiringKeys.chest_fn`) with and without its gold. The other wiring
probes as in 41.1, `inventory_probe` 166 ok.

### 41.3 Step 3, floor traps (2026-12-11)

Code: `scripts/wiring/wiring_floor.gd` (`WiringFloor`). Three tiles a plate
thick, a stud square, each with a collider to stand on.

- **Spike strip** (`spike_strip`): powered (any side), its spikes come up
  (a quick slide of nine steel points); whoever's feet are on it is hurt a
  quarter of a melee hit through `DamageSystem.resolve` (as the arrow
  hurts), again every 10 ticks while they stay; unpowered, down and safe.
  The player on foot and creatures (`WiringFloor.hurt`, the same reach of
  pawns as the jet's push). Damage: a placeholder, as the arrow's.
- **Crumble tile** (`crumble_tile`): stepped on (`_pressed`, so a creature
  or a pushable block too), it cracks and is gone 10 ticks (1 s) later --
  taken away with nothing dropped, its look falling and fading. It does not
  grow back (40.4's default). It may be laid out over a gap when the ground
  or another crumble tile is beside it at its plate; when its holder falls,
  it crumbles too (one standing is never broken by `check` for being
  unheld: `_supported` lets it be and `WiringFloor.evaluate` crumbles it).
  Needs no wire.
- **Spring tile** (`spring_tile`, facing): stepped on, or its power turning
  on, it throws whoever is on it 9 m/s up -- or (RMB) up and 7 m/s forward
  along its arrow -- through the pawns' shove (`WiringPipes.push`, the
  jet's). It rests 10 ticks before it throws again.
- Guide: in "Traps" with tips; SPIKE CORRIDOR and CRUMBLING BRIDGE in the
  traps list. Recipes: spike strip (stone 2, iron 2, wire 1), crumble tiles
  (stone 3: 4 tiles), spring tile (stone 2, iron 2, wood 2).

Tests: `wiring_parts_probe` -- 86 ok, the floor's 25 (the probe's
`WiringFloor.hurt_fn` and `WiringPipes.push_fn`): spikes hurt only the one
on them, at once and 10 ticks later, never while down; a crumble tile
cracks when stepped on, goes a second later, the one it held over a hole
goes next, one with nothing to hold it is not laid; a spring tile throws
straight up, rests, throws again, up and forward after RMB, fires on a
power edge. The other wiring probes as before.

### 41.4 Step 4, the charge brick (2026-12-11)

Code: `scripts/wiring/wiring_charge.gd` (`WiringCharge`).

- **Charge brick** (`charge_brick`, a brick, 1 stud): powered (any side) it
  goes off at the end of the tick (queued on `trap_edits` as `["charge",
  cell]`, made in `WiringTraps.flush`): taken away, then `Grenade.blast` at
  its middle (bodies hurt by distance -- 3 melee hits at the middle, a
  placeholder; guns lying near thrown; a bang the creatures hear) and the
  mine world's `blast` of radius 1.6 m (the largest a grenade's own brick
  blast reaches), which breaks the bricks, chests and parts in reach.
- **Chains**: `MineWiring.blast` and `MineWiring.shot` ARM a charge brick
  instead of breaking it; an armed one goes off a tick later. A row of
  charges then goes off one after another, a tick apart, each blast reaching
  the next.
- Guide: in "Traps" with a tip; BLAST DOOR (and a cave-in) in the traps
  list. Recipe: coal ore 6, stone 1, wire 1 (the grenade's coal).

Tests: `wiring_parts_probe` -- 95 ok, the charge's 8 (the probe's
`WiringCharge.blast_fn` calling `MineWiring.blast`): safe unpowered; powered,
gone that tick with the blast at its middle; the blast arms a second one 2
studs off, gone a tick later; a third out of reach stays; a shot arms it and
it goes off. The other wiring probes as before.

### 41.5 Step 5, secrets (2026-12-11)

Code: `scripts/wiring/wiring_secret.gd` (`WiringSecret`).

- **False wall** (`false_wall`, 1 stud, a brick tall): drawn as a brick of
  the wall it is laid in -- the material of the first solid brick beside it
  (its middle plate first), else under, else over, in that material's
  filament colour -- with **no collider**: walk straight through it. Held as
  a release brick is (ground on any face, or another secret part under or
  over it), so two stack in a doorway. 40.4's default kept: the wrench's
  x-ray shows it as a part (and its readout says what it is).
- **Hidden button** (`hidden_button`): a button (the button's kind and
  timing) drawn the same way, solid as a brick, held the same way. RMB
  presses it.
- Saved with the material they look like.
- Guide: a new group "Secrets" with tips. Recipes: false walls (stone 3,
  glass 1: 2), hidden button (stone 3, wire 1).

Tests: `wiring_parts_probe` -- 109 ok, the secrets' 14: the wall's material
taken (not the floor's), no collider, a second stacked, one in open air
refused, the readout; the hidden button's look, its collider, a lamp lit by
a press and dark a moment later; both saved with their look.

### 41.6 Step 6, loose ends (2026-12-11)

- **The alarm calls wolves and boars**: `MineMobs.alarm` calls the wolf packs
  and boar herds in reach (tempers `Herd.CALLED_BY_ALARMS`: predator, boar)
  that are not penned: `Herd.call_to` makes the alarm their home and puts
  them on their guard (wary); they go there and mill round it, as round a
  home. A herd already running away keeps running. Deer, rabbits and pigs
  still hear it as a loud noise and run (`startle`), as before. A small
  change in `scripts/mobs/` (the creatures' area).
- **The rising room**: in the guide's traps since step 1 (the timer brick, a
  latch, a valve on a cistern, outlets in the ceiling).
- **The arrow in the Armory Ledger**: proposed to the user, who edits the
  ledger -- a row for the arrow (0.35 of a melee hit, 30 m/s, wiring shooters
  only) and the placeholder damage of 5c's traps: the spike strip (0.25 of a
  melee hit a second), the charge brick (the grenade's blast, 3 melee hits at
  its middle).

Tests: `wiring_parts_probe` -- 113 ok, the alarm's 4 (herds without members
on a `MineMobs` of the probe's own): a pack and boars in reach called, a
penned herd and a pack out of reach not. `creature_probe` OK.

Stage 5c's six steps are done. `--gate=wiring --parts`
(`scripts/wiring/wiring_parts_gate.gd`) checks them in the real world: see
41.7.

### 41.7 The gate for 5c (2026-12-12)

`--gate=wiring --parts` (`scripts/wiring/wiring_parts_gate.gd`, after the
bore in the full run), on a dry stone plateau: the builder's RMB puts a red
key in a red keyhole and a lamp beside it lights, RMB again gives it back;
a zombie held on a spike strip is hurt when its lever goes on; a zombie on a
crumble tile and one on a spring tile (let go: a held creature presses no
tile, `MineWiring.creature_feet`) -- the tile gone about a second later, the
other thrown; two charge bricks in a stone wall go off as a chain and the
wall round them is broken; a false wall in a gap of a stone wall takes its
look and a ray through it hits the stone behind. Picture
`user://dev/wiring_parts.png`.

What the gate found, fixed:

- `WiringFloor.hurt` read a `Pawn` as a `Node3D` (it is not): the script
  error ended the tick's floor and charge work. It takes `pawn.chest()` now.
- The second charge of a chain was broken by `check` when the first one's
  bricks landed (the blast took its ground) before its fuse burnt down. A
  charge brick that loses its ground is now **set off** instead of broken
  (`MineWiring.check`), as a shot or a blast sets it off.

## 42. Stage 5d, built: the medium parts (from 2026-12-12)

Section 40.3's plan, step by step; the user: "go ahead and all medium
without asking". Probe: `tools/probes/wiring_medium_probe.gd` (all of 5d).

### 42.1 Step 1, hurt on contact: the crusher and the blade (2026-12-12)

- **The crusher** is not a part: every move of the mover (a piston, a
  sticky or hydraulic piston, a turntable, a winch; `MineWiring._move`) now
  hurts a body its bricks are driven into -- the cells the bricks go to that
  were not theirs, against each body's whole box (0.6 x 1.8 x 0.6 m over its
  feet) -- half a melee hit each move (`WiringFloor.crush`, a placeholder).
  Those standing on the group's top ride it and are not hurt. A ceiling on
  a winch lowered onto someone, a wall pushed into a corridor: crushers.
- **Swinging blade** (`blade`, a brick facing a way;
  `scripts/wiring/wiring_blade.gd`): powered (any side), its blade swings
  back and forth across its front; every 5 ticks whoever's body is in its
  sweep (3 studs out, 3 wide, two courses up from its foot) is hurt 0.4 of a
  melee hit (a placeholder). 40.3 said "a turntable mode plus a blade part";
  a part of its own needs no turntable and reads the same in the guide.
- `WiringFloor.hurt` takes `whole` (the body's box, not just the feet) and
  `skip_above` (riders) for these.
- Guide: the blade in "Traps" with a tip on crushers; CRUSHER HALL in the
  traps list. Recipe: stone 3, iron 3, wire 2.

Tests: `wiring_medium_probe` -- 9 ok: a piston pushing a brick into a body
hurts it once and not the one riding on top; pushing into air hurts nobody;
the blade still and harmless unpowered, hurting the one in its sweep at once
and 5 ticks later and never the one behind it, still again when off.
`wiring_probe` 201, `wiring_traps_probe` 113, `wiring_turn_probe` 38,
`wiring_bore_probe` 38, `wiring_pipes_probe` 124, `wiring_parts_probe` 115.

### 42.2 Step 2, sensors (2026-12-12)

Code: `scripts/wiring/wiring_sense.gd` (`WiringSense`).

- **Player or creature**: the pressure tile (RMB) and the motion sensor
  (shift + RMB; RMB still steps its reach) have a setting `who`: anyone /
  players only / creatures only. The wiring knows the players' feet apart
  (`MineWiring.players_fn`, the host's player); the rest of `bodies_fn` are
  creatures. A pushable block presses a tile set to anyone only. Saved.
  Closes "no sensor tells the player from a creature".
- **Weight plate** (`weight_plate`, a tile a stud square, out of every side):
  a level by what is on it -- a body or a pushable block 5 each, a dropped
  stack of items 1 each (`DroppedItems.drops` over it), 15 at most. Two and a
  comparator (side mode) make a balance (THE SCALES in the traps list). The
  puzzles' sum plates (MinePuzzles.md 13) weigh with blocks too; this is the
  wiring's part, a level for any circuit.
- **Sound sensor** (`sound_sensor`, a brick, out of every side): hears, within
  its reach (RMB: 8, 16 or 32 m), what is loud this tick -- `MineWiring.hear`
  (at, radius, why), called by the herds' noise (`MineMobs.noise`: the
  player's shots), by a blast (`MineWiring.blast`) and by an alarm -- and a
  player running (over 4.6 m/s, from their feet's move between ticks) within
  half its reach. 15 for 10 ticks after the last. A small change in
  `scripts/mobs/mine_mobs.gd` (noise tells the wiring).
- Recipes: weight plate (stone 2, iron 1, wire 1), sound sensor (stone 3,
  iron 1, wire 2, glass 1). In the guide's Sensors with tips.

Tests: `wiring_medium_probe` -- 31 ok, the sensors' 22: who on a pressure
tile and a motion sensor (the probe's `players_fn`); the weight plate's 0, 5,
10; the sound sensor's shot near, quiet a second later, too far, a longer
reach, walking not heard, running heard (the probe's `WiringSense.clock_fn`).
Other wiring probes, `puzzle_probe` 215, `creature_probe` as before.

### 42.3 Step 3, the turret (2026-12-12)

Code: `scripts/wiring/wiring_turret.gd` (`WiringTurret`).

- **Turret** (`turret`, a brick; the shooter's 9 slots, RMB): while powered
  (any side), every 10 ticks it finds the nearest body within 12 m it can
  see -- a straight line from its head to the body's chest (1.2 m over the
  feet) with no solid stud on it and no smoke across it (42.6) -- turns its
  head to it and fires one thing as the shooter does, along its aim: an
  arrow, a gun's round (the muzzle turned to the aim), a grenade thrown onto
  the target's stud, anything else launched. Its facing follows the side
  nearest the aim. Shift + RMB: who it shoots (`WiringSense` who). Closes
  "the shooter does not aim".
- The shooter's fire paths take an aim (`WiringTraps.aim_of`: a turret's
  `aim`, else the facing), and the grenade a target stud (`aim_at`).
- `scripts/wiring/wiring_smoke.gd` begins here with `WiringSmoke.blocks`
  (smoke across a line), used by the turret; the smoke vent is step 6.
- Recipe: a shooter, a motion sensor and 2 iron. In the guide's Traps with a
  tip; GUARD POST in the traps list.

Tests: `wiring_medium_probe` -- 38 ok, the turret's 7: nothing unpowered; an
arrow aimed at a body +x; turned to +z and fired again 10 ticks later; a
wall between: sees nobody, fires nothing; players only leaves a creature.
`wiring_traps_probe` 113 ok.

### 42.4 Step 4, laser and mirrors (2026-12-12)

Code: `scripts/wiring/wiring_laser.gd` (`WiringLaser`).

- **Laser** (`laser`, a brick facing a way): its beam goes out of its front
  along the stud grid at its middle plate, up to 64 studs, through air and
  glass (`MineBuildings.glass_material`). Always on; RMB: only while powered
  at its back or sides.
- **Mirror** (`mirror`, a brick with a pane across it): "/" or "\" seen from
  above (RMB flips it); a beam reaching it turns a quarter (`reflect`).
- **Laser receiver** (`laser_receiver`, out of every side): 15 while a beam
  ends on it.
- What stops a beam: a solid stud that is not glass, any other part, a body
  (the player's or a creature's 0.6 x 1.8 x 0.6 m box across the segment) --
  so a laser and a receiver behind a NOT gate are a tripwire of light. The
  path is worked out every tick (64 steps at most a laser) and drawn as thin
  unshaded glowing boxes under the wiring node, rebuilt only when the path
  changes; the readout says where it ends.
- Guide: a new group "Light beams" with tips; LASER HALL in the traps list.
  Recipes: laser (stone 3, glass 2, gold 1, wire 2), mirror (stone 1, glass
  3, iron 1), receiver (stone 3, glass 1, wire 2).

Tests: `wiring_medium_probe` -- 50 ok, the laser's 12: a receiver lit, cut
by a body, through glass, stopped by stone, round a corner by a mirror and
missed when it is flipped, a laser set to "while powered" dark and lit.

### 42.5 Step 5, the float brick (2026-12-12)

Code: `scripts/wiring/wiring_float.gd` (`WiringFloat`).

- **Float brick** (`float_brick`, a pontoon a brick tall): every 5 ticks it
  looks at the water beside its column (`BrickFluid.cell_info` by course;
  the probe's `WiringTraps.fluid_fn`). Water beside the course over its own
  (it is under water): it rises a course. No water beside its own course and
  nothing under it: it sinks a course. It carries what is clutched on its top
  (`WiringWinch.clutched`, both ways, 12 bricks) through the piston's mover,
  itself riding along as a part; with nothing built on it, it (and a part on
  it) simply moves (`_shift_riders`). Going down, its own cells are left out
  of the group's check (the bricks go where it was).
- Laid on ground or in water; one standing is never broken for being unheld
  (`_supported`): in air it sinks by itself. What stands on it is held up for
  the collapse (`_held_cells`). Any water lifts it -- still water, a lake,
  the sea (40.1 said "still water"; a float on the sea is still a float).
- Recipe: wood 4, leaves 2 (2 floats). In the guide's "Water pressure" with
  a tip; THE RISING FLOOR in the traps list.

Tests: `wiring_medium_probe` -- 57 ok, the float's 6: it stays with no water,
rises a course with its brick, rises again, sinks back to the ground with
the brick on it when drained, and rises alone.

### 42.6 Step 6, the smoke vent (2026-12-12)

Code: `scripts/wiring/wiring_smoke.gd` (`WiringSmoke`).

- **Smoke vent** (`smoke_vent`, a brick facing a way): powered (any side), it
  fills a box in front -- 7 studs out, 7 across, 12 plates up from its foot --
  with smoke that stays while it is powered and 3, 6 or 12 s after (RMB).
  The smoke is `MineWiring.smokes` ([{box, until, src, node}]), worked out
  each tick before the sensors.
- **What it hides**: motion sensors (`WiringTraps.sees`) and turrets
  (`WiringTurret.clear`) do not see a body when the line to it crosses smoke
  (`WiringSmoke.blocks`: boxes on the CPU, no renderer read-back). A laser's
  beam is not stopped by it.
- **The look**: a translucent grey box (unshaded, both faces), so the player
  inside sees little. Not a FogVolume: the mine world's environment has no
  volumetric fog, and the box costs one draw.
- Recipe: stone 3, coal ore 3, wire 1. In the guide's Traps with a tip;
  SMOKE AND SPIKES in the traps list.

Tests: `wiring_medium_probe` -- 64 ok, the smoke's 6: a motion sensor sees a
creature, the vent powered hides it, a line through the cloud is blocked,
the smoke lingers after the power goes and is gone 3 s later.

### 42.7 Step 7, the rolling boulder (2026-12-12)

Code: `scripts/wiring/wiring_boulder.gd` (`WiringBoulder`, a `RigidBody3D`
with the part's rules as static functions).

- **Boulder** (`boulder`, a round stone 2 x 2 studs, 6 plates, facing a
  way): it waits while it stands on something. **Let go** when powered (any
  side) or when nothing is under it any more (a release brick let go, the
  ground dug out -- one left unheld is never broken by `check`, it rolls):
  the part is taken away and a sphere of radius 0.38 m, 120 kg rolls from
  where it stood, nudged 1.6 m/s the way it faced, then wherever the slope
  takes it.
- **Rolling**: a body it meets is hurt by its speed (`hit_melees`: nothing
  under 1.5 m/s, 0.15 of a melee hit a m/s, 1.5 at most -- placeholders), at
  most every 0.5 s; a brick it hits at 4.5 m/s or more breaks
  (`BrickTerrain.break_brick`, 4 a roll at most). Still for 1.5 s, or after
  25 s, it stops as a boulder item to pick up and lay again.
- Recipe: stone 12. In the guide's Traps with a tip; THE TEMPLE RUN in the
  traps list.

Tests: `wiring_medium_probe` -- 70 ok, the boulder's 6: it waits on the
ground, is let go when powered, and when its ground is dug out (not
broken); its damage by speed. The roll itself (physics on real ground) is
`--gate=wiring --medium`'s.

### 42.8 Step 8, glue and ice tiles (2026-12-12)

- **Glue tile** (`glue_tile`) and **ice tile** (`ice_tile`): floor tiles a
  plate thick, no wire. Each tick `WiringFloor.floors` finds the pawns
  standing on them (the player on foot, creatures; `ground_of` reads the
  part under the feet) and sets the pawn's new `floor_speed` (glue: 0.3 of
  the legs' speed) or `floor_grip` (ice: 0.08 of the grip), and puts them back
  to 1 when the pawn steps off (`MineWiring.floored`: only those the wiring
  set).
- **In the pawn** (`scripts/pawn/`, a small change outside the wiring):
  `Pawn.floor_speed` multiplies the walk's speed as `speed_mult` does;
  `Pawn.floor_grip` scales the player's ground acceleration and friction
  (`PawnMoves`: slow to start, slow to stop) and, for creatures' plain walk
  (`Pawn._walk`), blends the old velocity toward the wished one instead of
  taking it at once. Both 1 everywhere else, so nothing else changes.
- Recipes: glue tiles (stone 2, leaves 4: 4), ice tiles (stone 2, glass 2: 4).
  In the guide's Traps with tips; THE SLIDE in the traps list.

Tests: `wiring_medium_probe` -- 77 ok, the floors' 5: glue and ice read under
the feet, nothing beside; a pawn's two values start at 1. `moves_probe` 39,
`pawn_probe` 7 ok (the player's moves and the pawn unchanged). The slide and
the slow walk on real ground: `--gate=wiring --medium`.

### 42.9 Step 9, pipe pieces (2026-12-12)

- **Straight, elbow and tee pipes** (`pipe_straight`, `pipe_elbow`,
  `pipe_tee`; bricks facing a way): open at their front and back (straight),
  front and right (elbow), front, left and right (tee). Plain pipe tiles join
  every pipe beside them; a piece joins only the pipe nets on its open sides
  and the pieces whose open sides meet its own -- in `WiringPipes.evaluate`
  each piece is a node of the valves' union (a valve always open between its
  openings, `openings`). Its pressure is its joined set's (shown by its
  joint's glow and the readout). RMB turns it a quarter (the wrench too).
- The routing **puzzle kind** (a site that lays a grid of pieces turned
  wrong) is the puzzles area's (`scripts/puzzles/`, another chat's): the
  pieces are what it needs; a hand-built one is the PIPE PUZZLE in the
  guide's traps list.
- Recipes: 2 straight or elbow pipes from 2 pipe and 1 stone, 2 tees from 3
  pipe and 1 stone. In the guide's "Water pressure" with tips.

Tests: `wiring_pipes_probe` -- 129 ok, the pieces' 5: an intake's 3 through
two straights to the pipe after them; the second turned a quarter: 0; turned
back: 3; an elbow carries it round the corner and not on.

### 42.10 Step 10, the bow and primed grenades (2026-12-12)

40.3 said these are the weapons area's to ask about; the user said to build
all of 5d without asking. Both stay on the wiring's side of the line: no
gun, no arsenal change.

- **Bow** (`bow`, a new item kind `bow`): a hand item of the mine builder.
  RMB with it shoots one arrow from what is carried (creative: free) along
  the eye -- the shooters' arrow (`WiringArrow`: 30 m/s, 0.35 of a melee hit,
  lying where it lands to pick up) -- at most one every 0.7 s
  (`MineBuilder.shoot_bow`, before any target: it shoots at the sky too). Its
  damage is the arrow's placeholder; the Armory Ledger row is the user's
  (41.6).
- **Primed grenade** (`primed_grenade`, kind grenade): a dropper lets it fall
  LIVE (`WiringTraps.fire`'s "primed": `Grenade.throw` onto the ground under
  its front) instead of dropping a pickup -- section 8's grenade chute. A
  shooter or turret throws it as a grenade; in the hand it throws as one.
  A plain grenade in a dropper is still a pickup.
- Recipes: bow (wood 3, wire 1), primed grenade (a grenade, wire 1). In the
  guide's Traps with tips; GRENADE CHUTE in the traps list.

Tests: `wiring_medium_probe` -- 81 ok, the primed grenade's 4: let fall live
under the dropper's front, a plain one still dropped, the two items' kinds.
`inventory_probe` 166 ok. The bow's shot: `--gate=wiring --medium`.

### 42.11 The gate for 5d (2026-12-12)

`--gate=wiring --medium` (`scripts/wiring/wiring_medium_gate.gd`, after
`--parts` in the full run), on a dry stone plateau: a piston drives its brick
into a held zombie (hurt, `crushed` counted); a zombie in a blade's sweep is
hurt; a turret set to creatures only shoots a zombie 6 studs off; a laser's
receiver lit, then dark with a zombie in the beam; a motion sensor sees a
zombie, then not through a smoke vent's cloud (its look in the scene); a
zombie on an ice tile has the ice's grip; a float brick in a walled pit
rises as still water is poured round it; a boulder let go off a ledge rolls;
the bow shoots an arrow. Picture `user://dev/wiring_medium.png`.

What the gate taught (gate setup, not the parts):

- A turret set to anyone shoots the nearest body -- the player flying over
  the patch was nearer than the zombie. The gate sets it to creatures only.
- Held creatures are left out of the wiring's senses (`creature_feet`, so
  the traps gate's held zombies press no tiles); the turret, laser and smoke
  checks count the gate's held zombies in by wrapping `bodies_fn`.

## 43. Teleporters and minecarts: the plan (2026-12-12)

The "big two" of section 40.1. The user's ideas and answers, then the plan.
Teleporters first, then minecarts.

### 43.1 What the user asked for (2026-12-12)

- **Distance**: entering a portal whose far side is not loaded: hide it
  behind the portal's effect, lower the view distance while it happens, wait
  for the near tiles at the far side to load, move the player, let the old
  place unload and go on loading the new one.
- **Pre-warm** (a game setting, the user's pick): near a portal, the far
  side's near tiles load ahead, so walking in is near instant.
- **Everything goes through**: the player, creatures, items. A creature near
  a portal when its ground unloads is saved with the portal, with a chance to
  walk through and come out of the other side. The two portals share what
  passes, so it can appear at the far one. Now and then a creature of the FAR
  portal's biome walks out of the near one -- never when the near portal is
  shut in (the pen check the creatures already use, `free_reach`).
- **Items** waiting for a side to load are kept by the portal and come out
  there when it loads, still moving as they were (a toss comes out tossed);
  with both sides loaded the hand-over is instant.
- **Shape**: both -- a standing doorway and a floor pad, the same channels.
- **The streamer** (the terrain area's code) gets a small opt-in "extra
  focus" for pre-warming; the commit and this doc say so.
- **Biome spawns**: a data table of which creatures live in which biome.
- **Rails**: one brick wide first; wider later.

### 43.2 Teleporters: the plan

T1. **The parts and near teleports.** A *portal* (a standing doorway, 3
    studs wide, 5 courses tall, facing a way: you walk through its front)
    and a *teleport pad* (2 x 2, a plate). Channel: two antenna colours, as
    the wireless (RMB, shift + RMB). On one channel they go round in a ring
    in the order they were laid. A body or a dropped item entering one comes
    out of the next, facing out of it, keeping its speed. Step off before it
    takes you again (no ping-pong). A setting: always on / only while
    powered. Arriving gives a pulse out of every side. Both ends loaded:
    instant. Effect: a swirl in the doorway, a flash at both ends.
T2. **Far teleports for the player.** The far side not loaded: the screen
    fills with the portal's effect, the view distance drops for the trip
    (the streamer's and the caves' radii), the camera's streaming focus
    moves to the far portal, the player waits (frozen, safe) until the
    tiles round it are built (`tiles_ready`) and the caves under it, then
    lands, the radii come back, the old place drops behind (the streamer's
    own hysteresis). The origin shift is applied if the jump crosses it.
T3. **Pre-warm** (setting "Pre-load portal destinations", in the settings
    menu, default on): within ~12 m of a portal whose far side is not
    loaded, the streamer gets an extra focus a small square round the far
    portal (1 tile either side, caves too); one at a time, dropped when the
    player walks away. Then T2's wait is near nothing.
T4. **What crosses to an unloaded side.** Each portal keeps an inbox
    (saved): items (stack, velocity) and creatures (kind, hp) sent to it
    while its ground is not loaded, let out when it is. Creatures: a wild
    animal within a few studs of a portal when the player leaves it behind
    is not deleted but kept by the portal; on unloading, with a chance, it
    goes through instead (into the other portal's inbox).
T5. **Biome arrivals.** `content/base/data/creatures/biome_spawns.json`
    (biome -> creatures and weights). Now and then (minutes) a creature of
    the far portal's biome walks out of a loaded portal -- unless that
    portal is shut in (`free_reach` from its front fails, as a pen is
    judged), or a setting / the portal's power says no.

Each step: a probe group (`tools/probes/wiring_portal_probe.gd`), a gate
part (`--gate=wiring --portals`), the guide, recipes, this doc.

### 43.3 Minecarts: the plan (after the teleporters)

M1. **Rails** one brick wide: a tile layer on top of bricks, joining their
    neighbours into straights and curves, saved, broken with their ground. A
    **cart** that follows the rails (not free physics): pushed, ridden (RMB
    in, jump out; carried by contact), speed, friction.
M2. **Slopes**: rails climb or drop a course to the next stud; gravity.
M3. **Wired rails**: booster (powered push, or brake), switch (a junction
    turned by power), detector (a pulse as a cart passes), stop (holds a
    cart until powered). A cart at speed hurts what it hits (the crusher's
    path).
M4. **More carts**: a chest cart, carts bumping carts. Wider track later;
    generated mine tracks come with stage 8.

## 44. Teleporters, built (from 2026-12-12)

Section 43.2's plan. Code: `scripts/wiring/wiring_portal.gd`
(`WiringPortal`); the player's jump in `scripts/terrain/mine_world.gd`
(`portal_jump`). Probe: `tools/probes/wiring_portal_probe.gd`. Gate:
`--gate=wiring --portals` (`scripts/wiring/wiring_portal_gate.gd`).

### 44.1 T1, the parts and near teleports (2026-12-12)

- **Portal** (`portal`, a standing doorway: 3 studs across its facing, 5
  courses, posts and a lintel with colliders, a violet swirl in the opening
  that has none) and **teleport pad** (`teleport_pad`, 2 x 2, a plate).
- **Channel**: two antenna colours, as the wireless (RMB the first, shift +
  RMB the second), shown as two little antennae on top. On one channel the
  ends go round in a ring in the order they were laid (`order`, saved): two
  are a pair, three or more a one-way loop.
- **Who goes**: everything in its volume (a portal's opening and a little
  either side; a pad's top) -- the player, creatures (`Pawn.place` by the
  feet), dropped items (keeping their speed), rolling boulders. A portal
  turns what comes through by the two doorways' facings: walking INTO one's
  front, you come OUT of the next one's front, your speed and look turned
  with it. A pad keeps the way you were going.
- **No ping-pong**: what arrives counts as inside the far end (`incoming`,
  carried into its next look) and goes again only after it has left it.
- **Power**: with nothing wired to it, always on; with a wire or part
  touching it, only while that powers it (a lever, a keyhole, a timer).
  Arriving gives a pulse of 5 ticks out of every side.

### 44.2 T2, far jumps for the player (2026-12-12)

- `MineWorld.portal_jump(feet, dir, vel)`: the ground round the far end
  built (`portal_loaded`: its tile and the eight round it in the streamer,
  and the cave sections round it, `TerrainDeep.ready_box`) -- the player is
  placed at once. Not built: the screen washes violet (`_portal_veil`), the
  streamer's and the caves' radii drop for the trip (1 tile, 2 cave
  sections), the player flies there (no collision, no gravity) and is held
  until the ground is built (20 s at most), then lands on foot, the radii go
  back to what they were (only the radii: `apply_view` lays the far tier out
  again), and the veil fades. The old place drops behind by the streamer's
  own hysteresis; the origin shift follows the eye as ever.
- `portal_busy` keeps the portals from taking the player again mid-jump;
  `portal_jumps`, `portal_waits`, `portal_wait_s` count for the gate.

Tests: `wiring_portal_probe` -- 14 ok (movers and sends of the probe's own,
`WiringPortal.movers_fn` / `send_fn`): two pads send to each other's top, no
bounce back, home again after stepping off, a pad alone takes nothing, the
far one pulses; a ring of three in laying order; doorways turn the move
(into +x out of +z); a wired pad shut until powered; the order saved. The
gate (7 ok): the player, a dropped item and a held zombie cross two near
pads and stand on the far pad's top; the player walks into a portal whose
partner is 600 m off on unloaded ground, waits behind the veil about a
second, lands in front of it on its ground and stays there, the view's
radius back. **Found by the gate**: setting a pawn's body position put its
middle at the feet and it sank 1.5-2 m; `Pawn.place` by the feet now.

### 44.3 T3, pre-warm (2026-12-12)

- A view setting, **Pre-load portal destinations** (`WorldView`
  `portal_prewarm`, default on; World view menu, under Bricks), as the user
  chose (a game setting, not a portal's).
- `MineWorld._portal_warm_step` (every 0.25 s): the nearest portal or pad
  within 12 m whose far end is not built gets the 3 x 3 tiles round that end
  PINNED -- `TerrainStreamer.pinned`, which the streamer already had (built,
  with colliders, drawn only once they are in the view's square). No new
  streamer code was needed: the "extra focus" of 43.2 is the pin. One at a
  time; let go when the player walks away; the mine world only ever changes
  a pin it set itself.
- Then the jump finds the ground built and is instant (no veil, no wait).
  Not pre-warmed: the caves (the deep tier has no pin) -- a portal under the
  surface still waits for its cave sections behind the veil.

Tests: `--gate=wiring --portals` -- 9 ok, T3's 2: standing near a portal
whose partner is 1714 studs off, that side is built ahead (it was not at
first), and walking in jumps with no wait. The far test before it runs with
the setting off, in memory only (gates never save settings).

### 44.4 T4, inboxes (2026-12-12)

- Each end keeps an **inbox** (saved): a creature or an item sent to an end
  whose ground is not loaded (`WiringPortal.loaded` -> `MineWorld.portal_loaded`)
  is taken out of the world into it -- an item as its stack and its speed
  (turned as it went through), a creature as its kind and health -- at most
  8 creatures and 32 items (then they go on as if it were loaded). The
  player's own jump waits for the ground instead (44.2).
- **Delivered** once that end's ground is loaded: items come out at its exit
  still moving as they went in (a toss comes out tossed), creatures walk out
  (`MineMobs.spawn_one`, a zombie `spawn_zombie` with its health). Both
  ends loaded: the hand-over is instant, as before.
- **Creatures left behind**: a wild creature within 6 m of an end when the
  player leaves it behind (`MineMobs._tiers`, which forgot wild ones) is
  kept by that end -- or, one time in two, goes through into the next end's
  inbox (`keep_mob`). A small change in `scripts/mobs/mine_mobs.gd`. Penned
  animals are parked as before.
- The readout says what is waiting.

### 44.5 T5, creatures of the far side's biome (2026-12-12)

- `content/base/data/spawns/biome_spawns.json` (the user's pick: a biome
  table): which creatures live in which biome, with weights, for every one of
  the 20 surface biomes. Not in `data/creatures` (CreatureBook reads every file
  there). A mod's file of the same name replaces it (`ContentPacks.resolve`).
- Every 2-5 minutes an end whose SENDER (the end before it on its ring) is
  not loaded -- the creature came from somewhere unseen -- and which is itself
  loaded and working lets out a creature of the sender's biome
  (`WiringPortal.arrivals`, `pick` by weight).
- **Unless it is shut in**: the creatures' own pen check
  (`TerrainNav.free_reach` from its exit, a deer's body, the pens' reach)
  finds nothing can walk away from it -- a portal fenced or walled off, in a
  pit, on a small island -- then nothing comes (counted, `shut_out`). A wired
  end that is unpowered lets nothing out either.

Tests: `wiring_portal_probe` -- 26 ok: T4's 7 (an item waits in an unloaded
pad's inbox with its speed and comes out when loaded; a creature kept on a
high roll, sent on a low one, not kept 10 m off; inboxes saved) and T5's 5
(the table loads; an arrival of the sender's biome when due; shut in:
nothing, counted; the sender loaded: nothing). `--gate=wiring --portals` --
13 ok: T4's 2 (an item tossed into the near portal waits at the unloaded far
one and comes out once the player's arrival loads it -- the player standing
there may pick it up at once, so the portal's count is the check) and T5's 2
(on the walled-off test slab the real pen check shuts it out; answered free,
a deer of home's biome walks out).

## 45. Minecarts, built (from 2026-12-13)

Section 43.3's plan. Code: `scripts/wiring/wiring_rails.gd` (`WiringRails`),
`scripts/wiring/wiring_cart.gd` (`WiringCart`); the rider in
`scripts/terrain/mine_world.gd`. Probe: `tools/probes/wiring_cart_probe.gd`.
Gate: `--gate=wiring --carts` (`scripts/wiring/wiring_cart_gate.gd`).

### 45.1 M1, rails and the cart (2026-12-13)

- **Rail** (`rail`): a PART a plate thick on top of a brick, one brick wide
  -- so laying (RMB), taking (LMB), aiming, saving and breaking with its
  ground are the parts' own. Its shape comes from the rails beside it, at its
  level: two opposite, straight; two at right angles, a curve; one, straight
  through it; a junction goes straight on when it can (switches are M3). A
  rail laid or taken re-shapes its neighbours. (Each rail is a node of its
  own, as every part is; a long line could be drawn as one mesh later.)
- **Minecart** (`minecart`, item kind `cart`): RMB on a rail with it sets it
  there. It runs on the rails, not free physics: a rail, the way it is going,
  how far to the next rail, a speed (friction 0.35 m/s/s, 8 m/s at most). At
  a rail with none ahead it takes the turn; at the end of the line it stops
  on its last rail. Someone walking into it pushes it at their speed (still,
  pushed the other way, it turns round). Its rail taken: the cart is taken
  off (survival: its item). LMB takes it back unless ridden. Saved (its rail,
  way, how far, speed), laid once its rail is back.
- **Riding**: RMB on a cart -- in. The rider is carried each frame, looks
  round freely (the legs are stilled, `Pawn.floor_speed` 0), W pushes it on
  (1.6 m/s/s), S brakes; jump gets out, a step to its side.
- Recipes: 16 rails from 3 iron and 1 wood; a minecart from 5 iron. The
  guide's new "Minecarts" group, a tip each, THE LAST RIDE in the traps.

Tests: `wiring_cart_probe` -- 14 ok: shapes (alone, straight, a corner's
curve); a cart rolls six rails to the end and stops, friction slowing it;
round a corner; pushed both ways; ridden with W and S (the probe's
`WiringCart.ride_fn`); taken off when its rail goes; saved. The gate (7 ok):
an L of rails with a curve at the corner; the builder sets a cart; the player
gets in, rides round the corner with W held, stays with it, gets out beside
it; LMB takes the cart.

### 45.2 M2, slopes (2026-12-13)

- A rail joins a rail on the next stud one course up or down (`links` gives
  steps: a side, maybe with a course up or down). Build a slope as a stair of
  bricks with a rail on each: the LOWER rail of each step draws a ramp rising
  a course over its stud (its look, "Ramp"); a straight run prefers going on,
  level or sloped.
- The cart moves along a step (a course over a stud, its length counted) and
  tips with it; on a slope gravity along it (4 m/s/s, gentler than true for
  play) slows it going up and speeds it going down. Stopped on one, it rolls
  back. The cart's way up or down is saved.

Tests: `wiring_cart_probe` -- 18 ok, the slope's 4: the rail before a step
joins the one on it; at 5 m/s a cart climbs to the top end; at 1 m/s it
cannot and rolls back to the bottom end; going down speeds it up. The gate
(9 ok): rails up a stone step, the ramp drawn, a cart at 6 m/s climbs it.

### 45.3 M3, wired rails (2026-12-13)

Each is a rail (joins and shapes as one), told apart by its sleepers'
colour, which glows while it is powered (a detector: while a cart is on it):

- **Booster rail** (gold): powered, it pushes a cart on toward 6 m/s at 6
  m/s/s (and starts one standing on it, the way it faces); unpowered, it
  brakes carts at 4 m/s/s.
- **Switch rail** (green): at a fork, unpowered, a cart goes straight on;
  powered, it takes the turn (`WiringRails.next_dir`).
- **Detector rail** (blue): 15 out of every side while a cart is on it (its
  rail, or the next one once past halfway; `WiringRails.evaluate`).
- **Stop rail** (red): a cart reaching it is held at its middle; powered, it
  lets it go (1.5 m/s at least).
- The wiring keeps ticking while carts exist (`_live`). Recipes from rails
  (boosters with gold, detectors with a pressure tile). Guide tips, THE WRONG
  TURN in the traps list.
- **Fixed on the way** (found in the gate's picture: every rail's sleepers
  red): the sky-lit copy of a part's material is shared by colour, and only
  glowing, see-through or antenna meshes had their own -- so `set_colour` or
  `set_glow` on one part's mesh showed on every part of that colour (the
  keyhole's ring, the false wall's disguise and many "Glow" meshes too). Now
  every mesh a part names gets its own copy (`MineWiring._light_device`).

Tests: `wiring_cart_probe` -- 26 ok, M3's 8: a cart on an unpowered booster
stays, the lever on starts and pushes it; a switch straight on, then the
turn; a detector at 15 with the cart on it and 0 after; a stop holds a cart
and its lever lets it go. The gate (11 ok): a line with a booster on a
lever, a detector and a stop: launched, detected, held, let go.

### 45.4 M4, chest carts, bumps, hurting (2026-12-13)

- **Chest cart** (`chest_minecart`, kind `cart` with `"cart": "chest"`; from
  a minecart and a chest): a cart with 27 slots. RMB opens them (the chest
  screen) instead of riding; taken or its rail gone, its things fall out.
  Saved with them. An **item detector** facing the rail it stands on reads
  it (`WiringKeys.slots_in_front`): a station that waits for its load.
- **Bumps** (`MineWiring._bump_carts`, each frame, carts within 0.95 stud):
  one running into a standing one gives it its speed and stops by it; head
  on, both turn round with each other's speed; one catching one going its
  way gives it the faster speed.
- **Hurting**: a cart at 3 m/s or more hurts a body it runs into, 0.1 of a
  melee hit a m/s (0.3-1.0, a placeholder), at most every 0.5 s -- the
  crusher's whole-body test (`WiringFloor.hurt`), leaving out its rider
  above it.
- Wider track (two bricks) and generated mine tracks are later (43.3).

Tests: `wiring_cart_probe` -- 33 ok, M4's 7: a chest cart's 27 slots, read
by a detector, saved with them; into a standing cart (it stops by it, the
other goes on); head on (both turn); a body hurt at 4 m/s, the rider not.
The gate (15 ok): the builder sets a chest cart, RMB opens it, a boosted cart
runs into it and it rolls on.

## 46. Stage 8, generated traps: the plan (2026-12-15)

Build order point 8 (section 10): rooms the world stamps in, set up with the
parts of 5c and 5d, the rails and the carts.

### 46.1 The user's answers (2026-12-15)

The four questions of HandoffWiring.md 3a, and two follow-ups:

1. **Where** the world makes traps: **deferred**, to decide later.
2. **How** rooms are made: **code kits only** (no handmade rooms).
3. **At the end of a dungeon**: **a puzzle site** (MinePuzzles.md 2), the
   locked chest it guards is the reward.
4. **Re-arm**: **yes**. A room puts back **what the trap used** (fallen
   crumble tiles, spent charges, a rolled boulder, shooters' ammo, a
   dropped bridge). What the **player** broke or took stays gone: disarming
   a trap sticks.
5. Until "where" is decided, rooms are tried with a **creative item** and
   the gate. World placement is the last step, built once the user picks.

So the kits are **location-free**: each room cuts its own shell (a box
cleared, walls, floor and roof of placed bricks), and the same kit works in
a cave, under a hill or as a ruin on the surface.

### 46.2 The shape of it (the towns' and the puzzle sites' way)

- `scripts/wiring/wiring_dungeon.gd` (`WiringDungeon`, static, `w` untyped:
  the WiringLinks / PuzzleSites way). The wiring keeps `rooms` (id ->
  record), saved beside `sites`.
- **A room**: `{id, kind, seed, at, facing, lo, hi, made (the bricks it laid:
  [lo, hi, mat]), stock (its devices: cell, item, facing, setting, slots),
  spent, broken, sprung, away}`.
- **A kit** = `_make_<kind>(w, r, rng)`: the shell, then the parts, laid with
  what is there: `BrickTerrain.fill_box` / `mark_placed` through the host's
  `terrain_edited` (as `MineBuildings.stamp_cells`), devices through
  `place_device` (every result checked), wire through `place_cable`. Same
  seed, same room. Rooms open front and back on their facing line, so they
  chain.
- **A dungeon** = a chain from a seed: an entry, 2-5 trap rooms (harder
  deeper), track pieces between some, and the **vault**: a puzzle site (a
  solve brick, `PuzzleSites.make_site`) whose channel opens the vault door,
  and a locked chest. Stamped **a piece a tend** (as
  `MineBuildings.tend_towns`), never all in one frame.
- **Re-arm**: a room that was sprung re-arms once no player has been within
  `PuzzleSites.AWAY_M` of it for `AWAY_TICKS`, while within `LOADED_M` (the
  puzzle sites' reset, MinePuzzles.md 14). It puts back its `spent` devices,
  refills its shooters to their stock and lays again its own bricks where
  they are now air -- never over a brick or part of the player's. A part
  that uses itself up says so (`WiringDungeon.spend`): a crumble tile
  falling, a charge going off, a release brick letting go, a boulder let go,
  a shooter shooting. Any other way a stocked part goes (LMB, a shot, a
  blast) is `broken`, and stays gone.
- **Not sealed**: a trap room breaks as the ground does (section 8: the
  player's own weapons disarm a trap). Only the vault's puzzle site is
  sealed, by its own rules (MinePuzzles.md 2.6).
- **Creative item** `trap_stone` (a 2 x 2 stone part, as the solve brick):
  placed, a room is laid in front of it; the wrench's RMB steps the kind and
  lays it again; shift + RMB on it lays a whole dungeon. In the guide with a
  tip; the creative catalog only (no recipe).

### 46.3 Steps (each merged on its own)

- **D0** this plan.
- **D1** the core, the trap stone, the kits **spike corridor** and **arrow
  wall**. Probe `tools/probes/wiring_dungeon_probe.gd`; gate part
  `--gate=wiring --dungeon` (`scripts/wiring/wiring_dungeon_gate.gd`).
- **D2** re-arm: spent / broken, the spend hooks, refills, `_tend_rearm`.
- **D3** floor kits: **crumbling bridge**, **the third step** (pressure tile
  -> counter 3 -> trapdoor over a pit), **the slide** (ice down to spikes).
- **D4** heavy kits: **collapsing bridge** (release bricks), **crusher hall**,
  **temple run** (boulder), **cave-in behind** (charges on a delay).
- **D5** sight kits: **laser hall**, **smoke and spikes**, **guard post**
  (turret).
- **D6** the dungeon chain and the vault (a puzzle site, a locked chest with
  loot from `content/base/data/loot/dungeon_vault.json`).
- **D7** generated mine tracks: track pieces between rooms (rails on a brick
  bed, slopes, a cart at a stop rail, boosters); **the last ride** and **the
  wrong turn** as trap tracks. Built: 46.11.
- **D8** world placement: a seeded chance per region (as `town_at`), laid
  when the player comes near (as `tend_towns`), the regions done saved. The
  user (2026-12-21) left the "where" to be decided from what the world has
  and what other games do: see 46.10.

Not in this stage: handmade rooms; guns in the vault (LootRoller is the
weapons area's); the Ponder dioramas (2b, next).

### 46.4 D1, built (2026-12-15): the core, the trap stone, two kits

Code: `scripts/wiring/wiring_dungeon.gd` (`WiringDungeon`); hooks in
`MineWiring` (DEVICES `trap_stone`, `rooms`, place, use, look, readout,
clear, save); the trap stone's icon (`ItemIcons`, model `trapstone`).

- **A room** is a box of dark stone (its inside 6 studs across, 6 courses
  high, LONG studs along), a stone floor, door gaps 4 studs wide and 5
  courses high front and back, and service lanes in its walls for the
  wiring. Laid through the wiring's `lay_fn` / `clear_fn` and `_edited`, so
  a probe's ground works as the terrain does.
- **Spike corridor** (19 long): 8 rows of 6 spike strips, a row of wire
  between each pair. A clock in a lane behind the left wall -- a NOT gate
  fed back through a delay of 10 -- flips every 11 ticks; the far half takes
  it through a second delay of 11, so its spikes are up while the near
  half's are down. The wire reaches each wire row through a wire brick in
  the left wall: shoot one and its two rows stay down.
- **Arrow wall** (14 long): a trip string across the corridor at the middle;
  its right hook stands against a column of wire bricks in the right wall
  that carries the trip up to the wire behind four shooters (8 arrows
  each) at chest height behind arrow slits, two either side of the string.
- **Trap stone** (`trap_stone`, creative only: no recipe, so the guide's
  recipe check leaves it out): placed, a spike corridor is laid in front of
  it, its door 2 studs past the stone; RMB lays the next kind in its place
  (the old room's parts and wire taken; its ground stays, the next room cuts
  its own). Its seed comes from where it stands.
- Saved: the rooms (`rooms` in the wiring's save: kind, seed, facing,
  origin, the stone, the stock with its slots, the wire).

Tests: `wiring_dungeon_probe` -- 30 ok (no misses; 48 strips, 24 wire
tiles; laid again the same; the clock's two halves up, never together; a
body on a strip hurt only while up; a shot wire brick leaves its rows down;
the arrow wall's string strung, no shot until crossed, then all four fire
once; saved and restored; the trap stone and its RMB). `--gate=wiring
--dungeon` -- 7 ok (on a stone plateau: laid with nothing missed, inside
clear, walls solid; the halves' clock in the real tick; a held zombie on a
strip hurt; RMB to an arrow wall; the player crossing the string fires all
four). **Found by the gate**: a creature spawned in a room lands on its
roof (a spawn finds the ground's top): the gate puts it on the strip by its
feet.

### 46.5 D2, built (2026-12-15): re-arming

- **Spent or broken.** A room knows its parts as laid (`room_parts`, cell ->
  room). A part that uses itself up says so before it goes
  (`WiringDungeon.spend`): the crumble tile as it falls (`WiringFloor`), the
  charge brick as it goes off (`WiringCharge.go_off`), the boulder as it is
  let go (`WiringBoulder.let_go`). Any other way one of its parts goes
  (`MineWiring.remove_device`: LMB, a shot, a blast) is the player's doing:
  `broken`. A room taking its own parts away (the trap stone's RMB) is
  neither.
- **When.** A room wants re-arming while a part is spent or a stocked
  shooter holds less than its stock. It re-arms as a played puzzle site
  resets (MinePuzzles.md 14): once no player has been within
  `PuzzleSites.AWAY_M` (24 m) for `AWAY_TICKS` (60 s), while one is within
  `LOADED_M` (96 m) so its ground is loaded (`WiringDungeon.tend`, in the
  tick after the puzzle sites; the wiring keeps ticking while a room waits).
- **What.** Its spent parts are placed again -- through `place_device`, so
  only where nothing stands (a brick of the player's in the way: it stays
  spent until the way is clear) -- and its shooters are filled to their
  stock. Broken parts never come back: disarming a trap sticks. (A shooter's
  arrows taken by hand count as used: it is filled again.)
- A boulder that comes back is a new one: the rolled one stays where it
  stopped, a piece to pick up.
- Saved: `spent` and `broken` with each room.

Tests: `wiring_dungeon_probe` -- 39 ok, D2's 9: with someone inside the
arrow wall it never re-arms; with everyone 60 m off, not before AWAY_TICKS,
then once, its shooters full; in the spike corridor a strip that spent
itself comes back, one taken by hand does not, one built over stays spent;
spent and broken saved. `--gate=wiring --dungeon` -- 9 ok, D2's 2: the
player 40 m off, the arrow wall re-arms after 60 s with its shooters full,
and fires all four again when crossed.

### 46.6 D3, built (2026-12-16): the floor kits

The trap stone's RMB now steps through five kinds: spike corridor, arrow
wall, crumbling bridge, the third step, the slide.

- **Crumbling bridge** (16 long): a pit four courses deep across the room
  (`_pit`: a box of wall round and under it, since the shell reaches only a
  course down), spike strips on its floor that are always up (a NOT gate
  with nothing at its back drives a wire row between two rows of strips),
  steps up out of it at its far end. Over it a walkway two studs wide of 20
  crumble tiles, from the near floor to the far floor, each held by the
  last. A tile stepped on cracks and falls a second later.
- **The third step** (14 long): pillars narrow the room to a passage two
  studs wide. A trip string across it (its hooks in niches in the pillars)
  feeds a counter of 3 in a lane inside the left pillar, then a pulse of 20
  ticks, a wire brick in the pillar's face, a trapdoor four studs past the
  string: the third passing opens it for two seconds. Under it a pit three
  courses deep that runs on past the trapdoor and steps up at its end.
- **The slide** (20 long): four rows of crumble tiles at the way in (the
  floor under the middle two gone, two courses deep: no going back once they
  fall), nine rows of ice, then two rows of spike strips either side of a
  wire row, always up (a NOT gate in a lane behind the left wall, a wire
  brick), before the way out.
- **Re-arming** now places spent parts in passes until nothing more comes
  back: a crumble walkway is held tile by tile, from whichever end stands.

Tests: `wiring_dungeon_probe` -- 53 ok, D3's 14 (each kit laid with nothing
missed and its parts counted; the bridge pit's spikes up with nobody near; a
walkway tile stepped on falls, spent, its neighbours still hang, and comes
back; the third step's trapdoor stays shut for two passings and opens on
the third, then shuts; the slide's spike rows up, a crumble tile over its
hole falls). `--gate=wiring --dungeon` -- 15 ok, D3's 6: each kit by RMB on
the trap stone with nothing missed; the player standing on the bridge's
walkway drops into the pit as the tile goes; three real passings open the
trapdoor on the third only; the player on the slide's ice has the ice's grip.
**Found by the gate**: a player just placed is still settling for a second
or two (set a few tenths of a metre up): a check must wait for it.

### 46.7 D4, built (2026-12-16): the heavy kits

The trap stone's RMB now steps through nine kinds: the five before, then the
collapsing bridge, the crusher hall, the temple run, the cave-in.

- **Collapsing bridge** (18 long): a pit across the room, steps up out of it
  at the far end, and over it a deck: ONE placed brick, 2 x 10 studs, resting
  at its ends on four release bricks on the pit's rim, a course under the
  floor's. (The bond holds a course only by what is over or under it, never
  by what is beside it, and a placed brick is a brick of its own: the deck
  rests on the release bricks and on nothing else.) A row of pressure tiles a
  stud before it -> a delay of 5 -> a row of wire brick under the floor
  against the release bricks at each end (the far one reached by a wire round
  the gap, in a lane behind the left wall, a stripe down the wall at each
  end). Whoever crosses the tiles is half a second onto the deck when it
  drops, and the real collapse takes it into the pit. Disarm: shoot a stripe,
  or jump the tiles and run.
- **Crusher hall** (18 long): two slabs (a course of three 2 x 3 placed
  bricks under a course of two bridging them: one clutched group) hang in
  pockets in the ceiling on winches in niches of the side walls. A NOT gate
  keeps each winch powered (up); a row of pressure tiles under a slab -> a
  delay of 6 -> its NOT: whoever stops under it, the slab comes down four
  courses (`CRUSH_TRAVEL`) on them, and goes up once they are off. Near the
  way out two blades swing in the walls, always (left, then right). The NOT
  gates are laid already on (`_set_out`), so a slab does not move on the
  first tick.
- **The temple run** (20 long, climbs `RISE` 9 plates): from a hall at the
  way in, a passage three studs wide climbs a ramp (a plate a stud) to a
  landing where a boulder fills it; the way on is a door at the landing's
  height, past the boulder. Near the ramp's top the idol -- a jug (it weighs
  even empty; a statue may not stand on a plate) on a weight plate -> wire
  in the passage's wall -> the back of a NOT gate against the boulder. Take
  the idol and the boulder is let go down the ramp and out through the hall;
  dodge into the alcove beside the way in. Leave it, and the boulder blocks
  the way on. The plate is laid at the jug's weight, so the boulder does not
  go on the first tick.
- **Cave-in** (14 long): by the way in, a block of rock (4 x 3 studs, two
  courses) in a shaft over the corridor, an air gap round its sides, HANGING
  from four release bricks between its top and the rock over the shaft. A
  trip string near the way out -> a delay of 5 -> a stripe down the left
  wall -> a ring of wire in the rock touching the release bricks: they let
  go and the real collapse drops the block, burying the way back.
- **What a trap drops is laid again.** A room remembers the bricks its trap
  drops (`relay`: the deck, the block; saved with the room). Re-arming lays
  them again where they are air, once its release bricks hold again; a
  placed brick (the deck) comes back as one brick, and only when all of it
  is gone. A room with a dropped relay wants re-arming.
- **A trap whose trigger is gone for good is spent for good.** A spent part
  that would go off the moment it is placed again (the temple's boulder,
  with its idol taken) is taken back and counted broken: the room wants
  nothing more.
- **Crumble tiles crack under anyone standing partly on them**
  (`WiringFloor._under_body`, a body's footprint `BODY_REACH` 0.25 m round
  the feet), not only under the feet: a body is wider than a stud, and one
  standing still where a tile fell was held up by the tiles round the hole
  and never dropped (found by the gate on the crumbling bridge).

Tests: `wiring_dungeon_probe` -- 71 ok, D4's 18 (each kit laid with nothing
missed; the bridge's four release bricks hold a deck of one placed brick,
the tiles -> after the delay all four let go, the deck gone the room wants
re-arming and, everyone away, it is laid again as one brick and held; both
crusher slabs hang, one stopping on the first slab's tiles is crushed while
the second stays up, off the tiles it goes up again, the left blade hurts
one in its sweep and not one on the far side; the idol weighs on its plate,
taken the boulder is let go, re-armed without the idol it stays gone,
broken; the cave-in's block hangs on four release bricks, crossing the
string lets them go, and re-arming lays the block again). `--gate=wiring
--dungeon` -- 24 ok, D4's 9: each kit by RMB on the trap stone with
nothing missed; the player across the tiles onto the deck falls with it into
the pit; a zombie held on the first slab's tiles is crushed (its health
drops) and the slab goes up again once it is gone; the idol taken, the
boulder rolls more than 3.5 m down toward the way in; the player across the
string, the block comes down out of the roof and lies in the corridor.

**Found by the gate and by laying the real kit on real ground:**

- The collapsing bridge's deck never fell: the kit's own top step out of
  the pit sat under the deck's end and held it up. The step now stops
  either side of the deck.
- The gate lays every room in the same place, so what one room left (a pit
  under the floor, fallen pieces, a rolling boulder, rubble thrown as the
  room was laid) spoiled the next. The gate now takes the player away,
  takes the release bricks, fills the ground under the room and clears the
  air over it, and waits for the collapse to settle before each kind.
- Held zombies are no bodies to the wiring (`MineWiring.creature_feet`): the
  crusher check counts its one itself, as the medium gate does.

### 46.8 D5, built (2026-12-16): the sight kits

The trap stone's RMB now steps through twelve kinds: the nine before, then
the laser hall, smoke and spikes, the guard post.

- **Laser hall** (15 long): three beams across the corridor -- at shin
  height at k 3 and 12, and at chest height one from the left wall that a
  mirror in the right wall turns along a slot in it and a second mirror
  sends back across at k 9 (it crosses the room twice). Every receiver is
  in a niche of the left wall, into the back of a NOT gate in the lane
  behind it; the NOT gates' fronts share one wire (a wire is an OR: its
  level is the most any part gives it, so no OR gate is needed), brought
  together by a column of wire brick. A beam cut: the alarm at the far end
  sounds and four shooters behind arrow slits in the left wall fire across
  at chest height. The receivers are laid lit (`_set_out`), so nothing
  fires on the first tick. The mirrors' "/" or "\" is worked out from the
  room's facing (`_mirror`). Disarm: shoot the shooters through their slits;
  breaking a laser or a receiver sets the trap off (its NOT gate comes on).
- **Smoke and spikes** (16 long): a row of pressure tiles at the way in; a
  column of wire brick in the left wall takes it to two lanes behind the
  wall. The upper lane feeds two smoke vents at head height (k 3 and 9: a
  cloud over the corridor's first twelve studs, lingering 6 s); the lower
  one goes through a delay of 8 and a pulse of 20 to two pairs of
  spike-strip rows (k 6-8, 10-12) by wire bricks in the wall. On a stone
  pillar by the way out a turret (players only, 12 arrows), powered always
  by a NOT gate in the wall: it cannot see through the smoke and shoots
  once it thins. Whoever steps in is blind on the spikes for two seconds,
  then in the turret's sight.
- **Guard post** (14 long): a stone pillar in the middle (2 x 2 studs, three
  courses) with a turret on it (players only, 12 arrows) standing on a
  column of wire brick down its corner to a wire on the floor. A row of
  pressure tiles at the way in -> a delay of 10 -> the set side of a latch
  in the lane behind the left wall; a row at the way out -> its reset side.
  The latch's front reaches the floor's wire by wire bricks over it and
  through the wall. It sleeps until someone is inside, and stays awake until
  they leave by the far door.
- **A part finds a wire brick right under it** (`WiringLinks.side_nets`'
  `under`), so the guard post's turret stands on its copper: a wire brick
  beside the turret over the pillar blinded it that way (found by the probe:
  the turret never saw the way in).
- Re-arming: the shooters and turrets are filled to their stock as before;
  nothing in these three kits spends itself.

Tests: `wiring_dungeon_probe` -- 89 ok, D5's 18 (each kit laid with nothing
missed; the laser hall's three receivers lit and no shot, a body in the shin
beam darkens its receiver, fires the four shooters once and sounds the alarm,
a body in the chest beam's first crossing darkens the receiver at the end of
its mirrored path and they fire again, nobody in the beams all lit, and
re-armed the shooters are full; the smoke room's turret shoots someone in the
clear, the tiles start both vents and not yet the spikes, the spikes come up
after the delay while the turret, in the smoke, sees nobody, the pulse ends,
the smoke thins and it sees again; the guard post's turret sleeps for someone
who came round the tiles, wakes after the delay once they cross them and
shoots, stays awake deeper in, sleeps again past the way out's tiles, and is
filled again on re-arm). `--gate=wiring --dungeon` -- 31 ok, D5's 7:
each kit by RMB on the trap stone with nothing missed; the player in the shin
beam darkens its receiver, the four shooters fire and the alarm sounds; on the
smoke room's tiles both vents smoke and the spikes come up while the turret
shoots nothing, and once the smoke thins it shoots; the guard post's turret
sleeps until the player crosses the tiles, then wakes and shoots.

### 46.9 D6, built (2026-12-18): the dungeon chain and the vault

**Shift + RMB on the trap stone lays a whole dungeon** in front of it (its
own room taken first); again, another one (a new seed each time); a plain
RMB takes the dungeon and lays one room again.

- **The plan** (`WiringDungeon.plan`, from one seed): an **entry** (a plain
  hall 8 long, two pillars), **2-5 trap rooms**, the **vault**. The trap
  kinds are in three tiers (`TIERS`: spike corridor, arrow wall, the third
  step, guard post / crumbling bridge, the slide, laser hall, smoke and
  spikes, cave-in / collapsing bridge, crusher hall, temple run); room j of
  n draws from tier `3j / n` (the last of a two-room dungeon from the
  hardest), no kind twice. So deeper is never easier, and the last room is
  always a tier-3 one.
- **The chain**: each room starts past the last one's way out
  (`next_origin`: its back wall is the last one's front wall, its door on
  the same line), as much higher as the last one climbs (`RISE`: after the
  temple run, 9 plates up). A room is as wide as its kind (`WIDE_OF`: the
  vault 24 studs), kept centred on the line.
- **Laid a piece a tick** (`_tend_dungeons`, first thing in
  `WiringDungeon.tend`): nothing in the frame the dungeon is asked for, then
  one room each wiring tick until all are laid. A dungeon is kept in the
  wiring's `dungeons` (its plan and how far it is laid, saved with the
  wiring as `dungeons`); a load half-way lays the rest. Its rooms are rooms
  like any other (re-arming and all), each with its `dungeon` and `depth`.
- **The vault** (31 long, 24 wide; `_make_vault`): the solve brick in the
  middle of the near aisle on a free channel (`free_channel`, as a placed
  solve brick gets), its puzzle site in front of it (`PuzzleSites.make_site`,
  one of `VAULT_PUZZLES`: the small kinds that lay on a plain floor, no
  water, no rooms; difficulty 0 for two trap rooms, 1 for three or four, 2
  for five). Past the site the **vault wall** with its **door** (2 studs,
  14 plates) and a **receiver on the channel** in a niche beside it; past
  the wall the chamber and the **locked chest**, a second receiver touching
  it. The site binds and seals the door and the receivers (MinePuzzles.md
  2.6, 2.8): solved, the door opens and the chest unlocks.
- **The chamber is sealed with the site** until it is solved: a site may
  now carry a `guard` (boxes `PuzzleSites.reseal` seals with its own
  ground), and the vault's is the chamber (its walls, the vault wall, floor
  and roof). The way in is the puzzle, not a pickaxe round the door. The
  trap rooms stay unsealed (46.2).
- **The loot**: `content/base/data/loot/dungeon_vault.json` (a pack's own
  file of that name replaces it): `always`, then `rolls.base` +
  `rolls.per_room` x trap rooms draws from `pool` by weight, each a stack of
  `min`-`max` cut to the item's stack size; same seed, same loot; an unknown
  item is left out (`WiringDungeon.roll_loot`). Gold, iron, wire ore,
  arrows, grow mix, fruit saplings, backpacks, the mega pickaxe. **No guns
  and no shields**: those are the weapons area's (LootRoller,
  ShieldGenerator).
- **Taken** (the stone's RMB, `take_dungeon`): its rooms, and with the vault
  its site and its chest. The ground stays, as for one room.

Tests: `wiring_dungeon_probe` -- 121 ok, D6's 32 (the plan:
same seed same plan, 2-5 trap rooms between the entry and the vault, never
easier deeper, RISE after the temple run; the loot: read, known items, same
seed same loot, more for a longer dungeon, no guns or shields; a dungeon
with the temple run laid a piece a tick with nothing missed, each way out
open on the next way in over its floor, the vault's site, its door shut and
bound, the chest locked with the table's loot, the chamber sealed; solved:
the door opens, the chest opens, the seal lets go; saved half laid the load
lays the rest; a vault loaded is sealed again; each of the 17 vault puzzles
lays, and a vault taken leaves nothing; the stone's shift + RMB, again, and
RMB). `--gate=wiring --dungeon` -- 35 ok, D6's 4:
shift + RMB on the trap stone lays a dungeon (in the gate's run: entry,
spike corridor, the slide, crusher hall, vault) a piece a tick with nothing
missed, none in the frame it was asked for; each way out open on the next way
in over its floor in the real ground; the vault's site, its door shut, the
chest locked, the chamber sealed, and the player stands in its aisle; the
vault (made a combination lock for the gate) solved by RMB on its dials:
the door opens and the chest unlocks. Pictures `wiring_dungeon_vault.png`
(the vault from its way in) and `wiring_dungeon_chest.png` (through the open
door, the chest and its receiver). The chamber has no light of its own: it
is dark until the player brings one.

### 46.10 D8, built (2026-12-21): dungeons in the world

**Where, and why.** The user asked for the choice to be made from what the
world already has and what other games do (2026-12-21).
- What the world has: towns stand on the surface (`MineBuildings.town_at`, a
  768-stud region, 40 %); puzzle temples are a shrine on the surface over
  halls underground (`PuzzleTemple`, a 1024-stud region, 35 %); the ground
  has caves.
- What other games do: Minecraft's trap structures (jungle temples, trial
  chambers, its small dungeons) are found and entered, not seen from afar;
  its dungeons are most often found where a cave runs into one; deeper and
  further means harder.
- So: **underground**, entered by a small **mouth** on the surface. The
  chain runs level through the rock, every room with at least two courses of
  ground over its roof; a cave crossing a room is a way in of its own.

Code: `scripts/wiring/dungeon_world.gd` (`DungeonWorld`, static); hooks in
`MineWorld` (`_tend_dungeons` every half second, the save's
`dungeon_world`, teardown), the world setting `dungeons` (`WorldgenPresets`,
off for a world from before, as towns and temples; the world menu's
"Dungeons" box).

- **Regions**: at most one dungeon a 1024-stud region, 30 % of them, its spot
  near the middle (`site_at`). None within `KEEP` (300 studs) of a temple's
  spot or a town's middle, whether those are on or not (in the probe's
  regions that leaves about 18 %). Laid when the player comes within 240
  studs; the regions done and the queue are saved with the world, the
  dungeons themselves with the wiring (as the trap stone's).
- **Depth and facing** (`place`): for each facing, the lowest ground over the
  whole chain (every room's shell, sampled every 3 studs) puts the entry's
  floor on the course line that keeps the highest roof `COVER` (6) plates
  under it. The mouth's floor goes a course over its highest ground, and the
  stair is as many courses as that is above the entry (found in a few
  rounds: a longer stair moves the mouth). Of the four facings, the one with
  the shallowest stair. No facing between `MIN_DEPTH` (8: a mouth down in a
  valley behind the chain would stand under the entry) and `MAX_DEPTH` (32)
  courses, or the chain or the mouth over the sea, or the mouth's ground
  climbing more than 15 plates: no dungeon in that region.
- **The mouth** (`lay_mouth`, one call): a hut of the dungeons' dark stone,
  its inside 6 x 6 studs and 15 plates, solid down to the entry's level (a
  hut on nothing is a bridge, the temple's lesson). A doorway in its back,
  two steps down from it to the ground. From the hut a **stair** 4 wide (the
  entry door's columns) goes down a course every 2 studs to the entry's
  door, each step's slice of a solid sloped block, so where the ground falls
  away it shows as a ramp of stone. Roofs and treads are two courses thick
  (`ROOF`): one course alone joins nothing under the terrain's collapse
  (TerrainCollapse.md 8), and the gate's first run lost the one-course roof
  over 7 of 18 steps where the stair came out of the ground. Water in the stair and the hut is
  drained (`BrickFluid.drain_box`, as the temple).
- **The chain**: `WiringDungeon.make_dungeon` at the stair's foot, laid a
  piece a wiring tick as the trap stone's is; its record carries `world`
  (the region). Every room's shell now drains water from its inside too (a
  room may cut a wet cave).
- Not done: no light in the mouth or the rooms (as the vault: dark until the
  player brings one); the mouth is the same hut everywhere.

Tests: `wiring_dungeon_probe` -- 130 ok, D8's 9 (on a made-up ground,
`DungeonWorld.ground_fn`): a region's site the same for the same seed, about
CHANCE of regions less those near a temple or town, none near one; on level
ground every roof COVER under it, the entry on a course line, the mouth a
course over the ground; a valley in +x: neither the chain under it nor the
mouth down in it, another facing; none over the sea, none deeper than the cap;
the world's tend begins the dungeon with no room laid, the mouth at once (each
step's air over a solid tread, the hut clear under its roof, its doorway
open), then the chain a piece a tick with nothing missed, its entry at the
stair's foot; the region done, nothing more there; saved and loaded.
`--gate=wiring --dungeon` -- 41 ok, D8's 6, in the real generated
ground some way off: a spot found; the mouth there at once, the chain laid a
piece a tick with nothing missed; every roof under the ground with COVER to
spare; each step clear over a solid tread; some seconds on, the hut's roof
and the treads still there (the terrain's collapse); the player stands on the
landing and on the middle step. Pictures `wiring_dungeon_mouth.png` (the hut
from outside) and `wiring_dungeon_stair.png` (down the stair).

### 46.11 D7, built (2026-12-21): generated mine tracks

Code: `scripts/wiring/wiring_dungeon.gd` (the kits `mine_track`,
`last_ride`, `wrong_turn`; `_drop_deck`, `_cart`, `cart_gone`), one line in
`MineWiring.step_carts`, and `MineWiring.place_cart`.

- **In a dungeon**: the plan puts a **mine track** between two trap rooms in
  35 % of the gaps, at most two a dungeon, never right after the entry or
  before the vault (drawn after the rest of the plan; in 200 seeds, 128
  dungeons have one). It is not a trap room (`traps` counts only those). The
  two trap tracks are in the tiers: **the last ride** with the middle ones,
  **the wrong turn** with the hardest. The trap stone's RMB steps through all
  three after the guard post.
- **Mine track** (30 long): rails along the room, over a HUMP in their bed (a
  course up, two, a course, down: the M2 slopes); a cart waits on a stop rail
  with a button beside it (reached from the seat: the rider presses it), five
  boosters after it kept powered (a NOT gate with nothing at its back), and a
  stop rail at the far end, a station. About 5 m/s off the boosters.
- **A deck that drops** (`_drop_deck`, the collapsing bridge's way): one
  placed brick over a spike pit, resting at its ends on release bricks; a
  detector rail lets them go `DECK_DELAY` (15 ticks) after a cart crosses it,
  for `DECK_HOLD` (40 ticks) whatever the cart's speed: wire tiles to the
  wall, a lane behind it with a pulse and a delay, down to a strip of wire
  brick in the pit's side at the release bricks' course, rows under each end.
  Shooting the strip disarms it. Walking over it is safe: a detector feels
  carts only.
- **Surveyed whole** (`WiringDungeon.dropping`, called by a release brick
  letting go): a room's relay boxes (what its trap drops) go to the terrain's
  collapse with the release brick's own edit. The gate found the wrong turn's
  deck never fell: its ends are 11 studs apart, more than the collapse's
  merge gap (6), so each end was surveyed alone and each survey held what
  reached past it. The collapsing bridge's and cave-in's drops go the same
  way now.
- **The last ride** (24 long): rails down the hall onto the deck, ending
  halfway across the pit. A cart pushed in (or ridden, W) rolls to the end
  and stops; the deck drops: deck, rails, cart and rider into the spikes.
  Steps up out of the pit's far end.
- **The wrong turn** (26 long): a cart at a stop rail (a button, a booster), a
  detector, a switch rail at a fork. Straight on, the line crosses the pit on
  a deck that holds (one placed brick on the rims) to a station; the turn
  goes onto a deck that drops (its line at `TURN_I` = 4, on an even stud as
  the last ride's). The detector counts the carts (a counter of 3, a pulse of
  20, the switch): two go straight on, the third turns. Walk over on the left
  deck.
- **Re-arming carts**: a part resting on what its trap drops (a rail on a
  deck) that goes is `spent`, not broken (`_on_relay`); a cart whose rail
  went that way is the room's (`cart_gone`: no minecart item dropped) and
  comes back on its rail when the room re-arms (the room's `carts`, saved).
  A cart the player takes stays gone. Re-arming lays the dropped deck before
  putting back what rests on it.
- **Fixed on the way**: a cart set on an unpowered stop rail was not held
  (only one that rolled up to it was): a button beside it did nothing. Now
  `place_cart` holds it, and any cart standing still on an unpowered stop
  rail is held (`WiringCart.step`; in the gate a laid cart lost its hold).

Tests: `wiring_dungeon_probe` -- 140 ok, D7's 10: mine tracks in the plan
(never after the entry or before the vault, never two together, at most
two); the three kits laid with nothing missed; the mine track's cart held,
the button, the boosters (4.8 m/s), over the hump, held at the station; the
last ride walked over holds, a cart pushed in drops with the deck, its deck
rails spent and none broken, the cart the room's; re-armed: deck, every part
and the cart back; the room's cart saved; the wrong turn: two carts to the
station, the third turns and drops; a room taken takes its carts. The D6
plan checks now leave mine tracks out of the trap rooms.
`--gate=wiring --dungeon` -- 47 ok, D7's 6 (`_track_kits`), in the real
ground: the three kits laid by the trap stone with nothing missed; the
player rides the last ride and the deck drops under them into the pit; the
wrong turn's three carts: station, station, the third turns and drops with
its deck; the player rides the mine track from the button over the hump to
the station. Pictures `wiring_dungeon_lastride.png`, `wiring_dungeon_fork.png`,
`wiring_dungeon_track.png`. `-- --tracks` runs this part alone. The world
dungeon's stair check (D8) now lets a step whose roof is open to a cave pass,
reported: in this run a cave ran over step 4 and took its roof with its
ceiling (the design's "a cave is a way in").

### 46.12 Roofs that hold (2026-12-22)

The gate's re-arm check began to fail: back across the arrow wall's string,
no shooter fired. The trap was sound. The player stood on rubble, over the
string: bricks of the room's own roof. Every kind's roof was ONE course, and a
course joins nothing sideways (TerrainCollapse.md 8), so with no ground over it
(a stone set in the open, a cave crossing over) its middle bricks fell in.
Always so; how the rubble came to rest changed with TerrainCollapse 8.5, and
the check with it.

- `WiringDungeon.ROOF`: two courses, as the stair's (46.10); also over the
  crusher hall's pockets, the temple run's ramp, the cave-in's shaft, and in
  the vault's seal. The second course stands in COVER: no dungeon moves.
- Rooms already laid in a saved world keep the roof they have.
- `room_roof_probe` (headless, ~1 min): each kind in the open in three places,
  the ground's own survey asked what hangs loose. Before: bricks of all 17
  kinds' roofs. Now nothing.
- `--gate=wiring`: no brick of a roof in the first two rooms.

- The stair to a dungeon: each step's ceiling is one placed brick from wall to
  wall. In the ground's own bond two bricks a stud wide could lie one on the
  other, held by nothing else (2 of 24 stairs; the probe lays 24).
- "The hut's roof" missing, once: TerrainCollapse 8.6.
- No harm lands on the gate's player. Shot dead by the guard post's turret when the
  PC was busy, it came back at the spawn in the middle of the vault's check.

## 47. Telling the parts apart (2026-12-22)

The user: "better ways to tell different wiring parts apart". 32 machines had
no icon of their own and showed a lever; 13 gates were one brick in 13
colours. `scripts/wiring/wiring_looks.gd`:

- **A part's item is the part.** Its icon, and what the hand holds and drops,
  is the model it is placed as (`part_model`, from `MineWiring._device_node`).
  The exceptions (`has_part_model`) only take their look once laid: rails, spikes,
  disguised bricks, the release brick, the display and some puzzle stones.
- **Signs.** Parts that share a body carry a word (`TAGS`): gates on the back
  and on the top behind the light, read from where the placer stands; shooter,
  dropper, turret, the wireless pair, motor, speedometer, stress gauge, clutch
  and gearshift on their sides. The same word stands in the slot's top right corner,
  also for the rails, the pistons and what a shaft turns.
- **The gearbox** shows a shaft's end on each face; it was a plain brick. A
  pressure tile has a pad to step on; it was a plain tile.
- **Names.** With a wire or a part in the hand, the part looked at says its
  name beside the crosshair (`part_name`). Not hidden bricks, puzzle parts, nor
  a generated trap room's: those are to be found out. The wrench reads all, as before.
- **Tooltips** say the part's group in the guide ("Wiring: Logic").

A machine's turning pieces were merged with `SurfaceTool.append_from`, which read
each back from the renderer: ~20 ms a cog, in the world too. `Kinetics.merged` copies
one kept shape instead: 0.3-0.5 ms, the same vertices and normals. The icons with all
the real models: ~100-140 ms of the main thread at load.

Test: `wiring_looks_probe` (headless): no two items look alike without
different words; names shown and kept back.

## 48. Temples far from the player sleep (2026-12-30)

Every temple the player had passed kept its hundred or so parts in the tick, ten
times a second, for the rest of the game: pressure plates and the NOT gates behind
the lamps are always live, and the tick's passes walked every part in the world.

- A temple with no player within 112 m of its stone sleeps: the tick's passes walk
  `awake`, not `devices`. Within 96 m it is awake again and goes on from where it was.
- Nothing is lost: `devices` still holds every part (saving, aiming, breaking), a
  solved hall's door stays open and its channel still sends.
- A player's own machines outside temples never sleep, however far. A temple wired
  into something outside it (a cable, a shaft, a pipe, a rail or a transmitter in it)
  stays awake.
- Generated trap rooms and dungeons do not sleep yet.
- `-- --no-wiring-sleep` turns it off, to compare.

Code: `scripts/wiring/wiring_sleep.gd`. Test: `wiring_sleep_probe` (headless).

## Sources

- Minecraft quasi-connectivity: <https://techmcdocs.github.io/pages/GameMechanics/QuasiConnectivity>,
  block updates: <https://techmcdocs.github.io/pages/GameMechanics/BlockUpdates>,
  a location-dependent QC report: <https://bugs-legacy.mojang.com/browse/MC-179787>
- Terraria wiring: <https://terraria.wiki.gg/wiki/Guide:Wiring>, <https://terraria.wiki.gg/wiki/Wires>,
  The Grand Design: <https://terraria.wiki.gg/wiki/The_Grand_Design>
- Brickadia: EA3 changelog <https://brickadia.com/blog/ea3-release/>, devlog 8 (Wires V2)
  <https://brickadia.com/blog/devlog-8/>, EA3 patch 1 <https://brickadia.com/blog/early-access-3-patch-1/>
- Hytale: launch post <https://hytale.com/news/2026/1/hytale-is-finally-here>, no official roadmap
  <https://hytalesl.io/wiki/hytale-roadmap/>, fan list <https://www.hyguilds.com/hytale-future-roadmap>,
  Logica mod <https://www.curseforge.com/hytale/mods/logica>
- Create: contraptions <https://mintlify.wiki/Creators-of-Create/Create/concepts/contraptions>,
  moving contraptions <https://git.grimmauld.de/mirrors/Create/wiki/Moving-Contraptions>,
  stress <https://create.fandom.com/wiki/Kinetic_Stress>,
  <https://mintlify.wiki/Creators-of-Create/Create/concepts/stress-system>,
  Stethoscope add-on <https://www.curseforge.com/minecraft/mc-mods/create-stethoscope>
- LEGO Technic pneumatics (pump, switch valve, cylinder, hose) are the
  look for pipes; no source needed.
- Vintage Story mechanical power: <https://wiki.vintagestory.at/Special:MyLanguage/Mechanical_Power>
- Scrap Mechanic logic: <https://www.gamewatcher.com/scrap-mechanic-logic-gates-what-are-how>,
  connect tools mod <https://steamcommunity.com/sharedfiles/filedetails/changelog/2289714402>
