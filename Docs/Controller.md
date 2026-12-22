# Controller support (Xbox first) and configurable controls

The user, 2026-11-28: add controller support, starting with an Xbox pad; in
the settings the controls must be configurable. Also: the off-hand slots are
for things used only with the LEFT trigger -- placing bricks and other
objects, shields -- and everything that goes in the off-hand also works in
the right hand.

## 1. What was there

- **The settings already rebind input** (menu/core/MenuSettings.gd,
  menu/ui/KeybindRow.gd, the Controls tab of OptionsMenu): every InputMap
  action but `ui_*` and the hidden ones gets a row with two slots (keyboard,
  controller), a press is captured -- joypad buttons and axes included --
  and saved to `user://settings.cfg` (only actions changed from the
  project's). Stick deadzone (`pad_deadzone`), invert Y, mouse and aim
  sensitivity, toggle sprint / aim / crouch are settings already.
- **But the mine world reads raw keys**: MineBuilder takes X, C, B, G, E/Tab,
  Z, R, V, 1-9, the mouse buttons and the wheel straight from the events,
  and MineHands polls the right mouse button -- none of it is an action, so
  none of it can be rebound or reached by a pad.
- **No pad bindings at all** in project.godot (only the bumpers and Y were
  read, raw, by MineBuilder in round four). No stick look: PlayerCamera and
  PlanetWalker turn only on mouse motion.
- KeybindRow names pad inputs "Pad 0", "Axis 5+".

## 2. The Xbox layout (defaults; every one can be changed in Controls)

Minecraft Bedrock's pad where it fits, round four's hands where they were
already decided (Docs/Inventory.md round four).

| Pad | Action | Keyboard / mouse |
|---|---|---|
| Left stick | move | W A S D |
| Right stick | look | mouse |
| A | jump | Space |
| B | fly / walk (mine world) | F |
| X | reload (with a block: turn it) | R |
| Y tap / hold | other hotbar / other off-hand slot | X tap / hold |
| LB tap / hold | slot before / off-hand up-down | wheel up / C |
| RB tap / hold | slot after / quick slot | wheel down / B |
| RT | fire, break -- the main hand | left mouse |
| LT | aim, place, use the off-hand | right mouse |
| Left stick click | sprint | Shift |
| Right stick click | crouch | Ctrl |
| D-pad up | next block shape | Z |
| D-pad left | next colour | V |
| D-pad down | throw a grenade | G |
| D-pad right | pick the block looked at | middle mouse |
| View | inventory | E / Tab |
| Menu | pause menu (World generation... is in it) | Escape (world menu: M) |

A tap acts on release and a hold (350 ms) does the hold action, never both
(round four). The hold actions have keyboard keys of their own (C, B, X held)
so they can be rebound apart.

## 3. Stages

1. **Actions and the pad in play** -- BUILT 2026-11-28 (controller_probe 16, --gate=inventory 121, menu smoke 329 + fit 544).
   - Mine-world actions in project.godot, each with its keyboard/mouse and
     Xbox default: `hotbar_next`, `hotbar_prev`, `bar_swap`, `offhand_up`,
     `quick_slot`, `shape_next`, `shape_turn`, `colour_next`, `pick_block`,
     `fly`, `world_menu`, `look_left/right/up/down`; pad events added to the
     existing `move_*`, `jump`, `sprint`, `crouch`, `fire` (RT), `aim` (LT),
     `reload`, `grenade`, `inventory`.
   - MineBuilder and MineHands read actions, not keys and buttons: break is
     `fire`, place / the off-hand is `aim`.
   - Right-stick look in PlayerCamera and PlanetWalker, with a "Stick Look
     Sensitivity" setting; invert Y and the deadzone apply.
   - KeybindRow shows Xbox names (A, LB, RT, Left Stick Up, D-pad Left ...).
   - The off-hand rule (section 4).
2. **Menus with the pad** -- BUILT 2026-11-28 (controller_probe 26). The
   inventory's buttons are section 8's now.
   - The inventory screen has a pad pointer (`PadCursor`,
     scripts/inventory/pad_cursor.gd): the left stick moves it (slower over
     a slot), the d-pad jumps to the nearest slot / tab / button that way,
     A left-clicks (held: a drag that spreads a stack; twice at one spot:
     gather), X right-clicks, Y shift-clicks (to the other side), the right
     stick scrolls; B puts a held stack back, else closes; View or Menu
     close; LB / RB step the book's tabs. Its clicks are real mouse events
     at the pointer (device PAD_DEVICE), so every rule of the screen works
     unchanged; a real mouse moving hides the pointer. The OS cursor is
     never moved.
   - Every other menu (pause, options, the world menu) by focus: Godot's
     `ui_up/down/left/right` already had the d-pad and left stick; A is now
     `ui_accept`, B `ui_cancel`, the Menu button `pause` (the world menu is
     "World generation..." in the pause menu; M still opens it).
   - Rebinding with the pad: the A that opens the capture prompt is not
     taken as the binding (KeybindRow skips the first 250 ms).
3. **Polish** -- BUILT 2026-11-28 (controller_probe 32).
   - Analogue walking: PlayerController takes the left stick as a vector
     (`Input.get_vector`, the deadzone applied), so a small tilt walks
     slowly; the keys are full speed as before.
   - The device in use: `InputDefaults.pad_last`, set by every event
     (`note_event`, from PlayerCamera and PadCursor): a pad button or a stick
     past half is the pad, a key, a click or a real mouse move the keyboard.
   - The HUD's hints (the hotbar caption, the mine world's two lines) are
     built from the BINDINGS for the device in use (`InputDefaults.prompt`,
     `prompt_hold` for "hold LB"), so a rebinding shows, and they switch the
     moment the other device is used.
   - Rumble (`InputDefaults.rumble`): a shot (by the gun's kick), the off-hand
     pistol, a blocked hit, a hard landing -- only with the pad played last
     and Options > Controls > Controller Vibration on.

## 4. The off-hand rule (2026-11-28)

The off-hand holds what is used with the LEFT trigger only: things that are
placed (blocks, wiring, chests, stations, backpacks, fences, seeds,
fertiliser), shields, food (none yet), and one-handed guns (LT fires one in
the off-hand). Not: tools whose use is the right trigger (pickaxes),
grenades (thrown with RT), buckets and fluids (scoop with RT, pour with LT),
the farm tools, the wrench, two-handed guns, plain materials (ingots).
Everything that fits the off-hand also works in the right hand (the hotbars
and the quick slot take anything).

The rule is the catalog's `offhand` (true/false): a default by kind
(`ItemCatalog.OFFHAND_KINDS`), one-handed guns true, and an item table may
set it. `Inventory.slot_accepts` asks it.

## 5. Tests

- `tools/probes/controller_probe.gd` (headless): every action in section 2
  has a keyboard/mouse and an Xbox event; synthetic pad events reach the
  hands (RB tap steps, RB hold the quick slot, LT on a block in the off-hand
  lays it); the stick turns the camera; the off-hand rule over the catalog.
- `--gate=inventory` keeps passing (its keys and clicks go through the
  actions now).

## 6. How it fits (for the next stage)

- `InputDefaults` (scripts/core/input_defaults.gd) holds the table; it is
  applied by `MenuHost.register_actions()` (BrickcityMenuHost), which
  MenuSettings calls before its defaults snapshot -- and by TestWindow after
  it reloads the project's keys for a test.
- MineBuilder: `_edge(event, action)` turns any event into one press / one
  let-go (a trigger's stream of motion, a key's echoes); `held(action)` for
  repeats (the pad, or the mouse once taken, and the engine's live state);
  `InputDefaults.HOLD_ACTIONS` are the tap-or-hold three.
- A pad button during play takes the mouse (PlayerCamera._unhandled_input),
  like a click: PlayerController only acts with the mouse taken.
- Controls tab: column 1 keyboard / mouse, column 2 controller (KeybindRow
  by family), Xbox names from PadNames (menu/core/PadNames.gd).
- Not yet: the debug free camera (DebugCamera) has no stick look; nothing has
  been tried with a real pad (every check uses synthetic events).

## 7. Everywhere else: the city, the planets, mechs, vehicles, the ship (2026-11-28)

The user: "controller everywhere". Stage 1 had given the shooter its basics
(move, look, jump, sprint, crouch, fire, aim, reload); the rest had no pad
binding, and the planets' ship read raw keys.

| Pad | On foot (city, planets) | In a mech | In a vehicle | Flying the ship |
|---|---|---|---|---|
| Y | swap gun (hold: other group) | | other seat | |
| RB | ordnance | smoke | | roll right |
| LB | grapple (hold) | dash | | roll left |
| B | melee | | | |
| X | reload (hold: take a gun, get in, alt-fire) | | | |
| D-pad up | get in / out (vehicle, mech) | | | board / leave the seat / airlock |
| D-pad right | mech order (tap follow/hold, hold + aim: attack) | | | autopilot |
| D-pad left | flashlight | | | |
| D-pad down | grenade | | | |
| View | backpack | | | |
| Right stick click | crouch | | other view | |
| Menu | pause (planets: Star map... is in it) | | | |

The ship flies on the same actions as walking: the left stick (W A S D)
thrust ahead / aside -- part tilt, part thrust --, A / Space up, the right
stick's click / Ctrl down, the left stick's click / Shift cruise, the right
stick / mouse steer, LB / RB (Z / C) roll. The star map and the universes
take the d-pad (ui_up / ui_down), A (go), B (back), Y (universes), X (a new
universe). The gravity generator (G) has no pad button (rebindable).

- New actions (PlanetScene's raw keys before): `roll_left`, `roll_right`,
  `board`, `star_map`, `autopilot`, `gravity_gen`; PlanetScene._ship_key_of
  turns any of their bindings into the key `_ship_key` knows (the gates call
  it with keys, unchanged).
- The mech order took key events only; a pad button counts now (city_keys).
- A scene's own use of a button wins: `InputDefaults.pad_muted` -- the mine
  world mutes the grapple's (LB) and melee's (B) pad buttons; Q and E still
  work. PlayerController asks it (`muted`, `down`).
- The planet's free flight (F) stays keyboard-only (its pad button would be
  melee).
- Not yet: the city's and the planets' HUD hints still name keys; the
  developer keys have no pad buttons (by design).

## 8. The inventory with the pad (2026-12-22)

Replaces the stage 2 list for the inventory screen (`PadCursor`; the rules in
Docs/Inventory.md 18). A, X and Y act as the mouse's left, right and Shift +
left, so every rule of the screen is the same.

| Pad | In the inventory |
|---|---|
| Left stick | the pointer; let go, it settles on the nearest slot |
| D-pad | slot to slot, along the row first; past a row's end to its other end; held it repeats; a list scrolls with it |
| A / twice / held and moved | take or put / gather the same / spread evenly |
| X / held and moved | half or one / one in each |
| Y / twice / held and moved | quick move / all of that item / every slot passed |
| LT / held | throw one / the stack |
| RT | the next part of the screen: hands, list, crafting or chest, storage; each remembers its slot |
| LB / RB | the left panel's tabs |
| Right stick / click | scroll / sort |
| Left stick click | stack the same into the chest |
| B | a held stack back, else close |

Better than Minecraft's on a pad: the triggers do something in the screen, the
pointer never pulls while the stick is moving, rows wrap, and quick move, sort
and quick stack have buttons of their own.

In the world, `InputDefaults.alt_use()` is Shift or the crouch button (right
stick click): with it, "use" on a backpack put down wears it, and the wrench
takes a device back. Those needed a keyboard before.

Tests: `inventory_controls_probe`, `controller_probe` (synthetic events; no real
pad has been tried).
