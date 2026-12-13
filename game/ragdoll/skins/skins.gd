extends RefCounted
## Dummy skins: same ragdoll / physics / gore, different look + extras.
##   thepa - Roblox R6 avatar (tools/blender/thepa.py), one mesh per bone in dummy rest space
##   len   - blocky guy with his face on the head, joints behind both ears, one in his hand,
##           green blood, a cannabis-leaf aura, smokes and coughs now and then

const LP := preload("res://game/core/lowpoly.gd")
const THEPA := preload("res://game/ragdoll/skins/thepa.glb")
const LEN_FACE := preload("res://game/ragdoll/skins/len_face.png")
const LEAF := preload("res://game/textures/cannabis_leaf.png")
const SMOKE := preload("res://game/textures/smoke.png")
const LenBehavior := preload("res://game/ragdoll/skins/len_behavior.gd")

const SKIN := Color(0.86, 0.66, 0.55)
const JACKET := Color(0.17, 0.18, 0.19)
const HOOD := Color(0.06, 0.06, 0.07)
const JEANS := Color(0.14, 0.17, 0.24)
const SHOE := Color(0.05, 0.05, 0.05)
const HAIR := Color(0.13, 0.09, 0.06)
const LEN_COLORS := {
	"head": SKIN, "neck": HOOD, "chest": JACKET, "belly": JACKET, "pelvis": JEANS,
	"upper_arm_l": JACKET, "lower_arm_l": JACKET, "hand_l": SKIN,
	"upper_arm_r": JACKET, "lower_arm_r": JACKET, "hand_r": SKIN,
	"thigh_l": JEANS, "shin_l": JEANS, "foot_l": SHOE, "thigh_r": JEANS, "shin_r": JEANS, "foot_r": SHOE,
}

static var _thepa := {}
static var _mat: StandardMaterial3D

static func _vc_mat() -> StandardMaterial3D:
	if _mat == null:
		_mat = LP.material(0.8)
	return _mat

static func part_mesh(skin: String, part: String, size, shape: String) -> Mesh:
	match skin:
		"thepa":
			if _thepa.is_empty():
				var inst := THEPA.instantiate()
				for c in inst.find_children("*", "MeshInstance3D", true, false):
					_thepa[String(c.name)] = c.mesh
				inst.free()
			return _thepa.get(part)
		"len":
			var col: Color = LEN_COLORS.get(part, JACKET)
			var st := LP.begin()
			if shape == "box":
				LP.block(st, Transform3D(), size, col, 0.28)
				if part == "head":
					# hair: short, dark, on top and the back
					LP.block(st, Transform3D(Basis(), Vector3(0, 0.105, -0.01)), Vector3(0.2, 0.035, 0.215), HAIR, 0.3)
					LP.block(st, Transform3D(Basis(), Vector3(0, 0.03, -0.1)), Vector3(0.195, 0.15, 0.03), HAIR, 0.3)
				elif part == "chest":
					# hoodie collar + zipper
					LP.block(st, Transform3D(Basis(), Vector3(0, 0.115, 0.02)), Vector3(0.2, 0.04, 0.16), HOOD, 0.3)
					LP.block(st, Transform3D(Basis(), Vector3(0, -0.01, 0.111)), Vector3(0.006, 0.24, 0.004), Color(0.08, 0.08, 0.08), 0.0)
			else:
				var h: float = size.y
				var r: float = size.x
				LP.prism(st, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, h * 0.5, 0)), 6, h, Vector2(r, r), Vector2(r * 0.9, r * 0.9), col, PI / 6.0)
			return LP.finish(st, _vc_mat())
	return null

static func part_offset(skin: String, center: Vector3) -> Vector3:
	return -center if skin == "thepa" else Vector3.ZERO

