# Terrain regions -- ground kept in memory, bricks fitted per region

Written 2026-11-24. Plan only: nothing here is built yet.
Scene: `scenes/terrain_test.tscn` (the mine world, Docs/MineWorld.md).
Area: Terrain and water (`brick_terrain.*`, `terrain_bond.h`, `brick_fluid.*`,
`scripts/terrain/`, `scripts/water/`).

## 0. What the user asked for

- The world is a grid of 1x1 brick cells. Generation makes every cell, cuts
  caves, overhangs and cliffs, then **groups cells into real brick shapes**
  (2x2, 1x2, 2x4 ...) in **random sizes and orientations** that follow the
  caves and the terrain, then draws them.
- The cells of a shape are bonded for good; stress is checked only between
  bricks, at their tops and bottoms (where the studs are). Side connections
  (as in workshop.tscn) are a special case, for later.
- Tiles (1/3 of a brick) only on the surface and in caves, never in the bulk.
- Teardown as the model for destruction and stress.
- Two problems this has to help with: **a broken brick takes too long to
  disappear**, and **the terrain uses too much memory and frame time**.
- The water gets the same audit.

Chosen (2026-11-24): bricks fitted **per region, regions offset every
course** (section 3). Storing a brick id per cell as world state is kept as
an idea (section 9).

## 1. Where things stand (what the plan changes)

| | now | after |
|---|---|---|
| ground cells | not kept: every bake, `find_brick` and water read samples the tile again from the noise plus the edit table (`sample_tile`, ~4.5 ms a tile) | kept for the near tiles, compact, edits written in (section 2) |
| brick shapes below the top | `brick::bond_rect`: a fixed 4x4-block lattice, 4x2 / 2x2 / 1x2 / 1x1, parity-offset seams (Docs/TerrainBond.md) | a random fit per region, worked out from the generated cells (section 3) |
| top course | the packer's size ladder, or the bond (`set_bond_top`) | the same region fit, tiles allowed (section 3.5) |
| a broken brick | ~38-57 ms before the hole is drawn (MineWorld.md 21: find on a worker, whole-tile rebake from the noise, swap) | the hole in the shot's own frame, the rebake following (section 4) |
| stress | `TerrainCollapse.survey`: virtual bricks from `bond_rect`, the buildings' solver | the same solver, bricks read from the region cache (section 5) |
| water's view of the ground | `sample_column` reads the noise and the edits again per column (the real-sea square ~12 ms a tile, springs ~10 ms a tile) | a lookup in the same store (section 7) |

What does NOT change: the plate grid (x, z in studs, y in plates, so tiles
live in it), the solver (`solve_structure`, tension only at stud joints), the
pieces (`PlanetPieces`), the brick overlay (Docs/BrickOverlay.md), the far
tier, saving edits as differences from the seed.

## 2. Stage A -- the ground kept in memory (the Teardown / Minecraft part)

MineWorld.md 21 item 1, now unblocked: it was waiting on the brick overlay,
and the overlay is in (the old chamfered bake is off while it is on, so item
3 there, "one task for the flat and chamfered mesh", mostly goes away).

**What is kept.** For every tile the streamer keeps (`keep_radius`, ~240
tiles), the plate cells **as they are now (edits applied)** and **as
generated**, column by column, as runs: `(top plate, material)` pairs from
the bottom of the sampled band up. A generated column is a handful of runs
(air, grass, dirt, stone, a cave, stone, deepslate, ores); the generator is
already column-based, so a column is made in one go.

| form | per tile | ~240 tiles |
|---|---|---|
| `TileSample` as sampled today (`vox` + `open`, 2 bytes a plate, plus margin) | ~250-300 KB, made again per bake, per worker | not kept (transient, but paid on every bake) |
| runs, ~10 a column, 3 bytes a run, twice (now and generated) | ~60 KB | **~15 MB** |

These are estimates; stage A0 measures them. If the runs turn out slow to
read for the mesher, the fallback is 16^3 palettised sections (Docs/Terrain.md
2): more memory, faster random access. Both are much smaller than keeping
samples.

**Who reads it.** `sample_tile` fills a `TileSample` from the store instead
of the noise (a copy, ~0.2 ms instead of ~4.5); `find_brick`, the collapse
survey, sky light, `solid_at` near the player and the water (section 7) read
it directly. Tiles outside the store fall back to the noise, as now.

**Edits** write the store and the edit table together (the table stays: it
is what is saved, and what rebuilds a tile that left the store). One writer
(the main thread), readers by tile version, as the edit table already works
(MineWater.md 11.8).

**A0 -- measure first.** No measurement of the mine world's terrain memory
exists. Before building: a headless `terrain_mem_probe` (tools/probes/) that
prints, for the default preset after a walk: tile meshes (vertex bytes),
collision shapes, studs' MultiMeshes, the overlay's buffer, the deep
sections, the coarse rings, `PackStore` (up to 768 packs, 10-30 KB each,
~8-23 MB), the edit table, the water's sections, plus Godot's static and
video memory. That table decides what to cut first: if the packs or the
meshes dominate, they are cut before anything else in this plan, and the
store must pay for itself out of what it removes (the packs become part of
the region cache, section 3.4).

### 2.1 A0 measured (2026-11-24)

`res://scenes/terrain_test.tscn -- --gate=mem` (windowed: video memory is
only real with a renderer; `tools/probes/terrain_mem_probe.gd`, run by the
gate). Default preset, near radius 4, keep radius 6; spawn, then a 480 m
flight along X at 40 m, 40 cells carved, then 25 m underground. Debug build,
other chats' runs going (LOW RAM samples): bytes are right, ms are not.

| what | at spawn | after the flight | note |
|---|---|---|---|
| **reflection atlas** (video textures) | 0 | **+536 MB** once one probe shows | the first visible ReflectionProbe makes the whole atlas (256 px x 64 slots); process private +830 MB (the Z1 shares RAM). Every probe in the game is ambient-only (`cull_mask = 0`): the atlas holds nothing. The mine world's held-item box (`MineWorld._held_light`) shows one as soon as the eye is dim |
| other video textures | 548 MB | 548 MB | materials' own textures only 50 MB (9 ImageTextures ~5.6 MB); the rest is the renderer's (shadow maps, screen targets, sky) |
| video buffers | 143 MB | 115 MB | |
| water sections (C++) | 24 MB, 272 | **122 MB, 1,359** | ~90 KB a section; **wet sections are never evicted** (`evict_far` keeps written or wet), so a flight over sea grows it without end (1,030 wet) |
| near tiles' kept `_data` (CPU) | 74 MB | 35 MB | the bake's whole Dictionary, mesh arrays included, kept after upload |
| near tiles' meshes (GPU) | 36 MB | 13 MB | 144 -> 217 tiles |
| near tiles' MultiMeshes (studs, tufts) | 8 MB | 12 MB | 103k -> 154k instances |
| far rings' meshes (GPU) | 28 MB | 20 MB | 335 meshes |
| packed tiles (C++ `PackStore`) | 2.3 MB, 144 | 9.9 MB, 704 | 30 B a piece, ~14 KB a pack |
| trees | 2.1 + 0.7 MB | 2.1 + 0.3 MB | |
| collision boxes | 4,941 | 5,708 | ~2 MB at an estimated 400 B a box |
| brick overlay | 0.04 MB | 0.04 MB | |
| edit table | 0.025 MB | 0.025 MB | 120 edits |
| Godot static | 464 MB | 457 MB | |
| process private | 2.2 GB | 2.4 GB (3.0 GB with the atlas) | |

Stage A's store, counted from the real cells (every resident tile and deep
section sampled as a bake samples it, its columns' material runs counted,
3 B a run twice plus 2 B a column):

| | runs a column | store each | all resident | a sample today (transient) |
|---|---|---|---|---|
| surface band (141 plates) | 6.2 | 39 KB | 8.7 MB, 217 tiles | 378 KB, 4.6 ms |
| deep section (93 plates) | 2.5 | 17 KB | 4.3 MB, 247 sections | 253 KB, 3.2 ms |

So the store is ~13 MB, smaller than the section estimate (15 MB), and less
than the packs (10 MB, which it replaces) plus the tiles' kept `_data`
(35-74 MB, whose mesh arrays it makes unneeded).

