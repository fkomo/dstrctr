## Convex polyhedron in body-local space: planar convex faces, vertices CCW seen
## from outside, each face on plane n·x = d. Clipping, Voronoi cells, mass props.
class_name Poly
extends RefCounted

const EPS := 1e-5

var faces: Array[PackedVector3Array] = []
var normals := PackedVector3Array()
var ds := PackedFloat64Array()

var _vol := -1.0
var _cen := Vector3.ZERO
var _mesh: ArrayMesh
var _shape: ConvexPolygonShape3D
var _points := PackedVector3Array()
var _aabb := AABB()


func add_face(pts: PackedVector3Array, n: Vector3, d := NAN) -> void:
	_points = PackedVector3Array() # invalidate caches
	_vol = -1.0
	faces.append(pts)
	normals.append(n)
	ds.append(n.dot(pts[0]) if is_nan(d) else d)


static func box(size: Vector3) -> Poly:
	var p := Poly.new()
	var h := size / 2
	for a in 3:
		for s in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[a] = s
			var u := Vector3.ZERO
			u[(a + 1) % 3] = 1
			var v := Vector3.ZERO
			v[(a + 2) % 3] = 1
			if s < 0:
				var t := u
				u = v
				v = t
			var c := n * h[a]
			var hu := u * h
			var hv := v * h
			p.add_face(PackedVector3Array([c - hu - hv, c + hu - hv, c + hu + hv, c - hu + hv]), n)
	return p


## Keep the part with n·x <= d. Returns self if untouched, null if nothing is left.
func clip(n: Vector3, d: float) -> Poly:
	var any_out := false
	var any_in := false
	for f in faces:
		for q in f:
			var s := n.dot(q) - d
			if s > EPS:
				any_out = true
			elif s < -EPS:
				any_in = true
	if not any_out:
		return self
	if not any_in:
		return null
	var r := Poly.new()
	var cap := PackedVector3Array()
	for i in faces.size():
		var f := faces[i]
		var m := f.size()
		var out := PackedVector3Array()
		for k in m:
			var a := f[k]
			var b := f[(k + 1) % m]
			var da := n.dot(a) - d
			var db := n.dot(b) - d
			if da <= EPS:
				out.append(a)
				if da >= -EPS:
					cap.append(a)
			if (da < -EPS and db > EPS) or (da > EPS and db < -EPS):
				var x := a.lerp(b, da / (da - db))
				out.append(x)
				cap.append(x)
		out = _dedup(out)
		if out.size() >= 3:
			r.add_face(out, normals[i], ds[i])
	cap = _dedup(cap)
	if cap.size() >= 3:
		r.add_face(_sort_ccw(cap, n), n, d)
	return r if r.faces.size() >= 4 else null


## Voronoi cells of `base` around `seeds`. Returns [[seed, cell], ...] (empty cells skipped).
static func voronoi(base: Poly, seeds: PackedVector3Array) -> Array:
	var sd := _dedup(seeds)
	# drop seeds that can't own any point of base: some other seed is nearer to all of its box
	var box := base.aabb()
	var corners := []
	for k in 8:
		corners.append(box.get_endpoint(k))
	var near := PackedFloat64Array()
	var best_far := INF
	for q in sd:
		var far := 0.0
		for e in corners:
			far = maxf(far, q.distance_to(e))
		best_far = minf(best_far, far)
		near.append(q.distance_to(q.clamp(box.position, box.end)))
	var kept := PackedVector3Array()
	for i in sd.size():
		if near[i] <= best_far:
			kept.append(sd[i])
	sd = kept
	var result := []
	for i in sd.size():
		var si := sd[i]
		var order := range(sd.size())
		order.erase(i)
		order.sort_custom(func(a, b): return si.distance_squared_to(sd[a]) < si.distance_squared_to(sd[b]))
		var cell: Poly = base
		var rad := cell._radius(si)
		for j in order:
			var sj := sd[j]
			if si.distance_to(sj) * 0.5 > rad:
				break # all further seeds are too far to cut this cell
			var n := (sj - si).normalized()
			cell = cell.clip(n, n.dot((si + sj) * 0.5))
			if cell == null:
				break
			rad = cell._radius(si)
		if cell != null:
			result.append([si, cell])
	return result


func scaled(s: Vector3) -> Poly:
	var r := Poly.new()
	for f in faces:
		var g := PackedVector3Array()
		for q in f:
			g.append(q * s)
		r.add_face(g, _newell(g))
	return r


func volume() -> float:
	if _vol < 0:
		_compute()
	return _vol


func centroid() -> Vector3:
	if _vol < 0:
		_compute()
	return _cen


func _compute() -> void:
	var o := faces[0][0]
	var v := 0.0
	var c := Vector3.ZERO
	for f in faces:
		for i in range(1, f.size() - 1):
			var tv := (f[0] - o).dot((f[i] - o).cross(f[i + 1] - o)) / 6.0
			v += tv
			c += tv * (o + f[0] + f[i] + f[i + 1]) / 4.0
	_vol = maxf(v, 0.0)
	_cen = c / v if v > 1e-12 else o


func points() -> PackedVector3Array:
	if _points.is_empty():
		var r := PackedVector3Array()
		for f in faces:
			r.append_array(f)
		_points = _dedup(r)
		_aabb = AABB(_points[0], Vector3.ZERO)
		for q in _points:
			_aabb = _aabb.expand(q)
	return _points


