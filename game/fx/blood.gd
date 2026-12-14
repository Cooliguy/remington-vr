extends Node3D
## Blood: CPU-simulated droplets (gravity + drag, raycast collisions) drawn with a MultiMesh;
## every droplet that lands leaves a splat that sticks to what it hit (moves with ragdolls);
## wounds keep dripping for a while. clean() wipes everything.

const LP := preload("res://game/core/lowpoly.gd")
const SPLAT_TEX := [
	preload("res://game/textures/blood_splat_0.png"),
	preload("res://game/textures/blood_splat_1.png"),
	preload("res://game/textures/blood_splat_2.png"),
	preload("res://game/textures/blood_splat_3.png"),
]
const DROP_TEX := preload("res://game/textures/blood_drop.png")
const HOLE_TEX := preload("res://game/textures/bullet_hole.png")

const MAX_DROPS := 320      # Quest 1 budget: each live drop = 1 raycast per physics tick
const MAX_SPLATS := 180     # each splat is its own transparent draw call
const GRAVITY := Vector3(0, -9.81, 0)
const MASK := 1 | 2 | 4
const RED_COL := Color(0.45, 0.01, 0.02)
const GREEN_COL := Color(0.12, 0.55, 0.05)

var _pos := PackedVector3Array()
var _vel := PackedVector3Array()
var _size := PackedFloat32Array()
var _life := PackedFloat32Array()
var _green := PackedByteArray()      # 1 = green blood (Len)
## Set by whoever is about to spawn blood (dummies with green blood set this around their calls).
var green := false
var _splat_mats_green: Array[Material] = []
var _drop_mat_green: Material
var _mm: MultiMesh
var _mmi: MultiMeshInstance3D
var _splats: Array[MeshInstance3D] = []
var _splat_mats: Array[StandardMaterial3D] = []
var _drop_mat: StandardMaterial3D
var _hole_mat: StandardMaterial3D
var _quad: QuadMesh
var _wounds: Array = []   # [node3d, time_left, next_drip]
var _gushers: Array = []  # [node3d, time_left, strength, phase]
var _splat_sound_cd := 0.0
var _space: PhysicsDirectSpaceState3D

func _ready() -> void:
	add_to_group("blood")
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	var drop_mesh := SphereMesh.new()
	drop_mesh.radius = 0.5
	drop_mesh.height = 1.0
	drop_mesh.radial_segments = 6
	drop_mesh.rings = 3
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(1, 1, 1)
	dm.vertex_color_use_as_albedo = true
	dm.roughness = 0.15
	dm.metallic_specular = 0.8
	drop_mesh.material = dm
	_mm.mesh = drop_mesh
	_mm.instance_count = MAX_DROPS
	_mm.visible_instance_count = 0
	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = _mm
	_mmi.extra_cull_margin = 1000.0
	add_child(_mmi)

	_quad = QuadMesh.new()
	_quad.size = Vector2.ONE
	for t in SPLAT_TEX:
		_splat_mats.append(_make_mat(t))
	_drop_mat = _make_mat(DROP_TEX)
	_hole_mat = _make_mat(HOLE_TEX)
	_hole_mat.roughness = 0.9
	for t in SPLAT_TEX:
		_splat_mats_green.append(_make_green_mat(t))
	_drop_mat_green = _make_green_mat(DROP_TEX)

func fx_materials() -> Array:
	var out: Array = _splat_mats.duplicate()
	out.append(_drop_mat)
	out.append(_hole_mat)
	out.append((_mm.mesh as PrimitiveMesh).material)
	out.append(LP.material(0.4))
	out.append_array(_splat_mats_green)
	out.append(_drop_mat_green)
	return out

## a 1-instance copy of the droplet MultiMesh (instanced draws use their own shader variant)
func prewarm_multimesh() -> Node3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _mm.mesh
	mm.instance_count = 1
	mm.set_instance_transform(0, Transform3D())
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	return mmi

