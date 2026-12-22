class_name WiringGuide
extends RefCounted
## The wiring guide (the inventory screen's Wiring tab, beside Farming): how
## wiring works, then every wiring part by what it does -- its icon, what the
## item says, and a tip where one helps -- then traps to build. The parts'
## own lines come from the item catalog (content/base/data/items/wiring.json),
## so the guide and the items never say different things. Docs/MineWiring.md.

const HOW := [
	"1  GET THE PARTS: WIRE ORE (copper-red veins in stone) smelts in a furnace into 16 wire. Every part is made from wire with stone, wood, glass or ingots -- most at a workbench (lever, button and pressure tile by hand); the recipe book shows them. Glass is smelted sand. In creative: E > the Creative tab.",
	"2  WIRE: right-click the top of the ground to lay a wire tile. Wires that touch -- side by side, or up or down a step of one brick -- are ONE circuit, and the whole circuit is on or off at once. There is no fading over distance and no need for repeaters.",
	"3  POWER: a part that gives power (a lever, a button, a sensor...) powers the wires and the parts right beside it. A part that uses power (a lamp, a door, a shooter...) works while a powered wire or part touches it. Parts never join circuits: two runs on either side of a lamp stay two circuits.",
	"4  LEVELS: power is a level from 0 to 15. Switches give 15; the light and fluid sensors give a level in between. Anything above 0 counts as on.",
	"5  FACING: some parts face a way (an arrow, a lens, a mouth). They are placed facing AWAY from you, so stand behind where they should point. Gates take their inputs at the back, left and right, and give their output only out of the front.",
	"6  THE WRENCH: hold it and every wire shows through walls; look at a wire or part to read its level, inputs and output. Right-click a facing part to turn it a quarter; shift + right-click any part to take it back. With a wire or a part in your hand, the part you look at says its name.",
	"7  TIME: the wiring works in ticks, ten a second. A gate takes one tick; a delay 1-10; a sequencer runs a program of ticks.",
	"8  BREAKING: left-click a wire or part to take it. A shot cuts a wire or breaks a part, a grenade clears what is round it, and a part whose ground is dug out breaks -- so every trap can be disarmed by shooting its wire.",
	"9  WATER PRESSURE: pipes are a second kind of circuit that never joins a wire. An intake under water you gathered gives them pressure (0-15, one a brick of water over it); a valve joins two pipe runs while it is powered; a pressure sensor turns pressure back into a wire level; an outlet lets the gathered water out, a jet blasts with it, and a shot pipe leaks. Still lava works the same, slower.",
]

