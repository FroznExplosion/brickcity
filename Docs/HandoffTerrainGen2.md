# Handoff: terrain generation 2 and cave visibility (2026-12-10)

For a new chat taking over the mine world's generator rewrite and the
cave/surface loading work. Read this, then the three docs below. Everything
built so far is merged and pushed (main d62a881e); nothing is half done.

## 1. Read first

- `Docs/TerrainGen2.md` -- the plan (stages 1-8, section 0 rules) and what
  was built (sections 9 State, 10-12 as built, with numbers and open items).
- `Docs/TerrainGenResearch.md` -- how ReTerraForged, Minecraft 1.18+,
  Tectonic/Terralith/Terra/OTG and Hytale generate land, caves, biomes,
  rivers and structures, and why we stay 2D columns + bands (no 3D density).
- `Docs/TerrainVisibility.md` -- loading/drawing only what can be seen:
  section 4 is the step order, sections 5-6 the two State sections.

## 2. What the user asked for (their words, short)

- Take the features of ReTerraForged, Hytale and other systems. Old
  generation and old worlds can be deleted (FIELD_VERSION 3 already refuses
  old saves).
- **Rivers** like ReTerraForged's that join real bodies of water, but flowing
  downhill with **waterfalls** in places (RTF keeps all water at sea level;
  ours should step down). Stage 5.
- Caves were "large rounded rooms connected by caves, not very random"
  (fixed in stage 2).
- **Floating islands as a setting of each biome**, so any biome can have them
  above it, with settings for size variation, amount, density. Stage 4. (The
  user liked that turning cliffs up gave floating islands.)
- Biomes underground, Hytale-like structure and biome placement (stage 3
  done; structures are stage 7).
- Caves that load faster / only what is visible (TerrainVisibility).

## 3. Done (all on main)

| What | Merge | Doc |
|---|---|---|
| Research | 4da6b727 | TerrainGenResearch.md |
| Stage 1: continents (jittered cells, warp, coast roughness), control points, climate, 9 landforms with their own tab | 810a98e0 | TerrainGen2.md 10 |
| Stage 2: random caves (spaghetti, noodles, cheese with pillars, entrances, jagged ravines), gradient noise | 810a98e0 | TerrainGen2.md 11 |
| Stage 3: 8 cave biomes, no one-brick slivers, menu tab, presets | 985c48df | TerrainGen2.md 12 |
| Stage 3 fixes: flooded caves hold water (water table + rock barrier), climate points re-balanced, gate pictures roofed rooms | 2b6c2d77 | TerrainGen2.md 12 |
| Visibility steps 1-2: 5 m surface skin (half the surface bake), entrance prefetch, deep-box survey | 5182c57c, 0f7c0468 | TerrainVisibility.md 5 |
| Visibility step 3 (B1): skin / underground parts, underground never shadows. No gain on the walk, kept on (B2 needs it) | d62a881e | TerrainVisibility.md 6 |

## 4. What is left, in a suggested order

Generator (`terrain_biomes.*`, `scripts/terrain/worldgen_*`,
`content/base/worldgen/`):

1. **Stage 4 -- floating islands per biome** (TerrainGen2.md 4). Small-medium.
   The user asked for it twice.
2. **Stage 5 -- rivers** (TerrainGen2.md 5): river networks from inland to
   coast or lakes, stepped water levels, waterfalls as MineWater falling
   water, lakes as network nodes; replaces the dry valleys kept in stage 1.
   The biggest stage and the one the user cares most about. Water code is
   another area's (`scripts/water/`, Docs/MineWater*.md): read those first.
3. Stage 3 leftovers: cave light, fog, sound and creature tags per cave
   biome (TerrainGen2.md 12, "Not changed").
4. Stage 6 erosion (region filter), stage 7 structure sets / props / zones /
   worm caves, stage 8 menu and presets.

Visibility (`brick_terrain.*`, `scripts/terrain/`):

5. Step 4 A2 (load underground by air-connectivity search), step 5 B2
   (per-frame visibility search -- the step that would actually hide the
   underground parts B1 split off), step 6 B3 (occlusion culling, measure
   first), step 7 A3 (sealed pockets as rock, goes with the generator).
   Section 5 found A2 would not save loading but its face bits can drive B2.

Known, not ours: the edit bench `-- --check --quick` fails "kept light
equals a fresh fill" (394 and 222 cells) on main's own copy too.

