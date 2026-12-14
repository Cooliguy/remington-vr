extends Node
## Multiplayer transport: one WebSocket to the room relay (relay/server.js).
## The host gets a 4-letter room code; up to 3 friends join with it. Lobby control is JSON text,
## game packets are binary: we send [target][type][payload], we receive [sender][type][payload].
## target 0 = everyone else in the room.

signal state_changed(text: String)
signal joined(room: String, my_id: int, host_id: int)
signal peer_joined(id: int, name: String)
signal peer_left(id: int)
signal packet(from: int, type: int, data: PackedByteArray)
signal closed(reason: String)

const RELAY_URL := "wss://remington-vr-relay.onrender.com"

enum { OFF, CONNECTING, IN_ROOM }

var url := RELAY_URL
var mode := OFF
var is_host := false
var my_id := 0
var host_id := 0
var room := ""
var peers := {}            # id -> name (everyone, including me)
var player_name := "Player"
var status := "offline"

var _ws: WebSocketPeer
var _want: Dictionary = {}
var _connect_t := 0.0

func _ready() -> void:
	add_to_group("net")
	process_priority = -10

func online() -> bool:
	return mode == IN_ROOM

func is_client() -> bool:
	return mode == IN_ROOM and not is_host

func host_room() -> void:
	_open({"op": "host", "name": player_name})

func join_room(code: String) -> void:
	_open({"op": "join", "room": code.to_upper(), "name": player_name})

func leave() -> void:
	if _ws:
		if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			_ws.send_text(JSON.stringify({"op": "leave"}))
		_ws.close()
	_reset("left the room")

func send(to: int, type: int, data: PackedByteArray = PackedByteArray()) -> void:
	if mode != IN_ROOM or _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	var b := PackedByteArray([to, type])
	b.append_array(data)
	_ws.send(b, WebSocketPeer.WRITE_MODE_BINARY)

func send_all(type: int, data: PackedByteArray = PackedByteArray()) -> void:
	send(0, type, data)

func send_host(type: int, data: PackedByteArray = PackedByteArray()) -> void:
	send(host_id, type, data)

func _open(hello: Dictionary) -> void:
	if mode != OFF:
		leave()
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 20
	_ws.max_queued_packets = 4096
	var err := _ws.connect_to_url(url)
	if err != OK:
		_reset("could not reach the server (%d)" % err)
		return
	_want = hello
	mode = CONNECTING
	_connect_t = 0.0
	_set_status("connecting… (the server may take ~1 min to wake up)")

func _set_status(t: String) -> void:
	status = t
	state_changed.emit(t)

func _reset(reason: String) -> void:
	var was := mode
	mode = OFF
	is_host = false
	my_id = 0
	host_id = 0
	room = ""
	peers.clear()
	_ws = null
	_set_status(reason)
	if was != OFF:
		closed.emit(reason)

func _process(delta: float) -> void:
	if _ws == null:
		return
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_CLOSED:
		var why := "disconnected"
		if mode == CONNECTING:
			why = "could not connect to the server"
		_reset(why)
		return
	if st == WebSocketPeer.STATE_CONNECTING:
		_connect_t += delta
		if _connect_t > 90.0:
			_ws.close()
			_reset("server did not answer")
		return
	if st == WebSocketPeer.STATE_OPEN and not _want.is_empty():
		_ws.send_text(JSON.stringify(_want))
		_want = {}
	while _ws and _ws.get_available_packet_count() > 0:
		var pkt := _ws.get_packet()
		if _ws.was_string_packet():
			_on_text(pkt.get_string_from_utf8())
		elif pkt.size() >= 2:
			packet.emit(pkt[0], pkt[1], pkt.slice(2))

func _on_text(t: String) -> void:
	var m = JSON.parse_string(t)
	if typeof(m) != TYPE_DICTIONARY:
		return
	match String(m.get("op", "")):
		"welcome":
			mode = IN_ROOM
			my_id = int(m.id)
			host_id = int(m.host)
			is_host = my_id == host_id
			room = String(m.room)
			peers.clear()
			for p in m.peers:
				peers[int(p.id)] = String(p.name)
			_set_status(("hosting room %s" if is_host else "joined room %s") % room)
			joined.emit(room, my_id, host_id)
			for id in peers:
				if id != my_id:
					peer_joined.emit(id, peers[id])
		"peer_join":
			peers[int(m.id)] = String(m.name)
			peer_joined.emit(int(m.id), String(m.name))
			_set_status("%s · %d player(s)" % [room, peers.size()])
		"peer_left":
			peers.erase(int(m.id))
			peer_left.emit(int(m.id))
			_set_status("%s · %d player(s)" % [room, peers.size()])
		"room_closed":
			if _ws:
				_ws.close()
			_reset("the host left - room closed")
		"error":
			if _ws:
				_ws.close()
			_reset(String(m.get("msg", "error")))
