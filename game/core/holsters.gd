extends Node3D
## Body storage that rides on the player:
##   back_l / back_r  - over the shoulders, big guns (Remington, M4, shotgun), muzzle up
##   chest_l / chest_r, hip_l / hip_r - light things (knife, mags, spawn gun), hanging down
## Let go of something near a free slot that fits it and it snaps in; grab it there to take it out.
## Plus the ammo pouch on the belt: grab into it for ammo that fits the gun in your other hand
## (or the last gun you held): .30-06 round, loaded M4 mag, or a 12 ga shell.

const PartScript := preload("res://game/weapons/parts/part.gd")
const Spawn := preload("res://game/content/spawnables.gd")

const BIG_GUNS := ["remington700", "m4", "shotgun"]
const SNAP_BIG := 0.26
const SNAP_LIGHT := 0.2
const POUCH_REACH := 0.1

var player: Node3D
var slots := {}            # name -> {"big": bool, "item": RigidBody3D, "marker": MeshInstance3D}
var last_gun := ""
var _saved := {}           # item -> [layer, mask]
var _pouch: MeshInstance3D

func _ready() -> void:
	add_to_group("holsters")
	for n in ["back_l", "back_r"]:
		slots[n] = {"big": true, "item": null}
	for n in ["chest_l", "chest_r", "hip_l", "hip_r"]:
		slots[n] = {"big": false, "item": null}
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.albedo_color = Color(0.55, 0.85, 1.0, 0.28)
	mm.no_depth_test = true
	for n in slots:
		var m := MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = 0.045 if slots[n].big else 0.032
		s.height = s.radius * 2.0
		s.radial_segments = 12
		s.rings = 6
		m.mesh = s
		m.material_override = mm
		m.visible = false
		add_child(m)
		slots[n].marker = m
	# belt ammo pouch
	_pouch = MeshInstance3D.new()
	var bx := BoxMesh.new()
	bx.size = Vector3(0.09, 0.075, 0.045)
	_pouch.mesh = bx
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.2, 0.22, 0.14)
	pm.roughness = 0.9
	_pouch.material_override = pm
	add_child(_pouch)

func setup_hands(hands: Array) -> void:
	for h in hands:
		h.released.connect(_on_released.bind(h))
		h.grabbed.connect(_on_grabbed.bind(h))

# ------------------------------------------------------------------ body frame

## Default slot spots in the body frame (x right, y up from the eyes, z forward); "_l" mirrors x.
const BASE := {
	"back": Vector3(0.16, -0.3, -0.17),
	"chest": Vector3(0.1, -0.36, 0.15),
	"hip": Vector3(0.21, -0.8, 0.02),
}
const POUCH := Vector3(0.09, -0.62, 0.14)

var adjust_mode := false      # settings: grab a slot marker and move it
var _torso_yaw := 0.0
var _torso_init := false
var _torso_tick := -1
var _drag := {}               # hand -> slot name being moved

func _settings() -> Node:
	return get_tree().get_first_node_in_group("settings") if is_inside_tree() else null

func _lefty() -> bool:
	var st := _settings()
	return st != null and st.left_handed and player != null and player.get("xr_active") != null

## Body frame: eye position + a torso yaw that lags the head (look around without your hips
## swinging along; it catches up when you turn past ~35 degrees or keep looking one way).
func _frame() -> Dictionary:
	var head: Vector3 = player.head_position()
	var cam: Basis = player.camera.global_transform.basis
	var fwd := -cam.z
	fwd.y = 0.0
	if fwd.length() < 0.01:
		fwd = -cam.y if cam.y.y < 0 else cam.y   # looking straight up/down
		fwd.y = 0.0
	if fwd.length() < 0.01:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var head_yaw := atan2(-fwd.x, -fwd.z)
	var tick := Engine.get_physics_frames()
	if not _torso_init or not player.has_method("calibrate_height"):
		_torso_yaw = head_yaw
		_torso_init = true
	elif tick != _torso_tick:
		_torso_tick = tick
		var d := wrapf(head_yaw - _torso_yaw, -PI, PI)
		if absf(d) > deg_to_rad(35.0):
			_torso_yaw += d - signf(d) * deg_to_rad(35.0)
		_torso_yaw += wrapf(head_yaw - _torso_yaw, -PI, PI) * clampf(get_physics_process_delta_time() * 1.2, 0.0, 1.0)
	var tf := Vector3(-sin(_torso_yaw), 0.0, -cos(_torso_yaw))
	var right := tf.cross(Vector3.UP).normalized()
	return {"head": head, "fwd": tf, "right": right}

