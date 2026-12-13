extends Node3D
## Human test dummy, an active ragdoll (17 bodies). Balance forces keep it standing and every joint has
## a "muscle" (PD torque) pulling it towards a pose: idle, cowering when you aim at it or wind up a
## punch, flinching when hit, flailing when lifted, head tracking the player. A grabbed limb goes soft
## but the rest of the body keeps its balance. Big hits stun it (floppy) and it gets back up.
## Dead = limp forever. Set `transform` before adding to the tree.

const LP := preload("res://game/core/lowpoly.gd")
const Bone := preload("res://game/ragdoll/dummy_bone.gd")
const Skins := preload("res://game/ragdoll/skins/skins.gd")

const BODY_COL := Color(0.86, 0.71, 0.33)
const JOINT_COL := Color(0.18, 0.18, 0.2)
const MARK_COL := Color(0.1, 0.1, 0.11)
const STAND_HEIGHT := 0.97

# name, shape, size, centre, mass, parent, joint, joint pos, params
# shape "box": size=Vector3; "cap": size=Vector2(radius, height)
const PARTS := [
	["pelvis", "box", Vector3(0.32, 0.18, 0.20), Vector3(0, 0.97, 0), 9.0, "", "", Vector3.ZERO, []],
	["belly", "box", Vector3(0.29, 0.17, 0.18), Vector3(0, 1.145, 0), 6.0, "pelvis", "cone", Vector3(0, 1.06, 0), [25, 20]],
	["chest", "box", Vector3(0.38, 0.26, 0.22), Vector3(0, 1.36, 0), 11.0, "belly", "cone", Vector3(0, 1.23, 0), [25, 20]],
	["neck", "cap", Vector2(0.05, 0.12), Vector3(0, 1.53, 0), 1.2, "chest", "cone", Vector3(0, 1.49, 0), [30, 30]],
	["head", "box", Vector3(0.19, 0.23, 0.22), Vector3(0, 1.695, 0.005), 4.5, "neck", "cone", Vector3(0, 1.58, 0), [35, 45]],
	["upper_arm_l", "cap", Vector2(0.052, 0.29), Vector3(-0.245, 1.315, 0), 2.2, "chest", "cone", Vector3(-0.235, 1.46, 0), [80, 40]],
	["lower_arm_l", "cap", Vector2(0.045, 0.26), Vector3(-0.25, 1.04, 0), 1.5, "upper_arm_l", "hinge", Vector3(-0.25, 1.17, 0), [0, 140]],
	["hand_l", "box", Vector3(0.05, 0.11, 0.08), Vector3(-0.25, 0.855, 0), 0.5, "lower_arm_l", "cone", Vector3(-0.25, 0.91, 0), [40, 30]],
	["upper_arm_r", "cap", Vector2(0.052, 0.29), Vector3(0.245, 1.315, 0), 2.2, "chest", "cone", Vector3(0.235, 1.46, 0), [80, 40]],
	["lower_arm_r", "cap", Vector2(0.045, 0.26), Vector3(0.25, 1.04, 0), 1.5, "upper_arm_r", "hinge", Vector3(0.25, 1.17, 0), [0, 140]],
	["hand_r", "box", Vector3(0.05, 0.11, 0.08), Vector3(0.25, 0.855, 0), 0.5, "lower_arm_r", "cone", Vector3(0.25, 0.91, 0), [40, 30]],
	["thigh_l", "cap", Vector2(0.075, 0.42), Vector3(-0.10, 0.69, 0), 7.0, "pelvis", "cone", Vector3(-0.10, 0.90, 0), [55, 25]],
	["shin_l", "cap", Vector2(0.058, 0.40), Vector3(-0.10, 0.28, 0), 4.0, "thigh_l", "hinge", Vector3(-0.10, 0.48, 0), [-140, 0]],
	["foot_l", "box", Vector3(0.10, 0.08, 0.24), Vector3(-0.10, 0.04, 0.04), 1.2, "shin_l", "cone", Vector3(-0.10, 0.08, 0), [25, 10]],
	["thigh_r", "cap", Vector2(0.075, 0.42), Vector3(0.10, 0.69, 0), 7.0, "pelvis", "cone", Vector3(0.10, 0.90, 0), [55, 25]],
	["shin_r", "cap", Vector2(0.058, 0.40), Vector3(0.10, 0.28, 0), 4.0, "thigh_r", "hinge", Vector3(0.10, 0.48, 0), [-140, 0]],
	["foot_r", "box", Vector3(0.10, 0.08, 0.24), Vector3(0.10, 0.04, 0.04), 1.2, "shin_r", "cone", Vector3(0.10, 0.08, 0), [25, 10]],
]
const FLESH := Color(0.55, 0.05, 0.06)
const FLESH_DARK := Color(0.32, 0.02, 0.03)
const BONE := Color(0.93, 0.9, 0.82)
# parts that can be cut off (the joint between the part and its parent is cut)
const SEVERABLE := ["head", "neck", "upper_arm_l", "lower_arm_l", "hand_l", "upper_arm_r", "lower_arm_r", "hand_r",
	"thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r"]
