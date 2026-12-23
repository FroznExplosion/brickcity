# Seeing further, lit better -- the rendering plan

Written 2026-12-22 from the user's questions about Nanite, impostor add-ons and what other block
and voxel games do. It holds the research, what was measured on this PC, and the order of work.
Nothing in sections 4-8 is built yet; only the timing pass (section 2) is.

What the user asked for (2026-12-22):

| Item | Decision |
|---|---|
| Further view distance, with more detail | **yes**, first (section 4) |
| A copy of the cell grid on the GPU for light and shadow (Teardown's idea) | **yes, soon** (section 5) |
| HDDAGI lighting | **try it** (section 6) |
| Texture streaming for the brick textures | looked at: does not work on our textures (section 7) |
| Brickadia's collision for large builds | liked; measure first (section 8.1) |
| GPU culling | try it, after the other optimizations (section 8.2) |
| Hardware ray tracing | later (section 8.3) |
| Ideas from Voxy, Sodium, Distant Horizons | section 3 |

## 1. The short answer

1. **The graphics card is mostly idle.** The mine world takes about 2-3 ms of GPU a frame at
   2560x1440, and drawing trees to 717 m, ground to 2.15 km and twice the detailed ground adds
   about 1 ms (2.2). Most limits on what is drawn were set for the old Legion Go.
2. **The main thread is now the slower half**, mostly in the renderer's own CPU work (`draw(cpu)`
   in the tables). So a longer view must not come as many more nodes and draws. Fewer, larger
   pieces matter more than fewer triangles.
3. **The view ends in stages, and the ground is not the first to go**: sun shadows stop at ~49 m,
   trees at ~180 m, floating islands at ~450 m, the ground at ~720 m. Past ~180 m the ground is
   also a smooth sheet that ignores everything a player dug or built.
4. **SDFGI deserves a second look.** It was rejected at +7 ms on the old PC; here it costs 1.4-2 ms.

## 2. Measured (2026-12-22, RTX 3070 Ti, Ryzen 7 7700X, Godot 4.8)

The pass: `-- --gate=gpu --gpu-adds` in `scenes/terrain_test.tscn`. The gate's other rows switch
things OFF to find what costs; these switch better-looking options ON, one at a time, each against
a baseline taken just before it, with a picture of each (`user://dev/mine_adds_*.png`).

- `--gpu-size=2560x1440` the size drawn, `--gpu-cave` the cave view too
- `--gpu-settle=S` waits S seconds first, so a longer view has streamed in
- `--gpu-base` the baseline only
- Contact shadows have a row only if `override.cfg` holds `[rendering]`
  `lights_and_shadows/contact_shadow/enabled=true`.

### 2.1 What each option costs

2560x1440 at the default render scale (0.75), editor closed, no other windowed run at the start.
GPU ms added:

| Option | On foot | 25 m up | "Cave" view | Looks |
|---|---|---|---|---|
| (baseline, total GPU) | 1.96 | 1.61 | 3.13 | |
| Render scale 0.75 -> 1 | +0.60 | +0.14 | +1.74 | sharper everywhere |
| MSAA 2x | +0.50 | +0.31 | +1.18 | |
| MSAA 4x | +0.65 | +0.30 | +0.62 | |
| TAA | +0.85 | +0.37 | +0.86 | |
| Shadow quality 2 | +0.70 | +0.01 | +0.53 | |
| Shadow quality 3 | +1.17 | +0.17 | +1.11 | |
| Sun shadows to 250 m, 4 cascades | +0.11 | -0.06 | -0.33 | little: the ground does not cast |
| Contact shadows (4.8) | +0.53 | +0.13 | +0.16 | grainy, stippled edges round bricks |
| SSAO + SSIL | +0.76 | +0.53 | +0.60 | bricks sit on each other; the best cheap gain |
| SDFGI | +1.55 | +1.35 | +2.03 | strong: real shade under and between bricks |
| Volumetric fog | +0.42 | +0.08 | +0.11 | flat grey at this density; needs tuning |

