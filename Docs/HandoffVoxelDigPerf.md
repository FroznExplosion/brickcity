# Handoff: performance ideas from voxel-dig

Written 2026-12-07 for the next chat. The user asked for "the performance
enhancements from voxel-dig" to be added to this game. This is the plan: what each
one is, why it may pay, where the code is, how to measure it, and what "done" means.
Nothing here is built yet. The bricks stay as they are (the user ruled out cube cells,
2026-12-06).

## 0. Read first

- **CLAUDE.md**: your own worktree; junction plus main's `.sconsign` (memory
  sconsign-copy-trap); `cp tools/test_window.cfg override.cfg`; windowed runs from
  Bash under a timeout; `python tools/heat_sum.py` after each one; **timing only with
  the editor closed and no other Godot running**; no renderer read-backs and no
  waiting on workers during play.
- **voxel-dig** (`C:\Users\lbaun\Documents\voxel-dig`, a separate project; read it,
  don't edit it): `Docs/BrickcityLessons.md` section 4 lists the ideas meant for
  this game. `Docs/PerfAndVisuals.md` (R15, R20, S2), `Docs/SystemDesign.md`
  (lines ~200-270: shadow map, column skip, 2.5D generation), `Docs/QuickVerdict.md`.
  voxel-dig ray-marches micro-voxels on the GPU. Its renderer does not carry over
  here; the algorithms below do.
- **This game's numbers**: Docs/WhereWorkRuns.md (where work runs, worst ticks),
  Docs/HandoffPerf.md, Docs/GpuOffload.md, Docs/TerrainRegions.md 15.9-15.12 (the
  terrain bake and the sky-light pass, latest).

## 1. The plan, ranked

Each item: what, why, area (CLAUDE.md "Areas"; a large change in another area is
that area's job, so for those, prototype and measure, then hand over), first step,
how to measure, done when.

### 1. Sky light: work each point's corners out once (Terrain)

**DONE 2026-12-07** (TerrainRegions 15.13): same bytes, about 0.8 ms a
tile (4 %), the pass share 48-49 % -> 47-48 %. Next: item 3, then 2.

- **What**: `sky_light_pass` (brick_terrain.cpp) walks every vertex, stud and
  overlay-brick corner twice. The bounds pass finds the fill's box; the light loops
  then do the same `corners()` / `OPQ` / `SKY` again. Keep, per point, its cell
  (ix, iy, iz), weights and two 8-bit masks (opaque, sky) from the first walk. The
  light loops then only read the dark corners' levels.
- **Why**: on one tile of the 12 in mine_world_probe, the bounds pass is ~3.5 ms
  and the light loops ~1.7 ms of an ~8.5 ms pass (TerrainRegions 15.12). Expect
  1-2 ms a tile.
- **Careful**: `corners()` also feeds the region bake's walk boxes (`walk`,
  `wcell`, `seg_note`), and `behind_at` steps through bricks. Keep those
  side effects exactly as they are. The kept-light path (`kept`, `KeptLight`)
  and the split region path (`split`) must give the same bytes.
- **Measure**: mine_world_probe `-- --fitted` (the line "the pass costs under 50%"
  and "sky light seams ... 0 differ"); `terrain_stream_bench_probe -- --fitted --sky`
  (a lit tile 22 ms, unlit 14, 2026-12-06), three alternating rounds against main.
- **Done when**: same CUSTOM0 bytes as before on every probe tile (add a temporary
  byte compare, as 15.12 did for the floors), pass share down, all terrain probes
  pass (terrain_bricks, terrain_audit, jut, edge_slopes, terrain_collapse,
  mine_world, terrain_nav, fluid, all `-- --fitted`).

### 2. Sky light: 64 cells at a time (Terrain)

- **What**: the SkyGrid's opacity is a byte a cell (`state`), filled lazily, and the
  fill is a bucket BFS a cell at a time. Make opacity a bit a cell, 64 along x in
  one `uint64_t`, filled a column row at a time from the sample's voxels. The
  sky-floor test and the fill's "open and below floor" test then become bit ops.
  A row-wise fill (spread a level to the whole run of open bits, then up/down/z)
  replaces most per-cell pushes. voxel-dig calls it "bit-parallel flood fill"
  (BrickcityLessons 4.5).
- **Why**: the fill plus floors are ~2.8 ms of the pass, and the lazy first-touch
  opacity reads are spread through the bounds pass. Unknown gain: prototype first.
- **First step**: a probe that builds one SkyGrid both ways over the same box and
  compares every level (light levels must match exactly, or tile seams break).
- **Done when**: levels identical, and the pass faster on the bench. Else drop it,
  and say so in TerrainRegions.

### 3. Dynamic resolution (shared: menu settings)

**BUILT 2026-12-09** (scripts/render/dynamic_resolution.gd, menu Video ->
"Dynamic Resolution": a frame rate to hold, 0 off, the default; F4 shows
`scale`). By the GPU's own time, read every 15th frame (WhereWorkRuns 3.1
c2): 3 of the last 4 samples over 95 % of the budget drop a step (0.05, to
0.55 at least); 8 samples with room for the next step's pixels (under 80 %)
raise one; a raise that fails doubles the wait. `--gate=stop -- --stop-dynres=N`,
`dynamic_res_probe` (10 checks headless, 13 windowed).
Measured on the walk (`--gate=stop --walk --stop-user-settings`, frames over
25 ms of 900, A-B-B-A):
- **by frame time** (the first version): off 12, on 35, on 20, off 7 -- it
  dropped to the floor (19 steps) with the GPU at 10 ms of 16.6: a frame's
  length cannot tell the GPU from the renderer's CPU side, and each step
  reallocates the buffers. Thrown out.
