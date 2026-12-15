extends RigidBody3D
## M1911-style .45 ACP pistol, 7-round single-stack magazine, external hammer.
##   Grip it, rack the slide with the other hand (grab the rear serrations, pull back, let go):
##   pulling it all the way back ejects what's in the chamber, letting it fly forward feeds the
##   next round. Trigger fires; the slide cycles itself and locks back on an empty mag.
##   A (gun hand): drop the magazine.   B (gun hand): slide release (when locked back).
## Magazines are "pmag" parts: push one up into the grip until it clicks.

const MODEL := preload("res://game/weapons/pistol/pistol.glb")
const RoundScript := preload("res://game/weapons/round.gd")
const PartScript := preload("res://game/weapons/parts/part.gd")
const FLASH_TEX := preload("res://game/textures/muzzle_flash.png")

const GRIP_POS := Vector3(0.0, -0.06, 0.0376)
const MUZZLE := Vector3(0.0, 0.0, -0.131)
const SLIDE_TRAVEL := 0.034
const SLIDE_GRAB := Vector3(0.0, 0.0, 0.034)       # rear serrations (closed slide)
const PORT := Vector3(0.012, 0.005, -0.004)
const MAG_TOP := Vector3(0.0, -0.017, 0.024)
const RAKE := deg_to_rad(18.0)
const HAMMER_DOWN := deg_to_rad(-40.0)
const CHAMBER_Z := -0.0047     # chambered round centre: its case head shows at the back of the port
const EJECT_AT := 0.86
const FEED_BELOW := 0.08
const VELOCITY := 260.0
const JAM_SLIDE := 0.3          # stovepipe: the slide rests here, on the caught case
const Jam := preload("res://game/weapons/jam.gd")
enum { EMPTY, LIVE, SPENT }

var chamber := EMPTY
var slide := 0.0              # 0 = in battery, 1 = all the way back
var slide_locked := false
var grip_hand: Node = null
var fore_hand: Node = null    # (no fore-end; kept for the shared gun code)
var slide_hand: Node = null
var mounts := {}

var _slide_node: Node3D
var _slide_rest := Transform3D()
var _ch_round: MeshInstance3D
var _racked := false          # went past the eject point during this stroke
var _grab_z0 := 0.0
var _auto_t := -1.0           # >= 0 while the slide cycles itself after a shot
var _trigger_armed := true
var _flash: MeshInstance3D
var _flash_t := 0.0
var _ammo_label: Label3D
var _hammer: Node3D
var _hammer_rest := Transform3D()
var hammer_cocked := false
var jammed := false
var _jam_pending := false
var _stovepipe: MeshInstance3D

func _ready() -> void:
	add_to_group("guns")
	add_to_group("mount_hosts")
	set_meta("gun", "pistol")
	set_meta("light_weapon", true)
	mass = 1.1
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.02, 0.02)
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	continuous_cd = true
	var pm := PhysicsMaterial.new()
	pm.friction = 0.8
	physics_material_override = pm
	var inst := MODEL.instantiate()
	add_child(inst)
	for n in ["PMag", "PMagRound", "Round9", "Round9Spent", "PMagWit0", "PMagWit1", "PMagWit2", "PMagWit3", "PMagWit4"]:
		var x := inst.find_child(n, true, false)
		if x:
			x.visible = false
	_slide_node = inst.find_child("Slide", true, false)
	_slide_rest = _slide_node.transform
	_hammer = inst.find_child("Hammer", true, false)
	if _hammer:
		_hammer_rest = _hammer.transform
	_ch_round = MeshInstance3D.new()
	_ch_round.mesh = PartScript.m4_mesh("Round9")
	_ch_round.position = Vector3(0, 0, CHAMBER_Z)
	_ch_round.visible = false
	add_child(_ch_round)
	mounts = {
		"mag": {"type": "well", "xf": Transform3D(Basis(), MAG_TOP), "axis": Vector3(0, -cos(RAKE), sin(RAKE)), "travel": 0.06,
			"accepts": ["pmag"], "item": null},
	}
	_box(Vector3(0.024, 0.026, 0.19), Vector3(0, 0.0, -0.034))
	_box(Vector3(0.022, 0.016, 0.155), Vector3(0, -0.019, -0.017))
	var grip := _box(Vector3(0.03, 0.095, 0.048), Vector3(0, -0.073, 0.047))
	grip.rotation.x = -RAKE
	_add_grab("grip", 0.05, GRIP_POS, 0.0)
	var a := _add_grab("control", 0.035, SLIDE_GRAB, 0.0)
	a.set_meta("control", "slide")
	_build_flash()
	_apply_visuals()

