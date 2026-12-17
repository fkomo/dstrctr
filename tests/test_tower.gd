## Run: godot --headless --path . --script res://tests/test_tower.gd
## The tower must stand untouched, and fall completely once its ground storey is gone.
extends SceneTree

var t := 0.0
var fails := 0
var frozen0 := 0
var removed := false


func _initialize() -> void:
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func _frozen() -> int:
	var n := 0
	for b in get_nodes_in_group(&"destructible"):
		if b.freeze:
			n += 1
	return n


func check(cond: bool, msg: String) -> void:
	print(("ok   " if cond else "FAIL ") + msg)
	if not cond:
		fails += 1


func _physics_process(delta: float) -> bool:
	t += delta
	if t > 0.5 and frozen0 == 0:
		frozen0 = _frozen()
	if t > 3.0 and not removed:
		removed = true
		check(_frozen() == frozen0 and frozen0 > 300, "tower stands untouched (%d frozen pieces)" % frozen0)
		var deps := []
		for b in get_nodes_in_group(&"destructible"):
			var box: AABB = b._world_box()
			if b.structural and box.position.y < 0.1 and box.end.y < 3.1:
				deps.append_array(b._dependents())
				b.queue_free()
		for d in deps:
			d._queue_check(d)
	if t > 12.0:
		check(_frozen() <= 2, "whole tower collapses without its ground storey (%d still frozen)" % _frozen())
		print("tower tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
		quit(1 if fails else 0)
		return true
	return false
