class_name MineWiring
extends Node3D
## WIRING in the mine world (Docs/MineWiring.md 3.3, 4, 10, 13, 14): cable
## tiles, the nets they make, and the devices on them.
##
##   cable   a 1x1 smooth tile, one plate tall, laid on the ground's top (on
##           its studs, as a real tile sits), a cable along it. NOT a terrain
##           material: its own sparse layer (the water's pattern, MineWater.md
##           1), so a net lighting up never rebakes ground. No collider.
##   net     cables that touch: four sides, and up or down a step of up to a
##           brick (3 plates). A net's level is the highest of what drives it
##           (0-15); the whole net changes at once: no fading, no repeaters.
##   device  a node on the stud lattice, 1 stud across, standing on ground
##           (the chests' pattern). It reads or drives the nets of the cables
##           at its sides (a step up or down) and the devices beside it.
##           Devices never join nets.
##
## Devices (DEVICES):
##   lever          RMB turns it; on: 15 to every side.
##   button         RMB: 15 to every side for a second.
##   pressure tile  a plate (1 plate tall): 15 while someone stands on it --
##                  the player or a creature (section 21).
##   trip hook      two facing each other in a line, up to 12 studs apart,
##                  nothing solid between, string between them: both give 15
##                  while someone crosses the string.
##   lamp           lit while anything beside it is above 0; the lit ones
##                  nearest the eye hang a real light, the rest glow (23).
##   gates          FACE a way (placed facing away from the player; the
##                  wrench turns them): inputs at the back, left and right,
##                  output only at the front. AND (every side with something
##                  at it on), OR, XOR (an odd number on), NOT (the back off),
##                  latch (left sets, right resets), delay (the back, 1-10
##                  ticks later; RMB sets), pulse (the back turning on gives
##                  2/5/10/20 ticks of 15; RMB sets).
##   door           2 studs wide, 14 plates tall, a collider: opens (swings
##                  to its front) while powered from any side, RMB opens or
##                  shuts it by hand (stage 3, section 15).
##   trapdoor       2 x 2 studs, a plate thick, a collider, held by ground
##                  beside or under it: swings down open while powered (a
##                  floor that drops whoever stands on it); RMB too.
##   observer       a brick facing a way: when the ground, a cable or a device
##                  in the column in front of it changes, it gives 15 out of
##                  its BACK for 2 ticks.
##   gate tile      a solid brick (a collider) that turns passable while
##                  powered -- Terraria's actuator. Gate tiles touching (side
##                  by side, stacked) are one group and open together; one
##                  stands on ground or on/beside another (stage 3b, 16),
##                  and falls when nothing holds it up any more (24).
##   sequencer      faces a way: its back turning on runs a program of
##                  on/off steps out of its front (RMB opens its program
##                  editor, SequencerPanel, 25) -- Create's sequenced gearshift.
##   number display a 2-stud brick showing the level beside it, 0-15.
##   piston         faces a way or UP: power rising pushes the placed brick in
##                  front (and every placed brick clutched on its top, and
##                  any in its line) one stud, or one course up; falling
##                  retracts. A sticky piston pulls the brick back. Generated
##                  ground, a device or more than 12 bricks stall it (stage
##                  4, section 18).
##
## The TICK (10 Hz, with the water): sensors, then drivers' outputs, then net
## levels, then lamps, then every gate works out its next output from what it
## reads -- applied the next tick, so each gate takes one tick and a loop of
## gates is a clock, never an endless loop. Idle wiring does no work: it
## ticks only when something changed, or while sensors, gates or timers are
## there.
##
## The WRENCH (item kind "wrench") in the hand: every cable drawn through walls,
## a readout of what is looked at (the whole net's level, its cables and
## devices; a device's inputs and output), RMB turns a facing device, shift +
## RMB takes a device back. Create's goggles and wrench (Docs/MineWiring.md 12).
##
## Wires and devices take the sky light of their cells (dark in caves, 22).
##
## PIPES (hydraulics, sections 11, 32; scripts/wiring/wiring_pipes.gd): a
## pipe is a cable cell also in `pipes`. It joins only pipes, and its net's
## level is pressure (from intakes, joined by valves, read by pressure
## sensors). Electric parts never see pipe nets: `side_nets` takes the medium.
##
## Broken by LMB, a shot, a blast, or the ground going (`check`). Saved with
## the world's items (`to_save` / `restore`). A child of the mine world with
## no transform: positions are the terrain frame (plate cells).

const TICK := 0.1
const LEVEL_MAX := 15
## How far up or down a cable reaches its neighbour: a brick.
const STEP := 3
## check()'s default box: everything (far from int overflow when grown).
const WHOLE := 1 << 30
## The tallest device (plates): how far down a cell looks for one.
const DEVICE_PLATES := 14
## How long an observer's pulse is (ticks).
const OBSERVER_TICKS := 2
## How long a button stays on, and a sensor after the last touch (ticks).
const BUTTON_TICKS := 10
const SENSOR_HOLD := 5
const TRIP_REACH := 12
const PULSE_LENGTHS := [2, 5, 10, 20]
## The sequencer's programs: ticks on, off, on, ... (RMB steps through them).
const PROGRAMS := [[5, 5, 5], [10], [2, 2, 2, 2, 2], [20, 10, 20], [3, 3, 3, 3, 3, 3, 3], [10, 30, 10]]
## A program of the player's own (the sequencer panel, Docs/MineWiring.md
## 25): at most this many steps, each 1..STEP_MAX ticks.
const PROGRAM_STEPS := 16
const STEP_MAX := 100
## What each device is. plates: its height; omni: drives every side; facing:
## has a front; reads: lit by its sides.
const DEVICES := {
	&"lever": {"kind": "switch", "plates": 3, "omni": true},
	&"button": {"kind": "button", "plates": 3, "omni": true},
	&"pressure_tile": {"kind": "pressure", "plates": 1, "omni": true},
	&"trip_hook": {"kind": "trip", "plates": 3, "omni": true, "facing": true},
	&"lamp": {"kind": "lamp", "plates": 3, "reads": true},
	&"and_gate": {"kind": "gate", "op": "and", "plates": 3, "facing": true, "colour": Color(0.23, 0.44, 0.82)},
	&"or_gate": {"kind": "gate", "op": "or", "plates": 3, "facing": true, "colour": Color(0.23, 0.69, 0.42)},
	&"xor_gate": {"kind": "gate", "op": "xor", "plates": 3, "facing": true, "colour": Color(0.61, 0.35, 0.82)},
	&"not_gate": {"kind": "gate", "op": "not", "plates": 3, "facing": true, "colour": Color(0.82, 0.29, 0.23)},
	&"latch": {"kind": "gate", "op": "latch", "plates": 3, "facing": true, "colour": Color(0.82, 0.64, 0.23)},
	&"delay": {"kind": "gate", "op": "delay", "plates": 3, "facing": true, "colour": Color(0.42, 0.45, 0.5)},
	&"pulse": {"kind": "gate", "op": "pulse", "plates": 3, "facing": true, "colour": Color(0.18, 0.72, 0.77)},
	# Stage 3 (section 15). w: studs to the right of the facing; d: studs to
	# the front. A device is a footprint of bottom cells, `plates` tall.
	&"door": {"kind": "door", "plates": 14, "w": 2, "facing": true},
	&"trapdoor": {"kind": "trapdoor", "plates": 1, "w": 2, "d": 2, "facing": true},
	&"observer": {"kind": "observer", "plates": 3, "facing": true},
	# Stage 3b (section 16).
	&"gate_tile": {"kind": "gatetile", "plates": 3},
	&"sequencer": {"kind": "gate", "op": "sequence", "plates": 3, "facing": true, "colour": Color(0.85, 0.45, 0.2)},
	&"number_display": {"kind": "display", "plates": 3, "w": 2, "facing": true},
	# Stage 4 (section 18). up: may face UP too (FACE_UP).
	&"piston": {"kind": "piston", "plates": 3, "facing": true, "up": true},
	&"sticky_piston": {"kind": "piston", "plates": 3, "facing": true, "up": true, "sticky": true},
	# Stages 5-6, the traps kit (section 19): scripts/wiring/wiring_traps.gd.
	&"dispenser": {"kind": "dispenser", "plates": 3, "facing": true},
	&"dropper": {"kind": "dropper", "plates": 3, "facing": true},
	&"release_brick": {"kind": "release", "plates": 3},
	&"alarm": {"kind": "alarm", "plates": 3},
	# Sensors and the counter (section 28): wiring_traps.gd. omni: out of every side.
	&"motion_sensor": {"kind": "motion", "plates": 3, "facing": true, "omni": true},
	&"light_sensor": {"kind": "light", "plates": 1, "omni": true},
	&"fluid_sensor": {"kind": "fluidsense", "plates": 3, "facing": true, "omni": true},
	&"counter": {"kind": "gate", "op": "counter", "plates": 3, "facing": true, "colour": Color(0.55, 0.82, 0.28)},
	# The comparator (section 31): wiring_traps.gd.
	&"comparator": {"kind": "gate", "op": "compare", "plates": 3, "facing": true, "colour": Color(0.9, 0.85, 0.3)},
	# Stage 5c logic (section 41): scripts/wiring/wiring_logic.gd.
	&"toggle": {"kind": "gate", "op": "toggle", "plates": 3, "facing": true, "colour": Color(0.85, 0.4, 0.62)},
	&"dice_brick": {"kind": "gate", "op": "dice", "plates": 3, "facing": true, "colour": Color(0.93, 0.92, 0.88)},
	&"timer_brick": {"kind": "gate", "op": "timer", "plates": 3, "facing": true, "colour": Color(0.95, 0.55, 0.2)},
	# Stage 5c keys (section 41.2): scripts/wiring/wiring_keys.gd.
	&"keyhole": {"kind": "keyhole", "plates": 3, "omni": true},
	&"item_detector": {"kind": "detector", "plates": 3, "facing": true, "omni": true},
	# Stage 5c floor traps (section 41.3): scripts/wiring/wiring_floor.gd.
	&"spike_strip": {"kind": "spikes", "plates": 1},
	&"crumble_tile": {"kind": "crumble", "plates": 1},
	&"spring_tile": {"kind": "spring", "plates": 1, "facing": true},
	# Stage 5c (section 41.4): scripts/wiring/wiring_charge.gd.
	&"charge_brick": {"kind": "charge", "plates": 3},
	# Stage 5c secrets (section 41.5): scripts/wiring/wiring_secret.gd. A
	# hidden button is a button drawn as the wall's brick.
	&"false_wall": {"kind": "falsewall", "plates": 3},
	&"hidden_button": {"kind": "button", "plates": 3, "omni": true, "hidden": true},
	# Stage 5d (section 42): the blade (wiring_blade.gd).
	&"blade": {"kind": "blade", "plates": 3, "facing": true},
	# Step 2 (section 42.2): wiring_sense.gd.
	&"weight_plate": {"kind": "weight", "plates": 1, "omni": true},
	&"sound_sensor": {"kind": "sound", "plates": 3, "omni": true},
	# Step 3 (section 42.3): the turret, a shooter that aims (wiring_turret.gd).
	&"turret": {"kind": "turret", "plates": 3, "facing": true},
	# Step 4 (section 42.4): laser and mirrors (wiring_laser.gd).
	&"laser": {"kind": "laser", "plates": 3, "facing": true},
	&"mirror": {"kind": "mirror", "plates": 3},
	&"laser_receiver": {"kind": "lreceiver", "plates": 3, "omni": true},
	# Step 5 (section 42.5): the float brick (wiring_float.gd).
	&"float_brick": {"kind": "float", "plates": 3},
	# Step 6 (section 42.6): the smoke vent (wiring_smoke.gd).
	&"smoke_vent": {"kind": "smoke", "plates": 3, "facing": true},
	# Step 7 (section 42.7): the rolling boulder (wiring_boulder.gd), 2 x 2.
	&"boulder": {"kind": "boulder", "plates": 6, "w": 2, "d": 2, "facing": true},
	# Step 8 (section 42.8): glue and ice tiles (wiring_floor.gd).
	&"glue_tile": {"kind": "glue", "plates": 1},
	&"ice_tile": {"kind": "ice", "plates": 1},
	# Step 9 (section 42.9): pipe pieces, joined only on their openings.
	&"pipe_straight": {"kind": "pipepiece", "plates": 3, "facing": true},
	&"pipe_elbow": {"kind": "pipepiece", "plates": 3, "facing": true},
	&"pipe_tee": {"kind": "pipepiece", "plates": 3, "facing": true},
	# Teleporters (section 44): wiring_portal.gd. A doorway 3 wide, 5 courses;
	# a pad 2 x 2.
	&"portal": {"kind": "portal", "plates": 15, "w": 3, "facing": true},
	&"teleport_pad": {"kind": "tpad", "plates": 1, "w": 2, "d": 2},
	# Minecarts (section 45): a rail is a part a plate thick (wiring_rails.gd).
	&"rail": {"kind": "rail", "plates": 1},
	# M3 (section 45.3): rails the wiring works; a detector drives every side.
	&"booster_rail": {"kind": "rail", "plates": 1},
	&"switch_rail": {"kind": "rail", "plates": 1},
	&"detector_rail": {"kind": "rail", "plates": 1, "omni": true},
	&"stop_rail": {"kind": "rail", "plates": 1},
	# Stage 7 (section 20): scripts/wiring/wiring_links.gd. A receiver drives
	# every side (omni); a transmitter drives nothing.
	&"wire_transmitter": {"kind": "transmitter", "plates": 3},
	&"wire_receiver": {"kind": "receiver", "plates": 3, "omni": true},
	# Hydraulics, part a (section 32): scripts/wiring/wiring_pipes.gd. A
	# pressure sensor drives wires out of every side (omni).
	&"intake": {"kind": "intake", "plates": 3},
	&"valve": {"kind": "valve", "plates": 3},
	&"pressure_sensor": {"kind": "psensor", "plates": 3, "omni": true},
	# Part b (section 33): a pump; a hydraulic piston is a piston driven by
	# pipe pressure, pushing a brick a level (15 at most).
	&"pump": {"kind": "pump", "plates": 3},
	&"hydraulic_piston": {"kind": "piston", "plates": 3, "facing": true, "up": true, "hydraulic": true},
	# Part c (section 34): outlets and jets pour real water (or lava).
	&"outlet": {"kind": "outlet", "plates": 3, "facing": true, "up": true},
	&"water_jet": {"kind": "jet", "plates": 3, "facing": true, "up": true},
	# Section 36: a hose reel (its hose down the column in front).
	&"hose_reel": {"kind": "reel", "plates": 3, "facing": true},
	# Stage 4b (section 37): scripts/wiring/wiring_turntable.gd. 2 x 2, laid
	# in front-right of where it is placed (as a trapdoor).
	&"turntable": {"kind": "turntable", "plates": 3, "w": 2, "d": 2, "facing": true},
	# Kinetics (Docs/MineKinetics.md): scripts/kinetics/kinetics.gd. A part's
	# axis is its facing's line; up faces up (a vertical axis).
	&"shaft": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"cog": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"large_cog": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"gearbox": {"kind": "kinetic", "plates": 3},
	&"hand_crank": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"motor": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"clutch": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"gearshift": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"speedometer": {"kind": "kinetic", "plates": 3, "facing": true, "up": true, "omni": true},
	# K2 (Docs/MineKinetics.md 8): the water wheel, the machines, the stress gauge.
	&"water_wheel": {"kind": "kinetic", "plates": 3, "facing": true},
	&"fan": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"millstone": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"mechanical_press": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"mechanical_drill": {"kind": "kinetic", "plates": 3, "facing": true},
	&"mechanical_saw": {"kind": "kinetic", "plates": 3, "facing": true},
	&"stress_gauge": {"kind": "kinetic", "plates": 3, "facing": true, "up": true, "omni": true},
	# K3 (Docs/MineKinetics.md 9): a belt a plate high (its axis across its
	# facing, the way it runs), the windmill, the bearing (2 x 2, a turntable
	# turned by a shaft), the rope pulley (a winch turned by a shaft), the
	# mechanical pump (WiringPipes' pump, turned).
	&"belt": {"kind": "kinetic", "plates": 1, "facing": true},
	# K6 (Docs/MineKinetics.md 12): a belt up a slope, a plate up a stud,
	# rising the way it faces (two plates tall: its top from 1 to 2).
	&"belt_slope": {"kind": "kinetic", "plates": 2, "facing": true},
	# K6: the hinge bearing (a drawbridge): the bricks on its front turned
	# about its axle, off the grid while turned (KineticSwing).
	&"hinge_bearing": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	&"windmill": {"kind": "kinetic", "plates": 3, "facing": true},
	&"mechanical_bearing": {"kind": "kinetic", "plates": 3, "w": 2, "d": 2, "facing": true},
	&"rope_pulley": {"kind": "kinetic", "plates": 3, "facing": true},
	&"mechanical_pump": {"kind": "kinetic", "plates": 3, "facing": true, "up": true},
	# Section 38: scripts/wiring/wiring_winch.gd. Its rope goes down in front.
	&"winch": {"kind": "winch", "plates": 3, "facing": true},
	# Stage 5b (section 39): scripts/wiring/wiring_bore.gd. A placer lays a
	# brick of its slots in front; a breaker breaks the brick in front.
	&"placer": {"kind": "placer", "plates": 3, "facing": true},
	&"breaker": {"kind": "breaker", "plates": 3, "facing": true},
	# Puzzles (Docs/MinePuzzles.md 9): scripts/puzzles/puzzle_sites.gd.
	&"solve_brick": {"kind": "solve", "plates": 3, "w": 2, "d": 2, "facing": true, "omni": true},
	&"dial": {"kind": "dial", "plates": 3, "facing": true, "omni": true},
	&"clue_tile": {"kind": "clue", "plates": 6, "w": 2, "facing": true},
	&"puzzle_plate": {"kind": "pplate", "plates": 1, "w": 2, "d": 2, "omni": true},
	# Step 3 (MinePuzzles.md 13): sliding bricks, a brick tall, laid along
	# their facing (the arrow); the pushable block (scripts/puzzles/).
	&"slide_piece": {"kind": "slide", "plates": 3, "w": 3, "d": 6, "facing": true},
	&"slide_piece_long": {"kind": "slide", "plates": 3, "w": 3, "d": 9, "facing": true},
	&"slide_key": {"kind": "slide", "plates": 3, "w": 3, "d": 6, "facing": true},
	&"push_block": {"kind": "block", "plates": 3, "w": 2, "d": 2},
	&"sokoban_crate": {"kind": "block", "plates": 9, "w": 2, "d": 2},
	&"knight_tile": {"kind": "ktile", "plates": 1, "w": 4, "d": 4},
	# A crate jam's crates (MinePuzzles.md 21.5): four bricks tall, laid along
	# their facing as the sliding bricks are.
	&"jam_crate": {"kind": "slide", "plates": 12, "w": 5, "d": 10, "facing": true},
	&"jam_crate_long": {"kind": "slide", "plates": 12, "w": 5, "d": 15, "facing": true},
	# A water-levels room's wheel and gauge (MinePuzzles.md 21.6).
	&"sluice_wheel": {"kind": "dial", "plates": 6, "w": 2, "d": 2, "facing": true},
	&"water_gauge": {"kind": "clue", "plates": 6, "w": 2, "facing": true},
	&"reset_lever": {"kind": "resetlever", "plates": 3, "facing": true},
	# Stage 8 (section 46): generated traps' creative trap stone (wiring_dungeon.gd).
	&"trap_stone": {"kind": "trapstone", "plates": 3, "w": 2, "d": 2, "facing": true},
	# Step 6 (MinePuzzles.md 17): a chess piece or an idol, 2 bricks tall.
	&"statue": {"kind": "statue", "plates": 6, "w": 2, "d": 2, "facing": true},
	# Step 8 (MinePuzzles.md 19): the jug (on the weight plate above), the
	# note brick.
	&"jug": {"kind": "jug", "plates": 3},
	&"note_brick": {"kind": "note", "plates": 3, "reads": true},
	# MinePuzzles.md 21.18-21.19: the hint stone, the stacking stones' plinth,
	# the rolling ball.
	&"hint_stone": {"kind": "hint", "plates": 6, "facing": true},
	&"stone_plinth": {"kind": "plinth", "plates": 3, "w": 3, "d": 3},
	&"roll_ball": {"kind": "rball", "plates": 5, "w": 2, "d": 2},
}
## The fifth facing: up (a piston laid looking steeply down).
const FACE_UP := 4
## Plates in a course (a brick's height): a placed brick is one course of
## plate cells.
const COURSE := 3
## The most bricks one push moves (Minecraft's 12).
const PISTON_LIMIT := 12
## Pushes started in one tick; the rest wait for the next.
const PUSHES_PER_TICK := 4
## A move's slide (s), and the longest wait for the tiles at each end.
const MOVE_TIME := 0.2
const MOVE_WAIT := 0.35
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const SIDE_NAMES := ["+x", "-x", "+z", "-z"]

const COL_TILE := Color(0.24, 0.25, 0.27)
const COL_OFF := Color(0.42, 0.24, 0.13, 0.0)
const COL_ON := Color(1.0, 0.32, 0.12, 1.0)
const COL_PIPE_TILE := Color(0.2, 0.23, 0.29)
const COL_PIPE_OFF := Color(0.22, 0.3, 0.42, 0.0)
const COL_PIPE_ON := Color(0.25, 0.62, 1.0)

