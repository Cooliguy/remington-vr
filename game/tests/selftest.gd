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
	if OS.get_cmdline_user_args().has("--trace"):
		print("CHECK ", name)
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
	var _st := get_tree().get_first_node_in_group("settings")
	if _st:
		_st.jams = false   # random malfunctions off; the jam tests force them
	gun = get_tree().get_first_node_in_group("guns")
	check("gun spawned", gun != null)
	var dummies := get_tree().get_nodes_in_group("dummies")
	check("4 dummies spawned (2 + Len + Thepa)", dummies.size() == 4)
	var plain: Array[Node] = []
	for dd in dummies:
		if dd.skin == "default":
			plain.append(dd)
	dummies = plain
	var rounds := 0
	for n in main.get_children():
		if n.has_meta("round") and n.caliber == "3006":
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
	gun.contact_monitor = true
	gun.max_contacts_reported = 8
	for k in 9:
		await frames(10)
		results.append("  t%d hand-ctrl=%.1f gun-hand=%.1f handpos-err=%.3f" % [k, rad_to_deg((-rh.global_transform.basis.z).angle_to(-rc.global_transform.basis.z)), rad_to_deg((-gun.global_transform.basis.z).angle_to(-rh.global_transform.basis.z)), rh.global_position.distance_to(rc.global_position)])
	var dc: Vector3 = d.bones["chest"].global_position
	await shot("10_cower", dc + Vector3(1.4, 0.3, 1.6), dc + Vector3(0, -0.2, 0))
	check("dummy stays calm when just aimed at", d._fear < 0.2 and d.is_standing(), "fear=%.2f" % d._fear)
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
	var before := {}
	for n in main.get_children():
		before[n] = true
	player.camera.global_transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0, 1.65, 0))   # look left, away from the bench
	main.menu_action("spawn_rounds")
	await frames(30)
	var fresh: Array = []
	for n in main.get_children():
		if not before.has(n) and n.has_meta("round"):
			fresh.append(n)
	check("spawn_rounds gives 5 rounds on a tray", fresh.size() == 5, str(fresh.size()))
	for i in 5:
		var r: RigidBody3D = fresh[i] if i < fresh.size() else null
		if r == null:
			break
		lc.global_transform = Transform3D(Basis(), r.global_position + Vector3(0, 0.07, 0.02))
		lh.snap_to_controller()
		await frames(20)
		lc.floats["grip"] = 1.0
		await frames(3)
		if lh.held != r:
			results.append("  (round %d not grabbed: %s meta=%s r_at=%s)" % [i, lh.held, lh.held.get_meta_list() if lh.held else [], r.global_position])
		lc.global_position = lc.global_position + Vector3(0, 0.25, 0)
		await frames(15)
		var port: Vector3 = gun.global_transform * gun.LOAD_ZONE
		lc.global_transform = Transform3D(gun.global_transform.basis, port) * lh.PINCH.affine_inverse()
		await frames(40)
		if gun.mag + (1 if gun.chamber == gun.LIVE else 0) <= loaded and is_instance_valid(r):
			var qp := PhysicsPointQueryParameters3D.new()
			qp.position = port
			qp.collision_mask = 0xFFFF
			qp.collide_with_areas = true
			var at := get_viewport().world_3d.direct_space_state.intersect_point(qp)
			results.append("  zone has: %s ; round local in gun=%s ; hand local=%s ; ctrl local=%s" % [at.map(func(x): return [x.collider, x.collider.get_meta_list()]), gun.to_local(r.global_position), gun.to_local(lh.global_position), gun.to_local(lc.global_position)])
			results.append("  (round %d not loaded: held=%s dist round->zone=%.3f hand-ctrl=%.3f slide=%.2f contacts=%s round_contacts=%s gun=%s)" % [i, lh.held, r.global_position.distance_to(port) if is_instance_valid(r) else -1.0, lh.global_position.distance_to(lc.global_position), gun.slide, lh.get_colliding_bodies().map(func(x): return x.get_meta_list()), r.get_colliding_bodies().map(func(x): return [x, x.get_meta_list()]) if is_instance_valid(r) else [], gun])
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
	# aim at where the chest is now (the dummy cowers while the gun points at it)
	for k in 4:
		target = d.bones["chest"].global_position
		rc.global_transform = Transform3D(Basis.looking_at(target - hold_pos, Vector3.UP), hold_pos)
		await frames(10)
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
	if d2.dead:   # a stray test bullet can kill it in slow (rendering) runs
		d2 = preload("res://game/content/spawnables.gd").spawn("dummy", main, Transform3D(Basis(Vector3.UP, 0.4), Vector3(2.2, 0.0, -7.0)))
		await frames(150)
	var ch2: Vector3 = d2.bones["chest"].global_position
	lc.floats["grip"] = 0.0
	lc.global_transform = Transform3D(Basis(), ch2 + Vector3(0, 0, 0.6))
	lh.snap_to_controller()
	await frames(40)
	var h2: float = d2.health
	for attempt in 3:
		ch2 = d2.bones["chest"].global_position
		lc.global_position = ch2 + Vector3(0, 0, 0.6)
		await frames(30)
		for i in 6:
			lc.global_position = ch2 + Vector3(0, 0, 0.6 - 0.2 * (i + 1))
			await frames(1)
		await frames(20)
		if d2.health < h2:
			break
	results.append("  punch: hand at %s chest at %s" % [lh.global_position, d2.bones["chest"].global_position])
	check("punch hurts dummy", d2.health < h2, "%.0f -> %.0f" % [h2, d2.health])
	check("dummy cowers after getting hit", d2._fear > 0.5, "fear=%.2f" % d2._fear)

	# grab dummy by the head and drag it
	var hd: RigidBody3D = d2.bones["head"]
	lc.global_transform = Transform3D(Basis(), hd.global_position + Vector3(0, 0, 0.03))
	lh.snap_to_controller()
	await frames(1)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("grab dummy head", lh.held == hd, str(lh.held))
	lc.global_position = hd.global_position + Vector3(0.5, 0.3, 0.5)
	await frames(60)
	check("dragged head follows", hd.global_position.distance_to(lc.global_position) < 0.45, "dist=%.2f" % hd.global_position.distance_to(lc.global_position))
	lc.floats["grip"] = 0.0

	# ---------------- dismemberment
	var Spawn := preload("res://game/content/spawnables.gd")
	var d3: Node3D = Spawn.spawn("dummy", main, Transform3D(Basis(), Vector3(-3.0, 0.0, -5.0)))
	await frames(60)
	var arm: RigidBody3D = d3.bones["upper_arm_r"]
	var bal = get_tree().get_first_node_in_group("ballistics")
	var shooter := arm.global_position + Vector3(0, 0, 3.0)
	bal.fire(shooter, (arm.global_position - shooter).normalized())
	await frames(20)
	check("rifle hit severs arm", d3.severed.has("upper_arm_r") and d3.severed.has("hand_r"), str(d3.severed.keys()))
	await frames(30)
	check("stump gushes blood", main.blood.drop_count() > 5, "drops=%d" % main.blood.drop_count())
	await shot("07_dismember", d3.bones["chest"].global_position + Vector3(1.2, 0.5, 1.3), d3.bones["chest"].global_position)
	# rip the left lower leg off by yanking the foot
	lc.floats["grip"] = 0.0
	await frames(3)
	var foot: RigidBody3D = d3.bones["foot_l"]
	lc.global_transform = Transform3D(Basis(), foot.global_position + Vector3(0, 0.0, 0.12))
	lh.snap_to_controller()
	await frames(1)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("grab lower leg", lh.held == foot or lh.held == d3.bones["shin_l"], str(lh.held))
	var fp := foot.global_position
	for i in 40:
		lc.global_position = fp + Vector3(0, 0.03 * i, 0.05 * i)
		await frames(1)
	check("yank rips lower leg off", d3.severed.has("foot_l"), str(d3.severed.keys()))
	lc.floats["grip"] = 0.0
	await frames(5)
	# head shot pops the head
	var hd3: RigidBody3D = d3.bones["head"]
	var sh2: Vector3 = hd3.global_position + (hd3.global_position - d3.bones["chest"].global_position).normalized() * 0.6
	bal.fire(sh2, (hd3.global_position - sh2).normalized())
	await frames(20)
	check("head shot removes head + kills", d3.severed.has("head") and d3.dead, str(d3.severed.keys()))
	check("gibs spawned", get_tree().get_nodes_in_group("gibs").size() > 0)

	# ---------------- attachments (mount system: threads twist, rails slide + lock)
	const PartScript := preload("res://game/weapons/parts/part.gd")
	var scope0 = gun.mount_item("top_rail")
	check("scope seated + locked at start", scope0 != null and scope0.is_seated() and scope0.locked)
	var sup: RigidBody3D = null
	for a in get_tree().get_nodes_in_group("parts"):
		if a.kind == "suppressor" and a.host == null:
			sup = a
	check("suppressor on bench", sup != null)
	rc.floats["trigger"] = 0.0
	rc.global_transform = Transform3D(Basis.looking_at(Vector3(0, 0, -1), Vector3.UP), Vector3(0.15, 1.3, -0.3))
	await frames(60)
	lc.global_transform = Transform3D(Basis(), sup.grab_global() + Vector3(0, 0.03, 0))
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("grab suppressor", lh.held == sup, str(lh.held))
	# bring it to the muzzle thread's entry point, lined up
	var mz_m: Dictionary = gun.mounts["muzzle"]
	for k in 40:
		var entry: Transform3D = gun.global_transform * PartScript.mount_pose(mz_m, 1.0)
		lc.global_transform = entry * lh._held_offset.affine_inverse()
		await frames(1)
		if sup.host != null:
			break
	check("suppressor starts on the thread", sup.host == gun and lh.held_kind == "part" and sup.progress > 0.9, "host=%s kind=%s p=%.2f" % [sup.host, lh.held_kind, sup.progress])
	# screw it in: twist the hand around the bore, 2 full turns
	var axis_w: Vector3 = (gun.global_transform.basis * Vector3(0, 0, -1)).normalized()
	var c0: Transform3D = lc.global_transform
	for k in 64:
		var r := Basis(axis_w, -TAU * 2.2 * float(k + 1) / 64.0)
		lc.global_transform = Transform3D(r * c0.basis, c0.origin)
		await frames(1)
	check("twisting screws the suppressor on", sup.is_seated(), "progress=%.2f" % sup.progress)
	lc.floats["grip"] = 0.0
	await frames(5)
	check("suppressor stays on", gun.mount_item("muzzle") == sup and sup.is_seated())
	# scope: grab, trigger unlocks the lever, slide back along the rail, trigger locks, B zooms
	var scope: RigidBody3D = scope0
	lc.global_transform = Transform3D(Basis(), scope.grab_global())
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("grab mounted scope", lh.held == scope and lh.held_kind == "part", "%s %s" % [lh.held, lh.held_kind])
	lc.floats["trigger"] = 1.0
	await frames(2)
	lc.floats["trigger"] = 0.0
	await frames(2)
	check("trigger unlocks rail lever", not scope.locked)
	var p0s: float = scope.progress
	var back_w: Vector3 = gun.global_transform.basis * Vector3(0, 0, 1)
	var g0: Vector3 = lc.global_position
	for k in 10:
		lc.global_position = g0 + back_w * 0.003 * (k + 1)
		await frames(1)
	check("scope slides along the rail", scope.progress > p0s + 0.2, "%.2f -> %.2f" % [p0s, scope.progress])
	lc.floats["trigger"] = 1.0
	await frames(2)
	lc.floats["trigger"] = 0.0
	await frames(2)
	check("trigger locks it again", scope.locked)
	lc.buttons["by_button"] = true
	await frames(2)
	lc.buttons["by_button"] = false
	await frames(2)
	check("B cycles zoom", scope.mode == 1, "mode=%d" % scope.mode)
	# unlock and slide it off the back end
	lc.floats["trigger"] = 1.0
	await frames(2)
	lc.floats["trigger"] = 0.0
	await frames(2)
	var g1: Vector3 = lc.global_position
	for k in 30:
		lc.global_position = g1 + back_w * 0.006 * (k + 1)
		await frames(1)
	check("slid off the rail = loose in hand", gun.mount_item("top_rail") == null and lh.held == scope and lh.held_kind == "body",
		"mount=%s held=%s kind=%s" % [gun.mount_item("top_rail"), lh.held, lh.held_kind])
	lc.floats["grip"] = 0.0
	await frames(3)

	if not shots_dir.is_empty():
		var Sp2 := preload("res://game/content/spawnables.gd")
		Sp2.spawn("bipod", main, gun.global_transform).seat_on(gun, "under")
		gun.mount_item("under").cycle_mode()
		Sp2.spawn("laser", main, gun.global_transform).seat_on(gun, "side")
		gun.mount_item("side").cycle_mode()
		scope.seat_on(gun, "top_rail")
		await frames(40)
		var gp: Vector3 = gun.global_position
		var gb: Basis = gun.global_transform.basis
		await shot("08_attachments", gp + gb * Vector3(0.55, 0.12, -0.05), gp + gb * Vector3(0, 0, -0.15))
		await shot("09_laser", gp + gb * Vector3(-0.3, 0.3, 0.6), gp + gb * Vector3(0, 0, -3.0))

	await _m4_tests()
	await _knife_tests()
	await _crew_tests()
	await _shotgun_tests()
	await _holster_tests()
	await _spawngun_tests()
	await _cleanup_tests()
	await _comfort_tests()
	await _feel_tests()
	await _pistol_tests()
	await _jam_tests()

	var nd: int = get_tree().get_nodes_in_group("dummies").size()
	main.menu_action("spawn_dummy")
	main.menu_action("spawn_rounds")
	await frames(10)
	check("menu spawn dummy", get_tree().get_nodes_in_group("dummies").size() == nd + 1)
	main.menu_action("spawn_attachments")
	await frames(10)
	main.menu_action("clean")
	await frames(2)
	check("clean blood", main.blood.splat_count() == 0)

	# ---- finger physics: fingers stop on a solid block instead of curling through it
	var rc2: Node3D = player.right_ctrl
	var rh2: RigidBody3D = player.right_hand
	rh2.release()
	rc2.floats["grip"] = 0.0
	rc2.floats["trigger"] = 0.0
	var base := Vector3(3.0, 1.3, 3.0)
	rc2.global_transform = Transform3D(Basis(), base)
	rh2.snap_to_controller()
	var blk := StaticBody3D.new()
	blk.collision_layer = 1
	var bcs := CollisionShape3D.new()
	var bbs := BoxShape3D.new()
	bbs.size = Vector3(0.03, 0.2, 0.2)
	bcs.shape = bbs
	blk.add_child(bcs)
	main.add_child(blk)
	# right hand: palm faces -X, fingers along -Z -> block sits where the curled fingers go
	blk.global_position = base + Vector3(-0.03, 0.0, -0.13)
	await frames(10)
	rc2.floats["grip"] = 1.0
	await frames(10)
	await shot("12_fingers_on_block", rh2.global_position + Vector3(0.25, 0.12, 0.05), rh2.global_position + Vector3(-0.03, 0, -0.08))
	var lim: float = rh2.fingers.curl_amount(1)
	check("fingers stop on a block", lim < 0.8 and rh2.held == null, "middle curl=%.2f held=%s" % [lim, rh2.held])
	rc2.floats["grip"] = 0.0
	await frames(5)
	blk.queue_free()
	await frames(15)
	check("fingers open again", absf(rh2.fingers.curl_amount(1)) < 0.1, "curl=%.2f" % rh2.fingers.curl_amount(1))
	# press the open hand's fingers onto a slab from the palm side -> they bend backwards
	var slab := StaticBody3D.new()
	var scs := CollisionShape3D.new()
	var sbs := BoxShape3D.new()
	sbs.size = Vector3(0.036, 0.2, 0.2)
	scs.shape = sbs
	slab.add_child(scs)
	main.add_child(slab)
	slab.global_position = base + Vector3(0.0, 0.0, -0.17)
	await frames(15)
	var back: float = rh2.fingers.ang[1][0]
	check("fingers bend back when pressed", back < -0.05, "middle base angle=%.2f" % back)
	slab.queue_free()
	await frames(10)

	# ---- far grab: point at a crate 3 m away, squeeze, it flies into the hand
	var crate := RigidBody3D.new()
	crate.mass = 3.0
	crate.collision_layer = 2
	crate.collision_mask = 1 | 2 | 8
	var ccs := CollisionShape3D.new()
	var cbs := BoxShape3D.new()
	cbs.size = Vector3(0.25, 0.25, 0.25)
	ccs.shape = cbs
	crate.add_child(ccs)
	main.add_child(crate)
	crate.global_position = Vector3(3.0, 0.13, 0.2)
	# aim from (3, 1.3, 3) down the line to the crate
	var aim_dir := (crate.global_position - base).normalized()
	rc2.global_transform = Transform3D(Basis.looking_at(aim_dir, Vector3.UP), base)
	rh2.snap_to_controller()
	await frames(12)
	check("far grab targets crate", rh2._far_target == crate, str(rh2._far_target))
	rc2.floats["grip"] = 1.0
	var got := false
	for k in 120:
		await frames(1)
		if rh2.held == crate:
			got = true
			break
	check("far grab pulls crate into hand", got, "dist=%.2f" % crate.global_position.distance_to(rh2.global_position))
	# throw it: swing the controller forward fast and let go mid-swing
	var p0: Vector3 = rc2.global_position
	for k in 8:
		rc2.global_position = p0 + Vector3(0, 0.02 * k, -0.09 * k)
		if k == 6:
			rc2.floats["grip"] = 0.0
		await frames(1)
	await frames(2)
	check("throw carries speed", crate.linear_velocity.length() > 3.5, "v=%.1f m/s" % crate.linear_velocity.length())
	await frames(3)
	# ---- grabbing a dummy's arm doesn't drop the whole dummy
	var Sp := preload("res://game/content/spawnables.gd")
	var d4: Node3D = Sp.spawn("dummy", main, Transform3D(Basis(), Vector3(-6.0, 0.0, 4.0)))
	await frames(150)
	var lc4: Node3D = player.left_ctrl
	var lh4: RigidBody3D = player.left_hand
	lh4.release()
	lc4.floats["grip"] = 0.0
	var hb: RigidBody3D = d4.bones["hand_l"]
	lc4.global_transform = Transform3D(Basis(), hb.global_position + Vector3(0, 0, 0.03))
	lh4.snap_to_controller()
	await frames(2)
	lc4.floats["grip"] = 1.0
	await frames(3)
	var got_arm: bool = lh4.held != null and lh4.held.has_meta("ragdoll_part")
	var hp := hb.global_position
	for k in 30:
		lc4.global_position = hp + Vector3(-0.004 * k, 0.003 * k, 0.004 * k)
		await frames(1)
	await frames(60)
	var c4: Vector3 = d4.bones["chest"].global_position
	await shot("11_arm_grab", c4 + Vector3(-1.6, 0.3, 1.4), c4 + Vector3(0, -0.2, 0))
	check("grabbed arm: dummy keeps standing", got_arm and d4.is_standing() and d4.bones["pelvis"].global_position.y > 0.8,
		"held=%s standing=%s pelvis y=%.2f" % [lh4.held, d4.is_standing(), d4.bones["pelvis"].global_position.y])
	lc4.floats["grip"] = 0.0
	await frames(3)

	print("\n==== SELFTEST ====")
	for r in results:
		print(r)
	print("==== %d failed ====" % failed)
	get_tree().quit(1 if failed > 0 else 0)