- **by GPU time, measuring switched on each sample**: off 12, on 37, on 35,
  off 11, no drops: asking `viewport_set_measure_render_time` again each
  time stalls. Switched on once now.
- **as built**: off 11, on 9, on 12, off 6, no drops, GPU median 10.3-10.6
  both ways: nothing when cool. Held at 120 fps (to force it): 8 drops in 15
  s, 1.50 -> 1.10.
- **What it can win is small here**: 1.50 -> 0.55 took the GPU only 10.5 ->
  9.3 ms in the 1280x720 test window (the ground's cost is mostly not
  pixels). At the user's full screen it is more pixels; not measured hot yet
  (needs a run on a hot chip, same start temperature, the setting on vs off).

- **What**: move `get_viewport().scaling_3d_scale` between about 0.6 and the
  player's Render Scale (`menu/core/MenuSettings.gd`, `render_scale`, default 0.75, 1.4 since 2026-12-23)
  from the GPU frame time, with hysteresis (e.g. drop a step after 30 frames over
  budget, raise one after 120 under). A setting "Dynamic resolution" (on/off, target
  fps).
- **Why**: the Legion Go runs at 90-99 °C under tests and clocks down, so frames drop
  just when it is hot. A lower scale holds the frame time instead
  (BrickcityLessons 4.1).
- **Careful**: never save settings from a pass (`MenuSettings.set_value(id, v,
  false)`); test windows run on defaults. GPU time has no read-back during play:
  use `RenderingServer.viewport_get_measured_render_time_gpu` (a measured value, not
  a renderer read-back of resources) or the frame time FrameClock already keeps.
  Check which is allowed by WhereWorkRuns before using it.
- **Measure**: a warm street walk or mine world walk (`--gate=stop` play-test
  system, memory play-test-system), frames over 25 ms with and without, same start
  temperature (memory ab-runs-equal-temperature).
- **Done when**: fewer slow frames when hot, no visible pumping when cool.

### 4. Connectivity on bitmasks (City and buildings: prototype, then hand over)

