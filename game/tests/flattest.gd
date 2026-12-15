extends Node
## Flat (PC) controls test, run windowed:  godot ... -- --flattest
var main: Node3D
var results: Array[String] = []
var failed := 0

func _ready() -> void:
	main = get_parent()
	call_deferred("_run")

func check(n: String, ok: bool, info := "") -> void:
	results.append(("PASS " if ok else "FAIL ") + n + "  " + info)
	if not ok:
		failed += 1

func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func key(k: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = k
	e.physical_keycode = k
	e.pressed = true
	Input.parse_input_event(e)
	await frames(2)
	e = e.duplicate()
	e.pressed = false
	Input.parse_input_event(e)
	await frames(2)

func mouse(btn: MouseButton, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = down
	Input.parse_input_event(e)

func look_at_point(p: Vector3) -> void:
	var pl = main.player
	var cam: Vector3 = pl.camera.global_position
	var d := p - cam
	pl.rotation.y = atan2(-d.x, -d.z)
	var fc = _fc()
	fc._pitch = atan2(d.y, Vector2(d.x, d.z).length())
	pl.camera.rotation.x = fc._pitch

func _fc() -> Node:
	for c in main.get_children():
		if c.has_method("_draw") and c.get("_right_grab") != null:
			return c
	return null

func _run() -> void:
	await frames(60)
	var _st := get_tree().get_first_node_in_group("settings")
	if _st:
		_st.jams = false   # random malfunctions off; the jam tests force them
	var fc = _fc()
	check("flat controls active (no headset)", fc != null)
	if fc == null:
		_done()
		return
	var pl = main.player
	var m4: Node3D = null
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "m4":
			m4 = g
	# walk up to the M4 bench and look at the gun
	pl.global_position = m4.global_position + Vector3(0, -0.9, 1.0)
	await frames(10)
	look_at_point(m4.global_position)
	await frames(20)
	await key(KEY_E)
	var ok := false
	for i in 240:
		await frames(1)
		if pl.right_hand.held == m4:
			ok = true
			break
	check("E pulls the M4 into my hand (far grab by looking at it)", ok, str(pl.right_hand.held))
	await frames(30)
	look_at_point(pl.camera.global_position + Vector3(0, 0, -3))
	await frames(30)
	await key(KEY_R)
	await frames(10)
	check("R reloads (mag in, round chambered)", m4.chamber == m4.LIVE and m4.mag() != null and m4.mag().rounds > 0, "chamber=%d" % m4.chamber)
	var r0: int = m4.mag().rounds if m4.mag() else 0
	results.append("  dbg: held_kind=%s selector=%d" % [pl.right_hand.held_kind, m4.selector])
	mouse(MOUSE_BUTTON_LEFT, true)
	await frames(4)
	mouse(MOUSE_BUTTON_LEFT, false)
	await frames(40)
	check("left click fires", m4.mag() != null and m4.mag().rounds < r0, "rounds %d -> %d" % [r0, m4.mag().rounds if m4.mag() else -1])
	mouse(MOUSE_BUTTON_RIGHT, true)
	await frames(40)
	var cam: Transform3D = pl.camera.global_transform
	var lp: Vector3 = cam.affine_inverse() * pl.right_hand.global_position
	check("right click raises the gun to the eye line", absf(lp.x) < 0.05, "hand x=%.3f" % lp.x)
	# where the bullet goes vs. where I look
	var mz: Transform3D = m4.muzzle_global()
	var ang := rad_to_deg((-mz.basis.z).angle_to(-cam.basis.z))
	check("aimed gun points where I look", ang < 3.0, "%.1f deg off" % ang)
	get_viewport().get_texture().get_image().save_png("/tmp/flat_ads.png")
	mouse(MOUSE_BUTTON_RIGHT, false)
	await frames(10)
	await key(KEY_X)
	await frames(10)
	check("X holsters it on the back", m4.has_meta("holstered"), str(m4.get_meta("holstered", "")))
	var slot := String(m4.get_meta("holstered", ""))
	await key(KEY_1 if slot == "back_l" else KEY_2)
	await frames(20)
	check("2 draws it back into my hand", pl.right_hand.held == m4 and not m4.has_meta("holstered"), str(pl.right_hand.held))
	await key(KEY_TAB)
	await frames(30)
	var hm = pl.right_hand.holsters_node
	results.append("  dbg: hip_r=%s m4 held=%s right=%s grab=%s" % [hm.slots["hip_r"].item, m4.has_meta("holstered"), pl.right_hand.held, fc._right_grab])
	var spg := get_tree().get_first_node_in_group("spawn_gun")
	check("Tab: spawn gun in hand with its menu open", pl.right_hand.held == spg and spg.menu_open, "%s menu=%s" % [pl.right_hand.held, spg.menu_open if spg else false])
	get_viewport().get_texture().get_image().save_png("/tmp/flat_menu.png")
	_done()

func _done() -> void:
	print("==== FLATTEST ====")
	for r in results:
		print(r)
	print("==== %d failed ====" % failed)
	get_tree().quit(1 if failed > 0 else 0)
