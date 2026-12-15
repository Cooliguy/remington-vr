extends Node3D
## Game root: builds the warehouse, effects systems, the player and the starting props.

const Warehouse := preload("res://game/world/warehouse.gd")
const Blood := preload("res://game/fx/blood.gd")
const Ballistics := preload("res://game/fx/ballistics.gd")
const Sfx := preload("res://game/fx/sfx.gd")
const Player := preload("res://game/core/xr_player.gd")
const Spawn := preload("res://game/content/spawnables.gd")
const Sheath := preload("res://game/weapons/knife/sheath.gd")
const Holsters := preload("res://game/core/holsters.gd")
const NetScript := preload("res://game/net/net.gd")
const SettingsScript := preload("res://game/core/settings.gd")
const SyncScript := preload("res://game/net/sync.gd")
var sheath: Node3D

var world: Node3D
var player: CharacterBody3D
var blood: Node3D
var xr_active := false

var net: Node
var sync: Node

## Leaving someone else's room: back to our own playground.
func rebuild_offline() -> void:
	get_tree().call_deferred("reload_current_scene")

func _ready() -> void:
	add_to_group("game")
	var settings := SettingsScript.new()
	settings.name = "Settings"
	add_child(settings)
	var xr := XRServer.find_interface("OpenXR")
	xr_active = xr != null and xr.is_initialized()
	if xr_active:
		get_viewport().use_xr = true
	if not Engine.has_meta("patch_version"):
		Engine.set_meta("patch_version", FileAccess.get_file_as_string("res://game/version.txt").strip_edges().to_int())

	print("[main] patch v%s (%s), game/version.txt=%s" % [Engine.get_meta("patch_version", 0), Engine.get_meta("boot_reason", "direct"), FileAccess.get_file_as_string("res://game/version.txt").strip_edges()])
	if "--quit-after-boot" in OS.get_cmdline_user_args():
		get_tree().quit()
		return
	world = Warehouse.new()
	world.name = "World"
	add_child(world)
	blood = Blood.new()
	blood.name = "Blood"
	add_child(blood)
	var bal := Ballistics.new()
	bal.name = "Ballistics"
	add_child(bal)
	var sfx := Sfx.new()
	sfx.name = "Sfx"
	add_child(sfx)

	player = Player.new()
	add_child(player)
	player.setup(self, xr_active)
	player.global_position = Vector3(0, 0, 0)

	_spawn_start_props()
	var holsters := Holsters.new()
	holsters.name = "Holsters"
	holsters.player = player
	add_child(holsters)
	holsters.setup_hands([player.left_hand, player.right_hand])
	player.left_hand.holsters_node = holsters
	player.right_hand.holsters_node = holsters
	# the spawn gun replaces the wrist menu: it starts on the right hip
	var spg = Spawn.spawn("spawngun", self, Transform3D(Basis(), player.head_position()))
	holsters.store(spg, "hip_r")
	player.wrist_menu.enabled = false
	var wd = load("res://game/core/wrist_display.gd").new()
	wd.setup(player, player.left_hand)
	add_child(wd)
	# PC without a headset: keyboard + mouse drive the hands (not in automated tests)
	var args := OS.get_cmdline_user_args()
	if not xr_active and DisplayServer.get_name() != "headless" and not "--selftest" in args \
			and not Array(args).any(func(a): return String(a).begins_with("--mptest")):
		var fc = load("res://game/core/flat_controls.gd").new()
		fc.setup(player)
		add_child(fc)
	# multiplayer: relay connection + world sync (idle until you host / join from the spawn gun)
	net = NetScript.new()
	net.name = "Net"
	add_child(net)
	sync = SyncScript.new()
	sync.name = "Sync"
	add_child(sync)
	sync.setup(self, net, player)
	sheath = Sheath.new()
	sheath.name = "Sheath"
	sheath.player = player
	add_child(sheath)
	var knife = Spawn.spawn("knife", self, Transform3D())
	sheath.take(knife)
	await get_tree().physics_frame
	player.place_hands()
	_prewarm_shaders()

	if "--selftest" in OS.get_cmdline_user_args():
		var t = load("res://game/tests/selftest.gd").new()
		add_child(t)
	if "--flattest" in OS.get_cmdline_user_args():
		add_child(load("res://game/tests/flattest.gd").new())
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mptest="):
			add_child(load("res://game/tests/mptest.gd").new())

