extends Node3D
## Chest sheath that rides on the player (left side of the chest, blade down, handle up and tilted
## towards the right hand). Holds the knife; let go of the knife near the mouth to put it back.
## Sheath space = knife space: a sheathed knife has the identity transform in here.

const MODEL := preload("res://game/weapons/knife/knife.glb")
const PartScript := preload("res://game/weapons/parts/part.gd")

var player: Node3D
var knife: RigidBody3D = null

func _ready() -> void:
	add_to_group("sheath")
	var inst := MODEL.instantiate()
	for c in inst.find_children("*", "MeshInstance3D", true, false):
		if c.name == "Sheath":
			var mi := MeshInstance3D.new()
			mi.mesh = c.mesh
			add_child(mi)
	inst.free()

func mouth_global() -> Vector3:
	return global_transform * Vector3(0, 0, -0.05)

func take(k: RigidBody3D) -> void:
	if knife != null or not is_instance_valid(k) or k.grip_hand != null:
		return
	knife = k
	k.put_in_sheath(self)

func _physics_process(_delta: float) -> void:
	_follow()

func _process(_delta: float) -> void:
	_follow()

func _follow() -> void:
	if player == null:
		return
	var head: Vector3 = player.head_position()
	var cam: Basis = player.camera.global_transform.basis
	var fwd := -cam.z
	fwd.y = 0
	if fwd.length() < 0.01:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	# lower chest / belly: 54 cm below the eyes, a bit forward, left of centre
	var pos := head + Vector3(0, -0.54, 0) + fwd * 0.13 - right * 0.05
	# blade down (knife -Z = world down), edge forward-ish, tilted so the handle leans to the right hand
	var b := Basis.looking_at(Vector3.DOWN, fwd)
	b = Basis(fwd, deg_to_rad(-25.0)) * b
	global_transform = Transform3D(b, pos)
	if knife and is_instance_valid(knife):
		PartScript.sync_frozen(knife)
