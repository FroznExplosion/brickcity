# Estate story — the campaign from menu to Endless Rift

Story note, written 2026-12-07 from the user's design talk. Design only:
nothing here is built yet. Docs/Estate.md is the game (hub, co-op, eras),
Docs/EstateHub.md the house between missions, Docs/HauntRun.md one relic
mission. This doc is what happens in them and why. Where it changes those
docs, section 11 says so (and since 2026-12-08 those docs say it too).

**Decided 2026-12-08 (user):**

- **The caretakers are the homeowners: the couple**, the husband and the
  wife. Their names are undecided; the docs and the game say "the husband"
  and "the wife" until then. "Caretaker" in the other docs and the code
  (`HubCaretaker`) means them; in the hub it is the husband who talks.
- **The two extra prologue characters are friends** of the couple, visiting
  that night. All four are pulled into the portal at the end of the
  prologue.
- **The house cannot be restored**, for now. Story beats only make it
  worse, and nothing makes it whole again, not even the ending. This may
  change later; the restored end state (sections 3 and 9) is parked.
- **Ghosts roam the house**, Luigi's Mansion-style: they appear at times
  while the team is in a room. How and when they spawn is not decided and
  will change once the missions and the real house exist (section 6.1).

**In one line:** a ghost stranded in our world for a thousand years breaks
into a ghost-keeping couple's basement to go home; the couple and their
friends are pulled into the ghost realm; years later a crew of robbers breaks
in for the copper, gets trapped on the grounds, and ends up saving them —
and finds out, too late, that the ghost they killed only needed help.

## 1. The world

- **The Order** is a secret society of ghost keepers. Centuries ago it
  sealed the ghost realm off from the living world. Each sealing in history
  was locked with a **relic**; the relics together hold the seal.
- **The estate** sits on the nexus where the two worlds touch. The
  **portal** in its basement is the last door, and the **couple** who live
  there (the husband and the wife) are its keepers. While they keep it,
  ghosts stay on their side.
- **The wards** around the grounds keep ghosts in if any get out. With no
  keeper they turn inward and keep *everything* in: nobody leaves the
  grounds. The whole game happens on the estate and inside the paintings.
- **The paintings** hang around the house, one per relic, each showing the
  era the relic was first used in (past or future). Because the house is
  on the nexus, the husband can open them as doors into that moment.

## 2. The ghost (the campaign's boss)

He is not a villain. He is a good ghost who did something wrong.

- When the Order first sealed the realm, he was caught **on the wrong side**
  — left outside, in the living world, cut off from his own people. For a
  thousand years he walked among people who looked straight through him.
  That is his "darkness": not a place, but being **unseen**.
- He wants to go home, and to open the door for the ghosts behind it. The
  only door left is the estate's portal.
- **Theme: decay.** Not ice (the newest Ghostbusters film did ice), not
  fire. A thousand years watched unseen: things **age** around him. Locks
  rust and crumble to dust in seconds, wood greys, dust hangs still in the
  air, clocks near his ghosts run backwards. It ties him to the pocket
  watch, the grandfather clocks, the time-jump and the eras.
- **What he did:** he broke in, went through the portal, pulled the keepers
  in after him (so nobody can shut it), and **stole the relics**, hiding
  each back in its own era so the seal can never be rebuilt.
- **What it cost:** with no keepers, ghosts leak out into the house. They
  are not evil — they are loose: they possess furniture, spread rot, break
  windows. The living world is hurt by an open door, not by an attack. The
  husband: *"They're not evil. They're loose. That's worse."*
- He **never hurts a player himself**. He sends ghosts into the eras to
  stop the players taking the relics back, because every relic taken back
  closes his people's door again.