## The groups of the page, in order: [title, ids].
const GROUPS := [
	["Wire and tools", [&"cable", &"wire_brick", &"wrench"]],
	["Switches", [&"lever", &"button", &"pressure_tile", &"trip_hook"]],
	["Sensors", [&"motion_sensor", &"light_sensor", &"fluid_sensor", &"observer", &"weight_plate", &"sound_sensor"]],
	["Logic", [&"not_gate", &"and_gate", &"or_gate", &"xor_gate", &"latch", &"delay", &"pulse", &"counter", &"comparator", &"sequencer", &"toggle", &"dice_brick", &"timer_brick"]],
	["Keys and detectors", [&"keyhole", &"key_red", &"item_detector"]],
	["Secrets", [&"false_wall", &"hidden_button"]],
	["Shows and opens", [&"lamp", &"number_display", &"door", &"trapdoor", &"gate_tile"]],
	["Moves bricks", [&"piston", &"sticky_piston", &"turntable", &"winch", &"release_brick"]],
	["Lays and breaks", [&"placer", &"breaker"]],
	["Shafts and cogs", [&"shaft", &"cog", &"large_cog", &"gearbox", &"hand_crank", &"motor", &"clutch", &"gearshift", &"speedometer"]],
	["Machines", [&"water_wheel", &"fan", &"millstone", &"mechanical_press", &"mechanical_drill", &"mechanical_saw", &"stress_gauge"]],
	["Moving things", [&"belt", &"belt_slope", &"windmill", &"mechanical_bearing", &"hinge_bearing", &"rope_pulley", &"mechanical_pump"]],
	["Traps", [&"dispenser", &"arrow", &"dropper", &"alarm", &"spike_strip", &"crumble_tile", &"spring_tile", &"charge_brick", &"blade", &"turret", &"smoke_vent", &"boulder", &"glue_tile", &"ice_tile", &"primed_grenade", &"bow"]],
	["Light beams", [&"laser", &"mirror", &"laser_receiver"]],
	["Teleporters", [&"portal", &"teleport_pad"]],
	["Minecarts", [&"rail", &"minecart", &"booster_rail", &"switch_rail", &"detector_rail", &"stop_rail", &"chest_minecart"]],
	["Wireless", [&"wire_transmitter", &"wire_receiver"]],
	["Water pressure", [&"pipe", &"pipe_brick", &"intake", &"hose_reel", &"pump", &"valve", &"pressure_sensor", &"hydraulic_piston", &"outlet", &"water_jet", &"float_brick", &"pipe_straight", &"pipe_elbow", &"pipe_tee"]],
	["Generated traps", [&"trap_stone"]],
	["Puzzles", [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"slide_piece", &"slide_piece_long", &"slide_key", &"push_block", &"sokoban_crate", &"knight_tile", &"jam_crate", &"jam_crate_long", &"sluice_wheel", &"water_gauge", &"reset_lever", &"hint_stone", &"statue", &"jug", &"note_brick", &"stone_plinth", &"roll_ball", &"locked_chest"]],
]

