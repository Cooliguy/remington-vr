extends Node3D
## Detailed faceted low-poly hand: palm, 3-segment fingers, separate 3-segment thumb,
## knuckles, stepped shading. Local frame = OpenXR grip pose:
## origin at the fist centre, -Z = index-finger pointing direction, +Y = up (thumb side),
## palm faces -X on the right hand and +X on the left hand.

const LP := preload("res://game/core/lowpoly.gd")

const SKIN := Color(0.87, 0.67, 0.53)
const SKIN_DARK := Color(0.76, 0.55, 0.43)
const CUFF := Color(0.16, 0.17, 0.19)

# name, knuckle y, segment lengths, width (y), thickness (x)
const FINGERS := [
	["index", 0.030, [0.042, 0.026, 0.021], 0.0175, 0.0170],
	["middle", 0.010, [0.046, 0.029, 0.023], 0.0180, 0.0175],
	["ring", -0.010, [0.043, 0.027, 0.021], 0.0170, 0.0165],
	["pinky", -0.029, [0.034, 0.021, 0.018], 0.0150, 0.0150],
]
const MAX_CURL := [deg_to_rad(82.0), deg_to_rad(98.0), deg_to_rad(72.0)]
const THUMB_SEGS := [0.034, 0.028, 0.022]

var side := 1.0   # +1 right, -1 left
var _fingers := {}    # name -> Array[Node3D] pivots
var _thumb: Array[Node3D] = []
var index_tip: Node3D
var _curl := {"index": 0.0, "middle": 0.0, "ring": 0.0, "pinky": 0.0, "thumb": 0.0}

func setup(p_side: float) -> void:
	side = p_side
	_build()

func _build() -> void:
	var mat := LP.material(0.75)
	var x_back := 0.030 * side
	# palm
	var st := LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(x_back, 0.0, 0.020)), Vector3(0.026, 0.088, 0.090), SKIN, 0.3)
	# thenar pad (thumb muscle) on the palm side
	LP.block(st, Transform3D(Basis(), Vector3(0.017 * side, 0.024, 0.040)), Vector3(0.016, 0.040, 0.050), SKIN_DARK, 0.4)
	# knuckles
	for f in FINGERS:
		LP.block(st, Transform3D(Basis(), Vector3(0.044 * side, f[1], -0.021)), Vector3(0.008, f[3] * 0.95, 0.016), SKIN_DARK, 0.45)
	# cuff / sleeve
	LP.block(st, Transform3D(Basis(), Vector3(0.030 * side, 0.0, 0.088)), Vector3(0.052, 0.074, 0.040), CUFF, 0.3)
	var palm := MeshInstance3D.new()
	palm.mesh = LP.finish(st, mat)
	palm.name = "Palm"
	add_child(palm)

	for f in FINGERS:
		var pivots: Array[Node3D] = []
		var parent: Node3D = self
		var pos := Vector3(0.031 * side, f[1], -0.026)
		var w: float = f[3]
		var t: float = f[4]
		for i in 3:
			var piv := Node3D.new()
			piv.position = pos
			parent.add_child(piv)
			var L: float = f[2][i]
			var taper := 1.0 - 0.08 * (i + 1)
			var s := LP.begin()
			LP.prism(s, Transform3D(), 6, L, Vector2(t * 0.5 * (taper + 0.08), w * 0.5 * (taper + 0.08)), Vector2(t * 0.5 * taper, w * 0.5 * taper), SKIN if i < 2 else SKIN_DARK, PI / 6.0)
			var mi := MeshInstance3D.new()
			mi.mesh = LP.finish(s, mat)
			piv.add_child(mi)
			pivots.append(piv)
			parent = piv
			pos = Vector3(0, 0, -L)
		var tip := Node3D.new()
		tip.position = pos
		parent.add_child(tip)
		if f[0] == "index":
			index_tip = tip
		_fingers[f[0]] = pivots

	# thumb: base on the palm side, angled forward and across
	var tparent: Node3D = self
	var tpos := Vector3(0.016 * side, 0.040, 0.026)
	for i in 3:
		var piv := Node3D.new()
		piv.position = tpos
		if i == 0:
			piv.basis = Basis(Vector3.UP, deg_to_rad(28.0) * side) * Basis(Vector3.RIGHT, deg_to_rad(12.0))
		tparent.add_child(piv)
		var L: float = THUMB_SEGS[i]
		var s := LP.begin()
		var r := 0.0105 - 0.0012 * i
		LP.prism(s, Transform3D(), 6, L, Vector2(r, r * 0.95), Vector2(r * 0.9, r * 0.85), SKIN if i < 2 else SKIN_DARK, PI / 6.0)
		var mi := MeshInstance3D.new()
		mi.mesh = LP.finish(s, mat)
		piv.add_child(mi)
		_thumb.append(piv)
		tparent = piv
		tpos = Vector3(0, 0, -L)
	_apply()

## index/grip/thumb in 0..1. Middle/ring/pinky follow grip.
func set_curl(index: float, grip: float, thumb: float) -> void:
	_curl["index"] = index
	_curl["middle"] = grip
	_curl["ring"] = grip
	_curl["pinky"] = grip
	_curl["thumb"] = thumb
	_apply()

func _apply() -> void:
	for f in FINGERS:
		var c: float = _curl[f[0]]
		var piv: Array = _fingers.get(f[0], [])
		for i in piv.size():
			# curl towards the palm (-X on the right hand)
			piv[i].basis = Basis(Vector3.UP, MAX_CURL[i] * c * side)
	var tc: float = _curl["thumb"]
	for i in _thumb.size():
		var b := Basis(Vector3.UP, deg_to_rad(38.0) * tc * side) * Basis(Vector3.RIGHT, -deg_to_rad(20.0) * tc)
		if i == 0:
			b = Basis(Vector3.UP, deg_to_rad(28.0 + 20.0 * tc) * side) * Basis(Vector3.RIGHT, deg_to_rad(12.0 - 10.0 * tc))
		_thumb[i].basis = b