const RIP_TIME := 0.2
const DAMAGE := {"head": 130.0, "neck": 90.0, "chest": 70.0, "belly": 55.0, "pelvis": 50.0}
const LIMB_DAMAGE := 22.0

var bones := {}
## Look + extras. "default" | "len" | "thepa". Set before adding to the tree.
var skin := "default"
var green_blood := false
var skin_node: Node3D = null     # extras (Len's joints, smoke, leaf aura...)
var pose_override := {}         # part -> Vector3 degrees, replaces the mood pose (Len smoking)
var health := 100.0
var dead := false
var stun := 0.0
var grabbed_count := 0
var total_mass := 0.0
var _anchor := Vector3.ZERO
var _ground_y := 0.0
var _recover := 1.0
var _blood_cd := 0.0
var _soft := {}            # part -> grab count (grabbed limb + everything hanging off it goes soft)
var _fear := 0.0           # 0 calm .. 1 cowering
var _flinch := 0.0         # seconds of flinch left
var _scared := 0.0         # seconds of "still scared" after a threat or hit
var _flail_t := 0.0
var _airborne := false
var _drag_time := 0.0
var _joints := {}          # child part -> {joint, parent, child, at_p (parent-local), at_c (child-local)}
var severed := {}          # part -> true once cut off from the body
var _rip_timer := {}       # part -> seconds of hard pulling

signal died