- **What**: islands and fracture find connected bricks a brick at a time
  (brick_world.cpp `split_island` and the island checks; strength_tree.cpp). On a
  grid, 64 cells a word: flood a row with bit ops, then spread to the rows next to
  it. voxel-dig BrickcityLessons 4.5.
- **Why**: worst `islands.tick` 8-12 ms; fracture `spawn` / `promote_finish` up to
  42 ms (WhereWorkRuns.md 2, 3.2). How much of that is the search itself is not
  known: measure first.
- **First step**: time just the connectivity part of a big collapse
  (`--gate=collapse`, or a city tower pass), then prototype the bitmask version on
  one tower in a probe and compare the groups found (must be the same).
- **Done when**: a measured number for the search share; if large, the prototype
  and numbers handed to the City and buildings area.

### 5. Column max-height skip for snow rays (Disasters: prototype, then hand over)

- **What**: snow lying on the ground fires 1,024 physics rays from GDScript per
  square (WhereWorkRuns.md table: "2.4 ms a tick mean while it fills"; the code is in
  scripts/disasters/). Most rays only need the top of the ground. For terrain,
  `BrickTerrain.surface_plate` answers without a ray; for buildings, a per-column
  max-height table (voxel-dig SystemDesign "per-column max-height skip") does.
- **First step**: count how many of a square's rays hit terrain only, not a building.
- **Done when**: the tick cost while snow fills is measured lower, and the snow
  pictures are the same.

### 6. GPU sun light instead of CPU sky light (Terrain + lighting: research spike)

- **What**: voxel-dig's Low preset lights with a cached light-space sun shadow map,
  time-sliced and refreshed only where edits land (PerfAndVisuals R15). Here the sun
  shadow is already Godot's directional shadow. The CPU sky light (MineWorld.md 18)
  is what darkens caves and overhangs. A GPU replacement would be a coarse
  occupancy texture plus a shader test: no per-vertex light in the bake.
- **Why**: the lit bake is ~22 ms against 14 unlit: sky light is about a third of
  a new tile. It is also what makes every edit relight cells.
- **Risks**: caves must stay dark, the light must match across tiles, the far
  tiers, water and the overlay bricks read CUSTOM0 today. A large change: write a
  spike doc with a probe picture before building anything.
- **Done when**: a written yes/no with pictures and numbers. Not the build.

### 7. Visual items from the same list (not performance; do only if asked)

voxel-dig BrickcityLessons 4.2, 4.3, 4.4, 4.7: motion vectors of shader-animated
things under FSR 2.2; height fog and aerial perspective (the mine world has
`_cave_fog` already, LightRig has none for the far city); exposed-only colour
averaging for far tiers; dithered tier transitions where tiers still pop.

## 2. Suggested order

1 (small, self-contained, Terrain) -> 3 (user-visible win when hot) -> 2 (if 1 left
the pass worth more) -> 4 and 5 (measure, prototype, hand over) -> 6 (spike).
Land each one alone: merge, push, and rebuild main's DLL after a C++ merge with the
editor closed (memory rebuild-main-dll-after-cpp-merge).

## 3. How the last chat measured (copy this)

- `terrain_stream_bench_probe -- --fitted [--sky] [--sections] [--stages]`:
  98 new tiles, mean / worst ms; `--stages` prints build_tile's stage_ms for the
  five worst tiles.
