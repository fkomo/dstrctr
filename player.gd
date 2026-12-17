## FPS player: WASD + mouse, Space jump, Shift sprint, 1/2/3 weapon, mouse wheel or +/- weapon power, LMB fire, R reset, Esc release mouse.
extends CharacterBody3D

const Fx = preload("res://fx.gd")
const Mats = preload("res://mats.gd")
const Rocket = preload("res://rocket.gd")
const Destructible = preload("res://destructible.gd")

const SPEED := 5.0
const SPRINT := 9.0
const JUMP := 4.8
const SENS := 0.0022
const STEP := 0.3 # highest step climbed without jumping
const PUSH := 600.0 # N, roughly what a person can shove with
const BULLET_IMPULSE := 9.0 # N*s: 10 g at 900 m/s
const COOLDOWN := [0.1, 0.9, 0.05]
const WEAPONS := ["bullet", "rocket", "laser"]
const LASER_RADIUS := 0.12 # m cut per pulse: sweeping the beam carves a groove
const LASER_RANGE := 120.0

var cam: Camera3D
var label: Label
var weapon := 0
var cooldown := 0.0
var power := [1.0, 1.0, 1.0] # per weapon, set in game
const POWER_STEP := 1.25
const POWER_MIN := 0.5 # below this bullet and laser holes are under MIN_RADIUS and cut nothing
var beam: MeshInstance3D
var burn_light: OmniLight3D
var pulses := 0


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var cap := CylinderShape3D.new() # flat bottom: lands on a step top; a capsule rests on the edge and slides back
	cap.radius = 0.35
	cap.height = 1.8
	cs.shape = cap
	cs.position.y = 0.9
	add_child(cs)
	floor_snap_length = STEP + 0.05
	cam = Camera3D.new()
	cam.position.y = 1.65
	cam.fov = 80
	add_child(cam)
	_hud()
	beam = _beam_part(0.035, Color(6.0, 2.5, 2.0), false) # white-hot core; >1 colours feed the glow pass
	beam.top_level = true
	beam.visible = false
	add_child(beam)
	beam.add_child(_beam_part(0.1, Color(1.5, 0.08, 0.03, 0.5), true)) # red halo
	burn_light = OmniLight3D.new()
	burn_light.light_color = Color(1.0, 0.35, 0.2)
	burn_light.light_energy = 4.0
	burn_light.omni_range = 3.0
	burn_light.top_level = true
	burn_light.visible = false
	add_child(burn_light)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)
	label = Label.new()
	label.position = Vector2(12, 10)
	hud.add_child(label)
	var dot := ColorRect.new()
	dot.color = Color.WHITE
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE # captured cursor sits on it; would eat mouse events
	dot.set_anchors_preset(Control.PRESET_CENTER)
	dot.offset_left = -2
	dot.offset_top = -2
	dot.offset_right = 2
	dot.offset_bottom = 2
	hud.add_child(dot)


func _input(e: InputEvent) -> void:
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if e is InputEventMouseMotion and captured:
		rotate_y(-e.relative.x * SENS)
		cam.rotate_x(-e.relative.y * SENS)
		cam.rotation.x = clampf(cam.rotation.x, -1.5, 1.5)
	elif e is InputEventMouseButton and e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_power(1 if e.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
	elif e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and not captured:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif e is InputEventKey and e.pressed and not e.echo:
		match e.physical_keycode:
			KEY_1: weapon = 0
			KEY_2: weapon = 1
			KEY_3: weapon = 2
			KEY_EQUAL, KEY_KP_ADD: _power(1)
			KEY_MINUS, KEY_KP_SUBTRACT: _power(-1)
			KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_R: get_tree().reload_current_scene()


func _power(step: int) -> void:
	power[weapon] = maxf(power[weapon] * pow(POWER_STEP, step), POWER_MIN)


func _process(_dt: float) -> void:
	var runner = Destructible._runner
	label.text = "weapon: %s  power x%.2f    [1] bullet  [2] rocket  [3] laser   wheel/+- power   LMB fire   R reset   Esc mouse\nFPS %d   physics %.1f ms   bodies %d   debris %d   fracture jobs %d" % [
		WEAPONS[weapon], power[weapon], Engine.get_frames_per_second(), Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000,
		get_tree().get_node_count_in_group(&"destructible"), Destructible._debris.size(),
		runner.jobs.size() if is_instance_valid(runner) else 0]


func _physics_process(dt: float) -> void:
	if not is_on_floor():
		velocity += get_gravity() * dt
	elif Input.is_physical_key_pressed(KEY_SPACE):
		velocity.y = JUMP
	var input := Vector2(
		int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A)),
		int(Input.is_physical_key_pressed(KEY_S)) - int(Input.is_physical_key_pressed(KEY_W)))
	var dir := (transform.basis * Vector3(input.x, 0, input.y)).normalized()
	var spd := SPRINT if Input.is_physical_key_pressed(KEY_SHIFT) else SPEED
	velocity.x = dir.x * spd
	velocity.z = dir.z * spd
	if not _step_up(Vector3(velocity.x, 0, velocity.z) * dt):
		move_and_slide()
		for i in get_slide_collision_count():
			var c := get_slide_collision(i)
			var b = c.get_collider()
			if b is RigidBody3D:
				b.apply_impulse(-c.get_normal() * PUSH * dt, c.get_position() - b.global_position)

	cooldown -= dt
	var trigger := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	beam.visible = trigger and weapon == 2
	burn_light.visible = false
	if beam.visible:
		_laser(cooldown <= 0)
	if cooldown <= 0 and trigger:
		cooldown = COOLDOWN[weapon]
		if weapon == 0:
			_fire_bullet()
		elif weapon == 1:
			_fire_rocket()


