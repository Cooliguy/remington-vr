extends CharacterBody3D
## Player: XR origin + camera + controllers, smooth locomotion (left stick),
## snap turn (right stick), body capsule that follows the head, two physics hands.

const PhysicsHand := preload("res://game/core/physics_hand.gd")
const FakeController := preload("res://game/core/fake_controller.gd")
const WristMenu := preload("res://game/core/wrist_menu.gd")

const SPEED := 2.4
const SNAP_ANGLE := deg_to_rad(30.0)

var xr_active := false
var origin: XROrigin3D
var camera: Camera3D
var left_ctrl: Node3D
var right_ctrl: Node3D
var left_hand: RigidBody3D
var right_hand: RigidBody3D
var wrist_menu: Node3D
var _snap_ready := true
var _left_aim: XRController3D = null
var _right_aim: XRController3D = null
var _fall_v := 0.0
var _crouch := false
var _crouch_y := 0.0
var _crouch_click := false
const CROUCH_DROP := 0.45

func _settings() -> Node:
	return get_tree().get_first_node_in_group("settings")

## Seated: lift the play space so your eyes sit at standing height. Standing: back to real height.
func calibrate_height() -> void:
	var st := _settings()
	if st == null:
		return
	if st.seated:
		st.height_offset = st.EYE_HEIGHT - camera.position.y
	else:
		st.height_offset = 0.0
	st.save()

func setup(world: Node3D, p_xr_active: bool) -> void:
	xr_active = p_xr_active
	name = "Player"
	add_to_group("player")
	collision_layer = PhysicsHand.L_PLAYER
	collision_mask = PhysicsHand.L_WORLD
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.2
	cap.height = 1.5
	cs.shape = cap
	cs.position = Vector3(0, 0.75, 0)
	add_child(cs)

	origin = XROrigin3D.new()
	add_child(origin)
	if xr_active:
		camera = XRCamera3D.new()
		var l := XRController3D.new()
		l.tracker = &"left_hand"
		l.pose = &"grip"
		var r := XRController3D.new()
		r.tracker = &"right_hand"
		r.pose = &"grip"
		left_ctrl = l
		right_ctrl = r
		# aim poses: hands take their rotation from these (the grip pose's axis follows the
		# controller handle, which points steeply up on Touch controllers)
		_left_aim = XRController3D.new()
		_left_aim.tracker = &"left_hand"
		_left_aim.pose = &"aim"
		_left_aim.name = "LeftAim"
		_right_aim = XRController3D.new()
		_right_aim.tracker = &"right_hand"
		_right_aim.pose = &"aim"
		_right_aim.name = "RightAim"
	else:
		camera = Camera3D.new()
		camera.position = Vector3(0, 1.65, 0)
		left_ctrl = FakeController.new()
		right_ctrl = FakeController.new()
		left_ctrl.position = Vector3(-0.2, 1.15, -0.35)
		right_ctrl.position = Vector3(0.2, 1.15, -0.35)
	camera.near = 0.03
	camera.far = 200.0
	camera.current = true
	origin.add_child(camera)
	left_ctrl.name = "LeftController"
	right_ctrl.name = "RightController"
	origin.add_child(left_ctrl)
	origin.add_child(right_ctrl)
	if _left_aim:
		origin.add_child(_left_aim)
		origin.add_child(_right_aim)

	left_hand = PhysicsHand.new()
	left_hand.setup(left_ctrl, -1.0, self)
	right_hand = PhysicsHand.new()
	right_hand.setup(right_ctrl, 1.0, self)
	left_hand.aim_controller = _left_aim
	right_hand.aim_controller = _right_aim
	left_hand.other_hand = right_hand
	right_hand.other_hand = left_hand
	world.add_child(left_hand)
	world.add_child(right_hand)

	wrist_menu = WristMenu.new()
	left_ctrl.add_child(wrist_menu)
	wrist_menu.setup(self)

func place_hands() -> void:
	left_hand.snap_to_controller()
	right_hand.snap_to_controller()

func teleport_to(pos: Vector3, yaw: float) -> void:
	global_position = pos
	rotation = Vector3(0, yaw, 0)
	velocity = Vector3.ZERO
	await get_tree().physics_frame
	place_hands()

func head_position() -> Vector3:
	return camera.global_position

func _physics_process(delta: float) -> void:
	# keep the capsule under the head (room-scale)
	var head := camera.global_position
	var off := Vector3(head.x - global_position.x, 0.0, head.z - global_position.z)
	if xr_active and off.length() > 0.001:
		origin.global_position -= off

	var st := _settings()
	var lefty: bool = st != null and st.left_handed
	var move_ctrl: Node3D = right_ctrl if lefty else left_ctrl
	var turn_ctrl: Node3D = left_ctrl if lefty else right_ctrl
	# play-space height: seated lift + crouch toggle (click the turning stick)
	var click: bool = turn_ctrl.is_button_pressed("primary_click")
	if click and not _crouch_click:
		_crouch = not _crouch
	_crouch_click = click
	_crouch_y = move_toward(_crouch_y, -CROUCH_DROP if _crouch else 0.0, delta * 2.5)
	if xr_active:
		origin.position.y = (st.height_offset if st else 0.0) + _crouch_y

	var move := Vector3.ZERO
	var stick: Vector2 = move_ctrl.get_vector2("primary")
	if stick.length() > 0.15:
		var fwd := -camera.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		var right := fwd.cross(Vector3.UP)
		move = (right * stick.x + fwd * stick.y) * SPEED

	if is_on_floor():
		_fall_v = 0.0
	else:
		_fall_v -= 9.81 * delta
	velocity = Vector3(move.x, _fall_v, move.z) + (off / delta if xr_active else Vector3.ZERO)
	move_and_slide()

	var turn: float = turn_ctrl.get_vector2("primary").x
	if st != null and st.turn_mode == "smooth":
		if absf(turn) > 0.15:
			var k := (absf(turn) - 0.15) / 0.85 * signf(turn)
			_snap_turn(-deg_to_rad(st.smooth_deg_s) * k * delta)
	elif _snap_ready and absf(turn) > 0.7:
		_snap_ready = false
		_snap_turn(-deg_to_rad(st.snap_deg if st else 30.0) * signf(turn))
	elif absf(turn) < 0.3:
		_snap_ready = true

func _snap_turn(angle: float) -> void:
	var pivot := camera.global_position
	var t := global_transform
	var rot := Transform3D(Basis(Vector3.UP, angle), Vector3.ZERO)
	var p := t.origin - pivot
	t.origin = pivot + rot.basis * p
	t.basis = rot.basis * t.basis
	global_transform = t
	# hands get pulled along by their drive; held objects follow through the joints