## 5. Worktrees and sessions

- `C:\Users\lbaun\Documents\bc-tgen`, branch `terrain-gen2`, up to date with
  main. Use it for generator work (merge main first).
- `C:\Users\lbaun\bc-tvis`, branch `terrain-vis`, fully merged. Use it for
  visibility work or remove it.
- Both have a **godot-cpp junction**: `cmd /c rmdir <wt>\gdextension\brick\godot-cpp`,
  check it is gone, THEN `git worktree remove` (CLAUDE.md).
- The old chats (all idle, all merged): "Terrain visibility: measure, then
  shallow surface tiles", "TerrainVisibility step 3", "TerrainGen2: cave
  pictures, then stage 3". They can be archived.

## 6. How to test

- Build: `python -m SCons -j6` in `gdextension/brick`, then `--import`. After
  merging C++ into main, rebuild main's DLL (editor closed).
- The 8 generator probes (headless, `--script res://tools/probes/<name>.gd`):
  `mine_world_probe`, `fluid_probe`, `terrain_collapse_probe`,
  `terrain_bricks_probe`, `terrain_audit_probe`, `jut_probe`,
  `terrain_nav_probe`, `edge_slopes_probe -- --fitted`; plus
  `terrain_vis_probe` for visibility work.
- Pictures (windowed, one at a time, check heat after with
  `python tools/heat_sum.py --last <min>`): `scenes/terrain_test.tscn --
  --gate=tgen` (surface views), `-- --gate=tgen --caves` (cave biomes),
  `--gate=entrance`, `--gate=deep`, `--gate=stop --walk` (timing: editor
  closed, equal start temperature for A/B).
- Maps and tables: `tools/shots/worldgen_map_shot.gd` (`--caves` for air by
  depth and a slice) into `user://dev/worldgen/`.
- **Never run terrain_test.tscn without a `--gate` flag** -- it re-saves the
  player's world.
- **Probe luck:** a generator change moves every feature, so probes that
  search for a spot (flat ground, a cave pool, solid rock round a dug box)
  can fail on the new world while the code is fine. Fix the search (stage 1
  and 2 did: flat 7x7 spot, `_solid_box`, several squares for pools), never
  delete the check.

## 7. Budget

The user paces chats by weekly usage (95 % at this handoff, resets
2026-12-15). Land small merges, one stage at a time, and stop at a merged
point when usage runs low.

## 8. Update 2026-12-13 (second chat): what was added, what is open

All merged and pushed (main d4a6a9f0); main's DLL rebuilt. Worktree
`bc-tgen` (branch `terrain-gen2`) is clean and up to date.

