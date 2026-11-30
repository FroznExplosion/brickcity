# Haunt Run — a run through, then a stand

Planning note, started 2026-11-30. Nothing here is built. It grows the defense
scene (Docs/Defense.md) into the game's mission shape.

User, 2026-11-30: like John Carpenter's Toxic Commandos (move through an area,
then defend at the end), but the run is more Left 4 Dead **without safe rooms**,
and the defense is more Dungeon Defenders. It is defended at the end, and
sometimes partway through. Everything is connecting brick. Ghosts possess
objects: **kinetic damage breaks the object, and once it is broken the ghost
takes plasma damage.** Example: walk through a haunted house while objects fly
at you, reach the basement, and hold it against ghosts pouring out of a portal.

## 1. The shape of a mission

```
 ENTER ──► RUN ──► HOLDOUT? ──► RUN ──► FINALE
 (yard)   (rooms,   (a short     (more   (the portal room:
          director  stand at a   rooms)  build, waves, seal it)
          haunts)   chokepoint)
```

| Phase | Feels like | What the player does | What it is made of |
|---|---|---|---|
| **Run** | Left 4 Dead | Pushes room to room. Furniture comes alive and flies at them. They break it (kinetic), then burn or box the spirit (plasma). They pick up studs and plasma. | A house from the room-module generator (section 4). Ghosts in FREE_ROAM mode. A pacing director (section 3). |
| **Holdout** (sometimes, mid-run) | An L4D crescendo, done as a tiny Dungeon Defenders | Hits a trigger (the stair door is jammed, the lights go out, a mirror cracks), drops a few towers from what they carry, and holds for 60 to 90 s. | The defense module on a lane graph laid through the rooms, with a small build budget. |
| **Finale** | Dungeon Defenders | Build phase, then waves out of the portal. Fights beside the towers. Ends when the **Seal** charges and closes the portal. | The defense scene as it is today, moved indoors: lanes, towers, two purses, rounds. |

**No safe rooms** means there is no point where the run stops and resets you.
What replaces the safe room:

- **The run never refills you for free.** Health, ammo and both purses carry
  through. What you spend in a holdout, you don't have at the finale. That is
  the main decision of the whole mode, and it comes from Toxic Commandos.
- **Valleys come from the director, not from a door.** After a peak the
  director gives a calm stretch. You get a breather, but you never get a
  checkpoint.