Read these with care:
- One run. Differences under ~0.3 ms are noise (two rows are negative).
- In the on-foot view the world was still streaming in: draws rose from 360 to 530 during the rows.
  Each row has its own baseline, so the differences hold better than the totals.
- The "cave" view ended up **under water**, so its picture says nothing about cave lighting.
- The card's clock was not logged for this run. In the runs of 2.2 it was, and was near full.

### 2.1b The picture options at 1360x768 (step 1, 2026-12-22)

`--gate=looks` (`tools/shots/looks_gate.gd`): six views under each option, and `--looks-time` for the
cost. At 1360x768, the player's screen; two runs, editor closed, agreeing within 0.3 ms (other test
runs started during the second). Total GPU ms:

| Option | Land | Hut | Wood, 40 cm |
|---|---|---|---|
| Default until 2026-12-23: scale 0.75 (FSR 1), FXAA | 1.6 | 1.6 | 1.7 |
| Scale 1, FXAA | 1.7 | 1.7 | 1.7 |
| Scale 1, FXAA, SSAO + SSIL | 2.1 | 2.1 | 2.3 |
| Scale 1, MSAA 4x, no FXAA, SSAO + SSIL | 2.4 | 2.4 | 2.4 |
| Scale 1.4, FXAA, SSAO + SSIL | 2.8 | 2.8 | 3.1 |
| **Scale 1.4, MSAA 2x, no FXAA, SSAO + SSIL: the default since** | 3.1 | 2.9 | 3.1 |
| the same with the 2K brick textures | 3.0 | 2.9 | 3.1 |

- 0.75 with FSR 1's sharpening is the worst looking: halos and broken lines along brick edges.
- FXAA softens the bricks' edges and print lines. MSAA 4x alone leaves the trunks and leaves speckled.
- 2K textures cost no time (~120 MB of video memory) but are hard to see even at 40 cm.
- 3D Resolution Cap (1080 lines) holds 1.4 down on a bigger screen.
- New defaults against the old, 2026-12-23 (one run each; test runs of other chats started during some):
  a cave room 5.5 ms of GPU against 2.6. `big_city --stress --buildings=150` at 720p, two runs each:
  60 fps on average either way, GPU in the worst frames 5-8 ms against 2-7; its slow frames (18 and 47
  over 33 ms, against 17 and 32) are the CPU's, mostly the city's own work.
- Not covered: shimmer in motion.

### 2.2 What a longer view costs

Same size and render scale, standing still, 8-20 s after loading. Alone on the
machine with the card at 1950-1965 MHz, except the two 2.15 km rows (see below). GPU ms / main thread's draw ms:

| Setting | On foot | 25 m up | Draws on foot | Video memory |
|---|---|---|---|---|
| Today (trees 180 m, ground 717 m Medium, 4 detail tiles) | 2.19 / 1.80 | 1.53 / 1.49 | 490 | 666 MB |
| Today, again at the end | 2.19 / 1.81 | 1.53 / 1.49 | 490 | 665 MB |
| Trees to 420 m (642 -> 4,008) | 2.28 / 1.93 | 1.67 / 1.61 | 530 | 668 MB |
| Trees to 717 m (12,337) | 2.42 / 2.03 | 1.84 / 1.62 | 540 | 668 MB |
| Far ground at High | 2.32 / 1.89 | 1.67 / 1.51 | 490 | 687 MB |
| Far ground to 2.15 km, Medium | 2.21 / 2.53 | 1.85 / 3.44 | 600 | 672 MB |
| Far ground to 2.15 km, High | 2.43 / 2.04 | 1.81 / 1.90 | 590 | 702 MB |
| 8 detail tiles (~90 m) | 2.59 / 2.21 | 1.91 / 2.21 | 660 | 823 MB |
| **All of it** (trees 717 m, 2.15 km High, 8 tiles) | **3.12 / 2.75** | **2.55 / 2.40** | 790 | 868 MB |

(The first run's 25 m draw time was 3.37; the repeat's is shown. Both 2.15 km rows
started while another windowed run was going, and in the Medium one the card's clock moved between
1545 and 1965 MHz: its draw times are too high, as High cannot be cheaper than Medium. The
"all of it" row, which includes that distance, ran alone.)

