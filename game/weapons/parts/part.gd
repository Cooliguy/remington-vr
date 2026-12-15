extends RigidBody3D
## A removable gun part: scope | laser | bipod | suppressor | flash_hider | barrel_10 | barrel_14 |
## barrel_20 | mag | bcg | charging_handle. Set `kind` before adding to the tree.
##
## Loose: a normal physics prop. Mounted: a frozen child of its host (a gun, the M4's upper receiver,
## or a barrel), placed by its mount's `progress`:
##   thread  - twist it (righty-tighty) to screw it in; unscrew fully, then pull to take it off
##   rail    - slides on from the rail's end, rides along the rail; trigger flips the lock lever
##   well    - magazine: push up until it latches; the gun's mag release drops it out
##   slot    - internal parts (bolt carrier, charging handle) that slide in/out along the receiver
## Progress 0 = fully seated, 1 = at the entry point. The local origin is the part's mount anchor.
##
## A part can be a host itself (barrels carry a "muzzle" thread for flash hiders / suppressors).

const LP := preload("res://game/core/lowpoly.gd")
const M4_MODEL := preload("res://game/weapons/m4/m4.glb")
const PISTOL_MODEL := preload("res://game/weapons/pistol/pistol.glb")
const MAG_SPECS := {
	"mag": {"cap": 30, "caliber": "556"},
	"pmag": {"cap": 7, "caliber": "9mm"},   # 1911 .45 ACP single stack (key kept)
}

const BLACK := Color(0.07, 0.07, 0.08)
const DARK := Color(0.13, 0.13, 0.14)
const METAL := Color(0.3, 0.31, 0.33)
const SCOPE_FOV := [8.0, 4.5, 2.4]
const SCOPE_NAMES := ["3x", "6x", "12x"]
const SUPPRESSOR_LEN := 0.17
const PULL_OFF := 0.035              # pull this far past the end to take a part off
const BARRELS := {
	"barrel_10": {"node": "Barrel_10", "length": 0.267, "fsb": -0.19, "hg_end": -0.168, "velocity": 760.0, "name": "10.5\""},
	"barrel_14": {"node": "Barrel_14", "length": 0.368, "fsb": -0.19, "hg_end": -0.168, "velocity": 880.0, "name": "14.5\""},
	"barrel_20": {"node": "Barrel_20", "length": 0.508, "fsb": -0.33, "hg_end": -0.305, "velocity": 960.0, "name": "20\""},
}

static var _m4_meshes := {}

var kind := "scope"
var host: Node3D = null          # node we're mounted on (null = loose)
var mount_name := ""
var progress := 1.0
var locked := false              # rail lock lever / mag latch
var mode := 0
var held_by: Node = null         # hand holding it loose
var adjusting_hand: Node = null  # hand working it while mounted
var no_attach_until := 0
var _rearmed := true   # barrels: must be pulled 20 cm clear of the gun before the forgiving catch works again
var rounds := 30                 # magazines
var mounts := {}                 # when this part is itself a host (barrels)

var _grab: Area3D
var _label: Label3D
var _label_t := 0.0
var _grab_center := Vector3.ZERO
var _grab_ref := 0.0
var _pull_ref := 0.0
var _last_ang := 0.0
var _slide_v := 0.0
var _lever: Node3D
var _mag_round: Node3D
var _witness: Array[MeshInstance3D] = []
# scope
var _vp: SubViewport
var _scope_cam: Camera3D
var _scope_cam_anchor: Node3D
# laser
var _beam: MeshInstance3D
var _dot: MeshInstance3D
var _emitter := Vector3.ZERO
# bipod
var _legs: Array[Node3D] = []
var _leg_t := 0.0

# ------------------------------------------------------------------ setup

