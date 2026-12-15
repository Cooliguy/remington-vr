extends Node
## World replication. The HOST runs all the physics; every gun / part / round / dummy / crate is a
## "net object" with an id. Guests rebuild the host's world from the spawn list, then follow it:
##   SPAWN / DESPAWN  - objects appearing / disappearing (recipe: type + kind/caliber/skin)
##   SNAP             - ~24x/s transforms of every body of each object that moved
##   STATE            - gun/part/dummy internals when they change (chamber, bolt, hinge, mount...)
##   POSE             - every player's head + hands (drives the player models)
## Phase 1: guests watch + see everyone; their spawn-gun spawn / delete requests go to the host.

const Avatar := preload("res://game/net/avatar.gd")
const RemotePlayer := preload("res://game/net/remote_player.gd")
const Spawn := preload("res://game/content/spawnables.gd")
const PartScript := preload("res://game/weapons/parts/part.gd")
const RoundScript := preload("res://game/weapons/round.gd")

enum { P_POSE = 1, P_SPAWN, P_DESPAWN, P_SNAP, P_STATE, P_HELLO, P_FULL, P_REQ_SPAWN, P_REQ_DELETE, P_INPUT, P_HOLD, P_FX }

const TYPES := {
	"res://game/ragdoll/dummy.gd": "dummy",
	"res://game/weapons/remington700/remington.gd": "remington",
	"res://game/weapons/m4/m4.gd": "m4",
	"res://game/weapons/shotgun/shotgun.gd": "shotgun",
	"res://game/weapons/pistol/pistol.gd": "pistol",
	"res://game/weapons/knife/knife.gd": "knife",
	"res://game/weapons/spawngun/spawngun.gd": "spawngun",
	"res://game/weapons/parts/part.gd": "part",
	"res://game/weapons/round.gd": "round",
}
const PROP_BASE := 60000
const SNAP_EVERY := 3        # physics ticks (72 Hz -> 24 Hz)
const POSE_EVERY := 2

var main: Node3D
var net: Node
var player: Node3D

var objs := {}               # id -> root node
var _next_id := 1
var _last_sent := {}         # id -> PackedFloat32Array of the last sent transforms
var _last_state := {}        # id -> hash of the last sent state
var _tick := 0
var _avatars := {}           # peer id -> Avatar
var _targets := {}           # id -> Array[Transform3D] (guest: where each body should be)
var _pending_full := false
var _remote := {}            # host: peer id -> RemotePlayer (their hands live here)
var _pins := [null, null]    # guest: [id, body index, rel] per hand (left, right) - held things ride my hand
var _pinned_bodies := {}     # guest: body instance id -> true

func setup(p_main: Node3D, p_net: Node, p_player: Node3D) -> void:
	add_to_group("sync")
	main = p_main
	net = p_net
	player = p_player
	net.joined.connect(_on_joined)
	net.peer_joined.connect(_on_peer_joined)
	net.peer_left.connect(_on_peer_left)
	net.packet.connect(_on_packet)
	net.closed.connect(_on_closed)
	get_tree().node_added.connect(_on_node_added)
	# world props (crates) are built the same way on every machine -> ids by build order
	var i := 0
	for n in main.find_children("Crate*", "RigidBody3D", true, false):
		n.set_meta("net_id", PROP_BASE + i)
		objs[PROP_BASE + i] = n
		i += 1

# ------------------------------------------------------------------ classification

func type_of(n: Node) -> String:
	var sc: Script = n.get_script()
	if sc == null:
		return ""
	return TYPES.get(sc.resource_path, "")

func _local_only(n: Node) -> bool:
	return n.has_meta("local_only")

## The bodies of a net object, in a fixed order (root first, then its own sub-bodies; mounted
## parts and anything that is a net object of its own are skipped).
func bodies_of(root: Node) -> Array:
	var out := []
	if root is RigidBody3D:
		out.append(root)
	_collect(root, out)
	return out

func _collect(n: Node, out: Array) -> void:
	for c in n.get_children():
		if type_of(c) != "" or c.has_meta("net_id"):
			continue
		if c is RigidBody3D:
			out.append(c)
		_collect(c, out)

