# Defense — tower defense on a baseplate

`scenes/defense.tscn`, host `scripts/defense/`. Decided 2026-11-28: the tower
defense from BoomerBorder comes into this project (not a new one), first as a
scene of its own.

```
godot --path . res://scenes/defense.tscn
godot --headless --path . --fixed-fps 60 res://scenes/defense.tscn -- --gate
godot --headless --path . --script res://tools/probes/td_probe.gd
```

## 1. What came across

`scripts/td/` is BoomerBorder's tower-defense module, copied whole. Its own
README (`scripts/td/README.md`) is the reference for every class. It names no
type of this game: only `LaneGraph`, which (with `FlowGrid` and `SwarmCore`) was
already in the brick extension, identical to BoomerBorder's.

Changed on the way in:

| What | Why |
|---|---|
| `WaveDirector` → `TDWaveDirector` (file `td_wave_director.gd`) | `scripts/ai/wave_director.gd` is the arena's `WaveDirector` |
| default level path `user://library/defense/<slug>/level.json` | what a player authors goes in their library (Docs/Content.md); `defense` is now a pack folder |
| wave menu config `user://workshop/wave_config.json`, lane author `user://library/defense/` | never the top of `user://` |

`tools/probes/td_probe.gd` runs BoomerBorder's four headless test sets
(`tools/probes/td_checks/`): lane graph, lane walker, defense layer, open layer
-- 611 checks, files in `user://dev/`. `--only=<name>` runs one.

## 2. The scene

A 150 m green baseplate, three gates (north, east, west) and a core. North and
east meet at a crossing before the core; west comes round alone. Final legs are
long on purpose: a broken wall must leave time to build again.

| Piece | Made of |
|---|---|
| Player | `FpsRig.make_player` + `PlayerKit` -- the planet's and mine world's rig: pawn, gun, arsenal, HUD |
| Enemy | `DefenseEnemy`: a `Pawn` (team 2, with a `HealthPool`) in `MobLooks.zombie()`, walked by the module's `LaneAgent` in advisory mode (`drive_body = false`): the agent says where, the Pawn walks. Kinds `walker`, `runner`, `brute` (`DefenseEnemy.KINDS`) |
| Wall | `TDBlocker`, 8x2 studs, 3 bricks high, must stand on a lane, turned on placing |
| Stud Blaster | `TDTurret`, fast and light, 11 m |
| Brick Cannon | `TDTurret`, slow, 15 m, splash (half damage round the target) |
| Core | `TDObjective`, 3000 health |

Towers and the core have a `FIXTURE` box: the player stands against them and
shoots into them; enemies stop before them anyway (`stop_gap`).

**Seams used** (module README, "five seams"): the wave director's `factory`
builds a `DefenseEnemy` body; `configure` hands it its `LaneAgent`; a turret's
`damage_sink` is `HealthPool.apply_impact` on the pawn -- the same pool the
player's gun hits; `TDField.time_source` is `EntityTime.delta_for`.

**Economy**: one purse, bricks. 260 to start, a bounty per kill (8 / 10 / 35),
40 + 15 x round for a round held, 65% back for scrapping, 40% salvage when a
tower is broken, 120 when the wave breaks through (the module's comeback rules).

**Rounds**: six, built in `DefenseScene._rounds()`: walkers north; north and
east; runners west; the first brutes; all three gates; the horde. 30 s to build
before the first, 18 s after; Enter sends the wave early.

**Keys**: B build (again: next item, then off) · LMB place (a wall: again to set
its facing) · RMB scrap · U upgrade the tower looked at · Enter send the wave ·
R restart after a loss or a win. While building, the gun does not fire.

## 3. The gate (`-- --gate`)

Round 1 down the north lane at a wall built across it: zombies come out and stop
at the wall and hit it. Two blasters go up behind the wall: they fire, kill,
kills pay, the round ends. Then the player's own gun kills a zombie. 13 checks.
Headless works.

## 4. Next

In rough order; nothing here is started.

1. **Towers are brick builds that break.** Today a tower is a block-out
   (`DefenseLooks`) with a float health. Make each one a real build
   (`content/base/builds/`) whose `TDDamageable` delegates to the bricks: hits
   knock bricks off, it falls the way buildings do (Docs/BrickFailure.md), and
   rubble stays on the lane. The workshop can then make new towers.
2. **The wave editor in the scene** (`WaveConfigMenu`, `LaneAuthor`): author
   lanes and rounds in game, saved as `user://library/defense/<slug>/level.json`;
   ship levels as `content/base/defense/<slug>/level.json`.
3. **Open ground** (`TDFunnel`, `TDRouteNet`): the player's walls shape the path
   instead of authored lanes.
4. **The horde** (`TDHordeBridge` + `SwarmCore` ST_LANE): hundreds per wave.
5. **Mine world nights**: the same module on terrain, walls as placed bricks.
6. **Co-op**: the module is local and immediate like the weapons were
   (Docs/Reference/boomer-border.md 0): build and damage become host requests.

Not yet looked at in a window (2026-11-28: the machine was held back by heat and
another chat's windowed gate).
