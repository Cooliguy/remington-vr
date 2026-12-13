extends RefCounted
## Faceted low-poly mesh helpers with baked stepped shading (vertex colours, flat normals).

const LIGHT := Vector3(0.35, 1.0, 0.45)

static func shade(base: Color, n: Vector3) -> Color:
	var d := clampf(n.normalized().dot(LIGHT.normalized()), -1.0, 1.0)
	var step := floorf((d * 0.5 + 0.5) * 4.0) / 4.0   # 4 shading steps
	var k := 0.62 + 0.38 * step
	return Color(base.r * k, base.g * k, base.b * k, base.a)

## Prism along local -Z from the origin of `xf`. r0 = (rx, ry) radius at base, r1 at tip.
static func prism(st: SurfaceTool, xf: Transform3D, sides: int, length: float, r0: Vector2, r1: Vector2, color: Color, rot_offset := 0.0, caps := true) -> void:
	var base := []
	var tip := []
	for i in sides:
		var a := TAU * float(i) / sides + rot_offset
		base.append(xf * Vector3(cos(a) * r0.x, sin(a) * r0.y, 0.0))
		tip.append(xf * Vector3(cos(a) * r1.x, sin(a) * r1.y, -length))
	for i in sides:
		var j := (i + 1) % sides
		_quad(st, base[i], base[j], tip[j], tip[i], color)
	if caps:
		var cb := xf * Vector3.ZERO
		var ct := xf * Vector3(0, 0, -length)
		for i in sides:
			var j := (i + 1) % sides
			_tri(st, cb, base[j], base[i], color)
			_tri(st, ct, tip[i], tip[j], color)

## Chamfered block centred on xf origin.
static func block(st: SurfaceTool, xf: Transform3D, size: Vector3, color: Color, chamfer := 0.25) -> void:
	# Build as an 8-sided prism whose cross-section is a chamfered rectangle.
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var cx := hx * chamfer
	var cy := hy * chamfer
	var c := minf(cx, cy)
	var pts := [Vector2(hx, hy - c), Vector2(hx - c, hy), Vector2(-hx + c, hy), Vector2(-hx, hy - c),
		Vector2(-hx, -hy + c), Vector2(-hx + c, -hy), Vector2(hx - c, -hy), Vector2(hx, -hy + c)]
	var z0 := size.z * 0.5
	var z1 := -size.z * 0.5
	var front := []
	var back := []
	for p in pts:
		front.append(xf * Vector3(p.x, p.y, z0))
		back.append(xf * Vector3(p.x, p.y, z1))
	var n := pts.size()
	for i in n:
		var j := (i + 1) % n
		_quad(st, front[i], front[j], back[j], back[i], color)
	var cf := xf * Vector3(0, 0, z0)
	var cb := xf * Vector3(0, 0, z1)
	for i in n:
		var j := (i + 1) % n
		_tri(st, cf, front[j], front[i], color)
		_tri(st, cb, back[i], back[j], color)

static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, base: Color) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-14:
		return
	n = n.normalized()
	# Ensure outward winding is irrelevant: we render double-sided-safe by using normal for shading only.
	var col := shade(base, n)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(b)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(c)

static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	_tri(st, a, b, c, color)
	_tri(st, a, c, d, color)

static func begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

static func material(roughness := 0.8) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = roughness
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

static func finish(st: SurfaceTool, mat: Material = null) -> ArrayMesh:
	var mesh := st.commit()
	if mat == null:
		mat = material()
	mesh.surface_set_material(0, mat)
	return mesh