func recipe(n: Node) -> Array:
	var t := type_of(n)
	match t:
		"dummy":
			return [t, String(n.skin)]
		"part":
			return [t, String(n.kind)]
		"round":
			return [t, String(n.caliber), bool(n.spent)]
	return [t, ""]

func id_of(n: Node) -> int:
	return int(n.get_meta("net_id", 0)) if n else 0

# ------------------------------------------------------------------ host: registering objects

func _on_node_added(n: Node) -> void:
	if main == null or not is_instance_valid(main):
		return
	if net.is_client() or _local_only(n):
		return
	if type_of(n) == "" or n.has_meta("net_id"):
		return
	call_deferred("_register", n)

func _register(n: Node) -> void:
	if not is_instance_valid(n) or not n.is_inside_tree() or n.has_meta("net_id") or _local_only(n):
		return
	if net.is_client():
		return
	var id := _next_id
	_next_id += 1
	n.set_meta("net_id", id)
	objs[id] = n
	n.tree_exiting.connect(_on_exiting.bind(n))
	if net.online() and net.is_host:
		net.send_all(P_SPAWN, var_to_bytes([id, recipe(n), net_state(n)]))
		_send_bodies(0, [id], true)

func _on_exiting(n: Node) -> void:
	call_deferred("_check_gone", n, id_of(n) if is_instance_valid(n) else 0)

func _check_gone(n: Node, id: int) -> void:
	if is_instance_valid(n) and n.is_inside_tree():
		return   # just re-parented (mounted / unmounted)
	if id == 0:
		return
	objs.erase(id)
	_last_sent.erase(id)
	_last_state.erase(id)
	if net.online() and net.is_host:
		net.send_all(P_DESPAWN, var_to_bytes(id))

## Objects that existed before we started hosting.
func register_existing() -> void:
	var list := []
	_walk(main, list)
	for n in list:
		_register(n)

func _walk(n: Node, out: Array) -> void:
	for c in n.get_children():
		if type_of(c) != "" and not c.has_meta("net_id") and not _local_only(c):
			out.append(c)
		_walk(c, out)

# ------------------------------------------------------------------ object state

func net_state(n: Node) -> Dictionary:
	match type_of(n):
		"part":
			var hr = null
			if n.host != null:
				hr = host_ref(n.host)
			var d := {"h": hr, "m": n.mount_name, "p": snappedf(n.progress, 0.001), "l": n.locked}
			if n.is_mag():
				d["r"] = n.rounds
			return d
		"remington":
			return {"c": n.chamber, "mg": n.mag, "li": snappedf(n.lift, 0.01), "sl": snappedf(n.slide, 0.01)}
		"m4":
			return {"c": n.chamber, "bo": n.bolt_open, "se": n.selector, "pi": snappedf(n.pin_out, 0.01), "hi": snappedf(n.hinge, 0.01)}
		"shotgun":
			return {"c": n.chambers.duplicate(), "la": n.latched, "an": snappedf(n.ang, 0.01)}
		"pistol":
			return {"c": n.chamber, "sl": snappedf(n.slide, 0.02), "lk": n.slide_locked, "hc": n.hammer_cocked}
		"dummy":
			return {"sv": n.severed.keys(), "hp": snappedf(n.health, 1.0), "dd": n.dead}
	return {}

## Everything inside a net object that parts can mount on (the object itself, an M4's upper...),
## in a fixed order.
func mount_hosts(root: Node) -> Array:
	var out := []
	if root.get("mounts") != null:
		out.append(root)
	_collect_hosts(root, out)
	return out

func _collect_hosts(n: Node, out: Array) -> void:
	for c in n.get_children():
		if type_of(c) != "" or c.has_meta("net_id"):
			continue
		if c.get("mounts") != null:
			out.append(c)
		_collect_hosts(c, out)

## Where a part is mounted: [net id of the object, index into mount_hosts()]
func host_ref(h: Node) -> Array:
	var n := h
	while n and not n.has_meta("net_id"):
		n = n.get_parent()
	if n == null:
		return [0, 0]
	return [id_of(n), maxi(mount_hosts(n).find(h), 0)]