- mine_world_probe `-- --fitted`: the sky-light share (under 50 %) and the seams.
- Three alternating rounds (A, B, A, B ...), the editor closed, no other Godot
  (`Get-CimInstance Win32_Process -Filter "name like 'Godot%'"`), and the heat log's
  `cpu_perf` column (it fell to 33 % once with the chip at 50 °C: a power state, not
  heat; those runs don't count).
- Probes take the game's ground only with `-- --fitted`: without it the fit is
  off and the bond and jagged settings do nothing.
- A temporary profiler that worked: thread_local ms and counts with a scope timer,
  reset at the top of `build_tile_impl` / `sky_light_pass`, written into the
  result dictionary, then removed. **Don't call `getenv` in a hot loop**: on
  Windows it cost ~2 µs a call and swamped the measurement.

## 4. State when written

main c5d144aa (2026-12-07): the running bond and the jagged surface are on by
default, cliffs reach all land (each biome's Cliffs slider, Biomes tab), and the
sky light's floors are cheaper (TerrainRegions 15.9-15.12). Every terrain probe
passes with `-- --fitted`: terrain_bricks, terrain_audit, jut, edge_slopes,
terrain_collapse, mine_world, terrain_nav, fluid.

## 5. Things to know

- **Quiet baseline taken 2026-12-07** (TerrainRegions 15.13): lit, with the
  cliffs, 20.2-20.6 ms a tile mean, worst 41-43. The note below is history.
- **No quiet baseline yet.** The terrain's build cost under the new cliff
  generator was never benched on a quiet machine (other chats' Godot runs were
  going: 19-23 ms a tile, not trustworthy). Before item 1, take
  `terrain_stream_bench_probe -- --fitted --sections` (and `--sky`), three rounds,
  editor closed, no other Godot. Last quiet numbers, before the cliffs
  (2026-12-06): running + jagged 14.0-14.2 / 23.6-27.5 ms a tile, mean / worst.
- **The sky-light line has little margin.** mine_world_probe's "the pass costs
  under 50% of a tile's bake" reads 46-47 % (was 51-53 % before 15.12). Terrain
  changes that add faces push it back up; item 1 is the fix. The permission check
  refused raising the line to 60 %: the user decides that, not a chat.
- **The user's default mine world starts fresh** after these changes: the start
  world is default.json under the current defaults, and saves are filed by a hash
  of the generator settings (`MineWorld.save_path`). Any change to a generator
  default does this again: say so in chat before merging one.
- **Probes need `-- --fitted`** to use the game's ground. Without it the fit is
  off, and the bond and jagged settings do nothing (a whole round of "passes"
  was meaningless once, 2026-12-06).
- **Brackets on jagged cliffs**: edge_slopes finds 11 now. They were down to 0-1
  while overhangs covered every cliff; if they drop again, see TerrainRegions 15.10.
- **Pictures of cliffs**: `--gate=cliff` (tools/shots/cliff_gate.gd) finds the
  cliff the jagged surface changes most near the spawn and shoots it near and far;
  `--cliff-at=x,z,dx,dz` repeats a spot. Windowed: copy override.cfg first.
- **Power states fake slowdowns**: once every run became 5x slower with the chip at
  50 °C; the heat log's `cpu_perf` fell 115 -> 33 %. Check that column before
  believing a slow run.
- **The bricks stay LEGO-sized.** The user ruled out cube cells (2026-12-06): the
  estimate was 10-20 % off sampling and memory at most, for the cost of every
  build, part and printable brick.
- **Owned elsewhere**: items 4 (City and buildings) and 5 (Disasters) are
  measure-and-prototype here, then handed to their area's chat (CLAUDE.md Areas).

## 6. Handoff 2026-12-07 (second chat): done, asked for, left

### Done in that chat (main 3f57c7a3, DLL rebuilt)

- **Item 1** (TerrainRegions 15.13): same bytes, ~0.8 ms a tile.
- **Quiet baseline** (15.13): lit, with cliffs, 20.2-20.6 ms a tile, worst 41-43.
- **Overlay cut to a handful** (BrickOverlay.md 6): up to 10 real bricks
  within 5 m (were 6000 within 12 m), ranked by distance + 3 m a radian off
  the view's middle (`BrickTerrain.set_overlay_aim`, `TerrainBricks.aim_m`).
  The user: "much better with less real bricks".
- **Smooth far ground measured** (15.14): +20 % triangles in the mine world,
  same GPU; left blocky. `-- --far-smooth=8` stays for the A/B.
- The user's world_view.cfg fixed: Distant ground Medium (was Off: that is
  what fogged LOD 1+ away), cave tiles 4 (was 8). Ground detail is still
  Off (their choice, told).

### 2026-12-08 (third chat): asks 1-4 and the grooves DONE (branch view-perf)

- **1** view only to 12 m: BrickOverlay.md 7.
- **2-4** stud shadows (terrain.gdshader): the stud's own octagon (its foot
  and tapered top, PieceMeshes.stud) swept away from the sun; they take the
  SUN's light only (l_sun), so none in caves, roofed rooms, a tree's or
  cliff's shade, or at night -- lamps, lava and the flashlight light studs
  as they are, the sky's ambient casts none (the user, 2026-12-08); not
  worked out past 10 m (fade 8-10). `sun_dir` is the way the light SHINES
  (every scene set it so; the shader read it as surface -> light, so the old
  shadow fell TOWARD the sun -- why it "never followed" it). Scenes without
  sky light darken the colour as before, while the sun is up.
  `--gate=studshadow` (tools/shots/stud_shadow_gate.gd): studs in view by
  distance (walk view 52,865, 634 within 10 m; horizon 82,031, 511), pixels
  working a shadow out, before -> now: walk 8.6 -> 6.8 %, horizon 5.3 ->
  3.6 %, dark room 16.8 -> 0 %. Pictures studshadow_close_<time>.png. GPU
  cost not measured yet (needs a quiet machine, flat out).
