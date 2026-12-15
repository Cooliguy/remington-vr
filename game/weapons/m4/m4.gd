extends RigidBody3D
## M4 carbine built from real separate parts (see tools/blender/m4.py).
## Gun space: muzzle -Z, up +Y, right side +X, bore at y = 0.
##
## Running it:   hold the pistol grip, trigger fires, A = mag release, B = fire selector
##               (SAFE / SEMI / AUTO). Pull the charging handle back and let go to chamber a round.
##               When the bolt locks back on an empty mag, grab the bolt catch (left side) to drop it.
## Taking it apart (real order):
##   1. drop the mag                     4. slide the bolt carrier out the back
##   2. pull the rear takedown pin       5. slide the charging handle out the back
##   3. swing the upper receiver open
##   Reassembly is the reverse. Barrels unscrew from the receiver (one full turn), flash hiders /
##   suppressors unscrew from the barrel (two turns); optics slide onto the top rail and lock.

const M4_MODEL := preload("res://game/weapons/m4/m4.glb")
const RoundScript := preload("res://game/weapons/round.gd")
const FLASH_TEX := preload("res://game/textures/muzzle_flash.png")
const UpperScript := preload("res://game/weapons/m4/m4_upper.gd")
const Hulls := preload("res://game/core/hull_slicer.gd")
const Jam := preload("res://game/weapons/jam.gd")
const JAM_BOLT := 0.14            # stovepipe: the carrier rests here, on the caught case
const PartScript := preload("res://game/weapons/parts/part.gd")

const PIVOT := Vector3(0.0, -0.02, 0.008)
const GRIP_POS := Vector3(0.0, -0.085, 0.182)
const PORT := Vector3(0.016, 0.004, 0.09)
const PIN_POS := Vector3(0.0, -0.012, 0.18)
const PIN_TRAVEL := 0.012
const HINGE_MAX := 0.8
const CHARGE_STROKE := 0.36          # charging handle stroke (fraction of its slot travel) while closed
const AUTO_INTERVAL := 0.075
const MODES := ["SAFE", "SEMI", "AUTO"]

enum { EMPTY, LIVE }

var grip_hand: Node = null
var fore_hand: Node = null
var upper: Node3D
var mounts := {}
var chamber := EMPTY
var bolt_open := false
var selector := 1
var pin_out := 0.0
var hinge := 0.0

var _model: Node3D
var _trigger: Node3D
var _trigger_rest := Transform3D()
var _selector_node: Node3D
var _selector_rest := Transform3D()
var _pin: Node3D
var _pin_rest := Transform3D()
var _trigger_val := 0.0
var _trigger_armed := true
var _auto_t := 0.0
var _charged := false
var jammed := false
var _stovepipe: MeshInstance3D
var _cycle_t := 1.0
var _upper_shapes: Array[CollisionShape3D] = []
var _barrel_shapes: Array[CollisionShape3D] = []
var _barrel_xf := Transform3D()
var _fore_area: Area3D
var _fore_shape: CollisionShape3D
var _upper_grab: Area3D
var _flash: MeshInstance3D
var _flash_light: OmniLight3D
var _flash_t := 0.0
var _label: Label3D
var _label_t := 0.0
var _ch_round: MeshInstance3D   # the chambered round: rides on the bolt face (press check)
var _control_refs := {}

