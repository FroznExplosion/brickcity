# The world designer (mine world)

The user's idea (2026-12-30), after FWgen (beeilds.com/fwgen, a Minecraft world
editor not yet released): shape the generated world before playing it, see it in
3D down to its caves and underground biomes, see and move the towns, lay trails
that are proven to arrive, and blend it all by hand -- anywhere in the world.

Open it from the world menu (**M**): **Design this world...** The menu's own map
has the 3D view too (Ground / Biomes / **3D underground** / **3D caves only**).

## 1. Three layers

    generator (seed + settings)  ->  design  ->  the player's edits

- The **design** is read by the generator as it makes a column
  (`column_base`, `smooth_column`, the caves: `terrain_biomes.cpp`). A chunk
  only the design changed is made fresh each visit and is **never saved**.
- The player's edits are saved as before (regions of changed cells). They are
  cells at fixed places: they do not move with the ground.
- A world without a design is generated exactly as before (the probe checks).

`world_design.h`: **features** (a shape with a middle and a radius, 2 m to 20 km:
raise, flatten, biome, caves, cave biome, no rivers) and **brush tiles** (a node
every 8 studs, 7 KB a 90 m tile before compression, only where a brush went);
**rivers**, **trails**, **tunnels** as points. Immutable once published; a change
makes another and shares the untouched tiles.

## 2. What each thing does

| Thing | Rule |
|---|---|
| Raise, mountain | after the terraces, before biomes and rivers; under the sea line it floods |
| Biome | any place but the sea's floor; the edge is ragged by itself |
| Caves x, cave biome | the column's cave families x; the biome only at the depths it lives at |
| Carve, fill, cave biome in 3D | plain balls at any depth, a run of them a stroke; the later wins; carving may open the ground |
| Tunnel | a rough tube with a floor to walk on |
| River | source to mouth; the mouth takes the sea's level, or the river's it meets, or ends; waterfalls by the generator's rule |
| No rivers | network rivers, streams and lakes in the circle go |
| Trail | the ground brought to a smoothed height (at most 0.35 up a metre), shoulders eased over 9 m; a river is a FORD (one course of water over gravel); caves stay 6 courses under it; no trees on it |
| Town | the generator's are switched off by region (`towns.off`), new ones added (`towns.extra`); moving one is both |

**Rivers and hills.** A network belongs to a whole continent, so one hill could
move a river far away. By default the courses keep to the ground WITHOUT the
design and cut through what is raised over them. River tool > *Re-route the
world's rivers* works them out again over the designed ground.

**Lakes.** No trail or town goes in a lake or a river's channel. Town plots are
now tested for it when they are built too (`BrickTerrain.standing_water`): the
generator put some houses on lake beds before.

## 3. Worlds and saves

- A designed world has an **id** (`settings.world_id`), the stem of its save
  files, instead of the hash of its settings: settings and design can change and
  the edits stay. `<id>.world` holds its settings and design.
- **Apply to this world** keeps the id (a plain world's own stem becomes its id,
  so its saves stay its saves; opening that seed and settings opens the design).
- **Generate world** / **Make a new world of it**: a new id when there is a design.
- **My worlds** (World tab) opens any of them. A preset carries no design.
- Before applying, the menu looks at every 16-stud square with a saved edit: if
  the ground there changes height it asks -- keep (may be buried or float) or
  clear. A town already built that was moved or removed is cleared: its blocks,
  building records, doors, lamps and cables. **Chests are never removed.** A
  cleared place cannot be brought back; the designer's Undo does not reach it.

## 4. The checks

- **On the map**, after every change (a worker): each trail's heights over the
  ground as it is now; red where it is a cliff (over 8 m cut or banked) or deep
  water, or where the way stopped. Towns that would not be built are grey.
- **Walk the trails in the built world**: `TerrainNav`, with a zombie's body,
  along each trail over the live blocks -- the player's too -- and to the door of
  a built town's house. Only for a design that is applied. A town is built when
  the player first comes near; before that only the trail itself is walked.

## 5. The previews

`WorldPreview` (C++) holds its own settings and design. Its threads' kept
columns and cells are marked apart from the live world's (`GenScope`,
`gen_ep()`). Found on the way: the menu's old map put its lakes in the live
world's lake cache (same seed, other settings); lakes are now kept by the
settings' own mark.

