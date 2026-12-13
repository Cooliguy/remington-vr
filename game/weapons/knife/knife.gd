extends RigidBody3D
## Bowie combat knife (model: tools/blender/knife.py).
## Knife space: origin = centre of the grip, blade towards -Z (tip at z = -0.245), edge down (-Y).
##
## Grab it by the handle (grip). Thrust tip-first into a dummy = stab: the blade sticks in the body
## (pull your hand back to rip it out, which opens a gusher). Swing it edge-first fast = slash: cuts,
## blood, and fast slashes take off hands, forearms, feet and heads. Throw it tip-first and it sticks
## into dummies and walls. Let go of it near the sheath on your chest and it slides in, blade down.

const MODEL := preload("res://game/weapons/knife/knife.glb")
const TIP := Vector3(0, 0, -0.245)
const BLADE_BASE := -0.062
const EDGE_Y := -0.02
const STAB_SPEED := 1.6          # m/s along the blade to stab
const SLASH_SPEED := 2.5         # m/s across the edge to cut
const SEVER_SPEED := 4.6
const SEVERABLE_BY_SLASH := ["head", "neck", "hand_l", "hand_r", "lower_arm_l", "lower_arm_r", "foot_l", "foot_r"]
const PULL_OUT := 0.11           # hand this far behind the stuck knife rips it out
const STICK_SPEED := 6.0         # thrown knife sticks above this

var grip_hand: Node = null
var sheath: Node3D = null        # set while sheathed
var stuck_in: Node3D = null      # body the blade is in
var _stuck_joint: Joint3D = null
var _stuck_bone: RigidBody3D = null
var _blade_shape: CollisionShape3D
var _prev_pts: PackedVector3Array = PackedVector3Array()
var _hit_cd := 0.0
var _stab_depth := 0.0
var _space: PhysicsDirectSpaceState3D

func _ready() -> void:
	add_to_group("knives")
	set_meta("weapon", "knife")
	mass = 0.4
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, 0, -0.04)
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	continuous_cd = true
	angular_damp = 0.5
	var inst := MODEL.instantiate()
	for c in inst.find_children("*", "MeshInstance3D", true, false):
		if c.name == "Knife":
			var mi := MeshInstance3D.new()
			mi.mesh = c.mesh
			add_child(mi)
	inst.free()
	# handle + guard collide normally; the blade only collides when not held (so it can go into things)
	var hs := CollisionShape3D.new()
	var hb := BoxShape3D.new()
	hb.size = Vector3(0.03, 0.036, 0.15)
	hs.shape = hb
	hs.position = Vector3(0, -0.002, 0.012)
	add_child(hs)
	_blade_shape = CollisionShape3D.new()
	var bb := BoxShape3D.new()
	bb.size = Vector3(0.006, 0.036, 0.18)
	_blade_shape.shape = bb
	_blade_shape.position = Vector3(0, -0.003, -0.155)
	add_child(_blade_shape)
	var a := Area3D.new()
	a.collision_layer = 64
	a.collision_mask = 0
	a.monitoring = false
	a.set_meta("grab_point", "grip")
	a.set_meta("owner", self)
	a.set_meta("priority", 0.02)
	var cs := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = 0.06
	cs.shape = sp
	cs.position = Vector3(0, 0, 0.01)
	a.add_child(cs)
	add_child(a)

# ------------------------------------------------------------------ hand API (same as a gun grip)

func grip_local() -> Transform3D:
	return Transform3D(Basis(), Vector3(0, 0.0, 0.012))

func can_grab_point(kind: String, _hand: Node) -> bool:
	return kind == "grip" and grip_hand == null

func before_grab(_hand: Node, _kind: String) -> void:
	if sheath:
		_unsheath()
	if stuck_in:
		_unstick(false)

func on_hand_grab(hand: Node, _kind: String) -> void:
	grip_hand = hand
	_blade_shape.disabled = true
	_prev_pts = PackedVector3Array()