static var _green_shader: Shader
func _make_green_mat(tex: Texture2D) -> ShaderMaterial:
	if _green_shader == null:
		_green_shader = Shader.new()
		_green_shader.code = """
shader_type spatial;
render_mode cull_disabled, depth_draw_never;
uniform sampler2D tex : source_color, filter_linear_mipmap;
void fragment() {
	vec4 c = texture(tex, UV);
	ALBEDO = vec3(c.r * 0.22, c.r * 0.95, c.g * 0.4);
	ALPHA = c.a;
	ROUGHNESS = 0.25;
}
"""
	var m := ShaderMaterial.new()
	m.shader = _green_shader
	m.set_shader_parameter("tex", tex)
	m.render_priority = 1
	return m

func _make_mat(tex: Texture2D) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.25
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = 1
	return m

# ---------------------------------------------------------------- spawning

## Spray of droplets. dir = main direction (normalised), spread 0..1.
func _spray_impl(origin: Vector3, dir: Vector3, count: int, speed: float, spread := 0.35, size := 0.012) -> void:
	count = maxi(1, int(count * 0.5))   # half the drops, a bit bigger each
	size *= 1.25
	for i in count:
		if _pos.size() >= MAX_DROPS:
			_kill(0)
		var d := (dir + Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * spread).normalized()
		_pos.append(origin + d * 0.01)
		_vel.append(d * speed * randf_range(0.45, 1.15))
		_size.append(size * randf_range(0.5, 1.5))
		_life.append(4.0)
		_green.append(1 if green else 0)

## Big splash in all directions (falls, punches, heavy impacts).
func _splash_impl(origin: Vector3, intensity: float, up := Vector3.UP) -> void:
	var n := int(clampf(intensity * 14.0, 6, 70))
	spray(origin, up, n, 1.6 + intensity * 0.8, 0.95, 0.013)

## Bullet entry/exit: blood out the back + some back-spatter.
func _bullet_wound_impl(pos: Vector3, dir: Vector3, normal: Vector3, body: Node3D, exit := false) -> void:
	if exit:
		spray(pos, dir, 55, 6.5, 0.28, 0.012)
		spray(pos, dir, 18, 3.0, 0.6, 0.02)
	else:
		spray(pos, normal * 0.6 - dir * 0.4, 14, 2.2, 0.5, 0.01)
		spray(pos, dir, 20, 4.0, 0.3, 0.011)
	splat_at(pos, normal, body, randf_range(0.03, 0.05), true)
	if body:
		var w := Node3D.new()
		body.add_child(w)
		w.global_position = pos + normal * 0.005
		_wounds.append([w, randf_range(8.0, 16.0), randf_range(0.05, 0.3), normal, green])

## Bullet hole on hard surfaces (+ small dust puff via dark droplets, no blood).
func _bullet_hole_impl(pos: Vector3, normal: Vector3, body: Node3D) -> void:
	var s := _new_splat(_hole_mat, randf_range(0.025, 0.035))
	_attach(s, pos, normal, body)

func _splat_at_impl(pos: Vector3, normal: Vector3, body: Node3D, size: float, big := false, is_green := false) -> void:
	is_green = is_green or green
	var mat: Material
	if is_green:
		mat = _splat_mats_green[randi() % _splat_mats_green.size()] if big or size > 0.04 else _drop_mat_green
	else:
		mat = _splat_mats[randi() % _splat_mats.size()] if big or size > 0.04 else _drop_mat
	var s := _new_splat(mat, size)
	_attach(s, pos, normal, body)

## Pulsing arterial spurt from a stump. `node` is a Node3D attached at the stump whose -Z
## points out of the wound. Lasts `duration` seconds, fading out.
func _gusher_impl(node: Node3D, duration: float, strength: float) -> void:
	_gushers.append([node, duration, strength, 0.0, duration, green])

func clean() -> void:
	for g in _gushers:
		if is_instance_valid(g[0]):
			g[0].queue_free()
	_gushers.clear()
	for s in _splats:
		if is_instance_valid(s):
			s.queue_free()
	_splats.clear()
	for w in _wounds:
		if is_instance_valid(w[0]):
			w[0].queue_free()
	_wounds.clear()
	_pos.clear(); _vel.clear(); _size.clear(); _life.clear(); _green.clear()
	_mm.visible_instance_count = 0

func drop_count() -> int:
	return _pos.size()

func splat_count() -> int:
	return _splats.size()

# ---------------------------------------------------------------- internals

