extends RigidBody3D
## Beyond-Sandbox style physics hand: a solid rigid body pulled to the controller by a
## force-limited velocity drive. Can't pass through things, heavy objects lag and sag,
## velocity transfers into whatever it hits. Grabbing creates a locked joint at the exact
## contact point (or special handling for gun grip / fore-end / bolt handle / rounds).

const HandVisual := preload("res://game/core/hand_visual.gd")
const FingerSim := preload("res://game/core/finger_sim.gd")

const MAX_FORCE := 340.0          # N  — limits how fast heavy things can be moved
const POS_GAIN := 32.0            # 1/s
const MAX_ANG_VEL := 45.0         # rad/s
const HELD_MAX_FORCE := 300.0     # N   — per hand, on the held object
const HELD_MAX_TORQUE := 45.0     # N·m — per hand, on the held object
const RESYNC_DIST := 0.6          # m — fade + snap back when stuck this far away
## Hand orientation comes from the controller's AIM pose (points where you point); position from the
## GRIP pose. HAND_PITCH is an extra tweak on top of that.
const HAND_PITCH := 0.0
const HAND_SCALE := 1.25
static func hand_pose() -> Transform3D:
	return Transform3D(Basis(Vector3.RIGHT, HAND_PITCH), Vector3.ZERO)
static func pose_point(p: Vector3) -> Vector3:
	return hand_pose() * (p * HAND_SCALE)
var PINCH := Transform3D(Basis(), pose_point(Vector3(0.0, 0.032, -0.072)))  # round between thumb + index

const L_WORLD := 1
const L_PROPS := 2
const L_RAGDOLL := 4
const L_HANDS := 8
const L_PLAYER := 16
const L_GRAB := 64
const L_TIP := 128

var controller: Node3D
var aim_controller: Node3D = null   # optional XRController3D on the "aim" pose
var holsters_node: Node = null      # this hand's player's holsters (several players -> several)
var grab_filter := Callable()       # optional: func(root) -> bool, may this hand grab it? (guests)
# virtual stock + recoil (grip hand of a two-handed / shouldered gun)
var stocked := false
var _vs_basis := Basis()
var _vs_have := false
var _vs_tick := -1
var _recoil_rot := 0.0
var _recoil_back := 0.0
const GunFeel := preload("res://game/weapons/gun_feel.gd")

## Muzzle flip + push-back that springs back over ~0.15 s.
func add_recoil(rot: float, back: float) -> void:
	_recoil_rot = minf(_recoil_rot + rot, 0.45)
	_recoil_back = minf(_recoil_back + back, 0.09)

## Controller rumble (no-op on fake controllers / guests' stand-ins).
func haptic(amp: float, dur: float, freq := 80.0) -> void:
	if controller and controller.has_method("trigger_haptic_pulse"):
		controller.trigger_haptic_pulse("haptic", freq, clampf(amp, 0.0, 1.0), dur, 0.0)

## Two hands on a gun: it aims from the grip hand toward the support hand (and pivots on the
## shoulder when the stock is shouldered). Smoothed by weight so heavy guns swing slower.
func _virtual_stock(t: Transform3D) -> Transform3D:
	var gun = held
	var fh = gun.get("fore_hand")
	if fh == null or not is_instance_valid(fh) or fh == self:
		_vs_have = false
		stocked = false
		return t
	var grip_l: Vector3 = gun.grip_local().origin
	var fore_l: Vector3 = (gun as Node3D).to_local((fh as Node3D).global_position)
	var support: Vector3 = fh.ctrl_xform().origin
	var b0 := t.basis.orthonormalized()
	var prof := GunFeel.profile(gun)
	var butt_l: Vector3 = prof.butt
	stocked = false
	var want := Basis()
	var pos := t.origin
	var pl := get_tree().get_first_node_in_group("player")
	if butt_l != Vector3.ZERO and pl and pl.has_method("head_position") and get_meta("remote_peer", 0) == 0:
		var cam: Basis = pl.camera.global_transform.basis
		var side := -1.0 if (pl.get("left_hand") == self) else 1.0
		var shoulder: Vector3 = pl.head_position() - Vector3.UP * 0.17 + cam.x * 0.15 * side - cam.z * 0.02
		var butt_w: Vector3 = (gun as Node3D).global_transform * butt_l
		stocked = butt_w.distance_to(shoulder) < 0.13
		if stocked:
			var v := (fore_l - butt_l).normalized()
			var d := (support - shoulder).normalized()
			want = Basis(Quaternion((b0 * v).normalized(), d)) * b0
			pos = shoulder + want * (grip_l - butt_l)
	if not stocked:
		var v2 := (fore_l - grip_l)
		var d2 := (support - t.origin)
		if v2.length() < 0.05 or d2.length() < 0.05:
			return t
		want = Basis(Quaternion((b0 * v2.normalized()).normalized(), d2.normalized())) * b0
	# weight smoothing (once per physics tick)
	var tick := Engine.get_physics_frames()
	if not _vs_have:
		_vs_basis = want
		_vs_have = true
	elif tick != _vs_tick:
		var mass: float = maxf((gun as RigidBody3D).mass, 0.5)
		var k := clampf(get_physics_process_delta_time() * (45.0 / mass) * (0.7 if stocked else 1.0), 0.05, 1.0)
		_vs_basis = Basis(Quaternion(_vs_basis.orthonormalized()).slerp(Quaternion(want.orthonormalized()), k))
	_vs_tick = tick
	t.basis = _vs_basis
	t.origin = pos
	return t