func _ready() -> void:
	add_to_group("guns")
	add_to_group("mount_hosts")
	set_meta("gun", "m4")
	mass = 3.1
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.03, 0.08)
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	continuous_cd = true
	angular_damp = 0.3
	var pm := PhysicsMaterial.new()
	pm.friction = 0.8
	physics_material_override = pm

	_model = M4_MODEL.instantiate()
	add_child(_model)
	# only keep the always-present pieces from the glb; removable parts are separate bodies
	for c in _model.get_children():
		if not (c.name in ["Lower", "Trigger", "Selector", "RearPin", "Upper"]):
			c.queue_free()
	_trigger = _model.get_node("Trigger")
	_trigger_rest = _trigger.transform
	_selector_node = _model.get_node("Selector")
	_selector_rest = _selector_node.transform
	_pin = _model.get_node("RearPin")
	_pin_rest = _pin.transform

	upper = UpperScript.new()
	upper.setup(self, PIVOT)
	upper.position = PIVOT
	add_child(upper)
	var up_mesh: Node3D = _model.get_node("Upper")
	_model.remove_child(up_mesh)
	upper.add_child(up_mesh)
	up_mesh.position = -PIVOT

	mounts = {
		"mag": {"type": "well", "xf": Transform3D(Basis(), Vector3(0, -0.014, 0.05)), "axis": Vector3(0, -1, 0), "travel": 0.07,
			"accepts": ["mag"], "item": null},
	}

	_add_box(Vector3(0.026, 0.07, 0.19), Vector3(0, -0.05, 0.095))           # lower + magwell
	_add_box(Vector3(0.03, 0.095, 0.045), Vector3(0, -0.088, 0.184))          # grip
	_add_box(Vector3(0.036, 0.1, 0.26), Vector3(0, -0.035, 0.32))            # buffer tube + stock
	var us := _add_box(Vector3(0.028, 0.045, 0.18), Vector3.ZERO)
	us.set_meta("local", Transform3D(Basis(), Vector3(0, 0.006, 0.09) - PIVOT))
	_upper_shapes.append(us)

	_add_grab("grip", _sphere(0.055), Transform3D(Basis(), GRIP_POS), 0.0, self)
	_fore_area = _add_grab("fore", _box(Vector3(0.07, 0.07, 0.1)), Transform3D(), 0.0, upper)
	_fore_shape = _fore_area.get_child(0)
	_upper_grab = _add_grab("control", _sphere(0.035), Transform3D(Basis(), Vector3(0, 0.035, 0.1) - PIVOT), 0.0, upper)
	_upper_grab.set_meta("control", "upper")
	var pin_area := _add_grab("control", _sphere(0.022), Transform3D(Basis(), PIN_POS + Vector3(-0.016, 0, 0)), 0.02, self)
	pin_area.set_meta("control", "rear_pin")
	var catch_area := _add_grab("control", _sphere(0.02), Transform3D(Basis(), Vector3(-0.016, -0.022, 0.104)), 0.02, self)
	catch_area.set_meta("control", "bolt_catch")

	_build_flash()
	_label = Label3D.new()
	_label.font_size = 40
	_label.pixel_size = 0.0006
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.modulate = Color(1, 0.6, 0.2)
	_label.outline_size = 6
	_label.position = Vector3(0, 0.08, 0.1)
	_label.visible = false
	add_child(_label)
	_apply_visuals()

func _add_box(size: Vector3, pos: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	cs.shape = _box(size)
	cs.position = pos
	add_child(cs)
	return cs

func _sphere(r: float) -> SphereShape3D:
	var s := SphereShape3D.new()
	s.radius = r
	return s

func _box(size: Vector3) -> BoxShape3D:
	var b := BoxShape3D.new()
	b.size = size
	return b

func _add_grab(kind: String, shape: Shape3D, xf: Transform3D, priority: float, parent: Node3D) -> Area3D:
	var a := Area3D.new()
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
	parent.add_child(a)
	return a

func _build_flash() -> void:
	_flash = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.12, 0.12)
	_flash.mesh = q
	var m := StandardMaterial3D.new()
	m.albedo_texture = FLASH_TEX
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flash.material_override = m
	_flash.visible = false
	_flash.top_level = true
	add_child(_flash)
	_flash_light = OmniLight3D.new()
	_flash_light.light_color = Color(1.0, 0.75, 0.4)
	_flash_light.omni_range = 5.0
	_flash_light.light_energy = 0.0
	_flash_light.visible = false
	_flash_light.top_level = true
	add_child(_flash_light)

func _flash_label(t: String) -> void:
	_label.text = t
	_label.visible = true
	_label_t = 1.2

func _sfx(id: String, vol := -6.0, pitch := 1.0, at = null) -> void:
	var sfx := get_tree().get_first_node_in_group("sfx") if is_inside_tree() else null
	if sfx:
		sfx.play(id, at if at != null else global_position, vol, pitch)

# ------------------------------------------------------------------ parts / state helpers

func item(host_node: Node3D, n: String):
	var it = host_node.mounts[n].item
	return it if is_instance_valid(it) else null