func _new_splat(mat: Material, size: float) -> MeshInstance3D:
	var s: MeshInstance3D
	if _splats.size() >= MAX_SPLATS:
		s = _splats.pop_front()
		if not is_instance_valid(s):
			s = MeshInstance3D.new()
	else:
		s = MeshInstance3D.new()
	s.mesh = _quad
	s.material_override = mat
	s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	s.scale = Vector3.ONE * size
	_splats.append(s)
	return s

func _attach(s: MeshInstance3D, pos: Vector3, normal: Vector3, body: Node3D) -> void:
	var parent: Node = self
	if body and is_instance_valid(body) and (body is RigidBody3D):
		parent = body
	if s.get_parent():
		s.get_parent().remove_child(s)
	parent.add_child(s)
	var n := normal.normalized()
	if n.length() < 0.5:
		n = Vector3.UP
	var up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.95 else Vector3.FORWARD
	var b := Basis.looking_at(-n, up)   # quad faces +Z = n
	b = b * Basis(Vector3.BACK, randf() * TAU)
	var sc := s.scale
	s.global_transform = Transform3D(b, pos + n * (0.002 + randf() * 0.002))
	s.scale = sc

func _kill(i: int) -> void:
	var last := _pos.size() - 1
	_pos[i] = _pos[last]; _vel[i] = _vel[last]; _size[i] = _size[last]; _life[i] = _life[last]; _green[i] = _green[last]
	_pos.resize(last); _vel.resize(last); _size.resize(last); _life.resize(last); _green.resize(last)

func _physics_process(delta: float) -> void:
	_splat_sound_cd = maxf(0.0, _splat_sound_cd - delta)
	_space = get_world_3d().direct_space_state
	# wounds drip
	for wi in range(_wounds.size() - 1, -1, -1):
		var w = _wounds[wi]
		if not is_instance_valid(w[0]):
			_wounds.remove_at(wi)
			continue
		w[1] -= delta
		w[2] -= delta
		if w[2] <= 0.0:
			w[2] = randf_range(0.12, 0.6) * (1.0 + (16.0 - w[1]) * 0.08)
			var p: Vector3 = w[0].global_position
			if _pos.size() < MAX_DROPS:
				_pos.append(p)
				var v := Vector3(randf_range(-0.15, 0.15), -0.2, randf_range(-0.15, 0.15))
				var parent: Node = w[0].get_parent()
				if parent is RigidBody3D:
					v += parent.linear_velocity
				_vel.append(v)
				_size.append(randf_range(0.007, 0.012))
				_life.append(4.0)
				_green.append(1 if w[4] else 0)
		if w[1] <= 0.0:
			w[0].queue_free()
			_wounds.remove_at(wi)

	# gushers: heartbeat-pulsed spurts out of stumps
	for gi in range(_gushers.size() - 1, -1, -1):
		var g = _gushers[gi]
		if not is_instance_valid(g[0]):
			_gushers.remove_at(gi)
			continue
		g[1] -= delta
		g[3] += delta
		if g[1] <= 0.0:
			g[0].queue_free()
			_gushers.remove_at(gi)
			continue
		var fade: float = clampf(g[1] / g[4], 0.0, 1.0)
		var beat := pow(maxf(0.0, sin(g[3] * TAU * 1.4)), 3.0)
		var n := int(round((0.6 + beat * 4.0) * g[2] * fade))
		if n > 0:
			var node: Node3D = g[0]
			var out := -node.global_transform.basis.z
			var base_v := Vector3.ZERO
			var body := node.get_parent()
			if body is RigidBody3D:
				base_v = body.linear_velocity
			var sp := (1.2 + beat * 2.8) * (0.4 + 0.6 * fade)
			for k in n:
				if _pos.size() >= MAX_DROPS:
					_kill(0)
				var d := (out + Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 0.22).normalized()
				_pos.append(node.global_position + d * 0.01)
				_vel.append(base_v + d * sp * randf_range(0.7, 1.2))
				_size.append(randf_range(0.008, 0.015))
				_life.append(4.0)
				_green.append(1 if g[5] else 0)

	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = MASK
	q.collide_with_areas = false
	var i := 0
	while i < _pos.size():
		var p := _pos[i]
		var v := _vel[i] + GRAVITY * delta
		v *= (1.0 - 0.15 * delta)
		var np := p + v * delta
		q.from = p
		q.to = np
		var hit := _space.intersect_ray(q)
		if not hit.is_empty():
			var col = hit.collider
			if col and col.has_meta("is_hand"):
				col = col  # blood sticks to hands too
			var sz := _size[i] * randf_range(2.5, 5.0) * clampf(v.length() * 0.35, 0.6, 2.2)
			if sz > 0.045 or randf() < 0.45:   # most tiny drops leave no separate splat
				_depth += 1   # every machine lands its own drops (not broadcast)
				splat_at(hit.position, hit.normal, col, sz, sz > 0.05, _green[i] == 1)
				_depth -= 1
			if _splat_sound_cd <= 0.0 and v.length() > 3.0:
				_splat_sound_cd = 0.12
				var sfx := get_tree().get_first_node_in_group("sfx")
				if sfx:
					sfx.play("splat", hit.position, -14.0)
			_kill(i)
			continue
		_life[i] -= delta
		if _life[i] <= 0.0 or np.y < -20.0:
			_kill(i)
			continue
		_pos[i] = np
		_vel[i] = v
		i += 1