var side := 1.0
var visual: Node3D
var grab_area: Area3D
var other_hand: RigidBody3D

var held: RigidBody3D = null
var held_kind := ""
var held_point: Area3D = null
var joint: Joint3D = null
var hold_curl := 0.0
var gun_trigger := 0.0

var _grip_down := false
var _last_target := Transform3D()
var _held_offset := Transform3D()
var _ctrl_vel := Vector3.ZERO
var _has_last := false
var _stuck_time := 0.0
var _pending_exceptions: Array = []   # [body, time_left]
var _fade := 1.0
var _extra_exception: PhysicsBody3D = null
var _trig_down := false
# far grab ("force pull")
const FAR_RANGE := 5.0
const FAR_RADIUS := 0.13
var _far_target: RigidBody3D = null
var _far_point := Vector3.ZERO
var _far_scan := 0
var _far_marker: MeshInstance3D
var _pulling: RigidBody3D = null
var _pull_time := 0.0
var _finger_frame := 0
var _player_rid := RID()
var _vel_hist: Array[Vector3] = []   # recent controller velocities (for throwing)
var fingers = null   # FingerSim
const GRAB_SPOT_REACH := 0.03   # palm must be within 3 cm of a grab spot (grip, bolt, parts...) to use it
var _fing_shape: CollisionShape3D
var _fing_curl := 0.0
var _hint: MeshInstance3D          # grab helper: shows what a squeeze would grab
var _hint_t := 0
var _a_down := false
var _b_down := false

signal grabbed(body: RigidBody3D, kind: String)
signal released(body: RigidBody3D, kind: String)

