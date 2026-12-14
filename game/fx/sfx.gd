extends Node3D
## Pooled one-shot 3D sounds with random takes. Use:
## get_tree().get_first_node_in_group("sfx").play("shot", pos)
## Recordings: Free Firearm Sound Library (CC0) + Oculus Audio Pack 01 (CC BY 4.0), see CREDITS.md.

const DIR := "res://game/audio/sfx/"
## id -> file prefixes in game/audio/sfx (every <prefix>_N.ogg is a take)
const BANKS := {
	"shot": ["shot", "shotb"],
	"shot_suppressed": ["shot_suppressed", "shot_suppressedb"],
	"bolt_up": ["bolt_up"], "bolt_back": ["bolt_back"], "bolt_fwd": ["bolt_fwd"], "bolt_down": ["bolt_down"],
	"load": ["load"], "dry": ["dry"], "case": ["case"],
	"punch": ["punch"], "punch_hard": ["punchhard"], "squish": ["squish"], "crunch": ["crunch"],
	"metal": ["metal"], "whoosh": ["whoosh"], "gear": ["gear"],
	"wood": ["wood"], "cough": ["cough"], "plastic": ["plastic"], "metal_drop": ["metaldrop"],
	"m4_shot": ["m4_shot", "m4_shotb"], "m4_mag_in": ["m4_mag_in"], "m4_mag_out": ["m4_mag_out"],
	"m4_rack": ["m4_rack"], "m4_ch_return": ["m4_ch_return"], "m4_dry": ["m4_dry"],
	"m4_safety": ["m4_safety", "m4_safety_off"],
	"sg_shot": ["sg_shot", "sg_shotb"], "sg_load": ["sg_load"], "sg_dry": ["sg_dry"],
	"sg_open": ["sg_open"], "sg_close": ["sg_close"],
}
## old synthesized sounds still used where no recording fits
const LEGACY := {
	"impact": preload("res://game/audio/impact.wav"),
	"gush": preload("res://game/audio/gush.wav"),
}
## layered sounds: id -> [[bank, volume offset dB], ...]
const COMBOS := {
	"hit_flesh": [["punch_hard", -2.0], ["squish", -4.0]],
	"splat": [["squish", -6.0]],
	"gush": [["squish", 0.0], ["gush_legacy", -4.0]],
}
const POOL := 24

var _players: Array[AudioStreamPlayer3D] = []
var _next := 0
var _streams := {}   # id -> Array[AudioStream]

func _ready() -> void:
	add_to_group("sfx")
	for id in BANKS:
		var arr: Array = []
		for prefix in BANKS[id]:
			for i in 8:
				var p: String = DIR + prefix + "_" + str(i) + ".ogg"
				if ResourceLoader.exists(p):
					arr.append(load(p))
		_streams[id] = arr
	_streams["impact"] = [LEGACY["impact"]]
	_streams["gush_legacy"] = [LEGACY["gush"]]
	for i in POOL:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 4.0
		p.max_distance = 80.0
		p.attenuation_filter_cutoff_hz = 12000.0
		add_child(p)
		_players.append(p)
	# warehouse room tone, quiet and looped
	var amb := AudioStreamPlayer.new()
	var s: AudioStreamOggVorbis = load(DIR + "ambience.ogg")
	if s:
		s.loop = true
		amb.stream = s
		amb.volume_db = -26.0
		add_child(amb)
		amb.play()

func has_sound(id: String) -> bool:
	return COMBOS.has(id) or (_streams.has(id) and not _streams[id].is_empty())

var _sync: Node = null
var _from_net := false

## Online: the host's sounds go to everyone; a guest only plays sounds from the host (its copies of
## the world would double them) plus its own local ones via play_local().
func play(id: String, pos: Vector3, volume_db := 0.0, pitch := 1.0) -> void:
	if _sync == null or not is_instance_valid(_sync):
		_sync = get_tree().get_first_node_in_group("sync")
	if _sync and _sync.net.online() and not _from_net:
		if _sync.net.is_host:
			_sync.fx_sound(id, pos, volume_db, pitch)
		else:
			return
	play_local(id, pos, volume_db, pitch)

func play_local(id: String, pos: Vector3, volume_db := 0.0, pitch := 1.0) -> void:
	if COMBOS.has(id):
		for layer in COMBOS[id]:
			_play_one(String(layer[0]), pos, volume_db + float(layer[1]), pitch)
		return
	_play_one(id, pos, volume_db, pitch)

func _play_one(id: String, pos: Vector3, volume_db: float, pitch: float) -> void:
	var arr: Array = _streams.get(id, [])
	if arr.is_empty():
		return
	var p := _players[_next]
	_next = (_next + 1) % POOL
	p.stream = arr[randi() % arr.size()]
	p.global_position = pos
	p.volume_db = volume_db
	p.pitch_scale = pitch * randf_range(0.95, 1.05)
	p.play()
