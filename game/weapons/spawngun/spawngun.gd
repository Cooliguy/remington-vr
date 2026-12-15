extends RigidBody3D
## Spawn gun (replaces the wrist menu).
##   A (the reload button)  open / close the floating menu
##   trigger                 menu open: pick the entry you aim at | menu closed: spawn it where the laser lands
##   B                       delete what you're aiming at (dummies, guns, props, ammo)
## Rides on the right hip at the start (it's a light item: chest + hip holsters take it).

const MODEL := preload("res://game/weapons/spawngun/spawngun.glb")
const Spawn := preload("res://game/content/spawnables.gd")

const GRIP_POS := Vector3(0.0, -0.045, 0.026)
const MUZZLE := Vector3(0.0, 0.012, -0.195)
const RANGE := 8.0
const COLS := 3
const CELL := Vector2(0.15, 0.052)
const ENTRIES := [
	["dummy", "DUMMY"], ["len", "LEN"], ["thepa", "THEPA"],
	["remington", "REMINGTON"], ["m4", "M4"], ["shotgun", "SHOTGUN"],
	["pistol", "1911"], ["pmag", "PISTOL MAG"], ["round9", ".45 ACP x10"],
	["knife", "KNIFE"], ["round", ".30-06 x5"], ["round556", "5.56 x10"],
	["mag", "M4 MAG"], ["shell12", "12 GA x6"], ["m4_parts", "M4 PARTS"],
	["scope", "SCOPE"], ["suppressor", "SUPPRESSOR"], ["bipod", "BIPOD"],
	["laser", "LASER"], ["clean", "CLEAN BLOOD"], ["reset", "RESET SCENE"],
	["mp", "MULTIPLAYER >"], ["settings", "SETTINGS >"],
]
const LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ"

var grip_hand: Node = null
var selected := "dummy"
var menu_open := false
var page := "spawn"          # "spawn" | "mp"
var typed := ""              # room code being typed

var _menu: Node3D
var _cells := {}             # id -> [MeshInstance3D bg, StandardMaterial3D]
var _sel_label: Label3D
var _hover := ""
var _laser: MeshInstance3D
var _dot: MeshInstance3D
var _target_pos := Vector3.ZERO
var _target_n := Vector3.UP
var _target_body: Object = null
var _has_target := false
var _trigger_armed := true
var _cool := 0.0
var _t := 0.0
var _glow_mat: StandardMaterial3D

func _ready() -> void:
	set_meta("spawn_gun", true)
	set_meta("light_weapon", true)
	add_to_group("spawn_gun")
	mass = 0.9
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	continuous_cd = true
	var inst := MODEL.instantiate()
	add_child(inst)
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.albedo_color = Color(0.3, 0.9, 1.0)
	_glow_mat.emission_enabled = true
	_glow_mat.emission = Color(0.25, 0.85, 1.0)
	_glow_mat.emission_energy_multiplier = 2.2
	var g := inst.find_child("Glow", true, false)
	for mi in ([g] if g is MeshInstance3D else (g.find_children("*", "MeshInstance3D", true, false) if g else [])):
		(mi as MeshInstance3D).material_override = _glow_mat
	for spec in [[Vector3(0.036, 0.04, 0.2), Vector3(0, 0.012, -0.055)], [Vector3(0.028, 0.1, 0.045), Vector3(0, -0.05, 0.03)]]:
		var cs := CollisionShape3D.new()
		var b := BoxShape3D.new()
		b.size = spec[0]
		cs.shape = b
		cs.position = spec[1]
		add_child(cs)
	var a := Area3D.new()
	a.collision_layer = 64
	a.collision_mask = 0
	a.monitoring = false
	a.set_meta("grab_point", "grip")
	a.set_meta("owner", self)
	a.set_meta("priority", 0.0)
	var acs := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = 0.05
	acs.shape = sp
	a.add_child(acs)
	a.position = GRIP_POS
	add_child(a)
	_build_laser()
	_build_menu()

# ------------------------------------------------------------------ grabbing API

func grip_local() -> Transform3D:
	return Transform3D(Basis(), GRIP_POS)

func get_gun() -> PhysicsBody3D:
	return self

func can_grab_point(kind: String, _hand: Node) -> bool:
	return kind == "grip" and grip_hand == null

func on_hand_grab(hand: Node, _kind: String) -> void:
	grip_hand = hand
	_trigger_armed = false

