extends Node3D
## Simulated bullets: travel time + drop, raycast each tick, penetrate soft targets
## (entry + exit wounds), push rigid bodies, leave holes on hard surfaces.

const MASK := 1 | 2 | 4
const GRAVITY := Vector3(0, -9.81, 0)

var _bullets: Array = []   # {pos, vel, life, exclude:Array[RID], pen}
var _tracer: MeshInstance3D
var _tracer_im: ImmediateMesh

func _ready() -> void:
	add_to_group("ballistics")
	_tracer_im = ImmediateMesh.new()
	_tracer = MeshInstance3D.new()
	_tracer.mesh = _tracer_im
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.85, 0.5, 0.35)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_tracer.material_override = m
	_tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_tracer)

## energy: impulse/damage scale (1.0 = .30-06 rifle round)
func fire(origin: Vector3, dir: Vector3, speed := 850.0, energy := 1.0, exclude: Array[RID] = []) -> void:
	_bullets.append({"pos": origin, "vel": dir.normalized() * speed, "life": 2.5, "exclude": exclude.duplicate(), "pen": 3, "energy": energy, "trail": [origin]})

func active_count() -> int:
	return _bullets.size()

func _physics_process(delta: float) -> void:
	if _bullets.is_empty():
		return
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = MASK
	for bi in range(_bullets.size() - 1, -1, -1):
		var b: Dictionary = _bullets[bi]
		var remaining := delta
		var alive := true
		var guard := 0
		while remaining > 0.0 and alive and guard < 6:
			guard += 1
			var v: Vector3 = b.vel
			var p: Vector3 = b.pos
			var np := p + v * remaining + GRAVITY * 0.5 * remaining * remaining
			q.from = p
			q.to = np
			q.exclude = b.exclude
			var hit := space.intersect_ray(q)
			if hit.is_empty():
				b.pos = np
				b.vel = v + GRAVITY * remaining
				remaining = 0.0
				break
			var frac := p.distance_to(hit.position) / maxf(p.distance_to(np), 1e-6)
			remaining *= (1.0 - frac)
			b.pos = hit.position
			(b.trail as Array).append(hit.position)
			alive = _on_hit(b, hit)
		b.life -= delta
		(b.trail as Array).append(b.pos)
		if not alive or b.life <= 0.0 or (b.vel as Vector3).length() < 60.0:
			_bullets.remove_at(bi)
	_draw_tracers()

func _on_hit(b: Dictionary, hit: Dictionary) -> bool:
	var col: Object = hit.collider
	if "--selftest" in OS.get_cmdline_user_args():
		print("[bullet] hit ", col.name if col else "?", " at ", hit.position)
	var dir: Vector3 = (b.vel as Vector3).normalized()
	var energy: float = b.energy * clampf((b.vel as Vector3).length() / 850.0, 0.0, 1.0)
	var blood := get_tree().get_first_node_in_group("blood")
	var sfx := get_tree().get_first_node_in_group("sfx")
	if col and col.has_method("on_bullet_hit"):
		col.on_bullet_hit(hit.position, dir, hit.normal, energy)
		# penetrate: find the exit point by casting back from inside
		b.exclude.append(hit.rid)
		b.pen -= 1
		var exit_from: Vector3 = hit.position + dir * 0.6
		var space := get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(exit_from, hit.position, MASK)
		q.hit_from_inside = false
		var back := space.intersect_ray(q)
		if not back.is_empty() and back.collider == col:
			if blood:
				blood.bullet_wound(back.position, dir, back.normal, col as Node3D, true)
			b.pos = back.position + dir * 0.002
		b.vel = (b.vel as Vector3) * 0.72
		return b.pen > 0
	if col is RigidBody3D:
		var rb := col as RigidBody3D
		rb.apply_impulse(dir * 18.0 * energy, hit.position - rb.global_position)
		if col.has_meta("is_hand"):
			return false
		if blood:
			blood.bullet_hole(hit.position, hit.normal, rb)
		if sfx:
			sfx.play("impact", hit.position, -6.0)
		b.exclude.append(hit.rid)
		b.vel = (b.vel as Vector3) * 0.4
		return (b.vel as Vector3).length() > 200.0
	# static world
	if blood:
		blood.bullet_hole(hit.position, hit.normal, null)
	if sfx:
		sfx.play("impact", hit.position, -4.0)
	return false

func _draw_tracers() -> void:
	_tracer_im.clear_surfaces()
	var any := false
	for b in _bullets:
		var tr: Array = b.trail
		if tr.size() >= 2:
			if not any:
				_tracer_im.surface_begin(Mesh.PRIMITIVE_LINES)
				any = true
			_tracer_im.surface_add_vertex(tr[tr.size() - 2])
			_tracer_im.surface_add_vertex(tr[tr.size() - 1])
		if tr.size() > 2:
			tr.pop_front()
	if any:
		_tracer_im.surface_end()
