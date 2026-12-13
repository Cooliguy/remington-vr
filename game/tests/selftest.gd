extends Node
## Automated smoke test (desktop, no headset): run with
##   godot --path . -- --selftest [--shots=dir]
## Drives fake controllers through grab / bolt / load / fire and checks the results.

var main: Node3D
var player
var gun: RigidBody3D
var results: Array[String] = []
var failed := 0
var shots_dir := ""

func _ready() -> void:
	main = get_parent()
	player = main.player
	player.wrist_menu.enabled = false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			shots_dir = a.trim_prefix("--shots=")
	_run()

func check(name: String, ok: bool, info := "") -> void:
	results.append(("PASS " if ok else "FAIL ") + name + ("  " + info if info != "" else ""))
	if not ok:
		failed += 1

func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func shot(name: String, from: Vector3, at: Vector3) -> void:
	if shots_dir.is_empty() or DisplayServer.get_name() == "headless":
		return
	var cam: Camera3D = player.camera
	cam.global_transform = Transform3D(Basis.looking_at(at - from, Vector3.UP), from)
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(shots_dir.path_join(name + ".png"))

func _run() -> void:
	await frames(5)
	gun = get_tree().get_first_node_in_group("guns")
	check("gun spawned", gun != null)
	var dummies := get_tree().get_nodes_in_group("dummies")
	check("2 dummies spawned", dummies.size() == 2)
	var rounds := 0
	for n in main.get_children():
		if n.has_meta("round"):
			rounds += 1
	check("10 rounds on bench", rounds == 10, str(rounds))

	await frames(150)
	var d: Node3D = dummies[0]
	var py: float = d.bones["pelvis"].global_position.y
	check("dummy stands", absf(py - 0.97) < 0.12, "pelvis y=%.2f" % py)
	check("gun rests on bench", gun.global_position.y > 0.85 and gun.global_position.y < 1.05, "y=%.2f" % gun.global_position.y)

	await shot("01_overview", Vector3(1.6, 1.7, 1.2), Vector3(0, 1.0, -3.0))
	await shot("02_bench", Vector3(0.0, 1.45, -0.05), Vector3(0, 0.9, -0.85))

	# --- grab the gun by the grip with the right hand
	var rc: Node3D = player.right_ctrl
	var lc: Node3D = player.left_ctrl
	var rh: RigidBody3D = player.right_hand
	var lh: RigidBody3D = player.left_hand
	var grip_global: Transform3D = gun.global_transform * gun.grip_local()
	rc.global_transform = grip_global
	await frames(40)
	rc.floats["grip"] = 1.0
	await frames(3)
	check("right hand grabs pistol grip", rh.held == gun and rh.held_kind == "grip", "%s %s" % [rh.held, rh.held_kind])
	# lift the gun and point it at dummy 0's chest
	var target: Vector3 = d.bones["chest"].global_position
	var hold_pos := Vector3(0.15, 1.4, -0.4)
	rc.global_transform = Transform3D(Basis.looking_at(target - hold_pos, Vector3.UP), hold_pos)
	for k in 9:
		await frames(10)
		results.append("  t%d hand-ctrl=%.1f gun-hand=%.1f handpos-err=%.3f" % [k, rad_to_deg((-rh.global_transform.basis.z).angle_to(-rc.global_transform.basis.z)), rad_to_deg((-gun.global_transform.basis.z).angle_to(-rh.global_transform.basis.z)), rh.global_position.distance_to(rc.global_position)])
	var aim_err := rad_to_deg((-gun.global_transform.basis.z).angle_to(-rc.global_transform.basis.z))
	var gdist: float = (gun.global_transform * gun.GRIP_POS).distance_to(hold_pos)
	check("gun follows hand", gdist < 0.05 and aim_err < 6.0, "grip dist=%.3f aim_err=%.1f°" % [gdist, aim_err])

	# --- left hand on the bolt: lift, pull back
	var knob: Vector3 = gun.bolt_knob_global()
	lc.global_position = knob
	await frames(40)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("left hand grabs bolt", lh.held == gun and lh.held_kind == "bolt", "%s" % lh.held_kind)
	# lift: rotate controller position 62° around the bore
	var gt: Transform3D = gun.global_transform
	var k0: Vector3 = gt.affine_inverse() * knob
	for i in 12:
		var a := deg_to_rad(65.0) * (i + 1) / 12.0
		var kp := Basis(Vector3(0, 0, 1), a) * k0
		lc.global_position = gun.global_transform * kp
		await frames(2)
	check("bolt lifted", gun.lift >= 0.99, "lift=%.2f" % gun.lift)
	var k_up: Vector3 = Basis(Vector3(0, 0, 1), deg_to_rad(65.0)) * k0
	for i in 10:
		lc.global_position = gun.global_transform * (k_up + Vector3(0, 0, 0.095 * (i + 1) / 10.0))
		await frames(2)
	check("bolt pulled back", gun.slide >= 0.99, "slide=%.2f" % gun.slide)

	# --- load 5 rounds: grab each with the left... (left is on the bolt) -> release bolt first
	lc.floats["grip"] = 0.0
	await frames(5)
	var loaded := 0
	for i in 5:
		var r: RigidBody3D = null
		for n in main.get_children():
			if n.has_meta("round") and not n.spent and not n.is_queued_for_deletion():
				r = n
				break
		if r == null:
			break
		lc.global_transform = Transform3D(Basis(), r.global_position + Vector3(0, 0.07, 0.02))
		lh.snap_to_controller()
		await frames(20)
		lc.floats["grip"] = 1.0
		await frames(3)
		if lh.held != r:
			results.append("  (round %d not grabbed: %s)" % [i, lh.held])
		var port: Vector3 = gun.global_transform * gun.LOAD_ZONE
		lc.global_transform = Transform3D(gun.global_transform.basis, port) * lh.PINCH.affine_inverse()
		await frames(40)
		if gun.mag + (1 if gun.chamber == gun.LIVE else 0) <= loaded:
			results.append("  (round %d not loaded: held=%s dist round->zone=%.3f)" % [i, lh.held, r.global_position.distance_to(port) if is_instance_valid(r) else -1.0])
		lc.floats["grip"] = 0.0
		await frames(4)
		loaded = gun.mag + (1 if gun.chamber == gun.LIVE else 0)
	check("5 rounds loaded (4 mag + 1 chamber)", gun.mag == 4 and gun.chamber == gun.LIVE, "mag=%d chamber=%d" % [gun.mag, gun.chamber])
	await shot("03_loading", gun.global_position + Vector3(0.45, 0.25, 0.25), gun.global_position)

	# --- close bolt via API (forward + down) and fire at the dummy
	gun.set_bolt(1.0, 0.5)
	gun.set_bolt(1.0, 0.0)
	gun.set_bolt(0.0, 0.0)
	check("bolt locked, round chambered", gun.is_locked() and gun.chamber == gun.LIVE)
	rc.global_transform = Transform3D(Basis.looking_at(target - hold_pos, Vector3.UP), hold_pos)
	await frames(30)
	var h0: float = d.health
	rc.floats["trigger"] = 1.0
	await frames(2)
	check("fired (chamber spent)", gun.chamber == gun.SPENT)
	await frames(10)
	check("bullet hit dummy", d.health < h0, "health %.0f -> %.0f" % [h0, d.health])
	await shot("04_hit", Vector3(-1.2, 1.5, -2.6), d.bones["chest"].global_position)
	await frames(60)
	check("blood splats exist", main.blood.splat_count() > 10, "splats=%d drops=%d" % [main.blood.splat_count(), main.blood.drop_count()])
	rc.floats["trigger"] = 0.0
	await frames(3)
	# dry fire without cycling = nothing happens; cycle via API and shoot again
	gun.set_bolt(1.0, 0.0)
	gun.set_bolt(1.0, 1.0)
	await frames(2)
	var spent_found := false
	for n in main.get_children():
		if n.has_meta("round") and n.spent:
			spent_found = true
	check("cycling ejects the spent case", spent_found)
	gun.set_bolt(1.0, 0.2)
	gun.set_bolt(1.0, 0.0)
	gun.set_bolt(0.0, 0.0)
	check("next round fed", gun.chamber == gun.LIVE and gun.mag == 3, "mag=%d" % gun.mag)
	await frames(200)   # let it get back up
	for k in 30:
		var head: Vector3 = d.bones["head"].global_position
		rc.global_transform = Transform3D(Basis.looking_at(head - hold_pos, Vector3.UP), hold_pos)
		await frames(1)
	rc.floats["trigger"] = 1.0
	await frames(30)
	rc.floats["trigger"] = 0.0
	check("dummy dead after second shot", d.dead, "health=%.0f" % d.health)
	await frames(150)
	await shot("05_dead", Vector3(-1.0, 1.4, -2.5), d.bones["pelvis"].global_position)
	await shot("06_blood_floor", d.bones["pelvis"].global_position + Vector3(0.9, 1.1, 1.0), d.bones["pelvis"].global_position)

	# knee direction: shin bottom should end up behind (−Z local of the dummy) or straight
	var dl: Node3D = d
	for side in ["l", "r"]:
		var thigh: RigidBody3D = dl.bones["thigh_" + side]
		var shin: RigidBody3D = dl.bones["shin_" + side]
		var tu := thigh.global_transform.basis.y
		var su := shin.global_transform.basis.y
		var bend := rad_to_deg(tu.angle_to(su))
		var fwd := thigh.global_transform.basis.z
		var dir := (shin.global_position - thigh.global_position).dot(fwd)
		results.append("  knee %s bend=%.0f° shin-forward-offset=%.3f" % [side, bend, dir])

	# punch test with the left hand
	var d2: Node3D = dummies[1]
	var ch2: Vector3 = d2.bones["chest"].global_position
	lc.floats["grip"] = 0.0
	lc.global_transform = Transform3D(Basis(), ch2 + Vector3(0, 0, 0.6))
	lh.snap_to_controller()
	await frames(40)
	var h2: float = d2.health
	for i in 6:
		lc.global_position = ch2 + Vector3(0, 0, 0.6 - 0.2 * (i + 1))
		await frames(1)
	await frames(20)
	results.append("  punch: hand at %s chest at %s" % [lh.global_position, d2.bones["chest"].global_position])
	check("punch hurts dummy", d2.health < h2, "%.0f -> %.0f" % [h2, d2.health])

	# grab dummy by the head and drag it
	var hd: RigidBody3D = d2.bones["head"]
	lc.global_transform = Transform3D(Basis(), hd.global_position + Vector3(0, 0.0, 0.17))
	lh.snap_to_controller()
	await frames(1)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("grab dummy head", lh.held == hd, str(lh.held))
	lc.global_position = hd.global_position + Vector3(0.5, 0.3, 0.5)
	await frames(60)
	check("dragged head follows", hd.global_position.distance_to(lc.global_position) < 0.45, "dist=%.2f" % hd.global_position.distance_to(lc.global_position))
	lc.floats["grip"] = 0.0

	main.menu_action("spawn_dummy")
	main.menu_action("spawn_rounds")
	await frames(10)
	check("menu spawn dummy", get_tree().get_nodes_in_group("dummies").size() == 3)
	main.menu_action("clean")
	await frames(2)
	check("clean blood", main.blood.splat_count() == 0)

	print("\n==== SELFTEST ====")
	for r in results:
		print(r)
	print("==== %d failed ====" % failed)
	get_tree().quit(1 if failed > 0 else 0)
