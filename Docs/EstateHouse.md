# Estate house: a static shell with breakable panels

The House chat's doc (Docs/Estate.md 3 and 9, Docs/HandoffEstate.md 2). Started
2026-12-04, worktree `C:\Users\lbaun\bc-estate-house`, branch `estate-house`.
**State: round 2 (section 9) after the user's answers: the house stands in
an open world, so it streams, and it has real bevels up close. Section 9
replaces the parts of 1-8 it names. Nothing built yet.**

## 1. The short answer

- **Draw the shell as a bake**: hidden faces culled (`build_chunk_mesh`),
  merged into one mesh per **tile** (a storey x about 8 m), drawn with the
  same brick material as the furniture and the panels. About 6 triangles a
  brick, against 12 for a box a brick (36 bevelled near). No script runs per
  frame. The bricks never break, so none of the city's machinery for hits is
  needed (bands, refresh, near tier, bake kept for hits).
- **Studs are the real cost, not the bricks.** A house has 3-5 times as many
  studs as bricks, three in four of them on inner floors. Drawn as geometry
  they are 15 times the triangles of the whole bake. They go in a MultiMesh
  per tile, cast no shadow, and are drawn only near (section 4.2).
- **Collision**: merged boxes, one static body a tile (`add_chunk_shapes`
  with merge on): about a sixth as many shapes as bricks.
- **Panels** (window, weak wall, rebuild gap, rot, tool lock) are marked as a
  box of cells in the build. Their bricks are left out of the bake and laid
  as a small chunk in `DefenseBricks`, which draws with the same mesher and
  shader, so they look the same as the shell. The faces round the gap are
  drawn by the bake anyway, so a broken panel leaves a clean hole with no
  light leak. Every change goes through one host-run function,
  `EstatePanels.panel_set(id, state)`.
- **Building**: rooms are made in the workshop as it is. Panel marks become
  one more mark mode of the rooms tool (O). A thin `estate_builder.tscn` (an
  owner of `BrickBench` like `workshop.gd`) adds the save path and a preview
  of the bake. The house is saved as one build per wing in
  `content/estate/builds/house/`, plus a layout listing the wings, in
  `content/estate/layouts/`.
- **Not used**: LightmapGI, VoxelGI, the coarse mesh up close, the city's
  boxed bands (section 4.4 says why).

## 2. What exists (checked 2026-12-04)

| What | Where | What it gives the house |
|---|---|---|
| Hidden faces culled, a brick's faces merged within the brick | `BrickWorld.build_chunk_mesh` (needs a bake: `bake_chunk_async`) | the shell's mesh |
| Merge many surfaces into one mesh, culled slots dropped, studs as copies | `MeshMerge` (C++), used by `RecipeMesh` | one mesh a tile |
| Faces merged ACROSS bricks of one colour; the seams are a fixed 2-stud x 1-course grid, not the real bricks | `build_chunk_coarse_mesh` | only a far view (4.3) |
| Merged collision boxes | `BrickWorld.add_chunk_shapes(..., merge = true, ...)`, `BuildingCollision` | the shell's body |
| A box a brick + bevel near | `BrickBoxes`, `CityDrawing`, `BrickNear` | the city's way (4.4) |
| Studs: 22-triangle plain stud, 2-triangle card, collapsed by distance in the vertex shader | `PieceMeshes.stud_plain` / `stud_card`, `BrickNear` | the shell's studs |
| Open studs (nothing over them) told apart from studs under a ceiling | `get_chunk_studs_and_open` | which studs get far cards |
| Breakable bricks laid from a recipe, hit, collapse, pieces | `DefenseBricks` (baked mesh + `brick.gdshader`, box-a-brick body) | the panels and furniture |
| Grounding from given blocks | `solve_grounded_from(chunk, seeds)` | a panel held by its rim |
| Grid light (sky + lamp a cell), flood-filled from a chunk | `BrickGridLight`, `chunk_light_tiles` | room light; a broken window lets light in |
| Marks in a build: rooms, openings, connectors, stair links, facade spots | `WorkshopSpaces` (tool O), `StructureSpaces`, `recipe.meta["structure"]` | where a panel mark goes |
| Furniture in a build `{asset, cell, turn}` | asset placer, `furnish_tool.gd` | the house's furniture |
| A focused scene that owns the bench through hooks | `asset_workshop.tscn`, `BrickBench.HOOKS`, `wants_tools` | the model for `estate_builder.tscn` |

The haunt room today: walls are `BoxMesh` + `BoxShape3D` placeholders
(`haunt_room_scene.gd` `_box`); furniture and breakables in `DefenseBricks`.

## 3. Measured

`tools/probes/shell_cost_probe.gd` (headless, prints only). The
stand-ins are the city's generated buildings (`BuildingRegistry`: walls,
storey slabs, windows, stairs, rooms) at the size of a manor's wings: four of
them, 6,563 bricks, about 640 m2 of floor plan, 1-3 storeys.

One wing, 40 x 30 studs, 24 courses, 1,335 bricks:

| | triangles | GPU memory | CPU memory kept | made in |
|---|---|---|---|---|
| (a) a box a brick | 16,020 (48,060 bevelled near) | 0.10 MB | ~400 B a brick (the bricks, kept for hits) | 0.2 ms |
| (b) bake, hidden faces culled | 7,584 (5.7 a brick) | 2.5 MB (42k vertices) | 0 once released (2.4 KB a brick while baking) | ~30 ms |
| (c) coarse, merged across bricks | 3,212 | 0.4 MB | 0 | ~15 ms |
| studs, all 4,972 (22 tris each) | 109,384 | +18 MB if baked in | -- | -- |
| studs, the 1,200 open ones | 26,400 | | | |
| collision | 1,335 boxes a brick, 229 merged (0.2 ms) | | | |

All four wings:

