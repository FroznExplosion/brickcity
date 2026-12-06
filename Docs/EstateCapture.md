# Estate capture: the guardian tug-of-war and the beam tools

Started 2026-12-04 (the Capture chat, Docs/HandoffEstate.md 4; Estate.md 6 and
7 stage 8). Code in `scripts/estate/capture/`, probe
`tools/probes/estate_capture_probe.gd`:

    godot --headless --path . --script res://tools/probes/estate_capture_probe.gd

## 1. What there is

| File | Class | What |
|---|---|---|
| `capture_tug.gd` | `CaptureTug` | the bar: numbers only, no nodes |
| `guardian_spirit.gd` | `GuardianSpirit` | a `BaseGhost` special that holds a Seal piece and is pulled on a bar, not hauled |
| `guardian_capture.gd` | `GuardianCapture` | the host: steps every tug, the one state function `guardian_set(id, state)` |
| `beam_tool.gd` | `BeamTool` | the beam's modes: plasma, cutting torch, freezing nozzle, gravity tether |
| `tool_lock.gd` | `ToolLock` | a spot only one mode opens (placeholder box until the House chat's panels) |

`VacuumBeam` (scripts/ghosts/, the defense's beam) got three hooks and a colour
setter, nothing else (section 3.1). Defense gate 44/0 and `td_probe --only=ghost`
all pass with them, as before.

## 2. The tug-of-war

### 2.1 The rule

A guardian is a special in every way the rest of the game asks: it possesses
furniture, the furniture breaks first (HauntRun.md 2 and 8.1), the plasma wears
the spirit to its floor and never kills it. The one difference: a beam that
holds it does not haul it. It pulls on a **bar**:

    0 ............ 0.3 ............................ 1
    breaks free    a beam takes hold here           captured

Each step (the host, `GuardianCapture.step`):

    bar += rate_in * pull  -  rate_out * fight * (surge ? 2.5 : 1) * dt

- **pull**: every beam holding it adds its frame (`dt`, times 0.35 in the outer
  zone, times 1 + counter for a beam pulling against the lunge). Several players'
  beams add up. It is gathered through `BaseGhost.apply_pull`, which every beam
  already calls: `GuardianSpirit` overrides it. So no beam needs a hook to take
  part: the player's, a second player's, a trapper's.
- **fight**: `struggle_power()` (what the plasma has left it: 0.88 fresh, 0.1 at
  its floor) times its own time (the freezing nozzle slows it, section 3.3).
- **surge**: every ~4.5 s (0.8-1.25 random) it pulls 2.5 times as hard for 1.2 s,
  after a tell 0.6 s before (a visible kick along its lunge) so a player can
  brace: pulling against the lunge is the beam's existing counter.
- `rate_in` 0.12, `rate_out` 0.16 a second; guardian ectoplasm 2400 (a special
  has 500), back at 160 a second after 1.5 s undrained.

While held it stays where it was grabbed, drifts toward the beams as the bar
rises (60 % of the way at a full bar) and leans along its lunge.

### 2.2 Numbers (probe, no surges unless said)

| Case | Time to capture |
|---|---|
| one beam, no counter | 11.5 s |
| one beam, perfect counter | 4.1 s |
| two beams, no counter | 4.1 s |
| two beams, both countering | 1.8 s |
| one plasma beam alone, surges on | 11.8 s |
| plasma + a second player freezing it, surges on | 7.0 s |
| a fresh guardian surging, one beam in the outer zone | breaks free in 3.6 s |

More players, more beams: `GuardianCapture.players` (1-4) scales the guardian's
pull by `0.6 + 0.4 n` (1.0, 1.4, 1.8, 2.2), less than the beams add, so a full
team still wins faster. The Hub chat's `EstateScaling` table should set it.
All of this is for tuning in play.

### 2.3 How it ends

`GuardianCapture.guardian_set(id, state)` is the only place a guardian's state
changes (Estate.md 9), so it is what the Net chat turns into a command; the bar
itself is a host value clients only show (a snapshot with the ghosts, ~20 Hz).

| State | When | What it does |
|---|---|---|
| FREE | start; nobody pulled for 0.75 s; an escape's lockout over | bar back to 0.3 |
| TUG | a beam pulls | the bar moves |
| CAPTURED | bar reaches 1 | `won(id, carries, at)` and `on_won(carries, at)` (the Mission chat's `seal_piece_found`), the guardian corkscrews into `vessel` (or where it is) |
| ESCAPED | bar reaches 0 | every beam on it is thrown off for 2.5 s (`BeamTool.overload`, else `set_active(false)`), a hard kick, `lost(id, at)`; FREE after the lockout, and it heals while nobody drains it |

A box (`AnchorTrap`) cannot take a guardian: its suction does nothing to it and
`capture_into` is refused unless the tug won. (A trap's proximity capture would
still count one in its tally; no trap is meant to be near a guardian.)

What a free guardian DOES (flee, re-possess furniture, fight) is its behaviour's
and the mission's: `GuardianSpirit` is a body, like `BaseGhost`.

## 3. The beam tools

`BeamTool.attach(beam)` puts the tool on a `VacuumBeam`; the scene then calls
`tool.press(on)` instead of `beam.set_active(on)` (that is how an overload holds
the beam off while the key is held). Each wing gives one mode (Estate.md 5):
`tool.unlock(mode)`; `set_mode` refuses a mode not unlocked; `cycle()` steps
through the unlocked ones. The stream's colour follows the mode.

### 3.1 The hooks in VacuumBeam

All unset = the beam exactly as before (the probe's first check: a common bursts
in the same frames with a BeamTool in plasma mode as with a bare beam).

| Hook | Called | Return |
|---|---|---|
| `effect_hook(g, delta, zone, counter)` | per held ghost, where the drain was | true: skip the plasma drain |
| `pull_hook(g, to, delta, counter)` | per held ghost, where `apply_pull` was | true: skip the haul |
| `idle_hook(delta, from, dir)` | when the stream holds no ghost | a point to draw the stream to, `Vector3.INF` for none |
| `can_target` (already there) | acquisition and retention | false: never grab it |
| `set_beam_color(c)` | | |

### 3.2 The modes

| Mode | On a possessed object | On a free spirit | On a guardian | Opens |
|---|---|---|---|---|
| PLASMA | chips it (0.25, HauntRun 8.1) | burns, hauls | wears it down, pulls the bar | rot (`tool = plasma`) |
| TORCH | cuts it, 320 a second, as kinetic | never grabs one | (it is a spirit: no) | torch locks: welded grates |
| FREEZE | slows it | slows it, then stops it | its fight falls to 0.1: no surges worth the name | freeze locks: a vent, a turning gear |
| TETHER | drags it along the floor (heavier slower: the prop's recoil factor), burns nothing | hauls, burns nothing | pulls the bar 1.6 times as hard as plasma, burns nothing | tether locks: a heavy slab |

### 3.3 Freeze

The chill lives on the ghost (a child node `EstateChill`, so two nozzles share
one): it builds over 1.5 s of nozzle, holds 2.5 s once full, thaws at a third a
second when no nozzle is on it, and sets the ghost's `EntityTime` source
`estate_freeze` (1.0 down to 0.1). Everything that runs on the ghost's time (its
animation, its lane, its behaviour, a guardian's surge clock and fight) slows.
The co-op play it makes: one player freezes the guardian, another pulls it in.

## 4. Tool locks, and the panel interface (for the House chat)

`ToolLock` (placeholder box, group `estate_tool_lock`): `tool` (torch, freeze,
tether, plasma for rot), `panel_id`, `work_seconds` (2), progress that decays
0.15 a second when nobody works it (rot grows back). The stream works the lock
nearest the crosshair in the outer cone when it holds no ghost; the wrong mode
draws onto it and does nothing (`wrong_tool(with, needs)` once a second, for a
hint). The stream stays on the lock it took until the trigger is let go: once
that lock opens the stream goes to nothing, not to the next lock in the cone.

**Agreed with the House chat** (2026-12-04, Docs/EstateHouse.md 9.4):

- A tool lock is a panel of kind `tool_lock` with one extra field, `tool`.
- House builds one `ToolLock` per lock panel; its aim point is the panel's
  centre. House sets `placeholder = false`: the panel's bricks are the
  lock's look and collision, so it builds no box or body of its own.
- When the beam finishes working it, the lock calls `open_sink`, which House
  sets to `panel_set(panel_id, true)` (the bool form: `panel_set(id, broken)`,
  as in EstateNet.md). House opens the lock on every machine (`set_open(true)`)
  when the panel-broken event arrives. With no sink set, the lock opens itself.
- What "not broken" looks like is per kind (a window comes back boarded, a weak
  wall as its bricks, rot sealed again: `set_open(false)`, which also starts
  the work over); a "has been broken" flag is in the shared state for late
  joiners.

In co-op the work (progress) is each machine's; only the opening is a command.

## 5. The test room

`scenes/estate/capture_room.tscn` (`CaptureRoomScene`), placeholder boxes:
a guardian in a brick chair (`WornBuild`), the vessel in the south-east
corner, four locks on the north wall (torch, freeze, tether, rot/plasma).
Shoot the chair apart, hold F on the spirit; the bar is at the top, with
"brace..." before a surge and "SURGE!" during one. T steps the mode (Shift+T
back), R restarts. Every mode is unlocked here.

    godot --path . res://scenes/estate/capture_room.tscn
    godot --headless --path . --fixed-fps 60 res://scenes/estate/capture_room.tscn -- --gate

The gate (9/0): the beam alone only chips the chair; shot apart, the guardian
is out; the player's own beam pulls the bar and captures it (11 s, aim kept on
it, no counter); the Seal piece is handed over; each lock: the wrong mode
does nothing, its own opens it in 2 s. Windowed `-- --gate --shot` writes
`user://dev/capture_{chair,tug,locks}.png` (seen 2026-12-04: the violet
stream on the spirit, the bar, all four locks open).

The guardian has no behaviour here: once out it floats where it is. A
fleeing / re-possessing guardian is the Mission chat's (section 2.3).

## 6. The mission's guards (done 2026-12-05)

The mission's stand-in (a guard worn to its floor and held 1.5 s was boxed) is
gone; its guards are won by the tug (`mission_scene.gd`, HauntRun.md 12.2):

- A guard (`_resident` with a special kind) is a `GuardianSpirit`, its
  `SpecialBehavior` driving it while FREE; `guardian_id` and `carries` are
  its piece id. A won tug ends in `capture_into`, whose `captured` already
  dropped the piece (`director.seal_piece_found`), where the guard was.
- `MissionScene.capture` (`GuardianCapture`, `auto_step` off) is stepped by
  the host in `_physics_process` (`_tug_guards`); `players` = the party.
- **Every player's beam pulls.** This machine's through its `VacuumBeam`;
  another player's (a puppet with the BEAM flag) through
  `GuardianCapture.pull_from_aim(eye, dir, delta)`, from its synced position,
  yaw and pitch: the inner cone full, the outer weak, no counter (the host
  cannot read that player's sweeps) and no drain (a client's hits are its own
  requests).
- The local beam goes through `MissionScene.tool` (`BeamTool.press`), so a
  guard breaking free holds it off for 2.5 s. Only plasma is unlocked.
- The mission gate's guard check waits 45 s for the tug (one beam, no counter:
  ~11.5 s plus surges); its `put_down` captures a guard through
  `capture.guardian_set(id, CAPTURED)`.

Open: a client's player is thrown off by an escape only on the host's
screen (the lockout is local to the machine whose beam it is): the escape as
a command that each machine applies to its own beam (Net).

## 7. Open

1. (Done 2026-12-06: the stream stays on its lock until let go.)
2. Over the net (the Net chat): a client's beam pulls on the host from its
   synced aim (section 6) but without its counter; an escape throws off only
   the host's own beam -- it should be a command each machine applies to its
   own beam.
3. The tug bar on the HUD (`GuardianCapture.bar_of(id)`), the surge tell as a
   sound and a flash, an overload shock on the player.
4. Tune in play: rate_in / rate_out, surge rhythm, guardian ectoplasm, torch
   damage, tether speed, the lockout.
5. Rot growing (a panel that spreads): the Hub chat's events; `ToolLock` with
   `tool = plasma` is its burn-back.
