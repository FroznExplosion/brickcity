# Haunt Run — rush in, explore, rush down, stand

Planning note, started 2026-11-30; decisions 2026-12-01 (sections 7 and 9);
difficulty, boons, the spawn director and the emergency build planned
2026-12-06 (section 13); all but boons built the same day (13.10).
Built so far: the damage rule (8.1), the first haunted room (section 11) and
one whole relic mission in placeholder box rooms (section 12). It grows the defense scene
(Docs/Defense.md) into the game's mission shape.

User, 2026-11-30: like John Carpenter's Toxic Commandos (move through an area,
then defend at the end), but the run is more Left 4 Dead **without safe rooms**,
and the defense is more Dungeon Defenders. It is defended at the end, and
sometimes partway through. Everything is connecting brick. Ghosts possess
objects: **kinetic damage breaks the object, and once it is broken the ghost
takes plasma damage.** Example: walk through a haunted house while objects fly
at you, reach the basement, and hold it against ghosts pouring out of a portal.

User, 2026-12-01: the house itself is explored, not run through. Shoot-em-up
on the way to the house and on entering it, then free exploration like the
original Luigi's Mansion (find the way or the artifact, fighting ghosts in
some rooms, mostly calm and slow), then shoot-em-up down into the basement,
and the defense there.

## 1. The shape of a mission

```
 APPROACH ──► ENTRY ──► EXPLORE ──────────────► DESCENT ──► DEFENSE
 (rush to     (rush:    (Luigi's Mansion:       (rush:      (Dungeon Defenders:
  the house)   the door  a hub, rooms woken by   the house   build, 3 rounds,
               slams)    you, find the Seal,     wakes up)   a boss round 4)
                         a small holdout at
                         its assembly)
```

| Phase | Feels like | What the player does | What it is made of |
|---|---|---|---|
| **Approach** | Left 4 Dead | Pushes along a linear path to the house. Possessed garden things come in waves. | An outdoor path. The director in RUSH mode (section 3). |
| **Entry** | A Left 4 Dead crescendo | The door slams; the foyer erupts. Fights until the house settles. | The first room. RUSH, one big peak, then the gear change. |
| **Explore** | Luigi's Mansion | Wanders a hub of rooms to find the pieces of the Seal. Rooms stay dormant until disturbed, then lock for a room fight. Mostly calm and slow. | Rooms from the module generator around a hub (section 4). The director in EXPLORE mode. |
| **Holdout** (when the Seal is put together) | A tiny Dungeon Defenders | Assembles the Seal, which takes about 60 s; ghosts come for it; drops a few towers from what they carry. | The defense module on lanes through one room, a small build budget. |
| **Descent** | Left 4 Dead | The house wakes up. Pushes through the rooms already explored, now flooded, to the cellar and the portal. | RUSH mode over the known rooms. |
| **Defense** | Dungeon Defenders | Build phase, then three rounds out of the portal (four with a boss). Fights beside the towers. Ends when the **Seal** is charged and closes the portal. | The defense scene as it is today, moved indoors. |

**The change of pace is the point.** The rush parts make the calm part tense,
and the calm part makes the rush and the defense feel big. Each change must
be loud: lights, music, and doors locking or unlocking say which game you are
in now.

**No safe rooms** means there is no point where the mission stops and resets
you. What replaces the safe room:

- **Nothing refills for free.** Health, ammo and both purses carry through.
  What you spend exploring (rebuilding a stair) or in the holdout, you don't
  have at the defense. That is the main decision of the whole mode, and it
  comes from Toxic Commandos.
- **Breathers come from the house, not from a door.** The explore phase is
  calm, but a wanderer can still find you, and a room can still wake.
  Checkpoints (8.2) save progress; they never refill or protect you.
- **The house fights back where you have been.** The descent floods the
  rooms you explored. Going back is never free.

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

## 3. The director: three modes

A new `HauntDirector` runs the whole mission, in a different mode per phase:

| Mode | Phases | What it does |
|---|---|---|
| **RUSH** | approach, entry, descent | Left 4 Dead pacing. It reads **intensity** (damage taken, ghosts near, the gun firing) and cycles BUILD-UP ─► PEAK ─► RELAX. Ambient haunts ahead, out of sight; hordes at a peak. |
| **EXPLORE** | explore | Rooms are dormant until the player disturbs them (section 10.3). A few wanderers in the halls, never hordes. If the player makes no progress for a few minutes, the house gets **restless**: more wanderers, a door slams somewhere. That keeps it from stalling without a visible timer. |
| **STAND** | holdout, defense | Hands over to the defense module's wave director: rounds, lanes, build phases. |

In every mode:

- **Ghosts** are FREE_ROAM outside the stands: melee ghosts hit once and
  scatter, throwers kite, exploders charge (all in `GhostBehavior` already).
  In a stand they walk lanes (DEFENSE mode).
- **Specials:** the five that exist (Hangman, Warden, Screamer, Mimic, Mire).
  In RUSH they are Left 4 Dead's specials (the Screamer calls a horde, the
  way the Boomer's bile does). In EXPLORE they guard the Seal's pieces, like
  Luigi's Mansion's portrait ghosts: worn down with the beam and boxed.
- **Supplies** (plasma canisters, stud piles, glue for health, guns in
  chests) are where the director puts them, fewer when you are doing well.
- **Fail state** (no safe rooms): a shared pool of lives and checkpoints
  (section 8.2).

## 4. The house: rooms from the workshop

The room-module generator (Docs/RoomModules.md) snaps hand-built rooms
together door to door, with a **start** and a **finish** and a path through.
The house uses that, with a **hub** in between:

- The approach is outdoors: a path, not modules.
- `start` module = **the foyer**: the entry's room, then the hub the
  explore phase branches from (both floors).
- Rooms grown off the hub are the explore phase. The generator places the
  Seal's pieces in rooms away from the hub, and rebuild spots (10.3) on the
  way to some of them.
- A module role or tag `holdout` = where the Seal is put together: a room
  with two or three ways in, marked lane nodes and build spots.
- `finish` module = **the portal room** (basement), reached through the
  cellar door, which opens only when the Seal is put together. It holds the
  defense's lanes, its build spots and the portal.
