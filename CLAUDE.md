# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

dstrctr: a first-person destruction sandbox. Godot 4.8, GDScript, Forward+, Jolt physics. One scene (`main.tscn` → `main.gd`) builds a 10-storey tower procedurally at startup; everything in it can be shot apart. PLAN.md is the milestone checklist and design notes; keep it in step when features change.

## Commands

Godot is the Steam install; there is no build step and no linter.

```powershell
$G = "C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
& $G --path .                                                  # run the game
& $G --headless --path . --script res://tests/test_tower.gd    # one test suite
& $G --path . --script res://tests/bench_frame.gd              # windowed frame-time benchmark (needs a window)
```

- Tests are `SceneTree` scripts in `tests/`. Each loads `main.tscn` (or builds its own bodies), drives frames, prints `ok` / `FAIL` lines and a final `... tests: OK`, and exits non-zero on failure. There is no runner: run each `test_*.gd` file on its own.
- From bash, redirect stdin (`< /dev/null`), or a run can hang waiting on it. Filter out the engine's exit noise ("leaked", "PagedAllocator").
- Several suites take minutes (collapse, shoot, burst, float); run them in the background.
- `test_float.gd` takes env vars: `MELT=<storey> [SHELL_ONLY=1]` melts one storey, otherwise `Y`, `POWER`, `SHOTS` fire rockets.
- GDScript can't infer a type from an untyped Array element (`var y := arr[i]` is a parse error); write `var y: float = arr[i]`.

## Architecture

**Geometry: `poly.gd` (`Poly`, global class).** A convex polyhedron (points, faces, normals) with plane clipping, Voronoi splitting, volume and centroid. All fracture is pure Poly math, so it runs on worker threads.

**Destructibles: `destructible.gd`.** Every breakable object is one `RigidBody3D` made of convex `chunks` (Poly), each with its own collision shape and mesh. The key flags:
- `structural`: part of the building. The body starts **frozen** (static, in group `held`) and unfreezes only when it loses support.
- `slab`: a floor. Instead of falling as a whole, it cracks off whatever reaches farther than `Mats.SPAN` from its supports.
- `bearing`: carries load. Floors rest only on bearing pieces, and only bearing walls count toward a storey's load capacity. Stairs, door leaves and interior partition walls are non-bearing.

`hit(point, dir, impulse, radius, melt)` sends a Voronoi fracture job to `WorkerThreadPool`. `_apply` / `_rebuild` then run on the main thread:
- Cells inside the damage radius become debris; with `melt` (the laser) they vanish instead.
- The rest are split into connected components: the largest stays this body, the others spawn as new bodies.
- A hit that arrives while the body is `_busy` is queued in `_pending`.

**`Runner`** is a static node inside destructible.gd that owns all deferred work, each step capped by a per-frame time budget:
- applying finished fracture jobs;
- the support-check queue (deduplicated; it once grew past 100k entries and left floors floating);
- the `watch` list: loose pieces still holding frozen ones up, re-checked once they move;
- the storey load check `_check_storeys`: wall section area × `Mats.BEARING` against the weight frozen above. An overloaded storey is crushed.

**Support model** (`_check_support`, `_patches`): a frozen piece stays up while its centre of mass is over the contact patches with frozen (or loose-but-standing) supports below it. Unfreezing queues checks for its dependents, so a collapse spreads upward. Impacts between moving bodies break them through `_integrate_forces`. Contact monitoring switches on only above a speed threshold, for performance.

**Materials: `mats.gd`.** Per-kind tables, all indexed by kind (CONCRETE, WOOD, GLASS, GROUND):
- density, fragility, break speed (`BREAK_DV`), floor span (`SPAN`), load capacity (`BEARING`);
- physics materials;
- triplanar textures. Wood grain runs along each body's **local X**, which is why vertical boards are built rotated (`UPRIGHT` in main.gd).

**Building: `main.gd`.** Environment, ground, player, and `_tower`:
- Each storey is a flat: a corridor, three rooms on each side, a stair hall with straight flights that alternate between two lanes, and a slab with a hole over the flight.
- `_wall` builds concrete walls as staggered courses of panels, with joints over openings only where there's solid wall below (`PIECE`). `_boards` builds timber walls as vertical boards standing on header beams. `_masonry` builds block walls.
- `_bearing = false` while the interior walls are built makes them partitions. `_furnish` places loose furniture.
- The stair lanes (`LANE_A`, `LANE_B`, `STAIR_Z`) and the corridor ends are what `test_stairs.gd` walks; moving them breaks that test.
- The load tuning (`Mats.BEARING`) is calibrated so the intact ground storey runs at about 50% of capacity. `test_collapse.gd` checks that the tower stands with about 60% of the ground-storey walls and falls with about 30%.

**Player and weapons: `player.gd`, `rocket.gd`, `fx.gd`.**
- **Player:** a `CharacterBody3D` with a cylinder shape and a custom `_step_up` for stairs.
- **Weapons:** bullet (raycast), rocket (projectile, blast query over a sphere), laser (beam that cuts with `melt` hits). Each weapon has its own `power` multiplier, changed with the mouse wheel or +/-.
- **Rays:** weapon rays use `collision_mask = 1`, so they pass through dust-sized debris on layer 2. Physics shape queries return one result per *shape*, not per body: deduplicate the colliders and use a generous result cap.
- **Effects:** `fx.gd` holds the one-shot particles and the pooled decals (`MAX_DECALS`).

## Conventions

- Known simplifications are marked in code as `shortcut: <limit>, <when to upgrade>`.
- Performance matters: the tower is about 3400 bodies, and a full collapse runs at about 22 ms of physics per frame. Untouched structure stays frozen, so it's nearly free. Check any change to piece counts or to per-body work with `test_collapse.gd` (it prints frame times) or `bench_frame.gd`.
