extends Node3D
## Watch-style menu on the back of the left wrist. Turn the back of your left hand towards
## your face to show it; poke buttons with your right index finger.

const LP := preload("res://game/core/lowpoly.gd")

const BUTTONS := [
	["spawn_dummy", "SPAWN DUMMY"],
	["spawn_rounds", "SPAWN ROUNDS"],
	["spawn_remington", "SPAWN REMINGTON"],
	["spawn_attachments", "SPAWN ATTACHMENTS"],
	["spawn_m4", "SPAWN M4"],
	["spawn_m4_parts", "SPAWN M4 PARTS"],
	["spawn_556", "SPAWN 5.56 ROUNDS"],
	["spawn_shotgun", "SPAWN SHOTGUN"],
	["spawn_12ga", "SPAWN 12GA SHELLS"],
	["spawn_knife", "SPAWN KNIFE"],
	["spawn_len", "SPAWN LEN"],
	["spawn_thepa", "SPAWN THEPA"],
	["clean", "CLEAN BLOOD"],
	["reset", "RESET SCENE"],
]

var player: Node3D
var enabled := true
var _panel: Node3D
var _version_label: Label3D
var _cooldown := 0.0
var _button_nodes := {}

func setup(p_player: Node3D) -> void:
	player = p_player
	_panel = Node3D.new()
	# back of left wrist faces -X; panel lies on it, text readable from the -X side
	_panel.position = Vector3(-0.05, 0.0, 0.125)
	_panel.basis = Basis(Vector3.UP, -PI * 0.5)
	add_child(_panel)

	var bg := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.11, 0.08 + BUTTONS.size() * 0.024, 0.006)
	bg.mesh = bm
	var bgm := StandardMaterial3D.new()
	bgm.albedo_color = Color(0.08, 0.09, 0.1)
	bgm.roughness = 0.6
	bg.material_override = bgm
	bg.position = Vector3(0, 0, -0.004)
	_panel.add_child(bg)

	var title := Label3D.new()
	title.text = "REMINGTON VR"
	title.font_size = 32
	title.pixel_size = 0.0004
	title.position = Vector3(0, BUTTONS.size() * 0.012 + 0.024, 0.001)
	title.modulate = Color(0.9, 0.25, 0.2)
	_panel.add_child(title)

	for i in BUTTONS.size():
		var id: String = BUTTONS[i][0]
		var y := BUTTONS.size() * 0.012 - i * 0.024
		var btn := Node3D.new()
		btn.position = Vector3(0, y, 0)
		_panel.add_child(btn)
		var mi := MeshInstance3D.new()
		var m := BoxMesh.new()
		m.size = Vector3(0.095, 0.019, 0.008)
		mi.mesh = m
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.22, 0.24, 0.27)
		mi.material_override = mat
		btn.add_child(mi)
		var lbl := Label3D.new()
		lbl.text = BUTTONS[i][1]
		lbl.font_size = 26
		lbl.pixel_size = 0.00036
		lbl.position = Vector3(0, 0, 0.0045)
		btn.add_child(lbl)
		var area := Area3D.new()
		area.collision_layer = 0
		area.collision_mask = 128
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(0.095, 0.019, 0.03)
		cs.shape = bs
		cs.position = Vector3(0, 0, 0.01)
		area.add_child(cs)
		btn.add_child(area)
		area.area_entered.connect(func(_a): _press(id))
		_button_nodes[id] = [btn, mat]

	_version_label = Label3D.new()
	_version_label.font_size = 22
	_version_label.pixel_size = 0.00034
	_version_label.position = Vector3(0, -BUTTONS.size() * 0.012 - 0.018, 0.001)
	_version_label.modulate = Color(0.6, 0.65, 0.7)
	_panel.add_child(_version_label)
	_version_label.text = "patch v%d" % int(Engine.get_meta("patch_version", 0))

func _process(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	if player == null:
		return
	var to_head: Vector3 = (player.head_position() - global_position).normalized()
	var back: Vector3 = -global_transform.basis.x
	var show := enabled and back.dot(to_head) > 0.45
	_panel.visible = show
	for id in _button_nodes:
		var n = _button_nodes[id]
		n[0].position.z = lerpf(n[0].position.z, 0.0, delta * 12.0)
		var a := n[0].get_child(2) as Area3D
		a.monitoring = show

func _press(id: String) -> void:
	if not _panel.visible or _cooldown > 0.0:
		return
	_cooldown = 0.45
	var n = _button_nodes[id]
	n[0].position.z = -0.004
	n[1].albedo_color = Color(0.7, 0.2, 0.15)
	get_tree().create_timer(0.15).timeout.connect(func(): n[1].albedo_color = Color(0.22, 0.24, 0.27))
	var game := get_tree().get_first_node_in_group("game")
	if game:
		game.call_deferred("menu_action", id)
