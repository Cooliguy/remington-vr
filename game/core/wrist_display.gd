extends Label3D
## Watch-style readout on the back of the off-hand wrist: turn your wrist toward your face to read it.
## Shows the patch, frame rate, multiplayer room / players and what you're holding.

var hand: Node3D
var player: Node3D
var _t := 0.0

func setup(p_player: Node3D, p_hand: Node3D) -> void:
	player = p_player
	hand = p_hand

func _ready() -> void:
	font_size = 34
	pixel_size = 0.00045
	outline_size = 6
	modulate = Color(0.55, 0.95, 1.0)
	no_depth_test = false
	horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	top_level = true
	visible = false

func _process(delta: float) -> void:
	if hand == null or not is_instance_valid(hand):
		return
	# back of the wrist: a little behind the knuckles, on the side facing away from the palm
	var hx: Transform3D = hand.global_transform
	var up_out: Vector3 = hx.basis.y.normalized()
	var pos: Vector3 = hx * Vector3(0.0, 0.045, 0.085)
	var to_eye: Vector3 = player.camera.global_position - pos
	visible = to_eye.length() < 0.6 and up_out.dot(to_eye.normalized()) > 0.55
	if not visible:
		return
	global_transform = Transform3D(Basis.looking_at(-to_eye, hx.basis.z), pos)
	_t -= delta
	if _t > 0.0:
		return
	_t = 0.5
	var net := get_tree().get_first_node_in_group("net")
	var net_line := "offline"
	if net and net.online():
		net_line = "room %s · %d players" % [net.room, net.peers.size()]
	var held := "-"
	for h in [player.left_hand, player.right_hand]:
		if is_instance_valid(h.held):
			var r = h.held
			if r.has_method("get_gun") and r.get_gun():
				r = r.get_gun()
			held = String(r.get_meta("gun", r.get_meta("kind", r.name))) if r.has_method("ammo_text") == false else "%s %s" % [String(r.get_meta("gun", "")), r.ammo_text()]
	text = "PATCH %d   %d FPS\n%s\nhand: %s" % [int(Engine.get_meta("patch_version", 0)), Engine.get_frames_per_second(), net_line, held]