## Climb stairs: if a wall-like obstacle blocks the move, try the move STEP higher
## (sliding along walls) and drop onto what's there. If that's a floor higher up, put the
## player there and return true: this frame's move is done (move_and_slide would lose it
## against the wall and snap back down).
func _step_up(motion: Vector3) -> bool:
	if not is_on_floor() or velocity.y > 0 or motion.length() < 1e-4:
		return false
	var col := KinematicCollision3D.new()
	if not test_move(global_transform, motion, col) or col.get_normal().y > 0.7:
		return false
	var xf := global_transform
	var up := Vector3.UP * STEP
	if test_move(xf, up, col):
		up = col.get_travel() # low ceiling
	xf = xf.translated(up)
	var m := motion
	for i in 2: # slide along walls, like move_and_slide (stairs beside a wall)
		if not test_move(xf, m, col):
			xf = xf.translated(m)
			break
		xf = xf.translated(col.get_travel())
		m = col.get_remainder().slide(col.get_normal())
		m.y = 0
	if not test_move(xf, -up, col) or col.get_normal().y < 0.7:
		return false # nothing flat to stand on up there
	xf = xf.translated(col.get_travel())
	if xf.origin.y - global_position.y < 0.02:
		return false # same level: just a wall
	global_position = xf.origin
	return true


func _fire_bullet() -> void:
	var from := cam.global_position
	var dir := -cam.global_basis.z
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * 500)
	q.exclude = [get_rid()]
	q.collision_mask = 1 # passes dust-sized debris (layer 2): chips spalling out of the crater would eat every next shot
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var b = hit.collider
	if b.has_method("hit"):
		b.hit(hit.position, dir, BULLET_IMPULSE * power[0], 0.08 * power[0])
		if b.kind != Mats.GLASS:
			Fx.decal(b, hit.position, hit.normal, 0.22)
		return
	Fx.debris(get_parent(), hit.position, hit.normal, Mats.GROUND, 0.6)
	Fx.decal(b, hit.position, hit.normal, 0.18)
	if b is RigidBody3D:
		b.apply_impulse(dir * BULLET_IMPULSE * power[0], hit.position - b.global_position)


func _beam_part(radius: float, color: Color, additive: bool) -> MeshInstance3D:
	var m := CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius * 0.04 # thin at the gun (bottom), else it fills the screen up close
	m.height = 1.0
	m.radial_segments = 10
	m.rings = 1
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	if additive:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Continuous beam: drawn every frame, burns a small hole each pulse (COOLDOWN[2]).
func _laser(pulse: bool) -> void:
	var from := cam.global_position
	var dir := -cam.global_basis.z
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * LASER_RANGE)
	q.exclude = [get_rid()]
	q.collision_mask = 1
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var to: Vector3 = hit.position if hit else from + dir * LASER_RANGE
	var muzzle := from + dir * 0.4 + cam.global_basis.x * 0.15 - cam.global_basis.y * 0.12
	var span := muzzle.distance_to(to)
	var y := (to - muzzle) / maxf(span, 0.001)
	var x := y.cross(Vector3.UP if absf(y.y) < 0.99 else Vector3.RIGHT).normalized()
	beam.global_transform = Transform3D(Basis(x, y * span, x.cross(y)), (muzzle + to) * 0.5)
	burn_light.visible = not hit.is_empty()
	if hit:
		burn_light.global_position = hit.position + hit.normal * 0.2
	if not pulse or not hit:
		return
	pulses += 1
	var b = hit.collider
	Fx.sparks(get_parent(), hit.position, hit.normal)
	if b.has_method("hit"):
		if not b._busy: # drop the pulse rather than queue: at 20 Hz a queue outgrows the fracture rate
			b.hit(hit.position, dir, 3.0 * power[2], LASER_RADIUS * power[2], true)
			Fx.debris(get_parent(), hit.position, hit.normal, b.kind, 0.5) # smoke where the material melted
		if pulses % 4 == 0 and b.kind != Mats.GLASS:
			Fx.decal(b, hit.position, hit.normal, 0.25, Color(0.5, 0.35, 0.3))
	elif pulses % 4 == 0:
		Fx.decal(b, hit.position, hit.normal, 0.14, Color(0.5, 0.35, 0.3))


func _fire_rocket() -> void:
	var r := Rocket.new()
	var dir := -cam.global_basis.z
	r.vel = dir * Rocket.SPEED
	r.power = power[1]
	r.exclude = [get_rid()]
	r.position = cam.global_position + dir * 0.6 + cam.global_basis.x * 0.2 - cam.global_basis.y * 0.15
	get_parent().add_child(r)
