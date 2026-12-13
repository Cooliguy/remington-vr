extends Node3D
## Pooled one-shot 3D sounds. Use: get_tree().get_first_node_in_group("sfx").play("shot", pos)

const SOUNDS := {
	"shot": preload("res://game/audio/shot.wav"),
	"dry": preload("res://game/audio/dry.wav"),
	"bolt_up": preload("res://game/audio/bolt_up.wav"),
	"bolt_back": preload("res://game/audio/bolt_back.wav"),
	"bolt_fwd": preload("res://game/audio/bolt_fwd.wav"),
	"load": preload("res://game/audio/load.wav"),
	"case": preload("res://game/audio/case.wav"),
	"hit_flesh": preload("res://game/audio/hit_flesh.wav"),
	"splat": preload("res://game/audio/splat.wav"),
	"punch": preload("res://game/audio/punch.wav"),
	"impact": preload("res://game/audio/impact.wav"),
	"shot_suppressed": preload("res://game/audio/shot_suppressed.wav"),
	"crunch": preload("res://game/audio/crunch.wav"),
	"gush": preload("res://game/audio/gush.wav"),
}
const POOL := 24

var _players: Array[AudioStreamPlayer3D] = []
var _next := 0

func _ready() -> void:
	add_to_group("sfx")
	for i in POOL:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 4.0
		p.max_distance = 80.0
		add_child(p)
		_players.append(p)

func play(id: String, pos: Vector3, volume_db := 0.0, pitch := 1.0) -> void:
	if not SOUNDS.has(id):
		return
	var p := _players[_next]
	_next = (_next + 1) % POOL
	p.stream = SOUNDS[id]
	p.global_position = pos
	p.volume_db = volume_db
	p.pitch_scale = pitch * randf_range(0.94, 1.06)
	p.play()
