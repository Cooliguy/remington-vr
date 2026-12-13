extends RefCounted
## Everything the wrist menu (and the scene setup) can spawn. New guns / props / ragdolls
## get their own folder under res://game/ and one entry here.

const Dummy := preload("res://game/ragdoll/dummy.gd")
const Remington := preload("res://game/weapons/remington700/remington.gd")
const RoundScript := preload("res://game/weapons/round.gd")
const Attachment := preload("res://game/weapons/attachments/attachment.gd")
const ATTACHMENTS := ["scope", "suppressor", "bipod", "laser"]

static func spawn(id: String, parent: Node3D, xf: Transform3D) -> Node3D:
	match id:
		"dummy":
			var d: Node3D = Dummy.new()
			d.transform = xf
			parent.add_child(d)
			return d
		"remington":
			var g: RigidBody3D = Remington.new()
			parent.add_child(g)
			g.global_transform = xf
			return g
		"round":
			var r: RigidBody3D = RoundScript.new()
			parent.add_child(r)
			r.global_transform = xf
			return r
	if id in ATTACHMENTS:
		var a: RigidBody3D = Attachment.new()
		a.kind = id
		parent.add_child(a)
		a.global_transform = xf
		return a
	push_warning("unknown spawnable " + id)
	return null

## A row of loose rounds lying on a surface, pointing sideways.
static func spawn_round_row(parent: Node3D, center: Vector3, yaw: float, count := 10) -> void:
	var basis := Basis(Vector3.UP, yaw)
	for i in count:
		var off := Basis(Vector3.UP, yaw) * Vector3((i - (count - 1) * 0.5) * 0.022, 0.0065, 0)
		spawn("round", parent, Transform3D(basis, center + off))

## Suppressor, bipod and laser laid out in a row (scope comes on the rifle).
static func spawn_attachment_row(parent: Node3D, center: Vector3, yaw: float, with_scope := false) -> void:
	var kinds := ["suppressor", "bipod", "laser"]
	if with_scope:
		kinds.push_front("scope")
	var b := Basis(Vector3.UP, yaw)
	for i in kinds.size():
		var off := b * Vector3((i - (kinds.size() - 1) * 0.5) * 0.16, 0.03, 0)
		spawn(kinds[i], parent, Transform3D(b, center + off))