func on_hand_release(hand: Node, _kind: String) -> void:
	if grip_hand == hand:
		grip_hand = null
		_close_menu()

func muzzle_global() -> Transform3D:
	return global_transform * Transform3D(Basis(), MUZZLE)

func button_a() -> void:
	if menu_open:
		_close_menu()
	else:
		_open_menu()

func button_b() -> void:
	if menu_open or not _has_target:
		return
	var net := _net()
	if net and net.is_client():
		var nn: Node = _target_body as Node
		while nn and not nn.has_meta("net_id"):
			nn = nn.get_parent()
		if nn:
			net.send_host(9, var_to_bytes(int(nn.get_meta("net_id"))))   # Sync.P_REQ_DELETE
			_sfx("whoosh", 0.7)
		return
	delete_target(_target_body)

func set_trigger(v: float) -> void:
	if v < 0.35:
		_trigger_armed = true
	elif v > 0.75 and _trigger_armed:
		_trigger_armed = false
		pull()

func pull() -> void:
	if _cool > 0.0:
		return
	_cool = 0.25
	if menu_open:
		if _hover != "":
			choose(_hover)
		return
	if _has_target:
		spawn_selected(_target_pos, _target_n)

# ------------------------------------------------------------------ menu

func _st() -> Node:
	return get_tree().get_first_node_in_group("settings")

func _holsters_of_holder() -> Node:
	if grip_hand and grip_hand.get("holsters_node"):
		return grip_hand.holsters_node
	return get_tree().get_first_node_in_group("holsters")

func entries() -> Array:
	if page == "spawn":
		return ENTRIES
	if page == "settings":
		var st := _st()
		var hm := _holsters_of_holder()
		if st == null:
			return [["mp_back", "< BACK"]]
		return [
			["set_turn", "TURN: " + ("SMOOTH" if st.turn_mode == "smooth" else "SNAP")],
			["set_snap", ("SNAP %d°" % int(st.snap_deg)) if st.turn_mode == "snap" else ("SPEED %d°/s" % int(st.smooth_deg_s))],
			["set_hand", "HAND: " + ("LEFT" if st.left_handed else "RIGHT")],
			["set_seated", "SEATED: " + ("ON" if st.seated else "OFF")],
			["set_calib", "CALIBRATE HEIGHT"],
			["set_jams", "JAMS: " + ("ON" if st.jams else "OFF")],
			["set_holst", "MOVE HOLSTERS: " + ("ON" if hm and hm.adjust_mode else "OFF")],
			["set_hreset", "RESET HOLSTERS"],
			["mp_back", "< BACK"],
		]
	var e := [["mp_host", "HOST GAME"], ["mp_leave", "LEAVE"], ["mp_back", "< BACK"]]
	for c in LETTERS:
		e.append(["k_" + c, c])
	e.append(["k_del", "DEL"])
	e.append(["mp_join", "JOIN >"])
	return e

func _net() -> Node:
	return get_tree().get_first_node_in_group("net")

func _set_page(p: String) -> void:
	page = p
	var was := menu_open
	var xf := _menu.global_transform if _menu.is_inside_tree() else Transform3D()
	var home = _menu.get_meta("home", null)
	var par := _menu.get_parent()
	_menu.queue_free()
	_cells.clear()
	_build_menu()
	if par:
		par.add_child(_menu)
		_menu.global_transform = xf
		if home != null:
			_menu.set_meta("home", home)
	_menu.visible = was

func _build_menu() -> void:
	_menu = Node3D.new()
	_menu.visible = false
	var ents := entries()
	var rows := int(ceil(ents.size() / float(COLS)))
	var w := COLS * CELL.x + 0.02
	var h := rows * CELL.y + 0.07
	var bg := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(w, h)
	bg.mesh = q
	var bm := StandardMaterial3D.new()
	bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bm.albedo_color = Color(0.04, 0.07, 0.1, 0.82)
	bg.material_override = bm
	bg.position = Vector3(0, -0.02, -0.001)
	_menu.add_child(bg)
	var title := Label3D.new()
	title.text = "SPAWN GUN  ·  patch v%d" % int(Engine.get_meta("patch_version", 0))
	title.font_size = 30
	title.pixel_size = 0.0005
	title.modulate = Color(0.45, 0.9, 1.0)
	title.position = Vector3(0, h * 0.5 - 0.045, 0.001)
	_menu.add_child(title)
	_sel_label = Label3D.new()
	_sel_label.font_size = 22
	_sel_label.pixel_size = 0.0004
	_sel_label.modulate = Color(0.75, 0.8, 0.85)
	_sel_label.position = Vector3(0, -h * 0.5 - 0.0, 0.001)
	_menu.add_child(_sel_label)
	for i in ents.size():
		var e: Array = ents[i]
		var c := i % COLS
		var r := i / COLS
		var cell := MeshInstance3D.new()
		var cq := QuadMesh.new()
		cq.size = CELL - Vector2(0.008, 0.008)
		cell.mesh = cq
		var cm := StandardMaterial3D.new()
		cm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		cm.albedo_color = Color(0.13, 0.17, 0.21)
		cell.material_override = cm
		cell.position = _cell_center(c, r)
		_menu.add_child(cell)
		var lb := Label3D.new()
		lb.text = e[1]
		lb.font_size = 26
		lb.pixel_size = 0.00052
		lb.position = Vector3(0, 0, 0.001)
		cell.add_child(lb)
		_cells[e[0]] = [cell, cm]
	_update_sel_label()

