# `scripts/td/` — lane-based tower-defense module

A Dungeon-Defenders-style defense layer: authored routes, waves that walk them, things
they attack, barricades that stop them. Built module-first, game-second — nothing in here
mentions ghosts, guns, or this project's combat system.

Design spec and the reasoning behind the locked decisions:
`res://Docs/Ghosts/DEFENSE_LANES_SPEC.md`.

## Two layers

**Lane layer — routing.** Where things walk.

| Class | Kind | What |
|---|---|---|
| `LaneGraph` | GDExtension `Resource` | nodes + edges, a smoothed `Curve3D` per edge, the query API. `swarmcore/src/lane_graph.{h,cpp}` |
| `LaneWalker` | `RefCounted` | the follow rule, pure math over a graph. No scene, no node, no engine tick |
| `LaneView` | `Node3D` | ribbon, direction chevrons, node balls |
| `LaneAuthor` | `Node3D` | in-game marker placement, `.tres` save/load, validation |

**Defense layer — the game structure on top.**

| Class | Kind | What |
|---|---|---|
| `TDField` | `Node3D` | the hub: holds the graph and the live registries |
| `TDDamageable` | `Node3D` | health, with an optional delegate seam |
| `TDObjective` | `TDDamageable` | what the waves are trying to destroy |
| `TDBlocker` | `TDDamageable` | a barricade standing on the lanes |
| `TDTurret` | `TDBlocker` | a tower: stands on a lane, blocks it, shoots what comes |
| `LaneAgent` | `Node3D` | component: walks its parent body down a lane, attacks what it meets |
| `TDSpawner` | `Node3D` | feeds a doorway; builds bodies through an injected factory |
| `TDBuilder` | `Node` | the build phase: catalog, currency, placement rules, refunds |
| `TDThreat` | `Node` | forecast and breach detection: what is about to break, what is already through |
| `TDStasis` | `Node3D` | a time bubble — the bought build phase, and the player's panic slow |
| `TDRepair` | `Node` | between-round repair, rationed by tokens |
| `TDHordeBridge` | `Node` | keeps a C++ lane horde and this module's game state in agreement |
| `SpawnEntry` | `Resource` | one enemy kind inside a wave: how many, "about that many", host options |
| `SpawnGroup` | `Resource` | one WAVE: which gates, when it starts, cadence, and its entries |
| `WaveSpec` | `Resource` | one round: a build phase and a list of waves |
| `TDWaveDirector` | `Node` | runs the night: build → release → clear → next |
| `WaveConfigMenu` | `Control` | in-game editor: map, round list, per-gate tab |
| `TDLevelIO` | `RefCounted` | the lanes + the night, written into the `level.json` a map IS |
| `LaneMapView` | `Control` | the level from above — lanes, doors, objectives; click to pick one |

**Open layer — a defense with no authored route.** Optional; a lane-only level never loads it.

| Class | Kind | What |
|---|---|---|
| `TDFlowField` | `RefCounted` | a grid of "how far to the goal, and which way is downhill" |
| `TDFunnel` | `Node3D` | one buildable rectangle: solves what route the player's walls just made |
| `TDRouteNet` | `Node` | keeps a `LaneGraph` equal to the authored skeleton + every funnel's answer |
| `TDFlowAgent` | `Node3D` | component: walks a body across open ground, then hands it to a `LaneAgent` |
| `TDSnap` | `RefCounted` | barricades that click together end-to-end and at corners, without a grid |

**Towers upgrade in a straight line.** `TDBlocker.level` / `max_level`, priced per step by the
catalog entry (`add_entry(..., upgrades: PackedFloat32Array)`) and bought with
`TDBuilder.upgrade(item)`. No branches: an action game cannot afford a pop-up mid-wave, so it is
one key on the thing you are looking at.

The module moves the number and takes the money; **what a level MEANS is
`TDBuilder.upgrade_sink`** — a `Callable(item, level)` — because a level-3 rivet gun's stats are
content. The price is added to the item's `td_cost`, so every existing refund path pays back a
share of the upgrades too rather than of the base price.

`show_level_badge` floats the level over the tower as a `Label3D` (level 1 shows nothing). Kept
in the module because a level you cannot see is not a feature. **Not `fixed_size`** — that pins
the glyph to a constant screen size, so it fills the view, hides the tower it labels, and makes
every badge on the map the same size regardless of distance.

**Rounds are data.** `TDSpawner` answers "how do I feed one doorway"; `TDWaveDirector` answers
"what is a night made of". They are separate because a level with one endless entrance needs
no rounds at all, and because keeping the timing of one stream out of the structure of a night
is what makes both testable.

Every quantity on a `SpawnGroup` is a **range, and a range whose max is not above its min is a
fixed number** — `count = (12, 12)` is exactly twelve, `(8, 14)` is random. There is no "is
random" flag to fall out of sync with the values it guards, and no second code path for the
fixed case. A round is a list of groups rather than one count and one door so that a wave is a
*shape*: eight down the north lane now, twelve out of the east door ten seconds later.

### The shape a night is authored in: round → gate → wave → ghost

