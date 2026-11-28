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
| Menu | world menu | M |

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
2. **Menus with the pad**: the inventory screen gets a pad cursor (left
   stick moves it; A take/put, X one/half, Y move to the other side, B
   close, LB/RB change tab); the options menu by focus (the `ui_*` actions
   already include the d-pad and A/B).
3. **Polish**: analogue walking (stick tilt = speed), rumble on a shot or a
   blocked hit, the HUD's key hints in pad buttons when the pad was used last.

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
- The inventory screen takes the pad's buttons (B / View close it) until
  stage 2 gives it a cursor.
- Controls tab: column 1 keyboard / mouse, column 2 controller (KeybindRow
  by family), Xbox names from PadNames (menu/core/PadNames.gd).
- Not yet: analogue walking (the stick is full speed past the deadzone), the
  debug free camera (DebugCamera) has no stick look, the menus.