| What | Merge | Doc |
|---|---|---|
| Stage 4: floating islands per biome (amount, size, variation, height; layers, underside, rims, waterfalls), Floating Islands tab, Sky Islands preset | 2478e27c | TerrainGen2.md 13 |
| Islands: tile sample skips the air gap (71 -> 61 ms, rest is the island's own bricks); islands follow the 500-cell float rule (probed) | 7837de60 | 13 |
| Stage 5a: rivers per continent (drainage grid 128 m, priority flood, stepped levels + waterfalls), Rivers tab, dry valleys deleted | b8e69fee | 14 |
| Stage 5b: network lakes, estuaries, map rivers; lake-size fix; far-tier river tint; dips flood (marsh) instead of levees | b968c9d5, 27813863, 341ce26f | 15 |
| Stage 6a: streams in their gullies (drainage under a river's) | 61b3f373 | 16 |
| Stage 6b: rills -- built, OFF by default (cut half pattern bricks) | d4a6a9f0 | 17 |
| Gates fixed for the new terrain: --gate=mobs (arena waits for its floor), --gate=stop --walk --cave (walks a searched route) | 323b4f01 | -- |
| TerrainVisibility B1 split OFF by default (A/B: no gain) | 79851f69 | TerrainVisibility.md, end |

**Next, in order:**
1. ~~Rills cut whole bricks~~ -- done 2026-12-16 (section 9 here,
   TerrainGen2.md 17.1). Rivers' edges too (17.2). Streams' edges keep
   half bricks: the user's call, 2026-12-16 -- leave them (whole bricks
   dried or spilt them; widening streams was the other way, declined).
2. ~~Islands as a separate piece~~ -- done 2026-12-17 (section 10 here,
   TerrainGen2.md 18).
3. ~~Open from section 13-16~~ -- done 2026-12-20 (section 11 here,
   TerrainGen2.md 19), except the rivers' start threshold: the user's call.
4. Then stage 7 (structures, props, zones, worm caves) and 8 (menu,
   presets); stage 3 leftovers (cave light, fog, sound, creature tags).

**User decisions (2026-12-12):** erosion only at world generation, never
from player water; streams/rills there when the ground loads (generated
as source water, no simulation, no fade); slopes (angled bricks) count as
plain bricks for water; islands follow the bricks' float rule (500 cells);
islands should become their own piece (later).

**Traps found this round:**
- After `git merge main` in the worktree: `python -m SCons` AND `--import`
  before any windowed run -- stale classes or DLL hung the gates three
  times (no output, idle CPU until the timeout).
- Never call `biome_column` from inside the generator's column path
  (smooth_column and below): it deadlocked against the jagged surface's
  hook. Ask `smooth_column` (plain ground) there.
- `lake_top` / `river_at` answer rivers, streams and network lakes too:
  probes that look for a lake must skip `river_at` water (edge_slopes did).
- An untracked `.uid` from `--import` in the worktree blocks
  `git merge main`: delete it (main tracks it).
- Default GenParams have `lakes` off (presets turn it on); network lakes,
  rivers' water and rills need it on.

## 9. Update 2026-12-16 (new PC, third chat): rills cut whole bricks, on

Branch `tgen-rills`, worktree `C:\dev\bc-rills` (outside OneDrive; its
godot-cpp is a standalone clone, NOT a junction -- other chats' builds were
rebuilding main's godot-cpp through theirs at the same time).

- Rills are part of the brick-jagged surface now: a pattern brick with a
  cell over a rill's bed is taken whole, ring columns never keep ground over
  a taken brick, banks resting on a taken brick cave in, gravel only on the
  rill's own line, water held by its banks. `rills` on by default.
  TerrainGen2.md 17.1 has the rule and the numbers.
- New probe API: `BrickTerrain.rill_at(x, z)` (the patch's cut depth).
- jut_probe: a rill check (some, open, whole) and a report-only count of
  half bricks at river and stream edges; "surface off is off" skips rill
  columns; the step check skips loose (1x1) tops.
- All generator probes pass, plain and (mine_world) `--fitted`, except the
  fitted mine_world's sky-light share (63-65 %), which main fails too on
  this PC (not rills'; timing, other chats' runs were going).
- Traps this round: on the new PC `python` in Git Bash is the Store stub --
  use `%LOCALAPPDATA%\Programs\Python\Python313\python.exe`; a build fails
  "file in use" while a probe holds the DLL.
- Then (user's yes, same day): rivers' channels and banks end in whole
  bricks too (TerrainGen2.md 17.2): `chan` columns, the majority at the
  water's edge, held by ground outside the river, water from the final
  tops (`chan_water`). Streams stay per column (too narrow and shallow for
  whole bricks: they dried or spilt). jut_probe now CHECKS a river's edges
  (<= 3 % pieces) and tells rivers from streams (`BrickTerrain.river_kind`).
- Streams' edges: the user decided to leave them (half bricks stay).
- Open for the user: rills take a lot of
  ground on hills -- 6 % of columns are rill lines and 26 % sit lower than
  without rills -- `rill_cells` (20) is the knob if that is too much.

**For the next chat (start here):**
- All of section 9 is merged into main (last merge 2f38380d) and pushed;
  main's debug and release DLLs are built. Next is item 2 of "Next, in
  order" (islands as their own piece) unless the user says otherwise.
- The worktree `C:\dev\bc-rills` (branch `tgen-rills`) may still exist:
  reuse it (`git merge main`, build, `--import`) or make a fresh one. Its
  godot-cpp is a real clone, so a plain `git worktree remove` is safe there.
- Traps from this round, on top of those above:
  - `river_level_at` (and so `BrickTerrain.river_at`, BrickFluid's water)
    now calls `biome_column` for rill-ring and river columns: never call
    it from the generator's column path (smooth_column and below).
  - A brick's answer (`surf_brick`) must stay a pure function of the
    noise (smooth_column): the rill cave-in looks DOWN, the river support
    looks UP; they never meet because river columns are never in a rill's
    ring. Keep it so, or the recursion can loop.
  - mine_world_probe takes ~70 s, ~90 s fitted (2026-12-22; its surveys
    built the rills of kilometres of ground before, 10 min and more). Its
    sky-light share check fails on this PC on main too (timing).
  - To test a water rule fast: count `river_at` columns and spill on a
    grid with `jagged_surface` off vs on (the 17.2 numbers came that way;
    mine_world's river check is the same count).

## 10. Update 2026-12-17 (fourth chat): islands as their own piece

Branch `tgen-rills`, worktree `C:\dev\bc-rills`. The user's choices
(2026-12-16): split, plus a farther range; the ground under an island a
normal top, trees too.

- The split is per column: the ground tile owns each column's plates under
  its lowest island plate, `BrickTerrain.build_island` the rest. A
  thread-local part (`t_part`) runs build_tile's whole bake for the island
  piece; every tile-keyed bake cache keys by `piece_key`.
  `BColumn.ground_p` is the ground's own bound under islands.
- `TerrainIslands` streams the pieces 10 tiles round the eye
  (`-- --island-radius=N`); `-- --no-island-pieces` is the tall tile as
  before. On by default (C++ and the mine world).
- Trees under islands (Trees.scatter, `_under_island`).
- Numbers and probes: TerrainGen2.md 18. New probe `island_piece_probe`
  (headless, 10 s). All 8 generator probes, terrain_vis and the new one pass
  with it on (and the 9 with it off before it was turned on).
- Merged in two steps: the bake with the flag off (main 6e898c9a), then the
  streaming, on.

**Traps this round:**
- `BrickTerrain.release_caches` is not bound; flipping `set_island_pieces`
  bumps the field version (every kept cell made again), which is what the
  cost rounds use.
- An island piece's columns with no island have their "top" at the
  window's floor: pieces and top boxes there are dropped
  (`pack_sampled`, `make_colliders`). Anything new that walks a tile's
  columns' tops must skip `tp < lo_owned()` in an island piece.
- Readers that take a tile's live cells as the column's cells (solid_at,
  the light) are why the ground keeps live cells only when its window holds
  no island plate.
- The heat log does not run on this PC (SetupNewPC.md 4): no heat numbers
  after windowed runs.

Walk A/B (2026-12-18, `--gate=stop --walk --stop-isle`): pieces on cost
about 0.3 ms main thread and a few frames over 25 ms, GPU the same
(TerrainGen2.md 18).

**Open:** islands past 10 tiles are still not drawn (no far meshes); no
island shadows; block light does not cross from an island piece to the
ground under it (5 m and more apart). Next in order: item 3 of the list in
section 8.

## 11. Update 2026-12-20 (fifth chat): hitches, far rivers, flood edges, short rivers

Branch `tgen-rills`, worktree `C:\dev\bc-rills`. Section 8's item 3, all
four points (TerrainGen2.md 19):
- **Hitches**: tree cells scatter on workers (`TerrainTrees`, the old way
  `-- --trees-main`); sea currents wait for their ground built on a worker
  (`GenWarm`, `BrickTerrain.warm_gen`). The main thread's river-network and
  rill-patch builds are counted (`BrickTerrain.gen_stalls()`, printed by the
  stop gate with the script frames that asked). Walk: 9 -> 0 frames over 25
  ms, worst 152 -> 21 ms.
- **Far river cells** at the water, not the banks (`river_near` gives the
  level); `--gate=tgen --rivers` has a low far view.
- **Flood edges**: a flood may reach 20 m past a segment's reach, to a
  wobbling line; past it shallow ground is a dry shore, a course over the
  water. `river_kind` 3 = flooded; the gate pictures a marsh.
- **Short rivers on the spawn's continent**: its coast is ragged (bays on
  every side). The flats' tie-break (`river_tie`, `river_tilt_m`) helps a
  little and stays on; the real lever is `river_area_km2` (0.3: spawn's
  longest 0.9 -> 1.3 km but twice the rivers everywhere). **The user
  chose 0.3 (2026-12-20).** `BrickTerrain.river_stats(x, z)` measures it.
- **Trees on far floating islands** wait for their island's piece
  (`TerrainTrees.isle_shown` = `TerrainIslands.drawn_at`; TerrainGen2 19.5).