- Every module's furniture is possessable. Each furniture build becomes a
  `PossessablePropData` (weight from its brick count, `level_tags` from the
  module's theme: haunted house, later a supermarket, graveyard, arcade).
- Seeded: the same seed makes the same house and the same haunts (no global
  RNG, as the ghost pool already requires).

The first house can be made by hand (a foyer, six or seven rooms on two
floors, a cellar and the portal room) before the generator is asked to grow
one.

## 5. The stands: Dungeon Defenders indoors

What exists in the defense scene works as it is, with these differences:

- **Lanes inside a building.** The baseplate has authored lanes. A holdout or
  basement needs a `LaneGraph` through doorways and down stairs. To start, it
  can be authored per module, with the lane nodes stored as markers in the
  module, like its doors. Later, `TDFunnel` (open ground) can let the
  player's walls shape the path.
- **The objective is the Seal, not a core.** It is a brick machine the player
  sets on the portal. It charges over the rounds, and the portal closes when
  it is full. If the Seal is destroyed, the stand is lost (8.2). Ghosts come out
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

1. **One haunted room** (built, section 11). A hand-built room with brick furniture, possessed
   ghosts in FREE_ROAM flying at the player, kinetic breaks the furniture
   into bricks, the beam burns the spirit. The damage rule of 8.1 is done.
   New: a ghost wearing a real brick build instead of a mesh (the
   `DefenseBuild` pattern on a moving body).
2. **A room that wakes** (built, section 11). The same room, dormant until disturbed: the doors
   lock, the fight, the lights come on when it is cleared (10.3).
3. **The basement defense.** The defense scene's rounds in one room: indoor
   lanes, portal spawns, the Seal instead of the core, three rounds and a
   boss round.
4. **The explore phase.** A hand-made foyer and six or seven rooms, the
   Seal's pieces, a rebuild spot, the map, EXPLORE mode with the restless
   house; then the holdout where the Seal is put together.
5. **The rush phases.** The `HauntDirector`'s RUSH mode: the approach, the
   entry crescendo, the descent through the known rooms. Purses carried
   through, the lives pool and checkpoints, guns found on the way.
6. **Specials in the house**: as RUSH specials, and as the guards of the
   Seal's pieces (the Mimic as furniture first).
7. **The tower collection and loadout** (8.3), and a story of missions to
   unlock them.
8. **Grown houses** from the room-module generator, with seeds and themes.
9. **AI teammates, then co-op** (Multiplayer.md; the module's damage
   becomes host requests, Reference/boomer-border.md 0).

## 7. Decided (user, 2026-12-01)

1. **Plasma on a possessed object: some, but much less than kinetic.**
   Kinetic does nothing to a ghost (as today). **Plasma bullets** that hurt
   both layers are late game or a power-up. This changes the current rule
   (section 8.1).
2. **Solo first.** AI teammates and co-op later.
3. **A shared pool of lives, with checkpoints.** Checkpoints sit before and
   after every objective and holdout, plus a few during the run (section 8.2).
4. **Length as proposed:** 15 to 25 min. (Rooms and rounds changed later:
   section 9.)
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
other more. The ghost probe's checks of the old rule were rewritten with it;
the defense gate passed unchanged (44/44).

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
   Boons earned by clearing missions on a difficulty would carry over too
   (section 13.2), but they are **deferred** (user, 2026-12-06), so this stands.
2. **Tower upgrades are bought in the mission** (U, as today) and are gone
   when it ends. The permanent side is the boons of section 13.2.
3. Loadout slots: 3 at the start, rising to 6.
4. **The house is explored, not run through** (user, 2026-12-01): rush to
   the house and on entering it, Luigi's Mansion-style exploration inside to
   find the way down (the Seal), rush down into the basement, then the
   defense. Section 1 and section 10.
5. **The defense has 3 rounds.** A mission with a boss adds it as round 4.

## 10. One whole mission: "The Brickwell House"

A beat-by-beat plan for the first mission. It is the reference for what the
first playable has to do. Rooms are named so the beats can be followed; the
real house is built from room modules (section 4). Times are what a first
play should take, about 22 min in all.

```
intensity
 high │ ███                ██                     ████  ██████████
      │ ███ ██            ████                   █████  ██████████
  low │ ███████ ░░ ░█░░ ░░ ░░░█░ ░░░ █░ ░         █████  ██████████
      └────────────────────────────────────────────────────────────
        APPROACH  ENTRY   EXPLORE (room fights █, calm ░)  DESCENT  DEFENSE
         3 min    2 min        7–9 min        (holdout)    2–3 min  6 min
```

**How the parts play.**

- **The rush parts play like Left 4 Dead.** You keep moving forward, and the
  director decides when it is quiet and when it is not. You never know which
  object is possessed. Making noise calls a horde.
- **The explore part plays like Luigi's Mansion.** It is quiet and slow. You
  choose where to go. Rooms hold their ghosts until you disturb them. You
  search by breaking things. Each room you clear lights up for good.
- **The stands play like Dungeon Defenders.** There is a build phase
  (lanes shown on the floor, place towers, Enter when ready), then a combat
  phase (waves come down the lanes while you fight beside your towers and
  repair and upgrade them), then a short build phase again. Plasma is the
  mana: it pays for plasma towers and your beam, and spirits put down pay it
  back.

**The Seal** ties the mission together. It is a brick machine in three
pieces, hidden in the house. Put together, it opens the cellar door. Set on
the portal, it charges while you defend it, and closes the portal when it is
full. If it is destroyed, the stand is lost (10.6).

### 10.1 The beats

```
 GARDEN PATH ─► FOYER ═► (hub) ─┬─ parlour      ─┐
   CP0           CP1            ├─ dining room   │
                                ├─ library  [piece 1, Mimic]
                                ├─ upstairs: bedrooms, nursery [piece 2, Hangman]
                                ├─ attic (behind a rebuild spot) [piece 3]
                                └─ conservatory: HOLDOUT, the Seal put together
                                     CP2 ... CP3
 ─► (the house wakes) DESCENT back through the hall ─► CELLAR ─► PORTAL ROOM
                                                       CP4       DEFENSE, CP5 ... win
```

| # | Phase | Where | Time | What happens | Teaches |
|---|---|---|---|---|---|
| 0 | Approach | **Garden path** | 3 min | Start: plain gun, beam, the loadout, 3 lives. **CP0.** A linear path to the porch. A possessed gnome first, alone: the gun breaks it, a spirit comes out, the beam burns it. Then RUSH: gnomes, fence posts, tombstones and wheelbarrows in waves, a first small horde at the gate. | The two-step kill. Both purses. |
| 1 | Entry | **Foyer** | 2 min | The front door slams behind you. The foyer erupts: the coat rack, the umbrella stand, portraits, a horde out of the walls, the chandelier (an exploder in a round brick) dropping. You fight until the house settles. Then the **gear change**: the lights flicker back, the music drops, it goes quiet. **CP1.** | Fight in a room; exploders go off when broken. The quiet means the game has changed. |
| 2 | Explore | **The hub and its rooms** | 7–9 min | The foyer is the hub; rooms branch off on two floors. The map shows rooms dark (not yet cleared) or lit. Find the three pieces of the Seal (10.3). | Choose your way. Watch for the tells. Spend bricks to get through, or keep them. |
| 3 | Holdout | **Conservatory** | 2 min | Bring the pieces to the Seal's frame. Putting it together takes 60 s, and the house sends ghosts for it from the garden doors and the hall. **CP2** before. A short build phase (15 s, starts by itself) using only the purses you carry. **CP3** after. | A small Dungeon Defenders: build fast, on the lanes shown, mix kinetic and plasma. Spending now means less later. |
| 4 | Descent | **Hall, kitchen, cellar** | 2–3 min | The Seal is whole and the whole house wakes: the lit rooms go dark, and the halls you explored flood with hordes as you push to the cellar door. You carry the Seal (it slows you; a ghost can knock it out of your hands). Cellar: dark and tight, wine barrels that are exploders, a **Mire**'s slowing slime. **CP4** at the portal room's door. | The house you learned is the map you run. Save plasma. |
| 5 | Defense | **Portal room** | 6 min | A build phase of 45 s, lanes from the portal drawn on the floor. Set the Seal on the portal's rune circle. Three rounds, then the boss round (10.5). **CP5** after round 3. Between rounds: 15 s to build, U to upgrade, repair. The Seal charges only during combat. When it is full, the portal folds shut, the ghosts left burst, and the mission is won. | The full Dungeon Defenders loop. |

### 10.2 The director in this house

- **RUSH** (approach, entry, descent): intensity rises with damage taken,
  ghosts within 8 m and the gun firing, and falls over calm time. BUILD-UP
  until a peak line, PEAK for 20 to 40 s, RELAX for 30 to 60 s. Ambient
  haunts in the stretch ahead, never woken in sight. Hordes of 10 to 20
  objects and free spirits at a peak, or when the player breaks a noise
  trap. At most one special alive. In the descent the hordes come out of the
  rooms you explored, through their doors.
- **EXPLORE** (the house): each room has its resident ghosts, dormant
  (10.3). Two or three wanderers in the halls and stairs at a time, single
  possessed objects that hit once and scatter. No hordes. **Restless house:**
  if no room is cleared and no piece found for about 3 minutes, more
  wanderers come and a door slams somewhere near; it settles again when you
  make progress.
- **Supplies:** studs and plasma from broken furniture (searching), chests
  with a better gun (loot roller) in two rooms, glue for health. Fewer when
  you are doing well.

### 10.3 Exploring: rooms that wake

A room is **dormant**, **awake** or **cleared**.

- **Dormant:** its possessed objects sit still, but they give a **tell**: a
  cup rattles, a chair turns a little, a book slides out. A watchful player
  can strike first (break one before it wakes) or leave the room alone.
- **Waking it:** by a **trigger** in the room (opening the wardrobe, touching
  the piano, picking up a clue or a Seal piece) or by breaking a possessed
  object. Then the doors lock (bricks slam across them) and it is a **room
  fight**: every resident ghost wakes at once, like Luigi's Mansion.
- **Cleared:** when the last resident is put down, the doors unlock and the
  lights come on. A lit room stays calm in EXPLORE (wanderers may pass
  through) and shows lit on the map.
- **Searching is breaking.** Ordinary furniture is brick too: the gun breaks
  it and studs, plasma or a clue fall out. Kinetic damage is exploring as
  well as fighting.
- **Rebuild spots: build your way through.** A collapsed stair to the attic,
  a hole in a floor, a blocked dumbwaiter. Each is a marked gap: place
  bricks from your purse with build mode (B) to fill it. It costs bricks you
  would otherwise spend on towers.
- **The Seal's pieces, and who guards them** (this house):

  | Piece | Room | Guard |
  |---|---|---|
  | 1 | Library | A **Mimic**: an armchair that plays dead until you take the piece |
  | 2 | Nursery, upstairs | A **Hangman** in the wardrobe, reeling you across the room |
  | 3 | Attic, behind the rebuild spot (the stair) | A **Warden** that plants in the attic's only doorway |

  A special is worn down with the beam and boxed in a trap (a thrown
  `AnchorTrap`, or a trapper built there). The piece drops when it is boxed.
- **Rooms with nothing in them** still matter: the parlour holds the noise
  trap (the grandfather clock: break it and it strikes, waking every dormant
  room on that floor at once), and the dining room's plates and cutlery are
  a **thrower**.

### 10.4 The holdout

The conservatory is a `holdout` module: glass walls, two garden doors and
the hall door, marked lanes and build spots. The Seal's frame stands in the
middle. Setting the third piece in starts the assembly (60 s) and the stand:
a 15 s build phase, then ghosts down the three lanes, with a **Screamer**
late in it. When the Seal is whole the stand ends, and the descent begins.

### 10.5 The defense

Three rounds, and a boss round when the mission has a boss (this one does).
**The boss is always one of the ghost's creatures** (here a big special in
the boiler), never the ghost himself: he never fights before the ghost
realm finale (Docs/EstateStory.md 2, 7; 2026-12-08). Lanes: the **portal** (centre, always), the **coal chute** (left, from
round 2), and the **cellar stair** behind you (round 3: the house you came
through re-haunts).

