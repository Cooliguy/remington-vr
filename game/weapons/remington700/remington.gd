extends RigidBody3D
## Remington 700 — fully manual bolt action.
## Hold the pistol grip (snaps to the hand), steady with the fore-end, grab the bolt handle
## with the other hand: lift (unlock) -> pull back (ejects case/round) -> push loose rounds
## into the open action (4 in the magazine, +1 in the chamber) -> push forward (feeds the top
## round) -> push down (lock). Fires only when locked with a live round chambered.
## Gun space (from the glTF): muzzle -Z, up +Y, right side (bolt handle) +X.

const MODEL := preload("res://game/weapons/remington700/remington700.glb")
const RoundScript := preload("res://game/weapons/round.gd")
const Hulls := preload("res://game/core/hull_slicer.gd")
const FLASH_TEX := preload("res://game/textures/muzzle_flash.png")
const Jam := preload("res://game/weapons/jam.gd")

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
var stuck_case := false
var _case_left := false   # the slipped case is sitting in the chamber
var _mag_vis: Array[Node3D] = []   # the rest of the magazine stack, seen through the open action   # failure to extract: the next bolt opening leaves the case in the chamber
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
var _bipod_shape: CollisionShape3D

# Attachment mounts (gun space, see game/weapons/parts/part.gd). Rails: progress 0 = front-most
# seat, they slide on from the far end. The muzzle is threaded: screw the suppressor on.
var mounts := {
	"top_rail": {"type": "rail", "xf": Transform3D(Basis(), Vector3(0, 0.056, 0.03)), "axis": Vector3(0, 0, 1), "travel": 0.09, "accepts": ["scope", "laser"], "item": null},
	"side": {"type": "rail", "xf": Transform3D(Basis(), Vector3(0.022, -0.035, -0.23)), "axis": Vector3(0, 0, 1), "travel": 0.13, "accepts": ["laser"], "item": null},
	"under": {"type": "rail", "xf": Transform3D(Basis(), Vector3(0, -0.07, -0.14)), "axis": Vector3(0, 0, -1), "travel": 0.13, "accepts": ["bipod"], "item": null},
	"muzzle": {"type": "thread", "xf": Transform3D(Basis(), Vector3(0, 0, -0.505)), "axis": Vector3(0, 0, -1), "travel": 0.02, "turns": 2.0, "accepts": ["suppressor"], "item": null},
}

func _ready() -> void:
	add_to_group("guns")
	add_to_group("mount_hosts")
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

	# collision = convex slices of the real stock + action/barrel meshes (no invisible boxes)
	for nm in ["Handle", "Action"]:
		var mi := _model.find_child(nm, true, false) as MeshInstance3D
		if mi == null:
			continue
		for h in Hulls.hulls(mi.mesh, Hulls.mesh_xf(self, mi)):
			var cs := CollisionShape3D.new()
			cs.shape = h[0]
			cs.transform = h[1]
			add_child(cs)

	_add_grab_point("grip", _sphere(0.055), Transform3D(Basis(), GRIP_POS), 0.0)
	_add_grab_point("fore", _box(Vector3(0.08, 0.09, 0.36)), Transform3D(Basis(), Vector3(0, -0.045, -0.12)), 0.0)
	_bolt_area = _add_grab_point("bolt", _sphere(0.028), Transform3D(Basis(), knob_local()), 0.0)

	_load_zone = Area3D.new()
	_load_zone.collision_layer = 0
	_load_zone.collision_mask = 2
	var lz := CollisionShape3D.new()
	lz.shape = _sphere(0.055)
	lz.position = LOAD_ZONE
	_load_zone.add_child(lz)
	add_child(_load_zone)

	_fit_slots()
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