func _cell_center(c: int, r: int) -> Vector3:
	var rows := int(ceil(entries().size() / float(COLS)))
	var x := (c - (COLS - 1) * 0.5) * CELL.x
	var y := ((rows - 1) * 0.5 - r) * CELL.y - 0.02
	return Vector3(x, y, 0)

func _setting(id: String) -> void:
	var st := _st()
	if st == null:
		return
	match id:
		"set_turn":
			st.turn_mode = "smooth" if st.turn_mode == "snap" else "snap"
		"set_snap":
			if st.turn_mode == "snap":
				st.snap_deg = {15.0: 30.0, 30.0: 45.0, 45.0: 90.0}.get(st.snap_deg, 15.0)
			else:
				st.smooth_deg_s = {60.0: 90.0, 90.0: 120.0, 120.0: 180.0}.get(st.smooth_deg_s, 60.0)
		"set_hand":
			st.left_handed = not st.left_handed
		"set_jams":
			st.jams = not st.jams
		"set_seated":
			st.seated = not st.seated
			var pl := get_tree().get_first_node_in_group("player")
			if pl and pl.has_method("calibrate_height"):
				pl.calibrate_height()
		"set_calib":
			var pl2 := get_tree().get_first_node_in_group("player")
			if pl2 and pl2.has_method("calibrate_height"):
				pl2.calibrate_height()
		"set_holst":
			var hm := _holsters_of_holder()
			if hm:
				hm.set_adjust_mode(not hm.adjust_mode)
		"set_hreset":
			var hm2 := _holsters_of_holder()
			if hm2:
				hm2.reset_offsets()
	st.save()

func _update_sel_label() -> void:
	if page == "settings":
		var hm := _holsters_of_holder()
		_sel_label.text = "grab a blue ball to move that holster, then press MOVE HOLSTERS again" if hm and hm.adjust_mode else "click the turning stick to crouch"
		return
	if page == "mp":
		var n := _net()
		_sel_label.text = "code: %s_   |   %s" % [typed, n.status if n else "offline"]
		return
	for e in ENTRIES:
		if e[0] == selected:
			_sel_label.text = "loaded: " + e[1]

func _open_menu() -> void:
	if _menu.get_parent() == null:
		get_tree().current_scene.add_child(_menu)
	var player := get_tree().get_first_node_in_group("player")
	var head: Vector3 = player.head_position() if player else global_position + Vector3(0, 0.3, 0.3)
	var fwd := -global_transform.basis.z
	fwd.y = 0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var pos := global_position + fwd * 0.42 + Vector3(0, 0.12, 0)
	_menu.global_transform = Transform3D(Basis.looking_at(pos - head, Vector3.UP), pos)
	_menu.set_meta("home", pos)
	_menu.visible = true
	menu_open = true
	_sfx("plastic", 1.4)

func _close_menu() -> void:
	if _menu:
		_menu.visible = false
	menu_open = false
	_hover = ""

