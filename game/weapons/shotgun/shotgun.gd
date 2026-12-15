extends RigidBody3D
## Side-by-side 12 gauge break-action.
## A (holding the wrist) pushes the top lever: the barrels unlatch and swing down on their hinge.
## The barrels are a real pendulum riding on the gun: gravity, the gun's acceleration and its
## rotation all act on them, so flicking the gun up snaps them shut ("movie close"). The other
## hand can also grab the fore-end and swing them open/closed. Opening past ~20 deg kicks the
## fired hulls out; hold a 12 ga shell near an open chamber to drop it in. Trigger fires the
## right barrel, then the left.

const MODEL := preload("res://game/weapons/shotgun/shotgun.glb")
const RoundScript := preload("res://game/weapons/round.gd")
const FLASH_TEX := preload("res://game/textures/muzzle_flash.png")
const Jam := preload("res://game/weapons/jam.gd")

const HINGE := Vector3(0.0, -0.022, -0.058)
const BORE_X := 0.0108
const BARREL_LEN := 0.66
const GRIP_POS := Vector3(0.0, -0.022, 0.13)
const OPEN_MAX := deg_to_rad(38.0)
const EJECT_ANG := deg_to_rad(20.0)
const LOAD_ANG := deg_to_rad(24.0)
const LATCH_SPEED := 1.2          # rad/s closing speed that is enough to snap the latch shut
const BARREL_MASS := 1.4
const BARREL_COM := Vector3(0.0, -0.006, -0.24)   # barrels' centre of mass, gun space (closed)
const HINGE_DAMP := 1.2
const PELLETS := 9
const SPREAD := 0.045
enum { EMPTY, LIVE, SPENT }

var chambers := [EMPTY, EMPTY]    # 0 = right barrel (+X), 1 = left
var stuck := [false, false]       # jam: this hull stays in on the next opening
var latched := true
var ang := 0.0                    # hinge opening (0 = closed)
var av := 0.0                     # hinge angular velocity (+ = opening)
var grip_hand: Node = null
var fore_hand: Node = null
var bar_hand: Node = null         # hand swinging the barrels by the fore-end

var _model: Node3D
var _barrels: Node3D
var _barrels_rest := Transform3D()
var _lever: Node3D
var _lever_rest := Transform3D()
var _lever_t := 0.0
var _shell_vis: Array[MeshInstance3D] = []
var _live_mesh: Mesh
var _spent_mesh: Mesh
var _barrel_shapes: Array[CollisionShape3D] = []
var _fore_area: Area3D
var _bar_area: Area3D
var _prev_hinge_v := Vector3.ZERO
var _prev_av_world := Vector3.ZERO
var _have_prev := false
var _ejected := false
var _trigger_armed := true
var _load_cd := 0.0
var _flash: MeshInstance3D
var _flash_t := 0.0
var _hand_prev_ang := 0.0