## Muzzle position, -Z = shot direction (dummies use this to see they're being aimed at).
func muzzle_global() -> Transform3D:
	return global_transform * Transform3D(Basis(), MUZZLE)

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
	_flash_light.visible = false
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
		if chamber == SPENT and stuck_case:
			# the extractor slipped off the rim: the case stays in the chamber, nothing can feed
			stuck_case = false
			_case_left = true
			_open_stroke = false
			Jam.feel(self, bolt_hand)
			_apply_visuals()
			return
		if chamber != EMPTY:
			_eject(chamber == SPENT)
			chamber = EMPTY
			_case_left = false
		_open_stroke = true
	if _open_stroke and prev_slide >= 0.3 and slide < 0.3:
		_open_stroke = false
		if chamber == EMPTY and mag > 0:
			mag -= 1
			chamber = LIVE
	if prev_slide > 0.04 and slide <= 0.0 and sfx:
		sfx.play("bolt_fwd", global_position, -4.0)
	if prev_lift > 0.03 and lift <= 0.0 and slide <= 0.0 and sfx:
		sfx.play("bolt_down", global_position, -6.0)
	_apply_visuals()

## Flat-screen (PC) one-key reload: eject, top up the magazine, chamber a round.
func flat_reload() -> void:
	var sfx := get_tree().get_first_node_in_group("sfx")
	if chamber != EMPTY:
		_eject(chamber == SPENT)
		chamber = EMPTY
	mag = MAG_CAP
	mag -= 1
	chamber = LIVE
	lift = 0.0
	slide = 0.0
	if sfx:
		sfx.play("bolt_back", global_position, -4.0)
		sfx.play("load", global_position, -6.0)
		sfx.play("bolt_fwd", global_position, -4.0)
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
		# press check: the extractor drags the chambered round/case back with the bolt
		_round_vis.visible = true
		var drag := 0.0 if _case_left else slide * SLIDE_TRAVEL
		_round_vis.transform = Transform3D(Basis(), Vector3(0, 0, drag)) * _round_rest
	elif mag > 0 and slide > 0.35:
		_round_vis.visible = true
		_round_vis.transform = Transform3D(Basis(), Vector3(0.0, -0.011, 0.012)) * _round_rest
	else:
		_round_vis.visible = false
	# the rest of the staggered stack under the top round, visible while the action is open
	if _mag_vis.is_empty() and _round_vis:
		for k in MAG_CAP - 1:
			var d := _round_vis.duplicate()
			_round_vis.get_parent().add_child(d)
			_mag_vis.append(d)
	var top_shown := 1 if chamber == EMPTY else 0      # is the top round already drawn by _round_vis?
	for k in _mag_vis.size():
		var idx := k + top_shown                          # stack position (0 = top)
		var v: Node3D = _mag_vis[k]
		v.visible = slide > 0.35 and idx < mag
		var side := 0.0045 if idx % 2 == 1 else -0.0045 if idx > 0 else 0.0
		v.transform = Transform3D(Basis(), Vector3(side, -0.011 - 0.0085 * idx, 0.012)) * _round_rest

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
	stuck_case = Jam.roll(self)
	_fire()

func _fire() -> void:
	var sup = mount_item("muzzle")
	if sup and not sup.is_seated():
		sup = null
	var muzzle := global_transform * (MUZZLE + (Vector3(0, 0, -0.17) if sup else Vector3.ZERO))
	var dir := -global_transform.basis.z.normalized()
	var excl: Array[RID] = [get_rid()]
	for h in [grip_hand, fore_hand, bolt_hand]:
		if h and is_instance_valid(h):
			excl.append(h.get_rid())
	for sname in mounts:
		var it = mounts[sname].item
		if is_instance_valid(it):
			excl.append(it.get_rid())
	var bal := get_tree().get_first_node_in_group("ballistics")
	if bal:
		bal.fire(muzzle, dir, 850.0, 1.0, excl)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		if sup:
			sfx.play("shot_suppressed", muzzle, -2.0)
		else:
			sfx.play("shot", muzzle, 2.0)
	# recoil: backwards shove applied above the centre of mass -> muzzle climbs
	var b := global_transform.basis
	apply_impulse(b.z * 6.5, b * Vector3(0, 0.07, 0.0))
	show_flash(sup != null and is_instance_valid(sup))

