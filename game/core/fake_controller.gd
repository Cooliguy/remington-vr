extends Node3D
## Stand-in for XRController3D when no headset is present (desktop preview / automated tests).
## Same input API: get_float / get_vector2 / is_button_pressed.

var floats := {"grip": 0.0, "trigger": 0.0}
var vectors := {"primary": Vector2.ZERO}
var buttons := {}

func get_float(n: StringName) -> float:
	return floats.get(String(n), 0.0)

func get_vector2(n: StringName) -> Vector2:
	return vectors.get(String(n), Vector2.ZERO)

func is_button_pressed(n: StringName) -> bool:
	return buttons.get(String(n), false)

func get_has_tracking_data() -> bool:
	return true