| | triangles / shapes |
|---|---|
| (a) boxes | 78,756 far, 236,268 bevelled near |
| (b) bake | **36,496** |
| (c) coarse | 15,286 |
| studs, all | **570,460** (3,772 of the first wing's 4,972 are under a ceiling: inner floors) |
| studs, open only | 111,672 |
| collision | 6,563 a brick -> **1,089 merged** |

Hand-built content builds give the same ratio: cottage 6.1 triangles a brick
baked, watchtower 5.7, kiosk 5.5 (boxes: 12).

A hand-built manor will use smaller bricks than the generator: guess 15,000-
25,000 bricks. That is ~100-150k triangles baked, and 1-2 million stud
triangles if every stud were drawn.

For scale (Docs/HandoffPerf.md 8.1): a city frame draws 0.2-0.4 M triangles
in 100-200 draw calls and is **not** bound by triangles. So any of (a)-(c)
fits the GPU for the bricks. What decides is the studs, the shadowed lights
(below), the look next to the breakable parts, and how much code runs.

**Not measured yet: frame times.** The user's Godot editor was open
(CLAUDE.md: timing runs need it closed). The GPU and frame numbers for the
whole house with furniture and a fight (handoff question 4) are taken on the
first real shell, by a timing pass in the estate house scene (section 7).

## 4. Options for the shell

### 4.1 (b) Bake per tile -- recommended

- Every brick that is not in a panel goes into one shell chunk. Bake it, then
  `build_chunk_mesh` and `MeshMerge`, cut into **tiles** (one storey x ~8 m).
  Glass goes in its own surface. The chunk's bake is dropped once the meshes
  are made.
- **Why tiles, not one mesh a wing**: a shadowed omni light draws everything
  in its range six times (one per cube face). With one mesh per wing, every
  shadowed lamp redraws the whole wing six times. With tiles, only the tiles
  within the light's range are drawn. Frustum culling and Godot's occlusion
  culling also work per tile.
- **Look**: the same mesher and the same `brick.gdshader` (seams, shaded
  chamfer, print) as `DefenseBricks`, which draws the panels and the
  furniture. A shell brick and a panel brick are drawn the same way, so
  nothing gives the panel away. The city's geometric bevel inside 6 m
  (`BrickNear`) is not used. Neither panels nor furniture have it, so the
  house stays consistent.
- **Per frame**: nothing runs in a script. It is meshes, a static body and
  MultiMeshes.
- **Load**: about 25 µs a brick (bake + arrays + merge), so 0.4-0.6 s for a
  20,000-brick house. Done on workers, tile by tile, behind the load
  screen that a mission load has anyway. If that is too slow, the builder
  can save the baked tiles as a resource next to the build (section 6).
- **The bricks' data**: keep the shell chunk (no bake, no mesh, no body),
  ~400 B a brick, 8 MB for 20,000 bricks. It feeds the grid light
  (`BrickGridLight`), which floods again when a panel opens, so a broken
  window lets daylight into its room with code that already exists. It also
  answers "is there a wall here" queries for AI and sound.

### 4.2 Studs

- Each tile gets a MultiMesh of `PieceMeshes.stud_plain` (22 triangles),
  cast shadow off, drawn within ~10-12 m: `visibility_range_end` on the
  node, and/or the vertex shader's distance collapse that `BrickNear` already
  uses (`near_stud_radius`). Past that, only **open** studs (roofs, ledges,
  the tops of walls) get cards (`stud_card`) out to the card distance. Studs
  under a ceiling (inner floors) are only seen from inside their own room,
  so they are drawn near or not at all.
- In practice that leaves the studs of the rooms you stand in and next to:
  a 100 m2 room is ~800 studs, ~18k triangles.
- A design choice that removes most of them: **tile the inner floors**
  (floorboards and parquet as tiles, which suits a manor). Then a floor has
  no studs at all. This is for the user to decide (section 8).

### 4.3 (c) Coarse: only for the far view

Merged across bricks, a third of the bake's triangles, but its seams are a
fixed grid, not the real bricks. A wall reads as bricks from far away and
wrong up close, and round parts are drawn as the cells they fill. Use it as
the house's **far view** from the grounds (the approach act): one coarse mesh
of the outer shell past ~50 m by `visibility_range`, the tiles before that.
Later, and only if the approach shows the house from far.

### 4.4 (a) The city's boxed bands: not for the shell

A box a brick is the city's way because its buildings break. A hit
refreshes one band's buffer, and a piece takes the building's own boxes.
None of that is needed here. What it would cost:

- 2x the bake's triangles (6x near with the bevel). Its studs and near tier
  are managed per band by `BrickNear` and `CityDrawing`, scripts that run
  every few frames. That is city code the boundary rule (Estate.md 2) would
  have to allow.
- It looks slightly different from `DefenseBricks`' baked panels: boxed
  joints read darker (HandoffPerf.md 8.2). The seam round every panel would
  show.
- Its one win, 0.2 ms to make against ~30 ms, only matters if the house were
  rebuilt during play. It never is.

A cheaper variant (a static MultiMesh of boxes per tile, filled once, no city
code) would still have the look mismatch and the doubled triangles.

### 4.5 Other ideas, checked

| Idea | Verdict |
|---|---|
| **LightmapGI** (baked light for a static shell) | No. The brick shader uses UV2 for each face's rectangle (seams, print), and lightmaps need UV2 for their own unwrap. The house's lights change by act (lights out, fuses, flicker: Estate.md 5, HauntRun), and panels open holes. Lighting.md 7 rejects it for the same reasons. |
| **VoxelGI / SDFGI** | No. SDFGI measured +7 ms and looked wrong indoors (Lighting.md 7). VoxelGI is a bake, stale when a window breaks, and costs several ms on this iGPU. |
| **Grid light + near lamps + flashlight** | Yes: what the project has (Lighting.md 6). The grid gives room darkness and lamp fill. The nearest 4 lamps are real lights, 1 of them shadowed. The flashlight carries a haunted house. |
| **Occlusion culling** (`OccluderInstance3D`, boxes) | Worth a timed trial. The occluders come for free: the merged collision boxes that are big and thick (walls, slabs). Godot's culling runs on the CPU and is cheap at tens of boxes. Kept only if the timing pass shows a win. |
| **Rooms drawn only when near / door open** | Not at first. Frustum + occlusion per tile does most of it with no code. If the timing says otherwise, the room records (spaces tool) and their connectors are already a portal graph: draw the player's room plus rooms within N doorways. |
| **One mesh per material** | Only glass needs its own surface. All bricks share one material (colour in the vertices, PBR sets in texture arrays). |
| **Godot auto-LOD on the tiles** | Little to gain at ~6 triangles a brick. Kept off; the far view is 4.3. |

## 5. Panels in the shell

### 5.1 The mark

A panel is a **box of cells** in the build, with a kind and an id, kept with
the other marks:

```
recipe.meta["structure"]["marks"] += {"kind": "panel", "panel": "window" | "weak_wall" |
    "rebuild_gap" | "rot" | "tool_lock", "id": "hall_window_2", "lo": [x, y, z], "hi": [x, y, z],
    "starts": "intact" | "broken", "tool": "" | "torch" | "freeze" | "tether"}
```

- A brick belongs to the panel when its lowest cell is inside the box. A box
  survives edits: brick ids change, cells do not.
- In the workshop: draw the wall, select the bricks of the window (Select
  tool), then **Make panel** with a kind on the rooms tool's rail. Or click
  a found window opening and the box is the opening. Drawn as a tinted box
  with its kind and id. `module_marks_probe`'s style of probe checks it.
- A rebuild gap is marked over the bricks it should have when rebuilt. The
  shell is baked without them, so the gap starts open, and the marked bricks
  are the template the players fill.

### 5.2 How it sits in the shell

- **The bake leaves the panel's bricks out.** The mesher culls a face only
  against a brick it has, so the shell's faces round the gap are drawn: the
  hole is lined, with no see-through and no light leak. An intact panel fills
  the hole flush; its outer faces sit back to back with the lining, where no
  camera sees them.
- **The panel's bricks** are laid as their own chunk in `DefenseBricks`
  (`lay`, the same mesher and shader, its own box-a-brick body), so a hit,
  pieces and rubble all work as in the haunt room.
- **Held by its rim**: `solve_grounded_from` with the panel bricks that touch
  the gap's rim as seeds. A window keeps standing until its bricks are cut
  loose; only what lost the rim falls.
- **Seams**: the shader draws a seam at every brick's edge, so the joint
  between shell and panel is one more brick seam. To check in a picture at
  1 m on the first shell (a windowed shot, after the heat rules).
- **Grid light**: when a panel's state changes, its cells go out of or back
  into the kept shell chunk, and the grid floods again (one building a frame,
  as today).

### 5.3 One host-run function

`EstatePanels` (`scripts/estate/house/estate_panels.gd`), one node per house:

```
panel_set(id: StringName, state: StringName) -> void   # the ONLY way a panel changes
# states: intact, broken, boarded (window), sealed / burnt (rot), locked / open (tool lock)
panel_hit(id, point, amount, element, tool) -> void    # a request: the host decides
signal panel_changed(id, state)
```

- **The host decides.** A hit is a request with an element and a tool. The
  host keeps a number per panel (HP from its brick count), checks the kind
  (a tool lock opens only to its tool; a weak wall only to kinetic damage),
  and past its threshold calls `panel_set(id, &"broken")`. The Net chat turns
  that call into a command.
- **Each machine's own**: the bricks flying. `panel_set(broken)` on every
  machine knocks the rest of the panel's bricks loose in `DefenseBricks`.
  Rubble is not sent.
- **Boarded**: the window's board recipe (planks across the opening, one
  recipe a window size, from the carried planks) is laid as the panel's
  chunk. It is a panel state of its own, so it breaks again later.
