extends Node3D
## Hand model ported from Cooliguy's "Viewmodel Feel Lab" artifact: faceted block palm with a
## knuckle ridge and palm heel, 3-segment fingers (index/middle/ring/pinky length 1/1.08/1.02/0.8),
## an angled 3-segment thumb, and 3-step face shading (top / sides / underside + lit front).
##
## The model is built in the artifact's own frame (back of hand +Y, fingers -Z, curl bends towards
## -Y) and then turned into the OpenXR grip-pose frame used by the physics hand:
## origin = fist centre, -Z = index pointing direction, +Y = thumb side,
## palm faces -X on the right hand and +X on the left hand.

const TOP := Color(0.878, 0.675, 0.518)     # skin 0xe0ac84
const SIDE := Color(0.850, 0.535, 0.346)    # offsetHSL(-.01, .03, -.1)
const UNDER := Color(0.815, 0.380, 0.181)   # offsetHSL(-.02, .04, -.2)
const FRONT := Color(0.891, 0.707, 0.566)   # top, lightness +.03
const SLEEVE := Color(0.231, 0.290, 0.227)  # 0x3b4a3a

const FINGER_X := [-0.026, -0.009, 0.009, 0.026]   # index .. pinky (mirrored per side)
const FINGER_LEN := [1.0, 1.08, 1.02, 0.8]
const SEG := [0.03, 0.022, 0.017]
const THUMB_SEG := [0.03, 0.024, 0.018]
const CURL_MAX := 1.25                               # the artifact's gripping curl

var side := 1.0   # +1 right, -1 left
var index_tip: Node3D
var _tips: Array[Node3D] = []
var finger_limit := [1.0, 1.0, 1.0, 1.0, 1.0]
var _model: Node3D
var _fingers: Array = []     # Array[Array[Node3D]] pivots per finger
var _thumb: Array[Node3D] = []
var _thumb_base_basis := Basis()
var _mat: StandardMaterial3D

func setup(p_side: float) -> void:
	side = p_side
	_mat = StandardMaterial3D.new()
	_mat.vertex_color_use_as_albedo = true
	_mat.roughness = 0.55
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.vertex_color_is_srgb = true
	_model = Node3D.new()
	_model.name = "HandModel"
	# artifact frame -> grip frame: back of hand (+Y) -> +X*side, thumb side -> +Y
	_model.transform = Transform3D(Basis(Vector3(0, 0, 1), -PI * 0.5 * side), Vector3(0.024 * side, 0.0, 0.056))
	add_child(_model)
	_build()
	set_curl(0.0, 0.0, 0.0)

func _build() -> void:
	# palm, knuckle ridge, heel
	_part(_model, Vector3(0.075, 0.026, 0.08), Vector3(0, 0, -0.04))
	_part(_model, Vector3(0.07, 0.008, 0.012), Vector3(0, 0.016, -0.078))
	_part(_model, Vector3(0.06, 0.02, 0.03), Vector3(0, -0.016, -0.012))
	# sleeve cuff at the wrist
	_part(_model, Vector3(0.062, 0.036, 0.04), Vector3(0, -0.002, 0.018), SLEEVE)

	for i in 4:
		var p := Node3D.new()
		p.position = Vector3(FINGER_X[i] * side, 0, -0.082)
		_model.add_child(p)
		var segs: Array[Node3D] = []
		for j in 3:
			var ln: float = SEG[j] * FINGER_LEN[i]
			_part(p, Vector3(0.016 - j * 0.001, 0.016, ln), Vector3(0, 0, -ln * 0.5))
			segs.append(p)
			var n := Node3D.new()
			n.position = Vector3(0, 0, -ln - 0.001)
			p.add_child(n)
			p = n
		if i == 0:
			index_tip = p
		_fingers.append(segs)
		_tips.append(p)

	# thumb sits on the index side and angles in across the palm
	var t := Node3D.new()
	t.position = Vector3(-0.04 * side, -0.005, -0.03)
	t.rotation = Vector3(0, -0.8 * side, -0.5 * side)
	_thumb_base_basis = t.basis
	_model.add_child(t)
	for j in 3:
		var ln: float = THUMB_SEG[j]
		_part(t, Vector3(0.019, 0.018, ln), Vector3(0, 0, -ln * 0.5))
		_thumb.append(t)
		var n := Node3D.new()
		n.position = Vector3(0, 0, -ln)
		t.add_child(n)
		t = n
	_tips.append(t)

