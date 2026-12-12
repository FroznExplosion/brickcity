# Handoff: exported build and mine-world play performance

2026-12-07. Where things stand after setting up the Windows export and reading
the user's first play session in it. For the next chat picking up mine-world
performance.

## 1. The export (done)

- `export_presets.cfg` (merged, main 847b396f): "Windows Desktop", x86_64,
  console wrapper always (`Brickcity.console.exe` shows the log), packs
  `*.json`/`*.txt` raw (content reads them with FileAccess), leaves out
  `Docs/`, `shots/`, `*.md`, `override.cfg`. The user's editor since changed
  `export_path` to `./Brickcity.exe` (uncommitted, in main): the build lands in
  the project root as 6 untracked files. Ask the user: `.gitignore` them, or
  point the path back at `../brickcity-export/`.
- Export templates 4.6.2 (Windows only) are in
  `%APPDATA%\Godot\export_templates\4.6.2.stable`.
- Release export needs `addons/brick/bin/libbrick.windows.template_release.x86_64.dll`:
  `python -m SCons target=template_release` in `gdextension/brick`. Built once
  for main 95c05661 and copied into main; rebuild it after any C++ change, or
  the export ships the old one. Debug export (what the user made first) works
  with the debug DLL and measured the same as release in this scene.
- The main scene in the export is whatever `run/main_scene` says. Today that is
  `terrain_test.tscn` only because of an uncommitted edit to `project.godot` in
  main; committed is `combat_arena.tscn`. Release templates refuse a scene path
  on the command line, so to test another scene, export with it as main scene.
- An exported game shares `user://` with editor runs
  (`app_userdata/Brickcity`): the same mine world save.
- Gates run in the export: `Brickcity.console.exe -- --gate=...`, with
  `tools/test_window.cfg` copied as `override.cfg` BESIDE THE EXE (works in an
  export too). Never put that file in the project root. Run from a copy of the
  build in the scratchpad.
- The process segfaults at quit (exit 139): the known class-cycle exit crash,
  not export-specific.

## 2. Measured (release export, 1280x720 test window, editor closed)

| Run | Frame | GPU | Main thread |
|---|---|---|---|
| `--gate=cpu`, still, uncapped | 4.4 ms | 3.95 ms | process 1.4, scripts 0.04 |
| `--gate=stop`, flying 50 m/s, vsync 60 | mean 16.7, 99th 23, worst 25 | median 6.4, 90th 7.2 | mean 5.0, 99th 13.6 |
| after the stop, 8 s | mean 16.7 | 6.4-8 | 1.2-2.9 |

No frame over 33 ms in the gates. They run with creatures OFF, on the settings
defaults, at 1280x720 -- which is why they look fine while play does not. Not
yet measured: the user's full resolution (`--gate=gpu -- --gpu-size=WxH`).

## 3. The user's play session (F4 log, 2026-12-07 17:24-17:27)

`%APPDATA%\Godot\app_userdata\Brickcity\dev\metrics_log.txt`, session from line
628. Their settings then: vsync off, no cap, sun_shadows 1, ground_detail 3,
far_tiles 50, cave_tiles 4.

1. **Uncapped = unstable and hot.** 150-200 fps still, 50-90 when anything
   happens; the chip hit 99 C (held back) at 17:25:48, in the worst stretch.
   **Fixed by the user:** vsync off + 60 fps cap "feels much better already".
2. **Creature spawning: 15-170 ms single-frame stalls.** The F4 `mobs=` part
   (MineWorld `_process` -> `MineMobs.step`) read 31, 51, 73, 124, 171 ms, mostly
   right after a fast travel (17:25:40-49) when the mob count was 0-1 and being
   refilled, and at 17:25:20 when the count went 31 -> 32. So one spawn costs a
   long frame. The user's idea, and the likely fix: **a spawn builds a whole new
   creature (body, looks/mesh) every time; keep built bodies per kind and
   duplicate or reuse them** (a pool per kind, re-armed with new hp/position) --
   or at least spread one spawn over frames. First measure which step it is:
   time `spawn_zombie` / `spawn_herd` / `_add_member` / `_populate` and the
   MobLooks / mesh build inside (`scripts/mobs/`). Note `_spawn_queued` already
   caps herds a frame (SPAWN_HERDS_A_FRAME) because 80 animals in a frame hitched
   (section 13 of the mobs doc); a single spawn is still too slow.
   **FIXED 2026-12-09 (bc-viewperf).** Measured first (`MineMobs.spawn_ms`,
   printed by `--gate=stop -- --stop-mobs`): the stall was the floor search,
   not the body -- `find` 6 calls 94 ms, worst 52 ms (TerrainNav building its
   sections from the biome generation on first read); body 0.17 ms, looks
   0.6 ms, attach 0.07 ms a spawn. So no pool: the wild spawn's floor search
   runs on a worker (`_ask_spot` / `_take_find`, checked with
   `is_task_completed`, never waited on in play) and the creature is made from
   its answer on a later frame. Creatures' worst frame 52 -> 2.8 ms; the
   searches take 66-98 ms of a worker's time. F7's spawn stays synchronous.
   `--gate=mobs` 43 ok.
