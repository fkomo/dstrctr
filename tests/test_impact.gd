## Run: godot --headless --path . --script res://tests/test_impact.gd
## Drops blocks from various heights and checks what breaks; checks an idle stack stays put.
extends SceneTree

const Destructible = preload("res://destructible.gd")
const Mats = preload("res://mats.gd")

var t := 0.0
var fails := 0
var stack_top: RigidBody3D
var stack_y0 := 0.0


func _initialize() -> void:
	var root3d := Node3D.new()
	root.add_child(root3d)
	var g := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(200, 1, 200)
	cs.shape = bs
	g.add_child(cs)
	g.position.y = -0.5
	root3d.add_child(g)
	# [x, kind, size, drop height (bottom above ground)]
	for c in [[0, Mats.GLASS, 0.5, 1.0], [10, Mats.CONCRETE, 1.0, 1.0], [20, Mats.CONCRETE, 1.0, 6.0], [30, Mats.WOOD, 0.6, 1.0], [40, Mats.WOOD, 0.6, 12.0]]:
		_box(root3d, c[1], c[2], Vector3(c[0], c[3] + c[2] / 2.0, 0), false)
	for i in 4:
		stack_top = _box(root3d, Mats.CONCRETE, 0.8, Vector3(50, 0.4 + 0.8 * i, 0), true)
	stack_y0 = stack_top.position.y


func _box(parent: Node, kind: int, s: float, pos: Vector3, asleep: bool) -> RigidBody3D:
	var d := Destructible.new()
	d.kind = kind
	d.size = Vector3.ONE * s
	d.position = pos
	parent.add_child(d)
	d.sleeping = asleep
	return d


func _count(x: float) -> int:
	var n := 0
	for b in get_nodes_in_group(&"destructible"):
		if absf(b.global_position.x - x) < 4:
			n += 1
	return n


func check(cond: bool, msg: String) -> void:
	print(("ok   " if cond else "FAIL ") + msg)
	if not cond:
		fails += 1


func _physics_process(delta: float) -> bool:
	t += delta
	if t < 6.0:
		return false
	check(_count(0) > 1, "glass cube dropped 1 m shatters (%d pieces)" % _count(0))
	check(_count(10) == 1, "concrete cube dropped 1 m survives (%d)" % _count(10))
	check(_count(20) > 1, "concrete cube dropped 6 m breaks (%d)" % _count(20))
	check(_count(30) == 1, "wood crate dropped 1 m survives (%d)" % _count(30))
	check(_count(40) > 1, "wood crate dropped 12 m breaks (%d)" % _count(40))
	check(absf(stack_top.position.y - stack_y0) < 0.01, "idle stack stays put (dy %.4f)" % (stack_top.position.y - stack_y0))
	print("impact tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
	quit(1 if fails else 0)
	return true
