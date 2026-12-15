extends RefCounted
## Malfunctions. Each shot rolls once per gun (Settings > JAMS turns them off).
##   1911 / M4    stovepipe: the empty case is caught upright in the ejection port, the action
##                stays short of battery. Clear: rack the slide / charging handle all the way back.
##   Remington    failure to extract: the case stays in the chamber when the bolt opens.
##                Clear: cycle the bolt again.
##   Shotgun      stuck hull: it doesn't kick out when the barrels open. Clear: close + reopen.
## Tests can force the next roll with gun.set_meta("force_jam", true).

const CHANCE := {"pistol": 1.0 / 35.0, "m4": 1.0 / 55.0, "remington700": 1.0 / 40.0, "shotgun": 1.0 / 25.0}

static func enabled(gun: Node) -> bool:
	if not gun.is_inside_tree():
		return false
	var st := gun.get_tree().get_first_node_in_group("settings")
	return st == null or bool(st.get("jams"))

static func roll(gun: Node) -> bool:
	if gun.has_meta("net_puppet"):
		return false
	if gun.has_meta("force_jam"):
		gun.remove_meta("force_jam")
		return true
	if not enabled(gun):
		return false
	return randf() < float(CHANCE.get(String(gun.get_meta("gun", "")), 0.0))

## A spent case standing up out of the ejection port (mouth up), parented to `parent`.
static func stovepipe(parent: Node3D, mesh: Mesh, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "Stovepipe"
	mi.mesh = mesh
	# case mouth (-Z) points up and leans out to the right
	mi.transform = Transform3D(Basis(Vector3.FORWARD, -0.35) * Basis(Vector3.RIGHT, PI * 0.5), at)
	parent.add_child(mi)
	return mi

static func feel(gun: Node, hand: Node) -> void:
	var s := gun.get_tree().get_first_node_in_group("sfx") if gun.is_inside_tree() else null
	if s:
		s.play("m4_dry", gun.global_position, -2.0, 0.7)
	if hand and is_instance_valid(hand) and hand.has_method("haptic"):
		hand.haptic(0.6, 0.06, 60.0)