func on_hand_release(hand: Node, _kind: String) -> void:
	if grip_hand != hand:
		return
	grip_hand = null
	if stuck_in == null:
		_blade_shape.disabled = false
	# let go next to the chest sheath -> it slides in
	var sh := get_tree().get_first_node_in_group("sheath")
	if sh and stuck_in == null and sh.mouth_global().distance_to(global_position) < 0.16:
		sh.call_deferred("take", self)

func set_trigger(_v: float) -> void:
	pass

# ------------------------------------------------------------------ sheath

func put_in_sheath(sh: Node3D) -> void:
	sheath = sh
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	collision_layer = 0
	collision_mask = 0
	if get_parent() != sh:
		get_parent().remove_child(self)
		sh.add_child(self)
	transform = Transform3D()
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("load", global_position, -8.0, 0.8)

func _unsheath() -> void:
	var xf := global_transform
	var world := sheath.get_parent()
	sheath.remove_child(self)
	world.add_child(self)
	global_transform = xf
	sheath.knife = null
	sheath = null
	freeze = false
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("whoosh", global_position, -8.0)

# ------------------------------------------------------------------ cutting

func _blade_points() -> PackedVector3Array:
	# tip + points along the edge (used for stab and slash sweeps)
	var pts := PackedVector3Array()
	pts.append(global_transform * TIP)
	for z in [-0.2, -0.15, -0.1, -0.07]:
		pts.append(global_transform * Vector3(0, EDGE_Y, z))
	return pts

func _physics_process(delta: float) -> void:
	_hit_cd = maxf(0.0, _hit_cd - delta)
	if sheath:
		return
	_space = get_world_3d().direct_space_state
	if stuck_in:
		_update_stuck()
		return
	var pts := _blade_points()
	var flying := grip_hand == null and linear_velocity.length() > STICK_SPEED
	if (grip_hand or flying) and _prev_pts.size() == pts.size() and _hit_cd <= 0.0:
		_sweep(pts, delta, flying)
	_prev_pts = pts

func _sweep(pts: PackedVector3Array, delta: float, flying: bool) -> void:
	var axis := -global_transform.basis.z.normalized()
	var edge_dir := -global_transform.basis.y.normalized()
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = 4 | (1 if flying else 0)
	var ex: Array[RID] = [get_rid()]
	if grip_hand:
		ex.append(grip_hand.get_rid())
	q.exclude = ex
	for i in pts.size():
		var a: Vector3 = _prev_pts[i]
		var b: Vector3 = pts[i]
		var v := (b - a) / delta
		if v.length() < 1.2:
			continue
		q.from = a
		q.to = b + (b - a).normalized() * 0.01
		var hit := _space.intersect_ray(q)
		if hit.is_empty():
			continue
		var along := v.dot(axis)
		var across := v.dot(edge_dir)
		if i == 0 and along > STAB_SPEED and along > v.length() * 0.6:
			_stab(hit, v, flying)
			return
		if i > 0 and across > SLASH_SPEED and not flying:
			_slash(hit, v)
			return

func _stab(hit: Dictionary, v: Vector3, flying: bool) -> void:
	var c = hit.collider
	var sfx := get_tree().get_first_node_in_group("sfx")
	if c is RigidBody3D and c.has_meta("ragdoll_part"):
		var bone: RigidBody3D = c
		var d = bone.get_meta("dummy_owner")
		var depth := clampf(0.05 + v.length() * 0.012, 0.05, 0.12)
		# push the blade in
		global_position += -global_transform.basis.z.normalized() * depth * 0.6
		_stick_to(bone, depth)
		if is_instance_valid(d) and d.has_method("knife_hit"):
			d.knife_hit(bone, hit.position, v.normalized(), hit.normal, 45.0 + v.length() * 6.0, false)
		_bloody(hit.position, is_instance_valid(d) and d.green_blood)
		if sfx:
			sfx.play("squish", hit.position, -2.0)
			sfx.play("punch", hit.position, -8.0)
	elif flying:
		# thrown into a wall / crate: stick where the tip hit
		global_position = hit.position - (global_transform * TIP - global_position) + v.normalized() * 0.03
		_stick_to(c if c is PhysicsBody3D else null, 0.03)
		if sfx:
			sfx.play("metal", hit.position, -6.0, 1.3)