What this says to do first: the reflection atlas (one setting, ~530 MB of
video and ~800 MB of RAM, not terrain: the lighting rig's) and the water's
wet sections (W3, moved up: unbounded) are bigger than everything the
terrain keeps put together.

**Done 2026-11-24 (the reflection atlas):** project.godot
`rendering/reflections/reflection_atlas/reflection_size = 32` (count left at
64: a box per near bricked building, per near ship/station module, the held
box -- 4 in --gate=light). `--gate=mem`'s line: one visible probe +16.9 MB
(was +536). Pictures and numbers the same at 32 as at 256: planet
--gate=light (room inside 0.550 both, pictures differ only in the HUD's fps),
--gate=hull (cabin; the still views differ only in HUD text), mine
--gate=deep (cave with the held gun, picture mean 0.044 / 0.046, the lava's
flow differing).

**Done 2026-11-24 (the rest of the video textures):** the ~550 MB left was
NOT the renderer's buffers. Taken apart (terrain_mem_probe's "renderer"
steps, tools/probes/vram_baseline_probe.gd):
- an empty Godot window on this GPU already holds 186 MB of textures, a bare
  3D view (camera, sky, shadowed sun) 264 MB; of that only the directional
  shadow atlas shrinks (2048 at the default Shadow Quality: 16 MB). The
  positional atlas, glow, sky radiance (1.7 MB), screen targets (13.6 MB at
  render scale 0.75 -> 0.25) are small. The compressed PBR texture arrays
  (~170 MB BPTC) are not in this counter at all.
- **ItemIcons kept its 1792x2408 SubViewport alive, 3D, MSAA 4x**: ~300 MB of
  multisampled buffers for a ~17 MB picture. Now copied once into an
  ImageTexture at load (a read-back at load, allowed) and the viewport freed.
  --gate=mem: video textures at spawn 597.9 -> 299.4 MB, video total 830 ->
  492 MB. The icon sheet is pixel-identical (--gate=inventory saves it to
  user://dev/mine_item_icons.png; INV-GATE PASS).
- Left: ~264 MB the engine holds for any 3D window, ~35 MB of game textures
  the counter sees (impostors 50 MB, grid light 16 MB counted elsewhere).

**Done 2026-11-28 (the tiles' kept bake):** measured again, the near tiles
held 90-107 MB of their bake on the CPU (more than A0's 35-74: the overlay's
bricks and the behind faces came since), most of it the surface's mesh arrays,
already on the GPU and never read again. `TerrainTile.build` now drops `mesh`
and `overlay_bricks` (kept once, as `overlay`), `add_instances` drops `bricks`.
--gate=mem: 107 -> 21 MB after the flight, 90 -> 19 MB underground; Godot
static 609 -> 508 MB. Left per tile: studs (both sets, for the ring switch),
collider boxes (the next bake adopts unchanged regions), scatter. The probe
prints it by key ("tiles' kept bake").
Water since W3: 88 MB / 987 sections after the second leg (W3: 51 MB / 566);
the growth is `BrickFluid.set_keep_inland` (inland water kept out to the far
detail's reach to be drawn far), bounded by that reach, ~90 KB a section.

**Leaks and the RAM floor (2026-11-29).** `--gate=mem -- --mem-legs=6`
flies ~2.9 km out and back. Before: the trees' ImpostorLod kept every 512 m
square (+24 nodes a leg) -- now freed when empty (`free_empty`); water's
spare meshes kept the peak count (87 -> 397 nodes) -- now capped at 64
(`MineWater.SPARE_MAX`); the streamer's per-tile counters go with the tile.
Water sections, packs, tiles and the far tier level off. Where the ~3 GB of
private memory goes: an empty game window is 1.14 GB (headless 0.2 GB: the
window, Vulkan and the driver ~0.95 GB); the plain terrain 2.26 GB (Godot
+223 MB, video +333 MB, ~560 MB the driver's own, growing with what is
drawn); the full world ~2.9 GB. The ground's C++ keeps ~27 MB and does not
grow (`terrain_ram_probe`). Note the editor binary and the debug extension
are what the tests run; a release export is smaller.

### 2.2 Water re-measured, and the metrics panel (2026-11-29)

**Water, on main 8100bb27** (after the spare-mesh cap and the sea's return to
12/24 m pieces). `--gate=mem`: C++ water 24 MB / 273 sections at spawn, 57 MB
/ 637 after the flight, 87 MB / 974 after the second leg. `--mem-legs=6`:
25 -> 56 -> 97 -> 48 -> 56 -> 37 -> 46 MB out, 50 MB back at start (275 to
1,079 sections). **The same as before** (25-95 MB, 276-1,077): the changes
since were to the drawing (spare meshes, the sea's pieces), not to the
sections, which are still ~90 KB each and kept inland to the far detail's
reach (`BrickFluid.set_keep_inland`). The water's nodes: 87 at spawn, 312
back at start (the spare cap holds; the rest are drawn pieces). What the
water costs beyond its C++ store, from the teardown below: Godot static
~9.5 MB, video ~12 MB. Freeing the water gave back ~200-250 MB of private
bytes, more than its 50-90 MB store: its meshes' driver memory with it.
So far water (step D) is ~50-90 MB of a ~3 GB process: worth a lighter far
form only if the far-lake reach grows; the water chat's call.

**Step D done, 2026-12-03 (no water chat active; the user asked).** Inland
water past the let-go ring (1.5 x the sim radius + a tile, ~146 m) kept
its sections out to the drop LOD's corner (~265 m at LOD 2, ~520 m at
LOD 3) only so its far mesh could be built. Now the far mesh is kept
(`g_far_kept` in brick_fluid.cpp, a few hundred bytes a tile) and the sections
go like any far section (a written one parked, W3); a tile meshed near again
forgets its kept mesh, one past the inland reach drops it. `fluid_probe` 13b:
a pond 140 m off lets its sections go, 1 far mesh kept (560 bytes), the far
mesh asked for again the same (8 vertices), the pond reads the same (fails on
the old DLL: sections kept). The water gate's LOD and unload lines unchanged.
**What it saves on the --gate=mem flight: nothing** -- that flight crosses
no inland water in that band (0 far meshes kept, both DLLs ~100-110 MB,
1,117 / 1,226 sections, run-to-run noise). The water memory measured there is
all inside the let-go ring, not far water: the claim above that the growth
was `set_keep_inland` does not hold at the default LOD 2. Step D caps the
case it was written for (lakes and player water far off, LOD 3 most), not
the flight's number; the lever for that number is `EVICT_PAST` (1.5), which
trades memory for re-sampling when walking back (the user: streaming first).

GPU (`--gate=gpu -- --gpu-user-settings --gpu-size=1920x1080
--gpu-rows=water,sea`, the player's settings at 1920x1080 x1.0, editor
closed, alone on the machine, 60 C start, not held back; GPU ms against a
baseline of 8.98 on foot, 5.94 25 m up):

| hidden | on foot | 25 m up |
|---|---|---|
| all water | -2.01 | -1.59 |
| the sea | -1.36 | -1.21 |
| its 1x1 tier (to 12 m) | -0.39 | -0.45 |
| its 2x2 tier (to 24 m) | -0.49 | -0.33 |
| its sheet | 0.00 | +0.01 |
| (sea opaque) | -0.28 | +0.01 |

The sea's 2.5 measurement was -1.08 / -1.17 at 1280x720 x0.75: at ~3.6x the
pixels it costs ~1.2x, so it is the pieces' geometry, not their pixels;
the rest of the water (rivers, lakes) is ~0.4-0.65 ms more.

**The panel: F4 in the mine world** (`scripts/render/metrics_panel.gd`,
`MetricsPanel`; the readout's key line says so). Hidden it costs three
`Time.get_ticks_usec` marks a frame. Shown:

```
frame  16.57 ms  worst  22.75  ( 60 fps)
CPU     3.32 ms  scripts+physics 0.28  idle 2.12  render 0.92
GPU    11.02 ms  draw+swap wait 14.00  after 0.18
RAM   private 2798 MB  static 454  video 584 (tex 341, buf 107)
sys   free 2941 MB / 15.2 GB  committed 18.5 GB  driver gap 4232 MB
drawn   833k tris    451 draws  3499 objects  962 nodes
tiles 144   deep 0   trees 2257   water drawn 56   water sections 365 (31 MB, 167 wet)
```

- frame: the wall time from one process_frame to the next, mean and worst
  over half a second.
- CPU: the main thread's physics ticks and idle process (by marks, as
  FrameClock) plus the renderer's CPU time
  (`viewport_get_measured_render_time_cpu`); GPU: the viewport's measured GPU
  time. "draw+swap wait" is the clock from frame_pre_draw to frame_post_draw,
  which includes the wait for the swap (vsync).
- RAM: the process's private bytes (Task Manager's commit size), Godot's
  static count, video (textures, buffers). sys: free and physical RAM,
  committed system-wide, and the **driver gap** -- committed minus every
  process's private bytes, heat_log.ps1's `driver_mb` (CLAUDE.md, low memory
  that is not the game).
- The counts are the owner's (`counts`, main thread; `slow_counts`, on the
  worker: the water store takes the water thread's lock there, never in a
  frame).

How it keeps to WhereWorkRuns.md: the Performance monitors and the measured
render times are RenderingServer values the renderer keeps (no GPU
read-back), read twice a second and only while shown. The memory figures are
`ProcessMemory.sample()` (C++, `gdextension/brick/src/process_memory.cpp`:
GetProcessMemoryInfo, GetPerformanceInfo, NtQuerySystemInformation's process
list; ~4 ms with ~300 processes) on a WorkerThreadPool task every 2 s, picked
up when `is_task_completed` says so. Its private bytes match PowerShell's
`PrivateMemorySize64` to the MB (2694 / 2694 in --gate=mem); `private_mb()`
alone is 0.4 us. The panel calls it by name (`ClassDB.class_call_static`): a
folder whose DLL predates it shows "--" instead of failing to parse.
`--gate=mem` shows the panel for 5 s and prints it ("[mem] panel |").

### 2.3 Godot static and video memory, by part (2026-11-29)

`--gate=mem` now ends with a **teardown**: the world stopped, each part freed
in turn, the streamer's share taken apart kind by kind, then every other
child, the item icons and the world node, and last the PBR texture arrays
swapped for a 1x1 array -- what each gave back (static, video, private).
`-- --mem-user-settings` runs it on the player's own video settings (in
memory, never saved). `tools/probes/static_probe.gd` (headless) costs the
scripts: the boot, every class script loaded one by one, or only those the
mine world had loaded (`-- --list=`, the teardown writes the list to
user://dev/mine_loaded_scripts.txt).

Underground after the flights, the player's settings (Shadow Quality Low,
render scale 1.0, MSAA 2x), MB of 10^6 bytes:

| freed | static | video | note |
|---|---|---|---|
| tile MultiMeshes (studs, tufts, pebbles) | **56.6** | 11.5 | the engine's interpolation copies, see below |
| tiles' kept bake | 20.6 | | studs (both sets), boxes, scatter |
| MultiMesh pool (589 pooled) | 13.9 | 2.2 | |
| collider bodies (623 shapes) | 6.1 | | |
| tile nodes, meshes | 5.1 | 58.2 | |
| water | 9.7 | 12.3 | private -200 to -250 |
| item icons (`ItemIcons.texture`) | | **55.1** | 136 items x 32 frames x 56 px = 1792 x 7616 RGBA |
| everything else in the world | ~6 | ~14 | camera, kit, rig, HUD |
| **left with no world** | **407** | 491 | |
| PBR arrays (9 shader globals) | 0 | **179.8** | loaded at boot for every scene |

Of the 407 MB of static with no world at all, the headless count is 134 MB
(boot with the autoloads 101, the mine world's 352 class scripts 23, its
scene 9): scripts are not the problem. The rest (~270 MB) is the renderer's
CPU side once the world has been drawn -- compiled shader variants and
pipelines, the RD's own tables -- (an empty window: 194) and the class
statics; it does not come back when the world goes.

**Done: the MultiMeshes' copies.** Godot 4.6 keeps three CPU arrays per
MultiMesh for physics interpolation (192 B an instance, transform + colour),
allocated at every `instance_count` set, freed only when the MultiMesh's
interpolation goes on then off -- the node's PHYSICS_INTERPOLATION_MODE_OFF
does not stop it. A scratch probe, 1M instances: +192 MB static and +320 MB
private; toggled, 64 MB static (one copy stays) and the GPU buffer read back
intact. `MultiMeshCopies.drop(mm)` (scripts/render/multimesh_copies.gd)
toggles it; `TerrainTile` calls it after each fill. --gate=mem:

| | before | after |
|---|---|---|
| static at spawn | 475 | 460 |
| static after 480 m | 521 | 476 |
| static underground | 526 | 472 |
| tile MultiMeshes / pool (teardown) | 56.6 / 13.9 | 10.7 / 6.3 |
| private underground | 3017 | 2660 (other chats' windowed runs going: noisy) |

The city's and planets' big MultiMeshes (BrickBoxes, BrickNear, impostors)
would save the same 128 B an instance; their areas' call (they are drawn
interpolation OFF too).

**The static left with no world, taken apart (2026-11-30).** Measured three
ways: `tools/probes/shader_mem_probe.gd` (windowed: every game shader drawn
on a box in a shadowed 3D view, one at a time), the teardown run headless
(no renderer: what is left is not the renderer's), and a last teardown step
that empties every loaded class's `static var` containers one by one.
- Shaders: all 38 together +41 MB static (water.gdshader alone 3.9; drawn
  last in the full run it read 38, an order effect) but **+620 MB private**:
  their pipelines live in the driver.
  **Corrected 2026-12-03:** taken again with the pipelines counted
  (`shader_mem_probe` now prints them): all 38 +316 MB private, of which
  **terrain.gdshader alone 191 MB** (first draw 1.6 s) -- that is the PBR
  texture arrays it is the first to read (the ~380 MB the teardown's PBR line
  gives back), not its pipelines. The other 37: ~125 MB for 177 pipelines,
  **~0.7 MB a pipeline**, ~100 ms each shader's first draw. The mine world
  draws 17 distinct shaders (9 code families) and 4 built-in material kinds,
  and has compiled ~200 pipelines by the underground stop (--gate=mem now
  prints the census, `[shaders]`): **~140 MB, not 620.** One waste found and
  fixed: printed.gdshader + `INSTANCE_SKY` was made twice (the sky-lit studs
  and the detail pieces each built their own Shader of the same code), so it
  compiled twice; now one (`TerrainTile.instance_sky_shader()`).
- Headless the world-less static is 279 MB against a windowed 414: the
  window and renderer ~100 (an empty window is ~205 static against a
  headless boot's 101), the shaders ~40.
- **The trees' impostor bakes kept their pictures twice**:
  `ImpostorLod._bakes` keeps every tree mesh's bake for the run, and a bake
  (fresh or from the disk cache) held the CPU `albedo_image` and
  `normal_image` beside the textures made from them, read only by the disk
  save. Now dropped once the textures exist and the disk copy is written
  (`_drop_images`). --gate=mem: static 510 -> 465 MB at spawn, 546 -> 496
  underground, 414 -> 368 with no world. impostor_probe 30 ok.
- What the class statics hold after that: ~14 MB (GunPlaceholderParts 3,
  ImpostorLod's fading shaders 1.6, TerrainCoarse layouts 1.4, ...). No
  orphan nodes.
- **New since 2026-11-29 (main, edit-cells 5a/5b and edge slopes), not
  changed here:** the bake by region's kept regions, `BrickTerrain`'s region
  cache (25 tiles, 325 regions, PackedArrays, so in the static count):
  31 MB at spawn, 43 MB underground -- the "world node" line (it goes with
  `set_mesh_region(0)` at the world's exit). The tiles' kept bake grew 20 ->
  36 MB and their meshes' video 58 -> 102 MB. --gate=mem prints the cache
  ("C++ region cache") and the panel shows it.

- **Looked at, 2026-12-02** (--gate=mem headless, `--mesh-region=16` against
  `0`): the kept bake per tile and the meshes' bytes are the same either way
  (after the flight 91.6 vs 91.7 MB of mesh; underground 34.8 vs 27.2 MB kept
  for 175 vs 144 tiles resident). So the bake by region costs its region
  cache only (31-43 MB, the regions kept for edits round the eye, by design);
  the rest of the growth is more tiles resident and the detail layer's arrays
  (~4 MB). The biggest kept key is the overlay's brick lists, `(overlay)`
  13-16 MB: every resident tile keeps one, the overlay reads those within its
  12 m. Keeping them only for tiles near the eye would need them made again
  when the eye comes close (a C++ call from the packed tile): ~12 MB, not done.
- Left unexplained: ~75 MB of the 368 (window 205, scripts and scene 32,
  shaders 41, statics 14). Next places to look: Jolt's own tables after a
  world's bodies, the RD's grown render lists.
- **Found, 2026-12-02: Jolt's temporary buffer, 64 MB a physics space.** A
  space reserves `jolt_physics_3d/limits/temporary_memory_buffer_size` (64 MB
  here, 984fce02 raised it from 32 with the contact limits for big
  collapses) the first time anything uses it -- a body, an area, a ray --
  and gives it back when its world goes. Measured headless (a scratch
  script, `override.cfg` A/B): a space +64.4 MB at 64, +32.4 at 32, +1.4 at
  1; a `World3D.new()` or an own-world SubViewport +0 until a body enters it,
  then +64.6. So ~64 of the 75 MB is the main world's space: it stays while
  the window does, whatever is freed. A planet scene holds a second one, the
  ghost hulls' (`GhostHulls`, made with the PlanetSystem; every system has
  stations that use it); the mine world's harbour makes one when a boat is
  launched. Left at 64: the user puts steady frames before memory while it
  stays at 2-4 GB, and the buffer is one of the three changes 984fce02
  measured together (physics 159 -> 80 ms a frame in `--big --shot`). If
  memory is ever short, 32 MB a space is the first thing to A/B (a
  collapse's physics ms, a quiet machine): -32 MB a space.

**Video (step C).** Of the ~374 MB of video textures, the PBR arrays are 180
(stone 61, wood 67, metal 34, print bead 8, leaf 3: the .ctexarray sizes),
the icons 55, the directional shadow atlas 16 (Low is 2048; the positional
atlas is made only when used), the screen targets ~14-25, the reflection
atlas 17. The engine's own floor is ~90 MB, not 260: the empty window's
count already held the PBR arrays. The mine world's ground draws only the
wood sets (three of wood's 14 slices) and the leaf; stone and metal are
reached by bricks of those materials (guns, furniture), print bead by the
print look. Suggested, not done (other areas):
- Materials (build mode): load the PBR arrays per scene or per material in
  use instead of as boot-time shader globals, or a lower resolution for
  stone/metal: up to ~100 MB of video (and its RAM: the Z1 shares it) in the
  mine world.
- Inventory: the icon sheet at 16 frames (27 MB saved) or compressed at load
  (~4x), or spin frames rendered only for the hovered item.
Freeing video after load gives back no private bytes (the swap: video -180,
private +0): the driver keeps its heaps. Only never loading them saves RAM.

### 2.4 The icon sheet and the PBR arrays (2026-11-30)

**Done: the item icon sheet in DXT5.** 136 items x 32 spin frames x 56 px
= 1792 x 7616 RGBA, 54.6 MB of video (and of RAM: the Z1 shares it).
`tools/probes/icon_mem_probe.gd` (windowed) builds it as the game does and
compares the compressed forms with it (user://dev/icons_compare.png):

| form | MB | compress | mean / worst error (of 255, opaque pixels) |
|---|---|---|---|
| RGBA (was) | 54.6 | | |
| DXT5 (S3TC) | 13.6 | 1.3 s | 2.6 / 122 |
| BPTC | 13.6 | 7.4 s | 1.4 / 138 |

At 3x zoom the three rows look the same. `ItemIcons.build` now compresses
the read-back to DXT5 on a high-priority worker before the texture is made
(a texture made big and freed after gives no RAM back), polling
`is_task_completed`; slots draw their swatches until then, as before the
render. Icons ready at load: 6.0 s (5.1-5.6 before; 9.2 at normal priority,
the terrain's bake workers ahead of it). --gate=inventory PASS (its wait for
the icons 120 -> 600 frames); its saved sheet is decompressed first.
-41 MB of video.

**Measured, not done: the PBR arrays at half size.** The 9 arrays are
2048 px a slice (leaf 1024), 165 MB of .ctexarray, ~180 MB of video, loaded
at boot as shader globals. The box-mapped sets repeat every 1-2 m and wood
every 2 x 1 m: 1,000-2,000 texels a metre. At 1280 x 720 and 90 deg the
2048 level is only sampled within ~0.2-0.5 m of a surface (anisotropic
filtering stretches that along grazing views); further off the GPU reads the
1024 level and below anyway. `--gate=pbrwood -- --pbr-half` swaps every
array for a half-size BPTC copy made at start (tools/passes/pbr_half.gd,
test only, ~30 s): **video textures 299.5 -> 169.4 MB (-130 MB)**, and the
gate's pictures (`-- --pbr-close` adds two more) the same to the eye: wood
and leaf wall at 3 m mean difference 1.1 of 255 (run-to-run noise is of
that size: the sea and clouds move), the held gun at ~0.5 m 0.38. Not seen:
a face pressed to a wall (the gate's close shots could not stand that near).
Doing it means half-size sources (or a size limit at import) for the
arrays: the materials' (build mode's) call. A middle way: wood stays 2048
(the ground and trees everywhere), stone, metal and print bead halved: ~-78 MB.

**Done 2026-12-01: all halved** (the user: the PBR textures are not the final
ones). The packed WebPs resized in place (Docs/PbrWood.md "Memory"), the
packer and the print-bead generator set to the half size: arrays 165 -> 41 MB.
--gate=mem (the player's settings): video textures at spawn 356.8 -> 187.4 MB
with the icons, video in all 626 -> 457 MB. --gate=pbrwood PASS (wall detail
0.0297, full size 0.0291), wood_probe 16 passed. Private bytes in that run
showed no clean drop: other chats' terrain changes came in between and free
RAM fell to 379 MB; the video counter is the measure here.

**Private bytes confirmed, 2026-12-02:** the probe's last step swaps the
arrays for 1x1 within one run, so the drop is read without another run's
noise. --gate=mem, windowed, defaults: full size (the WebPs of ecffc6ef^,
in a worktree only) private -608 MB, video -230; half size private -243,
video -100. The halving saved **~365 MB of process RAM** and 130 MB of
video. (At spawn the same runs read 3389 and 3186 MB private.)

Seen on the way, not this area's (main, the ground's detail layer
7a3c6e6d): "Cannot set a buffer on a Multimesh that is a different size"
135 times a run from `TerrainTile._add_detail`: a pooled MultiMesh made
without custom data (`_take_multimesh` sets it only for "StudsSky*" kinds)
filled with the sky-lit stride (20 floats); those detail pieces are not
drawn.

**Not reproduced, 2026-12-01 (main 3d2e2cac):** --gate=mem and --gate=details,
windowed, gave 0 of these errors, and a check before every set_buffer (count
x the MultiMesh's own stride against the buffer) found no mismatch.

**Traced, 2026-12-03 (main d90a7917):** the error is the scene-side check
in `MultiMesh.set_buffer` (multimesh.cpp:205: buffer size against count x the
MultiMesh's stride), so a stride and custom-data mismatch, as guessed. The
regions chat hit it first (397 a run, `--gate=look`, 2026-11-30 08:26 local)
before its first commit and fixed both paths: `_take_multimesh` gives the
detail kinds custom data when their stride is 20, and `_add_instances`
switches a recycled node's MultiMesh over when its custom data does not
match. 7a3c6e6d and its merge 7fc0fa51 carry that fix. The metrics run that
printed it at 15:56 that day (`--gate=pbrwood --pbr-close --pbr-half` in
bc-metrics, at `_add_instances` from `_add_detail`) had those scripts plus
its own uncommitted `MultiMeshCopies.drop`; which side was off there (its DLL
or its edits) is not recoverable. Retaken on main d90a7917, windowed:
`--gate=look`, `--gate=details` (PASS; the shot piece's instance gone in the
drawn MultiMesh) and that same `--gate=pbrwood --pbr-close --pbr-half` (PASS):
0 errors in all three. Closed. If it comes back, the check above
(count x (16 + 4 if use_custom_data) == buffer size) names the kind and path
at once.

## 3. Stage B -- bricks fitted per region, regions offset every course

### 3.1 The rule

- A **region** is 16 x 16 studs of one course (3 plates). On even courses
  regions start on multiples of 16; on odd courses they are shifted 8 studs
  in X and Z. A region edge is never over a region edge (the same parity
  trick `bond_rect` uses for its seams, at a larger scale).
- Inside a region, a **fit** groups its solid, bondable cells into bricks.
  It is seeded from the region's coordinates and the world seed, and reads
  **only the region's GENERATED cells**. So it is a pure function: any tile,
  any load order, any thread gives the same bricks, and nothing is saved.
- **Edits never refit.** A refit after a break would reshuffle the bricks
  round the hole. A broken brick goes whole (as now); its neighbours keep
  their shapes. A crater (`carve`) takes every brick it touches, whole,
  rounded out to brick edges -- or, if that reads wrong, keeps a cut brick's
  remaining cells as one fragment brick. That is a decision for the
  first test (B3).
- **Placed blocks** keep their own shape (`mark_placed`, as now); the fit
  never sees them, because it reads generated cells.
- **Loose ground** (sand, red sand, gravel) stays 1x1, joined up and down
  only, so it falls in columns.

### 3.2 The stagger rule

A purely random fit makes seams that stand over the seams of the course
below, and an overhang peels apart along them (TerrainBond.md 1: "a 2-course
arm came apart in two"). The fit therefore knows the course under it (also a
pure function: the region fits of the course below, generated cells only)
and does not place a brick whose edge runs along a seam below for more than
one stud. Where nothing else fits, a 1x1 is allowed (scored, section 3.3).

### 3.3 Which fit -- measured, not guessed

A headless `region_fit_probe` runs each candidate over the same 30 tiles
(default preset, with caves and cliffs) and prints:

| measure | why |
|---|---|
| share by size (1x1, 1x2, 2x2, 2x4, 2x6 ...) and mean brick size | the look; Terrain.md 6.2 got 50 % 2x4 and 4 % 1x1 with its ladder |
| orientation balance | courses running both ways |
| seams over seams per 1000 joints | the bond's strength (TerrainBond.md 3 checks this today: 0) |
| test arms held (terrain_collapse_probe's stone arm, dirt arm, 40-stud arm) | what the stress feels like |
| fit ms per region, per tile | the cost |
| bricks per tile | what the overlay, the survey and the seams pay for |

Candidates:
1. **Largest first** (the surface packer's way): 2x6 / 2x4 everywhere they
   fit, a hashed skip so they do not carpet; then 2x3, 2x2, 1x4 ...; 1x1 last.
2. **All sizes at once**: visit cells in a hashed order, at each pick a size
   and orientation by weights, place the first that fits; 1x1 last.
3. **Largest first along walls**: as 1, but cells next to cave air or open
   air are fitted first, so long bricks run along walls, cliffs and cave
   roofs (they are what is seen).

Every candidate: both orientations of every non-square size, chosen by hash;
the material rule of the bond (a brick is one bond group; a 2x4 / 2x6 only
in strong ground, medium ground up to 2x4 -- to be tuned in the probe).

### 3.4 Where the fit lives

The region cache: per region, the bricks (corner, size, material) and a
cell -> brick index for the 256 cells. Made on demand (a tile's bake asks
for its regions and the ones half over its edges), kept with the tile in the
store, dropped with it. It replaces `bond_rect` for every caller (drawing,
breaking, falling), so they keep agreeing, and it takes the place of the
`PackStore` packs. A miss costs a fit of the region and the one under it
(the stagger rule): microseconds per region, to be measured (B1).

### 3.5 The top course and tiles

The top course is fitted the same way, with tiles allowed: a cell whose top
is a tile (ledge edges, corners, cave floors) fits into tile pieces, never
into a brick. Tiles are generated only there (surface and cave floors), never
in the bulk. A brick placed by the player one plate up, on a tile, is a
placed block (`mark_placed`), so the fit is not involved; whether the
builder allows it, and whether its joints solve right, is checked in B3.
If not, the builder refuses it.

### 3.6 Bricks across chunk edges -- measured (2026-11-24)

The user asked: does it cost performance or generation time if bricks cross
chunks, a 2x2 in up to 8 chunks? Measured with a standalone C++ bench in a
Linux container (no Godot there): the REAL generator (`terrain_biomes.cpp`,
`biome_column` + `biome_cell`, the default preset) linked with a stand-in
region fit (largest first, 2x4 down to 1x1, hashed skip, the bond's groups;
no stagger rule). Three areas of 6 x 6 tiles, the surface band (31-36
courses). One thread, not the Legion Go: read the ratios, not the ms.

- **At most 4 chunks, never 8.** Every vertical boundary is on a course
  (deep sections are 96 plates = 32 courses; the surface floor and
  `SECTION_BELOW` are multiples of 3), and a brick is one course tall. A
  brick shorter than a tile is in 4 only at a tile corner.
- **How many cross**: regions offset 8 on odd courses -> **3.3-3.5 %** of
  bricks cross a tile edge, **0.04 %** are in 4 tiles. Each of those makes a
  break rebuild 2 (or 4) tiles instead of 1: ~3-4 % more tile rebuilds over
  all breaks. With quarter-tile rebuilds (C3) roughly twice that, still small.
  The bond already crosses tile edges on odd courses (TerrainBond.md 1).
- **Fit time**: 8.7-9.6 us a region with crossing, 11-12 us aligned to tiles
  (the same work; the offset just cuts it differently): **~1.3 ms a tile**
  for the surface band, once, cached. Not a reason either way.
- **Generation time**: the bench's own sample, 4.8-5.8 ms a 32 x 32 tile,
  agrees with `sample_tile`'s ~4.5 ms (MineWorld.md 21), so the generator in
  the bench is the game's. Fitting a tile's offset regions needs cells 8
  studs past its edges: from the noise that is a 48 x 48 sample, **10.7-13.1
  ms** against 6.0-7.3 for today's 2-stud margin. With the store (stage A)
  the neighbours' cells are already kept (the streamer keeps two tiles past
  what it draws), so it costs nothing except at the outer edge of the kept
  ring, which is never drawn.
- **Stress**: none. The survey's region is a box round the edit, whatever
  tiles it covers.
- **And it is needed.** With no brick crossing a tile (regions aligned to
  tiles), every tile edge is a seam in every course: a crack plane through
  the whole ground. Allowing the crossing cut the seams over seams ON tile
  edges by 40-44 % (12,441 -> 7,132; 12,817 -> 7,162; 10,881 -> 6,077).

**The real open problem is the stagger, not the chunks.** The stand-in fit
has 257-326 seams over seams per 1,000 joints (the bond today: 0). A simple
rule (refuse a brick with more than a quarter of its edge over seams below)
cascaded: once a course was mostly 1x1, every brick above it was refused, and
96 % of bricks were 1x1. B1 must design the stagger (a parity rule like the
bond's, or a fit that scores against the course below rather than refusing),
and the probe of 3.3 must show it.

The bench: `bench.cpp`, `noise.cpp` (the noise copied from brick_terrain.cpp),
`stubs.cpp`, built with godot-cpp's headers only; not in the repo (tools/
holds Godot scripts). B1's `region_fit_probe` replaces it.

### 3.7 Stages

- **B1** `region_fit` (C++, `terrain_bond.h` beside `bond_rect`) and the
  probe of 3.3; all three candidates; pick one with the user, from the probe's
  table and its pictures (`user://dev/region_fit/`).
- **B2** The region cache; `bond_rect`'s callers switched to it behind a
  world setting (old bond kept for A/B until B4).
- **B3** Craters, placed blocks, the brick on a tile; `mine_world_probe`
  `_check_bond` changed to check regions (every cell of a brick names it, no
  seam over a seam, a buried break takes one brick); `terrain_collapse_probe`
  arms; `--gate=collapse`.
- **B4** The top course on the fit; the old bond and `set_bond_top` retired,
  their checks removed with them (say why in the commit).

## 4. Stage C -- the hole in the shot's frame

What a break waits for today (MineWorld.md 21): the find on a worker (~5 ms,
but queued), the whole tile rebaked from the noise (~9-10 ms), the swap. Best
case ~47 ms, three frames; under fire more.

With stages A and B:

1. **Find on the main thread.** With the store and the region cache,
   `find_brick` is a ray walk over kept cells and a cache lookup: well under
   0.1 ms. It runs in the shot's frame, no worker, no queue.
2. **Hide it in that frame.** The overlay drops the brick's instance at once
   (BrickOverlay.md 4 stage 6). The flat mesh still has its faces until the
   rebake: the terrain shader gets a small per-tile list of **cut boxes**
   (uniforms written from the main thread, no read-back) and discards what is
   inside them.
3. **Fill what the hole opens, in that frame.** The bricks around the hole
   whose faces were inside the ground are boxes in the region cache; the
   overlay adds them as instances at once, so the hole has walls and a floor
   before any mesh is rebuilt.
4. **Then the rebake**, from the store (no noise), and only of the part of
   the tile the edit touched (MineWorld.md 21 item 4: a 16 x 16 quarter, which
   is now also a region's width). When it swaps, the cut boxes and the extra
   instances go.

Target: the hole drawn in the shot's frame (16 ms) or the next. Measured with
`-- --gate=breaklag --burst` (it times trigger to drawn hole) against today's
57 / 84 ms at a shot a frame and 50 / 62 ms at one every 6 frames.

- **C1** find on the main thread from the store; breaklag.
- **C2** cut boxes in terrain.gdshader + the overlay's instant fill; gate
  pictures of a hole in the shot's frame (`--gate=handover` must stay 0 gaps,
  0 drawn twice).
- **C3** quarter-tile rebakes; breaklag, `--gate=handover`, `--gate=deep`.

## 5. Stage D -- stress on the region bricks

- The survey takes its bricks from the region cache (the bricks drawn and
  broken), not `bond_rect`. The solver does not change: one node a brick,
  joints where footprints overlap between courses, tension only. The cells
  inside a brick are never checked against each other (they are one node).
- Bigger bricks mean fewer nodes; the survey's region is the same.
- **Side joints** (later): a placed part with side studs
  (`BrickWorld.set_side_studs`) joins the brick its studs face. Ground the
  generator makes never has them. Today `get_block_neighbours` joins
  overlapping footprints up and down only; side joints are an extra list of
  edges per block, from its archetype's side studs.

## 6. What it buys, by the user's three problems

**Breaks too slow to disappear.** The biggest win of the plan. Today ~13 of
the ~24 ms of worker time a break costs is making ground again that did not
change, and the find waits on workers. With A + C the hole is there in the
shot's frame, before any mesh is made, and the rebake that follows is a
quarter tile from memory.

**Frame time.** The terrain's own main-thread share is already small
(1.0-1.4 ms, MineWorld.md 21), so the frame wins are indirect but real on
this machine:
- This is an APU: worker heat comes out of the GPU's clocks, and the frame is
  GPU-bound. Every bake that stops making ground from the noise (each tile
  streamed in, each edit, each water section, each collapse survey) is CPU
  that stops slowing the GPU.
- Fewer, bigger bricks (B) are fewer overlay instances and fewer merged
  faces, so fewer triangles and a cheaper overlay fill.
- Quarter-tile rebakes (C3) are a quarter of the swap and upload.

**Memory.** It depends on A0's table. The store is a new cost (~15 MB
estimated); it is meant to pay for itself by removing the `PackStore` packs
(up to ~23 MB) and the per-worker samples (~300 KB each, per bake in flight),
and by letting meshes be rebuilt from it instead of being kept for tiles that
are not drawn. If A0 shows the big costs are elsewhere (meshes, collision,
the far tier, trees), those come first and this plan says so.

**And the look.** Random sizes and directions that follow walls, cliffs and
cave roofs, in place of the 4x4-block lattice that reads as regular.

## 7. The water (audit, 2026-11-24)

The water already works the way this plan wants the ground to work: its
cells are kept (`BrickFluid` sections, 32 x 32 x 16 bricks, 48 KB each, only
where water was changed or moves), only what changed runs (an active set),
on its own thread, with its own small mesher, and calm water costs nothing
(0.07 ms a tick, 0 awake). It is in good shape. What it would gain:

1. **Read the ground from the store** (the biggest). `sample_column`
   (brick_fluid.cpp) works out the biome column and the cave noise again, and
   looks up the edit table per plate, under the edit lock, for every column
   it fills: a new section, the real-sea square (~12 ms a tile, three tiles a
   tick), springs (~10 ms a tile), cave pools, every terrain edit's re-read.
   With stage A that is a copy of kept runs. It also means the ground and the
   water can never disagree about which plates are solid.
2. **Tick cost.** The only reading (MineWater.md 12) is ~2.3 us a cell, a
   debug build with the editor open: 20k flowing cells ~18 ms a tick, the 64k
   budget ~57 ms, against an estimate of 50 ns. Re-measure in a release build
   with the editor closed. If it holds, profile it before guessing; the doc
   already suggests lowering the budget to ~20k.
3. **Written sections never go.** A section ever written, or wet, stays in
   memory for the session (11.8 drops only dry, unwritten ones). A big flood
   far away stays resident. Calm sections past the sim ring could be kept in
   their save form (run-length, as `.fluid` stores them) and expanded when
   the player comes back.
4. **Water tops as bricks** (MineWater.md 2, "later"): still water and the
   real-sea band packed into mixed pieces by the same region fit (tops only),
   so a pond reads as laid bricks and has fewer quads. Optional, after B.
5. **Its own lock and the edits.** The water reads the edit table under
   `edit_lock()` shared; with the store, the store's tile version replaces
   that lock for reads near the player.

Water stages (after A): **W1** `sample_column` from the store; water gate and
`fluid_probe`. **W2** the tick measured in a release build; profile if
needed. **W3** far written sections compressed. **W4** water tops as pieces,
with the user, after B.

## 8. Order of work, and the checks each must pass

1. **A0** memory table (headless). Report it before building anything.
2. **A** the store; `sample_tile` from it. `terrain_audit_probe` (0 faults),
   `terrain_probe`, `mine_world_probe`, `terrain_cost_probe` (bake ms before
   and after), `--gate=handover`.
3. **C1** find from the store; `--gate=breaklag --burst`.
4. **W1** water from the store; the water gate, `fluid_probe`.
5. **B1-B3** region fit, chosen with the user; probes of 3.7.
6. **C2-C3** the hole in the shot's frame; quarter-tile rebakes.
7. **D** stress on region bricks; `terrain_collapse_probe`, `--gate=collapse`.
8. **B4**, **W2-W4**.

Windowed gates one at a time with a heat check between (CLAUDE.md); timing
runs (`--gate=gpu`, breaklag, cost probe) only with the editor closed.

## 9. Kept as an idea: a brick id per cell, stored

The other way to fit: run the fit once when a chunk is first generated, in
any order, and **store** each cell's brick id as world state (saved with the
world, sent to peers). No regions, no stagger across region edges to worry
about, any fit at all (even one that looks across a whole cave).

Why not now: a brick crossing a chunk edge needs both chunks generated, so
the fit depends on the order the player walks in (two players, or one world
reloaded, get different bricks unless the order is fixed); the ids are new
saved state for every chunk ever visited, where today an untouched world
saves nothing; and the far tier and the water would need the same ids or
disagree. Worth revisiting if the region fit's seams at region edges show,
or if bricks wanted across whole cave walls.

## 10. GDScript or C++? An audit (2026-11-24)

The user asked what in the terrain, water and bricks should move from
GDScript to C++. Read from the code and the costs the docs have measured;
nothing new was timed (no Godot in the container this was written in).

**The finding first: GDScript is not what makes breaks slow or frames long.**
- The frame is GPU-bound (12.5 of 16.6 ms on the Legion Go before anything
  happens, MineWorld.md 9). The whole world's main-thread share is 1.0-1.4 ms
  a frame, and an edit's worst main-thread step 1.1-1.5 ms.
- A break's latency is on the workers (the find, the whole-tile rebake from
  the noise, the swap), all C++ already. Its GDScript (`_break_from_box`,
  `terrain_edited`, `_flush_edits`) is a few calls. Stage A and C fix the
  break; moving its GDScript would not.
- The heavy work is already C++: generation, bakes, packing, the collapse
  survey and solver, the overlay's pick (moved 2026-11-23: it was a 5 ms
  GDScript loop), the water's rules, its mesher and its locks. Waits on
  workers in the mine world are all checked with `is_task_completed` first.

**What is worth moving**, by how often it runs and what it costs:

| # | What | Where | Why | Verdict |
|---|---|---|---|---|
| 1 | Falling sand | `ground_collapse.gd` `_fall_sand` | every frame, per column: a physics ray, a `solid_at` per plate fallen, and a `set_instance_transform` per cell (one renderer call each). A sand cliff let go is hundreds of columns, thousands of cells. Not measured. | **move**: one C++ step for all columns (solid tests from the store, one buffer out, `multimesh.buffer` set once). Measure first with a big sand fall. |
| 2 | Tree scatter | `trees.gd` `Trees.scatter`, called by `terrain_trees.gd` | per 128-stud cell, on the main thread: a Callable per grid point (biome chance), four `surface_plate` per tree (each a generator column). The 'budget' is checked between cells, so one cell is never split. Not measured. | **move** to C++ on a worker (pure function of seed and ground), main thread only places; with stage A, `surface_plate` reads the store |
| 3 | Laying a fallen piece | `ground_collapse.gd` `_let_group_go` | GDScript loops build the runs and the BrickWorld arrays from the survey's result: ~1 ms a 1,000 bricks, main (TerrainCollapse.md 6) | **move into the survey**: it returns the runs and arrays ready, on its worker |
| 4 | Collision boxes of a tile | `terrain_tile.gd` | one `PhysicsServer3D.body_add_shape` a box from GDScript (~65 a tile; 670 measured 0.77 ms) | small; a C++ helper adding a tile's boxes in one call, if a profile shows it |
| 5 | Lava rock | `mine_water.gd` `apply` | one `fill_box` a cell in a GDScript loop | small; one batched call |
| 6 | Floaters, pieces' physics | `floaters.gd`, `planet_pieces.gd` | per body, a few native calls a tick; capped (100 pieces laid) | **leave**: glue on bodies, which are main-thread anyway |
| 7 | Sky light on things | `mine_sky_lit.gd` | budgeted, 250 us a frame | **leave** |
| 8 | Water glue | `mine_water.gd`, `water_sea.gd` | swaps meshes (6 a frame), copies wave numbers, burns at 10 Hz | **leave**; the water's work is C++ |

**Outside the mine world, measured, other areas** (for their chats; listed in
Docs/WhereWorkRuns.md 2 and EngineChoice.md):
- The city's destruction: the island tick (worst 8-12 ms), fracture spawning
  and promotion (42 ms) -- GDScript plus node and body creation, the largest
  measured GDScript costs in the project. EngineChoice.md's first
  recommendation is moving them to C++ and making fewer nodes and bodies.
- `BuildingShell.build_arrays`: geometry in GDScript, 2.7-5.7 ms
  (HandoffPerf.md).
- Snow lying on the ground (`snow_cover.gd`, city and planets, not the mine
  world): 1,024 physics rays a square from GDScript, 2.4 ms a tick while it
  fills. On brick terrain it needs no rays: the ground's top is known (the
  store, or `surface_plate`).
- `TerrainCoarse.field_changed` waits for its bakes on the main thread
  (`wait_for_group_task_completion`, then `_rebuild_ring` bakes and waits
  again). The mine world uses the non-blocking `field_changed_soon`; the
  city (`city_scene.gd`) and the heightfield scene still call the blocking
  one on every terrain edit -- a CLAUDE.md "no waiting on a worker" break.

**Order**: 3 goes with stage D (the survey's output); 1 and 2 after stage A
(they read the store); 4 and 5 only if a profile asks. The coarse tier's
blocking edit is the terrain area's, small, and can go any time.

## 11. Decisions (the user, 2026-11-24, after A0)

- **Bricks stay whole in cells.** No brick sits a plate off the course grid
  in generated ground (a brick on a tile would rest, not connect, and an
  off-course brick could be in 8 chunks). The surface and cave surfaces get
  tiles and plates, smooth and studded.
- **Taller bricks for the caves' look.** All-horizontal courses look uniform
  in caves; bricks 2 and 3 courses tall break the lines. Fitted in LAYERS of
  3 courses: a tall brick stays inside its layer, layers fitted bottom-up,
  each staggered against the layer below only (deterministic, no long
  dependency chains). A tall brick never crosses a deep-section boundary
  (keeps the 4-chunk limit).
- **Sizes wanted** (not built yet): footprints 1x1-1x6, 2x2-2x6, 3x3-3x6;
  1, 2 and 3 bricks tall; plates (studded) and tiles (smooth) in the same
  footprints. Drawing costs nothing per size (the overlay is one scaled box
  a brick); the fit has more candidates to try (measure in
  region_fit_probe).
- **Connections cost by joint, not by cell.** A brick is one body: its cells
  are never checked against each other. A face with nothing to connect
  (sides, a smooth face) is no joint at all. So bigger and taller bricks make
  the survey and the solve CHEAPER (fewer bodies, fewer joints).
- **Faces say what they connect** (the stud model, below): studs on top
  (joins what is above), sockets underneath (joins studs below), smooth
  (joins nothing). A joint exists only where a studded face meets a socket
  face; its strength is the studs that overlap. Kinds this allows:
  - brick / plate: studs on top, sockets under (today's);
  - tile: smooth top, sockets under;
  - **smooth-top brick**: a brick with a tile's top, so areas can be smooth
    without ever laying tiles;
  - **smooth-bottom, studded-top** tile or brick: cave decoration that sits
    on the ground and connects nothing below (like the city's light pieces),
    something to build on.
- **Studs as data, not part of a brick's shape (later; the design leaves
  room).** Each brick face has a stud mask; the generated ground's masks
  come from the brick's kind (nothing stored); only a changed brick stores
  its masks, in an exception table saved like the edits. That allows a
  future stud tool (add or take studs on tops, bottoms and sides; side studs
  on the side-stud grid only, gated), and custom bricks such as a 2x4 with
  7 studs. Studs are already drawn one instance a stud, so drawing from a
  mask is natural; joints read the mask's overlap.
- **Slopes and curves as dress-up (question, not decided).** The old try
  (Terrain.md 17.15, 19.22) baked them into the tile mesh: 1x1 ramps read
  as melted, terrace slopes cost 381k -> 660k triangles, specks at tile
  seams. Now: a slope is a fitted brick kind (fills its cells, studs only
  on its flat strip by the stud mask), placed by hash at open edges (tops,
  cliff lips, inverted under overhangs and cave roofs), never 1x1 ramps.
  Drawn as overlay instances within the overlay's 12 m (one draw call a
  kind, nothing stored); 12-45 m either plain baked faces or the step as
  now -- pictures decide; far rings never. Stage B5, after the fit.
- **The fill (chosen 2026-11-24): a quota fit, not largest-first.** Each
  world (its worldgen preset) names target shares BY COUNT, e.g. 20 % 2x4,
  20 % 2x2, a few % of every other size, filled with 1x2 and 1x1. Inside a
  region the fit visits cells in a hashed order and picks, among the shapes
  that fit, by how far each is under its share (deficit-weighted), both
  directions by hash; 1x2/1x1 fill last. Same mix at walls and inside them
  (walls-first was dropped: bland caves, odd filler when digging). Loose:
  regions are small samples, the world hits the shares on average.
- **Stagger: option (c), scored, never refused.** The score's weight is a
  per-world (or per-depth) knob: lower in caves means more seams over seams,
  weaker roofs, the instability wanted there.
- **Bricks cross every chunk seam**, tile edges and section boundaries alike
  (tall bricks too: up to 8 chunks, rarely). Measure the extra rebuilds.
- **Bricks jut into caves**: a wall brick may run 1-2 studs out into cave
  air (hashed, strong ground, most of the brick in the wall). A pure part of
  the fit, so the ground "as generated" is the generator plus the juts; it
  waits until every reader takes the store (find_brick, light, collision,
  water W1); the far tiers never see juts.
- **Big groups float.** A loose group over N cells (per world, ~500) does not
  fall: it is held as if grounded; groups under N fall as now. No 1,000-brick
  breaks from one hit, and the survey can stop counting at N (cheaper than
  today's 1.2 M-cell limit). Groups under N hanging by a neck are the
  instability. Stage D, or earlier on its own (it is the survey only).
- **Shares are loose: target +-5 points** (20 % means 15-25 % by count).
  The shapes a world may use and their shares are SETTINGS (the worldgen
  preset and its menu); sand, red sand and gravel are always 1x1 whatever
  the settings say.
- **Crossing chunk seams is a knob too**: a chance a brick may cross a tile
  edge or section boundary (where it fits). Lower = fewer 2-4 chunk
  rebuilds per break; higher = fewer crack planes on tile edges (crossing
  cut seams over seams there 40-44 %). region_fit_probe reports both so the
  default is picked from numbers.
- **Stage A, done by the terrain-audit chat** (2970aa35, MineWorld.md 21
  item 1): tiles and deep sections keep their GENERATED cells (`GenStore`,
  the sample's raw `vox`, ~180 KB a surface tile, 64 kept each, LRU by use),
  edits laid over on each sample; find_brick 5.1 -> 0.2 ms, a rebuild 10 ->
  5 ms. Not the run form of section 2 and not every near tile (64, not
  ~240): enough for breaks; the fit's 8-stud reach and the water (W1) may
  want more kept, to be measured. W3 (far water let go or parked) merged by
  the water chat (f546587b).

## 12. Stage B3: the switch-over (plan, 2026-11-24)

Built so far (main a540db67): `TerrainFit` (terrain_fit.*) fits regions in
the probe; the world's settings reach it (`TerrainFit.configure`, preset
"bricks", M menu Bricks tab). Nothing drawn from it yet.

What B3 changes, every caller of the old pattern (`brick::bond_rect`):

| where | what it does now | with the fit |
|---|---|---|
| `brick_terrain.cpp` top course (~2058, ~2098) | the packer cuts the top course from the bond; "held" studs | the fit's top-course bricks; plates and tiles (smooth/studded) from section 11 |
| `BondView::rect` (~2253) and `brick_key` in the mesher (~4345) | seams = bond rectangles, a brick's key is its course | `fitted_brick(x, c, z)`: the key is the brick's BOTTOM course, so a tall brick draws no seam inside it |
| `find_brick` / `find_bricks` / `piece_runs` | the whole bond brick goes | the whole fitted brick (all its courses) |
| the overlay's brick list (`overlay_bricks`) | a box per bond brick, one course | a box per fitted brick, `h` courses tall |
| `terrain_collapse.cpp` (~403-472) | virtual bricks from the bond | fitted bricks; a tall brick as one body (stage D) |
| cell colours | per cell | per cell (coal shows in a stone brick), properties from the brick's material |

The lookup: `brick::fitted_brick(x, course, z) -> {x, z, c, sx, sz, h, mat}`,
from a cache of region fits keyed (rx, rz, layer), filled on a miss from the
kept generated cells (GenStore), LRU like the packs. A region needs its
squares' cells, cells 2 round (cave air) and column tops; an odd layer
needs the two even layers' fits round it. `region_fit_probe` gains a check:
the cached lookup equals the batch fit, queried in any order and from
several threads.

Behind a switch (`TerrainFit.set_enabled`, off until the gates pass):
`terrain_bricks_probe`, `terrain_audit_probe`, `mine_world_probe`,
`terrain_collapse_probe`, `--gate=bricks`, `--gate=breaklag --burst`.

Who: the terrain-audit chat owns the overlay and break speed and is editing
the mesher and `find_brick`; the lookup and the cache are this chat's
(terrain_fit.*). The callers' switch is one change across their code: agree
who makes it before starting.

### 12.1 The lookup, built (2026-11-25; rebuilt per region the same day)

`brick::fitted_brick(x, course, z, FitBrick&)` and, for many lookups from
one thread, `brick::FitView` (terrain_fit.h; scripts: `TerrainFit.brick_at`).

- **Per region, any depth.** A cell's brick is in exactly one region (the
  square of its course holding it, in its layer). Regions are fitted on a
  miss and kept, least recently used out (32768, ~500 B each: 4-byte bricks
  from the region's corner; sand and gravel not listed). An even layer's
  region is fitted from its own cells; an odd one's with the even regions
  round it, fitted with it or laid in from the cache (their sand and gravel
  laid back as 1x1s: the seams there count). Each region's whole reach is in
  the area it is fitted in, so it is the same whoever asks first.
- **The generator's cells**, never the edits: `brick::generated_cells` reads
  the kept generated tiles and the deep tier's sections (deep tier on or off:
  the fit must not depend on what has been dug or sampled so far). The top
  course (the surface's pieces) is never fitted.
- **Checked** (`region_fit_probe -- --lookup`): every cell the batch fit
  has whole (48 studs in from its sides) asked from 4 threads in a shuffled
  tile order equals the batch fit, at the surface and 200 courses down
  (~330k cells, 0 wrong).
- **Memory**: ~400-650 B a region, ~130 KB a freshly baked tile's worth
  (regions it needs and those round it; neighbours share them). The old
  per-tile cache was 390-500 KB a tile.

The old note that a release build would be several times faster was wrong:
the "debug" template is built optimised (godot-cpp's `speed_trace`).

### 12.2 The switch-over, built (2026-11-25)

`TerrainFit.set_enabled(on)` (preset `bricks.fitted`, M menu Bricks tab
"Use these bricks in the game (test)", `--fitted` on the mine world and on
the probes below). **Off by default.** On:

| where | with the fit |
|---|---|
| `BondView::rect` (mesher seams, overlay, find_brick, find_bricks) | the fitted brick, with its bottom course and height (`BondRect::c`, `h`): a tall brick draws no seam inside it, breaks whole, is one overlay box |
| ground no fitted brick holds whole (built up by edits, the rest of a brick a hole cut) | the old pattern among those cells only (it never overlaps a fitted brick) |
| `terrain_collapse.cpp` survey | the fitted footprint a course (a tall brick is one body a course until stage D), the same fallback |
| top course | the packer's pieces, as before (plates and tiles on cave surfaces: later) |
| colours | per cell (coal shows in a stone brick); a brick's strength is its main material's |

The mesh asks the regions of its open faces first (`prefetch_open`), so a
region is fitted where something of it is drawn, plus the even regions an
odd one reads.

Probes with `--fitted`: `terrain_bricks_probe`, `terrain_audit_probe`,
`terrain_collapse_probe` PASS; `mine_world_probe` passes all but its bake
time; old path unchanged (all four PASS). `mine_world_probe`'s "no seam over
a seam" is the old pattern's rule; under the fit it checks "few" (10% of
joints at most, measured 2 of 108): the stagger is scored (section 11).

**Open: the cold bake.** Once a tile's regions are kept a bake costs what it
did (tiles 15.1 vs 13.6 ms, sections 8.1 vs 5.8). Cold, a tile took 143-174
ms (120 allowed) and a deep section ~170 ms: about 70% of it is sampling --
a region's fit reads the generated cells ~1.5 tiles round (an odd region's
even neighbours), and making those neighbours' noise early is most of the
cost (3,500 cells sampled a region for 768 fitted). To do before the switch
is on: keep the fit's own coarse cell store wider than the generated-tile
store (64 tiles), or fit in the order tiles stream so neighbours are kept;
then the fitter's own time (~200 us a region: the candidate loop's fits and
seam counts).

**Measured with the switch on (2026-11-25, windowed, one run at a time):**

- `--gate=bricks --fitted` PASS (fill 0.5 ms, a shot brick hidden the frame
  it is hit, its hole handed over in 2-5 frames).
- `--gate=breaklag --burst`: fitted 30 of 30 broke, trigger to hole mean 34
  ms, worst 47; old pattern mean 33, worst 38.
- `--gate=flight` (1440 m fast flight, streaming): old pattern worst frame 38
  ms, 1 over 33 ms, 0 holes; fitted worst 659 ms, 23 over 33 ms, the flight
  15 -> 18 s. Free RAM hit 0 MB in the fitted run (142 MB in the old), so
  paging is in those spikes too; but no main-thread path fits a region (the
  coarse far tier does not use the bond; tiles bake on workers), so the cost
  is the workers' load (about 3x a tile's bake, cold) taking cores from the
  main thread.
- Cold split, a tile in a row of 4 (`build_tile`, headless): neighbours'
  noise ~114 ms, the fit ~45 ms (~270 regions: the tile's and the even
  regions round them, fitted ahead for its neighbours), the mesh 14. The
  fitter: the wide pass 37%, the raster fill 34%, cave air 17%. Speedups
  that change no brick (keys sorted once, the course under counted once a
  footprint, free cells as row masks): the batch fit 13.2 -> 9.1 ms a tile.

Next, before the switch is on: the halo (an odd region's even neighbours
reach ~1.5 tiles, so a tile's fit makes its neighbours' noise and regions
early) -- fit regions where a tile's own bake asks, keep the noise the
fit made for the tiles that follow (the generated-tile store holds 64), and
the seams count a candidate does (40% of the fit).

**The cold cost, cut (2026-11-26).** What changed (no brick changed:
region_fit_probe's numbers the same, lookup PASS):

- The fit's own cells, kept: a byte a cell in blocks of a tile by 12
  courses (~18 MB at most, least recently used out), so neighbouring tiles'
  jobs stop sampling the same cells again.
- Missing cells made straight from the generator (a column's biome once,
  a material a course), only the slice asked for: not a whole sample with
  its drawing arrays, nor a deep section's flood fill. Checked equal to the
  kept tiles and sections (region_fit_probe: 0 of ~1.1 M cells differ).
- Jobs split by bands of 4 layers (a tile's surface and its caves far under
  it no longer share one box); the course under counted from a seam map in
  the wide pass and the fill.

| 49 tiles baked in streaming order (headless) | a tile |
|---|---|
| old pattern | 38 ms |
| fit, before | 128 ms |
| fit, now | ~75 ms |

`--gate=flight --fitted`: worst frame 61 ms, 1 over 33 ms, 0 holes, 15.1 s
(before: 659 ms, 23, 18 s; old pattern 38 ms, 1). `mine_world_probe
--fitted`: a cold 2 x 2 at the mountain spot 129 ms (allowed 120), 96 at the
other. The rest of a cold tile is mostly its neighbours' noise (a region's
fit reads ~1.5 tiles round). The switch stays off until that check passes.

### 12.3 The top course from the fit (built 2026-11-26)

With the fit on, the packer cuts the surface's top course from the fit too
(`brick::fit_top`, `pack_tile`): a column's top cell takes the brick of a
one-course region fit of its square among the columns of its GENERATED
class (generated top plate, material, colour; `brick::generated_top`, kept
by tile), by the material's group (sand and gravel 1x1, grass and dirt 8
cells at most). A fitted top brick is kept while every cell of it is as
generated and free (not smooth, a ramp's or slope's, placed); a column an
edit changed, or the rest of a brick it cut, takes the old pattern among
the cells no whole fitted brick holds -- so a hole re-lays only the bricks
it touches (`mine_world_probe`: every other brick laid as before). Placed
blocks first, as always. Studs: the old rule (a brick whose old 4 x 2 cut
reaches under a higher column is studded), so the surface stays a mix.

Checks with `--fitted`: bricks, audit, collapse PASS; `mine_world_probe`
all but the cold bake (136 ms, 120 allowed); `--gate=bricks` PASS.
`terrain_bricks_probe` now counts a surface piece under a laid plate apart
(a listed brick of the same footprint on it): with the plates off there
are none without a face, so all of them were that harmless case; the fit
has more top pieces, so more of them (60 a tile, the old 28).

Open (the user, 2026-11-26): should building materials be left out of the
"a group of 500+ cells floats" rule (stage D) so an undermined building
still tips? Left open; building cells reach the collapse as placed blocks.

### 12.4 Stage D in the collapse (2026-11-26)

- **Big groups float** (the user, section 11), with the fit on: a group the
  survey lets go of `float_cells` cells or more (preset `bricks.float_cells`,
  500; menu Bricks tab) stays where it is; the survey reports `floated`.
  Groups holding a building material still fall (open question, 12.3).
  `terrain_collapse_probe --fitted`: a ~640-cell stone arm floats, the
  180-cell long arm falls.
- **A tall brick as one body: ON (2026-11-29)** (`TALL_BODIES` in
  terrain_collapse.cpp). The survey makes a fitted tall brick one solver
  body (archetype `h` courses tall; its groups still listed a course an
  entry, so ground_collapse.gd is unchanged). It was built off because of
  what follows.
- **Why it was off (found 2026-11-29).** With the patterns the arm passed
  on, but a shelf of generated ground held on one side
  (`terrain_collapse_probe`'s shelf, stud strength 3 down to 0.01) showed it:
  on, 210 courses of the pit's WALLS fell with the shelf, though they rest
  on ground; off, only the shelf. `BrickWorld::solve_stress` takes a block's
  supporters to be its neighbours nearer the ground in the grounding walk,
  and a supporter above means tension. The walk counted hops: a tall body is
  one hop for 2-3 courses, so ground beside it was reached through it, hung
  from it and failed at weak studs.
- **The fix: the walk counts height (2026-11-29, `BrickWorld::solve_grounded`).**
  Each joint costs the step between the two blocks' cells (courses here,
  plates in a city), at least 1; a bucket queue settles blocks in that
  order, the same every time. A block on a straight chain down to the
  foundation now never hangs. Where every block is one course (TALL_BODIES
  off) it is the old walk exactly. With TALL_BODIES on,
  `terrain_collapse_probe` passes with and without `--fitted` (shelf: 0
  courses outside it; tall bricks: none split).
- **What it changed in the city.** Plates and bricks mix there, so hops and
  height differ, and the city's results move where load has more than one
  way down. Intact, the big tower (80x60x204) sent each storey's weight
  through ~20 of its 207 top bricks by hops (187 carried nothing, one 10.7
  t); by height it spreads (67 near nothing, at most 1.7 t), much nearer
  "walls stand on walls" -- the storey runs' top shares follow
  (storey_unit_probe: 1.18 -> 94 kg a brick). stud_strength_probe's tower
  hanging over two thirds of its ground storey loses 63 joints and 248
  bricks at 1x (4 and 29 by hops); at the game's setting still 0 and 20.
  Damaged towers end with the same loose groups (solve_probe, hang_probe);
  a few extra tension failures are put back by Block::held. Every probe that
  calls the structure solve gives the same checks as before. Cost: the walk
  0.45 -> 0.61 ms on the big tower's 27,746 blocks (best of 300), about 8 %
  of a whole solve_structure.

### 12.5 Shares, the store, the top course deferred (2026-11-26)

**Shares closer to what is set.** By count, rough ground leaves room for a
1x2 where a 2x2 will not fit: the fill landed 2x2 at 13 % (20 asked), 1x2 at
33 (25). Raising aim did not move it; raising 2x2's own share did (0.35 ->
21 %), with floors near 25 % for 1x2 and 14 % for 1x1 that no share pushes
lower. So:
- a pair merge after the fill: two like bricks side by side become the
  listed shape they make (1x2 + 1x2 a 2x2, 2x2 + 2x2 a 2x4) where that shape
  is further under its share than the pair's (`pair_merge`, on);
- the shares CALIBRATED once a world (`calibrate`, on): a fixed sample of
  its ground (5 x 5 tiles near the origin, the first with enough bricks)
  fitted three times, each share scaled by (target / got)^0.8. The same
  bricks every session. ~0.4 s once at world set-up.

region_fit_probe, the shipped settings: every shape within 5 points (2x4
16, 2x2 21, 1x2 28, 1x1 14); not calibrated, 2 off.

**The packs no longer kept.** `PackStore` kept each tile's packed top course
(~14 KB a tile, 9.9 MB at 704). Now a tile is packed when baked (as it was
the first time anyway) and only its `TileTops` is kept: each column's top
plate and top brick (~6 KB). The survey (`top_columns`), rain (`rain_top`)
and the pickaxe (`find_brick`, `find_bricks`: sample plus the kept tops)
read that. Fit off, all probes pass; the old bake is 14-18 ms as before.

**The top course from the fit deferred** (the user): behind its own switch
`fit_top` (preset `bricks.fit_top`, off): with the fit on, the ground is
fitted and the surface's top course is the old pattern until performance
is good.

### 12.6 Where it stands (2026-11-26, measured)

Windowed, one run at a time, editor closed, nothing else running:

| gate | fit off | fit on (ground; tops deferred) |
|---|---|---|
| `--gate=bricks` | PASS | PASS |
| `--gate=breaklag --burst` (trigger to hole) | mean 34, worst 40 ms | mean 33, worst 36 ms (46 before the prefetch fix) |
| `--gate=flight` | worst 38 ms, 1 over 33; 192 tiles in after 120 frames | worst 27 ms, 0 over 33; 102 tiles in |
| `--gate=deep` (into a cave) | loaded in 200 frames, worst 24 ms | 383 frames, worst 23 ms |
| headless probes (bricks, audit, collapse, mine_world, fluid) | all PASS | all PASS but mine_world's cold bake (134-144 ms, 120 allowed) |

Frames are smooth with the fit on; what it costs is the workers' time: new
ground fills in about half as fast (the fit reads ~1.5 tiles round each
region). That, and the cold-bake check, keep the switch off.

`--gate=gpu` (fit off; 1280x720 at render scale 0.75, flat out): on foot,
frame 8.3 ms, GPU 7.6: water 3.0 (the sea 2.0), near tiles 1.2, near trees
1.1, far tier 1.0, sun shadows 0.6, behind faces 0.5. Up high: GPU 5.6, water
2.0, far tier 1.3. Standing in a deep cave the readout gave the world's
scripts 3.9 ms of a 17.5 ms frame: the rest is drawing at the window's real
size and the vsync. The game is GPU-bound at full resolution, the water the
largest single part.

### 12.7 The stagger within layers; the load cost halved (2026-11-26)

Where a new tile's time went with the fit on (49 tiles in streaming order,
headless): noise for the fit's cells 35 ms, the fit 31, 132 regions a tile
-- because an odd layer's region scores its stagger against the even
layers round it, so it needs their regions fitted, ~1.5 tiles round.
Measured, that cross-layer score buys little:

| region_fit_probe | stacked seams / 1000 joints | stacked % | a tile (streaming) |
|---|---|---|---|
| stagger across layers (was) | 448 | 44 | 92 ms |
| stagger within each layer (now, `stagger_layers` false) | 445 | 47 | 57 ms |
| no stagger | 517 | 52 | 63 ms |
| old pattern (bond_rect) | 4 | 0.5 | 26 ms |

So the stagger is scored within each layer of 3 courses only (2 of 3
course joints): each region is fitted from its own cells (and cave air 3
round), 84 regions a tile, no neighbours' regions. The calibration made
robust on the way (two samples, damped steps, a shape's scaling kept within
0.5-3 x): every shape within 5 points with any of these.

`mine_world_probe --fitted` now PASSES (cold 2 x 2 bake 80 and 113 ms, 120
allowed); bricks, audit, collapse, fluid probes pass on and off.

## 13. The pattern library (2026-11-27; replaces the region fit's picking)

The plan in Docs/HandoffBrickPatterns.md, built (`terrain-patterns`). The
region fit (sections 12.x) stays as the library's FILLER only; its lookup,
region cache and kept cell blocks are deleted.

- **The library** (`build_library`, terrain_fit.cpp): at world set-up (when
  `TerrainFit.set_enabled` is on) the Fitter fills SOLID 16 x 16 regions one
  layer (3 courses) deep, 8 x 8 of them a depth band and layer parity (an odd
  layer's middle course is shifted the other way): 2 bands x 2 parities x 64
  = 256 patterns, ~60 ms, ~200 KB. Stagger scored within the layer, as the
  fit's. `cross` and the caves' stagger have nothing to act on (solid
  ground, no tile edges): the cave stagger knob is gone with the fit.
- **A cell's brick** (`brick::PatternView::brick`): its region (square of its
  course, odd courses shifted 7) picks a pattern by hash; the band from the
  region's middle column's GENERATED top. No generated cells read, nothing
  kept. Bricks cross tile edges and deep-section boundaries freely.
- **Cut bricks** (`PatternView::rect` / `split`): where the ground cuts a
  pattern brick (air, the top course, sand and gravel, a placed brick, a
  hole) that brick alone is tiled again from its own cells, course by
  course, with listed shapes: a small search (largest shapes first, 400
  nodes) for the fewest 1x1s, then the fewest pieces. Medium ground: no
  piece over `medium_max` cells. Every cell of the brick reads the same
  cells, so all agree (tiles, the mesher, find_brick, the collapse).
- **Ground built by edits** (`built_cell`: a solid edit in the cell -- a
  fill, a landed pile) takes the OLD pattern among its own cells, as the
  region fit's fallback did; to the patterns it is a cut. Without it a
  2-course arm built in the air stacked seams and broke at the stud
  strength the old bond holds it at (terrain_collapse_probe's arm).
- **Calibration**: as 12.5, now through the library (fit the samples with
  the patterns, scale the shares, 3 steps); ~0.8 s once at world set-up.
- The overlay keys a bond brick by its own bottom course (a tall brick over
  partly solid cells was listed twice).

Measured (region_fit_probe, the shipped settings, 3 areas):

| | stacked seams / 1000 joints | 1x1 % (visible) | 2x2 % | tall2/3 % |
|---|---|---|---|---|
| old pattern | 4 | 4 (18) | 11 | 0 |
| region fit | 445 | 15 (18) | 16 | 5.1 / 1.0 |
| patterns | 448 | 16 (19) | 14 | 4.7 / 0.9 |

Shares: 2x2 (14 for 20) and 1x1 (16 for 10) are a point past the +-5 line;
the cuts at cave walls make the extra 1x1s. Six calibration steps bring 2x2
to 19 but stack more seams (502 / 1000) and lose 3x5 / 3x6: kept at three.

**Speed (2026-11-27, editor closed, nothing else running, under 90 C):**

| | old pattern | region fit (12.6-12.7) | patterns |
|---|---|---|---|
| new tile, streaming bench (98 tiles, `terrain_stream_bench_probe`) | 13.1 / 16.2 ms | ~57 ms (other bench) | 13.0 / 11.5 ms |
| `--gate=breaklag --burst` trigger to hole | mean 34, worst 40 | 33 / 36 | 32 / 36 |
| `--gate=flight`: worst frame, over 33 ms, tiles in after slowing | 38, 1, 192 | 27, 0, 102 | 39, 1, 192 |
| `--gate=deep`: frames to load | 200 | 292-383 | 205 |
| world set-up | 0 | ~0.4 s | ~0.7-0.9 s (calibration + library) |

As fast as the old pattern, so **on by default** (`DEFAULT_BRICKS.fitted`
true; the M menu's "Use these bricks in the game"). `--gate=bricks` PASS.

Checks (headless, fit off and `--fitted`): terrain_bricks, terrain_audit,
terrain_collapse, mine_world (cold bake ~19 ms a tile with patterns),
fluid (79) all PASS; region_fit_probe `--lookup`: every cell of ~17,000
pattern bricks names the same brick (surface and 200 courses down).

### 13.1 Shares within +-5; the caves' stagger by depth (2026-11-27)

The extra 1x1s and the short 2x2s were in the PATTERNS, not the cuts: the
library on solid ground alone had 2x2 15 %, 1x1 14 % (the region fit's
real-ground fill the same). The library is made once, so each of its regions
now tries 4 seeds (`library_tries`) and keeps the one closest to the asked
shares (scored against the TARGETS, `Band::target`, not the aimed and
calibrated shares) with the fewest seams over seams:

| region_fit_probe, patterns | 2x2 | 1x1 | 1x2 | shapes off by >5 | stacked / 1000 joints |
|---|---|---|---|---|---|
| 1 try (was) | 15 | 15 | 28 | 2 | 448 |
| 4 tries (shipped) | 16 | 14 | 27 | 0 | 434 |
| 8 tries | 17 | 14 | 28 | 0 | 429 |

A library build is ~270 ms with 4 tries (60 with 1); the calibration builds
it three times (~1.5 s), kept with the world (13.2).

**The caves' stagger** (`cave_stagger`): the patterns are fitted in solid
ground, so "near cave air" means nothing to them. The knob is now per depth,
the user's other form of it (section 11): the bands under the surface's
(default: from 12 m down) are fitted with `cave_stagger` (0.35) instead of
`stagger` (0). Measured with the deep band from 3 m: 515 stacked a thousand
joints against 512 with the strong stagger -- as in the region fit (445
against 444), the knob is weak: the deeper mix (bigger, taller bricks)
stacks nearly as much as no stagger at all (517).

### 13.2 The calibration kept with the world (2026-11-27)

The calibration depends only on the world (seed, generator) and the fill
settings, so it is made once: `TerrainFit.get_calibration()` gives its
`scales` (each shape's share scaling) and `version`; mine_world.gd keeps them
beside the world's edits (`<seed>_<hash>.bricks`, the hash over generator,
seed and fill settings) and passes them back as the settings' `calibrated`,
which `configure` applies instead of calibrating. A world's first load:
calibration ~1.5 s + library ~0.27 s; every load after: the library only.
`CALIBRATION_VERSION` (terrain_fit.cpp) is bumped when the fill or the
library changes what a calibration gives: a kept one of another version is
made again. region_fit_probe `--lookup` checks a kept calibration gives the
same bricks (4000 of 4000) with no calibration time. A mine gate's start
clears its test saves but keeps the `.bricks` files (derived from the
generator alone), so `--gate=bricks` twice prints `calibration made` then
`calibration kept`.

### 13.3 The top course from the patterns (2026-11-29; on by default)

`brick::fit_top` (12.3) no longer runs the region fitter on each 16 x 16
square: a top cell's brick is the pattern library's brick over it, cut by
`PatternView::rect` to the cells of the column's generated class (top plate,
material, colour, free) in that one course -- a tall pattern brick is cut to
its top course. One `PatternView` a class per pack (a view keeps each
brick's cut). The packer's rules are as 12.3 (an edited column, a placed
brick: the old pattern; studs: the old rule). So the surface takes the
patterns' shares and their stagger with the course under it, and the bricks
still stay inside the library's squares (HandoffEditCells 5a).

`bricks.fit_top`, ON by default since 2026-11-29 (the user, after the quiet
bench below). `-- --no-fit-top` gives the old top for a probe or a mine
gate (`-- --fit-top` forces it on; `apply_fitted_flag`,
`terrain_stream_bench_probe`, mine_world.gd); it is not in the calibration's
file key (the calibration never samples the top course).

Measured 2026-11-29:
- Checks with `--fitted --fit-top`: terrain_bricks, terrain_audit,
  terrain_collapse, fluid (79), terrain_nav and mine_world correctness all
  PASS (their timing checks failed with the top on and off alike: other
  chats' runs, the CPU at ~30 % clock).
- terrain_bricks' six tiles: 3-34 % more bricks than the old pattern's top
  (e.g. 324 -> 434), triangles +2-31 %; about as many as the region fitter's
  top gave.
- A new tile (`terrain_stream_bench_probe`, NOT reliable: the machine held
  back at 99 C and others' benches ran): top off 12.1 / 14.3 ms, patterns'
  top 15.9 / 15.1, the old fitter's top 15.7 (one clean run). Measure again
  on a quiet machine before turning it on.
- Pictures: `--gate=look` with and without `--fit-top`
  (mine_look_fxaa_on_lines_on.png): the surface's bricks vary in size and
  stagger more; the user decides.
- The quiet bench (no other Godot, 50-55 C starts, not held back; three
  pairs, each its own process): a new tile 10.7 / 10.9 / 11.5 ms with the old
  top, 12.8 / 12.8 / 12.9 with the patterns' (+1.7 ms, +16 %); worst
  19.7-21.7 against 20.7-23.2. All six probes PASS with it on, timing too.
- `--gate=bricks` PASS; the overlay (real bricks within 12 m) holds more
  bricks at the spawn: 1544 against 407, its fill 0.69 ms (worst 1.14)
  against 0.34-0.36.

### 13.4 The split the game draws (2026-12-03)

The user: nearly half of the terrain looks 1x1. `brick_split_probe` counts
what a tile DRAWS (build_tile's `overlay_bricks`: every brick with a face
drawn), eight surface tiles of seed 424242, the shipped fill:

| bricks drawn | 1x2 | 1x1 | 2x2 | 2x4 | 1x3 | 1x4 | 2x3 | 2x6 |
|---|---|---|---|---|---|---|---|---|
| by count | 29 % | 21 % | 12 % | 10 % | 9 % | 5 % | 4 % | 2 % |
| by area | 16 % | 6 % | 13 % | 22 % | 7 % | 5 % | 6 % | 8 % |

Tops and step faces alike; sand and gravel (1x1 always) another 6 % of
bricks drawn. 68 % of bricks are one stud wide: on a face their ends are
studs-wide squares, so a cliff reads as about half 1x1.

**Asking for bigger bricks barely moves it.** Shares 2x4 30, 2x2 20, 2x6 7,
1x2 14, 1x1 4 (from 20 / 20 / 3 / 25 / 10): 1x1 20 % of bricks drawn, 1x2
26 %, 2x4 13 %; a tile 1154 bricks and 3975 triangles against 1213 and 4120
(-5 %, -4 %); the world's first set-up 5.7 s against 2.4 (calibration). The
bricks drawn are the CUT ones: the generated heights step by whole courses,
11 % of neighbouring column pairs, so a step every ~9 studs, and every
pattern brick a step crosses is tiled again from its own cells (13) --
those pieces are what is seen, whatever the library holds. Neighbours of one
height never differ in material there (the top's class is plate and
material, 13.3).

**Cut pieces measured** (each drawn brick against its uncut pattern brick,
`TerrainFit.brick_at`): 51 % of the bricks drawn are pieces of a brick the
ground cut; of the 1x1s drawn 65 % are pieces (1234 of 1892), of the 1x2s
55 %. What was cut: mostly 2x4 (1237), 2x6 (700) and 2x2 (690). Pieces sit
over whatever is under them, so a cut edge is where the stagger is lost.

So the levers are the cuts, not the shares: steps that follow the pattern
bricks' outlines (14.9's rule on the surface), or cut pieces fitted together
along a step instead of each brick alone.

## 14. Edge slopes, the detail layer, juts (2026-11-29)

**The user's rule.** Slopes and juts are PART OF THE TERRAIN (placed by
its shape, not scattered at random); slopes are drawn on a SEPARATE LAYER
that turns off at a distance and fades in, like the rocks and grass.

### 14.1 Edge slopes (built; on in the mine world)

- **Where.** A brick- or tile-topped cell whose neighbour is exactly one
  course (3 plates) higher gets a slope in front of that step: back against
  the step, top flush with the upper ground, falling away 1 stud (steep) or
  2 (gentle) to a lip of a third of a plate. Chosen in runs of 4 studs along
  the step (one hash a run: 60 % of runs, half of them gentle), so a step
  takes its slopes in whole stretches. Never on roads, farmland, ramps,
  curves, placed blocks or in front of a placed wall; one slope a cell; a
  region's slopes stay in it (HandoffEditCells 5a).
- **Added, not carved.** The slope stands in the air in front of the step
  instead of cutting the upper brick (the old `set_slope_pieces`, baked
  into the tile mesh, read as melted -- 17.15). So with the layer off or
  faded the ground is exactly the plain step: no hole, no swap.
- **Drawn.** `build_tile` gives `slopes` and `slopes_long` (MultiMesh
  buffers, 16 floats an instance); TerrainTile draws them as the `Slopes`
  and `SlopesLong` layers (PieceMeshes.slope(1), slope(2): 10 triangles)
  with the scatter's visibility range and fade (`SLOPE_RANGE` =
  `SCATTER_RANGE`, 30 m + 6 m fade), shown and hidden with the scatter.
  Colour: the upper ground's.
- **Studs stay under them**: a slope is higher than a stud over every one of
  its cells (0.086 m at the least against 0.074), so they are hidden while it
  is drawn and there when it has faded. Rocks and tufts keep off its cells.
- **Visual only**: no collision, not in the brick store, not in the collapse.
  An edit rebuilds the tile, which places them again -- on the ground AS
  GENERATED only (below).
- **Switch**: `BrickTerrain.set_edge_slopes` (off by default; the mine world
  sets it, `-- --no-edge-slopes` for an A/B); part of the region cache's key.

### 14.2 The detail layer (2026-11-30)

The user, 2026-11-30: slopes will cost, so they are their own layer whose
reach can be lowered; also on cave roofs and floors; tiles and curved
pieces belong there too. Breaking them one at a time (each slope an
identity, a removed list saved with the edits, hits and the pickaxe) and
ramp collision for the gentle ones near players are DEFERRED by the user.

**The kinds** (`DetailKind` in brick_terrain.cpp; TerrainTile.DETAIL_KINDS,
the same data keys; each its own MultiMesh layer):

| kind | data key / layer | where |
|---|---|---|
| steep slope | `slopes` / Slopes | in front of a one-course step, 1 stud deep; and caves (below) |
| gentle slope | `slopes_long` / SlopesLong | 2 studs deep |
| curved slope | `slopes_curved` / SlopesCurved | 2 deep, the top rounding over |
| inside corner | `slope_corners_in` / SlopeCornersIn | a cell with steps on two sides (either side's run chosen) |
| outside corner | `slope_corners_out` / SlopeCornersOut | a cell diagonal from a corner of the upper ground; placed FIRST, if either side's run is chosen, with a steep slope forced on both sides so the turn is whole |
| smooth tile | `detail_tiles` / DetailTiles | flat studded tops, one patch in 28 cells, 1x1 to 2x2, 1 plate |
| spike | `spikes` / Spikes | caves: stalactites (1 in 40 roof cells 2+ courses over the floor), stalagmites (1 in 70 floor cells) |
| tall slope | `slopes_tall2` / SlopesTall2 | in front of a TWO-course step, 2 studs deep |
| steep tall slope | `slopes_tall3` / SlopesTall3 | in front of a THREE-course step, 1 stud deep (LEGO's 75 degrees) |
| side stud | `side_studs` / SideStuds | a cliff face (3+ courses over its neighbour): a stud out of 1 in 45 face cells under the top course (18 m, as the studs) |
| shore tile | `shore_tiles` / ShoreTiles | land whose top is the sea's top course beside a column the sea covers: a darker (wet) smooth tile |
| shore plate | `shore_plates` / ShorePlates | a shore cell (as the shore tile's), 3 runs in 10 along the shore: a 1x2 plate, its far stud over the water (14.8) |
| round plate | `round_plates` / RoundPlates | a shore cell with no shore plate, 1 in 6: a 1x1 round plate (14.8) |
| bracket | `brackets` / Brackets | a cliff face 4+ courses over the ground in front: a 1x2 bracket on two face cells, 1 in 40 pairs (14.8) |
| inverted inside corner | `slope_corners_inv_in` / SlopeCornersInvIn | caves: a roof cell with one-course steps down on two sides (14.8) |
| inverted outside corner | `slope_corners_inv_out` / SlopeCornersInvOut | caves: a roof cell whose two side cells' roof slopes meet at a lower roof's corner (14.8) |

A step's run of 4 studs takes one choice (`step_choice`): 40 % none, else
27 % steep, 18 % gentle, 15 % curved of all runs.

- **As generated only.** A piece goes only where the cells it reads are as
  the generator made them (the surface: top as generated, no placed brick;
  caves: no edit in the courses), so digging and building never grow
  pieces (`edge_slopes_probe`: a pit dug one course deep gets none).
- **Caves** (`place_voxel_details`, deep sections and the caves under a
  surface tile's top): a FLOOR course with a neighbour one course higher
  takes an upright steep slope; a ROOF course with a neighbour one course
  lower takes the same slope upside down (its basis Y down and X = Y x Z,
  a turn, not a mirror: the same mesh, faces out); spikes as above.
- **Light.** With the sky light on (the mine world) every piece carries the
  stud's four floats of light, filled after the tile or section is lit
  (`light_details`): from the lit mesh vertex nearest the middle of what the
  piece fills, facing it. So a slope in a cave is as dark as the cave (the
  probe: 6937 of 6945 cave pieces under half light; surface ones 1.00).
  Drawn with `TerrainTile.detail_material(true)` (printed + INSTANCE_SKY);
  the MultiMesh takes custom data for them (`_take_multimesh`).
- **Ground detail** (World view menu, `WorldView.ground_detail`: High,
  Medium (default), Low, Off): each kind's reach times 1.0 / 0.7 / 0.4 / 0
  (slopes, corners and spikes 30 m at High, tiles 18 m like the studs);
  applied to every tile and cave section on Apply
  (`TerrainTile.apply_detail_scale`). Off makes no nodes. WHERE pieces are
  is the world's (the same on every machine); the setting only says how far
  they are drawn -- so breaking and collision, when they come, do not
  depend on it.
- **Studs stay** under every piece (each is higher than a stud over its
  cells; a tile is a plate). Rocks and tufts keep off its cells.
- **Rocks and tufts as generated only too** (2026-12-01, MinePuzzles.md 12):
  the scatter goes only on a column whose top is where the generator made it,
  with no edit in its top course and no placed brick (`scatter_ground_ok`).
  So digging, building and levelling never grow them -- a puzzle site's
  floor, laid back as stone where stone was, had a boulder in the middle of
  its plates. An edit that writes back what was there leaves the cells the
  same, so the rule's answer for each column is in the region key (cells
  part), only when the world has edits. `edge_slopes_probe`: a 12 x 12
  patch's top course laid back as it was loses its 7 rocks, the tile's other
  30 stay, all 43 come back with the edits cleared (main's library fails
  the first check).
- **Checks**: `edge_slopes_probe` (fit on and off) PASS -- 8 tiles: 291
  steep, 93 gentle, 93 curved, 153 inside and 2 outside corners, 95 tiles on
  the tops, 2098 cave pieces under them; deep sections under 8 tiles: 3295
  floor slopes, 3147 roof slopes, 503 spikes. Every surface piece where its
  rule puts it; surface mesh and colliders unchanged; dark in caves.
  Pictures: `--gate=look`, `--gate=cave` (mine_cave_landing.png).
- **More (2026-11-30, the user: "do the still open")**: outside corners
  first (above; 160 in the probe's 11 tiles, from 5), tall slopes for two-
  and three-course steps, side studs on cliff faces, wet tiles at the sea's
  shore (the sea's top course, `BrickFluid.get_sea_course`, is in the
  region cache's key; lakes have none yet). A 2-deep slope whose step ends
  at a corner of the upper ground is made steep.
- **Checks**: `edge_slopes_probe` adds the 3 steepest tiles of a coarse
  search (cliffs and three-course steps; the first 8 have none) and a sea
  through the lowest quarter of the ground: every kind occurs, every
  surface piece where its rule puts it (fit on and off). `--gate=gpu` has a
  row "detail layer hidden".
- **GPU cost** (`--gate=gpu`, editor closed, nothing else running, 2026-11-30,
  Ground detail Medium): on foot 0.57 ms of 5.5 (30 draw calls; studs,
  tufts and pebbles together 0.32); 25 m up, within the noise.
- **Lakes and tall cave steps (2026-12-01)**: shore tiles also on land at a
  generated lake's level beside its water (`lake_level_at`); cave floors and
  roofs take tall slopes for steps of 2 and 3 courses (`cave_step`, one
  finder for both). Probe: 722 tall cave slopes; a lake's shore tiles all at
  its level beside it.
- **Open**: breaking and collision (14.4).

### 14.3 Juts (built 2026-12-01; replaced by the jagged caves, 14.9)

The user (2026-12-01): juts are real terrain, so they are part of the
generator (way 1 of the two looked at on 2026-11-30).

- **In `biome_cell`** (terrain_biomes.cpp), the one function every reader
  of the generator calls (tile and section samplers, `generated_cells`,
  `Field::solid_at`, `surface_plate`, the collapse survey, the water): a
  cell the noise makes CAVE air (`biome_cell_raw` says a cave cut it) is
  solid when its pattern brick is one chosen to jut and all but 1-2 of the
  brick's cells in that course are solid without juts, fewer than half its
  cells air ("most of the brick in the wall"). Its material is the ground's
  there as if no cave were cut.
- **The pattern brick** comes through a hook the fit sets with its library
  (`set_jut_hook`, TerrainFit.set_enabled): `PatternView::brick` over the
  cell, a pure function of the world (the band lookup reads only
  `biome_column`, so nothing calls back into `biome_cell`), chosen when
  `bond_hash` of the brick falls under the share `bricks.juts`. Bricks of
  one cell never jut. The neighbours' columns are kept a thread
  (`JutColumns`, 512, dropped when the generator's settings change).
- **Setting**: `bricks.juts` (a share of pattern bricks), `-- --no-juts`,
  `-- --juts=0.3` for an A/B. It is in the calibration's file key (it
  changes the ground).
- **Checks**: `jut_probe` (at 0.3): 71 juts in four cave boxes, only air
  filled, only cave air, every jut's brick mostly in the wall, `solid_at`
  sees all of them, a jut dug out stays dug.
- **Why off**: at 0.3, `terrain_collapse_probe`'s "real cave ceilings" (one
  brick shot out of 40 sampled cave ceilings never brings down more than a
  few bricks; limit 100) fails at one site: 154 cells fall where 8 did
  (stable, the same three times in a row; with unbreakable studs still only
  the 8 that are joined to nothing -- the rest hangs on its studs). The
  user: keep the limit (lower the share, or find why that ceiling hangs
  worse), or let juts' caves be weaker.
- **Looked into (2026-12-02)**: it is the juts, not the slopes or spikes
  (those are drawn only; the survey reads cells). At the failing site two
  jut cells join a 146-cell ceiling mass to the shot; without juts, 12 shots
  at that mass's own ceiling bring down 19 cells at the most, so the mass
  holds as generated -- with the jut it is still joined (unbreakable studs
  drop only the 8 loose cells) but hangs on studs that cannot carry it.
  Also: the jut cells there depend on what ran before (inside the collapse
  probe they are juts; in a fresh set-up the brick has 3 air cells there
  and is not) -- found 2026-12-03: the library was made for another world
  (14.7); a first cause fixed before: turning the fit on again calibrated
  with the last juts in the ground. `TerrainFit.jut_at(x, course, z)` says
  whether a cell is a jut, for probes. Juts stay at 0 until both are
  understood.

### 14.4 Breaking and collision (2026-12-01)

The user: every slope can be broken one at a time (shots, the pickaxe,
blasts); some need collision -- a 1x1 slope will not be missed.

- **A piece's name**: its kind (the `DetailKind` order, which is
  `TerrainTile.DETAIL_KINDS`'s), its world origin in half studs / half
  plates and which way it faces (`BrickTerrain.detail_key`; TerrainTile
  works it out from the same instance floats). Nothing is stored a piece.
- **Broken**: `BrickTerrain.remove_detail(key, tx, tz)` puts it in the
  broken set, which every bake after leaves out (`push_detail_k`); the
  tile's count of broken pieces is in its regions' cache key, so a kept
  region is never reused with the piece in it. The piece goes from the
  screen at once (its instance scaled to nothing in the MultiMesh and the
  tile's kept array) -- no rebuild.
- **Hits** (mine_world.gd): a shot or swing (`_mine`) first asks the tiles
  and cave sections its last 3 m pass through (`TerrainTile.detail_hit`:
  the tile's own arrays, the mesh's box a piece -- no renderer read); the
  nearest piece breaks and the shot stops there. A blast (`_world_hit`,
  `blast`) breaks every piece whose origin is in its radius.
- **Saved**: the broken list beside the world's edits
  (`<seed>_<hash>.details`, `get_detail_removed` / `set_detail_removed`),
  written with the world's save, loaded before any tile.
- **Collision**: the pieces a player walks up -- gentle, curved and two-
  course slopes (2 studs deep) -- are wedges (`RAMP_KINDS`, one convex shape
  a size, shared) on one static body a tile, built with the tile's collider
  (so near players only), rebuilt with an in-place refresh and when one
  breaks. Steep 1-stud pieces, corners, tiles and spikes have none: the
  step under them is the collider.
- **Checks**: `edge_slopes_probe` (a shot down into a gentle slope finds it;
  the collider has a wedge a walkable piece, 90-99; breaking one takes that
  one piece out of the next bake and the collider; an empty list brings it
  back) and the windowed `--gate=details` (in the scene: a ray down stops on
  the ramp at the slope's height, 0.235 m; `_world_hit` breaks it; the ray
  then reaches the ground; the save writes the list).
- **Open**: drops and placing -- done in 14.6.

### 14.5 Streaming before memory (2026-12-02)

`MultiMeshCopies.drop` on a tile's first fill (TerrainTile._add_instances)
let the engine's three CPU copies of each instance buffer go by turning the
MultiMesh's interpolation on and off -- which stalls the renderer. Quiet
A/B, the mine `--gate` (no other Godot, 55-59 C starts):

| first fill | instance step, worst a tile | static memory |
|---|---|---|
| drop (was) | 23.9 ms | 628 MB |
| no drop (now) | 0.7 ms | 699 MB |
| interpolation on before the fill, off after | 23.0 ms | 611 MB |
| drop for all but the detail layers | 22.8 ms | 635 MB |

The user: a steady frame rate and smooth streaming matter more than memory,
as long as the game's memory stays like Minecraft's (Java 2-4 GB at its
defaults). So the copies are kept (~70 MB). The refill's drop was taken out
before (edit-cells, aecbb78b).

### 14.6 Drops and placed pieces (2026-12-02)

The user's follow-ups to 14.4: a broken piece drops something; the player
can place pieces.

- **Items.** Each kind has a piece item (`content/base/data/items/
  pieces.json`, kind `piece`, `detail` = the DETAIL_KINDS node name):
  slope, gentle, curved, tall, steep tall, inside and outside corner,
  smooth tile (a shore's wet tile breaks as a tile), spike, side stud; and
  (14.8) shore plate, round plate, bracket, inverted inside and outside
  corner.
  `TerrainTile.DETAIL_ITEMS` maps a kind to its item.
- **Breaking by hand or tool** (MineBuilder LMB): a piece in front of the
  ground looked at (`MineWorld.detail_ray`, the tiles' own arrays, only on
  the click -- not every frame) is taken whole: survival puts its item in
  the inventory (what does not fit drops where it stood), creative gives
  nothing, as with blocks.
- **Breaking by a shot or blast**: a generated piece FALLS -- its own mesh as
  a body (`terrain_debris.gd spawn_piece`, the debris' cap of 160 and 7 s),
  dropping and tumbling from where it stood, not thrown (the user's
  2026-11-20 rule: what a shot destroys is not flung). A placed piece shot
  lands as its item instead (survival), so the player gets back what they
  put down.
- **Placing** (MineBuilder RMB with a piece, `_piece_frame`): in front of
  the step face looked at -- its back against the face, on the floor there
  (found up to 12 plates down) -- or on the top looked at, its high side
  away from the eye; corners open toward the eye; a spike stands on a top or
  hangs from a roof; a side stud stands out of any face. Coloured as the
  ground it is put against. Refused where a cell it fills is not air or a
  piece is already there.
- **The store** (C++, `BrickTerrain.place_detail` / `get_detail_placed` /
  `set_detail_placed`): by name (detail_key) and by tile; every bake of the
  tile (surface regions, deep sections, sections by region) pushes its
  placed pieces whose anchor (the middle of what it fills) is in the region
  and plates, while that cell is air and the one it stands on solid. A
  placement bumps the tile's detail serial (the regions' key) and refreshes
  the tile and the sections round it. Light, the broken check, ramps
  (gentle, curved and tall placed slopes get wedges), detail_hit and
  breaking all work on them as on generated ones. `remove_detail` returns
  2 for a placed piece (taken off the list, not put in the broken set).
- **Edits**: `terrain_edited` calls `take_placed_in(box)`: a placed piece
  whose cell an edit filled or whose floor it took leaves the list, its
  item dropped where it stood (survival).
- **Saved**: `<seed>_<hash>.placed_details` beside `.details` (16 floats a
  piece: kind, X, Y, Z, origin, colour). `.pieces` is the fallen ground's.
- **Checks**: `edge_slopes_probe` (fit on and off): a tile and a gentle slope
  placed on a top are in the next bake, the slope with its wedge and named
  by place_detail's key; the same piece twice is refused; the list
  round-trips; a block laid in a piece's cell takes it; breaking a placed
  piece takes it off the list; a broken piece makes a debris body.
  `--gate=details` (windowed): the shot piece fell as debris; a gentle
  slope put where it was by the builder's rule is baked with its ramp
  (0.235 m, as the generated one); the hand takes it (its item into a
  survival inventory, 0 -> 1); the save writes both lists.

### 14.7 The library knows its world: run order (2026-12-03)

Why jut cells depended on what ran before (14.3): the pattern library and its
calibration are made from the ground (12.5, 13.2), but nothing tied them to
the world they were made for. Every probe's `--fitted`
(`apply_fitted_flag`) turns the fit on BEFORE the probe sets its world
(`BrickTerrain.configure`, `set_generator(1)`, `reset_gen_params`): the
library was made on the classic field, where the calibration finds no sample
and gives none, and it stayed. So under `--fitted` the probes ran on
UNCALIBRATED pattern bricks -- not the game's (mine_world.gd sets the world
first) -- and juts, being chosen per pattern brick, came out elsewhere: 63
cells where a fresh set-up has 71, two of them in terrain_collapse_probe's
failing ceiling.

- **The fix** (terrain_fit.cpp): the fit keeps a key of the world -- seed,
  generator, the generator's settings (`world_key`, refreshed by
  `brick::fit_world_changed` from `BrickTerrain.configure`, `set_generator`,
  `set_gen_params`, `reset_gen_params`) -- and the key its library was made
  for. A library of another world is made again on first use
  (`world_library`, under a mutex; the thread making it reads the ground
  with no juts and no library). A calibration kept with another world is
  dropped first. A world change and back (reset, then the same settings)
  costs nothing. In the game the world is set before the fit, so nothing is
  remade during play.
- **Checks**: `jut_probe` "run order": the fit on first under another world
  (classic field, seed 7), then this one: the same cells as the fit set up
  after it, and the library calibrated. Before the fix: 63 against 71.
- **Probes that changed with it** (they now run on the game's bricks):
  `mine_world_probe` makes the library after its world set-up
  (`TerrainFit.get_calibration()`), not in its first timed bake (518 ms);
  its fitted bond check reads a third pair of courses (the calibrated bricks
  left 53 joints whole in the patch, the check wants over 60; 0 of 77 over
  each other). `terrain_collapse_probe`'s tall-brick check tries the shelf in
  the flat spot's four corners until one has a whole tall brick (the first
  corner has none with the calibrated library).
- **The ceiling check** (14.3's failing site, (-376, 219, -700)), now on the
  calibrated library: 79 cells fall without juts (8 on the uncalibrated
  one), 79 with juts at 0.3 too (154 before) -- under the limit of 100 both
  ways. The 79: 8 joined to nothing, the rest the stress solve on studs.
  Probes PASS with `--fitted`: jut, terrain_collapse, mine_world,
  terrain_bricks, terrain_audit, edge_slopes, fluid (79), terrain_nav,
  region_fit `--lookup`.

### 14.8 Shores, brackets, inverted corners (2026-12-03)

The handoff's follow-up 3: more kinds, each placed by the ground's shape
(never scattered), on its own layer, as generated only.

- **The kinds** (11-15 in `DetailKind`, the rows of 14.2's table):
  - **Shore plate** (ShorePlates): on a shore cell (land at the sea's or a
    lake's top course beside water), chosen in runs of 4 studs along the
    shore (3 runs in 10): a 1x2 studded plate from the cell's land edge, its
    far stud standing out over the water. Only where that water cell has no
    other land beside it, so two never cross (a cove's corner keeps its
    tiles). Mesh `PieceMeshes.shore_plate()` (bottom drawn: it is seen over
    the water).
  - **Round plate** (RoundPlates): a shore cell with no shore plate, 1 in 6:
    a 1x1 round plate with its stud, a pebble at the water.
    `detail_round_plate()` (not `round_plate()`, the water's piece).
  - The rest of the shore keeps its wet tile. The wet tint is all three's.
  - The shore's neighbour must be as generated too now (a pit dug to the
    sea's level beside the shore made the shore grow tiles before).
  - **Bracket** (Brackets): a cliff face standing 4+ courses over the
    ground in front (so never over a tall slope's three courses), a course
    clear over that ground: two face cells side by side in one course take
    a 1x2 bracket -- its plate down the face, the shelf at the course's top
    a stud out with its two studs up (LEGO's 1x2 - 1x2 hung by its plate).
    1 in 40 pairs; a pair starts on an even cell along the face, so two
    never overlap; never where a side stud is. The side stud's frame (Y out
    of the face, Z up), origin at the first cell's far edge. `bracket()`.
  - **Inverted corners** (SlopeCornersInvIn, SlopeCornersInvOut): under a
    cave roof (`place_voxel_details`, `roof_corner`), turned over as the
    roof slopes are (Y down, X and Z swapped where that would mirror it):
    a roof cell with one-course steps down on two sides, either run chosen,
    takes an inside corner instead of a slope; a roof cell with no step,
    whose two side cells each take a one-course roof slope toward the lower
    roof's corner diagonal from it, takes an outside corner so the turn is
    whole (the surface places outside corners first and forces the slopes;
    a cave has no `take` list, so it asks what the sides take instead).
    The surface corners' meshes.
- **Names.** `detail_key` keeps the kind's low 4 bits where they were and
  a fifth in bit 61, so 32 kinds fit and old keys (saved broken lists) are
  the same; the 16 kinds today still fit in the 4.
- **Light** (`detail_probe`): a shore plate reads at its land stud, a round
  plate as a tile, a bracket in front of its first face cell, the inverted
  corners as the corners (Y down: the course under the roof).
- **Placing** (MineBuilder `_piece_frame`): a shore plate on the top looked
  at, running away from the eye (only air asked for its far stud); a round
  plate as a tile; a bracket on the face looked at, its middle plate on the
  plate looked at, the second cell to the face's right; the inverted
  corners hung from the roof looked at, opening toward the eye. A sideways
  piece's support is now the cell one stud behind its anchor (the same
  cell as before for a side stud; a bracket's origin is at a cell edge).
- **Items** (pieces.json): piece_shore_plate, piece_round_plate,
  piece_bracket, piece_corner_inv_in, piece_corner_inv_out.
- **Checks**: `edge_slopes_probe` PASS fit off and on -- 11 tiles: 5 shore
  plates, 9 round plates, 7 brackets (fit on the same), each where its rule
  puts it (the shore plate's water beside no other land; both bracket cells
  on a face 4+ courses over the ground, a course clear); deep sections:
  1153 inverted inside and 254 outside corners, all under a roof with their
  steps one course down, turned (not mirrored), all in the cave's dark. A
  lake's shore pieces (tiles and both plates) all at its level beside it.
  `--gate=details` (windowed) PASS. Placing: the builder's frames for a
  shore plate, a round plate, a bracket (on a block's face) and both
  inverted corners (under a plate in the air) all stand.
- **GPU cost** (`--gate=gpu`, Ground detail Medium, editor closed, 2026-12-03,
  three runs): the "detail layer hidden" row on foot dGPU +0.04, +0.10,
  +0.66 ms (25 m up +0.01, +0.02, +0.37) -- hiding the layer saved nothing
  measurable, against 0.57 ms on 2026-11-30. NOT RELIABLE: every run had
  another chat's headless probes going (jut, collapse, audit, bricks), and
  rows that change nothing moved up to 0.9 ms. What is exact: the layer is
  30 draw calls on foot (0.30k -> 0.27k), as on 11-30, and under 0.01 M
  triangles; 25 m up, none. The shore and cliff kinds are rare (11 tiles: 5
  shore plates, 9 round plates, 7 brackets); the inverted corners are in
  caves (1407 under 11 tiles' deep sections).
- **GPU cost, retaken on a quiet machine** (2026-12-03 evening, main
  f296c7dc, jagged caves off, Ground detail Medium, test window 1280x720 at
  render scale 0.75): two clean `--gate=gpu` runs, each started at 46-47 C
  after 3 minutes with no Godot process, editor closed, nothing else
  running on foot (heat_sum: peak 83 and 85 C, never held back, 3.7 GB+
  free). "Detail layer hidden" on foot dGPU **-0.06 and -0.02 ms, mean
  -0.04 ms of a 5.1 ms GPU frame**; 25 m up -0.04 (the second run's 25 m
  rows overlapped another chat's headless probe: -0.11, not counted). The
  noise floor, rows that change nothing on foot (glow, FXAA, sea sheet,
  deep tier, split count), is +-0.07 ms: the layer, with its five new kinds,
  costs under 0.1 ms -- less than 14.2's 0.57 ms (2026-11-30), not more.
  The same runs put studs, tufts and pebbles at 0.38 and 0.36 ms (14.2:
  0.32), so the method reads as it did then; what changed since 11-30 is
  not this layer's draws (still 30 calls, 0.30k -> 0.27k, under 0.01 M
  triangles). Two earlier runs that evening were spoiled by other chats'
  windowed gates and probes (one at 178 MB free) and are not counted.

### 14.9 Brick-jagged caves (2026-12-03; OFF: the user, given +44 % a new tile)

The user's idea (2026-12-02), in place of the juts (14.3): the cave carving
itself follows the pattern bricks. A pattern brick on a cave's edge -- some
of its cells cave air, the rest wall -- that is mostly wall stays whole and
sticks out into the cave; one that is mostly air is cut out whole, leaving a
notch. On tall bricks the same rule gives the odd brick sticking up or down.
The juts' share, hook and setting are gone (`bricks.juts`, `--juts=`).

- **In `biome_cell`** (terrain_biomes.cpp), the one function every reader of
  the generator calls, as the juts were: a cell under the top course asks
  the fit's hook (`set_cave_hook`, `cave_brick` in terrain_fit.cpp) for the
  whole pattern brick over it (`PatternView::brick`: corner, bottom course,
  size). The brick's cells as the noise cuts them: cave air, wall, or
  neither. Any cell neither -- open air, the top course, the overhang band,
  the bedrock's band, sealed against the sea -- and the brick is left as
  the noise has it (no notch in the surface, a cliff or under the sea).
  Otherwise, with both cave and wall in it: fewer than half its cells cave,
  it stands whole (its cave cells take the ground's material there as if no
  cave were cut); more than half, it is cut out whole; half and half, either
  by the brick's hash. A function of the brick and the generator alone, so
  every cell of a brick (every course of a tall one) agrees, whoever asks.
- **Only ground as generated**: edits win as before (a brick sticking out
  dug away stays dug); a cut cell is air the way a cave's is.
- **The cost, kept down**: a thread keeps each brick's answer with all its
  cells' materials (8192 bricks; the cells are read once a brick, and a
  tile reads a brick's cells from several columns), the brick last found at
  each course (most cells skip the library and the hash), and the columns
  the rule reads (4096). The tile and section samplers lend the rule their
  own columns (`ColumnLoan`): without it each column was made twice. The hook
  checks one serial number for a new library instead of loading the shared
  pointer each cell. ~1.1 MB a worker thread.
- **Setting**: `bricks.jagged_caves` (false), `-- --jagged` / `-- --no-jagged`
  for a probe or a gate (`fit_top_flag`). In the calibration's file key (it
  changes the ground); the calibration samples the ground without it (the
  thread making the library gets no jagged caves, 14.7).
- **`TerrainFit.jag_at(x, course, z)`**: 1 a cell solid only because its
  brick sticks out, -1 air only because its brick was cut out, 0 as the
  noise has it.
- **Checks**: `jut_probe` (the file keeps the juts' name): off is off (no
  cell differs from the noise); on, in four cave boxes 793 cells stick out
  and 568 are cut, in 560 bricks, 71 of them tall; a filled cell was cave
  air, a cut one wall under the top course; every changed brick ends whole
  (all solid or all air, every course); one that stands was at most half
  air, one cut out at least half; `solid_at` sees all 1361; a brick dug away
  stays dug; the run-order check (14.7). Probes PASS with the setting off,
  on and the fit off: terrain_collapse, terrain_bricks, terrain_audit,
  edge_slopes, fluid (79), terrain_nav, mine_world; region_fit `--lookup`.
- **The cave ceilings** (terrain_collapse_probe, the user's limit of 100
  kept): with jagged caves one shot at each of 40 sampled ceilings brings
  down 1 cell at the most (79 without, 14.7).
- **Cost, quiet machine** (2026-12-03, editor closed, no other Godot, 72-77 C,
  not held back; `terrain_stream_bench_probe -- --fitted --sections`, three
  alternating pairs, each its own process):

| | a new tile, mean / median / worst | a deep section (3 under each tile), mean / median / worst |
|---|---|---|
| off | 13.2-13.3 / 13.4-14.2 / 22.3-23.3 ms | 5.9-6.0 / 5.0 / 13.2-13.8 ms |
| `--jagged` | 18.9-19.2 / 19.6-19.8 / 28.0-30.5 ms | 8.4-8.5 / 7.1-7.4 / 16.9-18.2 ms |

  +44 % a tile, +41 % a section. The generator's own work for a cell under
  the ground doubles (measured 230 cycles a cell off, ~450 on): each brick
  reads all its cells (1.15 cells read a cell asked, bricks reaching past a
  sample), the library's brick for half the cells, the columns past the
  sample's edge. Before the per-thread caches and the lent columns it was
  +75 %. Taken down further only by not asking per cell (a sampler that
  reads by brick): not done.
- **Pictures**: `--gate=cave -- --fitted` and `-- --fitted --jagged` (one
  windowed run each): the landing, then four views from the same spot down
  the cave's longest open runs, lit by a lamp at the eye, no HUD --
  `user://dev/mine_cave_view_<k>.png` and `..._jagged.png`; the gate prints
  the cells changed round the landing (49 x 49 studs, 16 courses: 189 stick
  out, 168 cut). With the setting on, whole bricks with their studs stand
  out of the floor and walls and the edges step by whole bricks; without
  it, the noise's cut.
- **Decided** (the user, 2026-12-03): left off at +44 % a new tile; mixed cave/surface bricks are left as the noise has
  them (a notch never opens the top course).

### 14.10 Does Ground detail stutter while moving? (2026-12-05)

The user felt the mine world run smoother with Ground detail Off. 14.8 put
the layer's GPU cost at under 0.1 ms. That gate stands still, so it never
measured the CPU side: making each new tile's detail nodes and uploading
their MultiMeshes as ground streams in.

**What Off skips.** The pieces are placed in the C++ tile bake, on a worker,
whatever the setting is (`_data` holds the buffers either way). Off
(`detail_scale` 0) only skips `_add_detail`: the main thread's node, MultiMesh
and `set_buffer` for each detail kind of each new tile. So Off can only save
main-thread time, never bake time.

**Runs.** `--gate=stop --stop-user-settings` with the user's view settings
(detail_tiles 2, cave_tiles 8, far_tiles 50, far_detail 2, sun_shadows 1),
Ground detail Medium (1) vs Off (3), in the order Medium, Off, Off, Medium.
Each run started at 43-49 C after 3 minutes with no Godot process (editor
closed, no other chat's runs). heat_sum: peak 74-80 C, never held back,
1.8-2.4 GB free at the least, driver memory steady at ~5.1 GB. Main
32eec706, test window 1280x720.

| run | detail | main mean | 90th | 99th ms | frames >33 ms | near missing mean/most |
|---|---|---|---|---|---|---|
| walk 1 | Medium | 3.17 | 4.30 | 11.99 | 0 | 1.3 / 48 |
| walk 2 | Off | 3.31 | 4.60 | 10.57 | 0 | 1.1 / 41 |
| walk 3 | Off | 2.99 | 4.10 | 8.88 | 0 | 1.0 / 48 |
| walk 4 | Medium | 3.00 | 4.16 | 9.48 | 0 | 1.0 / 48 |
| fly 1 | Medium | 5.74 | 10.69 | 19.34 | 0 | 9.3 / 52 |
| fly 2 | Off | 5.50 | 10.19 | 16.90 | 0 | 9.6 / 51 |
| fly 3 | Off | 5.49 | 10.15 | 16.87 | 0 | 9.1 / 49 |
| fly 4 | Medium | 5.83 | 10.91 | 18.32 | 0 | 9.4 / 53 |

The walk is `--walk` (15 s at 6 m/s, ~63 new tiles). The flight is the default
(8 s at 50 m/s, ~650 tiles built). Frame mean is 16.66-16.86 ms in every run
(vsync), and the 8 s after stopping peak at 22-25 ms a second in all eight.
The one exception is walk 1's first second: 219 ms, all draw, not seen in
walk 4.

- **Walking: no difference.** Medium 3.09 ms mean (both runs averaged), Off
  3.15. The order of the runs moves the 99th percentile (12.0 and 10.6 first,
  8.9 and 9.5 later) more than the setting does. No hitch either way.
- **Flying at 50 m/s: a small, steady cost.** Medium 5.79 ms mean, Off 5.50
  (+0.3 ms). 90th +0.6 ms, 99th +1.9 ms (18.8 vs 16.9). Both pairs agree
  despite the order. Still no frame over 33 ms, and as many near tiles
  missing.
- **Which step: none stands out.** The instance steps line (worst ms per
  kind and step, `TerrainTile.instance_ms`) has no detail kind over 0.1 ms
  in a single alloc, node or buffer step (Slopes, SlopesLong, corners,
  spikes), and no step at all over 3 ms. The near tier's worst `inst` is 0.5-0.6 ms
  on Medium and 0.3 ms Off. The cost is many small per-kind node and
  MultiMesh makes, about a dozen kinds a tile, spread over the frames. At
  ~80 tiles a second it adds up to 0.3 ms. At a walk's ~4 tiles a second it
  is too small to measure.

**Answer.** At a player's pace, Ground detail costs no measurable main-thread
time and causes no hitches. Only flying across new ground at 50 m/s does it
add ~0.3 ms mean (1.9 ms at the 99th percentile), and even then no frame goes
long. The smoother feel with it Off is not shown by these runs. If the user
still feels it, the next step is the play test (F4 in play, ~15 s walking
with Ground detail Medium, then Off, `user://dev/metrics_log.txt`): their
own scene, settings and machine state. If a fix is wanted for fast flight,
the place is merging the detail kinds' nodes per tile (one MultiMesh per mesh
family), a separate task.

(The `instance steps` line used to sort tallies, " n", " count" and so on,
together with the worst-ms keys, so its top 10 were all tallies. It now lists
only the ms keys, plus any step over 3 ms.)

### 14.11 Tried: detail only within its reach (2026-12-07; NOT kept)

14.10's flight cost (+0.3 ms mean on Medium) came from making each new
tile's detail nodes. The tried fix (branch commit 87b86731, reverted in
08538ae7): the layer got its own ring round the camera, sized from its
reach (30 m x Ground detail + RANGE_FADE: Medium 2 tiles, Low 1), instead
of the scatter's 3. Tiles in the outer ring had made detail nodes that were
never drawn. `-- --detail-all` kept the old way for the A/B.

Same build, flight (`--gate=stop`, 50 m/s, the user's settings, Ground
detail Medium), in the order old, new, new, old. Each run started at
39-49 C after 3 quiet minutes, editor closed, no other Godot. heat_sum:
peak 81-87 C, never held back, 3.4 GB+ free.

| run | way | main mean | 90th | 99th ms | frames >33 ms |
|---|---|---|---|---|---|
| 1 | old | 6.09 | 11.66 | 20.06 | 0 |
| 2 | ring | 6.11 | 11.31 | 22.01 | 0 |
| 3 | ring | 5.86 | 11.05 | 21.43 | 0 |
| 4 | old | 5.84 | 10.72 | 19.69 | 1 (44 ms, all draw) |

- **No gain.** Mean 5.99 with the ring against 5.97 old. In straight flight
  the ring only drops 2 of 7 columns of tiles (about 30 % of a 0.3 ms
  cost, ~0.1 ms), which is below the run-to-run noise (0.25 ms).
- **The 99th percentile got worse,** +1.8 ms in both ring runs (21.7 vs
  19.9). When the camera crosses into a new tile, a whole row of tiles enters
  the ring in that frame and makes its detail nodes at once, outside the
  streamer's per-frame budget. The old way made them inside it, in
  `add_instances`.
- **Kept as it was.** 0.3 ms at 50 m/s, with no frame over 33 ms (14.10),
  is not worth more here. A later fix would have to keep the work inside the
  streamer's budget, for example by queueing ring changes into the instances phase,
  not making them in the ring loop.

### 14.12 Detail from a queue, none while fast, shared corner nodes (2026-12-07)

Four changes, together:

1. **Queued, nearest first.** In the mine world (`TerrainTile.detail_queue_on`)
   a tile no longer makes its detail nodes where they are asked for: in
   `add_instances`, on a ring change, on a Ground detail change, or after an
   edit's refill. It joins a queue (`_want_details`). Each frame
   `MineWorld._detail_step` drains it (`TerrainTile.drain_details`), nearest
   tile first, for up to 0.3 ms (`DETAIL_BUDGET_US`, at least one tile). This
   fixes what sank 14.11: a ring change no longer makes a whole row at once.
2. **None while fast.** Above 20 m/s (`DETAIL_DEFER_MPS`; back under 15)
   nothing drains: a piece 20 m away is passed before it is seen. Waiting
   tiles that left the ring, were rebuilt or were freed are pruned while
   fast (`prune_details`, past 256 entries).
3. **14.11's ring, kept now that it is queued.** `TerrainStreamer.detail_radius`
   (Medium 2 tiles, Low 1, High the scatter's 3). Off is -2: the nodes go back
   to the pool, not just hidden.
4. **Inverted corners in the upright corners' node** (`DETAIL_GUESTS`: same
   mesh, same range). The guest's instances follow the host's in one
   MultiMesh (`_detail_buffer`). Arrays, hits, breaking and save keys stay
   per kind; `break_detail` finds a guest at the host's count plus its index.
   That is one node fewer per cave section that has them. edge_slopes_probe
   checks it ("shared corner node"). Detail tiles and shore tiles share a
   mesh but not a range (18 m vs 30 m), so they stay apart.

`-- --detail-old`: none of 1-3 (made where asked, every scatter tile), for
A/B. The stop gate prints the detail nodes made while moving, the tiles
drained, the tiles waiting at the stop, and the same after the 8 s still.

**Measured** (main 994a78d7 + this; flight 50 m/s, the user's settings,
Ground detail Medium; old, new, new, old; each started at 39-44 C after 3
quiet minutes, no other Godot, editor closed; heat_sum peak 84-88 C, never
held back, 2.5 GB+ free). Main has since turned the jagged surface and
cliffs on, so the baseline is higher than 14.10's.

| run | way | main mean | 90th | 99th ms | frames >33 ms | detail nodes made moving / after the stop |
|---|---|---|---|---|---|---|
| 1 | old | 7.55 | 13.63 | 28.35 | 7 | 1705 / 1845 in all |
| 2 | new | 6.48 | 11.17 | 20.87 | 0 | 0 (317 waiting) / 178 |
| 3 | new | 6.61 | 11.59 | 24.65 | 4 | 0 (85 waiting, pruned) / 178 |
| 4 | old | 6.70 | 12.48 | 24.69 | 2 | 1808 / 1839 in all |

- **-0.6 ms mean** (6.55 vs 7.13), -1.7 ms at the 90th, -3.8 ms at the 99th.
  That is more than 14.10's 0.3 ms: today's ground has more pieces (cliff
  brackets).
- The frames over 33 ms in both ways are the deep tier's (40-46 ms in its
  column), not the detail's.
- **After the stop:** the queue empties within the first second (178 nodes,
  92-128 tiles). The first second's worst frame is 41.5 and 73.7 ms new
  against 64.7 and 48.9 old, both dominated by the same deep and near work;
  seconds 2-8 are the same either way (22-23 ms worst).
- Run 3 had the pruning, run 2 did not: it only changes how many entries wait.
- **Not measured: a walk.** The walk check was stopped by Claude Code for
  low memory before it started. A walk is under 20 m/s, so it drains every
  frame, the same path as after the stop. 14.10's walk showed no detail cost
  to lose.
- **The walk, measured 2026-12-09** (bc-viewperf): `--gate=stop --walk
  --stop-user-settings --view-ground_detail=1`, new / old / old / new, one run
  per command, each started under 80 C (64, 78, 79, 66 C) with no other Godot.
  Frames over 25 ms while walking: 24, 21, 27, 28; after the stop the worst
  frame 23.8, 25.1, 24.4, 28.0 ms and the mean 16.65 ms all four; GPU median
  10.1-10.2 ms. Detail nodes made 963 / 952 new, 1136 old. So on a walk the
  queue neither costs nor saves frames (as expected: it drains every frame);
  it makes ~15% fewer nodes. Kept.

Option 4 (no nodes at all): Docs/HandoffDetailNodes.md -- not recommended
for now.

### 14.13 Ramps that follow the land: a look test (2026-12-31; OFF, `-- --ramps`)

The user asked whether the terrain test should go to an SDF, as Brickadia's
new terrain looks. It is not one up close: voxels, turned into bricks and
ramps near the player and a smooth surface-nets mesh far off (their Devlog
9; their first prototype was an SDF raymarcher, dropped for its look near
to). So: the same voxels, with ramps as part of how a hillside is laid.

`BrickTerrain.set_ramps` (off; only the mine world asks for it, by
`-- --ramps`; needs the edge slopes on; in the region cache's key) puts these
in place of the SURFACE's edge slopes and corners. The caves keep theirs.

- **Every step of 1 to 3 courses** has a ramp, as long as the level ground in
  front of it but for the outer row: up to 4 studs for one course, 2 for two,
  1 for three. Ground longer than that is the hill's foot: 2 studs at most.
  The least over 2 cells either way along the step.
- **Studs** (the user, 2026-12-31: "add studs"). The outer row of each level
  stays flat and studded, as a slope brick's does. Steep ground (a stud a
  course) has no such row: there one course in three is left a plain studded
  step, which one shifting from place to place by a slow noise, so the steps
  run a way along the hill and stop. One in two was tried: hardly more studs
  to see, and a staircase again.
- **No studs under a ramp** (a slope keeps its own, for when it breaks): one
  showed through the front of a 4-stud ramp. They must come back with breaking.
- **Outside corners** as deep as the shorter of the two ramps they join.
  **Inside corners** are the two ramps crossing: no piece of their own.
- **Heights only**, read up to 12 cells out, so a ramp may cross a tile's
  edge and both tiles know of it. None starts at, or counts as level, a
  column that was dug or built on, as far as the tile's own sample reaches;
  past it (2 cells) an edit is not seen as one.
- **Drawn only** (`TerrainTile.RAMP_LAYERS`, apart from `DETAIL_KINDS`): no
  collision, hits, breaking or items. You walk on the steps under them.
- Drawn to 42 m at Medium (the slopes: 21 m); past the near tiles the steps
  come back.

Pictures: `--gate=ramps --seed=7` with and without `--ramps`
(tools/shots/ramps_gate.gd): the same hillside from four places. That
hillside's middle tile: 523 ramps and 66 corners, against 77 slopes and 22
corners. The gate also counts the studs showing and fails (`FAIL`) on one
under a ramp, over the 5 x 5 tiles round the hill:

| Studs showing | No ramps | Ramps, no studs kept | Now |
|---|---|---|---|
| The hill's tile | 839 | 187 | 306 |
| 25 tiles round it | 20 648 | 10 371 | 12 303 |

**Seen in them**: the hill reads as a slope, with studded ledges along it;
the brick sides show again at those ledges only.
**The user, 2027-01-01: not sold on ramps.** They stay off; the land itself
is smoothed instead (TerrainGen2.md 32). **Open**, if it is wanted: collision, breaking
and items; inside corners as pieces (two ramps in one cell is not a legal
build); the change to steps at the near tiles' edge.

**Cost (2026-12-31**, BEFORE the studs were kept; 1280x720, the user's video settings, flat out, debug
library, editor closed): small. `--gate=ramps --ab` and `--ab=on` switch ramps
inside one run, 6 one-second windows a side over the two (medians; p10 is a
window's undisturbed frames, as other chats' runs came and went):

| View | Frame p10, off -> on | GPU, off -> on | Draws, off -> on |
|---|---|---|---|
| foot | 1.97 -> 2.10 ms | 1.28 -> 1.34 ms | 479 -> 619 |
| close | 1.89 -> 1.97 ms | 1.61 -> 1.68 ms | 517 -> 658 |
| along | 2.39 -> 2.43 ms | 2.10 -> 2.16 ms | 667 -> 806 |
| hill | 1.90 -> 2.01 ms | 1.57 -> 1.57 ms | 590 -> 751 |

- So 0.04 to 0.14 ms a frame (2 to 7 %), mostly the CPU's: some 140 to 160
  more draw calls (a layer a tile for each ramp size), 0.05 to 0.07 M triangles.
- A tile takes about 0.5 ms longer to build (6.0 -> 6.6 ms, on workers in
  play). Memory: +15 MB, video memory +1 MB.
- Walking 120 m of new ground at 8 m/s (`--cost`, whole runs; the three that
  read as undisturbed): median 2.00 -> 2.06 and 2.07 ms, p99 5.5 -> 5.9 and
  6.1 ms. Over all 14 runs 3 or 4 frames passed 16.7 ms with ramps off, 4 or 5
  with them on; the worst averaged 31.5 -> 33.3 ms. Those hitches are there
  without ramps; most of those runs had other load, so the difference is only
  a hint.
- Not in it: collision, hits and breaking, which ramps do not have yet.
- **With the studs kept: frame times not measured.** Two runs were taken with
  2 to 18 other Godot processes going and mean nothing. What does not depend
  on load: the draw calls are as in the table (+140 to +153), and the
  triangles are now 0.04 to 0.07 M FEWER than without ramps (no studs are
  drawn under them), where they were as many more.

## 15. The running bond and the brick-jagged surface (2026-12-04; both OFF)

The user's plan of 2026-12-03 after 13.4 (most bricks up close look 1x1 and
1x2; half the bricks drawn are pieces of a pattern brick the ground cut):
a regular bond in place of the quota library, and a surface cut along whole
bricks the way the jagged caves cut caves (14.9). Both are settings, off
until the user picks; heights are NOT quantised to a 2 x 2 grid.

### 15.1 The running bond (`bricks.bond = "running"`; `-- --running`)

- **`build_running`** (terrain_fit.cpp) lays the library instead of fitting
  it: each course of a pattern is rows of 2-stud-deep bricks -- 2x4 mostly,
  the odd 2x2 and 2x6 (`bond_shapes`, by count 70 / 15 / 15) -- on even studs
  of its course's 16 x 16 square. Even layers' rows run along x, odd layers'
  along z (a cliff face shows three courses of long sides, then three of
  ends). Rows side by side in a course never share a seam (a running bond
  seen from above).
- **No seam on a seam, by construction.** Odd courses' squares are still
  shifted 7 studs (`offset`), an ODD number: every seam of a course lies on
  odd studs of the course under and over it, so with even-sized bricks no
  seam ever stands on a seam and every brick holds bricks of two rows under
  it. (The plan's "each course offset 2 studs" with every course on even
  studs would stack every row's long seam on the one under it -- about half
  of all joints, more than the quota library's 434 a 1000.) The faces'
  seams step one stud a course (a raking bond), not half a brick.
- One band, no tall bricks, **no calibration** (the world's first set-up
  1-2 ms against ~1.5 s, nothing written to `.bricks`). Cut bricks are split
  into 2x6 / 2x4 / 2x2, then 1x2 / 1x1 where nothing even fits.
- `PatternView::brick` / `rect` / `split` and every reader are unchanged:
  it is another library.

### 15.2 The brick-jagged surface (`bricks.jagged_surface`; `-- --jagged-surface`)

- **In the generator** (terrain_biomes.cpp), through the jagged caves' hook
  shape (`set_surface_hook`, the same `cave_brick` in terrain_fit.cpp): for a
  pattern brick the noise's top crosses, the brick is ground whole if most of
  its cells are under the line, air whole if most are over it (half and half
  by the brick's hash). A function of the brick and the noise's tops alone.
- **Columns outside the overhang band**: `biome_column`'s `sb` becomes the
  highest course its bricks say is ground (up to 6 courses over the noise's
  top, two empty courses ending the search; down to 24 under it). Every
  reader -- tiles, `surface_plate`, `generated_top`, the water, the collapse
  survey, `solid_at` -- asks `biome_column`, so all agree. Everything under
  the new top is ground: a brick said to be air under one said to be ground
  keeps a cell or two rather than leave a hole under a brick.
- **The overhang band** (cliffs, mountain flanks: 3D noise, not a column)
  is the rule's cell by cell in `biome_cell`, as the caves': a band cell is
  ground or air by its brick's answer, its material the top's where the cell
  over it is air by the rule. Bricks may stand up to 3 courses over a band
  column's own top (`bound_p` raised to match).
- **Lake bowls** and any brick touching one keep the noise's top (a lowered
  rim would let the lake out).
- **Caves and the sea's seal go by the noise's top** (`BColumn.sb_raw`), so
  turning the surface on moves no cave. The pattern library's depth bands go
  by it too (`smooth_top`): the surface asks those bricks for its own top.
- **Edits win**, as for caves. In the calibration's file key (it is in the
  fill); the calibration samples the noise's ground (no hook on the thread
  making the library).
- `TerrainFit.surface_at(x, z)`: (noise's top, the game's top, band half
  height).

### 15.3 Measured: the split (brick_split_probe, seed 424242, 8 tiles)

Eight surface tiles of seed 424242 (mostly snowy mountain flanks: the
overhang band and caves under them), every brick a tile draws a face of.
"Surface": within two courses of its column's top; "under": cave walls and
overhangs. A piece: a drawn brick that is not its whole pattern brick.

| | today (quota) | running | jagged surface | running + jagged surface | + jagged caves (14.9) |
|---|---|---|---|---|---|
| bricks drawn a tile | 1213 | 1094 (-10 %) | 1197 | 1117 (-8 %) | 971 (-20 %) |
| triangles a tile | 4120 | 3835 (-7 %) | 4089 | 3908 (-5 %) | 4024 |
| one stud wide (ends read 1x1) | 68 % | 47 % | 65 % | 47 % | 21 % |
| pieces, all bricks drawn | 51 % | 66 % | 48 % | 66 % | 31 % |
| pieces at the surface | 54 % | 74 % | 45 % | 72 % | 72 % |
| pieces under (caves) | 49 % | 63 % | 49 % | 63 % | 3 % |
| surface 1x1 / 1x2 by count | 26 / 32 % | 22 / 26 % | 20 / 31 % | 17 / 32 % | 17 / 32 % |
| surface by area: 2x4 / 2x2 / 1x1 | 29 / 18 / 9 % | 58 / 23 / 5 % | 33 / 19 / 6 % | 60 / 20 / 4 % | 60 / 20 / 4 % |
| why surface pieces: air in it / top course + under | 1114 / 443 | 1228 / 483 | 404 / 733 | 471 / 1297 | 471 / 1297 |

The ground's stacked seams (region_fit_probe, the shipped settings, 3
areas): **running bond 4.7 a 1000 joints** (old pattern 3.1, quota library
434.5); bricks a tile 11,791 against 16,126 (-27 %), 7.15 cells a brick
against 4.84, 1x1 3.3 % against 11.3 %, joints a brick 14.0 against 9.2.
Its library: 2x4 61 %, 2x2 22 %, 2x6 17 % by count (rows ending on the
square's edge make the 2x2s).

What the numbers say:
- **The running bond** makes bricks bigger and wider (2x4 holds 58-60 % of
  the surface's area against 29 %; one-stud-wide 47 % against 68 %) and
  takes the seams off each other, but MORE of what is drawn is a piece:
  every even brick a step or cave wall cuts at an odd stud leaves 1-wide
  pieces.
- **The jagged surface** does what it says where the ground is a column:
  in jut_probe's 48 tiles every one of 407 (quota) / 168 (running) bricks
  the top line crosses ends whole, and pieces with air in them at the
  surface fall by 62 % (1114 -> 404). But on this seed only ~1 % of columns
  move (most of the relief is overhang band, done cell by cell), and the
  pieces it removes come back as **tread pieces**: a brick under a step
  holds the lower column's top cells and cells under the brick above; the
  top course is packed apart from the body (12.3, 13.3: a top brick holds
  one column class), so that brick is split along the riser (443 -> 733,
  483 -> 1297). The tread piece's cut runs under the riser of the brick
  above, so it is out of sight, but the piece is drawn and breaks alone.
- **Cave walls** are the jagged caves' (14.9): with them on as well, under
  the surface 97 % of drawn bricks are whole and one-stud-wide falls to
  21 % of all bricks.
- So at the surface the next lever was the top course: a pattern brick
  whole across a step. Built the next day (15.8).

### 15.4 Checks

Headless, each in its own process, settings off (fit off), `--fitted`,
`--fitted --running`, `--fitted --jagged-surface`, `--fitted --running
--jagged-surface`:

| probe | off | fitted | running | jagged surface | both |
|---|---|---|---|---|---|
| terrain_bricks | PASS | PASS | PASS | PASS | PASS |
| terrain_audit | PASS | PASS | PASS | PASS | PASS |
| terrain_collapse | PASS | PASS | PASS (a) | PASS | 2 FAIL (b) |
| edge_slopes | PASS | PASS | PASS | PASS | 1 FAIL (c) |
| fluid | PASS | PASS | PASS | PASS | PASS |
| terrain_nav | PASS | PASS | PASS | PASS | PASS |
| mine_world | PASS | PASS | PASS | timing (d) | timing (d) |
| jut_probe (+ surface checks) | PASS | PASS | PASS | PASS | PASS |

region_fit `--lookup`: PASS with today's fill and with `--running
--jagged-surface` (every cell of every pattern brick names it).

- (a) terrain_collapse's "tall bricks never split between courses" has
  nothing to measure under the running bond (no tall bricks): it now says so
  instead of failing (0 of 0).
- (b) With both on, the probe's "flat spot" (first spot flat at every third
  stud) moves: the rule moved 6 columns of the old one (-706, -633) by a
  course. At the new one (-706, -544; its 28 x 30 studs untouched by the
  rule) the dirt arm holds at the stone arm's strength (5.098 both, so "a
  dirt arm needs stronger studs" fails) and the shelf test lets 16 courses
  of the pit's walls go. The site, not the generator: reported to the
  collapse chats' side, their probe and solver unchanged.
- (c) edge_slopes "brackets occur on the surface": 0 with both on (7 with
  today's fill, 6 jagged alone, 7 running alone). A bracket is 1 in 40 face
  pairs where the face stands 4 courses over the column in front; the band's
  whole bricks sticking out of faces raise those fronts. Every other detail
  kind lands as before; slopes 1013 -> 964, inverted corners and shore
  plates up (more whole-brick steps).
- (d) mine_world "the pass costs under 50 % of a tile's bake": 52 % / 51 %
  with the jagged surface (45 % off), with other chats' benches running:
  see the cost below.

The collapse and breaking (terrain_collapse_probe, `--fitted`):

| | today | running | jagged surface | both |
|---|---|---|---|---|
| arm survey: bricks / ms | 828 / 37.7 | 586 / 39.1 | 822 / 33.3 | 576 / 41.1 |
| long arm survey: bricks / ms | 8435 / 104 | 5761 / 102 | 8275 / 123 | 5409 / 113 |
| real cave ceilings, one shot, most cells down (limit 100) | 79 | 12 | 76 | 12 |

### 15.5 Cost

Quiet machine (2026-12-04 01:14-01:18, editor closed, no other Godot, each
run started under 75 C, none held back), `terrain_stream_bench_probe --
--fitted --sections`, each run its own process, three alternating rounds
(the jagged rows twice more after a change that did nothing, since
reverted: the same numbers):

| | a new tile: mean / median / worst | a deep section: mean / median / worst | world set-up |
|---|---|---|---|
| today | 12.4-12.6 / 13.0-13.3 / 20.0-20.8 ms | 5.5-5.7 / 4.4-4.7 / 11.4-15.5 ms | ~1.05 s (calibration 0.88 + library 0.18) |
| running | 12.5-12.7 / 12.9-13.1 / 20.4-21.1 | 5.5-5.6 / 4.4-4.7 / 11.6-14.7 | **1 ms** |
| jagged surface | 14.1-14.4 / 14.7-15.0 / 26.4-27.1 | 5.7 / 4.6-4.7 / 11.8-17.6 | ~1.05 s |
| running + jagged surface | 14.3-14.4 / 14.2-14.5 / 33.6-36.7 | 5.6-5.7 / 4.6-4.7 / 11.2-12.4 | 1 ms |

- **The running bond costs nothing a tile** and saves the calibration (a
  world's first load ~1 s sooner, nothing kept in `.bricks`).
- **The jagged surface: +14 % a new tile** (+1.8 ms), the deep sections as
  before (caves untouched). The worst tile +30 % alone, +70 % with the
  running bond (one mountain tile; not taken further: a cheaper re-read of
  the band's cells and a 4x bigger brick memo changed nothing). The sky
  light's pass costs 8.3 ms of a 16.9 ms bake against 6.3 of 14.6
  (mine_world_probe's limit is half: 49 %, quiet).
- Memory: ~460 KB a worker thread for the surface's kept columns and
  bricks, made only once it is on.

### 15.6 Pictures

Windowed, one at a time, each its own process (peaks 77-97 C, none held
back). `--gate=look` with each setting: on the flat ground the running bond
lays rows of 2x4s where today's mix shows 1x2s and 1x1s; with the jagged
surface the steps' outlines change to whole bricks (the edge slopes cover
most of them). `--gate=cave`: today's and the running bond's cave walls look
alike (chopped by the noise either way; the jagged caves are what changes
them, 14.9). Kept in the session's notes, not the repo.

### 15.7 What it changes for breaking and collapse

- **Bigger bricks**: a running-bond brick holds 7.2 cells against 4.8, so
  one shot takes ~1.5 x the ground, and a group let go falls as fewer,
  chunkier pieces (fewer bricks for the survey: -30 % on the arms; the
  solve's time is the same, it is the tops' walk).
- **Stronger ground**: no seam on a seam, every brick on bricks of two rows;
  cave ceilings let go of 12 cells at the most against 79.
- **The jagged surface** leaves the solver alone: whole bricks at the top
  of column ground, the band's bricks whole or gone; tread pieces still
  break alone (15.3).

### 15.8 A brick across a step stays whole (2026-12-04; with the jagged surface)

The user's go-ahead after 15.3: the tread pieces were the surface's largest
cause of pieces once the top line followed whole bricks.

- **`brick::step_brick`** (brick_terrain.cpp): the pattern brick over a top
  cell, when it is one course tall and holds both columns whose top course
  this is and columns covered by the course over it (the foot of a step);
  every cell as generated (no edit from this course to the course over its
  column's top, nothing placed), bond ground, the top cells one generated
  material, and no medium brick past `medium_max` (grass on a 2x6: the body
  splits those anyway). Only with the bond's top course (the mine world's
  look) and the jagged surface (`fit_whole_steps`). Kept per brick in the
  caller's memo.
- **The drawing**: the top pack's pieces of such a brick carry the brick's
  whole outline (`emit`'s brick rectangle, as for a brick across a tile
  edge); `BondView::group` takes its top cells as the body's, so the body's
  rectangle for its covered cells is the whole brick; the overlay keys both
  by corner and course, so they are ONE overlay brick. No second-course
  plate is laid on it (it would cover the outline under the course above).
- **Breaking**: `find_brick_cell` and the pickaxe's `find_bricks` take it as
  one course-high bond brick, hit on a top or a covered cell
  (`top_brick_runs`).
- **The collapse survey**: a top column whose piece's outline holds a column
  with a higher top is the bond's (`stepcol`): its top cells are not a top
  piece, and the body lays the brick as one body.
- **Found on the way**: `TerrainFit.configure` with the fit already on now
  bumps the field version. Kept tiles, packs and generated tops were the
  old settings' -- turning the jagged caves or surface on or off in a
  running session kept the old ground's caches.

**Measured** (brick_split_probe, the same 8 tiles; 15.3's numbers before):

| | jagged surface (quota) | running + jagged surface | + jagged caves |
|---|---|---|---|
| bricks drawn a tile | 1164 (1197) | 1028 (1117) | 882 (971) |
| triangles a tile | 3986 (4089) | 3692 (3908) | 3808 (4024) |
| one stud wide, all bricks | 62 % (65) | 38 % (47) | **7 %** (21) |
| one stud wide at the surface | 55 % (65) | **17 %** (49) | 17 % |
| pieces at the surface | 28 % (45) | 41 % (72) | 41 % |
| pieces, all bricks drawn | 44 % (48) | 55 % (66) | **15 %** (31) |
| surface by area: 2x4 / 2x2 / 1x1 | 40 / 21 / 3 % | **77 / 17 / 1 %** | 78 / 17 / 1 % |
| tread pieces ("top + under") | 208 (733) | 335 (1297) | 335 |

Against today's fill (15.3: 54 % of the surface's bricks pieces, 72 % one
stud wide there), the running bond with the jagged surface draws 15 % fewer
bricks and 10 % fewer triangles, and its surface is three quarters 2x4 by
area. What is still cut at the surface: tread bricks that are 2x6 of grass
or hold two top materials, plates and colour classes of the top course, and
the overhang band (cut cell by cell, its fronts uneven).

**Checks**: jut_probe's surface section now runs on the bond's top course
and adds: 60 bricks across a step (8 cells at most, one top material) each
break as ONE brick, this course only, hit on a top cell or a covered cell
(60 of 60, quota and running). All probes as in 15.4 (off, fitted, running,
jagged surface: PASS; terrain_bricks PASS with both on -- the laid plate on
a step brick overlapped the course above until left off); the same three
with both on: terrain_collapse's moved site (b), edge_slopes' brackets (c),
mine_world's timing line (d). terrain_collapse with both on: cave ceilings
the most 12 cells, the long arm's survey 5201 bricks (8435 today).

**Cost** (`terrain_stream_bench_probe -- --fitted --sections`, three
alternating rounds, 2026-12-04 15:21-15:43, editor closed, no other Godot
running except once: round 1 with both on had another Godot start during it).
A new tile, mean / worst:

| | round 1 | round 2 | round 3 |
|---|---|---|---|
| today | 13.3 / 24.8 ms | 14.5 / 27.0 | 13.0 / 21.2 |
| jagged surface | 15.9 / 30.3 | 15.1 / 27.7 | 15.3 / 27.9 |
| running + jagged surface | 16.1 / 38.5 (overlapped) | 15.0 / 34.5 | 14.9 / 34.2 |

The jagged surface costs about +12 % a tile; with the running bond about
+10 % mean but the worst tile +50-60 % (~35 ms against ~22). That worst
tile is unexplained: a cheaper re-read of band cells and a 4x bigger brick
memo changed nothing. Deep sections 5.8-6.3 ms in all.

**Pictures**: `--gate=look -- --running --jagged-surface` against today's
(the session notes' bond-pictures/look_steps.png): rows of whole 2x4s on
the flats, steps along whole bricks, few small pieces left at the treads.


### 15.9 The running bond on by default; the worst tile found (2026-12-06)

**Running bond by default** (`bricks.bond = "running"`, the user's pick;
`-- --quota` for the old fitted library). Probes need `-- --fitted` to
take the fit at all: with it, terrain_bricks, terrain_audit, jut,
edge_slopes, terrain_collapse, mine_world, terrain_nav and fluid all PASS
on the running bond (terrain_nav's kept-sections line 168-217 ms of 400 in
an A/B with quota; a 622 ms fail came from a clocked-down CPU).

**The worst tile** (15.8's unexplained ~35 ms with both on):
`terrain_stream_bench_probe -- --stages` prints build_tile's stages for
the five worst tiles. The worst was `pack` 24-28 ms, and 25 ms of it
`generated_top`: the fitted top course asks it for columns of neighbour
tiles not baked yet, and it made that whole tile's generated cells twice,
the second time every course between the tile's lowest and highest top,
to read one material a column. On steep ground with the jagged surface
(each band cell a pattern brick judged) that is ~100 courses x 1024
columns. `brick::generated_tops` now walks each column down to its top
once and takes the cell that ends the walk (the kept sample's when there
is one); checked equal to the old path on every tile the bench builds.

**Cost** after it (three alternating rounds, 2026-12-06 10:56-10:57, editor
closed, no other Godot; peak 88 C, not held back). A new tile, mean / worst:

| | round 1 | round 2 | round 3 |
|---|---|---|---|
| quota | 12.9 / 22.6 ms | 12.7 / 24.0 | 12.6 / 22.8 |
| running | 12.7 / 24.3 | 12.7 / 21.6 | 12.4 / 23.9 |
| running + jagged surface | 14.2 / 23.6 | 14.2 / 26.2 | 14.0 / 27.5 |

The jagged surface now costs ~+12 % mean and its worst tile is today's
(was +50-60 %). Deep sections 6.0-6.2 ms in all. Tile bakes run on the
worker pool at low priority (terrain_streamer.gd), so a slow tile delays
when it shows, not a frame.

**Brackets with the jagged surface** (edge_slopes "brackets occur", 0):
the bracket rule is right -- one in 40 face pairs a course, on face cells
that are solid. The candidates are as many as without it (~800 pairs in
the probe's bakes), but most jagged cliff faces are not solid: the top
brick hangs over long runs of air, or the face alternates solid and air
course by course in the overhang band (`#.#.#.` down a column). 2
brackets in all the probe's bakes (11 without it). Open: whether the
overhang band should be that lacy -- the user to look first.

### 15.10 Jagged cliffs, brackets, and the collapse probe's checks (2026-12-06)

**Pictures** (`--gate=cliff`, tools/shots/cliff_gate.gd: of the cliffs near
the spawn found with the jagged surface off, the one it changes most;
`--cliff-at=74,-1345,0,-1` for the same spot again). Off: a clean stone
ravine wall. On, before this: the wall a jumble of green stairs.

What the jagged surface does to a cliff face (cross-sections through it,
headless): the face is **toothed** -- each course's pattern bricks stand a
stud out of it or are cut a stud back, alternate courses differing (the
running bond's shift), a few 1-2 stud ledges, now and then a course cut
deeper. That is the whole-brick rule, and a brick wall's edge looks so.
The "floating slabs" a scan found (35 of 18,000 columns gaining an air run
under their top) were Dark Forest canopies: trees stand elsewhere when the
ground's top moves. No ground floats.

**Fix**: every tooth had air over it, so `band_cell` gave it the biome's
top (grass, snow) and the wall read as stairs. An open band cell now takes
the top only where it is the column's own surface: the noise's top there,
or a brick raised a course on it. A brick standing out of a face, or a
course cut into the face over the noise's ground, is the face's stone.
The walls are grey with toothed edges; tops and real ledges keep grass.
Cost unchanged (14.1 / 25.1 ms a new tile, running + jagged).

**Brackets**: a course picked (1 in 40) where the toothed face is not
solid now takes the nearest solid course of the same pair; one a course.
Unchanged without the jagged surface where the face was solid (11 in
edge_slopes). With it: 1. Still rare: a jagged face's outer column is
often a tooth over air, the real face a stud behind; a bracket there would
need its own placing (and the probe's check, which reads the column in
front's top) -- not done.

**terrain_collapse_probe** (its two fails with the jagged surface, 15.8):
- "bond: a dirt arm needs stronger studs": the dirt arm hangs off a STONE
  pillar, so by the bricks that cross the joint between them -- where the
  pattern's joints fall. At the old site a joint is right at the pillar
  (dirt never holds, 400); one course higher (the jagged surface's site)
  the running bond's shift puts a brick across it (holds as stone, 5.098).
  Arms of dirt and stone off pillars of their own material hold alike in
  every mode, the fit off too: the solver gives no material its own
  strength. The check is now "a dirt arm off a stone pillar holds no better
  than a stone arm" (dirt >= stone), true at every site.
- "shelf: only the shelf falls": all 16 courses came from the fourth corner
  tried, whose pit wall reaches past the flat square over lower ground (a
  sliver that falls). The corners are only for finding a tall pattern
  brick, and the running bond has none: under it the home corner only.
- `_find_flat` also wants open air 60 plates over the square and ground 30
  under it (a tree or cave there would spoil the arm and shelf tests); the
  same site is found in every mode.
- PASS: fitted, fitted + jagged, quota, quota + jagged, fit off.

**With both on** every terrain probe passes: terrain_bricks, terrain_audit,
jut, edge_slopes, terrain_collapse, mine_world, terrain_nav, fluid.

### 15.11 Jagged surface on; cliffs everywhere, set per biome (2026-12-06)

**The jagged surface is on by default** (`bricks.jagged_surface`, the
user's pick). A saved world's settings keep their own value.

**Cliffs everywhere** (the user: "cliffs should be everywhere and editable
in the Biomes tab"). Cliffs are the generator's terraces (column_base): the
ground's height snapped to steps of `cliff_step_m`, a riser between.
- Each biome has **Cliffs** (0-1; the Biomes tab, for land biomes and the
  peaks). A column blends the land biomes' by climate, as Hilliness is
  blended, and the peaks' on mountain ground. It sets the riser: 0 no
  terraces, 0.25 a slope over 28 % of the step (the old terraces), 1 near
  upright (3 %). Defaults: land 0.8; Plains, Meadow, Snowy Plains 0.6;
  Badlands and both peaks 1.0; water's edges 0.
- The mask's patches cover ~all ground (`cliff_amount` 0.85, was 0.45) and
  terraces start `cliff_floor_m` over the sea line (1 m, fully by 4; was
  3-9 m): the Shape tab has both ("Cliffs start").
- **Overhangs only at the cliffs**: the overhang band's strength was the
  whole mask, which now covers all land: flat ground would have grown the
  band's lumps and jut_probe found its sample all band (15 bricks of 100).
  It is now the riser and the lip over it (`cliff_edge`), or mountain
  flanks as before.
- Columns at a 3+ course drop round the default spawn: 2.9 % -> 3.8 %
  (Taiga 0 -> 3.9 %); every land biome has them. One cliff line a step
  (5 m) of rise: flat lowland stays mostly flat (Cliff step sets it).
- **A world made before keeps nothing of its own here**: the start world is
  default.json under the current defaults, and its save is keyed by the
  generator's settings, so the default world starts anew (its old files
  stay, under the old key).

**Checks** (`-- --fitted`, i.e. the game's defaults now): terrain_bricks,
terrain_audit, jut, edge_slopes (brackets 11; its pit search now the whole
tile: the middle 14 x 14 had no 5 x 5 flat), terrain_collapse, terrain_nav,
fluid PASS. **mine_world FAILS one line**: the sky-light pass is 51-53 % of
a tile's bake (limit 50 %), main with the old cliffs alike: the jagged
surface's toothed faces are more to light (pass ~8.6 -> ~11 ms a tile). The
user to decide: a higher line, or the pass made cheaper.

**Cost**: not taken quiet (other chats' runs going); retake.

### 15.12 The sky-light pass made cheaper (2026-12-06)

The jagged surface put the sky-light pass at 51-53 % of a tile's bake
(mine_world_probe's line: 50 %). Profiled (temporary timers, a tile of the
probe's 12): ~9.2 ms in all -- the fill 3.8 ms, of it 3.6 ms the sky floors
of ~3,600 columns (the tile and its 17-stud pad, SKY_PAD: light reaches 15
cells), the bounds pass over every point 3.5 ms, the light loops 1.7 ms,
the overlay bricks and the grid's set-up the rest.

**Fix**: a pad column's floor asked `BrickTerrain::surface_plate`, which
works the column out again (the jagged surface's walk is most of its
cost), then asked the generator a second time whether that top course is
opaque. `SkyGrid::surface_scan` does surface_plate's scan on the grid's
own kept column, and a top course the generator gave whole (no edit in its
plates, not glass) is opaque as it stands. Floors 3.6 -> 2.5 ms, the
generator's opacity asks halved; the same floors (checked against the old
way on every column the probe bakes). The pass is 8.0-8.6 ms a tile, its
share 46-47 % in four runs (was 51-53); light seams tile to tile 0 of 404.

**Tried and dropped**: keeping each column's floor across bakes (a column
in the pad is worked out by the 4-5 bakes round it). Exact, but no gain on
`terrain_stream_bench_probe -- --fitted --sky` (22.2-22.6 ms a tile with
and without, 3 rounds): with surface_scan a floor is cheap. The bench has
`-- --sky` for the lit bake now (a tile 22 ms lit against 14 unlit).

**Left, if more is wanted**: the bounds pass and the light loops both work
out every point's eight corners (the bounds pass only to find the fill's
box): kept per point from the first, the second would only read them; the
grid's first-touch opacity reads (bit-parallel, 64 cells at once, as
voxel-dig's notes have it for flood fills); or the sun's light on the GPU
(a cached light-space shadow map, voxel-dig's plan) instead of CPU sky light.

### 15.13 Sky light: each point's corners worked out once (2026-12-07)

Docs/HandoffVoxelDigPerf.md item 1. The bounds pass works out every
vertex's, stud's and overlay corner's eight cells, weights and which are
opaque or open to the sky; the light loops did it all again. Now the bounds
pass keeps them per point (`SkyCorner`: the corner cell, weights and two
8-bit masks), and the loops read the levels of the dark cells only. OPQ and
SKY never both hold and the fill changes neither, so the masks answer for
the loops. A behind vertex whose brick is walked (`t_behind`) still walks
in the loop, so the region walk boxes and cells are noted as before; the
split region path (kept light, side by side) is unchanged.

**Same bytes**: a temporary check against the old way over 152 tiles
(mine_world, terrain_bricks, edge_slopes; all `-- --fitted`): 0 differ.
All terrain probes pass.

**Gain**, quiet machine (no other Godot, editor closed, cpu_perf 105-139 %,
peak 98 C, not held back), three alternating rounds:
`terrain_stream_bench_probe -- --fitted --sky --sections` a tile mean
20.2 / 20.6 / 20.2 ms before, 19.5 / 19.8 / 19.2 after (about 0.8 ms, 4 %);
worst 41-43 either way. mine_world's pass 7.2-7.7 -> 6.7-7.6 ms, its share
48-49 % -> 47-48 %. Less than the 1-2 ms hoped for: the corner work was the
cheap part of the bounds pass; its cost is the first-touch opacity and
floor reads, which item 2 (bits, 64 cells at once) is about.

**Baseline with the cliffs** (the same runs, before the change): 20.2-20.6
ms a tile mean, worst 41-43, lit; deep sections 7.4-7.5 ms. Before the
cliffs (2026-12-06) it was 14.0-14.2 / 23.6-27.5 unlit, 22 lit.

### 15.14 Smooth far ground in the mine world: measured, not taken (2026-12-07)

heightfield_test builds far blocks sampled every 8 studs or coarser smooth
(Terrain.md 19.14: -30 % far triangles there); the mine world keeps every
ring blocky (`set_coarse_smooth_step(0)`). `-- --far-smooth=8` builds it the
heightfield's way, for the A/B. `--gate=gpu`, test window (1280x720, render
scale 0.75, Distant ground Medium), one run each, not held back:

| | far tris | GPU on foot | GPU 25 m up | far tier hidden saves |
|---|---|---|---|---|
| blocky (now) | 92,080 | 4.32 ms | 3.01 ms | 0.19 / 0.26 ms |
| smooth from step 8 | 110,080 | 4.35 ms | 2.89 ms | 0.20 / 0.43 ms |

Smooth is **more** triangles here (+20 %), not fewer: at Medium the far tier
is two rings of coarse blocks, whose blocky cells are few, and a smooth
block pays a vertex a sample and its skirt. The whole far tier costs about
0.2-0.4 ms of GPU, so there is nothing for it to win. Left blocky; the flag
stays for a later look (High detail, a wider `far_tiles`).

### 15.15 A break leaves a clean hole, its neighbours as they were (2027-01-01)

The user: "i broke a 2x4 brick but inside of it was a few 1x1 tiles", and the
day before: bricks act as bricks, and do not change because the one next to
them is deleted. `break_hole_probe` (new) breaks 320 drawn bricks on 8 tiles
one after another and looks at each next bake. Before, in the Smooth world:
67 holes had a loose plate or tile in them, 353 of 7416 bricks round the
holes were cut anew (2x4s into 1x1s), 13 went from studded to smooth. Causes:

- **The laid plates** (pack_tile's second course) are a roll by the brick's
  corner; what a break uncovered was rolled for as well. Now only ground as
  generated: no plate on a piece an edit made (`edit_pieces`).
- **An uncovered cell** became its column's top course, so the surface
  packer laid it again, apart from the rest of its brick still under the
  ground. `brick::dug_cell`: such a cell stays the body's (BondView::group),
  and its top piece carries the body brick's whole outline, as a brick across
  a step does (15.8). Studded: a brick stood on it. Bricks 2-3 courses tall
  (the quota bond) as before.
- **A brick across a step** was whole only while nothing over it was edited;
  now only its own course counts, and nothing built on its top cells.
- **Held** (studded because a brick stands on it): a cell an edit took still
  counts, so a brick does not turn smooth when the one over it goes.

After: none of any, in Smooth, Default and Highlands (320 breaks each).
Not covered: a block by hand or a blast cuts through bricks by cells, and a
brick built ON a generated brick still cuts that one under it (26 of 26 tried).

