extends RigidBody3D
## A gun attachment: scope | suppressor | bipod | laser. Set `kind` before adding to the tree.
##
## Loose: a normal physics prop you can grab and throw.
## Apply: hold it near a matching slot on a gun -> it snaps on (gun.try_attach).
## Adjust: grab it while attached and slide it along its rail; press the trigger while holding
##         it to change its mode (scope zoom 3x/6x/12x, laser on/off, bipod legs up/down).
## Remove: while holding it, pull it away from the gun.
## Local origin = the point that sits on the gun's slot; -Z = towards the muzzle.

const LP := preload("res://game/core/lowpoly.gd")

const BLACK := Color(0.07, 0.07, 0.08)
const DARK := Color(0.13, 0.13, 0.14)
const METAL := Color(0.3, 0.31, 0.33)
const SCOPE_FOV := [8.0, 4.5, 2.4]       # ~3x / 6x / 12x
const SCOPE_NAMES := ["3x", "6x", "12x"]
const SUPPRESSOR_LEN := 0.17
const DETACH_DIST := 0.11                # pull this far off the rail to take it off

var kind := "scope"
var gun: RigidBody3D = null      # set while attached
var slot := ""
var slide := 0.0                 # offset along the slot rail (gun -Z/+Z)
var mode := 0
var held_by: Node = null
var adjusting_hand: Node = null
var no_attach_until := 0   # msec; stops it snapping straight back on after being pulled off

var _grab: Area3D
var _label: Label3D
var _label_t := 0.0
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

func _ready() -> void:
	add_to_group("attachments")
	set_meta("attachment", kind)
	mass = {"scope": 0.6, "suppressor": 0.45, "bipod": 0.35, "laser": 0.15}.get(kind, 0.3)
	continuous_cd = true
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	angular_damp = 0.4
	match kind:
		"scope": _build_scope()
		"suppressor": _build_suppressor()
		"bipod": _build_bipod()
		"laser": _build_laser()
	_grab = Area3D.new()
	_grab.collision_layer = 64
	_grab.collision_mask = 0
	_grab.monitoring = false
	_grab.monitorable = false
	_grab.set_meta("grab_point", "attachment")
	_grab.set_meta("owner", self)
	_grab.set_meta("priority", 0.035)
	var gs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.045
	gs.shape = sph
	gs.position = _grab_center()
	_grab.add_child(gs)
	add_child(_grab)
	_label = Label3D.new()
	_label.font_size = 40
	_label.pixel_size = 0.0006
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.modulate = Color(1, 0.6, 0.2)
	_label.outline_size = 6
	_label.position = _grab_center() + Vector3(0, 0.05, 0)
	_label.visible = false
	add_child(_label)

func _grab_center() -> Vector3:
	match kind:
		"suppressor": return Vector3(0, 0, -SUPPRESSOR_LEN * 0.5)
		"bipod": return Vector3(0, -0.015, 0)
		"laser": return Vector3(0.012, 0, 0)
	return Vector3.ZERO