func _ready() -> void:
	add_to_group("parts")
	add_to_group("attachments")
	set_meta("attachment", kind)
	set_meta("part", kind)
	continuous_cd = true
	angular_damp = 0.4
	if host == null:
		collision_layer = 2
		collision_mask = 1 | 2 | 4
	match kind:
		"scope": _build_scope()
		"suppressor": _build_suppressor()
		"bipod": _build_bipod()
		"laser": _build_laser()
		"flash_hider": _build_glb("FlashHider", 0.12)
		"bcg": _build_glb("BCG", 0.33)
		"charging_handle": _build_glb("ChargingHandle", 0.06)
		"mag":
			_build_glb("Magazine", 0.13 + 0.012 * rounds)
			_mag_round = _glb_mesh_instance("MagRound", Vector3(0, -0.0105, 0.05) - Vector3(0, -0.014, 0.05))
			add_child(_mag_round)
		"pmag":
			rounds = mini(rounds, 7)
			_build_glb("PMag", 0.07 + 0.021 * rounds)
			_mag_round = _glb_mesh_instance("PMagRound", Vector3.ZERO)
			add_child(_mag_round)
			# brass showing in the witness holes (3..7 rounds)
			for k in 5:
				var w := _glb_mesh_instance("PMagWit%d" % k, Vector3.ZERO)
				if w.mesh:
					add_child(w)
					_witness.append(w)
		_:
			if BARRELS.has(kind):
				var bd: Dictionary = BARRELS[kind]
				_build_glb(bd.node, 0.55 + bd.length)
				add_to_group("mount_hosts")
				mounts["muzzle"] = {"type": "thread", "xf": Transform3D(Basis(), Vector3(0, 0, -bd.length)), "axis": Vector3(0, 0, -1),
					"travel": 0.012, "turns": 2.0, "accepts": ["flash_hider", "suppressor"], "item": null}
	mass = {"scope": 0.6, "suppressor": 0.45, "bipod": 0.35, "laser": 0.15, "flash_hider": 0.07}.get(kind, mass)
	if mass <= 0.0:
		mass = 0.3
	_add_aabb_shape()
	_grab = Area3D.new()
	_grab.collision_layer = 64
	_grab.collision_mask = 0
	_grab.monitoring = false
	_grab.monitorable = host != null
	_grab.set_meta("grab_point", "part")
	_grab.set_meta("owner", self)
	_grab.set_meta("priority", 0.01)
	var gs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.04
	gs.shape = sph
	gs.position = _grab_center
	_grab.add_child(gs)
	add_child(_grab)
	_label = Label3D.new()
	_label.font_size = 40
	_label.pixel_size = 0.0006
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.modulate = Color(1, 0.6, 0.2)
	_label.outline_size = 6
	_label.position = _grab_center + Vector3(0, 0.06, 0)
	_label.visible = false
	add_child(_label)
	_update_mag_visual()

func _build_glb(node_name: String, p_mass: float) -> void:
	mass = p_mass
	var mi := _glb_mesh_instance(node_name, Vector3.ZERO)
	add_child(mi)
	var aabb := mi.mesh.get_aabb()
	_grab_center = aabb.get_center()
	if BARRELS.has(kind):
		# grab barrels around the front sight / forward of the handguard (the rear half is the fore-grip)
		_grab_center = Vector3(0, 0.01, BARRELS[kind].fsb - 0.01)
	elif kind == "charging_handle":
		_grab_center = Vector3(0, 0, 0.005)
	elif kind == "bcg":
		_grab_center = Vector3(0, -0.004, 0.02)

static func m4_mesh(node_name: String) -> Mesh:
	if _m4_meshes.is_empty():
		for model in [M4_MODEL, PISTOL_MODEL]:
			var inst: Node = model.instantiate()
			for c in inst.find_children("*", "MeshInstance3D", true, false):
				_m4_meshes[c.name] = c.mesh
			for c in inst.find_children("*", "Node3D", true, false):
				# glTF can wrap a mesh in a named node: use the node's name too
				for cc in c.get_children():
					if cc is MeshInstance3D and not _m4_meshes.has(c.name):
						_m4_meshes[c.name] = cc.mesh
			inst.free()
	return _m4_meshes.get(node_name)

