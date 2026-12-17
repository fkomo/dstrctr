## A rigid body of one material made of convex chunks (Poly, body-local coords).
## hit() Voronoi-fractures chunks near the impact: cells near it fly off as debris,
## the rest stay; disconnected groups become separate bodies.
## The geometry runs on a worker thread; results are applied on the main thread
## within a per-frame time budget (see Runner).
extends RigidBody3D

const Mats = preload("res://mats.gd")
const Fx = preload("res://fx.gd")

const MIN_VOL := 0.0004 # m^3, chunks below this are knocked off whole instead of fractured
const TINY_VOL := 0.00005 # debris below this despawns after a while
const MIN_RADIUS := 0.04 # damage radius below which nothing breaks
const SHELL_SEEDS := 14
const IMPACT_MIN_VOL := 0.01 # m^3, smaller bodies don't break on impact (stops shard cascades)
const MAX_DEBRIS := 300 # single-cell debris bodies alive at once; oldest are removed first
const APPLY_BUDGET_MS := 6.0 # main-thread time per physics frame for applying fractures
const LAYER_SOLID := 1
const LAYER_SMALL := 2 # small debris: hits world + big bodies, not other small debris
const KNOCK_LOOSE := 2.0 # m/s: a hit that would move a frozen piece faster than this unfreezes it
const CHECK_BUDGET_MS := 2.5 # main-thread time per physics frame for support checks
const CRACK_CELL := 2.5 # m, size of slab pieces when a floor cracks
const DUST_DV := 2.5 # m/s: a heavy piece landing/slamming at least this hard raises dust
const DUST_MASS := 150.0 # kg
const DUST_PER_FRAME := 4 # clouds per physics frame, all bodies together
const STOREY_CHECK_FRAMES := 30 # storey loads are re-checked at most this often after a change
const MONITOR_ON := 1.5 # m/s: contact reports on above this speed (only fast pieces can hit hard)
const MONITOR_OFF := 0.5 # m/s: and off again below this
const IMPACT_BODY_LIMIT := 900 # above this many loose (non-frozen) bodies, landing pieces stay whole (frame-time guard)

var kind := Mats.CONCRETE
var size := Vector3.ONE # only for the initial box
var chunks: Array = [] # of Poly
var _nodes := {} # Poly -> [MeshInstance3D, CollisionShape3D]
var _v_prev := Vector3.ZERO
var _monitoring := false
var _grace := 0.25 # s; no impact breaking (spawn settling, our own impulses)
var _impact_ok := true
var _dust_cd := 0.0
static var _dust_frame := -1
static var _dust_count := 0
var _busy := false # a fracture job for this body is in flight
var _pending := [] # hits that arrived while busy
var structural := false # part of a building: starts frozen (static) until it loses support
var _wbox := AABB()
var _wbox_ok := false
var _sections := {} # world height -> section area; cleared when the chunks change
var bearing := true # carries load: counts toward its storey's capacity, floors may rest on it (not stairs, doors, partitions)
var slab := false # a floor: cracks where it reaches beyond Mats.SPAN from its supports
var spawned := false # created by fracture (starts awake, never frozen)
var _rest := Transform3D() # pose when placed/spawned; "moved" is measured from here

static var _runner: Runner
static var _debris: Array[WeakRef] = []