```gdscript
var wave := spec.add_group()                      # a WAVE
wave.door_id = &"door_north_1"                    # at a GATE
wave.trigger = SpawnGroup.Trigger.AFTER_PREVIOUS_CLEARED
wave.delay = 2.0                                  # …two seconds after the last lot died
wave.add_kind(&"melee", 8).jitter = SpawnEntry.ABOUT_JITTER      # "about eight"
wave.add_kind(&"hangman", 1).set_param(&"possess", 0.35, 1.0)    # a host option
```

**A wave's mix is a list of `SpawnEntry`, not parallel arrays.** `kinds` / `kind_weights` /
`kind_counts` still work — they are projections onto the same entries, so old saves and old
call sites keep running — but every per-kind thing beyond "how many" would have been another
array to keep the same length as the other three. An entry carries its kind, its amount, its
wobble, its share, and a `params` dictionary the module never looks inside.

**Exact or proportional is not a flag.** An entry with `amount > 0` is exact; any exact entry
makes the whole wave a roster that releases precisely what it lists. All amounts zero and the
wave is a proportional mix of `count` bodies shared out by weight. `jitter` is "about that many"
stored as the wobble it applies rather than as a bool beside a second pair of numbers, and an
approximate **one** never rolls to nothing — placing a threat is why exact amounts exist.

**Waves chain per gate.** `SpawnGroup.trigger` is `ROUND_START` (delay measured from the top of
the round — what every group did before triggers existed), `AFTER_PREVIOUS`, or
`AFTER_PREVIOUS_CLEARED`. "Previous" is the wave before it **at the same doorway**, derived from
the round's order by `WaveSpec.immediate_predecessors_of` — never a stored wave index, which is
one delete away from disagreeing with the list it numbers. A wave naming three gates waits for
the previous wave at all three and launches once. A wave whose count rolls to zero counts as a
beat that happened, or the wave behind it waits forever.

`AFTER_PREVIOUS_CLEARED` counts the previous wave's **nodes**; anything released through the
`release` seam (a horde row is not a node) needs `TDWaveDirector.group_alive_count` to answer for
it, or the next wave starts as soon as the spawner finishes.

A round ends when the field is **clear**, not when spawning stops — `TDWaveDirector.alive_count`
is a Callable so a host can define "clear" its own way.

**A group can name several doorways**, and releases its whole shape out of **each** of them —
`SpawnGroup.doors`, fanned out at launch by `TDWaveDirector` into one `TDSpawner` per door, so
nothing downstream learns that a group can have more than one entrance.

So `count` is **per door**: three doors on a group of eight is 24 bodies, and `WaveSpec`'s total
readout says so. The alternative — a total, divided — means adding an entrance quietly thins
every lane, which is the opposite of what "also send them down the east corridor" should do.

Note what the older `door_id = &""` ("any door") is and is not: **one** stream that rolls a
fresh doorway per body, so twelve bodies trickle out of random entrances. Not twelve out of
each. `door_list()` is the one call the rest of the module asks — a single door, a named set
and "any door" all come back through it.

`WaveConfigMenu` has three tabs answering three different questions: **Map** (where the gates
are and what they feed), **All rounds** (the night as a list), **Door** (one gate across every
round — the transpose, the question a defender actually asks, and where a night is authored).
Both editing tabs build their wave panels with the same function against the same objects, so
there is nothing to sync between them.

**One wave, several gates.** They are **listed under the wave**, one row each with an `x`, above
a `+ Gate ▾` popup and one-click `All gates` / `Any gate`. So a round reads straight down —
round, wave, gates, ghosts — and the header says the total (`3 gates (24 bodies)`) because
`count` is **per gate** and reading only the amounts budgets a third of what arrives.

The set used to live entirely inside that popup, on a `MenuButton` that draws no arrow of its
own: a wave's entrances were invisible until you clicked something that did not look clickable.
A feature you cannot see is a feature nobody has.

On the Door tab a shared wave is flagged — *"shared wave — also out of door_east, door_west"* —
because that tab's whole promise is "this is what comes out of THIS gate", and a wave you edit
here that also feeds two others breaks that promise while looking identical to one that does not.

**Ghosts are added from a dropdown, never listed with a zero beside them.** Every kind the host
offered used to have a permanent spin box on every wave, so a wave holding one Hangman was a row
of nine zeroes and a one. The host declares categories and per-ghost options; the menu renders
them and understands neither:

```gdscript
menu.kind_groups = [                       # one "+" dropdown each, in this order
    {"label": "Common",  "ids": [&"melee", &"thrower", &"exploder"]},
    {"label": "Special", "ids": [&"hangman", &"warden"]},
]
menu.entry_options = [                     # written into SpawnEntry.params
    {"key": "possess", "label": "possessed", "type": "percent", "default": 1.0,
     "kinds": [&"melee", &"thrower"], "suffix": "%"},
]
```

`type` is `percent` (stored 0-1, shown 0-100), `float`, `int` or `bool`; empty `kinds` means
every kind. **A value equal to the declared default is not written to the file** — a level
should record what its author changed, so retuning a default later is not silently frozen into
every map saved before the retune.

**Pacing by what is alive** (added for brick city's haunt stands, Docs/HauntRun.md 13.3; all
off by default). `early_share` > 0 pulls the time-triggered waves still waiting forward — all
by the same amount — once every spawner is done and the round is down to that share alive,
never sooner than `early_gap` after the last launch. `live_cap` holds every spawner while the
bodies alive cost that much (`body_cost`, default 1 each). `time_scale` scales the director's
and the spawners' timers (slow motion, fast forward). `launch_next()` is "send the next wave
now".