func setup(ctrl: Node3D, p_side: float, player_body: PhysicsBody3D) -> void:
	controller = ctrl
	side = p_side
	name = "HandR" if side > 0 else "HandL"
	mass = 1.2
	gravity_scale = 0.0
	linear_damp = 0.0
	angular_damp = 0.0
	can_sleep = false
	continuous_cd = true
	custom_integrator = false
	collision_layer = L_HANDS
	collision_mask = L_WORLD | L_PROPS | L_RAGDOLL
	contact_monitor = true
	max_contacts_reported = 4
	set_meta("is_hand", true)
	add_to_group("hands")
	var pm := PhysicsMaterial.new()
	pm.friction = 1.0
	pm.rough = true
	physics_material_override = pm

	var palm := CollisionShape3D.new()
	var pb := BoxShape3D.new()
	pb.size = Vector3(0.03, 0.088, 0.09) * HAND_SCALE
	palm.shape = pb
	palm.transform = Transform3D(hand_pose().basis, pose_point(Vector3(0.03 * side, 0.0, 0.02)))
	add_child(palm)
	var fing := CollisionShape3D.new()
	var fb := BoxShape3D.new()
	fb.size = Vector3(0.024, 0.08, 0.075) * HAND_SCALE
	fing.shape = fb
	fing.transform = Transform3D(hand_pose().basis, pose_point(Vector3(0.028 * side, 0.0, -0.062)))
	add_child(fing)
	_fing_shape = fing

	visual = HandVisual.new()
	visual.setup(side)
	visual.transform = Transform3D(hand_pose().basis.scaled(Vector3.ONE * HAND_SCALE), Vector3.ZERO)
	add_child(visual)

	grab_area = Area3D.new()
	grab_area.collision_layer = 0
	grab_area.collision_mask = L_PROPS | L_RAGDOLL | L_GRAB
	grab_area.monitorable = false
	var gs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.085
	gs.shape = sph
	gs.position = pose_point(Vector3(0.0, 0.0, -0.015))
	grab_area.add_child(gs)
	add_child(grab_area)

	if side > 0 and visual.index_tip:
		var tip := Area3D.new()
		tip.name = "FingerTip"
		tip.collision_layer = L_TIP
		tip.collision_mask = 0
		var ts := CollisionShape3D.new()
		var tsph := SphereShape3D.new()
		tsph.radius = 0.012
		ts.shape = tsph
		tip.add_child(ts)
		visual.index_tip.add_child(tip)

	if player_body:
		add_collision_exception_with(player_body)
		_player_rid = player_body.get_rid()

	var ex: Array[RID] = [get_rid()]
	if _player_rid.is_valid():
		ex.append(_player_rid)
	fingers = FingerSim.new()
	fingers.setup(self, visual, HAND_SCALE, ex)

	_far_marker = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.018
	sm.height = 0.036
	sm.radial_segments = 8
	sm.rings = 4
	_far_marker.mesh = sm
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.albedo_color = Color(0.55, 0.85, 1.0)
	_far_marker.material_override = mm
	_far_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_far_marker.top_level = true
	_far_marker.visible = false
	add_child(_far_marker)
	_hint = MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.011
	hm.height = 0.022
	hm.radial_segments = 8
	hm.rings = 4
	_hint.mesh = hm
	var hmat := StandardMaterial3D.new()
	hmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hmat.albedo_color = Color(1.0, 0.95, 0.6)
	hmat.no_depth_test = true
	hmat.render_priority = 2
	_hint.material_override = hmat
	_hint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hint.top_level = true
	_hint.visible = false
	add_child(_hint)

## Grip position + aim rotation (+ HAND_PITCH).
func ctrl_xform() -> Transform3D:
	var t: Transform3D = controller.global_transform
	if aim_controller and aim_controller.has_method("get_is_active") and aim_controller.get_is_active():
		t.basis = aim_controller.global_transform.basis
	if HAND_PITCH != 0.0:
		t.basis = t.basis * Basis(Vector3.RIGHT, HAND_PITCH)
	return t

func snap_to_controller() -> void:
	global_transform = ctrl_xform()
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_has_last = false

func _target_transform() -> Transform3D:
	var t: Transform3D = ctrl_xform()
	if held_kind == "grip" and is_instance_valid(held) and held.has_method("grip_local") and held.get("fore_hand") != null:
		t = _virtual_stock(t)
	else:
		_vs_have = false
		stocked = false
	if _recoil_rot > 0.0005 or _recoil_back > 0.0005:
		t.basis = t.basis * Basis(Vector3.RIGHT, _recoil_rot)
		t.origin += t.basis.z.normalized() * _recoil_back
	if held_kind == "bolt" and is_instance_valid(held):
		t.origin = held.bolt_knob_global()
	elif held_kind == "part" and is_instance_valid(held):
		t.origin = held.grab_global()
	elif held_kind == "control" and is_instance_valid(held):
		t.origin = held.control_grab_global(String(held_point.get_meta("control")))
	return t

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if controller == null:
		return
	var dt := state.step
	var tgt := _target_transform()
	var cur := state.transform
	var err := tgt.origin - cur.origin
	var ctrl_vel := Vector3.ZERO
	if _has_last:
		ctrl_vel = (tgt.origin - _last_target.origin) / dt
	_ctrl_vel = ctrl_vel
	_vel_hist.append(ctrl_vel)
	if _vel_hist.size() > 6:
		_vel_hist.pop_front()
	_last_target = tgt
	_has_last = true

	if err.length() > RESYNC_DIST:
		_stuck_time += dt
	else:
		_stuck_time = 0.0
	if _stuck_time > 0.35:
		if held:
			call_deferred("release")
		state.transform = tgt
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_stuck_time = 0.0
		_fade = 0.0
		return

	var desired_v := ctrl_vel.limit_length(12.0) + err * POS_GAIN
	var f := (desired_v - state.linear_velocity) * mass / dt
	state.apply_central_force(f.limit_length(MAX_FORCE))

	var q_t := tgt.basis.get_rotation_quaternion()
	var q_c := cur.basis.get_rotation_quaternion()
	var dq := (q_t * q_c.inverse()).normalized()
	if dq.w < 0.0:
		dq = -dq
	var ang := 2.0 * acos(clampf(dq.w, -1.0, 1.0))
	var axis := Vector3(dq.x, dq.y, dq.z)
	var w := Vector3.ZERO
	if axis.length() > 1e-6 and ang > 1e-5:
		w = axis.normalized() * ang / dt * 0.75
	state.angular_velocity = w.limit_length(MAX_ANG_VEL)