func resolve_ref(r) -> Node:
	if r == null or not (r is Array) or r.size() < 2 or int(r[0]) == 0:
		return null
	var root: Node = objs.get(int(r[0]))
	if root == null or not is_instance_valid(root):
		return null
	var hl := mount_hosts(root)
	return hl[int(r[1])] if int(r[1]) < hl.size() else root

func apply_state(n: Node, s: Dictionary) -> void:
	match type_of(n):
		"part":
			var want: Node = resolve_ref(s.get("h"))
			if want != n.host or (want != null and String(s.get("m", "")) != n.mount_name):
				if n.host != null:
					n.detach()
				if want != null and want.get("mounts") != null and want.mounts.has(String(s.m)):
					if want.mounts[String(s.m)].item == null:
						n.attach_to(want, String(s.m), float(s.p))
			n.progress = float(s.get("p", n.progress))
			n.locked = bool(s.get("l", n.locked))
			if s.has("r"):
				n.rounds = int(s.r)
			if n.has_method("_apply_lever"):
				n._apply_lever()
			if n.host and n.host.has_method("on_mount_moved"):
				n.host.on_mount_moved(n.mount_name, n)
		"remington":
			n.chamber = int(s.c); n.mag = int(s.mg); n.lift = float(s.li); n.slide = float(s.sl)
			n._apply_visuals()
		"m4":
			n.chamber = int(s.c); n.bolt_open = bool(s.bo); n.selector = int(s.se); n.pin_out = float(s.pi); n.hinge = float(s.hi)
			n._apply_visuals()
		"shotgun":
			n.chambers = (s.c as Array).duplicate(); n.latched = bool(s.la); n.ang = float(s.an)
			n._apply_visuals()
		"pistol":
			n.chamber = int(s.c); n.slide = float(s.sl); n.slide_locked = bool(s.lk); n.hammer_cocked = bool(s.get("hc", true))
			n._apply_visuals()
		"dummy":
			for part in s.get("sv", []):
				if not n.severed.has(part):
					n.sever(part)
			n.health = float(s.get("hp", n.health))
			n.dead = bool(s.get("dd", n.dead))

# ------------------------------------------------------------------ guest: building objects

func _spawn_recipe(id: int, r: Array) -> Node:
	var t := String(r[0])
	var xf := Transform3D(Basis(), Vector3(0, -50, 0))
	var n: Node = null
	match t:
		"dummy":
			n = Spawn.spawn(String(r[1]) if String(r[1]) != "default" else "dummy", main, xf)
		"m4":
			n = Spawn.M4.new()           # bare: its parts come as their own objects
			main.add_child(n)
		"pistol":
			n = Spawn.Pistol.new()       # bare: its mag comes as its own object
			main.add_child(n)
		"part":
			n = Spawn.spawn(String(r[1]), main, xf)
		"round":
			var rr: RigidBody3D = RoundScript.new()
			rr.caliber = String(r[1])
			rr.spent = bool(r[2]) if r.size() > 2 else false
			main.add_child(rr)
			n = rr
		_:
			n = Spawn.spawn(t, main, xf)
	if n == null:
		return null
	n.set_meta("net_id", id)
	objs[id] = n
	_puppet(n)
	return n

## Guest copies don't simulate: frozen, follow the host.
func _puppet(n: Node) -> void:
	n.set_meta("net_puppet", true)
	for b in bodies_of(n):
		var rb := b as RigidBody3D
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		rb.freeze = true

## As a guest, the things on my own body stay mine (knife, spawn gun, holstered / held items).
func _keep_my_gear() -> void:
	# only my spawn gun stays on my machine; knife, holsters + pouch now live on the host
	var mine := []
	for g in get_tree().get_nodes_in_group("spawn_gun"):
		mine.append(g)
	var sh := get_tree().get_first_node_in_group("sheath")
	if sh:
		sh.visible = false
	for h in [player.left_hand, player.right_hand]:
		if is_instance_valid(h.held) and not h.held.has_meta("spawn_gun"):
			h.release()
		# my local hands just show my hands: they only pick up my own spawn gun and pass
		# through the host's things (which are grabbed on the host)
		h.collision_mask = 1
		h.grab_filter = func(o): return o != null and (o.has_meta("local_only") or o.has_meta("spawn_gun"))
	for n in mine:
		if is_instance_valid(n):
			n.set_meta("local_only", true)
			if n.has_meta("net_id"):
				n.remove_meta("net_id")

