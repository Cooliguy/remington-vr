extends Node
## Len: takes a hit off the joint every few seconds (hand to mouth, then a smoke puff), coughs now
## and then, and the cannabis leaves float around him.

var dummy: Node3D
var aura: Node3D
var puff: CPUParticles3D
var _t := 0.0
var _next_hit := 4.0
var _next_cough := 9.0
var _hit_left := 0.0

func _physics_process(delta: float) -> void:
	if not is_instance_valid(dummy):
		return
	if dummy.dead:
		dummy.pose_override.clear()
		return
	_t += delta
	var calm: bool = dummy.is_standing() and dummy._fear < 0.3 and not dummy.severed.has("hand_r") and not dummy.severed.has("head")
	# take a hit
	if _hit_left > 0.0:
		_hit_left -= delta
		if _hit_left <= 0.0 or not calm:
			dummy.pose_override.clear()
			if calm:
				puff.restart()
				puff.emitting = true
	elif calm and _t >= _next_hit:
		_next_hit = _t + randf_range(6.0, 10.0)
		_hit_left = 1.4
		dummy.pose_override = {"upper_arm_r": Vector3(-62, 0, -38), "lower_arm_r": Vector3(-138, 0, 0), "hand_r": Vector3(10, 0, 0)}
	# cough
	if _t >= _next_cough and not dummy.severed.has("head"):
		_next_cough = _t + randf_range(10.0, 22.0)
		var head: RigidBody3D = dummy.bones["head"]
		var sfx := get_tree().get_first_node_in_group("sfx")
		if sfx:
			sfx.play("cough", head.global_position, -2.0)
		dummy.bones["chest"].apply_central_impulse(head.global_transform.basis.z * 6.0)
		head.apply_central_impulse(head.global_transform.basis.z * 1.5 + Vector3(0, -0.8, 0))
		puff.restart()
		puff.emitting = true

func _process(_delta: float) -> void:
	if aura == null or not is_instance_valid(dummy):
		return
	var c: Vector3 = dummy.bones["pelvis"].global_position
	var n := aura.get_child_count()
	for i in n:
		var a := _t * 0.6 + TAU * i / n
		var sp := aura.get_child(i) as Node3D
		var r := 0.55 + 0.08 * sin(_t * 1.3 + i)
		sp.global_position = c + Vector3(cos(a) * r, -0.5 + 1.4 * fposmod(i * 0.37 + _t * 0.05, 1.0), sin(a) * r)
