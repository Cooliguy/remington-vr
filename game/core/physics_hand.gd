extends RigidBody3D
## Beyond-Sandbox style physics hand: a solid rigid body pulled to the controller by a
## force-limited velocity drive. Can't pass through things, heavy objects lag and sag,
## velocity transfers into whatever it hits. Grabbing creates a locked joint at the exact
## contact point (or special handling for gun grip / fore-end / bolt handle / rounds).

const HandVisual := preload("res://game/core/hand_visual.gd")

const MAX_FORCE := 340.0          # N  — limits how fast heavy things can be moved
const POS_GAIN := 32.0            # 1/s
const MAX_ANG_VEL := 45.0         # rad/s
const HELD_MAX_FORCE := 300.0     # N   — per hand, on the held object
const HELD_MAX_TORQUE := 45.0     # N·m — per hand, on the held object
const RESYNC_DIST := 0.6          # m — fade + snap back when stuck this far away
## Hand pose relative to the controller grip: tilted forward (fingers down) and scaled up.
const HAND_PITCH := -0.42   # rad, ~24 deg nose-down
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

func snap_to_controller() -> void:
	global_transform = controller.global_transform
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_has_last = false

func _target_transform() -> Transform3D:
	var t: Transform3D = controller.global_transform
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
	if controller == null:
		return
	var grip: float = controller.get_float("grip")
	var trig: float = controller.get_float("trigger")
	if not _grip_down and grip > 0.55:
		_grip_down = true
		try_grab()
	elif _grip_down and grip < 0.35:
		_grip_down = false
		release()

	if held and not is_instance_valid(held):
		_clear_held()

	# finger pose: stop at the held object's surface
	if held:
		var idx := hold_curl
		if held_kind == "grip":
			idx = 0.35 + 0.35 * trig
		visual.set_curl(idx, hold_curl, hold_curl * 0.9)
	else:
		visual.set_curl(trig, grip, maxf(grip, trig * 0.4) * 0.9)

	if held and held_kind in ["body", "grip", "fore"]:
		_drive_held(delta)
	elif held_kind == "round" and is_instance_valid(held):
		held.global_transform = global_transform * PINCH
	if held_kind == "body" and is_instance_valid(held) and held.has_meta("ragdoll_part"):
		var d = held.dummy if "dummy" in held else null
		if is_instance_valid(d):
			var pull := (controller.global_transform.origin - global_position).length()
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
		if held.drive_mounted(controller.global_transform):
			_pull_off_part()
	elif held_kind == "control" and is_instance_valid(held):
		held.drive_control(String(held_point.get_meta("control")), controller.global_transform, self)
	if held_kind == "grip" and is_instance_valid(held):
		held.set_trigger(trig)
		if a_edge and held.has_method("button_a"):
			held.button_a()
		if b_edge and held.has_method("button_b"):
			held.button_b()
	elif held_kind == "bolt" and is_instance_valid(held):
		held.drive_bolt(controller.global_transform.origin)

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

func try_grab() -> void:
	if held:
		return
	var palm := global_transform * pose_point(Vector3(0.0, 0.0, -0.015))
	# 1) special grab points (gun grip / fore-end / bolt handle)
	var best_area: Area3D = null
	var best_d := INF
	for a in grab_area.get_overlapping_areas():
		if not a.has_meta("grab_point"):
			continue
		var gun = a.get_meta("owner")
		if not is_instance_valid(gun) or not gun.can_grab_point(String(a.get_meta("grab_point")), self):
			continue
		var d := a.global_position.distance_to(palm) - float(a.get_meta("priority", 0.0))
		if d < best_d:
			best_d = d
			best_area = a
	if best_area:
		var gun: RigidBody3D = best_area.get_meta("owner")
		var kind := String(best_area.get_meta("grab_point"))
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
		return

	# 2) any dynamic body (props, rounds, ragdoll parts)
	var best_body: RigidBody3D = null
	best_d = INF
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
			best_body = b
	if best_body == null:
		return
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
