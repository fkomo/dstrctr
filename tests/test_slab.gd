## Run: godot --headless --path . --script res://tests/test_slab.gd
## Take away every ground-storey support but the east wall: the first-floor slab must crack,
## keeping only a strip near that wall and dropping the rest in pieces.
extends SceneTree

const Destructible = preload("res://destructible.gd")

var t := 0.0
var fails := 0
var removed := false


func _initialize() -> void:
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func check(cond: bool, msg: String) -> void:
	print(("ok   " if cond else "FAIL ") + msg)
	if not cond:
		fails += 1


func _physics_process(delta: float) -> bool:
	t += delta
	if t > 2.0 and not removed:
		removed = true
		# span cracking alone: with one wall left the storey load check would crush the storey
		get_first_node_in_group(&"destructible")._ensure_runner()
		Destructible._runner.storeys_cd = 1 << 30
		var deps := []
		for b in get_nodes_in_group(&"destructible"):
			var box: AABB = b._world_box()
			if b.structural and box.position.y < 0.1 and box.end.y < 3.1 and box.position.x < 7.5:
				deps.append_array(b._dependents())
				b.queue_free()
		for d in deps:
			d._queue_check(d)
	if t > 10.0:
		var held := []
		var pieces := 0
		for b in get_nodes_in_group(&"destructible"):
			var box: AABB = b._world_box()
			if b.kind == 0 and box.size.y < 0.6 and box.position.y > 2.9 and box.position.y < 3.1 and b.freeze:
				held.append(box)
			if b.kind == 0 and not b.freeze and b.mass > 300 and box.size.y < 0.8 and box.end.y < 2.0:
				pieces += 1 # fallen slab pieces lying on the ground floor
		var min_x := INF
		for h in held:
			min_x = minf(min_x, h.position.x)
		check(held.size() > 0, "slab still held by the east wall (%d frozen parts)" % held.size())
		check(min_x > 7.75 - 4.0 - 1.7, "held strip reaches only ~4 m from the wall (west edge x=%.2f)" % min_x)
		check(pieces >= 4, "the rest fell as slab pieces (%d)" % pieces)
		print("slab tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
		quit(1 if fails else 0)
		return true
	return false