var host: Node = null
var drops: DroppedItems = null
## Survival: what breaks drops (the host's `survival` wins when it has one).
var survival := false
## Is plate cell (x, y, z) solid ground? BrickTerrain's by default.
var solid_fn: Callable = func(x: int, y: int, z: int) -> int: return BrickTerrain.solid_at(x, y, z)
## solid_fn as made (the terrain's): while it is the one in use, a box's wire
## bricks are asked of BrickTerrain in one call (WiringLinks.scan).
var terrain_solid: Callable = solid_fn
## The feet of whoever can press a tile or cross a string (terrain frame).
## The host's player by default; a probe gives its own.
var bodies_fn: Callable = func() -> Array: return _host_bodies()
## () -> the players' feet only (section 42.2: sensors set to players or creatures).
var players_fn: Callable = func() -> Array: return _host_players()
## Loud things this tick, [at, radius, why] (hear; sound sensors, 42.2).
var heard: Array = []
## Smoke standing in the world (section 42.6): [{"box", "until"}].
var smokes: Array = []
## The placed brick holding cell (x, course, z), Vector4i(rx, rz, sx, sz) or
## zeros; clearing and laying plate boxes; marking a placed brick. The real
## field's by default; a probe gives its own ground (pistons, section 18).
var rect_fn: Callable = func(x: int, course: int, z: int) -> Vector4i: return BrickTerrain.placed_rect(x, course, z)
var clear_fn: Callable = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return BrickTerrain.fill_box(lo, hi, BrickTerrain.MAT_AIR, false)
var lay_fn: Callable = func(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary: return BrickTerrain.fill_box(lo, hi, mat, false)
var mark_fn: Callable = func(lo: Vector3i, hi: Vector3i, mat: int) -> int: return BrickTerrain.mark_placed(lo, hi, mat)
## Pistons' moves drawn sliding (a host in the tree); off: written at once.
var animate := true

## cell -> true: a cable tile there.
var cables := {}
## A wire brick's stud of a course, keyed by its bottom plate cell -> true
## (stage 7, WiringLinks): nodes of the nets as cables are.
var wires := {}
## The cable cells that are pipes (section 32): cell -> true.
var pipes := {}
## Part c (section 34): broken pipes pouring (cell -> {flow_t, moved}); each
## pipe net's feed (net -> intakes and pumps), worked out each tick; tiles
## moved at a cell that the water has not done yet ("cell|what" -> the number
## of each one's command).
var leaks := {}
var pipe_feed := {}
var fluid_seen := {}
## The budget (section 36): pipe net -> its budget's key (nets joined over
## open valves share one); budget -> [load, pressure].
var pipe_group := {}
var pipe_load := {}
## bottom cell -> {"item", "on", "facing", "setting", "timer", "out", "lit",
## "prev", "queue", "node"}
var devices := {}
## WHERE THE PARTS ARE (Docs/FrameHunt.md 12): the cells of `devices` and of
## `cables` by block of 16 x 16 studs, and the observers and gate tiles by
## themselves. Every edit of the ground asked every part in the world five times
## over whether it stood near (`check`, `_poke`), and every part placed asked
## them all again: 0.15 ms each with a few temples laid, and a dig pays it too.
## Kept by `_index` / `_unindex`, called where the two tables are written.
const NEAR_SHIFT := 4
var _devices_in := {}
var _cables_in := {}
var _observers := {}
var _gatetiles := {}


static func _index(where: Dictionary, c: Vector3i) -> void:
	var b := Vector2i(c.x >> NEAR_SHIFT, c.z >> NEAR_SHIFT)
	if where.has(b):
		where[b][c] = true
	else:
		where[b] = {c: true}


static func _unindex(where: Dictionary, c: Vector3i) -> void:
	var b := Vector2i(c.x >> NEAR_SHIFT, c.z >> NEAR_SHIFT)
	if where.has(b):
		where[b].erase(c)
		if where[b].is_empty():
			where.erase(b)


func _index_device(c: Vector3i, item: StringName) -> void:
	_index(_devices_in, c)
	match str(DEVICES[item].kind):
		"observer":
			_observers[c] = true
		"gatetile":
			_gatetiles[c] = true


func _unindex_device(c: Vector3i) -> void:
	_unindex(_devices_in, c)
	_observers.erase(c)
	_gatetiles.erase(c)


## Probes: "" when the blocks and lists hold the tables' cells, no more, no fewer.
func index_wrong() -> String:
	for pair: Array in [["devices", devices, _devices_in], ["cables", cables, _cables_in]]:
		var n := 0
		for b in pair[2]:
			for c in pair[2][b]:
				n += 1
				if not pair[1].has(c):
					return "%s: %s is in the index only" % [pair[0], c]
		if n != pair[1].size():
			return "%s: %d in the index, %d in the table" % [pair[0], n, pair[1].size()]
	for c in devices:
		var k := str(DEVICES[devices[c].item].kind)
		if _observers.has(c) != (k == "observer") or _gatetiles.has(c) != (k == "gatetile"):
			return "%s at %s is in the wrong list" % [devices[c].item, c]
	return ""


## The cells of `table` (kept in `where`) in the box lo..hi, a list of their own.
static func _cells_in(where: Dictionary, table: Dictionary, lo: Vector3i, hi: Vector3i) -> Array:
	var x0 := lo.x >> NEAR_SHIFT
	var x1 := hi.x >> NEAR_SHIFT
	var z0 := lo.z >> NEAR_SHIFT
	var z1 := hi.z >> NEAR_SHIFT
	var out: Array = []
	if (x1 - x0 + 1) * (z1 - z0 + 1) > where.size():
		for c in table:
			if _inside(c, lo, hi):
				out.append(c)
		return out
	for bx in range(x0, x1 + 1):
		for bz in range(z0, z1 + 1):
			for c in where.get(Vector2i(bx, bz), {}):
				if _inside(c, lo, hi):
					out.append(c)
	return out
## The parts the tick walks: `devices` less those of the temples asleep far
## from every player (WiringSleep, section 48); the same dictionaries.
var awake := {}
var asleep := {}
var asleep_nets := {}
var sleep_units: Array = []
var sleep_stone := -1
var sleep_dirty := false
var sleep_touched: Array[Vector3i] = []
## cable cell -> net id; net id -> {"cells": Array[Vector3i], "level": int}.
var net_of := {}
var nets := {}
var _next_net := 1
## trip hook -> its partner (both ways).
var pairs := {}
## plate cell -> the bottom cell of the device filling it.
var _occupied := {}

## Ground edits the traps kit queued, made at the end of the tick
## (WiringTraps.flush): [lo, hi, material, device cell or null].
var trap_edits: Array = []
## Charge bricks gone off (section 41.4), for probes and gates.
var charges_gone := 0
## Bodies a move's bricks were driven into (the crusher, section 42.1).
var crushed := 0
## Boulders let go (section 42.7).
var boulders_rolled := 0
## Pawns standing on glue or ice the wiring set (WiringFloor.floors).
var floored := {}
## The last laying order handed to a portal or pad (their rings, section 44).
var portal_order := 0
## The minecarts (WiringCart, section 45), children of the wiring.
var carts: Array = []
var _changed_cells: Array[Vector3i] = []
var _logic_dirty := false
var _draw_dirty := false
var _pairs_dirty := false
## A gate tile went: the next tick floods their support again.
var _gatetiles_dirty := false
var _clock := 0.0
## Ticks run (probes), cells flooded by the last rebuild.
var ticks := 0
var last_flooded := 0
## Pistons: moves under way (each {bricks, step, phase, ...}), pushes started
## this tick, moves done (probes), why the last push stalled.
var _moves: Array = []
var _pushes := 0
var moves_done := 0
var last_stall := ""

var _stud := 0.35
var _plate := 0.14
var _tiles_mi: MultiMeshInstance3D = null
var _cable_mi: MultiMeshInstance3D = null
var _string_mi: MultiMeshInstance3D = null
## Wire bricks' copper bands (stage 7).
var _wire_mi: MultiMeshInstance3D = null
## The wrench's view: the cables again, through walls.
var _xray_tiles: MultiMeshInstance3D = null
var _xray_cable: MultiMeshInstance3D = null
var _readout: Label = null
## Puzzle sites (PuzzleSites): id -> record; the devices their seal keeps;
## every solved site's channel (its level) for the wireless links.
var sites := {}
## Generated trap rooms (WiringDungeon, Docs/MineWiring.md 46): id -> record.
var rooms := {}
## A room's parts as laid: cell -> room id (re-arming tells spent from broken).
var room_parts := {}
## Dungeons (WiringDungeon, 46.9): id -> a chain of rooms laid a piece a tick.
var dungeons := {}
var sealed_devices := {}
var puzzle_chan := {}
## Puzzle subtitles (Docs/MinePuzzles.md 2.7): a line at the bottom.
var _say: Label = null
var _say_left := 0.0
const SAY_TIME := 3.5

## SKY LIGHT in caves (Docs/MineWiring.md 22). `light_fn(point)` gives the sky
## and lava block levels (0..15) at a point (terrain frame): the mine world's
## MineSkyLit.levels_at by default, when it has one (sky light on); a probe
## gives its own (`use_sky_light`). Unset: everything lit as outdoors.
var light_fn: Callable
## The mine world's MineSkyLit (devices are tracked by it), or null.
var _sky: MineSkyLit = null
## Cable cell -> Vector2(sky, block), asked; cells still to ask (a frame's
## asking budget at a time, MineSkyLit's).
var cell_light := {}
var _light_todo: Array[Vector3i] = []
## Devices placed while `defer_light` is on are given their sky-lit
## materials later, a few a frame (LIGHT_LATER_US): ~3 ms a device in the
## world, so a temple hall's forty cost 120 ms in one frame
## (MinePuzzles.md 21.13). PuzzleTemple turns it on while it lays.
var defer_light := false
## On: who places a part shows it, once its own extras are set (PuzzleSites._put).
var show_after := false
var _light_later: Array = []
const LIGHT_LATER_US := 4000
var _light_queued := {}
var _light_dirty := false
var lights_asked := 0
## The sky level reads the tiles' baked tops, which lag an edit until the tile
## is rebuilt: the wires near an edit are asked again this long after it (s).
const LIGHT_AGAIN := 0.6
var _light_again: Array = []   # [time left, lo, hi]

## LAMP LIGHTS (Docs/MineWiring.md 23): only the lit lamps nearest the eye
## hang a real light (an OmniLight3D from a pool, 4.5 m, no shadow); the rest
## glow. How many: `lamp_lights`, or -1 for Options > Video > Lamp Lights
## (BrickGridLight.near_max: Off 0, 2, 4, 8) times two -- 8 by default.
var lamp_lights := -1
## Where the eye is (terrain frame): the camera's by default; a probe's own.
var view_fn: Callable
## Lamp cell -> its pool light, for the gate and the probe.
var lamp_light_of := {}
var _lamp_pool: Array[OmniLight3D] = []
var _lamps_dirty := false
var _lamp_clock := 0.0
## How often the nearest are picked again as the eye moves (s).
const LAMP_PICK := 0.25
## A lamp that has a light keeps it till another is this much nearer (m).
const LAMP_KEEP_M := 1.0


func setup(p_host: Node, p_drops: DroppedItems) -> void:
	host = p_host
	drops = p_drops
	_stud = BrickWorld.get_stud_metres()
	_plate = BrickWorld.get_plate_metres()
	if _tiles_mi == null:
		_make_draw()
	var sky = host.get("sky_lit") if host != null else null
	if sky is MineSkyLit:
		_sky = sky
		use_sky_light(func(p: Vector3) -> Vector2: return _sky.levels_at(p))


## Wires take the sky light of their cells from now on: `fn(point)` ->
## Vector2(sky, block). Their MultiMeshes carry it per instance
## (INSTANCE_CUSTOM, the falling sand's way) and draw with wiring.gdshader's
## SKY_LIT copy.
func use_sky_light(fn: Callable) -> void:
	light_fn = fn
	if _tiles_mi == null:
		_make_draw()
	var mat := ShaderMaterial.new()
	mat.shader = wire_shader(true)
	for mi in [_tiles_mi, _cable_mi, _string_mi]:
		var mm: MultiMesh = mi.multimesh
		mm.instance_count = 0
		mm.use_custom_data = true
		mi.material_override = mat
	for c in cables:
		_queue_light(c)
	_draw_dirty = true


static var _wire_shaders := [null, null]


## wiring.gdshader, or its copy with `#define SKY_LIT` in front.
static func wire_shader(sky: bool) -> Shader:
	var i := 1 if sky else 0
	if _wire_shaders[i] == null:
		var src: Shader = load("res://shaders/wiring.gdshader")
		_wire_shaders[i] = MineSkyLit._with_define(src, "SKY_LIT") if sky else src
	return _wire_shaders[i]


## Light reaches 15 cells: the wires within 16 studs and 16 courses of an
## edit's box take their levels again (MineSkyLit.REACH).
func _relight(lo: Vector3i, hi: Vector3i) -> void:
	var r := Vector3i(16, 16 * COURSE, 16)
	for c in (cables.keys() if lo.x == -WHOLE else _cells_in(_cables_in, cables, lo - r, hi + r)):
		_queue_light(c)
	for c in pairs:
		if lo.x == -WHOLE or _inside(c, lo - r, hi + r):
			_queue_light(c)


func _queue_light(c: Vector3i) -> void:
	if light_fn.is_valid() and not _light_queued.has(c):
		_light_queued[c] = true
		_light_todo.append(c)


## A cell's levels as a colour for INSTANCE_CUSTOM (r sky, g block, 0..1);
## not asked yet: the eye's level (things appear near the player).
func _light_col(c: Vector3i) -> Color:
	var v: Vector2
	if cell_light.has(c):
		v = cell_light[c]
	else:
		_queue_light(c)
		v = Vector2(float(host.get("_eye_sky")) if host != null and host.get("_eye_sky") != null else 15.0, 0.0)
	return Color(v.x / 15.0, v.y / 15.0, 0.0, 0.0)


## Asks the cells waiting, within MineSkyLit's frame budget (one always).
func ask_lights(all := false) -> void:
	var n := 0
	while not _light_todo.is_empty():
		if not all and n > 0 and _sky != null and not _sky.has_room():
			break
		var c: Vector3i = _light_todo.pop_front()
		_light_queued.erase(c)
		n += 1
		if not cables.has(c) and not pairs.has(c):
			continue
		var v: Vector2 = light_fn.call(cable_box(c).get_center())
		lights_asked += 1
		if not cell_light.has(c) or cell_light[c] != v:
			cell_light[c] = v
			_light_dirty = true


func _ready() -> void:
	if _tiles_mi == null:
		_stud = BrickWorld.get_stud_metres()
		_plate = BrickWorld.get_plate_metres()
		_make_draw()


## The wrench's readout goes on this HUD layer.
func set_hud(layer: CanvasLayer) -> void:
	_readout = Label.new()
	_readout.name = "WiringReadout"
	_readout.add_theme_font_size_override("font_size", 15)
	_readout.add_theme_color_override("font_outline_color", Color.BLACK)
	_readout.add_theme_constant_override("outline_size", 4)
	_readout.anchor_left = 0.5
	_readout.anchor_right = 0.5
	_readout.anchor_top = 0.5
	_readout.anchor_bottom = 0.5
	_readout.offset_left = 24
	_readout.offset_top = 18
	_readout.visible = false
	layer.add_child(_readout)
	_say = Label.new()
	_say.name = "PuzzleSubtitle"
	_say.add_theme_font_size_override("font_size", 20)
	_say.add_theme_color_override("font_outline_color", Color.BLACK)
	_say.add_theme_constant_override("outline_size", 6)
	_say.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_say.anchor_left = 0.5
	_say.anchor_right = 0.5
	_say.anchor_top = 1.0
	_say.anchor_bottom = 1.0
	_say.offset_left = -400
	_say.offset_right = 400
	# Over the hotbar's caption line, not on the hotbar (the gate's picture).
	var above := HotbarHud.BOTTOM + 2 * HotbarHud.SLOT + HotbarHud.GAP + 32
	_say.offset_top = -above - 30
	_say.offset_bottom = -above
	_say.visible = false
	layer.add_child(_say)


## A puzzle's subtitle (PuzzleSites.say), shown for a few seconds.
func say(text: String) -> void:
	if _say == null:
		return
	_say.text = text
	_say.visible = true
	_say_left = SAY_TIME


## Bricks a hinge or sails turn (MineKinetics.md 12, 13): posed in the
## physics step, so a player standing on them is carried step by step (in
## a drawn frame several physics steps may pass).
func _physics_process(delta: float) -> void:
	if has_meta("kin_swings"):
		KineticSwing.frame(self, delta)


func _process(delta: float) -> void:
	if not _carts_saved.is_empty() and not devices.is_empty():
		for e in _carts_saved:
			var k := place_cart(Vector3i(int(e[0]), int(e[1]), int(e[2])),
					Vector3i(int(e[3]), int(e[7]) if e.size() > 7 else 0, int(e[4])), str(e[8]) if e.size() > 8 else "cart")
			if k != null and k.kind == "chest" and e.size() > 9 and e[9] is Array:
				Inventory._load_array(k.slots, e[9])
			if k != null:
				k.t = float(e[5])
				k.speed = float(e[6])
		_carts_saved = []
	if _say_left > 0.0:
		_say_left -= delta
		if _say_left <= 0.0 and _say != null:
			_say.visible = false
	if not _moves.is_empty():
		_step_moves(delta)
	if not _light_again.is_empty():
		for k in range(_light_again.size() - 1, -1, -1):
			var e: Array = _light_again[k]
			e[0] = float(e[0]) - delta
			if float(e[0]) <= 0.0:
				_light_again.remove_at(k)
				_relight(e[1], e[2])
				if _sky != null:
					_sky.dirty_box(e[1], e[2])   # the devices (and chests) too
	if not _light_todo.is_empty():
		ask_lights()
	if not _light_later.is_empty():
		_light_some()
	if _light_dirty:
		_light_dirty = false
		_draw_dirty = true
	_lamp_clock += delta
	if _lamps_dirty or (_lamp_clock >= LAMP_PICK and not lamp_light_of.is_empty()):
		place_lamp_lights()
	_clock += delta
	if _clock < TICK:
		return
	_clock = fmod(_clock, TICK)
	tick()


## One tick: nets rebuilt where cables changed, string pairs found again,
## the logic run (when anything can change), drawn.
func tick() -> void:
	ticks += 1
	_pushes = 0
	if not _changed_cells.is_empty():
		_rebuild(_changed_cells)
		sleep_touched.append_array(_changed_cells)
		sleep_dirty = true
		_changed_cells.clear()
		_logic_dirty = true
		_draw_dirty = true
	if _gatetiles_dirty:
		drop_unheld_gatetiles(_riding() if not _moves.is_empty() else {})
	if _pairs_dirty:
		_pairs_dirty = false
		_find_pairs()
		_draw_dirty = true
		_logic_dirty = true
	WiringSleep.tend(self)
	if _logic_dirty or _live():
		_logic_dirty = false
		_evaluate()
	if _draw_dirty:
		_draw_dirty = false
		_redraw()
	WiringTraps.flush(self)


## A part laid (or moved here) runs from now; its temple stays awake a while.
func _wake_part(c: Vector3i) -> void:
	awake[c] = devices[c]
	asleep.erase(c)
	sleep_touched.append(c)
	sleep_dirty = true


func _drop_part(c: Vector3i) -> void:
	awake.erase(c)
	asleep.erase(c)
	sleep_dirty = true


## Anything that changes by itself: a sensor, a timer, a gate, a leak.
func _live() -> bool:
	if not leaks.is_empty() or not smokes.is_empty() or not carts.is_empty():
		return true
	for c in awake:
		var d: Dictionary = devices[c]
		var k: String = DEVICES[d.item].kind
		if k == "pressure" or k == "gate" or k == "pplate" or int(d.timer) > 0 \
				or (k != "switch" and k != "solve" and k != "dial" and int(d.out) > 0):
			return true
		if k == "trip" and pairs.has(c):
			return true
		if k == "piston" and bool(d.on) != (int(d.prev) > 0):
			return true    # a stalled push tries again each tick
		if k == "turntable" and WiringTurns.live(d):
			return true    # a quarter still to make
		if k == "kinetic" and Kinetics.live(d):
			return true    # turning: what stands on it is carried (MineKinetics.md 4)
		if k == "winch" and WiringWinch.live(self, c, d):
			return true    # still winching
		if k == "note" and PuzzleNote.live(d):
			return true    # a held note buzzes
		if k == "crumble" or k == "spring" or k == "glue" or k == "ice" or k == "portal" or k == "tpad" or k == "weight" or k == "sound" or k == "laser" or k == "float" \
				or (k == "smoke" and bool(d.on)) or k == "boulder" \
				or (k == "turret" and int(d.prev) > 0) \
				or ((k == "spikes" or k == "blade") and bool(d.on)):
			return true    # a step on it, or spikes up hurting again
	if not sites.is_empty() and PuzzleSites.waiting(self):
		return true    # a played puzzle counting down to reset itself (MinePuzzles.md 14)
	if not sites.is_empty() and PuzzleSites.room_live(self):
		return true    # a room with the player near: its landings, its exit (MinePuzzles.md 21.4, 21.5)
	if (not rooms.is_empty() or not dungeons.is_empty()) and WiringDungeon.waiting(self):
		return true    # a sprung trap room counting down to re-arm (section 46)
	return false


static func key_of(c: Vector3i) -> String:
	return "%d,%d,%d" % [c.x, c.y, c.z]


static func is_device(item: StringName) -> bool:
	return DEVICES.has(item)


static func plates_of(item: StringName) -> int:
	return int(DEVICES[item].get("plates", 3)) if DEVICES.has(item) else 3


static func has_facing(item: StringName) -> bool:
	return DEVICES.has(item) and bool(DEVICES[item].get("facing", false))


## The side to a facing's right, seen from above (y up).
static func right_of(f: int) -> int:
	var s := SIDES[f]
	return SIDES.find(Vector3i(-s.z, 0, s.x))


## The facing nearest a horizontal direction (a device faces away from the
## player placing it).
static func facing_of(dir: Vector3) -> int:
	if absf(dir.x) >= absf(dir.z):
		return 0 if dir.x >= 0.0 else 1
	return 2 if dir.z >= 0.0 else 3


static func can_face_up(item: StringName) -> bool:
	return DEVICES.has(item) and bool(DEVICES[item].get("up", false))


## The facing a device is laid with, from the camera's direction: away from
## the player, or UP for a piston when the camera looks steeply down.
static func facing_for(item: StringName, dir: Vector3) -> int:
	if can_face_up(item) and dir.normalized().y < -0.75:
		return FACE_UP
	return facing_of(dir)


static func facing_name(f: int) -> String:
	return "up" if f == FACE_UP else SIDE_NAMES[clampi(f, 0, 3)]


func cell_of(p: Vector3) -> Vector3i:
	return Vector3i(floori(p.x / _stud), floori(p.y / _plate), floori(p.z / _stud))


func cable_box(c: Vector3i) -> AABB:
	return AABB(Vector3(c.x * _stud, c.y * _plate, c.z * _stud), Vector3(_stud, _plate, _stud))


## The bottom cells a device stands on: its own cell, then `w` studs to the
## right of its facing and `d` to its front.
static func footprint(c: Vector3i, item: StringName, facing: int) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var def: Dictionary = DEVICES.get(item, {})
	var f := clampi(facing, 0, 3)
	var right := SIDES[right_of(f)]
	var front := SIDES[f]
	for i in int(def.get("w", 1)):
		for k in int(def.get("d", 1)):
			out.append(c + right * i + front * k)
	return out


## Every plate cell a device fills.
static func cells_of(c: Vector3i, item: StringName, facing: int) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for b in footprint(c, item, facing):
		for dy in plates_of(item):
			out.append(b + Vector3i(0, dy, 0))
	return out


func device_box(c: Vector3i, item: StringName = &"", facing := -1) -> AABB:
	var it := item
	var f := facing
	if devices.has(c):
		if it == &"":
			it = devices[c].item
		if f < 0:
			f = int(devices[c].facing)
	var box := AABB()
	var first := true
	for b in footprint(c, it, maxi(f, 0)):
		var one := AABB(Vector3(b.x * _stud, b.y * _plate, b.z * _stud), Vector3(_stud, plates_of(it) * _plate, _stud))
		box = one if first else box.merge(one)
		first = false
	return box


func _solid(c: Vector3i) -> bool:
	return int(solid_fn.call(c.x, c.y, c.z)) != 0


## The device whose box holds plate cell `c`, as its bottom cell, or null.
func _device_at(c: Vector3i):
	return _occupied.get(c, null)


## Is a device held where it stands? A trapdoor by ground under it or beside
## it at its plate; any other by ground under every cell of its footprint.
func _supported(c: Vector3i, item: StringName, facing: int) -> bool:
	var fp := footprint(c, item, facing)
	if WiringTraps.is_terrain(item):
		return WiringTraps.held(self, c)
	if WiringSecret.is_secret(item):
		return WiringSecret.held(self, c)   # in a wall, a doorway, a ceiling
	if WiringBoulder.is_boulder(item) and devices.has(c):
		return true   # one left unheld rolls (WiringBoulder.evaluate), not breaks
	if WiringFloat.is_float(item):
		# Laid on ground or in water; one standing is never broken for being
		# unheld -- it sinks by itself (WiringFloat.evaluate).
		return devices.has(c) or WiringFloat.held(self, c)
	if str(DEVICES.get(item, {}).get("kind", "")) == "gatetile":
		# Ground under it, or another gate tile under or beside it.
		if _solid(c + Vector3i.DOWN) or _is_gatetile(c + Vector3i.DOWN):
			return true
		for s in SIDES:
			if _is_gatetile(c + s):
				return true
		return false
	if str(DEVICES.get(item, {}).get("kind", "")) == "crumble":
		# Laid where something holds it; one standing crumbles instead of
		# breaking when its holder goes (WiringFloor.evaluate).
		return devices.has(c) or WiringFloor.held(self, c)
	if str(DEVICES.get(item, {}).get("kind", "")) == "block":
		return PuzzleBlocks.supported(self, c, item, facing)   # ground, or a plate under it
	if str(DEVICES.get(item, {}).get("kind", "")) == "ktile":
		# A knight room's tile spans its pit (Docs/MinePuzzles.md 21.4): held
		# by its room. A builder's own needs ground under it.
		return devices.has(c) or PuzzleBlocks.supported(self, c, item, facing)
	if str(DEVICES.get(item, {}).get("kind", "")) == "jug":
		return PuzzleBlocks.supported(self, c, item, facing)   # ground, or a plate under it
	if Kinetics.is_kinetic(item):
		return Kinetics.held(self, c, item, facing)   # ground, or a part under it or on its axle (MineKinetics.md 9)
	if str(DEVICES.get(item, {}).get("kind", "")) == "trapdoor":
		for b in fp:
			if _solid(b + Vector3i.DOWN):
				return true
			for s in SIDES:
				if not fp.has(b + s) and _solid(b + s):
					return true
		return false
	for b in fp:
		if not _solid(b + Vector3i.DOWN):
			return false
	return true


## Is plate cell `c` part of a gate tile?
func _is_gatetile(c: Vector3i) -> bool:
	var b = _occupied.get(c, null)
	return b != null and devices.has(b) and str(DEVICES[devices[b].item].kind) == "gatetile"


## The column an observer watches: the stud in front of it, its height.
func _watched(c: Vector3i) -> Array:
	var f := SIDES[int(devices[c].facing)]
	return [c + f, c + f + Vector3i(0, plates_of(devices[c].item) - 1, 0)]


## Something changed in the plate cells lo..hi: the observers watching any of
## them give their pulse.
func _poke(lo: Vector3i, hi: Vector3i) -> void:
	for c in _observers:
		var w := _watched(c)
		var a: Vector3i = w[0]
		var b: Vector3i = w[1]
		if a.x >= lo.x and a.x <= hi.x and a.z >= lo.z and a.z <= hi.z and b.y >= lo.y and a.y <= hi.y:
			devices[c].timer = OBSERVER_TICKS
			_logic_dirty = true


## The player's feet, and every living creature's (MineMobs: zombies, pigs,
## the rest), so a zombie walking into a trap springs it (Docs/MineWiring.md
## 21). The mine world has no AI pawns of its own (section 19). A creature far
## off (its pawn asleep) counts where it was last.
func _host_players() -> Array:
	if host != null and host.has_method("player_feet_local"):
		var p: Vector3 = host.player_feet_local()
		if p != Vector3.INF:
			return [p]
	return []


## Something loud at `at` (terrain frame), heard within `radius` m: a shot, a
## blast, an alarm. Sound sensors hear it on the next tick (section 42.2).
func hear(at: Vector3, radius: float, why: String) -> void:
	heard.append([at, radius, why])
	_logic_dirty = true


func _host_bodies() -> Array:
	var out := []
	if host != null and host.has_method("player_feet_local"):
		var p: Vector3 = host.player_feet_local()
		if p != Vector3.INF:
			out.append(p)
	var mm = host.get("mobs") if host != null else null
	if mm != null and is_instance_valid(mm):
		out.append_array(creature_feet(mm.mobs))
	return out


## The feet (terrain frame) of the creatures in `list` that are alive and on
## their own feet (not held).
static func creature_feet(list: Array) -> Array:
	var out := []
	for m in list:
		if m == null or not is_instance_valid(m) or m.is_dead() or bool(m.get("held")):
			continue
		var f: Vector3 = m.last_feet if bool(m.get("far")) else m.feet()
		if f != Vector3.INF:
			out.append(f)
	return out


# ---------------------------------------------------------------------------
# Placing and breaking

## Would a cable fit at `c`: air, ground under it, nothing there.
func can_place_cable(c: Vector3i) -> bool:
	return not cables.has(c) and _device_at(c) == null and not _solid(c) and _solid(c + Vector3i.DOWN) \
			and not _in_head(c)


func place_cable(c: Vector3i, force := false, pipe := false) -> bool:
	if not force and not can_place_cable(c):
		return false
	cables[c] = true
	_index(_cables_in, c)
	if pipe:
		pipes[c] = true
	leaks.erase(c)   # a pipe laid in a leak mends it
	_queue_light(c)
	_changed_cells.append(c)
	_pairs_dirty = true
	_poke(c, c)
	_changed()
	return true


func can_place_device(c0: Vector3i, item: StringName = &"lamp", facing := 0) -> bool:
	var c := WiringTraps.snap(self, c0, item)
	if not _supported(c, item, facing):
		return false
	for k in cells_of(c, item, facing):
		if _solid(k) or cables.has(k) or _device_at(k) != null or _in_head(k):
			return false
	return true


func place_device(c0: Vector3i, item: StringName, on := false, force := false, facing := 0, setting := -1) -> bool:
	var c := c0 if force else WiringTraps.snap(self, c0, item)
	if not is_device(item) or (not force and not can_place_device(c, item, facing)):
		return false
	var op := str(DEVICES[item].get("op", ""))
	var st := setting
	if st < 0:
		st = 2 if op == "delay" else (5 if op == "pulse" else (WiringWinch.TRAVEL_DEFAULT if WiringWinch.is_winch(item) else 0))
	var f := clampi(facing, 0, FACE_UP if can_face_up(item) else 3)
	var node := _device_node(c, item, f)
	add_child(node)
	if defer_light and _sky != null:
		_light_later.append(node)
	else:
		_light_device(node)
	devices[c] = {"item": item, "on": on, "facing": f, "setting": st, "timer": 0,
			"out": 0, "lit": false, "prev": 0, "queue": [], "step": 0, "node": node}
	_index_device(c, item)
	_wake_part(c)
	for k in cells_of(c, item, f):
		_occupied[k] = c
		leaks.erase(k)
	WiringTraps.on_place(self, c, devices[c], force)
	Kinetics.on_place(self, c, devices[c])
	WiringKeys.on_place(self, c, devices[c])
	WiringSecret.on_place(self, c, devices[c])
	WiringSense.on_place(self, c, devices[c])
	WiringFloat.on_place(self, c, devices[c])
	WiringPortal.on_place(self, c, devices[c])
	if WiringRails.is_rail(item):
		WiringRails.reshape_round(self, c)   # the rails beside it change shape
	PuzzleSites.on_place(self, c, devices[c], force)
	WiringDungeon.on_place(self, c, devices[c], force)
	if not sites.is_empty() and not force:
		PuzzleSites.reseal(self)   # a receiver put on a site's channel is sealed with it
	if not show_after:
		_show_device(c)
	_poke_cells(c)
	_logic_dirty = true
	_pairs_dirty = true
	_changed()
	return true


## RMB on a device. `how`: "use" (a lever turns, a button presses, a delay or
## pulse steps its setting) or "turn" (the wrench: a facing device turns a
## quarter to the right). True if it did something.
func use_device(c: Vector3i, how := "use") -> bool:
	if not devices.has(c):
		return false
	var d: Dictionary = devices[c]
	var def: Dictionary = DEVICES[d.item]
	if d.has("slot") and how != "turn":
		if Kinetics.is_kinetic(d.item):
			return PuzzleGears.cycle(self, c, d, how)   # a gear lock's peg (MineKinetics.md 10)
		return PuzzleCircuits.cycle(self, c, d)   # a circuit puzzle's socket (MinePuzzles.md 20)
	if how == "turn" and PuzzleSites.device_sealed(self, c) and not PuzzleSites.is_part(d.item):
		PuzzleSites.say(self, "[it will not move -- its puzzle holds it]")
		return false   # a sealed puzzle's gate or lever is not turned
	if d.has("held") and PuzzleSites.device_sealed(self, c) \
			and not (how == "use2" and Kinetics.kind(d.item) == "motor"):
		# A puzzle's timer, delay or comparator: its setting is the puzzle.
		# (A gear lock's motor turns round by shift + RMB: MineKinetics.md 12.)
		PuzzleSites.say(self, "[it will not move -- its puzzle holds it]")
		return false
	if PuzzleSites.is_part(d.item):
		if not PuzzleSites.use(self, c, d, how):
			return false
		_logic_dirty = true
		_changed()
		return true
	if d.has("bound") and str(def.kind) in ["door", "trapdoor", "receiver"]:
		# Opened by its puzzle only (Docs/MinePuzzles.md 2.8).
		PuzzleSites.say(self, "[it will not move -- its puzzle holds it]")
		return false
	if how == "turn":
		if not bool(def.get("facing", false)) or footprint(c, d.item, 0).size() > 1:
			return false   # a door or trapdoor is taken up and laid again
		if str(def.kind) == "piston" or str(def.kind) == "kinetic":
			if bool(d.on):
				return false   # extended: not turned
			# +x, +z, -x, -z, then up, then +x again.
			var f0 := int(d.facing)
			d.facing = FACE_UP if f0 == 3 else (0 if f0 == FACE_UP else right_of(f0))
			# Built again: facing up is a different shape.
			var old: Node = d.node
			d.node = _device_node(c, d.item, int(d.facing))
			add_child(d.node)
			_light_device(d.node)
			if is_instance_valid(old):
				old.queue_free()
		else:
			d.facing = right_of(int(d.facing))
		_show_device(c)
		_pairs_dirty = true
	else:
		match str(def.kind):
			"transmitter", "receiver":
				WiringLinks.use(self, c, d, how)
				if not sites.is_empty():
					PuzzleSites.reseal(self)
			"switch":
				d.on = not bool(d.on)
			"button":
				d.timer = BUTTON_TICKS
			"door", "trapdoor", "valve":
				d.on = not bool(d.on)
			"turntable":
				WiringTurns.use(self, c, d)
			"kinetic":
				if not Kinetics.use(self, c, d, how):
					return false
			"winch":
				WiringWinch.use(self, c, d)
			"breaker":
				WiringBore.use(self, c, d)
			"keyhole", "detector":
				return WiringKeys.use(self, c, d, how)
			"spring":
				WiringFloor.use(self, c, d)
			"pressure":
				return WiringSense.use_who(self, c, d)
			"laser", "mirror":
				WiringLaser.use(self, c, d)
			"smoke":
				WiringSmoke.use(self, c, d)
			"pipepiece":
				WiringPipes.turn_piece(self, c, d)
			"portal", "tpad":
				WiringPortal.use(self, c, d, how)
			"trapstone":
				return WiringDungeon.use(self, c, d, how)
			"turret":
				if how == "use2":
					return WiringSense.use_who(self, c, d)
				return WiringTraps.use(self, c, d)
			"sound":
				WiringSense.use(self, c, d)
			"dispenser", "dropper", "placer", "motion", "light", "fluidsense":
				if str(def.kind) == "motion" and how == "use2":
					return WiringSense.use_who(self, c, d)   # who it sees (section 42.2)
				return WiringTraps.use(self, c, d)
			"gate":
				match str(def.get("op", "")):
					"delay":
						d.setting = int(d.setting) % 10 + 1
						d.queue = []
					"pulse":
						var i := PULSE_LENGTHS.find(int(d.setting))
						d.setting = PULSE_LENGTHS[(i + 1) % PULSE_LENGTHS.size()]
					"counter":
						d.setting = WiringTraps.next_count(int(d.setting))
					"compare":
						d.setting = WiringTraps.next_threshold(int(d.setting), how == "use2")
					"toggle", "dice", "timer":
						WiringLogic.use(self, c, d, how)
					"sequence":
						d.setting = (int(d.setting) + 1) % PROGRAMS.size()
						d.erase("program")
						d.timer = 0
						d.step = 0
					_:
						return false
			_:
				return false
		_show_device(c)
	_logic_dirty = true
	_changed()
	return true


## `leak`: broken by a shot, a blast or the ground (not taken by hand): a
## pipe of a pressured net leaks there (section 34).
func remove_cable(c: Vector3i, drop := true, leak := false) -> bool:
	if not cables.has(c):
		return false
	if leak and pipes.has(c) and level_at(c) > 0:
		leaks[c] = {}
	cables.erase(c)
	_unindex(_cables_in, c)
	var was_pipe := pipes.erase(c)
	cell_light.erase(c)
	_changed_cells.append(c)
	_pairs_dirty = true
	_poke(c, c)
	if drop:
		_drop(&"pipe" if was_pipe else &"cable", cable_box(c).get_center())
	_changed()
	return true


func remove_device(c: Vector3i, drop := true) -> bool:
	if not devices.has(c):
		return false
	if PuzzleSites.device_sealed(self, c):
		PuzzleSites.refuse()   # sealed until its puzzle is solved
		return false
	var d: Dictionary = devices[c]
	var box := device_box(c)
	_poke_cells(c)
	for k in cells_of(c, d.item, int(d.facing)):
		_occupied.erase(k)
	WiringTraps.on_remove(self, c, d)
	Kinetics.on_remove(self, c, d)
	WiringKeys.on_remove(self, c, d)
	WiringLaser.on_remove(self, c, d)
	WiringDungeon.on_remove(self, c, d)
	if str(DEVICES[d.item].kind) == "gatetile":
		_gatetiles_dirty = true   # what it held may fall (the next tick)
	if lamp_light_of.has(c):
		_lamps_dirty = true   # its light goes to the next nearest
	devices.erase(c)
	_unindex_device(c)
	_drop_part(c)
	if is_instance_valid(d.node):
		(d.node as Node).queue_free()
	if drop:
		_drop(d.item, box.get_center())
	if not sites.is_empty():
		PuzzleSites.reseal(self)
	if WiringRails.is_rail(d.item):
		WiringRails.reshape_round(self, c)
	_logic_dirty = true
	_pairs_dirty = true
	_changed()
	return true


## A device's cells changed (placed, taken): the observers watching them pulse.
func _poke_cells(c: Vector3i) -> void:
	var d: Dictionary = devices[c]
	var box_lo := c
	var box_hi := c
	for k in cells_of(c, d.item, int(d.facing)):
		box_lo = Vector3i(mini(box_lo.x, k.x), mini(box_lo.y, k.y), mini(box_lo.z, k.z))
		box_hi = Vector3i(maxi(box_hi.x, k.x), maxi(box_hi.y, k.y), maxi(box_hi.z, k.z))
	_poke(box_lo, box_hi)


func _drop(item: StringName, at: Vector3) -> void:
	var surv := survival
	if host != null and "survival" in host:
		surv = bool(host.survival)
	if not surv or drops == null:
		return
	drops.spawn(ItemStack.make(item, 1), at, Vector3(randf_range(-0.8, 0.8), 2.5, randf_range(-0.8, 0.8)))


## Does a device stand in `box` (terrain frame)? A block is not put there.
func overlaps(box: AABB) -> bool:
	for c in devices:
		if device_box(c).grow(-0.01).intersects(box):
			return true
	# An out piston's head fills the stud in front.
	for c in devices:
		var d: Dictionary = devices[c]
		if bool(d.on) and str(DEVICES[d.item].kind) == "piston":
			for k in head_cells(c, int(d.facing), 1):
				if _cell_box(k).grow(-0.01).intersects(box):
					return true
	# A piston's move under way: its old place and its new one are kept.
	for m in _moves:
		var mb: AABB = m.box
		if mb.merge(AABB(mb.position + _metres(m.step), mb.size)).grow(-0.01).intersects(box):
			return true
	return false


## The nearest device along a ray (terrain frame) within `reach`:
## {cell, dist, point} or {}. A low device (a pressure tile) is aimed at as
## if a little taller, so it can be hit at all.
func ray_device(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
	var best := {}
	for c in devices:
		var box := device_box(c)
		if box.size.y < _plate * 2.0:
			box = box.grow(0.02)
		elif WiringTraps.is_terrain(devices[c].item):
			box = box.grow(0.015)   # a release brick IS the ground: aimed before it
		var hit = box.intersects_ray(from, dir)
		if hit == null:
			continue
		var d := from.distance_to(hit)
		if d <= reach and (best.is_empty() or d < best.dist):
			best = {"cell": c, "dist": d, "point": hit}
	return best


# ---------------------------------------------------------------------------
# Minecarts (section 45)

## Carts saved, laid once the rails are back (restore's devices come first).
var _carts_saved: Array = []


## A cart on rail `c`, going `dir` (ZERO: along its shape). Null if no rail
## is there or a cart stands on it.
func place_cart(c: Vector3i, dir := Vector3i.ZERO, kind := "cart") -> WiringCart:
	if not WiringRails.rail_at(self, c):
		return null
	for k in carts:
		if is_instance_valid(k) and k.cell == c:
			return null
	var d := dir if dir != Vector3i.ZERO else WiringRails.shape(self, c)[0]
	var cart := WiringCart.make(self, c, d, kind)
	# Set on a stop rail that is not powered: held there, as one that rolled
	# up to it (a dungeon's cart waits at its stop, Docs/MineWiring.md 46.11).
	if WiringRails.kind_at(self, c) == &"stop_rail" and not WiringRails.powered(self, c):
		cart.held = true
	carts.append(cart)
	_changed()
	return cart


## A cart taken (LMB) or its rail gone: an item where it was (survival).
func remove_cart(cart, drop := true) -> void:
	if not is_instance_valid(cart):
		return
	carts.erase(cart)
	# A chest cart's things fall out (M4), wherever it went.
	if drops != null:
		for s in cart.slots:
			if s != null:
				drops.spawn(s, cart.position + Vector3(0, 0.4, 0), Vector3(randf_range(-1, 1), 2.0, randf_range(-1, 1)))
	if host != null and host.has_method("close_wire_slots"):
		host.close_wire_slots(WiringTraps.slot_key(Vector3i(cart.get_instance_id() % 100000, -99999, 0)))
	if drop:
		_drop(&"chest_minecart" if cart.kind == "chest" else &"minecart", cart.position + Vector3(0, 0.3, 0))
	cart.queue_free()
	_changed()


## The nearest cart along a ray (terrain frame): {"cart", "dist", "point"}.
func ray_cart(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
	var best := {}
	for k in carts:
		if not is_instance_valid(k):
			continue
		var box := AABB(k.position - Vector3(_stud * 0.5, 0.0, _stud * 0.5), Vector3(_stud, _plate * 2.8, _stud))
		var hit = box.intersects_ray(from, dir)
		if hit == null:
			continue
		var d := from.distance_to(hit)
		if d <= reach and (best.is_empty() or d < float(best.dist)):
			best = {"cart": k, "dist": d, "point": hit}
	return best


## Carts move (each frame): pushed by `feet` walking at `vel` (terrain frame)
## into one it is not riding; a cart whose rail is gone is taken off.
func step_carts(dt: float, feet := Vector3.INF, vel := Vector3.ZERO) -> void:
	for k in carts.duplicate():
		if not is_instance_valid(k):
			carts.erase(k)
			continue
		if not WiringRails.rail_at(self, k.cell):
			# A trap room's cart its trap took comes back with the room
			# (Docs/MineWiring.md 46.11): no item for it.
			remove_cart(k, not WiringDungeon.cart_gone(self, k))
			continue
		var push := Vector3.ZERO
		if feet != Vector3.INF and not k.rider and Vector2(feet.x - k.position.x, feet.z - k.position.z).length() < WiringCart.PUSH_REACH \
				and absf(feet.y - k.position.y) < 1.0:
			push = Vector3(vel.x, 0, vel.z)
		k.step(dt, push)
	_bump_carts()


## Carts that meet on a line bump (M4): one into a standing one gives it its
## speed and stops; head on, both turn round, each with the other's speed;
## one catching one going its way gives it the faster speed.
func _bump_carts() -> void:
	for i in carts.size():
		for j in range(i + 1, carts.size()):
			var a = carts[i]
			var b = carts[j]
			if not is_instance_valid(a) or not is_instance_valid(b):
				continue
			if a.position.distance_to(b.position) > _stud * 0.95:
				continue
			var ad := Vector3(WiringRails.flat(a.dir))
			var bd := Vector3(WiringRails.flat(b.dir))
			var to_b: Vector3 = (b.position - a.position)
			var a_closing: bool = a.speed > 0.0 and ad.dot(to_b) > 0.0
			var b_closing: bool = b.speed > 0.0 and bd.dot(-to_b) > 0.0
			if not a_closing and not b_closing:
				continue
			if a_closing and b_closing:
				var sa: float = a.speed
				a.speed = b.speed
				b.speed = sa
				a._reverse()
				b._reverse()
			else:
				var mover = a if a_closing else b
				var other = b if a_closing else a
				var md := Vector3(WiringRails.flat(mover.dir))
				if Vector3(WiringRails.flat(other.dir)).dot(md) < 0.0:
					other._reverse()
				var hit: float = mover.speed
				mover.speed = minf(other.speed, hit)
				other.speed = maxf(other.speed, hit)
			a.bumps += 1
			b.bumps += 1

## A bullet reached `p` (terrain frame): a device or cable there breaks. A
## shot cuts a wire (Docs/MineWiring.md 3.1). True if something broke.
func shot(p: Vector3) -> bool:
	for c in devices:
		if device_box(c).grow(0.06).has_point(p):
			if WiringCharge.is_charge(devices[c].item):
				WiringCharge.arm(self, c)   # shot: it goes off (section 41.4)
				return true
			remove_device(c)   # a sealed one takes the shot and stays
			return true
	# A cable has no collider: the bullet hits the ground under it, at the
	# cable's bottom face.
	for k in [cell_of(p), cell_of(p + Vector3(0, _plate * 0.4, 0))]:
		if cables.has(k) and cable_box(k).grow(0.04).has_point(p):
			remove_cable(k, true, true)
			return true
	return false


## A blast at `c` (terrain frame): everything within `radius` goes.
func blast(c: Vector3, radius: float) -> int:
	hear(c, 40.0, "a blast")   # sound sensors (section 42.2)
	var n := 0
	for k in devices.keys():
		if not devices.has(k) or device_box(k).get_center().distance_to(c) > radius + 0.2:
			continue
		if WiringCharge.is_charge(devices[k].item):
			WiringCharge.arm(self, k)   # a chain: it goes off a tick later (41.4)
			n += 1
		elif remove_device(k):
			n += 1
	var r2 := (radius + 0.2) * (radius + 0.2)
	for k in cables.keys():
		if cable_box(k).get_center().distance_squared_to(c) <= r2:
			remove_cable(k, true, true)
			n += 1
	return n


## The ground changed (inside `lo`..`hi`, plate cells, when given): a cable
## or device whose cell filled, or with nothing under it, breaks. A trip
## string whose line filled loses its pair (found again next tick).
func check(lo := Vector3i(-WHOLE, -WHOLE, -WHOLE), hi := Vector3i(WHOLE, WHOLE, WHOLE)) -> int:
	if not sites.is_empty():
		PuzzleSites.ground_changed(self, lo, hi)   # a puzzle that reads the ground (MinePuzzles.md 16)
	var lo2 := lo - Vector3i(1, DEVICE_PLATES + 1, 1)
	var hi2 := hi + Vector3i(1, 1, 1)
	var gone := 0
	var riding := _riding() if not _moves.is_empty() else {}
	for c in _cells_in(_cables_in, cables, lo2, hi2):
		if riding.has(c) or not cables.has(c):
			continue
		if (_solid(c) or not _solid(c + Vector3i.DOWN)):
			remove_cable(c, true, true)
			gone += 1
	for c in _cells_in(_devices_in, devices, lo2, hi2):
		if riding.has(c) or not devices.has(c):
			continue
		var d: Dictionary = devices[c]
		var bad := not _supported(c, d.item, int(d.facing))
		for k in cells_of(c, d.item, int(d.facing)):
			bad = bad or _solid(k)
		if WiringTraps.is_terrain(d.item):
			bad = WiringTraps.broken(self, c, d)   # its cells are ground
		if bad and WiringCharge.is_charge(d.item):
			# Its ground blown or dug away: it is set off, not broken -- a
			# blast's bricks often land before the next charge's fuse burns
			# down (section 41.4).
			WiringCharge.arm(self, c)
			continue
		if bad:
			remove_device(c)
			gone += 1
	gone += drop_unheld_gatetiles(riding)
	if light_fn.is_valid():
		_relight(lo, hi)
		if lo.x != -WHOLE:
			_light_again.append([LIGHT_AGAIN, lo, hi])
	_pairs_dirty = true
	# The ground changed in the box: observers watching it pulse (not for a
	# whole check, which is not a change).
	if lo.x != -WHOLE:
		_poke(lo, hi)
		# Wire bricks found or gone in the box (stage 7).
		WiringLinks.scan(self, lo, hi)
	return gone


## Gate tiles that nothing holds up any more break (dropping their item in
## survival; Docs/MineWiring.md 24). Held: standing on ground, or joined --
## on, under or beside -- to a gate tile that is held, through any chain of
## them. A flood from the grounded ones over the whole set: a bridge hanging
## off one that stands falls when that one's ground goes, or when the tile
## joining it is taken. Asked by `check` and the tick after a gate tile goes.
## Tiles riding a piston's move (`riding`) count as held. Returns how many.
func drop_unheld_gatetiles(riding := {}) -> int:
	_gatetiles_dirty = false
	var tiles: Array[Vector3i] = []
	tiles.assign(_gatetiles.keys())
	if tiles.is_empty():
		return 0
	var held := {}
	var todo: Array[Vector3i] = []
	for c in tiles:
		if riding.has(c) or _solid(c + Vector3i.DOWN):
			held[c] = true
			todo.append(c)
	var i := 0
	while i < todo.size():
		for n in _gatetile_links(todo[i]):
			if not held.has(n):
				held[n] = true
				todo.append(n)
		i += 1
	var gone := 0
	for c in tiles:
		if not held.has(c) and devices.has(c):
			remove_device(c)
			gone += 1
	return gone


## The gate tiles touching gate tile `c`: the one under it, the one on it,
## and any whose cells are beside its cells.
func _gatetile_links(c: Vector3i) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var h := plates_of(devices[c].item)
	var at: Array[Vector3i] = [c + Vector3i.DOWN, c + Vector3i(0, h, 0)]
	for s in SIDES:
		for dy in h:
			at.append(c + s + Vector3i(0, dy, 0))
	for k in at:
		var b = _occupied.get(k, null)
		if b != null and b != c and devices.has(b) and str(DEVICES[devices[b].item].kind) == "gatetile" 				and not out.has(b):
			out.append(b)
	return out


static func _inside(c: Vector3i, lo: Vector3i, hi: Vector3i) -> bool:
	return c.x >= lo.x and c.y >= lo.y and c.z >= lo.z and c.x <= hi.x and c.y <= hi.y and c.z <= hi.z


func clear() -> void:
	for m in _moves:
		if is_instance_valid(m.node):
			(m.node as Node).queue_free()
	_moves.clear()
	for c in devices:
		if is_instance_valid(devices[c].node):
			(devices[c].node as Node).queue_free()
		WiringLaser.on_remove(self, c, devices[c])   # its beam's boxes
	devices.clear()
	_devices_in.clear()
	_observers.clear()
	_gatetiles.clear()
	awake.clear()
	asleep.clear()
	asleep_nets.clear()
	sleep_units = []
	sleep_stone = -1
	sleep_touched.clear()
	WiringSmoke.clear(self)
	for k in carts:
		if is_instance_valid(k):
			k.queue_free()
	carts.clear()
	_occupied.clear()
	sites.clear()
	rooms.clear()
	room_parts.clear()
	dungeons.clear()
	sealed_devices.clear()
	puzzle_chan = {}
	PuzzleSites.boxes = []
	cables.clear()
	_cables_in.clear()
	pipes.clear()
	leaks.clear()
	pipe_feed.clear()
	fluid_seen.clear()
	pipe_group.clear()
	pipe_load.clear()
	cell_light.clear()
	if not lamp_light_of.is_empty():
		_lamps_dirty = true
	_light_todo.clear()
	_light_later.clear()
	_light_queued.clear()
	wires.clear()
	net_of.clear()
	nets.clear()
	pairs.clear()
	_changed_cells.clear()
	trap_edits.clear()
	_draw_dirty = true
	_logic_dirty = true


func _changed() -> void:
	if host != null and host.has_method("world_items_changed"):
		host.world_items_changed()


# ---------------------------------------------------------------------------
# Nets

## The cables `c` joins: four sides, up to a brick up or down.
func links(c: Vector3i) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var pipe := pipes.has(c)
	if not wires.is_empty():
		WiringLinks.links(self, c, out)   # one medium (pipe bricks, section 35)
		if wires.has(c):
			return out
	for s in SIDES:
		for dy in range(-STEP, STEP + 1):
			var n := c + s + Vector3i(0, dy, 0)
			if cables.has(n) and pipes.has(n) == pipe:   # a pipe never joins a wire
				out.append(n)
	return out


## Only the nets the changed cells touched are flooded again.
func _rebuild(changed: Array[Vector3i]) -> void:
	var seeds := {}
	for c in changed:
		seeds[c] = true
		for n in links(c):
			seeds[n] = true
	var redo := {}
	for s in seeds:
		if net_of.has(s):
			var id: int = net_of[s]
			if nets.has(id):
				for c in nets[id].cells:
					redo[c] = true
				nets.erase(id)
		if cables.has(s) or wires.has(s):
			redo[s] = true
	for c in redo:
		net_of.erase(c)
	last_flooded = 0
	for c in redo:
		if not (cables.has(c) or wires.has(c)) or net_of.has(c):
			continue
		var id := _next_net
		_next_net += 1
		var cells: Array[Vector3i] = [c]
		net_of[c] = id
		var i := 0
		while i < cells.size():
			for n in links(cells[i]):
				if not net_of.has(n):
					net_of[n] = id
					cells.append(n)
			i += 1
		nets[id] = {"cells": cells, "level": 0, "pipe": pipes.has(c)}
		last_flooded += cells.size()


## The nets at one side of a device: cables there, a step up or down. Wire
## nets, or with `pipe` pipe nets (section 32): a part sees one medium only.
func side_nets(c: Vector3i, s: Vector3i, pipe := false) -> Array:
	var out := []
	for dy in range(-STEP, STEP + 1):
		var n := c + s + Vector3i(0, dy, 0)
		if net_of.has(n) and pipes.has(n) == pipe and not out.has(net_of[n]):
			out.append(net_of[n])
	if not wires.is_empty():
		var dk := str(DEVICES[devices[c].item].kind) if devices.has(c) else ""
		WiringLinks.side_nets(self, c, s, plates_of(devices[c].item) if devices.has(c) else COURSE, out,
				dk != "gate" and dk != "observer", pipe)
	return out


## Every net at the sides of a device (wire nets, or with `pipe` pipe nets).
func device_nets(c: Vector3i, pipe := false) -> Array:
	var out := []
	for s in SIDES:
		for id in side_nets(c, s, pipe):
			if not out.has(id):
				out.append(id)
	return out


## The devices at one side of a device (their heights overlap).
func side_devices(c: Vector3i, s: Vector3i) -> Array:
	var out := []
	var h := plates_of(devices[c].item) if devices.has(c) else DEVICE_PLATES
	for dy in range(-(DEVICE_PLATES - 1), h):
		var n := c + s + Vector3i(0, dy, 0)
		if devices.has(n) and n.y + plates_of(devices[n].item) > c.y:
			out.append(n)
	return out


## What device `n` gives toward direction `dir` (from it): a facing device
## only out of its front, the rest every way. A trip hook drives every way.
func output_toward(n: Vector3i, dir: Vector3i) -> int:
	var d: Dictionary = devices[n]
	var def: Dictionary = DEVICES[d.item]
	if str(def.kind) == "gate":
		if d.item == &"counter" and dir == WiringLogic.left_of(self, d):
			return WiringLogic.side_out(self, n, dir)   # its count (section 41)
		return int(d.out) if SIDES[int(d.facing)] == dir else 0
	if str(def.kind) == "observer":
		return int(d.out) if -SIDES[int(d.facing)] == dir else 0
	return int(d.out) if bool(def.get("omni", false)) else 0


## The level reaching device `c` at its side `s`, and whether anything is
## there at all (a cable or a device).
func side_input(c: Vector3i, s: Vector3i) -> Array:
	var lvl := 0
	var present := false
	for id in side_nets(c, s):
		present = true
		lvl = maxi(lvl, int(nets[id].level))
	for n in side_devices(c, s):
		present = true
		lvl = maxi(lvl, output_toward(n, -s))
	return [lvl, present]


## The sides a device drives: a gate its front, the omni ones all four.
func _drive_sides(c: Vector3i) -> Array[Vector3i]:
	var d: Dictionary = devices[c]
	if str(DEVICES[d.item].kind) == "gate":
		if d.item == &"counter":
			return [SIDES[int(d.facing)], WiringLogic.left_of(self, d)]
		return [SIDES[int(d.facing)]]
	if str(DEVICES[d.item].kind) == "observer":
		return [-SIDES[int(d.facing)]]
	if bool(DEVICES[d.item].get("omni", false)):
		return SIDES
	return []


func _evaluate() -> void:
	# 1. Sensors and timers.
	var bodies: Array = bodies_fn.call() if bodies_fn.is_valid() else []
	for c in awake:
		var d: Dictionary = devices[c]
		match str(DEVICES[d.item].kind):
			"switch":
				d.out = LEVEL_MAX if bool(d.on) else 0
			"button":
				d.out = LEVEL_MAX if int(d.timer) > 0 else 0
				d.timer = maxi(int(d.timer) - 1, 0)
			"pressure":
				var who := int(d.get("who", 0))
				if _pressed(c, WiringSense.bodies_for(self, who, bodies), who == 0):
					d.timer = SENSOR_HOLD
				d.out = LEVEL_MAX if int(d.timer) > 0 else 0
				d.timer = maxi(int(d.timer) - 1, 0)
			"trip":
				if pairs.has(c) and _crossed(c, pairs[c], bodies):
					d.timer = SENSOR_HOLD
				d.out = LEVEL_MAX if int(d.timer) > 0 else 0
				d.timer = maxi(int(d.timer) - 1, 0)
			"observer":
				d.out = LEVEL_MAX if int(d.timer) > 0 else 0
				d.timer = maxi(int(d.timer) - 1, 0)
			"dial":
				d.out = int(d.setting)
			"pplate":
				# A puzzle plate on its own: a lit pressure plate. A site's
				# plates are its puzzle's (PuzzlePlates).
				if not d.has("site"):
					var p := _pressed(c, bodies)
					d.out = LEVEL_MAX if p else 0
					if p != bool(d.get("lit", false)):
						d.lit = p
						_show_device(c)
	# A string crossed powers both its hooks.
	for c in pairs:
		if devices.has(c) and devices.has(pairs[c]):
			var o := maxi(int(devices[c].out), int(devices[pairs[c]].out))
			devices[c].out = o
	# 1b. Pipes: intakes, valves, the pipe nets' pressure, pressure sensors
	# (section 32).
	WiringPipes.evaluate(self)
	# 1c. Kinetics: the networks' speeds when anything changed, the
	# speedometers' levels, what stands on a turning part carried
	# (Docs/MineKinetics.md).
	Kinetics.evaluate(self)
	# 2. Net levels from every driver's output (gates' from the last tick).
	# Pipe nets keep the pressure just worked out.
	var old := {}
	for id in nets:
		if bool(nets[id].get("pipe", false)) or asleep_nets.has(id):
			continue
		old[id] = int(nets[id].level)
		nets[id].level = 0
	for c in awake:
		var out := int(devices[c].out)
		if out <= 0 and devices[c].item != &"counter":
			continue
		for s in _drive_sides(c):
			var o := WiringLogic.side_out(self, c, s)
			if o <= 0:
				continue
			for id in side_nets(c, s):
				nets[id].level = maxi(int(nets[id].level), o)
	for id in old:
		if int(nets[id].level) != int(old[id]):
			_draw_dirty = true
	# 3. Lamps.
	for c in awake:
		var d: Dictionary = devices[c]
		if not bool(DEVICES[d.item].get("reads", false)):
			continue
		var lvl := 0
		for s in SIDES:
			lvl = maxi(lvl, int(side_input(c, s)[0]))
		var lit := lvl > 0
		if lit != bool(d.lit):
			d.lit = lit
			_show_device(c)
		if PuzzleNote.is_note(d.item):
			PuzzleNote.step(self, c, d)   # a note on the rise, a buzz while held (MinePuzzles.md 19)
	# 3a. Pistons: power rising pushes, falling retracts (a sticky one pulls
	# its brick back). A stalled push tries again next tick; past
	# PUSHES_PER_TICK the rest wait a tick. Gone through a copy of the keys:
	# a move's edit can break devices (`check`).
	for c in awake.keys():
		if not devices.has(c) or str(DEVICES[devices[c].item].kind) != "piston":
			continue
		var d: Dictionary = devices[c]
		var want := piston_power(c) > 0
		d.prev = 1 if want else 0
		if want == bool(d.on) or _pushes >= PUSHES_PER_TICK:
			continue
		if want:
			if not _piston_push(c):
				continue
		else:
			_piston_pull(c)
		if devices.has(c):
			d.on = want
			if not want:
				d["load"] = 0
			_show_device(c)
	# 3a'. Turntables: a quarter turn of what stands on them (section 37);
	# winches: a course up or down of what hangs on them (section 38).
	WiringTurns.evaluate(self)
	WiringWinch.evaluate(self)
	# Bearings and rope pulleys: the turns their shafts made (MineKinetics.md 9).
	KineticMachines.movers(self)
	# 3b. Doors and trapdoors: power turning on opens them, turning off shuts
	# them; RMB in between opens or shuts by hand (Minecraft's iron door is
	# power only, its wooden one hand only: here both).
	for c in awake:
		var d: Dictionary = devices[c]
		var k := str(DEVICES[d.item].kind)
		if k != "door" and k != "trapdoor":
			continue
		var p := power_in(c) > 0
		if p != (int(d.prev) > 0):
			d.prev = 1 if p else 0
			if bool(d.on) != p:
				d.on = p
				_show_device(c)
	# 3c. Gate tiles open as groups (touching side by side or stacked): a
	# group is open while any of it is powered. Number displays show the
	# level beside them.
	var seen := {}
	for c in awake:
		var d: Dictionary = devices[c]
		var k := str(DEVICES[d.item].kind)
		if k == "display":
			var lvl := power_in(c)
			if lvl != int(d.out):
				d.out = lvl
				_show_device(c)
			continue
		if k != "gatetile" or seen.has(c):
			continue
		var group: Array[Vector3i] = [c]
		seen[c] = true
		var i := 0
		var open := false
		while i < group.size():
			var g: Vector3i = group[i]
			open = open or power_in(g) > 0
			for s in [SIDES[0], SIDES[1], SIDES[2], SIDES[3], Vector3i(0, 3, 0), Vector3i(0, -3, 0)]:
				var n: Vector3i = g + s
				# A bound tile and a player's never open each other.
				if devices.has(n) and not seen.has(n) and str(DEVICES[devices[n].item].kind) == "gatetile" \
						and int(devices[n].get("bound", -1)) == int(d.get("bound", -1)):
					seen[n] = true
					group.append(n)
			i += 1
		for g in group:
			if bool(devices[g].on) != open:
				devices[g].on = open
				_show_device(g)
	# Smoke first: the sensors and turrets after it look through it (42.6).
	WiringSmoke.evaluate(self)
	# 3d. The traps kit: dispensers fire, release bricks let go, alarms call.
	WiringTraps.evaluate(self)
	WiringKeys.evaluate(self)   # keyholes and item detectors (section 41.2)
	WiringFloor.evaluate(self, bodies)   # spikes, crumble and spring tiles (41.3)
	WiringCharge.evaluate(self)   # charge bricks (41.4)
	WiringBlade.evaluate(self)   # swinging blades (42.1)
	WiringSense.evaluate(self, bodies)   # weight plates, sound sensors (42.2)
	WiringTurret.evaluate(self, bodies)   # turrets (42.3)
	WiringLaser.evaluate(self, bodies)   # lasers, mirrors, receivers (42.4)
	WiringFloat.evaluate(self)   # float bricks (42.5)
	WiringBoulder.evaluate(self)   # boulders let go (42.7)
	WiringPortal.evaluate(self)   # portals and pads (44)
	WiringRails.evaluate(self)   # wired rails, detectors (45.3)
	# 3e. Puzzle sites: checked where something changed; a solved site's
	# solve brick and channel on (Docs/MinePuzzles.md 2.2).
	PuzzleSites.evaluate(self)
	# 3e'. Generated trap rooms left alone re-arm (Docs/MineWiring.md 46.2).
	WiringDungeon.tend(self)
	# 3f. Wireless links: each channel's level, out of its receivers.
	WiringLinks.evaluate(self)
	# 4. Gates: the next output from what they read now, applied together.
	var nexts := {}
	for c in awake:
		var d: Dictionary = devices[c]
		if str(DEVICES[d.item].kind) == "gate":
			nexts[c] = _gate_next(c, d)
	var changed := false
	for c in nexts:
		if int(nexts[c]) != int(devices[c].out):
			devices[c].out = nexts[c]
			_show_device(c)
			changed = true
	for c in awake:
		var k := str(DEVICES[devices[c].item].kind)
		if k == "button" or k == "pressure" or k == "trip" or k == "observer":
			_show_device(c)
	if changed:
		_logic_dirty = true


func _gate_next(c: Vector3i, d: Dictionary) -> int:
	var f := int(d.facing)
	var back := -SIDES[f]
	var right := SIDES[right_of(f)]
	var left := -right
	var b: Array = side_input(c, back)
	var l: Array = side_input(c, left)
	var r: Array = side_input(c, right)
	var on := []
	var present := 0
	for x in [b, l, r]:
		if bool(x[1]):
			present += 1
			on.append(int(x[0]) > 0)
	var n_on := on.count(true)
	match str(DEVICES[d.item].op):
		"and":
			return LEVEL_MAX if present > 0 and n_on == present else 0
		"or":
			return LEVEL_MAX if n_on > 0 else 0
		"xor":
			return LEVEL_MAX if n_on % 2 == 1 else 0
		"not":
			return 0 if int(b[0]) > 0 else LEVEL_MAX
		"latch":
			if int(r[0]) > 0:
				d.on = false
			elif int(l[0]) > 0:
				d.on = true
			return LEVEL_MAX if bool(d.on) else 0
		"delay":
			var q: Array = d.queue
			q.append(int(b[0]) > 0)
			var out := int(d.out)
			while q.size() > int(d.setting):
				out = LEVEL_MAX if bool(q.pop_front()) else 0
			return out
		"pulse":
			var now := int(b[0]) > 0
			if now and int(d.prev) == 0:
				d.timer = int(d.setting)
			d.prev = 1 if now else 0
			var out := LEVEL_MAX if int(d.timer) > 0 else 0
			d.timer = maxi(int(d.timer) - 1, 0)
			return out
		"sequence":
			# Its back turning on starts the program (not while it runs).
			var prog: Array = program_of(c)
			var now := int(b[0]) > 0
			if now and int(d.prev) == 0 and int(d.timer) == 0:
				d.step = 0
				d.timer = int(prog[0])
			d.prev = 1 if now else 0
			var out := 0
			if int(d.timer) > 0:
				out = LEVEL_MAX if int(d.step) % 2 == 0 else 0
				d.timer = int(d.timer) - 1
				if int(d.timer) == 0:
					d.step = int(d.step) + 1
					if int(d.step) < prog.size():
						d.timer = int(prog[d.step])
			return out
		"counter":
			return WiringTraps.counter_next(d, int(b[0]) > 0, int(r[0]) > 0)
		"compare":
			return WiringTraps.compare_next(d, b, l, r)
		"toggle":
			return WiringLogic.toggle_next(d, int(b[0]) > 0)
		"dice":
			return WiringLogic.dice_next(d, int(b[0]) > 0)
		"timer":
			return WiringLogic.timer_next(self, c, d, int(b[0]) > 0, int(r[0]) > 0)
	return 0


## A sequencer's program: ticks on, off, on, ... -- its own (set_program),
## else the preset its setting names.
func program_of(c: Vector3i) -> Array:
	if not devices.has(c):
		return []
	var d: Dictionary = devices[c]
	if d.has("program") and not (d.program as Array).is_empty():
		return d.program
	return PROGRAMS[clampi(int(d.setting), 0, PROGRAMS.size() - 1)]


## A sequencer gets a program of its own (the panel): 1..PROGRAM_STEPS steps
## of 1..STEP_MAX ticks; a run under way stops. Saved with it. True if `c`
## is a sequencer.
func set_program(c: Vector3i, steps: Array) -> bool:
	if not devices.has(c) or str(DEVICES[devices[c].item].get("op", "")) != "sequence":
		return false
	var prog: Array = []
	for v in steps.slice(0, PROGRAM_STEPS):
		prog.append(clampi(int(v), 1, STEP_MAX))
	if prog.is_empty():
		prog = [1]
	var d: Dictionary = devices[c]
	d.program = prog
	d.timer = 0
	d.step = 0
	_show_device(c)
	_logic_dirty = true
	_changed()
	return true


## A sequencer takes a preset again (the panel's preset buttons).
func set_preset(c: Vector3i, i: int) -> bool:
	if not devices.has(c) or str(DEVICES[devices[c].item].get("op", "")) != "sequence":
		return false
	var d: Dictionary = devices[c]
	d.setting = clampi(i, 0, PROGRAMS.size() - 1)
	d.erase("program")
	d.timer = 0
	d.step = 0
	_logic_dirty = true
	_changed()
	return true


## The highest level reaching any side of a device's footprint (a door's
## two studs, a trapdoor's four).
func power_in(c: Vector3i) -> int:
	var d: Dictionary = devices[c]
	if d.has("bound"):
		return PuzzleSites.bound_level(self, c)   # its puzzle's, no one else's
	var fp := footprint(c, d.item, int(d.facing))
	var lvl := 0
	for b in fp:
		for s in SIDES:
			if not fp.has(b + s):
				lvl = maxi(lvl, int(side_input(b, s)[0]))
	return lvl


func is_open(c: Vector3i) -> bool:
	return devices.has(c) and bool(devices[c].on) and str(DEVICES[devices[c].item].kind) in ["door", "trapdoor", "gatetile"]


## Is someone standing on a pressure tile?
func _pressed(c: Vector3i, bodies: Array, blocks := true) -> bool:
	if blocks and PuzzleBlocks.weighs_on(self, c):
		return true   # a pushable block's weight (Docs/MinePuzzles.md 13)
	var box := device_box(c)
	var top := box.end.y
	for p in bodies:
		var q: Vector3 = p
		if q.x >= box.position.x - 0.1 and q.x <= box.end.x + 0.1 and q.z >= box.position.z - 0.1 \
				and q.z <= box.end.z + 0.1 and q.y >= top - 0.25 and q.y <= top + 0.5:
			return true
	return false


## The string between two hooks: its ends (terrain frame).
func string_ends(a: Vector3i, b: Vector3i) -> Array:
	var h := _plate * 2.2
	var pa := Vector3((a.x + 0.5) * _stud, a.y * _plate + h, (a.z + 0.5) * _stud)
	var pb := Vector3((b.x + 0.5) * _stud, b.y * _plate + h, (b.z + 0.5) * _stud)
	return [pa, pb]


## Does someone stand across the string (its line within 0.22 m of their
## middle, at a height their body covers)?
func _crossed(a: Vector3i, b: Vector3i, bodies: Array) -> bool:
	var e := string_ends(a, b)
	var pa: Vector3 = e[0]
	var pb: Vector3 = e[1]
	for p in bodies:
		var q: Vector3 = p
		if pa.y < q.y - 0.05 or pa.y > q.y + 1.8:
			continue
		var ab := Vector2(pb.x - pa.x, pb.z - pa.z)
		var aq := Vector2(q.x - pa.x, q.z - pa.z)
		var t := clampf(aq.dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
		if (aq - ab * t).length() <= 0.22:
			return true
	return false


## Trip hooks pair: a hook facing a way, the first hook in front of it within
## TRIP_REACH studs, at its height, facing back at it, with nothing between
## (no ground at the string's plates, no cable, no device).
func _find_pairs() -> void:
	pairs.clear()
	for c in devices:
		if devices[c].item != &"trip_hook" or pairs.has(c):
			continue
		var f := int(devices[c].facing)
		var s := SIDES[f]
		for k in range(1, TRIP_REACH + 1):
			var n: Vector3i = c + s * k
			if devices.has(n):
				if devices[n].item == &"trip_hook" and SIDES[int(devices[n].facing)] == -s and not pairs.has(n):
					pairs[c] = n
					pairs[n] = c
				break
			if _solid(n + Vector3i(0, 2, 0)) or _solid(n + Vector3i(0, 1, 0)) or _device_at(n + Vector3i(0, 2, 0)) != null:
				break


## The level at a cable (0 if none), a lamp's state (probes, the readout).
func level_at(c: Vector3i) -> int:
	return int(nets[net_of[c]].level) if net_of.has(c) and nets.has(net_of[c]) else 0


func is_lit(c: Vector3i) -> bool:
	return devices.has(c) and bool(devices[c].lit)


func output_of(c: Vector3i) -> int:
	return int(devices[c].out) if devices.has(c) else 0


# ---------------------------------------------------------------------------
# Pistons (Docs/MineWiring.md 6, 17, 18)
#
# The unit that moves is a PLACED brick (BrickTerrain.mark_placed): one course
# of plate cells over a rectangle of studs. The group is the brick the head
# meets, every placed brick clutched on a group brick's top studs (clutch is
# slime, 6.3), and -- pushing -- every placed brick in the way. Generated
# ground (bonded into the hillside), bedrock, a device or a cable in a cell
# the group moves into, a chest there, or more than PISTON_LIMIT bricks stall
# the push.
#
# A move: the group's cells cleared (no collapse survey yet), a stand-in of
# its bricks drawn sliding from the old place to the new once the tiles have
# rebuilt without them (a hop -- up a plate, across, down -- for a sideways
# push of bricks resting on studs), then the bricks laid and marked at the
# new place, the edit's box the old and new places together, and the
# stand-in hidden once the tiles have them. Without a host (a probe) the move
# is written at once.

## The move one push makes, in plate cells: a stud the way it faces, or a
## course up.
static func piston_step(f: int) -> Vector3i:
	return Vector3i(0, COURSE, 0) if f == FACE_UP else SIDES[clampi(f, 0, 3)]


## The plate cells a piston's head meets: the stud in front (`reach` 1), or
## the one past its extended head (2), its height; above it, facing up.
static func head_cells(c: Vector3i, f: int, reach: int) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var base := c + piston_step(f) * reach
	for p in COURSE:
		out.append(base + Vector3i(0, p, 0))
	return out


## The power reaching a piston: any side but its front (its head's side). A
## hydraulic one's is the pipe pressure there (section 33).
func piston_power(c: Vector3i) -> int:
	var f := int(devices[c].facing)
	if bool(DEVICES[devices[c].item].get("hydraulic", false)):
		return WiringPipes.piston_pressure(self, c, f)
	var lvl := 0
	for s in SIDES:
		if f != FACE_UP and s == SIDES[f]:
			continue
		lvl = maxi(lvl, int(side_input(c, s)[0]))
	return lvl


## The most bricks a piston pushes: PISTON_LIMIT, a hydraulic one its
## pressure (a brick a level, section 33) less the load the other pistons on
## its budget hold (section 36).
func piston_limit(c: Vector3i) -> int:
	if bool(DEVICES[devices[c].item].get("hydraulic", false)):
		return maxi(piston_power(c) - WiringPipes.load_of_others(self, c), 0)
	return PISTON_LIMIT


func _metres(step: Vector3i) -> Vector3:
	return Vector3(step.x * _stud, step.y * _plate, step.z * _stud)


## The placed brick holding plate cell `k`: {key, rect, course, cols, mat},
## or {} (air, or generated ground). `cols`: the studs of its rectangle that
## are still its own.
func brick_at(k: Vector3i) -> Dictionary:
	var course := floori(float(k.y) / COURSE)
	var r: Vector4i = rect_fn.call(k.x, course, k.z)
	if r.z <= 0 or r.w <= 0:
		return _loose_at(k, course)
	var cols: Array[Vector2i] = []
	for bx in range(r.x, r.x + r.z):
		for bz in range(r.y, r.y + r.w):
			if (bx == k.x and bz == k.z) or rect_fn.call(bx, course, bz) == r:
				cols.append(Vector2i(bx, bz))
	return {"key": Vector3i(r.x, course, r.y), "rect": r, "course": course, "cols": cols,
			"mat": int(solid_fn.call(k.x, course * COURSE, k.z))}


## Sand, red sand or gravel filling a whole course of a stud (generated, not
## placed): a 1x1 unit a piston moves, laid loose again (not marked), so it
## still falls as sand does. {} for anything else.
func _loose_at(k: Vector3i, course: int) -> Dictionary:
	var m := int(solid_fn.call(k.x, k.y, k.z))
	if not is_loose(m):
		return {}
	for p in COURSE:
		if int(solid_fn.call(k.x, course * COURSE + p, k.z)) != m:
			return {}
	var cols: Array[Vector2i] = [Vector2i(k.x, k.z)]
	return {"key": Vector3i(k.x, course, k.z), "rect": Vector4i(k.x, k.z, 1, 1), "course": course,
			"cols": cols, "mat": m, "loose": true}


static var _loose_ids: Array = []


## Does terrain material `m` fall loose (terrain_bond.h BOND_LOOSE)?
static func is_loose(m: int) -> bool:
	if _loose_ids.is_empty():
		var names := Array(BrickTerrain.material_names())
		_loose_ids = [names.find("sand"), names.find("red sand"), names.find("gravel")]
	return m > 0 and _loose_ids.has(m)


static func brick_cells(b: Dictionary) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for col: Vector2i in b.cols:
		for p in COURSE:
			out.append(Vector3i(col.x, int(b.course) * COURSE + p, col.y))
	return out


## The plate boxes a brick is written as, moved by `off`: its whole
## rectangle, or stud by stud when part of it is no longer its own.
static func _boxes_of(b: Dictionary, off: Vector3i) -> Array:
	var r: Vector4i = b.rect
	var y0 := int(b.course) * COURSE
	if (b.cols as Array).size() == r.z * r.w:
		return [[Vector3i(r.x, y0, r.y) + off, Vector3i(r.x + r.z - 1, y0 + COURSE - 1, r.y + r.w - 1) + off]]
	var out: Array = []
	for col: Vector2i in b.cols:
		out.append([Vector3i(col.x, y0, col.y) + off, Vector3i(col.x, y0 + COURSE - 1, col.y) + off])
	return out


## Is plate cell `k` the old or new place of a move under way?
func _reserved(k: Vector3i) -> bool:
	for m in _moves:
		if (m.cells as Dictionary).has(k):
			return true
	return false


func _chests() -> MineChests:
	if host == null or not ("chests" in host):
		return null
	return host.chests


## A chest in `box` (metres, terrain frame), but those in `except` (keys)?
func _chest_in(box: AABB, except: Array = []) -> bool:
	var ch := _chests()
	if ch == null:
		return false
	for key in ch.chests:
		if not except.has(key) and ch.box_of(ch.chests[key].block).grow(-0.01).intersects(box):
			return true
	return false


## The chests (keys) standing on any of the cells in `src`.
func _chests_on(src: Dictionary) -> Array:
	var ch := _chests()
	var out: Array = []
	if ch == null:
		return out
	for key in ch.chests:
		var lo: Vector3i = ch.lo_cell(ch.chests[key].block)
		var on := false
		for x in MineChests.STUDS:
			for z in MineChests.STUDS:
				on = on or src.has(Vector3i(lo.x + x, lo.y - 1, lo.z + z))
		if on:
			out.append(key)
	return out


func _cell_box(k: Vector3i) -> AABB:
	return AABB(Vector3(k.x * _stud, k.y * _plate, k.z * _stud), Vector3(_stud, _plate, _stud))


## What a head meets: {"seeds": [bricks]} (none: air) or {"stall": why}.
func _head_meets(c: Vector3i, f: int, reach: int) -> Dictionary:
	var seeds: Array = []
	var keys := {}
	for k in head_cells(c, f, reach):
		if cables.has(k) or _device_at(k) != null:
			return {"stall": "a device in front"}
		if _reserved(k):
			return {"stall": "a move under way"}
		if _chest_in(_cell_box(k).grow(-0.01)):
			return {"stall": "a chest in front"}
		if not _solid(k):
			continue
		var b := brick_at(k)
		if b.is_empty():
			return {"stall": "ground in front"}
		if not keys.has(b.key):
			keys[b.key] = true
			seeds.append(b)
	return {"seeds": seeds}


## The group one move of `step` (plate cells) takes, from the bricks the head
## meets: {"bricks": [...]} or {"stall": why}. With `line` (a push), a placed
## brick in the way comes too; a pull takes only what is clutched on top.
func piston_group(seeds: Array, step: Vector3i, line: bool, pusher := Vector3i(WHOLE, WHOLE, WHOLE),
		limit := PISTON_LIMIT) -> Dictionary:
	var group := {}
	var order: Array = []
	var queue: Array = seeds.duplicate()
	while not queue.is_empty():
		var b: Dictionary = queue.pop_back()
		if group.has(b.key):
			continue
		group[b.key] = true
		order.append(b)
		if not PuzzleSites.boxes.is_empty():
			for k in brick_cells(b):
				if PuzzleSites.cell_sealed(k):
					return {"stall": "sealed by a puzzle"}
		if order.size() > limit:
			return {"stall": "more than %d bricks" % limit}
		for col: Vector2i in b.cols:
			# Clutched on its top studs: comes along.
			var up := Vector3i(col.x, (int(b.course) + 1) * COURSE, col.y)
			if _solid(up):
				var nb := brick_at(up)
				if not nb.is_empty() and not group.has(nb.key):
					queue.append(nb)
			if not line:
				continue
			for p in COURSE:
				var d := Vector3i(col.x, int(b.course) * COURSE + p, col.y) + step
				if _solid(d):
					var nb2 := brick_at(d)
					if not nb2.is_empty() and not group.has(nb2.key):
						queue.append(nb2)
	var src := {}
	for b in order:
		for k in brick_cells(b):
			src[k] = true
	# Riders: wires and devices standing on a group brick's top come along
	# (a device by any of its bottom cells; the pushing piston never).
	var r_cables: Array[Vector3i] = []
	var r_devices: Array[Vector3i] = []
	var riding := {}
	for b in order:
		for col: Vector2i in b.cols:
			var t := Vector3i(col.x, (int(b.course) + 1) * COURSE, col.y)
			if src.has(t):
				continue
			if cables.has(t) and not riding.has(t):
				r_cables.append(t)
				riding[t] = true
			var dc = _occupied.get(t, null)
			if dc != null and dc != pusher and (dc as Vector3i).y == t.y and not r_devices.has(dc):
				r_devices.append(dc)
				for k in cells_of(dc, devices[dc].item, int(devices[dc].facing)):
					riding[k] = true
	# A chest on the group rides a move up or down; sideways it would leave
	# its 2-stud grid, so it stalls the push.
	var r_chests := _chests_on(src)
	if not r_chests.is_empty() and step.y == 0:
		return {"stall": "a chest stands on it"}
	var ch := _chests()
	for key in r_chests:
		var lo: Vector3i = ch.lo_cell(ch.chests[key].block)
		for x in MineChests.STUDS:
			for z in MineChests.STUDS:
				for p in MineChests.PLATES:
					riding[lo + Vector3i(x, p, z)] = true
	for b in order:
		for k in brick_cells(b):
			var d: Vector3i = k + step
			if src.has(d) or riding.has(d):
				continue
			if _solid(d):
				return {"stall": "ground in the way at %s" % key_of(d)}
			if cables.has(d) or _device_at(d) != null or _in_head(d, pusher):
				return {"stall": "a device in the way at %s" % key_of(d)}
			if _reserved(d):
				return {"stall": "a move under way"}
		var dst := _bricks_box([b])
		if _chest_in(AABB(dst.position + _metres(step), dst.size).grow(-0.01), r_chests):
			return {"stall": "a chest in the way"}
	for k in riding:
		var d: Vector3i = k + step
		if src.has(d) or riding.has(d):
			continue
		if _solid(d):
			return {"stall": "ground in the way of what rides at %s" % key_of(d)}
		if cables.has(d) or _device_at(d) != null or _in_head(d, pusher):
			return {"stall": "a device in the way of what rides at %s" % key_of(d)}
		if _reserved(d):
			return {"stall": "a move under way"}
	for key in r_chests:
		var cb: AABB = ch.box_of(ch.chests[key].block)
		if _chest_in(AABB(cb.position + _metres(step), cb.size).grow(-0.01), r_chests):
			return {"stall": "a chest in the way of what rides"}
	return {"bricks": order, "cables": r_cables, "devices": r_devices, "chests": r_chests}


## Does a loose group the collapse found rest on a piston -- on its body's
## top, or on its head's top while out? Then the collapse leaves it standing.
## `g`: the survey's bricks, 6 ints each (x, bottom plate, z, sx, sz, mat).
func holds(g: PackedInt32Array) -> bool:
	if PuzzleTemple.holds(g):
		return true   # a temple's stone and what it holds up (MinePuzzles.md 21.17)
	var held := _held_cells()
	if held.is_empty():
		return false
	for i in range(0, g.size() - 5, 6):
		for dz in g[i + 4]:
			for dx in g[i + 3]:
				if held.has(Vector3i(g[i] + dx, g[i + 1], g[i + 2] + dz)):
					return true
	return false


## The bottom cells of every brick a piston holds up: the brick on its body's
## top (and on its head's top while out), and every brick clutched on those,
## repeated -- the push's own rule. The survey may hand back the bricks of
## one stack as groups of their own (a 1x2 on a 2x2 came back alone), so a
## group is held when it is anywhere in that chain, not only at its foot.
func _held_cells() -> Dictionary:
	var queue: Array = []
	for c in devices:
		var d: Dictionary = devices[c]
		if WiringTurns.is_turntable(d.item) or KineticMachines.is_bearing(d.item):
			_held_from(WiringTurns.top_cells(self, c), queue)   # section 37; a bearing (MineKinetics.md 9)
			continue
		if WiringFloat.is_float(d.item):
			_held_from([c + Vector3i(0, COURSE, 0)] as Array[Vector3i], queue)   # section 42.5
			continue
		if str(DEVICES[d.item].kind) != "piston":
			continue
		var tops: Array[Vector3i] = [c + Vector3i(0, COURSE, 0)]
		if bool(d.on):
			tops.append(c + piston_step(int(d.facing)) + Vector3i(0, COURSE, 0))
		_held_from(tops, queue)
	var seen := {}
	var out := {}
	WiringWinch.held_cells(self, out)   # what hangs on a winch (section 38)
	KineticMachines.held_cells(self, out)   # and on a rope pulley (MineKinetics.md 9)
	KineticSwing.held_cells(self, out)   # a hinge's deck, a windmill's sails (MineKinetics.md 12)
	while not queue.is_empty() and seen.size() < PISTON_LIMIT * 8:
		var b: Dictionary = queue.pop_back()
		if seen.has(b.key):
			continue
		seen[b.key] = true
		for col: Vector2i in b.cols:
			out[Vector3i(col.x, int(b.course) * COURSE, col.y)] = true
			var up := Vector3i(col.x, (int(b.course) + 1) * COURSE, col.y)
			if _solid(up):
				var nb := brick_at(up)
				if not nb.is_empty() and not seen.has(nb.key):
					queue.append(nb)
	return out


## The bricks whose bottoms stand in `tops` join `queue` (_held_cells).
func _held_from(tops: Array[Vector3i], queue: Array) -> void:
	for t in tops:
		if _solid(t):
			var b := brick_at(t)
			if not b.is_empty() and int(b.course) * COURSE == t.y:
				queue.append(b)


## Ask the host's collapse to look at a box (plate cells): what it holds up
## may have gone.
func _survey(lo: Vector3i, hi: Vector3i) -> void:
	if host != null and "collapse" in host and host.collapse != null:
		host.collapse.queue({"box_lo": lo, "box_hi": hi})


## The box (metres) round some bricks.
func _bricks_box(bricks: Array) -> AABB:
	var box := AABB()
	var first := true
	for b in bricks:
		for bx in _boxes_of(b, Vector3i.ZERO):
			var lo: Vector3i = bx[0]
			var hi: Vector3i = bx[1]
			var one := AABB(Vector3(lo.x * _stud, lo.y * _plate, lo.z * _stud),
					Vector3((hi.x - lo.x + 1) * _stud, (hi.y - lo.y + 1) * _plate, (hi.z - lo.z + 1) * _stud))
			box = one if first else box.merge(one)
			first = false
	return box


func _stalled(d: Dictionary, why: String) -> bool:
	d.stall = why
	last_stall = why
	return false


## Power rose: push what the head meets. False if it stalled (the head stays
## in, and it tries again next tick).
func _piston_push(c: Vector3i) -> bool:
	var d: Dictionary = devices[c]
	var f := int(d.facing)
	var meet := _head_meets(c, f, 1)
	if meet.has("stall"):
		return _stalled(d, meet.stall)
	var seeds: Array = meet.seeds
	if seeds.is_empty():
		d.stall = ""
		var hc := head_cells(c, f, 1)
		shove_pieces(hc[0], hc[hc.size() - 1], piston_step(f))
		d["load"] = 1        # a hydraulic one's rod holds 1 of its budget
		return true          # the head goes out into the air
	var g := piston_group(seeds, piston_step(f), true, c, piston_limit(c))
	if g.has("stall"):
		return _stalled(d, g.stall)
	_move(g, piston_step(f))
	d.stall = ""
	d["load"] = maxi((g.bricks as Array).size(), 1)   # what it holds (section 36)
	return true


## Power fell: the head comes in; a sticky one brings the brick at its face
## back with it (with what is clutched on it). What will not come stays --
## and what only the head held up is surveyed, so it falls.
func _piston_pull(c: Vector3i) -> void:
	var d: Dictionary = devices[c]
	var f0 := int(d.facing)
	var hc := head_cells(c, f0, 2 if f0 == FACE_UP else 1)
	_survey(hc[0] - Vector3i(1, 1, 1), hc[COURSE - 1] + Vector3i(1, COURSE + 1, 1))
	if not bool(DEVICES[d.item].get("sticky", false)):
		return
	var f := int(d.facing)
	var meet := _head_meets(c, f, 2)
	if meet.has("stall") or (meet.seeds as Array).is_empty():
		return
	var g := piston_group(meet.seeds, -piston_step(f), false, c)
	if g.has("stall"):
		last_stall = g.stall
		return
	_move(g, -piston_step(f))


func _move(g: Dictionary, step: Vector3i, turn := 0, pivot := Vector2i.ZERO) -> void:
	var bricks: Array = g.bricks
	_pushes += 1
	var cells := {}
	var lo := Vector3i(WHOLE, WHOLE, WHOLE)
	var hi := -lo
	var mp := {"step": step, "turn": turn, "pivot": pivot}
	for b in bricks:
		for k in brick_cells(b):
			for q in [k, _map(mp, k)]:
				cells[q] = true
				lo = Vector3i(mini(lo.x, q.x), mini(lo.y, q.y), mini(lo.z, q.z))
				hi = Vector3i(maxi(hi.x, q.x), maxi(hi.y, q.y), maxi(hi.z, q.z))
	var r_cables: Array = g.get("cables", [])
	var r_devices: Array = g.get("devices", [])
	var base := {}
	var base_rot := {}
	for c in r_cables:
		cells[c] = true
		cells[_map(mp, c)] = true
	for dc in r_devices:
		for k in cells_of(dc, devices[dc].item, int(devices[dc].facing)):
			cells[k] = true
			cells[_map(mp, k)] = true
		if is_instance_valid(devices[dc].node):
			base[dc] = (devices[dc].node as Node3D).position
			base_rot[dc] = (devices[dc].node as Node3D).rotation.y
	var r_chests: Array = g.get("chests", [])
	var chest_base := {}
	var ch := _chests()
	for key in r_chests:
		var clo: Vector3i = ch.lo_cell(ch.chests[key].block)
		for x in MineChests.STUDS:
			for z in MineChests.STUDS:
				for p in MineChests.PLATES:
					cells[clo + Vector3i(x, p, z)] = true
					cells[clo + Vector3i(x, p, z) + step] = true
		ch.riding[key] = true
		if is_instance_valid(ch.chests[key].node):
			chest_base[key] = (ch.chests[key].node as Node3D).position
	if turn == 0:
		shove_pieces(lo, hi, step)
	# The crusher (section 42.1): what the bricks move into is hurt.
	var into: Array = []
	var own := {}
	for b in bricks:
		for k in brick_cells(b):
			own[k] = true
	var top := -INF
	for b in bricks:
		for k in brick_cells(b):
			var q := _map(mp, k)
			if not own.has(q):
				into.append(q)
			top = maxf(top, (k.y + 1) * _plate)
	WiringFloor.crush(self, into, top)
	var m := {"bricks": bricks, "step": step, "cells": cells, "lo": lo, "hi": hi, "phase": 0, "t": 0.0,
			"wait": 0.0, "off": Vector3.ZERO, "box": _bricks_box(bricks), "node": null, "rect": Rect2i(),
			"cables": r_cables, "devices": r_devices, "base": base, "chests": r_chests, "chest_base": chest_base,
			"turn": turn, "pivot": pivot, "ang": 0.0, "base_rot": base_rot}
	if host == null or not animate or not is_inside_tree():
		_lift(bricks)
		_land(m)
		return
	m.hop = turn == 0 and step.y == 0 and hops(bricks)
	m.node = _standin(bricks)
	add_child(m.node)
	var res := _lift(bricks)
	# The collapse judges it once, when it lands (the old place and the new).
	res["anchored"] = true
	m.rect = _tile_rect(res)
	_moves.append(m)
	_edited(res)


## PISTONS SHOVE FALLEN PIECES (Docs/MineWiring.md 27): a collapse piece
## (PlanetPieces, a physics body) in the cells a push moves into -- or
## touching them, or resting on them -- is woken if it had settled and given
## an impulse of the push's speed (a step in MOVE_TIME), sideways with a
## little lift so it rides over studs. Not a move: it is the ram of 6.2.
## The mine world's pieces (host.collapse.pieces); `pieces_fn` -> a
## PlanetPieces for a gate of its own. Returns how many were shoved.
var pieces_fn: Callable
var pieces_shoved := 0
const SHOVE_LIFT := 1.2


func _pieces():
	if pieces_fn.is_valid():
		return pieces_fn.call()
	var col = host.get("collapse") if host != null else null
	if col == null or not is_instance_valid(col):
		return null
	return col.get("pieces")


func shove_pieces(lo: Vector3i, hi: Vector3i, step: Vector3i) -> int:
	var pp = _pieces()
	if pp == null or not is_instance_valid(pp) or not is_inside_tree():
		return 0
	var box := AABB(Vector3(lo.x * _stud, lo.y * _plate, lo.z * _stud),
			Vector3(hi.x - lo.x + 1, hi.y - lo.y + 1, hi.z - lo.z + 1) * Vector3(_stud, _plate, _stud))
	var xf := global_transform
	var gbox: AABB = (xf * box).grow(0.03)
	var v := xf.basis * (_metres(step) / MOVE_TIME)
	if step.y == 0:
		v += xf.basis * Vector3(0, SHOVE_LIFT, 0)
	var n := 0
	for piece in pp.pieces:
		if piece.fading_since != 0 or not is_instance_valid(piece.body):
			continue
		if not (pp.world_box(piece) as AABB).intersects(gbox):
			continue
		if piece.settled:
			pp._wake(piece)
		var b: RigidBody3D = piece.body
		b.sleeping = false
		b.apply_central_impulse(v * b.mass)
		n += 1
	pieces_shoved += n
	return n


## Where a move takes plate cell `k`: its step added, or turned a quarter
## about its pivot (a turntable's, section 37).
static func _map(m: Dictionary, k: Vector3i) -> Vector3i:
	var t := int(m.get("turn", 0))
	if t == 0:
		return k + (m.step as Vector3i)
	return WiringTurns.turn_cell(k, m.pivot, t)


## The plate boxes a brick is laid as after a move: _boxes_of moved by the
## step, or each turned a quarter (a whole brick as its turned rectangle).
static func _boxes_moved(b: Dictionary, m: Dictionary) -> Array:
	var t := int(m.get("turn", 0))
	if t == 0:
		return _boxes_of(b, m.step)
	var r: Vector4i = b.rect
	var y0 := int(b.course) * COURSE
	var p: Vector2i = m.pivot
	if (b.cols as Array).size() == r.z * r.w:
		var r2 := WiringTurns.turn_rect(r, p, t)
		return [[Vector3i(r2.x, y0, r2.y), Vector3i(r2.x + r2.z - 1, y0 + COURSE - 1, r2.y + r2.w - 1)]]
	var out: Array = []
	for col: Vector2i in b.cols:
		var k := WiringTurns.turn_cell(Vector3i(col.x, y0, col.y), p, t)
		out.append([k, k + Vector3i(0, COURSE - 1, 0)])
	return out


## Does any of the group rest on STUDS that stay (6.2)? Then a sideways move
## hops; on smooth tiles (road, farmland, glass: no studs) or hanging free it
## slides plainly.
func hops(bricks: Array) -> bool:
	var src := {}
	for b in bricks:
		for k in brick_cells(b):
			src[k] = true
	for b in bricks:
		for col: Vector2i in b.cols:
			var under := Vector3i(col.x, int(b.course) * COURSE - 1, col.y)
			if not src.has(under) and _solid(under) and studded(int(solid_fn.call(under.x, under.y, under.z))):
				return true
	return false


## Has terrain material `m` studs on its top (brick_terrain.h material_studded)?
static func studded(m: int) -> bool:
	return m != 0 and m != BrickTerrain.MAT_ROAD and m != BrickTerrain.MAT_FARMLAND \
			and m != BrickTerrain.MAT_WET_FARMLAND and m != MineBuildings.glass_material()


func _lift(bricks: Array) -> Dictionary:
	var out := {}
	for b in bricks:
		for bx in _boxes_of(b, Vector3i.ZERO):
			out = _merge(out, clear_fn.call(bx[0], bx[1]))
	return out


## The group laid at its new place and marked, one brick each again; the
## edit's box is the old and new places together.
func _land(m: Dictionary) -> void:
	var out := {}
	var step: Vector3i = m.step
	var turn := int(m.get("turn", 0))
	for b in m.bricks:
		for bx in _boxes_moved(b, m):
			out = _merge(out, lay_fn.call(bx[0], bx[1], int(b.mat)))
	for b in m.bricks:
		if bool(b.get("loose", false)):
			continue
		var r: Vector4i = b.rect
		if turn != 0:
			r = WiringTurns.turn_rect(r, m.pivot, turn)
			var tlo := Vector3i(r.x, int(b.course) * COURSE, r.y)
			mark_fn.call(tlo, tlo + Vector3i(r.z - 1, COURSE - 1, r.w - 1), int(b.mat))
			continue
		var lo := Vector3i(r.x, int(b.course) * COURSE, r.y) + step
		mark_fn.call(lo, lo + Vector3i(r.z - 1, COURSE - 1, r.w - 1), int(b.mat))
	out["box_lo"] = m.lo
	out["box_hi"] = m.hi
	_shift_riders(m)
	m.rect = _tile_rect(out)
	m.phase = 2
	m.wait = 0.0
	if turn == 0:
		m.off = _metres(step)
	moves_done += 1
	_edited(out)


## What rode on the group goes to its new cells (before the landing's check,
## which then finds them held).
func _shift_riders(m: Dictionary) -> void:
	var step: Vector3i = m.step
	var moved_cables: Array = []
	var moved_pipes := {}
	for c in m.get("cables", []):
		if cables.has(c):
			cables.erase(c)
			_unindex(_cables_in, c)
			if pipes.erase(c):
				moved_pipes[c] = true
			_changed_cells.append(c)
			moved_cables.append(c)
	for c in moved_cables:
		var to := _map(m, c)
		cables[to] = true
		_index(_cables_in, to)
		if moved_pipes.has(c):
			pipes[to] = true
		_changed_cells.append(to)
	var moved := {}
	for dc in m.get("devices", []):
		if not devices.has(dc):
			continue
		var d: Dictionary = devices[dc]
		for k in cells_of(dc, d.item, int(d.facing)):
			if _occupied.get(k, null) == dc:
				_occupied.erase(k)
		devices.erase(dc)
		_unindex_device(dc)
		_drop_part(dc)
		var turn := int(m.get("turn", 0))
		if turn != 0 and has_facing(d.item):
			d.facing = WiringTurns.turn_facing(int(d.facing), turn)
		moved[_map(m, dc)] = d
	for nc in moved:
		var d: Dictionary = moved[nc]
		devices[nc] = d
		_index_device(nc, d.item)
		_wake_part(nc)
		for k in cells_of(nc, d.item, int(d.facing)):
			_occupied[k] = nc
		if int(m.get("turn", 0)) != 0:
			# Turned: built again for its new facing and place.
			var old: Node = d.node
			d.node = _device_node(nc, d.item, int(d.facing))
			add_child(d.node)
			_light_device(d.node)
			if is_instance_valid(old):
				old.queue_free()
			_show_device(nc)
		elif is_instance_valid(d.node):
			var box := device_box(nc)
			(d.node as Node3D).position = Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var ch := _chests()
	for key in m.get("chests", []):
		if ch != null:
			ch.riding.erase(key)
			ch.move(key, step.y)
	m.devices = []
	m.cables = []
	m.chests = []
	if not moved_cables.is_empty() or not moved.is_empty():
		_pairs_dirty = true
		_logic_dirty = true
		_draw_dirty = true
		_changed()


## Wires and devices riding a move under way: `check` leaves them be (their
## ground is cleared while they slide).
func _riding() -> Dictionary:
	var out := {}
	for m in _moves:
		if int(m.phase) >= 2:
			continue
		for c in m.get("cables", []):
			out[c] = true
		for dc in m.get("devices", []):
			out[dc] = true
	return out


## Is plate cell `k` the stud an out piston's head fills?
func _in_head(k: Vector3i, skip := Vector3i(WHOLE, WHOLE, WHOLE)) -> bool:
	for c in devices:
		if c == skip:
			continue
		var d: Dictionary = devices[c]
		if bool(d.on) and str(DEVICES[d.item].kind) == "piston" and head_cells(c, int(d.facing), 1).has(k):
			return true
	return false


static func _merge(a: Dictionary, b: Dictionary) -> Dictionary:
	if a.is_empty():
		return b.duplicate()
	if b.is_empty():
		return a
	var out := a.duplicate()
	var t := PackedInt32Array(a.get("tiles", PackedInt32Array()))
	t.append_array(PackedInt32Array(b.get("tiles", PackedInt32Array())))
	out["tiles"] = t
	var cut := PackedInt32Array(a.get("cut_boxes", PackedInt32Array()))
	cut.append_array(PackedInt32Array(b.get("cut_boxes", PackedInt32Array())))
	out["cut_boxes"] = cut
	# A tile one edit only cut a brick of may be the other's own ground.
	out.erase("cut_tiles")
	out["changed"] = int(a.get("changed", 0)) + int(b.get("changed", 0))
	if a.has("box_lo") and b.has("box_lo"):
		var al: Vector3i = a.box_lo
		var ah: Vector3i = a.box_hi
		var bl: Vector3i = b.box_lo
		var bh: Vector3i = b.box_hi
		out["box_lo"] = Vector3i(mini(al.x, bl.x), mini(al.y, bl.y), mini(al.z, bl.z))
		out["box_hi"] = Vector3i(maxi(ah.x, bh.x), maxi(ah.y, bh.y), maxi(ah.z, bh.z))
	elif b.has("box_lo"):
		out["box_lo"] = b.box_lo
		out["box_hi"] = b.box_hi
	return out


## The ground changed: the host rebakes, surveys and checks (terrain_edited);
## a probe's wiring checks itself.
func _edited(res: Dictionary) -> void:
	if not res.has("tiles"):
		res["tiles"] = PackedInt32Array()
	if host != null and host.has_method("terrain_edited"):
		host.terrain_edited(res)
	elif res.has("box_lo"):
		check(res.box_lo, res.box_hi)


static func _tile_rect(res: Dictionary) -> Rect2i:
	var tiles: PackedInt32Array = res.get("tiles", PackedInt32Array())
	if tiles.is_empty():
		return Rect2i()
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := -lo
	for i in range(0, tiles.size(), 2):
		lo = Vector2i(mini(lo.x, tiles[i]), mini(lo.y, tiles[i + 1]))
		hi = Vector2i(maxi(hi.x, tiles[i]), maxi(hi.y, tiles[i + 1]))
	return Rect2i(lo, hi - lo + Vector2i.ONE)


func _fresh(rect: Rect2i) -> bool:
	if not rect.has_area() or host == null or not host.has_method("tiles_fresh"):
		return true
	return host.tiles_fresh(rect)


## Moves under way, each frame: waiting for the tiles to let the old place
## go (0), sliding (1), waiting for the tiles to show the new place (2).
func _step_moves(delta: float) -> void:
	var i := 0
	while i < _moves.size():
		var m: Dictionary = _moves[i]
		m.wait = float(m.wait) + delta
		match int(m.phase):
			0:
				if _fresh(m.rect) or float(m.wait) > MOVE_WAIT:
					m.phase = 1
			1 when int(m.get("turn", 0)) != 0:
				# A turn: the stand-in (and what rides) rotated about the pivot.
				m.t = minf(float(m.t) + delta, MOVE_TIME)
				var a := -float(m.turn) * PI * 0.5 * smoothstep(0.0, 1.0, float(m.t) / MOVE_TIME)
				var rot := Basis(Vector3.UP, a)
				var pv: Vector2i = m.pivot
				var pp := Vector3(pv.x * _stud, 0.0, pv.y * _stud)
				_carry_turn(m, float(m.ang), a, pp)
				m.ang = a
				if is_instance_valid(m.node):
					(m.node as Node3D).transform = Transform3D(rot, pp - rot * pp)
				for dc in m.devices:
					if devices.has(dc) and is_instance_valid(devices[dc].node) and (m.base as Dictionary).has(dc):
						var dn := devices[dc].node as Node3D
						dn.position = pp + rot * (m.base[dc] - pp)
						dn.rotation.y = float(m.base_rot.get(dc, 0.0)) + a
				if float(m.t) >= MOVE_TIME:
					_land(m)
			1:
				m.t = minf(float(m.t) + delta, MOVE_TIME)
				var off := _path(m, float(m.t) / MOVE_TIME)
				_carry(m, m.off, off)
				m.off = off
				if is_instance_valid(m.node):
					(m.node as Node3D).position = off
				for dc in m.devices:
					if devices.has(dc) and is_instance_valid(devices[dc].node) and (m.base as Dictionary).has(dc):
						(devices[dc].node as Node3D).position = m.base[dc] + off
				var chs := _chests()
				for key in m.chests:
					if chs != null and chs.chests.has(key) and is_instance_valid(chs.chests[key].node) \
							and (m.chest_base as Dictionary).has(key):
						(chs.chests[key].node as Node3D).position = m.chest_base[key] + off
				if float(m.t) >= MOVE_TIME:
					_land(m)
			2:
				if _fresh(m.rect) or float(m.wait) > MOVE_WAIT:
					if is_instance_valid(m.node):
						(m.node as Node).queue_free()
					_moves.remove_at(i)
					continue
		i += 1


## Every move written now and its stand-in gone (a save, a probe).
func finish_moves() -> void:
	for m in _moves:
		if int(m.phase) < 2:
			_land(m)
		if is_instance_valid(m.node):
			(m.node as Node).queue_free()
	_moves.clear()


## Where the stand-in is at `u` (0..1) of the slide, metres: straight up or
## down, straight across hanging free, or the HOP across studs (6.2): up a
## plate, across, pressed down.
func _path(m: Dictionary, u: float) -> Vector3:
	var full := _metres(m.step)
	if full.y != 0.0 or not bool(m.get("hop", false)):
		return full * smoothstep(0.0, 1.0, u)
	var lift := _plate
	if u < 1.0 / 3.0:
		return Vector3(0, lift * smoothstep(0.0, 1.0, u * 3.0), 0)
	if u < 2.0 / 3.0:
		return full * smoothstep(0.0, 1.0, (u - 1.0 / 3.0) * 3.0) + Vector3(0, lift, 0)
	return full + Vector3(0, lift * (1.0 - smoothstep(0.0, 1.0, (u - 2.0 / 3.0) * 3.0)), 0)


## The player standing on a turning group is turned with it (about the
## pivot `pp`, from angle `a0` to `a1`).
func _carry_turn(m: Dictionary, a0: float, a1: float, pp: Vector3) -> void:
	if host == null or not host.has_method("shove_player_local"):
		return
	var feet: Vector3 = host.player_feet_local()
	if feet == Vector3.INF:
		return
	var box: AABB = m.box
	var r := maxf(box.size.x, box.size.z)
	var top := box.end.y
	if Vector2(feet.x - pp.x, feet.z - pp.z).length() > r + 0.1 or feet.y < top - 0.2 or feet.y > top + 0.3:
		return
	var rel := Vector3(feet.x - pp.x, 0.0, feet.z - pp.z)
	var to := Basis(Vector3.UP, a1 - a0) * rel
	host.shove_player_local(Vector3(to.x - rel.x, 0.0, to.z - rel.z))


static func _over(p: Vector3, box: AABB, grow: float) -> bool:
	return p.x >= box.position.x - grow and p.x <= box.end.x + grow \
			and p.z >= box.position.z - grow and p.z <= box.end.z + grow


## The player in the way of a moving group (the carried-by-contact rule kept
## simple, Hulls.md 7b.3): standing on it, carried along and kept on its top;
## beside it as it moves across, shoved; under a rising one, lifted onto it.
func _carry(m: Dictionary, was: Vector3, now: Vector3) -> void:
	if host == null or not host.has_method("shove_player_local"):
		return
	var feet: Vector3 = host.player_feet_local()
	if feet == Vector3.INF:
		return
	var box: AABB = m.box
	box.position += now
	var top := box.end.y
	var dv := now - was
	var step: Vector3i = m.step
	var by := Vector3.ZERO
	if _over(feet, box, 0.12) and feet.y >= top - 0.2 and feet.y <= top + 0.3:
		by = Vector3(dv.x, 0.0, dv.z)
		if feet.y < top:
			by.y = top - feet.y
	elif step.y == 0 and _over(feet, box, 0.3) and feet.y > box.position.y - 1.7 and feet.y < top - 0.2:
		by = Vector3(dv.x, 0.0, dv.z)
	elif step.y > 0 and _over(feet, box, 0.05) and feet.y >= box.position.y - 0.05 and feet.y < top:
		by.y = top - feet.y
	if by != Vector3.ZERO:
		host.shove_player_local(by)


## The stand-in of a moving group: its bricks as boxes with studs on their
## tops (one MultiMesh each), a kinematic body of the same boxes to stand on.
## The material a piston's stand-in draws its bricks with: the mine world's
## brick material (brick.gdshader, as the collapse pieces), its sky-lit copy
## with sky light on; null without one (plain boxes then).
func standin_brick_material() -> ShaderMaterial:
	var src = host.get("_brick_mat") if host != null else null
	if not (src is ShaderMaterial):
		return null
	return _sky.brick_material(src) if _sky != null else src


func _standin(bricks: Array) -> Node3D:
	var root := Node3D.new()
	root.name = "PistonMove"
	root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.5
	var body := AnimatableBody3D.new()
	body.name = "Body"
	body.sync_to_physics = false
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	root.add_child(body)
	var src := {}
	for b in bricks:
		for k in brick_cells(b):
			src[k] = true
	var boxes: Array = []
	var tops: Array = []
	var stud_h := _plate * 0.53
	for b in bricks:
		var col := BrickWorld.get_filament_colour(BrickTerrain.material_filament_index(int(b.mat)))
		for bx in _boxes_of(b, Vector3i.ZERO):
			var lo: Vector3i = bx[0]
			var hi: Vector3i = bx[1]
			var size := Vector3((hi.x - lo.x + 1) * _stud, (hi.y - lo.y + 1) * _plate, (hi.z - lo.z + 1) * _stud)
			var mid := Vector3(lo.x * _stud, lo.y * _plate, lo.z * _stud) + size * 0.5
			boxes.append([Transform3D(Basis.from_scale(size - Vector3.ONE * 0.002), mid), col])
			var shape := CollisionShape3D.new()
			var bs := BoxShape3D.new()
			bs.size = size
			shape.shape = bs
			shape.position = mid
			body.add_child(shape)
		for c2: Vector2i in b.cols:
			var top_y := (int(b.course) + 1) * COURSE
			if not src.has(Vector3i(c2.x, top_y, c2.y)):
				tops.append([Transform3D(Basis(), Vector3((c2.x + 0.5) * _stud, top_y * _plate + stud_h * 0.5,
						(c2.y + 0.5) * _stud)), col])
	# Lit where it is (a cave is dark): the falling sand's material, its sky and
	# lava levels per instance, asked once just over the group's top.
	var sky: MineSkyLit = host.get("sky_lit") if host != null else null
	var light := Color()
	if sky != null:
		var gb := _bricks_box(bricks)
		var lv := sky.levels_at(Vector3(gb.get_center().x, gb.end.y + _plate * 0.5, gb.get_center().z))
		light = Color(lv.x / 15.0, lv.y / 15.0, 0.0, 0.0)
	var cyl := CylinderMesh.new()
	cyl.top_radius = _stud * 0.3
	cyl.bottom_radius = _stud * 0.3
	cyl.height = stud_h
	cyl.radial_segments = 12
	# The bricks as the bevelled bricks they are (Docs/MineWiring.md 27): the
	# collapse pieces' look, a box a brick (brick_boxed.gdshaderinc) with the
	# mine world's brick material, its sky-lit copy when sky light is on.
	var brick_mat: ShaderMaterial = standin_brick_material()
	if brick_mat != null:
		var bmm := MultiMesh.new()
		bmm.transform_format = MultiMesh.TRANSFORM_3D
		bmm.use_colors = true
		bmm.use_custom_data = true
		bmm.mesh = BrickNear.bevel_box_mesh()
		bmm.instance_count = boxes.size()
		for k in boxes.size():
			var t: Transform3D = boxes[k][0]
			var col: Color = boxes[k][1]
			bmm.set_instance_transform(k, t)
			# PLA (material 0, grain along x): alpha 1; the brick's middle, for
			# its print lines.
			bmm.set_instance_color(k, Color(col.r, col.g, col.b, 1.0))
			bmm.set_instance_custom_data(k, Color(t.origin.x, t.origin.y, t.origin.z, 0.0))
		var bmi := MultiMeshInstance3D.new()
		bmi.name = "Bricks"
		bmi.multimesh = bmm
		bmi.material_override = brick_mat
		bmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		if sky != null:
			bmi.set_instance_shader_parameter(&"sky_level", light.r * 15.0)
			bmi.set_instance_shader_parameter(&"block_level", light.g * 15.0)
		root.add_child(bmi)
		boxes = []
	for pair in [[_box_mesh(Vector3.ONE), boxes], [cyl, tops]]:
		if (pair[1] as Array).is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = sky != null
		mm.mesh = pair[0]
		var list: Array = pair[1]
		mm.instance_count = list.size()
		for k in list.size():
			mm.set_instance_transform(k, list[k][0])
			mm.set_instance_color(k, list[k][1])
			if sky != null:
				mm.set_instance_custom_data(k, light)
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		@warning_ignore("incompatible_ternary")
		mi.material_override = MineSkyLit.sand_material() if sky != null else mat
		root.add_child(mi)
	return root


# ---------------------------------------------------------------------------
# The wrench

## What the wrench shows for a builder target (a cable or a device), or "".
func readout(target: Dictionary) -> String:
	if target.has("device") and devices.has(target.device):
		var c: Vector3i = target.device
		var d: Dictionary = devices[c]
		var nm := str(ItemCatalog.get_def(d.item).get("name", String(d.item)))
		var parts: Array[String] = ["%s -- output %d" % [nm, int(d.out)]]
		var def: Dictionary = DEVICES[d.item]
		if bool(def.get("facing", false)):
			var f := int(d.facing)
			parts.append("faces %s" % facing_name(f))
			if str(def.kind) == "gate":
				var back := -SIDES[f]
				var right := SIDES[right_of(f)]
				parts.append("in: back %d, left %d, right %d" % [int(side_input(c, back)[0]),
						int(side_input(c, -right)[0]), int(side_input(c, right)[0])])
		match str(def.get("op", "")):
			"delay":
				parts.append("delay %d ticks (RMB)" % int(d.setting))
			"pulse":
				parts.append("pulse %d ticks (RMB)" % int(d.setting))
			"sequence":
				var prog: Array = program_of(c)
				var steps: Array[String] = []
				for i in prog.size():
					steps.append("%d %s" % [int(prog[i]), "on" if i % 2 == 0 else "off"])
				parts.append("%s: %s (RMB edits)" % ["own program" if d.has("program") else "program",
						", ".join(steps)])
		if str(def.kind) == "gatetile":
			parts.append("open" if bool(d.on) else "solid")
		if str(def.kind) == "display":
			parts.append("shows %d" % int(d.out))
		if str(def.kind) == "trip":
			parts.append("string to %s" % key_of(pairs[c]) if pairs.has(c) else "no string")
		if str(def.kind) == "lamp":
			parts.append("lit" if bool(d.lit) else "dark")
		if str(def.kind) in ["door", "trapdoor"]:
			parts.append("open" if bool(d.on) else "shut")
			parts.append("power %d" % power_in(c))
		if str(def.kind) == "observer":
			parts.append("watches %s" % key_of(_watched(c)[0]))
		if str(def.kind) == "piston":
			parts.append("extended" if bool(d.on) else "retracted")
			if bool(def.get("hydraulic", false)):
				parts.append("pressure %d: pushes up to %d bricks" % [piston_power(c), piston_limit(c)])
				var bk: Array = WiringPipes.ram_budget(self, c, int(d.facing))
				if pipe_load.has(bk[0]):
					parts.append("holds %d; its net's load %d of %d%s" % [int(d.get("load", 0)) if bool(d.on) else 0,
							int(pipe_load[bk[0]][0]), int(pipe_load[bk[0]][1]), " -- OVERLOADED" if bool(d.get("over", false)) else ""])
			else:
				parts.append("power %d" % piston_power(c))
			if bool(def.get("sticky", false)):
				parts.append("sticky")
			if (int(d.prev) > 0) != bool(d.on) and str(d.get("stall", "")) != "":
				parts.append("stalled: %s" % d.stall)
		parts.append_array(WiringTraps.readout(self, c, d))
		parts.append_array(WiringKeys.readout(self, c, d))
		parts.append_array(WiringFloor.readout(self, c, d))
		parts.append_array(WiringCharge.readout(self, c, d))
		parts.append_array(WiringSecret.readout(self, c, d))
		parts.append_array(WiringBlade.readout(self, c, d))
		parts.append_array(WiringSense.readout(self, c, d))
		parts.append_array(WiringTurret.readout(self, c, d))
		parts.append_array(WiringLaser.readout(self, c, d))
		parts.append_array(WiringFloat.readout(self, c, d))
		parts.append_array(WiringSmoke.readout(self, c, d))
		parts.append_array(WiringBoulder.readout(self, c, d))
		parts.append_array(WiringPortal.readout(self, c, d))
		parts.append_array(WiringRails.readout(self, c, d))
		parts.append_array(WiringDungeon.readout(self, c, d))
		parts.append_array(WiringLinks.readout(self, c, d))
		parts.append_array(WiringPipes.readout(self, c, d))
		if WiringTurns.is_turntable(d.item):
			parts.append_array(WiringTurns.readout(self, c, d))
		if WiringWinch.is_winch(d.item):
			parts.append_array(WiringWinch.readout(self, c, d))
		if Kinetics.is_kinetic(d.item):
			parts.append_array(Kinetics.readout(self, c, d))
		if PuzzleSites.is_part(d.item) or PuzzleSites.device_sealed(self, c):
			parts.append_array(PuzzleSites.readout(self, c, d))
		return " | ".join(parts)
	if target.has("cell") and not wires.is_empty():
		var wk := WiringLinks.key(target.cell)
		if wires.has(wk) and net_of.has(wk):
			var wid: int = net_of[wk]
			if pipes.has(wk):
				return "Pipe brick -- pressure %d | %d parts" % [int(nets[wid].level), nets[wid].cells.size()]
			return "Wire brick -- net level %d | %d parts" % [int(nets[wid].level), nets[wid].cells.size()]
	if target.has("cable") and net_of.has(target.cable):
		var id: int = net_of[target.cable]
		var pipe := pipes.has(target.cable)
		var n_dev := 0
		for c in devices:
			if device_nets(c, pipe).has(id):
				n_dev += 1
		if pipe:
			var ld: Array = pipe_load.get(pipe_group.get(id, ""), [0, 0])
			return "Pipe -- pressure %d | load %d | %d pipes | %d parts on it" % [int(nets[id].level), int(ld[0]),
					nets[id].cells.size(), n_dev]
		return "Wire -- level %d | %d wires | %d devices on it" % [int(nets[id].level),
				nets[id].cells.size(), n_dev]
	return ""


## The builder tells the wiring each frame whether the wrench is in the hand
## and what is looked at: the x-ray cables and the readout follow. `part`: a
## wire or a part is in the hand instead, and only the name of the part looked
## at shows (WiringLooks.part_name).
func show_wrench(on: bool, target: Dictionary, part := false) -> void:
	if _xray_tiles != null:
		_xray_tiles.visible = on
		_xray_cable.visible = on
	if _readout != null:
		var t := readout(target) if on else (WiringLooks.part_name(self, target) if part else "")
		_readout.text = t
		_readout.visible = t != ""


# ---------------------------------------------------------------------------
# Drawing

const _XRAY_SHADER := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, cull_disabled, blend_mix;
varying vec4 tint;
void vertex() { tint = COLOR; }
void fragment() {
	ALBEDO = mix(tint.rgb, vec3(1.0, 0.45, 0.2), tint.a);
	ALPHA = 0.55;
}
"""


func _make_draw() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = wire_shader(false)
	_tiles_mi = _multi("CableTiles", _box_mesh(Vector3(0.94, 0.86, 0.94)), mat)
	_cable_mi = _multi("Cables", _box_mesh(Vector3(1, 1, 1)), mat)
	_string_mi = _multi("TripStrings", _box_mesh(Vector3(1, 1, 1)), mat)
	_wire_mi = _multi("WireBands", _box_mesh(Vector3(1, 1, 1)), mat)
	var xmat := ShaderMaterial.new()
	xmat.shader = Shader.new()
	xmat.shader.code = _XRAY_SHADER
	_xray_tiles = _multi("XrayTiles", null, xmat, _tiles_mi.multimesh)
	_xray_cable = _multi("XrayCables", null, xmat, _cable_mi.multimesh)
	_xray_tiles.visible = false
	_xray_cable.visible = false


func _multi(n: String, mesh: Mesh, mat: Material, share: MultiMesh = null) -> MultiMeshInstance3D:
	var mm := share
	if mm == null:
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
	var mi := MultiMeshInstance3D.new()
	mi.name = n
	mi.multimesh = mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Cables never move: no physics interpolation (it warns when a MultiMesh
	# is changed outside the physics tick, as the wiring's tick does).
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(mi)
	return mi


static func _box_mesh(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


## Every cable tile and its cable, and the trip strings, from the CPU's own
## records (no renderer read-back). Rebuilt whole when anything changed.
func _redraw() -> void:
	if _tiles_mi == null:
		return
	if _wire_mi != null:
		WiringLinks.draw(self, _wire_mi.multimesh)
	var tiles := _tiles_mi.multimesh
	var arms := _cable_mi.multimesh
	var tile_h := _plate * 0.86
	var cab_h := _plate * 0.22
	var cab_w := _stud * 0.26
	var parts: Array = []   # [Transform3D, Color, light]
	var lit := light_fn.is_valid()
	tiles.instance_count = cables.size()
	var i := 0
	for c in cables:
		var base := Vector3((c.x + 0.5) * _stud, c.y * _plate, (c.z + 0.5) * _stud)
		tiles.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(_stud, _plate, _stud)),
				base + Vector3(0, tile_h * 0.5, 0)))
		var pipe := pipes.has(c)
		tiles.set_instance_color(i, COL_PIPE_TILE if pipe else COL_TILE)
		var lc := _light_col(c) if lit else Color()
		if lit:
			tiles.set_instance_custom_data(i, lc)
		i += 1
		var lvl := level_at(c)
		var col := COL_ON if lvl > 0 else COL_OFF
		var w_c := cab_w
		var h_c := cab_h
		if pipe:
			# A hose, thicker, blue: its glow grows with the pressure.
			col = COL_PIPE_OFF if lvl <= 0 else Color(COL_PIPE_ON, 0.25 + 0.75 * float(lvl) / LEVEL_MAX)
			w_c = cab_w * 1.5
			h_c = cab_h * 1.6
		var top := base.y + tile_h + h_c * 0.5
		parts.append([Transform3D(Basis.from_scale(Vector3(w_c, h_c, w_c)), Vector3(base.x, top, base.z)), col, lc])
		for s in SIDES:
			var linked := false
			for dy in range(-STEP, STEP + 1):
				var n: Vector3i = c + s + Vector3i(0, dy, 0)
				if cables.has(n) and pipes.has(n) == pipe:
					linked = true
			if not linked:
				continue
			var half := _stud * 0.5
			var len_x := half if s.x != 0 else w_c
			var len_z := half if s.z != 0 else w_c
			var mid := Vector3(base.x + s.x * half * 0.5, top, base.z + s.z * half * 0.5)
			parts.append([Transform3D(Basis.from_scale(Vector3(len_x, h_c, len_z)), mid), col, lc])
	arms.instance_count = parts.size()
	for k in parts.size():
		arms.set_instance_transform(k, parts[k][0])
		arms.set_instance_color(k, parts[k][1])
		if lit:
			arms.set_instance_custom_data(k, parts[k][2])
	# Strings: one per pair.
	var strings: Array = []
	for a in pairs:
		var b: Vector3i = pairs[a]
		if key_of(a) > key_of(b) or not devices.has(a):
			continue
		var e := string_ends(a, b)
		var pa: Vector3 = e[0]
		var pb: Vector3 = e[1]
		var slen := pa.distance_to(pb)
		var along := (pb - pa) / maxf(slen, 0.001)
		var sx := slen if absf(along.x) > 0.5 else 0.02
		var sz := slen if absf(along.z) > 0.5 else 0.02
		var on := int(devices[a].out) > 0
		strings.append([Transform3D(Basis.from_scale(Vector3(sx, 0.02, sz)), (pa + pb) * 0.5),
				Color(0.95, 0.25, 0.2, 0.6) if on else Color(0.85, 0.82, 0.75, 0.0),
				_light_col(a) if lit else Color()])
	var sm := _string_mi.multimesh
	sm.instance_count = strings.size()
	for k in strings.size():
		sm.set_instance_transform(k, strings[k][0])
		sm.set_instance_color(k, strings[k][1])
		if lit:
			sm.set_instance_custom_data(k, strings[k][2])


func _device_node(c: Vector3i, item: StringName, facing := 0) -> Node3D:
	var box := device_box(c, item, facing)
	var root := Node3D.new()
	root.name = "%s_%s" % [String(item).capitalize().replace(" ", ""), key_of(c).replace(",", "_").replace("-", "m")]
	root.position = Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var stone := _mat(Color(0.5, 0.5, 0.52), 0.6)
	var def: Dictionary = DEVICES[item]
	match str(def.kind):
		"dispenser", "dropper", "release", "alarm", "motion", "light", "fluidsense":
			WiringTraps.build(self, root, str(def.kind), box, facing)
		"transmitter", "receiver":
			WiringLinks.build(self, root, str(def.kind), box)
		"intake", "valve", "psensor", "pump", "outlet", "jet", "reel":
			WiringPipes.build(self, root, str(def.kind), box)
		"turntable":
			WiringTurns.build(self, root, box)
		"kinetic":
			Kinetics.build(self, root, item, box, facing)
		"winch":
			WiringWinch.build(self, root, box)
		"placer", "breaker":
			WiringBore.build(self, root, str(def.kind), box, facing)
		"keyhole", "detector":
			WiringKeys.build(self, root, str(def.kind), box, facing)
		"spikes", "crumble", "spring", "glue", "ice":
			WiringFloor.build(self, root, str(def.kind), box, facing)
		"charge":
			WiringCharge.build(self, root, box)
		"blade":
			WiringBlade.build(self, root, box, facing)
		"weight", "sound":
			WiringSense.build(self, root, str(def.kind), box)
		"turret":
			WiringTraps.build(self, root, "dispenser", box, facing)
		"laser", "mirror", "lreceiver":
			WiringLaser.build(self, root, str(def.kind), box, facing)
		"float":
			WiringFloat.build(self, root, box)
		"smoke":
			WiringSmoke.build(self, root, box, facing)
		"boulder":
			WiringBoulder.build(self, root, box)
		"pipepiece":
			WiringPipes.build_piece(self, root, item, box, facing)
		"portal", "tpad":
			WiringPortal.build(self, root, item, box, facing)
		"rail":
			WiringRails.build(self, root, box)
		"trapstone":
			WiringDungeon.build(self, root, box, facing)
		"solve", "dial", "clue", "pplate", "slide", "block", "resetlever", "statue", "jug", "note", "hint", "plinth", "rball":
			PuzzleSites.build(self, root, item, box, facing)
		"ktile":
			PuzzleKnightRoom.build(self, root, box)
		"switch":
			_add_box(root, Vector3(_stud * 0.92, _plate, _stud * 0.92), Vector3(0, _plate * 0.5, 0), stone)
			var pivot := Node3D.new()
			pivot.name = "Arm"
			pivot.position = Vector3(0, _plate, 0)
			root.add_child(pivot)
			_add_box(pivot, Vector3(_stud * 0.16, _plate * 2.1, _stud * 0.16), Vector3(0, _plate * 1.05, 0),
					_mat(Color(0.45, 0.3, 0.16), 0.7))
			_add_box(pivot, Vector3(_stud * 0.3, _stud * 0.3, _stud * 0.3), Vector3(0, _plate * 2.1, 0),
					_mat(Color(0.75, 0.1, 0.08), 0.4))
		"falsewall":
			WiringSecret.build(self, root, item, box)
		"button" when bool(def.get("hidden", false)):
			WiringSecret.build(self, root, item, box)
		"button":
			_add_box(root, Vector3(_stud * 0.92, _plate * 1.4, _stud * 0.92), Vector3(0, _plate * 0.7, 0), stone)
			var btn := _add_box(root, Vector3(_stud * 0.5, _plate * 0.5, _stud * 0.5), Vector3(0, _plate * 1.65, 0),
					_mat(Color(0.8, 0.12, 0.1), 0.35))
			btn.name = "Push"
		"pressure":
			var plate := _add_box(root, Vector3(_stud * 0.9, _plate * 0.7, _stud * 0.9), Vector3(0, _plate * 0.35, 0),
					_mat(Color(0.62, 0.6, 0.55), 0.55))
			plate.name = "Plate"
			# The pad to step on: what tells it from any other tile.
			_add_box(plate, Vector3(_stud * 0.6, _plate * 0.12, _stud * 0.6), Vector3(0, _plate * 0.38, 0),
					_mat(Color(0.5, 0.48, 0.44), 0.55))
		"trip":
			_add_box(root, Vector3(_stud * 0.5, _plate * 0.5, _stud * 0.5), Vector3(0, _plate * 0.25, 0), stone)
			_add_box(root, Vector3(_stud * 0.14, _plate * 2.4, _stud * 0.14), Vector3(0, _plate * 1.5, 0),
					_mat(Color(0.45, 0.3, 0.16), 0.7))
			_add_box(root, Vector3(_stud * 0.3, _stud * 0.1, _stud * 0.1), Vector3(_stud * 0.12, _plate * 2.2, 0),
					_mat(Color(0.7, 0.7, 0.72), 0.3))
		"lamp":
			var body := StaticBody3D.new()
			body.collision_layer = Layers.WORLD
			body.collision_mask = 0
			var shape := CollisionShape3D.new()
			var bs := BoxShape3D.new()
			bs.size = box.size
			shape.shape = bs
			shape.position = Vector3(0, box.size.y * 0.5, 0)
			body.add_child(shape)
			root.add_child(body)
			var glass := _mat(Color(0.95, 0.85, 0.55), 0.2)
			glass.emission_enabled = true
			glass.emission = Color(1.0, 0.8, 0.45)
			glass.emission_energy_multiplier = 0.0
			var mi := _add_box(root, box.size * Vector3(0.96, 0.98, 0.96), Vector3(0, box.size.y * 0.49, 0), glass)
			mi.name = "Glass"
			var stud := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = _stud * 0.3
			cyl.bottom_radius = _stud * 0.3
			cyl.height = _plate * 0.6
			stud.mesh = cyl
			stud.name = "GlassStud"
			stud.material_override = glass
			stud.position = Vector3(0, box.size.y + _plate * 0.3, 0)
			root.add_child(stud)
			# Its light, while lit and among the nearest, is one of the pool's
			# (place_lamp_lights).
		"door", "trapdoor":
			# Built with +x the front and +z the right, turned to the facing.
			# The panel and its collider hang from a hinge: a door's at its
			# left edge (swings to the front), a trapdoor's at its back edge
			# (swings down).
			var turn := Node3D.new()
			turn.name = "Turn"
			turn.rotation.y = _yaw(facing)
			root.add_child(turn)
			var hinge := Node3D.new()
			hinge.name = "Hinge"
			turn.add_child(hinge)
			var size: Vector3
			var mid: Vector3
			if str(def.kind) == "door":
				hinge.position = Vector3(0, 0, -_stud)
				size = Vector3(_stud * 0.3, plates_of(item) * _plate, _stud * 2.0)
				mid = Vector3(0, size.y * 0.5, _stud)
			else:
				hinge.position = Vector3(-_stud, 0, 0)
				size = Vector3(_stud * 2.0, _plate, _stud * 2.0)
				mid = Vector3(_stud, _plate * 0.5, 0)
			var wood := _mat(Color(0.55, 0.37, 0.2), 0.7)
			_add_box(hinge, size * Vector3(1, 1, 0.98), mid, wood)
			if str(def.kind) == "door":
				# A window and a handle.
				_add_box(hinge, Vector3(size.x * 1.05, _plate * 3.0, _stud * 0.8), mid + Vector3(0, _plate * 3.0, 0),
						_mat(Color(0.75, 0.88, 0.95), 0.1))
				_add_box(hinge, Vector3(size.x * 1.6, _plate * 0.5, _stud * 0.12), mid + Vector3(0, -_plate * 0.5, _stud * 0.7),
						_mat(Color(0.8, 0.75, 0.4), 0.3))
			else:
				for z in [-0.5, 0.5]:
					_add_box(hinge, Vector3(_stud * 1.9, _plate * 1.08, _stud * 0.12), mid + Vector3(0, 0, z * _stud),
							_mat(Color(0.4, 0.27, 0.15), 0.7))
			var body := StaticBody3D.new()
			body.collision_layer = Layers.WORLD
			body.collision_mask = 0
			var shape := CollisionShape3D.new()
			var bs := BoxShape3D.new()
			bs.size = size
			shape.shape = bs
			shape.position = mid
			body.add_child(shape)
			hinge.add_child(body)
		"gatetile":
			# A brick with a stud, a collider; open, see-through and no collider.
			var body := StaticBody3D.new()
			body.name = "Body"
			body.collision_layer = Layers.WORLD
			body.collision_mask = 0
			var shape := CollisionShape3D.new()
			var bs := BoxShape3D.new()
			bs.size = box.size
			shape.shape = bs
			shape.position = Vector3(0, box.size.y * 0.5, 0)
			body.add_child(shape)
			root.add_child(body)
			var m := _mat(Color(0.22, 0.42, 0.48), 0.5)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var bm := _add_box(root, box.size * Vector3(0.98, 0.99, 0.98), Vector3(0, box.size.y * 0.495, 0), m)
			bm.name = "Brick"
			var cyl := CylinderMesh.new()
			cyl.top_radius = _stud * 0.3
			cyl.bottom_radius = _stud * 0.3
			cyl.height = _plate * 0.6
			var stud := MeshInstance3D.new()
			stud.name = "Stud"
			stud.mesh = cyl
			stud.material_override = m
			stud.position = Vector3(0, box.size.y + _plate * 0.3, 0)
			root.add_child(stud)
		"display":
			# A 2-stud brick, the level printed on its front.
			var turn := Node3D.new()
			turn.name = "Turn"
			turn.rotation.y = _yaw(facing)
			root.add_child(turn)
			_add_box(turn, Vector3(_stud * 0.96, _plate * 2.9, _stud * 1.96), Vector3(0, _plate * 1.45, 0),
					_mat(Color(0.12, 0.13, 0.15), 0.5))
			var lab := Label3D.new()
			lab.name = "Number"
			lab.text = "0"
			lab.pixel_size = 0.004
			lab.font_size = 64
			lab.outline_size = 0
			lab.modulate = Color(0.4, 1.0, 0.45)
			lab.position = Vector3(_stud * 0.49, _plate * 1.45, 0)
			lab.rotation.y = PI * 0.5
			turn.add_child(lab)
		"observer":
			var turn := Node3D.new()
			turn.name = "Turn"
			turn.rotation.y = _yaw(facing)
			root.add_child(turn)
			_add_box(turn, Vector3(_stud * 0.96, _plate * 2.9, _stud * 0.96), Vector3(0, _plate * 1.45, 0),
					_mat(Color(0.35, 0.36, 0.4), 0.6))
			# The face it watches with (front), a light at its back.
			_add_box(turn, Vector3(_stud * 0.06, _plate * 1.6, _stud * 0.7), Vector3(_stud * 0.49, _plate * 1.5, 0),
					_mat(Color(0.1, 0.1, 0.12), 0.4))
			for z in [-0.18, 0.18]:
				_add_box(turn, Vector3(_stud * 0.08, _plate * 0.4, _stud * 0.14), Vector3(_stud * 0.52, _plate * 1.8, z * _stud),
						_mat(Color(0.9, 0.9, 0.85), 0.3))
			var glow := _mat(Color(0.8, 0.15, 0.1), 0.3)
			glow.emission_enabled = true
			glow.emission = Color(1.0, 0.2, 0.1)
			glow.emission_energy_multiplier = 0.0
			var dot := _add_box(turn, Vector3(_stud * 0.06, _plate * 0.6, _stud * 0.3), Vector3(-_stud * 0.49, _plate * 1.5, 0), glow)
			dot.name = "Glow"
		"piston":
			# A grey body, a tan head plate (green on a sticky one) at the
			# front (+x before the turn; up, turned about z). The head slides
			# out a stud, or a course facing up, on a rod. A collider.
			var up_f := facing == FACE_UP
			var len_f := COURSE * _plate if up_f else _stud
			var h := _stud if up_f else COURSE * _plate
			root.set_meta("reach", len_f)
			var pbody := StaticBody3D.new()
			pbody.collision_layer = Layers.WORLD
			pbody.collision_mask = 0
			var pshape := CollisionShape3D.new()
			var pbs := BoxShape3D.new()
			pbs.size = box.size
			pshape.shape = pbs
			pshape.position = Vector3(0, box.size.y * 0.5, 0)
			pbody.add_child(pshape)
			root.add_child(pbody)
			var pturn := Node3D.new()
			pturn.name = "Turn"
			pturn.position = Vector3(0, box.size.y * 0.5, 0)
			if up_f:
				pturn.rotation.z = PI * 0.5
			else:
				pturn.rotation.y = _yaw(facing)
			root.add_child(pturn)
			var hyd := bool(def.get("hydraulic", false))
			_add_box(pturn, Vector3(len_f * 0.7, h * 0.96, _stud * 0.96), Vector3(-len_f * 0.15, 0, 0),
					_mat(Color(0.27, 0.33, 0.42) if hyd else Color(0.33, 0.34, 0.37), 0.6))
			var head := Node3D.new()
			head.name = "Head"
			pturn.add_child(head)
			var face := Color(0.36, 0.66, 0.3) if bool(def.get("sticky", false)) else Color(0.76, 0.62, 0.4)
			if hyd:
				face = Color(0.7, 0.74, 0.8)   # a steel ram
			_add_box(head, Vector3(len_f * 0.26, h * 0.98, _stud * 0.98), Vector3(len_f * 0.36, 0, 0), _mat(face, 0.55))
			var rod := _add_box(head, Vector3(len_f, minf(h, _stud) * 0.22, _stud * 0.22), Vector3(-len_f * 0.24, 0, 0),
					_mat(Color(0.7, 0.7, 0.72), 0.3))
			rod.name = "Rod"
			rod.visible = false
		"gate":
			# A slab, a coloured brick on it, an arrow at the front (+x before
			# the turn), a light on top at the front that glows while the
			# output is on, its name behind that and on its back (WiringLooks).
			var col: Color = def.get("colour", Color.GRAY)
			var turn := Node3D.new()
			turn.name = "Turn"
			root.add_child(turn)
			_add_box(turn, Vector3(_stud * 0.96, _plate, _stud * 0.96), Vector3(0, _plate * 0.5, 0), stone)
			_add_box(turn, Vector3(_stud * 0.8, _plate * 1.6, _stud * 0.8), Vector3(0, _plate * 1.8, 0), _mat(col, 0.45))
			_add_box(turn, Vector3(_stud * 0.16, _plate * 0.9, _stud * 0.34), Vector3(_stud * 0.46, _plate * 1.6, 0),
					_mat(Color(0.95, 0.95, 0.9), 0.4))
			var glow := _mat(col.lightened(0.4), 0.3)
			glow.emission_enabled = true
			glow.emission = col.lightened(0.3)
			glow.emission_energy_multiplier = 0.0
			var lamp := _add_box(turn, Vector3(_stud * 0.16, _plate * 0.4, _stud * 0.5), Vector3(_stud * 0.27, _plate * 2.8, 0), glow)
			lamp.name = "Glow"
			if str(def.get("op", "")) == "compare":
				WiringTraps.add_threshold_label(root, _plate)
			if str(def.get("op", "")) == "dice" or str(def.get("op", "")) == "timer":
				WiringLogic.add_label(root, _plate)
	WiringLooks.sign_part(self, root, item, facing)
	return root


func _add_box(parent: Node3D, size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _box_mesh(size)
	mi.material_override = mat
	mi.position = at
	parent.add_child(mi)
	return mi


static func _mat(col: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	return m


## How many real lamp lights there may be now.
func lamp_light_cap() -> int:
	return lamp_lights if lamp_lights >= 0 else BrickGridLight.near_max * 2


## The eye (terrain frame): view_fn's, else the mine world's `_eye`, else the
## viewport's camera, else the player's feet, else the origin.
func _view_point() -> Vector3:
	if view_fn.is_valid():
		return view_fn.call()
	# The mine world's eye: the camera drawn from, walking or flying (the
	# viewport's current camera need not be it).
	if host != null and host.has_method("_eye") and host.is_inside_tree():
		return host._eye()
	var vp := get_viewport() if is_inside_tree() else null
	var cam := vp.get_camera_3d() if vp != null else null
	if cam != null:
		return to_local(cam.global_position)
	if host != null and host.has_method("player_feet_local"):
		var f: Vector3 = host.player_feet_local()
		if f != Vector3.INF:
			return f
	return Vector3.ZERO


## The lit lamps nearest the eye take the pool's lights (made once, before
## they enter the tree, never freed while the wiring lives); the rest of the
## pool is hidden. Again when a lamp lights or goes dark, and every
## LAMP_PICK s while any light is out (the eye moves).
func place_lamp_lights() -> void:
	_lamps_dirty = false
	_lamp_clock = 0.0
	var cap := lamp_light_cap()
	var lit: Array = []
	if cap > 0:
		var eye := _view_point()
		for c in devices:
			var d: Dictionary = devices[c]
			if bool(d.lit) and DEVICES[d.item].kind == "lamp":
				# A lamp that has a light keeps it till another is LAMP_KEEP_M
				# nearer: picked afresh by distance alone, lamps at much the same
				# distance (a temple hall's) traded the lights back and forth as
				# the eye moved -- a flicker (MinePuzzles.md 21.17).
				var dist := device_box(c).get_center().distance_to(eye)
				if lamp_light_of.has(c):
					dist -= LAMP_KEEP_M
				lit.append([dist, c])
		lit.sort_custom(func(a, b): return a[0] < b[0])
		lit = lit.slice(0, cap)
	while _lamp_pool.size() < lit.size():
		var light := OmniLight3D.new()
		light.name = "LampLight%d" % _lamp_pool.size()
		light.light_color = Color(1.0, 0.82, 0.55)
		light.omni_range = 4.5
		light.light_energy = 1.4
		light.shadow_enabled = false
		light.visible = false
		add_child(light)
		_lamp_pool.append(light)
	# Lamps kept keep their own light (it does not jump to another lamp);
	# the lights let go are given to the new ones.
	var want := {}
	for e in lit:
		want[e[1]] = true
	var kept := {}
	for c in lamp_light_of.keys():
		if want.has(c) and is_instance_valid(lamp_light_of[c]):
			kept[c] = lamp_light_of[c]
	var used := {}
	for c in kept:
		used[kept[c]] = true
	var free: Array = []
	for light in _lamp_pool:
		if not used.has(light):
			free.append(light)
	lamp_light_of.clear()
	for c in kept:
		lamp_light_of[c] = kept[c]
	for e in lit:
		var c: Vector3i = e[1]
		if lamp_light_of.has(c) or free.is_empty():
			continue
		var light: OmniLight3D = free.pop_front()
		var box := device_box(c)
		light.position = Vector3(box.get_center().x, box.position.y + box.size.y * 0.6, box.get_center().z)
		light.visible = true
		lamp_light_of[c] = light
	for light in free:
		if light.visible:
			light.visible = false


## The devices waiting for their sky-lit materials, until LIGHT_LATER_US
## of this frame is spent (one at least).
func _light_some() -> void:
	var t0 := Time.get_ticks_usec()
	while not _light_later.is_empty():
		var n = _light_later.pop_front()
		if is_instance_valid(n) and (n as Node).is_inside_tree():
			_light_device(n)
		if Time.get_ticks_usec() - t0 > LIGHT_LATER_US:
			break


## A device's meshes drawn with MineSkyLit's sky-lit copies and tracked by
## it, so a device in a dark cave is as dark as the walls (Docs/MineWiring.md
## 22). A mesh whose glow or see-through changes (set_glow, set_alpha) gets a
## copy of its own; the rest share one a look.
func _light_device(root: Node3D) -> void:
	if _sky == null:
		return
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var std := mi.material_override as StandardMaterial3D
		if std == null:
			continue
		var m: ShaderMaterial = _sky.item_material(std)
		# Its own copy where its glow, see-through or colour changes (set_glow,
		# set_alpha, set_colour: a link's antennas take its channel's colours).
		# Any mesh a part NAMED is one it changes (a "Glow", a rail's sleepers,
		# a keyhole's ring, a false wall's disguise): shared by colour, one
		# part's change showed on every part of that colour (section 45.3).
		if std.emission_enabled or std.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
				or not (str(mi.name).begins_with("@") or str(mi.name).begins_with("MeshInstance3D")):
			m = m.duplicate()
			if std.emission_enabled:
				m.set_shader_parameter(&"emission", std.emission)
		mi.material_override = m
	_sky.track(root)


## A device mesh's glow, on its StandardMaterial3D or its sky-lit copy.
static func set_glow(mi: GeometryInstance3D, energy: float) -> void:
	if mi == null:
		return
	var m := mi.material_override
	if m is StandardMaterial3D:
		(m as StandardMaterial3D).emission_energy_multiplier = energy
	elif m is ShaderMaterial:
		(m as ShaderMaterial).set_shader_parameter(&"emission_energy", energy)


## A device mesh's colour (a link's antenna), either material; its alpha kept.
static func set_colour(mi: GeometryInstance3D, col: Color) -> void:
	if mi == null:
		return
	var m := mi.material_override
	if m is StandardMaterial3D:
		(m as StandardMaterial3D).albedo_color = col
	elif m is ShaderMaterial:
		var old: Color = (m as ShaderMaterial).get_shader_parameter(&"albedo")
		(m as ShaderMaterial).set_shader_parameter(&"albedo", Color(col.r, col.g, col.b, old.a))


## A device mesh's alpha (a gate tile open), either material.
static func set_alpha(mi: GeometryInstance3D, a: float) -> void:
	if mi == null:
		return
	var m := mi.material_override
	if m is StandardMaterial3D:
		(m as StandardMaterial3D).albedo_color.a = a
	elif m is ShaderMaterial:
		var col: Color = (m as ShaderMaterial).get_shader_parameter(&"albedo")
		col.a = a
		(m as ShaderMaterial).set_shader_parameter(&"albedo", col)


## Turning +x (the model's front) to a facing, about y.
static func _yaw(f: int) -> float:
	return [0.0, PI, -PI * 0.5, PI * 0.5][f]


## A device's look follows its state.
func _show_device(c: Vector3i) -> void:
	var d: Dictionary = devices[c]
	var node: Node3D = d.node
	if not is_instance_valid(node):
		return
	match str(DEVICES[d.item].kind):
		"dispenser", "dropper", "release", "alarm", "motion", "light", "fluidsense":
			WiringTraps.show(self, c, d, node)
		"transmitter", "receiver":
			WiringLinks.show(self, d, node)
		"intake", "valve", "psensor", "pump", "outlet", "jet", "reel":
			WiringPipes.show(self, c, d, node)
		"turntable":
			WiringTurns.show(self, c, d, node)
		"kinetic":
			Kinetics.show(self, d, node, c)
		"winch":
			WiringWinch.show(self, c, d, node)
		"placer", "breaker":
			WiringBore.show(self, d, node)
		"keyhole", "detector":
			WiringKeys.show(self, d, node)
		"spikes", "crumble", "spring":
			WiringFloor.show(self, d, node)
		"charge":
			WiringCharge.show(self, d, node)
		"blade":
			WiringBlade.show(self, d, node)
		"weight", "sound":
			WiringSense.show(self, d, node)
		"turret":
			WiringTurret.show(self, d, node)
		"laser", "mirror", "lreceiver":
			WiringLaser.show(self, d, node)
		"smoke":
			WiringSmoke.show(self, d, node)
		"pipepiece":
			WiringPipes.show_piece(self, d, node)
		"portal", "tpad":
			WiringPortal.show(self, d, node)
		"rail":
			WiringRails.show(self, c, node)
		"solve", "dial", "clue", "pplate", "slide", "block", "resetlever", "statue", "jug", "note", "hint", "plinth", "rball":
			PuzzleSites.show(self, d, node)
		"ktile":
			PuzzleKnightRoom.show(self, d, node)
		"switch":
			var arm := node.get_node_or_null("Arm") as Node3D
			if arm != null:
				arm.rotation = Vector3(deg_to_rad(40.0 if bool(d.on) else -40.0), 0, 0)
		"falsewall":
			WiringSecret.show(self, d, node)
		"button":
			if WiringSecret.is_secret(d.item):
				WiringSecret.show(self, d, node)
			var push := node.get_node_or_null("Push") as Node3D
			if push != null:
				push.position.y = _plate * (1.5 if int(d.out) > 0 or int(d.timer) > 0 else 1.65)
		"pressure":
			var pl := node.get_node_or_null("Plate") as Node3D
			if pl != null:
				pl.scale.y = 0.6 if int(d.out) > 0 else 1.0
				pl.position.y = _plate * (0.21 if int(d.out) > 0 else 0.35)
		"trip":
			node.rotation.y = _yaw(int(d.facing))
		"lamp":
			var glass := node.get_node_or_null("Glass") as MeshInstance3D
			if glass != null:
				set_glow(glass, 3.0 if bool(d.lit) else 0.0)
				set_glow(node.get_node_or_null("GlassStud") as MeshInstance3D, 3.0 if bool(d.lit) else 0.0)
			if bool(d.lit) != lamp_light_of.has(c):
				_lamps_dirty = true
		"door":
			var h := node.get_node_or_null("Turn/Hinge") as Node3D
			if h != null:
				h.rotation.y = PI * 0.5 if bool(d.on) else 0.0
		"trapdoor":
			var h2 := node.get_node_or_null("Turn/Hinge") as Node3D
			if h2 != null:
				h2.rotation.z = -PI * 0.5 if bool(d.on) else 0.0
		"gatetile":
			var body := node.get_node_or_null("Body") as StaticBody3D
			if body != null:
				body.collision_layer = 0 if bool(d.on) else Layers.WORLD
			var bm := node.get_node_or_null("Brick") as MeshInstance3D
			if bm != null:
				set_alpha(bm, 0.22 if bool(d.on) else 1.0)
				set_alpha(node.get_node_or_null("Stud") as MeshInstance3D, 0.22 if bool(d.on) else 1.0)
		"display":
			var lab := node.get_node_or_null("Turn/Number") as Label3D
			if lab != null:
				lab.text = str(int(d.out))
		"observer":
			var turn2 := node.get_node_or_null("Turn") as Node3D
			if turn2 != null:
				turn2.rotation.y = _yaw(int(d.facing))
				var g2 := turn2.get_node_or_null("Glow") as MeshInstance3D
				if g2 != null:
					set_glow(g2, 3.0 if int(d.out) > 0 else 0.0)
		"piston":
			var head := node.get_node_or_null("Turn/Head") as Node3D
			if head != null:
				var reach := float(node.get_meta("reach", _stud))
				var to := reach if bool(d.on) else 0.0
				var rod := head.get_node_or_null("Rod") as Node3D
				if rod != null:
					rod.visible = bool(d.on)
				if node.is_inside_tree() and not is_equal_approx(head.position.x, to):
					var tw := node.create_tween()
					tw.tween_property(head, "position:x", to, MOVE_TIME)
				else:
					head.position.x = to
		"gate":
			var turn := node.get_node_or_null("Turn") as Node3D
			if turn != null:
				turn.rotation.y = _yaw(int(d.facing))
				var g := turn.get_node_or_null("Glow") as MeshInstance3D
				if g != null:
					set_glow(g, 3.0 if int(d.out) > 0 else 0.0)
			WiringTraps.show_threshold(d, node)
			WiringLogic.show(d, node)


# ---------------------------------------------------------------------------
# Saving

## {"cables": [x, y, z, ...], "devices": {"x,y,z": {"item", "on", "facing",
## "setting"}}}: JSON.
func to_save() -> Dictionary:
	# A piston's move under way is written now: its bricks are in no cell
	# while they slide.
	finish_moves()
	var flat: Array = []
	for c in cables:
		if not pipes.has(c):
			flat.append_array([c.x, c.y, c.z])
	var devs := {}
	for c in devices:
		var d: Dictionary = devices[c]
		devs[key_of(c)] = {"item": String(d.item), "on": bool(d.on), "facing": int(d.facing),
				"setting": int(d.setting)}
		if d.has("load"):
			devs[key_of(c)]["load"] = int(d.load)   # a hydraulic piston's (section 36)
		if d.has("raised"):
			devs[key_of(c)]["raised"] = int(d.raised)   # a winch's (section 38)
		if d.has("turns"):
			devs[key_of(c)]["turns"] = int(d.turns)   # a turntable's (section 37)
			devs[key_of(c)]["swung"] = int(d.get("swung", 0))
			# Its power as last seen: loading a powered one is not a turn-on.
			devs[key_of(c)]["prev"] = int(d.prev)
		if d.has("program"):
			devs[key_of(c)]["program"] = (d.program as Array).duplicate()
		WiringTraps.save_extra(d, devs[key_of(c)])
		WiringLogic.save_extra(d, devs[key_of(c)])
		Kinetics.save_extra(d, devs[key_of(c)])
		WiringKeys.save_extra(d, devs[key_of(c)])
		WiringSecret.save_extra(d, devs[key_of(c)])
		WiringSense.save_extra(d, devs[key_of(c)])
		WiringPortal.save_extra(d, devs[key_of(c)])
		PuzzleSites.save_extra(d, devs[key_of(c)])
	var wflat: Array = []
	for k in wires:
		wflat.append_array([k.x, k.y, k.z])
	var out := {"cables": flat, "devices": devs, "wires": wflat}
	if not carts.is_empty():
		var cs: Array = []
		for k in carts:
			if is_instance_valid(k):
				cs.append([k.cell.x, k.cell.y, k.cell.z, k.dir.x, k.dir.z, k.t, k.speed, k.dir.y, k.kind,
						Inventory._save_array(k.slots) if k.kind == "chest" else []])
		out["carts"] = cs
	if not pipes.is_empty():
		var pflat: Array = []
		var bflat: Array = []
		for c in pipes:
			if cables.has(c):
				pflat.append_array([c.x, c.y, c.z])
			elif wires.has(c):
				bflat.append_array([c.x, c.y, c.z])   # a pipe brick's node (section 35)
		out["pipes"] = pflat
		if not bflat.is_empty():
			out["pipe_bricks"] = bflat
	if not leaks.is_empty():
		var lflat: Array = []
		for c in leaks:
			lflat.append_array([c.x, c.y, c.z])
		out["leaks"] = lflat
	if not sites.is_empty():
		out["puzzles"] = PuzzleSites.to_save(self)
	if not rooms.is_empty():
		out["rooms"] = WiringDungeon.to_save(self)
	if not dungeons.is_empty():
		out["dungeons"] = WiringDungeon.dungeons_save(self)
	return out


func restore(saved) -> void:
	clear()
	if not (saved is Dictionary):
		return
	_carts_saved = saved.get("carts", []) if saved.get("carts") is Array else []
	var flat = saved.get("cables", [])
	if flat is Array:
		for i in range(0, flat.size() - 2, 3):
			place_cable(Vector3i(int(flat[i]), int(flat[i + 1]), int(flat[i + 2])), true)
	var pflat = saved.get("pipes", [])
	if pflat is Array:
		for i in range(0, pflat.size() - 2, 3):
			place_cable(Vector3i(int(pflat[i]), int(pflat[i + 1]), int(pflat[i + 2])), true, true)
	var lflat = saved.get("leaks", [])
	if lflat is Array:
		for i in range(0, lflat.size() - 2, 3):
			leaks[Vector3i(int(lflat[i]), int(lflat[i + 1]), int(lflat[i + 2]))] = {}
	# Wire bricks as saved (the ground may not be laid yet; the next check
	# over them sets them right).
	var wflat = saved.get("wires", [])
	if wflat is Array:
		for i in range(0, wflat.size() - 2, 3):
			var wk := Vector3i(int(wflat[i]), int(wflat[i + 1]), int(wflat[i + 2]))
			wires[wk] = true
			_changed_cells.append(wk)
	var bflat = saved.get("pipe_bricks", [])
	if bflat is Array:
		for i in range(0, bflat.size() - 2, 3):
			pipes[Vector3i(int(bflat[i]), int(bflat[i + 1]), int(bflat[i + 2]))] = true
	# The puzzle sites before their parts: the parts are sealed by them.
	PuzzleSites.restore(self, saved.get("puzzles", []))
	WiringDungeon.restore(self, saved.get("rooms", []))
	WiringDungeon.dungeons_restore(self, saved.get("dungeons", []))
	var devs = saved.get("devices", {})
	if devs is Dictionary:
		for k in devs:
			var p := str(k).split(",")
			var e = devs[k]
			if p.size() != 3 or not (e is Dictionary):
				continue
			var at := Vector3i(int(p[0]), int(p[1]), int(p[2]))
			if place_device(at, StringName(str(e.get("item", ""))),
					bool(e.get("on", false)), true, int(e.get("facing", 0)), int(e.get("setting", -1))):
				WiringTraps.restore_extra(devices[at], e)
				WiringLogic.restore_extra(devices[at], e)
				WiringKeys.restore_extra(devices[at], e)
				WiringSense.restore_extra(devices[at], e)
				Kinetics.restore_extra(devices[at], e)
				WiringPortal.restore_extra(self, devices[at], e)
				if WiringSecret.is_secret(devices[at].item):
					WiringSecret.restore_extra(devices[at], e)
					_show_device(at)
				if e.has("load"):
					devices[at]["load"] = int(e.load)
				if e.has("raised"):
					devices[at]["raised"] = int(e.raised)
					devices[at].on = int(e.raised) > 0
				if e.has("turns"):
					devices[at]["turns"] = int(e.turns)
					devices[at]["swung"] = int(e.get("swung", 0))
					devices[at]["prev"] = int(e.get("prev", 0))
					_show_device(at)
				PuzzleSites.restore_extra(self, at, devices[at], e)
				if e.get("program") is Array:
					set_program(at, e.program)
	# Loading is not a change: no observer fires for it.
	for c in devices:
		if str(DEVICES[devices[c].item].kind) == "observer":
			devices[c].timer = 0
	if not sites.is_empty():
		PuzzleSites.reseal(self)
	tick()