- **The house fights back where you have been.** A room you cleared can be
  re-haunted if you dawdle (the director's choice). Going back is never
  free either.

## 2. The ghost rule, everywhere

It is already built and stays the same in every phase (Defense.md 7,
`BaseGhost`):

| Layer | Hit by | When it is gone |
|---|---|---|
| **object** (what the ghost possesses: a chair, a lamp, a brick) | kinetic: the gun, the blaster, the cannon | the object breaks, the spirit comes out (EXPOSED) |
| **ectoplasm** (the ghost) | plasma: the player's beam on F, the trapper | a common is burnt out; a special bottoms out and must be **boxed** |

Two purses: broken objects pay **bricks** (studs), spirits put down pay
**plasma**. Neither weapon alone ends a ghost. That is what makes a team (or
one player with a gun and a beam) do both jobs.

**What changes in the house: the objects are real bricks.** In the defense
scene a ghost wears a block-out brick mesh. In the house it wears a piece of
the room's own furniture, which is made of bricks. When the object layer
takes damage, bricks come off. `DefenseBuild` already does this for towers:
health stays a number, and bricks are knocked out until the standing share
matches it. When the object breaks, the furniture falls apart as rubble that
stays in the room. So the house fills up with wreckage as you go, which tells
you where you have been.

## 3. The run: a director, not scripted spawns

The L4D part is pacing. A new `HauntDirector` reads **intensity** (damage
taken, ghosts near, time since the last fight) and moves through four states:

```
BUILD-UP ─► PEAK ─► RELAX ─► (quiet) ─► BUILD-UP ...
```

- **Ambient haunts:** in the rooms ahead and out of sight, the director
  **possesses** a few pieces of furniture (`GhostPropPool` picks what is
  possessable there). Wanderers in FREE_ROAM: melee ghosts hit once and
  scatter, throwers kite, exploders charge (all in `GhostBehavior` already).
- **Hordes:** at a peak, objects pour in from rooms behind and beside you.
- **Specials:** the five that exist (Hangman, Warden, Screamer, Mimic, Mire)
  are the L4D specials. The Mimic playing dead as furniture is the haunted
  house's best scare. The Screamer's scream calls a horde, the way the
  Boomer's bile does.
- **Plasma pickups and stud piles** sit where the director puts them, and
  there are fewer when you are doing well.
- **Fail state** (no safe rooms): a shared pool of lives, like Firefight's
  (`FirefightDirector`). A downed player can be revived; a dead one comes back
  at the next holdout or after a delay. Lose with no lives left.

## 4. The house: rooms from the workshop

The room-module generator (Docs/RoomModules.md) already does what a L4D map
needs. It snaps hand-built rooms together door to door, with a **start** and a
**finish** and a path through. So:

- `start` module = the front porch or foyer.
- `finish` module = **the portal room** (basement), which holds the finale
  lanes, its build spots, and the Seal.
- A module role or tag `holdout` = a room built to be held: a chokepoint, two
  or three ways in, marked lane nodes and build spots.
- Every module's furniture is possessable. Each furniture build becomes a
  `PossessablePropData` (weight from its brick count, `level_tags` from the
  module's theme: haunted house, later a supermarket, graveyard, arcade).
- Seeded: the same seed makes the same house and the same haunts (no global
  RNG, as the ghost pool already requires).

The first house can be made by hand (four or five rooms and a basement)
before the generator is asked to grow one.

## 5. The stands: Dungeon Defenders indoors

What exists in the defense scene works as it is, with these differences:

- **Lanes inside a building.** The baseplate has authored lanes. A holdout or
  basement needs a `LaneGraph` through doorways and down stairs. To start, it
  can be authored per module, with the lane nodes stored as markers in the
  module, like its doors. Later, `TDFunnel` (open ground) can let the
  player's walls shape the path.
- **The objective is the Seal, not a core.** It is a brick machine the player
  sets on the portal. It charges over the rounds, and the portal closes when
  it is full. If the Seal is destroyed, the mission is lost. Ghosts come out
  of the portal, and through cracks in the walls in later rounds (more
  spawns, like Dungeon Defenders' extra doors).
- **The towers come with you.** In Dungeon Defenders, your hero is your tower
  kit. Here, the player carries a **brick kit**: the tower types they have
  unlocked. They pay for them out of the purses they carried in, plus what the
  finale's waves pay. A holdout is a small version: only what you carry, and a
  build phase of a few seconds.
- **Build phase / combat phase** as today (B to build, Enter to send the wave),
  except the holdout's build phase is short and starts by itself.
- **Bonus: rebuild from rubble.** Bricks of broken furniture already lie
  around. Picking them up is how the bricks purse fills. It also makes the
  whole theme hang together: you build your defense out of the house that
  attacked you.

## 6. Order of work

Each step can be played on its own.

1. **One haunted room.** A hand-built room with brick furniture, possessed
   ghosts in FREE_ROAM flying at the player, kinetic breaks the furniture
   into bricks, the beam burns the spirit. New: a ghost wearing a real brick
   build instead of a mesh (the `DefenseBuild` pattern on a moving body).
2. **The basement finale.** The defense scene's rounds in one room: indoor
   lanes, portal spawns, the Seal instead of the core.
3. **The run.** Four or five hand-made rooms into the basement, the
   `HauntDirector` with intensity and ambient haunts, purses carried through,
   the lives pool.
4. **A holdout** mid-run: one holdout module, a short build, 60 to 90 s.
5. **Specials in the house**, tuned for corridors (the Mimic as furniture
   first).
6. **Grown houses** from the room-module generator, with seeds and themes.
7. **Co-op** (Multiplayer.md; the module's damage becomes host requests,
   Reference/boomer-border.md 0).

## 7. Open questions for the user

1. **Plasma through the object.** Today the beam reaches the spirit
   *through* an unbroken object (BoomerBorder's rule). Your description says
   the spirit takes plasma *once the object is broken*. Which one: keep
   "through", or make the object block plasma until it breaks? The second is
   simpler to read and makes the gun and the beam strictly two steps.
2. **Solo, bots or co-op first?** L4D and Toxic Commandos are built around a
   team of four. Solo is the cheapest place to start; AI teammates
   (`scripts/ai/squad`) are a big step.
3. **Losing without safe rooms:** a lives pool (proposed), checkpoints at
   holdouts, or restart the mission?
4. **Length:** how long is one mission? (Proposed: 15 to 25 min; a run of
   8 to 12 rooms, one holdout, a finale of 5 or 6 rounds.)
5. **Between missions:** does anything carry over (unlocked towers, guns from
   the loot system), or is every mission fresh?