func _ready() -> void:
	add_to_group("dummies")
	var base := global_transform
	_ground_y = base.origin.y
	var mat := LP.material(0.7)
	for p in PARTS:
		var b := Bone.new()
		b.name = p[0]
		b.dummy = self
		b.part = p[0]
		b.mass = p[4]
		total_mass += p[4]
		b.collision_layer = 4
		b.collision_mask = 1 | 2 | 4 | 8
		b.continuous_cd = p[0] in ["hand_l", "hand_r", "neck", "head"]
		b.linear_damp = 0.05
		b.angular_damp = 0.6
		b.set_meta("ragdoll_part", true)
		b.set_meta("dummy_owner", self)
		var pm := PhysicsMaterial.new()
		pm.friction = 0.9
		b.physics_material_override = pm
		var cs := CollisionShape3D.new()
		var mi := MeshInstance3D.new()
		var st := LP.begin()
		if p[1] == "box":
			var bs := BoxShape3D.new()
			bs.size = p[2]
			cs.shape = bs
			LP.block(st, Transform3D(), p[2], BODY_COL, 0.28)
			if p[0] == "head":
				# visor + ear pads
				LP.block(st, Transform3D(Basis(), Vector3(0, 0.02, 0.105)), Vector3(0.15, 0.05, 0.02), MARK_COL, 0.4)
				LP.block(st, Transform3D(Basis(), Vector3(0.1, 0.0, 0)), Vector3(0.02, 0.07, 0.07), JOINT_COL, 0.4)
				LP.block(st, Transform3D(Basis(), Vector3(-0.1, 0.0, 0)), Vector3(0.02, 0.07, 0.07), JOINT_COL, 0.4)
			elif p[0] == "chest":
				LP.block(st, Transform3D(Basis(), Vector3(0, 0.03, 0.111)), Vector3(0.08, 0.08, 0.006), MARK_COL, 0.0)
				LP.block(st, Transform3D(Basis(), Vector3(0, 0.03, 0.115)), Vector3(0.04, 0.04, 0.006), BODY_COL, 0.0)
			elif p[0] == "pelvis":
				LP.block(st, Transform3D(Basis(), Vector3(0, -0.02, 0)), Vector3(0.33, 0.06, 0.21), JOINT_COL, 0.3)
		else:
			var cap := CapsuleShape3D.new()
			cap.radius = p[2].x
			cap.height = p[2].y
			cs.shape = cap
			var h: float = p[2].y
			var r: float = p[2].x
			# vertical faceted limb: prism pointing down from the top
			LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, h * 0.5, 0)), 6, h, Vector2(r, r), Vector2(r * 0.85, r * 0.85), BODY_COL, PI / 6.0)
			# joint ring at the top
			LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, h * 0.5 + 0.012, 0)), 6, 0.03, Vector2(r * 1.05, r * 1.05), Vector2(r * 1.05, r * 1.05), JOINT_COL, PI / 6.0)
		mi.mesh = LP.finish(st, mat)
		if skin != "default":
			var sm: Mesh = Skins.part_mesh(skin, p[0], p[2], p[1])
			if sm == null:
				mi.visible = false
			else:
				mi.mesh = sm
				mi.position = Skins.part_offset(skin, p[3])
		b.add_child(cs)
		b.add_child(mi)
		add_child(b)
		b.global_transform = base * Transform3D(Basis(), p[3])
		bones[p[0]] = b
	# no self-collision inside one dummy (stable + cheap)
	var list := bones.values()
	for i in list.size():
		for j in range(i + 1, list.size()):
			list[i].add_collision_exception_with(list[j])
	for p in PARTS:
		if p[6] == "":
			continue
		_make_joint(bones[p[5]], bones[p[0]], p[6], base * p[7], p[8], base.basis)
	_anchor = bones["pelvis"].global_position
	if skin != "default":
		Skins.add_extras(self)

func _make_joint(a: RigidBody3D, b: RigidBody3D, kind: String, at: Vector3, params: Array, base_b: Basis) -> void:
	var j: Joint3D
	if kind == "hinge":
		var h := HingeJoint3D.new()
		h.set_flag(HingeJoint3D.FLAG_USE_LIMIT, true)
		h.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, deg_to_rad(params[0]))
		h.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, deg_to_rad(params[1]))
		j = h
		add_child(j)
		# hinge axis (local Z) = dummy's side-to-side axis
		j.global_transform = Transform3D(base_b * Basis(Vector3.UP, PI * 0.5), at)
	else:
		var c := ConeTwistJoint3D.new()
		c.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, deg_to_rad(params[0]))
		c.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, deg_to_rad(params[1]))
		j = c
		add_child(j)
		# twist axis (local X) = along the limb (vertical in rest pose)
		j.global_transform = Transform3D(base_b * Basis(Vector3.BACK, PI * 0.5), at)
	j.node_a = j.get_path_to(a)
	j.node_b = j.get_path_to(b)
	_joints[b.part] = {"joint": j, "parent": a, "child": b, "at_p": a.to_local(at), "at_c": b.to_local(at)}

## Blood system, tinted for this dummy (Len bleeds green).
func _blood() -> Node:
	var b := get_tree().get_first_node_in_group("blood")
	if b:
		b.green = green_blood
	return b

func _legs_intact() -> bool:
	for n in ["thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r"]:
		if severed.has(n):
			return false
	return true

func is_standing() -> bool:
	return not dead and stun <= 0.0 and not _airborne

## Called by a bone when a hand grabs / lets go of it.
func set_part_grabbed(part: String, on: bool) -> void:
	grabbed_count = maxi(0, grabbed_count + (1 if on else -1))
	for p in _subtree(part):
		_soft[p] = maxi(0, int(_soft.get(p, 0)) + (1 if on else -1))
		if _soft[p] == 0:
			_soft.erase(p)

