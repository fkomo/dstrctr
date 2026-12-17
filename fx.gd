## One-shot visual effects: material break particles, decals, explosions. Nodes free themselves.
extends RefCounted

const Mats = preload("res://mats.gd")
const MAX_DECALS := 120

static var _chip_mat: StandardMaterial3D
static var _dust_mat: StandardMaterial3D
static var _glint_mat: StandardMaterial3D
static var _soft: GradientTexture2D
static var _hole: GradientTexture2D
static var _decals: Array[WeakRef] = []


static func _radial(colors: Array, offsets: Array) -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(offsets)
	g.colors = PackedColorArray(colors)
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 64
	t.height = 64
	return t


static func _init_mats() -> void:
	if _chip_mat:
		return
	_chip_mat = StandardMaterial3D.new()
	_chip_mat.vertex_color_use_as_albedo = true
	_chip_mat.roughness = 0.9
	_soft = _radial([Color(1, 1, 1, 1), Color(1, 1, 1, 0)], [0.0, 1.0])
	_dust_mat = StandardMaterial3D.new()
	_dust_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_dust_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_dust_mat.vertex_color_use_as_albedo = true
	_dust_mat.albedo_texture = _soft
	_dust_mat.roughness = 1.0
	_dust_mat.disable_receive_shadows = true
	_glint_mat = StandardMaterial3D.new()
	_glint_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_glint_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glint_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glint_mat.vertex_color_use_as_albedo = true
	_glint_mat.albedo_texture = _soft
	_hole = _radial([Color(0.03, 0.03, 0.03, 1.0), Color(0.08, 0.08, 0.08, 0.9), Color(0.2, 0.2, 0.2, 0.4), Color(0.2, 0.2, 0.2, 0)], [0.0, 0.3, 0.6, 1.0])


static func _emit(parent: Node, pos: Vector3, dir: Vector3, mesh: Mesh, amount: int, speed: float, spread: float, life: float, color: Color) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.mesh = mesh
	p.one_shot = true
	p.amount = maxi(amount, 1)
	p.explosiveness = 1.0
	p.lifetime = life
	p.direction = dir
	p.spread = spread
	p.initial_velocity_min = speed * 0.3
	p.initial_velocity_max = speed
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.5
	p.angular_velocity_min = -360
	p.angular_velocity_max = 360
	p.color = color
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emitting = false # emits on add_child otherwise, i.e. at the origin before we move it
	parent.add_child(p)
	p.global_position = pos
	p.emitting = true
	parent.get_tree().create_timer(life + 0.5).timeout.connect(p.queue_free)
	return p


static func _box_mesh(size: Vector3, mat: Material) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	m.material = mat
	return m


static func _quad(s: float, mat: Material) -> QuadMesh:
	var m := QuadMesh.new()
	m.size = Vector2(s, s)
	m.material = mat
	return m


## Slow, growing, fading puff.
static func _dust(parent: Node, pos: Vector3, dir: Vector3, color: Color, amount: int, size: float, speed: float, life: float) -> void:
	var p := _emit(parent, pos, dir, _quad(size, _dust_mat), amount, speed, 70, life, Color.WHITE)
	p.gravity = Vector3(0, -0.3, 0)
	p.damping_min = 1.5
	p.damping_max = 3.0
	p.angular_velocity_min = -40
	p.angular_velocity_max = 40
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(color, 0.55), Color(color, 0.0)])
	p.color_ramp = g
	var c := Curve.new()
	c.add_point(Vector2(0, 0.4))
	c.add_point(Vector2(1, 1.6))
	p.scale_amount_curve = c


## Low, wide cloud where a heavy piece lands or slams into something; scale ~ impact energy.
static func impact_dust(parent: Node, pos: Vector3, kind: int, scale: float) -> void:
	var col: Color = Mats.DUST[kind] if kind != Mats.WOOD else Mats.DUST[Mats.CONCRETE].lerp(Mats.DUST[Mats.WOOD], 0.4)
	_dust(parent, pos, Vector3.UP, col, int(8 + 8 * scale), 0.6 * scale, 1.0 + 1.2 * scale, 2.5 + 0.7 * scale)


