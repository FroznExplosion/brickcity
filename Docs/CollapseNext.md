# Collapse next — what is not done

The task list for destruction, collapse, pieces and their LOD: **what is not done, in the order
to do it**, with the evidence for each and how to tell it is fixed. What was built and why is in
[Collapse.md](Collapse.md) and [Status.md](Status.md) (the sections from "A break, then nothing for
a second" on); the user's priorities are the ones reported in play — lag on the first hit, a pause
before anything falls, things hanging in mid-air, things drawn that are not there.

Last updated **2026-12-30** (item 31). First written 2026-10-03; items keep their numbers, because commits
cite them ("CollapseNext.md 1.1"), and a finished one is struck, not removed.

**The test for a collapse rule (user, 2026-10-13): is that what a real brick model does?** The aim
is real LEGO breaking apart ([BrickFailure.md](BrickFailure.md)); a rule that is faster and wrong
by that test is not taken.

Gates and probes this area keeps green: `--breaklag`, `--jam`, `--drawn` (each also with `--big`),
`--wreck`, `--ring`, `--fixture`, `--walk`, `--dormant`, `--groups --big` (the interiors gate; `--rooms` is
its old name and runs it), `--view --big`, `big_city.tscn -- --far --buildings=150` (in the plain
city every building is inside the shell range and three of its checks have nothing to look
at); `tools/probes/collapse_probe.gd`,
`hang_probe.gd`, `solve_probe.gd`, `debris_probe.gd`, `snapshot_probe.gd`, `loopback_probe.gd`,
`float_probe.gd`, `cap_probe.gd`, `shell_probe.gd`, `interior_probe.gd`, `interior_group_probe.gd`,
`barrage_probe.gd`, `stud_strength_probe.gd`, `blast_ring_probe.gd`, `seam_probe.gd`, `push_probe.gd`,
`heap_probe.gd`, `crack_probe.gd`,
`stuck_probe.gd` (one collapse a run: a couple of dozen, `--big --pick=N`), `launch_probe.gd`,
`storey_probe.gd`,
`far_rules_probe.gd`, `shellhit_probe.gd` (the last three are sections of collapse_probe run in a city of their own). Timing passes (`--shot`,
`--stress`, `--big --shot`) only with the editor closed and no other chat running Godot.

---

## 0. Everything that is left, in one list (2026-10-13)

In the order to do it. Each line points at where the item is written up.

**Done 2026-10-13** (timed: §1.10)
1. ~~A loose piece is a rigid chunk~~ -- never stress-solved; it parts where a hit cuts it and
   where a landing snaps it. §1.10 (1).
2. ~~Wreckage at rest stays at rest when it is shot~~ -- woken only if the hit cut it in two or
   took what it rests on. §1.10 (2).

3. ~~Stud strength: try it stronger, then tune by feel~~ (user, 2026-10-13) -- four times what
   it was, and a slider in Options to move it. §1.10 (6).

4. ~~A blast loosens the ring round it instead of deleting it~~ -- the middle of a blast is
   gone and the ring round it is thrown out as crumbs; the structure and the log are what they
   were. §1.10 (3).

5. ~~A snap goes at the weakest seam near the contact, not the nearest storey line~~ -- a
   tower's piece now parts along a row of windows, its columns pulled off their feet. §1.10 (5).

6. ~~Things are pushed and bounce~~ -- a blast shoves the loose pieces it reaches (light ones
   thrown, heavy wreckage hardly moved), and loose bricks bounce before they settle; a slider in
   Options for each. §1.10 (4).

**Next, the brick model (§1.10)**: nothing left on this list.

**Left over from earlier lists**
7. ~~Single bricks spraying off pieces~~ (§1.3) -- checked 2026-10-14: the stress solve's
   spray went with item 1; a piece struck by another now peels a clump, not a spray of bricks;
   what is left comes from blasts and from bands (item 18).
8. ~~A queued blast in `--shot` hits pieces that came loose after it was fired~~ -- decided
   2026-10-14: let it, and leave the pass as it is (§3, last point).
9. Interiors ([Interiors.md](Interiors.md) §8.12-8.13): ~~furniture drawn on wreckage is not
   turned to bricks when the wreckage is hit; a written-off piece leaves no debris~~ -- **done
   2026-10-14: furniture breaks into its parts** (below). Left: pieces the cap has put to sleep
   carry no interior (far from everybody, by the cap's own rule); a rolled gun swaps to its card
   at 12 m in one frame (the weapons area's: the fade needs the gun's own materials).
   *Furniture breaks into its parts* (`CityScene._break_items`, `IslandManager.throw_rows`):
   furniture is drawn, not bricks, until somebody's blast lays it (Interiors.md 8.4) -- so
   wreckage coming down on it wrote it off and it was gone between one frame and the next, and a
   blast on the wreckage it stood on did nothing to it: it stood there whole while the bricks
   round it flew. Now each part of its drawing (palette bricks, as `RoomManifest.draw_items`
   lays them out) is thrown as a crumb of that size and colour from where it stood -- up to
   3 m/s from a blast, 1 m/s from under a piece -- as it is written off, and the piece's drawing
   is redone without it. A blast on wreckage takes the furniture it reaches before the bricks,
   judged on the floor it stood on. Drawn only, this machine's own, like every crumb; a write-off
   with nobody near (a blast at a building out of `ROOM_RANGE`) throws nothing anybody could see.
   *Tests:* `collapse_probe` "crushdrawn" (63: what was crushed broke into its parts), `--groups
   --big` (24: a blast at furniture drawn on wreckage breaks it, and it is drawn no more); the
   `--big --shot` report counts it ("furniture broken").
10. ~~Not looked at yet: how the new brick vehicles' crushing and the mechs' breaching sit with
    these rules~~ -- **looked at 2026-10-14: they go through the same doors.** A tank driven into
    bricks wears a row off its front (`Tank._crush`: twelve gun hits of `CRUSH_HP`, through
    `on_crush` = `on_structure_hit`); a mech punches (`Mech.punch_wall`: a blast of
    `PUNCH_RADIUS`) and fires its launcher at a breach; soldiers', flyers' and trucks' guns and
    the wave director's breaching blasts the same. Every one reaches `CityScene._blast` or
    `chip`, and so `_apply_blast`: the ring thrown (a tank's crushing knocks whole bricks off),
    pieces pushed by blasts and not by wear, furniture on wreckage broken, wreckage at rest left
    at rest unless cut or unsupported. Nothing to change. The one family with paths of its own
    is the disasters' (`DisasterContext`: `wake_near`, `_shear_building`, a lateral load), noted
    under 1.10 (2) and theirs to change.

**Proposed, the user's call** (17 and 18 asked for and done, 2026-10-15)
17. ~~Bricks that stay where they fall~~ -- **done 2026-10-15 (user: "17 please").** A crumb
    that comes to rest is laid in a heap (`scripts/destruction/brick_heap.gd`, `BrickHeap`): an instance in
    a MultiMesh that is written once and never moves, lying flat on one of its faces where it
    stopped -- not shrunk away a second and a half after it came loose. A hole has its bricks
    lying under it, thrown ones in the street, a broken table's parts on the floor.
    *How it lies:* on the face it came down on, weighed by how thin the brick is that way (by
    the angle alone, one in five stood on its end); on the floor its ray found, or on the brick
    already lying under its middle on that floor -- they pile, up to 1.3 m (`PILE_MAX`), past
    which it is taken to have slid off to the floor. Asked under all of a long brick rather than
    its middle, a heap at the foot of a wall grew into a stack up the wall.
    *How many:* a 32 m square of the city holds up to 400 of each brick size (`CELL_CAP`), the
    oldest overwritten; past the setting all told, the heaps laid in longest ago are swept first;
    a heap is not drawn past 140 m (`DRAW_RANGE`). **Options > Gameplay, "Bricks Left Lying
    (Developer)": 0 to 8,000, default 3,000; at 0 nothing is laid and crumbs shrink away as they
    did.** While bricks are kept, a crumb falls until it lands (6 s at most, `CRUMB_FALL_MAX_MS`)
    instead of shrinking at 1.4 s wherever it was.
    *What it lies on goes* (`IslandManager._heap_support_gone`): bricks a blast takes, a piece
    that moves or is removed (`support_gone`, `_wake_resting_on`), a group cut out of a building
    or a piece (`spawn`), a fire's or a disaster's wake (`wake_near`) -- the bricks lying on it,
    or up to 0.8 m over it, fall again as crumbs, their floor asked a couple of ticks on, when
    what went has gone from the physics too. Not those on the ground itself (`Layers.WORLD`, what
    the crumb's floor ray hit): handed back with the rest, the street's were thrown up 9,114 times
    in one barrage to land where they lay. **A piece that comes to rest on bricks lying there**
    clears them (`settle_now`, the piece's own box).
    Drawn only, like every crumb: nothing stands on it, hides behind it or picks it up, and it is
    this machine's own -- in no command and no save, so a load starts with the street swept.
    *Cost* (`barrage_probe`, three bursts on four towers, camera close): 11,068 laid, 36 us each
    -- 70 at first, most of it a height written under every stud a brick covered; under its
    middle half now -- and the crumbs' tick, laying included, 0.6 ms on average, 2.7 at the worst.
    In the barrage 2,262 were handed back to fall again and 4,724 cleared from under pieces.

    **Timed 2026-10-15** (`--big --shot`, three alternated pairs, heap off then on, no editor
    and no other Godot before or after any run, the chip let cool under 80 C before each; 85 C at
    the peak, never held back):

    | | frames mean, ms | of 906 over 33.3 ms | ticks over 25 ms |
    |---|---|---|---|
    | off | 18.3, 17.8, 17.3 -- **17.8** | 18, 24, 21 -- **21** | 12, 11, 7 |
    | on | 17.8, 17.7, 17.1 -- **17.5** | 26, 18, 14 -- **19** | 10, 7, 6 |

    Nothing to see -- and that pass leaves only 35-127 bricks lying, its blasts being far from
    its camera. **The worst case, measured on the renderer's own clock** (a window of nothing
    but the heap, 3,000 bricks of four sizes in 16 heaps all in view, a sun with shadows; two
    runs each): **3.8-3.9 ms of GPU a frame against 1.5 without them -- 2.4 ms for a full heap in
    view**, 1.7 ms with the heaps casting no shadow. It goes with how many are in view, so the
    slider bounds it: 1,500 is about half. A first try at this timing, the day before, found the
    display asleep and was not taken.
    *Tests:* `tools/probes/heap_probe.gd` 11 (a blast's ring comes down and stays, each brick flat, on
    the street or on a brick under it, still there eight seconds on; what they lay on goes and
    they lie again; a piece comes to rest on them; a full square overwrites its oldest; the cap
    sweeps the oldest heaps; not drawn past its range; at 0 nothing is laid); `blast_ring_probe`
    and `debris_probe` ask for what lies, not for what shrank away; `city.tscn -- --ring` writes
    `shots/city_ring_2.png`, the heap five seconds on.

18. ~~A piece long the other way tears a band of loose bricks when it snaps~~ -- **done
    2026-10-15 (user: "18"): it cracks along its bond.** Joints run along a piece's own Y only,
    so a slab or a wall lying flat, struck the long way, has no seam to part at; it tore a band
    across itself into loose bricks (`BrickWorld.separate_planes`), the most single bricks a
    landing made. Now each brick goes with the side its middle is on and the crack steps round
    them, as a snapped slab of bricks does:
    * `BrickWorld.crack_studs` counts, for each plane across the axis, the studs between bricks
      whose middles are on opposite sides of it; `IslandManager._weak_crack` picks the plane
      within 1.4 m (`CRACK_REACH`) of the blow that lets go of the fewest, nearer on ties.
    * The piece keeps it (`BrickIsland.cracks_x` / `cracks_z`) -- it is no joint flag -- and the
      split cuts the piece along it (`split_if_broken`, `BrickWorld.crack_components`, every
      pass until it has come apart). What leaves goes as a DETACH, like anything a piece sheds:
      no new command, and a client or a replay takes it as it is. A band recorded before replays
      as it was made.
    * A handful the crack cuts off from its own side but not from the brick across the crack it
      is clicked to (eight bricks or fewer, into a group of more) stays with that brick: a crack
      lets go of one side of a brick's joints, not all of them. Without it a plate held only by
      the brick across it came off on its own.
    *Counted* (`barrage_probe`): of 131 snaps, 77 cracked across and 3 tore a band (a seam asked
    for where there was none); single bricks off snaps across **241 -> 32-69 a run**, and most
    of those were joined to nothing before the crack -- across the split's passes, 154 such
    bricks loose already against 173 with the crack. A crack can still come out as nothing: one
    with no stud across any plane in reach does not snap.
**Timed 2026-10-15** (`--big --shot`, three alternated pairs, the band put back by a switch
    then the crack, no editor and no other Godot before or after any run; 81 C at the peak,
    never held back): frames **17.3 ms (17.4, 17.2, 17.3) against 17.2 (17.3, 17.2, 17.2)**, 16-17
    of 906 over 33.3 ms either way, ticks over 25 ms 6-8 against 3-8 -- nothing to choose; single
    bricks off landings in that pass 132, 233, 245 against 65, 69, 17.
    *Tests:* `tools/probes/crack_probe.gd` 9 (three bricks: the count, the side the one across them goes,
    one piece with no crack; a city slab lying flat: a crack and no band, the weakest plane in
    reach, split in two with nothing but what was loose already coming off on its own; a row
    side by side holds nothing across), and the list below.

**Hitches in a collapse** (after the list was done; the user's standing complaint is lag at a break)
19. ~~The pieces' heavy work all lands in one tick~~ -- **spread 2026-10-15.** The worst ticks of
    `--big --shot` (35-50 ms) were the pieces' tick (9-21 ms), spawning (5-13) and blasts on
    wreckage (6-9) together. In the pieces' tick, every merged rebuild that was due ran in the
    tick it fell due -- a 20,608-brick wreck's 2,626 boxes are 9.5 ms on their own -- and every
    finished mesh was handed to the renderer at once (5 ms). Now the rebuilds go oldest first
    while the tick's work budget lasts (`WORK_BUDGET_MS`), and one that has waited half a second
    past its turn goes whatever (`RESHAPE_OVERDUE_TICKS`); finished meshes go up to 3 ms a tick
    (`HARVEST_BUDGET_MS`). Three alternated pairs, quiet machine: **the worst pieces' tick 19.6-
    28.8 ms -> 13.0-15.6**; frames 17.3 -> 17.2 ms, of 906 over 33.3 ms 14-22 -> 11-18. The worst
    tick of all hardly moved (46.9-51.6 -> 41.5-49.2): what is left in it is
    20. ~~Spawning's own meshes~~ -- **looked at 2026-10-15** (user: "lets do item 20"): up to
        six new pieces a tick are given a mesh on the spot, so none is ever invisible. Not the
        near tier: `BrickNear.track` is 0.03-0.06 ms a piece. A small piece's mesh is 0.3-0.9 ms
        of building and 0.15-1.75 of upload (`add_surface_from_arrays`; the high ones with the
        editor and a game running beside the pass), and no tick of a `--big --shot` run had
        more than two: 1-3 ms. Left as it is. **What the spawn in the worst ticks was** is a
        tower toppling whole (`CityScene._topple`): 8.7-12.3 ms for the 22,000-brick one, 6.5-9
        of it its collision (`BrickWorld.merge_blocks_into`, 3,223 boxes). Not Jolt -- handing
        it the boxes is 0.5 ms -- but the grid the merge walks: a byte a cell, 80x650x60 = 3.1
        million cells and nearly all of it air, 2.3-3.6 ms to fill and ~3.5 to walk. **Bits
        now**, a row of cells to a run of 64-bit words: the same walk, so the same boxes in the
        same order (the old merge run beside the new on every call, 1,400+ merges in the probes
        and a `--big --shot`: none differed). That tower's merge 4.2-5.8 -> 1.6-2.2 ms, side by
        side in the same runs; a piece merged again after a hit gains the same. Three
        alternated pairs against main's library, quiet machine: **worst tick 34.2-38.5 ->
        27.9-30.8 ms**, ticks over 25 ms 3-4 -> 2; the two topple ticks 33.8-38.5 -> 26.2-30.8,
        spawn in them 9.4-12.0 -> 5.1-8.4; physics a frame 21.2-22.6 -> 18.6-20.3 ms. Left in
        a topple: the body joining the space, 0.9-1.9 ms (Jolt building one compound of the
        boxes), and the building's own collision freed, 1.2-1.5.
    21. **The first tick of a big city** (tick 24 of `--big --shot`): 33 ms of streaming the city
        in, with 13 ms of the first blast laying a room's furniture as bricks in the same tick.
        ~~The streaming~~ -- **cut 2026-10-15**: it was four shells, 4.7-11.9 ms each where the
        note on SHELLS_PER_TICK says 0.4 -- the mesh 1.2-8.4 ms and its windows 0.9-7.6. An
        undamaged shell is the same mesh for every building of its footprint, height and tier,
        and the big city's twelve towers are six designs: built once now and shared
        (`CityScene._recipe_shell_mesh`; a shell's mesh is never edited, only replaced). The
        windows are a shell's own (its rooms' seed): built a tick or two after it, up to 2.5 ms a
        tick (`_build_owed_glass`, `GLASS_BUDGET_MS`). Three runs: that tick 38-49 ms ->
        out of the worst list twice, 25.6 the third (streaming 9.6 of it); worst tick of the run
        35-41 ms against 42-52. ~~Left: the first blast's furniture~~, 13-15 ms -- **cut
        2026-10-15**: not the laying (0.1 ms) but the redraw after it, and only the first one: the
        furniture's material had its shader built the first time anything used it, 14 ms (in a
        window, on its own). The loose bricks', the heap's and single bricks' are the same
        shader, so whichever came first in a fight paid it. Built at load now, with a
        collapse's dust (`CityScene._warm_shaders`, as `InteriorGroups.warm` does its own).
        Three runs: nothing from the start of the city in the worst ticks any more; the worst
        tick of a run is a collapse's, 37.3 ms each time.
    22. ~~A piece let go of what came loose one group a tick~~ -- **done 2026-10-15** (user: "start
        next"). A pass cut one group off a piece (`SHEDS_PER_PASS`, for the 2,000-brick halves
        no clock can interrupt) and queued the piece again, and the next pass found all of its
        groups again to cut the next one. A landing's sheared band is a few hundred single
        bricks, each joined to nothing: they came off one a tick for four seconds and more --
        loose bricks hanging on a piece that had let go of them -- and a `--big --shot` had 912
        passes over a millisecond, 1.4 s of finding groups (`BrickWorld.get_components`,
        1.5-2.7 ms on the 22,000-brick tower) and 0.8 s of cutting. Now after the first, every
        group of crumbs' size (`SHED_MORE_MAX_BLOCKS`, 48: no body) goes in the same pass, 32
        whatever the clock says (`SHED_CRUMBS_ANYWAY`, ~17 us each) and the rest while the tick's
        work clock lasts; a bigger one still waits a pass. Traced: 912 -> 234 slow passes, 1,404
        -> 408 ms finding, 826 -> 181 cutting. Three alternated pairs, quiet machine: frames over
        33.3 ms 8-13 -> 5-6 of 906, physics a frame 19.0-19.6 -> 16.8-18.5 ms, pieces in motion
        10.5-13.5 -> 8.9-9.7 and their boxes 5,400-7,000 -> 3,300-3,800 (pieces done coming apart
        sooner come to rest sooner); the worst tick 26.7-31.6 -> 26.7-35.7, the same within what
        one run varies.
    23. ~~A hit that cuts nothing still searches the whole piece~~ -- **done 2026-10-16** (user:
        "yes please"). `BrickWorld.get_components_near`: a chunk known to be in one piece (the
        whole search found it so, or every other group it found has been cut away,
        `mark_chunk_whole`) keeps the blocks changed since -- every place in the extension a
        block dies, is cut (`support_broken`, `bottom_broken`), placed or removed says so
        (`conn_touch`); what changes a chunk wholesale (a stress solve, a template, a crack)
        says it is not known (`conn_forget`). The search walks out from those blocks and their
        neighbours, all in one breadth-first queue, and stops when every walk has met another
        (one piece) or all but one have run out (those came off; the one still going is the
        rest, not walked). A group bigger than the rest, a chunk not known whole, or one that
        changed without saying so (a live block no walk reached) is walked whole. A first try
        with a queue a walk was as slow as the whole walk in the bad case (two big halves:
        re-solves of 10-11 ms); one queue for all of them is what a whole walk costs a block.
        Checked: `set_components_check` walks whole beside every search and counts where the
        two differ -- 0 in ten probes and a `--big --shot` (1,613 searches); `barrage_probe`
        keeps the check on and fails on a difference. A `--big --shot`: 760-1,337 searches from
        what changed, ~70 bricks walked each, 65-140 walked whole; **finding what came off 369-
        642 ms a run -> 52-100 ms**, the worst search 3.1-7.2 -> 2.0-3.0 ms. Frames the same in
        the one pair the display stayed awake for (6 of 906 over 33.3 ms each, worst tick 30.0 /
        29.7): it is ~0.35 ms a frame. Seen in both, and not this: a tick now and then of
        50-85 ms, all `islands` (item 24).
    24. **A tick of 50-85 ms, all `islands`**, now and then in a `--big --shot` (tick 398-478 or
        later, one or two a run, with and without item 23; 2026-10-16). **Looked at 2026-10-16,
        with the display asleep** (the user away): then it is not one tick but a run of them,
        every other tick from about tick 730 to the end, 150-180 ms each -- and where it lands
        moves: once all in the debris cap (`islands.tick` "loop ... debris cap 161.6"), once all in
        resolve (485 ms: harvest, upload, the mesh queue). Timed inside the cap's sleeps: a
        147-brick piece's `_retire` 27-30 ms, a 2,806-brick piece's stand-in 6.3 ms -- calls that
        hand the renderer a mesh or free one, waiting on a renderer the display's sleep holds to
        ~11 frames a second. So the runs of them are the sleeping display, not play (see
        `display-sleep-throttles-runs` in memory: check `--ring` first). **Left:** the single
        50-66 ms tick of a run with the display awake -- trace it awake, the same way (the
        `[prof] worst islands.tick` line and its "of which" lines say which part).
    25. **Wide buildings** (user, 2026-10-16: "think about a huge wide building with huge open
        rooms"). In the big city now (`CityScene.WIDE_SHAPES`; `--no-wide` leaves them out): four
        low ones past the grid's far edge -- 240 x 50 studs and two floors, 160 x 60 and three,
        200 x 80 and four, 120 x 40 and two -- for the user to play with first. What breaking
        does is not tied to floors: the stress solve, the load check (every plate boundary, not
        storey lines), the weakest-seam snap and the search for what came off all go by the
        bricks. What is, and what a wide building would show up:
        * **Bands are slices across the whole building** (`Chunk::section_of_y`): mesh, collision
          and rebuilds are a band at a time, and a band of a 240 x 80 floor plan is all of it at
          that height -- one hit, a big rebuild. Tiles across as well as up.
        * **The load check takes a whole boundary at once** (`gravity_check`): one bay of a wide
          building with its columns shot away hardly moves the sum, so it never fails. By region,
          and a span rule -- a floor reaches so far between supports, more for a thicker one,
          and past that sags and breaks mid-span.
        * **Interiors and a landing's floor-line snap use the recipe's storey height**
          (`TowerRecipe.STOREY_PLATES`): they should use the floors found in the bricks, so a
          double-height hall or a mezzanine half a storey up is a floor like any other.
        * **A mega collapse is cut bottom to top** (`CollapseDirector`): a wide one by region.
        First what the user finds playing them, then a recipe with a double-height hall and a
        mezzanine, and the passes run on it, before any of the above is changed. **The plan for
        all of it is [Structures.md](Structures.md)** (2026-10-16): tiles not bands, loads by
        region and spans, floors found in the bricks, collapse in three tiers, rooms as the unit
        of interiors -- and what a structure describes (spaces, openings, points), with the
        workshop's spaces tool and the generator's record built.
        **Found already:** `--breaklag --big` took them for its "ordinary" buildings (12-30
        courses; no tower in the big city is) and asked them a tower's questions. A ground
        storey shot through all round brought nothing down on the 240-stud one (no piece at
        all); on the 160-stud one the body came off 15 ticks after the first piece (3 is the
        line); its far shell never came back in 300 ticks; the shot showed on the 120-stud
        one's shell at tick 16 (15 is the line). The pass keeps to towers now
        (`CityScene._wide_ids`), as written; these are for the wide buildings' own checks. So
        does `--far` (`big_city.tscn -- --far --buildings=150`), which shot the farthest building
        -- a wide one, made bricks where a tower is still a banded shell (2 of 19 failed).

**Seen in play (user, 2026-10-16)**
26. **Small city: furniture floating where a collapsing building used to be**, seen walking up to
    it. **Not reproduced yet (2026-10-17).** A pass for it: `city.tscn -- --floating` (Bash, with
    `override.cfg`). Three towers come down -- the ground storey shot through all round, watched
    from 35 m (it toppled whole); a storey a third up, from 170 m; one corner of the ground storey,
    from 35 m -- each settles, the camera goes 260 m off for 15 s (long enough to be given back to
    its shell, respawn on as in play) and walks back in from 160 m. Every 50 ticks each part of
    every interior drawing within its range (storey groups, a piece's own drawing, riders, laid
    furniture) and every brick lying in the heap is asked for something under its foot within
    1.5 m: a brick of a building or piece in the grid, or the ground. 6 of 6, 1,200-3,000 parts
    asked each time. So it is none of those paths as that pass drives them; next is what play does
    that the pass does not (a mech or a disaster bringing it down, a building that fell on
    another, a piece put to sleep and woken) -- a picture or the way it came down narrows it.
27. ~~**Big city: walls look unbroken, then lag and catch up**~~ -- **found and fixed 2026-10-17.**
    A tower made bricks by a shot is drawn by its shell until its bands are up, and nothing may
    leave it meanwhile (the solve waits: a piece let go fell out of a wall still drawn whole). A
    hit while the bands were building made a **second pass**: every band built before the last
    hit built again, the shell kept up all the while. On a 22,000-brick tower shot through a
    storey (`--breaklag --big`), the solve had the falling groups from tick 7 and the shell hid
    the hole to tick 37; then every group went at once, 21 of them, and the tower came down in
    one lurch -- **pieces moving at tick 34** (the gate's line is 10; it failed). The second pass
    was not needed: each band writes the index baseline it was built with
    (`BrickWorld.build_chunk_mesh_section`), so once all are up a patch (`update_index_regions`)
    finds exactly the bands hit since. `CityScene._bands_done` now frees the shell and patches.
    Same gate: the shell gone at tick 7, **pieces moving at 7**; the first shot at a shell shows at
    8 ticks (11). 7 of 7. `shell_probe` 35, `collapse_probe` 63 (with one flaky check, §4).
28. ~~**Single bricks lying in mid-air where what they came down on had gone**~~ -- **found and
    fixed 2026-10-17** (user: "single bricks parts that break off will settle on a falling part of a
    building then stays there floating even after what the parts settled on has moved"). A crumb's
    floor was asked once, when it came loose; the fall takes a second or more, and a 12 m blast at
    a tower's middle sends its ring down onto the floors over the hole -- which then break off and
    fall as the tower's top. The crumbs got to where the floor had been and were laid there, in
    the heap, for good: **32 bricks at 42 m with nothing under them for 42 m** (`--lodbreak`, big
    city). Now the floor is asked again on landing (`IslandManager._crumb_floor_gone`, one ray a
    crumb): gone or lower, it falls on. Same run: 0. `heap_probe` 11, `blast_ring_probe` 19,
    `debris_probe` 29, `collapse_probe` 63, `--ring` 4.
    **The pass**, `big_city.tscn -- --lodbreak` (8): a 12 m blast at a tower from 60, 90, 160 and
    320 m, the user's way, then flown up to; pictures at each stop. Gated: no brick of the heap in
    mid-air, no stud drawn on a brick that has gone (`BrickNear.stale_studs`: 0 every time, so the
    ghost walls in the user's pictures of 2026-10-17 are not stale stud cards). Not yet found
    with it: those ghost walls seen from mid range, and a building shot from far that vanishes and
    comes back as undamaged interiors with no walls (both still open, item 29).
29. **Open, from the user's pictures of 2026-10-17**, not reproduced yet by `--lodbreak`:
    (a) shot from mid range (LOD 2), parts of the wall drawn that should be gone, there until the
    player comes close (**found and fixed 2026-10-23**: past 110 m a tower laid a storey at a
    time was drawn by its recipe shell and damage profile, floors across the crater, not from its
    bricks; `--lodbreak` now counts walls drawn where no brick is -- HandoffStructBugs item 4); (b) shot from far (LOD 3), the building sometimes vanishes, then close up
    its interiors are drawn whole and its walls invisible, until it is shot again; (c) in a
    collapse, a big part hanging in the air with nothing holding it. ~~What the pass did see: a
    12 m blast at the middle of a tower leaves its top standing on the stair core and what is left
    of the walls, which is held as the rules stand.~~ Wrong, and (c) **found and fixed
    2026-10-18**: the top was not held by the building at all. It came away as a piece (3,523
    bricks, 65 m tall), dropped 1.3 m onto a strand of single bricks under it, and -- shot from
    160 m, past `FRACTURE_RANGE`, where a piece is frozen after only 350 ms slow and a landing
    breaks nothing -- was frozen there before it had begun to tip, for good (the pass's new piece
    lines: "settled frozen ... 1.3 m down"). Now a big piece (`PERCH_FOOT`, 3 m on plan) whose
    contacts under it are narrower than a fifth of it, or do not have its centre of mass over
    them, is tipped over instead of frozen (`IslandManager._tip_if_perched`), `SUPPORT_TRIES`
    times as a piece with nothing under it is nudged. Only on the far settle window (closer, a
    piece has 1.5 s to begin tipping by itself) and not on a piece lying on other pieces: done in
    heaps too, it levered pieces out of them (`--jam --big` failed "none is thrown" 2 runs of 3;
    with the heap left alone 4 of 4 clean, as without the rule). Same pass: the top tips, falls
    43 m and lies on the ground in pieces; `--lodbreak` 8/8, `collapse_probe` 63, `hang_probe` 10,
    `float_probe` 46, `debris_probe` 29. The pass now prints every piece of the tower (size,
    height, frozen, what is under it). ~~Still to look at: from 320 m an 829-brick piece 37 m tall
    stays frozen inside the tower's crater at 54 m, 22 m over what is under its middle -- wedged
    against the walls, or hanging; not seen in a picture yet.~~ Looked at 2026-10-22 (after storey
    units, a 54-brick piece 21 m over its middle): levered under the standing top, held -- tipped
    three times, and woken close up it moved 0.0 m. `--lodbreak` now pictures, wakes and gates every
    piece frozen over air (HandoffStructBugs item 5).

30. **Buildings break in vertical slices, along the floor panels** (user, 2026-10-18: "buildings
    break in half vertically, when lego breaks along the layer lines"). Measured with
    `big_city.tscn -- --breakshape` (towers shot close up, each piece of 50+ bricks measured in
    the building's studs the tick it leaves): of 21 pieces from 4 towers, **20 were slices two to
    twenty storeys tall and 0 were layers** spanning the plan; their cut faces lay on the 10-stud
    floor panel lines (`TowerRecipe.PANEL`) far more than anywhere else, a few on window edges,
    none on the 32-stud regions. Why: a floor is one layer of 10 x 10 panels side by side, and
    plates side by side are not joined -- across a seam there is only the 2 x 2 column at each
    corner and an interior wall every third line -- and the seams line up storey over storey. A
    vertical plane down a seam cuts a few studs a storey; a horizontal one cuts every stud of every
    wall and column. The generator's, not the solve's.
    **Changed 2026-10-18 (user: two-layer floors, and drop support beams where they can go):** a
    floor is two layers, the upper laid half a panel over (`TowerRecipe._lay_slab`, `_lay_upper`;
    `SLAB_PLATES` 2, a storey 20 plates), so every upper panel sits across four lower ones. A
    storey with rooms stands no column where a wall is within a panel of it -- none, in rooms three
    panels across -- except a storey carrying `COLUMN_STOREYS` (10) or more above it, which takes
    them all (`TowerRecipe.columned`; without them the big towers' ground storeys measured 0.78 of
    their boundary, `region_probe`, now 0.63 at worst). Measured on `--breakshape` before the
    columns went: 13 pieces against 21, still slices -- what a face shot leaves hangs sideways
    off the floors and parts on a vertical line, which is what it physically does.
    **Changed 2026-10-24 (user, 10-21: "stagger the seams"):** every other floor's two layers are
    laid 2 and 6 studs in from the face instead of 0 and 5 (`TowerRecipe.STAGGER`, `_lay_layer`),
    so no seam of an odd floor is a line of an even one; the edges take seven new LEGO plates
    (2x8, 2x10, 4x6, 4x10, 6x6, 6x10, 8x8; a 10 x 8 edge cell is an 8x8 and a 2x8). Columns and
    interior walls stay on the lattice every storey (user: "the support columns should line up
    with each floor"). Round a stairwell a staggered layer lays its free part as rows (lower) or
    columns (upper), never a greedy fill: that stacked identical 4x4s in both layers, pairs joined
    only to each other (16-280 detached a tower, `structure_probe`). About 2% more parts
    (`stagger_probe`, which also checks the same cells solid, no seam over the floor below's, the
    upper layer across every lower seam, nothing detached). `RECIPE_VERSION` 2.
    Measured, `--breakshape --picks=12` (deterministic: the same run twice is the same answer),
    `--no-stagger` the A/B: **layers 0 -> 5, slices 5 -> 3, other 2 -> 6** pieces of 50+; the
    slices left 2-3 storeys tall. More of a tower now comes off as whole floors.

**Waiting on something else**
11. Clients see nothing where the host sees crumbs (§1.7) -- needs a live co-op client.
12. ~~Status notes for 2026-09-30 to 10-02, on branch `far-coarse-status`~~ -- merged 2026-10-17,
    with the `--drawn` section that was missing (§4). The main folder's uncommitted edit that held
    it back was whitespace only (five lines' indent turned to tabs, 10-11), dropped at the user's
    word ("discard 12").

**Tests that are red or flicker (§4)**
13. `--walk`: one check, the debug camera's walker does not duck under a beam.
14. ~~`--groups --programs`: one check, boxes drawn over a floor that has gone for a tick~~ --
    fixed 2026-10-14: the check measured each part's footing, the rule an item's (§4).
15. ~~`--jam --big`: about one run in six, a small piece resting on one still creeping~~ --
    fixed 2026-10-14, in the check: "no piece hangs on another that is still falling" called
    every piece not yet asleep falling. The two failures on record were a 268-brick piece on a
    547-brick one at 0.00 m/s, and a 12-brick one wedged against a 121-brick one sliding at
    0.52 m/s -- nothing hanging. A piece that is down and slower than the gate's own "stuck"
    (`JAM_SLOW`) is "settling" now (`CityScene._jam_touching`); in the air, or faster, it is
    still falling. Three runs since, 4 of 4 each.
16. `--play`: the pawn's duck-under check, about one run in twelve.

**Large collapses freezing part way (2026-12-30)**
31. ~~**"Falling pieces get stuck in each other", near every other large building** (user)~~ --
    fixed. They were not caught: they were FROZEN on the way down. A piece
    settled when its MIDDLE was under 0.5 m/s and its spin under half a radian a second for 0.7 s,
    and a 100 m tower going over looks like that for its first seconds. The scrap it stood on, lighter,
    had settled first, and a frozen piece is a post: 10,480 bricks, their weight 3.2 m past what was
    under them, stood on 117. Now (`IslandManager`):
    - slow is the speed of the FASTEST PART of it (`_part_speed`);
    - the windows grow with the root of its size past 5 m (`SETTLE_TALL`);
    - nothing is frozen while a bigger piece that is not touches it (`_under_bigger`).

    `tools/probes/stuck_probe.gd` lets every piece go at once when all is still, and counts what goes on
    falling. The big city's 22 grid towers cut at the foot from one side: 4 of 22 left sections up,
    27,545 bricks in all, before; 0 of 22 after. Over 72 big collapses on the final code, a third of them
    the tallest tower, which had stood frozen every time: 4 left a section that went on, 2 of them
    1,000 bricks or more, one still falling after 5 s and the rest wreckage sliding 3-6 m. Small city 0. Wreckage lies still about a second later (198 -> 230 ticks on average). What the
    extra second costs, `--big --shot` (every tall tower at once), 2026-12-30, `main` before all of
    this against after: 40% more boxes moving on average (8,100 -> 11,300, 7 runs each, whatever the
    load). Alone on the machine, 3 runs before and only 1 after: both hold 60 fps, 3-6 and 5 frames
    of 906 over 33 ms, the physics step 0.5-0.8 ms a frame and 0.7. With other chats' tests running,
    2 of 6 runs after had it at 4.3-4.6 ms and 61-67 frames over 33 ms, and none before went past
    1.5: they may have had the busier minutes, or it is dearer when the CPU is short.
    **Taken again 2026-12-31**, alone on the machine, 2 runs before all of this, 2 of 2026-12-30's
    and 1 of 2026-12-31's: 16.7 ms a frame in every one, 2-4, 3 and 4 frames of 906 over 33 ms, the
    script and the solver 11.4-12.5, 11.6-12.3 and 11.9 ms, with 9,700, 11,400 and 11,900 boxes
    moving. With the CPU to itself it costs nothing that shows; with the CPU short it is not known.

    `--jam --big` passed all along because it asked only about pieces not yet frozen. It gives a
    piece its own window now, excuses one held by a bigger piece still moving, and asks that all of it
    comes to rest: 6 runs of 6.

    **Pieces INSIDE each other: fixed 2026-12-30.** 9 of 46 big collapses, 16 m3 in all, before;
    0 of the same 46 after (stuck_probe: the three tallest towers `rake` by 8 seeds, all 22 `side`).
    Pieces pass through each other in the air, and two hollow ones whose walls cross cannot be moved
    apart once they are down: letting the smaller up out of the bigger jammed it under a third (6 of
    24), and a centimetre of side clearance changed nothing. So they break there instead:
    - before a piece is frozen, the bricks of the smaller that are in the other go as crumbs
      (`IslandManager._crush_overlap`), by the DETACH of any shed group, so a client, a save and a
      replay lose the same ones. Mostly 0-3 bricks a collapse; the most seen, 316;
    - the furniture a wreck's rooms are given once somebody is near is left out where another piece
      lies (`clear_laid`). It was what was left after the first, and nothing had moved:
      the pieces had more bricks than when they were frozen.

    `crush_probe` has both by hand. Not covered: wreckage asleep, which has no collision and is not
    asked.

    **What was left of both, 2026-12-31** (`stuck_probe --why` says of every piece that moves when
    let go how it had been frozen, how far it had come in its window, and on what):
    - *In a standing building*: always the stump of its own tower. The rule asked only about other
      pieces; it asks about the buildings standing there too (`IslandManager.standing_in`), and it is
      the piece that breaks.
    - *Frozen by age on the way down*: after `SETTLE_MAX_MS` anything under 2 m/s was frozen, and a
      big collapse is not over in 12 s. 1,300 bricks went on turning and held up all that lay on
      them. By age, or as jitter, only what gets nowhere now (`SETTLE_MAX_ROOM`,
      `SETTLE_JITTER_ROOM`).
    - *Asleep is not at rest*: the solver's half second came before the 2.4 s a 100 m piece is to be
      watched for. A piece with a longer window than that is not let sleep.
    - *Posts*: a lighter piece frozen before the heavier came to rest on it is let go, once, and they
      settle together (`_free_posts`).
    - *Six contacts* are all a piece is told of: one with all six on the ground did not know what lay
      on it (`_under_bigger`).
    - *Its size was the one it was made with*: one brick left of a tower had a radius of 55 m, and by
      it a tower's window and a far end that was never slow. Measured again when it loses bricks
      (`BrickWorld.get_alive_box`).
    - The clocks run on physics time, not the wall's, and a piece's age goes on when it is a
      neighbour that woke it (`RESTLESS_MS`): without that a few woke each other for good.

    76 big collapses on the final code (54 `rake`, 22 `side`): none inside anything, all of it still,
    2 with sections that went on (before: 3-4 of 46). Those two were at rest: a pile on the edge of a
    neighbour's roof, 0.01 m in its last two windows, that went over when all of it was let go at once,
    and a heap 65 m off that slid 3 m. Pieces that only shifted: 14 in the 54, 30 in 24 before.
    Wreckage lies still about 2 s later (432 -> 506 ticks of 30 a second). A wreck's rooms are
    furnished half a second after it lies still, not in the same tick. `float_probe` and `crush_probe`
    have the rules by hand.

---

## 1. Next, in order

### ~~1.1 A damaged shell's collision does not follow its damage~~ — done 2026-10-04 (985f695)
The boxes are built from the same per-band masks as the shell's mesh, with a roof on the highest
floor still standing; a clean cut now counts as damage. `collapse_probe` "shellhit".

### ~~1.2 Wreckage in a room leaves the furniture standing in it~~ — done 2026-10-03 (f6f3d16)
A drawn item a piece lands on is crushed and the room redrawn; faked and drawn furniture in a
section's box is hidden the tick the section leaves. `collapse_probe` "crushdrawn" (on the storey
groups since 2026-10-08; `fakehide_probe` went with the fake drawing it measured -- the groups'
form of it is `InteriorGroups.check_floors`).

### ~~1.3 Single bricks still spray off PIECES~~ — checked 2026-10-14; the bands are item 18
**Checked 2026-10-14**, counting what comes off pieces by why and how big
(`IslandManager.shed_census`, a line in `barrage_probe` and `--big --shot`). The stress solve
on pieces, which this was about, went with 1.10 (1): nothing fails a piece's joints any more.
Before this check a barrage made, in single bricks: 332 off hits, 211 off landings, **234 off
pieces something landed on** -- that last one a shear with every brick in the ball "joined to
nothing", where a building's and a landing's peel a clump off by its underside. It peels now
(`IslandManager.shear`, `DamageLog.FLAG_PEEL`): **42**, and 79 groups of two to eight. What is
left (one barrage, 2026-10-14): **328** off hits -- bricks whose neighbours a blast took, loose
as a brick model's would be; **136** off landings -- the clump peeled where one touched down,
some of them one brick; **241** off bands torn across pieces long the other way, a quarter as
many breaks as make the rest (item 18 in §0). All of them are crumbs (eight or fewer), drawn
falling and gone. **Since 2026-10-15** those snaps crack along the bond instead (item 18):
32-69 single bricks a barrage off them, most of them loose before the crack.
And `barrage_probe`'s check on wreckage at rest asks what rule 2 says, now: no hit on a piece at
rest wakes it but by cutting it in two (`rest_hits_cut`; `rest_hits_woke` is the rest, and stays
0). It asked that more were left at rest than woken, which turned on how often a barrage cuts.

The held-bricks note below is from before 1.10 (1), kept for the record:
Held bricks (`Block::held`, `BrickWorld.reattach_held_groups`, groups of 8 or fewer) are on for
buildings only. On pieces (`PIECE_SOLVE`) it made `collapse_probe`'s soldier stop riding a toppling
building over in 2 of 3 full runs (0.4 m and 1.0 m against 13 m), so it was taken out. **Do:** find
why holding bricks on a toppling piece changes how it goes over (likely the piece no longer sheds
what let it tip), then put it back for pieces behind that fix. **Check:** `hang_probe` with a piece
case; collapse_probe "rode it" over several full runs.

### ~~1.4 Hits on pieces still make many medium bodies~~ — fixed 2026-10-07; timed 2026-10-08: it cost the collapse pass a third, most of it taken back (§3)
`--big --shot`'s body census: ~150 bodies of 49–499 bricks off pieces that were **hit**, 100–150 ms
to make over the run, ~13 % of moving boxes. Groups of 48 or fewer off a piece crumble already.
**Do:** measure what a hit on a falling piece actually cuts (solve groups by size) and decide: a
larger crumble limit for pieces far from the player, or a hit on a falling piece breaks it along
storey lines only. **Check:** the census line in `--big --shot`.
2026-10-06, same pass: off pieces that were hit, 107 bodies of 49–499 (82 ms) and **349 of 500 or
more (949 ms to make)**; the worst `islands.tick` is 43.6 ms, 41.4 of it rebuilding merged boxes
after a hit. The big ones cost more than the medium ones this item was written about.

**Measured and fixed 2026-10-07.** Counting hits by where the piece was (`IslandManager.hit_census`,
a line in `--big --shot`): **262 hits on pieces in the air made 174 bodies; 155 on pieces that were
down made 12.** A piece's solve stands it on its lowest bricks and asks what their joints can hold --
right for wreckage on the ground, and for a section in free fall a tower's weight hung on a row of
studs that is holding up nothing, so one shot failed it all the way across. Three changes:
* **A piece in the air is not stress-solved** (`solve_island`): it comes apart where a hit
  disconnects it and nowhere else -- the rule for every brick. The landing breaks it, along its
  storeys, when it gets there. `float_probe`: a hole in a falling section's wall leaves it one
  piece; cut clean through, it is two; down, it is solved as before.
* ~~**A hit's solve is queued** like a landing's, not run inside the call: once a piece a tick
  however many blasts reached it, on the pieces' clock.~~ **Taken back 2026-10-08** (§3): it is
  solved in the call again -- queued, pieces under fire stayed whole and moving, and the pass was
  a fifth slower with more long ticks, not fewer. A decision still queued (a landing's, or what
  one pass could not finish shedding) is made before its piece is put to sleep (`_decide_owed`),
  and a save carries whether a piece had landed, so a load decides as the host did
  (`snapshot_probe`).
* **A moving piece's merged collision is rebuilt at most every 6 ticks, 12 in the air**
  (`_flush_reshapes`): it was every tick the piece was hit, the whole piece each time.

`--big --shot`, before -> after (three runs after): bodies of 500+ off hit pieces **159 -> 41-60**,
their making 384 ms -> 109-145; hits in the air 174 bodies -> 3-12; collision rebuilds about
900-1,300 -> 250-360; the worst script tick 52 ms -> 41-57, ticks over 25 ms 10 -> 10-18. The log
still replays into the same structure. **Not shown to be faster overall:** frames averaged 18 ms
before and 22-23 after, with more in motion at once (peak 7,000 boxes -> 18-20,000 -- sections that
used to shatter now come down whole) -- and another chat's Godot was running through all of these,
so no frame time here is to be trusted either way. ~~**Owed:** the same before/after with nothing
else running~~ -- taken 2026-10-08, §3: this change made the pass a third slower (23.5 -> 30.8 ms
a frame, three alternated pairs); a starved queue is fixed and the queued hit solve taken back
(26.8), and what is left is the price of a shot section coming down whole. Hits on pieces already
on the ground still make bodies (612 hits, 124 bodies then; 350-420 hits, 112-162 bodies now).

### ~~1.5 The first stand-in for a big far piece is built on the main thread~~ — done 2026-10-06
A piece of `COARSE_ASYNC_BLOCKS` (1,500) bricks or more has its stand-in built on a worker
(`BrickWorld.coarse_chunk_async`, harvested in `IslandManager._harvest_coarse_jobs`); a block placed
or removed in the chunk, or the chunk released, waits for the worker and drops its build
(`settle_coarse_job`), and the piece asks again. `--big --shot`: 184 stand-ins, 150 of them on a
worker, the slowest on the main thread 1.6 ms (it was 17–22), and the slowest mesh the queue makes
is now a bake at 4.1 ms. `coarse_probe` "on a worker": the worker's build is the one made in place.
What the worst tick is now: `fracture: merged rebuilds`, 41 ms (see 1.4).

### ~~1.6 A building is solved several times in one tick~~ — done 2026-10-06
Once a tick each (`solved_now` in the solve loop; a second solve waits for the next tick). The
`--breaklag --big` tower is still down by tick 15, so the repeats bought nothing. One thing moved:
with two thin corners left under a tower, the stress solve's own cascade now takes the top off
before the storey check gets to it (`storey_probe` asks for the outcome there, not the route).

### 1.7 Clients see nothing where the host sees crumbs — waits for a live client
A group of 9–48 bricks off a piece is cut out on every machine (`FLAG_GONE` in its DETACH) and
drawn as crumbs only on the host (`IslandManager._crumbles_off_a_piece`); a replay just releases
it. There is no live co-op client yet -- `StructureReplayer` is used by saves and the log check
only -- so there is nothing to draw on. **Do, with the client (Multiplayer.md):** when it replays a
gone DETACH from a piece, hand the cut chunk to its IslandManager to crumble before releasing it.

### ~~1.8 Far collapses: cheap by rule, still physics~~ — done 2026-10-06
`IslandManager._far_and_small` (`FAR_DELETE_BLOCKS` 10, past `FRACTURE_RANGE`, `FLAG_GONE`);
`CityScene._mid_collapse` (`COLLAPSE_QUIET_MS`) holds the storey groups (it held the rungs and the
wreck spill, until those went, 2026-10-08), and `_stream_pieces` draws nothing new on a piece still
moving. `tools/probes/far_rules_probe.gd`, 9 checks, one of them the same case with the rule off. A blast
lays a piece only when the camera is within 60 m of it, so nothing is made far off. The rule
as the user set it: a collapse far from every player is still simulated -- it has to land where it
would -- but:
* **a piece of fewer than ten bricks is deleted when it breaks off**, on every machine (the host
  says so in the DETACH, as it does for the moving cap);
* **no interior and no items are made for wreckage until somebody is close to it** (inside the
  range a standing building's interior is drawn at -- and not on a piece still moving);
* **a building that is mid-collapse when it is upgraded** (made bricks, or come into range)
  **gets no interior and no items until it has finished**: no storey group is made in a building
  that is still coming apart.

### ~~1.9 Interiors by storey group (Interiors.md §8, as amended)~~ — all five stages done 2026-10-08
The simplification, with the unit the user set: a group of storeys, each with one interior drawing
and one item drawing, faded by distance, rebuilt alone. Stages as Interiors.md §8.7.
* **Stage 1, done, and the default** (Interiors.md §8.8; user, 2026-10-07): `InteriorGroups`.
* **A collapsed building is not empty** (Interiors.md §8.10, 2026-10-07, the user's report): an
  item is on whichever chunk holds most of its floor, so still pieces near the player draw what
  stood on their floors, and a tower that topples whole keeps its furniture on the way down.
  `interior_group_probe` 28, `-- --groups --big` 22. Not covered: pieces the cap has put to sleep.
* **Stage 2, done** (Interiors.md §8.9): a piece whose floor is destroyed is gone that tick; one
  whose floor leaves as a section is drawn on the section and rides it down, and comes off when it
  lands. No index: every piece at that height is asked for its floor, 0.2 ms a time
  (`InteriorGroups.check_floors`). `interior_group_probe` 22, `-- --groups --big` 19.
* **Stage 3, done 2026-10-08** (Interiors.md §8.11): a blast or bullet lays the pieces it reaches
  as bricks, each on its own, and no room; unseen, it writes off those pieces only.
  `interior_group_probe` 34, `-- --groups --big` 24.
* **Stage 4, done 2026-10-08** (Interiors.md §8.12): the drawn, fake and real rungs are gone, with
  room activation by reach, `compromise_rooms`, spill and write-off, and the switch (F6,
  `-- --rungs`). Gone with them: `--interiors`, `--interior-audit`, the old `--rooms` gate (the
  name now runs `--groups`), `fakehide_probe`. Rewritten against the groups: `interior_probe` (87),
  collapse_probe's "fake" (now "interior"), "crushdrawn" and "farrules". `interior_group_probe` 33,
  `-- --groups --big` 23.
* **Stage 5, done 2026-10-08** (Interiors.md §8.13): a loot card dithers away over the last 25 m
  before its range (`ImpostorItems.CULL_FADE`). Nothing visible changes today -- no scene has an
  `ImpostorItems` yet, so loot has no cull edge. `impostor_probe` 30.

### 1.10 Proposed, not started: where a collapse still differs from a real brick model (2026-10-13)
Read against [BrickFailure.md](BrickFailure.md) and the code as it is. What already matches: no
compression failure; a landing peels a clump at the contact and severs one seam of studs at a
storey line, destroying nothing (`fracture_on_impact`, `_snap_across`); a piece in the air is
rigid. What does not, most worth doing first -- each is also less work for the machine:

1. ~~A loose piece on the ground is still stress-solved when it is hit~~ -- **done 2026-10-13.**
   A loose piece is a rigid chunk everywhere: `IslandManager.solve_island` cuts off what a hit or
   a landing has disconnected (`split_if_broken`) and does nothing else. The tension solve on
   pieces is gone, with its command (`PIECE_SOLVE` is still read, for a log written when it was
   written, and never written).
   *Measured* (`tools/probes/barrage_probe.gd`: four towers brought down headless, four blasts a tick
   into each for eight seconds; two runs each way): a hit on a piece that was down made a new body
   **14-18 % of the time before, 2-3 % now** (56-67 bodies a run, then 7-15).
   *What the probe cases say, and do not:* no single piece could be built that the old solve
   failed -- a tower lying on its side holed or slotted from end to end, with the city's studs,
   passes float_probe before and after. The solve only failed pieces in the states a collapse
   leaves them in (one solve in seven had a failure), so the proof is the count, and the line in
   `barrage_probe` (under 8 %) is drawn between the two.
2. ~~Wreckage at rest is woken whole by any shot that reaches it~~ -- **done 2026-10-13.** A hit
   takes its bricks out of a settled piece where it lies (`damage`): frozen, merged, its boxes
   rebuilt round the hole within six ticks. It wakes for two reasons only: the hit **cut it in
   two** (`_shed`), or **took the bricks it stood on** -- `support_gone` over where the bricks
   were, which wakes every settled piece touching that and not wholly below it, this one
   included; the watchdog (`_audit_settled`) is behind that for what it misses.
   The blanket wakes are gone from the shots' path: everything within six metres of a hit piece
   (`damage`), within four radii of any blast (`CityScene._apply_blast`, which now wakes what
   touches where a blast took bricks from a *building*) or bullet (`_fire`), within six metres of
   a piece that shed something (`_shed`) or of a piece newly made (`adopt`).
   A merged piece on the ground that sheds a *body* has its boxes rebuilt at once, not at the
   rate a hit's rebuild is put off to: what leaves it lies exactly inside its old boxes.
   *Measured* (the same probe): 23-34 hits a run found a piece at rest and 19-30 of them left it
   at rest; merged rebuilds 512-577 a run before, 260 now. Under a barrage most hits (about 480
   of 560) still land on pieces that are down and *moving* -- nothing gets time to settle; in
   play, where firing stops, more of them will be at rest.
   **Left as it was:** a piece struck by one that lands on it still wakes everything within six
   metres (`shear`), as do a fire's burnt bricks (`CityScene.fire_burnt`) and the disasters'
   own calls (`wake_near`): not shots, and the first is the next to look at.
   **Timed 2026-10-13** (`--big --shot`, three alternated pairs, every run with no other Godot
   before or after it, one windowed run at a time; 91 C at the peak, never held back):

   | | frames mean, ms | of 906 over 33.3 ms | worst frame | pieces in motion | bodies off hits on pieces that were down |
   |---|---|---|---|---|---|
   | main before this (4d5cb64) | 24.7, 20.3, 20.8 -- **21.9** | 113, 41, 47 -- **67** | 155-159 | 27.8, 27.0, 21.6 | 107, 55, 73 |
   | with it | 19.3, 19.2, 18.6 -- **19.0** | 37, 40, 43 -- **40** | 91-135 | 9.5, 7.5, 8.1 | 0, 0, 0 |

   A seventh fewer milliseconds a frame, two fifths fewer slow frames, a third as many pieces
   moving at once. Ticks over 25 ms are the same within the noise (12-28, then 24-29).
   An earlier try that morning had other chats testing through it and is not counted.
   Checks: `float_probe` 46 (ten new: a piece shot at rest stays one piece, frozen where it lay,
   the piece beside it asleep; its boxes follow; a blast that takes nothing changes nothing; one
   that takes what it stands on wakes it; what stood on the bricks taken wakes; cut clean
   through, it is two and awake), `barrage_probe` 4, `snapshot_probe` 48 (a shot leaves the
   piece whole, so it is saved both awake and asleep), and the rest of the list unchanged.
3. ~~A blast deletes every brick in its radius~~ -- **done 2026-10-13: the middle goes, the
   ring round it is thrown out.** Of the bricks a blast kills, those whose middle is within half
   its radius (`IslandManager.BLAST_CORE`) are gone -- the round going through -- and the rest
   leave as crumbs: drawn, thrown off the face (`BLAST_THROW`, 3 m/s at most) and each its own
   way from the middle of the blast, falling, gone a second and a half on
   (`IslandManager.throw_killed`, from `CityScene._apply_blast` for a building and `damage` for a
   piece). A gun's wear destroys nothing: the brick the last round finishes is knocked off whole.
   **The structure is what it was, to the brick.** They are dead in the grid the moment the blast
   lands, as before, so the damage log, a replay, a save and a client's world do not change.
   *Why not knocked loose and left for the solve* (what this item first said, and what
   `separate_near` does: without `peel`, every brick in the ball is "joined to nothing"; a
   landing uses `peel`, which cuts a clump off by its underside): a brick joined to nothing is a
   group of one, and a group of eight or fewer is crumbled where it comes loose
   (`DEBRIS_MAX_BLOCKS`). So the same brick ends as the same crumb -- after the next solve has
   found it, a DETACH has been written for it, and a grid has been cut out for it and freed,
   a dozen or two times a blast. It is drawn as the crumb straight away instead.
   *Where they come down:* two rays a blast, not one -- what is under the hole, and what is under
   the air a metre past its face; a brick comes down on the second if it is out past the face
   before it has dropped a course below the first (`CRUMB_SILL`). With one floor for all of them
   the bricks that cleared the wall lay in the air beside the hole, at the storey's floor.
   *This machine's own, as every crumb is:* none drawn past 60 m, out of view, in a tornado's
   wind (what it tears off is the tornado's to show), or past `CRUMBS_MAX`; a big charge throws
   every so-manyth brick of its ring, 48 at most (`BLAST_CRUMBS_MAX`).
   *Counted* (`barrage_probe`, four towers under 3,840 blasts of 1.3 m): 5,744 bricks killed --
   **345 in a core, 5,390 thrown, 9 not drawn**. A brick is big beside a blast (a 2x4 is 1.4 m
   long; the core of a 1.3 m blast is 0.65 m), so few have their middle in one: nineteen in
   twenty of the bricks a blast takes now leave it in one piece.
   *Left as it was:* furniture a blast kills is gone (a lone block of it is a blank cube); what
   fire burns out is gone; a client draws none of it (§1.7, with every other crumb). **And a
   crumb is gone in a second and a half** -- thrown out, the bricks still do not lie where they
   fell. A heap that stays is §0's item 17.
   **Timed 2026-10-13** (`--big --shot`, three alternated pairs on a quiet machine -- no editor,
   no other Godot before or after any run -- one windowed run at a time; 87 C at the peak, never
   held back):

   | | frames mean, ms | of 906 over 33.3 ms | ticks over 25 ms |
   |---|---|---|---|
   | ring not thrown | 18.6, 17.8, 18.2 -- **18.2** | 31, 36, 20 -- **29** | 18, 12, 16 |
   | thrown | 18.0, 17.8, 18.1 -- **18.0** | 46, 23, 26 -- **32** | 13, 12, 14 |

   No difference to be seen -- **and that pass is not where one would show**: its blasts land
   far from its camera, and of the 3,100 bricks they kill it draws 70 (2,800 are too far or out
   of view). What it costs where they ARE drawn is counted in `barrage_probe`, camera 28 m off,
   240 blasts a second for sixteen seconds: **throwing 5,390 bricks took 105 ms -- 0.02 ms a
   brick, 1.4 ms the worst blast** (48 bricks, or the first of a size, which makes its mesh) --
   and moving every crumb there was took 0.4 ms a tick on average, 1.6 ms at the worst, with 944
   in the air at once. A rocket a second is twenty crumbs.
   *Tests:* `tools/probes/blast_ring_probe.gd` 19 (the grid is unchanged by the throw; ring and core
   by count; where they start and which way they go; fallen and gone; a blast in the air; far,
   unseen, wind, a big charge; a gun's last round; a piece in the street, which stays at rest --
   22 since 2026-12-23, when a brick the blast left joined to nothing, dropping off as a crumb,
   stopped waking the whole piece: `_shed` wakes it for a body or a group over
   `DEBRIS_MAX_BLOCKS`; `barrage_probe`'s hits at rest left it at rest 14 of 15, 3 of 9 before),
   `barrage_probe` 6 (the count above adds up; what throwing them costs), and
   `city.tscn -- --ring` (4), which writes `shots/city_ring_0.png` and `_1.png` -- a tenth and
   half a second after one rocket.
4. ~~Nothing is ever pushed~~ -- **done 2026-10-14: a blast shoves what it reaches, and loose
   bricks clatter.** Both are feel numbers, each with a slider in **Options > Gameplay**:
   *"Blast Push (Developer)"*, 0x to 3x, default 1x (`IslandManager.push_times`), and *"Brick
   Bounce (Developer)"*, 0 to 0.8, default 0.25 (`crumb_bounce`). A headless run keeps the
   defaults whatever is saved.
   *The push* (`IslandManager.push_near`, from `damage_near` and the debug gun's direct hit on a
   piece; a gun's wear pushes nothing): every loose piece within 2.5 radii of a blast is given a
   shove away from it and a little up (`PUSH_LIFT`), at the side nearest the blast, so a blast at
   one end of a beam turns it. 4 m/s for a piece of 20 bricks at the blast's middle, nothing at
   the edge of its reach; a smaller piece faster by the cube root of how much smaller, a bigger
   one slower by the whole of how much bigger -- a blast only meets as much face as is within its
   reach, so past that size the shove is the same and the mass is not. A 256-brick heap a rocket
   lands half a metre from gets 0.3 m/s. At most 8 m/s.
   *What stays put:* a piece that is down -- at rest, or sliding to a stop -- takes no shove
   under 1 m/s (`PUSH_WAKE_SPEED`); its friction would take it back in a moment, and pushing
   every piece that was down kept everything under fire moving. So wreckage at rest still stays
   at rest when it is shot, unless the shot moves it properly (1.10 (2)); a piece in the air
   takes every shove.
   *The bounce* (`_update_crumbs`): a crumb that comes down faster than 1.5 m/s
   (`CRUMB_REST_SPEED`) goes back up at a quarter of that speed and on at half its speed along,
   still turning; slower, it stops. Only crumbs: a brick or a handful is light, hard, and what a
   blast throws. A section's landing is spent breaking it (`fracture_on_impact`), and one that
   sprang back up would land and break again -- bodies keep bounce 0. At 0.35 a crumb from two
   storeys up was still bouncing when it faded (`CRUMB_LIFE_MS`); 0.25 lets it come to rest.
   *Under fire* (`barrage_probe`, now three bursts a tower with quiet between -- under a blast
   every tick for eight seconds nothing got to rest at all, and what a shot does to wreckage at
   rest is half of what it asks): about 1,600-1,900 shoves a run, 45 of them waking a piece from
   rest, 1,800-2,100 shrugged off by pieces that were down; with the push off the same probe has
   11 hits on wreckage at rest where it has 6-7 with it.
   **Timed 2026-10-14** (`--big --shot`, three alternated pairs, push and bounce off then on, no
   editor and no other Godot before or after any run, one windowed run at a time, the chip let
   cool under 80 C before each; 85 C at the peak, never held back):

   | | frames mean, ms | of 906 over 33.3 ms | ticks over 25 ms | pieces in motion |
   |---|---|---|---|---|
   | off | 18.3, 18.0, 18.1 -- **18.1** | 25, 24, 31 -- **27** | 18, 17, 16 | 12.3, 7.5, 8.9 |
   | on | 19.8, 19.6, 17.6 -- **19.0** | 38, 41, 32 -- **37** | 21, 29, 8 | 14.2, 14.5, 12.9 |

   **About a twentieth more a frame, a third more slow frames, and four more pieces moving** --
   the shoves keep what they reach moving for longer, and that is what costs. The slider at 0
   takes it all back. A first try that morning crawled at 76-90 ms a frame with the display
   asleep and is not counted (a short `--ring` takes 13 s awake and 45 asleep).
   *Tests:* `tools/probes/push_probe.gd` 16 (a handful knocked over, away and up; a heap of 256
   shrugs; out of reach untouched; nearer is harder; 0 on the slider pushes nothing; a gun's wear
   pushes nothing; a falling piece is knocked sideways; all of it settles; crumbs bounce, never
   sink, and come to rest; 0 on the slider, no bounce), `barrage_probe` 6 (`-- --push=N`,
   `--bounce=F` to see what the numbers move).
5. ~~A snap goes at the storey line nearest the contact~~ -- **done 2026-10-13: at the weakest
   seam near it.** A landing that snaps a piece across its own Y (`_snap_across`) asks
   `BrickWorld.seam_studs` what holds each course boundary within half a storey of the contact
   (1.3 m on a build with no storeys), and severs the one that lets go of the fewest studs
   (`IslandManager._weak_seam`): the nearer of two as weak as each other, and a storey line
   unless something else is clearly weaker -- under three quarters of it
   (`SEAM_PREFERS_FLOOR`; the slab goes with the walls it is the floor of, and the interiors
   ride on that). Counted once a landing, not once a contact: the count walks every block of the
   piece, about 0.2 ms on a tower of 859.
   *What a recipe tower is held by* (28 x 16, first storeys): its storey line, 208 studs, nothing
   running through; each course boundary in a row of windows, **112 studs**, with the six
   columns of that storey running through it (a column is one block a storey tall). So a tower
   that comes down across something parts through its windows now, as a brick model would.
   *The columns:* a seam that a block runs through leaves the two sides joined by that block,
   so `sever_seams` takes `through` -- such a block is cut too, at its own foot, and goes with
   the upper side, as a pillar pulls off its studs at one end. In a recipe tower the columns are
   stacks of their own (pad, column, pad, standing on the ground, joined to no wall: a tower whole
   is one part of 793 bricks and six stacks of eleven), so there the walls part either way and
   each stack parts at that storey; in a build, a column under a beam is what held the two sides.
   The snap's command says so (`DamageLog.FLAG_STEP`), so a client and a replay cut the same --
   and a snap recorded before it replays as it was made.
   *Counted* (`barrage_probe`): 89 snaps, **54 at the weakest seam in reach**, 10 on a storey
   line, 34 torn as a band (a piece long the other way, which has no seam to find -- unchanged);
   the seams chosen held with 8,676 studs all told against 11,665 across the storey lines beside
   them. `--shot`: 16 of 17. They used to be 137 of 147 on storey lines.
   *Tests:* `tools/probes/seam_probe.gd` 22 (the count, brick by brick; a column through a seam holding
   the two sides, and pulled off its foot; a recipe tower's line and its windows; where a piece
   of one snaps, and that it does; a wall with no windows still goes at its storey line; an old
   command replays as it was made). Every other probe and gate as before.
6. ~~How strong a stud is~~ -- **done 2026-10-13: one number, tunable; the first try is four
   times what it was.** `BrickStrength` (`scripts/destruction/brick_strength.gd`): `SCALED` 9.3 (the toy's
   clutch on a 0.35 m stud, which the game ran on), `TOY` 408 (the toy itself, 44 times that), and
   the game's `tension()` = `SCALED` x `times`. `times` is a setting -- **Options > Gameplay, "Stud
   Strength (Developer)", 1x to 44x, default 4x** -- that buildings in bricks take the moment it
   is moved (`CityScene._restud`); what has already fallen is not put back. The user's call:
   try it stronger, then tune by feel. It is theirs to move from here.
   *What it moves, counted* (`barrage_probe -- --stud=N`: four towers brought down under fire,
   one run each): building solves with a joint failed in tension **17 of 437 at 1x (312
   joints), 6 of 425 at 4x (54 joints), none at 44x**. And one case (`stud_strength_probe`): a tower
   hanging over two thirds of its ground storey fails 2 joints and drops 34 bricks at 1x; at 4x
   and at the toy's none fail and 19 drop -- the ones the shots cut off.
   *What that says about the number:* a joint failing in tension was already rare -- one solve
   in twenty-five at the old strength. Buildings come down because they are cut through, or their
   weight is off what is left (toppling, `check_stability`; a storey tipping or crushed,
   `gravity_check`). So this is not a big lever on how much falls; where it shows is an overhang
   holding on, and **a top held down by its studs when it stands off a corner** (the tip rule
   weighs studs at their lever, and follows it). `storey_probe` still tips a top off one corner
   at 4x, 6x and 8x, by a margin that is not steady (1.2 to 2.5 times what it can hold): if tops
   start standing on corners in play, that is this number too high.
   *What does not follow it, on purpose:* an earthquake's or a wind's sideways load
   (`DisasterContext.lateral`) is still weighed against 9.3 -- the disasters' strengths were set
   against it -- and a storey is crushed at the same load whatever a stud holds
   (`_gravity_fail` hands the check its limit over `times`). Whoever retunes the disasters takes
   three lines out.
   *Tests:* a headless run keeps the default whatever is saved in Options, as a test window does;
   a checkpoint carries the strength it was saved at and is loaded at it (the log's solves are
   that strength's). `stud_strength_probe` 9 (the name `stud_probe` is build mode's, for drawn
   studs). At the new default: collapse_probe 62, storey 4, far_rules 9, barrage 4, float 46,
   hang 10, snapshot 48, loopback 32, cap 17, dormant 33, debris 29; disaster_probe 153 of 155,
   the two that fail failing the same without this; `--jam --big` 4, `--checkpoint` 9, `--wreck`
   2, `--breaklag --big` 7, `--play` 15, `--groups --big` 23, `--dormant` 21.

### Done since, not from this list
* **Storey by storey** (d560a66, 2026-10-05): `BrickWorld.gravity_check` — a storey that cannot
  carry what is above it tips or crushes (`_gravity_fail`, `CRUSH_PER_STUD`). A building left
  standing on one corner comes down. `collapse_probe` "storeys".
* **Far collapses** (ea53a7d, c9995a8): no second standing copy of a falling section, dust drawn
  as dust, no white box for a demeshed tower, and a building given back mid-bands is drawn as it
  is. `collapse_probe` "farcut".

---

## 2. Waiting on a decision

* ~~One drawing per building for interiors~~ — **decided 2026-10-06:** per **storey group**, not
  per building (the towers are too big for one drawing); see §1.9 and
  [Interiors.md](Interiors.md) §8.2.
* **The unit solve** (storeys as single nodes in the stress solve). Not built, and less needed
  than it was: cascades finish in the tick (`BrickWorld.solve_structure` rounds), mega solving
  halved (1,368 → 690 ms over a `--big --shot`), and the storey check above now decides the case it
  was first wanted for. Build it only if solve time shows up again.
* ~~Collapses far off without the physics engine~~ — **decided 2026-10-06:** no. A far collapse
  stays physics, accurate, and is made cheap by rule instead; see §1.8.
* ~~Should a shot shatter a section that is falling?~~ — **decided 2026-10-13 (user): no.** "I'm
  trying to replicate real LEGOs breaking apart. A falling LEGO tower would likely stay as one
  piece until it hits something." So a piece in the air is cut only where a hit disconnects it
  (1.4) and lands whole, and the sixth it costs `--big --shot` (26.8 ms a frame against 20.5-21.7
  with it off, §3) is paid. **The test for every collapse rule from here: is that what a real
  brick model does?** ([BrickFailure.md](BrickFailure.md) is the note on what it does.) What that
  asks for next is §1.10.
* **Aim-ahead promotion** (`_aim_promote`, 100 m, kept 8 s) makes more buildings bricks while the
  player looks round. No spikes measured; if memory or frame time climbs, lengthen the dwell
  (`AIM_PROMOTE_TICKS`) or cap how many it keeps.

---

## 3. Measurements

**Read frame means with care: the passes run with V-Sync on** (the menu's default), so a frame is
16.7, 33.3 or 50 ms and nothing between. A pass whose frames go from 15 ms of work to 18 reads as
its mean doubling. The script ticks (`[prof]`) are not quantised; compare those first.

* **`--big --shot`, 2026-10-08: what 1.4 cost, and what was taken back.** Quiet machine throughout
  (editor closed, no other Godot before or after any run). Forty-odd runs; what they say first is
  how to read the pass at all:

  * **One run is not a measurement.** The same code read 27 ms a frame and 33 an hour apart, and
    the commit the 2026-10-07 figure below was taken on (17.8 ms, 23 frames over 33.3) read
    21.0-26.5 and 58-109 in four runs today: that figure was a lucky run. The machine also slows
    by a sixth over an hour of runs. **Only alternated runs compare** -- A, B, A, B -- three pairs
    or more; everything below is.
  * Frame means are V-Sync-quantised (above). Frames over 33.3 ms moves the same way and further.

  | compared, alternated | runs each | frames mean, ms | of 906 over 33.3 ms | ticks over 25 ms |
  |---|---|---|---|---|
  | just before 1.4 (aab167a) / just after (b5376ed) | 3 | 23.5 / **30.8** | 90 / **238** | 90 / 72 |
  | 1.4's three parts switched off for the run, one at a time: none / in-air rule / queued hit solve / rebuild limit | 2 | 29.9 / 27.1 / 25.8 / 32.5 | 215 / 144 / 139 / 293 | 48 / 48 / 49 / 76 |
  | in-air rule and queued hit solve both off, rebuild limit kept | 3 | 20.5-21.7 | 60-88 | 28-39 |
  | landings with a unit of their own a tick / without (the fix) | 6 | **28.8** / 33.9 | **190** / 308 | the same |
  | on top of that, a hit solved in the call / queued (the second fix) | 3 | **25.0** / 31.1 | **132** / 269 | **44** / 69 |
  | as the game is now / just before 1.4 | 3 | 26.8 / 23.4 | 149 / 93 | 69 / 59 |

  **What happened.** 1.4 (b5376ed) made this pass a third slower. Of its three parts the rebuild
  limit is a gain and stays; the cost was the other two together, and through one thing: **how many
  pieces are down and still moving**. Per tick, counted: pieces in the air are one piece on
  average and cost nothing; pieces down and moving were 26 against 19, and the physics solver
  takes 2.5-2.9 ms a tick for every thousand of their boxes. They stayed whole and moving because
  * the landing queue was starved (`IslandManager.WORK_MIN`): one unit of queue work a tick
    shared by the re-solves and the landings, re-solves first, and with a hit's solve queued a
    re-solve was nearly always waiting -- up to 25 landings stood in line, each a section that
    should have been broken along its storeys. **Fixed:** each queue has its own first unit;
  * a hit's solve, queued, ran once a piece a tick instead of once a blast, so a piece under fire
    shed less a tick, lay there longer and was hit again -- twice the hits on pieces that were
    down. It also made *more* long ticks, not fewer. **Taken back:** solved in the call, as before
    1.4. `_decide_owed` and the saved `landed` stay, for the solves that are still queued.

  **Where it stands:** 26.8 ms against 23.4 before 1.4, and 149 slow frames against 93. What is
  left is the in-air rule itself: a falling section that is shot is no longer stress-solved as if
  it stood on its lowest bricks, so it comes down whole (the peak is 19,000 boxes in motion
  against 8,000) where it used to arrive already in pieces. That rule is the game's rule for every
  brick -- nothing falls that is still connected and not broken by force -- and switching it off
  as well is the fastest this pass has run (20.5-21.7 ms). **A decision, not a bug** (§2): keep
  the rule and pay about a sixth in the heaviest pass there is, or let a shot shatter what is
  falling. Kept, until somebody says otherwise.

  **Tried, no gain that two to four runs could show:** a blast waking only what rested on what it
  removed (`support_gone`) instead of everything within four radii; not waking a piece a blast
  reached and took nothing from; the queues' 4 ms counted from when they start, not from the top
  of the tick; main's near tier off.
  Also in the worst ticks, unchanged by any of this: one piece's merged collision rebuilt in
  22.5 ms (15,099 bricks, 2,021 boxes); one landing's re-solve 38.4 ms (12,315 bricks); `stream`
  at 33-46 ms on ticks that are 0 or 2 in every four (the shells' pass and the detail/trim pass).
* **`--big --shot`, taken 2026-10-08 before any of that, one run each** (kept for the record; see
  the first point above for what one run is worth): as the game was 32.8 ms, 287 over 33.3, worst
  script tick 63.4, 50 ticks over 25; near tier off 34.1 / 294 / 55.5 / 63.
* **`--stress --buildings=200`, 2026-10-08, quiet** (as above): whole run mean **24.7 ms**, worst
  75.5, 302 of 2,874 frames over 33.3 ms (10.5 %). By phase, mean / worst: under fire 16.7 / 23.0;
  damage queue draining 18.9 / 52.4; collapsing 27.8 / 48.4; settled 37.6 / 75.5 (160 of 240 over
  33.3); trimmed 25.1 / 48.9. Worst script tick 45.1 ms, 93 ticks over 25 ms; mean per tick the
  biggest is `stream` 2.8 ms, then `hud` 1.1. A building given back 8.7 ms on average (54 of
  them), the worst 20.0 (2,850 bricks: dematerialise 7.1 + shell 12.0); a promotion 2.7 ms (200).
  Interior pieces a blast reached: 668, 41 of them laid as bricks, 163 ms in all. Peak 457.5 MB
  with 183 buildings resident, 260.7 MB after trimming. No earlier quiet run to set it against.
* **`--big --shot`, taken 2026-10-07** with the editor closed and no other Godot running when the
  batch began (not re-checked during the pass; on the user's saved settings, which were the menu's
  defaults but for brightness): frames mean **17.8 ms**, worst 67.4, 23 of 906 over 33 ms; worst
  script tick **55.1 ms**, 9 ticks over 25 ms (islands 21 + damage 16 + spawn 11 in the worst; one
  of 34.5 that is all `stream`, at tick 24); the slowest stand-in on the main thread 1.7 ms; worst
  `islands.tick` 21.0 ms. Off pieces that were hit: 58 bodies of 49-499 bricks (49 ms to make) and
  157 of 500 or more (385 ms) -- item 1.4. The log replays into the same structure. For
  scale, the day before, with other chats' Godot and Blender running, the same pass read 90 ms a
  frame and 26 ticks over 25.
* **Passes now run on the menu's default settings** (`TestWindow.use_default_settings`), not on
  whatever is saved in Options, so numbers and pictures are comparable from here on. They were
  not before: the `--far` crossfade control read 8.8 %, 6.4 %, 5.1 % or 4.7 % by the anti-aliasing
  that happened to be saved.
* ~~`--shot` queues ~1,000 blasts that land at eight a tick; with cascades finishing in the tick,
  towers come down while blasts are still landing, and those blasts shatter the falling chunks
  (one run made 136 bodies of 500+ bricks off hit pieces, another 4). Decide whether a queued blast
  should hit pieces that came loose after it was fired, or make the pass fire its blasts at once.~~
  **Decided 2026-10-14: it should, and the pass stays as it is.** What made it matter has gone: a
  piece is a rigid chunk (1.10 (1)), so a late blast on a falling one takes its bricks and cuts it
  only where it disconnects it -- 95-135 such hits a `--big --shot` now make 10-13 bodies, all of
  49-499 bricks, none bigger (three runs, 2026-10-13/14). In play a blast lands a tick or two after
  it is fired; the queue only stretches out in this pass, and changing how the pass fires would
  make every number in this section incomparable with the next.

---

## 4. Housekeeping

* ~~**Status notes not on main.**~~ Merged 2026-10-17 (`far-coarse-status`, 8 commits), with a
  section for the leftover-drawing fix (`--drawn`, 4931ed0).
* **`--walk` fails one check with storey groups on** ("gets past it rather than stopping dead",
  the debug camera's walker on a brick course under a beam): it ducks, then stays at the beam's
  lip. Not furniture in the way -- nothing overlaps it but the beam and the course, and a test
  step from where it stops is free. Every frame its move goes through (2 cm forward) and it is
  back where it was the next. With the rungs, or with the groups' collision boxes off, the same
  check passes by NOT ducking: the standing test misses the beam and the body goes through it
  12 cm deep. So the check was passing on a miss, and the walker's duck-under does not work; it is
  `DebugCamera._walk`, not interiors. The player pawn's same check (`--play`) passes either way.
  A stand-up probe a body's width ahead did not fix it (tried, reverted).
* **`--play`'s own duck-under check failed once** (2026-10-08, "standing on a brick it ducks under
  the beam and gets past": ducked, feet at 0.03 m -- off the brick course) and passed the three
  runs after it and every run before it that day. The pawn's version of the walker's check above;
  likely the same edge. One in about a dozen so far.
* ~~**`-- --groups --programs` fails one check**~~ -- **fixed 2026-10-14, in the check.** Traced:
  the parts counted were authored beds' -- one or two parts of seven over a hole in the floor, the
  bed's floor share 0.88-0.97 -- from the tick of the cut, until the section left. The guess
  below was right: by the rule an item stands while most of its floor is there (Interiors.md
  8.10), as a bed with nine tenths of its floor under it would, and the check counted the part
  of it over the hole. It now asks the rule's own question (`CityScene._groups_hanging`): what
  a group draws that its rooms, asked now, would not. With the drawing's floor update switched
  off it fails at once (55 ticks, up to 1,049 boxes), so it still catches what it is for. Both
  `--groups --big` and `--groups --programs --big` pass, 24 each.
  The note as it was: **`-- --groups --programs` fails one check** (found 2026-10-08; the same on the commit before
  stage 4, so not from it): "a section falls: ... none is left drawn over a floor that has gone" --
  1 tick, up to 3 boxes in the small city; 3 ticks, up to 9 with `--big`. Without `--programs` it
  passes. Not looked into. A guess, untested: an authored piece wide enough to stand on two floor
  panels keeps its place while most of its floor is still there (the rule, §8.10), and the gate
  counts its parts over the panel that has left -- which a built-in piece is too small to do.
  Either the rule or the gate's measure is wrong for wide pieces; trace which rows hang first.
* **A `--big --shot` run crashed as it closed** (2026-10-13, one run of nine: signal 11 after the
  whole report had printed; "2 RID allocations of type Mesh were leaked at exit", then
  `~ArrayMesh` with the renderer already gone). Two meshes outlive the scene -- a stand-in built
  on a worker and not collected, or a mesh kept in a static, are the places to look. It costs no
  result; it is not the machine switching itself off.
  *Looked at 2026-10-14:* not seen again in the twelve timing runs since, nor in any other city
  log of the two days -- once in about thirty `--big --shot` runs. What leaked was two indexed
  meshes and nothing else (no scene instance), which fits a stand-in still being built on a
  worker when the game quits more than a node left behind. `impostor_probe` leaks two meshes at
  every exit too, but with two scene instances, a material and a shader: nodes the probe never
  frees, not the same thing. Letting go of `ImpostorLod._lodded` when the last set leaves the
  tree (a static that does hold two meshes) did not change the probe's leak, so it was not kept.
  Still open; next step, if it comes back, is to wait for the islands' worker jobs on exit.
* **Red on main, 2026-10-17** (found while landing item 27; the same on main without it): `city.tscn
  -- --drawn` "whole, it draws nothing but bricks" (1,495 of 40,640 triangles with no brick
  behind them); `big_city.tscn -- --drawn` stops on a script error in `_drawn_stale` ("Out of
  bounds get index" on a PackedVector3Array) and hangs to the timeout; `city.tscn -- --breaklag`
  "drawn with the damage it has, not what it had" and "a hit taken while far shows on it" (the
  far tier: likely its checks read the shell, which Structures.md 2.1 no longer draws for a
  damaged building -- to rewrite against `_far_real`); `collapse_probe` "building 14: pushed
  over, it turns" fails 2 runs in 3 (0.0 deg), main as well.
* **Tests failing on main that are not this area's:** `squad_advance_probe` (flaky),
  `threat_style_probe` (crashes on exit after passing), and since the several-disasters merge
  collapse_probe "a lightning storm" (passed in the one run since main's c5314fa, 2026-10-08) and
  disaster_probe "a soldier in a meteor's ring runs out of it". `disaster_probe` "go over" and
  collapse_probe "rode it" vary with physics run to run. Since 2026-10-13 (found then; main as
  it was, before anything of that day's): collapse_probe "trapped" -- "asked again and again for a
  way there is not, it is trapped", 20.0 s, every run that morning -- the AI's, after its
  navigation changes; passing again by the afternoon, with main's later merges. And
  disaster_probe's "soldiers react": "the ring is gone from the AI's world once it lands" and
  "once out, neither is left" fail on main as it is (2026-10-13, with and without that day's
  stud strength).
  `impostor_probe` "no holes" was on this
  list: fixed 2026-10-08 -- the probe's camera was interpolated, so its pictures were taken on the
  way to where it had been put (Interiors.md §8.13).

---

## 5. Tools for looking

**View switches** (`scripts/render/debug_view.gd`, 2026-10-06), in play:

| Key | What | States |
|---|---|---|
| **7** | structure: bricks of buildings, shells, far boxes, pieces, crumbs | shown / see-through / hidden |
| **8** | interior pieces: a storey group's drawing, laid as bricks, riding a section | shown / hidden |
| **9** | items: a storey group's item drawing, loot | shown / hidden |

Only the drawing changes. What is hidden keeps its bricks, its collision and its shadow, and is
streamed and worked out as before -- so with 7 on hidden, what floats in the air is exactly the
interior that is spawned, and with 8 hidden as well, what is left is the items. The HUD's `view` line
says what is switched and counts what is drawn of each. Far boxes and impostor cards stay solid when
structure is see-through (they cut their own alpha) and go when it is hidden. A piece laid as bricks
draws its small parts with it, so 9 does not separate those. Today a generated city has no
items to hide: no authored item has a DETAIL part and nothing drops loot in the city scene.
Gate: `city.tscn -- --view --big` (10), which writes `shots/view_*.png`.