func _clear_local_world() -> void:
	for n in main.get_children():
		if type_of(n) != "" and not _local_only(n):
			n.queue_free()
	objs.clear()
	for n in main.find_children("Crate*", "RigidBody3D", true, false):
		objs[int(n.get_meta("net_id"))] = n
		_puppet(n)

# ------------------------------------------------------------------ net events

func _on_joined(_room: String, _my_id: int, _host_id: int) -> void:
	if net.is_host:
		register_existing()
	else:
		_keep_my_gear()
		_clear_local_world()
		_pending_full = true
		net.send_host(P_HELLO)

func _on_peer_joined(id: int, pname: String) -> void:
	if net.is_host and not _remote.has(id):
		var rp: Node3D = RemotePlayer.new()
		rp.setup(id)
		rp.name = "Remote_p%d" % id
		main.add_child(rp)
		_remote[id] = rp
	if not _avatars.has(id):
		var a: Node3D = Avatar.new()
		a.setup(id, pname)
		main.add_child(a)
		_avatars[id] = a

func _on_peer_left(id: int) -> void:
	if _remote.has(id):
		_remote[id].cleanup()
		_remote.erase(id)
	if _avatars.has(id):
		_avatars[id].queue_free()
		_avatars.erase(id)

func _on_closed(_reason: String) -> void:
	for id in _remote:
		_remote[id].cleanup()
	_remote.clear()
	for id in _avatars:
		_avatars[id].queue_free()
	_avatars.clear()
	if objs.size() > 0 and main.has_method("rebuild_offline"):
		# we were a guest: the host's world is gone -> back to our own playground
		var was_guest := false
		for id in objs:
			if is_instance_valid(objs[id]) and objs[id].has_meta("net_puppet") and id < PROP_BASE:
				was_guest = true
				break
		if was_guest:
			main.rebuild_offline()

func _on_packet(from: int, type: int, data: PackedByteArray) -> void:
	match type:
		P_POSE:
			_recv_pose(from, data)
		P_HELLO:
			if net.is_host:
				_send_full(from)
		P_FULL:
			if not net.is_host:
				var list = bytes_to_var(data)
				for e in list:
					if not objs.has(int(e[0])):
						_spawn_recipe(int(e[0]), e[1])
				for e in list:
					var n = objs.get(int(e[0]))
					if n and is_instance_valid(n):
						apply_state(n, e[2])
				_pending_full = false
		P_SPAWN:
			if not net.is_host:
				var e = bytes_to_var(data)
				if not objs.has(int(e[0])):
					var n := _spawn_recipe(int(e[0]), e[1])
					if n:
						apply_state(n, e[2])
		P_DESPAWN:
			if not net.is_host:
				var id := int(bytes_to_var(data))
				var n = objs.get(id)
				objs.erase(id)
				_targets.erase(id)
				if n and is_instance_valid(n):
					n.queue_free()
		P_STATE:
			if not net.is_host:
				var e = bytes_to_var(data)
				var n = objs.get(int(e[0]))
				if n and is_instance_valid(n):
					apply_state(n, e[1])
		P_SNAP:
			if not net.is_host:
				_recv_snap(data)
		P_REQ_SPAWN:
			if net.is_host:
				var e = bytes_to_var(data)
				var spg := get_tree().get_first_node_in_group("spawn_gun")
				if spg:
					spg.spawn_id_at(String(e[0]), e[1], e[2], e[3])
		P_INPUT:
			if net.is_host and _remote.has(from):
				_remote[from].apply_input(data)
		P_HOLD:
			if not net.is_host:
				var e = bytes_to_var(data)
				for k in 2:
					var it: Array = e[k]
					_pins[k] = it if int(it[0]) != 0 else null
		P_FX:
			if not net.is_host:
				_recv_fx(bytes_to_var(data))
		P_REQ_DELETE:
			if net.is_host:
				var n = objs.get(int(bytes_to_var(data)))
				var spg := get_tree().get_first_node_in_group("spawn_gun")
				if n and spg:
					spg.delete_target(n)