func _ready() -> void:
	add_to_group("guns")
	set_meta("gun", "shotgun")
	mass = 3.2
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.02, 0.02)
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	continuous_cd = true
	angular_damp = 0.3
	var pm := PhysicsMaterial.new()
	pm.friction = 0.8
	physics_material_override = pm

	_model = MODEL.instantiate()
	add_child(_model)
	_barrels = _model.find_child("Barrels", true, false)
	_lever = _model.find_child("TopLever", true, false)
	_barrels_rest = _barrels.transform
	_lever_rest = _lever.transform
	for n in ["Shell12", "Shell12Spent"]:
		var s := _model.find_child(n, true, false)
		var mi := _mesh_of(s)
		if n == "Shell12":
			_live_mesh = mi.mesh if mi else null
		else:
			_spent_mesh = mi.mesh if mi else null
		if s:
			s.visible = false
	# shells sitting in the chambers (children of the barrels so they swing with them)
	for i in 2:
		var v := MeshInstance3D.new()
		v.position = Vector3((1 if i == 0 else -1) * BORE_X, 0.0, -0.035 + 0.001) - HINGE
		v.visible = false
		_barrels.add_child(v)
		_shell_vis.append(v)

	# collision: stock wedge + action as boxes; barrels/forend boxes follow the hinge
	_box_shape(Vector3(0.044, 0.06, 0.1), Vector3(0, -0.016, 0.045))           # action
	_box_shape(Vector3(0.034, 0.042, 0.1), Vector3(0, -0.02, 0.14))            # wrist
	_box_shape(Vector3(0.04, 0.085, 0.12), Vector3(0, -0.06, 0.26))            # stock middle
	_box_shape(Vector3(0.042, 0.12, 0.13), Vector3(0, -0.105, 0.385))          # butt
	_barrel_shapes.append(_box_shape(Vector3(0.044, 0.024, BARREL_LEN), Vector3(0, 0.0, -BARREL_LEN * 0.5)))
	_barrel_shapes.append(_box_shape(Vector3(0.036, 0.022, 0.22), Vector3(0, -0.024, -0.18)))
	for cs in _barrel_shapes:
		cs.set_meta("rest", cs.transform)

	_add_grab("grip", _sphere(0.05), Transform3D(Basis(), GRIP_POS), 0.0)
	_fore_area = _add_grab("fore", _box(Vector3(0.07, 0.07, 0.34)), Transform3D(Basis(), Vector3(0, -0.015, -0.2)), 0.0)
	_bar_area = _add_grab("control", _box(Vector3(0.07, 0.07, 0.3)), Transform3D(Basis(), Vector3(0, -0.02, -0.19)), 0.0)
	_bar_area.set_meta("control", "barrels")
	_build_flash()
	_apply_visuals()

func _mesh_of(n: Node) -> MeshInstance3D:
	if n == null:
		return null
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		if c is MeshInstance3D:
			return c
	return null

func _box_shape(size: Vector3, pos: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	cs.shape = _box(size)
	cs.position = pos
	add_child(cs)
	return cs

func _sphere(r: float) -> SphereShape3D:
	var s := SphereShape3D.new()
	s.radius = r
	return s

func _box(size: Vector3) -> BoxShape3D:
	var b := BoxShape3D.new()
	b.size = size
	return b

func _add_grab(kind: String, shape: Shape3D, xf: Transform3D, priority: float) -> Area3D:
	var a := Area3D.new()
	a.name = "Grab_" + kind
	a.collision_layer = 64
	a.collision_mask = 0
	a.monitoring = false
	a.set_meta("grab_point", kind)
	a.set_meta("owner", self)
	a.set_meta("priority", priority)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	a.add_child(cs)
	a.transform = xf
	add_child(a)
	return a

func _build_flash() -> void:
	_flash = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.22, 0.22)
	_flash.mesh = q
	var m := StandardMaterial3D.new()
	m.albedo_texture = FLASH_TEX
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flash.material_override = m
	_flash.visible = false
	add_child(_flash)

func _sfx(id: String, at: Vector3, db := 0.0) -> void:
	var s := get_tree().get_first_node_in_group("sfx") if is_inside_tree() else null
	if s:
		s.play(id, at, db)

# ------------------------------------------------------------------ geometry helpers

func _hinge_basis() -> Basis:
	return Basis(Vector3.RIGHT, -ang)

## barrel-space point (gun space, closed) -> gun space with the current opening
func _swing(p: Vector3) -> Vector3:
	return HINGE + _hinge_basis() * (p - HINGE)

func chamber_global(i: int) -> Vector3:
	return global_transform * _swing(Vector3((1 if i == 0 else -1) * BORE_X, 0.0, 0.0))

func muzzle_local(i: int) -> Vector3:
	return _swing(Vector3((1 if i == 0 else -1) * BORE_X, 0.0, -BARREL_LEN))

func muzzle_global() -> Transform3D:
	return global_transform * Transform3D(Basis(), muzzle_local(0) * Vector3(0, 1, 1))

func grip_local() -> Transform3D:
	return Transform3D(Basis(), GRIP_POS)

