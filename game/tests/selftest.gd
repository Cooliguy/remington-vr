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
	var dc: Vector3 = d.bones["chest"].global_position
	await shot("10_cower", dc + Vector3(1.4, 0.3, 1.6), dc + Vector3(0, -0.2, 0))
	check("dummy cowers when aimed at", d._fear > 0.5 and d.is_standing(), "fear=%.2f pelvis y=%.2f" % [d._fear, d.bones["pelvis"].global_position.y])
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

	# ---------------- attachments
	check("scope attached at start", gun.slot_item("top_rail") != null)
	var sup: RigidBody3D = null
	for a in get_tree().get_nodes_in_group("attachments"):
		if a.kind == "suppressor":
			sup = a
	check("suppressor on bench", sup != null)
	rc.floats["trigger"] = 0.0
	rc.global_transform = Transform3D(Basis.looking_at(Vector3(0, 0, -1), Vector3.UP), Vector3(0.15, 1.3, -0.3))
	await frames(60)
	lc.global_transform = Transform3D(Basis(), sup.global_position + Vector3(0, 0.06, 0))
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("grab suppressor", lh.held == sup, str(lh.held))
	var mz: Vector3 = gun.global_transform * gun.slot_position("muzzle")
	lc.global_transform = Transform3D(gun.global_transform.basis, mz + gun.global_transform.basis * Vector3(0, 0, -0.06)) * lh._held_offset.affine_inverse()
	for i in 60:
		await frames(1)
		if gun.slot_item("muzzle") != null:
			break
	check("suppressor snaps onto muzzle", gun.slot_item("muzzle") == sup and lh.held == null, "held=%s" % lh.held)
	lc.floats["grip"] = 0.0
	await frames(3)
	# adjust the scope: grab, slide back, zoom, pull off
	var scope: RigidBody3D = gun.slot_item("top_rail")
	var s0: float = scope.slide
	lc.global_transform = Transform3D(Basis(), scope.grab_global())
	lh.snap_to_controller()
	await frames(2)
	lc.floats["grip"] = 1.0
	await frames(3)
	check("grab attached scope", lh.held == scope and lh.held_kind == "attachment", "%s %s" % [lh.held, lh.held_kind])
	lc.global_position = gun.global_transform * (gun.slot_position("top_rail") + Vector3(0, 0, 0.025))
	await frames(5)
	check("scope slides on rail", absf(scope.slide - 0.025) < 0.004, "%.3f -> %.3f" % [s0, scope.slide])
	lc.floats["trigger"] = 1.0
	await frames(2)
	lc.floats["trigger"] = 0.0
	await frames(2)
	check("trigger cycles zoom", scope.mode == 1, "mode=%d" % scope.mode)
	lc.global_position = gun.global_transform * (gun.slot_position("top_rail") + Vector3(0, 0.25, 0))
	await frames(5)
	check("pulling takes scope off", gun.slot_item("top_rail") == null and lh.held == scope and lh.held_kind == "body", "slot=%s held=%s kind=%s scope.gun=%s" % [gun.slot_item("top_rail"), lh.held, lh.held_kind, scope.gun])
	lc.floats["grip"] = 0.0
	await frames(3)

	if not shots_dir.is_empty():
		var Sp2 := preload("res://game/content/spawnables.gd")
		var bp = Sp2.spawn("bipod", main, gun.global_transform)
		gun.attach(bp, "under", 0.0)
		bp.cycle_mode()
		var lz = Sp2.spawn("laser", main, gun.global_transform)
		gun.attach(lz, "side", 0.0)
		lz.cycle_mode()
		gun.attach(scope, "top_rail", 0.0)
		await frames(40)
		var gp: Vector3 = gun.global_position
		var gb: Basis = gun.global_transform.basis
		await shot("08_attachments", gp + gb * Vector3(0.55, 0.12, -0.05), gp + gb * Vector3(0, 0, -0.15))
		await shot("09_laser", gp + gb * Vector3(-0.3, 0.3, 0.6), gp + gb * Vector3(0, 0, -3.0))

	main.menu_action("spawn_dummy")
	main.menu_action("spawn_rounds")
	await frames(10)
	check("menu spawn dummy", get_tree().get_nodes_in_group("dummies").size() == 4)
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