func is_mag() -> bool:
	return MAG_SPECS.has(kind)

func mag_cap() -> int:
	return int(MAG_SPECS.get(kind, {"cap": 30}).cap)

func _glb_mesh_instance(node_name: String, offset: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m4_mesh(node_name)
	mi.position = offset
	return mi

func _add_aabb_shape() -> void:
	var aabb := AABB()
	var first := true
	for c in get_children():
		if c is MeshInstance3D and c.mesh:
			var a: AABB = c.transform * c.mesh.get_aabb()
			aabb = a if first else aabb.merge(a)
			first = false
	if first:
		return
	if _grab_center == Vector3.ZERO:
		_grab_center = aabb.get_center()
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = aabb.size.max(Vector3.ONE * 0.012)
	cs.shape = b
	cs.position = aabb.get_center()
	add_child(cs)

func _mesh(st: SurfaceTool, parent: Node3D = self, rough := 0.45) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = LP.finish(st, LP.material(rough))
	parent.add_child(mi)
	return mi

func _build_lever(pos: Vector3) -> void:
	# rail clamp lock lever: flips down along the side when locked
	_lever = Node3D.new()
	_lever.position = pos
	add_child(_lever)
	var st := LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(0.0, -0.008, 0.0)), Vector3(0.004, 0.016, 0.008), Color(0.55, 0.12, 0.08), 0.3)
	_mesh(st, _lever)
	_apply_lever()

func _apply_lever() -> void:
	if _lever:
		_lever.rotation = Vector3(0, 0, 0.0 if locked else -1.2)