## The held object gets its own force/torque-limited drive towards where the hand wants it,
## so heavy things lag and sag naturally while the joint keeps hand + object together.
func _drive_held(delta: float) -> void:
	if held_kind == "bolt" or not is_instance_valid(held) or held.freeze:
		return
	var tgt := _target_transform() * _held_offset
	var st := PhysicsServer3D.body_get_direct_state(held.get_rid())
	if st == null:
		return
	var com_local := held.center_of_mass if held.center_of_mass_mode == RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM else Vector3.ZERO
	var com_now := held.global_transform * com_local
	var com_tgt := tgt * com_local
	var desired_v := (com_tgt - com_now) * POS_GAIN * 0.8 + _ctrl_vel.limit_length(12.0)
	var f := (desired_v - held.linear_velocity) * held.mass / delta + Vector3(0, 9.81 * held.mass * held.gravity_scale, 0)
	held.apply_central_force(f.limit_length(HELD_MAX_FORCE))
	var q_t := tgt.basis.get_rotation_quaternion()
	var q_c := held.global_transform.basis.get_rotation_quaternion()
	var dq := (q_t * q_c.inverse()).normalized()
	if dq.w < 0.0:
		dq = -dq
	var ang := 2.0 * acos(clampf(dq.w, -1.0, 1.0))
	var axis := Vector3(dq.x, dq.y, dq.z)
	var w := Vector3.ZERO
	if axis.length() > 1e-6 and ang > 1e-5:
		w = axis.normalized() * ang / delta * 0.6
	w = w.limit_length(MAX_ANG_VEL)
	var inv_i: Basis = st.inverse_inertia_tensor
	var i_world := inv_i.inverse() if absf(inv_i.determinant()) > 1e-12 else Basis()
	var tq: Vector3 = i_world * ((w - held.angular_velocity) / delta)
	held.apply_torque(tq.limit_length(HELD_MAX_TORQUE))

func _physics_process(delta: float) -> void:
	var dec := exp(-delta * 14.0)
	_recoil_rot *= dec
	_recoil_back *= dec
	if controller == null:
		return
	var grip: float = controller.get_float("grip")
	var trig: float = controller.get_float("trigger")
	if not _grip_down and grip > 0.55:
		_grip_down = true
		try_grab()
		if held == null and is_instance_valid(_far_target):
			_start_pull(_far_target)
	elif _grip_down and grip < 0.35:
		_grip_down = false
		_pulling = null
		release()
	_update_far_grab(delta)

	if held and not is_instance_valid(held):
		_clear_held()

	# finger pose: each finger curls towards its target and stops where it touches something
	var tg: Array
	if held:
		var idx := 1.0
		if held_kind == "grip":
			idx = 0.35 + 0.35 * trig
		elif held_kind == "round":
			idx = hold_curl
		var full := hold_curl
		tg = [idx, full, full, full, full * 0.9]
	else:
		tg = [trig, grip, grip, grip, maxf(grip, trig * 0.4) * 0.9]
	fingers.step(tg, delta)
	_update_finger_shape()
	_update_hint()

	if held and held_kind in ["body", "grip", "fore"]:
		_drive_held(delta)
	elif held_kind == "round" and is_instance_valid(held):
		held.global_transform = global_transform * PINCH
	if held_kind == "body" and is_instance_valid(held) and held.has_meta("ragdoll_part"):
		var d = held.dummy if "dummy" in held else null
		if is_instance_valid(d):
			var pull := (ctrl_xform().origin - global_position).length()
			d.strain(held, pull, delta)
	# button edges
	var trig_edge := not _trig_down and trig > 0.75
	if trig > 0.75:
		_trig_down = true
	elif trig < 0.35:
		_trig_down = false
	var a_btn: bool = controller.is_button_pressed("ax_button")
	var b_btn: bool = controller.is_button_pressed("by_button")
	var a_edge := a_btn and not _a_down
	var b_edge := b_btn and not _b_down
	_a_down = a_btn
	_b_down = b_btn
	var is_part: bool = is_instance_valid(held) and held.has_meta("part")
	# parts: trigger flips a rail lock lever, B/Y changes mode (zoom / laser / bipod)
	if is_part and held_kind == "part" and trig_edge:
		held.toggle_lock()
	if is_part and held_kind != "grip" and b_edge:
		held.cycle_mode()
	if held_kind == "part" and is_instance_valid(held):
		if held.drive_mounted(ctrl_xform()):
			_pull_off_part()
	elif held_kind == "control" and is_instance_valid(held):
		held.drive_control(String(held_point.get_meta("control")), ctrl_xform(), self)
	if held_kind == "grip" and is_instance_valid(held):
		held.set_trigger(trig)
		if a_edge and held.has_method("button_a"):
			held.button_a()
		if b_edge and held.has_method("button_b"):
			held.button_b()
	elif held_kind == "bolt" and is_instance_valid(held):
		held.drive_bolt(ctrl_xform().origin)

	for i in range(_pending_exceptions.size() - 1, -1, -1):
		_pending_exceptions[i][1] -= delta
		if _pending_exceptions[i][1] <= 0.0:
			var b = _pending_exceptions[i][0]
			if is_instance_valid(b) and b != held:
				remove_collision_exception_with(b)
			_pending_exceptions.remove_at(i)

	if _fade < 1.0:
		_fade = minf(1.0, _fade + delta * 3.0)
		visual.scale = Vector3.ONE * HAND_SCALE * (0.6 + 0.4 * _fade)

