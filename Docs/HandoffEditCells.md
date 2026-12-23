# Handoff: an edit rebuilds a few cells, not the tile

From a cloud chat with no Godot (2026-11-28), to a chat with the project and
Godot. Area: **Terrain and water** (CLAUDE.md Areas table). Code references are
as of main `3fc4440`; line numbers drift, names do not.

## Where the work is

- Branch **`claude/cool-babbage-du3yze`** on GitHub (FroznExplosion/brickcity):
  **docs only, no code**. This file, and Docs/MineWorld.md section 23 (the
  short version and the Godot notes). Not merged into main.
- To start: your own worktree (CLAUDE.md), `git fetch origin
  claude/cool-babbage-du3yze` and merge it (docs only, nothing can break).
- Read first, in this order: MineWorld.md **23** (why), **21** (what a break
  costs, the budget), **9** (the edit hitch, the swap, breaklag); 
  TerrainRegions.md **2** (stage A: ground kept in memory, A0's memory table),
  **4** (stage C: the hole in the shot's frame), **10** (GDScript or C++),
  **11** (the user's decisions), **13** (the pattern library, the brick rule
  in use now); BrickOverlay.md **5** (how a shot brick is hidden today);
  EngineChoice.md (why the game stays on Godot).

## What the user wants

- Breaking close to a block game's: hundreds of bricks a second, each hole
  drawn at once, no frame paid for it. The model is **Teardown's: an edit
  writes a few cells, and only what reads those cells is done again.**
- **All the steps below** (the user, 2026-11-28). They keep everything the
  world has now: the stud x plate grid (tiles live in it), bricks across
  cells and chunk edges, the pattern library, the stress rules, the overlay.
  This is not a move to brick-tall cells or slabs (MineWorld.md 23 says why
  that is not where the cost is).

## The one rule for every step

**Incremental == full, byte for byte.** Every derived thing (cells, colliders,
light, mesh, studs, overlay list) keeps its full rebuild as the reference: new
ground streaming in always takes it, and a probe compares the incremental
result with a fresh full build after random edit sequences (the
`terrain_audit_probe` "kept == fresh" pattern). The easiest way to get there:
make the FULL build itself the sum of the small units (a tile = its regions,
built in a fixed order), so both paths are one code path.

Section 17 of Terrain.md is the warning: almost every bug in this terrain was
at an edge where two separately built things meet. Every new unit edge
(region, section) needs its seam check (mine_world_probe's seams: 0 vertices
differ).

Each step goes in behind a switch (A/B with the old path) until its gates
pass, then becomes the default; the old path and the checks only it needed
are removed in a later commit that says why (CLAUDE.md pruning rule).

## Where things stand

What one shot at the ground does now, and the unit each part works on:

| part | where | unit | cost (docs) |
|---|---|---|---|
| overlay brick hidden, cells cleared | `mine_world.gd` shot (~940), `_break_from_box` (~1022), `TerrainBricks.hide_at` | one brick | same frame, main |
| brick found (not an overlay brick: slopes, curves, far) | `BrickTerrain.find_brick` (brick_terrain.cpp ~3465) on a worker | samples the tile | 0.2 ms + a worker frame |
| cells cleared | `clear_runs` (~3791): `set_edit` per plate into the sparse edit table | cells | 0.02 ms |
| tiles marked | `clear_runs`' `touched`: tiles within `MARGIN` (2 studs) | 1-4 tiles | |
| every listener told | `MineWorld.terrain_edited` (~1097): farming, mobs, water, buildings, chests, wiring, drops, sky_lit, deep, collapse, then `_flush_edits` | per edit call | not measured as a group |
| tile resampled | `sample_tile` (~1210): GenStore copy (64 tiles kept, ~180 KB each), then `apply_edits` (~1194): **a hash lookup per plate cell** from the deepest edit near up, ~36 x 36 x up to ~140 | whole tile + margin | part of the ~5 ms rebuild |
| packer, mesh | `packed_tile`, `build_tile` (~7323), `mask_faces` (~4543, `face_band`) | whole tile | rebuild ~5 ms total (MineWorld.md 21 status) |
| studs, scatter, overlay list | `build_tile` (~8115-8422) | whole tile | in the rebuild |
| sky + block light | `sky_light_pass` (~6561): a full BFS over the tile + 17 studs, NOT kept between bakes | whole tile + 17 | 3.4-6.5 ms a tile |
| collider | `TerrainTile.add_collision` (terrain_tile.gd ~226): ONE static body a tile, 200-300 merged boxes, staged over frames, then `body_set_space` | whole tile | Jolt rebuilds a body's compound on any change: 670 boxes 24.9 ms in the space, 0.77 ms before it |
| swap | `TerrainStreamer` (`_gen`, batches, `_swap_step`): new tile node hidden, finished a step a frame, swapped with the old | whole tile | worst step 1.1-1.5 ms; hole drawn 32-36 ms (breaklag --burst, TerrainRegions 13) |
| deep sections (caves) | `terrain_deep.gd`, `build_section` (~7259) | 32 x 96 plates x 32 | same shape as tiles |
| collapse survey | `TerrainCollapse.survey`, a worker | edit box + 10 studs | 0.5 ms; samples the generator column by column |

**Suspected bug, check first (step 0):** light reaches 15 studs, but an edit
marks only the tiles within 2 studs (`clear_runs`' `touched`), and
`TerrainStreamer.refresh` rebakes only those. A shaft opened 3-15 studs from a
tile edge should leave the neighbour tile's light stale until something else
rebakes it. MineWorld.md 18 says "rebakes the edited tile and its neighbours";
the code read here does not show it. Confirm with a probe (open a shaft 8
studs from a tile edge, compare the neighbour's light with a fresh bake). If
real, step 4 fixes it properly; a stop-gap is marking tiles within 16 studs
when the sky pass is on.

## Notes folded in (the breaks / frame-cost terrain chat, 2026-11-28)

Each note is also written into the step it belongs to, below.

1. **The falling-ground handover rides on tile swaps** (plan it before step
   5). A falling piece and the rebuilt ground show in the same frame, no gap,
   nothing drawn twice, through generations: `GroundCollapse._wait` /
   `_release`; `MineWorld.hold_ground` / `ground_ready` / `swap_ground` /
   `unhold_ground`; `TerrainStreamer.hold_tiles` / `tiles_ready` /
   `_tile_ready` / `swap_ready` / `drawn_gen`; terrain_deep.gd's `hold_box` /
   `ready_box` / `_sec_ready`. Also reading `drawn_gen`: the overlay's
   instant holes (`TerrainBricks._release_holes`, `MineWorld._hole_wait`),
   `--gate=breaklag`, `--gate=multibreak`. Fragile: on 2026-11-27 groups
   loosed by one break waited on each other's holds and all ran out
   `WAIT_MAX_MS` (2 s); the fix (`_release` lets ready groups go together,
   holds keyed by a Dictionary of owners) must survive.
2. **Light must be order-free** for removal + re-add to equal a full fill
   byte for byte (read before step 4). Read 2026-11-28, see step 4.
3. **The far tier reads edits** (`_flush_edits` -> `_far.field_changed_soon`):
   onto the kept cells in step 2, batched per frame in step 6.
4. **Every listener of `terrain_edited` needs a place in the new flow**:
   `MineSkyLit.dirty_box` (step 4's grid feeds it), `_deep.refresh_box`,
   `water.terrain_changed`, `MineBuildings.after_edit`, `collapse.queue`,
   wiring, chests, drops, farming, mobs. `--gate=multibreak` (edit_log_on)
   times each per edit: step 6's "measure first".
5. **Instant-hide holes stay until step 5** (`TerrainBricks.hide_cells`, 32
   holes, `overlay_hole_lo/hi[32]` in terrain.gdshader and
   printed_core.gdshaderinc; called from `_land_breaks`, `hide_cleared`,
   `MineBuilder._land_picks`, the hand-block break). When step 5 draws the
   real hole in the shot's frame or the next, remove them and the arrays in
   the same change, saying why.
6. **Re-measure step 0, not the doc's numbers**: scripts ~3.1 ms on foot (the
   mine world's own ~0.6, the far tier ~0.07; the rest mostly PlayerKit,
   ElementalManager, PlayerView -- weapons area). The far tier's re-anchor
   swap is 0.5 ms (layouts cached in `TerrainCoarse._layouts`, builds freed
   24 a frame in `free_some`). **Never free terrain arrays or meshes on a
   worker** (it crashed the engine at exit). Tools: `--gate=cpu
   --cpu-ladder`, `--gate=gpu --gpu-ladder --gpu-user-settings
   --gpu-size=WxH`, `--gate=multibreak [--multibreak-shots]`, `--gate=stop`
   ([far-hitch] lines).
7. **terrain_probe fails two checks on main already**: "turning it off gives
   the packer its cells back" and "every cell has exactly one top surface"
   (tile 1,1: 993 of 1024). In step 0's baseline; fix them if step 2 or 5
   shows the cause.
8. **Region size**: 16 x 16 expected to beat 8 x 8 (8 x 8 is ~3,800 static
   bodies in the near ring, and Jolt pays per body). Measure both; ask the
   user if close.
9. **Files**: the other terrain chat stays out of brick_terrain.*,
   mine_world.gd, terrain_streamer.gd, terrain_bricks.gd, terrain_deep.gd,
   terrain_tile.gd, ground_collapse.gd while this runs; it may work on trees,
   first-draw spikes and scripts/water/. Merge main before each step.

## The steps

Order: 0, then 1 (smallest, independent, the clearest Godot win), 2 (every
later step reads it), 3, 4, 5, 6, 7, 8. Merge each into main when its gates
pass (CLAUDE.md: small and often).

### Step 0 -- the baseline and the bench

Before changing anything, numbers to beat (editor closed, quiet machine, heat
summary after each windowed run):

- `terrain_cost_probe` (headless): each step of a break alone.
- `-- --gate=breaklag --burst --burst-every=1` and `=6`: trigger to hole
  drawn, mean and worst; `--streaming` too.
- **New: `tools/probes/terrain_edit_bench_probe.gd`** (headless): a scripted
  stream of edits on a fixed seed -- single bricks, a 200-brick blast across
  4 tiles, 300 bricks a second for 10 s -- timing each stage on the worker
  (sample, pack, mesh, light, studs, overlay, colliders) and the main-thread
  parts (`terrain_edited`'s listeners, the swap). This is the probe every
  later step reports against; give it a `--check` mode that runs the
  incremental == full comparisons the steps add.
- The light-reach check above.

Report the table to the user before step 1.

**Step 0 measured (2026-11-28, editor closed, each windowed run from under
80 C, one at a time; free RAM fell to ~200 MB in the breaklag runs).**
`terrain_edit_bench_probe` (pattern library on, sky light, deep tier,
behind faces round each load's area):

| load | worker | main thread |
|---|---|---|
| single brick (60, ~20 plate cells a brick, 1.45 tiles named) | 21 ms an edit (worst 106); build_tile 14 ms: behind 4.8, light 3.3, faces 2.7, caves+pieces 1.0, sample 0.8 | clear_runs 0.02 ms; collider 0.29 ms a tile (boxes added 0.13, into the space 0.08, old freed 0.05); ~177 boxes a tile |
| blast, ~224 bricks (4,497 cells), 4 tiles | 27 ms (find_bricks 1.1, 4 bakes 5.8 each, survey 2.6) | 2.5 ms (clear 1.8, colliders 0.6) |
| 300 bricks/s for 10 s, 3 x 3 tiles (5.2 bakes a frame) | 189 ms a frame = ~11 cores; build_tile 34 ms in the dug crater (behind 11.4, light 10.5, faces 6.4; ~566 boxes a tile) | 3.9 ms a frame mean, 8.7 worst (colliders 0.72 ms a tile) |

The sustained load reached 99 C in its last ~15 s (held back): its late
frames are slowed. `terrain_cost_probe` (old pattern, flat tiles):
build_tile after an edit 2.0 ms, find_brick 0.2, survey 0.4.

Windowed:

| gate | result |
|---|---|
| breaklag --burst --burst-every=1 | trigger to hole drawn mean 34, worst 48 ms; 26/30 hidden the frame shot |
| breaklag --burst --burst-every=6 | mean 33, worst 35 ms; 30/30 hidden |
| breaklag --streaming | 1 brick 27 ms (worst 46, bake 24); 3 bricks 43 (worst 50) |
| multibreak | shot 48 ms, pickaxe 68, hand block 35, grenade 56 / 49, mega pickaxe 97 (8 edits, 16 tiles); terrain_edited's listeners < 1 ms an edit all together (flush 0.1-0.8); no frame over 25 ms |
| cpu --cpu-ladder | process+scripts+step 2.31 -> 0.37 ms all paused; the biggest drops PlayerKit 0.73, MineWorld 0.62, Player 0.46, Water 0.45, Mobs 0.41; Streamer, Deep, Bricks, Far each ~0.1-0.2; GPU 7.9 ms on foot |

The light-reach bug is REAL: a 2 x 2 shaft 8 studs from a tile edge into a
sealed tunnel named only its own tile; the neighbour's light went stale (146
CUSTOM0 values, geometry the same). Single surface shots never left a
neighbour stale (`--check`: 0 of 24). terrain_probe fails its two known
checks (note 7). Not run yet: `--gate=stop`, `--gate=gpu --gpu-ladder`.

What it says: a tile rebuild's cost is behind faces, light and faces, not
sampling (under 1 ms now); colliders are cheap per tile on the main thread
(0.3-0.7 ms) but the edit's real worker bill is the whole-tile bake, which
grows with the tile's holes (14 -> 34 ms). Listeners are not the cost.

### Step 1 -- colliders by region

**What.** One static body per **16 x 16-stud region** of a tile (4 a tile)
instead of one a tile; boxes are merged inside a region only. An edit rebuilds
the bodies of the regions its box touches (plus 1 stud: box merging reads a
neighbour column). Try 8 x 8 as well (16 a tile) and pick from the numbers.

**Why.** Jolt keeps a body's shapes as one compound and rebuilds all of it on
any change (the comment in `add_collision`), so the body is what an edit pays
for. A region body is ~50-75 boxes, not 200-300.

**How.**
- `build_tile` returns boxes grouped by region (an offset list, or one
  PackedFloat32Array a region). Full build = all regions, so the merge must
  be deterministic per region and never cross its edge.
- A new body is built off the space and put in with `body_set_space` in the
  same physics frame the old one leaves: never a frame with neither (the
  player falls through) or both (doubled contacts are harmless, but check
  pieces resting there).
- The boxes go in from C++ in one call (TerrainRegions 10 item 4): a static
  `BrickTerrain.add_boxes(body_rid, boxes, shape_cache)` or similar, so a
  region is not 50-75 GDScript `body_add_shape` calls.
- Deep sections: the same, by 16 x 16 studs x the section's plates.

**Checks.** mine_world_probe (collision checks), `--gate` (walk, shoot, land
from flight), `--gate=deep` and MineWorld.md 13's cave floors, collapse
pieces landing (`--gate=collapse`). Report: total boxes (5.7k after the A0
flight) and the edit's collider time before and after.

**DONE 2026-11-28 (branch edit-cells).**
- `build_tile` / `build_section` merge boxes per region (`greedy` over the
  region's rect, `add_cave_boxes_rect` likewise; one scratch buffer a bake)
  and return `box_regions` (each region's first box, then the end) and
  `box_region_studs`. `BrickTerrain.set_collider_region(8 | 16)`; anything
  else is the whole tile: the old boxes byte for byte (40 tiles + 80
  sections hashed against main's DLL). Mine world: 16;
  `-- --collider-region=N` for A/B (32 = one body a tile).
- `TerrainTile`: one static body a region (`_bodies`; `_body` = the first,
  for the planet passes), its boxes in one call (`BrickTerrain.add_boxes`,
  shapes shared by size, freed with the last tile: `free_box_shapes`). An
  edit's rebuild `adopt_from(old)`: regions whose boxes are the same keep
  the old tile's bodies, taken at the swap (`take_adopted`, in
  `TerrainStreamer._swap_now` and `terrain_deep._swap_now`); no body is
  ever taken before the swap, so a stale refresh thrown away frees only its
  own. Each region's body goes into the space when its boxes are on
  (`shapes_per_frame` stops between regions).
- Checks: the bench's `--check` reads every live body back, shape by shape,
  against a fresh `build_tile` after random edits (0 of 172 regions
  differ); terrain_audit_probe at 16 and 8 (`--collider-region=N`: no open
  air in a box, every exposed cell collided -- the region edges' seam
  check); mine_world_probe at 16 (cave floors 444/444, deep 636/636);
  terrain_collapse_probe; `--gate` (landed 0.05 m, flicker 0/300; rapid
  fire worst 23.3 ms, the same as at 32 -- one 105 ms frame in a first run
  did not come back), `--gate=deep` (192 frames, standing),
  `--gate=collapse` (16/16), `--gate=handover` (0 gaps, 0 drawn twice).

| bench `--quick`, each run from cool | 32 (before) | **16** | 8 |
|---|---|---|---|
| boxes, 40 tiles + 80 sections | 4,981 | 5,365 (+8 %) | 6,282 (+26 %) |
| bodies a tile | 1 | 4 | 16 |
| single brick: boxes re-added a rebuilt tile | 150 | 48 | 19 |
| single brick: collider, main, a rebuilt tile | 0.26 ms | 0.23 ms | 0.24 ms |
| blast: boxes re-added a tile (4 tiles) | 86 | 31 | 42 |
| 300/s: boxes re-added a tile | 392 | 142 | 54 |
| 300/s: collider, main, a rebuilt tile | 0.57 ms | 0.41 ms | 0.34 ms |
| 300/s: main a frame (clear + colliders) | 3.2 ms | 2.3 ms | 2.0 ms |

16 chosen: 8 saves 0.07 ms a rebuilt tile more for four times the bodies
(~3,800 in the near ring, each paid for by the physics step) and 15 % more
boxes. The collider was already cheap per tile (the old body was built off
the space too); what this step buys is a third of the boxes re-added and
the hole collided as soon as its region's ~50 boxes are in. The rest of an
edit's main-thread collider time is fixed per tile (the old tile's nodes
freed, the new tile's): it goes with step 5 (no new node per edit).

### Step 2 -- live cells: the edited ground kept in memory

**What.** TerrainRegions.md stage A's second half. GenStore keeps each tile's
GENERATED cells; keep a **live** copy with the edits written in, updated by
the writers (`clear_runs`, `fill_box`, `set_edit` and their callers) on the
main thread. `sample_tile` becomes a copy of live cells: no `apply_edits`, no
per-plate hash lookups, no generator for kept tiles.

**How.**
- The live copy is split into the step-1 regions (16 x 16 studs x the tile's
  plates), each a `shared_ptr<const ...>`: a writer copies the region it
  changes, writes it, and swaps the pointer (copy-on-write); a worker bake
  holds the pointers it started with and sees one consistent state. The
  region's version number goes up on each write; bakes know what they read.
- The edit table stays: it is what is saved, and what rebuilds a tile that
  left the store.
- Which tiles are kept: every drawn near tile and deep section, or only
  edited ones plus a radius round the player. A0 measured byte-per-plate at
  ~180 KB a tile (~43 MB for ~240 tiles) and a run form at ~39 KB. Start with
  bytes (fastest to read and write) for the near ring, measure with
  `--gate=mem`, and ask the user before going over ~50 MB.
- Readers moved to it: `find_brick`, `find_bricks`, `solid_at` /
  `surface_plate` near the player, `sky_light_at`, the collapse survey, the
  water's `sample_column` (TerrainRegions 7, W1). Each one keeps its generator
  fallback for cells outside the store.

- The far tier (`_far.field_changed_soon` from `_flush_edits`) samples the
  edited tiles again: it reads the live cells too (note 3).

**DONE 2026-11-28 (branch edit-cells), simpler than the "How" above:**
- **The live copy is per tile in a sample's own layout** (SPAN x plates x
  SPAN, margin included; `LiveCells` / `g_live`, sections `g_live_sec`), not
  per region: a sample is then one copy of rows. Kept: every tile and
  section a sample made, 64 of each, least recently used out (the
  generated-cell store stays beside it, 64 each, for tiles that left).
- **Writers**: `set_edit` writes every kept tile and section whose span
  holds the cell (`live_write`; the surface tile's plates and the sections
  whose plates or guard plates hold it). The first write of a writer call
  takes the cells over if no worker holds them (use_count 1 under the
  store's lock: written in place) or copies them (0 copies in the bench);
  `LiveBatch` (clear_runs, fill_box, carve, set_edits) publishes at the end
  and bumps the tile's version once more after, so a worker never keeps a
  bake made from cells older than the version it read. A worker keeps cells
  it made only if the tile's version did not move meanwhile (checked under
  the lock the writers take).
- **Range**: a cell outside a kept tile's plates is not written; a sample
  needing more plates than are kept (a pit under the tile with the deep
  tier off, a block over every top) builds them again from the generated
  cells and the edit table, and keeps those.
- **Readers**: `sample_tile` / `sample_section` (so build_tile,
  build_section, find_brick, find_bricks, packed tops for the collapse,
  sky light inside the sample); `Field::solid_at` (BrickTerrain.solid_at,
  clear_runs, fill_box), the collapse survey's `Sampler`, TerrainNav's
  `terrain_column_solid` (via `live_column`, exact, generator fallback).
  NOT moved: `surface_plate` and the water's `sample_column` (they need the
  column's generated values anyway: its floor, generated top and masks);
  the far tier reads `surface_plate`, so it stays as it was.
- `BrickTerrain.set_live_cells(false)` is the A/B (bench `--no-live`);
  `live_audit(tx, tz, sy)` compares a kept tile or section with the same
  built afresh.
- Checks: the bench's `--check`: live == noise + edit table, every cell of
  every kept tile and section round each load (16.9 M cells, 0 differ);
  terrain_audit_probe (its kept-cells check now counts live hits too:
  sections are served from live cells, not the generated store), mine_world,
  terrain_collapse, fluid (79/79), terrain_nav probes; `--gate`,
  `--gate=handover` (0 gaps, 0 drawn twice), `--gate=collapse` (survey worst
  7.3 ms, was 11.2). terrain_probe: its two known failures.

| bench `--quick`, from cool | live off | live on |
|---|---|---|
| sample, single brick's tiles | 0.43 ms | 0.28 ms |
| sample, the blast's | 0.39 ms | 0.20 ms |
| sample, 300/s (dug tiles) | 0.76 ms | 0.54 ms |
| find_brick | 1.01 ms | 0.76 ms |
| blast: find_bricks / clear_runs (main) | 1.37 / 2.04 ms | 0.99 / 1.91 ms |
| collapse survey, the blast | 3.45 ms | 1.86 ms |

Memory (`--gate=mem`, its new "live cells" line): 50 tiles 10.3 MB at
spawn; 54 tiles 14.2 MB after the 480 m flight; 53 tiles 14.6 MB + 51
sections 6.3 MB 25 m underground: ~21 MB at most (64 + 64 kept). Hole
drawn unchanged (breaklag `--burst --burst-every=1`: 34 / 48 ms, the plain
scene 35 / 49): the bake and the swap decide it (steps 4, 5).

**Checks.** terrain_audit_probe (kept == fresh, now live == generator + edit
table for every cell after random edits), terrain_probe, mine_world_probe,
terrain_collapse_probe, fluid_probe, `--gate=handover`. Report sample ms
before and after, and memory.

### Step 3 -- the shot finds its cell on the grid

**What.** TerrainRegions.md C1. A C++ walk through the live cells along the
shot (a 3D DDA, stud x plate steps) gives the first solid cell; the brick is
`PatternView::brick` (TerrainRegions 13) below the top course, the packed
piece on it. On the main thread, in the shot's frame, for every kind of
ground -- also slopes, ramps and curved ground, which today still wait for a
worker (MineWorldNext.md 11).

**How.** `BrickTerrain.ray_cell(origin, dir, max_m)` -> cell, face normal,
distance; `find_brick` from that cell without sampling the tile (the cut
brick's split reads only its own cells, so it is local). The physics ray
still decides what was hit first (a mob, a piece, a building): the shot
compares its distance with `ray_cell`'s. The guns' own ray belongs to the
Weapons area; the mine world's shot path (`mine_world.gd`) is ours.

**Checks.** breaklag --burst (every kind of ground: add a shot at a slope and
at curved ground), mine_world_probe's break checks, the pickaxe. Done when no
terrain shot uses a worker to find its brick.

**DONE 2026-11-28 (branch edit-cells).**
- The grid walk already existed: `BrickTerrain.ray_cell(from, dir, max)`
  (the build-mode target's); since step 2 it reads the live cells. It now
  also returns `distance`.
- `BrickTerrain.find_brick_cell(cell)`: find_brick from a known solid cell
  (find_brick finds the cell, then calls it). Its tile sample skips the
  open-air flood fill (`t_sample_lite`: only the mesher and colliders read
  `open`), and a stale pack is packed from that same sample
  (`brick::pack_sampled` / `packed_tops_sampled`) instead of sampling the
  tile a second time. Same runs and debris, byte for byte, over 800 shots
  (cold tiles, and warm tiles with an edit after each shot) against step
  2's DLL. A find after an edit: 0.95 -> 0.24 ms (warm); the bench's
  single shots 0.26-0.76 -> 0.08 ms.
- `MineWorld._mine`: a shot not taken by the overlay (`hide_at`) walks
  `ray_cell` from 0.3 m before the physics hit (3 m), finds its brick on the
  main thread and lands it at once (`_land_break_job`, split out of
  `_land_breaks`): a collider a frame old no longer makes it miss.
  `MineBuilder._pick` (one brick): `find_brick_cell(target.cell)` and
  `_land_pick_job` at once. `-- --find-on-worker` = the old worker jobs
  (A/B). Not moved: a blast's and the Mega Pickaxe's `find_bricks` (not
  shots; ~1 ms each, workers).
- Slopes and curved ground: not in the mine world (`set_slope_pieces`,
  `set_smooth_terrain` off), so there is nothing to shoot there; the find is
  the same code for them.
- breaklag `--burst --burst-every=1`: mean 34 -> 32 ms, worst 48 -> 35 ms
  (the 4 shots the overlay did not take waited 12-13 ms for a worker; now
  found in 0.56 ms worst, landed in the shot's frame). `--gate=multibreak`
  (holes 35-84 ms, no 2 s case, no frame over 25 ms), `--gate`,
  `--gate=collapse` pass; terrain_audit, mine_world, terrain_collapse
  probes; the bench's checks.

### Step 4 -- light kept and updated, not baked again

**What.** The light grid (one byte a light cell, stud x course, sky and block
levels) is **kept** per tile with the live cells, and an edit updates it the
way block games do: a removal pass (cells whose light came through what
changed go dark, as a BFS outward) and a re-add pass (relight from the
boundary and the sky), only over the cells the change can reach (15 steps).
The bake reads the kept grid instead of running `sky_light_pass`'s fill.

**Is the rule order-free? (read 2026-11-28, note 2).** Yes, at the cell
level. `SkyGrid::fill` is a bucketed breadth-first fill from level 15 down,
skipping entries "raised since queued": each cell ends at the max over sky
cells of 15 minus the path length through open cells (1 at least where
reached, 0 unreached or opaque). Sky cells are a column's cells from its sky
floor up (the first opaque cell from the column's top down); a cell is
opaque only when all its plates are solid (glass is open). `fill_block`
(lava) is the same rule from lava seeds, through sky cells too. No
smoothing, no clamps, no cave-mouth or water cases in the cells (water is
not opaque; the darkest-cave floor is the shader's `sky_light_floor`). The
vertex value is a fixed-order weighted mean of the 8 cells round a point
half a cell out (opaque left out; all 8 opaque: the nearest cell's sky
only). So removal + re-add gives the same levels as a full fill. What the
update must match, because the full pass reads it differently by place:
- **Opacity is read two ways, with one answer.** Inside a tile's sample
  (+MARGIN) from its per-plate `vox`; outside, from the generator one
  `biome_cell` a course plus per-plate edits (or the live cells since step
  2). They agree: the generator's top (`bound_p`) always ends a course
  ((n + 1) * 3 - 1, terrain_biomes.cpp), so no course is part air in one and
  solid in the other (checked 2026-11-28 while building step 2; live ==
  noise + edits over 16 M cells). The kept grid reads the live cells.
- **The sky floor too**: a surface tile starts a column's scan at its
  sample's `tp`, outside its sample at `surface_plate`, a deep section scans
  up to the generator's bound or the highest edit near. One rule, from the
  live cells.
- **Block light reads the water's lava list**, not the terrain cells: its
  update is driven by `lava_relit`, not by edits.
- The overlay bricks' face corners take the nearest DRAWN cell's light and
  an undrawn face the brightest drawn one: functions of the mesh and the
  grid, redone with the region's mesh (step 5), not by the light update.

**How.**
- Exact seams come for free if the grid is global (by light cell, kept per
  region), not per tile with a 17-stud pad as now: two tiles read the same
  cells.
- The update returns which light cells changed; the vertices that read them
  (a vertex reads the 8 cells round a point half a cell out) are in a known
  set of regions. Those regions' meshes need new CUSTOM0.a only, not new
  geometry: with kept vertex arrays (step 5) a light-only change rewrites the
  bytes and uploads. Check whether
  `RenderingServer.mesh_surface_update_attribute_region` fits (CUSTOM0 is in
  the attribute stream): no new mesh, no node, no swap.
- Lava's block light (`lava_relit`, `_flush_lava_light`) takes the same path;
  it rebakes whole tiles today.
- The studs' and things' light (`MineSkyLit`, MineWorld.md 19) reads the
  same grid.

**DONE 2026-11-29 (branch edit-cells).**
- **The store** (`g_lstore`): light cells (stud x course) in 32 x 32 x 32
  chunks, 0..15 or 255 opaque; a chunk all one value (all sky, all rock) is
  one byte. A fresh chunk is SkyGrid's exact fill over it (`light_chunk_
  fresh`). SkyGrid reads opacity and sky floors from the live cells (the
  tile's, then its deep section's), the generator only past them.
- **Where it is kept**: round the eye (`set_light_centre`, within 2 tiles,
  the mine world's `_behind_follow` sets it) and only for tiles with an edit
  near (`deepest_edit_near`): ground never edited is lit by each bake's own
  fill as before, so streaming pays nothing more. (Making a chunk costs
  ~3.5 ms, more than the old per-tile fill: keeping it everywhere slowed new
  ground 2.5x, and mine_world_probe's pass-cost check caught it.)
- **The bake** (`sky_light_pass`, `KeptLight`): reads the kept cells; the
  grid is made only for lava's block light. Byte for byte the old fill (90
  tiles and sections A/B).
- **The edit** (main thread, in the writer call): `set_edit` notes each
  course and its column's floor before it changes (`light_note`); after
  the cells publish, `light_update` sets every cell whose state changed
  (opacity; sky between a column's old and new floor), removes light that
  came through what darkened, relights from what still lights it and from
  the sky, and spreads (the fill's buckets). Every tile whose vertices read
  a changed cell (3 studs past its edge) is added to the writer's `tiles`;
  the plates to `light_lo` / `light_hi`, which the mine world refreshes in
  the deep tier and hands to MineSkyLit. A chunk it needs not kept: the
  changed cells are named, and the whole reach (15 + 3) only if light can
  spread (a changed cell or its neighbour open air under its column's sky
  floor); a shot into open ground names nothing more.
- **The light-reach bug is gone**: the shaft names the neighbour tile (0
  stale). Found and fixed on the way: blocks placed over a kept tile's
  plates are not in its live cells, so the live sky-floor shortcut must not
  be trusted there (`live_reaches_top`); `--gate=mouth`'s tunnel read 15
  inside before the fix, 12 / 8 / 4 / 0 after.
- `BrickTerrain.set_kept_light(false)` = the old fill (bench `--old-light`);
  `light_audit()` compares every kept chunk with a fill from the generator
  and the edit table ALONE (no live cells: an independent answer).
- Checks: the bench's `--check` (kept light == independent fill after
  shots, placed slabs, the blast and 300/s: 9.5 M cells, 0 differ; no tile
  or section changed unnamed); terrain_audit, mine_world (pass 7.3 ms a
  tile, under its 8), terrain_collapse, fluid, terrain_bricks probes;
  `--gate=cave`, `--gate=mouth`, `--gate=skylit` (PASS), `--gate=deep`,
  `--gate=seams` (0 px on and off). (`--gate=cave`'s walker settles 0.34 m
  over its floor at both collider region 16 and 32: not this work's.)

| bench `--quick`, from cool | old fill | kept |
|---|---|---|
| light stage, single brick's rebuilds | 3.00 ms | 2.34 ms |
| light stage, the blast's | 1.42 ms | 1.06 ms |
| light stage, 300/s (dug crater) | 8.70 ms | 7.72 ms |
| tiles rebuilt, 300/s | 651 | 706 (+ those whose light changed: they went stale before) |
| an edit's light update (main) | -- | 0.23-0.56 ms worst |
| a blast's clear_runs (main) | 1.83 ms | 1.25-1.56 ms (cell reads in a writer call now see its own copy) |

What is left of the light stage is the blend per vertex: step 5 (kept
vertex arrays) lets a light-only change rewrite CUSTOM0 without a bake.

**Checks.** A new `--check` in the bench: after random edits, the kept grid
== a fresh full fill, every cell. mine_world_probe seams (0 of 378 / 0 of
76), `--gate=cave`, `--gate=mouth`, `--gate=skylit`, `--gate=deep` pictures
against step 0's. The light-reach bug from step 0 is gone.

### Step 5 -- mesh made by region, drawn by tile

**What.** TerrainRegions.md C3, generalised. The tile's faces, studs, scatter
and overlay bricks are made and **kept per region** (16 x 16 studs; a height
band too if a region's cost is still high in tall tiles). An edit remakes the
regions its box touches (+1 stud: faces read a neighbour cell, the packer
reads `MARGIN`); the tile's arrays are those regions' arrays put together, in
a fixed order, and uploaded.

**How.**
- The tile stays the DRAW unit: Godot's renderer has no multi-draw
  indirect, so regions as their own meshes would multiply the ~300 near
  draws (MineWorld.md 9). Joining ~1,200 vertices and uploading them is
  cheap.
- Make `build_tile` itself build by region (full = all four), so incremental
  and full cannot differ. Pieces and bricks across a region edge: the same
  rule as across a tile edge now -- each region draws its part, the UV is the
  place in the WHOLE brick (TerrainBond.md 1), hashes by the brick's corner.
- Reuse the tile's mesh RID (`RenderingServer.mesh_clear` +
  `mesh_add_surface`) and its MeshInstance instead of a new ArrayMesh and a
  new node per edit; the new-tile-node swap (`_swaps`, `_swap_step`) is then
  only for streaming, and an edit's change is one upload in one frame.
- Studs, tufts, pebbles: kept per region; the tile's MultiMesh buffer is
  joined the same way (`multimesh_set_buffer`, one call).
- The overlay brick list (`overlay_bricks`) per region; `overlay_pick` reads
  them unchanged.
- The kept per-tile `_data` Dictionary (35-74 MB, A0) is replaced by the
  kept region arrays in C++; GDScript gets only what it uploads.
- **The handover replacement (note 1), planned before this step starts**: a
  drawn generation kept per tile (or region) and set the frame its upload
  is made; a falling piece holds the regions it was cleared from (owners in
  a Dictionary, as now) and `_release` keeps letting ready groups go
  together. The overlay's holes and breaklag / multibreak read the same
  drawn generation. Gates: `--gate=handover` (0 gaps, 0 drawn twice),
  `--gate=collapse`, `--gate=multibreak` (Mega Pickaxe and grenade under
  ~160 ms, no 2 s cases).
- The instant-hide holes (note 5) and their 32-slot arrays go in this step
  once the real hole is drawn in the shot's frame or the next.
- Keep two rules from main 0e51eae3 when scatter and the overlay list go per
  region: `BrickTerrain.overlay_pick` drops bricks whose drawn faces all face
  away from the eye (after the lists are merged; `set_overlay_facing`,
  `--no-overlay-facing` for A/B, the result's `away`), and tufts and pebbles
  only on tiles within `TerrainStreamer.scatter_radius` (3) of the camera's
  (`TerrainTile.set_scatter`, applied in follow's near loop, on swap and
  after `tile.build`).

**Plan for the chat that builds step 5 (written by the steps 0-4 chat,
2026-11-29).** Land it in four parts, each merged on its own, each behind a
switch, each checked by the bench's `--check` (add: region-joined == fresh
`build_tile`, every byte of mesh, studs, scatter, overlay, glass, behind).
- **5a, the bake by region (C++ only, the biggest worker win).** Make
  `build_tile` emit per collider region (16 x 16, `coll_region()`, as step 1
  did for boxes): the top pieces' faces, `mask_faces`, `behind_faces`, studs
  and scatter, and the overlay list each into the region's own buffers,
  joined in a fixed order. Full == regions joined, one code path. Then KEEP
  each region's output (a C++ store by tile and region, like `g_live`) with
  the version of the cells it read (the region + 1 stud for faces, + MARGIN
  for the packer), and on a rebuild remake only regions whose inputs
  changed. Watch: `pack_tile` is tile-wide (greedy); check whether a change
  in one region can change pieces in another (with `set_bond_top` the top
  course is the pattern's bricks and a cut brick reads only its own cells,
  so it should be local: prove it with the check, or keep the pack tile-wide
  and diff its pieces per region). Bench today, a rebuild: 12-14 ms single,
  32 ms in a dug crater (faces 6, behind 11, light 8, the rest small); the
  target is <= 1-2 ms of worker time a brick.
- **5b, one upload, no new node (GDScript, the latency win).** An edit's
  rebuild reuses the tile's mesh RID (`mesh_clear` + `mesh_add_surface`) and
  its MultiMeshes (`multimesh_set_buffer`), in one frame; the new-node swap
  (`_swaps`, `_swap_step`) stays for streaming only. Colliders already swap
  per region (step 1). Plan the handover FIRST (note 1 above): a tile's
  drawn generation set the frame its upload is made; falling pieces hold
  tiles by generation exactly as `hold_tiles` / `tiles_ready` / `drawn_gen`
  do now (same Dictionary of owners, same `_release` letting ready groups go
  together). Gates: `--gate=handover`, `--gate=collapse`, `--gate=multibreak`
  (no 2 s case), breaklag (target: the shot's frame or the next).
- **5c, light-only rewrites.** Step 4's update names tiles whose light
  changed; most of them have no geometry change. Keep each region's vertex
  positions and normals (CPU side, no read-back) and rewrite only CUSTOM0's
  light bytes from the kept light (`KeptLight`), uploaded with
  `RenderingServer.mesh_surface_update_attribute_region` (CUSTOM0 is in the
  attribute stream); studs' custom data the same through their buffer.
- **5d, prune.** When 5b draws the real hole in the shot's frame or the
  next, remove the instant-hide holes (`TerrainBricks.hide_cells`, the
  32-slot `overlay_hole_lo/hi` in terrain.gdshader and printed_core) in the
  same change, saying why (note 5).
Keep from main 0e51eae3: overlay facing (`set_overlay_facing`) and
`scatter_radius` (above). What the tools give you: the bench
(`terrain_edit_bench_probe`, `--check --quick` ~1 min, `--region`, `--no-
live`, `--old-light`), `live_audit`, `light_audit`, `TerrainTile.bodies_*`
counters.

**5a DONE 2026-11-29 (branch edit-cells), behind `set_mesh_region(16)`, off
by default.**
- **Always on, byte for byte the old output** (`terrain_hash_probe`: every
  key of 20 tiles and their sections after a fixed edit script, saved with
  the old DLL and compared): each column's band (`ColBands`: where its cells
  can meet open air) bounds mask_faces' mask pass and exposed_brick_cells;
  the kept light skips sky_light_pass's bounds pass (no lava); one BondView
  and rect memo per bake (`t_view`). Crater rebuild 34 -> 26 ms, light 8.8 ->
  4.3 ms there.
- **The regions** are the pattern library's squares, not the collider's:
  even courses' 16 x 16 squares (4), odd courses' shifted by the library's
  offset (9, cut at the tile). No pattern brick crosses one, so a region's
  faces read only cells within 2 studs of it. `build_tile` bakes every
  region (curves, pieces by origin, mask_faces with `t_rgn`, the behind
  mask, scatter and studs held in their region, glass and behind split) and
  joins them in order; the overlay notes are logged per region and replayed
  in order; one sky_light_pass lights the regions that need it (`LightSegs`).
  With regions off it is one region, and the output is the old bytes.
- **Kept regions** (`RegionCache`, the light ring's 25 tiles): a region is
  used again when the hash of what it reads is the same (`region_geo_hash`:
  the sample's arrays over the region + 2 studs over the plates where those
  columns meet open air and their behind cells', the pieces there and the
  columns round each, the next tiles' edge serials for odd squares cut by
  the tile edge, fill / placed serials). Its light is used again while the
  light's change log (`light_log_*`, written by light_update) has nothing
  over the cells its vertices read and the behind cells its behind vertices
  walked through are the same.
- **What region mode changes in the picture**: faces are cut at region edges
  (UV is still the place in the whole brick); a behind face is keyed by its
  own brick only (it may span two bricks in front: its light is per vertex);
  scatter is not placed across a region edge; a tall brick's side is cut at
  its course.
- Checks: the bench `--check --mesh-region=16`: 770 rebuilds from kept
  regions == `build_tile_uncached`, every key (0 differ; the check found two
  misses on the way: the odd edge squares' reads into the next tile, and
  behind cells made by air outside the region's band). Every earlier check
  0. terrain_audit, terrain_bricks, terrain_collapse, mine_world probes pass
  (regions off); terrain_probe its two known failures.

| bench `--quick`, worker ms a tile rebuild | before | regions off | regions on |
|---|---|---|---|
| single brick | 12.5 | 12.7 (noise) | 11.0 |
| blast | 13.9 | 14.7 | 13.1 |
| 300/s, dug crater | 34.0 | 26.2 | 20.3 |
| regions baked / relit of 13 (single, 300/s) | | | 4.1 / 7.8, 5.9 / 9.6 |
| kept regions | | | 25 tiles, 44.6 MB |

**5a tuning (same day, main after 9b4c9014).** Why regions were baked again,
counted (bench `_why`): a brick dirties the 2-4 regions it touches; the
rest was per-call set-up every region repeated for the whole tile, odd edge
squares dirtied by any edit within 10 studs of the edge, and light kept
regions relit by changes that ended the same. Now: mask_faces' set-up is
the region's (its columns' bands, slices over its plates, behind bands from
the bake, piece sides when asked); odd edge squares hash their own 4 x 4
blocks' serials past the sample; the light log has only cells whose light
ends different, and a region's reads are a course range per 4 x 4 block
(`LightReads`); any light change is in the log while the kept light is on,
so "was it lit kept" is gone. Still exact (`--check`, 770 rebuilds, 0
differ; whole-tile bytes unchanged).

| bench `--quick`, same conditions, worker ms a tile rebuild | regions off | regions on |
|---|---|---|
| single brick (17:15 / 17:26 pairs) | 13.1 / 15.4 | 8.5 / 10.1 |
| 300/s, dug crater | 24.3 / 38.1 | 17.4 / 24.9 |
| regions baked / relit of 13, single | | 3.0 / 4.4 |
| regions baked / relit of 13, 300/s | | 4.4 / 8.0 |

The machine ran hot (99-100 C, held back) through these runs and one run
was stalled by something outside Godot: absolute numbers vary by 1.5x
between runs, the ratio (0.65) held. Quietest run, regions on: single 8.3,
faces 0.9, behind 1.9 (cells 1.1), light 3.3 (first light chunks 30-50 ms
worst). Kept regions 44.6 MB.

**ON in the mine world (2026-11-29):** `MineWorld` sets
`set_mesh_region(16)`; `-- --mesh-region=0` is the old whole-tile bake
(A/B). Windowed gates with it on, one at a time from under 80 C:
`--gate=handover` PASS (0 gaps, 0 drawn twice, edge brick 0 half-swapped),
`--gate=collapse` PASS (survey worst 4.6 ms), `--gate=multibreak` every case
ok (holes 38-83 ms, Mega Pickaxe 82, no 2 s case, no frame over 25 ms),
`--gate=seams` PASS (0 px on and off, 36 views), `--gate=bricks` PASS,
`--gate` (landed 0.05 m, cave standing, flicker 0 of 300). breaklag
`--burst --burst-every=1` was 297 ms mean / 784 worst with it on and 283 /
915 with it off minutes later: the machine was throttled (display asleep:
idle frames over 20 ms, 52 C in windowed runs), so no breaklag number was
taken; redo it with the user at the machine.

Not the 1-2 ms target. What is left a rebuild: light ~4 ms (the overlay
bricks' light every rebuild, regions relit by any light change near, and
the first edit in an area making its light chunks, 30-50 ms worst), the
behind cells tile-wide (1.2-2.4 ms), the edge serials (any edit within 10
studs of a tile edge dirties the next tile's odd edge regions). Not run yet
with regions on: the windowed gates.

**Checks.** The bench's `--check`: region-joined tile == fresh build_tile,
byte for byte, after random edits. terrain_bricks_probe, terrain_audit_probe,
mine_world_probe (seams, bond, the 157-of-157 pieces kept), `--gate=bricks`,
`--gate=seams` (0 px), `--gate=handover` (0 gaps, 0 drawn twice),
`--gate` (bare_near_tiles 0 of 300). Report rebuild ms per edit, upload ms.

**5b DONE 2026-11-30 (branch edit-cells), ON in the mine world.**
- `TerrainStreamer.in_place` (MineWorld sets it; `-- --swap-nodes` = the old
  new-node swap, A/B). An edit's bake lands on the tile already drawn:
  `TerrainTile.prepare(data)` makes its ArrayMeshes then (not drawn);
  `prepare_collision(max_shapes)` (the swap step, `shapes_per_frame` a
  frame) builds a body for each collider region whose boxes changed, OFF the
  space; `apply()`, called from `TerrainStreamer._swap_now` (the in-place
  branch), in one frame: each surface node (`Surface`, `SurfaceBehind`,
  `SurfaceGlass`) takes its new mesh (`mi.mesh = ...`; a node is made or
  freed only when a tile gains or loses glass or behind faces), every
  MultiMesh it holds is refilled where it is (`_refill_instances`: studs,
  tufts, pebbles, bricks, the edge slopes `SLOPE_KINDS`), the changed bodies
  go into the space and the old ones out, `overlay` / `_data` / counts
  replaced. `discard_prepared()` when a newer bake lands first or the tile
  leaves (`_drop_swap`). No new node per edit.
- **The handover is the old protocol, untouched**: the same `_swaps` entry
  (`"inplace": true`), `SWAP_READY`, `_swap_batch` (a batch swaps in one
  frame), holds by owners, `_release` letting ready groups go together,
  `drawn_gen[c]` set in the frame `apply()` runs -- what the overlay's
  holes, `--gate=breaklag` and `--gate=multibreak` read.
- **A hold bug fixed on the way** (the parent chat's "flash"): with edits
  coalesced, a falling piece's hold took each tile's generation BEFORE its
  clear's refresh was flushed, so after the flush the tile counted as drawn
  and the piece could go out with the ground still drawing it (seen once:
  2 of 4 tiles late, 2 frames). `TerrainStreamer.hold_tiles(rect, who,
  pending)`: tiles in `MineWorld._pending_tiles` hold for the next
  generation. Handover 3 runs in a row 4 of 4 tiles in the frame the piece
  goes out.
- **Looked at frame by frame** (the handover gate's pictures,
  user://dev/handover/piece_f*.png, regions on): f2 the dirt block drawn as
  ground, f3 the falling piece a little lower with the ground swapped, f4
  falling; one block every frame, never none, never two.
- **`--gate=handover`** counts a swap by drawn generation (the node no
  longer changes), else as before.
- Numbers (each from under 80 C, never held back): breaklag `--burst
  --burst-every=1` in place mean 35 / median 34 / worst 53-56 ms; the old
  swap 37 / 34 / 95. `--streaming`: land to swap +1 ms (old +2): a hole is
  drawn the frame its bake lands; what is left is the bake (one tile 13-45
  ms, two tiles 100-150). `--gate=multibreak`: holes 35-124 ms (Mega
  Pickaxe 74-124), no 2 s case, 0-1 frames over 25 ms (one noisy run had
  more, with the old swap similar). `--gate` edit phases: worst swap step
  1.2 ms, surface 0.9 ms; flicker 0 of 300. `--gate=collapse`,
  `--gate=bricks`, `--gate=seams` (0 px) pass.
- Not 5b's: `--gate`'s "one-file save moved to regions" failed 2 of 4 runs
  (423 of 459 edits back, 1 region file; once with `--swap-nodes`), passed
  the others: the region save writes only regions dirtied since the last
  save, and a save's timing seems to decide it. For whoever owns saves.

**What 5c needs from 5b.** 5c (light-only rewrites) replaces a light-only
refresh's whole bake + `prepare`/`apply` with a CUSTOM0 rewrite.
- The upload lives in `TerrainTile.apply()` (meshes) and
  `_refill_instances()` (studs); the mesh is the `ArrayMesh` on the
  `Surface` / `SurfaceBehind` / `SurfaceGlass` nodes, one surface each,
  format `TerrainTile.CUSTOM0_FLAGS`. Rewrite light there with
  `RenderingServer.mesh_surface_update_attribute_region(mesh.get_rid(), 0,
  offset, bytes)`: the attribute stride and CUSTOM0's offset from
  `mesh_surface_get_format_attribute_stride` / `mesh_surface_get_format_
  offset` (format functions, not read-backs).
- The bytes: C++ keeps each region's lit meshes (`RegionOut`: main, glass,
  behind, studs), joined in region order (`build_tile_impl`'s join): a
  light-only entry point can relight the kept regions (`regions_relit`,
  `LightSegs`, `light_log_hit_reads`) and hand back only the joined CUSTOM0
  of each surface and the studs' custom data (stride 20, floats 16-17).
  Vertex counts and order are the region join's, so a light-only change
  keeps them: check the tile's vertex count against the kept one before
  writing, else fall back to a full refresh.
- The streamer: the light-named tiles come with `refresh()` like edits; 5c
  needs a way to tell them apart (the writer's `light_lo` / tiles) and its
  own swap kind beside `"inplace"` (same batch, holds, `drawn_gen`).
- Switch: put it behind its own flag (`TerrainStreamer.light_only` or
  similar) with `in_place` left as is.

**5c DONE 2026-11-30 (branch claude/elated-thompson-358f24), ON in the mine
world** (`TerrainStreamer.light_only`; `-- --no-light-only`: the old way).
- **The writer** returns `light_tiles`: tiles named by the light alone (no
  cell of theirs changed). The mine world keeps them out of the refresh
  rectangle and hands them to `refresh(rect, light)`; they join the edit's
  batch.
- **`BrickTerrain.relight_tile(tx, tz, layout)`** (a worker) lights the
  tile's kept regions again and hands back each surface's whole ATTRIBUTE
  STREAM (colour, UV, UV2, CUSTOM0 interleaved as the engine lays them:
  `layout` from the surface's format, `TerrainTile.layout_of`), the studs, the
  overlay's bricks (relit every time: their light is in the overlay list, so
  a light-only rewrite sends it back with `sky_dark` and the light keys) and
  the geometry's hash, and the detail layer's pieces (main's
  TerrainRegions.md 14: they take the light of the joined lit mesh,
  `light_details`, floats 16-17 like the studs). The upload is one
  `mesh_surface_update_attribute_region` a surface (CUSTOM0 sits between the
  colours and UVs, so it is the whole stream, not CUSTOM0 alone), the studs'
  and detail kinds' `set_buffer`, the overlay list: `TerrainTile.apply_light`
  (0.23 ms mean, 0.30 worst on the main thread, multibreak), a `"light"` swap
  in the batch (holds and drawn generation as before; the drawn generation
  does not move: the geometry did not).
- **Three paths**, each giving a fresh bake's bytes:
  1. *No cell edited within 18 studs of the tile since its regions were
     checked* (`CellLog`, one box a writer call, and the cache tile's
     `geo_seq`): no sample. Each behind vertex reads its light where its last
     walk ended (`RegionOut::lpts`, 12 bytes a behind vertex, recorded by
     `sky_light_pass` with `LightSegs::rec`).
  2. *An edit near, or lava* (block light needs the grid): the sample and its
     behind cells made (~2.5 ms), every region's geo hash checked as the full
     bake does, the behind walks walked again.
  3. *A region's hash differs* (nearly always "edge serials": an odd course's
     square cut by the tile edge reads the next tile's blocks, and the shot
     was just across the edge): relight_tile runs the ordinary cached bake
     (only the changed regions baked) and compares every region it made
     again with the kept one, all but the light (`same_but_light`). Same:
     the light-only result. Not: the bake goes to the streamer as an edit's
     in-place refresh (`light_baked`), not baked twice.
  Fallbacks to a whole refresh: regions or kept light off, the tile not kept,
  a full bake of the tile waiting or in flight (it may predate the light),
  the tile drawn not the geometry relit (hash / vertex / stud counts /
  colliders differ).
- **Checked** (`terrain_edit_bench_probe -- --check --mesh-region=16`, now
  also in the blast and sustained loads, and `--lava`): every light-only
  tile relit before anything bakes it, against a fresh `build_tile`: attribute
  streams, studs, overlay bricks, light keys byte for byte, and the kept
  geometry equal to the fresh one; our stream equal to the engine's own
  (`mesh_get_surface`'s attribute data). 356 tiles: 341 light-only, **0
  differ**; 14 changed geometry (drawn from the relight's bake), 1 not kept.
  With lava: 87 relit, 0 differ. With the detail layer on (the bench now
  sets edge slopes as the mine world does): 87 relit (`--quick`), 28,499
  detail pieces in them, 0 differ. Relight 17-21 ms mean on a worker when it
  has to bake first (most tiles in the bench), 1-4 ms when not; the main
  thread no longer builds those tiles' meshes or colliders.
- Found on the way: the region hash alone is not enough to trust a kept
  region past an edit (a behind face's UV2 changed with no light-log hit and
  equal walks: the hash part that changed was "behind cells"), hence path 2's
  check and path 3's comparison.
- **Gates** (windowed, one at a time, none held back, peak 93 C):
  `--gate=multibreak` 8 of 11 light-only tiles drawn as rewrites (3 not
  kept), holes 36-84 ms, 0 frames over 25 ms; `--gate=handover` PASS (0 gap
  frames), `--gate=collapse` PASS, `--gate=bricks` PASS, `--gate` flicker 0
  of 300, save ok. breaklag `--burst --burst-every=1`: on mean 35 / median
  35 / worst 49 ms (10 rewrites); off 35 / 35 / 69 (one run each: the worst
  is noise-sized, the mean the same -- the hole's own tiles are baked as
  before; what 5c takes away is main-thread mesh and collider work for the
  tiles around).
- Before multibreak's lava fix every relight fell back on "lava" (the mine
  world nearly always has lava somewhere): path 2 handles it.
- Frame A/B after merging main (detail layer) not taken cleanly: another
  chat's `--gate=gpu` ran meanwhile and free RAM fell to 1.35 GB (even the
  no-edit case had 6 frames over 25 ms). Retake multibreak on / `--no-light-
  only` on a quiet machine if frame times matter here.

**What 5d needs from 5b.** 5d removes the instant-hide holes once the real
hole is drawn in the shot's frame or the next. 5b draws it the frame the
bake LANDS (land to swap +1 ms), but the bake still takes 13-45 ms for one
tile, more for two (breaklag `--streaming`, "baked +N"): 1-3 frames. So
before pruning, 5d must get the bake itself into a frame (or start it in
the shot's frame) -- else holes show late for a frame or two. The holes'
code is unchanged by 5b: `TerrainBricks.hide_cells`, `_release_holes`,
`MineWorld._hole_wait`, `overlay_hole_lo/hi[32]` in terrain.gdshader and
printed_core.gdshaderinc; they read `drawn_gen`, which 5b sets in the
in-place `_swap_now`. Gates: breaklag `--burst --burst-every=1` (hidden
the frame shot), `--gate=bricks` (hole handed to the rebuilt tile).

**5d measured 2026-11-30 (branch claude/infallible-chaplygin-f7fa3a), nothing
pruned yet.** The burst gate counted a hole one frame late (it read
`drawn_gen` at the next frame's start, before that frame's process landed the
bake); it now checks at `frame_pre_draw` and counts frames, and the gate splits
each edit bake (slot, queue, bake, land, swap; build_tile's stages; bakes over
14 ms). Quiet machine, 60-78 C, never held back:
- `--burst --burst-every=1`: holes drawn the frame after the shot 24-25 of 30,
  two frames on 2-3, three or four frames on 2-3; never in the shot's frame
  (the bake starts that frame and lands the next). Bake mean 8.7-10.7 ms
  (light 4.6-6.0, behind 1.2, regions 1.5), queue 0: no thread waits.
- `--streaming`: single bricks 15-22 ms (the next frame) in a cool run, 3
  bricks over 2 tiles 33 ms (two frames); bake mean 16.4 ms there (light 7.5,
  regions 3.8, behind 2.8 of which cells 1.7).
- **The tail is the first edit in an area**: one brick names 6 tiles and
  every one relights all 13 regions (`regions_relit` 13, baked 0), light
  17-33 ms a tile: the hole 4 frames late, and the next shots on those tiles
  2-3 frames (their bakes carry that edit, so their batch waits for it --
  correctly: letting a merged batch's older bakes swap alone was tried and
  changed nothing). Light is the 5c / light chat's area: the first-edit
  relight (why those kept regions are relit whole) is what stands between 5b
  and pruning the instant holes.
- Behind cells (tile-wide, ~1-1.7 ms) and the edge serials are real but small
  beside that; cutting them moves the mean, not the tail.

**5d state 2026-12-01 (merged; the holes are still there, ON).**
- Fixed: the kept light warmed ahead (`warm_light`, ring 3; `-- --no-warm-
  light`), lava near not anywhere (278 forced relights in one burst -> 0),
  a batch's older bakes swap alone (`-- --batch-coupled`). Burst: **30 of 30
  holes drawn the frame after the shot**, worst 28 ms, bake mean 5.4 ms
  (worst 10), 0 light fallbacks, 0 chunks made in the burst.
- `MineWorld.instant_holes` (ON; `-- --no-instant-holes` = the real hole
  only). Bricks gate with them off: near shot 1 frame; **20 m shot 2
  frames** (3 the first time after the gate built a room next door: the
  tile's kept regions stale by fill serial, all 13 rebaked once). The far
  tiles' bakes are ~20 ms (behind 5.5, regions 6, light 5) against ~6 near.
- Gates with it: `--gate=handover` PASS (0 gaps, 0 drawn twice),
  `--gate=multibreak` every case ok (holes 54-91 ms, no 2 s case),
  bench `--check` and `--check --warm` PASS (0 stale, kept light == fresh).
  mine_world_probe's pass-cost check failed on main's DLL and this one alike
  under other chats' load (timing).
- Later the same day (main b09c5cab): lava is asked NEAR in every path
  (`lava_near_regions` in build_tile and relight_tile; sky_light_pass makes
  the block-light grid only when lava is in reach -- before, any lava in the
  world made it every bake), and deep sections' light is warmed too
  (`BrickTerrain.warm_light_section`, `MineWorld._warm_section_step`). Bench
  `--check --warm` (tiles + sections) PASS, `--gate=cave` as before.

**5d, what is left (for the chat that takes it over).**
1. **The far bake.** A 20 m shot's tile bakes ~19 ms (bricks gate far shot,
   `--no-instant-holes`): behind 5.5 (`behind_cells` tile-wide 3.2), the
   rebaked regions 5.9 (3 of them), light 5.4 (5 relit), sample+pack 1.3.
   Near bakes ~6 ms. Under ~12 ms lands the next frame. Levers:
   - **Bake the dirty regions in parallel** (biggest): `bake_region` calls
     in `build_tile_impl` on a group task. Thread-locals it sets (`t_bricks`,
     `t_note_log`, `t_rgn`, `t_view`, `t_rect_memo`, `t_cols`, `t_bcol_*`,
     `t_behind*`) must be set per worker; the shared BondView memo must be
     per thread or locked. Then light: `sky_light_pass` over relit regions
     split by segment. Keep the join order: bytes must not change (bench
     `--check`: region-joined == fresh, 0 differ).
   - **Behind cells incremental**: `exposed_brick_cells` runs over the whole
     tile + margin every bake; keep it per tile and redo only columns near
     what changed. ~3 ms at most.
   - NOT edge serials: another chat (worktree vibrant-rhodes-8d51a0, branch
     claude/elated-thompson-358f24, `--edge-serials`) is on the edge reads.
   - Known: a tile's first bake after cells were FILLED in its 3 x 3 tiles
     (a placed block, a landed piece) rebakes all 13 regions once (global
     hash `fills`, see `region_global_*` stats).
2. **Then the prune**: `--no-instant-holes` becomes the only way: delete
   `MineWorld.instant_holes`, `hide_at` / `_break_from_box` (the shot path
   via the overlay), `hide_cleared` and its MineBuilder callers, `_hole_wait`;
   in TerrainBricks `hide_at`, `_hide_far`, `hide_cells`, `hole_wait`,
   `hole_box`, `drop_hole`, `_release_holes`, `_push_holes`, `holes`, the
   Cavities MultiMesh and `cavity_shader`, `hidden_total` / `far_hidden`;
   the `overlay_holes` / `overlay_hole_lo/hi[32]` uniforms and loops in
   terrain.gdshader and printed_core.gdshaderinc and the TERRAIN_CAVITY
   block; `hid` passed to overlay_pick (empty); the gates' reads of them
   (breaklag spaced `hid`, multibreak `hid_boxes`); terrain_bricks_probe's
   shader-hole check. Say in the commit why (note 5). Then frame by frame
   (handover pictures, `--multibreak-shots`) for flashes, the gates below,
   "5d DONE" here, merge.
**5d far bake, 2026-12-02 (branch edit-cells-5d, worktree C:/Users/lbaun/bc-5d,
NOT merged).** Lever 1 done: `BakeCrew` (own helper threads; the caller works
too, a busy crew = serial) bakes a tile's dirty regions side by side (a helper
has its own BondView + rect memo), and `sky_light_pass` lights regions side by
side when the light is kept and no grid was made. `BrickTerrain.set_bake_threads`
(default 4, 1 = old order); bench and terrain_hash_probe take `--bake-threads=N`.
Bytes: hash probe saved at 1 thread, compared at 4: 0 of 2304 differ; bench
`--check --quick --mesh-region=16 --warm` PASS (also after merging main
3d2e2cac). Bench (headless, editor open, relative): single build_tile mean
11.7 -> 8.8 ms, worst 44 -> 28; blast 19 -> 12. NOT yet run: the windowed
`--gate=bricks --no-instant-holes` (does the 20 m hole show the next frame?).
If it still takes 2 frames: lever 2 (behind cells incremental, or split
exposed_brick_cells by rows with per-thread views/outs ORed).

- Gates for 5d: `--gate=breaklag --burst --burst-every=1` (frames line: all
  the next frame), `--gate=bricks` (near + far shot by the next frame),
  `--gate=handover`, `--gate=multibreak`, `--gate=collapse`, `--gate=seams`,
  bench `--check --quick --mesh-region=16 --warm`, mine_world /
  terrain_bricks / terrain_audit probes.

**5d, later 2026-12-02 (same branch; main 4dba9f15 merged in).** The gate
with lever 1 alone: far shot 2 frames, then 1 (bake 17.6 ms: at the frame,
by chance). Done since, each keeping the bytes (hash probe 1 vs 4 threads
0 of 2304 differ; bench `--check --quick --mesh-region=16 --warm` PASS):
- **Lever 2**: `exposed_brick_cells_crew` -- the behind cells' rows (12
  pieces of 3) on the crew, the caller into the tile's cells, each helper
  into its own with its `CrewView` (the view it then bakes its regions
  with), ORed. build_tile and relight_tile. behind_cells 3.1 -> 1.7 ms.
- **Colliders beside the regions**: item 0 of the regions' crew job
  (`stage_ms.colliders`, inside `regions`): ~2.5 ms off the serial path.
- **Late landing** (`TerrainStreamer._late_land`, `-- --no-late-land`): an
  edit's bake that finishes after `follow` lands and swaps at
  frame_pre_draw (polled), the overlay re-picked there (`pick_now`). The
  deadline was the next frame's `follow`; now it is that frame's pre-draw.
- **The prune** (item 2 above, all of it): commit d823442e. The overlay's
  `hid` is empty; `terrain_coarse._far_hidden` stays (far-tier blocks under
  the detail, not holes).

Gates (editor closed, one run at a time, each started under 78 C, none held
back): bricks far shot **1 frame in 3 of 4 runs** (bakes 14.7-16.6 ms; the
miss: bake done at 14.7, landed 21 ms later -- no frame boundary in that
window, a long frame after the shot); near shot 1 frame every run.
breaklag `--burst --burst-every=1`: **30 of 30 next frame** (1 in the shot's
own frame), worst 29 ms. handover PASS (0 gaps, 0 drawn twice); multibreak
every case ok, holes 24-56 ms, 8-edit Mega Pickaxe 104 ms (pictures: no
flash; the edit's frame shows the ground whole, the next the hole);
collapse PASS; seams PASS 0 px; mine_world / terrain_bricks /
terrain_audit probes PASS. Left: a far bake is still ~15 ms, so a long frame
after the shot makes it 2 (33 ms at 20 m). Next lever if wanted: the far
tile's behind faces (BEHIND_RING 2 bakes them 20 m out; they are drawn only
in the 12 m reach) -- a ring by the eye's distance, not its tile.

**5d DONE (2026-12-02).** The behind ring by the eye's distance:
`BrickTerrain.set_behind_reach(studs)` + `set_behind_eye(stud)`; a tile has
behind faces only if its footprint is within the reach of the eye's stud
(XZ). The mine world sets 16 m (`MineWorld.BEHIND_REACH_M`: the overlay's
12 m and 4 m for a tile's bake to land as you walk in) and re-checks every
4 studs the eye moves (`BEHIND_STEP`); `-- --behind-ring` = the old ring of
2 tiles. Reach 0 (the default: probes, bench) is the ring, so their bytes
are unchanged (hash probe 0 of 2304 differ, bench `--check` PASS). Sections
follow the same rule through behind_wanted. A tile that leaves the reach
keeps its faces till 3 tiles out (`drop_behind`, as before); a relight of a
tile whose behind state changed rebakes it (the regions' global hash).
Gates on it (editor closed, one at a time, each started under 78 C, none
held back): bricks far shot **1 frame in 3 of 3** (bake 9.6-11.8 ms, no
behind stage; the first shot there 2 frames, was 3-4); near 1 frame;
burst 30 of 30 by the next frame (4 in the shot's own frame), worst 30 ms;
handover PASS; multibreak every case ok, holes 34-56 ms, Mega Pickaxe 83 ms;
collapse PASS; seams PASS 0 px. The instant holes are gone (d823442e).
Open: the behind faces of a tile entered at more than ~4 m a rebake (a
vehicle, flying at 50 m/s) arrive a frame or two after it is in reach; a
shot hole there in that window shows no walls behind it.

### Step 6 -- one edit batch a frame; the glue in C++

**What.** Everything that runs per edit on the main thread, once a frame for
all of the frame's edits; the per-frame bookkeeping in C++.

**How.**
- `terrain_edited` today calls ~10 listeners per edit (farming, mobs, water,
  buildings, chests, wiring, drops, sky_lit, deep, collapse). Gather a frame's
  edits into one list of boxes (and dirty regions) and call each listener
  once with the list. Measure first: `--gate=multibreak` (edit_log_on)
  gives each listener's ms per edit. Every listener keeps a place (note 4),
  the far tier's `field_changed_soon` included (note 3).
- The overlay's fill reads ~35k entries in caves (1.35 ms main thread, the
  terrain chat 2026-11-28): to C++ or a worker here.
- The streamer's per-edit bookkeeping (`refresh`, `_gen`, batches, swaps) and
  TerrainBricks' fill move to C++ beside the store, with one call a frame
  (EngineChoice.md: "a brick engine inside Godot"). Do this only for what
  `--gate=cpu` shows costs (scripts are 4.4 ms of an on-foot frame, all of
  them; the terrain's 1.0-1.4 ms).

**Checks.** `--gate=cpu` before and after; every gate of steps 1-5 again.

**Measured first (2026-11-30, editor closed, no other Godot running, each
windowed run started under 80 C, none held back).** `--gate=multibreak`
(edit_log_on), ms an edit, the old way (`-- --no-edit-batch`), two runs:

| listener | shot / pickaxe / hand block | grenade (~450-530 cells) | Mega Pickaxe (8 edits, all) |
|---|---|---|---|
| farming, mobs, water, buildings, sky_lit, collapse | 0.01 each | 0.01 each | 0.02-0.04 each |
| chests + wiring + drops | 0.03-0.08 | 0.20-0.24 | 0.26-0.39 |
| deep (`refresh_box`) | 0.01-0.03 | 0.01-0.02 | 0.05-0.06 |
| flush (streamer refresh + far) | 0.06-0.12 | 0.07-0.09 | 0.27-0.33 |

All together 0.15-0.6 ms an edit: as step 0 found, the listeners are not
the cost. The one that grows is **wiring** (split out of chests_wiring_drops
since: wiring 0.03-0.05 a small edit, 0.11-0.34 a grenade; chests and drops
under 0.01): `MineWiring.check` walks the edit's box cell by cell for wire
bricks (`WiringLinks.scan`) and relights it, so it scales with the box.

`--gate=cpu --cpu-ladder` (on foot, still, flat out): process+scripts+step
1.69 -> 0.34 ms with every script paused; the terrain's nodes each within
the run's noise (Water -0.15, Bricks -0.16, Far -0.07, Streamer +0.11, Deep
+0.15; MineWorld itself -0.59). Standing still nothing of the terrain costs.

**DONE 2026-11-30 (branch claude/edit-cells-6-66f78e).**
- **One edit batch a frame** (`MineWorld.edit_batch`, on; `-- --no-edit-batch`
  is the old way). `terrain_edited` does at the edit only what the same frame
  reads back: the water's own copy of what is solid
  (`BrickFluid.terrain_changed`: the farm gate digs a channel and pours water
  into it in one frame, and in the batch the water was wiped), the tiles to
  the streamer, and the plate box and light box to the deep tier (their edit
  generations are read at once by the overlay's holes, `_hole_wait`, and by
  `ground_ready`). Farming, mobs, buildings, chests, wiring, drops, MineSkyLit
  (new `dirty_boxes`: one walk for all the frame's boxes), the collapse
  survey and the far tier's `field_changed_soon` (one rect) are told once,
  at the end of the frame (a deferred call: after the physics step or the
  process that made the edits), with the frame's edits in order and the
  listeners in their old order. An edit a listener makes there (a building
  tipping) starts the next batch. Box listeners still take each box (wiring,
  mobs' nav, buildings, the collapse queue): nothing an edit used to trigger
  is merged away.
- **The overlay's pick**: it was already C++ (`overlay_pick`). New
  `BrickTerrain.overlay_pick_fast` gives its answer byte for byte (the same
  tests in the same order, the candidates in the same order) with a flat key
  table kept between calls instead of a `std::unordered_map` node a brick,
  kept buffers, and the hidden boxes' bounds tested before each hole.
  `TerrainBricks.pick_fast` (on; `-- --old-pick`), `pick_check` runs both on
  the same lists; `--gate=cave` now looks round in its cave, a pick a frame,
  and compares. Overlay facing and `scatter_radius` are untouched (the pick
  keeps the facing pass; scatter is not in it). Outside the bake and upload
  code: one new function beside `overlay_pick`.
- **Streamer bookkeeping and TerrainBricks' fill to C++: not done, nothing
  to gain now.** The streamer's per-edit `refresh` is 0.05-0.09 ms (flush
  above) and costs nothing standing still; its swap per edit (a new tile node)
  is what step 5b replaces. The rest of a fill after the pick (~0.3 ms: the
  lists gathered, the buffer sized, `_mm.buffer` uploaded) moves with step 5's
  overlay list per region. Both wait until step 5 is merged.
- Found on the way: `--gate=mobs` failed "a boar hurt by the player charges
  and hits" with the batch on AND off. Not the batch: a herd noted a member's
  health only at its think (4 a second), and the gate hurts the boar 10
  frames after spawning it, so the blow was never seen. Fixed: health noted
  when a member joins (`Herd.note_joined`); the gate passes. Not changed: the
  multibreak gate's first Mega Pickaxe makes 0 edits both ways (its target).
  `wiring_gate`'s wire-brick check now waits a frame (the wiring hears of an
  edit at the end of its frame); its zombie-alarm check failed once of four
  runs (it answered the player, not the alarm), both ways otherwise passing.

| | before | after |
|---|---|---|
| listener calls, Mega Pickaxe (8 edits) | 8 x 10 | at the edit 8 x 3 (water, deep, tiles); 3 batches x 9 |
| listeners an edit, all (multibreak) | 0.15-0.6 ms | 0.15-0.6 ms (the same work, grouped) |
| hole drawn, multibreak (2 runs each; after = on main 180f85a6) | shot 61-84, pickaxe 35-48, hand 47-48, grenade 49-105, mega 61-103 ms | shot 79-85, pickaxe 42-49, hand 42-119, grenade 57-97, mega 90-105 ms; no 2 s case |
| overlay pick in the cave, 239 fills (18.8k entries, 391 in reach) | 0.22-0.25 ms, worst 0.53-1.18 | 0.16-0.17 ms, worst 0.33-0.39; 0 differ |
| `--gate=cpu --cpu-ladder` | 1.69 -> 0.34 ms | 2.32 -> 0.34 ms (a noisy run: free RAM fell to 1.8 GB; still frame, no edits, so neither change runs) |
| bench `--check --quick` | | every check 0 differ (before and after merging main) |

The gate's cave never reached the "35k entries, 1.35 ms" case (18.8k read,
391 in reach): the fast pick's gain grows with the bricks in reach (the
key table is what it replaces), so a bigger cavern gains more than this.

Checks passed (batch and fast pick on): `--gate=handover` (0 gaps, 0 drawn
twice), `--gate=collapse` (16/16), `--gate=multibreak`, `--gate=cave`
(standing; picks 0 differ), `--gate=farm`, `--gate=wiring`,
`--gate=buildings`, `--gate=inventory`, `--gate=skylit`, `--gate=breakwater`
(a report); terrain_audit, terrain_bricks, terrain_collapse, mine_world
probes; terrain_probe its two known failures; the bench's checks. Rerun on
main 180f85a6 (regions on, top from the patterns): bench, cave, handover,
collapse, multibreak, the five probes; and on main d594edb8 (5b, the edit's
rebuild into the tile drawn): handover (0 gaps, 0 drawn twice), collapse
(16/16), multibreak (holes 36-97 ms, Mega Pickaxe 97, grenades 49-83, 3
batches for its 8 edits), cave (picks 0 differ).

**Then (same branch, 2026-11-30): the wiring's box walk in one call.**
`WiringLinks.scan` asked `solid_at` through a Callable for every stud and
course of the edit's box. With the terrain's own `solid_fn` it now calls
`BrickTerrain.material_courses(lo, hi, material, plates)` (C++: the courses of
one material in a box, in the walk's x, z, y order) and notes the nodes gained
and lost in the walk's order; a probe's own `solid_fn` keeps the walk.
`-- --wiring-scan-check` runs both: the wiring gate checks them equal (0 of
118 boxes differ), multibreak prints them: 13 boxes, 0 differ, 0.029 ms a box
against the walk's 0.177 (the same boxes in one run; the CPU was clocked down
to a third then, so read the ratio, not the ms). wiring_probe 201/201.

### Step 7 -- the deep tier the same way

Deep sections (`build_section`, `terrain_deep.gd`) take steps 1, 2, 4 and 5
with the same region size in X and Z and a height band of the section
(96 plates = 32 courses; try 16-course bands). Checks: `--gate=deep`,
`--gate=handover`, `--gate=cave`, mine_world_probe's tile-section seams.

**For the chat that starts step 7 (from the 5d chat, 2026-12-01).** 5d is
still going on (the far bake, then the prune) in
`claude/infallible-chaplygin-f7fa3a`; what it merged that step 7 meets:
- The kept light is warmed ahead round the eye (`BrickTerrain.warm_light`,
  `MineWorld._warm_light_step`, `WARM_RING` 3): chunks over each tile's
  surface band +-1 chunk. Deep sections under the band are NOT warmed: a
  first edit deep in a cave may still fall back (names its whole reach). If
  the deep tier keeps light the same way, warm its sections too (count
  `light_fallbacks` and `light_made` in the stats during a cave shot).
- The bake's relight asks for lava within the light's reach of the tile's
  regions, not anywhere (`build_tile_impl`); `build_section` has its own
  light path -- check it does not relight on any lava in the world.
- A tile's batch has a "join" generation per tile (`TerrainStreamer.
  _join_batch`): older bakes swap alone. Sections swap through
  terrain_deep.gd's own `_sec_ready` / `ready_box`, untouched.
- The region cache's global hash counts which part made a tile rebake whole
  (`region_global_field/flags/fills/placed` in get_tile_pack_stats): fills
  (cells filled by an edit, in the 3 x 3 tiles) rebake every region once.
- `--gate=breaklag --burst` now counts frames (drawn at `frame_pre_draw`)
  and prints each late shot's bake chain; `_edit_drawn_after(gens0)` checks
  a shot's tiles drawn by the next frame (bricks gate). Sections are not in
  either: add `_deep.drawn_gen` if step 7 wants its holes timed.

**Step 7 state 2026-12-01 (branch claude/edit-cells-7-2dc112, merged; NOT
done: the sections' light-only rewrites and height bands are left).** Every
switch below is ON in the mine world, with its A/B flag.
- **Measured first** -- bench `--deep` (`terrain_edit_bench_probe`): the
  three loads from inside a deep-tier cave (ray_cell + find_brick_cell),
  build_section's `stage_ms`, section colliders through TerrainTile, and
  `--check`: stale sections and tiles, kept section colliders == fresh, live
  == fresh, kept light == independent fill, and (`--sec-region=16`) every
  section bake from kept regions == `build_section_uncached`.
- **What it found and fixed:**
  - Stale section light: an edit 2 studs past a tile edge, light read 3
    studs past it, the deep tier named sections 1 stud out. `terrain_deep`
    names `EDIT_MARGIN` (2) studs out for the cells' box and `LIGHT_READ` 3
    studs / 6 plates for the light box (`refresh_light_box`).
  - Every cave shot rebaked the surface tile over it (1.33 tiles an edit,
    ~9 ms each, nothing changed). An edit wholly under a tile's floor no
    longer names it (`below_tiles`, the far tier still told; floors noted by
    section samples). `set_below_floor_unnamed`, `-- --deep-names-tiles`.
  - Lava anywhere: sky_light_pass ran its bounds pass whenever any lava
    existed (5d had moved the grid behind lava-in-reach); now only with lava
    in the grid's box. Same bytes (bench `--deep --lava`).
  - Deep light warming: 5d's `warm_light_section` (merged the same day; I
    dropped my copy): the cave's first shots make 0 chunks in their bakes
    (64 before).
- **Step 1 / step 2 for sections were already there**: `add_section_boxes`
  per collider region with bodies adopted (bench: 0 of 108 regions differ),
  `g_live_sec` read by `sample_section` (0 of 4.5 M cells differ).
- **5a for sections** (`build_section_impl`, `set_section_region(16)`,
  `-- --sec-region=0`): the tiles' 13 pattern-library regions, each the
  section's whole height, with the tiles' hashes, edge reads and light log;
  kept for the eye's 3 x 3 tiles x its section +-1 (27, `sec_keep`): the
  light ring x behind band (~75) pushed a neighbour out and its first edit
  baked whole. 598 bakes == uncached; kept **30 MB** for 27 sections (the
  user's ~50 MB question was not reached).
- **5b for sections** (`terrain_deep.in_place`, `-- --deep-swap-nodes`): the
  bake prepared on the section drawn, applied at the swap; same batch, holds,
  drawn_gen. Bakes start once at the end of the edit's frame, cells-named
  sections first, 4 edit slots (`start_at_edit`, `-- --deep-start-late`).
- **Checks, all switches on:** `--gate=deep` (standing, cave across a floor),
  `--gate=cave` (standing, picks 0 differ), `--gate=handover` PASS with a new
  case: a block falling in a deep cave -- 0 gaps, 0 drawn twice, both
  sections drawn the frame the piece goes out; its pictures
  (`handover/deep_f*.png`) looked at frame by frame and measured: one block
  every frame. `--gate=collapse` PASS, `--gate=multibreak` every case ok
  (holes 48-83 ms, no 2 s case, 0 frames over 25 ms). Bench `--check --quick
  --mesh-region=16 --sec-region=16 --warm` and `--deep --check` PASS.
  mine_world, terrain_audit, terrain_bricks, terrain_collapse probes PASS
  with `--mesh-region=16 --sec-region=16` (tile-section seams 0 of 65).

| bench `--deep`, worker ms (editor closed, A from 53 C, B from 57 C, B ran hotter: peak 98 C) | A: all off | B: all on |
|---|---|---|
| single brick: build_section | 15.6 | 12.2 (baked 5.1 / relit 8.6 of 13 regions) |
| single brick: worker an edit (sections + tiles) | 35.0 (1.33 tiles named) | 18.8 (0.05 tiles) |
| blast in a cave wall (972 cells, 1 section) | 9.5 | 10.5 (first edit: all regions baked) |
| 300/s in a cave: build_section | 16.7 | 14.1 |
| 300/s: worker a frame | 118 ms = 7.1 cores | 83 ms = 5.0 cores |
| 300/s: main a frame (clear + section colliders) | 1.94 | 2.23 |

Cave shots (`--gate=handover`, 11 wall shots): hole drawn **1.9-2.0 frames**
after the shot on average, worst 4 (all off 2.45); a shot naming one section
is drawn the next frame; the 3-4 frame ones loosed a small piece a frame
later and the section rightly waits for that piece's handover.

**5c for sections (same day, merged after):** `BrickTerrain.relight_section` (a bake from kept regions; every region the same but its light -> attribute streams, studs, overlay for `TerrainTile.apply_light`, else the bake as "full"; nothing kept -> the bake itself) and `terrain_deep.light_only` (on; `-- --deep-no-light-only`): sections named by an edit's light box alone get a "light" swap in the same batch. Bench `--deep --check --sec-region=16`: 9 rewrites == build_section_uncached, 0 differ. Gates: handover PASS (10 light rewrites, 0 fallbacks; cave shots 1.9 frames), deep standing. Not timed on a quiet machine (the user's game was running).

**Height bands (2026-12-02, merged, OFF):** `BrickTerrain.set_section_band(courses)` cuts each section region into bands of that many courses (`RegionRect.y0/y1`: mask_faces, the behind pass and the detail pieces keep to the band; the region hash reads the band +- 13 plates). Exact: bench `--deep --check --sec-band=16` 598 bakes == uncached, light-only 0 differ. Not switched on: in the bench's cave (plates -61..-36, band edge at -48) nearly every edit is within 13 plates of both bands, so both rebake (cells reasons 431 -> 862) for twice the regions' overhead; and the A/B could not be timed -- the machine was throttled at night (the band-0 run 115 ms a section bake against 12 ms earlier). Retaken 2026-12-02 morning (editor closed, no other run, but the chip ran 87-90 C and two runs had held-back samples): bench `--deep`, band 0 / 16 / 0 / 16: section bake 21.5 / 19.2 / 19.3 / 13.8 ms, 300/s 9.2 / 5.3 / 5.7 / 4.9 cores -- noise-sized, not slower. `--gate=handover`'s cave shots with bands on: 2.27 frames, bakes 14.0 ms (off: 1.91, 11.6). No gain shown: OFF in the mine world (`-- --sec-band=16` to try). A cave edit far from a band edge (not this bench's) is where they would pay.

**Section colliders kept by region (2026-12-02, merged, ON with section regions):** `add_section_boxes_kept`: each collider region's boxes used again while the hash of its columns +-1 stud (cells and open air, every plate) is the same. Bench `--deep --check`: 3255 bakes == uncached (boxes included), kept bodies == fresh; single brick 6426 regions kept / 578 made. Boxes stage 1.63 -> 0.73 ms a single-brick section bake, 1.51 -> 0.88 at 300/s (one run each, the second from a cooler start). `--gate=deep` standing, `--gate=handover` PASS.

**Left for step 7** (B's build_section breakdown: behind cells 1.8-2.4 ms
section-wide, light 2.8-3.5, boxes 1.1-1.3 section-wide, arrays 1.2, regions
5): the behind cells, made section-wide every bake (1.8-2.4 ms): keep them and redo only
round the edit.

**For step 8 (step 7's switches and runs, 2026-12-02).**
- Bench, the cave case: `terrain_edit_bench_probe.gd -- --deep [--quick] --mesh-region=16 --sec-region=16 --warm` (timing: editor closed, no `--check`); add `--check` for every check (stale sections/tiles, kept section colliders, live, kept light, bakes == `build_section_uncached`, light-only == fresh). The old section bake: `--sec-region=0 --deep-names-tiles`. `--sec-band=16` tries height bands. `--lava` puts lava far from the cave.
- Cave hole frames: `--gate=handover` (its last case, "cave shots": frames from a wall shot to its sections drawn, and the deep falling-block handover). The cave the bench and gate use sits across a 48-plate band edge; a gate run with the user's game or another chat's Godot open is not a timing.
- Mine world switches, each ON, the old way in brackets: `-- --sec-region=0` (whole-section bake), `--deep-swap-nodes` (a new node per refresh), `--deep-start-late` (bakes start at the next follow), `--deep-no-light-only` (light-only sections baked whole), `--deep-names-tiles` (cave edits name the surface tiles over them); OFF: `--sec-band=16` (height bands). The tiles' own switches are 5a-5d's.
- Step 7's numbers to retake against: bench `--deep` single brick worker 35.0 -> 18.8 ms an edit, build_section 15.6 -> 12.2 ms (boxes since 1.6 -> 0.7), 300/s 7.1 -> 5.0 cores; cave holes 2.45 -> 1.9-2.0 frames. Kept data: section regions 30 MB (27 sections), section boxes small, live sections ~2.6 MB.

**Design for the behind cells kept (read 2026-12-02, not built).** `exposed_brick_cells` marks every cell of every brick that has a cell beside open air. What one cell's mark reads: its brick's rect (`BondView::rect`: placed blocks, built cells' old-lattice brick, or the pattern brick cut to its own cells -- never past the pattern library's 16-stud square, up to 3 courses tall) and `s.open` beside every cell of that brick. `open` is a flood fill: breaking into a sealed pocket changes it over the whole pocket, so the change set must be a diff of `vox` AND `open` against the kept sample, not the cell log. Exact rule: D = cells whose vox or open differ; a mark can change only for a brick with a cell in D or beside it, so recompute the marks in B' = bbox(D) grown 17 studs / 10 plates from seeds in B'' = B' grown again by the same, and keep the old marks outside B'. With 16-stud squares B'' is the whole sample across (36 studs): the gain is in height only, ~98 -> ~45 plates for a small edit, so ~1 ms of the 1.8-2.4. Memory: vox + open + marks kept per kept section, ~380 KB x 27 = ~10 MB (40 MB with the regions: under the ~50 MB ask). Check: the bench's `--deep --check` (every key of a bake == uncached; the region hashes read the behind cells, so a wrong mark shows). Worth doing only with step 8's numbers in hand: the section bake is ~12 ms, the light pass (2.8-3.5) and the regions (5) are bigger.

### 5e -- a building's wall (2026-12-22)

`--gate=buildings`: a shot wall's hole 9-12 frames late, natural ground 2-5 on
the same PC. Two causes, both fixed:

- **All 13 regions baked again for one brick.** The region key held a fill
  serial a tile and ONE placed serial for the world, and a building is all
  placed bricks. Now a serial a stud column (`brick_serial`), counted after the
  change is written, read before the sample (`BrickSerials`) over the region's
  own pattern square and 5 studs round it (HALO 2 + the old pattern's 3).
  Bench, alone: 13 -> 6.1 regions a shot, 34.0 -> 23.9 ms (one thread 58.0 ->
  32.5). `terrain_edit_bench_probe.gd -- --built --check --mesh-region=16
  --sec-region=16`: 0 of 620 bakes differ from fresh ones (two seeds); with the
  serials left out of the key 54 of 287 do, so the check sees a wrong reuse.
- **The first shot found its brick in 36-56 ms, on the main thread.** Its tile's
  live cells were out of the store (64 kept, ~240 tiles drawn, the nearest
  streamed in first and so out first) and were made again from the noise. The
  5 x 5 tiles round the eye now stay (`live_keep`), and any not kept are made on
  a worker (`_warm_cells_step`, `warm_cells`): 0.2 ms.

First shot 190-230 -> 107-139 ms, later ones on one tile 55-75 ms as before, with
the PC 54-92 % busy with other programs: bakes took ~4x step 8's times, so
**retake on a quiet PC**. The gate's "by the next frame" check still FAILS
(6-8 frames). Left, in a 45-58 ms bake: light ~12, sample + pack ~7, behind
cells 4-8 ms. And bricks let go over the hole (`ground_collapse`, 50-100 ms on)
hold its tiles and join its batch: the shot's own finished bake then waits for
theirs, ~3 frames.

### 5f -- bricks cut over a tile edge; the crystals' light (2026-12-23)

Two of the bench's `--check`s failed on main; both were the game.

- **"Kept light equals a fresh fill"** (21-279 cells): `SkyGrid::opaque_raw`'s
  generator path took every generated cell but air as opaque. Written before
  the generator laid glass (the Crystal Caves' crystals, TerrainGen2 stage 3,
  2026-12-09): a crystal passed light where its live cells were kept and
  stopped it where they were not. It asks `material_is_glass` now.
- **"Every tile and section an edit changes is one it names"** (1 tile stale):
  an edit named the tiles within MARGIN (2 studs), whose samples hold it. But
  a pattern brick is up to 6 studs long, and a tile reads every brick in it
  and in the 2 studs round it. Cutting one from up to 7 studs away left the
  next tile drawing it whole, until something else baked that tile.
  `name_cut_bricks` (brick_terrain.cpp; carve, fill_box, clear_runs) names
  those tiles too: `cut_tiles` (in `tiles` as well), and `cut_boxes` for the
  deep sections and islands, which are found by box. Who joins several edits'
  results into one must join `cut_boxes` (the collapse's columns, lava rock,
  the wiring's `_merge` do).
- **Light is read 4 studs past an edge, not 3**: a behind vertex walks through
  the sample's margin (2) and reads the two cells past it (`light_name_cell`,
  `TerrainDeep.LIGHT_READ`).
- **The hole does not wait for a cut tile**: no cell of it changed, so it is
  refreshed in a batch of its own (`MineWorld._pending_cut`; the sections in
  `TerrainDeep.refresh_box`).
- **Check**: `terrain_edit_bench_probe.gd -- --edges --warm --check
  --mesh-region=16 --sec-region=16 [--seed=N] [--quick]` (25-50 s): small
  edits 2-7 studs from a tile edge, on the surface and in caves; every tile and
  section over the edge that was not named must bake as it was. Before: 7
  stale in ~220 edits; after: 0 in ~1600 (4 seeds). `--seed=N` now works for
  every load of the bench, and a stale tile prints its edit and what differs.
- **Cost** (bench `--quick`): tiles named a shot 1.58 -> 2.00, sections 0.21 ->
  0.42; tile bakes under sustained fire 710 -> 827 (+16 %); clear_runs 0.07 ->
  0.10 ms. Most cut tiles bake the same as before (60 of 341 changed); naming
  only bricks beside open air was tried: 8 % fewer, behind faces stale again.
- **Holes** (breaklag `--burst --burst-every=6`, 4 runs each, alternated, other
  programs running): mean 72 ms before, 70 after, median 41 both. At
  `--burst-every=1` the runs were too noisy to tell (117-256 ms before).
- **Still failing, before and after alike**: `--gate=buildings` (6 frames) and
  `--gate=bricks` (near shot 4-5 frames, far 1-2).

### 5g -- the late holes that were left (2026-12-23)

`--gate=buildings` 6 frames, `--gate=bricks` near shot 3-5. Four causes:

- **A room built anywhere made the ground beside it look changed.** 5e's brick
  serials were hashed into 65,536 slots: a build counts up hundreds, a region
  reads ~700, so most regions met one, and the first shot there baked all 13
  (the near shot: 25 of 26 regions, 2-4 of a tile really changed; now 7). A
  page a tile now (`BrickSerialPages`), no two columns share a count.
- **A shot's finished bake waited for what fell after it.** Bricks let go over
  the hole hold its tiles, and `_swap_batch` stopped at any hold. A bake whose
  sample is older than the clear still draws those bricks, so it swaps now
  (`_before_holds`, sections too). Older is by number, not by generation: the
  collapse takes `BrickTerrain.next_clear_epoch()` just before it clears, a
  bake returns `clear_epoch` as read after its sample. `-- --hold-older`: the
  old way.
- **Two tiles, one crew.** The second bake ran its regions one after another.
  Two crews now (`-- --bake-crews=1`: one). More threads a crew: no gain (a
  wall shot bakes ~3 regions; bench `--built` 17.7 ms at 6 and 8, 18.4 at 4).
- **The tops as generated were not warmed**: a first shot's bake made them,
  7-10 ms. `warm_cells` makes them with the cells, `cells_kept` asks for both.

Wall shots (`--gate=buildings --shots=16`, 3 runs each, alternated, no other
Godot running, an Android emulator was; the last cause not fixed yet):

| | first shot | the 8 later ones that hit, frames |
|---|---|---|
| all on | 4, 4, 4 | mean 2.6, worst 4 |
| `--bake-crews=1` | 4, 4, 5 | mean 3.0, worst 8 |
| `--hold-older` | 6, 6, 6 | mean 4.0, worst 12 |

With all four: the wall's first shot 2-3 frames (5 runs), the near shot 1 (2
runs) and 32 of 32 later near shots by the next frame (11 of 16 before, on a
busier PC). multibreak: the same with and without (grenades 170-350 ms).

**Still failing:** buildings (2-3 frames). A wall tile's bake is ~18 ms alone,
~30-40 in the game with two at once; the next frame needs under ~19. It is
spread out: light 6-9 ms, regions 11-14, behind cells ~4, sample + pack 5.
bricks' far shot is 1 or 2 frames by chance (bake ~16-20 ms).

**The gates.** The near and the wall shot wait for the warm ring first, as the
far shot did (the gate jumps, a player walks); `warm_done` asks for the cells
too. `--shots=N` fires N more and prints each one's frames: a report, and it
damages the tower, so do not judge that run's later checks. `[shot]` lines say
where each bake's ms went. handover: "swapped" is now a bake that knew the
clear (one from before it still draws what falls); each case also runs with the
block standing first; and a spot on the block is read off the screen every
frame. That found **falling sand missing for the frame it was let go** (its
MultiMesh was culled by the last frame's box): `_fall_sand` sets the box.

**Seen, not fixed:** bricks' "no sky light at the dark room's brick corners"
fails about half its runs (19 bricks at 15), before these changes too (fixed
in 5h). multibreak's `hand_block` makes no edit, with the old ways as well.

### 5h -- daylight on the bricks of a sealed dark room (2026-12-23)

Two things, one the gate's and one the game's.

**The gate: 19 bricks at 15, about half the runs.** The room was not roofed ON
SCREEN. Building it cuts some ground loose; what falls holds its tiles till
they can swap with it (`GroundCollapse._wait`), and the gate disabled the
collapse node 60 frames later, before it laid the roof. With a piece still
waiting, nobody let the tiles go: their bakes landed and were never drawn
(landed 22, drawn 7, still so 90 frames on), and the bricks laid were, rightly,
an open room's. `MineWorld._freeze_collapse` waits till the collapse is idle
(4.6-5.4 s here), then disables it; bricks, skylit, seams and studshadow use it.
Nothing in play disables the collapse. A gate that disables it after an edit
must go through that function.

**The game: bright slits at the room's corners**, in the runs that passed (63
and 82 of 255 where the walls are 13). A brick at an inside corner runs on
through the wall, its far end in the daylight. Its hidden faces took the
BRIGHTEST drawn light at each corner of the box, so along the room side they
faded from the outside's 15 to 0, and they show there in two places:
- the bevel, which took the light of its top face, hidden or not. The pick now
  sends which faces are drawn (COLOR.b, unused before) and a bevel takes the
  first DRAWN face it lies between (terrain.gdshader, TERRAIN_BOX);
- the strip of the next brick's underside in the groove, seen from below:
  `overlay_fill_undrawn` takes the darker where drawn faces meet.

The bricks gate now also reads the room off the screen: its brightest pixel
with the bricks laid is no more than 10 over the same view without them. It
failed with the slits, and with only the first half of the fix.

**Seen, not fixed (the shot timing is another chat's, branch open-gates):**
with the collapse waited out, the bricks gate's near shot bakes tile (-1, -1)
in 27-38 ms against 14-21 before (4 runs each, alternated, on a PC busy with
other chats' runs), nearly all of it `sample` (sample+pack 19-26 ms, 4-5
before), though `warm_done` had said the ring was warm after 0 frames.
`cells_kept` asks only whether the tile has live cells, not whether their
plates reach what the next sample needs (a sample needing more builds them
anew): the likely cause, not proved. Both gates' shots still take 1-3 frames,
with this change and without.

### 5i -- a wall's hole by the next frame (2026-12-23)

`--gate=buildings` (2-3 frames) and `--gate=bricks` (1-2) pass: a wall tile's
bake was ~18 ms alone and 34-41 in the game, two at once; now ~9 and 15-17.
What it was:

- **One thread did half of it.** Now shared over the crew: the tile's packing
  (beside the behind cells), the region hashes, the notes, the overlay bricks'
  light, the collider regions, the joins. A region bakes in three parts (faces,
  behind faces, things): one big region was most of a bake, the other threads
  waiting for it. `g_bake_threads` 6 (was 4). A bake can meet both crews'
  helpers, so `CrewViews` has room for all of them: 8 slots crashed at 6 threads.
- **Whole columns for one brick.** A tall tile's regions are cut by height
  (`band_regions`, 12 courses; `set_tile_band(0)`: not): a shot bakes ~6 of 46,
  not 3-6 of 13 roof to ground. The brick counts are by height too
  (`BRICK_LAYER`). Two old faults hid here: `region_geo_hash` widened a band to
  its column again by the behind cells, and the END bands overflowed (INT_MIN -
  13) and hashed nothing, so were used again whatever changed. The sections'
  `--sec-band` had both; it is exact now, still off, its gain not measured again.
- **The reachable air** is filled a row of cells at a time (bits): 1.9 -> 0.4 ms.
- **Mesh streams are plain arrays** while made (`Stream`), Godot's when handed
  out; the noted bricks are hashed (`BrickMap`), not a std::map.
- **One plate of air cost a tile's cells.** A roof raises the sample; the kept
  cells were a plate short, so all were made from the noise again (~20 ms, the
  slow near tile of 5h). Kept now, the plates above read from the edits.
- **Bakes start once the step's edits are in** (`_start_edits_soon`), not at the
  next follow, ~2 ms later by a building. `-- --start-at-follow`: the old way.

In the game (an Android emulator and other chats' runs going; the old library
alternated for all but the last changes):

| | before | now |
|---|---|---|
| wall, first shot | 3 frames | 1 (3 of 3 runs, PC 59-91 % busy) |
| wall, later shots that hit | 1 of 8 the next frame | 23 of 24 |
| near shot, and 16 more | 2 frames; 16 of 16 | 1; 16 of 16 |
| far shot's bake | 16-20 ms | 9-10 (the first there 14-16) |
| 30 bricks in 30 frames: tiles drawn, a bake | 7-10, 55 ms | 20-22, 18 ms |
| flying 50 m/s, mean frame | 18.3 ms | 18.4 |

The same ground: `terrain_edit_bench --built` prints a digest of every bake (the
same before and after each change that keeps the order), and `--built --check`
that a tile cut by height draws the triangles, studs, details and light it does
uncut. Compare two builds of the mesher by that digest.

**multibreak's `hand_block`** broke nothing because its spot was a cliff's edge:
the look went past the ledge. The gate stands on level ground now
(`_level_spot`) and prints FAIL for a way that broke nothing.

### Step 8 -- the final numbers

The bench and breaklag against step 0, and the targets:

| | now (docs) | target |
|---|---|---|
| worker time a brick | ~10 ms (5 rebuild + light + colliders) | <= 1-2 ms |
| hole drawn, any ground | 32-36 ms (overlay bricks: the same frame) | the shot's frame or the next |
| collider changed | 2+ frames after the bake | the frame after the hole |
| a 200-brick blast over 4 tiles | not measured | <= 10 ms of worker time, no frame over idle worst + 2 ms |
| 300 bricks a second for 10 s | not measured | the MineWorld.md 21 budget: terrain main <= 1.5 ms mean, <= 3 ms any frame; workers <= 2-3 cores |

These are guesses until step 0 and each step measure them.

Also in step 8's runs (each windowed, on a quiet, awake machine -- display
sleep and other chats' runs spoiled earlier pairs -- started under 80 C, one
run a command, on and off alternated, at least two pairs):
- **5c on vs off**: `--gate=multibreak` and `-- --no-light-only`; frames over
  25 ms and worst frame each way. Only one clean pair so far (on 1 over 25 ms,
  worst 27.5; off 5, worst 31.6), taken BEFORE the refill drop fix (main
  aecbb78b) -- retake, the off side may look better now.
- **Exact edge reads vs block serials**: `-- --edge-serials`, the same gate
  (the bench numbers are in "After 5c" above; no windowed A/B was taken).
- The mine `--gate`'s "swap parts" line: every part under ~1 ms (the refill
  was 15-57 ms before aecbb78b).

**Step 8 DONE 2026-12-02.** "Now" = main 7d33e62d (5d done: the bake crew,
behind faces by the eye's distance, instant holes deleted; DLL of 16:00).
Most runs were taken first on main 32e6959f (before 5d, DLL of 08:00) and
the ones 5d changes taken again on 7d33e62d; both are below. No game code
changed; the bench got `--bake-threads=N` (5d's crew bakes a tile on up to
4 threads, so its ms are wall time; `=1` makes them the worker's CPU time).

Conditions: editor closed, every run alone (no other Godot process at its
start; two early bench runs that overlapped other chats' probes were thrown
away and run again), each started from 52-70 C, **none held back** (peaks
71-98 C), free RAM 2.4 GB or more. "Old" = every edit-cells switch off at
once, on 32e6959f: in the bench `--region=32 --mesh-region=0
--sec-region=0 --no-live --old-light --edge-serials` (`--deep` adds
`--deep-names-tiles`); in the mine world `--collider-region=32
--mesh-region=0 --sec-region=0 --swap-nodes --no-light-only --no-edit-batch
--find-on-worker --no-warm-light --edge-serials --old-pick --batch-coupled
--deep-swap-nodes --deep-no-light-only --deep-names-tiles --deep-start-late`
(live cells and kept light have no mine-world switch: they stay on there;
instant holes were on both ways, as at step 0). Bench "now" =
`--mesh-region=16 --sec-region=16 --warm`. `--quick` (24 shots, 2 s of
300/s) unless it says 60 shots / 10 s. Pairs of numbers are two runs.

| target | step 0 | old (32e6959f) | before 5d (32e6959f) | **now (7d33e62d)** | target | verdict |
|---|---|---|---|---|---|---|
| worker time a brick (bench single, an edit: find + bakes + survey) | 21 ms, 60 shots (build_tile 14) | 22.3 / 21.5 ms | 18.7 / 17.9; 13.5 over 60 shots | **16.4 ms CPU** (one thread); 13.7 / 14.1 wall with the crew (build_tile 8.3-8.6, 1.58 tiles an edit) | <= 1-2 ms | **not met** (~8x) |
| the same in a cave (bench `--deep`) | -- | 60.2 (1.17 tiles + 1.17 sections) | 20.9 (section bake 13.5, 0.13 tiles) | (sections: no crew; as before 5d) | <= 1-2 ms | **not met** (3x better than old) |
| hole drawn, near surface (breaklag `--burst --burst-every=1`) | 34 mean / 48 worst ms | 30 / median 27 / 83; next frame 23 of 30, 2 frames 3, later 4 | 23 / 19 / 41; next frame 27, 2 frames 3 | **20 / 19 / 31; 30 of 30 by the next frame (4 in the shot's own)** | the shot's frame or the next | **met** |
| hole drawn, with streaming (`--streaming`) | 1 brick 27 (46), 3 bricks 43 (50) | 30 (79), 38 (45) | 21 (36), 35 (36) | **20 (23), 27 (35)** | | met for 1 brick; 3 bricks over 2 tiles 1-2 frames |
| hole drawn, 20 m (`--gate=bricks`) | -- | -- | 2 frames (bake 36 ms) | **the next frame** (bake 16 ms); 2 frames for the first shot there after the gate fills a room (13 regions rebaked) | the next | **met** |
| hole drawn, cave (`--gate=handover` cave shots) | -- | 2.45 frames avg, worst 4 | 1.91, worst 4 | 1.91, worst 4 (one-section shots: the next; 2-3 sections: 2-4) | the next | **not met** on average |
| collider changed | "2+ frames after the bake" | the frame of the hole | the frame of the hole | **the frame of the hole**: `prepare_collision` finishes before `SWAP_READY`, `apply()` swaps the region bodies with the meshes (land to swap 0.5 ms); main 0.24-0.32 ms a rebuilt tile (step 0 0.29) | the frame after the hole | **met** |
| blast, 4 tiles: worker | 27 ms (4 bakes 5.8 each) | 42 / 41 (bakes 9.4-9.8) | 103 / 73; 71 over the full run (bakes 17-25: all 13 regions baked and relit) | 68 CPU; 51 / 56 wall (bakes 12-13) -- **but the bench did not warm the blast's light (see the correction below): 39.5 CPU, bakes 9.2** | <= 10 ms | **not met; level with old** |
| blast: worst frame vs idle's worst | -- | -- | grenades 22.6-23.6 vs the no-edit case 23.3-24.9 | grenades 22.4-22.7 vs 22.6-23.0 | idle + 2 ms | **met** |
| 300/s: terrain main a frame | 3.9 mean, 8.7 worst (10 s) | 4.1 / 7.6, 4.0 / 7.3 | 3.67 / 6.41, 2.85 / 4.67; 2.81 / 6.72 over 10 s | **2.35 / 4.26, 2.47 / 4.57** (3.32 / 11.0 in one run) | <= 1.5 mean, <= 3 any | **not met** (1.6x) |
| 300/s: workers | 11 cores (10 s, held back) | 12.2 / 12.3 cores | 8.5 / 7.6; 7.3 over 10 s | **6.9 cores CPU**; 5.5-6.3 wall | <= 2-3 cores | **not met** (2.5-3x) |
| 300/s in a cave (`--deep`) | -- | main 2.06 / 3.61, 10.6 cores | main 1.93 / 3.02, 4.0 cores | (as before 5d) | as above | main nearly; workers not |

The blast's "bricks" differ from step 0's (224 then, ~445 now) only because
the bench counts cells a brick differently since the pattern library (20
then, 9.5 now): it is the same 4,230-4,497-cell box. A light-only tile's
relight (`relight_tile`, 1-4 ms when nothing bakes first) is not in the
bench's worker time: the game's is a little higher.

**A/B pairs** (`--gate=multibreak`, each run its own command, on and off
alternated, from 56-68 C, peaks 78-87 C):

| run | frames over 25 ms | worst frame | holes: shot / pickaxe / hand / grenades / Mega Pickaxe ms |
|---|---|---|---|
| 32e6959f on #1 | 0 | 23.5 | 52 / 49 / 47 / 56, 49 / 83 |
| `--no-light-only` #1 | 0 | 24.3 | 48 / 35 / 47 / 49, 48 / 97 |
| `--edge-serials` #1 | 0 | 24.2 | 58 / 35 / 35 / 47, 58 / 83 |
| on #2 | 0 | 24.9 (the no-edit case) | 52 / 49 / 48 / 49, 48 / 82 |
| `--no-light-only` #2 | 0 | 23.5 | 47 / 35 / 48 / 56, 49 / 83 |
| `--edge-serials` #2 | 0 | 23.8 | 48 / 35 / 47 / 57, 49 / 83 |
| 7d33e62d on | 0 | 22.8 | 35 / 27 / 47 / 56, 49 / 105 |
| `--no-light-only` | 0 | 23.0 | 35 / 27 / 26 / 48, 56 / 105 |
| `--edge-serials` | 0 | 22.8 | 35 / 35 / 34 / 49, 48 / 96 |

No difference either way. The earlier pair (on 1 over 25, off 5) does not
come back after the refill fix. The ~23 ms worst frame is the floor of
every windowed run here, edits or not: `--gate=stop`'s quarter-second
windows show it as "draw 20" with process 1.5 ms (the present wait), so
"frames over 25 ms" cannot see main-thread savings under ~2 ms. Both
switches stay as they are (on): they cost nothing in frames and the bench
showed their worker savings (5c: no bake for light-only tiles; edge reads:
sustained edge rebakes 4,678 -> 345).

**Swap parts** (mine `--gate`), worst ms, 32e6959f / 7d33e62d:
prepare_collision 0.24 / 0.19, collider left 0.00 / 0.00, bodies 0.21 /
0.19, surfaces 0.32 / 0.31, instances 0.69 / 0.94, ramps 0.66 / 0.76:
every part under 1 ms (**met**; instances the nearest). Edit phases worst
frame 22.7-23.9 ms, rapid fire 22.9-23.5.

**Step 0's missing baselines, old / now (32e6959f; 5d does not touch
standing still or flying):**
- `--gate=stop`: moving 0 / 0 frames over 33 ms, near tier worst step 2.0 /
  1.7 ms; after the stop, 32 windows: worst 23.4 / 23.5, mean 16.65 / 16.64,
  GPU 7.14 / 7.08 ms. The same: streaming new ground is not what this
  refactor changed.
- `--gate=gpu --gpu-ladder`: on foot 5.22 / 5.26 ms GPU (frame 5.68 / 5.73,
  0.78 / 0.77 M tris, 0.30k draws); 25 m up 3.37 / 3.41. Faces cut at
  region edges cost nothing measurable.

**What the numbers say.** The refactor bought latency and main-thread
safety, and some worker time: every near and 20 m hole by the next frame
(step 0: 2-3 frames' worth of ms), colliders with the hole, no frame over
the idle floor in any multibreak case, the swap under 1 ms a part, cave
edits a third of their old worker time, sustained fire 6.9 cores of CPU
(was 11-12) and 2.4 ms of main thread (was 3.9-4.1). Worker time a brick
is ~25 % lower (16.4 vs 21-22 ms of CPU) and still ~8x the target.

**Correction (2026-12-03): the blast was never worse than the old way.**
The bench's `--warm` warmed the kept light only round the single-shot area;
the blast (3 tiles off) and the sustained load (4 off) made their light
chunks in their first bakes (the blast 16, ~2.5 ms each: its light stage
10-12 ms). The mine world warms 3 tiles round the eye (`WARM_RING`), so a
grenade near the player never pays that. The bench now warms round each
load's area and prints each load's "light chunks made" (`_why`). The same
day, one bake thread, the blast area warmed, only `--mesh-region` changed
(editor closed, nothing else running, from 56-60 C, not held back):

| bench `--quick --warm --bake-threads=1`, worker CPU | regions on (16) | whole tile (0) |
|---|---|---|
| blast: a tile bake (all 13 regions dirty) | 9.15 ms (faces 1.97, light 2.16, arrays 0.52) | 7.55 (faces 0.36, light 1.98, arrays 0.34) |
| blast: total (4 tiles + find + survey) | 39.5 | 32.8 |
| single brick: a tile bake | 11.6 | 13.5 |
| 300/s: a tile bake / cores | 20.3 / 7.65 | 28.2 / 10.5 |

A fully dirty tile costs ~1.6 ms more by regions (nearly all the face pass:
each region scans its own columns over the whole band and skips the other
courses, and cuts its quads at the region's edges); everything else is a
win for regions. A whole-tile fallback was looked at and NOT built: a
whole-tile bake's bytes are not the regions' (faces not cut at region
edges), so it could not fill the kept regions, and it would save ~1.6 ms of
a 9 ms bake only on a tile's first or biggest edits.

**Still open (in order of what the numbers say pays):**
1. **(Corrected above: not a regression.)** A fully dirty tile's face pass
   by regions is ~1.6 ms over the whole tile's: the only per-region cost
   left worth a look, and small.
2. **Light, the biggest stage under fire** (5.8 ms a bake at 300/s before
   5d, relit 7.5 of 13 regions a tile). Of 26,504 region relights in the
   10 s run, 10,389 were "behind walks" and 3,282 the light's log: the
   behind walks first. **Behind walks: DONE 2026-12-03** (below).
3. **Regions baked a brick**: 4.5-6.5 of 13 a named tile (cells, behind
   cells and pieces reasons about equal) where a brick touches 2-4.
4. **Behind cells kept** (step 7's design): **measured 2026-12-03 and NOT
   built -- it would save next to nothing**; the shared brick memo it
   pointed to was built 2026-12-04 and was slower, not merged (below,
   "Behind cells: what they cost"). The behind cells stay as they are.
5. **Cave holes** (1.91 frames): sections have no crew; a shot naming 2-3
   sections waits for the slowest (and rightly for a loosed piece's
   handover). **DONE 2026-12-04: the crew for sections, 1.27-1.36 frames**
   (below, "Sections on the bake crew").
6. **Main thread under fire**: colliders ~0.44 ms a rebuilt tile x 5.8
   tiles a frame is most of the 2.4 ms; the 1.5 ms budget needs fewer
   rebuilt tiles a frame (coalescing) or cheaper bodies.
7. 5d's own open item (a tile entered fast gets its behind faces a frame
   or two late) stays as 5d wrote it.
8. The windowed gates' ~23 ms present floor hides main-thread differences
   under ~2 ms (above): a per-edit-frame process clock in multibreak would
   settle A/Bs like 5c's.

**After step 8: behind walks checked by their cells (2026-12-03, ON;
`-- --walk-box` / bench `--walk-box` = the old way).** A kept region's
light was redone whenever any behind cell changed in the BOX round all its
behind vertices' walks (`walk_box` / `walk_hash`, `behind_box_hash`): the
box spans the region and past it, so an edit in a neighbouring region
relit it. A walk steps along its vertex's normal while the cell is a
behind cell inside the sample, and decides nothing else; with the region's
geometry the same (its hash), the same answers at the cells it stepped
through mean the same end points, and the light read there is the light
log's check (`lit_reads`). So each region now keeps the cells its walks
stepped through and what each read (`RegionOut::walk_cells`, packed x, z,
plate and the answer, sorted, each once; `LightSegs::wcells`, filled by
both light paths, one thread and side by side) and is relit only when one
reads differently (`walk_changed`, `walk_keep`; in build_tile, the
sections' bake and relight_tile). `BrickTerrain.set_walk_cells(false)` is
the box hash, A/B.
- Exact: bench `--check --quick --mesh-region=16 --sec-region=16 --warm`
  PASS (941 rebuilds from kept regions == fresh, every key; 71 light-only
  tiles == fresh), `--deep --check` PASS (598 section bakes == uncached, 3
  light-only sections == fresh).
- Bench `--quick --warm --bake-threads=1`, two pairs alternated, each from
  56-60 C, none held back (worker CPU; on / box):

| | on #1 | box #1 | on #2 | box #2 |
|---|---|---|---|---|
| 300/s: regions relit for behind walks | 83 | 2,173 | 83 | 2,173 |
| 300/s: light stage a bake | 4.79 ms | 5.94 | 4.56 | 5.70 |
| 300/s: a tile bake | 20.20 | 21.08 | 19.20 | 20.19 |
| 300/s: workers | 7.62 cores | 7.93 | 7.24 | 7.59 |
| single brick: walk relights / worker an edit | 0 / 18.5 ms | 16 / 19.0 | 0 / 18.9 | 16 / 19.1 |
| blast: worker | 47.0 ms | 52.3 | 47.3 | 42.3 |

  The light stage under fire is ~20 % cheaper, a whole bake ~5 % (the rest
  of the bake is faces, behind and the regions). Single shots and the
  blast: noise-sized. (On #1 overlapped another chat's probe, on #2 a game
  process: both still faster.)
- Memory: kept section regions 28.0 -> 31.4 MB (27 sections); tiles' kept
  regions about the same share (8 bytes a walked cell).
- Gates on it (windowed, alone, from 58-67 C, none held back):
  `--gate=handover` PASS (cave shots 1.73 frames, worst 3; were 1.91 /
  4), `--gate=multibreak` every case ok, 0 frames over 25 ms, worst 23.9,
  `--gate=breaklag --burst --burst-every=1` 30 of 30 by the next frame
  (mean 21, worst 33; 3 regions relit for walks in the burst, were 13),
  `--gate=bricks` PASS (near and 20 m holes the next frame).

**Behind cells: what they cost, and why step 7's "kept" design is not
built (2026-12-03).** Counted inside `exposed_brick_rows` (a throwaway
build, one bake thread, bench `--quick --warm`; another chat's runs
overlapped, so the ms are rough, the counts exact):

| a tile bake | single brick | 300/s crater |
|---|---|---|
| `behind_cells` | 1.29 ms | 3.86 ms |
| cells scanned | 28.9 k | 112 k |
| cells exposed (a brick looked up, `view.rect`) | 1.65 k | 2.8 k |
| ms in those lookups | 0.54 | 2.41 (one bake 48 ms) |
| cells their bricks mark | 7.9 k | 21.6 k |
| sample height | 153 plates | 146 plates |

The design assumed the scan covers the whole band (~98 plates) and that
redoing only round the edit (B'' = the change grown 2 x 17 studs and 2 x 10
plates) would halve it. But each column already scans only its own face
band (`ColBands::face_range`: a few plates on flat ground, the pit's depth
beside a pit), and B'' spans the whole 36-stud sample across and +-20
plates round the edit -- which holds every exposed cell of a surface tile
or a crater. The kept version would scan and look up the same cells, plus
a diff of vox and open air every bake. What the numbers point at instead:
- **The brick lookups are 40-60 % of it** (0.3-0.9 microseconds each:
  `placed_at`, `built`, the pattern's `rect` with its group reads), and the
  face passes look the same bricks up again through their own memo
  (`brick_rect`, `t_rect_memo`). Filling that memo from the exposed pass
  (with the edge reads it notes, `rect_reads`, or a region would miss
  them) would pay each lookup once a bake: up to ~0.5 ms single, ~2 ms in a
  crater, exact by construction (the same function, memoised).
  **Tried 2026-12-04 and dropped: it is slower.** `memo_rect` (brick_rect's
  memo and edge-read keeping as one function) called from
  `exposed_brick_rows` too, the caller with the bake's memo, each crew
  helper with its own (`set_rect_share`). Exact (bench `--check` with the
  crew and one thread: 941 rebuilds and 71 light-only tiles == fresh;
  terrain_hash_probe against main's DLL, `--region=16`, crew and one
  thread: 0 of 2,589 keys differ). Bench `--quick --warm
  --bake-threads=1`, two pairs alternated (one off run held back 6 s, one
  on run beside another chat's gate; the same way round in every load):
  behind_cells on 1.21 / 0.92 / 3.06, 1.21 / 0.89 / 2.82 ms against off
  0.98 / 0.67 / 2.36, 0.99 / 0.72 / 2.31 (single / blast / 300/s); faces
  no faster (1.48-1.50 vs 1.53-1.56 single, 2.09-2.48 vs 2.17-2.24 at
  300/s). A memoised lookup builds an edge-read map a call and keeps its
  reads, which costs more than the plain lookup; the face passes' lookups
  are mostly of cells the behind pass never asked; and the profile's 0.3-0.9
  microseconds a lookup was inflated by its own two clock reads a call.
  The code is not merged (the patch is gone with the worktree).
- **A tail in the lookups**: one crater bake spent 48 ms in them (likely a
  pattern square's first build in `PatternView`); worth a look before the
  memo.

**Sections on the bake crew (2026-12-04, ON; `-- --no-sec-crew` / bench
`--no-sec-crew` = one after another).** `build_section_impl` now does what
5d made `build_tile_impl` do: the behind cells by rows on the crew
(`exposed_brick_cells_crew`), every region hashed first and the changed
ones baked side by side (`g_bake_crew->run`, each helper with its crew
view, memo and edge reads; each region its own notes map and times), the
section's colliders (`add_section_boxes_kept`) beside them as item 0, then
joined in region order as before. The section bake now keeps a
`RectReads` with its memo, as the tile bake does (a region taking a brick
from the memo notes its reads past the sample). Its light already ran on
the crew (sky_light_pass's split). `BrickTerrain.set_section_crew(false)`:
one after another.
- Exact: bench `--deep --check --quick --mesh-region=16 --sec-region=16
  --warm` PASS (598 section bakes == uncached, 3 light-only == fresh, kept
  section colliders == fresh); terrain_hash_probe `--region=16` (tiles and
  their sections): one thread against the crew 0 of 2,589 keys differ, and
  against main's DLL before this 0 of 2,589; mine_world, terrain_collapse,
  terrain_audit probes PASS with `--mesh-region=16 --sec-region=16`;
  `--gate=deep` (standing in the cave and across a tile floor),
  `--gate=cave` (standing, picks 0 differ).
- Bench `--deep --quick --warm` (wall time, crew of 4; one clean pair, from
  56-57 C, not held back; crew on / off):

| | on | off |
|---|---|---|
| single brick: a section bake | 9.92 ms | 11.90 |
| single: the regions stage (wall) | 3.38 | 5.65 |
| single: behind cells | 1.36 | 1.73 |
| blast: the section bake | 7.25 | 10.62 |
| 300/s: a section bake / workers | 9.56 / 3.08 cores | 11.65 / 3.61 |

  The regions do not split cleanly: their summed face time doubles on the
  crew (3.49 vs 1.84 ms: each helper's view starts cold), so the wall gain
  is ~40 % of the regions stage, ~2 ms a bake.
- **Cave holes** (`--gate=handover`'s cave shots, 11 wall shots, two pairs
  alternated, each from 54-62 C, none held back; the first pair both beside
  another chat's headless probe, on #2 too, off #2 alone): on 1.36 / 1.27
  frames after the shot (worst 3 / 3), off 1.91 / 1.55 (worst 4 / 3). One-
  and most two-section shots are drawn the next frame; a 3-frame one names
  2 sections and waits for both (and, as before, a loosed piece's
  handover). Section bakes 9.0-9.2 ms mean on, 10.6-10.8 off.
- Left for caves: the helpers' cold views (warming a helper's view from the
  caller's, or keeping helper views per section between bakes) would make
  the crew's regions cheaper; the light (2.3 ms) and arrays (1.4-1.9 ms)
  stages are now the biggest single parts of a section bake.

## Rules to keep (CLAUDE.md)

Own worktree; godot-cpp junction removed FIRST before `git worktree remove`;
`override.cfg` from `tools/test_window.cfg` in the worktree (never main);
launch from Bash; one windowed pass at a time, heat summary after each
(`python tools/heat_sum.py`); timing only with the editor closed (check
first, skip and come back if open); no renderer read-backs during play (keep
the arrays on the CPU side -- this plan keeps more of them, which is the
point); no waiting on workers (check `is_task_completed`); merge small and
often; stage only your own files.

## Ideas kept, not in this plan

- **Brick-tall cells with a 1-3 plate fill** (slabs): a third of the cells.
  Not where the cost is once edits are incremental (MineWorld.md 23).
- **A course grid per object** (the user, 2026-11-28: "a building up one or
  two tiles"). Bricks in generated ground stay on the world's course grid
  (TerrainRegions 11). A building or a placed structure could be its own
  object with its own course origin, 0, 1 or 2 plates up from the world's,
  like the city's chunks and Teardown's per-object volumes: it is meshed,
  lit and collided as its own thing and joins the ground by its bottom
  studs or sockets (the stud model, TerrainRegions 11). Three WORLD grids
  would make every reader (mesher, light, collision, water, collapse) merge
  three grids per cell and settle which one owns a space; a grid per object
  costs only where it is used. Build mode / city area's design, not terrain
  generation's.
- **A brick id per cell, stored** (TerrainRegions 9).

**After 5c: exact edge reads (2026-12-01, branch claude/elated-thompson-358f24).**
An odd edge region no longer hashes block serials over its whole square:
BondView notes the cells it reads past the sample while each region bakes
(`t_edge_reads`, also replayed from the rect memo and covering whole pattern
bricks, which PatternView caches), and the region is used again only while
no edit since its bake (`CellLog`) meets them. `BrickTerrain.set_edge_serials
(true)` / bench `--edge-serials`: the old way. Bench `--check
--mesh-region=16` (same seed, `--edge-serials` the A): edge rebakes single
116 -> 3, blast 12 -> 0, sustained 4,678 -> 345; sustained build_tile mean
25.7 -> 19.9 ms (worst 321 -> 61); light-only tiles baked first 318 -> 143;
0 differ either way. (The single load's regions in all, ~10,100 both ways,
are mostly the --check ring's own bakes.)
In multibreak no relight had to bake first (0 of 11).
5c A/B, multibreak, quiet machine, one run each: on 1 frame over 25 ms (worst
27.5), off 5 over 25 (worst 31.6); hole times alike. Left: a second on/off
pair, the gates (handover, collapse, bricks, --gate), merge main (3e3e7262
changed terrain_tile.gd apply()), merge, main DLL rebuild.
**Merged 2026-12-01** (after main 52440f05 and later). `-- --edge-serials` in
the mine world is the A/B. Gates on the merged code, each also run with
`-- --edge-serials --no-light-only` (both of these off) to tell whose a
failure is:
- `--gate=collapse` PASS. `--gate` checks ok (flicker 0 of 300, save ok).
- `--gate=handover`: "a brick across a tile edge leaves in one frame" FAILS
  the same with both off (no tile ever swaps: main's 6429240b makes `_mine`
  break a detail piece first; told the detail-layer chat). Falling piece and
  falling sand pass (sand drew one block twice once in 4 runs).
- `--gate=bricks`: "a shot brick's hole is drawn by the next frame" FAILS (2
  frames) the same with both off: 5d's new check, its open 20 m far-bake case.
- `--gate` edit phases: worst swap step 22-24 ms with both off too (1.1 ms on
  11-30): from main, likely the detail layer's ramp bodies built at the end of
  `TerrainTile.apply()` (told the detail-layer chat).
- 5c A/B: the second pair was not usable (the machine stalled: 7 heat samples
  in 2 min, even the no-edit case 22 frames over 25 ms); one clean pair only.
