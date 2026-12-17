extends Node3D

const Mats = preload("res://mats.gd")
const Destructible = preload("res://destructible.gd")
const Player = preload("res://player.gd")

const C := Mats.CONCRETE
const W := Mats.WOOD
const G := Mats.GLASS



func _ready() -> void:
	_environment()
	_ground()
	_tower(Vector3(0, 0, -12))
	var p := Player.new()
	p.position = Vector3(0, 0.1, 14)
	add_child(p)


func _environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.5, 0.8)
	sky_mat.sky_horizon_color = Color(0.7, 0.78, 0.86)
	sky_mat.ground_horizon_color = Color(0.7, 0.78, 0.86)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ssao_enabled = true
	env.ssil_enabled = true
	env.sdfgi_enabled = true
	env.glow_enabled = true
	env.fog_enabled = true
	env.fog_density = 0.0015
	env.fog_aerial_perspective = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -35, 0)
	sun.light_energy = 1.3
	sun.light_angular_distance = 0.5 # soft penumbra (PCSS)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 90.0
	add_child(sun)


func _ground() -> void:
	var body := StaticBody3D.new()
	body.physics_material_override = Mats.physics(Mats.GROUND)
	var size := Vector3(300, 1, 300)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = Mats.material(Mats.GROUND)
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	body.add_child(cs)
	body.position.y = -0.5
	add_child(body)


var _bearing := true # walls built while false are partitions: they carry no floor


## One body from several convex parts (they move/break as one until cut apart).
func _body(kind: int, parts: Array, xf: Transform3D, structural := true) -> RigidBody3D:
	var d := Destructible.new()
	d.kind = kind
	d.chunks = parts
	d.structural = structural
	d.bearing = _bearing
	d.transform = xf
	add_child(d)
	return d


func _box(kind: int, size: Vector3, xf: Transform3D, structural := true) -> RigidBody3D:
	return _body(kind, [Poly.box(size)], xf, structural)


func _at(x: float, y: float, z: float) -> Transform3D:
	return Transform3D(Basis(), Vector3(x, y, z))


func _part(size: Vector3, x: float, y: float, z: float) -> Poly:
	return Poly.box(size).translated(Vector3(x, y, z))


# ---- tower ------------------------------------------------------------------------------

const FLOORS := 10
const STOREY := 3.0 # wall height
const SLAB := 0.25
const LEVEL := STOREY + SLAB
const HX := 8.0 # outer half-width (x)
const HZ := 6.0 # outer half-depth (z)
const STEPS := 14 # per storey, one straight flight
const RUN := 0.28
const LANE_A := [6.35, 7.75] # even storeys climb toward -z here
const LANE_B := [4.75, 6.15] # odd storeys climb toward +z here
const STAIR_Z := [-4.52, -0.6] # flight extent (14 * 0.28 = 3.92)