## Applies finished fracture jobs on the main thread, oldest first, within a time budget.
class Runner extends Node:
	var jobs := [] # [task_id, WeakRef(body), result Dictionary]
	var checks := [] # frozen bodies whose support must be re-checked
	var queued := {} # bodies in `checks`: each waits once (duplicates grew the queue past 100k in big collapses)
	var watch := {} # dynamic body still holding up frozen ones -> [those frozen bodies]
	var wake := [] # just unfrozen: woken next frame, once the body is really dynamic
	var storeys_dirty := false # structure changed: re-check storey loads
	var storeys_cd := 0

	func _physics_process(_dt: float) -> void:
		var t0 := Time.get_ticks_usec()
		var i := 0
		while i < jobs.size():
			var j: Array = jobs[i]
			if not WorkerThreadPool.is_task_completed(j[0]):
				i += 1
				continue
			WorkerThreadPool.wait_for_task_completion(j[0])
			jobs.remove_at(i)
			var b = j[1].get_ref()
			if b != null and b.is_inside_tree():
				b._apply(j[2])
			if (Time.get_ticks_usec() - t0) / 1000.0 > APPLY_BUDGET_MS:
				break
		for b in wake:
			if is_instance_valid(b):
				b.sleeping = false
				b.apply_central_impulse(Vector3.DOWN * b.mass * 0.01) # impulses always wake
		wake.clear()
		# support checks; collapse spreads upward as far as the time budget allows each frame
		var t1 := Time.get_ticks_usec()
		while not checks.is_empty() and Time.get_ticks_usec() - t1 < CHECK_BUDGET_MS * 1000.0:
			var b = checks.pop_front()
			queued.erase(b)
			if is_instance_valid(b) and b.is_inside_tree():
				b._check_support()
		storeys_cd -= 1
		if storeys_dirty and storeys_cd <= 0:
			storeys_dirty = false
			storeys_cd = STOREY_CHECK_FRAMES
			_check_storeys()
		for w in watch.keys():
			if not is_instance_valid(w):
				watch.erase(w)
			elif w._moved():
				# re-check what rested on it at its old pose (it may already be far away)
				for d in watch[w]:
					queue(d)
				watch.erase(w)


	func queue(b) -> void:
		if is_instance_valid(b) and not queued.has(b):
			queued[b] = true
			checks.append(b)


	## Every storey (the space under a slab) must carry the weight of everything frozen
	## above it on the wall section that's left, checked at a few heights. An overloaded
	## storey is crushed; the support checks then bring down what stood on it.
	## shortcut: storeys are found from slabs and the ground is at y=0; one load sum per
	## storey, no load paths through individual walls.
	func _check_storeys() -> void:
		var held := []
		var tops := {} # slab bottom -> slab top
		for b in get_tree().get_nodes_in_group(&"held"):
			if b.structural and not b.chunks.is_empty() and not b.is_queued_for_deletion():
				var box: AABB = b._world_box()
				held.append([b, box])
				if b.slab:
					var y := snappedf(box.position.y, 0.05)
					tops[y] = maxf(tops.get(y, -INF), box.end.y)
		var ys := PackedFloat64Array(tops.keys())
		ys.sort()
		# bucket by storey: storey i holds the pieces whose bottom is below slab ys[i]
		var storeys := []
		storeys.resize(ys.size() + 1)
		var mass := PackedFloat64Array()
		mass.resize(ys.size() + 1)
		for i in storeys.size():
			storeys[i] = []
		for e in held:
			var i := ys.bsearch(e[1].position.y + 0.01)
			storeys[i].append(e)
			mass[i] += e[0].mass
		var higher := 0.0 # mass of the storeys above the one being checked
		for i in range(ys.size(), -1, -1):
			if i < ys.size():
				var floor_y: float = tops[ys[i - 1]] if i > 0 else 0.0
				for k in 4:
					var h := lerpf(floor_y, ys[i], (k + 0.5) / 4.0)
					var load := higher
					var cap := 0.0
					for e in storeys[i]:
						var box: AABB = e[1]
						if box.position.y >= h:
							load += e[0].mass
						elif box.end.y > h and not e[0].slab and e[0].bearing:
							cap += e[0].section_area(h) * Mats.BEARING[e[0].kind]
					if load * 9.81 > cap:
						_crush(storeys[i], h)
						return # one storey per pass; the next pass sees what's left
			higher += mass[i]


	## Everything standing in the failed storey gives way: it holds nothing up any more,
	## the pieces through the failing height break, all get knocked over.
	func _crush(pieces: Array, h: float) -> void:
		for e in pieces:
			var b = e[0]
			if b.slab:
				continue
			b.structural = false
			b.unfreeze()
			var dir := Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized()
			if e[1].position.y < h and e[1].end.y > h:
				b.hit(b.center(), dir, b.mass * 1.5, 0.5)
			else:
				b.apply_impulse(dir * b.mass * 1.5, b.center() + Vector3.UP * 0.3 - b.global_position)


func _ready() -> void:
	add_to_group(&"destructible")
	physics_material_override = Mats.physics(kind)
	max_contacts_reported = 4 # contact_monitor itself is switched on only while moving fast (see _integrate_forces)
	if chunks.is_empty():
		chunks = [Poly.box(size)]
	for c in chunks:
		_add_nodes(c)
	_update_mass()
	if not spawned:
		if structural:
			freeze = true # static: no creep in tall stacks; physics takes over when support is lost
			add_to_group(&"held")
		else:
			sleeping = true # placed at rest; wakes on contact or impulse
	_rest = global_transform