func try_grab(skip_pouch := false) -> void:
	if held:
		return
	var palm := global_transform * pose_point(Vector3(0.0, 0.0, -0.015))
	var hm: Node = holsters_node if holsters_node else get_tree().get_first_node_in_group("holsters")
	if hm and hm.get("adjust_mode"):
		return   # grip is moving a holster slot right now
	# 0) belt ammo pouch: makes a fresh round / mag / shell, then we close on it
	if hm and not skip_pouch and not grab_filter.is_valid() and hm.pouch_take(self, palm):
		_grab_after_spawn()
		return
	# 0b) anything stored in a holster: grab it anywhere on its model, it comes out by its handle
	var from_holster: RigidBody3D = hm.holstered_near(palm) if hm else null
	var holster_area: Area3D = hm.grip_area_of(from_holster, self) if from_holster else null
	# 1) special grab points (gun grip / fore-end / bolt handle / parts / controls)
	var best_area: Area3D = holster_area if holster_area else (null if from_holster else _best_area(palm))
	if best_area and grab_filter.is_valid() and not grab_filter.call(best_area.get_meta("owner")):
		best_area = null
	if best_area:
		var gun: RigidBody3D = best_area.get_meta("owner")
		var kind := String(best_area.get_meta("grab_point"))
		if hm:
			hm.unholster(gun)
		if gun.has_method("before_grab"):
			gun.before_grab(self, kind)
		held = gun
		held_kind = kind
		held_point = best_area
		add_collision_exception_with(gun)
		match kind:
			"grip":
				gun.global_transform = global_transform * gun.grip_local().affine_inverse()
				gun.linear_velocity = linear_velocity
				gun.angular_velocity = Vector3.ZERO
				_make_joint(gun)
				hold_curl = 0.86
			"fore":
				_make_joint(gun)
				hold_curl = 0.72
			"bolt":
				hold_curl = 0.78
			"part", "control":
				hold_curl = 0.7
				var body: PhysicsBody3D = gun.get_gun() if gun.has_method("get_gun") else gun
				if is_instance_valid(body) and body != gun:
					add_collision_exception_with(body)
					_extra_exception = body
		gun.on_hand_grab(self, kind)
		grabbed.emit(gun, kind)
		haptic(0.25, 0.025, 160.0)
		return

	# 2) any dynamic body (props, rounds, ragdoll parts)
	var best_body: RigidBody3D = from_holster if from_holster else _best_body(palm)
	if best_body == null:
		return
	if grab_filter.is_valid() and not grab_filter.call(best_body):
		return
	if hm:
		hm.unholster(best_body)
	held = best_body
	held_kind = "body"
	add_collision_exception_with(best_body)
	if best_body.has_meta("round"):
		if other_hand and other_hand.held == best_body:
			other_hand.release()
		best_body.global_transform = global_transform * PINCH
		best_body.linear_velocity = linear_velocity
		best_body.angular_velocity = Vector3.ZERO
		hold_curl = 0.45
		held_kind = "round"
		# tiny + light: carried kinematically between the fingers instead of by a joint
		best_body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		best_body.freeze = true
		best_body.on_hand_grab(self, held_kind)
		grabbed.emit(best_body, held_kind)
		haptic(0.2, 0.02, 160.0)
		return
	elif best_body.has_meta("ragdoll_part"):
		hold_curl = 0.75
	else:
		hold_curl = 0.62
	_make_joint(best_body)
	if best_body.has_method("on_hand_grab"):
		best_body.on_hand_grab(self, held_kind)
	grabbed.emit(best_body, held_kind)