| Round | What comes | The lesson |
|---|---|---|
| 1 | Possessed bricks and cellar junk, portal only | Walls and blasters break objects; the trapper and the beam handle spirits. |
| 2 | Plus throwers and free spirits (they walk through brick walls); the coal chute opens | Two lanes. A thrower shoots over walls. You need a ward, not only a wall. |
| 3 | Exploders, a Warden; the cellar stair opens | Three lanes, one behind you. A special has to be boxed. |
| 4 (boss) | **The boiler**, possessed by a big special. Its shell takes the gun and the blasters a long time; when it breaks it opens into a brood (several commons), and its spirit has to be boxed. Commons keep coming down all three lanes. | Everything at once. |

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

### 10.6 Checkpoints and lives in this mission

Three lives, shared (solo: yours). CP0 at the start of the path. CP1 in the
foyer once the house settles. CP2 before the holdout and CP3 after it. CP4
at the portal room's door. CP5 after defense round 3, before the boss.
Dying costs a life and puts you back at the last checkpoint passed; the
mission keeps its state (rooms stay cleared, pieces stay found). Losing the
Seal costs a life too, and loads the last checkpoint as it was when it was
reached: the towers standing then, the purses, the gun, the rooms. Losing
the last life loads it the same way.

### 10.7 What has to be built for it

In the order of section 6, with what each beat needs:

| Piece | Needed by | Exists? |
|---|---|---|
| Damage rule of 8.1 | every beat | **built 2026-12-01** |
| A ghost wearing a real brick furniture build | every beat | **built** (`WornBuild`, section 11) |
| Furniture builds (gnome, coat rack, armchair, plates, clock, barrels, boiler) | every beat | **built** (`EstateFurniture`, 14 builds, section 12.6) |
| FREE_ROAM ghosts | beats 0 to 4 | yes (`GhostBehavior`) |
| Room states: dormant, awake (doors lock), cleared (lights on); tells; triggers | beat 2 | **built** (`HauntRoom`, section 11) |
| The map: rooms dark or lit, pieces found | beat 2 | no |
| Rebuild spots: a marked gap filled with bricks in build mode | beat 2 | no: build mode exists, a gap that counts as filled is new |
| The Seal: three pieces, a frame, carried, set down, charges, can be destroyed | beats 2 to 5 | **built** (section 12.2) |
| A thrown `AnchorTrap` (to box a special away from a trapper) | beat 2 | BoomerBorder's trap exists; throwing it is new (Defense.md 4.2) |
| `HauntDirector`: RUSH, EXPLORE (restless house), STAND | every beat | **built** (section 12.1) |
| Noise trap (the clock) | beat 2 | **built** (the clock's shell breaking wakes every dormant room, a RUSH peak) |
| Specials in a house (Mimic, Hangman, Warden, Mire, Screamer) | beats 2 to 5 | yes for defense, untested in FREE_ROAM |
| Loot chests, stud piles, plasma canisters, glue | every beat | the loot roller exists; pickups need wiring |
| Lanes through rooms and doors | beats 3, 5 | in data (`MissionHouse.holdout_lanes` / `defense_lanes`); markers in the House chat's shell later |
| Holdout: auto build phase, three lanes, short stand | beat 3 | **built** (`HauntStand`, section 12.4) |
| Defense: lanes that open by round, a boss round | beat 5 | **built** (`HauntStand`, section 12.4) |
| Repair, build limit, wave preview | beats 3, 5 | no |
| Checkpoints: save and load mission state | every beat | **built** (`MissionState` snapshots, section 12.3) |
| Lives pool, death and respawn | every beat | **built** (section 12.3) |
| Loadout screen | before beat 0 | no |
| The house itself: a path, a foyer, 6 or 7 rooms, a cellar, the portal room, by hand | every beat | rooms and modules exist; this house does not |

### 10.8 Risks

- **The gear change must be loud.** If the player cannot tell "explore now"
  from "survive now", the quiet part reads as a lull, not a different game.
  Lights, music and doors carry it.
- **Exploring can stall.** Clear goals (three pieces), the map, and the
  restless house guard against it. No piece is hidden where only a guide
  would find it.
- **Co-op, later:** exploring rewards splitting up (as Luigi's Mansion 3
  does), and the rush parts punish it. That is good variety, but a dead
  player needs a way back: respawning at the hub when the others clear a
  room.

### 10.9 Later: a Dungeon Defenders upgrade system

Planned 2026-12-06: section 13 (difficulty tiers, boons earned per mission
and tier, the budget spawn director, modifiers, the emergency build).

## 11. Built: the first haunted room (2026-12-01)

`scenes/estate/haunt_room.tscn`, code in `scripts/estate/mission/` (moved 2026-12-04, Docs/Estate.md 7 stage 0). Steps 1 and 2 of section 6.

```
godot --path . res://scenes/estate/haunt_room.tscn
godot --headless --path . --fixed-fps 60 res://scenes/estate/haunt_room.tscn -- --gate
godot --path . --fixed-fps 60 res://scenes/estate/haunt_room.tscn -- --gate --shot
```

A dark hall leads to a parlour with a bookcase and a piano (plain brick
furniture), and a chair, a table and a lamp that are possessed. The room is
dormant: the three sit still as furniture, and now and then one jolts. Walk up
to the piano (or hit one of them) and the room wakes: bricks slam across both
doorways, the lights stutter, and the furniture flies at you (melee ghosts hit
once and scatter; the lamp is an exploder). The gun breaks furniture into its
bricks; the beam on F burns the spirits that come out and only chips
furniture. The last one put down clears the room: the doors open and the
lights come on. The wreckage stays. Broken furniture pays bricks; spirits
burnt pay plasma; the beam burns plasma.

| Piece | What it is |
|---|---|
| `HauntFurniture` | Furniture as `BuildRecipe` builds: chair, table, lamp, bookcase, piano. Read like the defense builds: the player's library (`builds/haunt/<id>.json`), a content pack's, else the recipe in code. Weight per piece; object health 7 per brick, at least 60. |
| `WornBuild` | A ghost's furniture as real bricks. A chunk in the scene's `BrickWorld` (the room uses `DefenseBricks`) with no body of its own; the ghost's collider takes the hits and its health pool keeps the number. The ghost's visual is the build's mesh. As the object layer falls, bricks are split off and thrown (60% of them by the break); at the break every brick left comes off as rubble. Made with `prop_for` before the ghost enters the tree. |
| `HauntRoom` | One room's DORMANT / AWAKE / CLEARED. Residents dormant with their behaviour off; tells (a jolt of the drawn furniture) every 2.5-5 s with the player within 14 m; triggers (a point and a radius); a hit on any resident wakes it. Awake: a brick bar laid across each doorway (`DefenseBricks.lay`), residents kept inside the room's bounds. Cleared: bars gone, lights on. |
| `HauntRoomScene` | The test room, the player (FpsRig, PlayerKit, the plasma beam), the two purses, and the gate. |

Changed elsewhere for it: `DefenseBricks.rubble_seconds` (the house keeps its
wreckage; 600 s here, the defense's 25 unchanged) and `DefenseBricks.shed` (a
split off a chunk that is not a tower); `BaseGhost.fling_debris` (off for
furniture: its own bricks are the debris).

**The gate**, 20 checks: dormant, dark and open at the start; the residents
are bricks (chair 12, table 6, lamp 8); they sit still on the floor; a tell
comes; the piano wakes the room; the doors lock (a ray through the doorway
hits bricks); everyone fights; the beam only chips the table and burns
plasma; kinetic hits knock bricks off before the break, and the break throws
every brick; the player's gun breaks the chair; the beam burns the spirits
out; the purses pay; the room clears, the doors open, the lights come on; no
resident left the room; the wreckage lies in it. Passes headless and in a
window (Linux, software Vulkan, 2026-12-01).

**Not yet:**

1. **A thrower can't wear furniture.** A thrower's visual is a swirl of copies
   of its prop, not one mesh, so `WornBuild` doesn't draw it. Dining-room
   plates (10.3) need a cluster of small builds.
2. **Plain furniture can't be broken.** The bookcase and piano are laid
   bricks with a body; searching by breaking (10.3) needs them to take hits,
   as a `DefenseBuild` does.
3. **Ghosts move through furniture.** They set their position; only the
   room's walls hold them (by the bounds clamp).
4. **Rubble is not picked up.** Bricks are paid when the furniture breaks.
5. **An interact key.** A trigger is walking up to it, for now.
6. Seen only in this test room's block-out walls: the real house is room
   modules (section 4).

## 12. Built: one whole relic mission, in box rooms (2026-12-04)

Docs/Estate.md stages 6 and 7 (the Mission chat). `scenes/estate/mission_test.tscn`,
code in `scripts/estate/mission/`. The six acts of 10.1 in **placeholder box
rooms** (`MissionHouse`) until the House chat's static shell lands; co-op
ready in shape (one host-run door for every change), solo today.

```
godot --path . res://scenes/estate/mission_test.tscn
godot --headless --path . --fixed-fps 60 res://scenes/estate/mission_test.tscn -- --gate
godot --headless --path . --script res://tools/probes/estate_mission_probe.gd
godot --headless --path . --script res://tools/probes/estate_mission_furniture_probe.gd [-- --write]
```

| Piece | What it is |
|---|---|
| `MissionState` | The mission's state as plain dictionaries (string keys, positions as arrays): act, RUSH pace, restless, lives, checkpoint, the three pieces, the Seal (assembly, whole, carrier, on the portal, charge, health), rooms, doors, the stand (kind, round, rounds, phase, open lanes), towers, purses, players (down), stats. One format for a checkpoint, a late join and a save. |
| `HauntDirector` | Runs the mission. **`apply(cmd)` is the only way the state changes** (below); the named functions (`enter_act`, `room_set`, `seal_piece_found / taken / lost / set`, `seal_carry`, `seal_set_on_portal`, `seal_hit`, `checkpoint_reached`, `player_down / up`, `stand_set`, `tower_add / remove`, `purse_add`) only build a command. Its `tick` is the pacing: RUSH, EXPLORE, and the Seal filling in a STAND. |
| `HauntStand` | A stand: the TD module round the Seal (`TDObjective`), `DefenseGhosts` on lanes, `TDWaveDirector`, a `TDBuilder` stocked by `StandTowers`. Lanes open by round; the boss; reports to the director, never decides. |
| `StandTowers` | The defense scene's wall, Stud Blaster, Plasma Ward and Plasma Trapper, made as DefenseScene makes them (a copy: those are DefenseScene's methods). |
| `MissionHouse` | The placeholder house as data + boxes: rooms and doorways, checkpoint spots, the porch line, the frame, the portal, the pieces' rooms and guards, the stands' lanes. What the real shell will give from its markers. |
| `MissionScene` | The glue: the player, the beam, the rooms (`HauntRoom` each), the guards, free ghosts for the pacing, the Seal's pieces drawn from the state, the stand, purses, the act cues, the HUD, build keys. |
| `MissionGate` | The scripted play-through (12.7). |
| `EstateFurniture` | 14 possessable builds (12.6). |

