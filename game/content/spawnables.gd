extends RefCounted
## Everything the wrist menu (and the scene setup) can spawn. New guns / props / ragdolls
## get their own folder under res://game/ and one entry here.

const Dummy := preload("res://game/ragdoll/dummy.gd")
const Remington := preload("res://game/weapons/remington700/remington.gd")
const RoundScript := preload("res://game/weapons/round.gd")
const Part := preload("res://game/weapons/parts/part.gd")
const M4 := preload("res://game/weapons/m4/m4.gd")
const Knife := preload("res://game/weapons/knife/knife.gd")
const Shotgun := preload("res://game/weapons/shotgun/shotgun.gd")
const SpawnGun := preload("res://game/weapons/spawngun/spawngun.gd")
const Pistol := preload("res://game/weapons/pistol/pistol.gd")
## every removable part kind (scope/suppressor/bipod/laser fit the Remington; all but the bipod fit the M4)
const PARTS := ["scope", "suppressor", "bipod", "laser", "flash_hider", "barrel_10", "barrel_14", "barrel_20",
	"mag", "bcg", "charging_handle", "pmag"]

static func spawn(id: String, parent: Node3D, xf: Transform3D) -> Node3D:
	match id:
		"dummy", "len", "thepa":
			var d: Node3D = Dummy.new()
			if id != "dummy":
				d.skin = id
				d.name = id.capitalize()
			d.transform = xf
			parent.add_child(d)
			return d
		"remington":
			var g: RigidBody3D = Remington.new()
			parent.add_child(g)
			g.global_transform = xf
			return g
		"round", "round556", "shell12", "round9":
			var r: RigidBody3D = RoundScript.new()
			if id == "round556":
				r.caliber = "556"
			elif id == "round9":
				r.caliber = "9mm"
			elif id == "shell12":
				r.caliber = "12ga"
			parent.add_child(r)
			r.global_transform = xf
			return r
		"m4":
			var m: RigidBody3D = M4.new()
			parent.add_child(m)
			m.global_transform = xf
			m.assemble_default(func(k: String): return spawn(k, parent, xf))
			return m
		"pistol":
			var ps: RigidBody3D = Pistol.new()
			parent.add_child(ps)
			ps.global_transform = xf
			var pm = spawn("pmag", parent, xf)
			if pm:
				pm.seat_on(ps, "mag")
			return ps
		"spawngun":
			var spg: RigidBody3D = SpawnGun.new()
			parent.add_child(spg)
			spg.global_transform = xf
			return spg
		"shotgun":
			var sg: RigidBody3D = Shotgun.new()
			parent.add_child(sg)
			sg.global_transform = xf
			return sg
		"knife":
			var k: RigidBody3D = Knife.new()
			parent.add_child(k)
			k.global_transform = xf
			return k
	if id in PARTS:
		var a: RigidBody3D = Part.new()
		a.kind = id
		parent.add_child(a)
		a.global_transform = xf
		return a
	push_warning("unknown spawnable " + id)
	return null

## A row of loose rounds lying on a surface, pointing sideways.
static func spawn_round_row(parent: Node3D, center: Vector3, yaw: float, count := 10, id := "round") -> void:
	var basis := Basis(Vector3.UP, yaw)
	var gap := 0.017 if id in ["round556", "round9"] else (0.03 if id == "shell12" else 0.022)
	for i in count:
		var off := Basis(Vector3.UP, yaw) * Vector3((i - (count - 1) * 0.5) * gap, 0.0115 if id == "shell12" else 0.0065, 0)
		spawn(id, parent, Transform3D(basis, center + off))

## Spare M4 parts laid out: the two other barrels, a flash hider and two loaded mags.
static func spawn_m4_parts(parent: Node3D, center: Vector3, yaw: float) -> void:
	var b := Basis(Vector3.UP, yaw)
	var lay := [["barrel_10", Vector3(-0.32, 0.03, 0.0)], ["barrel_20", Vector3(0.12, 0.03, 0.0)],
		["flash_hider", Vector3(0.45, 0.02, 0.0)], ["mag", Vector3(0.58, 0.02, 0.0)], ["mag", Vector3(0.66, 0.02, 0.0)]]
	for it in lay:
		var rot := b * Basis(Vector3.UP, PI * 0.5) if String(it[0]).begins_with("barrel") else b
		if it[0] == "mag":
			rot = b * Basis(Vector3.RIGHT, PI * 0.5)
		spawn(it[0], parent, Transform3D(rot, center + b * it[1]))

## Suppressor, bipod and laser laid out in a row (scope comes on the rifle).
static func spawn_attachment_row(parent: Node3D, center: Vector3, yaw: float, with_scope := false) -> void:
	var kinds := ["suppressor", "bipod", "laser"]
	if with_scope:
		kinds.push_front("scope")
	var b := Basis(Vector3.UP, yaw)
	for i in kinds.size():
		var off := b * Vector3((i - (kinds.size() - 1) * 0.5) * 0.16, 0.03, 0)
		spawn(kinds[i], parent, Transform3D(b, center + off))