func _add_box(size: Vector3, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	cs.shape = b
	cs.position = pos
	add_child(cs)

func _mesh(st: SurfaceTool, parent: Node3D = self, rough := 0.45) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = LP.finish(st, LP.material(rough))
	parent.add_child(mi)
	return mi

# ------------------------------------------------------------------ builders

func _build_scope() -> void:
	var st := LP.begin()
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, 0.145)), 12, 0.07, Vector2(0.019, 0.019), Vector2(0.0145, 0.0145), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, 0.075)), 12, 0.19, Vector2(0.0127, 0.0127), Vector2(0.0127, 0.0127), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, -0.115)), 12, 0.07, Vector2(0.0135, 0.0135), Vector2(0.022, 0.022), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0.0128, 0.03)), 6, 0.035, Vector2(0.004, 0.004), Vector2(0.004, 0.004), BLACK)
	LP.prism(st, Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(0.0128, 0, 0.03)), 6, 0.008, Vector2(0.006, 0.006), Vector2(0.006, 0.006), BLACK)
	LP.prism(st, Transform3D(Basis(), Vector3(0, 0, 0.13)), 12, 0.012, Vector2(0.0195, 0.0195), Vector2(0.0195, 0.0195), DARK)  # zoom ring
	for z in [0.105, -0.065]:
		LP.block(st, Transform3D(Basis(), Vector3(0, -0.004, z)), Vector3(0.032, 0.036, 0.016), DARK, 0.3)
		LP.block(st, Transform3D(Basis(), Vector3(0, -0.026, z)), Vector3(0.02, 0.012, 0.018), DARK, 0.2)
	_mesh(st)
	_add_box(Vector3(0.04, 0.05, 0.32), Vector3(0, -0.005, 0.0))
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
uniform float powered = 1.0;
void fragment() {
	vec2 c = UV - 0.5;
	float r = length(c);
	vec3 col = texture(view, UV).rgb * powered;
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
	_add_box(Vector3(0.038, 0.038, SUPPRESSOR_LEN), Vector3(0, 0, -SUPPRESSOR_LEN * 0.5))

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
		# leg points along -Z when folded (rotated down when deployed)
		LP.prism(ls, Transform3D(), 6, 0.13, Vector2(0.006, 0.006), Vector2(0.006, 0.006), METAL)
		LP.prism(ls, Transform3D(Basis(), Vector3(0, 0, -0.13)), 6, 0.1, Vector2(0.0045, 0.0045), Vector2(0.0045, 0.0045), BLACK)
		LP.block(ls, Transform3D(Basis(), Vector3(0, 0, -0.232)), Vector3(0.016, 0.016, 0.012), DARK, 0.4)
		_mesh(ls, piv)
		piv.set_meta("side", s)
		_legs.append(piv)
	_add_box(Vector3(0.045, 0.03, 0.06), Vector3(0, -0.01, 0))
	_add_box(Vector3(0.05, 0.016, 0.23), Vector3(0, -0.02, -0.12))
	_apply_bipod()

func _build_laser() -> void:
	var st := LP.begin()
	LP.block(st, Transform3D(Basis(), Vector3(0.004, 0, 0)), Vector3(0.008, 0.02, 0.03), DARK, 0.2)   # rail clamp
	LP.block(st, Transform3D(Basis(), Vector3(0.018, 0, -0.005)), Vector3(0.022, 0.026, 0.07), BLACK, 0.3)
	LP.prism(st, Transform3D(Basis(), Vector3(0.018, 0.004, -0.04)), 8, 0.006, Vector2(0.006, 0.006), Vector2(0.006, 0.006), METAL)
	LP.block(st, Transform3D(Basis(), Vector3(0.018, 0.015, 0.012)), Vector3(0.008, 0.005, 0.01), Color(0.6, 0.1, 0.08), 0.2)
	_mesh(st)
	_add_box(Vector3(0.03, 0.028, 0.072), Vector3(0.016, 0, -0.005))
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

# ------------------------------------------------------------------ modes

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
			if is_instance_valid(gun):
				gun.update_bipod()
		_:
			return
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("load", global_position, -10.0, 1.4)

func _flash_label(t: String) -> void:
	_label.text = t
	_label.visible = true
	_label_t = 1.2

func bipod_deployed() -> bool:
	return kind == "bipod" and mode == 1

func _apply_bipod() -> void:
	for piv in _legs:
		var s: float = piv.get_meta("side")
		var down := _leg_t
		# folded: along -Z under the barrel; deployed: straight down, splayed out
		piv.basis = Basis(Vector3.FORWARD, -0.26 * s * down) * Basis(Vector3.RIGHT, -PI * 0.5 * down)

# ------------------------------------------------------------------ attaching

func attach_to(p_gun: RigidBody3D, p_slot: String, p_slide := 0.0) -> void:
	if held_by and held_by.has_method("force_drop"):
		held_by.force_drop()
	held_by = null
	gun = p_gun
	slot = p_slot
	slide = p_slide
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	collision_layer = 0
	collision_mask = 0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	if get_parent() != gun:
		if get_parent():
			get_parent().remove_child(self)
		gun.add_child(self)
	_place()
	_grab.monitorable = true
	gun.on_attachment_changed()
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("load", global_position, -6.0, 0.8)

func _place() -> void:
	if is_instance_valid(gun):
		transform = Transform3D(Basis(), gun.slot_position(slot) + Vector3(0, 0, slide))

func detach() -> void:
	if not is_instance_valid(gun):
		return
	var g := gun
	var xf := global_transform
	var world := g.get_parent()
	gun = null
	g.remove_child(self)
	world.add_child(self)
	global_transform = xf
	freeze = false
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	linear_velocity = g.linear_velocity
	_grab.monitorable = false
	no_attach_until = Time.get_ticks_msec() + 800
	g.release_slot(slot)
	slot = ""
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("bolt_up", global_position, -8.0, 1.3)

## Grab-point API (used by the physics hand while attached)
func can_grab_point(_kind: String, _hand: Node) -> bool:
	return is_instance_valid(gun) and adjusting_hand == null

func on_hand_grab(hand: Node, k: String) -> void:
	if k == "attachment":
		adjusting_hand = hand
	else:
		held_by = hand

func on_hand_release(hand: Node, _k: String) -> void:
	if adjusting_hand == hand:
		adjusting_hand = null
	if held_by == hand:
		held_by = null

func grab_global() -> Vector3:
	return global_transform * _grab_center()

## Slide along the rail following the controller; returns true when pulled off.
func drive_adjust(ctrl_global: Vector3) -> bool:
	if not is_instance_valid(gun):
		return true
	var local: Vector3 = gun.to_local(ctrl_global) - gun.slot_position(slot) - _grab_center()
	var rng: Vector2 = gun.slot_range(slot)
	var perp := Vector2(local.x, local.y).length()
	var over := maxf(rng.x - local.z, local.z - rng.y)
	if perp > DETACH_DIST or over > DETACH_DIST:
		return true
	var ns := clampf(local.z, rng.x, rng.y)
	if absf(ns - slide) > 0.0005:
		slide = ns
		_place()
		if kind == "bipod":
			gun.update_bipod()
	return false

# ------------------------------------------------------------------ per frame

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
		var active := (is_instance_valid(gun) and gun.grip_hand != null) or held_by != null
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
		if active:
			_scope_cam.global_transform = _scope_cam_anchor.global_transform

func _physics_process(_d: float) -> void:
	if kind != "laser":
		return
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
	if is_instance_valid(gun):
		ex.append(gun.get_rid())
	q.exclude = ex
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		to = hit.position
		_dot.visible = true
		_dot.global_position = to - dir * 0.003
	var len := from.distance_to(to)
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	_beam.global_transform = Transform3D(Basis.looking_at(dir, up) * Basis.from_scale(Vector3(1, 1, len)), from + dir * len * 0.5)