func choose(id: String) -> void:
	var n := _net()
	if id == "mp":
		_set_page("mp")
		_sfx("plastic", 1.1)
		return
	if id == "mp_back":
		var hm0 := _holsters_of_holder()
		if hm0 and hm0.adjust_mode:
			hm0.set_adjust_mode(false)
		_set_page("spawn")
		return
	if id == "settings":
		_set_page("settings")
		_sfx("plastic", 1.1)
		return
	if id.begins_with("set_"):
		_setting(id)
		_sfx("plastic", 1.25)
		_set_page("settings")
		return
	if id.begins_with("k_"):
		if id == "k_del":
			typed = typed.substr(0, maxi(typed.length() - 1, 0))
		elif typed.length() < 4:
			typed += id.substr(2)
		_update_sel_label()
		_sfx("plastic", 1.3)
		return
	if id == "mp_host" and n:
		n.host_room()
		_update_sel_label()
		return
	if id == "mp_join" and n and typed.length() == 4:
		n.join_room(typed)
		_update_sel_label()
		return
	if id == "mp_leave" and n:
		n.leave()
		_update_sel_label()
		return
	if (id == "clean" or id == "reset") and n and n.is_client():
		return   # the host's world
	if id == "clean" or id == "reset":
		_close_menu()
		var game := get_tree().get_first_node_in_group("game")
		if game:
			game.call_deferred("menu_action", id)
		return
	selected = id
	_update_sel_label()
	_sfx("plastic", 1.1)
	_close_menu()

## Which menu entry the gun is aiming at ("" = none).
func _menu_hover() -> String:
	var mz := muzzle_global()
	var dir := -mz.basis.z
	var inv := _menu.global_transform.affine_inverse()
	var o := inv * mz.origin
	var d := inv.basis * dir
	if absf(d.z) < 1e-4:
		return ""
	var t := -o.z / d.z
	if t < 0.0 or t > 3.0:
		return ""
	var p := o + d * t
	var ents := entries()
	for i in ents.size():
		var cc := _cell_center(i % COLS, i / COLS)
		if absf(p.x - cc.x) < CELL.x * 0.5 and absf(p.y - cc.y) < CELL.y * 0.5:
			return ents[i][0]
	return ""

# ------------------------------------------------------------------ spawning / deleting

func spawn_selected(at: Vector3, n: Vector3) -> void:
	var player := get_tree().get_first_node_in_group("player")
	var head: Vector3 = player.head_position() if player else at + Vector3(0, 1, 1)
	var net := _net()
	if net and net.is_client():
		net.send_host(8, var_to_bytes([selected, at, n, head]))   # Sync.P_REQ_SPAWN
		_sfx("whoosh", 1.3)
		_pulse = 1.0
		return
	spawn_id_at(selected, at, n, head)

## Host side of a spawn (also used for guests' requests).
func spawn_id_at(id: String, at: Vector3, n: Vector3, head: Vector3) -> void:
	var main := get_tree().current_scene as Node3D
	var keep := selected
	selected = id
	var to := head - at
	to.y = 0
	var yaw := atan2(to.x, to.z) if to.length() > 0.01 else 0.0
	var up := n.normalized() if n.length() > 0.1 else Vector3.UP
	match selected:
		"dummy", "len", "thepa":
			Spawn.spawn(selected, main, Transform3D(Basis(Vector3.UP, yaw), at))
		"round":
			Spawn.spawn_round_row(main, at + up * 0.005, yaw, 5, "round")
		"round556":
			Spawn.spawn_round_row(main, at + up * 0.005, yaw, 10, "round556")
		"shell12":
			Spawn.spawn_round_row(main, at + up * 0.005, yaw, 6, "shell12")
		"round9":
			Spawn.spawn_round_row(main, at + up * 0.005, yaw, 10, "round9")
		"m4_parts":
			Spawn.spawn_m4_parts(main, at + up * 0.03, yaw)
		_:
			var b := Basis(Vector3.UP, yaw + PI * 0.5) * Basis(Vector3.BACK, PI * 0.5)
			var it = Spawn.spawn(selected, main, Transform3D(b, at + up * 0.08))
			if selected in ["remington"] and it:
				Spawn.spawn("scope", main, it.global_transform).seat_on(it, "top_rail")
	selected = keep
	_sfx("whoosh", 1.3)
	_pulse = 1.0

func delete_target(b: Object) -> void:
	if b == null or not is_instance_valid(b) or not (b is Node):
		return
	var node: Node = b
	if node.has_meta("is_hand") or node == self:
		return
	# a ragdoll limb -> the whole dummy
	var n: Node = node
	while n and not n.is_in_group("dummies"):
		n = n.get_parent()
	if n:
		node = n
	elif node.has_method("get_gun") and node.has_meta("part") and node.host != null:
		node = node.get_gun()
	if node.has_meta("holstered"):
		return
	if (node is RigidBody3D and not node.has_meta("is_hand")) or node.is_in_group("dummies"):
		# take mounted parts with the gun
		for p in get_tree().get_nodes_in_group("parts"):
			if is_instance_valid(p) and p.has_method("get_gun") and p.host != null and p.get_gun() == node:
				p.queue_free()
		for h in get_tree().get_nodes_in_group("hands"):
			if is_instance_valid(h.held) and (h.held == node or (h.held.has_method("get_gun") and h.held.get_gun() == node)):
				h.release()
		node.queue_free()
		_sfx("whoosh", 0.7)