func _slash(hit: Dictionary, v: Vector3) -> void:
	var c = hit.collider
	if not (c is RigidBody3D and c.has_meta("ragdoll_part")):
		return
	_hit_cd = 0.12
	var bone: RigidBody3D = c
	var d = bone.get_meta("dummy_owner")
	var speed := v.length()
	if is_instance_valid(d) and d.has_method("knife_hit"):
		var sever: bool = speed > SEVER_SPEED and bone.part in SEVERABLE_BY_SLASH
		d.knife_hit(bone, hit.position, v.normalized(), hit.normal, 18.0 + speed * 4.0, sever)
	bone.apply_impulse(v.normalized() * minf(speed, 8.0) * 0.4, hit.position - bone.global_position)
	_bloody(hit.position, is_instance_valid(d) and d.green_blood)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("squish", hit.position, -4.0, 1.15)
		sfx.play("whoosh", global_position, -10.0, 1.2)

## Blood smears on both sides of the blade near where it hit.
func _bloody(at: Vector3, green := false) -> void:
	var blood := get_tree().get_first_node_in_group("blood")
	if blood == null:
		return
	blood.green = green
	var local := to_local(at)
	var z := clampf(local.z, -0.23, -0.08)
	for s in [-1.0, 1.0]:
		var p := global_transform * Vector3(0.0032 * s, -0.004, z + randf_range(-0.02, 0.02))
		blood.splat_at(p, global_transform.basis.x * s, self, randf_range(0.02, 0.035), true)

# ------------------------------------------------------------------ stuck in something

func _stick_to(body: PhysicsBody3D, depth: float) -> void:
	_stab_depth = depth
	stuck_in = body if body else get_parent()
	_blade_shape.disabled = true
	if body is RigidBody3D:
		_stuck_bone = body
		add_collision_exception_with(body)
		var j := Generic6DOFJoint3D.new()
		j.name = "KnifeStuck"
		get_parent().add_child(j)
		j.global_transform = global_transform
		j.node_a = j.get_path_to(self)
		j.node_b = j.get_path_to(body)
		_stuck_joint = j
	else:
		# walls: just freeze in place
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO

func _update_stuck() -> void:
	if _stuck_bone and not is_instance_valid(_stuck_bone):
		_unstick(false)
		return
	if grip_hand == null:
		return
	# hand pulled back along the blade -> rip it out
	var hand_target: Vector3 = grip_hand.ctrl_xform().origin
	var back := global_transform.basis.z.normalized()
	if (hand_target - global_position).dot(back) > PULL_OUT:
		_unstick(true)

func _unstick(with_gush: bool) -> void:
	var bone := _stuck_bone
	if _stuck_joint and is_instance_valid(_stuck_joint):
		_stuck_joint.queue_free()
	_stuck_joint = null
	freeze = false
	stuck_in = null
	_stuck_bone = null
	if grip_hand == null:
		_blade_shape.disabled = false
	if bone and is_instance_valid(bone):
		var b := bone
		get_tree().create_timer(0.3).timeout.connect(func():
			if is_instance_valid(b) and is_instance_valid(self):
				remove_collision_exception_with(b))
		if with_gush:
			var tip := global_transform * TIP
			var blood := get_tree().get_first_node_in_group("blood")
			if blood:
				var own = b.get_meta("dummy_owner") if b.has_meta("dummy_owner") else null
				blood.green = own != null and is_instance_valid(own) and own.green_blood
				var n := Node3D.new()
				b.add_child(n)
				var out := global_transform.basis.z.normalized()
				var up := Vector3.UP if absf(out.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
				n.global_transform = Transform3D(Basis.looking_at(out, up), tip)
				blood.gusher(n, 2.2, 1.0)
			var sfx := get_tree().get_first_node_in_group("sfx")
			if sfx:
				sfx.play("squish", tip, -2.0, 0.9)
		linear_velocity = Vector3.ZERO