var _subtree_cache := {}
func _subtree(part: String) -> Array:
	if _subtree_cache.has(part):
		return _subtree_cache[part]
	var out := [part]
	for p in PARTS:
		if p[5] == part:
			out.append_array(_subtree(p[0]))
	_subtree_cache[part] = out
	return out

func _physics_process(delta: float) -> void:
	_blood_cd = maxf(0.0, _blood_cd - delta)
	if dead:
		return
	_update_mood(delta)
	if not _legs_intact():
		stun = maxf(stun, 0.5)
	if stun > 0.0:
		stun -= delta
		_recover = 0.0
		_anchor = bones["pelvis"].global_position
		_muscles(0.12, delta)   # floppy, not dead
		return
	# lifted off the ground or dragged far: stop balancing and flail
	var feet_up := true
	for f in ["foot_l", "foot_r"]:
		if not severed.has(f) and bones[f].global_position.y < _ground_y + 0.18:
			feet_up = false
	var dragged: bool = grabbed_count > 0 and (bones["pelvis"].global_position - Vector3(_anchor.x, bones["pelvis"].global_position.y, _anchor.z)).length() > 0.45
	_airborne = grabbed_count > 0 and (feet_up or dragged)
	if _airborne:
		_drag_time += delta
		_recover = 0.0
		_anchor = bones["pelvis"].global_position
		_muscles(0.7, delta)
		return
	_drag_time = 0.0
	_recover = minf(1.0, _recover + delta * 0.6)
	var pelvis: RigidBody3D = bones["pelvis"]
	var pos := pelvis.global_position
	_anchor = _anchor.lerp(Vector3(pos.x, 0, pos.z), delta * 0.8)
	var g := 9.81
	var target_y := _ground_y + STAND_HEIGHT - 0.1 * _fear
	var fy := total_mass * g * 0.92 + total_mass * 40.0 * (target_y - pos.y) - total_mass * 9.0 * pelvis.linear_velocity.y
	var fxz := Vector3(_anchor.x - pos.x, 0, _anchor.z - pos.z) * total_mass * 12.0 - Vector3(pelvis.linear_velocity.x, 0, pelvis.linear_velocity.z) * total_mass * 4.0
	var f := (Vector3(0, fy, 0) + fxz) * _recover
	pelvis.apply_central_force(f.limit_length(total_mass * g * 2.2))
	_upright(pelvis, total_mass * 4.0 * _recover, delta)
	_upright(bones["chest"], total_mass * 2.0 * _recover * (1.0 - 0.6 * _fear), delta)
	_muscles(1.0, delta)

## Spring torque that turns a body's +Y towards world up, with inertia-scaled damping (stable).
func _upright(b: RigidBody3D, k: float, delta: float) -> void:
	var st := PhysicsServer3D.body_get_direct_state(b.get_rid())
	if st == null:
		return
	var inv: Basis = st.inverse_inertia_tensor
	var i_world := inv.inverse() if absf(inv.determinant()) > 1e-12 else Basis()
	var up := b.global_transform.basis.y.normalized()
	var tq := up.cross(Vector3.UP) * k + i_world * (-b.angular_velocity / delta * 0.35 * _recover)
	b.apply_torque(tq)

func _damage(amount: float, stun_time: float) -> void:
	if dead:
		return
	_flinch = 0.45
	_scared = maxf(_scared, 4.0)
	health -= amount
	stun = maxf(stun, stun_time)
	if health <= 0.0:
		dead = true
		died.emit()

func bullet_hit(bone: RigidBody3D, pos: Vector3, dir: Vector3, normal: Vector3, energy: float) -> void:
	bone.apply_impulse(dir * 22.0 * energy, pos - bone.global_position)
	var dmg: float = DAMAGE.get(bone.part, LIMB_DAMAGE) * energy
	_damage(dmg, 2.5)
	if energy > 0.55 and bone.part in SEVERABLE and not severed.has(bone.part):
		sever(bone.part, dir * 6.0 * energy)
		if bone.part == "head":
			_gibs(pos, dir, 7)
	var blood := _blood()
	if blood:
		blood.bullet_wound(pos, dir, normal, bone, false)
		if bone.part == "head" and energy > 0.5:
			blood.spray(pos, dir, 60, 7.0, 0.45, 0.014)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("hit_flesh", pos, -2.0)

