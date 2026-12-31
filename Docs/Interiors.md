# Interiors, items and visibility

Design note, and now partly a description. Extends [Plan.md](Plan.md) §4.2 (three layers, only the
last is LOD'd) to the things inside buildings, which is where the object count actually explodes.

**Built: §1-§5, in first pass -- portal test and seeded spill included.** `scripts/rooms/room.gd`, `scripts/rooms/room_manifest.gd` and the room
half of `BuildingRegistry`: rooms generated from the recipe, contents generated from
`(building seed, room id)`, activation by proximity and by damage volume, a diff that survives
deactivation, and §5.2's analytic resolve for a room that fell over.

**Superseded 2026-10-08 (§8, stage 4 in §8.12).** How a room's contents come to be on screen is §8
now: drawn a group of storeys at a time, by distance; a thing is where its floor is; what is hit
becomes bricks, that piece alone. Activation by walking up to a room, the drawn and fake drawings,
the spill, the write-off and the analytic resolve (§3's per-room visibility, §4.1, §5.1, §5.2 and
Scale.md §4.1's rungs) are **removed**, with their gates. §1-§7 below are kept as the argument that
led here; where they describe those, they describe history. What stands from them: rooms and
manifests from the recipe and a seed (§2), the diff (§3), furniture weighing nothing in the solve
(§3.1), bricks riding the piece they stand on (§4.2), an untouched room costing nothing (§5.4), and
a room's openings, which the squad AI reads. `tools/probes/interior_probe.gd` passes 87 checks,
`tools/probes/interior_group_probe.gd` 33, `-- --groups --big` 23.

**Not built:** occlusion (§3's `OccluderInstance3D`), item behaviours beyond being brick, and
§5.3's audio rule, which needs audio. The portal test IS built, and it turns out to need no doors
and no windows: a generated building has neither, so every opening in the city is a hole somebody
blew, which falls out of the damage record exactly as §3 said it would -- and means the test costs
nothing until a wall is broken.

One thing the implementation settled that this document argued the other way. §9.2 of
[BuildMode.md](BuildMode.md) wanted fixtures *decorative* -- no load path, crumbling on their own --
and said "the same should be true of a chair". It is not. A fixture with a body of its own turned
out to be a staircase a collapsing building landed on and stopped, and then a staircase left
standing in the rubble of the building it was fixed to; the answer was to build it out of the host's
own bricks. **A chair is the same: it is a small cluster of blocks in the building's grid.** That
makes it destructible, spillable and able to ride a falling floor for free, which is §4.2's
requirement, and it answers §7 question 3 -- yes, items are brick.

---

## 1. The problem is worse than buildings

A building is one recipe. A building with rooms holds *contents*, and contents are the thing that
multiplies: 5000 buildings × 20 rooms × 15 objects is **1.5 million items**. Spawned as nodes that
is not a budget question, it is an instant crash.

But the same answer works, because it is the same shape of problem:

| Layer | Holds | Cost |
|---|---|---|
| **Truth** | a seeded **manifest** — what is in this room, as a list of (item type, slot) | bytes, generated from the room seed on demand |
| **Materialisation** | actual objects | only for rooms that can currently be seen or entered |
| **Presentation** | meshes, collision, physics | by distance, as everything else |

A room nobody has looked into has **no objects at all** — not hidden ones, not culled ones. It has a
seed. That is the same trick as parametric-until-touched, applied one level down.

---

## 2. Rooms come from the recipe, not from authoring

The building recipe already generates walls by rule. It generates **rooms** the same way: floor
plates, internal partitions, door and window openings. A room is then a named volume in the
building's local grid:

```
Room = { id, bounds (grid AABB), kind, seed, openings[] }
```

`kind` (kitchen, office, stairwell, storeroom) drives the manifest generator, so what you find in a
room is consistent with what the room is. `seed` is derived from `(building seed, room id)`, which
makes the contents **reproducible without being stored** — the same room always holds the same
things, and nothing has to be written down until a player changes it.

Only a *changed* room needs a record, and the record is a diff: this item was taken, that one moved.
Same pattern as the building damage record, same reason.

---

## 3. Visibility is per room, not per item

Testing a million items against a frustum is the wrong question. Test **rooms**, and rooms are
cheap because they are few and they are volumes.

- A room is **active** if the player is inside it, or can see into it through an opening.
- Openings are the portals: doors, windows, and — importantly — **holes blown in the walls**.
  A destroyed wall is a new opening, which falls out of the damage record for free.
  > **Built, and windows had to come first.** For a while every opening in the city was a hole
  > somebody had blown, because a generated building had none — so this test could not fire on an
  > intact building, and a room could be walked into but never seen into. `TowerRecipe` cuts
  > windows into every storey now (Status.md, "Windows, so the portal test has something to be a
  > test of"), and the scan reports one box per APERTURE rather than one per side, because the
  > bounding box of two windows is centred on the pier between them and the ray aimed at it always
  > hit brickwork.
- Activating a room materialises its manifest; deactivating frees the objects and keeps the diff.
- Hysteresis on the transition, so standing in a doorway does not thrash.

This is portal/cell visibility, and it suits brick buildings unusually well: the rooms are
axis-aligned boxes on a grid, so the portal test is integer work, not geometry.

**Occlusion is then nearly free.** Godot's `OccluderInstance3D` is render-only and safe at every LOD
(Reference/reddawn.md §9), so the building shell occludes its own interior and the room system
decides what exists at all.

---

### 3.1 What is in a room is not what holds it up ✅ **built**

A room's contents are **blocks in the building's own chunk**, and they are marked
`Block::decorative`. The role changes two things and nothing else: a decorative block weighs
nothing in `solve_stress`, and it is left out of the centre of mass and the support footprint in
`check_stability`. Everything else is deliberately identical — same grid, same occupancy, same
bake, same collision, same damage record — so it is grounded through whatever it rests on, and it
is still in the list `check_stability` hands to `split_island`, which is §4.2 for free.

That is the third answer to a question BuildMode §9.2 got wrong twice on the unit rather than on
the idea. A "decorative" **frame**, with a chunk and a body of its own, gave a building that landed
on its own staircase; moving it to a layer nothing structural could touch gave a staircase left
standing in the rubble. The unit is the **block**.

The workshop authors it. `I` switches between STRUCTURE and INTERIOR and everything else about
placing a brick is the same in both; the recipe carries one bit per block (v4) and the city reads
it back. Nothing about a brick's shape or position could have inferred this — a table built out of
wall bricks is a table, and only its author knows.

**Grounding goes into a room's contents and never back out of them.** The role takes a block out
of the load and out of the balance test; for a while it left the connectivity graph alone, and that
was not a limitation but a bug — grounding is reachability, so a chair was a perfectly good step on
the path and a section that should have come down hung off the table standing in it. Two directed
rules fix it: grounding never leaves a decorative block for a structural one, and a decorative block
is reached only from BELOW. Structure keeps the old rule and needs it — undercut a wall and its
weight travels sideways to the corners that still stand — but furniture has no such story, and
without the second rule a chair still touching a wall floated after its floor had gone.

**And the role is what lets a room be the streaming unit.** A decorative block is outside the
chunk's face bake and outside the building's collision body, so opening a room touches neither: it
lays its bricks, adds them to the building's own small furniture body, and redraws a MultiMesh over
the furniture's blocks alone. **0.9 ms on a 50,000-brick, 4,000-room tower**, against 224.7 ms when
a chair invalidated the building's bake. Measured in `--interiors --big`; Status.md, "What a room
costs, and the two whole-building bills inside it".

---

## 4. What happens to the contents when the building comes down

Three cases, and the middle one is the interesting one.

**The room survives.** Nothing happens. Its objects are where they were.

**The room is destroyed.** Its objects should not survive intact — but they should not simply
vanish either, because the player watched a building fall and expects to find what was in it.

**The room is cut in half.** Objects on the standing side stay; objects on the falling side go with
the island.

### 4.1 Spill the manifest, do not randomise it ✅ **built**

The obvious implementation is to delete the contents and scatter random debris. **Seeded spill is
better and costs the same**: when a room is destroyed, run its manifest and spawn *those* items into
the rubble volume, in a damaged state.

- A kitchen spills kitchen things. A storeroom spills crates.
- Looting wreckage becomes meaningful rather than a slot machine — the building you flattened had
  contents, and you can still find them.
- It is **free**, because the manifest was already the cheap representation. Nothing extra is stored.
- It is deterministic, which matters for co-op and for saves (Plan D9).

Cap it with the same degradation ladder as debris: spill the N most valuable or most visible items
in full, represent the rest as generic rubble, and let distance and budget decide N.

> **As built.** A room open when the building fell needs nothing -- its contents are already bricks
> in the chunk that becomes the island. A shut one is marked `spilled` and **nothing is built until
> somebody arrives** (§5.1), at which point the manifest runs into the wreck: each item against the
> face that is now the floor (§5.2), a third of its bricks killed from the room's seed, four items
> in full and the rest written off. There is no generic-rubble item yet, so "the rest" means gone
> rather than reduced — the honest version of the same trade.

### 4.2 Items ride the island, not the world

A detached island is already a chunk with its own transform (Plan §4.2). Objects on a falling piece
of floor should be **parented to that island's body**, so they travel with it and land with it —
then spill when it hits. Anything else reads as furniture hanging in mid-air where a room used to be.

---

## 5. Activation, and where things are after a collapse

§3 said *when* a room activates. This says **why**, because the three reasons are not the same
urgency and conflating them is what makes a collapse either expensive or wrong.

| Trigger | What it is | When | Layer |
|---|---|---|---|
| **Compromised** | the room's bounds intersect a damage or collapse volume | **immediately, whether or not anyone can see it** | truth |
| **Visible** | the portal test reaches it | when it happens | presentation |
| **Proximate** | player inside or adjacent | when it happens | presentation |

That split is [Plan §4.4](Plan.md)'s, unchanged: *apply at truth level immediately, promote
presentation only if somebody can see it.* A compromised room has to resolve now because its
contents are part of what the collapse **does**. A merely visible room only has to look right.

### 5.1 Compromised rooms spawn so their contents can be thrown clear

This is the case that earns immediate activation, and it is worth the cost: a room in the path of a
collapse materialises its manifest, parents its objects to the island holding that piece of floor
(§4.2), and lets them ride it down — so a kitchen in a toppling building throws its contents out of
the hole instead of quietly deleting them.

**Budget it exactly as everything else is budgeted.** A twelve-building collapse can compromise
hundreds of rooms in one tick, and [Status](Status.md) records the worst tick at 949 ms before
structure work was budgeted. So: rooms near the camera spawn full contents; distant ones write
**spilled** into the diff and resolve analytically (§5.2) if anybody ever arrives. §4.1's
N-most-valuable cap is the same lever, applied here.

### 5.2 A room that fell while nobody was looking: resolve, do not simulate

The hard case, and the one that decides whether deferred interiors feel honest. A building topples.
Room R was never materialised. Ten minutes later a player walks up to the wreckage and R activates.
Its contents must **already** be where a collapse would have put them.

**A — analytic resolve. The default.** A room is an axis-aligned box in building-local space, and the
island holding it has a known world transform. Snap world-down into the room's local frame and take
the nearest of six — **the operation `set_chunk_gravity` already performs**, and exact for a section
lying on a face. That names the room's *new floor*. Place each item against that face at its
authored position projected onto it, with a seeded yaw and a small seeded offset.

No physics, no settling frames, deterministic, instant, and it replicates for free. Nobody can tell
whether a chair tumbled into that corner or was put there.

**B — spawn and settle, hidden.** Spawn at authored local positions under the island's real
transform, let Jolt settle them, reveal when quiet. More faithful, and it costs real time.

> Note what B cannot be. Godot's `PhysicsServer3D` exposes `space_create` and `space_set_active` but
> **no public per-space step**, so there is no isolated, time-accelerated settle to hide this in. B
> means spawning into the *real* space over real frames with the objects hidden — more expensive and
> less deterministic than A, and visible if the player is already looking in.

**C — resolve at collapse time** and store the result. Correct, and it pays the cost at the worst
possible moment: during the collapse, for rooms nobody may ever enter.

**A by default; B behind a budget for the room the player is actually standing in; C never.**
Whichever runs, the answer is written into the room diff, so the second visit is identical to the
first — which is the same reason the damage record exists.

### 5.3 Deferred events are silent

A room resolving ten minutes after the collapse must make no noise. The rule that gets this right
everywhere, not just here:

> **Audio belongs to the event, not to the presentation of the event.**

The crash happened when the building fell. Materialising its consequences later is replaying
history, not causing it. The same rule already covers debris meshes arriving one to three ticks late
(Status, "Presentation lags the world by a few ticks"), and it is what stops deferred work from
sounding like a bug.

The corollary matters as much: a **compromised** room activating during a live collapse *is*
concurrent with its event, so it is audible, and should be. The test is not "was this spawned late"
but "is the event happening now".

### 5.4 What an uncompromised room costs: nothing

Worth stating plainly, because it is the entire point. A room that was never in a damage volume and
that nobody has approached has **no objects, no bodies, no meshes and no diff**. It has a seed. The
building around it collapsing does not change that until something asks.

---

## 6. Why this does not need a new system

Everything above is the existing architecture applied one level down:

| Buildings | Interiors |
|---|---|
| recipe → blocks on damage | room seed → items on visibility |
| damage record survives de-materialisation | item diff survives de-activation |
| a blown wall is a hole in the mesh | a blown wall is a **new portal** |
| islands carry bricks | islands carry the furniture standing on them |
| debris settles into rubble | contents spill into the same rubble |

The one genuinely new piece is the **room graph and its portal test**, and that is a small,
integer, grid-aligned problem.

---

## 6.1 The rung that is missing — see [Scale.md](Scale.md)

A room here is either nothing or fully laid brick. What it wants in between is a **drawn** rung:
instanced boxes at the manifest's own positions, one collider per item, no blocks in the chunk at
all — promoted to real blocks only when something damages it or the player is close enough to touch
it. [Docs/Scale.md](Scale.md) sets that out against what shipped destruction systems do, and it is
the largest single cost still on the table.

## 7. Open questions

1. ~~**Does a room's manifest depend on damage state?**~~ **Answered in §5.2: already-spilled**, by
   analytic resolve rather than simulation. Cheaper, deterministic, and indistinguishable. Built:
   `RoomManifest.down_axis` snaps world-down into the room's frame and takes the nearest of six, and
   `resolved_cell` puts each item against that face.
2. ~~**How far does "can see into" reach?**~~ **Answered: 70 m, plus a view cone.** A room is opened
   by an opening that is inside the cap, within 20 degrees or so of where the player is looking, and
   reachable by a ray that gets to the middle of the hole. The coarse impostor for far interiors is
   still open, but at 70 m a room is a few pixels of dark and nothing has asked for one.
3. ~~**Do items connect to the brick grid?**~~ **Answered: yes, and it was the cheap option rather
   than the expensive one.** An item is a handful of blocks laid into the HOST's chunk -- three
   blocks for a crate, five for a table -- so it is destructible, meshed, collided, rideable and
   spillable by paths that already existed. A chair with a body of its own would have needed all
   five of those written again. What it costs is that a room's contents only exist while the
   building holds bricks, which is what §1's ladder wanted anyway.
4. **Multiplayer**: seeded manifests are deterministic, so two clients agree without syncing
   contents. The diff is what replicates. Same shape as the damage record.

---

## 8. Simplification (2026-10-05) — all five stages built (§8.8–8.13); the only interior drawing since 2026-10-08

**Why.** In play the biggest remaining problems are furniture and small things drawn where nothing
holds them: pieces left hanging when a section falls, a table standing inside wreckage, items popping
in. The cause is the number of separate systems, each with its own range, its own per-room and
per-storey visibility rule, and its own way of noticing that a floor has gone:

| Today | Range | Notices a lost floor by |
|---|---|---|
| real rung (room laid as decorative bricks) | `ROOM_REACH` / blast | being bricks |
| drawn rung (instanced boxes + FIXTURE collision) | `ROOM_RANGE` 40 / `ROOM_SLEEP_RANGE` 58, storey span | `_recheck_drawn` |
| fake rung (unlit, window-only) | `ROOM_VIEW_RANGE` 70, outer rooms only, portal test | rebuild passes; `hide_inside` |
| furniture of a chunk (`FurnitureMesh.attach`) | wherever the chunk is drawn | redraw on change |
| spilled / written-off / wreck rooms | when somebody arrives | §5.2 resolve |
| loot and items (`ImpostorItems`) | 12 m mesh, 150 m card | not at all |

Each fix so far (2026-10-03/04) patched one of these. The user's direction: one simple rule.

### 8.1 Two kinds of thing, by size

* **Interior pieces** — desks, tables, chairs, beds, shelves: `BuildRecipe.Role.INTERIOR`.
  **Seen from a distance**, through windows and holes.
* **Items** — cups, books, guns, ammo, powerups: `Role.DETAIL` and the loot (`ImpostorItems`).
  **Only up close.**

### 8.2 One drawing per storey group, by distance only (the choosing replaced by rooms: �8.15)

> **Decided 2026-10-06 (user):** not one drawing for a whole building. The buildings the game wants
> are too big for that: one buffer rebuilt for one shot, and the top of a tower drawn because the
> player stands at its foot. The unit is a **group of storeys**: a few floors together
> (`InteriorGroups.GROUP_STOREYS`, four at most, fewer where a floor has so many rooms that a group
> would pass `GROUP_PIECES`; a building shorter than that is one group). Each group has its own
> interior drawing and item drawing, comes and goes by ITS distance, and is rebuilt alone when
> something in it changes. Everything below reads "building" as "storey group".
>
> Measured 2026-10-06 (the numbers this note first gave were wrong): the tallest tower in the big
> city is 41 storeys and the widest floor is 6 rooms -- 8 to 13 interior pieces a storey, 26 to 40
> boxes. So every building today takes four storeys to a group, and the 41-storey tower is 11
> groups of about 130 boxes each.

A storey group of a building that is bricks has **one interior drawing** (all its pieces, every
room in it) and **one item drawing** (all its items). No per-room, outer-room or portal rules decide
what is drawn; only the group's distance does:

* interior pieces shown inside `INTERIOR_RANGE` (~100 m — the shell's painted windows take over past
  it, as today; **60 m since 2026-10-19**, with painted windows on a building in bricks too --
  [DestructionLod.md](DestructionLod.md) §5.2);
* items shown inside `ITEM_RANGE` (~20 m);
* **no pop**: both fade in and out over a band with the same screen-door dither the impostor ladder
  uses (`ImpostorLod._fading`), so nothing appears or vanishes in one frame. Loot gets the same fade at
  its cull edge.

Collision (cover) for interior pieces only near the player (one box per piece), as now.

### 8.3 What holds a piece: its floor bricks, nothing else

Each piece records the block ids it stands on. One index, block id -> pieces, answers every "the
floor went" case the five systems above answered separately:

* the bricks leave as a **piece** (a section falls): the furniture on them moves to that piece's
  drawing and **rides it down**;
* the bricks are **destroyed**: the furniture on them is gone (debris particles), recorded in the
  room's diff as today (`room.gone`);
* a **landing piece** occupies a piece's space: crushed, as `_crush_drawn` does now.

### 8.4 Shot: the piece becomes bricks, only that piece

A blast or a bullet that reaches an interior piece lays **that piece** into the chunk as decorative
bricks (the code that lays a room today, for one item), and from then on it is ordinary brick
destruction. No room is ever laid whole; no proximity opens a room.

### 8.5 Authored furniture fits as it is

Workshop room templates and items already come in as pieces (connected clusters, `RoomTemplates`).
A piece's drawing is its parts; later an authored piece can be drawn by its own instanced mesh
(`RecipeMesh` + an `ImpostorLod`-style set per kind) without changing §8.2-8.4. A player build's own
furniture is bricks in its chunk already and only needs the same distance fades.

### 8.6 What goes

The drawn, fake and real rungs and their ranges, `_recheck_drawn`, `_sync_fake`/fake rebuild passes,
`hide_inside`, room activation by `ROOM_REACH` and storey span, the window portal test for interiors,
compromise-lays-the-room, spill/write-off/wreck resolve for contents (a fallen building's pieces ride
it, §8.3). Rooms themselves stay: kinds, seeds, manifests, the diff, and the room graph the AI uses.
Probes whose checks measure the removed rungs (`--rooms`, `interior_probe`, parts of
`collapse_probe` "fake", `--drawn`) are rewritten against §8.2-8.4 in the same change.

### 8.7 Stages

1. Interior drawing per building + item drawing + dither fades (§8.2), beside the old rungs, switch
   between them; screenshots before/after.
2. Support index: ride / destroyed / crushed (§8.3).
3. Shot piece becomes bricks (§8.4).
4. Remove the old rungs and their tests (§8.6).
5. Loot fade at the cull edge.

### 8.8 Stage 1 as built (2026-10-06)

`scripts/rooms/interior_groups.gd` (the groups, what each holds, how it is drawn),
`shaders/interior_group.gdshader` (the fades), `CityScene._stream_groups` (who is near what, and the
collision). **The default since 2026-10-07** (user: "interior seems to be working correctly at all
ranges ... we should make storey groups default"). Until stage 4 (§8.12) there was a switch back to
the rungs -- `group_interiors`, F6 in play, `-- --rungs` -- and the rungs' own tests selected them;
both went with the rungs, and the table below is the comparison that was made while both existed.

| | The rungs | Storey groups |
|---|---|---|
| unit | a room | up to four storeys |
| seen from | 40 m on the player's storey (drawn); 70 m, whole building (fake) | 100 m, each group by its own distance |
| at the edge | on or off in a frame | each piece dithers out over the last 15 m |
| shading | lit when drawn, flat when faked: a room changes as it crosses | lit inside 30 m, ramping to the fake's flat shade by 60 m |
| collision | drawn rooms | the group at the player's height, inside 40 m |
| a shot | the building's fake is worked out again | the groups at the shot's height |
| walking up to a room | lays it as bricks at 1.5 m | nothing: it is drawn, with its boxes |

What differs from §8.2 as written, and why:

* **Each piece fades by its own distance**, not the group by one distance: the group decides what is
  BUILT (inside `INTERIOR_RANGE`, kept `RELEASE` past it), the shader what SHOWS. A group is then
  always built and dropped with nothing of it visible, and no uniform is updated as the camera moves.
* **Items** are the `DETAIL` parts only (`RoomManifest.draw_items` returns them as `details`),
  inside `ITEM_RANGE` 20 m. There is no authored item with a DETAIL part in the repository today, so
  the item drawing is empty in a generated city; `interior_group_probe` makes one to test it. Loot
  is stage 5.
* ~~A blast still lays the whole room it reaches~~ -- stage 3, §8.11: it lays the pieces it
  reaches, each on its own.
* **Whose floor has gone**: see §8.9 (stage 2). Stage 1 walked the groups at that height a pass
  later and hid what stood in a leaving section; both went with stage 2.

Checks: `tools/probes/interior_group_probe.gd` (20: the cut, one drawing per group, the clock, a change
reaching one group and not the rest, DETAIL apart), and the scene's gate `city.tscn -- --groups --big`
(17: ranges, the rungs silent, collision, a shot, a falling section, nothing made in a building
coming apart), which writes `shots/interior_rungs_{14,50,92}.png` beside
`shots/interior_groups_{14,50,92}.png`. From the gate, on the 41-storey tower: the rungs draw 1,406
boxes out to 70-85 m and none past it; the groups draw the same 1,406 from 14 m and 990 of them (the
five groups in range) from 92 m; 956 rooms worked out and 67 drawings put up over the whole pass in
40 ms, the slowest drawing 0.3 ms once the shader is warm (`InteriorGroups.warm`; 16-19 ms the first
time without it).

`group_interiors` on also passes `--wreck`, `--breaklag --big`, `--play` and `--big --shot` (the log
replays into the same structure). `--jam --big` passed four runs of five with it on; the fifth
left one 12-brick piece resting on a 121-brick one that was still creeping. With it off it passed
three of three. Too few runs to tie the one failure to the switch or clear it: pieces do not
collide with furniture boxes (`Layers.FIXTURE`), but the pass's budgets are wall-clock and no two
runs cut the same pieces (20-24 came loose). Worth ten runs each way before the switch goes on.

Found on the way: `CityScene._mid_collapse` (CollapseNext 1.8) did not hold a building that had
been hit and not yet solved -- one tick -- and a group was made in a tower already cut through. It
does now, for the rungs as well.

### 8.9 Stage 2 as built (2026-10-06): what holds a piece is the bricks under it

§8.3, without its index. `InteriorGroups.check_floors(building, y_lo, y_hi)` asks every piece of the
shown groups between two heights whether a brick is still under it (`RoomManifest.item_supported`,
the rule a piece has always been placed by). A storey group is thirty or forty pieces, so that is
a few dozen grid reads -- **0.2 ms a call** in the gate, a whole collapse's worth in 4-5 ms -- where
an index of block id -> pieces would be looked up once for every brick that left, and a section is
thousands of bricks. It is asked at the two places bricks stop being there:

* **`CityScene._disable`**, the one door every destroyed brick of a standing building goes through
  (a blast's are flushed there once a tick): a piece with nothing under it is out of its room's
  record and out of both drawings **that tick**, its rows scaled to nothing where they are. Nothing
  is worked out again and no other group is touched.
* **the detach** in the solve loop, once a section has left: the pieces it carried are drawn **on the
  section** (`_groups_floor_went`: their rows taken into the section's own space, under the
  section's node) and **ride it down**. They are a drawing, as they were in the building: they hold
  nothing and nothing lands on them. They are taken off when the section lands, settles or breaks
  up (`_groups_tend_riders`); the room's record has had them gone since they left.
* **crushed**: `_crush_drawn`, as for the rungs, over the rooms of the groups a landing piece reaches.

A change nobody can place (`_mark_dirty` with no height) still has every group walk its rooms
(`InteriorGroups.touch`), a couple of milliseconds a pass; `interior_group_probe` checks the walk and
the asking agree. `hide_inside` for groups, and its check, went: the asking replaces it.

Not done here: a piece whose floor is DESTROYED just goes -- no debris particles (crumbs are cut
from bricks, `IslandManager._add_crumbs`, and a drawn piece has none). Stage 3 makes a shot piece
bricks, which gives it debris for free.

Checks: `interior_group_probe` 22; `-- --groups --big` 19 -- on the 41-storey tower cut at its
ninth storey, 350 pieces lost their floors, 347 rode a section, none was left drawn over a floor
that had gone on any tick, and none was still drawn once its section had landed.

### 8.10 A collapsed building is not empty (2026-10-07): an item is where its floor is

The user's report with the groups on: interiors right at every range, **but a collapsed building
stays empty**. It did, three ways: what rode a section was taken off when the section landed; a
tower that toppled whole dropped its groups the tick it began to lean; and a collapse nobody was
near enough to have drawn left nothing to ride at all.

One rule now covers the building and everything that comes off it: **an item is on the chunk that
holds most of its floor** (`RoomManifest.item_floor_share` > 0.5 -- more than half, so a floor
cracked under a table leaves the table on the bigger part and never on both).

* **The standing building**: its storey groups draw the items whose floor is mostly in its chunk
  (`draw_items(..., own = true)`), and write nothing off. An item not there is not gone -- it may
  be on a piece.
* **A piece of it** (`InteriorGroups.piece_work`): the same question asked of the PIECE's chunk.
  A split keeps every block's cell, so the building's manifest reads straight onto the piece: the
  items whose floor the piece holds, drawn in the piece's own space under the piece's own node.
  Whichever way up it came to rest, and whether or not anybody watched it fall.
* **Which pieces** (`CityScene._stream_pieces`) is the user's rule for wreckage (CollapseNext 1.8):
  nothing until somebody is within the range a standing interior is drawn at; nothing new on a
  piece still moving; `PIECE_INTERIOR_BLOCKS` (24) bricks or more. A drawing is worked out again
  when the piece's bricks change, and goes with the piece.
* **On the way down** the riders of §8.9 carry what was being drawn, and now stay until the piece
  has a drawing of its own (or breaks up). A tower that goes over whole takes every box with it
  (`_topple`: the piece it becomes is the same chunk).
* **Written off** (`Room.gone`) is for what was destroyed: crushed, or blasted. Not for floors
  that left. `BuildingRegistry.floors_decide` keeps laying a room, blasting its place in the
  building, and a piece falling through that place, from writing off what is lying on a piece
  somewhere else -- each of those did, and the last showed up as a wreck drawing ten boxes it
  should not have had.

It was still a drawing: it held nothing, nothing landed on it, and a piece on its side had its
furniture standing out of the wall its floor had become. **Since 2026-10-19 it is bricks (§8.14).** **Not covered:** a piece the piece cap
has put to sleep is a stand-in with no chunk to ask, so it carries nothing until it wakes; and a
landing piece does not crush what another piece carries.

Checks: `interior_group_probe` 28 (the top of a tower split off: the building stops drawing 112
boxes and the piece draws exactly those 112, in its own space); `-- --groups --big` 22 (the
wreckage of a cut tower has its interior, each drawing is what its own chunk gives when asked
afresh, none is made on a piece still moving; a tower toppled whole carries every box it was
drawing, and its wreckage has its interior).

### 8.11 Stage 3 as built (2026-10-08): a piece that is hit becomes bricks, alone

§8.4. With the storey groups, a blast or a bullet no longer lays a room. It lays **the pieces it
reaches**, one at a time, and nothing else:

* `BuildingRegistry.compromise_items(building, point, radius, watched)` measures the blast against
  each piece's own box (`RoomManifest.item_box`) -- not the room's -- and `lay_item` puts that piece
  into the building's chunk as decorative bricks: the code that laid a room, for one item. It is
  marked in `Room.laid` and no drawing shows it again; what the blast then does to it is ordinary
  brick destruction, and a table with two legs shot off is the bricks that are left.
* The rest of the room, and of the storey group, goes on being a drawing: the group redraws the
  one room, without that piece, the same tick (`_groups_rooms_moved`).
* Its bricks get a collision box each on the building's furniture body (`_add_item_shapes`), which
  go as the bricks do (`_disable`); the piece's own one-box-a-piece cover goes with the redraw.
* Nobody near enough to see (the camera past 60 m, as before): the pieces inside the blast are
  written off and nothing is laid. Before, that was every piece in every room the blast's radius
  touched.
* Only where it stands: a piece whose floor is on a fallen part of the building is not in the
  building to be hit (`item_floor_share`); what a blast does to wreckage it does to the wreckage's
  bricks, and the drawing on that piece follows its floor (§8.10).
* When the building gives its bricks back (`dematerialise` -> `_unlay_all`), a laid piece with a
  brick destroyed is written off, and one nothing touched is a drawing again.

`Room.active`, `open_rooms`, the reach that opened a room by walking up to it and
`compromise_rooms` were the rungs', and went with them in stage 4 (§8.12).

Checks: `interior_group_probe` 34 (a blast at one piece of a three-piece room lays that piece's
3 bricks and no other; the room draws 9 boxes where it drew 12; unseen, the piece is written off
and nothing is laid; bricks given back, the damaged one is gone and the untouched one is drawn
again), `-- --groups --big` 24 (a blast at a piece in the city makes it bricks and lays no room;
the rest of its storeys are still drawn).

**Not done:** a drawn piece on WRECKAGE is not laid when the wreckage is hit -- it follows its
floor's bricks and goes when they do. Debris particles for a written-off piece are still missing.

### 8.12 Stage 4 as built (2026-10-08): the rungs are gone, and their tests with them

§8.6. There is one way an interior is drawn now, and no switch.

**Removed from the game**
* `CityScene`: the room streaming pass and everything it drove -- opening a room by reach
  (`_open_room`, `_close_room`, `_demote_room`), the drawn rung (`_sync_drawn`, `_recheck_drawn`,
  `_drop_drawn`), the fake rung (`_stream_fake`, `_sync_fake`, `_drop_fake`), the spill into wreckage,
  their ranges and budgets (`ROOM_REACH`, `ROOM_VIEW_RANGE`, `SPILL_RANGE`, ...), `spill_interiors`,
  and the switch itself: `group_interiors`, **F6**, `-- --rungs`, `-- --group-interiors`. About
  1,800 lines. `_stream_groups` is the interior pass.
* `BuildingRegistry`: `activate_room`, `deactivate_room`, `draw_room`, `undraw_room`,
  `compromise_rooms`, `mark_rooms_spilled`, `write_off_rooms`, `spill_room`, and `floors_decide` --
  what it guarded is the only rule now: nothing is written off for having no floor *here*.
* `Room`: `active`, `drawn` and its buffers, the fake's cache, `outer`, `hit`, `spilled`. A room is
  its box, kind, seed, manifest, `gone`, `laid` and its openings.
* `RoomManifest`: `down_axis`, `resolved_cell` (§5.2's resolve), `item_supported`; `draw_items`
  draws by floor share always. `FurnitureMesh`: `attach_drawn`, `attach_fake`, `hide_inside`.
  `shaders/fake_interior.gdshader`.

**Kept:** rooms, kinds, seeds and manifests; the diff; `openings_of` and `rooms_in_range` (the squad
AI's room graph, `scripts/ai/squad/city_rooms.gd`); `lay_item` / `compromise_items` (§8.11);
`ROOM_RANGE`, `ROOM_SLEEP_RANGE` and `ROOM_STOREY_SPAN`, which are the range of the groups'
collision boxes; `_crush_drawn`; `hold_interiors_mid_collapse`.

**Tests: what went, and why**
* `-- --interiors` and `-- --interior-audit` (scene passes): they timed opening a room as bricks
  three ways, and walked a tower counting rooms opened, drawn, faked and spilled at each stage.
  Nothing they counted exists.
* `-- --rooms` (the rungs' gate, 39 checks): room by room it asked for drawn where near, bricks
  where touched, faked behind a window, written off under a topple. Removed. **`-- --rooms` now
  runs the `--groups` gate**, because other docs and habits use that name for "the interiors gate"
  and a flag that silently did nothing would read as a pass. Its three checks of a room's
  *openings* (windows, one window not two merged, a blown hole) are still wanted -- the AI reads
  them -- and are in `interior_probe` now, headless.
* `tools/fakehide_probe.gd`: `FurnitureMesh.hide_inside`, which hid faked furniture in a section
  the tick it left. The groups' answer to the same bug is `check_floors` (§8.9), checked by
  `interior_group_probe` and the gate.
* `interior_probe`: the sections on activation, the drawn rung, the analytic resolve and the spill
  went; in their place the same claims about what replaced them -- a piece laid alone, a drawing
  with no brick laid that is exactly the bricks it becomes, nothing drawn or laid without a floor
  and **nothing written off for it**, the diff across giving the bricks back, a blast laying what
  it reaches, a laid piece riding the wreck and not drawn twice. 87 checks.
* `interior_group_probe`: one check, "a room laid as bricks leaves its group's drawing", which laid
  a whole room -- no longer possible. The piece-at-a-time form of it is `_check_shot`. 33 checks.
* `collapse_probe`: "fake" is now "interior" (a building's drawing follows its structure: a floor
  blown out with nobody near, given back, rebuilt, nothing drawn over air); "crushdrawn" drops its
  piece on a storey group's furniture; "farrules" (`far_rules_probe`) asks that no storey group is
  made in a building coming apart -- with the rule and, the same case, without -- and that nothing
  new is drawn on wreckage still moving. Same counts as before: 62 and 9.

**2026-10-14:** a drawn piece on wreckage a blast reaches, and one wreckage crushes, now breaks
into its parts as crumbs as it is written off ([CollapseNext.md](CollapseNext.md) §0, item 9).
**Still not done (before that):** a drawn piece on wreckage is not laid when the wreckage is hit; debris
particles for a written-off piece; pieces the cap has put to sleep carry no interior.

### 8.13 Stage 5 as built (2026-10-08): loot fades out before its range

§8.2's last line. Loot on the ground is on the impostor ladder (`ImpostorItems`,
[Impostors.md](Impostors.md) §8.3): the mesh inside 12 m, a card to 150 m, nothing past it -- and
at 150 m the card went in one frame. Now a card **dithers away over the last 25 m** before its
kind's range (`ImpostorItems.CULL_FADE`; never more than half of what lies between the kind's two
ranges), with the screen-door noise the mesh-to-card band and the storey groups use, so a copy that
is culled has nothing left on screen to vanish, and one coming into range starts from nothing.

* `shaders/impostor.gdshader`: `lod_cull`, `lod_cull_band`. Off by default.
* `ImpostorLod.set_cull_fade(metres)`: opt-in a set. **Trees and the city's instanced builds do not
  ask for it** and draw as they did; their ranges are another area's to choose.
* `ImpostorItems.kind` / `kind_from_node` ask for it for every kind.

**What this changes in the game today: nothing you can see.** No scene has an `ImpostorItems`
node -- the loot range draws each gun's own model at any distance, and nothing drops loot in the
city -- so there is no cull edge yet for loot to pop at. This is the rule in place for when there
is one. Putting an `ImpostorItems` in a scene is still the weapons area's call (Impostors.md §8.3).

**Not covered:** a rolled gun's own model swaps for its card at 12 m in one frame (the card is a
picture of that model, so it is a small step; a dither there needs the fade in the gun's own
materials). Until a kind's bake lands, a mesh kind's far tier is the mesh itself and goes at the
range in one frame -- a few frames, once per kind.

Checks: `tools/probes/impostor_probe.gd` 30 (through a long lens: the card whole short of the band, less
of it at each step through, about half at half way, under a tenth of it left at the range, culled
past it). Writes `shots/impostor_cull_fade.png`.

Found on the way: that probe's camera was physics-interpolated, like everything in the project, in
a scene that draws hundreds of frames a tick -- a picture taken four frames after the camera was
moved was taken from somewhere on the way there. It is what made its "a tree mid-band has no
holes" check fail some runs and pass others. The probe's camera is not interpolated now; the check
has passed every run since (five).

### 8.14 Wreckage furniture is bricks (2026-10-19)

The user, playing the big city: furniture "spawned in and floating in destroyed areas of a building",
"no collision", "cannot be destroyed", "disappears if [I] change a LOD level". All four were §8.10's
piece drawing doing what it was built to do: a drawing made only for a still piece within
`INTERIOR_RANGE` (so it appeared after the wreck settled), holding nothing and colliding with
nothing, broken only by `_break_piece_items` asking afresh what a blast reached, and dropped with
every other drawing past `INTERIOR_RANGE` + `RELEASE`.

Now, when `_stream_pieces` picks a piece (the same rule: still, near, `PIECE_INTERIOR_BLOCKS` or
more), `InteriorGroups.piece_work` **lays** its items into the piece's chunk as decorative bricks
(`BuildingRegistry.lay_item_into`, §8.4's laying for one item, into any chunk) and the city rebuilds
the piece once (`IslandManager.rebuild_chunk`: mesh, collision, its furniture drawing). From then on
it is the piece's own bricks: drawn with them, solid, broken by a blast as bricks are, and there at
every distance and after the piece sleeps and wakes. `room.laid` is set, so neither the building nor
a later piece of it lays or draws it again; it is not in the building's `laid_rooms` (its blocks are
the piece's, and go where its bricks go).

On a piece lying on its side, the furniture is still on its floor, which is now a wall: snapped on, as
LEGO is (the brick attachment rule). `--lodbreak`'s floating count reads those as floating (it looks
straight down): 143-214 parts per tower after this, all "laid", where it was 243-321 "piece" before.

Where another piece of wreckage lies in the room, what would stand inside it is left out, before it is
drawn or solid (`IslandManager.clear_laid`, 2026-12-30; `crush_probe`).

What went: `_break_piece_items` and `items_broken_on_wreckage` (a blast breaks bricks itself).
Riders (§8.9) still carry the drawing down and are taken off once the piece's furniture is laid.

Checks: `interior_group_probe` 33 (the cut tower's top: the 37 items that left the building are
laid on the piece, 112 bricks, each on the piece's floors, none twice, kept when the record goes);
`-- --groups --big` 24 (still pieces carry their furniture as bricks, none left only drawn, no
rider on a piece that has its own; a blast at furniture on wreckage breaks its bricks).

### 8.15 The unit chosen is a room, by where the player looks (2026-11-14)

The user, playing after bands became a box a brick (2026-11-13): lag as interiors spawned, whole
floors popping in at once, windows flashing as the camera moved; "limit the amount of rooms that can
be spawned in at once to just a few near the player and like one or two that are in the players
view ... prioritize the room near the center of the screen ... spawn room objects then fade away the
window screen". The plan and the reading of the old code: [HandoffRooms.md](HandoffRooms.md).

A storey group is still what is DRAWN (two MultiMeshes, �8.2), but what is CHOSEN is a room
(`RoomStreaming`, `scripts/rooms/room_streaming.gd`), and a group's drawings hold only the rows of its
rooms that are up (`Group.held`; a group with none is dropped):

* **near**: the room the camera is in and the rooms of its storey, nearest first; out of doors the
  nearest rooms within `NEAR_RANGE` (20 m) with a window or a hole facing the camera. Up to 6. Only
  these get collision boxes (`Group.cover_mask`), not every group within `ROOM_RANGE` -- and a room
  that is up with a pawn standing in it (`CityScene._all_pawns`);
* **view**: then the best 2 by view -- angle from the middle of the screen first, then distance --
  of the rooms with an opening facing the camera within `INTERIOR_RANGE`;
* **8 up at once** (user, 2026-11-14: 8, 2 by view); a room that drops out of the choice stays up
  3 s while the cap allows (user: about 3 s), so glancing away and back does not respawn it;
* an empty room is not picked by view (its painted window already shows an empty room); a near
  one is, so its window goes before the player flies in through it.

**Spawn, then fade the window, by time.** Each pane carries the room behind it (`CUSTOM0`, written by
`BuildingShell.window_arrays` from `RoomManifest.room_in`); the building's pane node carries up to 12
rooms being faded (six `vec4` instance uniforms, `shaders/window_interior.gdshader`). Once a room's
rows are on screen (`Group.on_screen`, set by `attach`) its panes fade out over 0.3 s; given back,
they fade in first and its rows go after. The old `near_hide` (panes dithered out between 45 and 60 m
by distance) and the pieces' distance dither inside the range are gone: both moved with the camera,
which was the flashing. Pieces now fade only past `PIECE_FADE_RANGE` (87 m, farther than any room is
kept); items keep their 20 m fade, the LOD inside a room.

**On the tick's clock.** Working out, putting a group on screen (`attach`) and handing out collision
take their turn from `TickClock` (a group at a time, collision 1 ms after the first change), and the
panes' hang waits a pass when the clock is out (`CityDrawing.PANES_MS`).

Checks: `-- --groups --big` (its per-range checks were "every group within 60 m drawn": now the rooms
up are no more than 8, each drawn with its window faded out, none drawn that is not up, the view picks
the facing rooms nearest the middle of the screen, collision for the near rooms only; looking away the
view rooms stay up 3 s and their windows fade back in through several steps before their rows go);
`interior_group_probe` (pieces fade only past where a room is kept).

Measured 2026-11-14 (editor closed, no other Godot running, each run started under 78 C, order
alternated, none held back; `heat_sum.py` after each). `--shot` keeps its camera far from rooms, so
it says little about spawning; it does say what the choosing costs:

| run | frames over 33 ms | `st_rooms` mean per tick |
|---|---|---|
| `city.tscn -- --big --shot`, before | 8, 5 | 0.095 ms |
| the same, rooms | 6, 5 | 0.184, 0.172 ms |
| `big_city.tscn -- --shot`, before | 10 | 0.099 ms |
| the same, rooms | 5, 8, 3 | 0.193, 0.194, 0.177 ms |

Slow frames: no change past noise. `st_rooms` is about 0.08 ms a tick more: the choosing scans
every room in range (0.36-0.38 ms a pass, every fourth tick, worst 1.6 ms), less a still camera,
which reuses its last choice for up to 0.5 s (`STILL_M`, `STILL_DOT`, `RESCAN_MS`). The `--groups`
gate's whole run: 357 rooms worked out, 30 drawings put up or refreshed, the slowest 0.19 ms.

**Flying in (2026-11-15).** The user: "way too often the furniture never spawns and the window never
goes away when I fly through the window and enter a room". `-- --roomfly --big` flies the camera in
through the windows of 14 rooms up a 41-storey tower that only residency promotes (storeys laid as
the camera comes near, as in play); 4 failed. Three causes: laying more storeys (`_lay_more`) made
the building "unsure" (bands rebuilding, a solve owed), which held every new room of a building
being flown round -- now a building never hit is never unsure; a room worked out before its storey
was laid drew nothing for good -- `_lay_more` now touches the groups and owes the panes, and no room
is chosen on a storey not laid; an empty room was never chosen, so its window never went -- a near
one is now. After: 14 of 14 up, window gone, every piece drawn, by the time the camera is inside.

**Sight, and a cheaper scan (2026-11-16).** A room is taken by view only if nothing but its own
building stands between the camera and the face of it nearest the camera (`_in_sight`, a ray,
`CityScene._sight_clear`; at most `SIGHT_RAYS` 8 a pass, an answer kept 1 s while the camera stays
within 2 m). The scan walks a building a storey group at a time and passes over a group out of range
or view whole; inside a group only the rooms on the outer faces the camera is outside of (lists made
once, `_lists_of`), the camera's storey inside, and in a building that was hit the rooms with holes;
candidates are kept sorted and short as they are found (`_keep_best`: 24 near, 16 by view).
`big_city.tscn -- --shot`: choosing 0.40 ms a pass with the rays (0.38 before them), st_rooms 0.172
ms a tick; the rays 1 ms all told over the run, 8 of 112 rooms hidden.

### 8.16 Items fall, furniture stays clicked on (2026-11-16)

The user: furniture should stay in place in a room while it is still joined to the floor or
wall, as real LEGO furniture is clicked to the building; **items are not joined to anything**,
so in a collapsed building they should end up on its floor -- or on a wall, if the building
lies on its side. (Spilling out of a piece while it falls stays deferred.)

§8.14 laid everything on a piece's floors as decorative bricks, items too, so on a piece on its
side a cup stood out of the wall its floor had become. Now:

- **Which bricks are loose.** `RoomManifest.build_item` marks an item's DETAIL parts
  `Block.loose` (`BrickWorld.set_blocks_loose`) when it lays them decorative. An asset tagged
  Item is DETAIL through and through (`RoomTemplates._parts_of`), and furniture has DETAIL only
  where it was authored so (a lamp on a desk) -- so items are loose and furniture is not, with
  its decorations loose. The built-in manifest's furniture (crates, tables, shelves...) has no
  DETAIL parts. `split_island` carries the mark, so items laid while the building stood (rooms
  streamed near the player) are still known as loose on the piece they ride down on.
- **When they fall.** When a piece at rest near the player has its rooms laid
  (`CityScene._stream_pieces` -> `_drop_loose_items`), its loose bricks come off it
  (`IslandCrumbs.drop_loose`): each straight down onto what is under it now. That is found in
  the piece's own grid first (`_cells_to_rest`: stepped a cell at a time along whichever of the
  piece's axes is down -- the desk under a cup, the wall a floor became), and only past the
  piece by the physics ray. Seen, as a crumb with no kick (a crumb's usual kick off the face
  would send an item through a wall); not seen, laid on the heap at once where it comes down --
  an item is not swept away unseen as debris is. Either way it leaves the piece's chunk, and the
  piece is rebuilt once (mesh, collision) with what its rooms laid.
- **Upright pieces** drop their items onto the floor or furniture they stood on: they do not
  move, but they are loose heap bricks now, and fall again if what they lie on goes.
- **Furniture** stays decorative bricks in the piece, joined to its floor (or wall): it goes
  with that, and only with that.

Checks: `tools/probes/loose_items_probe.gd` 11 -- a desk's item part loose and its furniture
part not; the mark rides into a piece; upright, the item stays on the desk (0.84 m); on its
side with nothing under it, down to the ground; on its side lying on its wall, onto the wall's
face (0.70 m), the desk still joined to the floor. `interior_group_probe` 33, `interior_probe`
87, `furnish_probe` 40, `world_furnish_probe` 31, `kit_furnish_probe` 4, `place_probe` 150 as
before.

Not covered: loot pickups (guns, ammo, powerups; their own system); items riding a piece while
it falls (they settle when it is at rest). The material colour and the mark across sleep and
saves: section 8.17.

### 8.17 What falls keeps its material, and sleep and saves keep the marks (2026-11-16)

Three gaps, the first two the user's:

- **Fallen bricks were drawn as plastic.** A crumb was coloured `get_filament_colour(colour
  byte)` -- for a wood or metal brick that byte picks one of its material's own colours, so the
  hue was wrong as well as the finish -- and the heap drew every brick in a flat
  `StandardMaterial3D`. Now a crumb takes `BrickWorld.get_block_rgba` (the colour its mesh
  carries: RGB through its material, material and grain in alpha). Crumbs come in one set per
  brick size **and material** (`IslandCrumbs.crumb_set(size, mat)`, the material from the
  colour's alpha, `mat_of`), and `crumb.gdshader` reads that set's material (`instance uniform
  crumb_mat`) against the brick tables it now includes -- roughness, sheen, metal; filament
  crumbs are as they were. The **heap** draws in the city's own brick material on the stand-in's
  box (face UVs for the seams and shaded bevel), so a brick lying in the rubble is wood, metal or
  stone as it was in the wall, PBR textures and all (`tools/shots/standin_shot.gd`: baked,
  stood in, and lying, side by side, matching).
- **Sleep forgot the mark -- and the materials.** A piece put to sleep is a `ChunkRecord`
  (`BrickWorld.capture_blocks`), which kept the furniture list but neither `Block.loose` nor any
  block's material: a wood piece that slept woke as plastic. The record now keeps `loose` (indices,
  as `decorative`) and `materials` ([index, material] pairs, the non-zero ones), restores both,
  and writes both to a save (`to_data` / `from_data`; older saves read as before).
- **Saves forgot them on furniture.** `AreaSnapshot.furniture_of` entries now carry the block's
  material and whether it is loose (a save from before reads as filament, clicked on).

Checks: `loose_items_probe` 18 (adds: a falling brick's colour carries its material, a filament's
says filament; two materials of one size are two crumb sets; a woken record keeps the loose item
and the desk's material; a saved record keeps both; a save's furniture says which is loose and
what it is made of). `heap_probe` 11, `dormant_probe` 33, `snapshot_probe` 48, `legacy_ids_probe`
4, `chip_probe` 21, `debris_probe` 29, `cap_probe` 19, `mesh_cells_probe` 15, `standin_probe` 15
as before. `blast_ring_probe` fails 2 of 19 ("it loses bricks, and the ones round the middle are
thrown", "and it stays where it lies") with and without this change: already failing on main.
