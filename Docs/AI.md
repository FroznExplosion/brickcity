# AI — enemies, squads and the commander

**Status: partly built.** Planned 2026-09-23; since then much of it has been built, and each
section says so where it is (*Built, <date>*). Where the plan and the build differ, the build note
is the truth -- navigation most of all: §3.6 was planned as navmeshes and was built as the brick
grid, `AINav`. §0 records what has been decided; §14 is what is still open.

The game is a co-op FPS with Titanfall-style mechs in the destructible brick city. Enemies are
mechs, flyers, infantry, animals and swarms. They shoot, melee, dodge, plan and fight as squads —
and the player's own mech can fight on its own, so **friendly AI is the same problem as enemy
AI**. Behaviour trees (LimboAI) plus ONNX policies, under a commander per encounter.

Prior art, read before this: [Reference/reddawn.md §12](Reference/reddawn.md#12-fps-feel-ai-and-vehicles--inventory),
[Reference/mvs-c.md §6](Reference/mvs-c.md#6-ai-squads-and-the-wanted-system),
[Reference/boomer-border.md](Reference/boomer-border.md), and F.E.A.R. (§1.4).

---

## 0. Decided

| # | Decision | Where |
|---|---|---|
| A1 | **Co-op first.** Host-authoritative AI from the first line | §12 |
| A2 | **About 10 smart agents, under 50 with any tree, a swarm beyond that.** Importance decides who is smart | §10 |
| A3 | **Mechs enter buildings built for them**, and others once enough is gone | §3.6 |
| A4 | **Mech command is one button:** tap = FOLLOW ↔ HOLD, hold while aiming = ATTACK_AREA | §2.1 |
| A5 | **LimboAI used as a tree, not a state machine**; ONNX policies are leaves in it | §7 |
| A6 | **Copy** BoomerBorder's weapon system and docs, and **both** procedural systems (guns and creatures) | [boomer-border §0](Reference/boomer-border.md#0-porting-checklist--read-before-copying-anything) |
| A7 | **A commander per encounter**, shaped by a threat profile saved with the character | §9 |
| A8 | **Aggro, Army of Two style, shown as a meter** | §8 |
| A9 | **All AI shares one world model and one set of navigation data.** Knowledge of *contacts* stays per faction | §4 |
| A10 | **Performance over perfection.** Every AI system runs on a budget and is allowed to be slightly stupid to stay inside it | §10 |
| A11 | **Small wreckage is deleted fast and is purely visual. Large wreckage is the host's, and every client's matches it** | §3.5, §12 |
| A12 | **Mechs can go on upper floors.** Most floors hold a standing mech. A mech that falls **one storey (6 bricks) breaks through one floor; two storeys (12 bricks), about three** — confirmed as the starting numbers | §3.9–3.11 |
| A13 | **Tactics pulled from F.E.A.R. and improved:** cover arcs, stacking at doors, slicing corners, moves masked by suppression and smoke | §6 |
| A14 | **Save model is Borderlands:** the character, mech, guns and mission progress persist. **An area's destruction is saved while you are in it and reset when the area reloads.** **No pieces respawn during play** | §12.3 |
| A15 | **Mechs aim like the player** — full pitch, no arm limit of −45°/+40° | [boomer-border §0](Reference/boomer-border.md#0-porting-checklist--read-before-copying-anything) |
| A16 | **Weight for everything that rests on bricks**, through a per-block headroom check that costs one lookup. **Settled wreckage on buildings first; players, infantry, animals and mechs after** | §3.10 |
| A17 | **Save anywhere, the exact situation, mid-fight and mid-collapse.** Checkpoints are the fallback if that proves too hard, and ship first | §12.3 |
| A18 | **Callouts are subtitles for now, with a talking marker over the speaker** when the player can both hear and see them. **Enemies: never through walls** (a possible upgrade later). **Friendlies: marked through walls** | §6.5 |
| A19 | **A summoned mech landing on a building does massive damage** — the fall rule runs to the ground, no cap | §3.11 |
| A20 | **Anything that damages or lands on a building activates it** — materialises it first, then breaks it | §3.2 |
| A21 | **Nobody crouches.** Cover is what hides a standing body; a peek is a step out to its side. `AINav.set_stand_only`, on by default | §6.1 |
| A23 | **Squads and the commander are built** (2026-09-29): P6's squads, plays, aggro and callouts adopted from the `ai-p6` worktree; squads travel in file (the leader paths, the rest walk its trail); a per-encounter **commander** buys squads with points and orders them. Vehicles and mechs are catalogued, not yet built | §9, §4.3, [AIVehicles.md](AIVehicles.md) |
| A22 | **The engage decision is a policy** — a versioned observation row in, one of six tactics out — scripted and weighted-random now, an ONNX model later. **Every decision is judged**: an outcome reward and a checklist of blunders | §11.4 |

---

## 1. What the prior art tells us

### 1.1 Red Dawn: the ideas were right; the structure did not hold

| Level | Ideas to keep |
|---|---|
| Agent | Patrol / Idle / Investigate / Combat / Search / Return / Dead · cover scoring · peek-hide cycle (hide 1.5–3 s, 2–5 round bursts) · **suppression as a number** (decays 12/s; 30 = cautious, 60 = pinned) · flank positions 60–120° off the threat axis · suppressive fire · 20 m passive / 40 m alerted detection · 3 s line-of-sight grace · spiral search · "being aimed at" awareness · close-range panic |
| Squad | Tactics `HOLD, ADVANCE, FLANK, SUPPRESS_AND_PUSH, BOUNDING_OVERWATCH, RETREAT, DISTRACT_AND_FLANK, AMBUSH` · bounding pairs · morale (death −0.25, leader death −0.4, retreat at 0.2) · shared sighting · player-style classifier → counter-tactic · reload-opportunity pushes |
| Vehicles | Infantry linked to a vehicle, dismounting, screening it, using it as moving cover |
| Commander | Event-driven · desperation · `priority × aggression` · a points budget · off-screen battles by points · a killable commander and radio |

Why it never came together — **inferred from the code**, not from a post-mortem:

1. **The tree was never the brain.** `combat_state.gd` is one 67 KB `_update`; the only behaviour
   trees are LimboAI's demos.
2. **Orders were strings with no reply** (`squad_command` in a blackboard).
3. **The world was rediscovered by raycast every time** — 12-ray cover fans per agent, and SDF
   deformation invalidating the navmesh.
4. **Player-shaped, not faction-shaped**; friendlies were a separate code path.
5. **Node references everywhere**, against [rule 1](Reference/README.md#the-five-rules-both-projects-converged-on).

### 1.2 mvs-c: the squad rules that held

**A casualty outranks a target**, being badly hurt outranks both. **The leash outranks the fight.**
**Formation, not a huddle**, slots snapped onto the navmesh. In combat, path against the current
facing. AI tick rate and the right to query navigation are functions of distance to a player.

### 1.3 BoomerBorder: the brain contract

`TitanIntents` — the motor reads one struct and never knows who filled it; swapping the brain is
the whole piloted ↔ autonomous switch.

### 1.4 F.E.A.R.: what made soldiers read as smart

Jeff Orkin's GDC 2006 talk *Three States and a Plan: The AI of F.E.A.R.* is the source. What
transfers is less the planner than the behaviours and one insight:

- **Squad behaviours were few and simple** — get to cover, advance from cover to cover while
  others cover, an orderly advance in file, and a search in pairs. Flanking was not a scripted
  behaviour; it came out of cover selection plus a line of dialogue.
- **Dialogue explains the AI.** A soldier shouting that he is flanking makes a cover move read as
  a plan. The player credits the AI with the intelligence the callout describes. This is the
  cheapest intelligence there is.
- **Cover had a direction.** Cover nodes were valid only against threats inside their arc.
- **The environment was a verb:** blind fire over cover, vaulting rails and diving through
  windows, kicking doors, **knocking furniture over to make cover**, flushing a hiding player with
  grenades.

Our improvements on it: cover that knows how long it will survive (§3.7), a world where *making*
cover and doors is general rather than scripted (§3.8, §6.2), aggro (§8), and callouts that the
squad actually acts on through the order/reply system (§2).

---

## 2. The shape: four layers, one contract at each seam

```
 Commander   one per faction,       roster, doctrine, objectives,         0.5–1 Hz + events
             per encounter          reinforcements, off-screen fights
     │  Order ─────────────▶        {squad, kind, area, posture, priority, id}
     │  ◀───────────── Report       {order id, ACCEPTED | DONE | FAILED(reason), contacts, strength}
 Squad       one per group          choose a play, assign roles and slots   2–5 Hz
     │  Assignment ────────▶        {member, role, slot, facing, fire lane, until}
     │  ◀───────────── Status       {reached | blocked | pinned | low ammo | down}
 Brain       one per smart agent    behaviour tree + utility + policies     5–10 Hz
     │  Intents ───────────▶        {move, aim, fire, melee, dash, jump, crouch, ability[n]}
 Body        one per agent          motor, weapon, animation                30 Hz physics
```

- **Every downward message has an upward reply.** An order carries an id and is always answered.
- **Everything is addressed by stable id** — agents, squads, contacts, buildings, wreckage (by
  content hash), cover points. Nothing holds a node across a tick.
- **Factions are symmetric.** Each player is a contact like any other; friendlies run the same
  code.

| Seam | Scripted | Player | ONNX (§11) |
|---|---|---|---|
| Intents | BT brain | piloting | combat-micro policy |
| Assignment | squad play | — | play selection |
| Order | scripted commander | the mech button | strategic policy |

### 2.1 The player's mech

Out of the cockpit, the mech's brain slot holds a BT brain and the mech joins the pilot's squad.

| Input | Order | Behaviour |
|---|---|---|
| Tap | FOLLOW ↔ HOLD | FOLLOW is BoomerBorder's (5/8 m band, waits below when unreachable). HOLD holds the spot. Both fight back |
| Hold, while aiming | ATTACK_AREA(aim point) | Path there, engage anything in the area, stay until tapped again. The point is the pilot's own aim ray, so it lands on a street, a window or a building |

---

## 3. The world model

The AI **reads** the world instead of probing it: integer grids with stable block ids, a recipe for
every building and a log of every change.

### 3.1 Every piece of the world is a grid with a transform

There is no single world grid. A materialised building is a chunk with its own frame; a piece that
came off it is a chunk at any rotation; a dormant piece is a `ChunkRecord`. The query layer —
`AIWorld`, C++, **inside the brick extension** so it can read chunk grids directly (a separate
extension could only reach them one `Variant` call per cell — [AIPlan R1](AIPlan.md#11--would-have-forced-a-rewrite)) —
treats them alike:

- **Broad phase:** a spatial hash of chunk world AABBs — a building's from its recipe, an island's
  from `world_aabb`, a dormant piece's from `ChunkRecord.box`.
- **Narrow phase:** transform the ray or point into the chunk's frame, divide by the stud and
  plate pitch, and walk *that chunk's* occupancy with an integer DDA. A tilted slab is no harder
  than a wall.

### 3.2 Never materialise a building to answer an AI question

A pristine building is answered from `TowerRecipe.plan`. **An AI query must never cause a
materialisation** — probed by counting materialisations during an AI-only run.

*Presence* is different. An undamaged building's collision is four wall slabs and a ground floor —
no roof, no upper floors, no openings (`BuildingShell.collision_boxes`) — so nobody can fight in or
from one. **An encounter pre-materialises the buildings in its zone** at load, inside the budget,
exactly as a player walking up to them would ([AIPlan R3](AIPlan.md#11--would-have-forced-a-rewrite)).

### 3.3 Tactical data is baked per recipe

Baked **once per recipe**, placed per building by its transform, zero cost for a pristine
building:

- **Cover points** with a height class (low / high), a **valid threat arc** from the wall's normal
  (F.E.A.R.), and a lean side.
- **Corners** with their handedness, for slicing and for leaning out the side that shows less.
- **Doors and openings** with **stack slots** on both sides and **entry points** inside
  (§6.2), from `RoomManifest.openings_for`.
- **Room corners** — the points of domination a clearing team takes — from the room bounds.
- **Firing positions:** windows, roof edges.
- **The room neighbour graph** ([Next.md §2.3](Next.md#23-a-room-neighbour-graph-replacing-the-radius)),
  shared with the interiors.

### 3.3.1 Points an author marks in a build (built, 2026-10-20)

What was built instead of baked cover points (`CoverSearch`, §3.7) is a live search, because a
baked arc is wrong the moment the wall is shot. What an author can still say is *where*: the
spaces tool's points (Structures.md 3.1, key P in the workshop: `spawn`, `loot`, `cover`), saved
in the build's structure record and read by `BuildingMarks` (`scripts/ai/building_marks.gd`) in
building space -- rebased and turned with the bricks, so a mark is where it was put on any frame
(and on a planet, Planets.md 7).

* **Cover marks are hints, rated like any spot.** `CoverSearch.marked` rates the marks within 8 m
  of the soldier (`BuildingMarks.REACH`, at most 8, nearest first) against the actual threat with
  `rate_cover` -- the bricks as they are now, the same floor, no danger volume. One that hides a
  body is taken over the 144-spot ring search, the best of several by the ring's own score; none,
  and the ring search answers as before. A wall blown away in front of a mark makes it no cover.
  Both `find` and the queued search (`find_queued`: no queue entry at all for a marked answer)
  look at marks first. `building_marks_probe` B: a marked spot behind a wall answered in ~0.16 ms
  where the ring took ~1.5 ms (headless, editor open: rough).
* **Spawn marks are where a garrison starts.** `SpawnSurvey.floors_of` gives a build's spawn marks
  while the floor under each is still a brick, and the floors read from the bricks only when it
  has none left. Every spot still goes through `check` at the moment of spawning.
* **Generated towers have no marks** (no author); their tactical points are the room graph's
  (§3.6.1). Everything is unchanged for a city of towers.
* **Next, if wanted:** more kinds for defenders -- `post` (a defender's place, §6.2 "hold
  angles"), `overwatch` (a window or roof edge to fire from), `vault` (a way in the author
  means) -- read by step 4's plays the same way.

### 3.4 Invalidate by event, never by polling

Structural changes arrive as `DamageLog` entries and as the wreckage lifecycle events of §3.5.
Tactical points in range go dirty and are re-scored inside a budget; new holes become openings,
nav links and sightlines; falling islands become danger volumes.

### 3.5 Seeing a building after it has fallen

After a collapse the bricks are no longer in the building's grid — they are in new chunks lying at
angles in the street, and later some are not chunks at all.

**Sight is already solved.** Perception uses physics rays on `Layers.HITSCAN_MASK`, which includes
`DEBRIS`, `RUBBLE` and `FALLING`.

**Everything else follows the piece's lifecycle**, with an event at each change and one small
summary per large piece:

| Piece | What the AI does with it |
|---|---|
| **Building topples or is handed over** | Drop its recipe points, room graph and navmesh obstacle |
| **Falling** | A **danger volume**: AABB swept along its velocity for ~1 s. Everything flees it |
| **Large, settles** | A **wreck summary**, once: a world-aligned column height map over the piece at 2-stud cells, cover points on its faces tall enough to crouch or stand behind, whether the top is walkable. Its merged collision boxes go into the tile navmesh rebake |
| **Small** | **Nothing. Deleted fast and purely visual** — see below |
| **Large, damaged or split** | Summary dirty; recomputed when it settles again |
| **Large, slept** | No body, **no collision**. The summary and the nav bake survive; its cover points are withdrawn from agents in reach |
| **Large, woken** | Re-registered; same content hash, so the old summary is reused |

**Small pieces (A11):** a piece of **8 bricks or fewer is small, however big it is** — a lone floor
panel included — and above that, "small" is **physical size** ([AIPlan R2](AIPlan.md#11--would-have-forced-a-rewrite)).
*Revised 2026-09-25:* R2 made a single `plate_10x10` (3.5 m across) a landmark, and a big collapse
turned hundreds of lone panels into bodies every machine kept. Small pieces are kept while the
local camera can see them, go about a second after it cannot, and shrink away rather than pop when
they have to go in view (`IslandManager.DEBRIS_*`) — and **pawns do not collide with the `RUBBLE` layer**, so they
never affect movement, cover or navigation, on any machine. That makes them safe to differ between
clients, and safe for the AI to ignore. It is a change to `Layers.PAWN_MASK`; the step height
already walks over anything that small, so nothing is lost but a stumble.

**Large pieces:** the landmark class. The AI hides behind them, so every machine must have the same
ones in the same place — §12.1.

Traps:

1. **The large-piece cap can sleep a piece beside a fight.** Pieces a smart agent is using as cover
   or standing on are exempt from the cap, as `Room.hit` keeps a room real; AI agents count as
   interest points for wake and sleep.
2. The height map is also what flyers (§3.6) and the commander's sector grid (§9) read, so a street
   full of wreckage is blocked at every level.

### 3.6 Navigation: one representation per way of moving

Terrain does not deform — only buildings do — which removes Red Dawn's worst problem outright.

| Mover | Representation | Destruction |
|---|---|---|
| **Infantry, small animals** | *Planned:* navmesh per terrain tile, interiors as per-storey regions per recipe. **Built instead: `AINav`, the brick grid** -- a node per stud column and floor, read live from `AIWorld` (bricks at any rotation, proxy boxes, the terrain field), HPA* over it (§4.3). **Next: buildings by their rooms, §3.6.1** | A shot forgets only the columns it touched; they are read again when asked. No rebake |
| **Mechs** | A separate map at mech radius, plus **breach links**, plus mech-rated storeys (§3.11) | A breach link crosses a wall at the cost of cutting a mech-sized hole; taking it runs a *Breach* action through the ordinary damage path |
| **Flyers** | A 2.5D height field of building tops (recipes) and wreck summaries; A* on a coarse grid with an altitude band | A changed cell is one write |
| **Swarms** | `SwarmCore` flow fields with vertical layers | Regenerated when goal or obstacles change |

**Built, 2026-10-10 — breaching as a cost of the way (`AINav.set_breach`).** Not links baked
per recipe but the map itself told that its agent breaches: a column of bricks in the way at the
height it walks -- never the terrain, never down through a floor -- is a way through for
`cost_m` metres of walking per column, the time it takes that agent to open one. Straight on
only (a corner of a wall is not cut on the slant); the body's whole footprint is checked, so a
two-stud body against a one-stud wall pays for both columns it must clear. A finished path says
where it goes into bricks (`get_breaches`, `get_last_breaches`): the first column of each run, a
point for the agent to open. A one-stud wall is a short way through for a breacher whose
door is 70 m round; eight studs of wall cost more than the walk round, and it walks round
(`nav_hier_probe` D). The tank's crushing (AIVehicles.md 3) is the same idea for low walls.
**The mech breaches its way (built):** every mech walks the breaching mech map
(`AIServices.mech_breach_nav`, 3 m a column -- about what its fists take); where its path goes
into bricks it walks up to the wall and PUNCHES a hole its own size (`Mech.punch_wall`: a 1.5 m
blast through the structure hit every 1.2 s, the fist's own rate, so co-op agrees), aiming at the
first brick in the way at its knees, waist and head across its width, with its launcher too if
it has one, until its own plain map says a mech goes through there; then on. Forty seconds and
still shut, it goes the plain map's way for half a minute. `can_breach` off keeps a mech from
it. A 6.7 m wall across its way, 120 m long: through in 16 s with eight punches, a 33 m walk
instead of 150 m round (`mech_breach_probe`). Through is the way its PATH goes there, square to the
wall, with half a metre to spare either side and the mech lined up on it; taken from its feet to
the breach point, which is where it stands, it was as often along the wall, and it called a wall
open after one punch or hit thin air for forty seconds (3 ways of 10, 2026-12-23). The hierarchy's entrances count a breacher's
body already in the bricks, or a wide body would never cross a wall on a cluster border.
**Soldiers breach their way (built):** the casebook's "Make their own way in" walks the
breaching soldier map (`AIServices.foot_breach_nav`, 4 m a column) and plants a charge where the
path goes into bricks (`Soldier.breach_way`, `inside_probe`). **Our armour makes the way in
(built, `heavy_way`):** a squad outside the player's building with its mech or tank near asks it
(`TacticsSense.ask_way`) for a doorway where its own breaching way would go into the wall
(`ways_in().wall`); the squad waits in the heavy's lee while the mech's launcher (going round to
that side when its own line meets another wall first) or the tank's cannon opens it at a
soldier's height, and then the way in is close by and they sweep in (`heavy_way_probe`).

**Mechs in buildings (A3):** a recipe can declare mech-sized openings and mech-clearance storeys —
hangars, garages, atriums, a warehouse ground floor — and those interiors go into the mech map's
bake. A pilot-sized door has no polygons. Anything else opens up by breaching or collapse, after
which the clearance is recomputed.

**Nav links from destruction.** A hole a body fits through, a window, a low wall, a floor with a
hole in it — each becomes an off-mesh link of the right kind (walk, vault, climb through, drop),
found from the opening's size in the grid. F.E.A.R.'s window dives and rail vaults fall out of
this, on geometry the player made.

### 3.6.1 Buildings by their rooms: what the AI knows of a building, and when

*Design, 2026-10-19. Not built.* Replaces, for buildings, "read every column of every storey".

**Today.** A pristine building is its shell's proxy boxes: a wall with **no door** (`ai_nav.h`).
To go in, an encounter materialises the buildings in its zone (§3.2), and from then on the AI
walks the building column by column: a 40 x 30 tower of ten storeys is ~12,000 nodes to the grid,
and the grid does not know which of them is a door, a stair or a window -- the room-clearing plays
(§6.2) have to find that out again from the bricks (`RoomManifest.openings_for`, which needs the
building materialised).

**The idea.** A building is three different things to the AI, depending on what it needs:

| state | what the AI sees | when |
|---|---|---|
| **closed** | a solid box with **openings**: doors, doorways, windows, breaches, from the recipe or the build's structure record. No rooms, no stairs | always, for every building. Costs nothing |
| **known** | its **layout**: a graph of spaces (rooms, halls, stairwells) joined by openings, storey by storey | only when it must: a player or a target inside, a squad planning to go in, a defender posted in it |
| **broken here** | the rooms that are damaged are walked on the brick grid inside their own box; the rest of the building stays a graph | when the bricks of a room change |

**Outside: normal pathfinding, buildings closed.** The outdoor grid is as now, except a building's
proxy box gets its openings as **portals**: a doorway is a way in for a walker, a window a way in
for a vault (a nav link of that kind, §3.6 "nav links from destruction"), a breach what the
breach cost says (§3.6, built). A route that passes a building goes round it as now; a route whose
goal is inside it ends at a portal. Nothing inside is read.

**Inside: the layout graph, only on need.** The layout is the building's **structure record**
(Structures.md 3.1): `spaces` (each with a kind, floor and ceiling, its columns), `openings`
(doorway, door, window, glass, arch, open; which spaces they join) and the stairwell spanning
storeys. It already exists for both kinds of building:

* a build from the workshop carries it (`recipe.meta["structure"]`, the spaces tool, key O);
* a generated tower gets it from `StructureSpaces.for_tower` -- today from the bricks (2 ms a
  room, 106 ms for a 40-room tower); for the AI it should come from **the recipe alone**
  (`TowerRecipe.plan`: `wall_x`/`wall_z` and `_door_span`; `layout` for the windows;
  `stair_rect` for the shaft), baked once per recipe and placed by transform, so knowing a pristine
  building never materialises it (§3.2).

A route into a known building is three short searches, each small:

1. **outdoors** on the grid, to the portal chosen (§4.3's HPA* as now);
2. **the layout graph**, portal to the space the goal is in: tens of nodes, up the stairwell storey
   by storey -- microseconds, cached by (building, from, to) and dropped when an opening on it
   changes;
3. **inside a space**, a straight walk (rooms are boxes between walls), or the brick grid in that
   space's box where it is broken or furnished in the way.

**Damage: fall back, room by room.** A room whose bricks change -- `DamageLog`, the same event that
compromises a room for the interiors (Interiors.md §5) -- is marked *broken*. A broken room is
walked on the brick grid inside its own box; its new holes become openings when the finder sees it
again (Structures.md 3.3: the spaces are found again a second after their bricks change), and a
room whose floor or walls are gone stops being a space at all -- that area is ordinary brick grid,
joined to the graph wherever a body can cross. A door the graph thinks is open but rubble has
blocked is checked on the grid (the door's own columns) before a squad commits to it.

**What the layout buys the plays.** The stack (§6.2) knows the door before it gets there: stack
slots from the opening (`RoomTactics.stack_slots`, built), entry points and room corners from the
space. "Is the player reachable" is a question on the graph: is there a way from a portal, up the
stairwell, to the player's room -- if so, *enter, climb, stack, clear*; if not (stairs shot out,
doors bricked), *breach* (built), *flush*, or *wait them out*. A search of the building over the
room graph from the last known position (§6.3) is the graph itself.

**When a building becomes known** (and stops being known):

* a player or a target is inside it (the player's room comes from the graph: which space's columns
  they stand in);
* a squad's plan goes in (clear, breach, post a defender, search);
* an agent is inside it already (it was posted there, or chased in).

It is forgotten when none of these is true for a while. Knowing is a *computation*, not knowledge
of contacts (§4.2): the layout is ground truth for every side, as the walls are (§4.1); it is just
not worked out for buildings nobody is going into.

**What it costs and saves (estimates).** A 40-room tower: ~40 spaces, ~40 doorways, a stairwell a
storey -- a graph of about a hundred nodes against ~12,000 grid nodes, and none of it read until
the building is known. A pristine building is routed into without being materialised; it is
materialised as the squad arrives at its door, the same budgeted step a player walking up causes.
The grid search shrinks to the outdoors and to broken rooms.

**On a planet** (Planets.md §7) the layout graph is in building space, so curvature never reaches
it.

**Build order.**

1. Openings as portals on the proxy box of a closed building, from the recipe -- AI can route to
   a pristine building's door and window without materialising it. Gate: a squad reaches a door
   of a building nobody has visited, and the building materialises only as it arrives.
2. The layout graph per recipe (generated towers) and from the structure record (builds); the
   three-part route. Gate: `squad` reaches a player on the third floor by the stairs; node counts
   against the grid route.
3. Broken rooms on the grid, re-found openings, the blocked-door check. Gate: shoot out the
   stairwell between them -- the squad breaches or holds instead of standing at the foot.
4. The plays read the graph (stack, clear, search). `bt_play_clear_room` already takes an opening
   and stack slots.

**Step 1, revised: in through the windows, by vaulting (2026-10-20).** Generated towers have no
doorway to the street -- their only openings are windows (`TowerRecipe.window_gaps`) -- so the way
into a pristine tower is a window. Correction to an earlier note: the PLAYER can already climb
through one. `PawnMoves` has a mantle (a ledge up to a body's height, `MANTLE_REACH`, climbed
straight over, ducked where only crouching room is), and a tower window fits it exactly: the sill
is 6 plates (0.84 m) over the floor, the opening 9 plates (1.26 m) tall -- `AINav.HEAD_CROUCH` is
9 -- and 4 studs wide for a 2-stud body, through a 2-stud wall. What is missing is all on the AI
side:

* **Soldiers have no moves.** `Pawn.moves` is null for a soldier ("whose walk is the plain one").
  Give an AI pawn the MANTLE half of `PawnMoves` only -- not the slide, wall-run or grapple --
  asked for through `PawnIntents` like every other move (a `vault` edge-triggered intent, or the
  existing `jump` while pressed against a sill). The motor is shared, so the AI's vault is the
  player's, frame for frame.
* **`AINav` has no link for it.** It steps up one brick (`STEP_UP`, 3 plates) and drops a storey.
  Add a VAULT link: from a column whose floor is `f`, across up to `thick` + 1 columns of wall,
  to a floor within one brick of `f`, where the wall has a gap from `f + 6` up through `f + 15`
  plates (sill to lintel, crouch room) at least two studs wide. Cost: the walk plus a vault time
  (~0.8 s, the mantle's own `MANTLE_TIME_MAX` doubled for the climb out). Found by the same column
  reads the map already does, so a window shot wider, or a wall shot down to sill height, becomes
  a vault link the moment its columns are read again -- the rule in §3.6, "nav links from
  destruction", made real for windows first.
* **`BuildingLayout` already lists the windows** (portals, kind `window`, with the room behind
  each), so a squad picks its window from the graph before it is anywhere near it, and the
  building materialises as the squad arrives -- the pristine shell's proxy boxes are the four
  walls with no holes, so the vault link exists only on the materialised bricks. Until it is, the
  route ends at the window's outside point; the last few metres are walked on the bricks.

**The F.E.A.R. effect.** What made F.E.A.R.'s soldiers read as clever was not the pathfinding but
that they used the level the way a person would: vaulting a rail or diving through a window to
flank, *while you watched*, and calling it out. Here, on top of the vault link:

* **Window entries as a play.** `bt_play_clear_room` gains a WINDOW entry beside the door: the
  stack takes the window's outside corners (the opening's two sides, from the portal), one member
  vaults while the others cover the room through the glass, then the rest follow. Mixed entries --
  two through the door, one through the window -- are the dangerous ones and the casebook can weight
  them (Docs/Tactics).
* **Vault out to flank or flee.** A soldier inside whose room is being cleared takes a window out
  if its cover runs out (§3.7) or morale breaks (§6.3 "fall back"), ground floor only (a drop past
  `SAFE_DROP` from an upper window is a hurt drop the costs already price).
* **Through glass.** A window with glass in it (`Cell.GLASS`, translucent bricks) is shot out or
  smashed by the vault itself -- one CHIP command through the authority, so co-op agrees -- and the
  glass breaking is the cue the player hears.
* **Callouts.** "Going through the window!" / "Window, left side!" (§6.5 subtitles), so the player
  knows it was a choice, not a glitch.
* **Masked by suppression** (§6, A13): the vault is a few hundred milliseconds of exposure; the
  squad suppresses the room first, the way it does for a door.

**Order:** the vault link in `AINav` and its probe (a squad member on one side of a towered
window reaches a point inside, ducked through, with no breach) → the AI pawn's mantle → the window
entry in the room-clearing play → vault-out and glass. The building side may still add street
doorways to the tower recipe; the window route stays useful either way, as a second way in.

**Step 2 built (2026-10-20): `scripts/ai/building_layout.gd`.** `BuildingLayout.for_tower(fx, fz,
courses, keepouts)` from the recipe alone -- rooms from `TowerRecipe.plan`, a stair space per
storey on the stairwell joined storey to storey, doorways from `TowerRecipe.doorways` (new: the
function `_lay_wall_line` itself now cuts its doorway with, `wall_doorway`, so the graph cannot
drift from the bricks), windows as portals -- cached per recipe. `for_record(rec)` makes the same
graph from a structure record (workshop builds, `StructureSpaces`). `space_at`, `route` (start,
every opening, goal, in building metres; `BuildingRegistry.to_world` turns it round),
`reachable`. Not yet called by any play (step 4).

`tools/probes/building_layout_probe.gd` builds each tower in bricks and checks the graph against them:
every doorway it walks through is air with wall beside it, and the spaces finder on the bricks
sees the same rooms and doorways. Measured:

| tower | spaces | links | made | a route | the grid it replaces |
|---|---|---|---|---|---|
| 30 x 30, 12 courses | 10 | 11 | 0.5 ms | 73 us | ~450 nodes |
| 40 x 30, 24 courses | 20 | 19 | 0.5 ms | 161 us | ~1,200 nodes |
| 40 x 40, 60 courses | 50 | 39 | 1.0 ms | 259 us | ~4,000 nodes |

**Step 3, designed: broken rooms on the grid.** The graph knows the building as built; damage is
the brick grid's job, room by room.

* **Which rooms are broken.** A `DamageLog` entry on a building marks every space whose box it
  touches (`BuildingLayout.space_at` over the hit's radius, in building space) as *broken*. The
  same entry already compromises a room for the interiors (Interiors.md §5); one list, read by both.
* **Routing through a broken room.** A route still goes through the graph, but each broken space on
  it is crossed by a grid search inside that space's box (plus a column of margin), from the
  opening it is entered by to the one it leaves by -- a few hundred nodes, not the building's
  thousands. If that small search fails, the link through the room is dropped for this request and
  the graph routes round it; if nothing goes round, the whole request falls back to today's full
  grid search (`AINav` with the hierarchy), which knows every hole.
* **New holes become openings.** A breach or blast that opens a wall between two spaces adds a
  link between them, found when the room's columns are read again: the grid search above finds
  the way through the hole, and the link it took is kept on the graph (kind `breach`) until the
  building is forgotten. The spaces finder re-finds a room a second after its bricks change
  (Structures.md 3.3) -- for a build with a structure record that is the authority instead.
* **A room that is gone is not a space.** Floor or two walls missing: the space is removed from the
  graph and that volume is ordinary brick grid, joined to the graph wherever a body crosses into a
  neighbouring space.
* **The blocked door.** Before a squad commits to a doorway the graph believes is open, one column
  read through the doorway (`AINav` headroom at its two middle columns) says whether rubble or a
  fallen slab now fills it. Blocked: that link is marked shut and the route is asked again.
* **Gate:** shoot out the stairwell between a squad and the player's storey -- the squad breaches
  a slab, takes another way, or holds; it does not stand at the foot of a staircase that is gone.
  And a blast that opens a wall between two rooms puts a `breach` link on the graph that the next
  route uses.

**Step 4, designed: the plays read the graph.**

* **Stack and clear** (`bt_play_clear_room`, already takes an opening and stack slots): the
  opening comes from the graph's link into the target space -- doorway, breach or window -- and
  the room corners and entry points from that space's box, without the bricks
  (`RoomManifest.openings_for` needed the building materialised).
* **Is the player reachable?** `BuildingLayout.reachable` from the squad's chosen way in to the
  player's space. Yes: enter, climb, stack, clear. No (stairs gone, doors shut): breach (built),
  flush with grenades into the space (§6.3), or hold the exits -- the graph lists them -- and wait.
* **Search** (§6.3, "search in pairs over the room graph"): from the last known space, spaces in
  order of graph distance, each marked cleared in the squad's knowledge; the spiral outside when
  the graph is exhausted.
* **Defend** (§6.2 "hold angles, not doors"): a squad posted in a building takes the spaces that
  cover the graph's ways in, one member per opening, standing back from it.
* **When a building becomes known** (§3.6.1 above): the squad's plan asks for the layout at the
  moment it targets a building; `BuildingLayout.for_tower` is cached per recipe, so it costs a
  dictionary lookup after the first.

**What the probe found in the buildings** (for the building side, not fixed here):

* **Sealed rooms.** One doorway per interior wall LINE per storey, and a line runs past several
  rooms, so a room both of whose wall lines put their doorway elsewhere has no way in: 4 of 20
  spaces on 40 x 30, 10 of 50 on 40 x 40 (the corner room, every storey). 30 x 30 is whole only
  because its stairwell opens every room. A squad has to breach into those.
* **Doorways across a junction.** The recipe can place a doorway where the other wall line
  crosses, and that wall then stands in half of it: 40 x 30 storeys 1 and 2, two studs clear of
  four -- one body exactly. The graph uses the clear part (`BuildingLayout.clear_span`).

### 3.7 Cover is a number: how long it will last

Cover against a threat = the live bricks between the two points, by the DDA in §3.1, across every
chunk the line crosses, standing or fallen. Divided by the threat's structural damage rate, that is
**seconds this cover survives that weapon**. Cover is taken only against threats inside its arc.
An agent leaves cover *before* it runs out, not after. Structural danger —
`get_max_stress_ratio`, `is_support_broken`, `check_stability` — says whether the building itself
is about to go.

### 3.8 Using the destruction on purpose

A BT action with a utility score from a structure query, each: **shoot through** thin walls,
**take the cover away**, **make a door** (mouse-holing, §6.2), **make cover** (drop a wall section
so its wreck is cover — F.E.A.R.'s table flip, built from the city), **drop it on them** (a
`check_stability` what-if, rare, telegraphed), **flush the room**, **drop a mech through a floor**
onto a squad below (§3.11), and **fear** — infantry flee a collapsing building, animals stampede.
What-if queries run on one chunk in C++ and are capped per second.

### 3.9 What weight does today

Worth being exact, because it decides what the mech needs. [BrickFailure.md](BrickFailure.md) has
four mechanisms and **self-weight drives only one of them:**

| Mechanism | What breaks it | Example |
|---|---|---|
| **Compression** | nothing — a joint carrying weight straight down never fails (D11) | a building balanced on a few bricks does **not** crush them |
| **Tension** | weight *hanging* from a joint, with no downward path to ground (~29 brick-weights per full connection at world scale, D12) | an overhang, a wall section held by a corner, a floor whose column was shot out |
| **Toppling** | the centre of mass leaving the footprint (`check_stability`, D13) | the building balanced on a few bricks **tips over** — that is what happens to it, not crushing |
| **Impact shear** | a collision pushing a band of joints off their studs (`SHEAR`, `fracture_on_impact`) | a building falling onto another **shears the top of the one it lands on** — impact, not weight |

So a floor plate sitting on its column is pure compression and holds anything — which is exactly
A12's "most floors hold a mech". **No new compression rule is needed.** A mech standing on a
floor matters only where that floor *hangs* (the tension row), and a mech landing matters through
the impact-shear row.

### 3.10 Weight for everything that stands on bricks (A16)

The solver already carries each brick's own weight. What it does not carry is anything standing on
it — settled wreckage resting on a building, and players, infantry, animals and mechs.

**The cheap way: headroom.** When `solve_stress` runs it already walks every joint's load. Have it
also store, per block, its **headroom**: how much more mass could hang from that block before the
weakest tension joint on its path to ground lets go. Blocks whose path is all compression have
infinite headroom — which is almost every block in a standing building.

Then weight costs **one lookup:**

- Each tick, sum the mass of everything standing on each block (a pawn knows the block under it
  from its floor contact). Most blocks have nothing on them; a pawn checks only when the block under
  it *changes*.
- If the sum exceeds the block's headroom, queue a real solve with that load in it, inside the
  destruction budget. Otherwise nothing happens, and that is the common case.

| Load | Mass, roughly | What it will realistically do |
|---|---|---|
| A person | well under one brick-weight | nothing — except on a section already hanging by a thread, where stepping on it is what finally drops it. That is a good moment and it costs nothing |
| An animal, a squad | a few | the same, a little sooner |
| A mech | many brick-weights | snaps hanging floors, balconies and overhangs; stands on anything sitting on columns |
| Settled wreckage on a building | its own mass, at its contact blocks | a toppled building lying across another loads whatever it rests on; rubble piled on a balcony can bring the balcony down |

Headroom goes stale when the structure changes; every solve rewrites it. Two loads on the same
hanging section are summed per block, which is approximate when they stand on different blocks of
one section — allowed to be slightly stupid (A10).

**Order of work: wreckage first, then pawns.** Wreckage is the load the city already produces
and the one that changes a collapse, so it goes in first:

1. **When a large piece settles** on the host, its contact points are known (`_contact_points`, the
   same query `fracture_on_impact` uses). Contacts whose collider is a building's body map to that
   chunk's blocks by `block_at`; the piece's mass is shared across them.
2. Each contact block is checked against its headroom. Over it, a solve is queued with those loads
   in it — and what breaks, falls, and may land on something else, which is how one toppled
   building can bring down a second in stages.
3. The loads stay registered while the piece rests there, so later damage that shrinks a block's
   headroom re-checks them in the same solve. They are removed when the piece moves, is slept, or
   is destroyed.

Pawn weight then reuses the same headroom, the same per-block sum and the same queued solve —
only the source of the load differs.

**For co-op**, a load takes part in every later solve on its chunk, so a client missing one would
break differently at the next blast. **Persistent loads on blocks with finite headroom are logged
when added and removed** (`LOAD` / `UNLOAD`); that is rare, because almost every block has infinite
headroom. Loads on compression-only blocks are never sent, because they can never matter
([AIPlan R5](AIPlan.md#11--would-have-forced-a-rewrite)). Headroom for a building nobody has solved
yet is **baked per recipe**; the first solve overwrites it.

### 3.11 Mechs falling through floors (A12)

A landing is energy, not weight, and the rule can be stated in **bricks of fall** so it does not
depend on how heavy a mech turns out to be. One storey is six courses and a floor two plates
thick, 6.67 bricks (it was 6 when this was written, the floor not counted):

- A floor **breaks** if the mech arrives with the energy of a fall of at least **T = 6 bricks**.
- Breaking a floor **costs A = a storey + 2.5 bricks** of that energy (9.17); falling the next
  storey **adds the storey back**. So each floor it goes through costs a net 2.5 bricks, however
  high a storey is (`FallRule.A`, from `TowerRecipe`, since 2026-12-23; at the fixed 8.5 two
  storeys' fall went through five floors).

| Falls from | Floors it breaks |
|---|---|
| under 6 bricks | none — it lands |
| 6.67 bricks (one storey) | **1**: arrives with 6.67, breaks, 4.17 left, stops on the next floor |
| 12 bricks | **3**: 12 → 9.5 → 7 → 4.5, stops |
| 13.33 bricks (two storeys) | **3**: 13.33 → 10.83 → 8.33 → 5.83, stops |
| 18 bricks | 5 |

A must be more than one storey or a mech that breaks one floor never stops; the 2.5 over it is what
makes A12's numbers come out. The arriving energy comes from the mech's actual vertical speed, as the fall
height it is worth — `v² / (2 g)` using the mech's own gravity scale — so a dash off a roof counts
the same as a drop.

Per floor, T scales with what the recipe says the floor is: a normal floor T = 6, a
**mech-rated** floor (hangar, garage) higher, a floor that is already hanging or damaged lower. A
heavier mech class can have a lower T and a higher A; it is still two numbers.

When a floor breaks, the host shears the plates under the mech's footprint (the existing `SHEAR`,
radius from the foot size), and they fall as an island. **The mech ignores collision with the
plates it just broke and their own landing fracture is suppressed**, so the rule — not a
double-counted impact — decides the next floor.

A mech (5.6 m) is taller than a storey (2.52 m), so "upper floors" for a mech means roofs,
mech-clearance storeys and floors destruction has opened up; an ordinary storey has no room for
it, and the mech map's clearance says so. No physics decides whether
it goes through — the rule does — so it is cheap, deterministic, and it is the same on every
machine.

**For the AI:** mech-rated storeys go into the mech map. An AI mech avoids floors that would break
under the way it is moving — unless the tree has chosen **drop through**, when it jumps or dashes
off the storey above on purpose. Infantry learn that an upper floor is safe from a mech only until
the mech decides it is not.

---

## 4. Sharing information and pathfinding (A9)

### 4.1 One world model for everyone

Geometry, navigation and tactical data are **built once and shared by every agent of every
faction** — the ten smart ones, the forty directed ones and the swarm:

`AIWorld` (chunks, DDA, wreck summaries) · tile navmeshes per agent class · the room graph · the
flyer height field · baked tactical points · danger volumes · smoke volumes · flow fields.

Geometry is ground truth; there is no fog on *where the walls are*.

### 4.2 Knowledge is shared inside a side, never across

What is known about **contacts** — where an enemy is, where it was last seen, how sure — is per
faction. Enemies share with enemies, friendlies with friendlies. Sharing across sides would be the
enemies knowing where your mech saw you, which is cheating the player can feel.

- **Squad:** instant. One member sees, the squad knows.
- **Faction:** through the commander, with a radio delay, and not at all once the radio is
  destroyed.
- **One perception pass feeds all of it:** sight is checked per *squad* per target, not per member
  — one or two members' eyes, round-robin — and the result goes to the squad's table.

### 4.3 Pathfinding shared, in four ways

1. **Hierarchical.** A small abstract graph — street sectors, building openings and breaches,
   rooms — carries the long route. (Inside buildings this is §3.6.1, not built yet; outdoors it is
   the HPA* below.) A* on it is microseconds and its results are cached by
   `(from, to, agent class)`, invalidated only when an event touches a portal on the route. The
   navmesh is asked only for the next couple of sectors.
   *Built, 2026-10-10 (`AINav.set_hierarchy`, `ai_nav_hpa.cpp`): HPA\*, on every map.* Not
   sectors and rooms from recipes but CLUSTERS of the brick map itself, square, sized to the
   agent (`AIServices.hierarchy_of`: a soldier's 24 columns, 8.4 m, about a room; a bigger
   body's four of its widths -- a tank's 40), so it works the same for every size, every
   vehicle, every floor, terrain, a player's build and a building that has fallen: its
   ENTRANCES are the crossings a body makes over each border between two clusters (the map's own
   `_step`, both ways -- a drop is one way), grouped into runs at one height pair, an entrance in
   the middle of a short run and two in from the ends of a long one; what it costs from one
   entrance of a cluster to another is a straight walk where that gets there and a Dijkstra in
   the cluster where it does not, found the first time a search needs it and kept until the
   cluster changes. A request the plain search does not find in its first nodes (open ground is
   cheaper that way), its ends in different clusters, goes to the hierarchy: the
   start's and the goal's costs to their clusters' entrances, A* over the entrances, then the brick-level path between the entrances it chose, a cluster at a time.
   Its total brick-level work is held to the request's budget. An invalidation forgets the borders and
   costs of the clusters it touches, and the searches that crossed them start again.
   A request first gets PLAIN_FIRST (48) times its straight distance in plain nodes, so a
   squad's zigzag across a few streets costs what it always did (`squad_travel_probe`: 4,796
   nodes); the hierarchy takes the long and the hard ones. Round the players it is worked out in
   the search service's spare time before anybody asks (`AINav.warm`, every 3 s, 70 m round:
   `AIServices.tick`), so the fight's searches find it ready.
   Measured (`nav_hier_probe`, the arena's field of walls and rooms, 30 long queries, other runs
   going, so rough): the same ways as the plain search wherever it finds one, at most 11 %
   longer; **warm, 87 ms against 112 ms; cold -- ground nobody has crossed and nothing warmed --
   214 ms against 128 ms**, the price of finding the entrances once. Where it wins outright is
   what the plain search cannot afford: a door bricked up, it found the 144 m way round the
   wall's end in 16 ms (4 ms asked again) where the plain search gave up after 94 ms in the same
   budget. A hierarchical search that runs out of budget hands over to the plain search with
   all of it, so nothing is found less often than before. **Not yet:** connected-component
   labels so an unreachable goal is known at once; flow fields over the hierarchy; warming the
   other sizes' and the vehicles' maps.
2. **Squads path once.** The leader (or the squad's anchor point) paths; members follow the
   corridor at their formation offsets, snapped to the navmesh by a closest-point query. mvs-c's
   formation rule, and ten times fewer path queries.
   *Built* (`BTPlayTravel`, order `MOVE`): only the leader asks for a path; each follower walks the
   leader's breadcrumb trail -- a line a body has already walked -- to its place in the file,
   with no search at all, and only paths to rejoin if knocked off it. Measured
   (`tools/probes/squad_travel_probe.gd`): a squad of four over a zigzag course, **1 path and 4,796
   expansions against 4 paths and 18,390 alone (26 %)**, the file within 4.5 m of its middle.
3. **Flow fields when many go to one place.** Directed agents and swarms converging on a player or
   an objective read one field per `(goal, agent class)`, regenerated when the goal moves past a
   threshold. Five hundred rats cost one field.
4. **Requests are queued, not called.** A path request goes into a queue with the agent's
   importance as priority and is served inside a per-frame budget. An agent keeps its old path
   until the new one arrives. Re-path only when the target has moved past a threshold, an event
   touched the corridor, or the agent is stuck.

---

## 5. The agent

### 5.1 Shared services

- **Perception** — sight rays on a global budget; hearing from gunfire, explosions and collapses;
  damage direction; being inside a player's aim cone. **Smoke** is tested by `AIWorld` after the
  physics ray, because physics cannot see smoke.
- **Aim** — the AI fires the same gun through the same calls as anyone. Error lives in the aim:
  reaction time, a cone that tightens while it tracks, lead for projectiles, difficulty scaling.
- **Threats** — slow projectiles, grenades, falling islands, mech stomps and mechs falling through
  floors, as short-lived volumes. `Evade` sits at the top of every tree.
- **Weapon choice** — range band against class, element against the target's top defence layer.
- **Attack tokens** — only so many shoot one target at once; aggro (§8) decides who gets them.
- **Callouts** — every play, state change and discovery emits one (§6.5).

### 5.2a Sharing the sky with the ground (built, 2026-10-10)

`Airspace` (one per AIServices, `air()`) is the ledger flyers and the ground ask before they
move into each other's way. Nothing in it moves anybody:

- **Lanes:** flyers are given lanes in turn as they come, 3 m apart (three), and fly their orbit
  and their runs that much higher -- two circling one target are not at one height.
- **Separation:** a flyer is pushed off any other flyer within 6 m, harder the nearer, and up
  off the top of a tall body (a mech, a tank -- a target pawn 2.5 m or more) it is low over.
- **Landing pads:** a flyer comes down only on a pad it has claimed (`Flyer.land`): a circle on
  the ground with a DANGER box over it in AIWorld (12 m up, its way down), so soldiers clear it
  as they clear a falling piece's shadow (the same `BTEvade` and danger checks), a truck, an APC
  or a tank AI-driven towards it holds short and drives on when it is gone, and no other flyer
  can claim a pad over it. It flies to the pad, waits 8 m over it while anybody -- a body, a
  vehicle, another flyer under it -- is on it, comes down while it is clear, and gives it up when
  it lifts off (`lift_off`), dies or is freed. `Danger.update` now takes down only the pieces'
  boxes, so the pads' stay. Probe: `airspace_probe` (8). **Not yet:** a flyer that lands in
  play (the transport helicopter, AIVehicles.md 6 step 4, is the first: its pad from the spawn
  survey); the player told where a pad is.

### 5.2 Archetypes

| | Body | Moves on | The tree is mostly about |
|---|---|---|---|
| **Infantry** | `CharacterBody3D` + `Pawn` component (D7) | tile navmesh + rooms + links | cover, peek, suppress, stack and clear, flank, grenades, breach |
| **Mech** | BoomerBorder titan motor + weapon | mech map + breach links + rated storeys | the duel: dash out of rockets, strafe, torso lead, melee, abilities, crushing cover, dropping through floors |
| **Flyer** | its own body | height field | orbit, strafing runs, climb out to evade |
| **Animal** | procedural creature | tile navmesh | graze, flee, hunt, pack encircle, stampede |
| **Swarm** | `SwarmCore` row | flow field | none per agent — the swarm is the behaviour |

---

## 6. Tactics (A13)

Each is a squad **play** or an agent **subtree** (§7), with slots taken from the baked tactical
data of §3.3 and moves checked against §3.7.

### 6.1 Cover and movement

- **Cover with an arc.** A point is cover only against threats inside its arc and only while its
  life (§3.7) lasts. Low cover means crouch and pop up; high cover means lean out the corner side.
- **Advance from cover to cover** — F.E.A.R.'s core squad move. One or two suppress, one moves,
  then they swap. A bound is capped at a few seconds of exposure.
- **Mask every move.** A mover goes only when the route is *masked*, and the route is chosen to
  stay masked:
  - the target is **suppressed** — a squadmate's rounds are landing around it;
  - the target is **looking elsewhere** — the mover is outside its aim cone, or it is reloading;
  - the route is **occluded** — by walls (DDA), by wreckage, or by **smoke**.
  Path cost includes the seconds each segment spends in the target's view, so the route a squad
  takes is the covered one, not the short one.
- **Smoke.** Smoke volumes are occluders in `AIWorld` for every faction — the player's smoke blinds
  the AI and the AI's smoke blinds the player. Units with thermal sights (mechs, some elites) see
  through it; that is the counter, and it is the Titanfall electric-smoke loop.
- **Blind fire** from cover: suppression without exposure, at low accuracy.
- **Vault and dive** through the links of §3.6 — windows, low walls, holes the player made.
- **Make cover** when there is none: drop a wall section and hide behind the wreck (§3.8).

### 6.2 Doors, rooms and corners

- **Stack before a door.** Squad members take the baked stack slots either side of an opening and
  report *reached*. The play waits on the replies — a barrier, which is exactly what the order/reply
  system makes possible and string orders did not.
- **Prep the room.** A grenade or a flashbang goes in first; the room graph says which room, and
  whether the player is thought to be in it.
- **Enter and clear.** First through crosses to the far corner, second hooks to the near one — the
  crisscross or button-hook, from baked entry points — and each takes a room corner (a point of
  domination) and sweeps its sector. Rooms are marked **cleared** in the squad's knowledge.
- **Don't use the door.** The doorway is the fatal funnel and the defender is watching it. The
  destruction-native alternative is **mouse-holing**: blow a hole in the wall beside the door —
  chosen by the grid for the thinnest bricks and an angle the defender is not covering — and enter
  through that. Real urban doctrine, and only this game can do it everywhere.
- **Slice the pie.** Approaching a corner, the agent swings wide and sidesteps in small arcs,
  checking each new angle, rather than walking round it. It leans out the side the corner's
  handedness gives it, so it shows the least of itself.
- **Hold angles, not doors.** Defenders split the openings into sectors so each approach is covered
  once, and they stand back from the opening, not in it. The room's opening list says what there is
  to cover.

### 6.3 Squad plays

- **Suppress and push**, **bounding overwatch**, **orderly advance in file** (F.E.A.R.), with masked
  moves.
- **Flank** — a route chosen for being out of the target's view the whole way, called out when it
  starts.
- **Flush** — grenades into the cover or the room the player is in; a building brought down on a
  player who will not move.
- **Search in pairs** over the room graph from the last known position, rooms marked cleared, the
  spiral outside.
- **Fall back** on losses or broken morale to rally cover, then **hold a chokepoint**.
- **Bait** — one member deliberately draws aggro (§8) while the rest move.
- **Reload push** — rush or suppress when a target reloads (Red Dawn), and hold when a squadmate
  reloads.

### 6.4 Against mechs, and as mechs

- **Infantry against a mech:** get into a building it cannot enter, go up to floors that would not
  hold it falling (§3.11), and fire anti-armour from windows. Up close, circle it: the mech aims as
  freely as a player (A15), but its torso turns at 240 °/s and its legs lag behind that. Rodeo when
  it is close.
- **A mech against infantry:** it cannot follow them in, so it takes the building away — crush the
  cover, open a wall, or walk onto an unrated floor and drop through on them (§3.11). That loop —
  hide in a building, the building stops being there — is the game's signature.
- **Mechs with infantry:** the infantry screen, and advance in the mech's lee; the mech spends its
  dashes and smoke protecting them.

### 6.5 Callouts

F.E.A.R.'s cheapest trick, and here it is also a mechanic. Every play start, state change and
discovery emits a callout — *flanking left*, *smoke out*, *reloading*, *mech's on the second
floor*, *he's behind that wall*, *man down*. They make a cover move read as a plan, they tell the
player what is coming (which is what makes a hard fight fair), and friendly callouts from the
player's own squad and mech are information the player uses.

**Subtitles for now (A18), and a talking marker.** A callout reaches a player only if they can
**hear** it — the speaker is inside that callout's range (a shout carries further than a mutter).
Then:

| Player can hear it and... | Shown |
|---|---|
| **can see the speaker** — inside the view, and a sight ray from the camera reaches them | the subtitle, **and a talking marker over the speaker's head** for as long as the line lasts |
| cannot see them, and they are an **enemy** | the subtitle only, unattributed. **No marker through walls** |
| cannot see them, and they are a **friendly** | the subtitle, attributed, **and the marker, drawn through walls** — the player's own squad and mech are always locatable |
| cannot hear it | nothing. The squad still acts on it |

The sight ray is the same physics ray as perception, on `Layers.HITSCAN_MASK`, plus the smoke test
— so wreckage and smoke hide an enemy speaker too. It costs one ray per enemy line spoken, and a
squad speaks a few lines a second at most; friendly lines need no ray at all. **Seeing enemy
markers through walls is left as a possible player upgrade** — it is the same flag friendlies
already have.

Rate limits keep it readable: one line per squad per couple of seconds, repeats suppressed, and
urgent lines (*grenade!*) jump the queue. In co-op each player gets their own set, from their own
position and view.

---

## 7. LimboAI, used as it is meant to be used

- **The HSM is the lifecycle and nothing else:** `Swarm row → Directed → Smart → Piloted → Down →
  Dead`. The level-of-detail tiers of §10 *are* HSM states, so promotion and demotion are
  transitions with enter and exit hooks.
- **Behaviour lives in trees.** One tree per archetype, built from shared subtrees (`BTSubtree`):
  Evade, TakeCover, Engage, Stack, Clear, Search, FollowOrder. The root is a dynamic selector —
  Evade, then Order, then Engage, then Idle — so a new threat pre-empts whatever was running.
- **Blackboard scopes carry the hierarchy.** An agent's blackboard reads through to its squad's,
  which reads through to its faction's. Play, target and slots live one level up. Variables are
  declared in a `BlackboardPlan` per archetype, so a typo is an editor error.
- **Squads and the commander run trees too** (`BTPlayer` on each), in the same debugger.
- **Tasks are thin.** A GDScript task reads the blackboard, calls `AIWorld` for anything that loops,
  and writes the result back.
- **ONNX is a leaf.** `BTRunPolicy(model)` writes the agent's observation into the model's batch,
  reads last tick's action into Intents, and returns RUNNING. It always sits under a guard, so the
  tree decides *when* and pre-empts it. A missing or mismatched model returns FAILURE and the
  selector falls through to the **scripted twin** beside it.

---

## 8. Aggro (A8)

The enemy's attention is a meter shared between the players' side, and whoever it is *not* on is
free to flank. With two pilots and two mechs there are four things to divide it between, and the
pilot/mech split is the fantasy on its own: send the mech in loud, go round on foot.

- **One aggro table per enemy faction**, over every player-side entity. Gain from damage dealt to
  the faction, fire rate and noise, visibility, proximity, and abilities built to draw it. Decays
  over time.
- **Targeting reads it:** attack tokens go to the highest-aggro target; plays weight it; a squad
  that loses a low-aggro pilot is the reward for playing it.
- **Hysteresis:** aggro must lead by a margin before it moves.
- **Shown as a meter** (A8) — per player, with their mech's share beside it.
- **The commander reads its history** (§9), not the current value.

---

## 9. The commander

One per faction **per encounter**. A coarse sector grid (~32 m) of force strength in points, known
threats, objectives, standing buildings and wreckage; it sends Orders, owns reinforcements, and
resolves fights no player is near by Red Dawn's points formula. Its radio is a destructible part.
Event-driven, plus a slow tick. It never pathfinds — it reads the abstract graph of §4.3.

**It carries in a threat profile**, saved with the character (A14) alongside the mech, the guns
and mission progress:

| Profile number | Measured as | The next commander... |
|---|---|---|
| Destructiveness | bricks destroyed, buildings dropped, per minute | fields flyers and mechs that destruction does not stop, and orders better cover discipline — thicker cover by §3.7, nobody in a building under stress, spread out |
| Pilot vs mech damage | share of kills and damage from each | if the pilot does the killing while the mech draws fire, **targets the pilot** and brings fewer anti-mech weapons |
| Aggro history | where aggro sat (§8) | sustained on the pilot → anti-personnel (snipers, flyers, animals); on the mech → rocket infantry and enemy mechs |
| Range and element habits | preferred distance, elements used | counter-picks: close on a sniper, shields that resist the favourite element |

These feed **doctrine** (how units behave) and **roster** (what spawns). They are clamped so no
counter is a hard counter, and they decay so a player who changes style is followed, not punished.

### 9.1 What is built (2026-09-29)

`scripts/ai/commander/`, run in the combat arena (`WaveDirector` is its host), checked by
`tools/probes/commander_probe.gd`:

- **`UnitCatalog`** — every unit, its **points** (Red Dawn's scale: rifleman 1 ... tank 20),
  mobility, role, weapon and health; `built` says which exist. Vehicles and mechs are in it and
  never fielded until built ([AIVehicles.md](AIVehicles.md)).
- **`ThreatProfile`** — the player's destructiveness, range, closeness, lethality and accuracy,
  decaying with a 90 s half-life; `style()` is sniper / rusher / demolisher / balanced (Red Dawn's
  classifier); `to_dict` for the character save (A14).
- **`Doctrine`** — aggression, the share of a reinforcement put inside a building, and roster
  weights, each clamped to x0.5..x2 of base: against a sniper, close-range troops and bolder;
  against a rusher, breachers and veterans and it holds; against a demolisher, fewer inside.
  Desperation (points lost against points fielded) makes it bolder early, careful when bleeding.
- **`Commander`** — per side per encounter; event-driven (squad reports, losses) plus a 1 s tick.
  **Orders**: a squad with the enemy in sight but not on it is sent to ADVANCE as readily as the
  doctrine says; one with only a stale contact far off is sent to MOVE there in file; a broken
  squad falls back on its own. **Reinforcements**: income over time, a wanted strength in points,
  a squad's roster drawn from the doctrine's weights within the budget, asked of its host.

Also built (2026-09-29, the second pass):

- **Rooms** — `CityRooms.at` makes a city building's room into a `RoomTactics` with its widest
  walkable hole as the way in (or none: the play blows its own door). With the enemy in a room
  and a squad of three or more free, the commander orders **CLEAR_ROOM**; one squad to a room; a
  room that failed twice is given up. Plays hand out assignments by generation, so a play that
  leaves never wipes the next one's orders; a stacker that cannot reach its slot tries a spare,
  and stragglers are not waited for.
- **`SectorGrid`** — 32 m sectors of threat seen, losses taken (decaying, 60 s half-life) and own
  strength; the host spawns on the safest of the spots its survey passes.
- **`PointsBattle`** — Red Dawn's ratio table and resolve time for fights nobody watches; a front
  goes real-time when a player is within 100 m.
- **The HQ** — an officer and a radio in the world (the arena puts them on the top floor of a
  standing building 25-70 m from the fight). Radio down: nothing can be called in, and orders
  reach only squads within 40 m of the HQ. Officer dead: nothing more is decided. Both: the side
  fights leaderless, its points x0.6 in any front.
- **By truck** — a reinforcement can be bought arriving by truck (`TransportTruck`,
  [AIVehicles.md](AIVehicles.md) step 1).

Not yet: vehicles past the truck, and a whole-map encounter to put fronts in.

---

## 10. Performance: allowed to be slightly stupid (A10)

The same discipline as destruction ([Plan.md D8](Plan.md#0-locked-decisions), the degradation
ladder in [reddawn §7](Reference/reddawn.md#7-lod-and-activation-bubbles)): **what the player can
check is correct; everything else is allowed to be approximate, late or second-best.** A soldier
that takes the second-best cover a quarter-second late is fine. A frame spike is not.

### 10.1 One scheduler, one budget

`AIWorld` owns a scheduler. Everything is a job — a perception ray batch, a path request, a cover
search, a tile rebake, a what-if, an ONNX batch, a squad tick — with the agent's importance as its
priority, served inside a per-frame millisecond budget. Work that does not fit waits for next frame.
Only **Evade** and **firing** are never deferred.

Starting targets, to be replaced by measurements (60 fps):

| | ms / frame |
|---|---|
| Perception | 0.5 |
| Paths and nav | 0.5 |
| Tactical queries (cover, DDA, danger) | 0.5 |
| Trees (all tiers) | 0.6 |
| ONNX | 0.2 |
| Commander, amortised | 0.1 |
| **Total** | **≈ 2.5** |

### 10.2 Who is smart (A2)

Importance: distance to the nearest player, in a player's view, shooting a player, holding or
targeting aggro, role (mech, leader, sniper), recently hurt. The budget is filled best-first, with
hysteresis and a cap on promotions per frame — the swarm plan's rule.

| Tier (HSM state) | Cap | Brain | Perception | Body |
|---|---|---|---|---|
| **Smart** | ~10 | full tree at 10 Hz, policies allowed | full | full |
| **Directed** | ~40 | reduced tree at 2–5 Hz: follow the squad, shoot what is in front | 2 Hz, per squad | full |
| **Swarm row** | hundreds | `SwarmCore` state machine in C++ on flow fields | census queries | MultiMesh, promoted when close |
| **Abstract** | — | none; a squad is a point on the abstract graph, fights by points | — | none |

A swarm row can be promoted straight to Smart when it matters; a demoted agent keeps its health and
knowledge.

### 10.3 The rules

1. **Amortise everything.** Agents tick staggered across frames by id; nothing but evade must
   finish this frame.
2. **Stale is fine.** Cover scores up to half a second old; knowledge at 2–5 Hz; the commander at
   about 1 Hz.
3. **Cheap test first, exact test on demand.** AABB before DDA; spheres for smoke; boxes for danger.
4. **Precompute at load.** Tactical points, stacks, corners, entry points, the abstract graph — all
   baked from recipes.
5. **One query for many.** A squad cover search returns points for every member; one sight check
   per squad per target; one flow field per goal.
6. **Cap everything.** Rays per frame, paths per frame, rebakes per second, what-ifs per second,
   smart agents, ONNX batch size.
7. **Degrade in a fixed order** under load: directed-tier rate, then perception rays, then fewer
   smart agents, then the commander's rate. Never evade, never firing.
8. **C++ for anything that loops; no allocation per tick** — structs reused, as `TitanIntents` is.
9. **Threads after measuring.** Queries run sliced on the main thread first. Moving them to the
   `WorkerThreadPool` needs a read-only view of chunk occupancy, which destruction mutates on the
   main thread; decide that from a profile, not in advance.
10. **Measure with a tool.** An AI stats overlay beside `F1`, and a headless arena probe with N
    agents that reports milliseconds per subsystem — the project's gate culture.

### 10.4 What "slightly stupid" is allowed to mean

Second-best cover · a path that is a little long · far agents moving along the abstract graph with
no body · knowledge that lags a few hundred milliseconds · smoke as spheres · cover life as an
estimate · wreck summaries at 2-stud cells · the commander deciding once a second.

What it is **not** allowed to mean: shooting through a wall that is not there, walking through
wreckage, hiding behind a piece with no collision, or knowing where the player is without having
seen or heard them.

---

## 11. ONNX

### 11.1 Where, in order

1. **Mech combat micro, at the Intents seam.** Observations: the target relative to me, dash
   charges, my defence layers, incoming threats, a few cover rays. Actions: `move_dir`, an aim
   offset, dash, fire, melee. Only smart mechs run it — two to four at a time.
2. **Squad play selection**, learnable by imitation from the scripted squad.
3. **The commander's roster and doctrine.** Last, after the scripted commander has logged thousands
   of decisions. A policy trained to win is not one that is fun to fight.

### 11.2 Where not

Perception, navigation, legality, anything the designer must clamp. Every output passes through
limits — reaction delay, accuracy cap, attack tokens — so difficulty stays a slider.

### 11.3 Runtime and training

- **ONNX Runtime's C++ API in its own GDExtension** (`gdextension/onnx`). `AIWorld` is not in it — it lives in the brick extension (§3.1); only float arrays cross between them.
  **One batched inference per model per AI tick**, at 10 Hz at most. Host only. Small MLPs on the
  CPU; a hand-written C++ forward pass is the alternative if that is all we ever need.
- Confirm the Linux (Steam Deck) build of ONNX Runtime before relying on it.
- **Models declare their contract** — versioned observation and action specs; a mismatch refuses
  to load and the scripted twin runs, loudly.
- **Godot RL Agents** for the training loop; it trains, our extension infers.
- **Train in an arena, not the city:** headless, high time scale, destruction as grid operations
  only, many instances. **Imitation first, reinforcement second.**

---

### 11.4 The engage decision, and how it is judged (A22)

The first thing built for a model to take over, in the combat arena (`scenes/combat_arena.tscn`).
Face to face with an enemy, a soldier asks `CombatPolicy` what to do: it hands over an
**observation** — 14 numbers, each about 0..1 (cover found, how far, how long it lasts, already
in cover, ammo, reloading, health, hurt just now, range, in sight, since seen, friends shooting,
friends seeing, alone) — and gets back one of six **tactics**: fight in the open, take cover,
reload in cover, push, flank, fall back. The tree does the tactic (§11.2: the model chooses, the
tree clamps) and asks again when it is done, fails, the soldier is hurt, or its magazine runs low.

- **The contract is `CombatPolicy.CONTRACT`**, versioned (`SPEC_VERSION`). `CombatPolicy.create()`
  refuses a model whose declared contract differs and runs the scripted twin, loudly (§11.3).
- **Scripted now: `ScriptedCombatPolicy`.** A score per tactic from a few readable rules, then a
  weighted-random draw (softmax, `TEMPERATURE`), so the same situation does not always get the same
  answer. `tools/probes/combat_policy_probe.gd` checks the rules lean the right way over 2,000 draws.
- **Every decision is logged** (`AIServices.decisions`; `-- --log-decisions=PATH` writes JSON lines
  with the contract in the first): the imitation data (§11.3, "imitation first").

**Good or stupid** (`DecisionJudge`). Each decision is an episode, closed at the next decision,
death, or the end of the fight, and scored two ways:

1. **Reward — what came of it**, in hit points: dealt − taken − 60 for dying − a little per second
   stuck or reloading in sight. It is what happened, not an opinion, and what reinforcement
   learning trains on. Noisy one decision at a time; read it as a mean per tactic over many.
2. **Flags — what was wrong whatever the dice said**, judged on what the soldier knew when it chose.
   *Blunders:* reloaded exposed with cover to hand, held fire at point blank, pushed hurt or alone,
   stood in the open under fire with cover to hand, stuck, stood in marked danger, died reloading in
   the open. *Good:* kill, flank paid off, reloaded in cover unhurt, traded up. A blunder makes the
   verdict "stupid" — the decisions to leave out of imitation data, and a pointer to the rule to
   retune. The same act with no better option (reloading in the open with no cover anywhere) only
   costs reward.

The arena HUD shows the running count; `--watch` and `--gate` print the table per tactic. The gate
pauses the judge (`DecisionJudge.pause`) while it blows buildings down and kills a wave by hand —
those are not the soldiers' decisions.

**P6 is merged** (A23): the `ai-p6` worktree's squads, plays, aggro and callouts were brought
onto main with the engage policy. A squad's assignment branch sits above the engage decision in
`SoldierTree`; every line goes through `AIServices.say` to `Callouts` (the arena's stand-in is
gone). The `ai-p6` worktree itself was left as it was — its copy is now superseded.

---

## 12. Co-op, saving and wreckage

### 12.1 Large wreckage is the host's (A11)

[Multiplayer.md](Multiplayer.md) treats piece transforms as cosmetic. Once large wreckage is cover
and navigation it is not, and there is a gap today that makes it worse:

> **Impact fractures are not logged.** `IslandManager.fracture_on_impact` and `solve_island` break
> pieces apart when they land, driven by local contact points, speeds and the body's orientation.
> None of it reaches `DamageLog` — only `BLAST` and building `SHEAR` are recorded
> (`city_scene.gd`). So two machines can end up with differently broken large pieces, and different
> content hashes for them.

The fix, for large pieces only:

1. **Only the host turns physics into structure** — landing fractures, island solves, and a falling piece shearing a standing building alike ([AIPlan R5](AIPlan.md#11--would-have-forced-a-rewrite)). **Only the host breaks large pieces after they come loose.** Landing fractures and island stress
   solves run on the host and are recorded as commands addressed to the piece — its content hash
   plus **grid-space** cells, never world points, because the piece's transform differs between
   machines. Clients apply those and never fracture large pieces themselves.
2. **While falling:** transforms on the unreliable stream, visible pieces first (Multiplayer.md §4).
3. **When the host's piece settles:** its final transform is sent once, reliably, keyed by content
   hash. The client's piece moves to match.
4. **Small pieces** stay entirely local, deleted fast, and collide with no pawn (§3.5).

The AI only ever looks at the host's pieces, and after this every client's large pieces are the
host's.

### 12.2 Authority

Host-authoritative AI; clients receive bodies. Anything the AI does to the city goes through
`DamageLog` like a player's shot. Loads that break something are `LOAD` entries (§3.10). AI randomness
comes from the seeded RNG (D9); ONNX need not be bit-identical because only the host runs it.

### 12.3 Saving (A14, A17)

Two kinds of save:

- **The character**, Borderlands-style: character, mech, guns (as recipes), mission progress, and
  the commander's threat profile (§9). Persistent.
- **The area**, which is what makes save-anywhere hard. It is saved while you are in the area and
  **reset when the area reloads.** No pieces respawn during play.

**Save anywhere, the exact situation (A17).** Mid-fight, and mid-collapse. It is the
[one-serializer rule](Reference/README.md#the-five-rules-both-projects-converged-on) — the save is
the same payload a joining client needs, so co-op pays for most of it. What goes in:

| | Saved as | Where it already exists |
|---|---|---|
| Buildings | recipe + dead-block list per damaged building | `BuildingRegistry`; Multiplayer.md's late-join record |
| Every piece that came off | `ChunkRecord` (17 bytes a block) + transform + **linear and angular velocity** + settled / asleep | `ChunkRecord`, used for dormancy today |
| Destruction still queued | flushed before capture, with a time cap; anything left over is written as the command it would become | the budgeted queues in `IslandManager` / `city_scene` |
| Pawns | id, archetype and seed, transform, velocity, defence layers, statuses, ammo, gun recipes, HSM tier, squad, current order | — new |
| Mechs | the above + motor state (dash charges, sprint spool), pilot aboard or not | — new |
| In flight | projectiles, grenades (fuse), smoke volumes (time left), danger volumes | — new |
| AI | knowledge tables, aggro table, squad plays and slots, commander state and budget, encounter progress | — new |

What is **not** saved, because it is rebuilt or does not matter: tactical points, the room graph,
nav tiles, wreck summaries (all derived from recipes plus pieces), behaviour-tree running state
(trees restart from the root on restored blackboards), small debris (deleted within a second
anyway), particles, animation.

**What "exact" means.** The same pieces in the same places moving at the same speeds, and the same
enemies knowing the same things. It does not mean the next second plays out bit-identically: Jolt's
contact caches are not saved, so a collapse *continues* from where it was rather than *replays*.
That is the same line Multiplayer.md draws — the outcome must agree, the trajectory need not.

**Checkpoints first.** A checkpoint is a save taken at a quiet moment — nothing falling, no fight —
through the **same** serializer. So checkpoints ship first and nothing is thrown away: save-anywhere
is that serializer plus the in-motion rows of the table. If those prove too hard, checkpoints are
the fallback A17 allows.

In co-op the host saves the area; each player's character is theirs.

---

## 13. Milestones

Replaced by the phased plan in [AIPlan.md](AIPlan.md), which also reviews this design against
the code. Co-op moved to Phase 0 there (A1).

---

## 14. Open questions

One, partly answered: how buildings nobody has touched take part in fights — see
[AIPlan §4](AIPlan.md#4-decisions).