func _send_full(to: int) -> void:
	var list := []
	var ids := objs.keys()
	ids.sort()
	for id in ids:
		var n = objs[id]
		if not is_instance_valid(n) or id >= PROP_BASE:
			continue
		list.append([id, recipe(n), net_state(n)])
	net.send(to, P_FULL, var_to_bytes(list))
	_send_bodies(to, ids, true)

# ------------------------------------------------------------------ snapshots

func _xf_floats(b: Node3D, arr: PackedFloat32Array) -> void:
	var o := b.global_position
	var q := b.global_basis.get_rotation_quaternion()
	arr.append_array([o.x, o.y, o.z, q.x, q.y, q.z, q.w])

## [count u16] then per object: [id u16][n u8] n x 7 floats
func _send_bodies(to: int, ids: Array, force: bool) -> void:
	var buf := StreamPeerBuffer.new()
	var count := 0
	var body := StreamPeerBuffer.new()
	for id in ids:
		var n = objs.get(id)
		if n == null or not is_instance_valid(n) or not n.is_inside_tree():
			continue
		var bl := bodies_of(n)
		if bl.is_empty():
			continue
		var arr := PackedFloat32Array()
		for b in bl:
			_xf_floats(b, arr)
		if not force and _last_sent.has(id):
			var prev: PackedFloat32Array = _last_sent[id]
			if prev.size() == arr.size():
				var moved := false
				for i in range(0, arr.size(), 7):
					if absf(arr[i] - prev[i]) + absf(arr[i + 1] - prev[i + 1]) + absf(arr[i + 2] - prev[i + 2]) > 0.002 \
						or absf(arr[i + 3] - prev[i + 3]) + absf(arr[i + 4] - prev[i + 4]) + absf(arr[i + 5] - prev[i + 5]) + absf(arr[i + 6] - prev[i + 6]) > 0.004:
						moved = true
						break
				if not moved:
					continue
		_last_sent[id] = arr
		body.put_u16(id)
		body.put_u8(bl.size())
		for f in arr:
			body.put_float(f)
		count += 1
		if body.get_size() > 60000:
			break
	if count == 0:
		return
	buf.put_u16(count)
	buf.put_data(body.data_array)
	net.send(to, P_SNAP, buf.data_array)

func _recv_snap(data: PackedByteArray) -> void:
	var buf := StreamPeerBuffer.new()
	buf.data_array = data
	var count := buf.get_u16()
	for i in count:
		var id := buf.get_u16()
		var nb := buf.get_u8()
		var xfs := []
		for j in nb:
			var p := Vector3(buf.get_float(), buf.get_float(), buf.get_float())
			var q := Quaternion(buf.get_float(), buf.get_float(), buf.get_float(), buf.get_float())
			xfs.append(Transform3D(Basis(q.normalized()), p))
		var n = objs.get(id)
		if n and is_instance_valid(n):
			var first := not _targets.has(id)
			_targets[id] = xfs
			if first:
				_apply_targets(id, 1.0)

func _apply_targets(id: int, k: float) -> void:
	var n = objs.get(id)
	if n == null or not is_instance_valid(n):
		_targets.erase(id)
		return
	var xfs: Array = _targets[id]
	var bl := bodies_of(n)
	for j in mini(bl.size(), xfs.size()):
		var b: RigidBody3D = bl[j]
		if b is PartScript and b.host != null:
			continue   # mounted parts are placed by their host
		if _pinned_bodies.has(b.get_instance_id()):
			continue   # in my hand
		if not b.freeze:
			b.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
			b.freeze = true
		b.global_transform = b.global_transform.interpolate_with(xfs[j], k) if k < 1.0 else xfs[j]

# ------------------------------------------------------------------ poses

