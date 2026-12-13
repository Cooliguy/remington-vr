extends RigidBody3D
## Remington 700 — fully manual bolt action.
## Hold the pistol grip (snaps to the hand), steady with the fore-end, grab the bolt handle
## with the other hand: lift (unlock) -> pull back (ejects case/round) -> push loose rounds
## into the open action (4 in the magazine, +1 in the chamber) -> push forward (feeds the top
## round) -> push down (lock). Fires only when locked with a live round chambered.
## Gun space (from the glTF): muzzle -Z, up +Y, right side (bolt handle) +X.

const MODEL := preload("res://game/weapons/remington700/remington700.glb")
const RoundScript := preload("res://game/weapons/round.gd")
const FLASH_TEX := preload("res://game/textures/muzzle_flash.png")

const LIFT_ANGLE := deg_to_rad(62.0)
const SLIDE_TRAVEL := 0.088
const MAG_CAP := 4
const GRIP_POS := Vector3(0.0, -0.088, 0.300)
const MUZZLE := Vector3(0.0, 0.0, -0.505)
const PORT := Vector3(0.012, 0.012, 0.115)
const LOAD_ZONE := Vector3(0.015, 0.045, 0.115)   # just above/right of the open ejection port
const TRIGGER_ANGLE := deg_to_rad(13.0)

enum { EMPTY, LIVE, SPENT }

var mag := 0
var chamber := EMPTY
var lift := 0.0
var slide := 0.0
var grip_hand: Node = null
var fore_hand: Node = null
var bolt_hand: Node = null

var _model: Node3D
var _bolt: Node3D
var _bolt_rest := Transform3D()
var _trigger: Node3D
var _trigger_rest := Transform3D()
var _round_vis: Node3D
var _round_rest := Transform3D()
var _knob_bolt_local := Vector3(0.05, -0.038, 0.02)   # knob in Bolt-node space (computed in _ready)
var _bolt_area: Area3D
var _load_zone: Area3D
var _trigger_armed := true
var _open_stroke := false
var _load_cd := 0.0
var _flash: MeshInstance3D
var _flash_light: OmniLight3D
var _flash_t := 0.0
var _scope_vp: SubViewport

func _ready() -> void:
	add_to_group("guns")
	set_meta("gun", "remington700")
	mass = 3.6
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.035, 0.12)
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	continuous_cd = true
	angular_damp = 0.3
	var pm := PhysicsMaterial.new()
	pm.friction = 0.8
	physics_material_override = pm

	_model = MODEL.instantiate()
	add_child(_model)
	_bolt = _model.find_child("Bolt", true, false)
	_trigger = _model.find_child("Trigger", true, false)
	_round_vis = _model.find_child("Round", true, false)
	_bolt_rest = _bolt.transform
	_trigger_rest = _trigger.transform
	_round_rest = _round_vis.transform
	_compute_knob()

	_add_box_shape(Vector3(0.046, 0.145, 0.85), Vector3(0, -0.08, 0.161))   # stock
	_add_box_shape(Vector3(0.034, 0.105, 0.785), Vector3(0, -0.028, -0.108))  # action + barrel
	_add_box_shape(Vector3(0.04, 0.05, 0.32), Vector3(0, 0.06, 0.05))        # scope

	_add_grab_point("grip", _sphere(0.055), Transform3D(Basis(), GRIP_POS), 0.0)
	_add_grab_point("fore", _box(Vector3(0.08, 0.09, 0.36)), Transform3D(Basis(), Vector3(0, -0.045, -0.12)), 0.0)
	_bolt_area = _add_grab_point("bolt", _sphere(0.04), Transform3D(Basis(), knob_local()), 0.04)

	_load_zone = Area3D.new()
	_load_zone.collision_layer = 0
	_load_zone.collision_mask = 2
	var lz := CollisionShape3D.new()
	lz.shape = _sphere(0.055)
	lz.position = LOAD_ZONE
	_load_zone.add_child(lz)
	add_child(_load_zone)

	_build_scope()
	_build_flash()
	_apply_visuals()