# ------------------------------------------------------------------ frame

var _pulse := 0.0

func _build_laser() -> void:
	_laser = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.0016, 0.0016, 1.0)
	_laser.mesh = bm
	var lm := StandardMaterial3D.new()
	lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lm.albedo_color = Color(0.3, 0.9, 1.0, 0.55)
	_laser.material_override = lm
	_laser.visible = false
	add_child(_laser)
	_dot = MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.025
	s.height = 0.05
	s.radial_segments = 10
	s.rings = 5
	_dot.mesh = s
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.albedo_color = Color(0.3, 0.9, 1.0, 0.45)
	_dot.material_override = dm
	_dot.top_level = true
	_dot.visible = false
	add_child(_dot)

func _physics_process(delta: float) -> void:
	_cool = maxf(0.0, _cool - delta)
	_has_target = false
	_target_body = null
	if grip_hand == null or menu_open:
		return
	var mz := muzzle_global()
	var from := mz.origin
	var to := from - mz.basis.z * RANGE
	var q := PhysicsRayQueryParameters3D.create(from, to, 1 | 2 | 4)
	var ex: Array[RID] = [get_rid()]
	for h in get_tree().get_nodes_in_group("hands"):
		ex.append(h.get_rid())
	q.exclude = ex
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		_has_target = true
		_target_pos = hit.position
		_target_n = hit.normal
		_target_body = hit.collider

func _process(delta: float) -> void:
	_t += delta
	_pulse = maxf(0.0, _pulse - delta * 3.0)
	_glow_mat.emission_energy_multiplier = 2.2 + 4.0 * _pulse
	var held := grip_hand != null
	# laser + landing dot
	_laser.visible = held and not menu_open
	_dot.visible = _laser.visible and _has_target
	if _laser.visible:
		var mz := muzzle_global()
		var end := _target_pos if _has_target else mz.origin - mz.basis.z * RANGE
		var ll := maxf(0.01, mz.origin.distance_to(end))
		var zb: Vector3 = mz.basis.z.normalized()
		_laser.global_transform = Transform3D(Basis(mz.basis.x.normalized(), mz.basis.y.normalized(), zb * ll), mz.origin - zb * ll * 0.5)
		if _has_target:
			_dot.global_position = _target_pos
	# floating menu: bobs gently and drifts after you if you walk away from it
	if menu_open and _menu.visible:
		var player := get_tree().get_first_node_in_group("player")
		var home: Vector3 = _menu.get_meta("home")
		if player:
			var head: Vector3 = player.head_position()
			var flat := home - head
			flat.y = 0
			if flat.length() > 0.9 or flat.length() < 0.25:
				var fwd := -(player.camera.global_transform.basis.z as Vector3)
				fwd.y = 0
				fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
				home = home.lerp(head + fwd * 0.55 + Vector3(0, -0.15, 0), delta * 2.0)
				_menu.set_meta("home", home)
			var p := home + Vector3(0, sin(_t * 1.6) * 0.008, 0)
			_menu.global_transform = Transform3D(Basis.looking_at(p - head, Vector3.UP).rotated(Vector3.UP, 0.0), p)
		_hover = _menu_hover()
		if page == "mp" and int(_t * 4.0) != int((_t - delta) * 4.0):
			_update_sel_label()
		for id in _cells:
			var cm: StandardMaterial3D = _cells[id][1]
			cm.albedo_color = Color(0.2, 0.55, 0.7) if id == _hover else (Color(0.16, 0.3, 0.36) if id == selected else Color(0.13, 0.17, 0.21))

func _sfx(id: String, pitch := 1.0) -> void:
	var s := get_tree().get_first_node_in_group("sfx")
	if s:
		s.play_local(id, global_position, -10.0, pitch)

func _exit_tree() -> void:
	if _menu and is_instance_valid(_menu) and _menu.get_parent() != null and _menu.get_parent() != self:
		_menu.queue_free()