## A line more for the parts that need one.
const TIPS := {
	&"cable": "Lay a run up a placed block: a wire climbs or drops one brick at a time.",
	&"wire_brick": "Build it into a wall or a floor to hide a circuit; it is still a brick a shot can break.",
	&"lever": "The simplest switch: on until you turn it off.",
	&"pressure_tile": "Creatures press it too -- a zombie walking in springs your trap.",
	&"trip_hook": "Put the string across a corridor at shin height; creatures cross it too.",
	&"motion_sensor": "It sees only in front, 3 studs wide: walk round its box and it never knows.",
	&"light_sensor": "As a night sensor beside a lamp: a light that comes on at dusk.",
	&"fluid_sensor": "At the bottom of a room, wired to its doors: they shut as it floods.",
	&"observer": "Point it at a wall: when someone digs through, it fires.",
	&"not_gate": "Feed its back from its own front and it flickers: a clock.",
	&"or_gate": "Use one where two circuits must not join: power goes through it one way only.",
	&"counter": "Right side: reset. Three people over a bridge? Let the third one fall.",
	&"comparator": "Behind a light sensor set to 12: a door that opens only in full daylight. Behind a fluid sensor set to 10: an alarm only when the room is two tiles deep.",
	&"keyhole": "A door wired to a keyhole opens only while its key is in. Hide the key in a chest across the dungeon -- or behind a puzzle.",
	&"key_red": "Eight colours (red, blue, yellow, green, white, black, orange, purple), each fits the keyhole of its colour.",
	&"item_detector": "An altar: a chest with a detector set to a gold ingot under it, wired to the vault door. Take the gold back and the door shuts.",
	&"false_wall": "Two false walls stacked in a doorway, the wall round them the same stone: a room nobody finds. Or a false floor over a pit.",
	&"hidden_button": "One brick of a long wall, wired to a piston door or a false-floor trapdoor. Nothing marks it -- leave a clue somewhere.",
	&"blade": "In a narrow corridor on a clock: run through between its swings. Pistons and winches hurt too now -- a ceiling lowered on a winch crushes whoever is under it.",
	&"weight_plate": "Behind a comparator set to 10: it opens only for two -- or for one player and a block. Put the idol on it and take it off at your peril.",
	&"sound_sensor": "Wired to an alarm in a vault: walk, do not run, and do not shoot. A motion sensor set to creatures only beside it lets the zombies past.",
	&"turret": "Set to creatures only and loaded with arrows, a turret by the door guards a base at night. A wall, or smoke, between you and it and it cannot see you.",
	&"laser": "A beam across a doorway into a receiver, a NOT gate after it: the trap fires the moment someone steps through.",
	&"mirror": "A light puzzle: a laser, a receiver round a corner, and mirrors to turn -- the wrench is not needed, right-click flips them.",
	&"laser_receiver": "Through glass: a beam behind a window still reaches it. Bricks, parts and bodies stop it.",
	&"float_brick": "A lift worked by water: float bricks in a shaft, a floor on them, an outlet to fill the shaft and a valve to drain it. A drowned room's floor that floats up to the hidden door near its ceiling.",
	&"smoke_vent": "Blind a turret's line on a button of your own -- or fill a corridor with smoke as the spikes come up, so nobody sees which floor tiles are safe.",
	&"boulder": "At the top of a sloping corridor on a release brick, a trip string at the bottom: run. Its first roll is the way it faces.",
	&"glue_tile": "In front of a blade or a crusher: nobody gets through fast. A strip of it holds the zombies back while you shoot.",
	&"ice_tile": "An ice floor that slopes toward spikes, or a pit at the end of an icy corridor: easy to step on, hard to stop.",
	&"pipe_straight": "Plain pipe joins every pipe beside it; pieces join only where they are open. Lay a grid of pieces between a cistern's pipe and an outlet, turned wrong: a puzzle to turn right.",
	&"pipe_elbow": "Two elbows and a straight make a U: water pressure can go round a wall and back.",
	&"pipe_tee": "One tee feeds two outlets -- or splits a cistern's pressure to a ram and a sensor.",
	&"primed_grenade": "A dropper of primed grenades over a doorway, a pressure tile under it: the grenade chute.",
	&"bow": "Shoot the trip strings and pressure tiles of a trap from a distance -- or the charge brick in a wall.",
	&"portal": "Three or more on one channel go round in a ring, in the order you laid them: a one-way loop of rooms. Far away is fine: the trip waits for the far side to load behind the portal's veil.",
	&"teleport_pad": "Hide one under a false floor tile -- or wire it to a keyhole: the way out only opens with the key.",
	&"rail": "A rail ends where nothing joins it: a cart stops there. Two rails at right angles make a corner.",
	&"minecart": "Ride it through a mine: W to roll on, S to brake. A cart left standing is pushed by anyone walking into it.",
	&"booster_rail": "A few in a row on a lever: a launch. On a hill, powered boosters carry a cart up what it could not climb.",
	&"switch_rail": "A lever beside it chooses the line. Wired to a detector rail before it, the cart sends itself.",
	&"detector_rail": "Before a stop rail, through a delay to the stop: carts wait a moment at the station and go on by themselves.",
	&"stop_rail": "Its lever: the station's departure. A button gives a short pulse: just long enough to let one cart go.",
	&"chest_minecart": "A stop rail and an item detector at the station: the cart waits until it is loaded with what the detector wants, then goes.",
	&"toggle": "Behind a button: press once, the door opens; press again, it shuts.",
	&"dice_brick": "A row of trapdoors on dice: nobody knows which floor drops. Coin mode behind a NOT gate: a door that is open half the time.",
	&"timer_brick": "Wire the puzzle's answer to its right side: solved in time, the timer stops and the room never floods.",
	&"sequencer": "A turn-on while it runs is ignored; the wrench shows its program.",
	&"number_display": "Put it beside a light or fluid sensor to see the level.",
	&"door": "Open by hand AND by power: a hidden switch can lock a player out.",
	&"gate_tile": "A row of them is a bridge that vanishes; a gate tile with nothing holding it falls.",
	&"piston": "It moves blocks you placed (and loose sand or gravel), never the world's own ground. Whatever stands on what it pushes rides along.",
	&"turntable": "Swing mode, a wall section on it, a hidden lever: a revolving secret door. Step mode on a clock: a turning bridge.",
	&"shaft": "A line of shafts carries a turn as far as you like: a motor at one end, what it turns at the other. Look down while placing to stand one up.",
	&"cog": "Two cogs side by side turn opposite ways. Count them along a row to know which way the last one turns.",
	&"large_cog": "Stand it up and it is a turning floor: whoever stands on it is carried round. A small cog a diagonal away turns twice as fast.",
	&"gearbox": "Turns a line of shafts round a corner, or splits one into several.",
	&"hand_crank": "A crank at the bottom of a lift's shaft: no wiring needed, just keep turning.",
	&"motor": "A lever beside a motor is an on switch for the whole machine. Two motors that disagree jam it.",
	&"clutch": "A clutch on a lever stops one branch of a machine while the rest runs on.",
	&"gearshift": "A sequencer beside a gearshift runs a machine back and forth by itself.",
	&"speedometer": "A comparator on a speedometer: a door that opens only while the wheel turns fast.",
	&"water_wheel": "Put it beside a waterfall, or over a stream: the side the water runs past says which way it turns. Two falls on opposite sides going the same way round add up.",
	&"fan": "Stand one up under a shaft of air: a lift. Turned round (a gearshift), it pulls the other way.",
	&"millstone": "A dropper over a millstone feeds it; ore ground to dust smelts to two ingots a brick.",
	&"mechanical_press": "Heavy: a hand crank cannot drive one fast for long. Watch a stress gauge.",
	&"mechanical_drill": "On a piston, it bites the next brick at each step: a tunnel borer.",
	&"mechanical_saw": "Facing a tree trunk, it fells it a brick at a time and leaves the stone round it.",
	&"belt": "A belt into a millstone or a chest: drop ore on its far end and it walks in. Two belts end to end run as one.",
	&"windmill": "Up on a tower, clear of everything for 2 studs round: free turning with no water and no power. Higher over the sea, faster. Build sails of bricks on its front for more strength.",
	&"belt_slope": "Three sloped belts climb a course. Put a flat belt at the top and bottom to carry ore up to a millstone on a ledge.",
	&"hinge_bearing": "A drawbridge: a deck of two lapped courses on its front, a motor behind and a gearshift on a lever. Lever off it comes down, on it goes up.",
	&"mechanical_bearing": "A clutch under a bearing stops a turning bridge exactly at a quarter; a gearshift sends it back.",
	&"rope_pulley": "Turn it with a hand crank to lower a cage; a gearshift on a lever's power brings it back up.",
	&"mechanical_pump": "A water wheel on a stream turning a pump: a hydraulic piston that runs without any wire.",
	&"stress_gauge": "A comparator on a stress gauge: a lamp that warns before the machine stops, overstressed.",
	&"winch": "A portcullis: a row of bars hung from a top bar, the winch over the gateway hooked to it, a lever inside. The bars lift off the floor; the world's own ground is never pulled up with them.",
	&"placer": "Behind a doorway, facing into it, on a pressure tile past the door: a wall that seals behind whoever walks in. Fill it with sand and it falls into the gap.",
	&"breaker": "On a clock it eats one brick a pulse. Right-click for a reach of 2: standing on a brick in front of a piston, it clears the way for that brick too, so the piston can push both into the hole.",
	&"release_brick": "Hold a bridge or a roof up on release bricks: power them and the real collapse drops it. One course of bricks alone is not joined sideways -- build two lapped courses so the rest holds until you let go.",
	&"dispenser": "Weapons do damage (arrows, a gun's rounds, grenades); anything else lands as an item a few metres out. A gun stays in it and reloads by itself.",
	&"dropper": "The quiet one: it only ever drops a pickup.",
	&"spike_strip": "A corridor floor of spike strips on a clock: up, down, up -- time your run. On a motion sensor: they rise as someone comes.",
	&"crumble_tile": "A bridge of crumble tiles over a pit: run, do not stop. Lay ordinary bricks among them and only the wrong ones fall.",
	&"spring_tile": "Up and forward at the edge of a gap: a jump pad. Under a low ceiling: someone gets hurt.",
	&"charge_brick": "A tunnel's worth of rock gone with one lever: a row of charges in the wall, the first one wired. Keep your distance -- and do not shoot one you are standing by.",
	&"alarm": "Wire it to an observer or a motion sensor: dig into the vault and the zombies come.",
	&"intake": "Only water you gathered has pressure: a cistern up a hill is a charge you can see -- and shoot the dam, and it is gone.",
	&"valve": "Wired to a pressure tile: step on it and the pipes behind it fill.",
	&"pressure_sensor": "Behind a comparator: an alarm when the cistern runs low, or a door that opens only once the tank is full.",
	&"pipe_brick": "Take a pipe out of a cistern: lay pipe bricks into its wall at the intake's level. A shot that breaks one leaks.",
	&"hose_reel": "No pipe through the wall needed: set it on a cistern's rim facing in, and its hose reads the water from the bottom.",
	&"pump": "A bucket of water in a pit beside it is enough: the pump gives 15 while its lever is on.",
	&"hydraulic_piston": "A cistern 15 bricks deep pushes 15 bricks -- shared by every hydraulic piston on its pipes: three rams of 5 use it all. Drain it (or shoot its pipe) and they all come in.",
	&"outlet": "A cistern up a hill, a valve on a pressure tile, outlets in the ceiling: the room floods with exactly the cistern's water. A shot pipe leaks the same way.",
	&"water_jet": "Facing across a bridge, on a motion sensor and a pump: whoever crosses is blown off. Facing up: a fountain that throws you up a ledge.",
	&"wire_transmitter": "Same two antenna colours = same channel. Use it to fire a trap far away with no wire to follow.",
	&"solve_brick": "Set a wire receiver to its channel beside a door, a gate tile or a dropper: that is what the puzzle opens. It is sealed with the puzzle, and from then on only the puzzle opens it -- no lever or wire of yours. The wrench's right-click lays the next kind of puzzle. An aqueduct: right-click a tile's bricks to turn it (shift: the other way).",
	&"puzzle_plate": "Puzzles made of plates: light them all, light each once in a line, step them in the tablet's order, play back the tune, hold them all down with blocks, or weigh them to the tablet's number.",
	&"slide_key": "The parking puzzle: slide the other bricks out of the way until the key can slide out of the gap in the frame. A brick always slides as far as it can go.",
	&"reset_lever": "Stuck? Pull it: the puzzle starts again. Walk away from a half-done puzzle and it sets itself back after a minute.",
	&"statue": "Chess puzzles: walk the knight to the gold square, or place the queens so none attacks another. Idols: turn each to face the tablet with its symbol.",
	&"jug": "On a weight plate it weighs what it holds: empty 1, half water 5, full water 9, half sand 8, full sand 15 -- you weigh 7. With a comparator: a lock of weights.",
	&"note_brick": "A doorbell on a pressure tile, an alarm on a lever: one note when the power comes, a buzz while it stays.",
	&"push_block": "Push one onto a plate or a pressure tile and it stays pressed -- with no one standing there.",
	&"sokoban_crate": "Crate puzzles: push every crate onto a gold square. Only from right behind, never pulled -- think before you push one into a corner (or use the reset lever).",
	&"knight_tile": "Remember the way: the marked tiles, 1 to the end, are safe. Step off the start and the marks fade -- every other tile drops open. Fall in and climb out by the entrance: the marks show again.",
	&"hint_stone": "Stuck? Right-click the hint stone beside the puzzle: first how it works, then a tip, then the next step marked in gold on the puzzle. Later hints wait for time spent at the puzzle or a few wrong moves; in a temple each step costs its chest a stack.",
	&"stone_plinth": "Stacking stones: move the stones one at a time between the three plinths -- never a bigger one on a smaller -- until all stand on the gold plinth.",
	&"roll_ball": "Roll the ball: right-click it and it rolls away from you until something stops it. Steer it into the gold hole; the blocks are your brakes.",
	&"jam_crate": "Crate jam: you are the key. Push a crate a square from behind one of its ends, never pulled, and open a way on foot to the gold square by the far gap -- then walk out.",
	&"jam_crate_long": "A long jam crate: three squares, pushed a square at a time from behind one of its ends.",
	&"sluice_wheel": "Water levels: each wheel runs a sluice until the water stops by itself -- you cannot stop it part way. Watch the gauges and the gold marks; the order of the runs is the puzzle.",
	&"water_gauge": "Reads a tank of a water-levels room: courses of water, of how many, and its gold mark.",
	&"dial": "Every dial of a puzzle has a coloured symbol on top; the clue tablets name the symbols.",
	&"locked_chest": "Put it beside a wire receiver on a solve brick's channel: the treasure of a puzzle.",
}

