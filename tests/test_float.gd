## Run: godot --headless --path . --script res://tests/test_float.gd
## Default: laser-melt only the outer walls of storey 7; everything above must come down
## (floors rest on the shell, not on partitions) and, once settled, nothing may stay frozen
## without support (slabs: a patch on a bearing wall; others: centre over their patches).
## Env: MELT=<storey> [SHELL_ONLY=1] melts that storey; without MELT, rockets: Y, POWER, SHOTS.
extends SceneTree

const Mats = preload("res://mats.gd")
const Rocket = preload("res://rocket.gd")
const Destructible = preload("res://destructible.gd")

var frame := 0
var rng := RandomNumberGenerator.new()
var fired := 0
var quiet := 0
var SHOTS := int(OS.get_environment("SHOTS")) if OS.has_environment("SHOTS") else 40
var POWER := float(OS.get_environment("POWER")) if OS.has_environment("POWER") else 2.0
var LEVELS := [float(OS.get_environment("Y"))] if OS.has_environment("Y") else [1.5, 4.7, 1.0]
const TOWER := Vector3(0, 0, -12)


func _initialize() -> void:
	if not OS.has_environment("MELT") and not OS.has_environment("Y"):
		OS.set_environment("MELT", "7")
		OS.set_environment("SHELL_ONLY", "1")
	rng.seed = int(OS.get_environment("SEED")) if OS.has_environment("SEED") else 3
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func _fire() -> void:
	var a := rng.randf() * TAU
	var y: float = LEVELS[fired % LEVELS.size()] + rng.randf_range(-0.5, 0.5)
	var to := TOWER + Vector3(rng.randf_range(-6, 6), y, rng.randf_range(-4, 4))
	var from := TOWER + Vector3(cos(a) * 16, y, sin(a) * 16)
	var r := Rocket.new()
	r.vel = (to - from).normalized() * Rocket.SPEED
	r.power = POWER
	r.position = from
	root.add_child(r)
	fired += 1


var melt_frames := 0
## Laser-melt the walls of storey MELT piece by piece (like a player sweeping the beam).
## Returns true while there is still wall left to melt.
func _melt() -> bool:
	var f := int(OS.get_environment("MELT"))
	var y0 := f * 3.25
	melt_frames += 1
	if melt_frames > 3000:
		return false
	var left := 0
	for b in get_nodes_in_group(&"held"):
		if b.slab or b.chunks.is_empty() or b._busy:
			continue
		var box: AABB = b._world_box()
		if box.position.y < y0 - 0.05 or box.end.y > y0 + 3.05:
			continue
		var c0 := box.get_center() - TOWER
		if OS.has_environment("SHELL_ONLY") and absf(c0.x) < 7.4 and absf(c0.z) < 5.4:
			continue # leave the interior walls
		left += 1
		if rng.randf() < 0.15:
			var c: Poly = b.chunks[rng.randi() % b.chunks.size()]
			var p: Vector3 = b.global_transform * c.centroid()
			b.hit(p, Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized(), 6.0, 0.24, true)
	return left > 0


## A slab must rest on at least one load-bearing piece (a wall), not only on stairs/doors.
func _on_bearing(b) -> bool:
	var box: AABB = b._world_box()
	var under := AABB(Vector3(box.position.x, box.position.y - 0.03, box.position.z), Vector3(box.size.x, 0.05, box.size.z))
	var names := []
	for s in b._bodies_in(under):
		if s == b or not s is RigidBody3D or not s.has_method("_world_box") or not s.freeze:
			continue
		var top: float = s._world_box().end.y
		if absf(top - box.position.y) < 0.07:
			names.append("%s(bearing %s)" % [s.name, s.bearing])
			if s.bearing and not s.slab:
				return true
	print("  slab %s at y %.2f rests only on %s" % [b.name, box.position.y, names])
	return false


func _physics_process(_dt: float) -> bool:
	frame += 1
	if frame < 10:
		return false
	if OS.has_environment("MELT"):
		if _melt():
			return false
	elif fired < SHOTS:
		if frame % 15 == 0:
			_fire()
		return false
	var run = Destructible._runner
	var busy: bool = is_instance_valid(run) and (not run.jobs.is_empty() or not run.checks.is_empty())
	quiet = 0 if busy else quiet + 1
	if quiet < 300 and frame < 15000:
		return false
	var bad := []
	for b in get_nodes_in_group(&"held"):
		if not b.freeze or b.chunks.is_empty():
			continue
		var p: Array = b._patches(true)
		var ok: bool = not p.is_empty() if b.slab else b._over(p)
		if ok and b.slab and not _on_bearing(b):
			ok = false
		if not ok:
			bad.append(b)
	if is_instance_valid(run):
		print("queue: %d checks, %d jobs" % [run.checks.size(), run.jobs.size()])
	print("settled at frame %d, held %d, unsupported %d" % [frame, get_nodes_in_group(&"held").size(), bad.size()])
	for b in bad.slice(0, 15):
		if b == null:
			continue
		var box: AABB = b._world_box()
		print("  %s kind %d slab %s y %.2f..%.2f at (%.1f, %.1f) patches %d busy %s" % [b.name, b.kind, b.slab, box.position.y, box.end.y, box.get_center().x, box.get_center().z - TOWER.z, b._patches(true).size(), b._busy])
	# floors left hanging: a slab with no frozen structure under it at all
	if OS.has_environment("MELT"):
		var above := 0
		var top := (int(OS.get_environment("MELT")) + 1) * 3.25
		var ex := []
		for b in get_nodes_in_group(&"held"):
			if b.freeze and b._world_box().position.y > top - 0.3:
				above += 1
				if ex.size() < 10:
					var bx: AABB = b._world_box()
					ex.append("%s k%d slab %s y %.2f (%.1f,%.1f) bearing %s" % [b.name, b.kind, b.slab, bx.position.y, bx.get_center().x, bx.get_center().z - TOWER.z, b.bearing])
		print("melted storey %d in %d frames; still frozen above it: %d" % [int(OS.get_environment("MELT")), melt_frames, above])
		for e in ex:
			print("  ", e)
		if above > 0:
			bad.append(null)
	print("float tests: OK" if bad.is_empty() else "FAIL")
	quit(0 if bad.is_empty() else 1)
	return true