## Ten storeys. Ground..5th: concrete shell, 6th..9th: timber shell. Each storey is a flat
## around a corridor along x (z -0.3..1.5): living room, bedroom, child's room to the front
## (+z), kitchen, bathroom, study to the back, stair hall at the east end. The ground floor
## has an entrance lobby in place of the front bedroom. Interior walls rotate concrete /
## timber+glass / masonry. Straight flights alternate between two lanes; each slab has a
## hole over the flight below it. Structure starts frozen (static) and comes alive as
## support is lost.
func _tower(c: Vector3) -> void:
	for f in FLOORS:
		var y := f * LEVEL
		var timber := f >= 6
		var ek := W if timber else C
		var t := 0.15 if timber else 0.25
		var at := func(b: Basis, x: float, z: float, dy := 0.0) -> Transform3D:
			return Transform3D(b, c + Vector3(x, y + dy, z))
		var side := Basis(Vector3.UP, PI / 2) # local +x -> world -z
		var ix := HX - t # inner faces of the shell
		var iz := HZ - t

		# exterior: openings [x0, x1, sill]; sill 0 = door
		var mid := [-0.35, 0.85, 0.0] if f == 0 else [-0.5, 1.0, 0.9]
		_wall(at.call(Basis(), 0, HZ - t / 2), 2 * HX, [[-6.6, -5.2, 0.9], [-4.2, -2.8, 0.9], mid, [3.5, 5.0, 0.9], [5.8, 7.0, 0.9]], ek, t)
		_wall(at.call(Basis(), 0, -HZ + t / 2), 2 * HX, [[-6.6, -5.2, 0.9], [-4.4, -3.5, 0.9], [-1.8, -1.0, 1.4], [1.6, 3.0, 0.9], [5.5, 7.0, 1.2]], ek, t)
		for sx in [-1, 1]:
			var hs := [[-4.4, -2.9, 0.9], [2.5, 4.0, 0.9]]
			if sx < 0:
				hs.append([-1.1, 0.1, 0.9]) # corridor end
			_wall(at.call(side, sx * (HX - t / 2), 0), 2 * HZ - 2 * t, hs, ek, t)
		if f == 0:
			_door(at.call(Basis(), mid[0] + 0.03, iz - (mid[1] - mid[0]) / 2), mid[1] - mid[0] - 0.05)

		var style := f % 3 # 0 concrete, 1 timber + glass, 2 concrete + masonry + timber
		var ik := W if style == 1 else C
		var ti := 0.1 if style == 1 else 0.15
		var glass := style == 1 # borrowed-light windows in the corridor walls

		# interior walls are partitions: floors span the shell (12 m), they don't rest on these
		_bearing = false
		# corridor walls; doors [x0, x1] in world x
		var nz := 1.5 # north (front) corridor wall
		var sz := -0.3 # south (back) corridor wall, stops at the stair hall
		var hall_x := 4.5
		var n_doors := [[-4.6, -3.7], [-0.2, 0.7], [3.2, 4.1]]
		var s_doors := [[-5.0, -4.1], [-2.3, -1.5], [2.8, 3.7]]
		var nh := [[-4.6, -3.7, 0.0], [-1.3, 1.8, 0.0] if f == 0 else [-0.2, 0.7, 0.0], [3.2, 4.1, 0.0]]
		if glass:
			nh += [[-7.2, -5.8, 0.9], [4.6, 5.8, 0.9]]
		_wall(at.call(Basis(), 0, nz), 2 * ix, nh, ik, ti)
		var scx := (hall_x - ix) / 2
		var sh := []
		for d in s_doors:
			sh.append([d[0] - scx, d[1] - scx, 0.0])
		if glass:
			sh.append([-7.2 - scx, -5.8 - scx, 0.9])
		_wall(at.call(Basis(), scx, sz), hall_x + ix, sh, ik, ti)

		# cross walls: front rooms at x -2 / 2.5, back rooms at x -3 / 0.5, stair hall at 4.5
		var f0 := nz + ti / 2
		for x in [-2.0, 2.5]:
			if style == 2:
				_masonry(at.call(side, x, (f0 + iz) / 2), iz - f0, ti)
			else:
				_wall(at.call(side, x, (f0 + iz) / 2), iz - f0, [], ik, ti)
		var b1 := sz - ti / 2
		for x in [-3.0, 0.5, hall_x]:
			_wall(at.call(side, x, (b1 - iz) / 2), b1 + iz, [], W if style == 2 else ik, ti)
		_bearing = true

		# door leaves, standing open into the rooms (hinge at the jamb)
		for i in n_doors.size():
			if f == 0 and i == 1:
				continue # lobby: wide opening, no door
			var d: Array = n_doors[i]
			_door(at.call(Basis(), d[0] + 0.03, f0 + (d[1] - d[0]) / 2), d[1] - d[0] - 0.05)
		for d in s_doors:
			_door(at.call(Basis(), d[1] - 0.03, b1 - (d[1] - d[0]) / 2), d[1] - d[0] - 0.05)

		_furnish(at, f, ix, iz, ti, f0, b1)

		# stairs: one flight per storey, solid steps standing on this floor
		var lane: Array = LANE_A if f % 2 == 0 else LANE_B
		var steps := []
		var rise := LEVEL / STEPS
		for i in STEPS:
			var z0: float = STAIR_Z[1] - (i + 1) * RUN if f % 2 == 0 else STAIR_Z[0] + i * RUN
			steps.append(Poly.cuboid(Vector3(lane[0], 0, z0), Vector3(lane[1], (i + 1) * rise, z0 + RUN)))
		_body(C, steps, at.call(Basis(), 0, 0)).bearing = false # solid only for simplicity: holds nothing up

		# slab on top, with a hole over this storey's flight
		var hx0: float = lane[0] - 0.05
		var hx1: float = lane[1] + 0.05
		var hz0: float = STAIR_Z[0]
		var hz1: float = STAIR_Z[1] + 0.05
		var sy := STOREY
		var floor_slab := _body(C, [
			Poly.cuboid(Vector3(-HX, sy, -HZ), Vector3(hx0, sy + SLAB, HZ)),
			Poly.cuboid(Vector3(hx1, sy, -HZ), Vector3(HX, sy + SLAB, HZ)),
			Poly.cuboid(Vector3(hx0, sy, -HZ), Vector3(hx1, sy + SLAB, hz0)),
			Poly.cuboid(Vector3(hx0, sy, hz1), Vector3(hx1, sy + SLAB, HZ)),
		], at.call(Basis(), 0, 0))
		floor_slab.slab = true