## Muzzle flash (also replayed on guests' copies).
func show_flash(sup := false, _i := 0) -> void:
	_flash_t = 0.05
	_flash.position = MUZZLE + Vector3(0, 0, -0.05 - (0.17 if sup else 0.0))
	_flash.scale = Vector3.ONE * (0.35 if sup else 1.0)
	_flash.visible = true
	_flash.rotation.z = randf() * TAU
	_flash_light.light_energy = 1.5 if sup else 6.0
	_flash_light.visible = true
	preload("res://game/weapons/gun_feel.gd").shot(self)
	var _sy := get_tree().get_first_node_in_group("sync")
	if _sy:
		_sy.fx_flash(self, [sup, 0])

func _physics_process(delta: float) -> void:
	_load_cd = maxf(0.0, _load_cd - delta)
	if slide > 0.7 and _load_cd <= 0.0:
		var zone := global_transform * LOAD_ZONE
		for b in get_tree().get_nodes_in_group("rounds"):
			if not b.spent and b.caliber == "3006" and b.held_by != null and b.global_position.distance_to(zone) < 0.06:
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

var _ammo_label: Label3D

func _process(delta: float) -> void:
	if _ammo_label == null:
		_ammo_label = preload("res://game/weapons/gun_feel.gd").add_counter(self)
	preload("res://game/weapons/gun_feel.gd").update_counter(self, _ammo_label)
	if _flash_t > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0:
			_flash.visible = false
			_flash_light.light_energy = 0.0
			_flash_light.visible = false


# ------------------------------------------------------------------ attachments

## Fit the under/side rail heights to the actual stock shape around the fore-end.
func _fit_slots() -> void:
	var handle := _model.find_child("Handle", true, false)
	var mi: MeshInstance3D = handle if handle is MeshInstance3D else null
	if mi == null and handle:
		for c in handle.get_children():
			if c is MeshInstance3D:
				mi = c
	if mi == null or mi.mesh == null:
		return
	var xf: Transform3D = mi.transform if mi == handle else handle.transform * mi.transform
	var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var miny := INF
	var maxx := -INF
	for v in verts:
		var g: Vector3 = xf * v
		if g.z > -0.27 and g.z < -0.1:
			miny = minf(miny, g.y)
			maxx = maxf(maxx, g.x)
	if miny < INF:
		mounts["under"].xf = Transform3D(Basis(), Vector3(0, miny - 0.002, -0.14))
		mounts["side"].xf = Transform3D(Basis(), Vector3(maxx + 0.001, miny * 0.5, -0.23))

func mount_item(n: String):
	var it = mounts[n].item
	return it if is_instance_valid(it) else null

func get_gun() -> PhysicsBody3D:
	return self

func on_mount_changed(_n: String) -> void:
	update_bipod()

func on_mount_moved(n: String, _part) -> void:
	if n == "under":
		update_bipod()

## Deployed bipod legs become part of the rifle's collision (so it can rest on things).
func update_bipod() -> void:
	var bp = mount_item("under")
	var deployed: bool = bp != null and bp.bipod_deployed()
	if deployed:
		if _bipod_shape == null:
			_bipod_shape = CollisionShape3D.new()
			var b := BoxShape3D.new()
			b.size = Vector3(0.16, 0.2, 0.04)
			_bipod_shape.shape = b
			add_child(_bipod_shape)
		_bipod_shape.position = bp.position + Vector3(0, -0.13, 0)
	elif _bipod_shape:
		_bipod_shape.queue_free()
		_bipod_shape = null

## On-gun readout: chambered + magazine.
func ammo_text() -> String:
	return "%d+%d" % [1 if chamber == LIVE else 0, mag] + (" CASE" if chamber == SPENT and slide > 0.5 else "")