## A loose part we're holding just snapped onto a mount: keep holding it, now working the mount.
func switch_to_mounted(part: RigidBody3D) -> void:
	if joint and is_instance_valid(joint):
		joint.queue_free()
	joint = null
	held = part
	held_kind = "part"
	hold_curl = 0.7
	call_deferred("_except_gun_of", part)

func _except_gun_of(part: RigidBody3D) -> void:
	if not is_instance_valid(part):
		return
	var body: PhysicsBody3D = part.get_gun()
	if is_instance_valid(body) and body != part:
		add_collision_exception_with(body)
		_extra_exception = body

## Pulled a mounted part off: it becomes a normal held object.
func _pull_off_part() -> void:
	var a := held
	a.on_hand_release(self, "part")
	a.detach()
	held_kind = "body"
	hold_curl = 0.6
	add_collision_exception_with(a)
	a.on_hand_grab(self, "body")
	_make_joint(a)

func _make_joint(body: RigidBody3D) -> void:
	var j := Generic6DOFJoint3D.new()
	j.name = "GrabJoint"
	get_parent().add_child(j)
	j.global_transform = global_transform
	j.exclude_nodes_from_collision = true
	j.node_a = j.get_path_to(self)
	j.node_b = j.get_path_to(body)
	joint = j
	_held_offset = global_transform.affine_inverse() * body.global_transform

func _grab_after_spawn() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not held and _grip_down:
		try_grab(true)

func release() -> void:
	if held == null:
		return
	var b := held
	var kind := held_kind
	if joint and is_instance_valid(joint):
		joint.queue_free()
	joint = null
	if is_instance_valid(_extra_exception):
		_pending_exceptions.append([_extra_exception, 0.3])
	_extra_exception = null
	if is_instance_valid(b):
		_pending_exceptions.append([b, 0.3])
		if kind == "round":
			b.freeze = false
			b.linear_velocity = linear_velocity
			b.angular_velocity = angular_velocity
		if kind in ["body", "grip", "fore"] and not b.freeze:
			_apply_throw(b)
		if b.has_method("on_hand_release"):
			b.on_hand_release(self, kind)
	_clear_held()
	released.emit(b, kind)

## Called by a gun when it consumes the round we hold, etc.
func force_drop() -> void:
	if held_kind == "round" and is_instance_valid(held):
		held.freeze = false
	if joint and is_instance_valid(joint):
		joint.queue_free()
	joint = null
	_clear_held()

func _clear_held() -> void:
	held = null
	held_kind = ""
	held_point = null
	hold_curl = 0.0

func palm_speed() -> float:
	return linear_velocity.length()

# ---------------------------------------------------------------- finger physics

## For every finger with a curl target, find how far it can curl before a bone segment would go into
## something (world, props, ragdolls, the held object). Fingers wrap around whatever you hold.
# ---------------------------------------------------------------- far grab

## Point an open hand at something (up to 5 m): a blue dot marks it. Squeeze grip and it flies into
## your hand; you grab it on arrival (guns land in your hand by their grip).
func _update_far_grab(delta: float) -> void:
	if held:
		_pulling = null
		_set_far_target(null)
		return
	if _pulling:
		_pull_time -= delta
		if not is_instance_valid(_pulling) or _pulling.freeze or _pull_time <= 0.0:
			_pulling = null
			return
		var palm := global_transform * pose_point(Vector3(0.0, 0.0, -0.03))
		var to := palm - _pulling.global_position
		var dist := to.length()
		if dist < 0.45:
			try_grab()
			if held:
				_pulling = null
				return
		# last stretch: home in and slow down so it lands in the palm instead of smacking it
		if dist < 0.7:
			var want := to / maxf(dist, 0.001) * clampf(dist * 7.0, 1.2, 5.0)
			var k := 0.45 if _pulling.mass < 15.0 else 0.15
			_pulling.linear_velocity = _pulling.linear_velocity.lerp(want, k)
			_pulling.angular_velocity *= 0.8
		return
	if _grip_down:
		_set_far_target(null)
		return
	_far_scan += 1
	if _far_scan % 3 != 0:
		return
	_set_far_target(_scan_far())