### 12.0 On the co-op layer (2026-12-05)

The mission runs on the Net chat's pieces (Docs/EstateNet.md 8, 8.1):
`HauntDirector.attach_net(net)` makes each mission command one EstateNet
command (`mission`, acted by the host, committed on every machine in its
handler; a client asks with `mission_ask`). **Bricks, plasma and gold are
each player's, in `EstateWallets`** (Estate.md 8.2-8.3): the mission starts a
flashback on them (`flashback_start("brickwell", 180, 120, 3)`), pays the player
nearest a break or a burn, burns each player's own plasma for their beam, and
builds from the builder's own wallet. `mission_payout()` (host-run, once, on
the win) ends the flashback: each player's score into the relic's chest, the
flashback pools gone; the Hub chat's house pays it out. **Lives:** one pool,
decided by the director and mirrored to the wallets (`set_lives`) so every
HUD shows it. A checkpoint keeps a copy of every wallet (`snapshot_extra`), and
a load puts the pools and score back. **Revive** (Estate.md 8.4): in co-op a
downed player waits up to 30 s (`BLEED_SECONDS`) for a teammate's E beside
them (`player_revive`), else comes back at the checkpoint; everyone down: all
back in 5 s; solo: 5 s. **The interact key E** picks up a piece or the Seal,
sets carried pieces in the frame, revives. A player's E, build, upgrade,
scrap and going down are requests (`mission_interact`, `mission_build`,
`mission_tower`, `mission_down`); clients draw the host's towers from the
`tower` commands. Rooms use `HauntRoom.players` / `net` and its
`room_set` / `room_tell` commands. Players are EstatePlayers' player ids.
**Ghosts on every machine** (2026-12-05, the haunt room's way): every ghost
has an id every machine knows. Room residents are made in the same order
everywhere; a ghost the host makes later (a RUSH horde, a stand's wave, the
boiler's brood) is announced (`ghost_spawn` with what a client needs to make
the same one: the furniture and its seed, or the brick prop). The host sends
where each is and how worn ~20 Hz (`mission_ghosts`); a break and a death are
commands (`ghost_exposed`, `ghost_gone`); a client's ghosts have no mind. Every
hit goes through `MissionScene.ask_hit` (a `takes_packet` proxy): the host
credits the player whose gun or beam made it (`players.pid_of_source`) and
pays them; a client's hit is a request (`ghost_hit`). A joiner makes the
ghosts made before it came from `net.state` (`mghost/<id>`). **A client may
ask no mission command as it is** (`HauntDirector.CLIENT_VERBS` is empty):
acts, checkpoints, rooms, the Seal and lives are the host's; what a player
does reaches the host as the scene's requests.

### 12.1 One door: commands (for the Net chat)

A command is `{"do": verb, ...}`. The host's `apply` checks it (unknown, malformed
or no-change commands are refused), changes the state in `_mutate` (no decisions
there), numbers it (`seq`), logs it (`history`), emits `committed`, then the
signals it raises (`act_changed`, `restored`: emitted after the commit, so a
listener that asks for more gets the next number), then `_react`: what follows
on the host, each consequence another command (the third piece set -> the
holdout; the foyer cleared in the entry -> EXPLORE + CP1; the Seal whole ->
DESCENT + CP3 + the cellar door; the Seal at 0 -> a life and the checkpoint; a
wipe -> the checkpoint; round 3 cleared -> CP5; the Seal full -> WON).

A client: `is_host = false`; `request(cmd)` calls `send_request` (to the host);
`receive(cmd)` applies the host's command in its order (no `_react`);
`load_state(state, seq)` for a late join. The probe wires host and client by
Callables over JSON; the gate replays the whole mission's ~400 commands on a
client and gets the host's state.

Verbs: `act, pace, restless, room, door, piece, seal, seal_hit, checkpoint,
down, up, restore, stand, tower, purse`. `restore` carries the whole state.
The Seal's assembly and charge go out in 0.02 steps (about 50 commands each),
not every frame; the beam's plasma is paid a whole unit at a time.

**What is the host's alone in the scene** (guarded by `director.is_host`): the
checks of where players are (pieces picked up, checkpoints, doors), waking the
foyer, the stand (its ghosts are host-run; clients get them as snapshots),
picking up the Seal at the descent. What every machine does from the commands:
the pieces and the Seal drawn, the door bars, lights and colour per act, the
HUD, respawn. Not networked yet: the stand's builder places towers locally and
the scene turns that into `tower_add` / `purse_add`; a client's build will be
a request (the Net chat).

### 12.2 The Seal

Three pieces (`p1..p3`): HIDDEN, DROPPED (its guard boxed: it lies where the
guard was), CARRIED (walked over: picked up), IN FRAME (carried to the frame in
the conservatory). A piece in the frame stays there; a carrier who goes down
drops what they carry. The third set starts the holdout; the assembly fills
from the holdout's first combat (60 s) whatever the ghosts of the moment; whole,
the player carries it (a carrier going down puts it down; walked over, picked up
again). At the portal door it is set on the portal and charges in combat.
Health 2500, the director's: the stand's objective only forwards the hits.

**Guards are won by the tug-of-war** (2026-12-05, Docs/EstateCapture.md 2 and
6; it replaced the stand-in that boxed a guard held 1.5 s at its floor): a
guard is a `GuardianSpirit`; every player's beam on it pulls a bar the host
steps (`MissionScene.capture`); the bar full, it is captured and drops its
piece; the bar empty, it throws the beams on it off for 2.5 s.
**Carrying the whole Seal slows the carrier** (legs x0.7), and one blow of
15 or more knocks it loose a step away (E picks it up).

### 12.3 Checkpoints and lives

CP0 the garden path's start, CP1 the foyer settled, CP2 the conservatory door
with every piece, CP3 the Seal whole, CP4 the portal room's door, CP5 after
defense round 3. `checkpoint` snapshots the whole state (towers, purses,
lives, pieces, the Seal). A death costs a life; the player comes back after
5 s at the last checkpoint and the mission keeps its state. Dying with no life
left is a wipe: the snapshot comes back, its lives at least 1. The Seal
destroyed costs a life and loads the snapshot as it was (no life left: a wipe).
On a load the scene clears the free ghosts and the stand, rebuilds the towers
of the state free (`TDBuilder.grant_free`), puts the bars and the Seal back and
the player at the checkpoint; a load inside a stand restarts it at its round.
Rooms are put back as the snapshot has them: a room woken since is dormant
again (doors open, dark), its residents made again, a guard only while its
piece is hidden (`_rooms_from_state`).