- **Everything at once costs about 1 ms of GPU and 1 ms of main thread**, and 200 MB.
- **Trees change the view most and cost least**: +0.2 ms for nineteen times as many. The bare
  brown plain past 180 m becomes a wooded one.
- Pictures show two faults that more distance does not fix: the far ground's **colours come in big
  rectangles**, and **rivers have saw-tooth edges** past ~180 m. High detail halves both. F4 is
  where they go away.

**Walking** (`--gate=stop --walk`: 15 s at 6 m/s, two runs of each, alone on the machine, 1280x720
window, capped at 60 fps):

| | Main thread, mean | 99th | Frames over 25 ms, of 900 | Worst frame |
|---|---|---|---|---|
| Today | 2.46, 2.53 ms | 7.9, 7.2 ms | 1, 0 | 34.8, 21.1 ms |
| All of it | 3.16, 3.23 ms | 8.3, 8.1 ms | 1, 1 | 28.8, 28.3 ms |

Both hold 60 fps. The one cost seen: full-detail tiles not yet built ahead of the player average 3.4
instead of 0.9 (of 400 and 144), because 8 detail tiles is twice the baking.

**Not measured:** loading time, flying fast, a long session's memory, a busy fight, or a weaker card.

## 3. What other games do, and what we take

Read from their source on 2026-12-22, for the ideas only. **None of their code can be used here**:

| Project | Licence | |
|---|---|---|
| Voxy | "All rights reserved. Do not redistribute." | ideas only |
| Sodium | Polyform Shield 1.0.0 (not open source) | ideas only |
| Distant Horizons (core) | LGPL v3 | ideas only: linking it would bind our library |
| meshoptimizer | MIT | usable |
| Godot voxel module (Zylann) | MIT | usable; the planets already use it |

### 3.1 Voxy (far view, GPU driven)

- The world is kept as **sections of 32 cells a side at 5 levels**, each level's cells twice as
  wide as the one before.
- **One coarse cell from eight**: the most opaque of the eight wins, and among equals the topmost.
  Air only if all eight are air. So a thin roof or a wall survives into the distance instead of
  averaging away.
- **A face is 8 bytes**: place, size (up to 16 x 16 cells), direction, block, biome and light.
- **Level chosen by size on screen**: a section is swapped for its eight children when it covers
  more than a set number of pixels. Not by distance.
- The GPU walks that tree each frame: frustum and depth culling, a list of what to draw, and a
  list of sections it wants but does not have. Those are then loaded.

### 3.2 Distant Horizons (far view, CPU built)

- The world is kept as **columns**: for each x, z a list of runs from top to bottom, not a full
  3D grid. 64 x 64 columns a section, in a quadtree.
- It is **stored with the world**, so land that was visited is there at once next time, and it
  remembers how far each column has been generated.
- Data and drawn meshes are separate: the columns are the truth, and the mesh is made from them.

### 3.3 Sodium (near view, few draws)

- Sections are grouped in **regions of 8 x 4 x 8** which share buffers and draw in one batch.
- **Faces are sorted by direction**, and a section's faces that point away from the camera are not
  sent at all.
- A vertex is 20 bytes.
- Caves are skipped by a search through the air between sections (we have this: cave sight,
  TerrainVisibility.md).

### 3.4 What fits us

| Idea | From | Use here | Step |
|---|---|---|---|
| Detail by pixels, not metres | Voxy, virtual-mesh | far rings, tree cards, near bricks: right at any resolution and zoom | F2 |
| Edits kept in the far view | both | a small far record for tiles a player changed | F3 |
| "Topmost solid wins" when coarsening | Voxy | how that record is made coarser | F3 |
| Columns of runs, saved with the world | Distant Horizons | the format of that record | F3 |
| Very small far geometry | Voxy (8 bytes a face) | heights in a texture on one shared grid (ours is ~184 bytes a cell) | F4 |
| Many pieces in one draw | Sodium | fewer, larger near and far nodes: Godot has no multi-draw for ordinary meshes | F5 |
| The GPU picks what to draw | Voxy | only for instanced things (section 8.2) | later |

