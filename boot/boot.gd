extends Node3D
## Bootstrap: lives inside the APK and never changes.
## Checks GitHub for a newer game patch (game.pck), downloads + verifies it,
## mounts it over the built-in files, then starts the game.

const MANIFEST_URL := "https://github.com/Cooliguy/remington-vr/releases/latest/download/manifest.json"
const PATCH_PATH := "user://game.pck"
const PATCH_TMP := "user://game_download.pck"
const PATCH_VERSION_PATH := "user://patch_version.txt"
const MAIN_SCENE := "res://game/main.tscn"
const MANIFEST_TIMEOUT := 8.0

var _label: Label3D
var _http: HTTPRequest
var _bundled_version := 0
var _manifest := {}

func _ready() -> void:
	_setup_xr()
	_build_loading_view()
	_bundled_version = _read_int("res://boot/bundled_version.txt")
	var manifest_url := MANIFEST_URL
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--manifest="):
			manifest_url = arg.trim_prefix("--manifest=")
		if arg == "--offline":
			manifest_url = ""
	_http = HTTPRequest.new()
	_http.timeout = MANIFEST_TIMEOUT
	_http.max_redirects = 10
	add_child(_http)
	if manifest_url.is_empty():
		_start_game("offline")
		return
	_status("Checking for updates...")
	_http.request_completed.connect(_on_manifest, CONNECT_ONE_SHOT)
	if _http.request(manifest_url) != OK:
		_start_game("no network")

func _setup_xr() -> void:
	var xr := XRServer.find_interface("OpenXR")
	if xr and xr.is_initialized():
		get_viewport().use_xr = true
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)

func _build_loading_view() -> void:
	var origin := XROrigin3D.new()
	add_child(origin)
	var cam := XRCamera3D.new()
	cam.position = Vector3(0, 1.7, 0)
	origin.add_child(cam)
	_label = Label3D.new()
	_label.position = Vector3(0, 1.6, -1.5)
	_label.font_size = 48
	_label.pixel_size = 0.002
	_label.modulate = Color(0.95, 0.95, 0.95)
	_label.outline_size = 8
	add_child(_label)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.05, 0.05, 0.06)
	add_child(env)

func _status(t: String) -> void:
	_label.text = "REMINGTON VR\n" + t
	print("[boot] ", t)

func _on_manifest(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_start_game("update check failed (%d/%d)" % [result, code])
		return
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if typeof(parsed) != TYPE_DICTIONARY or not parsed.has("version") or not parsed.has("pck_url"):
		_start_game("bad manifest")
		return
	_manifest = parsed
	# PC builds use their own patch (PC texture formats)
	if OS.get_name() != "Android" and parsed.has("pc_pck_url"):
		_manifest["pck_url"] = parsed["pc_pck_url"]
		_manifest["sha256"] = parsed.get("pc_sha256", "")
	elif OS.get_name() != "Android":
		_start_game("no PC patch in this release")
		return
	var remote := int(parsed["version"])
	var cached := _cached_version()
	if remote <= max(cached, _bundled_version):
		_start_game("up to date")
		return
	_status("Downloading update %d..." % remote)
	_http.timeout = 0.0
	_http.download_file = PATCH_TMP
	_http.request_completed.connect(_on_pck, CONNECT_ONE_SHOT)
	if _http.request(String(_manifest["pck_url"])) != OK:
		_start_game("download failed")

func _process(_d: float) -> void:
	if _http and not _http.download_file.is_empty() and _http.get_body_size() > 0:
		var pct: float = 100.0 * _http.get_downloaded_bytes() / max(1, _http.get_body_size())
		_label.text = "REMINGTON VR\nDownloading update %d...  %d%%" % [int(_manifest.get("version", 0)), int(pct)]

func _on_pck(result: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
	_http.download_file = ""
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_start_game("download failed (%d/%d)" % [result, code])
		return
	var want := String(_manifest.get("sha256", "")).to_lower()
	var got := FileAccess.get_sha256(PATCH_TMP)
	if not want.is_empty() and want != got:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATCH_TMP))
		_start_game("download corrupted")
		return
	var dir := DirAccess.open("user://")
	if dir.file_exists("game.pck"):
		dir.remove("game.pck")
	dir.rename("game_download.pck", "game.pck")
	var f := FileAccess.open(PATCH_VERSION_PATH, FileAccess.WRITE)
	f.store_string(str(int(_manifest["version"])))
	f.close()
	_start_game("updated to %d" % int(_manifest["version"]))

func _cached_version() -> int:
	if not FileAccess.file_exists(PATCH_PATH):
		return 0
	return _read_int(PATCH_VERSION_PATH)

func _read_int(path: String) -> int:
	if not FileAccess.file_exists(path):
		return 0
	return FileAccess.get_file_as_string(path).strip_edges().to_int()

func _start_game(reason: String) -> void:
	var cached := _cached_version()
	var version := _bundled_version
	if cached > _bundled_version:
		if ProjectSettings.load_resource_pack(PATCH_PATH, true):
			version = cached
		else:
			reason += ", patch failed to load"
	Engine.set_meta("patch_version", version)
	Engine.set_meta("boot_reason", reason)
	_status("Starting (%s)  v%d" % [reason, version])
	await get_tree().process_frame
	get_tree().change_scene_to_file(MAIN_SCENE)