# ======================================================================= M4
func _m4_tests() -> void:
	var m4: RigidBody3D = null
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "m4":
			m4 = g
	check("M4 on its bench", m4 != null)
	if m4 == null:
		return
	var mp: Vector3 = m4.global_position
	await shot("13_m4_bench", mp + Vector3(0.35, 0.35, 0.75), mp + Vector3(-0.1, -0.05, 0.1))
	check("M4 assembled", m4.barrel() != null and m4.bcg() != null and m4.charging_handle() != null and m4.mag_latched() and m4.barrel().muzzle_item() != null,
		"barrel=%s bcg=%s ch=%s mag=%s" % [m4.barrel(), m4.bcg(), m4.charging_handle(), m4.mag()])
	var rc: Node3D = player.right_ctrl
	var lc: Node3D = player.left_ctrl
	var rh: RigidBody3D = player.right_hand
	var lh: RigidBody3D = player.left_hand
	rh.release(); lh.release()
	rc.floats["grip"] = 0.0; lc.floats["grip"] = 0.0; rc.floats["trigger"] = 0.0
	await frames(5)
	rc.global_transform = m4.global_transform * m4.grip_local()
	rh.snap_to_controller()
	await frames(3)
	rc.floats["grip"] = 1.0
	await frames(3)
	check("M4: grab pistol grip", rh.held == m4 and rh.held_kind == "grip", "%s %s" % [rh.held, rh.held_kind])
	# hold it level, pointing at the north wall
	var hold := Vector3(2.0, 1.35, -0.2)
	rc.global_transform = Transform3D(Basis.looking_at(Vector3(0, 0, -1), Vector3.UP), hold)
	await frames(60)
	var bw: Basis = m4.global_transform.basis
	# charge: pull the charging handle back and let it go
	var ch = m4.charging_handle()
	lc.global_transform = Transform3D(Basis(), ch.grab_global())
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("M4: grab charging handle", lh.held == ch and lh.held_kind == "part", "%s %s" % [lh.held, lh.held_kind])
	var c0: Vector3 = lc.global_position
	for k in 12:
		lc.global_position = c0 + bw * Vector3(0, 0, 0.008 * (k + 1))
		await frames(1)
	lc.floats["grip"] = 0.0
	await frames(20)
	check("M4: charging chambers a round", m4.chamber == m4.LIVE and m4.mag().rounds == 29, "chamber=%d rounds=%d" % [m4.chamber, m4.mag().rounds])
	# press check: ease the handle back a little -> the round shows, stays chambered on return
	await frames(5)
	var r_vis: MeshInstance3D = m4._ch_round
	var pc0: Vector3 = m4.to_local(r_vis.global_position)
	lc.global_transform = Transform3D(Basis(), ch.grab_global())
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	var c1: Vector3 = lc.global_position
	for k in 5:
		lc.global_position = c1 + bw * Vector3(0, 0, 0.008 * (k + 1))
		await frames(1)
	await frames(3)
	var pc1: Vector3 = m4.to_local(r_vis.global_position)
	check("M4: press check shows the round coming back", r_vis.visible and pc1.z - pc0.z > 0.01, "moved %.3f vis=%s" % [pc1.z - pc0.z, r_vis.visible])
	for k in 5:
		lc.global_position = c1 + bw * Vector3(0, 0, 0.008 * (4 - k))
		await frames(1)
	lc.floats["grip"] = 0.0
	await frames(15)
	check("M4: press check keeps it chambered", m4.chamber == m4.LIVE and m4.mag().rounds == 29, "chamber=%d rounds=%d" % [m4.chamber, m4.mag().rounds])
	# semi
	rc.floats["trigger"] = 1.0
	await frames(3)
	rc.floats["trigger"] = 0.0
	await frames(10)
	check("M4: semi fires one and feeds the next", m4.chamber == m4.LIVE and m4.mag().rounds == 28, "rounds=%d" % m4.mag().rounds)
	# auto
	rc.buttons["by_button"] = true
	await frames(2)
	rc.buttons["by_button"] = false
	check("M4: B = selector to AUTO", m4.selector == 2)
	rc.floats["trigger"] = 1.0
	await frames(30)
	rc.floats["trigger"] = 0.0
	await frames(5)
	check("M4: auto fire", m4.mag().rounds <= 24, "rounds=%d" % m4.mag().rounds)
	# mag release
	var old_mag = m4.mag()
	rc.buttons["ax_button"] = true
	await frames(2)
	rc.buttons["ax_button"] = false
	for k in 60:
		await frames(1)
		if m4.mag() == null:
			break
	check("M4: A drops the mag", m4.mag() == null and old_mag.host == null)
	# ---- field strip: rear pin out, upper open, bolt carrier out
	lc.global_position = m4.control_grab_global("rear_pin")
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("M4: grab rear takedown pin", lh.held_kind == "control", lh.held_kind)
	var p0: Vector3 = lc.global_position
	for k in 8:
		lc.global_position = p0 + m4.global_transform.basis * Vector3(-0.003 * (k + 1), 0, 0)
		await frames(1)
	check("M4: pin pulled", m4.pin_out > 0.95, "%.2f" % m4.pin_out)
	lc.floats["grip"] = 0.0
	await frames(3)
	lc.global_position = m4.control_grab_global("upper")
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	var u0: Vector3 = lc.global_position
	for k in 12:
		lc.global_position = u0 + m4.global_transform.basis * Vector3(0, 0.008 * (k + 1), 0.0)
		await frames(1)
	var op: Vector3 = m4.global_position
	var ob: Basis = m4.global_transform.basis
	await shot("14_m4_open", op + ob * Vector3(0.45, 0.2, 0.25), op + ob * Vector3(0, 0, 0.05))
	check("M4: upper swings open", m4.hinge > 0.4, "hinge=%.2f" % m4.hinge)
	lc.floats["grip"] = 0.0
	await frames(3)
	var bcg = m4.bcg()
	lc.global_position = bcg.grab_global()
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("M4: grab bolt carrier", lh.held == bcg and lh.held_kind == "part", "%s %s" % [lh.held, lh.held_kind])
	var axis_back: Vector3 = (m4.upper.global_transform.basis * Vector3(0, 0, 1)).normalized()
	var b0: Vector3 = lc.global_position
	for k in 30:
		lc.global_position = b0 + axis_back * 0.009 * (k + 1)
		await frames(1)
	check("M4: bolt carrier slides out", m4.bcg() == null and lh.held == bcg, "bcg=%s held=%s" % [m4.bcg(), lh.held])
	# ---- put it back: line it up with the slot, push it in
	const PartScript := preload("res://game/weapons/parts/part.gd")
	var sm: Dictionary = m4.upper.mounts["bcg"]
	for k in 40:
		var entry: Transform3D = m4.upper.global_transform * PartScript.mount_pose(sm, 1.0)
		lc.global_transform = entry * lh._held_offset.affine_inverse()
		await frames(1)
		if bcg.host != null:
			break
	var i0: Vector3 = lc.global_position
	for k in 30:
		lc.global_position = i0 - axis_back * 0.009 * (k + 1)
		await frames(1)
	check("M4: bolt carrier goes back in", m4.bcg() == bcg and bcg.is_seated(), "host=%s p=%.2f" % [bcg.host, bcg.progress])
	lc.floats["grip"] = 0.0
	await frames(3)
	# close the upper + push the pin in
	lc.global_position = m4.control_grab_global("upper")
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	var u1: Vector3 = lc.global_position
	for k in 14:
		lc.global_position = u1 - m4.global_transform.basis * Vector3(0, 0.008 * (k + 1), 0.0)
		await frames(1)
	lc.floats["grip"] = 0.0
	await frames(3)
	lc.global_position = m4.control_grab_global("rear_pin")
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	var r0: Vector3 = lc.global_position
	for k in 8:
		lc.global_position = r0 + m4.global_transform.basis * Vector3(0.003 * (k + 1), 0, 0)
		await frames(1)
	lc.floats["grip"] = 0.0
	await frames(3)
	check("M4: closed up again", m4.is_closed(), "hinge=%.2f pin=%.2f" % [m4.hinge, m4.pin_out])
	# ---- unscrew the barrel (one turn the other way), pull it off
	var bar = m4.barrel()
	lc.global_transform = Transform3D(Basis(), bar.grab_global())
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("M4: grab barrel", lh.held == bar and lh.held_kind == "part", "%s %s" % [lh.held, lh.held_kind])
	var fwd_w: Vector3 = (m4.upper.global_transform.basis * Vector3(0, 0, -1)).normalized()
	var t0: Transform3D = lc.global_transform
	for k in 40:
		lc.global_transform = Transform3D(Basis(fwd_w, TAU * 1.2 * float(k + 1) / 40.0) * t0.basis, t0.origin)
		await frames(1)
	check("M4: barrel unscrewed", bar.progress > 0.99, "p=%.2f" % bar.progress)
	var t1: Vector3 = lc.global_position
	for k in 12:
		lc.global_position = t1 + fwd_w * 0.006 * (k + 1)
		await frames(1)
	check("M4: barrel comes off", m4.barrel() == null and lh.held == bar, "barrel=%s" % m4.barrel())
	# easy refit: pull it well clear, then bring it back sloppily (10 cm out, 3 cm off-centre)
	var t2: Vector3 = lc.global_position
	for k in 10:
		lc.global_position = t2 + fwd_w * 0.03 * (k + 1)
		await frames(1)
	await frames(50)
	check("M4: pulled-off barrel doesn't snap straight back", m4.barrel() == null)
	var entry_g: Vector3 = m4.upper.global_transform * bar.mount_pose(m4.upper.mounts["barrel"], 1.0).origin
	var side_w: Vector3 = (m4.upper.global_transform.basis * Vector3(1, 0, 0)).normalized()
	var off: Vector3 = lc.global_position - bar.global_position
	var goal: Vector3 = entry_g + fwd_w * 0.1 + side_w * 0.03 + off
	var t3: Vector3 = lc.global_position
	for k in 20:
		lc.global_position = t3.lerp(goal, (k + 1) / 20.0)
		await frames(1)
	await frames(5)
	check("M4: sloppy barrel refit still catches", m4.barrel() == bar, "barrel=%s rear->entry=%.3f" % [m4.barrel(), bar.global_position.distance_to(entry_g)])
	if m4.barrel() == bar:
		lc.floats["grip"] = 0.0
		await frames(3)
		bar.detach()
		await frames(2)
	lc.floats["grip"] = 0.0
	rc.floats["grip"] = 0.0
	await frames(5)
	# swap in the 20" barrel (API) -> muzzle moves forward
	var b20 = preload("res://game/content/spawnables.gd").spawn("barrel_20", main, m4.global_transform)
	b20.seat_on(m4.upper, "barrel")
	m4.on_mount_changed("barrel")
	check("M4: 20-inch barrel fitted", m4.barrel() == b20 and m4.muzzle_local_upper().z < -0.5, "muzzle z=%.2f" % m4.muzzle_local_upper().z)

