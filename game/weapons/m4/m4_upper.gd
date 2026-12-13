extends Node3D
## The M4's upper receiver: hinges open around the front pivot pin and hosts the barrel (threaded),
## the top rail, the bolt carrier group and the charging handle. Positioned at the pivot pin.

var gun: RigidBody3D
var mounts := {}

func setup(p_gun: RigidBody3D, pivot: Vector3) -> void:
	gun = p_gun
	name = "UpperReceiver"
	add_to_group("mount_hosts")
	var o := -pivot   # gun-space point -> upper-local
	mounts = {
		"barrel": {"type": "thread", "xf": Transform3D(Basis(), o), "axis": Vector3(0, 0, -1), "travel": 0.012, "turns": 1.0,
			"accepts": ["barrel_10", "barrel_14", "barrel_20"], "item": null},
		"top_rail": {"type": "rail", "xf": Transform3D(Basis(), o + Vector3(0, 0.06, 0.03)), "axis": Vector3(0, 0, 1), "travel": 0.12,
			"accepts": ["scope", "laser"], "item": null},
		"bcg": {"type": "slot", "xf": Transform3D(Basis(), o + Vector3(0, 0, 0.12)), "axis": Vector3(0, 0, 1), "travel": 0.2,
			"accepts": ["bcg"], "item": null},
		"charging_handle": {"type": "slot", "xf": Transform3D(Basis(), o + Vector3(0, 0.018, 0.19)), "axis": Vector3(0, 0, 1), "travel": 0.21,
			"accepts": ["charging_handle"], "item": null},
	}

func get_gun() -> PhysicsBody3D:
	return gun

func mount_allowed(n: String, part, removing: bool) -> bool:
	return gun.upper_mount_allowed(n, part, removing)

func mount_limit(n: String, part) -> Vector2:
	return gun.upper_mount_limit(n, part)

func settle_part(n: String, part, delta: float) -> bool:
	return gun.upper_settle_part(n, part, delta)

func on_mount_changed(n: String) -> void:
	gun.on_mount_changed(n)

func on_mount_moved(n: String, part) -> void:
	gun.on_mount_moved(n, part)

func on_part_released(n: String, part) -> void:
	gun.on_part_released(n, part)
