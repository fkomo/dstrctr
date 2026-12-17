# dstrctr

A first-person destruction sandbox in Godot 4. A ten-storey apartment tower stands in a field, and every wall, floor, window and piece of furniture in it can be shot apart. Damage stays local: a hole stays a hole, and when too little is left to carry the weight above, the building comes down.

![Tower](docs/exterior.jpg)

| Rockets into the ground storey | ...and what follows |
|---|---|
| ![Rockets](docs/rockets.jpg) | ![Collapse](docs/collapse.jpg) |

![Rubble](docs/rubble.jpg)

## What it does

- **Runtime Voronoi fracture.** Every object is a rigid body made of convex pieces. A hit splits the struck piece into Voronoi cells around the impact: cells inside the damage radius fly off as debris, and the rest stay, so you get craters and holes rather than clean splits. A wall cut in two falls apart into two bodies.
- **Materials with real densities.** Concrete, timber and glass each have their own density, toughness, break speed and debris effects.
- **Structural support.** The building starts frozen. Each piece is checked against what holds it up:
  - A wall falls once its centre of mass is no longer over what still supports it.
  - A floor rests only on load-bearing outer walls. Interior partitions don't carry it, and it cracks off wherever it reaches too far from its supports.
  - Each storey compares its remaining wall section with the weight above it. Destroy enough of a storey and it gives way, and everything above it comes down.
- **Impacts.** Falling pieces break what they hit when they land hard enough.
- **The building:**
  - The structure:
    - Concrete storeys are built from staggered precast panels. Timber storeys are vertical boards standing on header beams over the openings.
    - Straight stair flights run all the way up. Masonry and timber-and-glass partitions vary from storey to storey.
  - The flats:
    - Each storey is a furnished flat: a corridor with a living room, bedroom, child's room, kitchen, bathroom and study. The ground floor has an entrance lobby instead of the bedroom.
    - Each room has an open door off the corridor.

| Living room | Kitchen |
|---|---|
| ![Living room](docs/living.jpg) | ![Kitchen](docs/kitchen.jpg) |

| Timber storeys: vertical boards | Laser |
|---|---|
| ![Timber](docs/timber.jpg) | ![Laser](docs/laser.jpg) |

## Weapons

| Key | Weapon | Effect |
|---|---|---|
| 1 | Rifle | small craters, knocks loose pieces around |
| 2 | Rocket launcher | blast with breaching damage, falling off with distance and blocked by cover |
| 3 | Laser | continuous beam that melts a groove wherever you sweep it |

Mouse wheel or `+` / `-` changes the power of the current weapon (from ×0.5, with no upper limit).

## Controls

| | |
|---|---|
| WASD, mouse | move, look |
| Shift | sprint |
| Space | jump |
| LMB | fire |
| 1 / 2 / 3 | weapon |
| Wheel, + / - | weapon power |
| R | reset the scene |
| Esc | release the mouse |

## Running

Requires **Godot 4.8** (Forward+, Jolt physics). Open the folder in the editor and press Play, or:

```
godot --path .
```

Tests are headless scene scripts in `tests/`. Run one with:

```
godot --headless --path . --script res://tests/test_tower.gd
```

`tests/bench_frame.gd` is a windowed frame-time benchmark of a full collapse.

## Code

| File | |
|---|---|
| `poly.gd` | convex polyhedron: plane clipping, Voronoi split, volume |
| `destructible.gd` | breakable rigid body: fracture jobs on worker threads, support and storey-load checks |
| `mats.gd` | material tables and triplanar materials |
| `main.gd` | environment and the procedural tower |
| `player.gd`, `rocket.gd`, `fx.gd` | player, weapons, effects |

`PLAN.md` holds the design notes and milestone checklist.
