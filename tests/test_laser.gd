## Run: godot --headless --path . --script res://tests/test_laser.gd
## Holds the laser on spots of frozen concrete and wood pieces for 1 s each, sweeping
## slowly. Every target must lose volume; no script errors. Alternates power 0.5 / 2:
## the high-power half must remove more in total.
extends SceneTree

const Mats = preload("res://mats.gd")

var frame := 0
var player
var targets := []
var cur := -1
var t0 := 0
var vol0 := 0.0
var from := Vector3.ZERO
var aim := Vector3.ZERO
var fails := 0
var done := 0
var removed := [0.0, 0.0] # [power 0.5, power 2]


func _initialize() -> void:
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func _vol(b) -> float:
	var v := 0.0
	for c in b.chunks:
		v += c.volume()
	return v


func _physics_process(_dt: float) -> bool:
	frame += 1
	if frame == 10:
		player = root.find_children("*", "CharacterBody3D", true, false)[0]
		player.set_physics_process(false) # we drive _laser ourselves
		for b in get_nodes_in_group(&"destructible"):
			if b.freeze and b.kind in [Mats.CONCRETE, Mats.WOOD] and _vol(b) > 0.1 and b.global_position.y < 3.0:
				targets.append(b)
		targets.shuffle()
		targets = targets.slice(0, 12)
	if frame < 10:
		return false
	if cur >= 0 and frame - t0 <= 60:
		var b = targets[cur]
		var side := Vector3.UP.cross(aim - from).normalized()
		player.cam.global_transform = Transform3D.IDENTITY.looking_at(aim + side * 0.004 * (frame - t0) - from).translated(from)
		player._laser(((frame - t0) % 3) == 0)
		return false
	if cur >= 0:
		var b = targets[cur]
		var v := _vol(b) if is_instance_valid(b) else 0.0
		var ok: bool = v < vol0 - 1e-5 or not is_instance_valid(b) or b.chunks.size() > 1
		done += 1
		removed[cur % 2] += vol0 - v
		if not ok:
			fails += 1
			print("FAIL no cut on ", b.name, " kind ", b.kind)
	cur += 1
	if cur >= targets.size():
		print("laser: %d targets, %d without a cut, removed %.4f m3 at power 0.5, %.4f at power 2" % [done, fails, removed[0], removed[1]])
		if removed[1] <= removed[0]:
			fails += 1
		print("ok" if fails == 0 and done > 5 else "FAIL")
		quit(0 if fails == 0 else 1)
		return true
	var b = targets[cur]
	aim = b.center()
	var box: AABB = b._world_box()
	var n := Vector3.FORWARD if box.size.x > box.size.z else Vector3.RIGHT
	from = aim + n * 3.0
	var q := PhysicsRayQueryParameters3D.create(from, aim)
	var hit := root.get_world_3d().direct_space_state.intersect_ray(q)
	if not hit or hit.collider != b:
		from = aim - n * 3.0
	vol0 = _vol(b)
	player.power[2] = 0.5 if cur % 2 == 0 else 2.0
	t0 = frame
	return false