**Panels** (2026-12-05, House's and Net's: EstateHouse.md 5, EstateNet.md
8.2): the mission makes `EstatePanelState.new(net)`, adds each panel of the
house (`MissionHouse.panel_recipe`'s marks), builds House's `EstateShell` +
`EstatePanels` from that build and `attach`es them. Panel states are
`panel_set [id, state]` commands; checkpoints keep them (`snapshot_extra`)
and a load puts them back. In the box house: the attic stair is a
**rebuild gap** (starts broken; when its last brick is in, `panel_set
intact` and House's panel stands in place of the partial build), and the
conservatory's north wall has two **windows** that burst in when the holdout
starts and that E boards (4 bricks from the boarder's own).

**The rebuild spot** (10.3): the attic stands a stair above the hall (1.26 m,
three courses). Its collapsed stair is built in front of the attic door one
brick at a time while E is held (a brick every 0.2 s), each from the
builder's own bricks: 24 bricks in all, laid bottom up as a growing build
(`MissionHouse.stair_recipe`, `rebuild` command, `state.rebuild`). A pawn
steps up one course, so the finished stair is the way in.

### 12.4 The stands

The holdout: lanes `hall`, `garden_w`, `garden_e`, all at once; a 15 s build
that starts by itself; three groups over more than a minute and a special late
(the waves have no Screamer of their own: `elite_chance` picks one of four).
The director ends it when the Seal is whole: every ghost left bursts.

The defense: lanes `portal` (round 1), `chute` (round 2), `stair` (round 3,
behind you); 45 s build, then 15 s; four rounds:
possessed bricks and cellar barrels (exploders wearing the barrel), throwers and
free spirits, exploders and a special, then **the boiler**: a special BROOD
wearing EstateFurniture's boiler, object health x6, opening into four commons
that hunt the player when broken, its spirit to be boxed. The Seal charges in
combat at 1/4 of the Seal per 75 s, never past a round's quarter before that
round is cleared, so it is full exactly when the boss round is cleared: WON.

Purses: the state's; the builder's balances show them, and what it spends goes
back as `purse_add`. Payouts as the defense's (bricks 6/10/18 a shell, plasma
12 a burn, 30 a box).

### 12.5 The acts in the box house

APPROACH: start at CP0, RUSH: ambient haunts spawn 14-22 m ahead on the path
(garden furniture), a horde at a peak. ENTRY: past z = 10 the front door's
bar drops, the foyer (coat rack, umbrella stand, portrait, chandelier exploder)
wakes, at a peak. EXPLORE: the hall's rooms: library (piece 1, the armchair
Mimic), nursery (piece 2, the wardrobe Hangman), attic (piece 3, a chair
Warden), parlour (the clock, plates); rooms wake on a trigger or a hit (`HauntRoom`);
wanderers in the hall; restless after 3 minutes without progress (a door slam
is a banner today). HOLDOUT: the conservatory. DESCENT: lights go red, the
cellar door's bar goes, hordes spawn in the rooms already cleared. DEFENSE:
the portal room, off the cellar corridor.

Each act change is loud: the ambient colour, lights, door bars, a banner, a
stinger and the mode's music (`MissionMusic`, synthesized at load, no audio
files): a slow minor pad exploring, a low pulse in the rush (harder and higher
at a peak, quieter in a relax), a march in the stands; stingers for the door
slamming, the house settling, the Seal assembling, the house waking, the
portal, the win. Placeholder music, to be replaced by real tracks.

### 12.6 The furniture builds

`EstateFurniture`: garden (gnome, fence post, tombstone, wheelbarrow), foyer
(coat rack, umbrella stand, portrait, chandelier), the guards' (armchair,
wardrobe), dining plates, the grandfather clock, the cellar barrel, the boiler.
JSON in `content/estate/builds/furniture/` (the workshop opens them; a player's
copy in `builds/haunt/<id>.json` overrides), read through
`HauntFurniture.recipe`; weights in `EstateFurniture.WEIGHT`
(`HauntFurniture.weight_of`), where and what for in `EstateFurniture.USE`.
`estate_mission_furniture_probe` (42 checks): each lays whole, is one piece,
is wearable, and the JSON is the code's (`-- --write` rewrites it).

### 12.7 The checks

`estate_mission_probe` (37, headless, no scene): the one door, client replay
over JSON and a late join, RUSH build-up / peak / relax, the entry's gear
change, the restless house, the pieces and the holdout's assembly, lives and a
wipe, the Seal lost, the defense's charge per round and the win.

The gate (`mission_test.tscn -- --gate`, 32, headless, ~1.5 min): all six acts
by script: haunts ahead and a horde; a death and the respawn at CP0; the door
slams and the foyer wakes; the gear change and CP1; the library's trigger, its
guard broken, worn down by the beam and boxed, the piece picked up; all three
pieces; the clock strikes; CP2; the holdout's three lanes, a wall built and
recorded, ghosts on the lanes, the Seal whole, DESCENT, CP3, the cellar open;
the descent's horde in the explored rooms; a wipe back to CP3 with its tower
and the Seal in hand; CP4 and the defense; a lane more per round; the Seal
destroyed costs a life and CP4; CP5; the boiler; WON; the whole log replayed on
a client. Shortened for the gate only: the assembly 12 s, a round's charge 10 s.

### 12.8 Not yet

1. **The House chat's shell**: `MissionHouse` is boxes on one floor. The
   shell (`EstateShell`, `EstatePanels`, `estate_builder.tscn`) is built, but
   no house build or wing layout exists yet (EstateHouse.md 9.3 step 5). The
   reader is built (12.11): `MissionHouse.read_layout` takes what 12.10 lists
   from a build's marks; laying the build itself in the mission is left.
2. ~~The map, the loadout, repair, build limit, wave preview~~: done (12.9).
3. ~~Carrying the Seal~~: done (12.2).
4. ~~Specials' sinks~~: the room specials' Hangman pull (a shove), Mire slow,
   Screamer HUD scramble are wired on this machine's player; a scream is a
   noise (a RUSH peak) and wakes the dormant rooms near it. A remote player's
   waits for the mission's ghosts to be streamed.
5. ~~The stand's builder is local, the ghosts not streamed~~: done (12.0).
   `estate_mission_net_probe` (12): a host and a client by loopback.
6. ~~Rooms not reset by a load~~: a room the snapshot has dormant is put back
   (`HauntRoom.apply_state(DORMANT)`, residents made again; a guard only if its
   piece is still hidden); a cleared one stays cleared.
7. ~~Music for the act changes~~: synthesized placeholder beds and stingers
   (12.5); real tracks later.
8. Tuning with real play: horde sizes, the Seal's health, the boss's x6.

### 12.9 The map, the loadout, repair, the build limit, the wave preview (2026-12-05)

- **The map** (M, `MissionMap`): every room dark, red (fighting) or lit
  (cleared), from the mission state; the pieces lying found, the frame, the
  portal, every player.
- **The loadout** (`EstateTowers`, Estate.md 8.1, HauntRun 8.3 / 9.3): the
  unlocked towers live in the player's profile (`user://profile/estate_towers.json`;
  a gate uses its own under `user://dev/`): wall, blaster, ward and trapper
  first; each relic won unlocks its reward (the Brickwell House: the Brick
  Cannon) and a slot (3 at first, 6 at most). Keys 1-6 pick it before the
  first stand; each player's loadout is a command any machine may send
  (`mission_loadout`), and the host builds only what the builder brought.
  The B menu shows only the loadout's towers.
- **Repair** (H held on a tower, a request): the tower's bricks laid again
  whole (a fresh `DefenseBuild`), for half its price times the share of its
  health gone, from the repairer's bricks.
- **The build limit**: `EstateScaling.tower_cap_per_player` times the party.
- **The wave preview**: in a build phase the HUD shows the round coming,
  lane by lane: how many and what kinds.
