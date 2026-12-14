extends Node3D
## Another player's body, driven by their head + hand poses (net POSE packets).
## Faceted low-poly look like the dummies: helmet head with visor, chest + pelvis plates, arms
## that bend at the elbow (two-bone IK) to reach the real hand positions, and the same detailed
## finger hands as your own, curling with their grip / trigger.

const LP := preload("res://game/core/lowpoly.gd")
const HandVisual := preload("res://game/core/hand_visual.gd")
const PhysicsHand := preload("res://game/core/physics_hand.gd")

const UPPER := 0.29
const FORE := 0.28
const COLORS := [Color(0.85, 0.55, 0.2), Color(0.3, 0.6, 0.95), Color(0.45, 0.8, 0.35), Color(0.85, 0.35, 0.5), Color(0.75, 0.7, 0.25)]
const JOINT := Color(0.12, 0.12, 0.13)
const VISOR := Color(0.05, 0.07, 0.09)

var peer_id := 0
var player_name := "Player"

var _head: Node3D
var _torso: Node3D
var _pelvis: Node3D
var _arms := {}      # side -> {upper, fore, hand_node, visual}
var _label: Label3D
var _mat: StandardMaterial3D

# latest + smoothed pose
var _t_head := Transform3D()
var _t_hand := {-1.0: Transform3D(), 1.0: Transform3D()}
var _grip := {-1.0: 0.0, 1.0: 0.0}
var _trig := {-1.0: 0.0, 1.0: 0.0}
var _have := false
var _yaw := 0.0

func setup(id: int, p_name: String) -> void:
	peer_id = id
	player_name = p_name

func _ready() -> void:
	var col: Color = COLORS[peer_id % COLORS.size()]
	_mat = LP.material(0.7)
	# head: helmet block + visor + ear pads
	_head = Node3D.new()
	add_child(_head)
	var st := LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(0, 0.0, 0.01)), Vector3(0.2, 0.23, 0.23), col, 0.3)
	LP.block(st, Transform3D(Basis(), Vector3(0, 0.015, -0.105)), Vector3(0.16, 0.06, 0.03), VISOR, 0.4)
	LP.block(st, Transform3D(Basis(), Vector3(0.105, 0.0, 0.01)), Vector3(0.025, 0.08, 0.08), JOINT, 0.4)
	LP.block(st, Transform3D(Basis(), Vector3(-0.105, 0.0, 0.01)), Vector3(0.025, 0.08, 0.08), JOINT, 0.4)
	_mesh(_head, LP.finish(st, _mat))
	# torso: chest plate + collar + spine
	_torso = Node3D.new()
	add_child(_torso)
	st = LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(0, -0.14, 0)), Vector3(0.36, 0.3, 0.2), col, 0.28)
	LP.block(st, Transform3D(Basis(), Vector3(0, -0.12, -0.104)), Vector3(0.12, 0.12, 0.012), JOINT, 0.0)
	LP.block(st, Transform3D(Basis(), Vector3(0, 0.02, 0)), Vector3(0.12, 0.06, 0.1), JOINT, 0.3)
	LP.block(st, Transform3D(Basis(), Vector3(0, -0.34, 0)), Vector3(0.26, 0.12, 0.16), col.darkened(0.15), 0.3)
	_mesh(_torso, LP.finish(st, _mat))
	_pelvis = Node3D.new()
	add_child(_pelvis)
	st = LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(0, 0, 0)), Vector3(0.32, 0.14, 0.2), JOINT, 0.3)
	# legs: simple faceted columns hanging from the pelvis
	for s in [-1.0, 1.0]:
		LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(s * 0.09, -0.06, 0)), 6, 0.42, Vector2(0.065, 0.065), Vector2(0.055, 0.055), col.darkened(0.1), PI / 6.0)
		LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(s * 0.09, -0.5, 0)), 6, 0.4, Vector2(0.055, 0.055), Vector2(0.05, 0.05), col.darkened(0.2), PI / 6.0)
		LP.block(st, Transform3D(Basis(), Vector3(s * 0.09, -0.92, -0.04)), Vector3(0.1, 0.07, 0.22), JOINT, 0.3)
	_mesh(_pelvis, LP.finish(st, _mat))
	for s in [-1.0, 1.0]:
		var up := Node3D.new()
		add_child(up)
		st = LP.begin()
		LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3.ZERO), 6, UPPER, Vector2(0.05, 0.05), Vector2(0.043, 0.043), col, PI / 6.0)
		LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, 0.012, 0)), 6, 0.03, Vector2(0.056, 0.056), Vector2(0.056, 0.056), JOINT, PI / 6.0)
		_mesh(up, LP.finish(st, _mat))
		var fo := Node3D.new()
		add_child(fo)
		st = LP.begin()
		LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3.ZERO), 6, FORE, Vector2(0.042, 0.042), Vector2(0.034, 0.034), col.darkened(0.08), PI / 6.0)
		LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, 0.01, 0)), 6, 0.026, Vector2(0.048, 0.048), Vector2(0.048, 0.048), JOINT, PI / 6.0)
		_mesh(fo, LP.finish(st, _mat))
		var hn := Node3D.new()
		add_child(hn)
		var hv: Node3D = HandVisual.new()
		hn.add_child(hv)
		hv.setup(s)
		hv.transform = Transform3D(PhysicsHand.hand_pose().basis.scaled(Vector3.ONE * PhysicsHand.HAND_SCALE), Vector3.ZERO)
		_arms[s] = {"upper": up, "fore": fo, "hand": hn, "visual": hv}
	_label = Label3D.new()
	_label.text = player_name
	_label.font_size = 48
	_label.pixel_size = 0.0012
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.outline_size = 10
	_label.modulate = col.lightened(0.4)
	add_child(_label)
	visible = false