func barrel():
	return item(upper, "barrel")

func mag():
	return item(self, "mag")

func bcg():
	return item(upper, "bcg")

func charging_handle():
	return item(upper, "charging_handle")

func is_closed() -> bool:
	return hinge <= 0.001 and pin_out <= 0.001

func mag_latched() -> bool:
	var m = mag()
	return m != null and m.locked and m.progress <= 0.001

func can_fire() -> bool:
	var b = barrel()
	var c = bcg()
	var h = charging_handle()
	return is_closed() and b != null and b.is_seated() and c != null and (c.is_seated() or _cycle_t < 1.0) and h != null and h.progress < 0.05 and not bolt_open

func get_gun() -> PhysicsBody3D:
	return self

## Muzzle position, -Z = shot direction (dummies cower when it points at them).
## Muzzle flash (also replayed on guests' copies).
func show_flash(suppressed := false, _i := 0) -> void:
	var mz := muzzle_global()
	var dir := -mz.basis.z.normalized()
	_flash_t = 0.04
	_flash.global_position = mz.origin + dir * 0.04
	_flash.scale = Vector3.ONE * (0.3 if suppressed else 1.0)
	_flash.visible = true
	_flash_light.global_position = mz.origin
	_flash_light.light_energy = 1.2 if suppressed else 5.0
	_flash_light.visible = true
	preload("res://game/weapons/gun_feel.gd").shot(self)
	var _sy := get_tree().get_first_node_in_group("sync")
	if _sy:
		_sy.fx_flash(self, [suppressed, 0])

func muzzle_global() -> Transform3D:
	return Transform3D(global_transform.basis, upper.global_transform * muzzle_local_upper())

func grip_local() -> Transform3D:
	return Transform3D(Basis(), GRIP_POS)

# ------------------------------------------------------------------ mount callbacks

func mount_allowed(_n: String, _part, _removing: bool) -> bool:
	return true

func upper_mount_allowed(n: String, _part, removing: bool) -> bool:
	match n:
		"bcg":
			return hinge > 0.3 and (removing or charging_handle() != null)
		"charging_handle":
			return hinge > 0.3 and bcg() == null
	return true

func upper_mount_limit(n: String, _part) -> Vector2:
	match n:
		"bcg":
			return Vector2(0, 1) if hinge > 0.3 else Vector2(0, 0)
		"charging_handle":
			return Vector2(0, 1) if hinge > 0.3 else Vector2(0, CHARGE_STROKE)
	return Vector2(0, 1)

func upper_settle_part(n: String, part, delta: float) -> bool:
	if n == "charging_handle":
		# spring-loaded forward while the gun is closed
		if hinge <= 0.3 and part.progress > 0.0:
			part.progress = move_toward(part.progress, 0.0, delta * 7.0)
			part._place()
			on_mount_moved(n, part)
		return true
	if n == "bcg":
		return true
	return false

func on_mount_changed(n: String) -> void:
	if n == "mag" and mag() == null:
		pass
	_update_barrel_shapes()

func on_mount_moved(n: String, part) -> void:
	if n == "charging_handle" and hinge <= 0.3:
		var c = bcg()
		if c:
			c.progress = minf(part.progress * 0.21 / 0.2, CHARGE_STROKE)
			c._place()
		if jammed and c and part.progress < JAM_BOLT:
			c.progress = JAM_BOLT
			c._place()
		if part.progress >= CHARGE_STROKE - 0.03 and not _charged:
			_charged = true
			_sfx("m4_rack", -3.0)
			if jammed:
				_clear_jam()
			if chamber == LIVE:
				_eject(false)
				chamber = EMPTY
			bolt_open = false
		elif part.progress <= 0.03 and _charged:
			_charged = false
			_sfx("m4_ch_return", -3.0)
			_feed()
	elif n == "mag" and part.locked and part.progress <= 0.0:
		pass

func on_part_released(_n: String, _part) -> void:
	pass