func _add_nodes(c: Poly) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = c.mesh()
	mi.material_override = Mats.material(kind)
	mi.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	if kind == Mats.GLASS:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var cs := CollisionShape3D.new()
	cs.shape = c.shape()
	add_child(cs)
	_nodes[c] = [mi, cs]


func _remove_nodes(c: Poly) -> void:
	for n in _nodes[c]:
		n.queue_free()
	_nodes.erase(c)


func _update_mass() -> void:
	var v := _vol(chunks)
	mass = maxf(Mats.DENSITY[kind] * v, 0.01)
	_impact_ok = v >= IMPACT_MIN_VOL
	var small := v < MIN_VOL
	collision_layer = LAYER_SMALL if small else LAYER_SOLID
	collision_mask = LAYER_SOLID if small else LAYER_SOLID | LAYER_SMALL
	var ext := _local_aabb(chunks).size
	continuous_cd = ext[ext.min_axis_index()] < 0.15


static func _local_aabb(list: Array) -> AABB:
	if list.is_empty():
		return AABB() # body emptied by a fracture, freed at frame end
	var b: AABB = list[0].aabb()
	for c in list:
		b = b.merge(c.aabb())
	return b


static func _com(list: Array) -> Vector3:
	var s := Vector3.ZERO
	var v := 0.0
	for c in list:
		s += c.centroid() * c.volume()
		v += c.volume()
	return s / v if v > 0 else Vector3.ZERO


static func _vol(list: Array) -> float:
	var v := 0.0
	for c in list:
		v += c.volume()
	return v


func center() -> Vector3:
	return global_transform * _com(chunks)


## Horizontal cross-section area [m^2] of this body at world height h.
func section_area(h: float) -> float:
	if _sections.has(h):
		return _sections[h]
	var n := global_basis.transposed() * Vector3.UP
	var d := h - global_position.y
	var a := 0.0
	for c in chunks:
		var b: AABB = global_transform * c.aabb()
		if b.position.y >= h or b.end.y <= h:
			continue
		var s = c.clip(n, d + 0.05)
		if s != null:
			s = s.clip(-n, -(d - 0.05))
		if s != null:
			a += s.volume() / 0.1
	if freeze: # frozen bodies don't move, so the area stays valid until the chunks change
		_sections[h] = a
	return a


## Projected area seen from world direction `dir` (for blast loading).
func area_facing(dir: Vector3) -> float:
	var l := global_basis.transposed() * dir
	var s := _local_aabb(chunks).size
	return absf(l.x) * s.y * s.z + absf(l.y) * s.x * s.z + absf(l.z) * s.x * s.y


## Impact breaking: a sudden velocity change (minus gravity) above the material's
## BREAK_DV fractures the body at its contact point.
func _impact_dust(pos: Vector3, s: float) -> void:
	if is_inside_tree():
		Fx.impact_dust(get_parent(), pos, kind, s)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var v := state.linear_velocity
	var dvv := v - _v_prev - state.total_gravity * state.step
	var dv := dvv.length()
	_v_prev = v
	# contact reports cost a lot with thousands of pieces awake: only for pieces fast enough to hit hard
	var s2 := v.length_squared()
	if (not _monitoring and s2 > MONITOR_ON * MONITOR_ON) or (_monitoring and s2 < MONITOR_OFF * MONITOR_OFF):
		_monitoring = not _monitoring
		set_deferred(&"contact_monitor", _monitoring)
	_grace -= state.step
	_dust_cd -= state.step
	if dv > DUST_DV and mass > DUST_MASS and _dust_cd <= 0 and kind != Mats.GLASS and state.get_contact_count() > 0:
		var f := Engine.get_physics_frames()
		if f != _dust_frame:
			_dust_frame = f
			_dust_count = 0
		if _dust_count < DUST_PER_FRAME:
			_dust_count += 1
			_dust_cd = 0.5
			var e := 0.5 * mass * dv * dv
			_impact_dust.call_deferred(state.get_contact_local_position(0), clampf(sqrt(e / 20000.0), 0.5, 4.0))
	if _grace > 0 or dv < 2.0:
		return
	if state.get_contact_count() == 0:
		# slammed while resting (not monitored): break around the mass centre instead of the contact
		var limit0: float = Mats.BREAK_DV[kind]
		if not _monitoring and _impact_ok and dv >= limit0 and _loose_count() < IMPACT_BODY_LIMIT:
			var r0 := clampf(0.15 + (dv / limit0 - 1.0) * 0.25, 0.15, 0.8)
			hit.call_deferred(state.transform * _com(chunks), -dvv / dv, 0.0, r0)
			_grace = 0.3
		return
	var struck := false
	# frozen pieces don't simulate, so a falling piece passes the blow on to what it lands on
	for i in state.get_contact_count():
		var o = state.get_contact_collider_object(i)
		if o == null or o == self or not o.has_method("hit") or not o.freeze or dv < Mats.BREAK_DV[o.kind]:
			continue
		var r2 := clampf(0.15 + (dv / Mats.BREAK_DV[o.kind] - 1.0) * 0.25, 0.15, 0.8)
		var imp := minf(mass * dv * 0.5, o.mass * KNOCK_LOOSE * 1.5) # enough to knock loose, never a launch
		o.hit.call_deferred(state.get_contact_collider_position(i), state.get_contact_local_normal(i), imp, r2)
		struck = true
	var limit: float = Mats.BREAK_DV[kind]
	if _impact_ok and dv >= limit and _loose_count() < IMPACT_BODY_LIMIT:
		var best := 0
		for i in state.get_contact_count():
			if state.get_contact_impulse(i).length() > state.get_contact_impulse(best).length():
				best = i
		var r := clampf(0.15 + (dv / limit - 1.0) * 0.25, 0.15, 0.8)
		hit.call_deferred(state.get_contact_local_position(best), -state.get_contact_local_normal(best), 0.0, r)
		struck = true
	if struck:
		_grace = 0.3


