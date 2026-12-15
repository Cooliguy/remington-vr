extends RigidBody3D
## A loose cartridge (live) or an empty case (spent): .30-06 for the Remington, 5.56 for the M4.
## Set `spent` and `caliber` before adding.

const MODEL := preload("res://game/weapons/remington700/remington700.glb")
const LENGTH := 0.0712
const M4_MODEL := preload("res://game/weapons/m4/m4.glb")
const LEN_556 := 0.057
const SG_MODEL := preload("res://game/weapons/shotgun/shotgun.glb")
const LEN_12 := 0.07

static var _round_mesh: Mesh = null
static var _round_mesh_556: Mesh = null
static var _shell_meshes := {}

var spent := false
var caliber := "3006"   # "3006" | "556" | "12ga" | "9mm"
var held_by: Node = null
var _landed := false
var _age := 0.0
const SPENT_LIFETIME := 15.0   # fired cases / hulls clean themselves up

func _ready() -> void:
	set_meta("round", true)
	set_meta("caliber", caliber)
	add_to_group("rounds")
	mass = 0.025
	continuous_cd = true
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	linear_damp = 0.1
	angular_damp = 0.4
	contact_monitor = true
	max_contacts_reported = 1
	var L := LEN_556 if caliber == "556" else (LEN_12 if caliber == "12ga" else (0.0324 if caliber == "9mm" else LENGTH))
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.0049 if caliber == "556" else (0.0112 if caliber == "12ga" else (0.006 if caliber == "9mm" else 0.0062))
	cap.height = L * (0.78 if spent and caliber != "12ga" else 1.0)
	cs.shape = cap
	cs.basis = Basis(Vector3.RIGHT, PI * 0.5)
	add_child(cs)
	var mi := MeshInstance3D.new()
	if caliber == "12ga":
		mass = 0.04
		mi.mesh = get_shell_mesh(spent)   # centred, crimp towards -Z
	elif caliber == "9mm":   # .45 ACP (internal key kept)
		mass = 0.021
		mi.mesh = load("res://game/weapons/parts/part.gd").m4_mesh("Round9Spent" if spent else "Round9")
	elif caliber == "556":
		mass = 0.012
		mi.mesh = get_556_mesh()   # centred, tip towards -Z
		if spent:
			mi.position = Vector3(0, 0, L * 0.11)
			mi.scale = Vector3(1, 1, 0.78)
	else:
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

static func get_shell_mesh(is_spent: bool) -> Mesh:
	var key := "Shell12Spent" if is_spent else "Shell12"
	if not _shell_meshes.has(key):
		var inst := SG_MODEL.instantiate()
		var n := inst.find_child(key, true, false)
		var m: Mesh = null
		if n is MeshInstance3D:
			m = n.mesh
		elif n:
			for c in n.get_children():
				if c is MeshInstance3D:
					m = c.mesh
		_shell_meshes[key] = m
		inst.free()
	return _shell_meshes[key]

static func get_556_mesh() -> Mesh:
	if _round_mesh_556 == null:
		var inst := M4_MODEL.instantiate()
		var n := inst.find_child("Round556", true, false)
		if n is MeshInstance3D:
			_round_mesh_556 = n.mesh
		inst.free()
	return _round_mesh_556

func _physics_process(delta: float) -> void:
	if not spent or held_by != null:
		_age = 0.0
		return
	_age += delta
	if _age > SPENT_LIFETIME:
		queue_free()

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
