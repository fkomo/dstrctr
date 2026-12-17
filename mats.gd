## Material kinds: render material, physics material, density.
extends RefCounted

enum { CONCRETE, WOOD, GLASS, GROUND }
const NAMES := ["concrete", "wood", "glass", "ground"]
const DENSITY := [2400.0, 600.0, 2500.0, 0.0] # kg/m^3
const FRICTION := [0.8, 0.6, 0.4, 0.9]
# fracture: damage-radius multiplier, Voronoi seeds near/far from impact, clustering
# exponent (>1 = denser at impact), Voronoi space scale (wood: cells 3x longer along X grain)
const FRAGILITY := [1.0, 1.4, 50.0, 0.0]
const N_NEAR := [14, 10, 30, 0]
const N_FAR := [8, 6, 0, 0]
const CLUSTER := [0.6, 0.8, 1.6, 1.0]
const GRAIN := [Vector3.ONE, Vector3(0.33, 1, 1), Vector3.ONE, Vector3.ONE]
# impact speed change [m/s] that breaks the material. Impact stress ~ density*wave speed*dv,
# so this is (roughly) size-independent: glass ~0.3 m fall, concrete ~2 m fall, wood ~4 m fall
const BREAK_DV := [6.0, 9.0, 2.5, INF]
# load a storey's wall section can carry [Pa]. Far below real crushing strength (concrete
# ~30 MPa): a cut-up wall fails much earlier by buckling and off-centre loads. Tuned so the
# intact tower's ground storey (and the lowest timber storey) runs at ~50%: it gives way
# once about half its walls are gone. Only the shell bears; interior walls are partitions.
const BEARING := [5.0e6, 2.6e6, 0.0, 0.0]
# how far a floor may reach from its nearest support before it cracks off [m]
const SPAN := [4.0, 2.5, 0.5, 0.0]
const DUST := [Color(0.62, 0.62, 0.6), Color(0.55, 0.4, 0.25), Color(0.85, 0.93, 0.97), Color(0.35, 0.3, 0.22)]

static var _mats := {}
static var _phys := {}


static func material(k: int) -> StandardMaterial3D:
	if not _mats.has(k):
		_mats[k] = _make(k)
	return _mats[k]


static func physics(k: int) -> PhysicsMaterial:
	if not _phys.has(k):
		var p := PhysicsMaterial.new()
		p.friction = FRICTION[k]
		p.bounce = 0.05
		_phys[k] = p
	return _phys[k]


static func _tex(freq: float, colors: Array, octaves := 5, normal := false, warp := false) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.frequency = freq
	n.fractal_octaves = octaves
	if warp:
		n.domain_warp_enabled = true
		n.domain_warp_amplitude = 30.0
	var t := NoiseTexture2D.new()
	t.width = 1024
	t.height = 1024
	t.seamless = true
	t.noise = n
	if normal:
		t.as_normal_map = true
		t.bump_strength = 6.0
	else:
		var g := Gradient.new()
		var offs := PackedFloat32Array()
		for i in colors.size():
			offs.append(float(i) / (colors.size() - 1))
		g.offsets = offs
		g.colors = PackedColorArray(colors)
		t.color_ramp = g
	return t


# Triplanar mapping (object-local) so any cut face of a future chunk gets textured without UVs.
static func _make(k: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.uv1_triplanar = true
	match k:
		CONCRETE:
			m.albedo_texture = _tex(0.02, [Color(0.42, 0.42, 0.4), Color(0.63, 0.62, 0.59), Color(0.5, 0.5, 0.48)])
			m.normal_enabled = true
			m.normal_texture = _tex(0.05, [], 6, true)
			m.roughness = 0.95
			m.uv1_scale = Vector3.ONE * 0.5
		WOOD:
			m.albedo_texture = _tex(0.004, [Color(0.45, 0.28, 0.14), Color(0.62, 0.42, 0.22), Color(0.4, 0.24, 0.12), Color(0.58, 0.38, 0.2), Color(0.45, 0.28, 0.14)], 3, false, true)
			m.normal_enabled = true
			m.normal_texture = _tex(0.01, [], 3, true, true)
			m.normal_scale = 0.4
			m.roughness = 0.75
			m.uv1_scale = Vector3(0.25, 2.0, 2.0) # stretched along X = grain direction
		GLASS:
			m.uv1_triplanar = false
			m.albedo_color = Color(0.75, 0.88, 0.92, 0.18)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.roughness = 0.03
			m.metallic_specular = 0.9
		GROUND:
			m.albedo_texture = _tex(0.008, [Color(0.25, 0.3, 0.15), Color(0.33, 0.36, 0.2), Color(0.38, 0.33, 0.24), Color(0.28, 0.32, 0.17)])
			m.normal_enabled = true
			m.normal_texture = _tex(0.04, [], 6, true)
			m.roughness = 1.0
			m.uv1_world_triplanar = true
			m.uv1_scale = Vector3.ONE * 0.1
	return m
