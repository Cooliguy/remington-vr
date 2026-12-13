extends RigidBody3D
## One body part of a test dummy. Forwards bullet hits and impacts to the dummy.

var dummy: Node3D
var part := ""
var _prev_vel := Vector3.ZERO

func _ready() -> void:
	contact_monitor = true
	max_contacts_reported = 3
	body_entered.connect(_on_body_entered)

func _physics_process(_d: float) -> void:
	_prev_vel = linear_velocity

func on_bullet_hit(pos: Vector3, dir: Vector3, normal: Vector3, energy: float) -> void:
	if is_instance_valid(dummy):
		dummy.bullet_hit(self, pos, dir, normal, energy)

func on_hand_grab(_hand, _kind) -> void:
	if is_instance_valid(dummy):
		dummy.grabbed_count += 1

func on_hand_release(_hand, _kind) -> void:
	if is_instance_valid(dummy):
		dummy.grabbed_count = maxi(0, dummy.grabbed_count - 1)

func _on_body_entered(other: Node) -> void:
	if not is_instance_valid(dummy):
		return
	if other is RigidBody3D and other.has_meta("is_hand"):
		var rel: float = ((other as RigidBody3D).linear_velocity - _prev_vel).length()
		dummy.hand_hit(self, other, rel)
		return
	if other.has_meta("dummy_owner") and other.get_meta("dummy_owner") == dummy:
		return
	var other_v := Vector3.ZERO
	if other is RigidBody3D:
		other_v = (other as RigidBody3D).linear_velocity
	var rel_speed := (_prev_vel - other_v).length()
	dummy.impact(self, rel_speed)