**Renaming a gate is a rewire, not a relabel.** Groups bind to doors by authored id, so a
rename must carry every group with it — including the ids inside a multi-door set, or the wave
still runs, one entrance short. `WaveConfigMenu.rewire_door(list, from, to)` is static so a
host can run the identical fix over the rounds a director is *already* running; the menu edits a
copy, and `door_renamed` is the signal that says to. Call `TDField.rebind()` after.

## The open half: routes the PLAYER draws

Everything above assumes a level author placed the routes. The other half of the genre does not:
the wave crosses open ground, and the lane it ends up walking is the one the player built out of
barricades a minute ago. That is `TDFunnel`, and what it produces is ordinary lanes — so
coverage, targeting, `TDThreat`, refunds and the C++ horde all keep working with no idea that
any of it was generated.

```gdscript
var funnel := TDFunnel.new()
funnel.size = Vector2(52.0, 34.0)          # the buildable rectangle, centred on the node
funnel.entry_ids = [&"mouth_west", &"mouth_east"]
funnel.exit_id = &"gate_mid"
field.add_child(funnel)
funnel.global_position = Vector3(0, 0, -3)

var net := TDRouteNet.new()
net.graph = graph
field.add_child(net)
net.add_node(&"mouth_west", Vector3(-13, 0, -19), LaneGraph.NODE_DOOR)
net.add_node(&"gate_mid",   Vector3(0, 0, 13))
net.add_node(&"rig",        Vector3(0, 0, 26), LaneGraph.NODE_OBJECTIVE)
net.add_leg(&"gate_mid", &"rig")           # the part that CANNOT be built on
net.add_funnel(funnel)
net.watch(builder)                          # every placement re-plans, coalesced per frame
net.rebuild()
```

**A barricade is expensive, not impassable.** Walls are priced into the flow field at
`wall_cost` instead of being made solid. Any way around a wall therefore wins, which is what
makes barricades *shape* a path — and sealing the objective off completely does not produce "no
route", it produces a route straight through the cheapest wall, which is exactly the lane the
wave should chew through. The no-path case needs no handling anywhere because it never arises.

**A wave splits only when something stands between the two ways.** Solve, trace the cheapest
route, forbid that corridor, solve again. If the second answer costs no more than
`split_tolerance` × the first **and** the straight line between them crosses a wall, the level
genuinely offers two ways in and the wave uses both — laid down as a junction, two branch edges
and a junction back, the same shape the lane layer already documents a split as.

Both halves of that test are load-bearing. Cost alone reports a split for every empty field,
because forbidding a corridor on open ground finds the same walk shifted two metres sideways at
the same length. The obstacle test alone would accept a route that is technically separate and
three times as long, and the player would be told to defend a lane nothing walks.

**Re-planning costs one ZONE, not the level.** `request_rebuild(at)` marks only the funnels whose
rectangle contains `at` and debounces by `rebuild_delay` (0.12 s), so a player laying five walls
in a second pays for one solve, and a wall dropped in the plaza never re-solves the platform on
the far side of the map. `rebuild(true)` forces the lot, for a level load or a graph swap.

Measured on the outskirts bed: **one placement 6.7 ms, a full re-plan of three zones 32.5 ms.**
Before zone scoping and the native solver those were the same number and it was several hundred
milliseconds — a visible freeze on every click, which is what the tuning below exists for.

| Dial | Why it costs what it costs |
|---|---|
| `TDFunnel.cell` | every solve is O(cells). One metre is the floor when walls sit on a two-metre grid — finer buys precision the grid makes meaningless |
| `max_branches` | each branch past the first is a whole extra Dijkstra. Two |
| `split_tolerance` | a wider tolerance accepts more candidates, so it searches longer |

The relaxation itself runs in C++ (`swarmcore/src/flow_grid.{h,cpp}`, class `FlowGrid`) — one call
with the obstacle arrays in and the cost field out. Rasterising and tracing stay in GDScript
because neither shows up in a profile, and because this keeps `td_flow_field.gd` the single
source of truth for what the grid means. **The module still runs with no extension at all**: the
GDScript solver is kept as the fallback and is what the tests exercise when `FlowGrid` is absent.

**Separate networks are separate funnels, not a mode.** Three approaches that must never merge —
two on raised platforms, one on the ground — are three `TDFunnel`s with their own rectangles and
their own floor heights (`height_band` keeps each from rasterising the barricades on the other
floors). They land in one graph as three disconnected components, which `LaneGraph` already
supports and nothing else has to be told about.

**The whole graph is rebuilt on every change, not patched.** `LaneGraph.remove_edge` renumbers,
and edge indices are held by every walking body, every blocker's coverage list and `TDThreat`'s
forecast; patching one funnel would mean fixing all three from outside, and one missed fixup
leaves a wave following an edge that now belongs to somebody else. A rebuild is a few hundred
microseconds and happens when a wall is placed, not per frame. `TDField.rebind()` is called for
you.

### Crossing open ground, and the handover