- **Scaling** read from `EstateScaling` (the Hub chat's table): the lives
  pool at the start, horde sizes (`wave_size`), the build limit.

### 12.10 What the mission needs from the real house (for the House chat)

Everything the mission reads from `MissionHouse` today, by name, so a
house built in `estate_builder.tscn` and laid from its layout can replace the
boxes without the mission changing:

| Data | Today (`MissionHouse`) | From the house (suggested) |
|---|---|---|
| Rooms: id, floor box, doorways `{at, along, width}`, floor height | `rooms`, `floor_at` | the spaces tool's rooms (their ids), connector marks as doorways |
| Room lights | `lights[id]` | the lighting rig's lamps per room |
| Checkpoints `cp0..cp5` (where a player comes back) | `checkpoints` | a mark kind `checkpoint` with its id |
| The porch line (entry act), the conservatory door (CP2), the portal door (CP4) | `PORCH_Z`, `CONSERVATORY_DOOR`, `PORTAL_DOOR` | trigger marks: `entry`, `holdout_door`, `portal_door` |
| The front door and the cellar door (bars) | `FRONT_DOOR`, `CELLAR_DOOR` | doorway marks with ids `front`, `cellar` (or door panels) |
| The Seal's frame, the portal | `FRAME`, `PORTAL` | marks `seal_frame`, `portal` |
| The stands' lanes: `{id, door, markers, opens}` | `holdout_lanes`, `defense_lanes` | lane-node marks per room (HauntRun 5), with the round each opens |
| The pieces' rooms and their guards | `PIECE_ROOMS`, `GUARDS` | room tags `piece:p1` + a guard furniture placed there |
| The rebuild spot (the attic stair) | `stair_recipe`, `STAIR_CORNER` | a **rebuild gap** panel (EstateHouse 5, Estate.md 3) that starts broken; its bricks are the recipe; `panel_set(id, false)` when the last brick is in |
| Room residents (furniture, archetype, where) | `MissionScene._build_rooms` | the furniture placed in each room, tagged possessed / its archetype |

The mission's state changes stay the mission's (`HauntDirector.apply`); a
panel's intact / broken is EstatePanels' `panel_set`, which the mission would
call for the rebuild gap.

### 12.11 Built: the mission reads its layout from a house build (2026-12-11)

User, 2026-12-11: the reader only; no house is generated, the real house is
authored later. `MissionHouse` now holds every value of 12.10 as an
instance field (lowercase of the old constant: `house.frame`, `house.portal`,
`house.stair_id`...), starting as the box house's. The mission, its map, the
prologue and the gate read the fields, never the constants.
`MissionHouse.read_layout(recipe, xf)` fills them from a build's
`meta.estate` (world = `xf * (cell * CELL)`); `MissionScene.house_build` or
`-- --house=house/<name>` reads one. A mark the build lacks keeps the box
value and is named in `house.missing` (a warning on load).

| Mark (in `meta.estate`) | Gives |
|---|---|
| `rooms[]` `{id, lo, hi}` (House's room marks), `piece: "p1"` | room boxes (`floor_at` = the box's floor), the pieces' rooms |
| `points[]` kind `start` | where a player starts (else `cp0`) |
| kind `checkpoint`, id `cp0..cp5` | checkpoints |
| kind `entry`, `room` | the entry act: walking into that room |
| kinds `holdout_door`, `portal_door`, `seal_frame`, `portal` | CP2's door, CP4's door, the Seal's frame, the portal |
| kind `door`, `along` `"x"`/`"z"`, `width` (studs); ids `front`, `cellar` get bars | doorways of every room they stand in |
| kind `trigger`, `room`, `text`, `radius` | what tells a room woke |
| kind `lane_door` `{stand: holdout/defense, lane, opens, size, weight}`; kind `lane_marker` `{stand, lane, order}` | the stands' lanes |
| `furniture[]` with `guard: "mimic"` (a SpecialBehavior kind) | the guard of the room it stands in |
| `furniture[]` with `archetype: "melee"` (a BaseGhost archetype) | a resident that wakes there |
| `panels[]` `window` | the windows the holdout breaks |
| `panels[]` `rebuild_gap` (the first) | the rebuild spot: its bricks bottom up are laid back; reach and the floor above from its box |

Checks: `estate_layout_probe` (23). Not yet:

1. **Laying the build in the mission.** Only the marks are read: a mission
   on a build makes no boxes and lays no shell, so it has no walls. Next:
   lay it as `EstateLevel` does (play mode, its wing's panels and lamps), and
   take `lights` from the wing's lamps by room.
2. The approach and explore spawn points (`MissionScene._spawn_point`) are
   still box-house numbers (the garden path, the hall's x and z).
3. A turned wing: `BuildRecipe.turned` copies `meta` unturned, so a wing laid
   with `turn` != 0 has its marks (rooms, points, panels) in the wrong place,
   in `EstateLevel` too. Read the marks from the unturned build with a turned
   `xf` instead, or turn the marks in `turned`.

## 13. Difficulty, boons, the spawn director, the emergency build (planned 2026-12-06)

Planning only; nothing here is built. User, 2026-12-06: missions are cleared
on a difficulty, and each clear earns a better reward the harder it was
(mission 1 on easy +10 health, medium +20, hard +30). A player who struggles
with hard at first can clear the story on lower tiers, then replay it with
the buffs on. Higher tiers are not only bigger numbers: larger, heavier,
stronger ghosts, more often, and more so later in the story. Spawning is
not authored ghost by ghost: a door gets a share of a budget and a size, and
a generator decides what comes through it.

### 13.1 Difficulty tiers

Four tiers. First guesses, to tune; read from a data table beside
`estate_scaling.json` (a `difficulty` table, one column per tier), the same
way `EstateScaling` reads player counts. Both multiply: tier × party size.

| Key | Easy | Medium | Hard | Extreme |
|---|---|---|---|---|
| `budget` (× the round's base) | 0.7 | 1.0 | 1.4 | 1.8, and **Over Budget every round** (13.5) |
| `heavy_share` (of what the budget buys) | low | normal | high | high |
| Heavies first appear | round 3 | round 2 | round 1 | round 1, and larger kinds |
| `elite_chance` (×) | 0.5 | 1.0 | 1.5 | 2.0 |
| Ghost health and speed | −15% | — | +15% | +30% |
| Modifiers per mission (13.5) | 0 | 0–1 | 1 | 2 or more |
| Lives (+ to the scaling table's) | +1 | 0 | 0 | −1 |
| Wall seeps (13.4) | never | late rounds | from round 2 | every round |
| Doors spawning at once (13.3) | mostly one at a time | some overlap | most at once | all at once |
| Specials that possess towers (13.6) | never | never | rare | rare, a little more |

The ramp is two curves: the tier, and the story. Each mission's base budget
is higher than the last one's, and later missions unlock bigger ghost kinds
for the generator to buy. A hard mission 1 is easier than a hard mission 5.

### 13.2 Boons: rewards that carry over

**Deferred (user, 2026-12-06):** not sure the game wants a boon system. Kept
here as written, not built; decision 9.1 stands until it is picked up.

A **boon** is a permanent perk earned by clearing a mission: a small buff
(more health, a stronger beam, cheaper repairs...) that stays in the
player's profile after the mission, unlike guns and U upgrades. It changes
decision 9.1: boons now carry over, as the towers do.

- **Earned per mission and tier, and tiers do not add up** (decided,
  user 2026-12-06). Mission 1 on hard gives the hard reward, not
  easy + medium + hard. Clearing it on a higher tier later **replaces** the
  lower reward with the higher one. So grinding easy is never the best road.
- **A choice, not a fixed stat:** a clear offers two or three boons to pick
  from; a higher tier offers bigger ones or a better pool. The user's +10 /
  +20 / +30 health is one such line.
- **Boon slots:** a player owns many boons and **equips** a few before a
  mission (3, rising to 5), like the tower loadout (8.3). Choice stays, and
  not everything stacks.
- **Purist:** a toggle that runs a mission with boons off. Its reward is a
  badge or a look, never power.
- Tiers must grow faster than boons: a player with every boon finds hard
  comfortable, never extreme.

| Kind | Examples |
|---|---|
| Survival | max health, revive speed, +1 life to the shared pool |
| Hero | beam strength, beam plasma cost −%, reload speed |
| Builder | tower health +%, build and repair cost −%, +1 tower cap |
| Purse | starting bricks and plasma, payouts +% |
| Emergency | +1 emergency build per stand (13.7) |

Saved like the towers: `user://profile/` (`EstateTowers` keeps the tower
unlocks there now). One record per mission: the highest tier cleared and
the boon picked for it.

### 13.3 The spawn director: budgets, doors, waves, timing

Replaces the hand-written lane lists of the stands (`HauntStand`'s rounds,
12.4) with a generator. The same director serves the holdout and the defense;
the RUSH hordes (10.2) could buy from it later.

**Costs.** Every ghost kind has a price in budget points: light possessed
brick 1, medium 2–3, thrower or exploder 3, heavy (the tall 4x4) 5, special
8. A boss is a round's extra budget, not a purchase.

**Doors.** A door is a spawn point (a marker in the module, like the lane
nodes). Each has:

- a **size**: S, M, L or BOSS. A small door spawns only small objects; a
  large one anything up to heavy; only the main door (BOSS) spawns a boss;
- a **weight**: its share of the budget when it is open;
- the round it opens from (as the chute and the stair do today).

Doors are never tied to set ghosts. They get an amount and a size, and the
director picks what comes through, checking the whole level so a round
never goes over the level's cap.

**Rounds hold waves.** A round is several waves, each starting at its own
time. A wave names the doors it uses; doors in one wave spawn at the same
time or one after another (the tier decides how much they overlap, 13.1).
Example:

```
round 1:  wave 1  doors 1,2,3       start  0 s   spawn over 20 s
          wave 2  doors 1,3         start 35 s   spawn over 15 s
          wave 3  doors 1,2,3,4     start 60 s   spawn over 25 s
```

Each wave also has a **spawn time** (how long its doors take to send what
it bought) and a share of the round's budget.

**Pace by what is still alive.** The director tracks every ghost a wave
sent:

- **Ghosts living long** (the defense is holding them but not killing
  them): the next wave waits for its timer. Nothing comes early to pile on.
- **Ghosts dying fast**: when what is left of the waves alive drops below
  a share of what they sent (about 25%, to tune), the next wave is pulled
  forward, with a short gap (a few seconds) so it still reads as a new wave.
  Less dead time in a round.
- **A live cap per level** (budget points alive, scaled by tier and party)
  holds a door back when the house is full, whatever the timers say.

**Templates, then filling.** Pure random spending makes every wave look the
same. A wave first rolls a shape ("swarm", "heavy push", "mixed plus one
special", "plasma test"), weighted by tier and round, then spends its budget
inside that shape, door by door, within each door's size.

**Reacting to players.** In pacing only: the RUSH intensity reading
(damage taken, ghosts near, the gun firing) can speed up the drip when the
team is steamrolling and give a short lull after a leak. Never a silent
counter to the team's build ("you built walls, so here come spirits"): that
punishes good play. Counter-picking exists only as a named modifier
(Adaptive, 13.5) shown in the preview.

**Seeded, and rolled by the host.** Seed = mission + attempt number, so a
retry varies and a replay can be reproduced. The host rolls each round at
the start of its build phase and sends the roll to every machine (12.1):
everyone sees the same round, and the **wave preview** (12.9) shows the
roll: doors, wave times, kinds.

**Player speed controls:**

- **Call early** (as Enter ends a build phase early today): send the next
  wave now, for a small bonus payout. In co-op, a request the host decides.
- **Fast forward:** every action runs a bit faster (time scale about 1.5×).
  Solo freely; in co-op only when every player asks for it.

Sketch of a round in data (shape only, not final):

```json
{ "round": 1, "budget": 40,
  "waves": [
    { "start": 0,  "spawn_over": 20, "share": 0.3, "doors": ["portal", "chute", "stair"] },
    { "start": 35, "spawn_over": 15, "share": 0.3, "doors": ["portal", "stair"] },
    { "start": 60, "spawn_over": 25, "share": 0.4, "doors": ["portal", "chute", "stair", "walls"] } ] }
```

### 13.4 The walls are a door

Ghosts in spirit form pass through walls; possessed objects cannot. So
every map has one more door: **the walls**, all the area around the level.

- **The walls' budget buys spirits only.** A spirit outside an object has no
  kinetic layer: it takes plasma at once (8.1), weaker but from anywhere. A
  possessed object is protected but must come through a door. That keeps
  the rule of section 2 in the spawn rules.
- **Telegraphed:** a cold spot, frost or a glow on the wall 3–5 s before a
  seep, so a player can turn the beam on it or drop a ward. Never unannounced.
- Normal rounds: about 10–15% of a round's budget through the walls, from
  the round the tier says (13.1). The **Thin Walls** modifier makes it
  half or more.
- What it gives the game: plasma wards ringing the Seal become a real build
  choice, not only lane blockers.

### 13.5 Modifiers

A modifier changes a round, or every round of a mission. Shown in the wave
preview. The tier sets how many (13.1); Extreme always has Over Budget.

| Group | Modifier | What it does |
|---|---|---|
| Composition | **Heavy Night** | few lights, mostly heavies |
| | **Swarm** | no heavies, budget ×1.2, all lights |
| | **Specials** | `elite_chance` far up |
| | **Brood** | heavies split into commons when broken (the boiler's rule, everywhere) |
| | **Hollow** | all free spirits, nothing possessed: walls useless, a plasma round |
| | **Armored** | object health ×2: a kinetic round |
| Doors | **Focused** | one or two doors get the whole budget |
| | **Rolling Doors** | the live door changes every ~30 s |
| | **Surprise Door** | a closed door opens mid-round (a "?" in the preview) |
| | **Back Door** | the door behind the team weighted heavy |
| | **Thin Walls** | most of the budget seeps through the walls (13.4) |
| Pacing, purse | **Over Budget** | budget ×1.5 (or the mission's multiplier); always on in Extreme |
| | **Burst** | the whole round in its first 20 s |
| | **Rush Hour** | build phase halved |
| | **Lean** | payouts −30% |
| Thematic | **Re-possess** | a freed spirit dives into nearby rubble or furniture instead of fleeing |
| | **Lights Out** | the room dark; the preview hides kinds |
| | **Blackout Seal** | the Seal stops charging while ghosts are near it |
| | **Adaptive** | the director leans toward what the team's build lacks (the only counter-picking, and named) |
| Positive | **Double Plasma**, **Cheap Repairs** ... | paired with a negative one as a **Pact** round, for a better boon |

Later, for replays: a weekly fixed seed with a fixed set of modifiers
(Orcs Must Die's weekly scrolls, Deep Rock Galactic's mutators).

### 13.6 Specials that possess towers

Decided (user, 2026-12-06): **only some specials**, rare even on hard, never
on easy or medium.

- One special at most holds a tower at a time, and only a few towers in a
  stand.
- A possessed tower turns on the team (it fires at players and other towers).
- When the tower drops low, the special **leaves it before it breaks**: the
  tower stays standing, damaged, and can be repaired (H). The team shoots
  their own build without losing it.
- Telegraphed: the special's tell, then a glow on the tower for a second or
  two before it takes it.

### 13.7 The emergency build

Why (user, 2026-12-06): in Dungeon Defenders a breakthrough is a death
spiral; the enemies pour through and there is no way back. The emergency
build is the way back.

Decided (user, 2026-12-06), what it does, for **15 seconds**:

- **Everything goes slow motion** (ghosts, projectiles, the Seal's charge),
  not a full stop.
- The player is **locked out of attacking** and put **in build mode**.
- **Building is instant**, **selling refunds the full price**, and **U
  upgrades are refunded** too: the team can move its defense.
- Repair (H) works as usual.

Planned around it (to tune):

- **One per stand** to start. More from the Emergency boon (13.2), or
  **bought in the mission** for plasma, doubling in price each time.
  Extreme: the free one stays, but none can be bought.
- Stands only (holdout and defense), never RUSH or explore.
- Co-op: any player may call it (a request, the host decides); one pool for
  the team; slow motion for everyone.
- A small help beside it: when the Seal falls under 25%, it gives off **one
  shield pulse** that knocks ghosts back. That signals a breakthrough without
  spending the emergency.

### 13.8 What Dungeon Defenders-like games do to stay exciting (the list this plan draws on)

- Lanes open as a mission goes (the chute in round 2, the stair in round 3).
- Enemies that break the defense's rules: flyers, tower smashers, ones that
  target towers. Here: spirits through walls, specials in towers.
- An announced mini-boss: a sound and a line when a heavy or special
  spawns.
- A capped defense (Dungeon Defenders' defense units): `tower_cap_per_player`.
- The hero fights: player power counts as much as the towers.
- Mutated replays (Dungeon Defenders 2's mutators and Onslaught, Orcs Must
  Die's scrolls): the modifiers of 13.5.
- Events mid-round: a door bursting open, a room flooding, the power cut.
- Directors that buy enemies with a budget (Risk of Rain 2's, Left 4 Dead's):
  13.3.

### 13.9 Build plan (2026-12-06)

Boons are deferred (13.2). The rest is built in eight steps, each one merged
when its checks pass, in the worktree `bc-haunt-diff` (branch
`haunt-difficulty`). What exists to build on:

- `TDWaveDirector` (scripts/td/) already runs a round as groups. A group can
  name **several doors at once** (`SpawnGroup.doors`), start on a **delay**
  or **after the previous wave at its door** (`Trigger`), and spawn on a
  **perimeter ring** instead of a door (`Source.PERIMETER`: that is the
  walls door, 13.4). It counts what is alive per group.
- `HauntStand.round_spec` / `defense_rounds` write the Brickwell rounds by
  hand. `MissionHouse.holdout_lanes` / `defense_lanes` hold the doors
  (`id`, `door`, `markers`, `opens`).
- `DefenseGhosts.make` rolls a ghost's archetype; its brick weight
  (light/medium/heavy) is picked at random by `GhostPropPool.pick_for`.
- `EntityTime` has a world-wide multiplier: slow motion and fast forward
  without `Engine.time_scale` (which would also slow the UI and the net).
- `TDBuilder` stamps every tower with `td_cost`, upgrades included:
  `refund_fraction` 1.0 is a full refund with upgrades.
- `EstateScaling` reads a table per player count from every pack: the
  difficulty table is read the same way.

**Step 1 — Difficulty tiers.** `content/estate/data/estate_difficulty.json`
and `EstateDifficulty` (beside `EstateScaling`, same lookup rules: missing
key = built-in default, mods may name only what they change). The tier is
part of the hub's `mission_start` (relic, tier), kept in `MissionState` and
in checkpoint snapshots. Picked at the relic before going (keys or a small
list in the briefing). Applied at once to the **hand-written** rounds that
exist, before the generator: ghost health and speed, `elite_chance`, wave
counts (by `budget`), lives. Checks: the table's lookups; a hard mission
has more and tougher ghosts than an easy one; the tier survives a
checkpoint load.

**Step 2 — Ghost costs and door sizes.** Ghost kinds get a weight the
generator can pay for: `light`, `medium`, `heavy` possessed bricks (the
weight given, not rolled), plus `thrower`, `exploder`, `spirit`, `barrel`,
specials, the boss. A cost table in the difficulty data file (13.3's
prices). Doors gain `size` (S/M/L/BOSS) and `weight` in
`MissionHouse`'s lanes (later markers in the House chat's shell). Checks: a
door makes nothing bigger than its size; costs add up to what was paid.

**Step 3 — The round plan and the generator.** A mission's rounds as data
(`content/estate/missions/<mission>_rounds.json`): per round its budget,
build time, and its timed waves (`start`, `spawn_over`, `share`, `doors`).
`HauntSpawnPlan` (scripts/estate/mission/) turns plan + tier + party +
seed + modifiers into the `WaveSpec`s the wave director already runs: per
wave a template (13.3), then the budget spent door by door within size and
weight; `spawn_over` becomes the group's interval. A pure function, tested
headless. The host rolls each round at the start of its build phase and
sends the roll (`WaveSpec.to_dict`) to every machine; the wave preview
reads the roll. The Brickwell House's holdout and four rounds rewritten as
plans; the boss entry kept fixed. Checks: same seed same roll; budget
never overspent; the preview matches what comes.

**Step 4 — Pacing by what is alive.** In `TDWaveDirector`, a small generic
addition (the tower defense area's module; behind options, default off so
the baseplate scene is unchanged): a wave starts at its time **or earlier**
when the waves before it are down to a share of what they sent (about 25%),
never sooner than a short gap after the previous one; a wave whose ghosts
live long waits for its timer. A **live cap** in budget points holds a
door's release while the level is full. Checks (td_probe, mission gate):
fast kills pull the next wave forward; slow kills do not; the cap is never
passed.

**Step 5 — The walls door.** A plan's door `walls` becomes a PERIMETER
group round the Seal that buys spirits only. Each spawn point is rolled
ahead and shown 3–5 s before (a cold spot, frost on the nearest wall, a
sound). Off on easy, from the round the tier says. Checks: walls spawn only
spirits; every walls spawn had its tell first.

**Step 6 — Call early and fast forward.** Call early: in combat, launch
the next wave now for a small bonus (a request; the host decides). Fast
forward: the world multiplier at about 1.5× on every machine (the host
sends it); solo freely, in co-op only when every player asks. First check
which stand systems already read `EntityTime` (the lane field does) and
wire the ones that do not (towers, projectiles, the Seal's charge, the
build timer). Checks: a round under fast forward ends the same, sooner.

**Step 7 — The emergency build** (13.7). A key in a stand's combat: 15 s at
a world multiplier of about 0.2 (slow motion), the player's weapons and
beam locked, build mode on, building instant, `refund_fraction` 1.0 (sold
towers return their price with upgrades). One per stand, counted in the
mission state (and in snapshots); more bought for plasma, doubling each
time, none bought on extreme. The Seal's one shield pulse under 25%. In
co-op any player may ask; the host decides; one pool. Checks: the timer
ends it; refunds are full only inside it; the count goes down and survives
a checkpoint.

**Step 8 — Modifiers, then specials in towers.** Modifiers as data the
generator reads, shown in the preview; first Over Budget (always on in
extreme), Focused, Thin Walls, Heavy Night, Swarm; then the rest of 13.5 a
few at a time. Last, specials possessing towers (13.6): one at a time, a
tell, the tower turned on the team, left before it breaks.

Each step: the mission gate (`mission_gate.gd`) gets its checks, td_probe
runs when scripts/td/ changes, and the step merges into main on its own.
(Built in one go instead, 2026-12-06: 13.10.)

### 13.10 Built (2026-12-06): steps 1-8

All eight steps, merged together. Boons stay deferred.

**Where it lives.**

| Piece | File | What it does |
|---|---|---|
| The tiers, costs, sizes, templates, modifiers | `content/estate/data/estate_difficulty.json`, `EstateDifficulty` (scripts/estate/hub/) | Read from every pack like `EstateScaling`; `value(key, tier)`, `cost(kind)`, `size_of(kind)`, `fits(kind, door_size)` |
| The planner | `SpawnPlanner` (scripts/estate/spawn/) | Pure. `spend(budget, doors, rules, rng)` -> `[{door, kind}]`; `roll_round(plan, doors, ctx)` -> the `WaveSpec`, the orders, the preview; `mods_for(rounds, tier, seed)` |
| The Brickwell plans | `content/estate/data/brickwell_rounds.json` | The holdout and the four defense rounds as budgets and timed waves; the boiler as a `fixed` entry |
| Pacing | `TDWaveDirector.early_share`, `early_gap`, `live_cap`, `body_cost`, `time_scale`, `launch_next()`; `TDSpawner.hold`, `time_scale` | All off by default (the baseplate defense is unchanged). Waiting waves move forward together when the round is down to `early_share` alive |
| The stand | `HauntStand.begin_plan(kind, lanes, plan, ctx, at, ...)`, `spawn_doors(lanes)` | Rolls every round from the seed, makes ghosts by kind (light / medium / heavy by brick weight, special), the tier's health and speed, walls seeps behind tells, specials in towers |
| The mission | `MissionScene` | The tier (`--tier=`, else the hub's pick) into the state and the lives; the stands from the plan file; X emergency build, Y fast forward, Enter call early; the Seal's pulse; the preview from the state on every machine |
| The hub | `HubScene` T at a relic steps the tier; `mission_start [relic, tier]` | The hub save keeps `tier` (an int after a load) |

**The rules as built.**

- **Tier into the state:** `MissionState.tier` (0 easy .. 3 extreme), set by
  the host before its first command, like the lives. Lives =
  `EstateScaling.lives` + the tier's `lives_add`, at least 1.
- **Seed:** `hash([relic, tier, attempt])`, attempt = wipes + Seals lost.
  Every round of a stand is rolled when the stand begins; a checkpoint load
  rolls the same rounds unless the load was a wipe or a lost Seal.
- **Doors:** a lane gives a door its `size` and `weight` (`MissionHouse`'s
  lanes now carry them: the portal BOSS, the chute S, the stair and the garden
  doors M, the hall L). `HauntStand.spawn_doors` adds `walls`.
- **Specials:** at most one a round (a round's `specials` chance × the tier's
  `elite`), in its biggest wave. A small wave is never all one special.
- **Walls:** the round's walls budget (the tier's share, from its round) goes
  to the waves that name `walls`, else the last wave. A walls spawn is a
  PERIMETER group round the Seal; the spirit is held frozen, hidden and
  untargetable (`seeping` channel) for `TELL_SECONDS` (4) behind a frost disc
  and a cold light.
- **Health and speed:** object and ghost health × the tier's `ghost_health` ×
  `EstateScaling.ghost_health` (party); Armored × 2 on the object; lane speed
  × `ghost_speed`.
- **World speed:** `EntityTime.world_scale`, set every frame on every machine
  from the state (`stand.emergency_on` -> 0.2, else `stand.speed`). Ghosts, the
  lane field, towers, spawners, the wave director, thrown projectiles and the
  Seal's fill read it; **the players do not**, so they move and build at full
  speed in an emergency. Reset to 1 when the mission scene leaves.
- **Emergency build (X):** in a fight only. 15 s real time; slow motion;
  weapons and beam held; build mode on; `refund_fraction` 1.0 (sold towers
  return their price, upgrades included). `stand.emergency` (left) starts at
  the tier's `emergency_free` per stand; with none left, X buys one for 60
  plasma, doubling (`stand.bought`); none bought on extreme. Kept in checkpoint
  snapshots.
- **Fast forward (Y):** the world at 1.5× when every player asks (solo: at
  once); Y again takes the ask back.
- **Call early (Enter):** a build phase ends early (as before); in a fight the
  waiting waves come now, +5 bricks to the caller.
- **The Seal's pulse:** once a stand, when the Seal falls under 25%: ghosts
  within 8 m pushed back 2.5 m and stunned 3 s.
- **Specials in towers:** hard 15%, extreme 25% a try, a try every 6 s for a
  live special (not the boss) within 9 m of a tower. One at a time; hidden
  inside; the tower glows, **stops defending** (its process off) and **shoots
  plasma bolts** (every 1.4 s, 10 damage, 14 m) at the nearest player, else at
  the nearest other tower; the bolts can be dodged. The special comes out
  beside it after 20 s, or when the team's hits bring the tower to 50%. It
  does not wear the tower down itself: a brick tower whose bricks are knocked
  out can collapse at 80% health (`DefenseBuild.dead_share`, its key course),
  so a rot would break the "leaves it standing" rule. (Changed 2026-12-07:
  the first build rotted it and hurt players near it.)

**Using it somewhere else** (the user, 2026-12-06: the house's own spawner
later, by its own rules; stands in areas of the house, not only dedicated
rooms):

- A stand needs only lanes (`[{id, door, markers, opens, size, weight}]`) and
  a point to defend; `begin_plan` takes any. Lanes can come from module
  markers, a room's doors, or a corridor the team chose.
- `SpawnPlanner.spend` is the part another set of rules reuses: the house's
  RUSH hordes and EXPLORE wanderers can give it a budget (per peak, per minute
  of restlessness) and the doors of the rooms near the player, and place what
  it returns themselves. Those rules would be a new section of
  `estate_difficulty.json` (say `house: {...}`) read by a house director; the
  stand rules stay as they are.

**Checks.**

```
godot --headless --path . --script res://tools/probes/estate_spawn_probe.gd    # 32: tiers, sizes, budget, seed, waves, modifiers, the plan
godot --headless --path . --fixed-fps 60 res://scenes/estate/mission_test.tscn -- --gate   # 60, medium
godot --headless --path . --fixed-fps 60 res://scenes/estate/mission_test.tscn -- --gate --tier=extreme   # 60 on every tier
godot --headless --path . --script res://tools/probes/estate_mission_net_probe.gd   # 20: the tools over the net
```

The gate reads the tier's own lives, buying rule and walls round, so it
passes the same 60 checks on easy, medium, hard and extreme (2026-12-07). At
extreme the holdout is 59 ghosts against medium's 23, with every walls spawn
behind its tell. The net probe (host and client in one process) checks the
client sees the host's rolled preview, and that its call early, emergency
build and fast forward are requests the host decides: call early pays the
client, the emergency puts the client in build mode with weapons held, fast
forward waits for every player. Also run: td_probe (all sets), the defense
gate (44), estate_hub_probe (54).

**Not yet / to tune:** the numbers are first guesses; a tier picker in a real
menu (today T at the relic shows the four tiers and what each changes,
and `--tier=`); the house's own rules (above).