# ======================================================================= knife
func _knife_tests() -> void:
	var sh = main.sheath
	check("knife starts in the chest sheath", sh != null and sh.knife != null)
	if sh == null or sh.knife == null:
		return
	var knife: RigidBody3D = sh.knife
	var rc: Node3D = player.right_ctrl
	var rh: RigidBody3D = player.right_hand
	rh.release()
	rc.floats["grip"] = 0.0
	await frames(3)
	rc.global_transform = knife.global_transform * knife.grip_local()
	rh.snap_to_controller()
	await frames(3)
	rc.floats["grip"] = 1.0
	await frames(3)
	check("draw knife from sheath", rh.held == knife and knife.sheath == null and sh.knife == null, "held=%s" % rh.held)
	# stab a fresh dummy in the chest
	var d: Node3D = preload("res://game/content/spawnables.gd").spawn("dummy", main, Transform3D(Basis(), Vector3(6.0, 0.0, -2.0)))
	await frames(150)
	var chest: Vector3 = d.bones["chest"].global_position
	var start := chest + Vector3(0, 0, 0.55)
	rc.global_transform = Transform3D(Basis.looking_at(Vector3(0, 0, -1), Vector3.UP), start)
	rh.snap_to_controller()
	await frames(20)
	var h0: float = d.health
	for k in 14:
		rc.global_position = start + Vector3(0, 0, -0.04 * (k + 1))
		await frames(1)
		if knife.stuck_in != null:
			break
	await frames(3)
	await shot("15_stab", chest + Vector3(0.6, 0.25, 0.7), chest)
	check("stab sticks the knife in", knife.stuck_in != null and knife.stuck_in.has_meta("ragdoll_part") and d.health < h0, "stuck=%s health %.0f -> %.0f" % [knife.stuck_in, h0, d.health])
	var drops0: int = main.blood.drop_count()
	var pull_from: Vector3 = rc.global_position
	for k in 10:
		rc.global_position = pull_from + Vector3(0, 0, 0.03 * (k + 1))
		await frames(1)
	await frames(10)
	check("pulling it out frees it + bleeds", knife.stuck_in == null and main.blood.drop_count() > drops0, "stuck=%s drops %d -> %d" % [knife.stuck_in, drops0, main.blood.drop_count()])
	# slash: a fresh standing dummy, edge-first sideways through the neck
	var d5: Node3D = preload("res://game/content/spawnables.gd").spawn("dummy", main, Transform3D(Basis(), Vector3(8.0, 0.0, 2.0)))
	await frames(150)
	var neck: Vector3 = d5.bones["neck"].global_position
	var kb := Basis(Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1))   # blade -> -Z, edge -> -X
	var s0 := neck + Vector3(0.22, 0, 0.15)
	rc.global_transform = Transform3D(kb, s0)
	rh.snap_to_controller()
	knife.global_transform = rh.global_transform * knife.grip_local().affine_inverse()
	await frames(20)
	for k in 8:
		rc.global_position = s0 + Vector3(-0.065 * (k + 1), 0, 0)
		await frames(1)
	await frames(5)
	check("fast slash cuts the head off", d5.severed.has("neck") or d5.severed.has("head"), str(d5.severed.keys()))
	# back in the sheath (walk the hand over instead of teleporting it)
	var from_p: Vector3 = rc.global_position
	for k in 60:
		rc.global_transform = Transform3D(Basis(), from_p.lerp(sh.mouth_global(), float(k + 1) / 60.0))
		await frames(1)
	await frames(10)
	rc.floats["grip"] = 0.0
	await frames(5)
	await shot("16_sheath", sh.global_position + Vector3(0.3, 0.1, -0.45), sh.global_position)
	check("let go at the chest = knife sheathed", sh.knife == knife and knife.sheath == sh, "sheath.knife=%s" % sh.knife)