## 4. The far view

### 4.1 What ends where today

| What | Ends at | Set by |
|---|---|---|
| Real bevelled bricks | 12 m | brick overlay |
| Full-detail ground | ~45 m (4 tiles) | World view `detail_tiles`, up to 8 |
| Sun shadows | ~49 m | `_apply_shadow_reach`; the ground itself casts none |
| Real brick trees, then cards | 25 m, then ~180 m | `TREE_NEAR_M`, `tree_reach` |
| Blocky, brick-exact far ground | ~180 m | first ring, `TerrainCoarse.FIRST` |
| Smooth far ground | ~717 m (64 tiles) | World view `far_tiles`, up to 192 (~2.1 km) |
| Floating islands | ~450 m | `TerrainFarIslands` |
| Generated buildings (facades) | 2,000 m | `MineBuildingsFar.RANGE_M` |

A tile is 32 studs, 11.2 m.

**Edits vanish at ~180 m.** Past the first ring a block's heights come from the noise alone
(`far_plain_top`), so a quarry, a dug hill or a player's own tower is not there from afar. Only
generated buildings have a far drawing.

### 4.2 Steps

Each is its own merge, measured with the pass in section 2 and with `--gate=stop --walk` (hitches).

**F1: done, 2026-12-22** (World view's View distance: Far, the new default, or
Low, the old one; MineWorld.md 22). Two clean runs of Low, one of Far (the other Far loads ran beside
other work): generating 1.4-1.6 s Low, 1.7 s Far, as loading waits for the nearest 4 tiles only; the
rest fills in during play, ground by 5.6 s and trees by 14 s. Fast flight, two runs each: worst frame
132-164 ms Low, 172-186 Far, 4 and 5-6 frames over 33 ms of 900. Water still runs to 67 m only
(MineWater.md 6). The original step:

**F1. Raise the limits (small).** Use what is there. Suggested for this PC, by 2.2: trees to 717 m,
the far ground to 2.15 km at High, 8 detail tiles; about 1 ms each of GPU and main thread. If one
has to go, the 8 detail tiles: they are the dearest. Check loading time and fast flight first. Keep a "Low" that is today's
setting, for weaker PCs. The user chose the 180 m tree reach on the old PC (2026-11-28), so the
new default is theirs to pick from pictures.

**F2. Detail by pixels (medium).** One rule for every ring: the size of an error in metres, over
its distance, times the pixels per radian. It gives the ring distances from the window's height,
the render scale and the field of view. The city already does the zoom half of this (`lod_zoom`);
the mine world and `ImpostorLod` (`near_range`, in metres) do not. Without it, the switch from
real tree to card is twice as visible at 1440p as at 720p.

**F3. The far view remembers edits (medium to large).** A small record for each tile a player
changed: columns of runs with a colour, coarsened by Voxy's rule, saved with the world.
`build_coarse_plain` asks it before the noise. Unchanged tiles stay noise and cost nothing. Player
builds then show at any distance, where today only generated ones do.

**F4. The far ground as textures (medium to large).** Today each far cell has four vertices of its
own at ~40 bytes and six indices: ~184 bytes. Instead: one shared grid mesh, with heights and
colours in textures and the vertex shader placing the points. About 8 bytes a cell. Moving the far
ground becomes a texture write, not new meshes, which is where its hitches have come from. This is
what makes 2 km and more at finer steps cheap, and finer steps are what cure the colour rectangles and
the saw-tooth rivers (2.2). Overhangs do not fit a height map: islands and
cliffs keep their own meshes.

**F5. Fewer draws (medium).** The CPU half of drawing is the larger cost now. Find what the ~500
draws on foot are (`--gate=gpu` rows), and join what can be joined: far tiles past the full-detail
ring, water tiles, island tiles.

