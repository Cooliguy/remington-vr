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
const FAR_RADIUS := 0.09
var _far_target: RigidBody3D = null
var _far_point := Vector3.ZERO
var _far_scan := 0
var _far_marker: MeshInstance3D
var _pulling: RigidBody3D = null
var _pull_time := 0.0
var _finger_frame := 0
var _player_rid := RID()
var _near_q: PhysicsShapeQueryParameters3D = null
const FINGER_STEPS := 5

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
		_player_rid = player_body.get_rid()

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
	if held_kind == "bolt" and is_instance_valid(held):
		t.origin = held.bolt_knob_global()
	elif held_kind == "attachment" and is_instance_valid(held):
		t.origin = held.grab_global()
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
		var full := minf(1.0, hold_curl + 0.2) if held_kind != "round" else hold_curl
		tg = [idx, full, full, full, full * 0.9]
	else:
		tg = [trig, grip, grip, grip, maxf(grip, trig * 0.4) * 0.9]
	_update_finger_limits(tg)
	visual.set_curl(tg[0], tg[1], tg[4])

	if held and held_kind in ["body", "grip", "fore"]:
		_drive_held(delta)
	elif held_kind == "round" and is_instance_valid(held):
		held.global_transform = global_transform * PINCH
	if held_kind == "body" and is_instance_valid(held) and held.has_meta("ragdoll_part"):
		var d = held.dummy if "dummy" in held else null
		if is_instance_valid(d):
			var pull := (ctrl_xform().origin - global_position).length()
			d.strain(held, pull, delta)
	# trigger while holding an attachment = change its mode (zoom / laser / bipod)
	var trig_edge := not _trig_down and trig > 0.75
	if trig > 0.75:
		_trig_down = true
	elif trig < 0.35:
		_trig_down = false
	if trig_edge and is_instance_valid(held) and held.has_meta("attachment") and held_kind != "grip":
		held.cycle_mode()
	if held_kind == "attachment" and is_instance_valid(held):
		if held.drive_adjust(ctrl_xform().origin):
			_pull_off_attachment()
	if held_kind == "grip" and is_instance_valid(held):
		held.set_trigger(trig)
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
			"attachment":
				hold_curl = 0.7
				if is_instance_valid(gun.gun):
					add_collision_exception_with(gun.gun)
					_extra_exception = gun.gun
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

## Pulled an attached attachment off its rail: it becomes a normal held object.
func _pull_off_attachment() -> void:
	var a := held
	a.on_hand_release(self, "attachment")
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

# ---------------------------------------------------------------- finger physics

## For every finger with a curl target, find how far it can curl before a bone segment would go into
## something (world, props, ragdolls, the held object). Fingers wrap around whatever you hold.
func _update_finger_limits(targets: Array) -> void:
	var space := get_world_3d().direct_space_state
	var ex: Array[RID] = [get_rid()]
	if _player_rid.is_valid():
		ex.append(_player_rid)
	# cheap early-out: nothing solid near the hand -> fingers move freely
	var any := false
	for t in targets:
		if t > 0.04:
			any = true
	if any:
		if _near_q == null:
			_near_q = PhysicsShapeQueryParameters3D.new()
			var sp := SphereShape3D.new()
			sp.radius = 0.16
			_near_q.shape = sp
			_near_q.collision_mask = L_WORLD | L_PROPS | L_RAGDOLL
		_near_q.exclude = ex
		_near_q.transform = Transform3D(Basis(), global_position)
		any = not space.intersect_shape(_near_q, 1).is_empty()
	if not any:
		for i in 5:
			visual.finger_limit[i] = 1.0
		return
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = L_WORLD | L_PROPS | L_RAGDOLL
	q.exclude = ex
	for i in 5:
		var t: float = targets[i]
		var lim := 1.0
		if t > 0.04:
			# sweep the finger closed in steps; stop at the first pose that touches something
			var prev := 0.0
			for k in range(1, FINGER_STEPS + 1):
				var c := t * float(k) / FINGER_STEPS
				visual.set_finger(i, c)
				if _finger_blocked(space, q, i):
					var lo := prev
					var hi := c
					for it in 2:
						var mid := (lo + hi) * 0.5
						visual.set_finger(i, mid)
						if _finger_blocked(space, q, i):
							hi = mid
						else:
							lo = mid
					lim = lo
					break
				prev = c
		var old: float = visual.finger_limit[i]
		visual.finger_limit[i] = lim if lim <= old else lerpf(old, lim, 0.5)
		if visual.finger_limit[i] > 0.99:
			visual.finger_limit[i] = 1.0

func _finger_blocked(space: PhysicsDirectSpaceState3D, q: PhysicsRayQueryParameters3D, i: int) -> bool:
	var chain: PackedVector3Array = visual.finger_chain(i)
	var pad := 0.007 * HAND_SCALE
	for k in chain.size() - 1:
		var off: Vector3 = visual.finger_pad_dir(i, k) * pad
		q.from = chain[k] + off
		q.to = chain[k + 1] + off
		if not space.intersect_ray(q).is_empty():
			return true
	return false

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
		var palm := global_transform * pose_point(Vector3(0.0, 0.0, -0.015))
		var to := palm - _pulling.global_position
		var dist := to.length()
		if dist < 0.4:
			try_grab()
			if held:
				_pulling = null
				return
		var speed := clampf(dist * 5.0, 2.0, 9.0)
		var desired := to / maxf(dist, 0.001) * speed + Vector3(0, 0.5, 0) * minf(dist, 1.0)
		var k := 0.35 if _pulling.mass < 15.0 else 0.12
		_pulling.linear_velocity = _pulling.linear_velocity.lerp(desired, k)
		_pulling.angular_velocity *= 0.85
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
	_pull_time = 1.6
	_set_far_target(null)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("whoosh", b.global_position, -4.0)
	# a gentle hop first so things lying flat lift off the floor
	b.linear_velocity += Vector3(0, 2.2, 0)
