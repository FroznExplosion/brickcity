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