The 3D view (`gen_view_3d.gd`, `gen_view.gdshader`): 128 x 96 x 128 cells sampled
on the workers, in a 3D texture, marched in one rectangle. It is an ESTIMATE: at
360 m across a cell is 2.8 m, so a thin tunnel shows broken until zoomed in. It
shows flooded caves' water, not small pools or lava, and no rills.

Times, 2026-12-30, the desktop, in a running game: 3D view 160-520 ms, map
90-180 ms, a 100 m smoothing dab 9 ms, a trail over 350 m routed in 6 ms.

## 6. Editing in 3D (2026-12-30, the user: "can we edit anything in the 3d view?")

**Map and 3D** side by side is the page's usual look. The orange box on the map
is the 3D view's area: it sits under the middle of the map until it is dragged by
its handle; W N S E move it, the area list sizes it.

- In 3D the left button is the tool in hand, a right drag turns, a middle drag
  (or Shift + right) moves, the wheel zooms; Shift + wheel slices the top, Ctrl +
  wheel or `[` `]` sizes the brush. The brush is drawn on what it will reach.
- **A slice only hides.** What is dug is the world's, the half cut away too. The
  sides sliced are the two that faced you when the slider moved; they stay when
  the view is turned.
- **Carve** and **Fill in** dig balls (3 to 180 m across) where you point, along the
  face the drag began on. **Tunnel** goes through the points clicked. On the map
  they work at the depth shown, and the map cuts itself open for them.
- **More caves** (it was "Caves") only changes how many caves the GENERATOR makes,
  all the way down; it says how much of the rock is cave before and after.
- **Move** drags what was dug (up and down too), hills, painted patches, rivers and
  towns; Delete removes the chosen one. Painted strokes are not things: Erase.
- Nothing opens against the sea, a lake, a river's or a trail's bed: water would
  pour in. The status line says when a ball was kept shut.

A stroke makes only the cells it reaches again (`gen_view_3d.gd` `patch`). Digging
keeps the river networks (`Design::same_ground`), so it does not wait for them.

## 7. Tests

    --headless --script res://tools/probes/world_design_probe.gd
    --headless --script res://tools/probes/world_shapes_probe.gd [-- --only=sea|land|bridge|stamp|roof]
    scenes/terrain_test.tscn -- --gate=design [--part=draw|world]
    scenes/terrain_test.tscn -- --gate=shapes [--part=tools|sea|land|bridges|sites|boat|pool|drain|small|lava|lake]

## 8. Not done

- No roads through towns, no signposts; a town's houses come from its seed.
- Raising free-standing ground in 3D: Raise, a bridge or a hill does it.
- A cave's opening shows on the full-detail ground (~90 m) and not on the far tier.
- Edits do not move up or down with the ground.

## 9. Big shapes (2026-12-31, the user: a cave to drive a boat into, "like some pirate movies have")

`design_shapes.gd` makes plain entries for the lists; the generator knows only these:

| Entry | What the generator does |
|---|---|
| `tunnels` op `room` | a vault over a floor, its width and height given at each point (`rs`, `hs`); `rough`, `floor` (a material), `light` |
| ... with `sea` | open under the sea line = the sea's own water (`Design::sea_wet`, `gen_fluid`): made, not poured, never saved. Rock is kept 4.5 m round it, so the generator's caves stay dry. A boat's channel is dug out through the shelf |
| `spans` | a bridge, as a FLOATING ISLAND's runs (`BColumn::sky_*`, the first `span` of them): so the islands' piece, light, collapse, nav and far tier already know it. Where it comes near the ground it stands on it; a built deck cuts through a bank up to 8 courses over it |
| `springs` | a source on a rock face (the waterfall) |

- **Big cave**: opening, then hall. Low coasts: rock is raised over it (one hill, its
  foot at the opening). `hall_lights.gd` puts soft lights in: daylight ends 5 m in.
- `TerrainDeep.halls`: a hall's sections are drawn within 130 m of it, over ground
  too, and there is no fade to black inside one.
- What is dug is DRY: no flood water or pool in it (`player_dug`), a tunnel's floor is
  whole over the caves it crosses. Digging takes the jagged bricks over the noise's top
  too (they were left hanging in every opening before).