## Box with per-face colours (+X/-X side, +Y top, -Y underside, +Z front-lit, -Z side).
func _part(parent: Node3D, size: Vector3, pos: Vector3, tint := Color(0, 0, 0, 0)) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := size * 0.5
	var faces := [
		[Vector3(1, 0, 0), SIDE], [Vector3(-1, 0, 0), SIDE],
		[Vector3(0, 1, 0), TOP], [Vector3(0, -1, 0), UNDER],
		[Vector3(0, 0, 1), FRONT], [Vector3(0, 0, -1), SIDE],
	]
	for f in faces:
		var n: Vector3 = f[0]
		var col: Color = f[1]
		if tint.a > 0.0:
			var k := col.get_luminance() / TOP.get_luminance()
			col = Color(tint.r * k, tint.g * k, tint.b * k)
		var u := Vector3(n.y, n.z, n.x)   # two axes perpendicular to n
		var v := n.cross(u)
		var c := n * h
		var du := u * h
		var dv := v * h
		var a := c - du - dv
		var b := c + du - dv
		var cc := c + du + dv
		var d := c - du + dv
		for p in [a, b, cc, a, cc, d]:
			st.set_normal(n)
			st.set_color(col)
			st.add_vertex(p)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _mat
	mi.position = pos
	parent.add_child(mi)

## index / grip / thumb in 0..1 (0 = open hand, 1 = the artifact's full grip curl 1.25).
## Middle, ring and pinky follow grip. Each finger stops at finger_limit[i] (set by the physics hand
## when that finger would go into something).
func set_curl(index: float, grip: float, thumb: float) -> void:
	var tg := [index, grip, grip, grip, thumb]
	for i in 5:
		set_finger(i, minf(tg[i], finger_limit[i]))

## Curl one finger (0 index .. 3 pinky, 4 thumb) to c in 0..1.
func set_finger(i: int, c: float) -> void:
	if i == 4:
		var tc := c * CURL_MAX
		for j in _thumb.size():
			if j == 0:
				_thumb[j].basis = _thumb_base_basis
			else:
				_thumb[j].rotation = Vector3(-tc * 0.5, 0, 0)
		return
	var cc := c * CURL_MAX
	var segs: Array = _fingers[i]
	for j in segs.size():
		(segs[j] as Node3D).rotation = Vector3(-cc * (0.9 + j * 0.25) * (1.0 + i * 0.06), 0, 0)

## Set one joint angle directly (rad, + = curl towards the palm, - = bent backwards).
## Thumb joint 0 is its fixed base and ignores this.
func set_segment(i: int, j: int, a: float) -> void:
	if i == 4:
		if j == 0:
			_thumb[0].basis = _thumb_base_basis
		else:
			_thumb[j].rotation = Vector3(-a, 0, 0)
		return
	(_fingers[i][j] as Node3D).rotation = Vector3(-a, 0, 0)

## Target joint angles for a curl amount (same shape as set_finger).
func curl_angles(i: int, c: float) -> Array:
	if i == 4:
		var tc := c * CURL_MAX * 0.5
		return [0.0, tc, tc]
	var cc := c * CURL_MAX
	return [cc * 0.9 * (1.0 + i * 0.06), cc * 1.15 * (1.0 + i * 0.06), cc * 1.4 * (1.0 + i * 0.06)]

## Mid point of segment j and its tip (global), for collision checks.
func segment_points(i: int, j: int) -> Array:
	var nodes: Array = _thumb if i == 4 else _fingers[i]
	var a: Vector3 = (nodes[j] as Node3D).global_position
	var b: Vector3 = (nodes[j + 1] as Node3D).global_position if j + 1 < nodes.size() else (_tips[i] as Node3D).global_position
	return [a, b]

## Knuckle -> joints -> tip, global positions, for finger i in its current pose.
func finger_chain(i: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	var nodes: Array = _thumb if i == 4 else _fingers[i]
	for n in nodes:
		out.append((n as Node3D).global_position)
	out.append((_tips[i] as Node3D).global_position)
	return out

## Direction from a finger's bones towards the palm side (where it touches things).
func finger_pad_dir(i: int, seg: int) -> Vector3:
	var nodes: Array = _thumb if i == 4 else _fingers[i]
	return -(nodes[seg] as Node3D).global_transform.basis.y.normalized()