3. **0.7-1.2 s freezes with no game part busy**: 17:25:43 (render 1150 ms,
   after the fast travel), 17:26:13 (standing), 17:26:37 (entering a cave,
   GPU 12.5). Looks like first-sight shader/pipeline compiles (the stop gate
   prints "pipelines compiled while moving: 143"). **Try:** set
   `shader_baker/enabled=true` in `export_presets.cfg`, re-export, and compare a
   fresh-cache play run.
   **Tried 2026-12-09: no gain, left off.** Release export off and on (the
   baker bakes 420 shaders, the pck grows 54 -> 59 MB), each run on a fresh
   `user://shader_cache` and `user://vulkan` (the AMD driver's own cache not
   cleared). Stop gate's flight: pipelines compiled while moving 142 off /
   143 on; frames over 25 ms 5 / 11, over 33 ms 0 / 0, and no slow frame had
   a pipeline compiled in it (Godot 4.6 compiles them without holding the
   frame). The big fall (`--gate=bigfall --bigfall-size=24 --bigfall-mat=70`):
   0 pipelines in its 8 s either way (GroundCollapse's warm-up stud covers the
   pieces), worst frame 23 ms. So the 0.7-1.2 s freezes are not first-sight
   compiles in these runs; they need the user's F4 log when one happens again.
   Seen on the way: in the export, after main's TerrainGen2, the fall's
   survey took 178-184 ms on its worker (`tops` 159-167 ms: the ground's tops
   read from the new generator) against 16 ms before -- no frame cost, but the
   fall starts ~0.2 s late.