## Flat-screen (PC) one-key reload: fresh mag if empty/missing, then charge.
func flat_reload() -> void:
	var m = mag()
	if m == null or m.rounds <= 0:
		if m:
			m.detach()
		var sp = load("res://game/content/spawnables.gd")
		var nm = sp.spawn("mag", get_parent(), global_transform)
		if nm:
			nm.seat_on(self, "mag")
		_sfx("m4_mag_in", -3.0)
	if jammed:
		_clear_jam()
	if chamber == EMPTY:
		_feed()
		_sfx("m4_rack", -3.0)
	bolt_open = false
	_apply_visuals()

func _clear_jam() -> void:
	jammed = false
	if _stovepipe:
		_stovepipe.visible = false
	_eject(true)

func _feed() -> void:
	if chamber != EMPTY:
		return
	if mag_latched() and bcg() != null:
		if mag().take_round():
			chamber = LIVE

func _update_barrel_shapes() -> void:
	for cs in _barrel_shapes:
		cs.queue_free()
	_barrel_shapes.clear()
	var b = barrel()
	if b:
		var info: Dictionary = b.barrel_info()
		var L: float = info.length
		var bs := _add_box(Vector3(0.05, 0.05, L), Vector3.ZERO)
		bs.set_meta("local", Transform3D(Basis(), Vector3(0, 0, -L * 0.5)))
		_barrel_shapes.append(bs)
		var hg: float = info.fsb * 0.55
		(_fore_shape.shape as BoxShape3D).size = Vector3(0.075, 0.075, absf(hg) + 0.01)
		_fore_area.position = Vector3(0, 0, hg * 0.5) - PIVOT
		_fore_area.monitorable = true
	else:
		_fore_area.monitorable = false
	_apply_visuals()

# ------------------------------------------------------------------ hand API

func can_grab_point(kind: String, hand: Node) -> bool:
	match kind:
		"grip":
			return grip_hand == null
		"fore":
			return fore_hand == null and grip_hand != hand and barrel() != null
		"control":
			return grip_hand != hand
	return false

## Per-spot rules: you can only lift the upper once the rear takedown pin is pulled.
func can_grab_area(a: Area3D, _hand: Node) -> bool:
	if a.get_meta("control", "") == "upper":
		return pin_out > 0.9 or hinge > 0.05
	return true

