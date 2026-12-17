## Run: godot --headless --path . --script res://tests/test_shoot.gd
## Every bullet that hits a wall must take something out of it (no indestructible walls).
extends SceneTree

const Mats = preload("res://mats.gd")
const Rocket = preload("res://rocket.gd")

var frame := 0
var fails := 0
var shots := 0
var pending := [] # [body, volume before, description]
var rng := RandomNumberGenerator.new()
var targets := [] # [from, to]: fixed aim points, fired at again and again like a player would


func _initialize() -> void:
	rng.seed = 7
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func _vol(b) -> float:
	var v := 0.0
	for c in b.chunks:
		v += c.volume()
	return v


func _pick_targets() -> void:
	var space: PhysicsDirectSpaceState3D = root.get_world_3d().direct_space_state
	for b in get_nodes_in_group(&"destructible"):
		if b.slab or b.kind == Mats.GLASS or b.chunks.is_empty() or _vol(b) < 0.005:
			continue
		for n in 3:
			var c: Poly = b.chunks[rng.randi() % b.chunks.size()]
			var i := rng.randi() % c.faces.size()
			if absf(c.normals[i].y) > 0.5:
				continue
			var p := Vector3.ZERO
			var wsum := 0.0
			for q in c.faces[i]:
				var w := rng.randf() + 0.2
				p += q * w
				wsum += w
			p /= wsum
			var wp: Vector3 = b.global_transform * p
			var wn: Vector3 = (b.global_basis * c.normals[i]).normalized()
			var q := PhysicsRayQueryParameters3D.create(wp + wn * 1.5, wp - wn * 0.05)
			var hit := space.intersect_ray(q)
			if not hit.is_empty() and hit.collider == b:
				targets.append([wp + wn * 1.5, -wn])


func _shoot_all() -> void:
	var space: PhysicsDirectSpaceState3D = root.get_world_3d().direct_space_state
	for t in targets:
		var q := PhysicsRayQueryParameters3D.create(t[0], t[0] + t[1] * 3.0)
		var hit := space.intersect_ray(q)
		if hit.is_empty() or not hit.collider.has_method("hit") or hit.collider._busy:
			continue
		var b = hit.collider
		pending.append([b, _vol(b), "%s body %s frozen %s vol %.5f chunks %d layer %d at local %s" % [Mats.NAMES[b.kind], b.name, b.freeze, _vol(b), b.chunks.size(), b.collision_layer, b.to_local(hit.position)]])
		b.hit(hit.position, t[1], 9.0, 0.08)
		shots += 1


## Rockets at the same aim points, once the walls are full of craters (many shapes).
func _rocket_all() -> void:
	var space: PhysicsDirectSpaceState3D = root.get_world_3d().direct_space_state
	var parent: Node = get_first_node_in_group(&"destructible").get_parent()
	for k in range(0, targets.size(), 8):
		var t: Array = targets[k]
		var q := PhysicsRayQueryParameters3D.create(t[0], t[0] + t[1] * 3.0)
		q.collision_mask = 1
		var hit := space.intersect_ray(q)
		if hit.is_empty() or not hit.collider.has_method("hit") or hit.collider._busy:
			continue
		var b = hit.collider
		pending.append([b, _vol(b), "ROCKET %s body %s chunks %d" % [Mats.NAMES[b.kind], b.name, b.chunks.size()]])
		var r := Rocket.new()
		r.vel = t[1] * Rocket.SPEED
		r.position = t[0]
		parent.add_child(r)
		shots += 1


func _judge() -> void:
	var later := []
	for e in pending:
		var b = e[0]
		if not is_instance_valid(b) or b.is_queued_for_deletion():
			continue
		if b._busy:
			later.append(e)
			continue
		if _vol(b) >= e[1] - 1e-7:
			fails += 1
			if fails <= 15:
				print("FAIL nothing broke: ", e[2], " vol ", e[1])
	pending = later


func _physics_process(_delta: float) -> bool:
	frame += 1
	if frame == 30:
		# rocket damage first: the player usually shoots what's left after explosions
		var tower := Vector3(0, 0, -12)
		for k in 16:
			var r := Rocket.new()
			var to := tower + Vector3(rng.randf_range(-7, 7), rng.randf_range(0.5, 12), rng.randf_range(-5, 5))
			var from := to + Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized() * 25.0
			r.vel = (to - from).normalized() * Rocket.SPEED
			r.position = from
			get_first_node_in_group(&"destructible").get_parent().add_child(r)
	if frame == 300:
		_pick_targets()
		print("bodies after rockets: %d, targets %d" % [get_nodes_in_group(&"destructible").size(), targets.size()])
	if frame >= 320 and frame % 40 == 20 and frame < 320 + 40 * 12:
		_shoot_all()
	if frame >= 340 and frame % 40 == 0:
		_judge()
	if frame == 320 + 40 * 12 + 30:
		_rocket_all()
	if frame >= 320 + 40 * 12 + 120:
		_judge()
		var queued := {}
		for j in root.get_children().filter(func(n): return n.get("jobs") != null).front().jobs:
			queued[j[1].get_ref()] = true
		for b in get_nodes_in_group(&"destructible"):
			if b._busy and not queued.has(b):
				fails += 1
				print("FAIL stuck busy (hits ignored forever): %s %s pending %d" % [Mats.NAMES[b.kind], b.name, b._pending.size()])
		print("shots %d, no effect %d" % [shots, fails])
		print("shoot tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
		quit(1 if fails else 0)
		return true
	return false