func _compute_knob() -> void:
	var mi := _bolt as MeshInstance3D
	if mi == null:
		for c in _bolt.get_children():
			if c is MeshInstance3D:
				mi = c
	if mi == null or mi.mesh == null:
		return
	var arr := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var maxx := -INF
	for v in verts:
		maxx = maxf(maxx, v.x)
	var sum := Vector3.ZERO
	var n := 0
	for v in verts:
		if v.x > maxx - 0.012:
			sum += v
			n += 1
	if n > 0:
		var local := sum / n
		if mi != _bolt:
			local = mi.transform * local
		_knob_bolt_local = local

func _add_box_shape(size: Vector3, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	cs.shape = _box(size)
	cs.position = pos
	add_child(cs)

func _sphere(r: float) -> SphereShape3D:
	var s := SphereShape3D.new()
	s.radius = r
	return s

func _box(size: Vector3) -> BoxShape3D:
	var b := BoxShape3D.new()
	b.size = size
	return b

func _add_grab_point(kind: String, shape: Shape3D, xf: Transform3D, priority: float) -> Area3D:
	var a := Area3D.new()
	a.name = "Grab_" + kind
	a.collision_layer = 64
	a.collision_mask = 0
	a.monitoring = false
	a.set_meta("grab_point", kind)
	a.set_meta("owner", self)
	a.set_meta("priority", priority)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	a.add_child(cs)
	a.transform = xf
	add_child(a)
	return a

func _build_scope() -> void:
	var LP := preload("res://game/core/lowpoly.gd")
	var st := LP.begin()
	var col := Color(0.07, 0.07, 0.08)
	var y := 0.062
	# tube (rear -> front), eyepiece, objective bell, rings
	LP.prism(st, Transform3D(Basis(), Vector3(0, y, 0.205)), 12, 0.07, Vector2(0.019, 0.019), Vector2(0.0145, 0.0145), col)
	LP.prism(st, Transform3D(Basis(), Vector3(0, y, 0.135)), 12, 0.19, Vector2(0.0127, 0.0127), Vector2(0.0127, 0.0127), col)
	LP.prism(st, Transform3D(Basis(), Vector3(0, y, -0.055)), 12, 0.07, Vector2(0.0135, 0.0135), Vector2(0.022, 0.022), col)
	LP.prism(st, Transform3D(Basis(), Vector3(0, y + 0.0128, 0.09)), 6, 0.035, Vector2(0.004, 0.004), Vector2(0.004, 0.004), col)
	for z in [0.165, -0.005]:
		LP.block(st, Transform3D(Basis(), Vector3(0, y - 0.004, z)), Vector3(0.032, 0.036, 0.016), Color(0.11, 0.11, 0.12), 0.3)
		LP.block(st, Transform3D(Basis(), Vector3(0, (y - 0.004 + 0.025) * 0.5 - 0.008, z)), Vector3(0.018, 0.03, 0.014), Color(0.11, 0.11, 0.12), 0.2)
	var scope := MeshInstance3D.new()
	scope.name = "Scope"
	scope.mesh = LP.finish(st, LP.material(0.45))
	add_child(scope)

	_scope_vp = SubViewport.new()
	_scope_vp.size = Vector2i(384, 384)
	_scope_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_scope_vp.msaa_3d = Viewport.MSAA_DISABLED
	add_child(_scope_vp)
	var cam := Camera3D.new()
	cam.fov = 4.5
	cam.near = 0.05
	cam.far = 500.0
	_scope_vp.add_child(cam)
	var follow := RemoteTransform3D.new()
	follow.position = Vector3(0, y, -0.13)
	add_child(follow)
	follow.remote_path = follow.get_path_to(cam)

	var lens := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.03, 0.03)
	lens.mesh = q
	lens.position = Vector3(0, y, 0.2055)
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, cull_back;
uniform sampler2D view : source_color, filter_linear;
void fragment() {
	vec2 uv = UV;
	vec2 c = uv - 0.5;
	float r = length(c);
	vec3 col = texture(view, uv).rgb;
	float line = 0.0025;
	float cross = (abs(c.x) < line && r < 0.45) || (abs(c.y) < line && r < 0.45) ? 1.0 : 0.0;
	float thick = (abs(c.x) < 0.007 && abs(c.y) > 0.17 && r < 0.5) || (abs(c.y) < 0.007 && abs(c.x) > 0.17 && r < 0.5) ? 1.0 : 0.0;
	col = mix(col, vec3(0.0), max(cross, thick));
	col *= smoothstep(0.5, 0.42, r);
	ALBEDO = col;
}
"""
	sm.shader = sh
	sm.set_shader_parameter("view", _scope_vp.get_texture())
	lens.material_override = sm
	add_child(lens)

func _build_flash() -> void:
	_flash = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.16, 0.16)
	_flash.mesh = q
	var m := StandardMaterial3D.new()
	m.albedo_texture = FLASH_TEX
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flash.material_override = m
	_flash.position = MUZZLE + Vector3(0, 0, -0.05)
	_flash.visible = false
	add_child(_flash)
	_flash_light = OmniLight3D.new()
	_flash_light.light_color = Color(1.0, 0.75, 0.4)
	_flash_light.omni_range = 6.0
	_flash_light.light_energy = 0.0
	_flash_light.position = MUZZLE
	add_child(_flash_light)

# ------------------------------------------------------------------ grabbing API

func grip_local() -> Transform3D:
	return Transform3D(Basis(), GRIP_POS)

func knob_local() -> Vector3:
	return _bolt_xform() * _knob_bolt_local

func bolt_knob_global() -> Vector3:
	return global_transform * knob_local()

func can_grab_point(kind: String, hand: Node) -> bool:
	match kind:
		"grip":
			return grip_hand == null
		"fore":
			return fore_hand == null and grip_hand != hand
		"bolt":
			return bolt_hand == null and grip_hand != hand
	return false

func on_hand_grab(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			grip_hand = hand
			_trigger_armed = false
			_scope_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		"fore":
			fore_hand = hand
		"bolt":
			bolt_hand = hand

func on_hand_release(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			if grip_hand == hand:
				grip_hand = null
				set_trigger(0.0)
				_scope_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		"fore":
			if fore_hand == hand:
				fore_hand = null
		"bolt":
			if bolt_hand == hand:
				bolt_hand = null

# ------------------------------------------------------------------ bolt

func _bolt_xform() -> Transform3D:
	var t := Transform3D(Basis(Vector3(0, 0, 1), lift * LIFT_ANGLE), Vector3(0, 0, slide * SLIDE_TRAVEL))
	return t * _bolt_rest

## Called every physics frame while a hand holds the bolt handle; pos = real controller position.
func drive_bolt(ctrl_global: Vector3) -> void:
	var p := to_local(ctrl_global)
	var k0 := _bolt_rest * _knob_bolt_local
	var a0 := atan2(k0.y, k0.x)
	var a := atan2(p.y, p.x)
	var lift_t := clampf(wrapf(a - a0, -PI, PI) / LIFT_ANGLE, 0.0, 1.0)
	var slide_t := clampf((p.z - k0.z) / SLIDE_TRAVEL, 0.0, 1.0)
	set_bolt(lift_t, slide_t)

## Applies bolt constraints: slides only when fully lifted, lowers only when fully forward.
func set_bolt(lift_t: float, slide_t: float) -> void:
	var prev_lift := lift
	var prev_slide := slide
	var new_lift := lift_t
	var new_slide := slide_t
	if prev_slide > 0.02:
		new_lift = 1.0
	if new_lift < 0.97:
		new_slide = 0.0
	else:
		new_lift = 1.0 if new_lift > 0.97 else new_lift
	lift = new_lift
	slide = new_slide
	var sfx := get_tree().get_first_node_in_group("sfx") if is_inside_tree() else null
	if prev_lift < 0.5 and lift >= 0.5 and sfx:
		sfx.play("bolt_up", global_position, -6.0)
	if slide > 0.85 and prev_slide <= 0.85:
		if sfx:
			sfx.play("bolt_back", global_position, -4.0)
		if chamber != EMPTY:
			_eject(chamber == SPENT)
			chamber = EMPTY
		_open_stroke = true
	if _open_stroke and prev_slide >= 0.3 and slide < 0.3:
		_open_stroke = false
		if chamber == EMPTY and mag > 0:
			mag -= 1
			chamber = LIVE
	if prev_slide > 0.04 and slide <= 0.0 and sfx:
		sfx.play("bolt_fwd", global_position, -4.0)
	if prev_lift > 0.03 and lift <= 0.0 and slide <= 0.0 and sfx:
		sfx.play("load", global_position, -8.0, 0.7)
	_apply_visuals()

func is_locked() -> bool:
	return lift <= 0.0 and slide <= 0.0

func _eject(spent_case: bool) -> void:
	var r := RoundScript.new()
	r.spent = spent_case
	get_parent().add_child(r)
	r.global_transform = Transform3D(global_transform.basis, global_transform * PORT)
	var b := global_transform.basis
	r.linear_velocity = linear_velocity + b * Vector3(randf_range(1.6, 2.4), randf_range(1.0, 1.6), randf_range(0.1, 0.5))
	r.angular_velocity = Vector3(randf_range(-20, 20), randf_range(-20, 20), randf_range(-20, 20))
	r.add_collision_exception_with(self)

func _apply_visuals() -> void:
	_bolt.transform = _bolt_xform()
	if _bolt_area:
		_bolt_area.position = knob_local()
	# chambered / top-of-magazine round
	if chamber != EMPTY:
		_round_vis.visible = slide < 0.1
		_round_vis.transform = _round_rest
	elif mag > 0 and slide > 0.35:
		_round_vis.visible = true
		_round_vis.transform = Transform3D(Basis(), Vector3(0.0, -0.011, 0.012)) * _round_rest
	else:
		_round_vis.visible = false

# ------------------------------------------------------------------ trigger + firing

func set_trigger(v: float) -> void:
	_trigger.transform = Transform3D(Basis(Vector3.RIGHT, -TRIGGER_ANGLE * clampf(v, 0.0, 1.0)), Vector3.ZERO) * _trigger_rest
	_trigger.transform.origin = _trigger_rest.origin
	if v < 0.35:
		_trigger_armed = true
	elif v > 0.75 and _trigger_armed:
		_trigger_armed = false
		pull_trigger()

func pull_trigger() -> void:
	var sfx := get_tree().get_first_node_in_group("sfx")
	if not is_locked():
		return
	if chamber != LIVE:
		if sfx:
			sfx.play("dry", global_position, -4.0)
		return
	chamber = SPENT
	_fire()

func _fire() -> void:
	var muzzle := global_transform * MUZZLE
	var dir := -global_transform.basis.z.normalized()
	var excl: Array[RID] = [get_rid()]
	for h in [grip_hand, fore_hand, bolt_hand]:
		if h and is_instance_valid(h):
			excl.append(h.get_rid())
	var bal := get_tree().get_first_node_in_group("ballistics")
	if bal:
		bal.fire(muzzle, dir, 850.0, 1.0, excl)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("shot", muzzle, 2.0)
	# recoil: backwards shove applied above the centre of mass -> muzzle climbs
	var b := global_transform.basis
	apply_impulse(b.z * 6.5, b * Vector3(0, 0.07, 0.0))
	_flash_t = 0.05
	_flash.visible = true
	_flash.rotation.z = randf() * TAU
	_flash_light.light_energy = 6.0

func _physics_process(delta: float) -> void:
	_load_cd = maxf(0.0, _load_cd - delta)
	if slide > 0.7 and _load_cd <= 0.0:
		for b in _load_zone.get_overlapping_bodies():
			if b.has_meta("round") and not b.spent and b.held_by != null:
				if mag < MAG_CAP:
					mag += 1
				elif chamber == EMPTY:
					chamber = LIVE
				else:
					break
				_load_cd = 0.18
				if b.held_by.has_method("force_drop"):
					b.held_by.force_drop()
				b.queue_free()
				var sfx := get_tree().get_first_node_in_group("sfx")
				if sfx:
					sfx.play("load", global_position, -6.0)
				_apply_visuals()
				break

func _process(delta: float) -> void:
	if _flash_t > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0:
			_flash.visible = false
			_flash_light.light_energy = 0.0
