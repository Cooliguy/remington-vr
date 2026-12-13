extends Node3D
## Game root: builds the warehouse, effects systems, the player and the starting props.

const Warehouse := preload("res://game/world/warehouse.gd")
const Blood := preload("res://game/fx/blood.gd")
const Ballistics := preload("res://game/fx/ballistics.gd")
const Sfx := preload("res://game/fx/sfx.gd")
const Player := preload("res://game/core/xr_player.gd")
const Spawn := preload("res://game/content/spawnables.gd")

var world: Node3D
var player: CharacterBody3D
var blood: Node3D
var xr_active := false

func _ready() -> void:
	add_to_group("game")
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
	await get_tree().physics_frame
	player.place_hands()
	_prewarm_shaders()

	if "--selftest" in OS.get_cmdline_user_args():
		var t = load("res://game/tests/selftest.gd").new()
		add_child(t)

func _spawn_start_props() -> void:
	var bench: Vector3 = world.bench_top
	# rifle lying on its side on the bench, muzzle pointing left
	var rifle_basis := Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.BACK, PI * 0.5)
	var rifle = Spawn.spawn("remington", self, Transform3D(rifle_basis, bench + Vector3(0.05, 0.03, 0.05)))
	rifle.attach(Spawn.spawn("scope", self, rifle.global_transform), "top_rail")
	Spawn.spawn_attachment_row(self, bench + Vector3(0.0, 0.0, 0.22), 0.0)
	Spawn.spawn_round_row(self, bench + Vector3(0.0, 0.0, -0.22), 0.0, 10)
	Spawn.spawn("dummy", self, Transform3D(Basis(), Vector3(0.0, 0.0, -4.5)))
	Spawn.spawn("dummy", self, Transform3D(Basis(Vector3.UP, 0.4), Vector3(2.2, 0.0, -7.0)))

func spawn_in_front(id: String, dist := 1.6) -> Node3D:
	var head: Vector3 = player.head_position()
	var fwd: Vector3 = -player.camera.global_transform.basis.z
	fwd.y = 0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var pos := Vector3(head.x, 0.0, head.z) + fwd * dist
	match id:
		"dummy":
			var yaw := atan2(-fwd.x, -fwd.z)
			return Spawn.spawn("dummy", self, Transform3D(Basis(Vector3.UP, yaw), pos))
		"remington":
			return Spawn.spawn("remington", self, Transform3D(Basis(Vector3.UP, atan2(-fwd.x, -fwd.z)), pos + Vector3(0, 1.2, 0) - fwd * 0.9))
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
				g.attach(Spawn.spawn("scope", self, g.global_transform), "top_rail")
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
