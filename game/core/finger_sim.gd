extends RefCounted
## Beyond-Sandbox-style fingers: every finger joint is a spring-damper chasing the pose your
## controller asks for. Joints collide with the world both ways, so fingers rest on surfaces, bend
## back when you press your hand onto a table, wrap around what you hold, wobble when you swing your
## hand, and push / flick light objects they hit.

const K := 700.0            # spring (rad/s² per rad)
const DAMP := 30.0          # damping
const HYPER := -0.55        # how far a joint can bend backwards (rad)
const CURL_LIMIT := 2.2     # max curl per joint (rad)
const RADIUS := 0.0085      # finger thickness (before hand scale)
const INERTIA := 2.2        # how much hand acceleration swings the fingers
const FLICK := 0.012        # impulse per (rad/s) of finger speed when it hits a light body

var hand: RigidBody3D
var visual: Node3D
var scale := 1.0
var ang := []   # [finger][joint] current angle
var vel := []
var _q: PhysicsShapeQueryParameters3D
var _sphere: SphereShape3D
var _near_q: PhysicsShapeQueryParameters3D
var _prev_hand_v := Vector3.ZERO
var touching := [false, false, false, false, false]
var _frame := 0

func setup(p_hand: RigidBody3D, p_visual: Node3D, p_scale: float, exclude: Array[RID]) -> void:
	hand = p_hand
	visual = p_visual
	scale = p_scale
	for i in 5:
		ang.append([0.0, 0.0, 0.0])
		vel.append([0.0, 0.0, 0.0])
	_sphere = SphereShape3D.new()
	_sphere.radius = RADIUS * scale
	_q = PhysicsShapeQueryParameters3D.new()
	_q.shape = _sphere
	_q.collision_mask = 1 | 2 | 4
	_q.exclude = exclude
	_near_q = PhysicsShapeQueryParameters3D.new()
	var ns := SphereShape3D.new()
	ns.radius = 0.17 * scale
	_near_q.shape = ns
	_near_q.collision_mask = 1 | 2 | 4
	_near_q.exclude = exclude

## curls: [index, middle, ring, pinky, thumb] in 0..1
func step(curls: Array, delta: float) -> void:
	var space := hand.get_world_3d().direct_space_state
	var hv := hand.linear_velocity
	var hacc := ((hv - _prev_hand_v) / maxf(delta, 1e-4)).limit_length(80.0)
	_prev_hand_v = hv
	# collisions only with an empty hand, every other tick (holding = tuned hold pose, saves a lot of CPU)
	_frame += 1
	var near := false
	if hand.held == null and _frame % 2 == 0:
		_near_q.transform = Transform3D(Basis(), hand.global_position)
		near = not space.intersect_shape(_near_q, 1).is_empty()
	for i in 5:
		var tgt: Array = visual.curl_angles(i, curls[i])
		var curl_dir: Vector3 = visual.finger_pad_dir(i, 0)
		# hand acceleration swings fingers the opposite way (they lag behind)
		var swing := -hacc.dot(curl_dir) * INERTIA
		var first := 1 if i == 4 else 0
		touching[i] = false
		for j in range(first, 3):
			var a: float = ang[i][j]
			var v: float = vel[i][j]
			var acc: float = K * (float(tgt[j]) - a) - DAMP * v + swing * (1.0 - 0.25 * j)
			v += acc * delta
			var na := clampf(a + v * delta, HYPER, CURL_LIMIT)
			if na == HYPER or na == CURL_LIMIT:
				v = 0.0
			if near:
				visual.set_segment(i, j, na)
				var hit = _seg_hit(space, i, j)
				if hit != null:
					touching[i] = true
					_push(hit, i, j, v)
					# back off towards the old angle; if that is blocked too (hand pressed into
					# something), search outwards for the closest free angle
					visual.set_segment(i, j, a)
					if _seg_hit(space, i, j) == null:
						var lo := a
						var hi := na
						for it in 3:
							var mid := (lo + hi) * 0.5
							visual.set_segment(i, j, mid)
							if _seg_hit(space, i, j) == null:
								lo = mid
							else:
								hi = mid
						na = lo
					else:
						na = _free_angle(space, i, j, a)
					v = 0.0
			ang[i][j] = na
			vel[i][j] = v
			visual.set_segment(i, j, na)
		if i == 4:
			visual.set_segment(4, 0, 0.0)

func _seg_hit(space: PhysicsDirectSpaceState3D, i: int, j: int):
	var pts: Array = visual.segment_points(i, j)
	var pad: Vector3 = visual.finger_pad_dir(i, j) * (0.003 * scale)
	for p in [pts[1] + pad]:
		_q.transform = Transform3D(Basis(), p)
		var r := space.intersect_shape(_q, 1)
		if not r.is_empty():
			return r[0]
	return null

func _free_angle(space: PhysicsDirectSpaceState3D, i: int, j: int, a: float) -> float:
	for n in range(1, 8):
		for s in [-1.0, 1.0]:      # prefer bending back (pressed onto a surface)
			var t := clampf(a + s * 0.12 * n, HYPER, CURL_LIMIT)
			visual.set_segment(i, j, t)
			if _seg_hit(space, i, j) == null:
				return t
	return a

## A finger moving into a light body gives it a push (flicks, pokes, nudges).
func _push(hit: Dictionary, i: int, j: int, v: float) -> void:
	var c = hit.get("collider")
	if not (c is RigidBody3D) or c.freeze or c == hand.held:
		return
	if absf(v) < 2.0:
		return
	var pts: Array = visual.segment_points(i, j)
	var dir: Vector3 = visual.finger_pad_dir(i, j) * signf(v)
	var imp := dir * minf(absf(v) * FLICK, 0.25) + hand.linear_velocity * 0.02
	(c as RigidBody3D).apply_impulse(imp, pts[1] - (c as RigidBody3D).global_position)

## 0..1 how curled finger i is (for tests / UI)
func curl_amount(i: int) -> float:
	var full: Array = visual.curl_angles(i, 1.0)
	var s := 0.0
	var f := 0.0
	for j in 3:
		s += float(ang[i][j])
		f += float(full[j])
	return s / maxf(f, 1e-4)
