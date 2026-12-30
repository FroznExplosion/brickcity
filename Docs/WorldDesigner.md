# The world designer (mine world)

The user's idea (2026-12-30), after FWgen (beeilds.com/fwgen, a Minecraft world
editor not yet released): shape the generated world before playing it, see it in
3D down to its caves and underground biomes, see and move the towns, lay trails
that are proven to arrive, and blend it all by hand -- anywhere in the world.

Open it from the world menu (**M**): **Design this world...** The menu's own map
has the 3D view too (Ground / Biomes / **3D underground** / **3D caves only**).

## 1. Three layers

    generator (seed + settings)  ->  design  ->  the player's edits

- The **design** is read by the generator as it makes a column
  (`column_base`, `smooth_column`, the caves: `terrain_biomes.cpp`). A chunk
  only the design changed is made fresh each visit and is **never saved**.
- The player's edits are saved as before (regions of changed cells). They are
  cells at fixed places: they do not move with the ground.
- A world without a design is generated exactly as before (the probe checks).

`world_design.h`: **features** (a shape with a middle and a radius, 2 m to 20 km:
raise, flatten, biome, caves, cave biome, no rivers) and **brush tiles** (a node
every 8 studs, 7 KB a 90 m tile before compression, only where a brush went);
**rivers**, **trails**, **tunnels** as points. Immutable once published; a change
makes another and shares the untouched tiles.

## 2. What each thing does

| Thing | Rule |
|---|---|
| Raise, mountain | after the terraces, before biomes and rivers; under the sea line it floods |
| Biome | any place but the sea's floor; the edge is ragged by itself |
| Caves x, cave biome | the column's cave families x; the biome only at the depths it lives at |
| Tunnel | a rough tube; the only cave that may take the top course (its mouth) |
| River | source to mouth; the mouth takes the sea's level, or the river's it meets, or ends; waterfalls by the generator's rule |
| No rivers | network rivers, streams and lakes in the circle go |
| Trail | the ground brought to a smoothed height (at most 0.35 up a metre), shoulders eased over 9 m; a river is a FORD (one course of water over gravel); caves stay 6 courses under it; no trees on it |
| Town | the generator's are switched off by region (`towns.off`), new ones added (`towns.extra`); moving one is both |

**Rivers and hills.** A network belongs to a whole continent, so one hill could
move a river far away. By default the courses keep to the ground WITHOUT the
design and cut through what is raised over them. River tool > *Re-route the
world's rivers* works them out again over the designed ground.

**Lakes.** No trail or town goes in a lake or a river's channel. Town plots are
now tested for it when they are built too (`BrickTerrain.standing_water`): the
generator put some houses on lake beds before.

## 3. Worlds and saves

- A designed world has an **id** (`settings.world_id`), the stem of its save
  files, instead of the hash of its settings: settings and design can change and
  the edits stay. `<id>.world` holds its settings and design.
- **Apply to this world** keeps the id (a plain world's own stem becomes its id,
  so its saves stay its saves; opening that seed and settings opens the design).
- **Generate world** / **Make a new world of it**: a new id when there is a design.
- **My worlds** (World tab) opens any of them. A preset carries no design.
- Before applying, the menu looks at every 16-stud square with a saved edit: if
  the ground there changes height it asks -- keep (may be buried or float) or
  clear. A town already built that was moved or removed is cleared: its blocks,
  building records, doors, lamps and cables. **Chests are never removed.** A
  cleared place cannot be brought back; the designer's Undo does not reach it.

## 4. The checks

- **On the map**, after every change (a worker): each trail's heights over the
  ground as it is now; red where it is a cliff (over 8 m cut or banked) or deep
  water, or where the way stopped. Towns that would not be built are grey.
- **Walk the trails in the built world**: `TerrainNav`, with a zombie's body,
  along each trail over the live blocks -- the player's too -- and to the door of
  a built town's house. Only for a design that is applied. A town is built when
  the player first comes near; before that only the trail itself is walked.

## 5. The previews

`WorldPreview` (C++) holds its own settings and design. Its threads' kept
columns and cells are marked apart from the live world's (`GenScope`,
`gen_ep()`). Found on the way: the menu's old map put its lakes in the live
world's lake cache (same seed, other settings); lakes are now kept by the
settings' own mark.

The 3D view (`gen_view_3d.gd`, `gen_view.gdshader`): 128 x 96 x 128 cells sampled
on the workers, in a 3D texture, marched in one rectangle. It is an ESTIMATE: at
360 m across a cell is 2.8 m, so a thin tunnel shows broken until zoomed in. It
shows flooded caves' water, not small pools or lava, and no rills.

Times, 2026-12-30, the desktop, in a running game: 3D view 160-520 ms, map
90-180 ms, a 100 m smoothing dab 9 ms, a trail over 350 m routed in 6 ms.

## 6. Tests

    --headless --script res://tools/probes/world_design_probe.gd
    scenes/terrain_test.tscn -- --gate=design [--part=draw|world]

## 7. Not done

- Bridges (a river is a ford), roads through towns, signposts.
- Temples and dungeons are shown but cannot be moved.
- A town cannot be drawn house by house; its houses come from its seed.
- Edits do not move up or down with the ground.
- Trees and structures of the player's own (FWgen's imports).