- **Grooves**: fixed, BrickOverlay.md 6.

### Asked for by the user (2026-12-07; done 2026-12-08, above)

1. **Real bricks by view only, out to 12 m again.** Range back to 12 m,
   keep a small max (~10). Pick only what the eye is looking at (the
   middle of the view, by angle, not nearest-to-feet). If the looked-at
   ground is past 12 m, lay NO real bricks -- do not fall back to near
   bricks at the view's edge -- until the eye looks at near ground again.
   Where: `overlay_pick` / `overlay_pick_fast` (brick_terrain.cpp, the
   AIMED block before nth_element) and terrain_bricks.gd. Likely: rank by
   angle only within a narrow cone (a few degrees round the middle), drop
   candidates outside it. Keep `--gate=bricks` passing (its views look at
   near ground; "bricks laid >= min(max, 5)").
2. **Stud shadows: how many are drawn, and a distance cut.** They look
   drawn everywhere but can't be told past ~10 m: count them (the terrain
   shader's `stud_shadows`, terrain.gdshader; studs as instances in
   TerrainTile), then fade/skip past ~10 m. The GPU ladder row "terrain
   shader stud_shadows off" was +0.19 / -0.01 ms (noise) -- measure on a
   quiet machine, flat out.
3. **Stud shadows are round; studs are hexagons** (octagonal-looking in
   pictures). Make the shadow the stud's shape.
4. **Stud shadows never update.** They don't follow light sources (lamps,
   lava, torch) or the sun turning. The user's idea: for the sun, don't use a
   real shadow -- slide a shadow image by the sun's direction (cheap: a
   uniform `sun_dir` the shader already gets). For point lights, maybe the
   nearest one or two the same way.

### Issue found, not fixed

- **White grooves on real bricks in dark rooms** (BrickOverlay.md 6):
  `--gate=bricks` room_wall picture, every real brick's top/left groove is
  a bright line; was on every brick with 6000 too. Box shader's bevel lit
  in the dark, not sky light (that check passes).

### Still left from the plan (section 1)

Item 3 dynamic resolution next, then item 2 (bits, 64 cells; the bounds
pass's cost is the first-touch opacity and floor reads, 15.13), then 4 and
5 (measure, prototype, hand over), then 6 (spike doc only). The sky-light
test line still reads 47-48 % of 50 %.

Starting prompt: "Read Docs/HandoffVoxelDigPerf.md (section 6 first) and
CLAUDE.md, then do section 6's asks 1-4, then item 3."