func _spawn_start_props() -> void:
	var bench: Vector3 = world.bench_top
	# rifle lying on its side on the bench, muzzle pointing left
	var rifle_basis := Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.BACK, PI * 0.5)
	var rifle = Spawn.spawn("remington", self, Transform3D(rifle_basis, bench + Vector3(0.05, 0.03, 0.05)))
	Spawn.spawn("scope", self, rifle.global_transform).seat_on(rifle, "top_rail")
	Spawn.spawn_attachment_row(self, bench + Vector3(0.0, 0.0, 0.22), 0.0)
	Spawn.spawn_round_row(self, bench + Vector3(0.0, 0.0, -0.22), 0.0, 10)
	# M4 bench: assembled rifle, spare barrels / flash hider / mags, a row of 5.56
	var b2: Vector3 = world.bench2_top
	Spawn.spawn("m4", self, Transform3D(rifle_basis, b2 + Vector3(0.0, 0.03, 0.05)))
	Spawn.spawn_m4_parts(self, b2 + Vector3(-0.2, 0.0, 0.24), 0.0)
	Spawn.spawn_round_row(self, b2 + Vector3(0.0, 0.0, -0.24), 0.0, 12, "round556")
	# double barrel at the far end of the M4 bench, shells in front of it
	var b3: Vector3 = world.bench3_top
	Spawn.spawn("shotgun", self, Transform3D(rifle_basis, b3 + Vector3(0.0, 0.05, 0.05)))
	Spawn.spawn_round_row(self, b3 + Vector3(0.0, 0.0, -0.22), 0.0, 8, "shell12")
	# pistol + a spare mag + a row of 9mm at the right end of the shotgun bench
	Spawn.spawn("pistol", self, Transform3D(Basis(Vector3.BACK, PI * 0.5), b3 + Vector3(0.62, 0.03, 0.12)))
	Spawn.spawn("pmag", self, Transform3D(Basis(Vector3.BACK, PI * 0.5), b3 + Vector3(0.78, 0.02, 0.12)))
	Spawn.spawn_round_row(self, b3 + Vector3(0.66, 0.0, -0.08), 0.0, 10, "round9")
	Spawn.spawn("dummy", self, Transform3D(Basis(), Vector3(0.0, 0.0, -4.5)))
	# the crew: Len (smoking) and Thepa, facing the bench
	Spawn.spawn("len", self, Transform3D(Basis(Vector3.UP, 0.5), Vector3(-2.6, 0.0, -3.0)))
	Spawn.spawn("thepa", self, Transform3D(Basis(Vector3.UP, -0.5), Vector3(4.4, 0.0, -3.2)))
	Spawn.spawn("dummy", self, Transform3D(Basis(Vector3.UP, 0.4), Vector3(2.2, 0.0, -7.0)))

func spawn_in_front(id: String, dist := 1.6) -> Node3D:
	var head: Vector3 = player.head_position()
	var fwd: Vector3 = -player.camera.global_transform.basis.z
	fwd.y = 0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var pos := Vector3(head.x, 0.0, head.z) + fwd * dist
	match id:
		"dummy", "len", "thepa":
			var yaw := atan2(-fwd.x, -fwd.z)
			return Spawn.spawn(id, self, Transform3D(Basis(Vector3.UP, yaw + PI), pos))
		"remington", "m4", "shotgun":
			return Spawn.spawn(id, self, Transform3D(Basis(Vector3.UP, atan2(-fwd.x, -fwd.z)), pos + Vector3(0, 1.2, 0) - fwd * 0.9))
		"knife":
			return Spawn.spawn("knife", self, Transform3D(Basis(Vector3.UP, atan2(-fwd.x, -fwd.z)), Vector3(head.x, head.y - 0.35, head.z) + fwd * 0.45))
	return null

