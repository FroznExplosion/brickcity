# The frame hunt (2026-12-30)

Why the mine world's frame rate is uneven, measured on the real play path (the user's
own world, copied; temples and creatures on, which `--gate` runs turn off). VSync and the
cap off, 1280x720, Ryzen 7 7700X, RTX 3070 Ti, no other Godot running, two or more runs of
each. Flying at 20 m/s. The test, `terrain_test.tscn -- --hunt` (`tools/shots/frame_hunt.gd`), is on the
branch `frame-hunt`, not in main; it runs only in a user folder with "hunt" in its name,
never on real saves.

## Ranked

| # | Cause | Cost | State |
|---|---|---|---|
| 1 | The distant ground's bake takes every worker thread, drawing waits | one 270-420 ms freeze every ~190 m | FIXED: low priority |
| 2 | The F3 readout's "temple ... m" line looks at new regions' ground on the main thread | 35-41 ms at a region's edge, ~80 ms on a trip back, ~130 ms the first time | fixed on `far-lookups`: asked on a worker |
| 3 | Freezing water (`BrickFluid.freeze_scan`, in the rain's clock): is each newly met water tile cold, asked on the main thread | 20-75 ms, every 2 s near new water | fixed on `far-lookups`: the water's worker finds out |
| 4 | Autosave gathers the water on the main thread (`BrickFluid.get_save`) | 4-94 ms | cause found; not fixed |
| 5 | A temple's pieces laid on the main thread; creatures | 9-18 ms each | seen |
| 6 | Temple wiring never slept | 21 -> 59 ms a second as temples are passed, never back | FIXED: MineWiring.md 48 |

### 1. The distant ground

`_follow_far` lays the far tier out again when the player is 16 tiles (179 m) from its
middle. `TerrainCoarse.build_begin` gives its bakes to the pool at HIGH priority; the
renderer's own work for the frame then waits behind them. The freeze is the frame the
bake starts, not the swap; no pipeline is compiled; a third of the reach (192 -> 64 tiles)
only took it from 413 to 385 ms.

With the far bakes at low priority: worst frame 385 / 397 / 413 -> 36-57 ms (4 runs), the
new ground in 0.5 s later, as many near tiles built. The near tiles had the same fault and
the same cure on 2026-12-04 (MineWorld.md 26). `TerrainCoarse.build`, which waits for its
bakes, still bakes high; `-- --far-bake-high` puts the rest back, to compare. Left as they
were: the splits' bakes (`_refine_for`) and an edit's, still high.

### 2 and 3. Far ground worked out inside a frame

`BrickTerrain.biome_at` and `surface_plate` in ground nobody has asked about build its river
network and rill patch first, on the thread that asks.

- **The readout** asked up to five new regions at once (`PuzzleTemple.sites_near`). Now one
  region at a time on a worker (`GenWarm.ask` / `take`), the nearest first.
- **Freezing** asked whether every newly met water tile was cold, ~1.2 ms each, up to 85 in a
  frame. Now 16 a look are asked of the water's worker (command 15); a tile's tops, ~30 ms
  when not kept, too (command 14). A new tile freezes a look or two (2-4 s) later.
- The biome under each storm was the first suspect and is on a worker as well, but it was
  not the spike: with only that moved the rain still cost 23-38 ms. Timers inside the scan
  found the real one.

In the game (2026-12-31, other tests running part of the time, so parts and not frame times):
the rain's worst call per phase 20-75 ms before, 0.1-2.7 after; the readout's 33-133 before,
2.2 at most after. Tests: `fluid_probe` 17, `mine_rain_probe`, `temple_sites_probe`.

### 4. Autosave

Two costs, told apart 2026-12-31: some saves wait for the water's worker to let go of its
lock (54 of 54 ms in one), others wait for nothing and are the work itself (up to 156 ms on
a busy machine, usually 4-15). Moving `get_save` to a worker as it is would only move the
wait: it holds the lock the main thread's own water calls need. It wants to let go between
sections.

### 6. Wiring

MineWiring.md 48. Two runs each: standing at the start again after the trip, 58 ms a second
without the sleep, 2 with it; the worst tick 9 -> 0.5 ms.

## Not the cause of the spikes

Travel, the big freeze taken out (mean / p99 / worst ms, two runs):

| | mean | p99 | worst |
|---|---|---|---|
| as played | 5.6 | 15.4 | 57 |
| no slopes, ramps or small ground detail | 5.6 | 16.1 | 37 |
| shadows off | 5.8 | 17.0 | 50 |
| short view (detail 4, far 64, trees 16) | 3.6 | 10.8 | 35 |

- Slopes, tufts and pebbles: no difference beyond run to run.
- Shadows: ~20 % less GPU time, no steadier; the GPU is not the limit here.
- View distance: the one setting that helps (a third less a frame).
- Memory levels off; no leak shown.

## Not tested

Digging and lava, the 60 fps cap, the editor against an export, a longer session.