# ======================================================================= Len + Thepa
func _crew_tests() -> void:
	var len_d: Node3D = null
	var thepa: Node3D = null
	for d in get_tree().get_nodes_in_group("dummies"):
		if d.skin == "len":
			len_d = d
		elif d.skin == "thepa":
			thepa = d
	check("Len spawned with his extras", len_d != null and len_d.green_blood and len_d.find_child("LeafAura", false, false) != null)
	check("Thepa spawned with his model", thepa != null and (thepa.bones["chest"].get_child(1) as MeshInstance3D).mesh != null)
	if len_d == null:
		return
	await frames(60)
	var c: Vector3 = len_d.bones["chest"].global_position
	await shot("17_len", c + Vector3(0.9, 0.3, 1.2), c + Vector3(0, 0.1, 0))
	if thepa:
		var t: Vector3 = thepa.bones["chest"].global_position
		await shot("18_thepa", t + Vector3(-0.8, 0.3, 1.3), t + Vector3(0, 0.1, 0))
	var bal := get_tree().get_first_node_in_group("ballistics")
	var from := c + Vector3(0, 0.1, 2.0)
	bal.fire(from, (c - from).normalized())
	await frames(5)
	var greens := 0
	for g in main.blood._green:
		greens += g
	check("Len bleeds green", greens > 5, "green drops=%d" % greens)