## Traps to build, from the parts above.
const TRAPS := [
	"ARROW WALL: a motion sensor facing the corridor, shooters loaded with arrows beside it facing the same way. Disarm: shoot the sensor, or walk round its box.",
	"COLLAPSING BRIDGE: a bridge two courses thick resting on release bricks at both ends; a trip string or pressure tile before it, wired to every release brick (a wire round the gap reaches the far ones). Disarm: cut the wire, jump.",
	"CAVE-IN: release bricks in a cave roof (with rock above them), a trip string across the cave. The real collapse brings the rock down.",
	"GRENADE NEST: a shooter loaded with grenades aimed at a doorway, a pressure tile inside it. Add a delay so the grenade lands after the player is in.",
	"VAULT ALARM: observers facing the vault walls, all wired to an alarm through a pulse (20 ticks) so the siren is heard. Digging in calls every zombie near.",
	"FLOOD ROOM: a pressure tile inside the room -> a NOT gate -> the door, so stepping in shuts it; the same tile -> a shooter loaded with a water or lava bucket over the room. A fluid sensor at the bottom can open the door again when it is full.",
	"LAMP LURE: a night sensor turning on lamps over a path of pressure tiles at dusk.",
	"SEALED BEHIND: a pressure tile just inside a doorway -> a delay of 5 -> placers in the wall beside the doorway, facing into it and loaded with stone. Whoever walks in is bricked in. Disarm: shoot the wire, or break the wall.",
	"BORE STEP: a breaker with a reach of 2 standing on a brick in front of a piston, both on one sequencer: breaker on (it bites two bricks deep in front), then piston out -- the brick and the breaker step into the hole. One step a piston: a piston does not follow what it pushed.",
	"RISING ROOM: a pressure tile inside the room -> a NOT gate -> the door (it shuts behind you) and -> a timer brick of 60 s -> a latch (set) -> a valve on a cistern's pipe, outlets in the ceiling. Wire the room's puzzle (a lever, a solve brick's channel) to the timer's right side: solve it in time and the water never comes.",
	"KEY VAULT: a door wired to a keyhole brick; the key in a chest at the far end of the dungeon, guarded by the traps between. A second keyhole of another colour on an AND gate: two keys, two players.",
	"SPIKE CORRIDOR: spike strips down a corridor, every other one on a NOT gate, both rows on one lever or a clock: one row is always up. A motion sensor at the far end turns the clock on.",
	"CRUMBLING BRIDGE: a walkway of crumble tiles over a pit, held at both ends by the ground; a spring tile at the near end for the bold.",
	"BLAST DOOR: charge bricks in a wall, wired to a keyhole on the far side -- the only way in is to blow it, so the key must be found first. Or a pressure tile in a corridor -> a delay -> charges in its ceiling: a cave-in that buries the way back.",
	"CRUSHER HALL: a ceiling of placed bricks hung on winches over a corridor, a pressure tile in the middle, a delay: it comes down on whoever stops. Swinging blades in the walls for those who run.",
	"THE SCALES: two weight plates either side of a comparator (side mode) on a door: it opens while the left weighs at least the right. Two players, a block, a pile of items -- balance them.",
	"GUARD POST: a turret set to players only on a pillar over a vault's floor, powered by a pressure tile at the door through a delay, so it wakes when someone is already inside.",
	"LASER HALL: lasers across a corridor at shin and chest height, each into a receiver, the receivers through NOT gates and an OR gate to the alarm and the shooters. Mirrors bounce one beam through the room twice.",
	"THE RISING FLOOR: float bricks under a room's floor, outlets in its walls on a pressure tile: as the water comes in the floor lifts the intruders toward spikes in the ceiling.",
	"SMOKE AND SPIKES: a pressure tile at a corridor's mouth -> smoke vents in its walls and, through a delay, the spike strips on its floor; the turret at the far end waits for the smoke to thin.",
	"THE TEMPLE RUN: a boulder at the top of a long sloping corridor, resting on a release brick; a weight plate under the idol at the bottom, through a NOT gate to the release brick. Take the idol, and run.",
	"THE SLIDE: an icy corridor down to a pit of spike strips, crumble tiles at its top so there is no going back.",
	"PIPE PUZZLE: a cistern's pipe on one side of a 4 x 4 grid of turned pipe pieces, a pipe to a pressure sensor and a door on the other. Right-click the pieces until the water's pressure reaches it.",
	"GRENADE CHUTE: a dropper loaded with primed grenades in the ceiling over a corridor, a trip string across it two studs before: the grenade lands where they will be.",
	"THE WRONG DOOR: three portals on one channel round a hall; two lead to the next room, the third (laid last) to a sealed cell with spike strips. The ring's order is the puzzle.",
	"THE LAST RIDE: rails into a dark tunnel that ends at a pit: a cart pushed in rolls to the edge and stops -- lay a crumble tile under the last rail.",
	"THE WRONG TURN: a switch rail before a fork, one line to the exit, the other off a cliff edge into a pit -- wired to a detector rail the cart passes, through a counter: the third cart goes the wrong way.",
	"THE THIRD STEP: a pressure tile -> a counter set to 3 -> a trapdoor just past the tile: the third time someone steps on it, the floor drops.",
]


