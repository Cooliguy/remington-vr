extends Node
## Flat-screen (PC, no headset) controls. Drives the same fake controllers the VR hands follow,
## so every gun / grab / holster mechanic works unchanged.
##   Mouse look        WASD move, Shift sprint
##   E                 grab / let go (right hand; point at far things to pull them in)
##   Left click        trigger            Right click   aim down sights
##   Q                 support hand on the fore-end (two-handed) / let go
##   R                 reload (one key)   F   "A" button (mag release, break shotgun, spawn menu)
##   V                 "B" button (spawn gun: delete)
##   X                 holster what you hold     1-6  draw from back L/R, chest L/R, hip L/R
##   Tab               spawn gun + menu   Esc  free the mouse

const SLOT_KEYS := {KEY_1: "back_l", KEY_2: "back_r", KEY_3: "chest_l", KEY_4: "chest_r", KEY_5: "hip_l", KEY_6: "hip_r"}
const SENS := 0.0022
## Where your eye goes when aiming, in each gun's own space (sight line above the bore, behind the
## rear sight / scope). The gun is brought up so this point sits exactly at the camera.
const ADS_EYE := {
	"m4": Vector3(0.0, 0.054, 0.27),
	"remington700": Vector3(0.0, 0.088, 0.42),
	"remington_irons": Vector3(0.0, 0.032, 0.42),
	"shotgun": Vector3(0.0, 0.026, 0.21),
	"pistol": Vector3(0.0, 0.0158, 0.5),
}

var player: Node3D
var _pitch := 0.0
var _right_grab := false
var _left_grab := false
var _ads := 0.0
var _hint: Label

func setup(p: Node3D) -> void:
	player = p

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var cl := CanvasLayer.new()
	add_child(cl)
	var cross := Label.new()
	cross.text = "+"
	cross.add_theme_font_size_override("font_size", 22)
	cross.set_anchors_preset(Control.PRESET_CENTER)
	cross.position -= Vector2(6, 14)
	cl.add_child(cross)
	_hint = Label.new()
	_hint.text = "WASD move · E grab · LMB shoot · RMB aim · R reload · Q two-hand · F A-button · X holster · 1-6 draw · Tab spawn gun · Esc mouse"
	_hint.add_theme_font_size_override("font_size", 14)
	_hint.modulate = Color(1, 1, 1, 0.7)
	_hint.position = Vector2(12, 8)
	cl.add_child(_hint)

func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		player.rotate_y(-e.relative.x * SENS)
		_pitch = clampf(_pitch - e.relative.y * SENS, -1.45, 1.45)
		player.camera.rotation.x = _pitch
	elif e is InputEventMouseButton and e.pressed and _escaped:
		_escaped = false
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_eat_click = true   # this click only grabs the mouse
		get_viewport().set_input_as_handled()
	elif e is InputEventKey and e.pressed and not e.echo:
		match e.keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				_escaped = true
			KEY_E:
				_right_grab = not _right_grab
				if _right_grab:
					_pull_crosshair()
			KEY_Q:
				_left_grab = not _left_grab
			KEY_R:
				var g := _held_gun()
				if g and g.has_method("flat_reload"):
					g.flat_reload()
			KEY_F:
				_tap(player.right_ctrl, "ax_button")
			KEY_V:
				_tap(player.right_ctrl, "by_button")
			KEY_X:
				_holster_held()
			KEY_TAB:
				_draw("hip_r", true)
			_:
				if SLOT_KEYS.has(e.keycode):
					_draw(SLOT_KEYS[e.keycode], false)

func _tap(c: Node, b: String) -> void:
	c.buttons[b] = true
	await get_tree().physics_frame
	await get_tree().physics_frame
	c.buttons[b] = false

func _holsters() -> Node:
	return player.right_hand.holsters_node if player.right_hand.holsters_node else get_tree().get_first_node_in_group("holsters")

func _held_gun() -> Node:
	var h = player.right_hand.held
	if not is_instance_valid(h):
		return null
	var hm := _holsters()
	return hm.root_of(h) if hm else h

func _holster_held() -> void:
	var item := _held_gun()
	var hm := _holsters()
	if item == null or hm == null:
		return
	var big: bool = hm.is_big(item)
	if not big and not hm.is_light(item):
		return
	for n in hm.slots:
		if hm.slots[n].big == big and hm.slots[n].item == null:
			_right_grab = false
			_left_grab = false
			player.right_hand.release()
			player.left_hand.release()
			hm.call_deferred("store", item, n)
			return

