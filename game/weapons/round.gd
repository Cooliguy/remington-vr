extends RigidBody3D
## A loose .30-06 cartridge (live) or an empty case (spent). Set `spent` before adding.

const MODEL := preload("res://game/weapons/remington700/remington700.glb")
const LENGTH := 0.0712

static var _round_mesh: Mesh = null

var spent := false
var held_by: Node = null
var _landed := false

func _ready() -> void:
	set_meta("round", true)
	add_to_group("rounds")
	mass = 0.025
	continuous_cd = true
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	linear_damp = 0.1
	angular_damp = 0.4
	contact_monitor = true
	max_contacts_reported = 1
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.0062
	cap.height = LENGTH * (0.78 if spent else 1.0)
	cs.shape = cap
	cs.basis = Basis(Vector3.RIGHT, PI * 0.5)
	add_child(cs)
	var mi := MeshInstance3D.new()
	mi.mesh = get_round_mesh()
	# glTF round extends from z=0 forward to z=-0.0712 (tip). Centre it.
	if spent:
		mi.position = Vector3(0, 0, LENGTH * 0.39)
		mi.scale = Vector3(1, 1, 0.78)
	else:
		mi.position = Vector3(0, 0, LENGTH * 0.5)
	add_child(mi)
	body_entered.connect(_on_body_entered)
	if spent:
		set_meta("no_grab", false)

static func get_round_mesh() -> Mesh:
	if _round_mesh == null:
		var inst := MODEL.instantiate()
		var n := inst.find_child("Round", true, false)
		if n is MeshInstance3D:
			_round_mesh = n.mesh
		else:
			for c in n.get_children():
				if c is MeshInstance3D:
					_round_mesh = c.mesh
		inst.free()
	return _round_mesh

func on_hand_grab(hand, _kind) -> void:
	held_by = hand
	# a pinched round is carried kinematically and shouldn't shove or snag on anything
	collision_layer = 0
	collision_mask = 0

func on_hand_release(_hand, _kind) -> void:
	held_by = null
	collision_layer = 2
	collision_mask = 1 | 2 | 4

func _on_body_entered(_b: Node) -> void:
	if linear_velocity.length() > 1.2:
		var sfx := get_tree().get_first_node_in_group("sfx")
		if sfx:
			sfx.play("case", global_position, -12.0, 1.2 if spent else 0.9)
