# Estate house: a static shell with breakable panels

The House chat's doc (Docs/Estate.md 3 and 9, Docs/HandoffEstate.md 2). Started
2026-12-04, worktree `C:\Users\lbaun\bc-estate-house`, branch `estate-house`.
**State: investigation written, nothing built. Waiting on the user's word
(section 8) before building the shell.**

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
  `content/estate/rooms/`.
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

`tools/probes/estate_house_cost_probe.gd` (headless, prints only). The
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
content/estate/rooms/manor.json:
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
