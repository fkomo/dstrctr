## Run: godot --headless --path . --script res://tests/test_stairs.gd
## The player walks flights up and down (normal, sprint, diagonal into the side wall,
## odd floor) and must arrive without getting stuck or bouncing.
extends SceneTree

const LEVEL := 3.25
const TOWER_Z := -12.0
var fails := 0
var player: CharacterBody3D
var cases := []
var cur := -1
var t := 0
var prev := Vector3.ZERO
var stalls := 0
var air := 0
var max_dy := 0.0


func _initialize() -> void:
	root.add_child.call_deferred(load("res://main.tscn").instantiate())
	# [name, start, yaw, keys, goal y, goal test]
	# flight 0: lane x 6.35..7.75, steps z -4.52..-0.6 (local), climbs toward -z
	# flight 1: lane x 4.75..6.15, standing on floor 1 (y 3.25), climbs toward +z
	cases = [
		["up", Vector3(7.05, 0.05, TOWER_Z + 0.8), 0.0, [KEY_W], LEVEL],
		["down", Vector3(7.05, LEVEL + 0.05, TOWER_Z - 5.2), PI, [KEY_W], 0.0],
		["sprint up", Vector3(7.05, 0.05, TOWER_Z + 0.8), 0.0, [KEY_W, KEY_SHIFT], LEVEL],
		["sprint down", Vector3(7.05, LEVEL + 0.05, TOWER_Z - 5.2), PI, [KEY_W, KEY_SHIFT], 0.0],
		["diagonal up into wall", Vector3(6.6, 0.05, TOWER_Z + 0.8), 0.0, [KEY_W, KEY_D], LEVEL],
		["angled up, sliding along the wall", Vector3(7.0, 0.05, TOWER_Z + 0.8), -0.4, [KEY_W], LEVEL],
		["floor 1 up", Vector3(5.45, LEVEL + 0.05, TOWER_Z - 5.3), PI, [KEY_W], 2 * LEVEL],
	]


func _key(k: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.pressed = down
	Input.parse_input_event(e)


func check(cond: bool, msg: String) -> void:
	print(("ok   " if cond else "FAIL ") + msg)
	if not cond:
		fails += 1


func _start(i: int) -> void:
	cur = i
	t = 0
	stalls = 0
	air = 0
	max_dy = 0.0
	var c: Array = cases[i]
	player.global_position = c[1]
	player.rotation.y = c[2]
	player.velocity = Vector3.ZERO
	prev = c[1]
	for k in c[3]:
		_key(k, true)


func _finish() -> void:
	var c: Array = cases[cur]
	for k in c[3]:
		_key(k, false)
	var p := player.global_position
	check(absf(p.y - c[4]) < 0.1, "%s: reached y %.2f (at %s)" % [c[0], c[4], p])
	check(stalls <= 3, "%s: no stalls on the way (%d frames barely moved)" % [c[0], stalls])
	# one step (0.23 m) per frame is how stepping works; more means overshoot or a fall
	check(max_dy < 0.26, "%s: no height pops beyond one step (max %.2f m in a frame)" % [c[0], max_dy])


func _physics_process(_delta: float) -> bool:
	if player == null:
		if root.get_child_count() == 0:
			return false
		for n in root.get_child(-1).get_children():
			if n is CharacterBody3D:
				player = n
		return false
	if cur < 0:
		_start(0)
		return false
	t += 1
	var p := player.global_position
	var flat := Vector2(p.x - prev.x, p.z - prev.z).length()
	var c: Array = cases[cur]
	var done := absf(p.y - c[4]) < 0.05 and t > 20
	if t > 3 and not done and flat < 0.02:
		stalls += 1
	if t > 3:
		max_dy = maxf(max_dy, absf(p.y - prev.y))
	prev = p
	if done or t >= 150:
		_finish()
		if cur + 1 < cases.size():
			_start(cur + 1)
		else:
			print("stairs tests: %s" % ("OK" if fails == 0 else "%d FAILED" % fails))
			quit(1 if fails else 0)
			return true
	return false
