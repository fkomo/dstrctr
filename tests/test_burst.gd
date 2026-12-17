## Run: godot --headless --path . --script res://tests/test_burst.gd
## Like a player holding the trigger: after rockets, bursts of bullets (every 6 frames)
## at one spot of a big piece. Every shot must take something out (no "decal only").
extends SceneTree

const Mats = preload("res://mats.gd")
const Rocket = preload("res://rocket.gd")

var frame := 0
var rng := RandomNumberGenerator.new()
var fails := 0
var bursts := 0
var targets := []
var cur := -1
var shot := 0
var aim := [] # [from, world point] fixed for the burst, like the crosshair
var vol_prev := 0.0
var dud := 0
var dud_info := []
var last := [] # [body hit by the previous shot, its volume before]
var self_duds := 0
var other_duds := {}


func _initialize() -> void:
	rng.seed = 11
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func _vol(b) -> float:
	var v := 0.0
	for c in b.chunks:
		v += c.volume()
	return v


func _space() -> PhysicsDirectSpaceState3D:
	return root.get_world_3d().direct_space_state


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, from + (to - from).normalized() * 50.0)
	q.collision_mask = 1 # same as the player's bullet
	return _space().intersect_ray(q)


func _next() -> void:
	cur += 1
	while cur < targets.size():
		var b = targets[cur]
		if is_instance_valid(b) and not b.is_queued_for_deletion() and not b.chunks.is_empty():
			var c: Vector3 = b.center()
			for k in 8:
				var from := c + Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.2, 0.6), rng.randf_range(-1, 1)).normalized() * 3.0
				var h := _ray(from, c)
				if not h.is_empty() and h.collider == b:
					aim = [from, h.position]
					shot = 0
					dud = 0
					dud_info = []
					vol_prev = _vol(b)
					bursts += 1
					return
		cur += 1


func _fire() -> void:
	var h := _ray(aim[0], aim[1])
	if h.is_empty() or not h.collider.has_method("hit"):
		return
	var b = h.collider
	last = [b, _vol(b), h.position]
	b.hit(h.position, (aim[1] - aim[0]).normalized(), 9.0, 0.08)


func _physics_process(_d: float) -> bool:
	frame += 1
	if frame == 30:
		var parent: Node = get_first_node_in_group(&"destructible").get_parent()
		for k in 16:
			var r := Rocket.new()
			var to := Vector3(rng.randf_range(-7, 7), rng.randf_range(0.5, 9), -12 + rng.randf_range(-5, 5))
			var from := to + Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized() * 25.0
			r.vel = (to - from).normalized() * Rocket.SPEED
			r.position = from
			parent.add_child(r)
	if frame == 360:
		for b in get_nodes_in_group(&"destructible"):
			if b.kind != Mats.GLASS and not b.slab and _vol(b) > 0.05:
				targets.append(b)
		targets.shuffle()
		targets.resize(mini(targets.size(), 60))
		_next()
	if frame <= 360 or cur >= targets.size():
		if cur >= targets.size():
			print("bursts %d, bursts with dud shots %d; duds on the aimed body %d, on other bodies %s" % [bursts, fails, self_duds, other_duds])
			print("burst tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
			quit(1 if fails else 0)
			return true
		return false
	var b = targets[cur]
	if frame % 6 == 0:
		if not last.is_empty() and is_instance_valid(last[0]) and not last[0].is_queued_for_deletion():
			var o = last[0]
			if o._busy:
				pass # still working; judged as a non-dud
			elif _vol(o) >= last[1] - 1e-7:
				dud += 1
				var what := "TARGET" if o == b else "other %s vol %.6f layer %d frozen %s" % [Mats.NAMES[o.kind], last[1], o.collision_layer, o.freeze]
				if o == b:
					self_duds += 1
				else:
					var key := "vol<MIN_VOL" if last[1] < 0.0004 else "vol>=MIN_VOL"
					other_duds[key] = other_duds.get(key, 0) + 1
				if dud_info.size() < 4:
					dud_info.append("shot %d hit %s, chunks %d, dist to its chunks %.4f" % [shot, what, o.chunks.size(), _min_dist(o, last[2])])
		last = []
		if shot < 15 and is_instance_valid(b):
			_fire()
			shot += 1
		elif shot >= 15:
			if dud > 0:
				fails += 1
				print("FAIL %s vol %.3f: %d/15 shots did nothing" % [Mats.NAMES[b.kind] if is_instance_valid(b) else "?", vol_prev, dud])
				for s2 in dud_info:
					print("     ", s2)
			_next()
	return false


func _min_dist(b, wp: Vector3) -> float:
	var p: Vector3 = b.to_local(wp)
	var m := INF
	for c in b.chunks:
		m = minf(m, c.dist(p))
	return m