## Knife stab / slash. `sever_it` = a fast slash through a thin part takes it off.
func knife_hit(bone: RigidBody3D, pos: Vector3, dir: Vector3, normal: Vector3, dmg: float, sever_it: bool) -> void:
	var mult := 1.0 if DAMAGE.has(bone.part) else 0.6
	_damage(dmg * mult, 0.6)
	var blood := _blood()
	if blood:
		blood.bullet_wound(pos, dir, normal, bone, false)
	if sever_it and bone.part in SEVERABLE and not severed.has(bone.part):
		sever(bone.part, dir * 2.5)

func hand_hit(bone: RigidBody3D, hand: RigidBody3D, rel_speed: float) -> void:
	if rel_speed < 2.0:
		return
	if "--selftest" in OS.get_cmdline_user_args():
		print("[hand_hit] ", name, " ", bone.part, " v=%.1f t=%d" % [rel_speed, Engine.get_physics_frames()])
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("punch", bone.global_position, -8.0 + minf(rel_speed, 8.0))
	bone.apply_central_impulse(hand.linear_velocity * hand.mass * 0.6)
	_damage((rel_speed - 2.0) * 4.0, 1.4 if rel_speed > 4.0 else 0.0)
	if rel_speed > 3.5 and _blood_cd <= 0.0:
		_blood_cd = 0.15
		var blood := _blood()
		if blood:
			var n := (bone.global_position - hand.global_position).normalized()
			blood.splash(bone.global_position, rel_speed * 0.5, n)

func impact(bone: RigidBody3D, rel_speed: float) -> void:
	var limit := 7.0 if bone.part.begins_with("hand") or bone.part.begins_with("foot") else 4.5
	if rel_speed < limit:
		return
	if OS.is_debug_build() and "--selftest" in OS.get_cmdline_user_args():
		print("[impact] ", name, " ", bone.part, " v=%.1f t=%d" % [rel_speed, Engine.get_physics_frames()])
	_damage((rel_speed - 4.5) * 7.0, 1.5)
	if _blood_cd <= 0.0:
		_blood_cd = 0.2
		var blood := _blood()
		if blood:
			blood.splash(bone.global_position, rel_speed * 0.4)
		var sfx := get_tree().get_first_node_in_group("sfx")
		if sfx:
			sfx.play("hit_flesh", bone.global_position, -10.0 + minf(rel_speed, 10.0))


# ------------------------------------------------------------------ dismemberment

## Cut `part` (and everything hanging off it) from the body at its joint with its parent.
func sever(part: String, push := Vector3.ZERO) -> void:
	if severed.has(part) or not _joints.has(part):
		return
	var info: Dictionary = _joints[part]
	var parent: RigidBody3D = info.parent
	var child: RigidBody3D = info.child
	if is_instance_valid(info.joint):
		info.joint.queue_free()
	_mark_severed(part)
	# both stumps: flesh cap + bone, and a pulsing gusher on each
	var r := _part_radius(part)
	var out_p: Vector3 = (info.at_p as Vector3).normalized() if (info.at_p as Vector3).length() > 0.001 else Vector3.UP
	var out_c: Vector3 = (info.at_c as Vector3).normalized() if (info.at_c as Vector3).length() > 0.001 else Vector3.DOWN
	_stump(parent, info.at_p, out_p, r, true)
	_stump(child, info.at_c, out_c, r, false)
	if push != Vector3.ZERO:
		child.apply_central_impulse(push)
	var blood := _blood()
	if blood:
		blood.gusher(_gush_node(parent, info.at_p, out_p), 7.0 if part in ["neck", "head", "thigh_l", "thigh_r", "upper_arm_l", "upper_arm_r"] else 4.5, 1.6)
		blood.gusher(_gush_node(child, info.at_c, out_c), 3.0, 0.9)
		blood.splash(parent.to_global(info.at_p), 3.0, parent.global_transform.basis * out_p)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("crunch", child.global_position, 0.0)
		sfx.play("gush", child.global_position, -6.0)
	if part in ["neck", "head"]:
		_damage(1000.0, 99.0)
	else:
		_damage(35.0, 2.0)