- A trail crosses water and gaps by bridge (up to *Longest bridge*), else fords. No tree
  within 3 m of a bridge or in a dug opening; no loose plate or slope piece on a deck.
- Things put down together share `g`: Move, R (a quarter turn) and Delete take them as one.

Generated ground stands whatever its span; it is asked for its strength only where it is
dug or shot (TerrainCollapse.md). *Find problems* says when a roof is thin.

## 10. Boats (`scripts/hulls/mine_boats.gd`)

The city's boat (Hulls.md 7) at each `boats` entry, made within 170 m of the player. On its
deck **H** takes the helm: W S engine, A D rudder, H or jump lets go; 9 m/s. Its hull is
three boxes asked of the world's physics each tick: it stops at rock. Under a roof the
water is calm. Where it was left is kept (`<world>.boats`).

2026-12-31, second round (the user: "please work on the limits"):

- **Its bow is its node's -Z.** The first round drove it along +X, its beam: it
  sailed sideways and felt for rock on the wrong axis. `MineBoats.facing(heading)`
  and `bow(basis)` are the only places that know; the gate checks the way it goes
  against its pointed end.
- **Staying aboard.** `ghost_holds` ended 8 cm over a standing body's middle; a
  swell put the player off and on again, thrown along at the boat's speed.
  `Boat.HEADROOM` (the city's boat too). And a wave over the deck made the crew
  swimmers, who floated up off it: aboard, one swims only with the deck 2 m under
  (`PawnMoves._depth_aboard`).
- **On the drawn waves**: `wave_clock` is the near sea's time, as the city's boat has
  it. On a clock of its own the sea stood up to 0.75 m over the deck.
- **Drawn between the ticks** (the user: "the boats look like they jitter like crazy
  while ridden in"). Physics runs at 30 a second; the bricks were drawn between two
  ticks and the view went by the last one, 15 cm apart a frame. `Boat._process` puts
  the node itself between them, `_to_tick` puts it back before a tick; the masks are
  set in `_process` too. The gate measures it (`_smooth`): under 2 mm.
- **In a swell** (`_ride`): the ocean's waves are up to 6 m, the hull's own floating was
  made for the city's sea and threw it into the air. Dry and whole it follows the
  water's height under its length and lies along its slope, slower into steep seas.
- **On its deck**: the eye's up is the deck's of the frame; the view turns with the
  boat; forward goes where the player looks (a body keeps no turn from boarding:
  `GhostHulls._straight`); put somewhere in the world (`Pawn.place`) they are off it.
- **Damage is kept.** `<world>.boats`: `{key: {at [x, z, turn], gone (base64 of
  brick ids), own, seed}}`; the old `[x, z, turn]` is read. `Boat.launch(..., lost)`.
- **The boat item** (`boat`: 240 wood and 4 iron at a workbench, Travel tab): used at
  the sea in ANY world it puts a boat of the player's own there (`put_down`,
  `has_room`), used on it takes it up again when it is whole. Wood in the hand,
  used on a hull, lays its bricks back (`mend`, 4 wood a brick).
- **Sunk** 5 m under for 12 s with nobody aboard: the design's lies whole at its
  berth when the player has been 190 m away; the player's own is lost.
- **On any liquid** (the user, 2026-12-31: "boats work on any liquid ... source bricks and
  finite bricks even if lava or water"): the sea, a lake or river, water or lava poured by
  hand, at any height. `BrickFluid.under` gives, for each of the hull's columns, the
  liquid's top, what it is and the ground under it (a column not read yet is asked of the
  water's worker, never made on the main thread; falling water holds nothing up).
  `Boat.liquid` is that; not set, as in the city, the one sea. The sea's waves are used only
  on columns of open sea.
  - Lava is three times as heavy: a boat rides 0.30 m deep in it (0.58 in water), has 55% of
    its engine there, and holed fills with lava. Its crew does not burn through the hull.
  - `HullFloat.rest`: the ground holds it. Shallower than it rides it drags on the bed; drained,
    it comes down on the floor; poured again, it rises. Two plates are ridden over, more is
    a wall (`_shore`). On dry land its engine does nothing.
  - `put_down`: the item is aimed at the liquid. It takes the way of lying with most liquid
    under it; a pool may be smaller than the boat, its middle must be over liquid.
  - `<world>.boats`: `at` has a fourth number, its height, when it is not on the open sea.
  - The fluid mesher's water and lava are cut out of the hull too (`hull_mask.gdshaderinc`),
    and calm water under a boat does not freeze.
- **The small boat** (`small_boat`: 60 wood and 1 iron; the user: "yes lets add small boat"):
  6.0 x 2.8 m for ponds, narrow rivers and poured pools; it needs 7 m clear. Both boats are
  `BoatBuild.MODELS` (size, hold, speed, turning); an item says which (`"boat": "small"`), a
  boat's `data.model`, a berth's `model` in `<world>.boats`. 5.5 m/s. It rides 0.68 m deep (0.34 in lava) under a sealed deck as the big one does.
  - One part: its length is odd because the plates of an even one, 8 studs across, left the
    stem clicked to nothing, and the first hit took the bow off. `boat_probe` checks both.
  - Two stretches of hold: with one holed it lies swamped at the surface and can be mended;
    with both it sinks. (Three: one blast opened two, and it sank at once.)
- **The designer's Boat tool** places either, on the sea or on a lake or river over it. A
  `boats` entry has `model` ("small") and, off the sea, `y`: the top of its water
  (`Shapes.boat_at`, from the preview's own cells). With no room as it is turned it is laid
  along the water if that fits. Moved, turned or stamped, it is put on the water there; Find
  problems finds one without room or whose water has changed height (fixed by a button).
  Gate: `--part=moor`.

## 11. Walk here

Applies the design, stands the player there (in a cave too, once its ground is built) and
**M** opens the designer again as it was left: place, zoom, turn, slices.

## 12. Stamps (`design_stamps.gd`)

A round piece kept as `user://library/stamps/<name>.stamp`: land, caves, bridges, rivers,
trails, boats, towns. Put down turned, flipped, with its land or only what is in it. A
piece with a sea cave or a boat keeps to the sea's level, any other to the ground's.

## 13. Find problems (`Checks.problems`, a worker)

Trails that stop or are too steep; towns not joined or not built; dug places with no way
in on foot (a walker's flood fill); thin roofs; bridges with an end in the air, too steep
or with ground over the deck; boats with no room or no way to the open sea. *Show* goes
there; *Fix* re-routes, joins, digs a ramp, thickens, seats or bends.

Put down only when there is a floor to stand on: `portal_loaded` also asks the
physics (`_floor_in`), as a tile's collision goes in after it is drawn. Before,
Walk here (and a portal) could drop the player through the ground.

## 14. Roofs that hold

`TerrainCollapse` knows studs only, and no stud model holds a wide roof: holes shot
in an 80 m hall under 1 m of rock let go pieces of 3,540 cells. Rock arches. So a
loose group of `ARCH_MIN` (240) cells or more by a designed ROOM stays where it has a
face on standing ground for every `ARCH_CELLS` (90) of it (179 cells the biggest
then). Smaller ones fall as ever; so does a piece cut free all round. Only rooms of a
design (`hold`, on unless the Big cave's tick is off); natural caves are as they were.
Find problems speaks of a thin roof only when `hold` is off.

## 15. Temples and dungeons (`design_sites.gd`)

As towns: the design has `temples` and `dungeons`, each `{off {region key}, extra
[{id, x, z, f, seed, fixed}]}`; `PuzzleTemple.spots_near` and `DungeonWorld.spots_near`
give the generator's less `off`, and `extra`, to the laying, the waypoints and the map.

- The **Temple, dungeon** tool (and Move): click, drag, R, Delete, re-roll. The map
  and the 3D view outline the shrine or mouth and every room under the ground, worked
  out on a worker by the world's own rules over the designed ground (`Sites.look`).
  Grey: it would not be built, and why. The ground is asked cell by cell
  (`WorldPreview.top_plate`; 239 of 240 answers the same as the world's). A dungeon turns itself to its shallowest
  stair unless R was used (`fixed`).
- Moving one gives it a new id. One already built: the player is asked, and only its
  own boxes are given back to the ground (`WorldPreview.drop_boxes`), with its puzzles,
  traps, cables, stone and shut chests. An opened chest stays.
- Find problems: one that will not be built (Fix flattens the ground), one in a
  house's place, two running into each other. Stamps take them along.