func _loose_count() -> int:
	return get_tree().get_node_count_in_group(&"destructible") - get_tree().get_node_count_in_group(&"held")


## point/dir in world space, impulse in N*s, radius = damage radius in metres before material scaling.
## melt: the broken-off cells vanish instead of becoming debris bodies (laser).
func hit(point: Vector3, dir: Vector3, impulse: float, radius: float, melt := false) -> void:
	_grace = maxf(_grace, 0.1) # our own impulse is not an impact
	var r: float = radius * Mats.FRAGILITY[kind]
	if r < MIN_RADIUS:
		if freeze and impulse / mass > KNOCK_LOOSE:
			unfreeze()
		apply_impulse(dir * impulse, point - global_position)
		return
	if _busy:
		_pending.append([point, dir, impulse, radius, melt])
		return
	_busy = true
	for c in chunks: # fill caches here so the worker only reads shared chunks
		c.points()
		c.centroid()
	var job := {"point": point, "dir": dir, "impulse": impulse, "p": to_local(point), "r": r, "melt": melt}
	var task := WorkerThreadPool.add_task(_compute.bind(kind, chunks.duplicate(), job["p"], r, randi(), job))
	_ensure_runner()
	_runner.jobs.append([task, weakref(self), job])


## Worker thread: pure geometry, touches no nodes. Writes keep/debris/comps into `out`.
static func _compute(k: int, list: Array, p: Vector3, r: float, seed_val: int, out: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var keep := []
	var debris := []
	var affected := []
	for c in list:
		if c.dist(p) > r:
			keep.append(c)
		elif c.volume() < MIN_VOL:
			debris.append(c)
		else:
			affected.append(c)
	if not affected.is_empty():
		var parts := _fracture(k, affected, p, r, rng)
		keep.append_array(parts[0])
		debris.append_array(parts[1])
	var comps := _components(keep) if not keep.is_empty() else []
	comps.sort_custom(func(a, b): return _vol(a) > _vol(b))
	for c in keep + debris: # warm caches off the main thread
		c.points()
		c.centroid()
	out["keep"] = keep
	out["debris"] = debris
	out["comps"] = comps


## Main thread: turn a finished job into bodies.
func _apply(job: Dictionary) -> void:
	_busy = false
	var point: Vector3 = job["point"]
	var dir: Vector3 = job["dir"]
	var impulse: float = job["impulse"]
	var p: Vector3 = job["p"]
	var r: float = job["r"]
	var keep: Array = job["keep"]
	var debris: Array = job["debris"]
	var comps: Array = job["comps"]
	if job.has("crack"):
		var comps0: Array = job["comps"]
		for k in range(comps0.size() - job["falling"], comps0.size()):
			Fx.debris(get_parent(), global_transform * _com(comps0[k]), Vector3.UP, kind, 2.5)
	if keep.is_empty() and debris.size() == 1:
		apply_impulse(dir * impulse, point - global_position) # already a single small piece
	else:
		_rebuild(point, dir, impulse, p, r, keep, [] if job.get("melt", false) else debris, comps, job.get("held", 1))
	if not _pending.is_empty() and is_inside_tree() and not is_queued_for_deletion():
		var h: Array = _pending.pop_front()
		hit(h[0], h[1], h[2], h[3], h[4])


## The first `held` groups stay part of the structure (frozen); the others move.
func _rebuild(point: Vector3, dir: Vector3, impulse: float, p: Vector3, r: float, keep: Array, debris: Array, comps: Array, held := 1) -> void:
	if structural and freeze:
		_ensure_runner()
		_runner.storeys_dirty = true
	var ldir := global_basis.transposed() * dir
	if not debris.is_empty():
		Fx.debris(get_parent(), point, -dir, kind, clampf(debris.size() / 10.0, 0.4, 3.0))
	var old_box := _local_aabb(chunks)
	var com_w := global_transform * _com(chunks)
	var v0 := linear_velocity
	var w0 := angular_velocity
	var density: float = Mats.DENSITY[kind]

	# debris: half the impulse, shared; small craters spall back out, big breaks fly along the hit
	var speed := clampf(impulse * 0.5 / maxf(_vol(debris) * density, 0.001), 1.0, 25.0)
	var spent := 0.0
	for c in debris:
		var out: Vector3 = (c.centroid() - p).normalized()
		var vd: Vector3 = (-ldir * 0.7 if r < 0.3 else out + ldir).normalized()
		vd = (global_basis * (vd + _rand_unit() * 0.5)).normalized()
		var s := speed * randf_range(0.5, 1.2)
		spent += c.volume() * density * s
		_track_debris(_spawn([c], _vel_at(c, v0, w0, com_w) + vd * s, _rand_unit() * randf_range(2, 15)))

	# rebuild this body from its largest connected group, the rest become new bodies
	var main: Array = comps[0] if not comps.is_empty() else []
	for c in chunks:
		if not main.has(c):
			if _nodes.has(c):
				_remove_nodes(c)
	for c in main:
		if not _nodes.has(c):
			_add_nodes(c)
	chunks = main
	_sections.clear()
	_wbox_ok = false
	_wake_around(old_box)
	for d in _frozen_on(global_transform * old_box): # whatever rested on the old shape
		_queue_check(d)
	if main.is_empty():
		queue_free()
		return
	for k in range(1, comps.size()):
		var b := _spawn(comps[k], _vel_at(comps[k][0], v0, w0, com_w), w0)
		if k < held and freeze:
			b.structural = true
			b.slab = slab
			b.bearing = bearing
			b.freeze = true
			b.add_to_group(&"held")
			_queue_check(b)
	_update_mass()
	var rest := maxf(impulse - spent, 0.0)
	if freeze:
		if rest / mass > KNOCK_LOOSE:
			unfreeze()
		else:
			_queue_check(self)
	sleeping = false
	apply_impulse(dir * rest, point - global_position)


## Voronoi-split the chunks in `list` around local point p with ONE shared seed set,
## so overlapping craters don't multiply pieces. Returns [kept cells, debris cells].
static func _fracture(k: int, list: Array, p: Vector3, r: float, rng: RandomNumberGenerator) -> Array:
	var total := 0.0
	var nearest: Poly = list[0]
	for c in list:
		total += c.volume()
		if c.dist(p) < nearest.dist(p):
			nearest = c
	var rand_in := func() -> Vector3: # random point inside the union, volume-weighted
		var x := rng.randf() * total
		for c in list:
			x -= c.volume()
			if x <= 0:
				return c.random_point(c.aabb(), rng)
		return list[-1].random_point(list[-1].aabb(), rng)
	var inside := func(q: Vector3) -> bool:
		for c in list:
			if c.contains(q):
				return true
		return false
	var pc := nearest.pull_inside(p)
	var seeds := PackedVector3Array()
	for i in Mats.N_NEAR[k]:
		var off: Vector3 = rand_in.call() - pc
		seeds.append(pc + off * minf(1.0, r / maxf(off.length(), 1e-6)) * pow(rng.randf(), Mats.CLUSTER[k]))
	# shell ring just outside r bounds the near cells, so a crater stays crater-sized
	for i in SHELL_SEEDS:
		var q: Vector3 = pc + (rand_in.call() - pc).normalized() * r * rng.randf_range(1.4, 2.0)
		if inside.call(q):
			seeds.append(q)
	# far seeds only for big breaks; for bullet craters they'd make wedges that detach whole corners
	for i in Mats.N_FAR[k] if r > 0.3 else 0:
		seeds.append(rand_in.call())

	var s: Vector3 = Mats.GRAIN[k] # Voronoi in grain-scaled space -> elongated wood cells
	var ss := PackedVector3Array()
	for q in seeds:
		ss.append(q * s)
	var keep := []
	var debris := []
	for c in list:
		var cs: Poly = c if s == Vector3.ONE else c.scaled(s)
		for sc in Poly.voronoi(cs, ss):
			var cell: Poly = sc[1] if s == Vector3.ONE else sc[1].scaled(Vector3.ONE / s)
			if cell.volume() < 1e-7:
				continue
			if (sc[0] / s).distance_to(p) <= r:
				debris.append(cell)
			else:
				keep.append(cell)
	return [keep, debris]


## Groups of chunks connected through shared faces.
static func _components(list: Array) -> Array:
	var n := list.size()
	var boxes := []
	for c in list:
		boxes.append(c.aabb().grow(0.003))
	var adj := []
	adj.resize(n)
	for i in n:
		adj[i] = []
	for i in n:
		for j in range(i + 1, n):
			if boxes[i].intersects(boxes[j]) and list[i].touches(list[j]):
				adj[i].append(j)
				adj[j].append(i)
	var seen := {}
	var comps := []
	for i in n:
		if seen.has(i):
			continue
		var comp := []
		var stack := [i]
		seen[i] = true
		while stack:
			var k: int = stack.pop_back()
			comp.append(list[k])
			for j in adj[k]:
				if not seen.has(j):
					seen[j] = true
					stack.append(j)
		comps.append(comp)
	return comps


func _vel_at(c: Poly, v0: Vector3, w0: Vector3, com_w: Vector3) -> Vector3:
	return v0 + w0.cross(global_transform * c.centroid() - com_w)


## New body with the same transform (chunks keep their coords, so textures stay put).
func _spawn(list: Array, v: Vector3, w: Vector3) -> RigidBody3D:
	var b = get_script().new()
	b.spawned = true
	b.kind = kind
	b.chunks = list
	b.transform = global_transform
	get_parent().add_child(b)
	b.linear_velocity = v
	b.angular_velocity = w
	if _vol(list) < TINY_VOL:
		# shortcut: dust-sized debris just vanishes after a while
		b.get_tree().create_timer(randf_range(6, 10)).timeout.connect(b.queue_free)
	return b


## Keep at most MAX_DEBRIS single-cell debris bodies; drop the oldest.
static func _track_debris(b: RigidBody3D) -> void:
	_debris.append(weakref(b))
	while _debris.size() > MAX_DEBRIS:
		var old = _debris.pop_front().get_ref()
		if old != null:
			old.queue_free()


# ---- structural support ------------------------------------------------------------

func _world_box() -> AABB:
	if freeze and _wbox_ok: # frozen bodies don't move: valid until the chunks change
		return _wbox
	_wbox = global_transform * _local_aabb(chunks)
	_wbox_ok = freeze
	return _wbox


func _moved() -> bool:
	return global_position.distance_to(_rest.origin) > 0.02 or (global_basis.y - _rest.basis.y).length() > 0.02


static func _top_slice(b: AABB) -> AABB:
	return AABB(Vector3(b.position.x + 0.02, b.end.y - 0.02, b.position.z + 0.02), Vector3(b.size.x - 0.04, 0.05, b.size.z - 0.04))


func _bodies_in(box: AABB) -> Array:
	var q := PhysicsShapeQueryParameters3D.new()
	var bs := BoxShape3D.new()
	bs.size = box.size.max(Vector3.ONE * 0.01)
	q.shape = bs
	q.transform = Transform3D(Basis(), box.get_center())
	q.collision_mask = LAYER_SOLID
	var out := {} # one result per shape, so dedupe; multi-part walls/slabs report many
	for r in get_world_3d().direct_space_state.intersect_shape(q, 1024):
		out[r.collider] = true
	return out.keys()


## Frozen bodies that may rest on this one: touching it and not lower than its bottom
## (covers things on top and on ledges, e.g. glass on a sill).
func _dependents() -> Array:
	return _frozen_on(_world_box())


func _frozen_on(box: AABB) -> Array:
	var out := []
	for d in _bodies_in(box.grow(0.05)):
		if d != self and d is RigidBody3D and d.freeze and d.has_method("_world_box") and d._world_box().position.y > box.position.y + 0.02:
			out.append(d)
	return out


## A frozen piece stays frozen while its centre of mass is over the contact patches of
## supports that are frozen, the ground, or loose but still standing on such supports.
func _check_support() -> void:
	if not freeze or chunks.is_empty() or is_queued_for_deletion():
		return
	if slab and _busy:
		return # a crack is in flight; its rebuild re-checks
	var patches := _patches(true)
	if slab and not patches.is_empty():
		# floors span only so far from what holds them: crack off the rest
		var inv := global_transform.affine_inverse()
		var lp := []
		for pb in patches:
			lp.append(inv * pb)
		if _needs_crack(chunks, lp, Mats.SPAN[kind]):
			_start_crack(lp)
		return # a slab may overhang its supports (it bends); the span limit is its check
	if not _over(patches):
		unfreeze()


## Would this (loose) piece stand on frozen supports or the ground alone? A loose piece
## clamped between two frozen ones isn't holding anything up.
func _stands() -> bool:
	if _moved():
		return false
	var patches := _patches(false)
	return not patches.is_empty() and (slab or _over(patches))


func _over(patches: Array) -> bool:
	if patches.is_empty():
		return false
	var patch: AABB = patches[0]
	for pb in patches:
		patch = patch.merge(pb)
	var com := center()
	var m := 0.05
	return com.x > patch.position.x - m and com.x < patch.end.x + m and com.z > patch.position.z - m and com.z < patch.end.z + m


## Contact patches (flat world AABBs) between my bottom parts and the tops of what holds me.
func _patches(allow_loose: bool) -> Array:
	var box := _world_box()
	var under := AABB(Vector3(box.position.x + 0.02, box.position.y - 0.03, box.position.z + 0.02), Vector3(box.size.x - 0.04, 0.05, box.size.z - 0.04))
	var sup := [] # supporter part boxes
	for s in _bodies_in(under):
		if s == self:
			continue
		if s is StaticBody3D:
			sup.append(AABB(Vector3(-1e4, -1, -1e4), Vector3(2e4, 1, 2e4))) # ground, top at y=0
		elif s is RigidBody3D and s.has_method("_world_box") and (s.freeze or (allow_loose and s.structural and s._stands())):
			if slab and not s.bearing:
				continue # floors rest only on load-bearing walls, not partitions, doors or stairs
			for sc in s.chunks: # per part, so a breached wall only supports where it still stands
				sup.append(s.global_transform * sc.aabb())
			if not s.freeze:
				_ensure_runner()
				if not _runner.watch.has(s):
					_runner.watch[s] = []
				if not _runner.watch[s].has(self):
					_runner.watch[s].append(self)
	var patches := []
	for c in chunks:
		var cb: AABB = global_transform * c.aabb()
		if cb.position.y > box.position.y + 0.05:
			continue
		for sb in sup:
			if absf(cb.position.y - sb.end.y) > 0.06:
				continue
			var x0 := maxf(cb.position.x, sb.position.x)
			var x1 := minf(cb.end.x, sb.end.x)
			var z0 := maxf(cb.position.z, sb.position.z)
			var z1 := minf(cb.end.z, sb.end.z)
			if x1 > x0 and z1 > z0:
				patches.append(AABB(Vector3(x0, 0, z0), Vector3(x1 - x0, 0, z1 - z0)))
	return patches


static func _dist_rects(p: Vector3, rects: Array) -> float:
	var best := INF
	for r in rects:
		var dx := maxf(maxf(r.position.x - p.x, p.x - r.end.x), 0.0)
		var dz := maxf(maxf(r.position.z - p.z, p.z - r.end.z), 0.0)
		best = minf(best, dx * dx + dz * dz)
	return sqrt(best)


## A chunk needs cracking if its centre is beyond `span` from every support, or it's a
## big chunk with any corner beyond (small chunks are judged by their centre only).
static func _chunk_far(c: Poly, rects: Array, span: float) -> bool:
	if _dist_rects(c.centroid(), rects) > span:
		return true
	var s := c.aabb().size
	if maxf(s.x, s.z) > CRACK_CELL * 1.6:
		for v in c.points():
			if _dist_rects(v, rects) > span:
				return true
	return false


static func _needs_crack(list: Array, rects: Array, span: float) -> bool:
	for c in list:
		if _chunk_far(c, rects, span):
			return true
	return false


func _start_crack(rects: Array) -> void:
	_busy = true
	for c in chunks:
		c.points()
		c.centroid()
	var job := {"point": center(), "dir": Vector3.DOWN, "impulse": 0.0, "p": _com(chunks), "r": 0.0, "crack": true}
	var task := WorkerThreadPool.add_task(_compute_crack.bind(kind, chunks.duplicate(), rects, Mats.SPAN[kind], randi(), job))
	_ensure_runner()
	_runner.jobs.append([task, weakref(self), job])


## Worker thread: split far-reaching chunks on a jittered grid; cells beyond `span`
## from support fall (grouped into connected slabs), the rest stays.
static func _compute_crack(k: int, list: Array, rects: Array, span: float, seed_val: int, out: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var keep := []
	var fall := []
	for c in list:
		if not _chunk_far(c, rects, span):
			keep.append(c)
			continue
		var b: AABB = c.aabb()
		if maxf(b.size.x, b.size.z) <= CRACK_CELL * 1.6:
			fall.append(c)
			continue
		var nx := maxi(1, ceili(b.size.x / CRACK_CELL))
		var nz := maxi(1, ceili(b.size.z / CRACK_CELL))
		var seeds := PackedVector3Array()
		for gx in nx:
			for gz in nz:
				var q: Vector3 = b.position + Vector3((gx + rng.randf_range(0.2, 0.8)) * b.size.x / nx, b.size.y * 0.5, (gz + rng.randf_range(0.2, 0.8)) * b.size.z / nz)
				if c.contains(q):
					seeds.append(q)
		for sc in Poly.voronoi(c, seeds):
			var cell: Poly = sc[1]
			if cell.volume() < 1e-6:
				continue
			if _dist_rects(cell.centroid(), rects) > span:
				fall.append(cell)
			else:
				keep.append(cell)
	var kc := _components(keep) if not keep.is_empty() else []
	kc.sort_custom(func(a, b): return _vol(a) > _vol(b))
	var fc := []
	for c in fall: # each cracked-off cell falls on its own
		fc.append([c])
	for c in keep + fall:
		c.points()
		c.centroid()
	out["keep"] = keep
	out["debris"] = []
	out["comps"] = kc + fc # held parts first (largest stays this body), falling slabs after
	out["falling"] = fc.size()
	out["held"] = kc.size()


func _queue_check(b: Node) -> void:
	_ensure_runner()
	_runner.queue(b)


func _ensure_runner() -> void:
	if not is_instance_valid(_runner):
		_runner = Runner.new()
		get_tree().root.add_child.call_deferred(_runner)


func unfreeze() -> void:
	if not freeze:
		return
	_ensure_runner()
	if structural:
		_runner.storeys_dirty = true
	var deps := _dependents()
	freeze = false
	_wbox_ok = false
	remove_from_group(&"held")
	sleeping = false
	_runner.wake.append(self) # a body leaving freeze can come back asleep (Jolt); wake it next frame
	for o in _bodies_in(_world_box().grow(0.05)): # sleepers resting on it don't notice it's now loose
		if o != self and o is RigidBody3D and not o.freeze:
			_runner.wake.append(o)
	_rest = global_transform
	_runner.watch[self] = deps # re-checked again once it actually moves
	for d in deps:
		if d.kind == Mats.GLASS:
			# a pane set in a wall that comes loose bursts; frozen it would hang the wall up,
			# loose it jitters in the frame forever and keeps the whole pile awake
			Fx.debris(get_parent(), d.center(), Vector3.UP, Mats.GLASS, 1.5)
			d.queue_free()
		else:
			_queue_check(d)


## Wake sleeping bodies resting on/against the old shape so they notice it changed.
func _wake_around(local_box: AABB) -> void:
	var q := PhysicsShapeQueryParameters3D.new()
	var bs := BoxShape3D.new()
	bs.size = local_box.size + Vector3.ONE * 0.3
	q.shape = bs
	q.transform = global_transform * Transform3D(Basis(), local_box.get_center())
	q.collision_mask = LAYER_SOLID | LAYER_SMALL
	for res in get_world_3d().direct_space_state.intersect_shape(q, 256):
		if res.collider is RigidBody3D:
			res.collider.sleeping = false


static func _rand_unit() -> Vector3:
	return Vector3(randfn(0, 1), randfn(0, 1), randfn(0, 1)).normalized()