func aabb() -> AABB:
	points()
	return _aabb


func contains(p: Vector3, eps := EPS) -> bool:
	for i in faces.size():
		if normals[i].dot(p) - ds[i] > eps:
			return false
	return true


## Lower bound of distance from p to the polyhedron (exact on face regions, 0 inside).
func dist(p: Vector3) -> float:
	var m := 0.0
	for i in faces.size():
		m = maxf(m, normals[i].dot(p) - ds[i])
	return m


func random_point(box: AABB, rng: RandomNumberGenerator) -> Vector3:
	for i in 30:
		var q := box.position + box.size * Vector3(rng.randf(), rng.randf(), rng.randf())
		if contains(q):
			return q
	return centroid()


## p if inside, else the point where the segment centroid -> p leaves the polyhedron.
func pull_inside(p: Vector3) -> Vector3:
	if contains(p):
		return p
	var c := centroid()
	var lo := 0.0
	var hi := 1.0
	for i in 14:
		var m := (lo + hi) * 0.5
		if contains(c.lerp(p, m)):
			lo = m
		else:
			hi = m
	return c.lerp(p, lo)


## True if the two share a face patch (coplanar, opposite normals, overlapping area).
func touches(o: Poly) -> bool:
	for i in faces.size():
		for j in o.faces.size():
			if normals[i].dot(o.normals[j]) > -0.999 or absf(ds[i] + o.ds[j]) > 1e-3:
				continue
			if _overlap(faces[i], o.faces[j], normals[i]):
				return true
	return false


func mesh() -> ArrayMesh:
	if _mesh == null:
		var v := PackedVector3Array()
		var nn := PackedVector3Array()
		var t := PackedFloat32Array()
		for i in faces.size():
			var f := faces[i]
			var n := normals[i]
			var tan := (f[1] - f[0]).normalized()
			for k in range(1, f.size() - 1):
				for q in [f[0], f[k + 1], f[k]]: # clockwise = Godot front face
					v.append(q)
					nn.append(n)
					t.append_array([tan.x, tan.y, tan.z, 1.0])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = v
		arrays[Mesh.ARRAY_NORMAL] = nn
		arrays[Mesh.ARRAY_TANGENT] = t
		_mesh = ArrayMesh.new()
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _mesh


func shape() -> ConvexPolygonShape3D:
	if _shape == null:
		_shape = ConvexPolygonShape3D.new()
		_shape.points = points()
		_shape.margin = 0.004
	return _shape


func _radius(p: Vector3) -> float:
	var r := 0.0
	for f in faces:
		for q in f:
			r = maxf(r, p.distance_squared_to(q))
	return sqrt(r)


static func _dedup(pts: PackedVector3Array) -> PackedVector3Array:
	var r := PackedVector3Array()
	for q in pts:
		var dup := false
		for e in r:
			if e.distance_squared_to(q) < 1e-10:
				dup = true
				break
		if not dup:
			r.append(q)
	return r


static func _sort_ccw(pts: PackedVector3Array, n: Vector3) -> PackedVector3Array:
	var c := Vector3.ZERO
	for q in pts:
		c += q
	c /= pts.size()
	var u := (pts[0] - c).normalized()
	var v := n.cross(u)
	var arr := Array(pts)
	arr.sort_custom(func(a, b): return atan2((a - c).dot(v), (a - c).dot(u)) < atan2((b - c).dot(v), (b - c).dot(u)))
	return PackedVector3Array(arr)


static func _newell(f: PackedVector3Array) -> Vector3:
	var n := Vector3.ZERO
	for i in f.size():
		var a := f[i]
		var b := f[(i + 1) % f.size()]
		n.x += (a.y - b.y) * (a.z + b.z)
		n.y += (a.z - b.z) * (a.x + b.x)
		n.z += (a.x - b.x) * (a.y + b.y)
	return n.normalized()


## Separating-axis test for two coplanar convex polygons; needs >1 mm overlap.
static func _overlap(a: PackedVector3Array, b: PackedVector3Array, n: Vector3) -> bool:
	for poly in [a, b]:
		var m: int = poly.size()
		for i in m:
			var ax := n.cross(poly[(i + 1) % m] - poly[i])
			if ax.length_squared() < 1e-12:
				continue
			ax = ax.normalized()
			var amin := INF
			var amax := -INF
			var bmin := INF
			var bmax := -INF
			for q in a:
				amin = minf(amin, ax.dot(q))
				amax = maxf(amax, ax.dot(q))
			for q in b:
				bmin = minf(bmin, ax.dot(q))
				bmax = maxf(bmax, ax.dot(q))
			if amax < bmin + 1e-3 or bmax < amin + 1e-3:
				return false
	return true


func translated(v: Vector3) -> Poly:
	var r := Poly.new()
	for i in faces.size():
		var g := PackedVector3Array()
		for q in faces[i]:
			g.append(q + v)
		r.add_face(g, normals[i], ds[i] + normals[i].dot(v))
	return r


## Box from min to max corner.
static func cuboid(lo: Vector3, hi: Vector3) -> Poly:
	return box(hi - lo).translated((lo + hi) * 0.5)
