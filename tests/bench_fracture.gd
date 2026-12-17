## Run: godot --headless --path . --script res://tests/bench_fracture.gd
## Times worker-thread compute vs main-thread apply for repeated hits.
extends SceneTree

const Destructible = preload("res://destructible.gd")
const Mats = preload("res://mats.gd")

var done := false


func _process(_dt: float) -> bool:
	if done:
		return true
	done = true
	seed(3)
	var w := Node3D.new()
	root.add_child(w)
	for case in [["lintel rocket", Mats.CONCRETE, Vector3(6.5, 0.8, 0.25), 1.0, 3],
			["cube bullet", Mats.CONCRETE, Vector3.ONE, 0.08, 6],
			["wall rocket", Mats.CONCRETE, Vector3(2.75, 2.2, 0.25), 1.0, 3],
			["wood bullet", Mats.WOOD, Vector3.ONE * 0.6, 0.08, 4],
			["glass pane", Mats.GLASS, Vector3(1, 1.2, 0.02), 0.02, 1]]:
		var d := Destructible.new()
		d.kind = case[1]
		d.size = case[2]
		w.add_child(d)
		for i in case[4]:
			var p := Vector3(randf_range(-0.2, 0.2), randf_range(-0.2, 0.2), -case[2].z / 2)
			var r: float = case[3] * Mats.FRAGILITY[case[1]]
			var job := {"point": d.to_global(p), "dir": Vector3.FORWARD, "impulse": 100.0, "p": p, "r": r}
			var t := Time.get_ticks_usec()
			Destructible._compute(case[1], d.chunks.duplicate(), p, r, randi(), job)
			var tc := (Time.get_ticks_usec() - t) / 1000.0
			t = Time.get_ticks_usec()
			d._apply(job)
			print("%s #%d: worker %.1f ms, main %.1f ms, chunks %d, debris %d" % [case[0], i, tc, (Time.get_ticks_usec() - t) / 1000.0, d.chunks.size(), job["debris"].size()])
			if d.is_queued_for_deletion():
				break
	quit()
	return true