func _box(size: Vector3, pos: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	cs.shape = b
	cs.position = pos
	add_child(cs)
	return cs

func _add_grab(kind: String, r: float, pos: Vector3, prio: float) -> Area3D:
	var a := Area3D.new()
	a.collision_layer = 64
	a.collision_mask = 0
	a.monitoring = false
	a.set_meta("grab_point", kind)
	a.set_meta("owner", self)
	a.set_meta("priority", prio)
	var cs := CollisionShape3D.new()
	var s := SphereShape3D.new()
	s.radius = r
	cs.shape = s
	a.add_child(cs)
	a.position = pos
	add_child(a)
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
	_flash.position = MUZZLE + Vector3(0, 0, -0.04)
	add_child(_flash)

func _sfx(id: String, db := 0.0, pitch := 1.0) -> void:
	var s := get_tree().get_first_node_in_group("sfx") if is_inside_tree() else null
	if s:
		s.play(id, global_position, db, pitch)

# ------------------------------------------------------------------ API used by hands / parts

func grip_local() -> Transform3D:
	return Transform3D(Basis(), GRIP_POS)

func get_gun() -> PhysicsBody3D:
	return self

func muzzle_global() -> Transform3D:
	return global_transform * Transform3D(Basis(), MUZZLE)

func mag():
	return mounts.mag.item

func can_grab_point(kind: String, hand: Node) -> bool:
	match kind:
		"grip":
			return grip_hand == null
		"control":
			return grip_hand != hand and slide_hand == null
	return false

func on_hand_grab(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			grip_hand = hand
			_trigger_armed = false
		"control":
			slide_hand = hand
			_grab_z0 = to_local(hand.ctrl_xform().origin).z - slide * SLIDE_TRAVEL

func on_hand_release(hand: Node, kind: String) -> void:
	match kind:
		"grip":
			if grip_hand == hand:
				grip_hand = null
		"control":
			if slide_hand == hand:
				slide_hand = null
				if slide_locked:
					slide_locked = false   # slingshot: grab the locked slide, let go -> it flies home

## The support hand pulls the slide straight back along the bore.
func drive_control(c: String, ctrl: Transform3D, _hand: Node) -> void:
	if c != "slide":
		return
	var z := to_local(ctrl.origin).z - _grab_z0
	var s := clampf(z / SLIDE_TRAVEL, 0.0, 1.0)
	if slide_locked:
		return   # locked back: it stays put until you let go (slingshot) or press B
	_set_slide(s)

func control_grab_global(_c: String) -> Vector3:
	return global_transform * (SLIDE_GRAB + Vector3(0, 0, slide * SLIDE_TRAVEL))

func mount_allowed(n: String, p, _seated: bool) -> bool:
	return n == "mag" and p.kind == "pmag"

func on_mount_changed(n: String) -> void:
	if n == "mag" and mag() != null:
		_sfx("m4_mag_in", -4.0, 1.35)

## A: drop the mag.
func button_a() -> void:
	var m = mag()
	if m:
		m.locked = false
		m._slide_v = 0.6
		_sfx("m4_mag_out", -4.0, 1.35)

## B: slide release.
func button_b() -> void:
	if slide_locked:
		slide_locked = false
		_sfx("m4_ch_return", -2.0, 1.3)

# ------------------------------------------------------------------ cycling

func _set_slide(s: float) -> void:
	var prev := slide
	slide = s
	if slide > 0.3:
		hammer_cocked = true   # the slide rides over the hammer and cocks it
	if slide >= EJECT_AT and prev < EJECT_AT and _jam_pending:
		# stovepipe: the case doesn't clear the port; the slide comes back onto it, nothing feeds
		_jam_pending = false
		jammed = true
		chamber = EMPTY
		_racked = false
		_auto_t = -1.0
		if _stovepipe == null:
			_stovepipe = Jam.stovepipe(_slide_node, PartScript.m4_mesh("Round9Spent"), Vector3(0.006, 0.014, -0.002))
		_stovepipe.visible = true
		Jam.feel(self, grip_hand)
		return
	if slide >= EJECT_AT and prev < EJECT_AT:
		_racked = true
		if jammed:
			jammed = false     # tap-rack: the caught case flies out
			if _stovepipe:
				_stovepipe.visible = false
			_eject(true)
		_sfx("m4_rack", -5.0, 1.45)
		if chamber != EMPTY:
			_eject(chamber == SPENT)
			chamber = EMPTY
		# empty mag at the back of the stroke: the follower pushes the slide stop up
		var m = mag()
		if m != null and m.rounds <= 0:
			slide_locked = true
	elif slide <= FEED_BELOW and prev > FEED_BELOW and _racked:
		_racked = false
		_sfx("m4_ch_return", -4.0, 1.4)
		var m2 = mag()
		if chamber == EMPTY and m2 != null and m2.take_round():
			chamber = LIVE

func _eject(spent_case: bool) -> void:
	var r: RigidBody3D = RoundScript.new()
	r.caliber = "9mm"
	r.spent = spent_case
	get_parent().add_child(r)
	var b := global_transform.basis
	r.global_transform = Transform3D(b, global_transform * PORT)
	r.linear_velocity = linear_velocity + b * Vector3(randf_range(1.6, 2.4), randf_range(1.2, 1.8), randf_range(0.2, 0.6))
	r.angular_velocity = b.y * randf_range(-30, 30)
	r.add_collision_exception_with(self)

func set_trigger(v: float) -> void:
	if v < 0.35:
		_trigger_armed = true
	elif v > 0.75 and _trigger_armed:
		_trigger_armed = false
		pull_trigger()

func pull_trigger() -> void:
	if slide > 0.03 or _auto_t >= 0.0 or not hammer_cocked:
		return   # out of battery / hammer already down: the trigger does nothing
	hammer_cocked = false
	if chamber != LIVE:
		_sfx("m4_dry", -8.0, 1.5)
		_apply_visuals()
		return
	chamber = SPENT
	var mz := muzzle_global()
	var fwd := -mz.basis.z.normalized()
	var excl: Array[RID] = [get_rid()]
	for h in [grip_hand, slide_hand]:
		if h and is_instance_valid(h):
			excl.append(h.get_rid())
	var bal := get_tree().get_first_node_in_group("ballistics")
	if bal:
		bal.fire(mz.origin, fwd, VELOCITY, 0.45, excl)
	_sfx("m4_shot", 1.0, 0.92)
	_jam_pending = Jam.roll(self)
	apply_impulse(global_transform.basis.z * 1.6, global_transform.basis * Vector3(0, 0.02, 0))
	show_flash()
	_auto_t = 0.0     # the slide cycles itself

## Muzzle flash (also replayed on guests' copies) + recoil / haptics for whoever holds it.
func show_flash(_sup := false, _i := 0) -> void:
	_flash_t = 0.05
	_flash.rotation.z = randf() * TAU
	_flash.visible = true
	preload("res://game/weapons/gun_feel.gd").shot(self)
	var sy := get_tree().get_first_node_in_group("sync")
	if sy:
		sy.fx_flash(self, [false, 0])

func _physics_process(delta: float) -> void:
	if has_meta("net_puppet"):
		return
	if _auto_t >= 0.0:
		# blowback: back in ~25 ms, forward in ~35 ms
		_auto_t += delta
		var s := _auto_t / 0.025 if _auto_t < 0.025 else 1.0 - (_auto_t - 0.025) / 0.035
		if slide_locked:
			s = 1.0
		_set_slide(clampf(s, 0.0, 1.0))
		if _auto_t > 0.06 or slide_locked:
			_auto_t = -1.0
	elif slide_hand == null and not slide_locked and slide > (JAM_SLIDE if jammed else 0.0):
		# let go of the slide: the recoil spring slams it home (or onto the caught case)
		_set_slide(maxf(JAM_SLIDE if jammed else 0.0, slide - delta * 9.0))
	elif slide_locked and slide < 1.0 and slide_hand == null:
		_set_slide(1.0)
	_apply_visuals()

func _process(delta: float) -> void:
	if _flash_t > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0:
			_flash.visible = false
	if _ammo_label == null:
		_ammo_label = preload("res://game/weapons/gun_feel.gd").add_counter(self)
	preload("res://game/weapons/gun_feel.gd").update_counter(self, _ammo_label)

func _apply_visuals() -> void:
	_slide_node.transform = Transform3D(Basis(), Vector3(0, 0, slide * SLIDE_TRAVEL)) * _slide_rest
	if _hammer:
		# cocked = modelled pose; down = rotated forward onto the firing pin. The slide also pushes it back.
		var push := clampf(slide * 3.0, 0.0, 1.0)
		var ang := 0.0 if hammer_cocked else HAMMER_DOWN * (1.0 - push)
		_hammer.transform = _hammer_rest * Transform3D(Basis(Vector3.RIGHT, ang), Vector3.ZERO)
	# the chambered round sits in the barrel; once the slide is back it's visible in the port
	_ch_round.visible = chamber == LIVE and slide < EJECT_AT

## On-gun readout: chambered + magazine.
func ammo_text() -> String:
	var m = mag()
	var t := "%d+%s" % [1 if chamber == LIVE else 0, str(m.rounds) if m else "-"]
	return t + (" LOCK" if slide_locked else "") + (" JAM" if jammed else "")

## Flat-screen (PC) one-key reload: fresh mag, slide forward on a round.
func flat_reload() -> void:
	var m = mag()
	if m == null or m.rounds <= 0:
		if m:
			m.detach()
		var sp = load("res://game/content/spawnables.gd")
		var nm = sp.spawn("pmag", get_parent(), global_transform)
		if nm:
			nm.seat_on(self, "mag")
	if chamber != LIVE:
		var m2 = mag()
		if chamber == SPENT:
			_eject(true)
		chamber = LIVE if m2 and m2.take_round() else EMPTY
	slide_locked = false
	slide = 0.0
	hammer_cocked = true
	if jammed:
		jammed = false
		if _stovepipe:
			_stovepipe.visible = false
		_eject(true)
	_sfx("m4_ch_return", -3.0, 1.4)
	_apply_visuals()