func _process(_d: float) -> void:
	var n := _pos.size()
	_mm.visible_instance_count = n
	for k in n:
		var v := _vel[k]
		var s := _size[k]
		var stretch := clampf(v.length() * 0.012 / maxf(s, 0.001), 1.0, 3.5)
		var b: Basis
		if v.length() > 0.05:
			var up := Vector3.UP if absf(v.normalized().dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
			b = Basis.looking_at(v, up) * Basis.from_scale(Vector3(s, s, s * stretch))
		else:
			b = Basis.from_scale(Vector3(s, s, s))
		_mm.set_instance_transform(k, Transform3D(b, _pos[k]))
		_mm.set_instance_color(k, GREEN_COL if _green[k] == 1 else RED_COL)

# ------------------------------------------------------------------ multiplayer gate
var _depth := 0
var _from_net := false
var _sync: Node = null

## true = run it here. Online, the host runs + broadcasts the outermost call; a guest only runs
## what the host sent (its own copies of the world would double everything).
func _net_gate(fn: String, args: Array) -> bool:
	if _sync == null or not is_instance_valid(_sync):
		_sync = get_tree().get_first_node_in_group("sync")
	if _sync == null or not _sync.net.online():
		return true
	if _sync.net.is_host:
		if _depth == 0:
			_sync.fx_blood(fn, args, green)
		return true
	return _from_net or _depth > 0

func spray(origin: Vector3, dir: Vector3, count: int, speed: float, spread := 0.35, size := 0.012) -> void:
	if not _net_gate("spray", [origin, dir, count, speed, spread, size]):
		return
	_depth += 1
	_spray_impl(origin, dir, count, speed, spread, size)
	_depth -= 1

func splash(origin: Vector3, intensity: float, up := Vector3.UP) -> void:
	if not _net_gate("splash", [origin, intensity, up]):
		return
	_depth += 1
	_splash_impl(origin, intensity, up)
	_depth -= 1

func bullet_wound(pos: Vector3, dir: Vector3, normal: Vector3, body: Node3D, exit := false) -> void:
	if not _net_gate("bullet_wound", [pos, dir, normal, body, exit]):
		return
	_depth += 1
	_bullet_wound_impl(pos, dir, normal, body, exit)
	_depth -= 1

func bullet_hole(pos: Vector3, normal: Vector3, body: Node3D) -> void:
	if not _net_gate("bullet_hole", [pos, normal, body]):
		return
	_depth += 1
	_bullet_hole_impl(pos, normal, body)
	_depth -= 1

func splat_at(pos: Vector3, normal: Vector3, body: Node3D, size: float, big := false, is_green := false) -> void:
	if not _net_gate("splat_at", [pos, normal, body, size, big, is_green or green]):
		return
	_depth += 1
	_splat_at_impl(pos, normal, body, size, big, is_green)
	_depth -= 1

func gusher(node: Node3D, duration: float, strength: float) -> void:
	if not _net_gate("gusher", [node, duration, strength]):
		return
	_depth += 1
	_gusher_impl(node, duration, strength)
	_depth -= 1