## Slot offset in the body frame (defaults + the player's own adjustment, mirrored for lefties).
func slot_local(n: String) -> Vector3:
	var kind := n.split("_")[0]
	var side := -1.0 if n.ends_with("_l") else 1.0
	var b: Vector3 = BASE[kind]
	var p := Vector3(b.x * side, b.y, b.z)
	var st := _settings()
	if st and st.holster_offsets.has(n):
		p += st.holster_offsets[n]
	if _lefty():
		p.x = -p.x
	return p

func _to_world(f: Dictionary, l: Vector3) -> Vector3:
	return f.head + f.right * l.x + Vector3.UP * l.y + f.fwd * l.z

## Where an item's grip point sits in slot n, and which way it points.
func slot_xform(n: String, f: Dictionary = {}) -> Transform3D:
	if f.is_empty():
		f = _frame()
	var fwd: Vector3 = f.fwd
	var right: Vector3 = f.right
	var l := slot_local(n)
	var side := signf(l.x) if absf(l.x) > 0.001 else 1.0
	var pos := _to_world(f, l)
	var z: Vector3
	var y: Vector3
	if n.begins_with("back"):
		z = (Vector3.UP + right * side * 0.22 - fwd * 0.12).normalized()
		y = -fwd
	elif n.begins_with("chest"):
		z = (Vector3.UP - right * side * 0.35).normalized()
		y = fwd
	else:
		z = Vector3.UP
		y = fwd if side > 0 else -fwd
	var x := y.cross(z).normalized()
	y = z.cross(x).normalized()
	return Transform3D(Basis(x, y, z), pos)

func pouch_global(f: Dictionary = {}) -> Vector3:
	if f.is_empty():
		f = _frame()
	var p := POUCH
	if _lefty():
		p.x = -p.x
	return _to_world(f, p)

# ------------------------------------------------------------------ moving slots (settings)

func set_adjust_mode(on: bool) -> void:
	adjust_mode = on
	_drag.clear()

func reset_offsets() -> void:
	var st := _settings()
	if st:
		st.holster_offsets = {}
		st.save()

func _adjust(f: Dictionary) -> void:
	var st := _settings()
	for h in [player.left_hand, player.right_hand]:
		if h == null or is_instance_valid(h.held):
			continue   # (the hand holding the spawn gun isn't dragging anything)
		var gripping: bool = h.controller.get_float("grip") > 0.6
		if gripping and not _drag.has(h):
			var best := ""
			var bd := 0.12
			for n in slots:
				var d := slot_xform(n, f).origin.distance_to(h.global_position)
				if d < bd:
					bd = d
					best = n
			if best != "":
				_drag[h] = best
		elif not gripping and _drag.has(h):
			_drag.erase(h)
			if st:
				st.save()
		if _drag.has(h) and st:
			var n: String = _drag[h]
			# hand position back into the body frame -> new offset from the default spot
			var rel: Vector3 = h.global_position - f.head
			var l := Vector3(rel.dot(f.right), rel.y, rel.dot(f.fwd))
			if _lefty():
				l.x = -l.x
			var kind := n.split("_")[0]
			var side := -1.0 if n.ends_with("_l") else 1.0
			var b: Vector3 = BASE[kind]
			st.holster_offsets[n] = l - Vector3(b.x * side, b.y, b.z)

# ------------------------------------------------------------------ classification