func _build_scope() -> void:
	var st := LP.begin()
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, 0.145)), 12, 0.07, Vector2(0.019, 0.019), Vector2(0.0145, 0.0145), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, 0.075)), 12, 0.19, Vector2(0.0127, 0.0127), Vector2(0.0127, 0.0127), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, -0.115)), 12, 0.07, Vector2(0.0135, 0.0135), Vector2(0.022, 0.022), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0.0128, 0.03)), 6, 0.035, Vector2(0.004, 0.004), Vector2(0.004, 0.004), BLACK)
	LP.prism(st, Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(0.0128, 0, 0.03)), 6, 0.008, Vector2(0.006, 0.006), Vector2(0.006, 0.006), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, 0.13)), 12, 0.012, Vector2(0.0195, 0.0195), Vector2(0.0195, 0.0195), DARK)
	for z in [0.105, -0.065]:
		LP.block(st, Transform3D(Basis(), Vector3(0, -0.004, z)), Vector3(0.032, 0.036, 0.016), DARK, 0.3)
		LP.block(st, Transform3D(Basis(), Vector3(0, -0.026, z)), Vector3(0.02, 0.012, 0.018), DARK, 0.2)
	_mesh(st)
	_build_lever(Vector3(0.017, -0.024, 0.105))
	_vp = SubViewport.new()
	_vp.size = Vector2i(384, 384)
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_scope_cam = Camera3D.new()
	_scope_cam.fov = SCOPE_FOV[0]
	_scope_cam.near = 0.05
	_scope_cam.far = 500.0
	_vp.add_child(_scope_cam)
	_scope_cam_anchor = Node3D.new()
	_scope_cam_anchor.position = Vector3(0, 0, -0.19)
	add_child(_scope_cam_anchor)
	var lens := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.03, 0.03)
	lens.mesh = q
	lens.position = Vector3(0, 0, 0.1455)
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, cull_back;
uniform sampler2D view : source_color, filter_linear;
void fragment() {
	vec2 c = UV - 0.5;
	float r = length(c);
	vec3 col = texture(view, UV).rgb;
	float line = 0.0025;
	float cross = (abs(c.x) < line && r < 0.45) || (abs(c.y) < line && r < 0.45) ? 1.0 : 0.0;
	float thick = (abs(c.x) < 0.007 && abs(c.y) > 0.17 && r < 0.5) || (abs(c.y) < 0.007 && abs(c.x) > 0.17 && r < 0.5) ? 1.0 : 0.0;
	col = mix(col, vec3(0.0), max(cross, thick));
	col *= smoothstep(0.5, 0.42, r);
	ALBEDO = col;
}
"""
	sm.shader = sh
	sm.set_shader_parameter("view", _vp.get_texture())
	lens.material_override = sm
	add_child(lens)

func _build_suppressor() -> void:
	var st := LP.begin()
	LP.prism(st, Transform3D(), 10, 0.025, Vector2(0.012, 0.012), Vector2(0.019, 0.019), METAL)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, -0.025)), 10, SUPPRESSOR_LEN - 0.035, Vector2(0.019, 0.019), Vector2(0.019, 0.019), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, -SUPPRESSOR_LEN + 0.01)), 10, 0.01, Vector2(0.019, 0.019), Vector2(0.015, 0.015), METAL)
	for k in 4:
		LP.prism(st, Transform3D(Basis(), Vector3(0, 0, -0.05 - k * 0.025)), 10, 0.004, Vector2(0.0195, 0.0195), Vector2(0.0195, 0.0195), DARK)
	_mesh(st, self, 0.35)

func _build_bipod() -> void:
	var st := LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(0, -0.01, 0)), Vector3(0.045, 0.02, 0.05), DARK, 0.3)
	LP.block(st, Transform3D(Basis(), Vector3(0, 0.002, 0)), Vector3(0.03, 0.008, 0.045), METAL, 0.2)
	_mesh(st)
	for s in [-1.0, 1.0]:
		var piv := Node3D.new()
		piv.position = Vector3(0.016 * s, -0.018, 0)
		add_child(piv)
		var ls := LP.begin()
		LP.prism(ls, Transform3D(), 6, 0.13, Vector2(0.006, 0.006), Vector2(0.006, 0.006), METAL)
		LP.prism(ls, Transform3D(Basis(), Vector3(0, 0, -0.13)), 6, 0.1, Vector2(0.0045, 0.0045), Vector2(0.0045, 0.0045), BLACK)
		LP.block(ls, Transform3D(Basis(), Vector3(0, 0, -0.232)), Vector3(0.016, 0.016, 0.012), DARK, 0.4)
		_mesh(ls, piv)
		piv.set_meta("side", s)
		_legs.append(piv)
	_build_lever(Vector3(0.024, -0.01, 0.01))
	_grab_center = Vector3(0, -0.012, 0)
	_apply_bipod()

func _build_laser() -> void:
	var st := LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(0.004, 0, 0)), Vector3(0.008, 0.02, 0.03), DARK, 0.2)
	LP.block(st, Transform3D(Basis(), Vector3(0.018, 0, -0.005)), Vector3(0.022, 0.026, 0.07), BLACK, 0.3)
	LP.prism(st, Transform3D(Basis(), Vector3(0.018, 0.004, -0.04)), 8, 0.006, Vector2(0.006, 0.006), Vector2(0.006, 0.006), METAL)
	LP.block(st, Transform3D(Basis(), Vector3(0.018, 0.015, 0.012)), Vector3(0.008, 0.005, 0.01), Color(0.6, 0.1, 0.08), 0.2)
	_mesh(st)
	_build_lever(Vector3(0.004, -0.012, 0.012))
	_grab_center = Vector3(0.012, 0, 0)
	_emitter = Vector3(0.018, 0.004, -0.047)
	_beam = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.0018, 0.0018, 1.0)
	_beam.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.1, 0.05, 0.35)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_beam.material_override = mat
	_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_beam.top_level = true
	_beam.visible = false
	add_child(_beam)
	_dot = MeshInstance3D.new()
	var sp := SphereMesh.new()
	sp.radius = 0.006
	sp.height = 0.012
	_dot.mesh = sp
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.albedo_color = Color(1.0, 0.15, 0.1)
	_dot.material_override = dm
	_dot.top_level = true
	_dot.visible = false
	add_child(_dot)

# ------------------------------------------------------------------ info

func is_barrel() -> bool:
	return BARRELS.has(kind)

func barrel_info() -> Dictionary:
	return BARRELS.get(kind, {})

func muzzle_item():
	if not mounts.has("muzzle"):
		return null
	var it = mounts["muzzle"].item
	return it if is_instance_valid(it) else null

func mount() -> Dictionary:
	if host == null or not ("mounts" in host):
		return {}
	return host.mounts.get(mount_name, {})

func is_seated() -> bool:
	return host != null and progress <= 0.001

## The physics body this part ultimately belongs to (the gun it's on, or itself when loose).
func get_gun() -> PhysicsBody3D:
	if host == null:
		return self
	if host.has_method("get_gun"):
		return host.get_gun()
	return host as PhysicsBody3D

func grab_global() -> Vector3:
	return global_transform * _grab_center

func bipod_deployed() -> bool:
	return kind == "bipod" and mode == 1

func _flash_label(t: String) -> void:
	_label.text = t
	_label.visible = true
	_label_t = 1.2

func _sfx(id: String, vol := -8.0, pitch := 1.0) -> void:
	if not is_inside_tree():
		return
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play(id, global_position, vol, pitch)

# ------------------------------------------------------------------ mount maths (shared by all hosts)

static func mount_pose(m: Dictionary, p: float) -> Transform3D:
	var xf: Transform3D = m.xf
	var axis: Vector3 = m.axis
	var off := axis * p * float(m.travel)
	if m.type == "thread":
		return Transform3D(Basis(axis, p * float(m.get("turns", 1.0)) * TAU) * xf.basis, xf.origin + off)
	return Transform3D(xf.basis, xf.origin + off)

## Is this loose part lined up with the entry point of mount `m` on `h`?
func _lines_up(h: Node3D, m: Dictionary) -> bool:
	var entry: Transform3D = h.global_transform * mount_pose(m, 1.0)
	var fwd_e: Vector3 = (-entry.basis.z).normalized()
	if kind.begins_with("barrel"):
		# barrels: forgiving - the rear end just has to be roughly on the bore line in front of the
		# receiver (up to 15 cm out, 4.5 cm off-centre), pointing roughly the same way
		var dv := global_position - entry.origin
		if not _rearmed:
			if dv.length() > 0.2:
				_rearmed = true
			return false
		var along := dv.dot(fwd_e)
		var lateral := (dv - fwd_e * along).length()
		if along < -0.03 or along > 0.15 or lateral > 0.045:
			return false
		return (-global_transform.basis.z).normalized().dot(fwd_e) > 0.7
	if global_position.distance_to(entry.origin) > 0.05:
		return false
	if (-global_transform.basis.z).normalized().dot(fwd_e) < 0.8:
		return false
	if m.type != "thread" and global_transform.basis.y.normalized().dot(entry.basis.y.normalized()) < 0.55:
		return false
	return true

# ------------------------------------------------------------------ mounting

func attach_to(p_host: Node3D, p_mount: String, p_progress := 1.0) -> void:
	if held_by != null and is_instance_valid(held_by) and held_by.has_method("haptic"):
		held_by.haptic(0.45, 0.03, 140.0)
	host = p_host
	mount_name = p_mount
	progress = p_progress
	locked = false
	_apply_lever()
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	collision_layer = 0
	collision_mask = 0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	host.mounts[mount_name].item = self
	if get_parent() != host:
		if get_parent():
			get_parent().remove_child(self)
		host.add_child(self)
	_place()
	if _grab:
		_grab.monitorable = true
	if host.has_method("on_mount_changed"):
		host.on_mount_changed(mount_name)
	_sfx("load", -8.0, 0.8)

## Put on fully seated + locked (used when spawning complete guns).
func seat_on(p_host: Node3D, p_mount: String) -> void:
	attach_to(p_host, p_mount, 0.0)
	var m := mount()
	if m.type in ["rail", "well"]:
		locked = true
		_apply_lever()
	if host.has_method("on_mount_moved"):
		host.on_mount_moved(mount_name, self)

func _place() -> void:
	var m := mount()
	if m.is_empty():
		return
	transform = mount_pose(m, progress)

func detach() -> void:
	if host == null:
		return
	var h := host
	var gun := get_gun()
	var xf := global_transform
	var world := gun.get_parent() if gun != self else get_parent()
	h.mounts[mount_name].item = null
	var old_mount := mount_name
	host = null
	mount_name = ""
	h.remove_child(self)
	world.add_child(self)
	global_transform = xf
	freeze = false
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	if gun is RigidBody3D and gun != self:
		linear_velocity = gun.linear_velocity
	locked = false
	_apply_lever()
	_grab.monitorable = false
	no_attach_until = Time.get_ticks_msec() + 700
	_rearmed = false
	if h.has_method("on_mount_changed"):
		h.on_mount_changed(old_mount)
	_sfx("bolt_up", -8.0, 1.3)

## Called every physics frame while the part is loose and held: snap onto a matching mount.
func _try_mount() -> void:
	if held_by == null or Time.get_ticks_msec() < no_attach_until:
		return
	for h in get_tree().get_nodes_in_group("mount_hosts"):
		if h == self or not is_instance_valid(h) or _is_ancestor_of_node(h):
			continue
		for n in h.mounts:
			var m: Dictionary = h.mounts[n]
			if m.item != null or not (kind in m.accepts):
				continue
			if h.has_method("mount_allowed") and not h.mount_allowed(n, self, false):
				continue
			if _lines_up(h, m):
				var hand = held_by
				hand.switch_to_mounted(self)
				attach_to(h, n, 1.0)
				begin_adjust(hand)
				return

func _is_ancestor_of_node(n: Node) -> bool:
	return is_ancestor_of(n)

# ------------------------------------------------------------------ hand API

func can_grab_point(_k: String, _hand: Node) -> bool:
	# a seated pistol mag lives inside the grip: the hand takes the gun, A drops the mag
	if kind == "pmag" and host != null and progress < 0.1:
		return false
	return host != null and adjusting_hand == null

func on_hand_grab(hand: Node, k: String) -> void:
	if k == "part":
		begin_adjust(hand)
	else:
		held_by = hand

func begin_adjust(hand: Node) -> void:
	adjusting_hand = hand
	held_by = null
	var ctrl: Transform3D = hand.ctrl_xform()
	var m := mount()
	if m.is_empty():
		return
	var proj := host.to_local(ctrl.origin).dot(m.axis)
	_grab_ref = proj - progress * float(m.travel)
	_pull_ref = proj
	_last_ang = _twist_angle(ctrl, m)
	_slide_v = 0.0

func on_hand_release(hand: Node, _k: String) -> void:
	if adjusting_hand == hand:
		adjusting_hand = null
		if host and host.has_method("on_part_released"):
			host.on_part_released(mount_name, self)
	if held_by == hand:
		held_by = null

func _twist_angle(ctrl: Transform3D, m: Dictionary) -> float:
	var axis: Vector3 = m.axis
	var hb: Basis = host.global_transform.basis.orthonormalized().inverse() * ctrl.basis.orthonormalized()
	var u := axis.cross(Vector3.UP)
	if u.length() < 0.1:
		u = axis.cross(Vector3.RIGHT)
	u = u.normalized()
	var v := axis.cross(u)
	var c := hb.y
	var cp := c - axis * c.dot(axis)
	if cp.length() < 0.3:
		c = hb.x
		cp = c - axis * c.dot(axis)
	return atan2(cp.dot(v), cp.dot(u))

## Work the part with the hand while it's mounted. Returns true when it comes off.
func drive_mounted(ctrl: Transform3D) -> bool:
	var m := mount()
	if m.is_empty():
		return true
	var travel: float = m.travel
	var proj := host.to_local(ctrl.origin).dot(m.axis)
	var lim := Vector2(0.0, 1.0)
	if host.has_method("mount_limit"):
		lim = host.mount_limit(mount_name, self)
	if m.type == "thread":
		var a := _twist_angle(ctrl, m)
		var d := wrapf(a - _last_ang, -PI, PI)
		_last_ang = a
		var before := progress
		# right-hand thread: clockwise seen from the muzzle end (= negative about the mount axis) tightens
		progress = clampf(progress + d / (float(m.turns) * TAU), lim.x, lim.y)
		if progress > 0.985 and lim.y >= 1.0:
			progress = 1.0     # last bit of thread: it's free, a little wiggle doesn't re-engage it
		if absf(progress - before) > 0.02:
			_sfx("load", -18.0, 2.0)
		if progress < 0.985:
			_pull_ref = proj
		elif proj - _pull_ref > PULL_OFF and _removal_ok():
			return true
	else:
		if locked:
			return false
		var p := (proj - _grab_ref) / travel
		if p > 1.0 + PULL_OFF / travel and lim.y >= 1.0 and _removal_ok():
			return true
		progress = clampf(p, lim.x, lim.y)
		if m.type == "well" and progress <= 0.02:
			progress = 0.0
			locked = true
			_sfx("m4_mag_in", -3.0)
	_place()
	if host.has_method("on_mount_moved"):
		host.on_mount_moved(mount_name, self)
	return false

func _removal_ok() -> bool:
	return not host.has_method("mount_allowed") or host.mount_allowed(mount_name, self, true)

## Trigger while working a mounted rail part = flip its lock lever.
func toggle_lock() -> void:
	var m := mount()
	if m.is_empty() or m.type != "rail":
		return
	locked = not locked
	_apply_lever()
	_flash_label("LOCKED" if locked else "UNLOCKED")
	_sfx("load", -6.0, 1.6 if locked else 1.2)

## B / Y while holding it = change its mode.
func cycle_mode() -> void:
	match kind:
		"scope":
			mode = (mode + 1) % SCOPE_FOV.size()
			_scope_cam.fov = SCOPE_FOV[mode]
			_flash_label(SCOPE_NAMES[mode])
		"laser":
			mode = 1 - mode
			_flash_label("LASER ON" if mode == 1 else "LASER OFF")
		"bipod":
			mode = 1 - mode
			_flash_label("BIPOD DOWN" if mode == 1 else "BIPOD UP")
			var g := get_gun()
			if g != self and g.has_method("update_bipod"):
				g.update_bipod()
		"mag", "pmag":
			_flash_label("%d ROUNDS" % rounds)
			return
		_:
			if is_barrel():
				_flash_label(BARRELS[kind].name + " BARREL")
			return
	_sfx("load", -10.0, 1.4)

func take_round() -> bool:
	if rounds <= 0:
		return false
	rounds -= 1
	_update_mag_visual()
	return true

func _update_mag_visual() -> void:
	if _mag_round:
		_mag_round.visible = rounds > 0
	for k in _witness.size():
		_witness[k].visible = rounds >= k + 3

# ------------------------------------------------------------------ per frame

func _apply_bipod() -> void:
	for piv in _legs:
		var s: float = piv.get_meta("side")
		piv.basis = Basis(Vector3.FORWARD, -0.26 * s * _leg_t) * Basis(Vector3.RIGHT, -PI * 0.5 * _leg_t)

func _process(delta: float) -> void:
	if _label_t > 0.0:
		_label_t -= delta
		if _label_t <= 0.0:
			_label.visible = false
	if kind == "bipod":
		var target := 1.0 if mode == 1 else 0.0
		if absf(_leg_t - target) > 0.001:
			_leg_t = move_toward(_leg_t, target, delta * 4.0)
			_apply_bipod()
	elif kind == "scope":
		var g := get_gun()
		var active: bool = held_by != null or (g != self and "grip_hand" in g and g.grip_hand != null)
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
		if active:
			_scope_cam.global_transform = _scope_cam_anchor.global_transform

## Frozen bodies riding on something that moves (mounted parts, a sheathed knife): push their
## transform and their grab spots' to the physics server, or physics keeps them where they were.
static func sync_frozen(b: CollisionObject3D) -> void:
	PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, b.global_transform)
	for c in b.get_children():
		if c is Area3D:
			PhysicsServer3D.area_set_transform((c as Area3D).get_rid(), (c as Area3D).global_transform)

func _physics_process(delta: float) -> void:
	if host != null and adjusting_hand == null:
		# keep the frozen body glued to the gun (physics can otherwise leave it hanging in the air)
		_place()
		sync_frozen(self)
	if host == null:
		_try_mount()
		if is_mag():
			_load_loose_rounds()
	elif adjusting_hand == null:
		_settle(delta)
	if kind == "laser":
		_update_laser()

## Unlocked rail parts / unlatched mags slide under gravity; charging handles spring forward.
func _settle(delta: float) -> void:
	var m := mount()
	if m.is_empty():
		return
	if host.has_method("settle_part") and host.settle_part(mount_name, self, delta):
		return
	if locked or m.type == "thread" or m.type == "slot":
		return
	var world_axis: Vector3 = (host.global_transform.basis * m.axis).normalized()
	var g := -9.81 * world_axis.y
	if m.type == "rail" and absf(g) < 4.0:
		_slide_v = 0.0
		return
	_slide_v += g * delta
	_slide_v *= 0.98
	progress += _slide_v * delta / float(m.travel)
	if progress < 0.0:
		progress = 0.0
		_slide_v = 0.0
		if m.type == "well":
			locked = true
			_sfx("m4_mag_in", -3.0)
	if progress > 1.0 + PULL_OFF / float(m.travel):
		var v := world_axis * _slide_v
		detach()
		linear_velocity += v
		return
	_place()
	if host.has_method("on_mount_moved"):
		host.on_mount_moved(mount_name, self)

func _update_laser() -> void:
	var on := mode == 1
	_beam.visible = on
	_dot.visible = false
	if not on:
		return
	var from := global_transform * _emitter
	var dir := -global_transform.basis.z.normalized()
	var to := from + dir * 60.0
	var q := PhysicsRayQueryParameters3D.create(from, to, 1 | 2 | 4)
	var ex: Array[RID] = [get_rid()]
	var g := get_gun()
	if g != self:
		ex.append(g.get_rid())
	q.exclude = ex
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		to = hit.position
		_dot.visible = true
		_dot.global_position = to - dir * 0.003
	var len := from.distance_to(to)
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	_beam.global_transform = Transform3D(Basis.looking_at(dir, up) * Basis.from_scale(Vector3(1, 1, len)), from + dir * len * 0.5)

# barrels as hosts --------------------------------------------------------------

func on_mount_changed(_n: String) -> void:
	var g := get_gun()
	if g != self and g.has_method("on_mount_changed"):
		g.on_mount_changed("muzzle")

## Loose magazine: push matching rounds (5.56 / 9mm) into its top one at a time.
var _load_cd := 0.0
func _load_loose_rounds() -> void:
	_load_cd = maxf(0.0, _load_cd - get_physics_process_delta_time())
	if _load_cd > 0.0 or rounds >= mag_cap():
		return
	var top := global_transform * (Vector3(0, 0.0, 0.05) if kind == "mag" else Vector3(0, 0.002, -0.004))
	var cal: String = MAG_SPECS[kind].caliber
	for r in get_tree().get_nodes_in_group("rounds"):
		if r.spent or r.caliber != cal or r.held_by == null:
			continue
		if r.global_position.distance_to(top) < 0.035:
			rounds += 1
			_update_mag_visual()
			_load_cd = 0.15
			_sfx("load", -10.0, 1.5)
			if r.held_by.has_method("force_drop"):
				r.held_by.force_drop()
			r.queue_free()
			_flash_label("%d" % rounds)
			return