# facing: furniture is modelled with its front toward local +z
const FACE_Z := Basis()
const FACE_X := Basis(Vector3.UP, PI / 2)
const FACE_NX := Basis(Vector3.UP, -PI / 2)
const FACE_NZ := Basis(Vector3.UP, PI)


## Loose furniture for one storey. `at` places in tower coords; f0 / b1 = room-side faces
## of the front / back corridor walls; ti = interior wall thickness.
func _furnish(at: Callable, f: int, ix: float, iz: float, ti: float, f0: float, b1: float) -> void:
	var h := ti / 2
	# living room (front west): sofa facing a TV cabinet, coffee table, armchair, bookshelf
	_sofa(at.call(FACE_X, -ix + 0.46, 3.6), 2.0)
	_table(at.call(FACE_X, -5.6, 3.6), Vector3(1.0, 0.45, 0.55))
	_crate(at.call(FACE_NX, -2.0 - h - 0.23, 3.6), Vector3(1.6, 0.45, 0.45))
	_sofa(at.call(FACE_NZ, -3.4, iz - 0.5), 0.9)
	_shelf(at.call(FACE_Z, -3.0, f0 + 0.17))
	if f == 0:
		# lobby: benches along the side walls, mailboxes, planters
		_crate(at.call(FACE_X, -2.0 + h + 0.21, 3.6), Vector3(1.6, 0.45, 0.4))
		_crate(at.call(FACE_NX, 2.5 - h - 0.21, 3.6), Vector3(1.6, 0.45, 0.4))
		_crate(at.call(FACE_X, -2.0 + h + 0.16, 5.0), Vector3(1.0, 1.2, 0.3))
		for x in [-1.4, 1.9]:
			_crate(at.call(FACE_Z, x, iz - 0.35, 0.0), Vector3(0.5, 0.6, 0.5), C)
	else:
		# bedroom (front middle): double bed against the east wall, nightstands, wardrobe
		_bed(at.call(FACE_NX, 2.5 - h - 1.05, 3.9), 1.6)
		for z in [2.85, 4.95]:
			_crate(at.call(FACE_NX, 2.5 - h - 0.24, z), Vector3(0.45, 0.5, 0.45))
		_crate(at.call(FACE_X, -2.0 + h + 0.31, 4.6), Vector3(1.2, 2.0, 0.6))
	# child's room (front east): single bed, desk under the side window, chair, wardrobe
	_bed(at.call(FACE_X, 2.5 + h + 1.05, iz - 0.6), 0.9)
	_table(at.call(FACE_NX, ix - 0.31, 3.65), Vector3(1.2, 0.75, 0.6))
	_chair(at.call(FACE_X, ix - 0.95, 3.65))
	_crate(at.call(FACE_Z, ix - 0.61, f0 + 0.31), Vector3(1.2, 2.0, 0.6))
	# kitchen (back west): counter under the window, fridge in the corner, dining table
	_crate(at.call(FACE_Z, -5.6, -iz + 0.31), Vector3(2.4, 0.9, 0.6))
	_crate(at.call(FACE_Z, -ix + 0.34, -iz + 0.34), Vector3(0.65, 1.85, 0.65), C)
	_table(at.call(FACE_Z, -5.4, -2.8), Vector3(1.4, 0.75, 0.8))
	for x in [-5.75, -5.05]:
		_chair(at.call(FACE_Z, x, -3.45))
		_chair(at.call(FACE_NZ, x, -2.15))
	# bathroom (back middle): tub under the high window, toilet, sink cabinet
	_tub(at.call(FACE_Z, -1.25, -iz + 0.39))
	_toilet(at.call(FACE_NX, 0.5 - h - 0.3, -3.3))
	_crate(at.call(FACE_X, -3.0 + h + 0.23, -2.7), Vector3(0.6, 0.85, 0.45), C)
	# study (back east): desk under the window, chair, bookshelf, day bed
	_table(at.call(FACE_Z, 2.3, -iz + 0.31), Vector3(1.2, 0.75, 0.6))
	_chair(at.call(FACE_NZ, 2.3, -iz + 0.95))
	_shelf(at.call(FACE_NX, 4.5 - h - 0.17, -3.0))
	_bed(at.call(FACE_X, 0.5 + h + 1.05, b1 - 1.0), 0.9)