# ======================================================================= double barrel
func _shotgun_tests() -> void:
	var sg: RigidBody3D = null
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "shotgun":
			sg = g
	check("shotgun on its bench", sg != null)
	if sg == null:
		return
	var shells: Array[Node] = []
	for n in main.get_children():
		if n.has_meta("round") and n.caliber == "12ga":
			shells.append(n)
	check("8 shells by the shotgun", shells.size() == 8, str(shells.size()))
	var sp: Vector3 = sg.global_position
	await shot("19_shotgun_bench", sp + Vector3(0.35, 0.4, 0.7), sp + Vector3(0.0, -0.05, 0.0))
	var rc: Node3D = player.right_ctrl
	var lc: Node3D = player.left_ctrl
	var rh: RigidBody3D = player.right_hand
	var lh: RigidBody3D = player.left_hand
	rh.release(); lh.release()
	rc.floats["grip"] = 0.0; lc.floats["grip"] = 0.0; rc.floats["trigger"] = 0.0
	await frames(5)
	rc.global_transform = sg.global_transform * sg.grip_local()
	rh.snap_to_controller()
	await frames(3)
	rc.floats["grip"] = 1.0
	await frames(3)
	check("SG: grab the wrist", rh.held == sg and rh.held_kind == "grip", "%s %s" % [rh.held, rh.held_kind])
	var hold := Vector3(-2.0, 1.35, -0.2)
	var level := Basis.looking_at(Vector3(0, 0, -1), Vector3.UP)
	rc.global_transform = Transform3D(level, hold)
	await frames(60)
	check("SG: closed + latched at start", sg.latched and sg.ang == 0.0)
	# A = top lever -> barrels drop open under their own weight
	rc.buttons["ax_button"] = true
	await frames(2)
	rc.buttons["ax_button"] = false
	await frames(50)
	check("SG: A unlatches, barrels fall open", not sg.latched and sg.ang > deg_to_rad(25.0), "ang=%.1f deg" % rad_to_deg(sg.ang))
	var mz: Vector3 = sg.muzzle_local(0)
	var br: Vector3 = sg.to_local(sg.chamber_global(0))
	check("SG: opens DOWN (muzzle drops, breech rises)", mz.y < -0.2 and br.y > 0.02 and sg.global_transform * mz != Vector3.ZERO and sg.chamber_global(0).y > (sg.global_transform * sg.HINGE).y, "muzzle y=%.3f breech y=%.3f" % [mz.y, br.y])
	await shot("20_shotgun_open", sg.global_position + Vector3(0.5, 0.25, 0.3), sg.global_position + Vector3(0, 0, -0.1))
	# load two shells by hand
	for i in 2:
		var r: RigidBody3D = shells[i]
		lc.global_transform = Transform3D(Basis(), r.global_position + Vector3(0, 0.07, 0.02))
		lh.snap_to_controller()
		await frames(15)
		lc.floats["grip"] = 1.0
		await frames(3)
		if lh.held != r:
			results.append("  (shell %d not grabbed: %s)" % [i, lh.held])
		lc.global_position = lc.global_position + Vector3(0, 0.3, 0)
		await frames(10)
		var gb: Basis = sg.global_transform.basis * Basis(Vector3.RIGHT, -sg.ang)
		var target: Vector3 = sg.chamber_global(i) + gb * Vector3(0, 0, 0.03)
		lc.global_transform = Transform3D(gb, target) * lh.PINCH.affine_inverse()
		await frames(25)
		lc.floats["grip"] = 0.0
		await frames(5)
	check("SG: both chambers loaded by hand", sg.chambers[0] == sg.LIVE and sg.chambers[1] == sg.LIVE, str(sg.chambers))
	lc.global_position = Vector3(-2.4, 1.0, 0.3)
	await frames(10)
	# movie close: snap the gun up and stop dead -> the barrels' own momentum slams them shut
	var closed := false
	for attempt in 3:
		rc.global_transform = Transform3D(level, hold)
		await frames(30)
		var k := 0
		while k < 6:
			var t := float(k + 1) / 6.0
			rc.global_transform = Transform3D(level.rotated(level.x, 0.5 * t), hold + Vector3(0, 0.18 * t, 0))
			await frames(1)
			k += 1
		await frames(40)
		if sg.latched:
			closed = true
			break
	check("SG: flick closes + latches the barrels", closed, "ang=%.1f" % rad_to_deg(sg.ang))
	rc.global_transform = Transform3D(level, hold)
	await frames(40)
	var before: int = get_tree().get_first_node_in_group("ballistics").active_count()
	rc.floats["trigger"] = 1.0
	await frames(2)
	var pellets: int = get_tree().get_first_node_in_group("ballistics").active_count() - before
	rc.floats["trigger"] = 0.0
	await frames(10)
	check("SG: trigger fires the right barrel (9 pellets)", sg.chambers[0] == sg.SPENT and sg.chambers[1] == sg.LIVE and pellets >= 5, "%s pellets=%d" % [sg.chambers, pellets])
	rc.floats["trigger"] = 1.0
	await frames(2)
	rc.floats["trigger"] = 0.0
	await frames(10)
	check("SG: second pull fires the left barrel", sg.chambers[1] == sg.SPENT, str(sg.chambers))
	# open again: the ejectors throw both empty hulls
	rc.buttons["ax_button"] = true
	await frames(2)
	rc.buttons["ax_button"] = false
	await frames(60)
	var hulls := 0
	for n in main.get_children():
		if n.has_meta("round") and n.caliber == "12ga" and n.spent:
			hulls += 1
	check("SG: opening ejects both empty hulls", sg.chambers[0] == sg.EMPTY and sg.chambers[1] == sg.EMPTY and hulls == 2, "%s hulls=%d" % [sg.chambers, hulls])
	# close by hand on the fore-end
	lc.global_transform = Transform3D(Basis(), sg.global_transform * (sg.HINGE + Basis(Vector3.RIGHT, -sg.ang) * (Vector3(0, -0.02, -0.19) - sg.HINGE)))
	lh.snap_to_controller()
	await frames(3)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("SG: grab the open fore-end", lh.held_kind == "control", lh.held_kind)
	var fe: Vector3 = sg.global_transform * Vector3(0, -0.02, -0.19)
	for k2 in 12:
		lc.global_position = lc.global_position.lerp(fe, 0.35)
		await frames(1)
	await frames(10)
	check("SG: swinging the barrels up by hand latches them", sg.latched, "ang=%.1f" % rad_to_deg(sg.ang))
	lc.floats["grip"] = 0.0
	rc.floats["grip"] = 0.0
	await frames(5)