func on_hand_grab(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			grip_hand = hand
			_trigger_armed = false
		"fore":
			fore_hand = hand
		"control":
			var c := String(hand.held_point.get_meta("control"))
			_begin_control(c, hand)

func on_hand_release(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			if grip_hand == hand:
				grip_hand = null
				set_trigger(0.0)
		"fore":
			if fore_hand == hand:
				fore_hand = null

func control_grab_global(c: String) -> Vector3:
	match c:
		"upper":
			return _upper_grab.global_position
		"rear_pin":
			return global_transform * (PIN_POS + Vector3(-0.016 - pin_out * PIN_TRAVEL, 0, 0))
		"bolt_catch":
			return global_transform * Vector3(-0.016, -0.022, 0.104)
	return global_position

func _begin_control(c: String, hand: Node) -> void:
	var p := to_local(hand.ctrl_xform().origin)
	match c:
		"rear_pin":
			_control_refs[c] = p.x + pin_out * PIN_TRAVEL
		"upper":
			_control_refs[c] = _hinge_angle_of(p) - hinge
		"bolt_catch":
			if bolt_open:
				bolt_open = false
				_sfx("m4_ch_return", -2.0, 1.1)
				_feed()
				var c2 = bcg()
				if c2:
					c2.progress = 0.0
					c2._place()

func _hinge_angle_of(p: Vector3) -> float:
	return atan2(p.y - PIVOT.y, p.z - PIVOT.z)

func drive_control(c: String, ctrl: Transform3D, _hand: Node) -> void:
	var p := to_local(ctrl.origin)
	match c:
		"rear_pin":
			var t := clampf((_control_refs[c] - p.x) / PIN_TRAVEL, 0.0, 1.0)
			if hinge > 0.001:
				t = maxf(t, pin_out)     # can't push the pin back in while the upper is open
			if absf(t - pin_out) > 0.0001:
				if (pin_out < 0.99 and t >= 0.99) or (pin_out > 0.01 and t <= 0.01):
					_sfx("load", -6.0, 1.8)
				pin_out = t
				_apply_visuals()
		"upper":
			if pin_out < 0.95:
				return
			var h := clampf(_hinge_angle_of(p) - _control_refs[c], 0.0, HINGE_MAX)
			if absf(h - hinge) > 0.0001:
				if hinge > 0.01 and h <= 0.01:
					_sfx("bolt_fwd", -6.0, 0.9)
				hinge = h
				_apply_visuals()

# ------------------------------------------------------------------ buttons

## A: magazine release
func button_a() -> void:
	var m = mag()
	if m:
		m.locked = false
		m._slide_v = 0.6     # + = out of the well
		_sfx("m4_mag_out", -3.0)

## B: fire selector SAFE -> SEMI -> AUTO
func button_b() -> void:
	selector = (selector + 1) % MODES.size()
	_flash_label(MODES[selector])
	_sfx("m4_safety", -6.0)
	_apply_visuals()

# ------------------------------------------------------------------ firing

func set_trigger(v: float) -> void:
	_trigger_val = v
	_trigger.transform = Transform3D(Basis(Vector3.RIGHT, -deg_to_rad(12.0) * clampf(v, 0.0, 1.0)), Vector3.ZERO) * _trigger_rest
	_trigger.transform.origin = _trigger_rest.origin
	if v < 0.35:
		_trigger_armed = true
	elif v > 0.75 and _trigger_armed:
		_trigger_armed = false
		pull_trigger()

func pull_trigger() -> void:
	if selector == 0:
		return
	if not can_fire() or chamber != LIVE:
		_sfx("m4_dry", -4.0)
		return
	_fire()
	_auto_t = AUTO_INTERVAL

func muzzle_local_upper() -> Vector3:
	var b = barrel()
	if b == null:
		return Vector3(0, 0, -0.1) - PIVOT
	var L: float = b.barrel_info().length
	var dev = b.muzzle_item()
	var extra := 0.0
	if dev and dev.is_seated():
		extra = 0.17 if dev.kind == "suppressor" else 0.057
	return Vector3(0, 0, -L - extra) - PIVOT

func _fire() -> void:
	chamber = EMPTY
	var b = barrel()
	var dev = b.muzzle_item()
	var suppressed: bool = dev != null and dev.kind == "suppressor" and dev.is_seated()
	var muzzle: Vector3 = upper.global_transform * muzzle_local_upper()
	var dir := -global_transform.basis.z.normalized()
	var excl: Array[RID] = [get_rid()]
	for h in [grip_hand, fore_hand]:
		if h and is_instance_valid(h):
			excl.append(h.get_rid())
	var bal := get_tree().get_first_node_in_group("ballistics")
	if bal:
		bal.fire(muzzle, dir, b.barrel_info().velocity, 0.62, excl)
	_sfx("shot_suppressed" if suppressed else "m4_shot", -3.0 if suppressed else 0.0, 1.15 if suppressed else 1.0, muzzle)
	var bb := global_transform.basis
	apply_impulse(bb.z * 2.2, bb * Vector3(0, 0.05, 0.0))
	show_flash(suppressed)
	_cycle_t = 0.0
	if Jam.roll(self):
		# stovepipe: the case is caught in the port, nothing feeds, the bolt stays short of battery
		jammed = true
		_auto_t = 999.0
		if _stovepipe == null:
			_stovepipe = Jam.stovepipe(upper, RoundScript.get_556_mesh(), PORT - PIVOT + Vector3(-0.004, 0.012, -0.004))
			_stovepipe.scale = Vector3(1, 1, 0.78)
		_stovepipe.visible = true
		Jam.feel(self, grip_hand)
		_apply_visuals()
		return
	_eject(true)
	# gas cycles the bolt: feed the next round or lock back on an empty mag
	if mag_latched():
		if not mag().take_round():
			bolt_open = true
			_sfx("m4_dry", -6.0, 0.9)
		else:
			chamber = LIVE
	_apply_visuals()

func _eject(spent: bool) -> void:
	var r := RoundScript.new()
	r.spent = spent
	r.caliber = "556"
	get_parent().add_child(r)
	r.global_transform = Transform3D(global_transform.basis * Basis(Vector3.UP, PI * 0.5), upper.global_transform * (PORT - PIVOT))
	var b := global_transform.basis
	r.linear_velocity = linear_velocity + b * Vector3(randf_range(2.2, 3.0), randf_range(0.8, 1.4), randf_range(0.3, 0.8))
	r.angular_velocity = Vector3(randf_range(-25, 25), randf_range(-25, 25), randf_range(-25, 25))
	r.add_collision_exception_with(self)

func _physics_process(delta: float) -> void:
	if selector == 2 and _trigger_val > 0.75 and grip_hand != null:
		_auto_t -= delta
		if _auto_t <= 0.0:
			if chamber == LIVE and can_fire():
				_fire()
				_auto_t = AUTO_INTERVAL
			elif _cycle_t < 1.0 and chamber == LIVE:
				_auto_t = 0.0      # bolt still cycling: try again next tick
			else:
				_auto_t = 999.0
	if _cycle_t < 1.0:
		_cycle_t = minf(1.0, _cycle_t + delta / 0.07)
		var c = bcg()
		if c and hinge <= 0.001:
			c.progress = (0.0 if not bolt_open else CHARGE_STROKE) + sin(_cycle_t * PI) * 0.35 * (0.0 if bolt_open else 1.0)
			if bolt_open:
				c.progress = CHARGE_STROKE
			elif jammed:
				c.progress = maxf(c.progress, JAM_BOLT)
			c._place()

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
	if _label_t > 0.0:
		_label_t -= delta
		if _label_t <= 0.0:
			_label.visible = false
	_update_chamber_round()

## Press check: the extractor holds the chambered round on the bolt face, so easing the charging
## handle back a little shows it in the ejection port (a full pull still throws it out).
func _update_chamber_round() -> void:
	if _ch_round == null:
		_ch_round = MeshInstance3D.new()
		_ch_round.mesh = RoundScript.get_556_mesh()
		_ch_round.visible = false
		add_child(_ch_round)
	var c = bcg()
	var want: Node = c if c != null else self
	if _ch_round.get_parent() != want:
		_ch_round.get_parent().remove_child(_ch_round)
		want.add_child(_ch_round)
	# BCG local = gun space - (0,0,0.12); bolt face at gun z 0.012, round is centred, tip -Z
	_ch_round.position = Vector3(0, 0, 0.012 - 0.12 - 0.0285)
	_ch_round.visible = c != null and chamber == LIVE

func _apply_visuals() -> void:
	upper.transform = Transform3D(Basis(Vector3.RIGHT, -hinge), PIVOT)
	_pin.transform = Transform3D(_pin_rest.basis, _pin_rest.origin + Vector3(-pin_out * PIN_TRAVEL, 0, 0))
	_selector_node.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5 * selector) * _selector_rest.basis, _selector_rest.origin)
	for cs in _upper_shapes:
		cs.transform = upper.transform * (cs.get_meta("local") as Transform3D)
	var b = barrel()
	for cs in _barrel_shapes:
		cs.transform = upper.transform * Transform3D(Basis(), -PIVOT) * (cs.get_meta("local") as Transform3D)
	var c = bcg()
	if c and bolt_open and hinge <= 0.001:
		c.progress = CHARGE_STROKE
		c._place()
	elif c and jammed and hinge <= 0.001 and c.progress < JAM_BOLT:
		c.progress = JAM_BOLT
		c._place()

# ------------------------------------------------------------------ spawning helpers

## Puts a complete, ready-to-charge rifle together.
func assemble_default(spawn: Callable) -> void:
	var b = spawn.call("barrel_14")
	b.seat_on(upper, "barrel")
	var fh = spawn.call("flash_hider")
	fh.seat_on(b, "muzzle")
	var ch = spawn.call("charging_handle")
	ch.seat_on(upper, "charging_handle")
	var c = spawn.call("bcg")
	c.seat_on(upper, "bcg")
	var m = spawn.call("mag")
	m.seat_on(self, "mag")
	_update_barrel_shapes()

## On-gun readout: chambered + magazine.
func ammo_text() -> String:
	var m = mag()
	return "%d+%s" % [1 if chamber == LIVE else 0, str(m.rounds) if m else "-"] + (" JAM" if jammed else "")