func _send_pose() -> void:
	var buf := StreamPeerBuffer.new()
	var arr := PackedFloat32Array()
	_xf_floats(player.camera, arr)
	_xf_floats(player.left_hand, arr)
	_xf_floats(player.right_hand, arr)
	arr.append_array([player.left_ctrl.get_float("grip"), player.left_ctrl.get_float("trigger"),
		player.right_ctrl.get_float("grip"), player.right_ctrl.get_float("trigger")])
	for f in arr:
		buf.put_float(f)
	net.send_all(P_POSE, buf.data_array)

## Guest -> host: what my controllers do (the host's copy of my hands follows this).
func _send_input() -> void:
	var buf := StreamPeerBuffer.new()
	var arr := PackedFloat32Array()
	_xf_floats(player.camera, arr)
	var bt := 0
	var vals := []
	var k := 0
	for h in [player.left_hand, player.right_hand]:
		var t: Transform3D = h.ctrl_xform()
		var q := t.basis.get_rotation_quaternion()
		arr.append_array([t.origin.x, t.origin.y, t.origin.z, q.x, q.y, q.z, q.w])
		var c: Node = h.controller
		var local_item: bool = is_instance_valid(h.held) and h.held.has_meta("spawn_gun")
		if local_item:
			vals.append_array([0.0, 0.0])   # busy with my own spawn gun
		else:
			vals.append_array([c.get_float("grip"), c.get_float("trigger")])
			if c.is_button_pressed("ax_button"):
				bt |= 1 << (k * 2)
			if c.is_button_pressed("by_button"):
				bt |= 2 << (k * 2)
		k += 1
	arr.append_array(vals)
	for f in arr:
		buf.put_float(f)
	buf.put_u8(bt)
	net.send_host(P_INPUT, buf.data_array)

func _recv_pose(from: int, data: PackedByteArray) -> void:
	if not _avatars.has(from):
		_on_peer_joined(from, String(net.peers.get(from, "Player")))
	var buf := StreamPeerBuffer.new()
	buf.data_array = data
	var x := []
	for k in 3:
		var p := Vector3(buf.get_float(), buf.get_float(), buf.get_float())
		var q := Quaternion(buf.get_float(), buf.get_float(), buf.get_float(), buf.get_float())
		x.append(Transform3D(Basis(q.normalized()), p))
	var c := [buf.get_float(), buf.get_float(), buf.get_float(), buf.get_float()]
	_avatars[from].apply_pose(x[0], x[1], x[2], c[0], c[1], c[2], c[3])

# ------------------------------------------------------------------ frame

func _physics_process(_delta: float) -> void:
	if not net.online():
		return
	_tick += 1
	if _tick % POSE_EVERY == 0:
		_send_pose()
		if net.is_client():
			_send_input()
	if net.is_host and _tick % SNAP_EVERY == 0:
		for id in _remote:
			net.send(id, P_HOLD, var_to_bytes(_remote[id].hold_info(self)))
	if net.is_host and _tick % SNAP_EVERY == 0 and net.peers.size() > 1:
		_send_bodies(0, objs.keys(), false)
		# states that changed
		for id in objs:
			var n = objs[id]
			if not is_instance_valid(n) or id >= PROP_BASE:
				continue
			var s := net_state(n)
			if s.is_empty():
				continue
			var hsh := hash(s)
			if _last_state.get(id, -1) != hsh:
				_last_state[id] = hsh
				net.send_all(P_STATE, var_to_bytes([id, s]))

func _process(delta: float) -> void:
	if net.is_client():
		var k := clampf(delta * 20.0, 0.0, 1.0)
		_pinned_bodies.clear()
		for p in _pins:
			if p != null:
				var n = objs.get(int(p[0]))
				if n and is_instance_valid(n):
					var bl := bodies_of(n)
					if int(p[1]) < bl.size():
						_pinned_bodies[bl[int(p[1])].get_instance_id()] = true
		for id in _targets.keys():
			_apply_targets(id, k)
		# what I hold rides my own hand right away (no round trip)
		var hands := [player.left_hand, player.right_hand]
		for id in objs:
			var o = objs[id]
			if is_instance_valid(o) and o.has_meta("held_here"):
				o.remove_meta("held_here")
		for p in _pins:
			if p != null and objs.has(int(p[0])) and is_instance_valid(objs[int(p[0])]):
				objs[int(p[0])].set_meta("held_here", true)
		for i in 2:
			var p = _pins[i]
			if p == null:
				continue
			var n = objs.get(int(p[0]))
			if n == null or not is_instance_valid(n):
				continue
			var bl := bodies_of(n)
			if int(p[1]) < bl.size():
				var b: Node3D = bl[int(p[1])]
				b.global_transform = (hands[i] as Node3D).global_transform * (p[2] as Transform3D)