# ======================================================================= holsters + ammo pouch
func _holster_tests() -> void:
	var hm := get_tree().get_first_node_in_group("holsters")
	check("holsters exist", hm != null)
	if hm == null:
		return
	var m4: RigidBody3D = null
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "m4":
			m4 = g
	var rc: Node3D = player.right_ctrl
	var lc: Node3D = player.left_ctrl
	var rh: RigidBody3D = player.right_hand
	var lh: RigidBody3D = player.left_hand
	rh.release(); lh.release()
	rc.floats["grip"] = 0.0; lc.floats["grip"] = 0.0
	await frames(5)
	rc.global_transform = m4.global_transform * m4.grip_local()
	rh.snap_to_controller()
	await frames(3)
	rc.floats["grip"] = 1.0
	await frames(3)
	check("HOL: grab M4", rh.held == m4, str(rh.held))
	await _unstow_all_but_spawngun()
	var slot: Vector3 = hm.slot_xform("back_r").origin
	var p0: Vector3 = rc.global_position
	for k in 20:
		rc.global_position = p0.lerp(slot, (k + 1) / 20.0)
		await frames(1)
	await frames(10)
	rc.floats["grip"] = 0.0
	await frames(6)
	check("HOL: M4 goes on the back (right shoulder)", m4.has_meta("holstered") and hm.slots["back_r"].item == m4, "meta=%s hand->slot=%.2f" % [m4.get_meta("holstered", ""), rh.global_position.distance_to(slot)])
	await shot("21_back_holster", player.head_position() + Vector3(1.0, 0.1, 0.6), hm.slot_xform("back_r").origin)
	# reach back and grab it anywhere (here: the barrel, 25 cm from the grip) -> it comes out by the grip
	rc.global_position = m4.global_transform * Vector3(0, 0, -0.1)
	rh.snap_to_controller()
	await frames(4)
	rc.floats["grip"] = 1.0
	await frames(4)
	check("HOL: draw the M4 off the back", rh.held == m4 and not m4.has_meta("holstered") and hm.slots["back_r"].item == null, "held=%s" % rh.held)
	# pouch: right hand has the M4 -> left hand pulls a loaded mag from the belt
	lc.global_position = hm.pouch_global()
	lh.snap_to_controller()
	await frames(3)
	lc.floats["grip"] = 1.0
	await frames(8)
	var got = lh.held
	check("HOL: pouch gives an M4 mag for the M4", got != null and got.has_meta("part") and got.kind == "mag", str(got))
	# put that mag on the left hip
	var hip: Vector3 = hm.slot_xform("hip_l").origin
	var q0: Vector3 = lc.global_position
	for k in 15:
		lc.global_position = q0.lerp(hip, (k + 1) / 15.0)
		await frames(1)
	await frames(8)
	lc.floats["grip"] = 0.0
	await frames(6)
	check("HOL: mag stored on the hip", got != null and is_instance_valid(got) and got.has_meta("holstered"), str(got.get_meta("holstered", "") if is_instance_valid(got) else "gone"))
	rc.floats["grip"] = 0.0
	await frames(5)

# ======================================================================= spawn gun
func _spawngun_tests() -> void:
	var hm := get_tree().get_first_node_in_group("holsters")
	var spg: RigidBody3D = get_tree().get_first_node_in_group("spawn_gun")
	check("SPG: spawn gun starts on the right hip", spg != null and hm.slots["hip_r"].item == spg)
	if spg == null:
		return
	var rc: Node3D = player.right_ctrl
	var rh: RigidBody3D = player.right_hand
	var lh: RigidBody3D = player.left_hand
	rh.release(); lh.release()
	rc.floats["grip"] = 0.0; rc.floats["trigger"] = 0.0
	player.left_ctrl.floats["grip"] = 0.0
	await frames(5)
	rc.global_position = hm.slot_xform("hip_r").origin
	rh.snap_to_controller()
	await frames(3)
	rc.floats["grip"] = 1.0
	await frames(4)
	check("SPG: draw it from the hip", rh.held == spg and rh.held_kind == "grip", "%s %s" % [rh.held, rh.held_kind])
	# aim at the floor in front, menu: A -> aim at SHOTGUN -> trigger
	var at := Vector3(0.0, 1.2, -1.0)
	rc.global_transform = Transform3D(Basis.looking_at(Vector3(0, -0.55, -1), Vector3.UP), at)
	await frames(40)
	rc.buttons["ax_button"] = true
	await frames(2)
	rc.buttons["ax_button"] = false
	await frames(3)
	check("SPG: A opens the floating menu", spg.menu_open)
	# point the muzzle at the SHOTGUN cell
	var idx := -1
	for i in spg.ENTRIES.size():
		if spg.ENTRIES[i][0] == "shotgun":
			idx = i
	for k in 60:
		var cell_g: Vector3 = spg._menu.global_transform * spg._cell_center(idx % spg.COLS, idx / spg.COLS)
		await _aim_spawngun(spg, rc, cell_g)
		if spg._hover == "shotgun":
			break
	check("SPG: aiming at an entry highlights it", spg._hover == "shotgun", "hover=%s" % spg._hover)
	await shot("22_spawngun_menu", player.head_position() + Vector3(0.0, 0.05, 0.05), spg._menu.global_position)
	rc.floats["trigger"] = 1.0
	await frames(3)
	rc.floats["trigger"] = 0.0
	await frames(3)
	check("SPG: trigger picks it and closes the menu", spg.selected == "shotgun" and not spg.menu_open)
	# aim at the floor and spawn
	rc.global_transform = Transform3D(Basis.looking_at(Vector3(0, -0.8, -1), Vector3.UP), at)
	await frames(30)
	var before := 0
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "shotgun":
			before += 1
	rc.floats["trigger"] = 1.0
	await frames(3)
	rc.floats["trigger"] = 0.0
	await frames(10)
	var after := 0
	var made: Node = null
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "shotgun":
			after += 1
			made = g
	check("SPG: trigger spawns it where the laser lands", after == before + 1, "%d -> %d target=%s" % [before, after, spg._target_pos])
	await shot("22_spawngun", player.head_position() + Vector3(0.6, 0.2, 0.4), spg._target_pos)
	# B deletes what you aim at
	if made:
		await frames(40)
		for k in 40:
			await _aim_spawngun(spg, rc, made.global_position)
			if spg._target_body == made:
				break
		rc.buttons["by_button"] = true
		await frames(2)
		rc.buttons["by_button"] = false
		await frames(3)
		check("SPG: B deletes the aimed-at gun", not is_instance_valid(made) or made.is_queued_for_deletion(), "target=%s" % spg._target_body)
		# B on the floor must not delete the world
		var floor_before := get_tree().current_scene.find_child("Floor", true, false)
		spg.delete_target(floor_before)
		await frames(2)
		check("SPG: B never deletes the level", is_instance_valid(floor_before) and not floor_before.is_queued_for_deletion())
	rc.floats["grip"] = 0.0
	await frames(5)

## Rotate the controller so the spawn gun's muzzle points at `p` (closed loop, like a hand correcting).
func _aim_spawngun(spg: Node3D, rc: Node3D, p: Vector3) -> void:
	var mz: Transform3D = spg.muzzle_global()
	var cur: Vector3 = (-mz.basis.z).normalized()
	var want: Vector3 = (p - mz.origin).normalized()
	var ax := cur.cross(want)
	if ax.length() > 1e-5:
		var ang := cur.angle_to(want)
		rc.global_transform = Transform3D(Basis(ax.normalized(), ang * 0.8) * rc.global_transform.basis, rc.global_position)
	await frames(2)

# ======================================================================= cleanup
func _cleanup_tests() -> void:
	var r: RigidBody3D = preload("res://game/weapons/round.gd").new()
	r.caliber = "12ga"
	r.spent = true
	main.add_child(r)
	r.global_position = Vector3(0, 0.3, 1.5)
	r._age = r.SPENT_LIFETIME - 0.2
	await frames(30)
	check("spent hulls despawn after a while", not is_instance_valid(r))