static func root_of(b: Node) -> Node:
	if b and b.has_method("get_gun") and not (b.has_meta("part") and b.host == null):
		var g = b.get_gun()
		if g:
			return g
	return b

func is_big(b: Node) -> bool:
	return b.is_in_group("guns") and String(b.get_meta("gun", "")) in BIG_GUNS

func is_light(b: Node) -> bool:
	if b.has_method("put_in_sheath") or b.has_meta("light_weapon") or b.has_meta("spawn_gun"):
		return true
	return b.has_meta("part") and b.has_method("is_mag") and b.is_mag() and b.host == null

func is_holstered(b: Node) -> bool:
	return b != null and b.has_meta("holstered")

# ------------------------------------------------------------------ putting things away

func _on_released(b: RigidBody3D, kind: String, hand: Node) -> void:
	if not is_instance_valid(b) or kind in ["round", "control", "bolt"]:
		return
	var item: Node = root_of(b)
	if not (item is RigidBody3D) or is_holstered(item):
		return
	# still held by the other hand (e.g. fore-end) -> not being put away
	for h in [player.left_hand, player.right_hand]:
		if h != hand and is_instance_valid(h.held) and root_of(h.held) == item:
			return
	if "sheath" in item and item.sheath != null:
		return
	if item.has_method("put_in_sheath"):
		var sh := get_tree().get_first_node_in_group("sheath")
		if sh and sh.mouth_global().distance_to(item.global_position) < 0.16:
			return   # the knife's own sheath takes it
	var big := is_big(item)
	if not big and not is_light(item):
		return
	var at: Vector3 = hand.global_position
	var f := _frame()
	var best := ""
	var bd := SNAP_BIG if big else SNAP_LIGHT
	for n in slots:
		if slots[n].big != big or slots[n].item != null:
			continue
		# back slots only take it when your hand is really reaching behind the shoulder
		# (letting go of a rifle while aiming must never stow it)
		if n.begins_with("back") and (at - f.head).dot(f.fwd) > -0.02:
			continue
		var d := slot_xform(n, f).origin.distance_to(at)
		if d < bd:
			bd = d
			best = n
	if best != "":
		call_deferred("store", item, best)
		if hand.has_method("haptic"):
			hand.haptic(0.35, 0.04, 90.0)

func store(item: RigidBody3D, n: String) -> void:
	if not is_instance_valid(item) or slots[n].item != null:
		return
	slots[n].item = item
	item.set_meta("holstered", n)
	_saved[item] = [item.collision_layer, item.collision_mask]
	item.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	item.freeze = true
	item.collision_layer = 0
	item.collision_mask = 0
	item.linear_velocity = Vector3.ZERO
	item.angular_velocity = Vector3.ZERO
	_place(n)
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("plastic", item.global_position, -10.0, 0.8)

## Called by a hand right before it grabs something: frees it if it's in a slot.
func unholster(b: Node) -> void:
	var item: Node = root_of(b)
	if not is_holstered(item):
		return
	var n := String(item.get_meta("holstered"))
	item.remove_meta("holstered")
	slots[n].item = null
	var lm: Array = _saved.get(item, [2, 1 | 2 | 4])
	_saved.erase(item)
	item.collision_layer = lm[0]
	item.collision_mask = lm[1]
	item.freeze = false

func _on_grabbed(b: RigidBody3D, kind: String, _hand: Node) -> void:
	if kind == "round":
		return
	var item: Node = root_of(b)
	if is_instance_valid(item) and item.is_in_group("guns"):
		last_gun = String(item.get_meta("gun", ""))