- **Rebuilt weak wall / rebuild gap**: the panel's own bricks are the
  template. Players lay bricks into it (the defense scene's build). The host
  counts the bricks laid and, once all are in, calls `panel_set(id, &"intact")`.
- `EstateState` stores `{panel id: state}`. Hub decay (windows break, rot
  spreads) is the Hub chat's director calling `panel_set`.

## 6. How the house is built and saved

### 6.1 The builder

- **The workshop as it is** builds the rooms. Draw, Roof, Stairs, Cut,
  Repeat, Select, Rooms, furnish and the asset placer are all there. The
  panel mark is one more mark mode in `WorkshopSpaces` (Build mode's area:
  a small change, merged soon).
- **`scenes/estate/estate_builder.tscn`**, a thin owner of `BrickBench` (like
  `workshop.gd`, 37 lines, plus hooks; not the 12,000 lines of the asset
  workshop):
  - saves to and opens from `content/estate/builds/house/` (`_save_as`,
    `_load_recipe`);
  - a **bake preview** key: the build drawn exactly as the game will draw it
    (tiles, studs, panels in their states), by the same `EstateShell` code,
    with its counts on the HUD (bricks, triangles, tiles, shapes, panels).
    Building against the real cost is the point;
  - the furniture catalogue filtered to estate tags (Estate.md 2: the city's
    furnishing never picks estate items).
  - Only the tools the house needs on the rail, if the full rail gets in the
    way. Otherwise all of them.
- Furniture placed in a room is `{asset, cell, turn}` (the asset placer). In
  the game it is laid in `DefenseBricks` as breakable builds, never in the
  shell.

### 6.2 Saving a house of many rooms

| Way | For | Against |
|---|---|---|
| One build for the whole house | simplest | 20,000+ bricks in one bench (undo per brick, the rooms found again on every edit); one file, edited by one person at a time |
| **One build a wing + a layout** (recommended) | wings edited and loaded on their own; the hub's wings open one at a time; a mission reuses a wing | a layout file; wings must meet at their doors |
| Rooms as modules, grown by connectors (RoomModules.md 3) | replayable mission houses later | the hub is hand-made; generated layouts are later work |

```
content/estate/builds/house/foyer.json, east_wing.json, ...     builds (rooms, panels, furniture)
content/estate/layouts/manor.json:
  {"wings": [{"build": "house/foyer", "at": [x, y, z], "turn": 0}, ...]}
```

The wings meet at connector marks (RoomModules.md 2.1): the builder checks
that two wings' doors line up. Rooms found by the spaces tool give each room
an id. `room_set(id, state)`, triggers, lights and the mission's rooms use
those ids.

## 7. The whole house and a fight: what is left to measure

Frame budget 16.6 ms on this PC. By the city's numbers (PlanetCost.md 4), a
town view of 54,000 baked-band bricks drew in ~4.3 ms GPU. A 20,000-brick
house, seen mostly a room at a time, should take well under that. The fight
(ghosts, beams, pieces up to `MAX_PIECES` 120, furniture breaking, near lamps
with a shadow) is the unknown, and it is the part to measure:

- A timing pass in the estate house scene (`-- --bench`): a scripted walk
  through every room, then a scripted fight in the largest room with full
  furniture. It reports FrameClock (CPU, GPU, triangles, draw calls),
  `UploadLedger` and the heat log.
- Run with the editor closed, quiet machine, cool start, once with shell
  tiles and once with the placeholder boxes. Occlusion on and off.
- Numbers go here.

## 8. To build, after the user's word

1. `EstateShell` (`scripts/estate/house/`): a build -> shell chunk -> tiles
   (mesh, merged-box body, stud MultiMesh), panels left out. Probe
   `estate_house_shell_probe` (headless): counts per tile, no brick in two
   places, every panel's gap open in the bake, the faces round it drawn.
2. Panel marks in the workshop (`WorkshopSpaces` mark mode + rail) and in
   the recipe. Probe.
3. `EstatePanels`: lay, hit request, `panel_set`, boarded, rebuilt. Probe:
   a window breaks and is boarded, a weak wall breaks and is rebuilt, all
   through `panel_set`.
4. A test house built in the workshop: foyer + one wing, two storeys, panels
   of every kind, furniture. It replaces the haunt room's box walls. That
   change is the Net chat's while it converts `haunt_room_scene.gd`, so it
   needs its word first.
5. `estate_builder.tscn` with the bake preview.
6. The timing pass (section 7), editor closed.

Questions for the user:

1. **Floors**: tile the inner floors (most studs gone, a cleaner manor look),
   or studs everywhere, drawn near only?
2. **The builder**: the thin `estate_builder.tscn` (save path, bake preview,
   estate furniture), or the plain workshop plus a preview scene?
3. **Saving**: one build per wing + a layout file (recommended), or one
   build for the whole house?
4. Is the city's geometric bevel up close wanted on the house? If so, it
   has to come to the panels and the furniture too, or the seams show. My
   advice: no, and the same flat-plus-shader look everywhere.

## 9. Round 2: the user's answers (2026-12-04)

The user's answers:

1. **Floors**: smooth tiles on top of studded bricks, with some tiles
   missing so the bricks and their studs show. So bricks must cull properly:
   nothing is drawn or kept for what is never seen.
2. **The builder**: yes, `estate_builder.tscn`.
3. **Saving and streaming**: the house and the terrain round it are an
   **open world**. Streaming is needed, maybe per room. The user asked how
   other games stream big buildings with very detailed rooms (9.1).
4. **Bevels**: real bevels up close, as the mine world's overlay gives them
   (real bricks near, flat far). Max performance and max detail.

### 9.1 How other games stream big detailed buildings

From what is publicly known about these engines (not measured here):

| Game / engine | How |
|---|---|
| GTA V, RDR2 (RAGE) | The exterior has a chain of LODs, always streamed by distance. Each interior is a separate asset ("MLO") made of **rooms joined by portals**. It loads when the player is near its entry; the portals decide which rooms draw. Props carry their own (smaller) streaming distances. |
| Fallout 4, Skyrim (Creation) | The open world is a grid of cells loaded round the player. Big interiors sit behind load doors, as cells of their own. Static meshes of a cell are **merged into "precombined" meshes**, with **precomputed visibility** ("previs"). Our bake per tile is the same idea. |
| Unreal 5 (World Partition) | A grid of cells loaded by distance from "streaming sources", HLOD meshes for cells not loaded, data layers. Buildings are often level instances whose interiors stream on a short range, with occlusion culling. |
| Spider-Man (Insomniac) | A city of streaming tiles and HLODs. Interiors are their own zones, loaded as the player enters. |
| Hitman (Glacier) | Each level is loaded whole; rooms and portals cull what is drawn; LODs are aggressive. |
| Minecraft (+ Sodium) | Chunks of 16^3 sections, faces between solid blocks culled. **Cave culling**: per section, which faces connect through air, so a sealed room's sections behind walls are skipped. |

What they share, and what it means here:

- **Structure and contents stream separately.** The shell (walls,
  floors) is small and loads with its area. What makes a room detailed and
  costly (furniture, props, lights, NPCs) streams **per room**, on a
  shorter range, by portals or visibility.
- **Static things are merged** into a few big meshes per cell (precombines,
  HLODs). That is our bake per tile.
- **Visibility is by room**: portals (RAGE, Glacier) or connectivity
  (Minecraft's cave culling). Frustum culling alone draws rooms behind
  walls.
- **A far stand-in** (LOD / HLOD) for the outside, past the near range.

Here the house's bricks are tiny next to the terrain: 20,000 bricks is
~40 MB of meshes, about one terrain tile's worth. So the **shell** streams
by tile like the terrain (or simply loads with the estate), and **per-room
streaming is for the contents**: breakable furniture, items, lamps,
ghosts. That is the city's `RoomStreaming` rule (Interiors.md 8.15:
8 rooms, 2 by view, 3 s linger), driven by the rooms the spaces tool finds.

### 9.2 Two ways to put the house in the open world

**B. Stamp the house into the terrain field** (`MineBuildings.stamp_build`,
Docs/TerrainBuildings.md: the user's 2026-11-24 rule "the terrain is the
one brick store"). Streaming, hidden-face culling, the overlay's real
bevels, glass, the grid light, collision and saves all come with it.
Measured (`MineBuildings.recipe_cells` on the content builds): a brick is
kept as itself only where it fills whole 3-plate ground courses; every other
brick becomes the ground's own bond pattern. Cottage: 70 of 76 kept;
**watchtower: 63 of 215 kept (70% lose their shape)**. Plates, **tiles**
and anything off the course grid are lost, and a slope or round brick is
stamped as its bounding box (a stepped block). For the user's tile floors
this needs terrain C++ first (placed bricks of any part at plate offsets:
TerrainBuildings.md 4, still open), plus a way to make the house's cells
unbreakable except in panels. That is the Terrain area's work, not small.

**C. A shell of its own on the terrain (recommended).** The grounds are
the terrain (a streamer as `terrain_plain.tscn` uses: tiles, overlay,
caves off, grounds fenced). The house is its own static shell:

- **Exact bricks**: every part as built: tiles, plates, slopes, round
  bricks. It is a BrickWorld bake, the same mesher as the furniture and
  the panels.
- **Culled for real**: faces between bricks are culled. Studs are drawn
  only where nothing covers them (`get_chunk_studs`: a stud under a tile
  is gone), so a tiled floor costs its tiles' top faces, and only the
  missing tiles show bricks and studs. A brick with every face covered
  draws nothing. The probe's next version checks it on a tiled floor with
  holes.
- **Baked per tile, each tile closed on its own**: every tile is baked as
  its own chunk, faces culled inside the tile only. A tile then never
  shows a slit where a neighbour is drawn differently. That was the
  overlay's lesson: memory brick-overlay, BrickOverlay.md.
- **Real bevels near**: inside a radius (~6 m, `BrickNear.radius`) and in
  view, a tile is drawn as bevelled boxes (`BrickNear.bevel_box_mesh`, 36
  triangles, its instances from `get_instance_buffers` for that tile's
  bricks). Its slopes and round parts stay its own baked faces. Past that
  it is the flat bake with the shader's seams. The swap is a whole tile,
  and each tile is closed, so there is no recess trick and no slit. A
  room near you is 1-4 tiles: ~2,000-6,000 bricks bevelled, 70-220k
  triangles, the same cap idea as `BrickNear`.
- **Per-room content streaming** (9.1): furniture builds (breakable,
  possessable: `DefenseBricks` / `WornBuild`), items, lamps and ghosts
  come and go by room. Rooms come from the spaces tool's records in each
  wing; the choice is RoomStreaming's (near rooms + rooms in view, in sight).
- **Room visibility**: the rooms and their openings (doors, panels) are
  the portal graph. A tile whose rooms are not visible through any open
  doorway is skipped, the way Minecraft's cave culling and RAGE's portals
  work. Frustum culling and occluders come first; this is added if the
  timing pass asks for it.
- **The far view**: past ~60 m the house is its coarse mesh (4.3) or a
  facade like `MineBuildingsFar`.
- **Panels** as sections 5 says. **Saving** as 6.2: a wing per build plus a
  layout, which now also places the house in the world (a terrain
  position and the foundation to lay).
- The house meets the ground at a stone foundation stamped into the
  terrain (stamp a plain box, the way `stamp_cells` lays a plot), the house
  standing on it as a building stands on a street: one contact face, not
  two brick meshes edge to edge.

Why C over B: it keeps every brick of the build (B loses most plates and
tiles today), and the house never breaks, so B's main gift (digging,
collapse, tipping) is not wanted. C reuses `BrickNear`'s bevelled box and
the bake that already exist, with no terrain C++. If the terrain later
holds placed bricks of any shape at plate offsets, B becomes possible
for the grounds' smaller buildings (sheds, walls, gazebos).

### 9.3 Order of work (replaces 8)

1. `EstateShell`: a build -> tile chunks (each baked closed), flat meshes,
   merged-box bodies, studs, panels left out. Probe
   `estate_house_shell_probe`: a tiled floor with holes draws only the
   holes' bricks and studs; no brick in two tiles; panel gaps lined.
2. The near tier for tiles: bevelled boxes in a radius and in view, under a
   cap. Probe for the swap; one windowed look at 1 m beside a panel and a
   piece of furniture (the heat rules).
3. Panel marks (`WorkshopSpaces`) and `EstatePanels` (`panel_set`).
4. `estate_builder.tscn`: BrickBench owner, save to
   `content/estate/builds/house/`, the bake preview with its counts.
5. The estate scene: terrain grounds (streamer, fenced, caves off) + the
   house from its layout + per-room content streaming.
6. The timing pass (section 7), editor closed.

The haunt room's walls are left alone while the Net chat converts
`haunt_room_scene.gd`. Steps 1-4 do not touch it.

### 9.4 Agreed (2026-12-04): C, the level, and the panel interface

- **Option C, approved by the user.** The estate is **one level built as a
  whole**: the house and the terrain around it are made together, with
  the terrain shaped round the house. So nothing is stamped (9.2's
  foundation stamp goes); the level's terrain is authored with the house
  in place.
- **Panel state** (superseded 2026-12-05 by 9.7): the state is a string,
  `intact`, `broken` or `boarded` (HubState's words, and Net's
  `EstatePanelState`, `net.state` key `"panel/<id>"`), kept by the
  committer, not by House. `panel_set(id, broken: bool)` stays as the
  request a caller makes (break / mend); `panel_board(id)` asks for boards.
  No "was broken" flag: a boarded window is its own state.
- **Tool locks, Capture's proposal (Docs/EstateCapture.md 4): agreed.**
  A tool lock is a panel of kind `tool_lock` with one extra field, `tool`
  (torch, freeze, tether, plasma). When the beam finishes working it, the
  lock calls `panel_set(id, true)` instead of opening itself. House makes
  one `ToolLock` per lock panel (Capture's way 1: it already has the
  fields): `panel_id`, `tool`, aim point = the panel's centre,
  `open_sink = panel_set`. House calls `set_open(true)` on it when the
  committed state `broken` is shown (`show_state`), so every machine (and
  a late joiner) shows it open. Work progress stays each machine's; only the opening is
  a command.

### 9.5 Built: step 1, the shell (2026-12-04)

`EstateShell` (`scripts/estate/house/estate_shell.gd`): `build_from(recipe)`
cuts the build's frame 0 into tiles of 24 studs x 24 plates (8.4 x 3.4 m).
Each tile is its own chunk, baked closed, then:

- a flat mesh (`build_chunk_mesh`, the culled slots dropped by `MeshMerge`,
  then only the vertices a triangle uses: 4x fewer vertices on a tiled floor);
- studs: every uncovered stud in a MultiMesh of `stud_plain` with the city's
  grid stud material (collapsed past the near stud distance), the open ones
  in a MultiMesh of cards; no shadows;
- one static body of merged boxes (`add_chunk_shapes`, `Layers.WORLD`);
- the chunk kept, its bake dropped (for the near tier and the grid light).

Panel marks (5.1) take their bricks out of the shell; `panels[id].recipe`
holds them. Sideways frames are not shell yet (warned).

`estate_house_shell_probe` 10/0, on a 40 x 40 floor of 2x4s (four tiles)
under 2x2 tiles with 4 holes, then a wall with a window panel:

| | tris | verts | studs | shapes |
|---|---|---|---|---|
| bare floor, 200 bricks | 1,040 | 2,080 | 1,600 | 4 |
| tiled, 4 holes (596 bricks) | 1,792 | 3,584 | **16** (the holes' only) | 19 |
| + wall and window panel | 1,920 | 3,840 | 104 | 24 for 614 bricks |

Closed tiles cost 1,792 against one chunk's 1,512 (+18% here, from the
faces at tile edges; less on a real house, whose tiles are mostly inside
walls and floors). Still drawn but never seen: the ground floor's
underside where it lies on the terrain. A later cut, when the level puts
the house on its ground.

Next: step 2, the near tier (bevelled boxes per tile, in a radius and in
view).

### 9.6 Built: step 2, the near tier (2026-12-04)

`EstateShellNear` (`scripts/estate/house/estate_shell_near.gd`): every 4
frames, tiles within `BrickNear.radius` (6 m) and in view, or within 2.5 m
either way, swap whole to bevelled boxes (`BrickNear.bevel_box_mesh`, from
`get_instance_buffers`) plus their non-box parts' own faces; nearest first
under `BrickNear.max_tris` (the menu's Near Detail Cap); 1 m hysteresis.
A brick gets a box only if a face its bake draws is turned to the eye
(`EstateShell` keeps a six-bit face mask a brick; refreshed every 0.5 m the
eye moves): from above a tiled floor its bricks get none (96 of 224 in the
probe's tile), from the room below they come back as ceiling (186 of 224).

`estate_house_near_probe` 13/0, `estate_house_shell_probe` 10/0, boundary 5/0.
Not yet seen in a window (the look at 1 m beside a panel; heat rules), not
timed (editor). Answer on merging faces across bricks: not now (9.3 note:
~6 tris a brick flat, near is boxes anyway); if timing asks, each tile's
coarse mesh past ~25 m by `visibility_range`.

Next: step 3, panel marks in the workshop and `EstatePanels.panel_set`.

### 9.7 Built: step 3, panels (2026-12-05)

`EstatePanels` (`scripts/estate/house/estate_panels.gd`), a child of the
shell. **It keeps no state**: as Docs/EstateHub.md 8 asks, the state is the
committer's (HubState in the hub, EstateNet's state in a mission), in
HubState's words: `intact`, `broken`, `boarded`. This replaces 9.4's bool
state and its "was" flag. Two sides:

- **Requests**, any machine: `panel_set(id, broken: bool)` (the host-run
  function of Estate.md 9; Capture's ToolLock calls `panel_set(id, true)`),
  `panel_board(id)`, `panel_hit(id, amount, element)`. With `commit` set,
  a request calls `commit.call("panel_set", [id, state])` and the host
  decides. Unset (solo, probes), the look changes at once if legal (the
  same rules as `HubState.legal`).
- **The look**, every machine: `show_state(id, state)`, called by the
  committed op. Intact: the panel's own bricks laid as a `DefenseBricks`
  chunk at their cells. Broken: its bricks thrown out of the wall as
  pieces (up to 24; each machine's own). Boarded: plate planks across the
  opening, a row every three plates (`board_recipe`).
- `panel_hit`: health is 12 a brick. A weak wall takes only kinetic
  damage, rot only plasma (`energy`), a window anything; a tool lock
  ignores hits.
- **Tool locks**: one `ToolLock` per `tool_lock` panel, in the panel's box,
  `open_sink` = `panel_set(id, true)`. `show_state(id, "broken")` calls its
  `set_open(true)`. `lock.placeholder = false` (Capture's switch, added
  2026-12-05 in 8e15865a, which also changed this file): the lock builds
  no box or body of its own; the panel's bricks are its look and collision.
- `centre(id)` (aim point, the hub's "where") and `outward(id)`.

`estate_house_panels_probe` 19/0: window broken by hits (pieces fly),
boarded, broken again; weak wall ignores plasma, can't be boarded, breaks
to kinetic, mended to its bricks; illegal requests do nothing; with a
committer only the request goes out; the tool lock opens only to its tool,
through `panel_set`.

Not yet: panels are not held by their rim (a hit does not chip single
bricks yet: it lowers the health, then the whole panel goes); the panel
mark in the workshop (next); the grid light flooding again when a panel
opens.

### 9.8 Built: step 4, the builder; panel marks moved (2026-12-05)

**Panel marks moved** out of the rooms tool's marks into
`recipe.meta["estate"]["panels"]`: the rooms tool already has a mark kind
`panel` (a station's solar wing), and other code (room modules, the grower)
reads every mark there as a connector, stair link or facade spot. A mark is
`{id, panel (kind), lo, hi (cells, inclusive), starts, tool}`; saved with
the build (recipe meta). `EstateShell.panel_marks`, `set_panel_mark`,
`remove_panel_mark`. This replaces 5.1's place.

`scenes/estate/estate_builder.tscn` (`EstateBuilder`,
`scripts/estate/house/estate_builder.gd`): owns a `BrickBench` with every
workshop tool, through its hooks:

- **Y**: the panel tool. LMB on a wall brick = one corner, LMB again = the
  opposite corner. The box grows through the wall's thickness (`panel_box`)
  and becomes a panel of the chosen kind (ids `window_1`, ...). RMB on a
  panel removes it. Drawn as wire boxes by kind, with their ids.
- **Shift+Y**: the next kind; on a tool lock, the next tool each press.
- **F2**: the bake preview, the build as `EstateShell` draws it, beside the
  build, with its counts printed and on the HUD.
- **Save** (the bench's own save-as, hooked): `content/estate/builds/house/`
  (in an exported game, which cannot write res://, the player's library).
- Boundary: `BrickBench` allowed (Estate.md 2.1).

`estate_house_builder_probe` 11/0 (the box through the wall both ways,
ids, panel_at, save and load, the preview leaving the panel out). **Not
yet opened in a window**: the machine was held back (100 C) by other runs.
A first look at the keys and clicks is owed.

Not yet: the furniture catalogue filtered to estate tags; the layout file
of wings (6.2).

Next: step 5, the estate scene (terrain grounds + the house + per-room
content streaming), then the timing pass.

### 9.9 Built: step 5a, the level (2026-12-05)

The user: the terrain is **hand-built** with the heightfield test's terrain
editor (Terrain.md 20), not generated.

`scenes/estate/estate_level.tscn` (`EstateLevel`,
`scripts/estate/house/estate_level.gd`):

- **Grounds**: the heightfield scene (`scenes/heightfield_test.tscn`,
  loaded by path) on the layout's world, `content/estate/worlds/<world>.json`.
  Its terrain, water, trees, camera and **terrain editor** come with it, so
  the terrain is shaped with the house standing in it: the editor's tools
  (1 pad, 2 paint, 4-7 raise / lower / flatten / smooth, 8 paint brush,
  9 brick brush; Ctrl+S saves the world into the estate pack). Without the
  house: `godot --path . scenes/heightfield_test.tscn -- --world=estate_grounds`.
  For this the heightfield scene got `@export var world_name` (the level to
  open when no `--world=` is given; empty = "heightfield", as before): a
  5-line change in the Terrain area.
- **Starter world** `content/estate/worlds/estate_grounds.json`: the
  heightfield seed with one pad (radius 40 studs, 18.9 m) under the house,
  no sites. Everything else is the user's to shape.
- **House**: a layout, `content/estate/layouts/manor.json`
  (`{"world", "spawn" [x, y, z] m above the ground, "wings": [{"build":
  "house/<name>", "at": [stud x, stud z], "turn"}]}`). Each wing is an
  `EstateShell` + `EstateShellNear` + `EstatePanels` (one `DefenseBricks` for
  the level), standing on the ground under its middle (`surface_plate`):
  re-shape the pad and the wing follows on the next load.
- **Stand-in wing** `content/estate/builds/house/test_wing.json`, written by
  `tools/make/estate_test_wing.gd`: one room 24 x 16 studs, tiled floor with
  4 tiles missing, 1-stud walls in running bond, a doorway, two glass window
  panels, a weak wall, a torch lock. 307 shell bricks, 2 tiles, 1,464
  triangles, 4 panels (20 bricks). To be replaced by the user's house.
- Boundary: `BrickTerrain` allowed; `tools/make/estate_*` counts as estate's
  own (the probe).

`estate_house_level_probe` 6/0 (the estate's world opened, the wing laid on
the ground, panels intact, the tool lock, the floor colliding at the tiles'
top). The heightfield test still opens its own world.

**Not yet**: per-room content streaming (5b: rooms from the spaces tool,
furniture and lamps by room); a windowed look; the timing pass.

### 9.10 Built: play mode for the hub (2026-12-05)

Docs/EstateHub.md 8 item 1: the level as an editing scene brought a free
camera that took the mouse, the terrain editor on the number keys and
terrain that followed that camera. Now:

- `EstateLevel.play` (set before it enters the tree; `-- --play` too): the
  grounds open in **play mode**: no terrain editor, no dev keys or readout,
  the free camera built but off (never current, never takes the mouse). The
  level does not move any camera.
- `EstateLevel.set_view(camera)`: the player's camera. Terrain streaming,
  the far tier, water and trees follow it. The house's near tier follows
  the viewport's camera anyway. `EstateLevel.spawn_point()`: the layout's
  spawn, above the ground there.
- The Terrain-area half: `heightfield_scene.gd` got `play_mode`, `view`,
  `set_view`, `_focus()` (view if set, else the free camera). Edit mode is
  as it was.
- `estate_house_level_probe` 10/0 (adds: no editor, free camera off, the
  terrain streaming round the view handed over, spawn above the ground).

Hosting it (the hub): instance `scenes/estate/estate_level.tscn`, set
`play = true`, add it, spawn the player at `spawn_point()`, then
`set_view(player_camera)`. Alone with `-- --play` nothing is current
(no player): the screen stays dark.

Next for the hub (EstateHub.md 8): the hub's own build (foyer, a wing
door, a relic; panels by id with kind, position and room); **lamps by fuse
circuit** (a group name on each lamp in the build, switched through the
lighting rig); **the bars on a wing door** as a panel opened by `wing_set`.

### 9.11 Built: what the hub asked for, items 1-3 (2026-12-05)

EstateHub.md 8 items 1-3, after play mode (9.10). Also: `set_view` takes
any Node3D (the player's pawn, as the hub asked, or a camera); the trees
then draw round the viewport's camera.

- **The hub's build** `content/estate/builds/house/hub.json` and layout
  `content/estate/layouts/hub.json` (`estate_level.tscn -- --layout=hub`),
  written by `tools/make/estate_hub_build.gd` (a stand-in until the real
  hub is built in the builder). 735 bricks; 700 in the shell, 4 tiles,
  3,326 triangles. A foyer (tiled, 4 tiles missing) and the east wing
  north of it, behind a 2-stud wall:
  - panels with the ids of `content/estate/data/estate_hub.json`:
    `foyer_w1`, `foyer_w2`, `east_w1` (glass windows), `east_door_rot` (rot,
    starts `broken`: the door clear), and **`east_door_bars`** (new; for
    the hub's layout file);
  - every panel carries its room (`"room": "foyer" | "east"`;
    `EstatePanels.room(id)`);
  - lamps `foyer_l1`, `foyer_l2` (circuit `foyer`), `east_l1`, `east_l2`
    (circuit `east`);
  - points: `relic_brickwell` (the pedestal's top), `fuse_foyer`,
    `fuse_east`, `spawn` (outside the front door).
- **Bars**: panel kind `bars` (`EstatePanels.KINDS`). No hit opens them,
  whatever the element; a request does (`panel_set(id, true)`, which the
  hub makes when `wing_set` lights the wing). Broken, the bars come off as
  pieces.
- **Lamps by circuit**: `EstateLamps` (`scripts/estate/house/estate_lamps.gd`),
  one per wing. Lamp marks are kept in `recipe.meta["estate"]["lamps"]`:
  `{id, circuit, at (cell), colour, range, energy}`. Each lamp is a glowing
  shade plus an unshadowed `OmniLight3D`, distance-faded at 28 m.
  `set_circuit(circuit, on)` is the look on every machine; the fuse state
  stays the hub's. `EstateLevel.set_circuit` switches every wing;
  `EstateLevel.panels_with(id)` and `point(id)` find panels and points
  across wings.
- `estate_house_hub_probe` 21/0.

For the hub: add `{"id": "east_door_bars", "kind": "bars", "wing": "east"}`
to its layout; on `wing_set east lit` ask `panel_set("east_door_bars", true)`
and `set_circuit("east", true)`; on `fuse_set`, `set_circuit(fuse, state ==
"ok")`. Points for the relic, the fuse boxes and the spawn: `level.point(id)`.

Not yet: a lamp tool in the builder (lamps and points are written by the
generators only); shadowed near lamps through the lighting rig; a ceiling.

### 9.12 Measured: the hub level, first timing (2026-12-06)

`estate_level.tscn -- --layout=hub --estate-bench` (`EstateBench`,
`scripts/estate/house/estate_bench.gd`; `--bench` is the heightfield
scene's own terrain bench). Windowed 1280x720, vsync off, editor closed,
started at 63 C; peak 96 C, not held back. **Other chats' headless gates
ran during it (capture, mission): read as approximate.** The hub build
before ceilings (700 shell bricks, 3,326 triangles).

| view | near | frame mean / worst ms | GPU ms | draws | tris |
|---|---|---|---|---|---|
| outside | on | 7.47 / 14.07 | 6.82 | 571 | 1.63 M |
| foyer | on | 7.31 / 12.02 | 6.35 | 553 | 1.71 M |
| window at 1 m | on | 6.03 / 8.62 | 5.13 | 370 | 1.11 M |
| wing door | on | 7.40 / 11.99 | 6.44 | 545 | 1.70 M |
| east wing | on | 6.68 / 8.93 | 5.71 | 529 | 1.60 M |
| fuse box | on | 7.31 / 9.32 | 6.31 | 534 | 1.61 M |
| outside | off | 8.03 / 9.33 | 7.02 | 586 | 1.66 M |
| foyer | off | 7.35 / 8.88 | 6.38 | 568 | 1.66 M |

(near off: `BrickNear.max_tris` 0; the nearest tile is still let in, so
"off" means one tile instead of up to four.)

What it says:

- The level costs 6-7.5 ms a frame, 5-7 ms GPU at 720p, flat out: ~9 ms
  of the 16.6 ms budget is left for a fight.
- **The house is noise in it**: 3,326 of 1.6 M triangles. The cost is the
  terrain: the heightfield scene's own bench, the same run, says 568k
  triangles, 237 draw calls and 4.3 ms for the terrain, its far tier going
  out to 560 m (615k triangles).
- **The near tier costs nothing that shows** (on vs off within 0.1 ms
  GPU).
- The worst frames (12-14 ms) are the first views, while tiles settle.

The cheapest win is the grounds: an estate is a fenced level, so its far
tier need not reach 560 m (the heightfield scene's `FAR_TILES`, a
play-mode setting to add) and its draw calls (530-570) are the terrain's.
To be re-measured on a quiet machine, and with a fight (the mission's stand
in the house).

### 9.13 Built: ceilings, lamps and points in the builder, rooms streamed (2026-12-06)

- **Ceilings**: both stand-in builds get a plate ceiling over the walls
  (`_ceiling` in the generators). Test wing 435 bricks, hub 879.
- **Builder**: **F3** lamp tool (LMB puts a lamp in the empty cell in
  front of the face clicked; Shift+F3 cycles its circuit through the ones
  in the build, then a new one; RMB takes the nearest away), **F4** point
  tool (spawn, relic, fuse, loot; Shift+F4 the kind). Drawn as yellow /
  violet boxes with their ids. `estate_house_builder_probe` 18/0.
- **Rooms streamed** (`EstateRooms`, `scripts/estate/house/estate_rooms.gd`,
  one per wing): rooms are boxes in the build (`meta.estate.rooms`:
  `{id, lo, hi}`), furniture is `meta.estate.furniture`
  (`{id, kind: HauntFurniture id, at, turn}`), each in the room holding it,
  and so are the lamps. The city's rule (RoomStreaming): the room the eye
  is in, up to 6 within 20 m, 2 more in view, 3 s linger; every 250 ms
  from the viewport's camera. Up: its furniture laid as breakable builds in
  the level's `DefenseBricks`, its lamps lit (if their circuit is on: a lamp
  shows when circuit on AND room up). Down: furniture released, lamps out.
  The stand-ins: hub foyer 4 pieces, east wing 4; test wing 4, one lamp.
  `estate_house_rooms_probe` 13/0.
- **Builder, F7 / F8**: the furniture tool (LMB a HauntFurniture piece in
  front of the face clicked; Shift+F7 the kind, Ctrl+F7 the next piece's
  turn; RMB the nearest away) and the room tool (two floor corners -> a
  room a storey tall, 21 plates; RMB in a room removes it). One tool on at
  a time. `estate_house_builder_probe` 23/0.
- **`far_tiles`** in a layout: how far the coarse ground reaches (tiles);
  absent, the heightfield scene's 50 (560 m). Not set in any layout yet:
  to be chosen after a look and a timing with it short (9.12).
- Not yet: furniture that was hit is released with its room like any other
  (its state is the mission's when it has one); rooms from the spaces tool
  instead of hand boxes.

### 9.14 Seen in a window: two fixes (2026-12-06)

The bench's pictures (`user://dev/estate_<view>.png`) showed:

- **Bricks dropped up close** beside the hub's wing door: the near tier's
  face masks took a face's direction from its triangle winding, which gave
  the wrong side. A brick whose only open face was its front got no box,
  and the wall looked stepped. The masks now come from the baked normals.
  The near probe's "from below" check had been written to the wrong masks:
  now every floor brick's underside is drawn from below (72 in tile 0), and
  none of the tiles'.
- **Glass drawn opaque**: the window panels' PETG bricks were solid.
  `BrickMaterials.add_glass` now gives the shell's and the panels'
  material the see-through pass. Seen through the foyer window: glass
  with its seams, the grounds beyond.

A second timing run was spoiled: another chat's terrain stream benches and
the game started during it (frames 10-16 ms). The clean run (06:20,
nothing else running, peak 83 C, not held back) stands: frame 5.7-7.3 ms,
GPU 4.7-6.5 ms at 720p, the house ~4k of 1.6 M triangles, the near tier
free. A `--far=12` comparison (an estate-sized horizon) is still to take
on a quiet machine.

### 9.15 The far ground cut to an estate's size (2026-12-06)

`--estate-bench --far=12`: the coarse ground ends at 12 tiles (~135 m)
instead of 50 (560 m). Another chat's terrain stream bench ran during it,
so frame and GPU times are not usable. Counts are:

| | default (50 tiles) | 12 tiles |
|---|---|---|
| triangles a view | 1.6-1.8 M | 0.9-1.1 M (-35%) |
| draw calls a view | 580-640 | 360-410 (-35%) |

Look (`user://dev/estate_outside_far50.png` against `estate_outside.png`):
the world ends at 135 m in every direction; at the horizon the edge shows
as sea, and the far trees and hills are gone. A fenced estate (a hedge, a
wall, a wood) would hide it. Whether to cap it is the user's call: once
decided, `"far_tiles": 12` in `layouts/hub.json` and `manor.json` does it.
Its GPU saving is to be timed on a quiet machine.

### 9.16 Built: the far ground capped, furniture state, rooms from the rooms tool (2026-12-06)

- **Far ground capped** (user: yes): `"far_tiles": 12` in `layouts/hub.json`
  (its generator) and `layouts/manor.json`: the coarse ground ends at ~135 m.
  `estate_house_level_probe` checks the layout's value reaches the grounds.
- **Furniture state**, as panels (EstatePanels) have it: `intact` /
  `broken`, kept by the committer (`furniture/<id>`), not by House. A laid
  piece that loses bricks asks `furniture_set(id, "broken")` (through
  `commit` when set, else at once); `EstateRooms.show_furniture(id, state)`
  is the look on every machine: a broken piece is never laid again when its
  room streams back in (its wreck lies as rubble); `intact` lays it again if
  its room is up. `EstateLevel.set_commit(c)` hands one committer to every
  wing's panels and furniture; `furniture_with(id)` finds a piece's rooms.
  `estate_house_rooms_probe` 18/0.
- **Rooms from the rooms tool (O)**: a space it found
  (`meta.structure.spaces`: columns, floor_y, ceil_y) is a room too, named
  `<kind>_<id>`, its exact floor: a piece is in it when it stands on one of
  its columns, else, as a fallback, in its box (the finder leaves a missing
  tile's lower floor out of the columns, and a piece may stand there). F8
  boxes still work beside them. `estate_house_spaces_probe` 6/0 (the test
  wing's room found by the real finder: its 4 pieces and lamp in it, a piece
  outside the walls in none). Boundary: `StructureSpaces` allowed.

### 9.17 Measured: capped ground, and a fight (2026-12-06)

`--estate-bench` now ends with a **fight**: the mission's holdout
(`HauntStand`) started in the hub's foyer, the Seal at the relic, ghosts on
three lanes (the mission's ids: hall = the wing door, garden_w = the west
window, garden_e = the front door), its 15 s build, then 20 s measured
while window panels and furniture are hit every 0.7 s.

Run at 11:07, editor closed, nothing else running, start under 78 C, peak
85 C, not held back. The hub level with the far ground capped (12 tiles):

| view | near | frame mean / worst ms | GPU ms | draws | tris |
|---|---|---|---|---|---|
| outside | on | 5.03 / 12.05 | 4.43 | 422 | 0.89 M |
| foyer | on | 5.31 / 13.10 | 4.67 | 406 | 1.12 M |
| window at 1 m | on | 4.09 / 5.37 | 3.39 | 211 | 0.63 M |
| wing door | on | 5.23 / 6.17 | 4.38 | 381 | 1.09 M |
| east wing | on | 4.76 / 6.96 | 4.00 | 358 | 0.94 M |
| fuse box | on | 5.50 / 8.20 | 4.62 | 364 | 0.93 M |
| **fight** | on | **5.29 / 8.76** | **4.49** | 448 | 1.15 M (13 ghosts at most, 6 pieces) |

- **The cap pays**: frame 4.1-5.5 ms against 5.7-7.3 ms at 560 m (the clean
  06:20 run), GPU 3.4-4.7 against 4.7-6.5: ~1.5 ms.
- **The fight fits**: 5.3 ms mean, 8.8 ms worst against the 16.6 ms budget.
  This fight is a light one (13 ghosts, 6 pieces); the mission's defense
  with its boss is the heavy case, to be timed in the mission's scene.
- In that run the fight's camera stood just outside the foyer's south wall.
  Moved inside and run again at 11:23 (peak 84 C, not held back; another
  chat's headless probes overlapped, so approximate): **fight 4.85 ms mean,
  8.38 ms worst, GPU 4.10 ms**, 381 draws, 0.95 M triangles, 13 ghosts, 6
  pieces. The picture (`user://dev/estate_fight.png`): a chair, the blue
  possessed bricks crossing the foyer, a lamp, the bars in the wing door,
  the west window already broken by the hits.

### 9.18 Your house in the level: how to (2026-12-06)

The stand-ins (`house/test_wing`, `house/hub`) hold the places until the
real house is built. To replace them:

1. `godot --path . res://scenes/estate/estate_builder.tscn` (the workshop's
   bench with the estate's tools; every estate key is listed in the panel
   at the top right, F11 hides it). Build a wing. A storey is 7 courses (21
   plates). Floors: bricks with tiles on top, leave tiles out where the studs
   should show. A plate ceiling over each storey.
2. Mark what the house needs:
   - **Y**: panels (two corners on a wall). Shift+Y picks the kind: window
     (make its bricks glass: PETG), weak wall, rebuild gap, rot, tool lock
     (Shift+Y again for its tool), bars.
   - **O** (the workshop's rooms tool): click each room's floor; or **F8**
     to draw a room box. Rooms are what furniture and lamps stream by.
   - **F7**: furniture (Shift+F7 kind, Ctrl+F7 turn). **F3**: lamps (Shift+F3
     circuit: a circuit is what a fuse switches). **F4**: points (spawn,
     relic, fuse; the hub looks them up by id).
   - **F2**: the bake preview beside the build, with its counts.
3. Name the build and press **F12**: it is saved to
   `content/estate/builds/house/<name>.json` and becomes wing 0 of
   `layouts/manor.json`, where the stand-in stood. Shift+F12 adds another wing
   beside the last. (`layout_name` on the builder for another layout, e.g.
   "hub": the hub's ids then have to match its layout file, EstateHub.md.)
4. `godot --path . res://scenes/estate/estate_level.tscn` (or `-- --layout=hub`):
   the house on its grounds; shape the terrain round it with the editor's
   tools (Ctrl+S saves the world). A wing stands on the ground under its
   middle; move it with `"at"` in the layout.
5. Time it: `-- --estate-bench` (editor closed, nothing else running).

`estate_house_builder_probe` 26/0 (F12 into a scratch layout).

### 9.19 Measured: the heavy fight (2026-12-06)

The bench's second fight: the mission's **defense from its last round**
(`HauntStand.defense_rounds()`, round 4 "THE BOILER": the boss -- a brood
wearing the boiler -- and 18 more on three lanes), in the hub's foyer, the
same camera. Run at 16:22, editor closed, nothing else running, start
72 C, peak 83 C, not held back:

| fight | frame mean / worst ms | GPU ms | draws | tris | |
|---|---|---|---|---|---|
| holdout | 5.48 / 9.90 | 4.73 | 381 | 0.95 M | 13 ghosts, 6 pieces |
| defense, round 4 | 5.49 / **23.29** | 4.64 | 365 | 0.97 M | 13 ghosts at most, the boss up |

- The house with a full fight in it is **~5.5 ms a frame** at 720p: two
  thirds of the 16.6 ms budget left. The house itself is not what costs.
- **One frame over budget (23 ms) in the boss round**: a spawn (the boss's
  or its brood's worn build laid and baked when it comes) is the likely
  cause. That is the mission's (HauntStand / WornBuild), for the Mission
  chat to trace (a spike log round the boss's arrival).
- Picture: `user://dev/estate_fight_defense.png`.

### 9.20 The boss round's slow frames: found and fixed (2026-12-07)

Taken over from the closed Mission chat (9.19's 23 ms frame). Traced with
the bench's spike log (`--estate-bench --fight-only`: every frame over
12 ms with its renderer CPU / GPU time, physics steps, nodes added and
what the stand did):

- Not a spawn (laying the boiler's worn build: 1.8 ms; a barrel 3.2),
  not the boss (it arrives inside the warm-up), not the renderer (its CPU
  0.5-1 ms and GPU ~4.7 ms in the slow frames), not physics, and nothing
  headless (no slow frames there at all).
- Every slow frame created one `MeshInstance3D` and ~6 resources, every
  ~1.1 s; with the ghosts' shots switched off (`--no-shots`) they stayed.
  The cadence was **the Mire special's ring pulse** (`SpecialBehavior._ring`,
  `_pulse = 1.1`): each pulse made a new `TorusMesh` and a new
  `StandardMaterial3D` to fade one ring: 14-24 ms a frame.
- **Fix** (`scripts/ghosts/special_behavior.gd`, the Tower defense area's,
  a small change): one shared torus, one shared material a colour; each
  ring fades by its node's own `transparency`. The ring also sits on the
  ghost's floor (`ghost.global_position.y + 0.08`), not at world height
  0.08, where it was drawn under an upper storey (the estate's floor is at
  ~19 m).
- After, same bench: holdout 4.73 ms mean / 9.75 worst, **boss round 5.20 /
  9.63 (was 21-24)**, no frame over 12 ms in either.
- Checks: td_probe 1032 / 0 failed, defense gate 44/0, haunt gate 20/0,
  estate_mission 44/0, mission gate 48/0, capture 38/0, boundary 5/0.

Other per-effect builders of the same kind are left as they are (no slow
frame traced to them): `GhostBehavior._blast_flash` (an exploder's blast,
a SphereMesh + material), `GhostProjectile._make_plasma` (measured
0.4 ms), `SpecialBehavior._draw_hook`, the decoys. Same cure if one shows.