func _mark_severed(part: String) -> void:
	severed[part] = true
	for p in PARTS:
		if p[5] == part:
			_mark_severed(p[0])

## Pulling a limb hard (hand far from where the controller is, while holding it) rips it off.
func strain(bone: RigidBody3D, pull: float, delta: float) -> void:
	var part: String = bone.part
	# pulling a hand/foot rips the whole lower limb segment off at its joint
	if not (part in SEVERABLE) or severed.has(part):
		_rip_timer.erase(part)
		return
	if pull > 0.28:
		_rip_timer[part] = _rip_timer.get(part, 0.0) + delta
		if _rip_timer[part] > RIP_TIME:
			_rip_timer.erase(part)
			sever(part)
	else:
		_rip_timer.erase(part)

func _part_radius(part: String) -> float:
	for p in PARTS:
		if p[0] == part:
			if p[1] == "cap":
				return p[2].x
			return minf(p[2].x, p[2].z) * 0.5
	return 0.05

func _stump(body: RigidBody3D, at: Vector3, out: Vector3, r: float, with_bone: bool) -> void:
	var st := LP.begin()
	# -Z of the prism frame points out of the wound
	var up := Vector3.UP if absf(out.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var b := Basis.looking_at(out, up)
	LP.prism(st, Transform3D(b, at - out * 0.006), 7, 0.012, Vector2(r * 1.02, r * 1.02), Vector2(r * 0.9, r * 0.9), FLESH, randf())
	LP.prism(st, Transform3D(b, at + out * 0.004), 7, 0.006, Vector2(r * 0.7, r * 0.7), Vector2(r * 0.45, r * 0.45), FLESH_DARK, randf())
	if with_bone or randf() < 0.5:
		var bl := randf_range(0.02, 0.045)
		LP.prism(st, Transform3D(b, at), 6, bl, Vector2(r * 0.28, r * 0.28), Vector2(r * 0.22, r * 0.2), BONE, randf())
	var mi := MeshInstance3D.new()
	mi.mesh = LP.finish(st, LP.material(0.35))
	body.add_child(mi)

func _gush_node(body: RigidBody3D, at: Vector3, out: Vector3) -> Node3D:
	var n := Node3D.new()
	body.add_child(n)
	var up := Vector3.UP if absf(out.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	n.transform = Transform3D(Basis.looking_at(out, up), at + out * 0.01)
	return n

## Little flesh chunks that fly out (headshots).
func _gibs(pos: Vector3, dir: Vector3, count: int) -> void:
	var root := get_parent()
	for i in count:
		var g := RigidBody3D.new()
		g.add_to_group("gibs")
		g.mass = 0.08
		g.collision_layer = 2
		g.collision_mask = 1 | 2
		g.continuous_cd = true
		g.contact_monitor = true
		g.max_contacts_reported = 1
		var sz := randf_range(0.02, 0.045)
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3.ONE * sz
		cs.shape = bs
		g.add_child(cs)
		var st := LP.begin()
		LP.block(st, Transform3D(), Vector3(sz, sz * randf_range(0.6, 1.2), sz * randf_range(0.7, 1.3)), FLESH if randf() < 0.7 else BODY_COL, 0.4)
		var mi := MeshInstance3D.new()
		mi.mesh = LP.finish(st, LP.material(0.4))
		g.add_child(mi)
		root.add_child(g)
		g.global_position = pos + Vector3(randf_range(-0.04, 0.04), randf_range(-0.04, 0.04), randf_range(-0.04, 0.04))
		g.linear_velocity = (dir + Vector3(randf_range(-0.7, 0.7), randf_range(-0.2, 0.9), randf_range(-0.7, 0.7))).normalized() * randf_range(3.0, 7.0)
		g.angular_velocity = Vector3(randf_range(-20, 20), randf_range(-20, 20), randf_range(-20, 20))
		g.body_entered.connect(func(_b):
			var bl := get_tree().get_first_node_in_group("blood")
			if bl and is_instance_valid(g) and g.linear_velocity.length() > 1.0:
				bl.splat_at(g.global_position, Vector3.UP, null, randf_range(0.04, 0.08), true, green_blood))


# ------------------------------------------------------------------ muscles + mood

## Target joint rotations (degrees, child relative to parent, dummy axes: X = pitch (+ bends the
## part forward), Y = twist, Z = roll (+ swings a left limb inwards)). Missing parts = straight.
const POSE_IDLE := {
	"upper_arm_l": Vector3(-6, 0, -7), "upper_arm_r": Vector3(-6, 0, 7),
	"lower_arm_l": Vector3(-14, 0, 0), "lower_arm_r": Vector3(-14, 0, 0),
	"thigh_l": Vector3(-3, 0, 0), "thigh_r": Vector3(-3, 0, 0),
	"shin_l": Vector3(4, 0, 0), "shin_r": Vector3(4, 0, 0),
}
const POSE_COWER := {
	"belly": Vector3(12, 0, 0), "chest": Vector3(14, 0, 0), "neck": Vector3(15, 0, 0), "head": Vector3(18, 0, 0),
	"upper_arm_l": Vector3(-68, 0, 30), "upper_arm_r": Vector3(-68, 0, -30),
	"lower_arm_l": Vector3(-120, 0, 0), "lower_arm_r": Vector3(-120, 0, 0),
	"hand_l": Vector3(-10, 0, 0), "hand_r": Vector3(-10, 0, 0),
	"thigh_l": Vector3(-32, 0, -4), "thigh_r": Vector3(-32, 0, 4),
	"shin_l": Vector3(48, 0, 0), "shin_r": Vector3(48, 0, 0),
	"foot_l": Vector3(-16, 0, 0), "foot_r": Vector3(-16, 0, 0),
}
const MUSCLE_K := 260.0      # 1/s²  (stiffness, inertia-scaled)
const MUSCLE_D := 26.0       # 1/s   (damping on relative spin)
const SOFT := 0.08           # strength of a grabbed limb

func _update_mood(delta: float) -> void:
	_flinch = maxf(0.0, _flinch - delta)
	_scared = maxf(0.0, _scared - delta)
	# only getting hurt makes them cower (flinch hard, then stay scared for a few seconds)
	var want := 0.0
	if not dead:
		if _flinch > 0.0:
			want = 1.0
		elif _scared > 0.0:
			want = 0.8 * clampf(_scared / 1.5, 0.0, 1.0)
		if health < 40.0:
			want = maxf(want, 0.5)
	_fear = move_toward(_fear, want, delta * (6.0 if want > _fear else 1.5))

## 0..1: a gun pointed at us, or a fist coming fast.
func _threat_level() -> float:
	var player = get_tree().get_first_node_in_group("player")
	if player == null:
		return 0.0
	var chest: Vector3 = bones["chest"].global_position
	var t := 0.0
	for hand in [player.left_hand, player.right_hand]:
		if hand == null:
			continue
		if hand.held_kind == "grip" and is_instance_valid(hand.held) and hand.held.has_method("muzzle_global"):
			var mx: Transform3D = hand.held.muzzle_global()
			var to := chest - mx.origin
			var d := to.length()
			if d < 30.0:
				var ang := rad_to_deg((-mx.basis.z).angle_to(to))
				if ang < 14.0:
					t = maxf(t, 1.0 - ang / 28.0)
		# punch wind-up / incoming fist
		var hv: Vector3 = hand.linear_velocity
		var to_c: Vector3 = chest + Vector3(0, 0.2, 0) - hand.global_position
		if to_c.length() < 0.9 and hv.length() > 2.2 and hv.normalized().dot(to_c.normalized()) > 0.6:
			t = maxf(t, 1.0)
	return t

func _muscles(strength: float, delta: float) -> void:
	if dead:
		return
	_flail_t += delta
	var player = get_tree().get_first_node_in_group("player")
	for p in PARTS:
		var part: String = p[0]
		var parent_name: String = p[5]
		if parent_name == "" or severed.has(part):
			continue
		var child: RigidBody3D = bones[part]
		var parent: RigidBody3D = bones[parent_name]
		var e: Vector3 = POSE_IDLE.get(part, Vector3.ZERO).lerp(POSE_COWER.get(part, Vector3.ZERO), _fear)
		if _airborne:
			# lifted / dragged: kick and wave
			var ph := float(hash(part) % 100) * 0.1
			if part.begins_with("upper_arm") or part.begins_with("thigh"):
				e += Vector3(sin(_flail_t * 7.0 + ph) * 45.0, 0, cos(_flail_t * 5.0 + ph) * 25.0)
			elif part.begins_with("lower_arm") or part.begins_with("shin"):
				e += Vector3(sin(_flail_t * 9.0 + ph) * 35.0, 0, 0)
		if pose_override.has(part):
			e = pose_override[part]
		if part == "head" and player and _fear < 0.7 and stun <= 0.0:
			e += _look_offset(player)
		var k := strength
		if _soft.has(part):
			k *= SOFT
		if k <= 0.001:
			continue
		var tgt: Basis = parent.global_transform.basis.orthonormalized() * Basis.from_euler(e * (PI / 180.0))
		_pd(child, parent, tgt, k, delta)
		_hold_weight(part, child, parent, k)

## Yaw/pitch for the head towards the player's head (relative to the neck).
func _look_offset(player) -> Vector3:
	var neck: RigidBody3D = bones["neck"]
	var head_pos: Vector3 = player.head_position() if player.has_method("head_position") else player.global_position + Vector3(0, 1.6, 0)
	var local: Vector3 = neck.global_transform.basis.orthonormalized().inverse() * (head_pos - bones["head"].global_position)
	var yaw := rad_to_deg(atan2(local.x, local.z))
	var pitch := -rad_to_deg(atan2(local.y, Vector2(local.x, local.z).length()))
	if absf(yaw) > 100.0:
		return Vector3.ZERO
	return Vector3(clampf(pitch, -30, 30), clampf(yaw, -65, 65), 0)

func _pd(child: RigidBody3D, parent: RigidBody3D, tgt: Basis, k: float, delta: float) -> void:
	var st := PhysicsServer3D.body_get_direct_state(child.get_rid())
	if st == null:
		return
	var q_t := tgt.get_rotation_quaternion()
	var q_c := child.global_transform.basis.get_rotation_quaternion()
	var dq := (q_t * q_c.inverse()).normalized()
	if dq.w < 0.0:
		dq = -dq
	var ang := 2.0 * acos(clampf(dq.w, -1.0, 1.0))
	var axis := Vector3(dq.x, dq.y, dq.z)
	var err := Vector3.ZERO
	if axis.length() > 1e-6:
		err = axis.normalized() * ang
	var inv: Basis = st.inverse_inertia_tensor
	var i_world := inv.inverse() if absf(inv.determinant()) > 1e-12 else Basis()
	var rel_w := child.angular_velocity - parent.angular_velocity
	var acc: Vector3 = err * MUSCLE_K * k - rel_w * MUSCLE_D * sqrt(k)
	# never ask for more than the body could do in one step (keeps it stable at 72 Hz)
	acc = acc.limit_length(900.0)
	var tq: Vector3 = i_world * acc
	child.apply_torque(tq)
	parent.apply_torque(-tq * 0.5)

## Muscles also carry the weight of everything hanging below the joint, so arms can be held up.
func _hold_weight(part: String, child: RigidBody3D, parent: RigidBody3D, k: float) -> void:
	if not _joints.has(part) or part in ["belly", "chest"]:
		return
	var j: Dictionary = _joints[part]
	var pivot: Vector3 = child.to_global(j.at_c)
	var m := 0.0
	var com := Vector3.ZERO
	for p in _subtree(part):
		if severed.has(p) and p != part:
			continue
		var b: RigidBody3D = bones[p]
		m += b.mass
		com += b.global_position * b.mass
	if m <= 0.0:
		return
	com /= m
	var tq := (com - pivot).cross(Vector3(0, -9.81 * m, 0)) * -minf(k, 1.0) * 0.9
	child.apply_torque(tq)
	parent.apply_torque(-tq)