```gdscript
var walk := TDFlowAgent.new()
walk.flow = open_field          # a TDFlowField whose goals are the funnel's mouths
walk.lane_agent = agent         # attached but NOT launched
walk.funnels = [mid_funnel]
body.add_child(walk)
```

`TDFlowAgent` is a component beside `LaneAgent`, not a mode inside it: the follow rule this
module rests on is a PROJECTION onto a curve, and none of it means anything without a curve.
When the body crosses into a funnel the flow agent stands down and `launch_nearest` takes over.

Launching at the handover rather than at spawn is the point — the lanes inside a funnel do not
exist until the player has built something, and a body launched at the far side of the map would
bind to whatever the routes looked like when it set off.

A C++ horde crosses the same boundary through `TDHordeBridge.convert_in_funnel(funnel)`, which
is `SwarmCore.lane_convert_in_box` — one pass over the pool inside the tick. Call it **every**
frame: a body that reaches the mouth on a frame you skipped walks into the defense as a free
agent, straight past the barricades.

### Placing: a grid for walls, free for towers

```gdscript
snap.grid_size = 2.0                    # 0 = socket snapping instead
snap.grid_origin = zone.global_position # per ZONE, not one world lattice
var spot := snap.resolve(cursor, wall_half_extents, held_yaw)
builder.place(spot["position"])
builder.aim_pending(TDSnap.facing_from_yaw(spot["yaw"]))
builder.confirm()
```

**A maze is judged on its GAPS**, so walls go on a grid: every wall is interchangeable, every gap
is a whole number of cells, and two runs built minutes apart line up. Make the piece fill its
cell (`footprint` = half the cell) and a run is seamless in any direction with no facing to
choose.

**A tower is the opposite and gets no grid.** It is placed for what it can SEE, so quantising it
moves it off the corner the player picked for nothing in return. Give walls `grid_size` and let
every other entry go through `resolve` untouched — which is the split this project's other
defense bed already has.

`grid_origin` is the ZONE's centre, not the world origin: build zones sit at different heights
and nothing lines them up, so one world lattice leaves a half cell against the edge of every
platform.

With `grid_size = 0` the older behaviour is still there: pieces carry SOCKETS derived from
`TDBlocker.footprint` — the two ends of a wall and the middle of each flank. Point near one and
it latches, aligned; point at open ground and it lands where the cursor is at a rounded-off
angle. That is the right answer for a freeform barricade and the wrong one for a maze.

`footprint` is the same number `TDFunnel` rasterises, so what snaps flush is what the pathing
sees as flush. It is separate from `radius` because they answer different questions — `radius`
is lane COVERAGE, a circle, and describing a four-metre wall as a circle either leaks at its ends
or swallows the ground beside it.

**A defense with an upstairs needs `TDBuilder.place_at_cursor_height`.** Off (the default) a
placement takes only X and Z from the cursor and keeps the height the factory built the item at,
which is right for one floor and silently wrong for two: every wall placed on a raised platform
lands at ground level under it, and the elevated funnel then reports no walls at all, so the
routes never change however much the player builds.

## Dependencies

Inside this module: `LaneGraph` (the GDExtension) and Godot. **That is all.** No autoloads,
no `HealthPool`, no `DamageSystem`, no ghost/gun/element code. Grep it — the only project
type named anywhere in `scripts/td/` is `LaneGraph`, and every other name that turns up is
inside a comment explaining why it is not referenced.

`TDHordeBridge` does not name `SwarmCore` either: it takes an `Object` and duck-types five
`lane_*` calls, which is what lets the module be tested against a sixty-line fake and lifted into
a project with no GDExtension at all.

To lift the module into another project, take `scripts/td/` plus
`swarmcore/src/lane_graph.{h,cpp}` and its two lines in `register_types.cpp`.
`swarmcore/src/flow_grid.{h,cpp}` is optional and only makes the funnel solver fast — without it
`TDFlowField` runs its own GDScript relaxation and everything still works.

**`TDTurret` extends `TDBlocker` deliberately.** In a lane-based defense a tower placed on
the route *is* a wall — that is what "place towers to block the path" means. Splitting the
two would make every tower need a barricade bolted to it to behave the way players expect.
Set `blocks = false` for fire support that lets traffic past.

## The five seams that keep it portable

**1. Spawning — `TDSpawner.factory`.** A `Callable` returning a `Node3D`. The spawner never
names a class. `configure` runs after the agent is attached, for wiring the factory cannot
do yet. `TDWaveDirector.factory` is the same seam one level up, `func(group, entry) -> Node3D`:
it is handed the wave that asked for the body **and the entry being dealt**, so the authored
amount, the kind and the host's own per-kind options all reach the host without the module
knowing what any of them mean. Enemy kinds are opaque `StringName`s throughout (`&"melee"`,
`&"boss"`), which is also what lets `WaveConfigMenu` edit a mix it cannot interpret.

The **director** deals the entries, not the host: a roster ("three melee and one Hangman") is a
property of the whole wave and cannot be answered one body at a time.

```gdscript
spawner.factory = func() -> Node3D: return my_enemy_scene.instantiate()
spawner.configure = func(body, agent) -> void: agent.attack_damage = 20.0
```

