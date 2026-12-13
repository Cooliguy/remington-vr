extends RefCounted
## Accurate collision for long, thin models (guns): cut the mesh into slabs along its length, split
## every slab where there's an air gap (e.g. between pistol grip and trigger guard, under the barrel),
## and wrap each piece in a convex hull. Far tighter than a few boxes, and no hidden "barriers".
## Results are cached per mesh, so it only costs time the first time a model is used.

static var _cache := {}
const USE_BOXES := true   # boxes per slice: cheaper for the physics and very stable

## Returns [[ConvexPolygonShape3D, Transform3D(identity)], ...] in the space given by `xf`.
static func hulls(mesh: Mesh, xf := Transform3D(), slab := 0.035, gap := 0.008) -> Array:
	var key := str(mesh.get_rid()) + str(xf) + str(slab)
	if _cache.has(key):
		return _cache[key]
	var faces: PackedVector3Array = mesh.get_faces()
	var n := faces.size() / 3
	var zmin := INF
	var zmax := -INF
	var tri := PackedVector3Array()
	tri.resize(faces.size())
	for i in faces.size():
		var p: Vector3 = xf * faces[i]
		tri[i] = p
		zmin = minf(zmin, p.z)
		zmax = maxf(zmax, p.z)
	var nslab := maxi(1, int(ceil((zmax - zmin) / slab)))
	# per slab: list of triangles (indices) that touch it
	var slabs := []
	for s in nslab:
		slabs.append(PackedInt32Array())
	for t in n:
		var a := tri[t * 3].z
		var b := tri[t * 3 + 1].z
		var c := tri[t * 3 + 2].z
		var s0 := clampi(int((minf(a, minf(b, c)) - zmin) / slab), 0, nslab - 1)
		var s1 := clampi(int((maxf(a, maxf(b, c)) - zmin) / slab), 0, nslab - 1)
		for s in range(s0, s1 + 1):
			slabs[s].append(t)
	var out := []
	for s in nslab:
		var ts: PackedInt32Array = slabs[s]
		if ts.is_empty():
			continue
		var z0 := zmin + s * slab
		var z1 := z0 + slab
		# cluster the slab's triangles by their (clipped) y/x extents: merge overlapping boxes
		var boxes := []   # [ymin, ymax, xmin, xmax, points]
		for t in ts:
			var pts := PackedVector3Array()
			for k in 3:
				var p := tri[t * 3 + k]
				pts.append(Vector3(p.x, p.y, clampf(p.z, z0, z1)))
			var by := Vector2(INF, -INF)
			var bx := Vector2(INF, -INF)
			for p in pts:
				by = Vector2(minf(by.x, p.y), maxf(by.y, p.y))
				bx = Vector2(minf(bx.x, p.x), maxf(bx.y, p.x))
			boxes.append([by.x, by.y, bx.x, bx.y, pts])
		boxes.sort_custom(func(a, b): return a[0] < b[0])
		var clusters := []
		for bx in boxes:
			var merged := false
			for cl in clusters:
				if bx[0] <= cl[1] + gap and bx[1] >= cl[0] - gap and bx[2] <= cl[3] + gap and bx[3] >= cl[2] - gap:
					cl[0] = minf(cl[0], bx[0]); cl[1] = maxf(cl[1], bx[1])
					cl[2] = minf(cl[2], bx[2]); cl[3] = maxf(cl[3], bx[3])
					cl[4].append_array(bx[4])
					merged = true
					break
			if not merged:
				clusters.append([bx[0], bx[1], bx[2], bx[3], PackedVector3Array(bx[4])])
		for cl in clusters:
			var pts: PackedVector3Array = _dedupe(cl[4])
			if pts.size() < 4:
				continue
			if USE_BOXES:
				var bb := AABB(pts[0], Vector3.ZERO)
				for q in pts:
					bb = bb.expand(q)
				var bs := BoxShape3D.new()
				bs.size = bb.size.max(Vector3.ONE * 0.004)
				bs.margin = 0.001
				out.append([bs, Transform3D(Basis(), bb.get_center())])
			else:
				var sh := ConvexPolygonShape3D.new()
				sh.points = pts
				sh.margin = 0.001
				out.append([sh, Transform3D()])
	_cache[key] = out
	return out

## Snap to a 1.5 mm grid and drop duplicates (keeps hull building fast).
static func _dedupe(pts: PackedVector3Array) -> PackedVector3Array:
	var seen := {}
	var out := PackedVector3Array()
	for p in pts:
		var k := Vector3i(roundi(p.x / 0.0015), roundi(p.y / 0.0015), roundi(p.z / 0.0015))
		if not seen.has(k):
			seen[k] = true
			out.append(p)
	return out

## Mesh instances under `root` with the given names -> their transforms relative to `root`.
static func mesh_xf(root: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D()
	var n: Node = node
	while n != null and n != root:
		xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf
