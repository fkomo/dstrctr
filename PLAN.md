# dstrctr — implementation plan

Godot **4.8** (Steam install: `C:\Program Files (x86)\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`), GDScript, Forward+ renderer, **Jolt** physics.

## Core idea: runtime Voronoi fracture of convex pieces

Every destructible is a **RigidBody3D made of convex chunks** (starts as one chunk = a box).
On hit:

1. Scatter Voronoi seeds inside the hit chunk — dense near the impact point, sparse far away (pattern depends on material).
2. Each cell = the chunk's convex polyhedron clipped by the bisector planes to its neighbours (plane clipping of a convex hull; no CSG library needed).
3. Cells inside the damage radius become **debris** (own RigidBody3D, thrown by the impulse).
   Cells outside stay part of the body → this is what makes a **hole** instead of a clean split.
4. Rebuild a **connectivity graph** (cells sharing a face). Flood-fill: each connected group becomes its own RigidBody3D → a wall cut in half really falls apart.
5. Each body: `ConvexPolygonShape3D` per cell, **mass = density × volume** (summed), centre of mass and inertia from the cells. Pieces can be fractured again (same code works on any convex chunk) down to a minimum size.

Cut faces get the same **triplanar** material, so inside surfaces are textured with no UV work.

### Materials (real densities → nothing feels like cardboard)

| | density kg/m³ | fracture pattern | strength |
|---|---|---|---|
| Concrete | 2400 | irregular chunks, many small pieces + dust puff | high: bullet = small crater, rocket = big breach |
| Wood | 600 | seeds stretched along grain axis → long splinters | medium: bullet = splinter hole |
| Glass | 2500 | radial + concentric seeds around impact, whole pane shatters | very low: anything breaks it |

## Checklist

### M1 — project & scene
- [x] Godot project, Forward+, Jolt physics, 60 Hz physics tick
- [x] Ground plane (large static box), procedural triplanar textures (noise-based albedo/normal/roughness) for concrete, wood, glass, ground
- [x] DirectionalLight3D sun: 4 shadow cascades, soft shadows (blur / PCSS), normal bias tuned
- [x] WorldEnvironment: procedural sky, sky ambient light, SDFGI (or SSIL), SSAO, AgX tonemap, glow, light fog
- [x] 10-storey tower (~550 bodies): concrete shell storeys 0-5, timber 6-9; per storey a flat: corridor, living room, bedroom (ground floor: lobby), child's room, kitchen, bathroom, study + stair hall, open door leaves (frozen), furniture placed per room (main.gd _furnish); interior walls rotate concrete / timber+glass / masonry; 115 t slabs with stair holes; straight flights alternating between two lanes up to the roof; furniture. Walls are built in courses (breaks at sills and door/window tops) of separate pieces: concrete precast panels ≤1.5 × 2 m, joints staggered, lintel joints only over solid wall (main.gd PIECE); timber walls are vertical boards ≤0.5 m wide standing on header beams over openings (_boards); glass separate. ~3400 pieces

### M2 — player
- [x] FPS CharacterBody3D: WASD, mouse look, jump, sprint, crosshair
- [x] Player pushes rigid bodies with limited force (doesn't shove a 2 t block)
- [x] Weapon 1 — bullet: hitscan ray, impulse from real momentum (~10 g @ 900 m/s), damage radius ~5–10 cm
- [x] Weapon 2 — rocket: visible projectile with CCD, explosion = fracture everything in radius + radial impulse with falloff + flash/smoke
- [x] Switch with 1/2, fire with LMB

### M3 — fracture core
- [x] Convex polyhedron data (vertices + faces) + clip-by-plane
- [x] Voronoi cell generation inside a chunk, seed patterns per material
- [x] Mesh building per cell (flat-shaded faces, triplanar material)
- [x] Volume, centre of mass, inertia per cell; mass from density
- [x] Damage → which cells break off vs stay; connectivity graph + flood-fill split into bodies
- [x] Re-fracture of existing chunks; minimum chunk size
- [x] Self-check test: cells of a cube sum to the cube's volume, every cell convex & non-empty
- [x] Runs off the main thread (WorkerThreadPool); results applied within 6 ms/frame budget; shared seeds per hit so overlapping craters don't multiply pieces

### M4 — physics feel
- [x] Debris CCD for small/fast chunks, sensible friction/bounce per material
- [x] Impact-based fracture: falling/colliding pieces break if collision impulse > material strength (glass breaks on landing, concrete only on big falls)
- [x] Stacks stable when untouched (sleep, solver iterations)
- [x] Structural freeze: building parts start static; a part unfreezes when its centre of mass is no longer over frozen/unmoved supports, when a hit would knock it loose (>2 m/s), or when a falling piece breaks it; collapse spreads up through what rested on it
- [x] Player climbs steps up to 0.3 m
- [x] Slab cracking: a floor may reach at most Mats.SPAN (concrete 4 m) from its supports; beyond that it cracks on a jittered 2.5 m grid (worker thread), the far cells fall one by one, the near part stays frozen
- [x] Loose pieces only count as support while they still stand on frozen supports/ground (no clamped-wall deadlocks); panes of a wall that comes loose burst
- [x] Dust clouds when heavy pieces (>150 kg) land or collide at >2.5 m/s, sized by impact energy, capped per frame
- [x] Frame-time guard: above 900 bodies, landing pieces no longer impact-break
- [x] Storey loads: each storey's remaining wall section (checked at 4 heights) must carry the weight of everything frozen above it (Mats.BEARING: concrete 5 MPa, wood 2.6 MPa). Only the shell bears: stairs, door leaves and interior partitions carry no load, and floors rest only on bearing walls (destroy a storey's outer walls and everything above comes down). An overloaded storey is crushed and the support checks bring down what stood on it. Intact ground storey runs at ~50%. The support-check queue is deduplicated (duplicates once grew it past 100k and left floors floating for minutes); tests/test_float.gd

### M5 — polish & performance
- [x] Debris budget: max 300 debris bodies (oldest removed), dust-sized pieces despawn after 6–10 s, small debris doesn't collide with other small debris or the player
- [x] Particles: concrete dust + chips, wood splinters, glass glints; bullet-hole decals (follow the body), scorch decal on explosions
- [ ] Sounds per material (later, optional — needs audio files)
- [x] Collapse frame rate: contact reports only for pieces moving >1.5 m/s (off again <0.5 m/s; a slammed resting piece breaks at its mass centre), support checks capped at 2.5 ms/frame, at most 2 physics ticks per frame (slight slow-motion under heavy load instead of stutter). Windowed full collapse: 11–16 → 30–36 fps median; `tests/bench_frame.gd` measures it
- [x] Debug overlay: FPS, physics ms, bodies, debris, pending fracture jobs; R = reset scene

## Not in scope (for now)
Bending/plastic deformation, metal, networked play, save/load, structural stress simulation beyond "is it connected / does it fall".