**1b. Releasing something that is not a node — `TDSpawner.release` / `TDWaveDirector.release`.**
A `Callable(at: Vector3) -> bool` (the director's takes the `SpawnGroup` too), checked *before*
the factory. Return true and no body is built and no `LaneAgent` is attached; return false and
it falls through to the ordinary node path, so one spawner drives both.

A horde is not a scene — thousands of agents belong in a C++ core as rows in a
struct-of-arrays, with no node and nothing to steer. Without this seam the only way to feed one
from an authored wave is to bypass `TDSpawner` entirely and reimplement count, cadence, warmup,
scatter and the perimeter roll a second time. The module still names nothing: it hands over a
position and is told whether that was enough.

```gdscript
director.release = func(group, at) -> bool:
    if not group.is_perimeter(): return false          # doors keep walking lanes
    core.spawn_ghost_batch(PackedVector3Array([at]), 90.0)
    return true

# REQUIRED alongside it: the field can only count nodes it registered.
director.alive_count = func() -> int:
    return field.live_agent_count() + core.get_ghost_count()
```

Forgetting `alive_count` is the trap — the round clears the instant the last node dies while
the horde is still crossing the level.

**2. Health — `TDDamageable`'s delegate.** Objectives and blockers carry a plain float pool
so the module works in a project with no combat system. But if a child node quacks like a
health pool — `apply_impact`, `is_dead`, and a `died` signal — it delegates to that instead
and never touches its own float. Duck-typed, not statically referenced: naming `HealthPool`
here would drag this project's entire combat tree into every reuse.

**3. Damage delivery — `TDTurret.damage_sink`.** A `Callable(body, amount, element_id)`
returning damage dealt. Unset, the turret duck-types `hit()` then `take_damage()`, and
otherwise just emits `fired` so a project with no combat code still gets a working turret it
can wire from the signal.

```gdscript
turret.damage_sink = func(body, amount, elem) -> float:
    return my_combat.apply(body, amount, elem)
```

**4. Time — `TDField.time_source`.** A `func(body, delta) -> float`. Every `LaneAgent` ticks
through it, so a stasis field stops a horde *advancing* rather than merely slowing its
wobble. Unset, agents run on plain frame delta.

```gdscript
field.time_source = func(b, d): return EntityTime.delta_for(b, d)
```

**5. Body ownership — `LaneAgent.suspend_when` and `drive_body`.**
`suspend_when` is a `Callable` returning true while something else owns the body. In this
project that is the vacuum beam having a ghost tethered; the agent stops steering and
rejoins the nearest lane the moment it is released. `drive_body = false` makes the agent
advisory instead: it publishes `desired_velocity` and the owner does the moving, which is
what a `CharacterBody3D` with its own `move_and_slide` wants.

## Minimum wiring

```gdscript
var field := TDField.new()
field.set_graph(load("res://levels/lanes/level_a.tres"))
add_child(field)

var rig := TDObjective.new()          # parented under the field = auto-registered
rig.lane_node_id = &"rig_main"        # must match a NODE_OBJECTIVE id in the graph
rig.max_health = 4000.0
field.add_child(rig)
rig.global_position = field.graph.node_position(field.graph.find_node_by_id("rig_main"))

var spawner := TDSpawner.new()
spawner.door_id = &"door_north_1"
spawner.factory = func() -> Node3D: return make_enemy()
field.add_child(spawner)
spawner.start()
```

Objectives, blockers, turrets and spawners parented anywhere under a `TDField` register
themselves. Nothing scans the scene tree, so any node layout works.

Build phase:

```gdscript
var builder := TDBuilder.new()
builder.resources = 400.0
builder.require_lane = true          # refuse placements that would block nothing
field.add_child(builder)
builder.add_entry(&"turret", "Rivet Turret", 120.0,
    func() -> TDDamageable: return make_turret(),
    func() -> Node3D: return make_turret_preview())   # preview is optional

# input layer decides what a click means; the builder owns cost and placement rules
if builder.can_place_at(p): builder.place(p)
builder.refund(builder.item_at(p))                    # "smash to refund"
```

`rejection_at(pos)` returns *why* a spot is refused (`&"cost"`, `&"off_lane"`,
`&"too_close"`) so a HUD can tint the preview using exactly the rules `place()` enforces —
two copies of that logic drift and end up lying to the player. `refund` / `scuttle` reject
through the same signal with `&"wreck"` and `&"no_breach"`.

Per-entry rules: `add_entry(..., requires_lane, rotatable)`. `requires_lane` is `-1` inherit
/ `0` anywhere / `1` must cover a lane — a barricade off the route blocks nothing, a tower
may sit anywhere it can see from. `rotatable` splits placement in two: the first `place()`
drops it into an **aiming** state charging nothing, then `aim_pending(dir)` turns it and
`confirm()` commits (`cancel()` aborts free). Scripted placements of a rotatable entry must
call `confirm()` or nothing is built.

## Channels: what stops what, and what shoots what

A defense with two damage types has two kinds of wall, and neither stops everything.

```gdscript
wall.stops   = [&"object"]              # masonry: holds furniture, nothing else
ward.stops   = [&"spirit"]              # an energy screen: the exact mirror
turret.targets = [&"object"]            # a kinetic gun cannot hurt a spirit, so it never aims at one
agent.channel  = &"object"              # …and changes to &"spirit" when its prop shatters
```

Channels are **opaque host ids**. The module compares them and never learns what either word
means. Empty on a wall stops everything, empty on an agent is stopped by everything — so a
project with one kind of enemy never mentions them and behaves exactly as before.

**A wall that does not stop you is not a wall AT you.** `TDField.blocker_ahead` filters by
channel, so the body walks through without stopping *and without attacking*: a barricade it
cannot hurt and that cannot hold it is scenery, not an obstacle.

**The test is re-run every frame, not cached when the wall was picked.** An agent's channel
changes mid-walk — break the furniture and the thing that steps out is not what arrived — and a
body left BLOCKED on a wall that no longer holds it would stand there hitting it forever.

**`TDTurret.targets` is separate from `TDBlocker.stops` on purpose.** What a tower can HURT and
what it can HOLD are different questions, and a tower that shoots what it cannot stop (or stops
what it cannot shoot) is a real thing to build.

**`TDThreat.channel` picks whose forecast it is.** Openness is a map over the level, and a lane
that is shut to furniture and open to spirits has two of them — so one scanner answers for one
channel, and a host that wants both adds a second node. Left empty it counts every wall, which is
what the forecast meant before walls became selective.

## Two purses

`TDBuilder.wallet` is `currency id -> amount`; `add_entry(..., currency)` says which one an entry
spends from; `resources` is a projection of the default purse, so every existing caller keeps
working.

```gdscript
builder.set_balance(&"scrap", 400.0)
builder.add_entry(&"ward", "Energy Ward", 70.0, factory, preview, 1, true,
    PackedFloat32Array([55.0]), &"goo")
```

A second currency is what stops a defense being one spending queue. With one purse the decision
is only "what next", and the answer is whatever is strongest per point; with two, **income and
spending are different shapes** — this project pays scrap for breaking the furniture a ghost
wears and goo for putting down the spirit inside it, so a line of kinetic towers banks a currency
it can only spend on more kinetic towers, and cannot afford the half that stops what it has spent
all night releasing.

Every payout goes back into the purse it came out of (`td_currency` is stamped at build time and
read by refund, salvage, scuttle and upgrade). Otherwise the cheapest exploit in the game is
buying in the plentiful currency and scrapping for the scarce one. `TDRepair.currency` picks its
own; `TDBuilder.breach_bounty_currency` picks the emergency grant's.

## The second act: `TDThreat` and the comeback economy

Blocking here is **binary** — a barricade holds completely until it holds not at all (spec,
locked decisions). That is what makes a lane predictable enough to be worth placing a turret
on, and it is also the genre's oldest failure: the moment the wall goes, every tower the
player owns is *behind* the wave and there is no second act. This module answers that with a
retreat rather than by softening the wall.

```gdscript
var threat := TDThreat.new()          # optional; everything works without it
field.add_child(threat)               # registers itself, like everything else
```

**Openness is per (edge, distance), not per edge.** `TDThreat` floods backward from every
live objective exactly as `TDField.edge_leads_to_live` does, except it *stops* at live
blockers instead of passing through them. `open_from(edge)` returns `FULLY_OPEN`, `CLOSED`,
or the distance past the deepest live blocker on it — because a blocker halfway down an edge
leaves the second half open, and the agents already past it are precisely the breakthrough.

**A breach is not "a barricade died."** Barricades die behind other barricades and the lane
stays shut. A breach is an edge whose open point moved *closer*, which one numeric comparison
covers: `FULLY_OPEN < guard distance < CLOSED`. Re-emitted as `TDField.lane_breached` so a
builder can hear it without caring what order the two nodes were readied in.

**Warnings run on two channels, worse wins.** `warn_level(b)` checks health fraction *and*
projected `seconds_to_fail(b)` (blocker health ÷ the summed dps of the agents actually
swinging at it). A wall at 90% with thirty ghosts on it is in more trouble than one at 30%
with a single attacker, and only the rate knows that. With binary blocking, warning time is
the only thing between the player and an unrecoverable surprise — a threshold that fires at
near-zero fires too late to cross the map.

`leaked_count()` is deliberately separate from any barricade's health. A wall at full health
can be letting phase-through bodies past it all round, and one bar cannot say both things.

Three dials on `TDBuilder` pay for the fallback line:

| Dial | Default | What it is for |
|---|---|---|
| `salvage_fraction` | 0.40 | the wave breaks your tower → it pays out. The dead front line *is* the fallback budget. **Must stay below `refund_fraction`** or letting a tower die beats pulling it out, and retreating becomes the wrong move |
| `breach_bounty` | 150 | flat, once per breach. Salvage alone arrives too late — when the wall falls the towers behind it are still standing, and that is the exact second the player must start building |
| `scuttle_fraction` | 1.00 | blow your own tower for full price, gated on `can_scuttle()` (something is actually through). Ungated it is simply a better refund and nobody would use the worse one |

All three route through one paid-once guard (`TDBuilder.PAID_META`): a wreck left standing is
still a node carrying a `td_cost`, so without it salvage would pay and then the player could
walk over and scrap the rubble for a second cheque.

### Retreat: `relocate` and the spin-up

```gdscript
builder.move_deploy_time = 2.5
builder.relocate(item, new_pos)      # free; refuses through `rejected` like place() does
```

Moving costs **no scrap**, because a player mid-collapse is broke — that is the whole reason
the verb exists. The price is `TDBlocker.begin_deploy`: the thing is **inert** for
`move_deploy_time` seconds, holding no lane and firing nothing. `TDField.blocker_ahead` and
`TDThreat._deepest_guard` both test `is_active()` rather than `is_destroyed()`, so a lane
being relocated across genuinely reads as *open* to the wave and to the forecast.

The spin-up runs on **real time and ignores stasis**. Otherwise buying a build phase would
also buy a free instant evacuation of the whole front line, and the choice the bubble is
meant to pose — relocate two, or build three fresh — would have only one answer. Between the
walk and the spin-up you save two or three of six under fire, which is the intended feel; no
extra rule is needed to get it.

### `TDStasis` — buying a build phase

```gdscript
var pylon := TDStasis.new()
pylon.objective_id = &"rig_main"     # what pays, and where the bubble sits
pylon.radius = 16.0
pylon.duration = 20.0
pylon.time_scale = 0.0               # full freeze
pylon.max_uses_per_round = 1
field.add_child(pylon)
pylon.trigger()                      # from anywhere; refusal() says why not
```

**It freezes towers too.** `TDTurret.use_time_source` is the other half. A bubble that stopped
only the wave would be a stretch of free tower DPS and players would fire it while *winning* —
freezing both makes it strictly a building tool.

**It costs objective health, not money.** Money fails exactly when it is needed. Health is the
one resource a losing player still has, it is self-limiting (the same pool the wave is
draining), and a cost that would kill the objective is refused outright with `&"health"` — so
the panic button can never be the thing that loses the level. `cost_fractions` escalates across
the **night**, not the round, which is what makes turtling bleed you out without a rule against
turtling.

**It triggers remotely.** A bubble you had to run to would spend its window on the running.

Everything routes through **`TDField.delta_for(node, delta)`** — host `time_source` first, then
bubbles. Overlapping bubbles take the **strongest slow, never the product**; they are places,
not stacking effects, the same rule `SwarmCore`'s spatial time fields use.

The player's panic ability is *the same node* with different numbers — a partial slow, on a
cooldown instead of a health price, `follow` set to the player, `affects_towers = false`:

```gdscript
burst.radius = 7.0; burst.duration = 4.0; burst.time_scale = 0.12
burst.affects_towers = false
burst.cost_fractions = PackedFloat32Array([0.0])
burst.max_uses_per_round = 0
burst.cooldown = 45.0
burst.follow = player
```

Deliberately **control, not damage**: a damage ability has to be retuned against every round's
enemy health and ends up either useless or dominant, while bought time buys exactly what a
player in trouble lacks and never power-creeps.

### `TDRepair` — tokens

A token is repair **capacity**, not currency: a pass spends none. `max_tokens` must stay
**below** the tower count a level expects, or enough tokens solve repair forever and triage
stops being a decision; `restore_fraction` is below 1.0 so tokens handle catastrophes and scrap
handles chip damage. Order is lowest-health-first and **predictable** — weighting by which lane
is hot would be cleverer and would read as a bug. `pin()` is the player's override.

Set `director` before `add_child` and the pass runs itself on `round_cleared`. Items with a
health delegate never enter the queue: `TDDamageable.repair` returns 0 for them, so a token
would be burnt on nothing.

## Authoring for a fallback

Two level mistakes `LaneGraph.validate()` cannot see, because they are not topology errors —
the graph is well formed and the fight still does not work:

```gdscript
LaneAuthor.validate_defense(graph, walk_speed, min_leg_seconds, footprint_radius,
    min_footprint_lane)   # static; the author HUD and a headless check run the same rules
```

- **A final leg with no length is a level with no second act.** When a barricade falls the wave
  walks the rest of its edge straight to the objective; if that is five metres the player
  cannot get there, cannot trigger a bubble in time, and cannot build. No feature fixes it.
- **A rig with no lane frontage cannot be defended twice.** The bubble buys seconds, and those
  seconds get spent hunting for a legal spot if no lane runs near the objective for long enough
  to hold a tower.

`LaneAuthor` reports these as **"VALID, BUT NO FALLBACK"** rather than INVALID — the graph
really is correct, and calling a correct graph invalid teaches an author to ignore the message.

Player speed should sit at **≥ 1.5× enemy speed**. Every timing above derives from it.

## Saving a level, and shipping it — `TDLevelIO`

The lanes used to save as a `.tres` and the rounds as `user://wave_config.json`. Two files,
neither attached to a level: a `.tres` is a Godot-version-locked binary that means nothing to
another build, and a wave plan in `user://` belongs to the *player* rather than to the map it
was authored against. Neither could be uploaded to anything.

A map is one document. `TDLevelIO` writes ours into the same document the level editor writes
its geometry into — `level.json`, the format Ceramic Edge's Forge already uses and already ships
through the Steam Workshop (`ceramicedge/forge/`, its `Docs/SAVE_FORMAT.md`).

```gdscript
menu.level_path = TDLevelIO.level_path_for("boiler_room")   # user://levels/<slug>/level.json
# Save / Load in the menu now write the LANES, the GATES, the OBJECTIVES and the NIGHT.

TDLevelIO.save_level(path, graph, rounds, {&"rig_main": 4000.0})
var doc := TDLevelIO.load_level(path)
TDLevelIO.graph_from_level(doc, graph)        # rebuilds IN PLACE — everything keeps its ref
var rounds := TDLevelIO.rounds_from_level(doc)
```

**We write the shapes that format reserved for exactly this.** Forge's SAVE_FORMAT §5d put
`paths` and `links` aside for "the second game — a dungeon-defenders-like: enemy routes,
objectives to defend, spawners feeding both". We are that second game, so:

| Where | What | Why there |
|---|---|---|
| `objects[]` | one per lane NODE: `td_door`, `td_objective`, `td_junction`, `td_waypoint`, with `params.lane_id` | a node is a placed thing, which is what `objects` already holds |
| `paths[]` | one per lane EDGE: `{kind: "td_lane", points, params: {from, to, width, weight}}` | an ordered route is the one shape `objects` cannot express |
| `waves` | `{version, rounds, objective_health}` — top level | rounds are not entities; they are the level's schedule |

Endpoints are **ids**, never indices or positions — the same rule as every other binding here.
A node with no id is given one at save, because a file that binds by name cannot carry a
nameless node. Only markers are written; the `Curve3D`s are derived on load as always, so
smoothing can be retuned without re-authoring anybody's map.

**Overwrite what you own, preserve what you do not recognise.** A save rebuilds only its own
entries (our piece ids, our path kind) and carries every other object, path and top-level key
across untouched — so a map can be opened in Forge to move a wall and saved without losing a
wave, which is the same courtesy Forge extends in the other direction. A file written by a
**newer** build is refused rather than rewritten with semantics we would have guessed at.

**Workshop metadata is a sidecar**, `workshop.json` beside the level, exactly as `ForgePackage`
does it — every writer of `level.json` rebuilds it from its own field list, so a store-page key
living inside it is one save away from being dropped by a tool that never heard of it. The item
keys on the level's `uid`, so retitling updates in place instead of forking a copy in the
subscriber's library.

```gdscript
TDLevelIO.write_workshop_meta(path, {"title": "Boiler Room", "tags": ["defense"]})
```

**Uploading is deliberately not in this module** — handing a folder to Steam
(`SetItemContent` → `SetItemPreview` → `SubmitItemUpdate`) is the host game's business. Forge
does not know Steam exists either.

To make the four node types placeable in Forge itself, add them to that project's
`forge/config/pieces.overlay.json` under these exact ids; the overlay merge is by stable id and
is append-only, so nothing already shipped moves.

## Bindings are by ID, never by index or position

`TDObjective.lane_node_id` and `TDSpawner.door_id` match `LaneGraph` node ids. Node
**indices shift whenever a graph is edited**, and matching by position silently rebinds to
the wrong objective the moment a designer nudges a marker. After editing or reloading a
graph, call `TDField.rebind()`.

## When NOT to use this — and what to use instead

`LaneAgent` is a per-frame GDScript node. Fine for the tens of node entities a level holds;
wrong for a horde. `TDField.separation` is a linear scan for the same reason.

Hundreds of agents belong in `SwarmCore`'s **`ST_LANE`** state, which runs this identical
follow rule in C++ against the same `LaneGraph` — both fixes included, because the two are
required to stay in step and `test/swarm_lane_test.tscn` is what keeps them there. Measured at
**400 walkers: 0.71 ms average tick, 1.24 ms worst**, against 33.3 ms at 30 Hz.

`TDHordeBridge` is the glue, and it **duck-types the core** rather than naming it — same rule
as the health delegate, so `scripts/td/` still names no type but `LaneGraph`:

```gdscript
var bridge := TDHordeBridge.new()
bridge.core = my_core             # anything with the five lane_* calls
bridge.damage_per_second = 16.0
field.add_child(bridge)

spawner.release = func(at): return bridge.release(at, bridge.door_node(&"door_north_1"))
```

It pushes the barricade list and the live-route mask down on a cadence, and pulls the
per-tick attacker census back and turns it into damage through the ordinary `hit()` path.
Pushed wholesale rather than diffed on events: no single signal covers every way the answer
changes (registration, destruction, relocation, a graph rebind, an objective dying), and a
diff that misses one leaves a wave queueing at a barricade that is no longer there.

The core reports **counts, never damage**. It cannot know: this project's objectives run a
layered pool with elements and the next one has a float. Multiplying a count by a rate is the
smallest seam that keeps every damage rule on the game side.

See `Docs/swarm_master_plan.md` §1.2: GDScript orchestrates, C++ runs the hot path.

## Tests

```
<godot> --headless --path . res://test/lane_graph_test.tscn   # LaneGraph,  49 checks
<godot> --headless --path . res://test/lane_walk_test.tscn    # LaneWalker, 23 checks
<godot> --headless --path . res://test/td_system_test.tscn    # defense layer, 479 checks
<godot> --headless --path . res://test/outskirts_system_test.tscn  # open layer, 49 checks
<godot> --path . res://test/lane_test.tscn                    # playable authoring bed
<godot> --path . res://test/td_test.tscn                      # playable defense bed
<godot> --path . res://test/outskirts_test.tscn               # playable OPEN defense bed
<godot> --headless --path . --fixed-fps 60 res://test/outskirts_test.tscn -- --probe
```