func _table(xf: Transform3D, size := Vector3(1.2, 0.75, 0.7)) -> void:
	var parts := [_part(Vector3(size.x, 0.05, size.z), 0, size.y - 0.025, 0)]
	for sx in [-1, 1]:
		for sz in [-1, 1]:
			parts.append(_part(Vector3(0.06, size.y - 0.05, 0.06), sx * (size.x / 2 - 0.05), (size.y - 0.05) / 2, sz * (size.z / 2 - 0.05)))
	_body(W, parts, xf, false)


## Solid block standing on the floor: cabinets, wardrobes, counters, benches, fridge.
func _crate(xf: Transform3D, size: Vector3, kind := W) -> void:
	_box(kind, size, xf * _at(0, size.y / 2, 0), false)


func _chair(xf: Transform3D) -> void:
	var parts := [_part(Vector3(0.44, 0.04, 0.44), 0, 0.45, 0), _part(Vector3(0.44, 0.42, 0.04), 0, 0.68, -0.2)]
	for sx in [-0.19, 0.19]:
		for sz in [-0.19, 0.19]:
			parts.append(_part(Vector3(0.04, 0.43, 0.04), sx, 0.215, sz))
	_body(W, parts, xf, false)


## Bed `w` wide, 2 m long, headboard at local -z.
func _bed(xf: Transform3D, w: float) -> void:
	_body(W, [_part(Vector3(w, 0.45, 2.0), 0, 0.225, 0), _part(Vector3(w + 0.04, 0.9, 0.06), 0, 0.45, -1.03)], xf, false)


## Sofa `w` wide (0.9 = armchair), back at local -z.
func _sofa(xf: Transform3D, w: float) -> void:
	_body(W, [
		_part(Vector3(w, 0.42, 0.9), 0, 0.21, 0),
		_part(Vector3(w, 0.45, 0.2), 0, 0.645, -0.35),
		_part(Vector3(0.15, 0.25, 0.7), -(w / 2 - 0.075), 0.545, 0.1),
		_part(Vector3(0.15, 0.25, 0.7), w / 2 - 0.075, 0.545, 0.1),
	], xf, false)