func _draw(slot: String, open_menu: bool) -> void:
	var hm := _holsters()
	if hm == null or not hm.slots.has(slot):
		return
	var item: RigidBody3D = hm.slots[slot].item
	if item == null:
		return
	if is_instance_valid(player.right_hand.held):
		_holster_held()
		await get_tree().physics_frame
		await get_tree().physics_frame
	hm.unholster(item)
	var hand = player.right_hand
	var off: Transform3D = item.grip_local().affine_inverse() if item.has_method("grip_local") else Transform3D()
	item.global_transform = (hand as Node3D).global_transform * off
	item.linear_velocity = Vector3.ZERO
	item.angular_velocity = Vector3.ZERO
	load("res://game/weapons/parts/part.gd").sync_frozen(item)
	# close the hand on it right now (before the solid hand can shove it away)
	_right_grab = true
	player.right_ctrl.floats["grip"] = 1.0
	hand._grip_down = true
	hand.try_grab()
	if open_menu:
		for i in 6:
			await get_tree().physics_frame
		if player.right_hand.held == item and item.has_method("button_a"):
			item.button_a()

func _physics_process(delta: float) -> void:
	if player == null:
		return
	# move
	var mv := Vector2(
		float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
		float(Input.is_key_pressed(KEY_W)) - float(Input.is_key_pressed(KEY_S)))
	if Input.is_key_pressed(KEY_SHIFT):
		mv *= 1.6
	player.left_ctrl.vectors["primary"] = mv.limit_length(1.6)
	# aim down sights: the gun comes up to the eye line
	var ads_want := 1.0 if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) and _held_gun() != null else 0.0
	_ads = move_toward(_ads, ads_want, delta * 6.0)
	var cam: Transform3D = player.camera.global_transform
	var hip := Vector3(0.17, -0.2, -0.36)
	var ads_pos := Vector3(0.0, -0.075, -0.3)
	var gg := _held_gun()
	if gg and gg.has_method("grip_local"):
		var key := String(gg.get_meta("gun", ""))
		if key == "remington700" and gg.has_method("mount_item") and gg.mount_item("top_rail") == null:
			key = "remington_irons"
		if ADS_EYE.has(key):
			# hand = camera * (grip - eye): puts the gun's eye point on the camera, gun along the view
			ads_pos = gg.grip_local().origin - ADS_EYE[key]
	player.right_ctrl.global_transform = cam * Transform3D(Basis(), hip.lerp(ads_pos, _ads))
	player.right_ctrl.floats["grip"] = 1.0 if _right_grab else 0.0
	var lmb := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	if not lmb:
		_eat_click = false
	player.right_ctrl.floats["trigger"] = 1.0 if lmb and not _eat_click else 0.0
	# guns always sit in the hand by their grip on PC (a far-grab can land on the fore-end)
	var hr = player.right_hand
	if is_instance_valid(hr.held) and String(hr.held_kind) != "grip":
		var root: Node = _held_gun()
		if root and root.has_method("grip_local") and root.has_method("can_grab_point") and root == hr.held:
			_regrip(root)
	# a grab that caught nothing doesn't stay "closed"
	if _right_grab and not is_instance_valid(player.right_hand.held) and player.right_hand.get("_far_target") == null:
		_miss_t += delta
		if _miss_t > 0.6:
			_right_grab = false
	else:
		_miss_t = 0.0
	# support hand: on the fore-end of what the right hand holds, else resting low-left
	var left := cam * Transform3D(Basis(), Vector3(-0.2, -0.28, -0.32))
	var g := _held_gun()
	if _left_grab and g:
		var fa := _fore_area(g)
		if fa:
			left = Transform3D(cam.basis, fa.global_position)
	elif _left_grab and g == null:
		_left_grab = false
	player.left_ctrl.global_transform = left
	player.left_ctrl.floats["grip"] = 1.0 if _left_grab else 0.0

var _miss_t := 0.0
var _eat_click := false
var _escaped := false

## E on something out of reach: pull whatever the crosshair is on into the right hand.
func _pull_crosshair() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	var hand = player.right_hand
	if is_instance_valid(hand.held) or not _right_grab:
		return
	var cam: Transform3D = player.camera.global_transform
	var q := PhysicsRayQueryParameters3D.create(cam.origin, cam.origin - cam.basis.z * 7.0, 1 | 2 | 4)
	var ex: Array[RID] = [player.get_rid(), player.left_hand.get_rid(), hand.get_rid()]
	q.exclude = ex
	var hit := player.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var b = hit.collider
	if b is RigidBody3D and b.freeze and b.has_method("get_gun") and b.get_gun() != null:
		b = b.get_gun()   # a mounted part -> the gun it's on
	if b is RigidBody3D and not b.freeze and not b.has_meta("is_hand") and (b as RigidBody3D).mass < 60.0:
		_miss_t = -1.5   # give the pull time to land
		hand._start_pull(b)

func _regrip(item: RigidBody3D) -> void:
	var hand = player.right_hand
	hand.release()
	item.global_transform = (hand as Node3D).global_transform * item.grip_local().affine_inverse()
	item.linear_velocity = Vector3.ZERO
	item.angular_velocity = Vector3.ZERO
	load("res://game/weapons/parts/part.gd").sync_frozen(item)
	hand._grip_down = true
	hand.try_grab()

func _fore_area(g: Node) -> Area3D:
	for a in g.find_children("*", "Area3D", true, false):
		if a.get_meta("grab_point", "") == "fore" and a.get_meta("owner", null) == g:
			return a
	return null
