extends StaticBody3D
## A guest, as seen by the HOST's physics: real physics hands driven by the guest's controllers
## (sent over the net), their own holsters + belt pouch + a knife on the chest. Everything the
## guest grabs, shoots or holsters happens right here on the host and syncs back to everyone.
## (The guest's own spawn gun stays on their machine; their hip_r slot is kept free for it.)

const PhysicsHand := preload("res://game/core/physics_hand.gd")
const FakeController := preload("res://game/core/fake_controller.gd")
const Holsters := preload("res://game/core/holsters.gd")
const Spawn := preload("res://game/content/spawnables.gd")

var peer_id := 0
var camera: Node3D
var left_ctrl: Node3D
var right_ctrl: Node3D
var left_hand: RigidBody3D
var right_hand: RigidBody3D
var holsters: Node3D
var _have_input := false

func setup(id: int) -> void:
	peer_id = id

func head_position() -> Vector3:
	return camera.global_position

func _ready() -> void:
	collision_layer = 0
	collision_mask = 0
	camera = Node3D.new()
	camera.name = "Head"
	add_child(camera)
	camera.global_position = Vector3(0, 1.6, 2.0)
	left_ctrl = FakeController.new()
	right_ctrl = FakeController.new()
	add_child(left_ctrl)
	add_child(right_ctrl)
	left_ctrl.global_position = Vector3(-0.25, 1.1, 1.7)
	right_ctrl.global_position = Vector3(0.25, 1.1, 1.7)
	var main := get_parent()
	left_hand = PhysicsHand.new()
	left_hand.setup(left_ctrl, -1.0, self)
	right_hand = PhysicsHand.new()
	right_hand.setup(right_ctrl, 1.0, self)
	left_hand.other_hand = right_hand
	right_hand.other_hand = left_hand
	left_hand.set_meta("remote_peer", peer_id)
	right_hand.set_meta("remote_peer", peer_id)
	main.add_child(left_hand)
	main.add_child(right_hand)
	# the guest's player model already draws their hands
	for h in [left_hand, right_hand]:
		if h.get("visual") != null:
			h.visual.visible = false
		h.snap_to_controller()
	holsters = Holsters.new()
	holsters.name = "Holsters_p%d" % peer_id
	holsters.player = self
	main.add_child(holsters)
	holsters.remove_from_group("holsters")
	holsters.setup_hands([left_hand, right_hand])
	holsters.slots.erase("hip_r")       # their spawn gun lives there (on their own machine)
	left_hand.holsters_node = holsters
	right_hand.holsters_node = holsters
	var knife = Spawn.spawn("knife", main, Transform3D(Basis(), head_position()))
	if knife:
		holsters.call_deferred("store", knife, "chest_l")

## [head 7][left ctrl 7][right ctrl 7][lg lt rg rt][buttons u8: lA lB rA rB]
func apply_input(data: PackedByteArray) -> void:
	var b := StreamPeerBuffer.new()
	b.data_array = data
	var xs := []
	for k in 3:
		var p := Vector3(b.get_float(), b.get_float(), b.get_float())
		var q := Quaternion(b.get_float(), b.get_float(), b.get_float(), b.get_float()).normalized()
		xs.append(Transform3D(Basis(q), p))
	camera.global_transform = xs[0]
	left_ctrl.global_transform = xs[1]
	right_ctrl.global_transform = xs[2]
	left_ctrl.floats["grip"] = b.get_float()
	left_ctrl.floats["trigger"] = b.get_float()
	right_ctrl.floats["grip"] = b.get_float()
	right_ctrl.floats["trigger"] = b.get_float()
	var bt := b.get_u8()
	left_ctrl.buttons["ax_button"] = bt & 1 != 0
	left_ctrl.buttons["by_button"] = bt & 2 != 0
	right_ctrl.buttons["ax_button"] = bt & 4 != 0
	right_ctrl.buttons["by_button"] = bt & 8 != 0
	if not _have_input:
		_have_input = true
		left_hand.snap_to_controller()
		right_hand.snap_to_controller()

## What each of this guest's hands holds: [body id, body index, rel xform] (id 0 = nothing / not pinnable)
func hold_info(sync: Node) -> Array:
	var out := []
	for h in [left_hand, right_hand]:
		var e := [0, 0, Transform3D()]
		var b = h.held
		if is_instance_valid(b) and String(h.held_kind) in ["grip", "fore", "body", "round", "part", "knife"]:
			var mounted: bool = b.get("host") != null and b.has_meta("part")
			if not mounted:
				var root: Node = b
				while root and not root.has_meta("net_id"):
					root = root.get_parent()
				if root:
					var idx: int = sync.bodies_of(root).find(b)
					if idx >= 0:
						e = [int(root.get_meta("net_id")), idx, h.global_transform.affine_inverse() * (b as Node3D).global_transform]
		out.append(e)
	return out

func cleanup() -> void:
	for h in [left_hand, right_hand]:
		if is_instance_valid(h):
			h.release()
			h.queue_free()
	if is_instance_valid(holsters):
		for n in holsters.slots:
			if holsters.slots[n].item != null:
				holsters.unholster(holsters.slots[n].item)
		holsters.queue_free()
	queue_free()
