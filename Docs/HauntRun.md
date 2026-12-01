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
| plasma bullets (`energy_round`, late game or power-up) | full | a common inside burns as the object breaks; a special is worn down to a floor, not finished |

Built 2026-12-01. `BaseGhost.take_packet` used BoomerBorder's split routing:
the element part of a hit went straight to its tuned layer, so plasma reached
the ghost through an unbroken object. Now, while the ghost is POSSESSED, every
element lands on the object, plasma at the matrix's energy-vs-object rate
(the defense's 0.25, or `BaseGhost.PLASMA_ON_OBJECT` when a matrix names
none). Once the object breaks, plasma lands on the ghost. The beam
(`VacuumBeam`, the player's and the trapper's) spent its whole output as
KINETIC on a possessed object (`shell_damage_ratio` 1.0); it is plasma now
(0.0). Plasma bullets are the existing `energy_round`: they hit the object at
full rate, and the vaporise rule burns the common inside as the object breaks.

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

## 9. Decided (user, 2026-12-01, later)

1. Nothing carries over between missions except the unlocked towers.
2. **Tower upgrades are bought in the mission** (U, as today) and are gone
   when it ends. Later, a Dungeon Defenders-like upgrade system (section
   10.6, not designed yet).
3. Loadout slots: 3 at the start, rising to 6.

## 10. One whole mission: "The Brickwell House"

A beat-by-beat plan for the first mission. It is the reference for what the
first playable has to do. Rooms are named so the beats can be followed; the
real house is built from room modules (section 4). Times are what a first
play should take, about 20 min in all.

**How the two halves play.**

- **The run plays like Left 4 Dead.** You keep moving forward, and the
  director decides when it is quiet and when it is not. You never know which
  chair is possessed. Specials break up the group (later, the team). Supplies
  are where the director puts them. Making noise calls a horde.
- **The stands play like Dungeon Defenders.** There is a build phase
  (lanes shown on the floor, place towers, Enter when ready), then a combat
  phase (waves come down the lanes while you fight beside your towers and
  repair and upgrade them), then a short build phase again. Plasma is the
  mana: it pays for plasma towers and your beam, and spirits put down pay it
  back.

**The Seal** ties the mission together. It is a brick machine you find in
the house, carry, and set down. It charges while you defend it. At the
holdout it burns open the cellar door; at the finale it closes the portal.
If it is destroyed, the stand is lost (section 10.4).

### 10.1 The beats

```
 YARD ─► FOYER ─► PARLOUR / DINING ─► LIBRARY ─► KITCHEN ─► CELLAR ─► PORTAL ROOM
  CP0                                   CP1      HOLDOUT       CP4      FINALE
                                                 CP2 ... CP3            CP5 ... win
```