func get_gun() -> PhysicsBody3D:
	return self

## Where the hand sits while it swings the barrels (on the fore-end, moving with them).
func control_grab_global(_c: String) -> Vector3:
	return _bar_area.global_position

func is_open() -> bool:
	return not latched

# ------------------------------------------------------------------ grabbing API

func can_grab_point(kind: String, hand: Node) -> bool:
	match kind:
		"grip":
			return grip_hand == null
		"fore":
			return latched and fore_hand == null and grip_hand != hand
		"control":
			return not latched and bar_hand == null and grip_hand != hand
	return false

func on_hand_grab(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			grip_hand = hand
			_trigger_armed = false
		"fore":
			fore_hand = hand
		"control":
			bar_hand = hand
			_hand_prev_ang = ang

func on_hand_release(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			if grip_hand == hand:
				grip_hand = null
		"fore":
			if fore_hand == hand:
				fore_hand = null
		"control":
			if bar_hand == hand:
				bar_hand = null

## A while holding the wrist: thumb the top lever over -> barrels unlatch.
func button_a() -> void:
	unlatch()

func unlatch() -> void:
	_lever_t = 1.0
	if not latched:
		return
	latched = false
	av = 0.6
	_ejected = false
	_sfx("sg_open", global_transform * HINGE, -2.0)

## The other hand on the fore-end swings the barrels (only while unlatched).
func drive_control(c: String, ctrl: Transform3D, _hand: Node) -> void:
	if c != "barrels" or latched:
		return
	var p := to_local(ctrl.origin) - HINGE
	# angle of the hand around the hinge axis, relative to the closed fore-end direction
	var rest := Vector3(0, -0.004, -0.13)
	var a0 := atan2(rest.y, -rest.z)
	var a := atan2(p.y, -p.z)
	var target := clampf(a0 - a, 0.0, OPEN_MAX)
	var dt := get_physics_process_delta_time()
	var na := lerpf(ang, target, 0.6)
	av = (na - ang) / maxf(dt, 1e-4)
	ang = na
	if ang <= 0.001:
		_close_hit(maxf(-av, LATCH_SPEED))

# ------------------------------------------------------------------ hinge physics

func _hinge_physics(delta: float) -> void:
	if has_meta("net_puppet"):
		return   # a guest's copy: the host simulates the hinge
	var gx := global_transform
	var hinge_w := gx * HINGE
	var axis_w := gx.basis.x.normalized()
	# acceleration of the hinge point and angular acceleration of the gun (finite differences)
	var hv := linear_velocity + angular_velocity.cross(hinge_w - (gx * center_of_mass))
	var acc := Vector3.ZERO
	var alpha := Vector3.ZERO
	if _have_prev:
		acc = (hv - _prev_hinge_v) / delta
		alpha = (angular_velocity - _prev_av_world) / delta
	_prev_hinge_v = hv
	_prev_av_world = angular_velocity
	_have_prev = true
	# frozen / carried by a tool: ignore the jumps
	if acc.length() > 400.0:
		acc = acc.normalized() * 400.0
	if bar_hand != null:
		return
	if latched:
		return
	var r_w := gx.basis * (_hinge_basis() * (BARREL_COM - HINGE))
	var g_eff := Vector3(0, -9.8, 0) - acc
	var inertia := BARREL_MASS * maxf(r_w.length_squared(), 0.01) * 1.25
	# torque about the hinge axis -> rotation about +X; opening is rotation about -X
	var tau := r_w.cross(BARREL_MASS * g_eff).dot(axis_w)
	var phi_acc := tau / inertia - alpha.dot(axis_w)
	var ang_acc := -phi_acc
	av += ang_acc * delta
	av *= 1.0 / (1.0 + HINGE_DAMP * delta)
	ang += av * delta
	if ang >= OPEN_MAX:
		ang = OPEN_MAX
		if av > 0.0:
			if av > 2.0:
				_sfx("metal", global_transform * HINGE, -14.0)
			av = -av * 0.15
	elif ang <= 0.0:
		ang = 0.0
		if av < 0.0:
			_close_hit(-av)

func _close_hit(speed: float) -> void:
	if speed >= LATCH_SPEED:
		latched = true
		ang = 0.0
		av = 0.0
		_lever_t = 0.0
		_sfx("sg_close", global_transform * HINGE, 0.0)
		if bar_hand and is_instance_valid(bar_hand) and bar_hand.has_method("release"):
			bar_hand.call_deferred("release")
	else:
		av = speed * 0.3   # bounced off the face without latching

func _check_eject() -> void:
	if ang < EJECT_ANG:
		if ang < EJECT_ANG * 0.5:
			_ejected = false
		return
	if _ejected:
		return
	_ejected = true
	for i in 2:
		if chambers[i] == SPENT and stuck[i]:
			stuck[i] = false      # swollen hull: stays put this time, the next opening pops it
			Jam.feel(self, grip_hand)
		elif chambers[i] == SPENT:
			chambers[i] = EMPTY
			_eject_shell(i, true)
		elif chambers[i] == LIVE and av > 3.5:
			# a hard snap-open throws the unfired shells out too
			chambers[i] = EMPTY
			_eject_shell(i, false)

func _eject_shell(i: int, spent_case: bool) -> void:
	var r: RigidBody3D = RoundScript.new()
	r.caliber = "12ga"
	r.spent = spent_case
	get_parent().add_child(r)
	var b := global_transform.basis * _hinge_basis()
	var p := chamber_global(i) + b * Vector3(0, 0, 0.02)
	r.global_transform = Transform3D(b, p)
	r.linear_velocity = linear_velocity + b * Vector3((1 if i == 0 else -1) * randf_range(0.2, 0.5), randf_range(0.6, 1.0), randf_range(2.2, 3.0))
	r.angular_velocity = global_transform.basis.x * randf_range(-25, -15)
	r.add_collision_exception_with(self)
	_sfx("case", p, -10.0)

func _check_load() -> void:
	if latched or ang < LOAD_ANG or _load_cd > 0.0:
		return
	for b in get_tree().get_nodes_in_group("rounds"):
		if b.spent or b.caliber != "12ga" or b.held_by == null:
			continue
		var best := -1
		var bd := 0.075
		for i in 2:
			if chambers[i] != EMPTY:
				continue
			var d: float = b.global_position.distance_to(chamber_global(i) + (global_transform.basis * _hinge_basis()) * Vector3(0, 0, 0.03))
			if d < bd:
				bd = d
				best = i
		if best >= 0:
			chambers[best] = LIVE
			_load_cd = 0.15
			if b.held_by.has_method("force_drop"):
				b.held_by.force_drop()
			b.queue_free()
			_sfx("sg_load", chamber_global(best), -4.0)
			return

## Flat-screen (PC) one-key reload: break open, kick out hulls, load both, snap shut.
func flat_reload() -> void:
	for i in 2:
		if chambers[i] == SPENT:
			_eject_shell(i, true)
		chambers[i] = LIVE
	_sfx("sg_open", global_transform * HINGE, -2.0)
	_sfx("sg_load", global_transform * HINGE, -4.0)
	_sfx("sg_close", global_transform * HINGE, 0.0)
	latched = true
	ang = 0.0
	av = 0.0
	_lever_t = 0.0
	_apply_visuals()

## Test / tool helper: drop a live shell straight into chamber i.
func load_chamber(i: int) -> void:
	chambers[i] = LIVE

# ------------------------------------------------------------------ trigger + firing

func set_trigger(v: float) -> void:
	if v < 0.35:
		_trigger_armed = true
	elif v > 0.75 and _trigger_armed:
		_trigger_armed = false
		pull_trigger()

func pull_trigger() -> void:
	if not latched:
		return
	var i := 0 if chambers[0] == LIVE else (1 if chambers[1] == LIVE else -1)
	if i < 0:
		_sfx("sg_dry", global_transform * GRIP_POS, -4.0)
		return
	chambers[i] = SPENT
	stuck[i] = Jam.roll(self)
	_fire(i)

func _fire(i: int) -> void:
	var muzzle := global_transform * muzzle_local(i)
	var fwd := -global_transform.basis.z.normalized()
	var up := global_transform.basis.y.normalized()
	var right := global_transform.basis.x.normalized()
	var excl: Array[RID] = [get_rid()]
	for h in [grip_hand, fore_hand, bar_hand]:
		if h and is_instance_valid(h):
			excl.append(h.get_rid())
	var bal := get_tree().get_first_node_in_group("ballistics")
	if bal:
		for k in PELLETS:
			var a := randf() * TAU
			var r := sqrt(randf()) * SPREAD
			var d := (fwd + right * cos(a) * r + up * sin(a) * r).normalized()
			bal.fire(muzzle, d, 420.0, 0.32, excl)
	_sfx("sg_shot", muzzle, 4.0)
	var b := global_transform.basis
	apply_impulse(b.z * 11.0, b * Vector3(0, 0.06, -0.1))
	show_flash(false, i)

## Muzzle flash (also replayed on guests' copies).
func show_flash(_sup := false, i := 0) -> void:
	_flash_t = 0.06
	_flash.position = muzzle_local(i) + Vector3(0, 0, -0.07)
	_flash.rotation.z = randf() * TAU
	_flash.visible = true
	preload("res://game/weapons/gun_feel.gd").shot(self)
	var _sy := get_tree().get_first_node_in_group("sync")
	if _sy:
		_sy.fx_flash(self, [false, i])

# ------------------------------------------------------------------ frame

func _physics_process(delta: float) -> void:
	_load_cd = maxf(0.0, _load_cd - delta)
	_hinge_physics(delta)
	if bar_hand != null and is_instance_valid(bar_hand):
		pass
	elif bar_hand != null:
		bar_hand = null
	_check_eject()
	_check_load()
	_apply_visuals()

var _ammo_label: Label3D

func _process(delta: float) -> void:
	if _ammo_label == null:
		_ammo_label = preload("res://game/weapons/gun_feel.gd").add_counter(self)
	preload("res://game/weapons/gun_feel.gd").update_counter(self, _ammo_label)
	if _flash_t > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0:
			_flash.visible = false
	# top lever springs back once the barrels are shut
	if latched and _lever_t > 0.0:
		_lever_t = maxf(0.0, _lever_t - delta * 5.0)
		_lever.transform = Transform3D(Basis(Vector3.UP, -0.55 * _lever_t), Vector3.ZERO) * _lever_rest
		_lever.transform.origin = _lever_rest.origin

var _last_vis_ang := -1.0

func _apply_visuals() -> void:
	for i in 2:
		var v := _shell_vis[i]
		v.visible = chambers[i] != EMPTY
		if v.visible:
			v.mesh = _live_mesh if chambers[i] == LIVE else _spent_mesh
	if not latched:
		_lever.transform = Transform3D(Basis(Vector3.UP, -0.55), Vector3.ZERO) * _lever_rest
		_lever.transform.origin = _lever_rest.origin
	if absf(ang - _last_vis_ang) < 0.0005:
		return
	_last_vis_ang = ang
	var hb := _hinge_basis()
	_barrels.transform = Transform3D(hb, HINGE) * Transform3D(Basis(), -HINGE) * _barrels_rest
	for cs in _barrel_shapes:
		var rest: Transform3D = cs.get_meta("rest")
		cs.transform = Transform3D(hb, HINGE) * Transform3D(Basis(), -HINGE) * rest
	_bar_area.transform = Transform3D(hb, HINGE) * Transform3D(Basis(), Vector3(0, -0.02, -0.19) - HINGE)

## On-gun readout: loaded barrels (R L).
func ammo_text() -> String:
	var t := ""
	for i in 2:
		t += ("●" if chambers[i] == LIVE else ("○" if chambers[i] == SPENT else "·"))
	return t if latched else "OPEN " + t
