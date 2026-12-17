## Rocket projectile. Moves by raycast each tick (no tunnelling), explodes on contact.
extends Node3D

const Fx = preload("res://fx.gd")

const SPEED := 45.0
const RADIUS := 8.0
const BREACH := 1.7 # damage radius [m] at contact (concrete); 0.02 floor still shatters glass
const BREACH_RANGE := 4.0 # no structural damage beyond this distance
const I0 := 7000.0 # blast specific impulse at 1 m [Pa*s], roughly a ~2 kg TNT warhead

var vel := Vector3.ZERO
var exclude: Array[RID] = []
var life := 6.0
var power := 1.0 # scales blast impulse and breach size


func _ready() -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.05
	cm.bottom_radius = 0.05
	cm.height = 0.5
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.25, 0.3, 0.2)
	cm.material = m
	mi.mesh = cm
	mi.rotation.x = PI / 2
	add_child(mi)
	var l := OmniLight3D.new()
	l.light_color = Color(1, 0.6, 0.2)
	l.light_energy = 3
	l.omni_range = 4
	l.position.z = 0.35
	add_child(l)
	look_at(global_position + vel)


func _physics_process(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var to := global_position + vel * delta
	var q := PhysicsRayQueryParameters3D.create(global_position, to)
	q.exclude = exclude
	q.collision_mask = 1 # flies through small debris (layer 2)
	var hit := space.intersect_ray(q)
	if hit:
		_explode(hit, space)
		return
	global_position = to
	life -= delta
	if life <= 0:
		queue_free()


func _explode(hit: Dictionary, space: PhysicsDirectSpaceState3D) -> void:
	var p: Vector3 = hit.position
	Fx.explosion(get_parent(), p, hit.normal, hit.collider as Node3D)
	var origin := p - vel.normalized() * 0.15
	var q := PhysicsShapeQueryParameters3D.new()
	var s := SphereShape3D.new()
	var reach := RADIUS * maxf(power, 1.0) # stronger blasts reach further; breach range grows with power too
	s.radius = reach
	q.shape = s
	q.transform = Transform3D(Basis(), origin)
	# one result per shape (multi-part walls report many), and past the cap results drop at
	# random: dedupe, and always include what the rocket actually hit
	var bodies := {hit.collider: true}
	for r in space.intersect_shape(q, 4096):
		bodies[r.collider] = true
	for b in bodies:
		if not b is RigidBody3D:
			continue
		# body origin may lie outside a broken-off piece (pieces keep the parent's transform): aim at its mass centre
		var center: Vector3 = b.center() if b.has_method("center") else b.global_position
		var hp := p
		if b != hit.collider:
			var ray := PhysicsRayQueryParameters3D.create(origin, center)
			ray.collision_mask = 1 # dust-sized debris (layer 2) doesn't shield
			var h := space.intersect_ray(ray)
			# shortcut: all-or-nothing occlusion, no partial shielding / pressure wrapping around corners
			if h.is_empty() or h.collider != b:
				continue
			hp = h.position
		var d := maxf(origin.distance_to(hp), 0.5)
		var dir: Vector3 = (hp - origin).normalized() if origin.distance_to(hp) > 0.01 else (center - origin).normalized()
		var area: float = b.area_facing(dir) if b.has_method("area_facing") else 1.0
		area = minf(area, 3.0 * d * d) # shortcut: only the patch near the blast is loaded; M3 fracture localises properly
		var imp := I0 / (d * d) * area * (1.0 - d / reach) * power
		if imp <= 0.0:
			continue
		if b.has_method("hit"):
			b.hit(hp, dir, imp, BREACH * power * clampf(1.0 - d / (BREACH_RANGE * power), 0.0, 1.0) + 0.02)
		else:
			b.apply_impulse(dir * imp, hp - b.global_position)
	queue_free()