**F6. Blocky further out (medium).** The first ring that is brick-exact ends at ~180 m because its
samples were slow (3 s of loading, and a 350 ms stall when it moved: TerrainGen2.md 22, 28.3).
With F2 choosing by pixels and the bakes spread over frames, take it to where a brick step is
about two pixels.

**F7. Far shadows (with section 5).** Hills shading valleys, from the far heights in F4: a short
march toward the sun in the far ground's shader. No shadow map reaches that far.

## 5. The cell grid on the GPU

Teardown keeps one bit a voxel for the whole level (about 3504 x 200 x 3000 voxels in 262 MB, with
two coarser copies) and traces sun and lamp shadows, ambient occlusion, reflections and fog
through it. When something breaks, it rewrites small boxes of it.

**Why it fits here.** The ground is already cells. The sky light pass already decides which are
opaque and how lit each is, on a worker, and re-does only what an edit reaches (MineWorld.md 18).
The grid only needs sending to the GPU, and nothing is read back (WhereWorkRuns.md's rule).

**What it fixes.**
- The ground casts no sun shadow at all, because the shadow map drew grain on every brick top
  (MineWorld.md 11). A traced shadow has no such grain if it starts one cell off the surface.
- Light is worked out separately for the ground, falling pieces, items and studs, and water still
  gets no lava light (MineWorldNext.md 5). They would all read one grid.
- Coloured light: lava, lamps and crystals each their own colour.

**Size.** One light cell is a stud by a course (0.35 x 0.42 x 0.35 m).

| Grid | Covers | Memory |
|---|---|---|
| Solid or not, 1 bit: 512 x 256 x 512 | 179 x 108 x 179 m | 8 MB (+1 MB of coarser copies) |
| Light, 4 bytes (sky + colour): 256 x 128 x 256 | 90 x 54 x 90 m | 32 MB |

It follows the player by wrapping round, so moving rewrites only the edge that came in.

### Steps

**G1. The grid and its upload (medium).** Bits from the bake, written into a `Texture3DRD` by a
compute shader from a small buffer, box by box. (Godot's own `ImageTexture3D.update` sends the
whole texture each time.) A debug view that draws the grid over the world. **Gate:** grid equals
cells after 1,000 random edits; the main thread under 0.2 ms a frame while walking and digging.

**G2. Sun shadow from the ground (medium).** The terrain, brick and item shaders march toward the
sun through the grid. Start with hard, cell-sized shadows, no noise and no blur. **Gate:** pictures
at morning and noon, no grain on tops; under 1 ms at 1440p.

**G3. One light for everything (medium).** The light grid replaces the per-object levels
(`MineSkyLit`), the studs' and the water's. Then colour. **Gate:** the cave pictures match today's
where today's are right; a lava cave's pool glows.

**G4. Ambient occlusion and light shafts (medium).** A few short rays a pixel, or a few grid reads.
Shafts through Godot's volumetric fog with a `fog` shader that reads the grid.

**Risks.** One ray a pixel is noisy and needs a blur over frames, so begin with exact cell shadows.
Slopes, wedges and curves are not cells: the shadow of a slope is a staircase until a finer grid.
Loose pieces and creatures are not in the grid and keep the shadow map.

## 6. HDDAGI, and SDFGI again

**HDDAGI** is a rewrite of SDFGI for Godot: it traces blocks instead of a distance field, updates
only what changed, leaks less light and uses less memory (by its author's account).

State on 2026-12-22 ([pull request 119869](https://github.com/godotengine/godot/pull/119869)):
- **Not merged**, no release planned ("4.x"), and it conflicts with today's Godot.
- Its branch is 11 commits on a **4.7 beta** from May 2026; no commit since June.
- Known faults: wrong occlusion under DirectX 12 (we use Vulkan), brightness jumps at 50-70 %
  height in some views, errors at start on some Linux drivers.

**So trying it means building Godot from that branch.** Our C++ library accepts Godot 4.6 and up
(`brick.gdextension`), so it should load there without porting the branch to 4.8. Scripts that use
anything new in 4.8 would fail; that is the first thing to find out.

**H1. SDFGI in the mine world (small, first).** It is in the engine already, and the pictures are
good outdoors: real shade between bricks and a blue sky fill. Look at what failed on planets
(rooms orange, windows black: Lighting.md 7), at digging (how late does light follow?), at a real
cave, and at walking (does it pop?). If it holds, offer it in Options as High.

**H2. HDDAGI trial (medium; time-boxed to a day).** Build the branch into its own folder, away from
`C:\Tools\Godot`. Run a copy of the project in a worktree with it. Same views, same measurements
as H1, side by side. **Gate to go on:** clearly better than SDFGI in caves and at brick scale, and
no more than 1 ms dearer. If it wins, there is a second question for the user: carrying our own
Godot build (every worktree, every export, every engine update), or waiting for the merge.

**How it sits beside section 5.** They do different jobs. The grid gives exact shadows, cave
darkness and lamp light at brick size, updated the frame a brick breaks. SDFGI/HDDAGI gives
bounced colour and soft sky light. One thing to settle in H1: our ground writes its own ambient
occlusion from the sky light (`AO`), and GI on top of it could darken twice.

## 7. Textures

**Godot 4.8's texture streaming does not reach our bricks.** It works on one new type,
`StreamedTexture2D`, a plain 2D texture. All nine brick and print textures are texture **arrays**
bound as global shader values, and 4.8 has no streamed array type (checked in the engine's class
list and source). It is also off by default and needs a restart to turn on.

**It is not needed yet either.** The brick textures are 42 MB. The whole mine world holds ~665 MB
of video memory (textures ~255 MB) of this card's 8 GB.

What to do instead:
- **T1. Sharper bricks now (small).** The sets were halved to 1K on 2026-12-01 to save memory on
  the old PC. Back at 2K they are ~165 MB; at 4K about 660 MB. Offer it as a Texture Quality option:
  High 2K, Low 1K. Look at close-ups first: 2K only shows within ~0.5 m of a surface.
- **T2. Streaming later (medium).** Worth it when there are many more materials, 4K sets, or a
  target card with 4 GB. The way in: each set as its own `StreamedTexture2D` instead of a slice.
  That is 30-odd textures in one shader, so test the limit and the cost first.
- Large single textures added later (posters, terrain overlays, characters) can use the new import
  type straight away.

## 8. Later, and why

### 8.1 Brickadia's collision: one shape for a whole build

Brickadia gives each build **one** collision shape with an index of its bricks inside (Reference/
brick-games.md 2.1). An edit changes the index, not the physics body, and very large builds stay
cheap. The user likes it.

- Ours is one body per band of a building, and per 16 x 16-stud region of ground. A hit rebuilds
  the ones it touched.
- When last measured (old PC, 2026-11) that was **0.4 ms of a 25.9 ms worst tick** in a big
  collapse, so it was not what made collapses slow. **C1: measure it again here**, on the biggest
  builds and on ground being dug, before building anything.
- It needs a custom shape in the physics engine (Jolt), which Godot does not open to extensions.
  It would mean our own Godot build. **If H2 ends with us carrying one, this becomes possible at
  the same time**; decide the two together.
- Without that: smaller bands near damage, and our own grid walk for shots and sight lines instead
  of physics rays (the AI does this already).

### 8.2 GPU culling -- to try, after sections 4-6

GpuOffload.md lists it as not in the engine, and for ordinary meshes that still holds. For
**instanced** things we can now build it ourselves: a MultiMesh can be made with an indirect draw buffer, and a compute shader can write
how many instances to draw (`multimesh_allocate_data(..., use_indirect)`,
`multimesh_get_command_buffer_rd_rid`; checked in 4.8's class list and source, not yet tried).

- **Try on:** tree cards, then studs, tufts and pebbles, then a building's boxes.
- **Expected:** less CPU, because `ImpostorSet.update` stops sorting and repacking near and far
  each time the player moves. Little GPU gain at today's 2-3 ms.
- **When:** once F1 and F2 have put many more trees out there. That is what would make it pay.

### 8.3 Hardware ray tracing

Godot 4.8 opens it to scripts (`RenderingDevice.raytracing_*`) and this card has it. It needs an
RTX-class card from every player and a structure rebuilt as bricks break, so it could only ever be
an extra. The cell grid does the same jobs on any card. Look again when Godot draws with it itself.

### 8.4 Nanite-style geometry

Not for bricks: they repeat (instancing covers it) and keep changing (its cluster tree is built
once, ahead of time). Two of its ideas are taken: detail by pixels (F2), and simplifying within a
set error, with meshoptimizer, for guns, creatures and other odd shapes made in code.

### 8.5 Ultimate Imposters (Godot add-on, $4.98)

Not needed: `ImpostorBaker` and `ImpostorLod` do the same and also handle damage. It has animated
impostors, which we decided against (a few mechs are cheaper as low-poly meshes). One idea to keep:
cards cut to the picture's outline, for less overdraw in forests.

### 8.6 Small extras

- **Physics queries without garbage:** 4.8 adds versions that fill a result you keep
  (`intersect_ray_into`). Godot says over 10x faster in some cases. About 82 calls in `scripts/`
  use the old kind; change the ones that run every tick.
- **Tracers:** 4.8's `Trail3D` could draw them. No gun barrel sets one today.
- **Sharper brick waves:** *Sink My Bricks* finds each brick's height by undoing the wave's
  sideways push, so crests are sharp and bricks stay in their columns (Reference/brick-games.md 1.1).
- **Old limits to re-check**, all set for the Legion Go: render scale 0.75, shadow quality Low,
  MSAA off, Medium far detail, 12 m of real bricks.

## 9. Order

| # | Step | Size | Needs |
|---|---|---|---|
| 1 | F1 raise the limits; render scale 1.4, MSAA 2x and SSAO + SSIL as defaults: **done 2026-12-23** (2.1b). T1 2K textures: not taken, too little to see | small | |
| 2 | H1 SDFGI in the mine world | small | |
| 3 | F2 detail by pixels | medium | |
| 4 | G1, G2 the cell grid and sun shadows from it | large | |
| 5 | H2 HDDAGI trial | medium | H1 to compare with; a Godot source build |
| 6 | F3 edits seen from afar | medium-large | |
| 7 | G3, G4 one light for everything, light shafts | medium | G1 |
| 8 | F4, F5, F7 far ground as textures, fewer draws, far shadows | large | F2 |
| 9 | C1 measure collision, then decide with H2 | small | |
| 10 | F6 blocky further out; GPU culling | medium | F2, F4 |

Areas (CLAUDE.md): nearly all of it is Terrain and water. T1 is Build mode's, and C1 touches the
shared city code. Section 5's shader reads touch the brick shaders, so tell Build mode first.

## 10. Sources

- Voxy: [source](https://github.com/MCRcortex/voxy) (`Mipper`, `WorldEngine`, `quad_format.glsl`,
  `traversal_dev.comp`). Sodium: [source](https://github.com/CaffeineMC/sodium) (`RenderRegion`,
  `CompactChunkVertex`, `DefaultChunkRenderer`). Distant Horizons:
  [core source](https://gitlab.com/distant-horizons-team/distant-horizons-core) (`FullDataSourceV2`).
- Teardown: [frame breakdown](https://juandiegomontoya.github.io/teardown_breakdown.html),
  [one-frame teardown](https://acko.net/blog/teardown-frame-teardown/).
- Godot: [4.8 release](https://godotengine.org/releases/4.8/), texture streaming
  [113429](https://github.com/godotengine/godot/pull/113429), HDDAGI
  [119869](https://github.com/godotengine/godot/pull/119869).
- [webgpu-virtual-mesh](https://github.com/ericflo/webgpu-virtual-mesh) (Apache 2.0),
  [Ultimate Imposters](https://choco-ted.itch.io/ultimate-imposters),
  [meshoptimizer](https://github.com/zeux/meshoptimizer).
- Ours: Lighting.md, TerrainVisibility.md, GpuOffload.md, WhereWorkRuns.md,
  MineWorld.md 11 and 18, TerrainGen2.md 22, Reference/brick-games.md.