| # | Where | Time | What happens | Teaches |
|---|---|---|---|---|
| 0 | **Yard and gate** | 1 min | Start: plain gun, beam, the loadout, 3 lives. A possessed garden gnome flies at you: the gun breaks it, a spirit comes out, the beam burns it. Studs and a plasma canister drop. **CP0.** | The two-step kill. Both purses. |
| 1 | **Porch and foyer** | 2 min | Scripted first scare: the coat rack and the umbrella stand come alive behind you. Then the director takes over at low intensity: two or three possessed things at a time. The chandelier is possessed and drops on you (an exploder in a round brick). | Watch every object. Exploders go off when broken: break them where they hurt ghosts. |
| 2 | **Parlour and dining room** | 3 min | The first peak. Dining: the plates and cutlery are a **thrower** (a swarm of clutter kiting you). Parlour: a **Mimic** is an armchair; it plays dead until you pass. The grandfather clock is the **noise trap**: break it and it strikes, which calls a horde out of the walls (like L4D's car alarm). | Clear rooms, or slip past. Leave the clock alone. |
| 3 | **Library** | 2 min | A relax valley: few ghosts, a chest with a better gun (loot roller), stud piles. **CP1** (the director puts it here, after the peak). | Guns are found, not kept. |
| 4 | **Kitchen: the holdout** | 3 min | The Seal sits on a cart by the cellar door, which is sealed with ectoplasm. Start it, and it burns the door open over 75 s. **CP2** just before. A short build phase (15 s, starts by itself) using only the purses you carry. Ghosts come from two doors (the dining room and the garden). A **Warden** plants in a doorway late in the stand. **CP3** after. | A small Dungeon Defenders: build fast, place on the lanes shown, mix kinetic and plasma. Spending now means less later. |
| 5 | **Cellar** | 3 min | Dark and tight. You push the Seal's cart ahead of you (it slows you; a ghost can knock it over). Wine barrels are exploders. A **Mire** leaves slowing slime in the corridor. A **Hangman** reels you out of the group from a coal chute. Ammo and plasma are thin; stud piles are plenty (you are about to build). **CP4** at the portal room's door. | Specials in close quarters. Save plasma. |
| 6 | **Portal room: the finale** | 7 min | A build phase of 45 s, with the lanes from the portal drawn on the floor. Set the Seal on the portal's rune circle. Five rounds (section 10.3). **CP5** after round 3. Between rounds: a short build phase of 15 s to build, U to upgrade, and repair. The Seal charges only during combat. When it is full, the portal folds shut, the ghosts left on the field burst, and the mission is won. | The full Dungeon Defenders loop. |

### 10.2 The run's director

`HauntDirector` (new, section 3), tuned for this house:

- **Intensity** rises with damage taken, ghosts within 8 m, and the gun
  firing. It falls over calm time. BUILD-UP until it passes a peak line,
  PEAK for 20 to 40 s, RELAX for 30 to 60 s with no new haunts in sight.
- **Ambient haunts:** the director keeps a few possessed objects in the next
  one or two rooms, never in sight when it wakes them. In FREE_ROAM, a melee
  object hits once and scatters, so the run feels jumpy, not like a wall of
  enemies.
- **Hordes** come at a peak, or from a noise trap, or from a Screamer.
  Objects pour in from rooms behind and beside you, along the rooms' doors.
  A horde is objects and free spirits, 10 to 20 at once.
- **Specials:** at most one alive at a time in mission 1; a new one comes
  20 s or more after the last is put down.
- **Re-haunting:** a cleared room behind you can be re-haunted (a few
  objects) if you hang back too long. Nothing respawns ahead of the last
  checkpoint.
- **Supplies:** plasma canisters, stud piles, health ("glue"), better guns
  in chests. There are fewer when you are doing well (low damage taken).
- **Pace:** if the player waits, it pushes (a haunt behind them). If they
  rush, it stops spawning ahead and lets them run into the next room's
  ambient haunts.

### 10.3 The finale's rounds

Lanes: the **portal** (centre, always), the **coal chute** (left, from
round 2), a **crack in the wall** (right, from round 4), and the **cellar
stair** behind you (round 5: the house you came through re-haunts).

| Round | What comes | The lesson |
|---|---|---|
| 1 | Possessed bricks and cellar junk, portal only | Walls and blasters break objects; the trapper handles spirits. |
| 2 | Plus throwers, and the coal chute opens | Two lanes; a thrower shoots over walls. |
| 3 | Free spirits (they walk through brick walls) and exploders | You need a ward, not a wall. |
| 4 | The crack opens; a Screamer and a Warden | Three lanes. A special has to be boxed. |
| 5 | All four lanes, then the **boss**: the boiler, possessed by a big special that opens into a brood (several commons) when its shell breaks | Everything at once. |

Dungeon Defenders rules carried over:

- **Build phase and combat phase.** Lanes are drawn during the build phase.
  Enter ends it early (and pays a small bonus, as it does today).
- **The hero fights.** The player's gun and beam matter as much as the
  towers. They are what handles a leak, a special or a broken wall.
- **Repair** (to add): hold a key on a damaged tower to rebuild its bricks
  from the bricks purse. `TDRepair` exists in the module but skips a
  `DefenseBuild` today.
- **A build limit** (to add, like Dungeon Defenders' defense units): a cap on
  towers per stand, so the purses are not the only limit.
- **Upgrades** with U, in the mission only.
- **Wave preview** (to add): before each round, the HUD shows what is coming
  and down which lane (as in Plants vs. Zombies).

### 10.4 Checkpoints and lives in this mission

Three lives, shared (solo: yours). CP0 at the gate. CP1 in the library. CP2
before the holdout and CP3 after it. CP4 at the portal room's door. CP5
after finale round 3. Dying costs a life and puts you back at the last
checkpoint passed; the mission keeps its state. Losing the Seal costs a life
too, and loads the last checkpoint as it was. Losing the last life loads it
as well. That includes the towers standing
then, the purses, and the gun.

### 10.5 What has to be built for it

In the order of section 6, with what each beat needs:

| Piece | Needed by | Exists? |
|---|---|---|
| Damage rule of 8.1 | every beat | **built 2026-12-01** |
| A ghost wearing a real brick furniture build | beats 0 to 5 | no: the `DefenseBuild` pattern on a moving body |
| Furniture builds (gnome, coat rack, armchair, plates, clock, barrels, boiler) | beats 0 to 6 | partly: room furniture exists; it needs `PossessablePropData` per build |
| FREE_ROAM ghosts in rooms | beats 0 to 5 | yes (`GhostBehavior`) |
| `HauntDirector`: intensity, ambient haunts, hordes, supplies | beats 1 to 5 | no |
| Noise trap (the clock) | beat 2 | no: a possessable object with a `on_broken` that calls a horde |
| Specials in a house (Mimic, Warden, Mire, Hangman, Screamer) | beats 2, 4, 5, finale | yes for defense, untested in FREE_ROAM |
| Loot chests, stud piles, plasma canisters, glue | beats 0, 3, 5 | the loot roller exists; pickups need wiring |
| The Seal: carried, set down, charges, can be destroyed | beats 4 to 6 | no: a `TDObjective` that charges, on a cart |
| Lanes through rooms and doors | beats 4, 6 | no: lane nodes as module markers |
| Holdout: auto build phase, two lanes, short stand | beat 4 | the defense module, made short |
| Finale: four lanes that open by round, boss | beat 6 | the defense module; lanes opening by round and the boss are new |
| Repair, build limit, wave preview | beats 4, 6 | no |
| Checkpoints: save and load mission state | every beat | no |
| Lives pool, death and respawn | every beat | Firefight has one to copy |
| Loadout screen | before beat 0 | no |
| The house itself: 8 rooms by hand | every beat | rooms and modules exist; this house does not |

### 10.6 Later: a Dungeon Defenders upgrade system

Not designed. To decide later: whether towers get a permanent level from
the story (on top of U in a mission), whether the player gets stats (beam
strength, build speed), and whether that would break the decision that
nothing carries over except towers.