static func _item_name(id: StringName) -> String:
	return str(ItemCatalog.get_def(id).get("name", String(id)))


## The lines for one part: its name, what the item says, and its tip.
static func part_text(id: StringName) -> String:
	var d := ItemCatalog.get_def(id)
	var lines := PackedStringArray()
	lines.append(_item_name(id).to_upper())
	var desc := str(d.get("description", ""))
	if desc != "":
		lines.append(desc)
	if TIPS.has(id):
		lines.append("Tip   " + str(TIPS[id]))
	return "\n".join(lines)


## Every part the guide lists (probes: each must be an item).
static func part_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for g in GROUPS:
		for id in g[1]:
			out.append(id)
	return out


## The group a part is in ("Logic", "Sensors"...), or "": its tooltip says it.
static func group_of(id: StringName) -> String:
	for g in GROUPS:
		if (g[1] as Array).has(id):
			return str(g[0])
	return ""


## The whole page: the how-to, then each group with a row per part (its icon
## beside its lines), then traps to build. `make_slot` (id, count) -> a Control
## showing an item.
static func build(make_slot: Callable) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	var how := Label.new()
	how.text = "\n".join(HOW)
	MenuFit.fit_label(how, true)
	v.add_child(how)
	for g in GROUPS:
		v.add_child(HSeparator.new())
		var head := Label.new()
		head.text = str(g[0]).to_upper()
		head.add_theme_font_size_override("font_size", 18)
		v.add_child(head)
		for id in g[1]:
			if not ItemCatalog.has(id):
				continue
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 12)
			row.add_child(make_slot.call(id, 1))
			var l := Label.new()
			l.text = part_text(id)
			MenuFit.fit_label(l, true)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(l)
			v.add_child(row)
	v.add_child(HSeparator.new())
	var th := Label.new()
	th.text = "TRAPS TO BUILD"
	th.add_theme_font_size_override("font_size", 18)
	v.add_child(th)
	var traps := Label.new()
	traps.text = "\n\n".join(TRAPS)
	MenuFit.fit_label(traps, true)
	v.add_child(traps)
	return v