func _scan_far() -> RigidBody3D:
	# anything already in reach is grabbed normally
	for b in grab_area.get_overlapping_bodies():
		if b is RigidBody3D and not b.has_meta("is_hand"):
			return null
	var space := get_world_3d().direct_space_state
	var fwd := -global_transform.basis.z.normalized()
	var from := global_transform * pose_point(Vector3(0.0, 0.0, -0.1))
	var sp := SphereShape3D.new()
	sp.radius = FAR_RADIUS
	var qp := PhysicsShapeQueryParameters3D.new()
	qp.shape = sp
	qp.transform = Transform3D(Basis(), from)
	qp.motion = fwd * FAR_RANGE
	qp.collision_mask = L_WORLD | L_PROPS | L_RAGDOLL
	qp.exclude = [get_rid()] if not _player_rid.is_valid() else [get_rid(), _player_rid]
	var res := space.cast_motion(qp)
	if res.size() < 2 or res[1] >= 1.0:
		return null
	qp.transform = Transform3D(Basis(), from + fwd * FAR_RANGE * res[1])
	qp.motion = Vector3.ZERO
	var best: RigidBody3D = null
	var best_d := INF
	for hit in space.intersect_shape(qp, 6):
		var c = hit.collider
		if not (c is RigidBody3D) or c.has_meta("is_hand") or c.freeze or c.has_meta("no_grab"):
			continue
		if other_hand and other_hand.held == c:
			continue
		if (c as RigidBody3D).mass > 60.0:
			continue
		var d: float = (c as Node3D).global_position.distance_to(qp.transform.origin)
		if d < best_d:
			best_d = d
			best = c
	if best:
		_far_point = qp.transform.origin
	return best

func _set_far_target(b: RigidBody3D) -> void:
	_far_target = b
	if b:
		_far_marker.visible = true
		_far_marker.global_position = b.global_position
	else:
		_far_marker.visible = false

func _start_pull(b: RigidBody3D) -> void:
	_pulling = b
	_pull_time = 2.0
	_set_far_target(null)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("whoosh", b.global_position, -4.0)
	# ballistic launch: arrive at the palm in T seconds on a gentle arc
	var palm := global_transform * pose_point(Vector3(0.0, 0.0, -0.03))
	var to := palm - b.global_position
	var t := clampf(to.length() / 6.5, 0.35, 0.75)
	var g := Vector3(0, -9.81 * b.gravity_scale, 0)
	var v := (to - 0.5 * g * t * t) / t
	if b.mass > 15.0:
		v *= 0.6   # heavy things (dummy limbs) come slower and drag the rest along
	b.linear_velocity = v
	b.angular_velocity *= 0.3
	_pull_time = t + 0.8

## Throwing: use the peak of the last few controller velocities (the release frame is often already
## slowing down) and keep the object's spin. Light things get a small boost.
func _apply_throw(b: RigidBody3D) -> void:
	if other_hand and other_hand.held == b:
		return   # still held with the other hand
	var best := Vector3.ZERO
	var avg := Vector3.ZERO
	for v in _vel_hist:
		avg += v
		if v.length() > best.length():
			best = v
	if not _vel_hist.is_empty():
		avg /= _vel_hist.size()
	var throw_v := avg.lerp(best, 0.5)
	if throw_v.length() < 1.2:
		return   # just letting go
	var boost := 1.25 if b.mass < 3.0 else (1.1 if b.mass < 12.0 else 1.0)
	b.linear_velocity = throw_v * boost
	b.angular_velocity = angular_velocity * 0.6

# ---------------------------------------------------------------- grab choice + helper

## Grab spots around the physical palm and the real (controller) palm, straight from the physics
## server (an Area's overlap list misses spots on frozen things that move, like a sheathed knife).
var _spot_q: PhysicsShapeQueryParameters3D
func _grab_spots_near(palm: Vector3, real_palm: Vector3) -> Array:
	if _spot_q == null:
		_spot_q = PhysicsShapeQueryParameters3D.new()
		var sp := SphereShape3D.new()
		sp.radius = 0.085
		_spot_q.shape = sp
		_spot_q.collide_with_areas = true
		_spot_q.collide_with_bodies = false
		_spot_q.collision_mask = 64
	var space := get_world_3d().direct_space_state
	var out := {}
	for p in [palm, real_palm]:
		_spot_q.transform = Transform3D(Basis(), p)
		for h in space.intersect_shape(_spot_q, 16):
			out[h.collider] = true
	return out.keys()