# ------------------------------------------------------------------ effects (phase 3)
# The host broadcasts sounds, muzzle flashes and blood; guests replay them.

func _host_live() -> bool:
	return net.online() and net.is_host and net.peers.size() > 1

func fx_sound(id: String, pos: Vector3, db: float, pitch: float) -> void:
	if _host_live():
		net.send_all(P_FX, var_to_bytes(["s", id, pos, db, pitch]))

func fx_flash(gun: Node, args: Array) -> void:
	if _host_live() and gun.has_meta("net_id"):
		net.send_all(P_FX, var_to_bytes(["f", int(gun.get_meta("net_id")), args]))

func fx_blood(fn: String, args: Array, green: bool) -> void:
	if not _host_live():
		return
	var enc := []
	for a in args:
		if a is Node:
			enc.append(_node_ref(a))
		else:
			enc.append(a)
	net.send_all(P_FX, var_to_bytes(["b", fn, enc, green]))

## A node as something the guest can find: a net body, or a helper node under one.
func _node_ref(n: Node) -> Variant:
	if n == null or not is_instance_valid(n):
		return null
	var body: Node = n
	var local := Transform3D()
	if not (n is RigidBody3D) and n.get_parent() is RigidBody3D:
		body = n.get_parent()
		local = (n as Node3D).transform
	var root := body
	while root and not root.has_meta("net_id"):
		root = root.get_parent()
	if root == null:
		return null
	var idx := bodies_of(root).find(body)
	if idx < 0:
		return null
	if body == n:
		return ["@b", int(root.get_meta("net_id")), idx]
	return ["@s", int(root.get_meta("net_id")), idx, local]

func _node_from(r) -> Node:
	if not (r is Array) or r.size() < 3:
		return null
	var root = objs.get(int(r[1]))
	if root == null or not is_instance_valid(root):
		return null
	var bl := bodies_of(root)
	if int(r[2]) >= bl.size():
		return null
	var body: Node3D = bl[int(r[2])]
	if String(r[0]) == "@b":
		return body
	var h := Node3D.new()
	body.add_child(h)
	h.transform = r[3]
	return h

var fx_seen := {}   # (tests) what effects arrived

func _recv_fx(e: Array) -> void:
	fx_seen[String(e[0]) + ":" + (String(e[1]) if e.size() > 1 and e[1] is String else "")] = true
	match String(e[0]):
		"s":
			var sfx := get_tree().get_first_node_in_group("sfx")
			if sfx:
				sfx.play_local(String(e[1]), e[2], float(e[3]), float(e[4]))
		"f":
			var g = objs.get(int(e[1]))
			if g and is_instance_valid(g) and g.has_method("show_flash"):
				var a: Array = e[2]
				g.show_flash(a[0], a[1])
				# my own hand holds it: feel the kick + rumble locally
				for i in 2:
					if _pins[i] != null and int(_pins[i][0]) == int(e[1]):
						preload("res://game/weapons/gun_feel.gd").shot_local(g, [player.left_hand, player.right_hand][i])
		"b":
			var blood := get_tree().get_first_node_in_group("blood")
			if blood == null:
				return
			var args := []
			for a in e[2]:
				if a is Array and a.size() > 0 and (String(a[0]) == "@b" or String(a[0]) == "@s"):
					args.append(_node_from(a))
				else:
					args.append(a)
			var was_green: bool = blood.green
			blood.green = bool(e[3])
			blood._from_net = true
			blood.callv(String(e[1]), args)
			blood._from_net = false
			blood.green = was_green