func menu_action(id: String) -> void:
	match id:
		"spawn_dummy":
			spawn_in_front("dummy", 1.8)
		"spawn_rounds":
			var head: Vector3 = player.head_position()
			var fwd: Vector3 = -player.camera.global_transform.basis.z
			fwd.y = 0
			fwd = fwd.normalized()
			var c := Vector3(head.x, head.y - 0.5, head.z) + fwd * 0.45
			var yaw := atan2(-fwd.x, -fwd.z)
			_ammo_tray(c, yaw)
			Spawn.spawn_round_row(self, c, yaw, 5)
		"spawn_remington":
			var g = spawn_in_front("remington", 1.0)
			if g:
				Spawn.spawn("scope", self, g.global_transform).seat_on(g, "top_rail")
		"spawn_m4":
			spawn_in_front("m4", 1.0)
		"spawn_m4_parts":
			var h3: Vector3 = player.head_position()
			var f3: Vector3 = -player.camera.global_transform.basis.z
			f3.y = 0
			f3 = f3.normalized()
			var c3 := Vector3(h3.x, h3.y - 0.5, h3.z) + f3 * 0.55
			var y3 := atan2(-f3.x, -f3.z)
			_ammo_tray(c3 + Basis(Vector3.UP, y3) * Vector3(0.1, 0, 0), y3, Vector3(1.2, 0.02, 0.2))
			Spawn.spawn_m4_parts(self, c3, y3)
		"spawn_556":
			var h4: Vector3 = player.head_position()
			var f4: Vector3 = -player.camera.global_transform.basis.z
			f4.y = 0
			f4 = f4.normalized()
			var c4 := Vector3(h4.x, h4.y - 0.5, h4.z) + f4 * 0.45
			var y4 := atan2(-f4.x, -f4.z)
			_ammo_tray(c4, y4, Vector3(0.24, 0.02, 0.1))
			Spawn.spawn_round_row(self, c4, y4, 10, "round556")
		"spawn_shotgun":
			spawn_in_front("shotgun", 1.0)
		"spawn_12ga":
			var h5: Vector3 = player.head_position()
			var f5: Vector3 = -player.camera.global_transform.basis.z
			f5.y = 0
			f5 = f5.normalized()
			var c5 := Vector3(h5.x, h5.y - 0.5, h5.z) + f5 * 0.45
			var y5 := atan2(-f5.x, -f5.z)
			_ammo_tray(c5, y5, Vector3(0.24, 0.02, 0.1))
			Spawn.spawn_round_row(self, c5, y5, 6, "shell12")
		"spawn_len":
			spawn_in_front("len", 1.8)
		"spawn_thepa":
			spawn_in_front("thepa", 1.8)
		"spawn_knife":
			spawn_in_front("knife", 0.6)
		"spawn_attachments":
			var head2: Vector3 = player.head_position()
			var fwd2: Vector3 = -player.camera.global_transform.basis.z
			fwd2.y = 0
			fwd2 = fwd2.normalized()
			var c2 := Vector3(head2.x, head2.y - 0.5, head2.z) + fwd2 * 0.5
			var yaw2 := atan2(-fwd2.x, -fwd2.z)
			var tray := _ammo_tray(c2, yaw2, Vector3(0.7, 0.02, 0.16))
			Spawn.spawn_attachment_row(self, c2, yaw2, true)
		"clean":
			blood.clean()
			for g in get_tree().get_nodes_in_group("gibs"):
				g.queue_free()
		"reset":
			get_tree().reload_current_scene()

## Small floating tray so spawned rounds don't fall on the floor.
func _ammo_tray(top_center: Vector3, yaw: float, size := Vector3(0.16, 0.02, 0.1)) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	sb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = bs.size
	mi.mesh = bm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.2, 0.3, 0.22)
	mi.material_override = m
	sb.add_child(mi)
	add_child(sb)
	sb.global_transform = Transform3D(Basis(Vector3.UP, yaw), top_center - Vector3(0, 0.01, 0))
	return sb

## The Quest's GL driver compiles a shader the first time something is drawn with it, which froze the
## game on the first gore / first shot. Draw every effect material once, sub-pixel sized, right in
## front of the camera for a few frames while the game starts.
func _prewarm_shaders() -> void:
	var mats: Array[Material] = []
	var seen := {}
	var stack: Array[Node] = [self]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n.has_method("fx_materials"):
			for m in n.fx_materials():
				if m and not seen.has(m):
					seen[m] = true
					mats.append(m)
		if n is GeometryInstance3D and (n as GeometryInstance3D).material_override:
			var mo := (n as GeometryInstance3D).material_override
			if not seen.has(mo):
				seen[mo] = true
				mats.append(mo)
	var root := Node3D.new()
	root.name = "ShaderPrewarm"
	player.camera.add_child(root)
	root.position = Vector3(0, 0, -0.5)
	root.scale = Vector3.ONE * 0.0005
	var q := QuadMesh.new()
	for i in mats.size():
		var mi := MeshInstance3D.new()
		mi.mesh = q
		mi.material_override = mats[i]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(float(i % 8) - 4.0, float(i / 8), 0)
		root.add_child(mi)
	if blood and blood.has_method("prewarm_multimesh"):
		root.add_child(blood.prewarm_multimesh())
	for i in 4:
		await get_tree().process_frame
	root.queue_free()
	print("[main] prewarmed %d materials" % mats.size())