# ======================================================================= comfort settings
func _comfort_tests() -> void:
	var st := get_tree().get_first_node_in_group("settings")
	var hm := get_tree().get_first_node_in_group("holsters")
	check("settings exist", st != null)
	if st == null:
		return
	var rc: Node3D = player.right_ctrl
	var lc: Node3D = player.left_ctrl
	player.right_hand.release(); player.left_hand.release()
	rc.floats["grip"] = 0.0; lc.floats["grip"] = 0.0
	await frames(5)
	# smooth turn
	st.turn_mode = "smooth"
	var y0: float = player.rotation.y
	rc.vectors["primary"] = Vector2(1, 0)
	await frames(36)
	rc.vectors["primary"] = Vector2.ZERO
	var turned := rad_to_deg(absf(wrapf(player.rotation.y - y0, -PI, PI)))
	check("smooth turn turns continuously", turned > 30.0 and turned < 90.0, "%.0f deg in 0.5 s" % turned)
	# left-handed: the left stick turns, the right stick moves
	st.left_handed = true
	y0 = player.rotation.y
	var p0: Vector3 = player.global_position
	lc.vectors["primary"] = Vector2(1, 0)
	rc.vectors["primary"] = Vector2(0, 1)
	await frames(30)
	lc.vectors["primary"] = Vector2.ZERO
	rc.vectors["primary"] = Vector2.ZERO
	check("left-handed: left stick turns, right stick walks", absf(wrapf(player.rotation.y - y0, -PI, PI)) > 0.3 and player.global_position.distance_to(p0) > 0.2, "turn %.2f rad, walked %.2f m" % [absf(wrapf(player.rotation.y - y0, -PI, PI)), player.global_position.distance_to(p0)])
	st.left_handed = false
	st.turn_mode = "snap"
	# crouch toggle on the turning stick click
	rc.buttons["primary_click"] = true
	await frames(2)
	rc.buttons["primary_click"] = false
	await frames(2)
	check("clicking the turn stick toggles crouch", player._crouch)
	rc.buttons["primary_click"] = true
	await frames(2)
	rc.buttons["primary_click"] = false
	await frames(2)
	check("clicking again stands up", not player._crouch)
	# move a holster: grab its marker in adjust mode and drag it 12 cm outwards
	st.holster_offsets = {}
	hm.set_adjust_mode(true)
	var before: Vector3 = hm.slot_xform("hip_l").origin
	lc.global_position = before
	player.left_hand.snap_to_controller()
	await frames(3)
	lc.floats["grip"] = 1.0
	await frames(3)
	var f: Dictionary = hm._frame()
	for k in 12:
		lc.global_position = before - f.right * 0.01 * (k + 1)
		await frames(1)
	await frames(4)
	lc.floats["grip"] = 0.0
	await frames(3)
	hm.set_adjust_mode(false)
	var after: Vector3 = hm.slot_xform("hip_l").origin
	check("moved holster slot stays where I put it", after.distance_to(before) > 0.08 and st.holster_offsets.has("hip_l"), "moved %.2f m" % after.distance_to(before))
	var cf := ConfigFile.new()
	check("holster position saved to the headset", cf.load(st.PATH) == OK and (cf.get_value("holsters", "offsets", {}) as Dictionary).has("hip_l"))
	hm.reset_offsets()
	st.save()

# ======================================================================= virtual stock, recoil, counter
## Earlier tests can legitimately stow a gun (a test hand let go of it behind the shoulder).
func _unstow_all_but_spawngun() -> void:
	var hm := get_tree().get_first_node_in_group("holsters")
	for n in hm.slots:
		var it = hm.slots[n].item
		if it != null and not it.has_meta("spawn_gun"):
			hm.unholster(it)
			it.global_position = player.head_position() + Vector3(0.6, -0.5, -0.8)
	await frames(2)

func _feel_tests() -> void:
	await _unstow_all_but_spawngun()
	var m4: RigidBody3D = null   # (the Remington: the M4 lost its barrel in an earlier test)
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "remington700":
			m4 = g
	var rc: Node3D = player.right_ctrl
	var lc: Node3D = player.left_ctrl
	var rh: RigidBody3D = player.right_hand
	var lh: RigidBody3D = player.left_hand
	rh.release(); lh.release()
	rc.floats["grip"] = 0.0; lc.floats["grip"] = 0.0; rc.floats["trigger"] = 0.0
	await frames(5)
	var hold := Transform3D(Basis.looking_at(Vector3(0, 0, -1), Vector3.UP), Vector3(1.2, 1.3, -0.2))
	m4.global_transform = hold * m4.grip_local().affine_inverse()
	m4.linear_velocity = Vector3.ZERO
	rc.global_transform = hold
	rh.snap_to_controller()
	await frames(2)
	rc.floats["grip"] = 1.0
	await frames(4)
	var fore: Area3D = null
	for a in m4.find_children("*", "Area3D", true, false):
		if a.get_meta("grab_point", "") == "fore" and a.get_meta("owner", null) == m4:
			fore = a
	lc.global_transform = Transform3D(hold.basis, fore.global_position)
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(10)
	check("FEEL: two hands on the Remington", rh.held == m4 and lh.held == m4 and m4.fore_hand == lh, "%s %s" % [rh.held_kind, lh.held_kind])
	await frames(30)
	# swing the support hand 20 cm to the left: the gun should come round to point at it
	var lc0: Vector3 = lc.global_position
	for k in 20:
		lc.global_position = lc0 + Vector3(-0.01 * (k + 1), 0, 0)
		await frames(1)
	await frames(60)
	var line: Vector3 = (lc.global_position - rc.global_position).normalized()
	var gun_line: Vector3 = (m4.global_transform.basis * (m4.to_local(lh.global_position) - m4.grip_local().origin)).normalized()
	var ang := rad_to_deg(line.angle_to(gun_line))
	check("FEEL: virtual stock - gun aims from grip hand to support hand", ang < 8.0, "%.1f deg off" % ang)
	# ammo counter
	m4.flat_reload()
	await frames(5)
	var lbl: Label3D = m4.get("_ammo_label")
	check("FEEL: ammo counter on the gun while held", lbl != null and lbl.visible and lbl.text.begins_with("1+"), lbl.text if lbl else "none")
	# shot -> recoil kick in the grip hand
	rc.floats["trigger"] = 1.0
	await frames(2)
	var kick: float = rh._recoil_rot
	rc.floats["trigger"] = 0.0
	await frames(30)
	check("FEEL: firing kicks the muzzle up (less with two hands) and it settles", kick > 0.01 and kick < 0.1 and rh._recoil_rot < kick * 0.2, "kick %.3f -> %.4f" % [kick, rh._recoil_rot])
	rc.floats["grip"] = 0.0
	lc.floats["grip"] = 0.0
	await frames(10)
	check("FEEL: counter hides when put down", not lbl.visible)

# ======================================================================= pistol
func _pistol_tests() -> void:
	await _unstow_all_but_spawngun()
	var ps: RigidBody3D = null
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == "pistol":
			ps = g
	check("PST: pistol on the bench", ps != null)
	if ps == null:
		return
	check("PST: it comes with a full mag, nothing chambered", ps.mag() != null and ps.mag().rounds == 7 and ps.chamber == ps.EMPTY)
	await shot("23_pistol_bench", ps.global_position + Vector3(0.25, 0.25, 0.35), ps.global_position)
	var rc: Node3D = player.right_ctrl
	var lc: Node3D = player.left_ctrl
	var rh: RigidBody3D = player.right_hand
	var lh: RigidBody3D = player.left_hand
	rh.release(); lh.release()
	rc.floats["grip"] = 0.0; lc.floats["grip"] = 0.0; rc.floats["trigger"] = 0.0
	await frames(5)
	var hold := Transform3D(Basis.looking_at(Vector3(0, 0, -1), Vector3.UP), Vector3(0.6, 1.3, -0.3))
	ps.global_transform = hold * ps.grip_local().affine_inverse()
	ps.linear_velocity = Vector3.ZERO
	rc.global_transform = hold
	rh.snap_to_controller()
	await frames(2)
	rc.floats["grip"] = 1.0
	await frames(5)
	check("PST: grip it", rh.held == ps and rh.held_kind == "grip", "%s %s %s" % [rh.held_kind, rh.held, rh.held.get("kind") if rh.held else ""])
	# rack: grab the rear serrations, pull back 5 cm, let go
	await _rack_pistol(ps, lc, lh)
	check("PST: racking chambers a round", ps.chamber == ps.LIVE and ps.mag().rounds == 6 and ps.slide < 0.01 and ps.hammer_cocked, "ch=%d rounds=%d slide=%.2f" % [ps.chamber, ps.mag().rounds, ps.slide])
	# fire: the slide cycles itself, spent case out, next round in
	rc.floats["trigger"] = 1.0
	await frames(3)
	rc.floats["trigger"] = 0.0
	await frames(15)
	check("PST: shot cycles the slide (next round chambered)", ps.chamber == ps.LIVE and ps.mag().rounds == 5 and ps.slide < 0.01 and ps.hammer_cocked, "ch=%d rounds=%d" % [ps.chamber, ps.mag().rounds])
	var ctr: Label3D = ps.get("_ammo_label")
	check("PST: ammo counter shows 1+5", ctr != null and ctr.visible and ctr.text == "1+5", ctr.text if ctr else "none")
	# run it dry -> slide locks back
	ps.mag().rounds = 1
	for k in 2:
		rc.floats["trigger"] = 1.0
		await frames(3)
		rc.floats["trigger"] = 0.0
		await frames(12)
	check("PST: last shot locks the slide back", ps.slide_locked and ps.slide > 0.95 and ps.chamber == ps.EMPTY, "locked=%s slide=%.2f" % [ps.slide_locked, ps.slide])
	# A drops the empty mag
	var old = ps.mag()
	rc.buttons["ax_button"] = true
	await frames(2)
	rc.buttons["ax_button"] = false
	await frames(40)
	check("PST: A drops the mag", ps.mag() == null and is_instance_valid(old) and old.host == null)
	# a fresh mag pushed up into the grip by hand
	var nm = preload("res://game/content/spawnables.gd").spawn("pmag", main, Transform3D(Basis(), Vector3(0.5, 1.0, 0.0)))
	await frames(2)
	var entry: Transform3D = ps.global_transform * preload("res://game/weapons/parts/part.gd").mount_pose(ps.mounts["mag"], 1.0)
	nm.global_transform = entry
	lc.global_transform = Transform3D(entry.basis, nm.grab_global())
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(4)
	var axis_w: Vector3 = ps.global_transform.basis * ps.mounts["mag"].axis
	var c0: Vector3 = lc.global_position
	for k in 14:
		lc.global_position = c0 - axis_w * 0.006 * (k + 1)
		await frames(1)
	await frames(6)
	lc.floats["grip"] = 0.0
	await frames(6)
	var wits: Array = nm.get("_witness")
	check("PST: full mag shows brass in all 5 witness holes", wits.size() == 5 and wits.all(func(w): return w.visible), str(wits.size()))
	check("PST: fresh mag clicks in by hand", ps.mag() == nm and nm.locked, "mag=%s" % ps.mag())
	# slingshot: grab the locked slide and let go -> it flies home on a round
	lc.global_transform = Transform3D(hold.basis, ps.control_grab_global("slide"))
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(5)
	lc.floats["grip"] = 0.0
	await frames(20)
	check("PST: slingshot the slide -> chambered again", not ps.slide_locked and ps.chamber == ps.LIVE and ps.mag().rounds == 6, "locked=%s ch=%d" % [ps.slide_locked, ps.chamber])
	# dry fire on an empty chamber drops the hammer; trigger again does nothing until racked
	ps.chamber = ps.EMPTY
	rc.floats["trigger"] = 1.0
	await frames(3)
	rc.floats["trigger"] = 0.0
	await frames(3)
	check("PST: dry fire drops the hammer", not ps.hammer_cocked)
	ps.mag().rounds = 2
	ps.mag()._update_mag_visual()
	check("PST: 2 rounds -> no brass in the witness holes", ps.mag().get("_witness").all(func(w): return not w.visible))
	await shot("24_pistol_held", rc.global_position + Vector3(0.3, 0.12, 0.3), ps.global_position)
	rc.floats["grip"] = 0.0
	await frames(10)