## Distance from p to the surface of a grab point's shape (0 inside).
func _area_dist(a: Area3D, p: Vector3) -> float:
	if a.get_child_count() == 0 or not (a.get_child(0) is CollisionShape3D):
		return a.global_position.distance_to(p)
	var cs := a.get_child(0) as CollisionShape3D
	var xf := a.global_transform * cs.transform
	if cs.shape is SphereShape3D:
		return maxf(0.0, xf.origin.distance_to(p) - (cs.shape as SphereShape3D).radius)
	if cs.shape is BoxShape3D:
		var local := xf.affine_inverse() * p
		var h := (cs.shape as BoxShape3D).size * 0.5
		var c := Vector3(clampf(local.x, -h.x, h.x), clampf(local.y, -h.y, h.y), clampf(local.z, -h.z, h.z))
		return (local - c).length()
	return xf.origin.distance_to(p)

## Best special grab point for a palm position: closest shape surface wins, centre distance breaks
## ties (so a small bolt knob only wins when the hand is really on it), priority is a small bonus.
func _best_area(palm: Vector3) -> Area3D:
	var real_palm := ctrl_xform() * pose_point(Vector3(0.0, 0.0, -0.015))
	var best: Area3D = null
	var best_d := INF
	for a in _grab_spots_near(palm, real_palm):
		if not a.has_meta("grab_point"):
			continue
		var gun = a.get_meta("owner")
		if not is_instance_valid(gun) or not gun.can_grab_point(String(a.get_meta("grab_point")), self):
			continue
		if gun.has_method("can_grab_area") and not gun.can_grab_area(a, self):
			continue
		# measure from the physical palm AND where the real hand is (the physics hand can be pushed
		# off by the gun's collision)
		var surf := minf(_area_dist(a, palm), _area_dist(a, real_palm))
		if surf > GRAB_SPOT_REACH:
			continue   # not on the grab spot -> grab whatever the hand is touching instead
		var d: float = surf + 0.3 * a.global_position.distance_to(palm) - float(a.get_meta("priority", 0.0))
		if d < best_d:
			best_d = d
			best = a
	return best

func _best_body(palm: Vector3) -> RigidBody3D:
	var best: RigidBody3D = null
	var best_d := INF
	for b in grab_area.get_overlapping_bodies():
		if not (b is RigidBody3D) or b.has_meta("is_hand") or b.freeze:
			continue
		if b.has_meta("no_grab"):
			continue
		if other_hand and other_hand.held == b and b.has_meta("round"):
			continue
		var d := (b as Node3D).global_position.distance_to(palm)
		if b.has_meta("round"):
			d -= 0.05
		if d < best_d:
			best_d = d
			best = b
	return best

## Grab helper: a small glowing dot on whatever a squeeze would grab right now.
func _update_hint() -> void:
	if held or _pulling:
		_hint.visible = false
		return
	_hint_t += 1
	if _hint_t % 2 != 0:
		return
	var palm := global_transform * pose_point(Vector3(0.0, 0.0, -0.015))
	var a := _best_area(palm)
	if a:
		_hint.global_position = a.global_position
		_hint.visible = true
		return
	var b := _best_body(palm)
	if b:
		_hint.global_position = b.global_position
		_hint.visible = true
	else:
		_hint.visible = false

## The finger collision box pulls back towards the palm as the fingers curl into a fist.
func _update_finger_shape() -> void:
	if _fing_shape == null:
		return
	var c: float = (fingers.curl_amount(1) + fingers.curl_amount(2) + fingers.curl_amount(3)) / 3.0
	c = clampf(c, 0.0, 1.0)
	if absf(c - _fing_curl) < 0.08:
		return
	_fing_curl = c
	var length: float = 0.075 * (1.0 - 0.6 * c)
	var cz: float = -0.062 + 0.075 * 0.6 * c * 0.5
	(_fing_shape.shape as BoxShape3D).size = Vector3(0.024, 0.08, length) * HAND_SCALE
	_fing_shape.transform = Transform3D(hand_pose().basis, pose_point(Vector3(0.028 * side - 0.01 * c * side, 0.0, cz)))