func _mesh(parent: Node3D, m: Mesh) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	parent.add_child(mi)

## head / hands as world transforms, curls 0..1
func apply_pose(head: Transform3D, lh: Transform3D, rh: Transform3D, lg: float, lt: float, rg: float, rt: float) -> void:
	_t_head = head
	_t_hand[-1.0] = lh
	_t_hand[1.0] = rh
	_grip[-1.0] = lg
	_trig[-1.0] = lt
	_grip[1.0] = rg
	_trig[1.0] = rt
	_have = true

var _snapped := false

func _process(delta: float) -> void:
	if not _have or _head == null:
		return
	if not _snapped:
		_snapped = true
		visible = true
		_head.global_transform = _t_head
		for sd in _arms:
			_arms[sd].hand.global_transform = _t_hand[sd]
	var k := clampf(delta * 18.0, 0.0, 1.0)
	_head.global_transform = _head.global_transform.interpolate_with(_t_head, k)
	var hp := _head.global_position
	# body yaw follows the head (lazily), the torso hangs under it
	var f := -_head.global_transform.basis.z
	f.y = 0
	if f.length() > 0.05:
		var target := atan2(-f.x, -f.z)
		var d := wrapf(target - _yaw, -PI, PI)
		if absf(d) > 0.6:
			_yaw += d - signf(d) * 0.6
		_yaw += d * clampf(delta * 2.5, 0.0, 1.0)
	var yb := Basis(Vector3.UP, _yaw)
	var neck := hp + yb * Vector3(0, -0.12, 0.07)
	_torso.global_transform = Transform3D(yb, neck)
	var floor_y := 0.0
	var pel := Vector3(neck.x, maxf(neck.y - 0.5, floor_y + 0.92), neck.z)
	_pelvis.global_transform = Transform3D(yb, pel)
	_label.global_position = hp + Vector3(0, 0.25, 0)
	for s in _arms:
		var a: Dictionary = _arms[s]
		var hn: Node3D = a.hand
		hn.global_transform = hn.global_transform.interpolate_with(_t_hand[s], k)
		(a.visual as Node3D).call("set_curl", _trig[s], _grip[s], _grip[s])
		var shoulder := neck + yb * Vector3(s * 0.2, -0.04, 0.0)
		# the wrist sits a little behind the palm
		var wrist := hn.global_transform * Vector3(0, 0, 0.06)
		_ik_arm(a, shoulder, wrist, yb * Vector3(s * 0.4, -1.0, 0.5))

## Two-bone IK: upper arm from the shoulder, forearm to the wrist, elbow bent towards `pole`.
func _ik_arm(a: Dictionary, sh: Vector3, wr: Vector3, pole: Vector3) -> void:
	var to := wr - sh
	var d := clampf(to.length(), 0.05, UPPER + FORE - 0.001)
	var dir := to.normalized() if to.length() > 1e-4 else Vector3.DOWN
	# distance along dir to the elbow's foot, and the elbow's offset from the line
	var x := (UPPER * UPPER - FORE * FORE + d * d) / (2.0 * d)
	var h := sqrt(maxf(UPPER * UPPER - x * x, 0.0))
	var bend := (pole - dir * pole.dot(dir))
	bend = bend.normalized() if bend.length() > 1e-4 else Vector3.DOWN
	var elbow := sh + dir * x + bend * h
	_bone(a.upper, sh, elbow)
	_bone(a.fore, elbow, sh + dir * d)

func _bone(n: Node3D, from: Vector3, to: Vector3) -> void:
	var v := to - from
	if v.length() < 1e-4:
		return
	# prisms are built along -Y (rotated +90 about X from +Z) -> point local -Y along the bone... we built
	# them with Basis(X, +90deg) so their length runs along local -Y from the origin
	var y := -v.normalized()
	var ref := Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT
	var x := ref.cross(y).normalized()
	var z := x.cross(y).normalized()
	n.global_transform = Transform3D(Basis(x, y, z), from)