func _rack_pistol(ps: Node, lc: Node3D, lh: RigidBody3D) -> void:
	lc.global_transform = Transform3D(ps.global_transform.basis, ps.control_grab_global("slide"))
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(4)
	var c0: Vector3 = lc.global_position
	var back: Vector3 = ps.global_transform.basis.z.normalized()
	for k in 12:
		lc.global_position = c0 + back * 0.0045 * (k + 1)
		await frames(1)
	await frames(3)
	lc.floats["grip"] = 0.0
	await frames(15)

# ======================================================================= jams + visible ammo
func _gun_named(n: String) -> Node:
	for g in get_tree().get_nodes_in_group("guns"):
		if g.get_meta("gun", "") == n and not g.has_meta("net_puppet"):
			return g
	return null

func _jam_tests() -> void:
	player.right_hand.release(); player.left_hand.release()
	await frames(5)
	# ---- 1911 stovepipe + tap-rack
	var ps = _gun_named("pistol")
	if ps:
		ps.flat_reload()
		await frames(2)
		ps.set_meta("force_jam", true)
		var before: int = ps.mag().rounds
		ps.pull_trigger()
		await frames(20)
		var sp: Node = ps.get("_stovepipe")
		check("JAM 1911: stovepipe after the shot", ps.jammed and ps.chamber == ps.EMPTY and sp != null and sp.visible and absf(ps.slide - ps.JAM_SLIDE) < 0.05,
			"jam=%s ch=%d slide=%.2f" % [ps.jammed, ps.chamber, ps.slide])
		check("JAM 1911: nothing fed", ps.mag().rounds == before)
		check("JAM 1911: counter says JAM", ps.ammo_text().ends_with("JAM"), ps.ammo_text())
		ps.pull_trigger()
		await frames(3)
		check("JAM 1911: trigger is dead while jammed", ps.jammed and ps.chamber == ps.EMPTY)
		ps._set_slide(1.0)     # tap-rack
		await frames(25)
		check("JAM 1911: rack clears it and chambers the next round", not ps.jammed and not sp.visible and ps.chamber == ps.LIVE and ps.slide < 0.01,
			"jam=%s ch=%d slide=%.2f" % [ps.jammed, ps.chamber, ps.slide])
	# ---- M4 stovepipe + charging handle
	var m4 = _gun_named("m4")
	if m4:
		m4.flat_reload()
		m4.selector = 1
		await frames(5)
		if not m4.can_fire():
			check("JAM M4: (rifle not assembled at this point - skipped)", true)
		else:
			m4.set_meta("force_jam", true)
			m4.pull_trigger()
			await frames(10)
			var c = m4.bcg()
			check("JAM M4: stovepipe, bolt held short", m4.jammed and m4.chamber == m4.EMPTY and c.progress >= m4.JAM_BOLT - 0.01, "jam=%s ch=%d bcg=%.2f" % [m4.jammed, m4.chamber, c.progress])
			m4.pull_trigger()
			check("JAM M4: won't fire", m4.chamber == m4.EMPTY)
			var ch = m4.charging_handle()
			ch.progress = m4.CHARGE_STROKE
			m4.on_mount_moved("charging_handle", ch)
			ch.progress = 0.0
			m4.on_mount_moved("charging_handle", ch)
			await frames(3)
			check("JAM M4: charging handle clears it + feeds", not m4.jammed and m4.chamber == m4.LIVE, "jam=%s ch=%d" % [m4.jammed, m4.chamber])
	# ---- Remington failure to extract + visible magazine stack
	var rm = _gun_named("remington700")
	if rm:
		rm.set_bolt(1.0, 0.0); rm.set_bolt(1.0, 1.0); rm.set_bolt(1.0, 0.0); rm.set_bolt(0.0, 0.0)
		rm.chamber = rm.LIVE
		rm.mag = 3
		rm.set_meta("force_jam", true)
		rm.pull_trigger()
		check("JAM 700: shot marks a stuck case", rm.chamber == rm.SPENT and rm.stuck_case)
		rm.set_bolt(1.0, 0.0); rm.set_bolt(1.0, 1.0)
		check("JAM 700: case stays in the chamber on the first pull", rm.chamber == rm.SPENT and rm.get("_case_left"))
		rm.set_bolt(1.0, 0.0)
		check("JAM 700: nothing feeds onto it", rm.chamber == rm.SPENT and rm.mag == 3)
		rm.set_bolt(1.0, 1.0)
		check("JAM 700: second pull extracts it", rm.chamber == rm.EMPTY)
		var shown := 0
		for v in rm.get("_mag_vis"):
			shown += 1 if v.visible else 0
		check("700: open action shows the magazine stack (top + 2 more)", rm.get("_round_vis").visible and shown == 2, str(shown))
		rm.set_bolt(1.0, 0.0); rm.set_bolt(0.0, 0.0)
		check("700: closing feeds again", rm.chamber == rm.LIVE and rm.mag == 2)
	# ---- shotgun stuck hull
	var sg = _gun_named("shotgun")
	if sg:
		sg.chambers = [sg.SPENT, sg.EMPTY]
		sg.stuck = [true, false]
		sg._ejected = false
		var a0: float = sg.ang
		sg.ang = sg.EJECT_ANG + 0.1
		sg._check_eject()
		check("JAM SG: stuck hull stays on the first opening", sg.chambers[0] == sg.SPENT)
		sg.ang = 0.0
		sg._check_eject()
		sg.ang = sg.EJECT_ANG + 0.1
		sg._check_eject()
		check("JAM SG: reopening pops it", sg.chambers[0] == sg.EMPTY)
		sg.ang = a0
	var st := get_tree().get_first_node_in_group("settings")
	st.jams = false
	var probe = _gun_named("pistol")
	var hits := 0
	if probe:
		for k in 200:
			hits += 1 if preload("res://game/weapons/jam.gd").roll(probe) else 0
	check("JAM: setting off -> no random jams", hits == 0)
