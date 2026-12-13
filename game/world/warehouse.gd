extends Node3D
## Test Warehouse: big grey room with ramps, crates, a wall to shoot at and a bench.

const FLOOR_TEX := preload("res://game/textures/floor_grid.png")
const WALL_TEX := preload("res://game/textures/wall_grid.png")
const CRATE_TEX := preload("res://game/textures/crate.png")

const SIZE := Vector3(36, 9, 36)
var bench_top := Vector3(0, 0.9, -0.85)

func _ready() -> void:
	_environment()
	var floor_mat := _tiled(FLOOR_TEX, Vector3(SIZE.x / 4.0, SIZE.z / 4.0, 1), 0.85)
	var wall_mat := _tiled(WALL_TEX, Vector3(SIZE.x / 4.0, SIZE.y / 4.0, 1), 0.9)
	_static_box("Floor", Vector3(SIZE.x, 1.0, SIZE.z), Vector3(0, -0.5, 0), floor_mat)
	_static_box("Ceiling", Vector3(SIZE.x, 0.5, SIZE.z), Vector3(0, SIZE.y + 0.25, 0), wall_mat)
	_static_box("WallN", Vector3(SIZE.x, SIZE.y, 0.5), Vector3(0, SIZE.y / 2, -SIZE.z / 2), wall_mat)
	_static_box("WallS", Vector3(SIZE.x, SIZE.y, 0.5), Vector3(0, SIZE.y / 2, SIZE.z / 2), wall_mat)
	_static_box("WallE", Vector3(0.5, SIZE.y, SIZE.z), Vector3(SIZE.x / 2, SIZE.y / 2, 0), wall_mat)
	_static_box("WallW", Vector3(0.5, SIZE.y, SIZE.z), Vector3(-SIZE.x / 2, SIZE.y / 2, 0), wall_mat)

	var concrete := _plain(Color(0.55, 0.55, 0.56), 0.95)
	var dark := _plain(Color(0.25, 0.26, 0.28), 0.8)
	# shooting wall
	_static_box("ShootWall", Vector3(8, 3.2, 0.4), Vector3(0, 1.6, -14), concrete)
	# ramps
	_static_box("Ramp1", Vector3(3, 0.3, 6), Vector3(9, 1.1, -6), dark, Vector3(deg_to_rad(20), 0, 0))
	_static_box("Ramp2", Vector3(4, 0.3, 7), Vector3(-10, 1.3, 2), dark, Vector3(deg_to_rad(-22), deg_to_rad(90), 0))
	_static_box("Platform", Vector3(4, 2.2, 4), Vector3(-10, 1.1, -5), concrete)
	_static_box("Step1", Vector3(2, 0.5, 2), Vector3(6, 0.25, 4), concrete)
	_static_box("Step2", Vector3(2, 1.0, 2), Vector3(8, 0.5, 4), concrete)
	# bench (rifle + rounds go here)
	var wood := _plain(Color(0.45, 0.32, 0.2), 0.7)
	_static_box("BenchTop", Vector3(1.8, 0.06, 0.7), bench_top - Vector3(0, 0.03, 0), wood)
	for x in [-0.8, 0.8]:
		for z in [-0.28, 0.28]:
			_static_box("BenchLeg", Vector3(0.06, 0.87, 0.06), Vector3(x, 0.435, bench_top.z + z), dark)
	# crates
	var crate_mat := StandardMaterial3D.new()
	crate_mat.albedo_texture = CRATE_TEX
	crate_mat.roughness = 0.85
	var spots := [Vector3(4, 0.3, -4), Vector3(4.7, 0.3, -4.2), Vector3(4.3, 0.9, -4.1), Vector3(-4, 0.3, -7), Vector3(2.5, 0.3, -9), Vector3(-3, 0.3, 5)]
	for p in spots:
		_crate(p, crate_mat)
	# lights
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-60), deg_to_rad(35), 0)
	sun.light_energy = 0.55
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 25.0
	add_child(sun)
	for p in [Vector3(0, 7.5, 0), Vector3(0, 7.5, -10), Vector3(-10, 7.5, -6), Vector3(9, 7.5, -6), Vector3(0, 7.5, 9)]:
		var l := OmniLight3D.new()
		l.position = p
		l.omni_range = 16.0
		l.light_energy = 0.9
		l.light_color = Color(1.0, 0.96, 0.9)
		add_child(l)
		var lamp := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(1.2, 0.08, 0.3)
		lamp.mesh = lm
		var em := StandardMaterial3D.new()
		em.emission_enabled = true
		em.emission = Color(1, 0.97, 0.9)
		em.emission_energy_multiplier = 2.0
		lamp.material_override = em
		lamp.position = p + Vector3(0, 0.8, 0)
		add_child(lamp)

func _environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.2, 0.21, 0.23)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.57, 0.62)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	add_child(we)

func _tiled(tex: Texture2D, uv: Vector3, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.25, 0.25, 0.25)
	m.roughness = rough
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m

func _plain(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m

func _static_box(n: String, size: Vector3, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.name = n
	sb.collision_layer = 1
	sb.collision_mask = 0
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	sb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	sb.add_child(mi)
	sb.position = pos
	sb.rotation = rot
	add_child(sb)
	return sb

func _crate(pos: Vector3, mat: Material) -> void:
	var rb := RigidBody3D.new()
	rb.name = "Crate"
	rb.mass = 18.0
	rb.collision_layer = 2
	rb.collision_mask = 1 | 2 | 4 | 8
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(0.6, 0.6, 0.6)
	cs.shape = bs
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.6, 0.6, 0.6)
	mi.mesh = bm
	mi.material_override = mat
	rb.add_child(mi)
	rb.position = pos
	rb.rotation.y = randf() * TAU
	add_child(rb)
