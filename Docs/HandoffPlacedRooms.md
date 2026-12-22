# Handoff: rooms for placed builds (2026-12-22)

The user asked for branch `workshop-menus` (one commit, 3d3f43c6, 2026-09-26)
to be brought onto main: a generated building inside a placed build gets the
city's streamed rooms instead of furniture baked as bricks. **No code is
written yet**; this is what reading it against main at 9ba2eb08 found.
Branch `placed-rooms`, worktree `C:\dev\bc-placed` (built, imported,
`override.cfg` in place; godot-cpp there is a junction: remove it first).

A cherry-pick is not enough. Still good from the old commit: `Building.towers`,
`tower_rooms`, `has_rooms()`, `_build_rooms`, `rooms_in_range`,
`TowerBlockout.flatten(r, furnish)`, its probe checks. Gone from main: the
rungs it drove (`draw_room`, `activate_room`, `spill_room`,
`compromise_rooms`, `_stream_fake`).

## What the old change did not have to deal with

1. **CityPlacer.hold** flattens the recipe itself, so `register_build` sees no
   towers: P-placed builds would get no rooms. It must keep the records and
   hand them over with an unfurnished recipe.
2. **Checkpoints** (`CityScene._note_placed` / `_replace_build`) save
   `b.build.to_dict()`, already flattened: the towers must be saved beside it
   and given back WITHOUT flattening again (block ids must not move). A save
   with no towers keeps its baked furniture, as now.
3. **InteriorGroups.layout** returns nothing for a build. It needs groups per
   generated building: room index base, and the box moved by the tower's cell.
4. **RoomStreaming** (lines ~249, 369, 448-471) works from one lattice a
   building (`b.recipe.footprint_x`): needs the same per-tower base and
   offset. Only skimmed; read it whole first.
5. **Room cells and `_rebase_of`**: `_build_rooms` puts rooms in the chunk's
   cells, so `lay_item`, `lay_item_into`, `compromise_items` and
   `InteriorGroups.work` / piece work must use a zero offset for a build.
6. **openings_of** passes the footprint for the outer walls: for a build, ask
   in the tower's own cells (or pass its corner).

## `is_build()` guards to turn into `not has_rooms()`

`building_registry.gd` openings_of, compromise_items, rooms_in_range;
`city_scene.gd` ~2337 (_stream_groups), ~2458 (_stream_pieces), ~6990 (near
promotion); `ai/squad/city_rooms.gd` 25; `rooms/world_furnisher.gd` 179 / 254
(F6 into a build's room). Leave the rest: shells, profiles, glass, spans.

## Decide / check

- `furnish: false` on the generated building must mean no furniture (the old
  commit ignored it).
- Builds of several frames: their transform is rebased, not their cells.
  Simplest is to leave them furnished as bricks, as today.
- The author's own bricks inside a room: add their footprints to `room.posts`,
  or furniture is drawn through them.
- The room seed: baked furniture used the tower's own `seed`; the old commit
  mixed in the building id, so the city's rooms differ from the workshop's
  preview.
- `mine_buildings.gd` flattens for itself (mine world): unaffected, stays baked.

## Test

`workshop_probe`, `world_furnish_probe`, `furnish_probe`, `build_probe`,
`storey_unit_probe`, `city_place_probe`, `spaces_probe`; city passes
`--groups`, `--rooms`, `--checkpoint` (windowed). New: a placed build's rooms
through CityPlacer, and again after a checkpoint. Then Docs/Workshop.md, "Rooms
for placed builds", and delete this file.
