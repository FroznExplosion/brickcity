# Handoff: ground detail without nodes (option 4) -- is it worth it?

2026-12-07. Background: Docs/TerrainRegions.md 14.10-14.12. Status: **not
started, not recommended now.** Read this before picking it up.

## The cost it would remove

Each tile (and cave section) shows its detail layer as one
`MultiMeshInstance3D` node per kind (`TerrainTile._add_instances`). There
are 16 kinds, 14 nodes since 14.12 merged the inverted corners, and a tile
has about a dozen. Per node, the gate's instance steps (worst, 50 m/s flight)
are: alloc 0.1 ms, node 0.1 ms, buffer under 0.1 ms. Most nodes take far
less.

- Walking (6 m/s, ~4 new tiles a second): no measurable cost (14.10).
- Flying at 50 m/s (~80 tiles a second): +0.3 ms mean main thread on
  Medium against Off (14.10). 14.12 defers detail while fast and draws it
  from a budgeted queue, which takes most of that away (see 14.12's numbers).

So option 4 is about the per-node cost that is LEFT: the queue still makes
the same nodes, just later and spread out.

## What option 4 is

Make the detail layer's instances with the RenderingServer directly
(`instance_create`, `multimesh_create`, `instance_set_base`,
`instance_set_scenario`, `instance_geometry_set_visibility_range`, the
material override, shadow casting off), with no Node, no `add_child`, no
scene tree. This is what the collider already does through the
PhysicsServer (`_add_collision`'s comment: 3.2 s of node assembly went to a
few ms).

## Pros

- **No node or tree work.** The "node" step (name, settings, `add_child`,
  notifications) goes away, and the "alloc" step gets cheaper. Rough guess:
  half of what is left per kind, so about 0.1 ms mean at 50 m/s and
  nothing you can see at a walk.
- **Fewer nodes overall.** A loaded world has ~200 tiles x ~12 detail
  nodes. Scene-tree walks (`find_children`, groups, the census) get cheaper.
- **Fits the renderer-off-main plan** (Docs/WhereWorkRuns.md 3.1): RID
  calls are the form that work moves to anyway.
- **The same path could later take studs, tufts, pebbles and bricks**,
  about 20 nodes a tile in all. That is where a bigger saving would be, if
  node count ever shows up as a cost.

## Cons (each is work and a risk)

- **Visibility does not follow the tile.** A node hides with its tile
  (`tile.visible`, `_shown`, pinned areas, room streaming). An RS instance
  must be shown and hidden by hand everywhere a tile's visibility changes.
- **Transforms do not follow the tile.** The origin shift
  (Docs/MineWorld.md 15) moves the mine world's node; every RS instance
  would need its transform set again on each shift, and on any tile move.
- **Freeing by hand.** Recycle, `_shed`, the pools (`_mmi_pool`,
  `_mm_pool`), `rebuild` and `queue_free` all rely on nodes. A missed
  `free_rid` leaks GPU memory and does not show until long play.
- **Everything that finds the nodes must change.** `break_detail`
  (`get_node(kind).multimesh`), `apply_detail_scale`, `_refill_instances`,
  `apply_light`, `_gpu_details` and the `--gate=gpu` row that hides the layer,
  InstanceCensus (shader-instance buffer counts), the metrics panel, and
  edge_slopes_probe's node checks.
- **Weather and sky light.** The detail material is registered with
  WeatherFx; per-instance shader parameters would need
  `instance_geometry_set_shader_parameter` (Tufts use one, detail does not
  today).
- **The renderer read-back rule** (CLAUDE.md): nothing may read an RS
  instance back in play. That is fine if all state stays on the CPU, as the
  buffers already do.

## A different route (4b): bake the pieces into the tile's mesh

The C++ bake already runs on a worker. It could emit the detail pieces'
triangles into one extra mesh per tile: one node, one upload, no per-kind
nodes at all.

- Pros: the main thread's per-kind cost is gone, and the work is off the
  main thread.
- Cons: a broken piece means rebuilding or patching that mesh, not scaling
  one instance to zero. Memory grows: every piece's vertices instead of one
  mesh and a transform. The per-kind ranges (18 m vs 30 m) and the
  per-piece fade become one range per tile. And it means C++ work in
  `brick_terrain`.

## Recommendation

**Not worth doing for the detail layer alone.** What is left after 14.12 is
about 0.1 ms, at 50 m/s only. Option 4 touches about ten places, adds manual
visibility, transform and free bookkeeping, and would make breaking and the
gates harder to keep right.

Pick it up only if:
- a measurement shows node creation for ALL a tile's instances (studs,
  scatter, bricks, detail) costing over ~1 ms a frame while streaming, or
- the renderer-off-main work (WhereWorkRuns 3.1) starts, and these
  instances move with it.

In either case do it for every instance kind of the tile at once, behind a
flag, with an A/B by the stop gate (`--gate=stop`, old vs new, A-B-B-A,
quiet machine), as in 14.10-14.12.