- He carries **a keepsake** from the life he lost (to choose: a music box,
  a child's toy, a ring). It turns up in the eras and in the hub; in the
  finale he holds it as his armour crumbles.

### 2.1 He speaks five times, only in quotes

He never holds a conversation. Rule: **each line reads as a threat the first
time and as grief once you know.** Drafts:

| When | Line |
|---|---|
| Prologue, stepping through the portal | *"I have waited long enough."* |
| An era, after he catches a falling player and vanishes | *"Not you. Not this."* |
| The oldest era, seen being shut out | *"They closed it while I was still outside."* |
| At the way into the ghost realm (finale) | *"Turn back. You don't know what you're closing."* |
| Dying | *"A thousand years where no one could see me... and no one ever came looking."* |

### 2.2 Keeping the urgency until the last line

The players must want him dead until he dies. Nothing reveals him early:

- The house and the eras **decay more** after each mission (rust, dust,
  backward clocks): the story beats of EstateHub.md 4 carry it.
- The trapped family **fades**: their photos in the hub blank out a little
  more each mission; the watch ticks slower.
- **The husband is sure he is evil**, and says so. He is wrong; the players
  believe him.
- The hints (2.3) are there to be understood **afterwards**, not before.

### 2.3 Seeding the twist

- He saves a falling player once, mid-campaign, and vanishes (line 2).
- **Each era shows the Order sealing ghosts**, sometimes harshly. In the
  oldest era the players see him among the ghosts, **shut out alone**
  (line 3). They will not understand it until the end.
- **The Order's journals** in the hub: an earlier keeper writes, with guilt,
  about "the one we left outside". The husband never read them; the players
  find them first.
- The keepsake, seen in places that make sense only later.

## 3. The main menu

*Built 2026-12-08 as far as the house allows: EstateHub.md 12
(`scenes/estate/menu.tscn`). Not yet: the front gate camera, overgrowth and
the padlock, the exterior moving while the interior loads.*

The menu is the **live 3D estate exterior** (the hub's own level, a fixed
camera at the front gate), never a video: moving cloud sky, window lights
that come on and flicker at random. The lobby lives here: 1 to 4 players
join before Start.

| Save | Buttons | The house behind them |
|---|---|---|
| None | Start, Invite Players, Options, Quit | **Kept**: the couple's home, lit |
| Exists | Resume, New Game, Invite Players, Options, Quit | **Abandoned**: boarded windows, overgrown, the gate shut with a modern padlock |

- **New Game** with a save asks first ("Start over? This erases the
  estate.") — in co-op it is the host's save. Then the house cross-fades
  from abandoned to kept (a lighting and prop-layer swap on the same level)
  and the prologue starts as from Start.
- **Invite Players** stays in both, so friends can join a campaign under
  way.
- *(Parked, 2026-12-08: the house cannot be restored for now.)* A save
  from after the ending would show a **restored** house (section 9); until
  that is decided it shows the abandoned one like any other save.

## 4. The prologue — the night it happened (playable, 3 to 5 minutes)

**The four characters are always there:** the husband, the wife, and two
**friends** visiting that night (decided 2026-12-08). Players take the slots
in that order: one player is the husband, two are husband and wife, and so
on. **Empty slots are passive NPCs**: they never fight (this keeps Estate's
"no AI teammates" rule), stay at the back, and walk up to be grabbed at the
end. All four are rescued at the end whatever the player count, so the
start and the finish always match.

| Beat | What happens | Time |
|---|---|---|
| Start | The host presses Start. The menu buttons fade; the interior loads behind the live exterior, which keeps looping **for as long as the load takes** (no fixed length). | load |
| The lock | The gate's lock **rusts and crumbles to dust** (decay), the gate swings slowly open. | ~5 s |
| Lightning | A strike out of nowhere; on the thunder, cut to the four by the living-room fireplace, startled, waiting for the next. A noise from the basement instead. The husband **drops his coffee mug** (somewhere obvious: by the hearth, on a bright rug). | ~5 s |
| Control | Players get control; their characters say a line ("It's happening." / "It's here."). Objective: get to the basement. Purple light switches on in the basement doorway as the first player nears it. | |
| The portal | The portal is already on. The ghost steps through it **into** the realm (line 1). | |
| Shut it | Objective: shut the portal (break things, a console). Ghosts start coming through instead. | |
| Fight | Grab the ghost-fighting gear (vacuum, beam), clear the ghosts. **Teaches the beam.** | |
| Build | A short build phase: take bricks from a pile (bricks build and mend towers; ghosts drop plasma, also for towers), **mend the towers the ghost wrecked** on their pedestals. **Teaches towers** without text. | |
| Hold | A couple of minutes of tower defence. | 3-5 min total |
| The grab | The portal does something strange; objective: go near it. **One spectral hand per character** (up to four, though the ghost has two) reaches out and pulls everyone in. Each camera detaches and pulls back to show its character dragged in; after the last, the portal flickers and goes out. Black. | |

### 4.1 Built (2026-12-09): the prologue in the box house

`PrologueScene` (scripts/estate/mission/prologue_scene.gd,
scenes/estate/prologue.tscn) is a **story scene** (`StoryScene`: the relic
mission's scene, `MissionScene`, with its own start and stages), played in
the mission's placeholder box house until the real house exists. Start and
New Game on the menu play it; Resume plays it again only if the save never
got past it.

| Stage | What is built | Placeholder / later |
|---|---|---|
| fire | The four by a fireplace in the foyer (the living room for now), talking; no walking. Players take the roles in player order; the roles nobody plays are figures with a name tag. | Capsules for figures. The menu exterior, the lock and gate (the table's first two rows) are not built: Start fades to "Loading..." and the prologue opens by the fire. |
| storm | Lightning (the light flashes), the house lights die, the mug falls and spills. | No sound, no camera cut. |
| cellar | Control; each player's character says its line; the cellar door opens, purple light in the doorway. | |
| ghost | At the portal room's door: a glowing figure walks into the portal (line 1). | A capsule; no hands, no face. |
| gear | The gear rack (E): until a player takes it they cannot fire or use the beam. The fight starts when every player has it (or after 25 s). | |
| fight | The Seal stands in for the console on the portal; a two-round stand (`content/estate/data/prologue_rounds.json`, easy): round 1 commons (the beam), round 2's long build phase for **mending the two wrecked towers** (bricks from the red pile, E; look at a tower and hold H: the HUD shows the tower looked at, its health and the bricks it costs), then the hold. Lives, revives and checkpoints as in a mission; the score lands in a "prologue" chest nobody sees. | The console is the Seal's mesh. |
| grab | The Seal full does not win (`HauntDirector.win_on_full_seal` off): the stand bursts, the portal flickers, the figures walk up; objective: go near it (or 10 s). | |
| pull | A glowing hand from the portal to each of the four; each is dragged in. | Boxes for hands; the cameras do not pull back yet. |
| gone | Black. The host marks the hub's beat `prologue` and the team goes on to the robbers (`MissionRun.story_done`, 5.3). | |

The lines are `content/estate/data/prologue.json` (text banners; voice
later). Every machine shows the host's stage (`story_stage`, state
`story/prologue/stage`): a friend joining mid-prologue goes straight into it.
Probe: `estate_prologue_probe` (a host and a friend through every stage).

## 5. Years later — the robbers (playable)

| Beat | What happens | Time |
|---|---|---|
| Black | Thunder in the rhythm of a low piano: *dun dun... dun dun*. The abandoned house loads behind it. | |
| Abandoned | Fade in on the menu's abandoned exterior, looping. Once loaded: the robbers (one per player) run up the side path and hop the fence — **one shared camera** for all players. | |
| Break-in | Cut: they break straight into the basement **where the ghost broke in**, the decay scar still there. Shared camera until they are inside. | ~20 s from the grab to here |
| Loot | Control. Objective: take what looks valuable, including the dusty ghost gear. *"No idea what this thing is, but look at all that copper."* | |

Non-playable time from gate to control plus grab to basement: about 30 s
together, both hiding loads.

### 5.1 Why the robbers stay — the hook, in order

1. Upstairs from the basement, carrying the gear they cannot use, they see
   **furniture move by itself**, then a **real ghost**. They run.
2. **The front door will not open** — rusted solid, the wards turned
   inward. Every way off the grounds is sealed. They are trapped.
3. Cornered in the living room — the spilled mug still on the floor — one
   of them snatches the **pocket watch** off the table while fleeing.
4. The watch wakes the husband. His voice: *"The copper thing. Point it.
   Pull the trigger."* The first catch (the players already know the gun
   from the prologue; the robbers do not — the joke).
5. Then he explains, a little: *"The wards keep ghosts in. You're in.
   Congratulations."*

Three hooks, one after another:

- **Trapped:** they have to stay.
- **Treasure:** they want to. The husband promises the estate's gold, and
  each relic mission's chest pays it out (Estate.md 8).
- **Caring:** later, on its own. Photos around the house show the four
  prologue characters: the couple and their friends. **The players are saving the
  people they played** in the first minutes.

### 5.2 How the husband talks

- **The watch** is the radio: he talks through it anywhere — the house, the
  eras, the finale (text first, voice later; EstateHub.md 9).
- **Grandfather clocks and mirrors** are where he can appear: near a new
  wing or a puzzle the nearest clock chimes and his figure stands by it, to
  point at a locked door, a lever, a window to board.

### 5.3 Built (2026-12-09): the robbers in the box house

`RobbersScene` (scripts/estate/mission/robbers_scene.gd,
scenes/estate/robbers.tscn) is the second story scene, played after the
prologue in the same box house, abandoned: dark, the spilled mug still by
the side table, the front door barred. One robber per player (no figures).

| Stage | What is built | Placeholder / later |
|---|---|---|
| black | Thunder lines over black. | No piano, no thunder sound. |
| hop | One shared camera: a robber figure per player runs up the outside of the garden fence and hops it. | The garden of the box house, not the menu's abandoned exterior; capsules. |
| breakin | Cut to the portal room: they climb out of the coal chute, where the ghost broke in; a grey decay scar round it. | A box for the scar. |
| loot | Control. Take what looks valuable (E): the dusty gear on the rack (one each), candlesticks, a toolbox, copper pipes. The gear does nothing yet. The chute crumbles: the way out is up. Every player with the gear, at the top of the cellar corridor: on. | Loot is boxes and pays nothing. |
| spook | A chair slides across the foyer by itself; something comes out of the hall. | A capsule for the ghost. |
| run | To the front door. | |
| trapped | It will not open (rusted shut, the wards turned inward). | |
| watch | Cornered in the living room by the old coffee stain: the pocket watch glints on the side table (E). | |
| catch | The watch wakes the husband: "The copper thing. Point it. Pull the trigger." The gear works now; one possessed chair to put down (the first catch). | |
| explain | "The wards keep ghosts in. You're in. Congratulations." and the promise of the estate's gold. | |
| gone | Black. The hub's beat `robbers` is marked and the team goes to the hub (its first visit, "years later" there). | |

The lines are `content/estate/data/robbers.json` (the husband is "A Voice
in the Watch" until the robbers know him). The order of story scenes is
`MissionRun.STORY`. Probe: `estate_robbers_probe` (a host and a friend
through every stage).

## 6. The campaign — the paintings

- **The relics are gone.** The pedestals in the house stand empty from the
  start; each painting is the door to one relic's era.
- **The husband's pitch:** go into the paintings and take the relics
  straight out of their own eras. *"Pulling a relic out of its own timeline
  might cause a paradox. Or erase a Tuesday. Or turn your boots into soup.
  I have no idea. He does — that's why he'll try to stop you."* He promises
  to **put every relic back** once he is free.
- **Each painting is one HauntRun mission** (its acts: approach, entry,
  explore, the Seal, escape, the defense). The ghost floods the era with
  ghosts to stop the players.
- **Back in the house:** the relic on its pedestal, the wing lit, the chest
  with the run's gold for the workshop (EstateHub.md 5). Then the house
  decays further (2.2).
- The hub between paintings: boarding windows, fuses, rot, tools from one
  wing opening sealed rooms in the next (EstateHub.md 4; Estate.md 3).

### 6.1 Ghosts in the house (direction, 2026-12-08)

The loose ghosts (section 2) **roam the house**, in the manner of Luigi's
Mansion: the team walks into a room and, at times, ghosts appear there —
a room is quiet or it is haunted, and the haunting comes and goes. Not
decided: what makes a room haunted, how many come, from where, whether
they can break things (today only story beats make the house worse,
EstateHub.md 4), and how it ties to the wing being lit. It will change once
the missions and the real house exist, so nothing is built for it yet.
The spawn director's `SpawnPlanner.spend` (HauntRun.md 13.10, "Using it
somewhere else") is the part such rules would reuse.

**Eras (open, 12.3):** ideas so far — Pompeii, an 1880s manor, the 1916
trenches, a Moon station in 2300; the one built relic is "The Brickwell
House", 1920s (`content/estate/data/estate_hub.json`). The **oldest** era
is the one where the ghost was shut out.

## 7. The finale — the ghost realm

- Every relic on its pedestal opens the way into the ghost realm (Estate.md
  opening). Line 4 at its threshold.
- A gauntlet, then the boss fight, with the full arsenal of unlocked towers
  and upgraded gear. **He fights now**: the players are coming to close his
  people's door for good.
- The players kill him. The urgency holds to the last hit.

## 8. The ending

1. His armour **crumbles to dust**; he holds his keepsake. The family —
   all four prologue characters — are freed and stand with the robbers.
2. His dying line (line 5): *"A thousand years where no one could see
   me... and no one ever came looking."*
3. The husband, looking at the robbers: *"Somebody came looking for me.
   They were only here for the copper."*
4. **Not a choice for the player — a decision in the story.** Understanding
   now what the Order did, the husband (and the crew with him) decide the
   door will not be sealed shut again: **a door, not a wall.** One night a
   year — **Halloween** — the two worlds meet. *"Doesn't make them
   friends."* Ghosts still come through, and someone has to be there to
   meet them: the robbers **join the couple's ghost-keeping team**.
5. The hint of what is next (section 10), one line or one image.
6. **Credits**, skippable, Borderlands-style.

## 9. After the credits — return the relics

- The players are back in the house **as it is**: it cannot be restored
  (user, 2026-12-08: for now; a restored, sunlit end state may come later,
  and would be the one thing that makes the house whole again).
- **The wife** greets them in the foyer (she is always there: section 4):
  the husband jumped back into the paintings to put the relics back so
  history does not unravel, and he is pinned down in one. A **note on the
  fridge** in his hand: *"Back by 6. If not, come get me."* It is already
  past 6 — go now.
- **Reverse heists**, about 10 minutes each, on the eras already built: drop
  in where the mission's portal room was and carry the relic **back out**
  to where it belongs — the level played backwards. **Only two or three**
  end in a short tower-defence hold.
- **The husband is an objective, not a fighter:** he channels the relic
  back into place, or stands back, while the players do the fighting (no
  AI teammates).
- **Every relic returned:** a 100% reward in the house (to choose: golden
  gear, a trophy room in the basement), and **Endless Rift** opens.

## 10. What waits behind the door (the end game, a DLC later)

The ghost was never the worst thing on the other side. The Order's seal
kept something else shut in too, and the door the ghost opened — and the
Halloween door the ending keeps — lets it notice. The ending hints at it
(his dying breath, or a line or image after the credits); nothing more in
the campaign.

- **Endless Rift** is the tower-defence survival mode fought on Halloween
  nights against what comes through: the first face of it.
- A DLC can make it a full threat: the new team (couple + robbers) against
  the real bad ghost. Not planned beyond the hint.
- Kept out of the campaign on purpose: two twists in one ending blur each
  other, and a villain who appears late feels out of nowhere unless he is
  seeded all game.

## 11. What this changes in the other docs

All five brought in line 2026-12-08 (those docs now say what the right
column says).

| Doc | Said before | Story says |
|---|---|---|
| Estate.md (opening) | One caretaker pulled in, the other left as a projection | **All four** pulled in; the husband speaks through the watch and the clocks |
| Estate.md (opening), EstateHub.md 5 | Each relic mission is "a memory of how that relic was first contained" | Still true, and the relic is **taken out** of that moment; the pedestals start **empty** |
| EstateHub.md 4 | The house worsens by beats; three placeholder beats | The beats are the **decay** after each mission (no restored end state for now, 2026-12-08) |
| EstateHub.md 9 | The caretaker: a figure by the relic | The husband: watch everywhere, figure at clocks and mirrors |
| HauntRun.md | The mission's boss round | In the eras the boss round is one of the ghost's creatures, never the ghost himself (he never fights before the finale) |

## 12. Open

1. ~~The two extra prologue characters: kids or friends?~~ Friends
   (2026-12-08).
2. The ghost's keepsake.
3. The eras and their order (and Brickwell: 1920s as built, or the 1880s
   manor).
4. The 100% reward.
5. The menu and prologue need: a scripted camera for the fence hop and
   break-in, the portal grab cameras, a lobby on the menu (EstateNet join
   UI, Estate open list).
6. The names: the couple ("the husband" and "the wife" until then), their
   friends, the ghost, the Order.
7. Whether the house can ever be restored (parked 2026-12-08: not for now).
8. How ghosts roam the house (6.1): spawning, counts, whether they break
   things. Decided once the missions and the real house exist.
