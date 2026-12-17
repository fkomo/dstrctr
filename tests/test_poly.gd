## Run: godot --headless --path . --script res://tests/test_poly.gd
extends SceneTree

var fails := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		fails += 1
		printerr("FAIL: ", msg)


func _init() -> void:
	seed(1)
	var b := Poly.box(Vector3(2, 1, 0.5))
	check(is_equal_approx(b.volume(), 1.0), "box volume %f" % b.volume())
	check(b.centroid().length() < 1e-5, "box centroid")
	check(is_equal_approx(b.scaled(Vector3(0.5, 1, 1)).volume(), 0.5), "scaled volume")

	var half := b.clip(Vector3(1, 0, 0), 0.0)
	check(is_equal_approx(half.volume(), 0.5), "half volume %f" % half.volume())
	check(b.clip(Vector3(1, 0, 0), 5.0) == b, "untouched clip returns self")
	check(b.clip(Vector3(1, 0, 0), -5.0) == null, "full clip returns null")

	var rng := RandomNumberGenerator.new()
	var seeds := PackedVector3Array()
	for i in 40:
		seeds.append(b.random_point(b.aabb(), rng))
	var cells := Poly.voronoi(b, seeds)
	var v := 0.0
	for sc in cells:
		var c: Poly = sc[1]
		v += c.volume()
		check(c.volume() > 0.0, "empty cell")
		for q in c.points():
			check(b.contains(q, 1e-4), "cell vertex outside box")
			check(c.contains(q, 1e-4), "cell not convex")
	check(absf(v - 1.0) < 1e-3, "cells sum to box volume: %f" % v)

	# connectivity: all Voronoi cells of a box form one connected piece
	var seen := {0: true}
	var stack := [0]
	while stack:
		var i: int = stack.pop_back()
		for j in cells.size():
			if not seen.has(j) and cells[i][1].touches(cells[j][1]):
				seen[j] = true
				stack.append(j)
	check(seen.size() == cells.size(), "cells connected: %d/%d" % [seen.size(), cells.size()])

	var t := Time.get_ticks_msec()
	Poly.voronoi(b, seeds)
	print("voronoi 40 cells: %d ms" % (Time.get_ticks_msec() - t))
	print("poly tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
	quit(1 if fails else 0)
