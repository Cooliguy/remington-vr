extends RefCounted
## Per-weapon feel: recoil (muzzle rise + push-back), haptic pulses, virtual-stock numbers, and the
## little diegetic ammo counter. Guns call GunFeel.shot(self) when they fire.

## rise = muzzle flip (rad), back = push into the hand (m), amp/dur = haptic pulse,
## butt = end of the stock in gun space (for shouldering), counter = where the ammo readout sits.
const PROFILES := {
	"remington700": {"rise": 0.16, "back": 0.045, "amp": 1.0, "dur": 0.09, "freq": 60.0,
		"butt": Vector3(0.0, -0.07, 0.57), "counter": Vector3(0.028, 0.022, 0.2)},
	"m4": {"rise": 0.05, "back": 0.018, "amp": 0.6, "dur": 0.045, "freq": 120.0,
		"butt": Vector3(0.0, -0.035, 0.46), "counter": Vector3(0.024, 0.032, 0.15)},
	"shotgun": {"rise": 0.22, "back": 0.06, "amp": 1.0, "dur": 0.12, "freq": 45.0,
		"butt": Vector3(0.0, -0.105, 0.45), "counter": Vector3(0.026, 0.018, 0.105)},
	"pistol": {"rise": 0.12, "back": 0.022, "amp": 0.75, "dur": 0.05, "freq": 110.0,
		"butt": Vector3.ZERO, "counter": Vector3(0.0135, -0.013, 0.004)},
}

static func profile(gun: Node) -> Dictionary:
	return PROFILES.get(String(gun.get_meta("gun", "")), PROFILES["m4"])

## A shot: kick + rumble in the hands holding it. Less kick with two hands / a shouldered stock.
static func shot(gun: Node) -> void:
	var p := profile(gun)
	var gh = gun.get("grip_hand")
	var fh = gun.get("fore_hand")
	if gh != null and is_instance_valid(gh) and gh.has_method("add_recoil"):
		var k := 1.0
		if fh != null and is_instance_valid(fh):
			k *= 0.55
		if gh.get("stocked"):
			k *= 0.6
		gh.add_recoil(float(p.rise) * k, float(p.back) * k)
		gh.haptic(float(p.amp), float(p.dur), float(p.freq))
	if fh != null and is_instance_valid(fh) and fh.has_method("haptic"):
		fh.haptic(float(p.amp) * 0.6, float(p.dur), float(p.freq))

## Same, for a guest whose own (local) hand holds the host's gun.
static func shot_local(gun: Node, hand: Node) -> void:
	var p := profile(gun)
	if hand and hand.has_method("add_recoil"):
		hand.add_recoil(float(p.rise) * 0.7, float(p.back) * 0.7)
		hand.haptic(float(p.amp), float(p.dur), float(p.freq))

## Diegetic ammo counter: a tiny readout on the gun's side, facing the shooter, shown while held.
static func add_counter(gun: Node3D) -> Label3D:
	var l := Label3D.new()
	l.name = "AmmoCounter"
	l.font_size = 40
	l.pixel_size = 0.00042
	l.outline_size = 6
	l.modulate = Color(0.45, 1.0, 0.55)
	l.no_depth_test = true
	l.fixed_size = false
	l.position = profile(gun).counter
	l.visible = false
	gun.add_child(l)
	return l

static func update_counter(gun: Node, l: Label3D) -> void:
	if l == null:
		return
	var held: bool = (gun.get("grip_hand") != null) or gun.has_meta("held_here")
	l.visible = held
	if held and gun.has_method("ammo_text"):
		l.text = gun.ammo_text()