## Material-specific break effect at world `pos`; `normal` points out of the surface, scale ~ size of the break.
static func debris(parent: Node, pos: Vector3, normal: Vector3, kind: int, scale := 1.0) -> void:
	_init_mats()
	var col: Color = Mats.DUST[kind]
	var n := int(12 * scale)
	match kind:
		Mats.CONCRETE:
			_emit(parent, pos, normal, _box_mesh(Vector3.ONE * 0.02, _chip_mat), n, 5.0, 45, 1.2, col)
			_dust(parent, pos, normal, col, int(8 * scale), 0.35 * sqrt(scale), 1.5, 2.5)
		Mats.WOOD:
			var s := _emit(parent, pos, normal, _box_mesh(Vector3(0.006, 0.07, 0.006), _chip_mat), n, 5.0, 50, 1.5, col)
			s.particle_flag_align_y = true # splinters fly lengthwise
			_dust(parent, pos, normal, col.lightened(0.2), int(3 * scale), 0.2 * sqrt(scale), 1.0, 1.5)
		Mats.GLASS:
			var g := _emit(parent, pos, normal, _quad(0.02, _glint_mat), n * 3, 3.0, 80, 1.2, Color(1, 1, 1))
			var ramp := Gradient.new() # twinkle: bright, dim, bright, gone
			ramp.offsets = PackedFloat32Array([0.0, 0.3, 0.5, 0.7, 1.0])
			ramp.colors = PackedColorArray([Color(1, 1, 1, 1), Color(0.6, 0.8, 1, 0.2), Color(1, 1, 1, 1), Color(0.6, 0.8, 1, 0.3), Color(1, 1, 1, 0)])
			g.color_ramp = ramp
		_:
			_emit(parent, pos, normal, _box_mesh(Vector3.ONE * 0.015, _chip_mat), n, 3.0, 35, 0.8, col)
			_dust(parent, pos, normal, col, int(4 * scale), 0.25, 1.2, 1.5)


## Short-lived hot sparks, e.g. where the laser burns.
static func sparks(parent: Node, pos: Vector3, normal: Vector3) -> void:
	_init_mats()
	var p := _emit(parent, pos, normal, _quad(0.03, _glint_mat), 6, 3.0, 60, 0.35, Color(1.0, 0.6, 0.25))
	p.gravity = Vector3(0, -6, 0)


## Dark spot projected onto `onto` (follows it if it moves). Oldest decals are recycled.
static func decal(onto: Node3D, pos: Vector3, normal: Vector3, size: float, tint := Color.WHITE) -> void:
	_init_mats()
	var d := Decal.new()
	d.texture_albedo = _hole
	d.modulate = tint
	d.size = Vector3(size, size * 0.6, size)
	d.cull_mask = 1
	onto.add_child(d)
	var up := Vector3.UP
	var basis := Basis(Vector3.RIGHT, PI) if normal.dot(up) < -0.999 else Basis(Quaternion(up, normal.normalized()))
	d.global_transform = Transform3D(basis.rotated(normal.normalized(), randf() * TAU), pos)
	_decals.append(weakref(d))
	while _decals.size() > MAX_DECALS:
		var old = _decals.pop_front().get_ref()
		if old != null:
			old.queue_free()


static func explosion(parent: Node, pos: Vector3, normal: Vector3, onto: Node3D) -> void:
	_init_mats()
	var p := _emit(parent, pos, normal, _box_mesh(Vector3.ONE * 0.06, _chip_mat), 70, 14.0, 180, 1.2, Color.WHITE)
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1, 0.75, 0.3), Color(0.25, 0.22, 0.2)])
	p.color_ramp = g
	_dust(parent, pos, normal, Color(0.3, 0.28, 0.26), 24, 1.4, 4.0, 4.0)
	if onto != null:
		decal(onto, pos, normal, 2.5, Color(1, 1, 1, 0.85))
	var l := OmniLight3D.new()
	l.light_color = Color(1, 0.6, 0.3)
	l.light_energy = 16
	l.omni_range = 12
	l.shadow_enabled = true
	parent.add_child(l)
	l.global_position = pos
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.4)
	tw.tween_callback(l.queue_free)