## Grab anywhere on a holstered item: the stored item whose model is closest to the palm (or null).
func holstered_near(palm: Vector3, reach := 0.08) -> RigidBody3D:
	var best: RigidBody3D = null
	var bd := reach
	for n in slots:
		var it: RigidBody3D = slots[n].item
		if not is_instance_valid(it):
			continue
		var d := slot_xform(n).origin.distance_to(palm)
		for mi in it.find_children("*", "MeshInstance3D", true, false):
			if not (mi as MeshInstance3D).visible or (mi as MeshInstance3D).mesh == null:
				continue
			var lp: Vector3 = (mi as MeshInstance3D).global_transform.affine_inverse() * palm
			var bb: AABB = (mi as MeshInstance3D).get_aabb()
			var cl := lp.clamp(bb.position, bb.end)
			d = minf(d, (cl - lp).length())
		if d < bd:
			bd = d
			best = it
	return best

## The item's own handle (grip) if it has one the hand may take.
func grip_area_of(it: Node, hand: Node) -> Area3D:
	var fallback: Area3D = null
	for a in it.find_children("*", "Area3D", true, false):
		if not a.has_meta("grab_point") or a.get_meta("owner", null) != it:
			continue
		var k := String(a.get_meta("grab_point"))
		if not it.can_grab_point(k, hand):
			continue
		if k == "grip":
			return a
		if fallback == null:
			fallback = a
	return fallback

# ------------------------------------------------------------------ ammo pouch

## A hand closed on the pouch: spawn ammo for the gun in the other hand. Returns true if it did.
func pouch_take(hand: Node, palm: Vector3) -> bool:
	if palm.distance_to(pouch_global()) > POUCH_REACH:
		return false
	var gun := last_gun
	var other = player.left_hand if hand == player.right_hand else player.right_hand
	if other and is_instance_valid(other.held):
		var r = root_of(other.held)
		if r.is_in_group("guns"):
			gun = String(r.get_meta("gun", ""))
	var id := "round"
	match gun:
		"m4":
			id = "mag"
		"shotgun":
			id = "shell12"
		"pistol":
			id = "pmag"
	var main := get_parent()
	var it: Node3D = Spawn.spawn(id, main, Transform3D(hand.global_transform.basis, palm))
	if it == null:
		return false
	var sfx := get_tree().get_first_node_in_group("sfx")
	if sfx:
		sfx.play("plastic", palm, -12.0, 1.2)
	return true

# ------------------------------------------------------------------ following the body

func _place(n: String, f: Dictionary = {}) -> void:
	var item: RigidBody3D = slots[n].item
	if not is_instance_valid(item):
		slots[n].item = null
		return
	var xf := slot_xform(n, f)
	var off := Transform3D()
	if item.has_method("grip_local"):
		off = item.grip_local().affine_inverse()
	item.global_transform = xf * off
	PartScript.sync_frozen(item)

func _follow() -> void:
	if player == null:
		return
	var f := _frame()
	for n in slots:
		if slots[n].item != null:
			_place(n, f)
	_pouch.global_transform = Transform3D(Basis.looking_at(f.fwd, Vector3.UP), pouch_global(f))

func _physics_process(_delta: float) -> void:
	_follow()

func _process(_delta: float) -> void:
	_follow()
	# ghost markers for the free slots that fit what you're holding
	var f := _frame()
	var showing := {}
	for h in [player.left_hand, player.right_hand]:
		if h == null or not is_instance_valid(h.held) or h.held_kind == "round":
			continue
		var item: Node = root_of(h.held)
		var big := is_big(item)
		if not big and not is_light(item):
			continue
		for n in slots:
			if slots[n].big == big and slots[n].item == null:
				var d := slot_xform(n, f).origin.distance_to(h.global_position)
				showing[n] = minf(showing.get(n, 9.0), d)
	if adjust_mode:
		_adjust(f)
		for n in slots:
			showing[n] = 0.0 if _drag.values().has(n) else 0.5
	for n in slots:
		var m: MeshInstance3D = slots[n].marker
		m.visible = showing.has(n) and showing[n] < 0.6
		if m.visible:
			m.global_position = slot_xform(n, f).origin
			var near: bool = showing[n] < (SNAP_BIG if slots[n].big else SNAP_LIGHT)
			m.scale = Vector3.ONE * (1.35 if near else 1.0)
