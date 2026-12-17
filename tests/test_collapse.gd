## Run: godot --headless --path . --script res://tests/test_collapse.gd
## Storey loads: the tower survives losing ~40% of its ground-storey walls, but with only
## a few wall parts left (<35% of the section) the ground storey is crushed and it falls.
extends SceneTree

const Destructible = preload("res://destructible.gd")
const H := 1.875 # section height checked (through the windows)

var t := 0.0
var fails := 0
var phase := 0
var frozen0 := 0
var area0 := 0.0
var phys := []
var last_tick := 0 # physics ms per frame during the collapse


func _initialize() -> void:
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func check(cond: bool, msg: String) -> void:
	print(("ok   " if cond else "FAIL ") + msg)
	if not cond:
		fails += 1


func _frozen() -> int:
	var n := 0
	for b in get_nodes_in_group(&"destructible"):
		if b.freeze:
			n += 1
	return n


func _ground_walls() -> Array:
	var out := []
	for b in get_nodes_in_group(&"destructible"):
		if b.structural and b.freeze and not b.slab and not b.is_queued_for_deletion():
			var box: AABB = b._world_box()
			if box.position.y < 2.9 and box.end.y < 3.1 and b.section_area(H) > 0.0:
				out.append(b)
	return out


func _area() -> float:
	var a := 0.0
	for b in _ground_walls():
		a += b.section_area(H)
	return a


## Remove ground-storey walls (smallest first, like chipping away) until `keep` of the
## original section is left.
func _remove_until(keep: float) -> void:
	var walls := _ground_walls()
	walls.sort_custom(func(a, b): return a.section_area(H) < b.section_area(H))
	var a := _area()
	for b in walls:
		var s: float = b.section_area(H)
		if a - s < keep * area0:
			continue
		a -= s
		for d in b._dependents():
			b._queue_check(d)
		b.queue_free()
	get_first_node_in_group(&"destructible")._ensure_runner()
	Destructible._runner.storeys_dirty = true
	print("ground storey section left: %.0f%%" % (100.0 * a / area0))


func _physics_process(delta: float) -> bool:
	t += delta
	if phase == 0 and t > 1.0:
		phase = 1
		frozen0 = _frozen()
		area0 = _area()
		_remove_until(0.6)
	if phase == 1 and t > 4.0:
		phase = 2
		for k in 2: # first fills the section cache, the second is the usual cost after a hit
			var t0 := Time.get_ticks_usec()
			Destructible._runner._check_storeys()
			print("storey check took %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
		check(_frozen() > frozen0 * 0.9, "tower stands with ~60%% of its ground-storey walls (%d of %d frozen)" % [_frozen(), frozen0])
		_remove_until(0.3)
	var now := Time.get_ticks_usec()
	if phase == 2:
		phys.append((now - last_tick) / 1000.0) # wall time of one physics tick (headless runs them back to back when behind)
	last_tick = now
	if phase == 2 and t > 14.0:
		var sorted := phys.duplicate()
		sorted.sort()
		var tot := 0.0
		for x in phys:
			tot += x
		var over := phys.filter(func(x): return x > 16.7).size()
		print("collapse ticks: avg %.1f ms, %d of %d over 16.7 ms" % [tot / phys.size(), over, phys.size()])
		print("collapse physics frame: median %.1f ms, 95th %.1f ms, max %.1f ms" % [sorted[sorted.size() / 2], sorted[int(sorted.size() * 0.95)], sorted[-1]])
		check(_frozen() < frozen0 * 0.1, "tower collapses with only a few ground-storey walls left (%d of %d frozen)" % [_frozen(), frozen0])
		print("collapse tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
		quit(1 if fails else 0)
		return true
	return false