## Open bookshelf 0.9 x 1.8 x 0.32, back at local -z.
func _shelf(xf: Transform3D) -> void:
	var parts := [_part(Vector3(0.9, 1.8, 0.02), 0, 0.9, -0.15)]
	for sx in [-0.44, 0.44]:
		parts.append(_part(Vector3(0.02, 1.8, 0.3), sx, 0.9, 0))
	for k in 5:
		parts.append(_part(Vector3(0.86, 0.02, 0.3), 0, 0.01 + k * 0.44, 0))
	_body(W, parts, xf, false)


func _tub(xf: Transform3D) -> void:
	_body(C, [
		_part(Vector3(1.7, 0.08, 0.75), 0, 0.04, 0),
		_part(Vector3(1.7, 0.47, 0.07), 0, 0.315, -0.34),
		_part(Vector3(1.7, 0.47, 0.07), 0, 0.315, 0.34),
		_part(Vector3(0.07, 0.47, 0.61), -0.815, 0.315, 0),
		_part(Vector3(0.07, 0.47, 0.61), 0.815, 0.315, 0),
	], xf, false)


## Toilet: bowl block + cistern at local -z (against the wall).
func _toilet(xf: Transform3D) -> void:
	_body(C, [_part(Vector3(0.38, 0.42, 0.5), 0, 0.21, 0.05), _part(Vector3(0.4, 0.4, 0.18), 0, 0.6, -0.2)], xf, false)


## Door leaf `w` wide, standing open along local z (xf = middle of its bottom edge).
## Frozen like the walls: a 4 cm panel on its edge would topple as a loose body.
func _door(xf: Transform3D, w: float) -> void:
	_box(W, Vector3(0.04, 2.1, w), xf * _at(0, 1.05, 0)).bearing = false


const OPEN_TOP := 2.2 # top of doors/windows
# concrete wall pieces: [max course height, max piece length] (precast panels)
const PIECE := Vector2(1.5, 2.0)
const BOARD := 0.5 # timber walls: vertical boards, max width
const UPRIGHT := Basis(Vector3.BACK, PI / 2) # local x -> up
const HEADER := 0.15 # timber beam over each opening, bearing 0.2 m on each side


## A wall along local x (xf = centre of its base), built in courses: course breaks at
## the sills and at OPEN_TOP, each course cut into separate bodies with joints staggered
## between courses. Above an opening joints only fall over solid wall, so every lintel
## piece bears on both sides. Glass panes are separate bodies.
## holes: [x0, x1, sill]; sill 0 = door.
func _wall(xf: Transform3D, length: float, holes: Array, kind: int, t: float) -> void:
	var lim := PIECE
	var ys := [0.0, OPEN_TOP, STOREY]
	for o in holes:
		if o[2] > 0.0 and not ys.has(o[2]):
			ys.append(o[2])
		if o[2] > 0.0:
			var gt := OPEN_TOP - 0.01
			_box(G, Vector3(o[1] - o[0] - 0.02, gt - o[2], 0.02), xf * _at((o[0] + o[1]) / 2, (o[2] + gt) / 2, 0))
	if kind == W:
		_boards(xf, length, holes, t)
		return
	ys.sort()
	var courses := [] # [y0, y1]
	for i in ys.size() - 1:
		var n := ceili((ys[i + 1] - ys[i]) / lim.x - 0.01)
		for k in n:
			courses.append([lerpf(ys[i], ys[i + 1], float(k) / n), lerpf(ys[i], ys[i + 1], float(k + 1) / n)])
	var below := [[-length / 2, length / 2]] # solid runs of the course below (the floor: all)
	for ci in courses.size():
		var y0: float = courses[ci][0]
		var y1: float = courses[ci][1]
		var runs := _solid_runs(length, holes, (y0 + y1) / 2)
		for run in runs:
			var x: float = run[0]
			var first := lim.y * (0.5 if ci % 2 else 1.0) # stagger
			while x < run[1] - 0.01:
				var cut := _cut(x, run[1], first if x == run[0] else lim.y, below)
				_box(kind, Vector3(cut - x, y1 - y0, t), xf * _at((x + cut) / 2, (y0 + y1) / 2, 0))
				x = cut
		below = runs