static func add_extras(d: Node3D) -> void:
	var head: RigidBody3D = d.bones["head"]
	var lbl := Label3D.new()
	lbl.text = "Len" if d.skin == "len" else "Thepa"
	lbl.font_size = 48
	lbl.pixel_size = 0.0025
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.outline_size = 10
	lbl.modulate = Color(0.55, 1.0, 0.45) if d.skin == "len" else Color(1.0, 0.85, 0.4)
	lbl.position = Vector3(0, 0.26, 0)
	head.add_child(lbl)
	if d.skin != "len":
		return
	d.green_blood = true
	# face: his photo on the front of the head
	var face := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.19, 0.19)
	face.mesh = q
	var fm := StandardMaterial3D.new()
	fm.albedo_texture = LEN_FACE
	fm.roughness = 0.8
	face.material_override = fm
	face.position = Vector3(0, 0.01, 0.1115)
	head.add_child(face)
	# joints tucked behind both ears, pointing back and up
	for s in [-1.0, 1.0]:
		head.add_child(_joint_mesh(Transform3D(Basis(Vector3.UP, 0.25 * s) * Basis(Vector3.RIGHT, 0.5), Vector3(0.102 * s, 0.045, -0.01)), 0.075, false))
	# one lit in the right hand
	var hand: RigidBody3D = d.bones["hand_r"]
	var lit := _joint_mesh(Transform3D(Basis(Vector3.RIGHT, -0.3), Vector3(0.0, -0.035, 0.05)), 0.07, true)
	hand.add_child(lit)
	var smoke := _smoke(4, 2.4)
	smoke.position = Vector3(0, 0, -0.07)
	lit.add_child(smoke)
	smoke.emitting = true
	# cannabis-leaf aura
	var aura := Node3D.new()
	aura.name = "LeafAura"
	aura.top_level = true
	d.add_child(aura)
	for i in 7:
		var sp := Sprite3D.new()
		sp.texture = LEAF
		sp.pixel_size = 0.0011 + 0.0003 * (i % 3)
		sp.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		sp.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
		sp.modulate = Color(1, 1, 1, 0.9)
		aura.add_child(sp)
	var beh := LenBehavior.new()
	beh.dummy = d
	beh.aura = aura
	beh.puff = _smoke(14, 1.8)
	beh.puff.one_shot = true
	beh.puff.emitting = false
	head.add_child(beh.puff)
	beh.puff.position = Vector3(0, -0.06, 0.14)
	d.add_child(beh)

static func _joint_mesh(xf: Transform3D, length: float, lit: bool) -> MeshInstance3D:
	# cone-ish rolled paper: thin end at the mouth / ear (+Z), fat burning end at -Z
	var st := LP.begin()
	LP.prism(st, Transform3D(), 8, length, Vector2(0.0035, 0.0035), Vector2(0.006, 0.006), Color(0.93, 0.92, 0.86), 0.0)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, -length)), 8, 0.006, Vector2(0.006, 0.006), Vector2(0.0058, 0.0058),
		Color(1.0, 0.35, 0.05) if lit else Color(0.35, 0.25, 0.12), 0.0)
	var mi := MeshInstance3D.new()
	mi.mesh = LP.finish(st, _vc_mat())
	mi.transform = xf * Transform3D(Basis(), Vector3(0, 0, length * 0.5))
	if lit:
		var ember := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.0055
		sm.height = 0.011
		sm.radial_segments = 6
		sm.rings = 3
		ember.mesh = sm
		var em := StandardMaterial3D.new()
		em.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		em.albedo_color = Color(1.0, 0.45, 0.1)
		ember.material_override = em
		ember.position = Vector3(0, 0, -length - 0.004)
		mi.add_child(ember)
	return mi

static func _smoke(amount: int, life: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.local_coords = false
	var q := QuadMesh.new()
	q.size = Vector2(0.06, 0.06)
	var m := StandardMaterial3D.new()
	m.albedo_texture = SMOKE
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material = m
	p.mesh = q
	p.direction = Vector3(0, 1, 0)
	p.spread = 25.0
	p.gravity = Vector3(0, 0.12, 0)
	p.initial_velocity_min = 0.03
	p.initial_velocity_max = 0.09
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.0
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.4))
	sc.add_point(Vector2(1, 2.6))
	p.scale_amount_curve = sc
	var g := Gradient.new()
	g.set_color(0, Color(0.85, 0.85, 0.85, 0.55))
	g.set_color(1, Color(0.8, 0.8, 0.8, 0.0))
	p.color_ramp = g
	return p
