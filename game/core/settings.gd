extends Node
## Player comfort settings, saved on the device (user://settings.cfg) so they survive patches.

signal changed

const PATH := "user://settings.cfg"
const EYE_HEIGHT := 1.65        # seated players get lifted to this standing eye height

var turn_mode := "snap"         # "snap" | "smooth"
var snap_deg := 30.0
var smooth_deg_s := 120.0
var seated := false
var height_offset := 0.0        # metres added to the play-space height (seated calibration)
var left_handed := false        # move on the right stick, turn on the left; holsters mirrored
var jams := true                # guns can malfunction (stovepipes, stuck cases)
var holster_offsets := {}       # slot name -> Vector3 (body frame: x right, y up, z forward)

func _ready() -> void:
	add_to_group("settings")
	load_settings()

func load_settings() -> void:
	var c := ConfigFile.new()
	if c.load(PATH) != OK:
		return
	turn_mode = c.get_value("comfort", "turn_mode", turn_mode)
	snap_deg = c.get_value("comfort", "snap_deg", snap_deg)
	smooth_deg_s = c.get_value("comfort", "smooth_deg_s", smooth_deg_s)
	seated = c.get_value("comfort", "seated", seated)
	height_offset = c.get_value("comfort", "height_offset", height_offset)
	left_handed = c.get_value("comfort", "left_handed", left_handed)
	holster_offsets = c.get_value("holsters", "offsets", {})
	jams = c.get_value("guns", "jams", jams)

func save() -> void:
	var c := ConfigFile.new()
	c.set_value("comfort", "turn_mode", turn_mode)
	c.set_value("comfort", "snap_deg", snap_deg)
	c.set_value("comfort", "smooth_deg_s", smooth_deg_s)
	c.set_value("comfort", "seated", seated)
	c.set_value("comfort", "height_offset", height_offset)
	c.set_value("comfort", "left_handed", left_handed)
	c.set_value("holsters", "offsets", holster_offsets)
	c.set_value("guns", "jams", jams)
	c.save(PATH)
	changed.emit()