## Timber wall of vertical boards (each its own body). Over every opening a header beam
## reaches 0.2 m past both jambs; boards stand under it (jambs) and on it (above openings).
func _boards(xf: Transform3D, length: float, holes: Array, t: float) -> void:
	var l2 := length / 2
	var xs := [-l2, l2]
	var heads := []
	for o in holes:
		var h := [maxf(o[0] - 0.2, -l2), minf(o[1] + 0.2, l2)]
		heads.append(h)
		xs += [o[0], o[1], h[0], h[1]]
		_box(W, Vector3(h[1] - h[0], HEADER, t), xf * _at((h[0] + h[1]) / 2, OPEN_TOP + HEADER / 2, 0))
	xs.sort()
	for i in xs.size() - 1:
		var a: float = xs[i]
		var b: float = xs[i + 1]
		if b - a < 0.01:
			continue
		var m := (a + b) / 2
		var spans := [[0.0, STOREY]]
		for k in holes.size():
			if m > holes[k][0] and m < holes[k][1]:
				spans = [[0.0, holes[k][2]], [OPEN_TOP + HEADER, STOREY]]
				break
			if m > heads[k][0] and m < heads[k][1]:
				spans = [[0.0, OPEN_TOP], [OPEN_TOP + HEADER, STOREY]]
		var n := ceili((b - a) / BOARD - 0.01)
		for j in n:
			var x0 := lerpf(a, b, float(j) / n)
			var x1 := lerpf(a, b, float(j + 1) / n)
			for sp in spans:
				if sp[1] - sp[0] > 0.02:
					# built on its side: wood grain runs along local x, so local x = up
					_box(W, Vector3(sp[1] - sp[0], x1 - x0, t), xf * Transform3D(UPRIGHT, Vector3((x0 + x1) / 2, (sp[0] + sp[1]) / 2, 0)))


## Solid x-runs of the wall at height y (openings span sill..OPEN_TOP).
func _solid_runs(length: float, holes: Array, y: float) -> Array:
	var runs := []
	var x := -length / 2
	var hs := holes.duplicate()
	hs.sort_custom(func(a, b): return a[0] < b[0])
	for o in hs:
		if y > o[2] and y < OPEN_TOP:
			if o[0] > x + 0.01:
				runs.append([x, o[0]])
			x = o[1]
	if length / 2 > x + 0.01:
		runs.append([x, length / 2])
	return runs


## Where to end a piece that starts at x in a run ending at `end`: about `want` long,
## but only over solid wall below (a joint over an opening would leave a piece hanging),
## and never leaving a sliver.
func _cut(x: float, end: float, want: float, below: Array) -> float:
	if end - x <= want + 0.3:
		return end
	var best := end
	for x2 in [x + want, x + want - 0.25, x + want + 0.25, x + want - 0.5, x + want + 0.5]:
		if x2 < x + 0.3 or x2 > end - 0.3:
			continue
		for r in below:
			if x2 > r[0] + 0.15 and x2 < r[1] - 0.15:
				return x2
	# no solid spot nearby: carry on to the next one past it
	for r in below:
		if r[0] + 0.15 > x + want and r[0] + 0.15 < end - 0.3:
			best = minf(best, r[0] + 0.15)
	return best


## Running-bond block wall along local x, full storey height; each block its own body.
func _masonry(xf: Transform3D, length: float, t: float) -> void:
	var bl := 1.0
	var bh := 0.375
	for row in int(round(STOREY / bh)):
		var x := -length / 2
		var first := bl / 2 if row % 2 else bl
		while x < length / 2 - 0.01:
			var w := minf(first if x == -length / 2 else bl, length / 2 - x)
			_box(C, Vector3(w, bh, t), xf * _at(x + w / 2, bh * (row + 0.5), 0))
			x += w
