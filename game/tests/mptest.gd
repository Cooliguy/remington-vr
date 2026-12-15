extends Node
## Two-instance multiplayer test against a local relay:
##   godot ... -- --mptest=host --relay=ws://localhost:8080
##   godot ... -- --mptest=guest --relay=ws://localhost:8080
## The host writes its room code to /tmp/mp_code; the guest joins it and checks what it sees.

var main: Node3D
var role := ""
var results: Array[String] = []
var failed := 0

func _ready() -> void:
	main = get_parent()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mptest="):
			role = a.substr(9)
		if a.begins_with("--relay="):
			main.net.url = a.substr(8)
	main.net.player_name = "Host" if role == "host" else "Guest"
	call_deferred("_run")

func check(name: String, ok: bool, info := "") -> void:
	results.append(("PASS " if ok else "FAIL ") + name + "  " + info)
	if not ok:
		failed += 1

func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func _wait(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await get_tree().physics_frame
	return false

func _find(type: String) -> Node:
	for id in main.sync.objs:
		var n = main.sync.objs[id]
		if is_instance_valid(n) and main.sync.type_of(n) == type:
			return n
	return null

func _count(type: String) -> int:
	var c := 0
	for id in main.sync.objs:
		var n = main.sync.objs[id]
		if is_instance_valid(n) and main.sync.type_of(n) == type:
			c += 1
	return c

func _run() -> void:
	await frames(30)
	var _st := get_tree().get_first_node_in_group("settings")
	if _st:
		_st.jams = false   # random malfunctions off; the jam tests force them
	var net = main.net
	if role == "host":
		net.host_room()
		var ok := await _wait(func(): return net.online(), 600)
		check("host: room created", ok, net.status)
		var f := FileAccess.open("/tmp/mp_code", FileAccess.WRITE)
		f.store_string(net.room)
		f.close()
		ok = await _wait(func(): return net.peers.size() >= 2, 1800)
		check("host: guest joined", ok, str(net.peers))
		await frames(120)
		# spawn something new while the guest watches + move a dummy
		var sg = main.Spawn.spawn("shotgun", main, Transform3D(Basis(), Vector3(0.5, 1.0, -2.0)))
		await frames(3)
		f = FileAccess.open("/tmp/mp_host_info", FileAccess.WRITE)
		f.store_string(var_to_str({"shotgun_id": int(sg.get_meta("net_id", 0)), "m4s": _count("m4"), "parts": _count("part"), "dummies": _count("dummy"), "rounds": _count("round")}))
		f.close()
		# wait for the guest's spawn request (a dummy)
		var d0 := _count("dummy")
		ok = await _wait(func(): return _count("dummy") > d0, 900)
		check("host: guest's spawn-gun request spawned a dummy", ok, "%d -> %d" % [d0, _count("dummy")])
		# phase 2: the guest grabs our M4 with their (remote) hand and fires it
		var m4: Node = _find("m4")
		ok = await _wait(func(): return m4.grip_hand != null and m4.grip_hand.has_meta("remote_peer"), 1200)
		check("host: guest's hand grabbed the M4", ok, str(m4.grip_hand))
		var mg = m4.mag()
		mg.rounds = 10
		m4.chamber = m4.LIVE
		var f2 := FileAccess.open("/tmp/mp_loaded", FileAccess.WRITE)
		f2.store_string("1")
		f2.close()
		ok = await _wait(func(): return m4.mag() and m4.mag().rounds < 10, 900)
		check("host: guest's trigger fired the M4", ok, "rounds=%d" % (m4.mag().rounds if m4.mag() else -1))
		# blood on a dummy bone
		await frames(60)
		var dm: Node = _find("dummy")
		var bone: Node3D = dm.bones["chest"]
		get_tree().get_first_node_in_group("blood").bullet_wound(bone.global_position, Vector3(0, 0, -1), Vector3(0, 0, 1), bone)
		var f3 := FileAccess.open("/tmp/mp_blood", FileAccess.WRITE)
		f3.store_string(str(int(dm.get_meta("net_id"))))
		f3.close()
		await frames(300)
	else:
		var code := ""
		for i in 600:
			if FileAccess.file_exists("/tmp/mp_code"):
				code = FileAccess.get_file_as_string("/tmp/mp_code").strip_edges()
				if code.length() == 4:
					break
			await frames(5)
		net.join_room(code)
		var ok := await _wait(func(): return net.online(), 600)
		check("guest: joined room " + code, ok, net.status)
		ok = await _wait(func(): return not main.sync._pending_full, 600)
		await frames(60)
		check("guest: got the world", ok and _count("m4") >= 1 and _count("dummy") >= 4 and _count("remington") >= 1,
			"m4=%d dummies=%d remington=%d parts=%d rounds=%d" % [_count("m4"), _count("dummy"), _count("remington"), _count("part"), _count("round")])
		# M4 parts mounted on the guest copy
		var m4: Node = null
		for id in main.sync.objs:
			if is_instance_valid(main.sync.objs[id]) and main.sync.type_of(main.sync.objs[id]) == "m4":
				m4 = main.sync.objs[id]
		var dbg := ""
		for id in main.sync.objs:
			var o = main.sync.objs[id]
			if is_instance_valid(o) and main.sync.type_of(o) == "part":
				dbg += "%s:%s/%s " % [o.kind, main.sync.type_of(o.host) if o.host else "-", o.mount_name]
		check("guest: M4 rebuilt with barrel + mag mounted", m4 != null and m4.barrel() != null and m4.mag() != null, dbg)
		ok = await _wait(func(): return main.sync._avatars.size() >= 1 and main.sync._avatars.values()[0].visible, 300)
		check("guest: sees the host's player model", ok)
		ok = await _wait(func(): return FileAccess.file_exists("/tmp/mp_host_info"), 900)
		await frames(60)
		var info = str_to_var(FileAccess.get_file_as_string("/tmp/mp_host_info")) if ok else {}
		var sgid := int(info.get("shotgun_id", -1))
		var sg = main.sync.objs.get(sgid)
		check("guest: host's new shotgun appears", sg != null and is_instance_valid(sg), "id=%d" % sgid)
		if sg:
			await frames(90)
			check("guest: it sits where the host has it (fell onto the floor)", sg.global_position.y < 0.6 and sg.global_position.distance_to(Vector3(0.5, 0.0, -2.0)) < 0.8, str(sg.global_position))
		check("guest: counts match the host", info.get("parts", -1) == _count("part") and info.get("dummies", -1) == _count("dummy"), "host=%s guest parts=%d dummies=%d" % [info, _count("part"), _count("dummy")])
		# ask the host to spawn a dummy with the spawn gun
		var spg = get_tree().get_first_node_in_group("spawn_gun")
		spg.selected = "dummy"
		var d0 := _count("dummy")
		spg.spawn_selected(Vector3(-1.0, 0.0, -2.5), Vector3.UP)
		ok = await _wait(func(): return _count("dummy") > d0, 600)
		check("guest: spawn-gun request -> new dummy shows up", ok, "%d -> %d" % [d0, _count("dummy")])
		await frames(60)
		# phase 2: grab the host's M4 by its grip, lift it, shoot it
		var pl = main.player
		var rc: Node3D = pl.right_ctrl
		var rh = pl.right_hand
		rc.global_transform = m4.global_transform * m4.grip_local()
		rh.snap_to_controller()
		await frames(40)
		rc.floats["grip"] = 1.0
		ok = await _wait(func(): return main.sync._pins[1] != null and int(main.sync._pins[1][0]) == int(m4.get_meta("net_id")), 600)
		check("guest: host says I'm holding the M4 (it rides my hand)", ok, str(main.sync._pins))
		var y0: float = m4.global_position.y
		var c0: Vector3 = rc.global_position
		for k in 20:
			rc.global_position = c0 + Vector3(0, 0.015 * (k + 1), 0)
			await frames(1)
		await frames(10)
		check("guest: lifting my hand lifts my copy of the M4 instantly", m4.global_position.y - y0 > 0.2, "dy=%.2f" % (m4.global_position.y - y0))
		ok = await _wait(func(): return FileAccess.file_exists("/tmp/mp_loaded"), 900)
		await frames(30)
		rc.floats["trigger"] = 1.0
		await frames(10)
		rc.floats["trigger"] = 0.0
		ok = await _wait(func(): return m4.mag() != null and m4.mag().rounds < 10, 600)
		check("guest: my shot shows up (mag count from the host)", ok, "rounds=%d" % (m4.mag().rounds if m4.mag() else -1))
		await frames(20)
		check("guest: hears the host's M4 shot + sees the muzzle flash", main.sync.fx_seen.has("s:m4_shot") and main.sync.fx_seen.has("f:"), str(main.sync.fx_seen.keys()))
		var blood = get_tree().get_first_node_in_group("blood")
		var sc0: int = blood.splat_count()
		ok = await _wait(func(): return FileAccess.file_exists("/tmp/mp_blood"), 900)
		await frames(30)
		var dmid := int(FileAccess.get_file_as_string("/tmp/mp_blood")) if ok else -1
		var dm = main.sync.objs.get(dmid)
		var on_bone := false
		if dm:
			for c in dm.bones["chest"].get_children():
				if c is MeshInstance3D and c.mesh is QuadMesh:
					on_bone = true
		check("guest: host's blood wound shows up, stuck to the right dummy bone", blood.splat_count() > sc0 and on_bone, "splats %d -> %d on_bone=%s" % [sc0, blood.splat_count(), on_bone])
		rc.floats["grip"] = 0.0
		await frames(60)
	print("==== MPTEST %s ====" % role)
	for r in results:
		print(r)
	print("==== %d failed ====" % failed)
	get_tree().quit(1 if failed > 0 else 0)
