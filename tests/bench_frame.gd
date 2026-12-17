## Run (windowed, not headless): godot --path . --script res://tests/bench_frame.gd
## Frame times and draw calls: 5 s idle looking at the tower, then 12 s of collapse
## (ground-storey walls removed).
extends SceneTree

var t := 0.0
var phase := 0
var frames := {0: [], 1: []}
var draws := {0: [], 1: []}
var last := 0


func _initialize() -> void:
	root.add_child.call_deferred(load("res://main.tscn").instantiate())


func _process(delta: float) -> bool:
	t += delta
	var now := Time.get_ticks_usec()
	if t > 1.0 and last > 0:
		frames[phase].append((now - last) / 1000.0)
		draws[phase].append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	last = now
	if phase == 0 and t > 6.0:
		phase = 1
		for b in get_nodes_in_group(&"destructible"):
			var box: AABB = b._world_box()
			if b.structural and box.position.y < 2.9 and box.end.y < 3.1 and not b.slab:
				for d in b._dependents():
					b._queue_check(d)
				b.queue_free()
	if phase == 1 and t > 18.0:
		for p in [0, 1]:
			var f: Array = frames[p].duplicate()
			f.sort()
			var d: Array = draws[p].duplicate()
			d.sort()
			print("%s: %d frames, median %.1f ms (%.0f fps), 95th %.1f ms, max %.1f ms, draw calls median %d" % [
				["idle", "collapse"][p], f.size(), f[f.size() / 2], 1000.0 / f[f.size() / 2], f[int(f.size() * 0.95)], f[-1], d[d.size() / 2]])
		quit()
		return true
	return false