4. **Caves: drop to ~30 fps running through them.** Entering, ~700 deep
   sections load over ~25 s (deep built 0 -> 705 between 17:24:58 and 17:25:24);
   meanwhile main thread 2.5 -> 5-10 ms (near 3-4, deep 2-5, plus mobs), GPU
   5 -> 8-12 ms. About 30 creatures in caves add the spawn stalls. Measure with
   `--gate=stop -- --walk --cave --stop-user-settings --view-cave_tiles=4
   --view-ground_detail=3 --metrics-log` and creatures ON (the gate turns mobs
   auto off -- add a flag to keep them). Then: deep-tier load budget, what of
   it can go to a worker (Docs/WhereWorkRuns.md), and the cave GPU cost.
   **Measured and fixed 2026-12-09 (bc-viewperf).** The gate's flags as
   above plus `--stop-mobs`, the user's own settings, one run per command on
   a quiet machine:
   - **The user's render scale was 2.0** (capped to 1.5 by the 1080-line
     cap): a 1280x720 window drew 1920x1080, 2.25x its pixels. Set to 1.0 in
     their settings.cfg at their request.
   - **Water: 42-139 ms frames.** `fluid_at` (the eye under water, lava
     burning pawns) waited up to 45 ms for the fluid lock. The holder was
     `fluid_column` (TerrainNav reading a column's water, on its workers): a
     generated cell a course UNDER the lock, up to 3 ms each with the new
     generator. Now the known cells are read under the lock and the rest
     generated after it, from one column sample. Worst wait 45 -> 4.3 ms, no
     slow water frame left. Also `evict_far` diffs its sections before taking
     the lock. The water report now prints each holder's worst hold, the main
     thread's worst wait and a generated cell's parts.
   - **Creatures:** a herd's members' floors are found on the spawn's worker
     too (9 main-thread searches, 50 ms, were in the herd's frame); the step
     and a herd's think are timed by part (`spawn_ms`). Worst creature frame
     61-75 -> 5.3 ms.
   - Result, the walk: main thread 99th 30-38 -> 14.9 ms, worst frame
     105-288 -> 46 ms, frames over 33 ms 12-17 -> 4. Left: a 23.5 ms near
     tile surface build, three ~30 ms draw frames.
   - **The user's 1.1 s freeze reproduced once**, on a fresh pipeline cache:
     a 1137 ms draw with 4 pipelines compiled as the cave walk began. The
     stop gate's slow frames now say which kind (canvas, mesh, surface, draw,
     specialization); later runs showed the blocking ones are "draw" and
     "spec". Not fixed: the baker (item 3) did not help; next is to find which
     materials those are (their first draw in a cave: lava, cave light).
   - **2026-12-10: the freeze needs the DRIVER's cache cold too.** The
     worktree's test runs now keep their own user:// (override.cfg
     `config/custom_user_dir_name`, never the player's caches). On a fresh
     Godot cache the cave walk compiled 257 pipelines in its first frame in
     14 ms, and the same "draw 2, spec 2" sets at frames 71 and 192 cost
     nothing (14-20 ms frames). So the 1137 ms was the AMD driver compiling
     them (its own cache missed: right after the export, new shaders). Not
     reproducible on demand without clearing the driver's cache (the
     user's system); next step if it matters: warm those pipelines at load
     (draw the cave's materials once, hidden, as GroundCollapse._warm_up
     does the studs), once they are named.
   - **The cave's GPU, uncapped** (`--gate=gpu --gpu-ladder --gpu-cave
     --gpu-user-settings`, 1280x720, a cave room 28 m down): 8.15 ms all on
     (~120 fps): **deep tier 3.15 ms (330 draws)**, **water 2.58 ms (168
     tiles)**, lava/other lights 1.13, anti-aliasing 1.03; render scale
     1.0 -> 0.5 changes ~nothing (draw-bound, not pixel-bound). Capped at 60
     the GPU clocks down, so the walk's 13-17 ms GPU is not the cost. What
     costs is drawing what is behind rock: only the frustum culls. Next:
     draw only the deep sections (and water tiles) the eye can reach from
     its cave (a flood over sections, portal-like), not every one in range.
     **Built 2026-12-10, merged 2026-12-12: cave sight,
     Docs/TerrainVisibility.md 7** -- in view 107 -> 18 sections, draws
     0.47k -> ~0.35k, GPU ~-1 to -2 ms in the cave; cave walks: applying it costs under
     3.3 ms and slow frames do not line up with it (open: a walk that goes far).
5. **The biggest stutter the user sees: a large area of bricks breaking off and
   falling together** (not in this log). Terrain collapse: Docs/HandoffTerrainCollapse.md,
   Docs/MineWorld.md 21 (break cost), `--gate=collapse`, `--gate=multibreak`.
   Reproduce with a big overhang cut free under F4, then see whether the cost is
   the survey/solve, building the falling pieces, or their physics bodies.
   **Measured 2026-12-09, not reproduced in the editor build.**
   `--gate=bigfall` (tools/shots/big_fall_gate.gd) cuts a slab off its pillar
   and keeps 8 s of frame parts. A 14x14 stone slab (91 bricks): survey
   3.8 ms on a worker, apply 2.4 ms. A 24x24 slab of a building material
   (204 bricks, 1152 cells, `--bigfall-mat=70`): survey 16 ms (worker, grew
   once), apply 4.6 ms, 2 frames just over 25 ms in 8 s, both draw. The fall's
   own work is cheap. Note **ground groups of 500 cells or more do not fall
   at all** (BIG GROUPS FLOAT, World generation `float_cells`): a 24x24 stone
   slab stays up. Left suspects: first-sight pipeline compiles in the export
   (the gate counts them; run it in the export on a fresh cache, item 3), and
   many groups let go at once (an undermined hillside), not yet built as a gate.

## 4. Suggested order

1. Creature spawn: measure, then pool/duplicate bodies per kind (item 2).
2. Big collapse stutter (item 5): F4 log of one, then the cause.
3. Shader baker in the export (item 3): one setting, cheap to try.
4. Cave run (item 4): gate with creatures on, then the deep tier.

## 5. Rules that bit or matter here

- Timing runs: editor closed, one windowed run per command, check
  `python tools/heat_sum.py <start>` after; wait under 80 C if held back. The
  user's own play heats the machine too -- check before a run.
- Never run `terrain_test.tscn` (or the export) without a `--gate` flag from a
  chat: it re-saves the player's world.
- Ask the user for F4 logs (open F4, reproduce, ~15 s, close) for anything the
  gates do not cover: creatures, their own world, on foot.
