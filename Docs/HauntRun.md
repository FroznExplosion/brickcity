# Haunt Run — a run through, then a stand

Planning note, started 2026-11-30; decisions 2026-12-01 (section 7). Nothing here is built. It grows the defense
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
| **ectoplasm** (the ghost) | plasma, once the object is broken: the player's beam on F, the trapper (section 8.1) | a common is burnt out; a special bottoms out and must be **boxed** |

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
- **Fail state** (no safe rooms): a shared pool of lives and checkpoints
  (section 8.2).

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
   into bricks, the beam burns the spirit. First the damage rule of 8.1
   (it changes the defense gate too). New: a ghost wearing a real brick
   build instead of a mesh (the `DefenseBuild` pattern on a moving body).
2. **The basement finale.** The defense scene's rounds in one room: indoor
   lanes, portal spawns, the Seal instead of the core.
3. **The run.** Four or five hand-made rooms into the basement, the
   `HauntDirector` with intensity and ambient haunts, purses carried through,
   the lives pool and checkpoints, guns found on the way.
4. **A holdout** mid-run: one holdout module, a short build, 60 to 90 s.
5. **Specials in the house**, tuned for corridors (the Mimic as furniture
   first).
6. **The tower collection and loadout** (8.3), and a story of missions to
   unlock them.
7. **Grown houses** from the room-module generator, with seeds and themes.
8. **AI teammates, then co-op** (Multiplayer.md; the module's damage becomes host requests,
   Reference/boomer-border.md 0).

## 7. Decided (user, 2026-12-01)

1. **Plasma on a possessed object: some, but much less than kinetic.**
   Kinetic does nothing to a ghost (as today). **Plasma bullets** that hurt
   both layers are late game or a power-up. This changes the current rule
   (section 8.1).
2. **Solo first.** AI teammates and co-op later.
3. **A shared pool of lives, with checkpoints.** Checkpoints sit before and
   after every objective and holdout, plus a few during the run (section 8.2).
4. **Length as proposed:** 15 to 25 min, 8 to 12 rooms, one holdout, a
   finale of 5 or 6 rounds.
5. **Weapons are always new; towers are kept.** Guns are found during each
   mission (the loot system) and are gone after it. Towers unlock through the
   story and stay unlocked; before a mission the player equips a set of them,
   like Plants vs. Zombies' seed packets (section 8.3).

## 8. What the decisions mean

### 8.1 Damage, by layer

| | object (possessed thing) | ghost (ectoplasm) |
|---|---|---|
| kinetic (gun, blaster, cannon) | full | none |
| plasma (the beam, the trapper) | a fraction, about 0.2 (to tune) | full, **only once the object is broken** |
| plasma bullets (`energy_round`, late game or power-up) | full kinetic part | its plasma part, through the object |

Today `BaseGhost.take_packet` uses BoomerBorder's split routing: the element
part of a hit goes straight to its tuned layer, so plasma reaches the ghost
through an unbroken object. The new rule: while the ghost is POSSESSED,
plasma lands on the object layer at the reduced rate; once it is EXPOSED,
it lands on the ghost. The split routing stays for `energy_round` alone.
`energy_round` already exists, with a floor so it softens a special but
cannot finish it. The `VacuumBeam` and the trapper's beam drain by their own
path, not by packets, and must follow the same rule.

What this changes in the defense scene: the **trapper no longer burns a
ghost through its brick**. A plasma-only line now barely scratches
possessed bricks, so the kinetic towers and the plasma towers each need the
other more. The defense gate's checks that the trapper and the player's beam
burn a ghost inside a brick must change in the same commit.

### 8.2 Lives and checkpoints

- **The lives pool** (solo: three to start, to tune). Dying costs one life,
  and the player comes back after a few seconds at the last checkpoint passed,
  keeping the mission's state: the purses, the towers standing, the house as
  it is.
- **A wipe** (dying with no lives left) loads the last checkpoint as it was
  when it was reached. That means the purses, the gun, the towers and the
  rooms as they were then, and the pool refilled to what it held at that
  moment (at least one).
- **Where checkpoints are:** just before and just after every holdout and the
  finale's build phase, and one or two during the run (the director picks a
  room after a peak, never during one). A checkpoint is a marker in a
  module, like a door, so a grown house gets them where its rooms say.
- A checkpoint is **not a safe room**: nothing refills, no door closes, and
  the director keeps running.
- With co-op later, a downed player is revived by a teammate. A dead one
  comes back at the checkpoint, or when the team reaches the next one.

### 8.3 The tower collection and loadout

- **Unlocks:** each story mission gives one tower (or an upgrade). Unlocked
  towers stay unlocked, in the player's profile (`UserPaths` profile/).
- **The loadout:** before a mission the player picks a few towers to bring
  (slot count to tune, rising with the story). The mission screen shows what
  ghosts the house has, so picking is a choice, as in Plants vs. Zombies.
- In a mission, B builds only the equipped towers, in holdouts and at the
  finale alike. The kinetic / plasma sections of the build menu stay.
- The towers built so far (wall, blaster, cannon, ward, trapper) are the
  first unlocks. New ones are new brick builds in `content/base/builds/defense/`.
- **Guns:** each mission starts with a plain gun. Better ones are found in
  the house (stud piles, chests, specials' drops) from the loot roller and
  are gone at the end. Plasma bullets come as a found power-up or a late-game
  gun part.

## 9. Still open

1. Should something about the player carry over besides towers, such as a
   perk, a bigger lives pool, or a longer beam?
2. Tower upgrades: bought in the mission (U, as today), unlocked in the
   story, or both?
3. How many loadout slots at the start? (Proposed: 3, rising to 6.)
