extends Node

# The client session. It connects to a BlockMove server, keeps the copy of the
# game state the server sends it, and passes this machine's orders and edits
# up to the server. The Game Master is a client like any other; the server
# holds the authority.
#
# When a game is played on one PC ("solo") the server runs inside this process
# instead, and this is the Game Master's own view of the one shared state.

const Defs = preload("res://scripts/defs.gd")
const TerrainImport = preload("res://scripts/terrain_import.gd")
const TerrainImportMap = preload("res://scripts/terrain_import_map.gd")

const CHUNK := 48000
# How many terrain areas go up in one message. Several hundred polygons in a
# single RPC is more than a packet will hold.
const ZONE_CHUNK := 60

signal state_changed
signal map_changed
signal timeline_started(tl: Dictionary)
signal session_started
signal session_ended(reason: String)
signal peers_changed
signal unit_added(uid: int)
signal zone_added(zid: int)
signal notice(text: String)

var role := ""
var my_name := "Player"
var state: Dictionary = Defs.new_state()
var rev := 0
var map_bytes := PackedByteArray()
var map_ext := ""
var map_texture: Texture2D = null
var peer_list: Array = []
var port := Defs.PORT
var server_addr := ""

var _solo := false
var _want_role := "spectator"
var _gm_password := ""
var _rx := {}
var _join_addr := ""
var _joining := false
var _join_timer: Timer


func _ready() -> void:
	if Defs.server_mode():
		return
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _exit_tree() -> void:
	_stop_joining()


# ---------------------------------------------------------------- session

# Dials a server and, once the link is up, asks to join it. Returns an error
# to show, or "" when the attempt is under way.
func connect_to(addr: String, p_port: int, pname: String, want: String, password: String) -> String:
	if role != "":
		return "Already in a game."
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(addr, p_port)
	if err != OK:
		return "Could not start a connection to %s:%d." % [addr, p_port]
	multiplayer.multiplayer_peer = peer
	port = p_port
	server_addr = addr
	my_name = pname
	_want_role = want
	_gm_password = password
	_join_addr = "%s:%d" % [addr, p_port]
	_joining = true
	if _join_timer == null:
		_join_timer = Timer.new()
		_join_timer.one_shot = true
		add_child(_join_timer)
		_join_timer.timeout.connect(_on_join_timeout)
	# ENet can sit on an unreachable address for half a minute without a word,
	# so give up sooner and say so.
	_join_timer.start(12.0)
	return ""


# Runs a server inside this window, as the one Game Master, for a game on one
# PC. There is no network involved: the client and the server share the state.
func start_solo(pname: String) -> String:
	if role != "":
		return "Already in a game."
	var err := Server.start_local(pname)
	if err != "":
		return err
	_solo = true
	role = "gm"
	my_name = pname
	state = Server.state
	map_bytes = Server.map_bytes
	map_ext = Server.map_ext
	_decode_map()
	rev += 1
	session_started.emit()
	return ""


func leave() -> void:
	_stop_joining()
	if _solo:
		_solo = false
		Server.stop()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	role = ""
	peer_list = []
	server_addr = ""
	map_texture = null


func is_gm() -> bool:
	return role == "gm"


func is_solo() -> bool:
	return _solo


func _stop_joining() -> void:
	_joining = false
	if _join_timer != null:
		_join_timer.stop()


func _on_connected() -> void:
	_stop_joining()
	Server.rpc_id(1, "c_hello", my_name, _want_role, _gm_password)


func _on_connection_failed() -> void:
	_stop_joining()
	leave()
	session_ended.emit("Could not reach the server at %s. Check the address and that the server is running." % _join_addr)


func _on_server_disconnected() -> void:
	# A refusal also closes the link; its own message has already been shown.
	if role == "" and not _joining:
		return
	leave()
	session_ended.emit("The server closed the game.")


func _on_join_timeout() -> void:
	if not _joining:
		return
	leave()
	session_ended.emit("No answer from %s after 12 seconds. Check the address, that the server is running, and that its port is open." % _join_addr)


# ------------------------------------------------------------ server talk
#
# Messages from the server, and the local versions of the same thing for a
# game played on one PC.

@rpc("authority", "call_remote", "reliable")
func s_hello_ok(r: String) -> void:
	_srv_hello_ok(r)


@rpc("authority", "call_remote", "reliable")
func s_refused(reason: String) -> void:
	leave()
	session_ended.emit(reason)


@rpc("authority", "call_remote", "reliable")
func s_state(st: Dictionary) -> void:
	_srv_state(st)


@rpc("authority", "call_remote", "reliable")
func s_peers(list: Array) -> void:
	_srv_peers(list)


@rpc("authority", "call_remote", "reliable")
func s_timeline(tl: Dictionary) -> void:
	_srv_timeline(tl)


@rpc("authority", "call_remote", "reliable")
func s_map_begin(ext: String) -> void:
	_rx = {"ext": ext, "buf": PackedByteArray()}


@rpc("authority", "call_remote", "reliable")
func s_map_chunk(bytes: PackedByteArray) -> void:
	if _rx.is_empty():
		return
	var buf: PackedByteArray = _rx["buf"]
	buf.append_array(bytes)
	_rx["buf"] = buf


@rpc("authority", "call_remote", "reliable")
func s_map_end() -> void:
	if _rx.is_empty():
		return
	_srv_map(_rx["ext"], _rx["buf"])
	_rx = {}


@rpc("authority", "call_remote", "reliable")
func s_unit_added(uid: int) -> void:
	_srv_unit_added(uid)


@rpc("authority", "call_remote", "reliable")
func s_zone_added(zid: int) -> void:
	_srv_zone_added(zid)


@rpc("authority", "call_remote", "reliable")
func s_notice(text: String) -> void:
	_srv_notice(text)


func _srv_hello_ok(r: String) -> void:
	role = r
	rev += 1
	session_started.emit()


func _srv_state(st: Dictionary) -> void:
	state = st
	rev += 1
	state_changed.emit()


func _srv_peers(list: Array) -> void:
	peer_list = list
	peers_changed.emit()


func _srv_timeline(tl: Dictionary) -> void:
	timeline_started.emit(tl)


func _srv_map(ext: String, bytes: PackedByteArray) -> void:
	map_ext = ext
	map_bytes = bytes
	_decode_map()
	map_changed.emit()


func _srv_unit_added(uid: int) -> void:
	unit_added.emit(uid)


func _srv_zone_added(zid: int) -> void:
	zone_added.emit(zid)


func _srv_notice(text: String) -> void:
	notice.emit(text)


# -------------------------------------------------------------- commands

func set_orders(uid: int, o: Dictionary) -> void:
	if not can_control(uid):
		return
	if _solo:
		Server.set_orders(1, uid, o)
	elif role != "":
		Server.rpc_id(1, "c_set_orders", uid, o)


# Changes a block's formation. A player may do this to their own blocks.
func set_formation(uid: int, f: String) -> void:
	if not (f in ["line", "square", "wedge"]):
		return
	if _solo:
		Server.set_formation(1, uid, f)
	elif role != "":
		Server.rpc_id(1, "c_set_formation", uid, f)


func toggle_group(ids: Array) -> void:
	if _solo:
		Server.toggle_group(1, ids)
	elif role != "":
		Server.rpc_id(1, "c_toggle_group", ids)


func toggle_weld(ids: Array) -> void:
	if _solo:
		Server.toggle_weld(1, ids)
	elif role != "":
		Server.rpc_id(1, "c_toggle_weld", ids)


func set_lock(team: String, on: bool) -> void:
	if _solo:
		Server.set_lock(1, team, on)
	elif role != "":
		Server.rpc_id(1, "c_set_lock", team, on)


# ------------------------------------------------------------ GM editing

func gm_set_unit_field(uid: int, key: String, value: Variant) -> void:
	if role != "gm" or not state["units"].has(uid):
		return
	if _solo:
		Server.set_unit_field(1, uid, key, value)
		return
	# Apply at once so the form does not flicker; the server's copy follows.
	var u: Dictionary = state["units"][uid]
	if u.has(key) and key != "id":
		Defs.apply_unit_field(u, key, value)
		touch()
	Server.rpc_id(1, "c_gm_unit_field", uid, key, value)


func gm_set_zone_field(zid: int, key: String, value: Variant) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_zone_field(1, zid, key, value)
		return
	var z := find_zone(zid)
	if not z.is_empty() and z.has(key) and key != "id" and key != "poly":
		z[key] = value
		touch()
	Server.rpc_id(1, "c_gm_zone_field", zid, key, value)


func gm_set_map_width(v: float) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_map_width(1, v)
		return
	state["map"]["width_mu"] = maxf(v, 1.0)
	touch()
	Server.rpc_id(1, "c_gm_map_width", v)


func gm_set_spot(v: float) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_spot(1, v)
		return
	state["map"]["spot_mu"] = maxf(v, 0.0)
	touch()
	Server.rpc_id(1, "c_gm_spot", v)


func gm_set_auto_resolve(on: bool) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_auto_resolve(1, on)
		return
	state["auto_resolve"] = on
	touch()
	Server.rpc_id(1, "c_gm_auto_resolve", on)


# The Game Master allies two sides, or breaks them apart again. Applied here
# at once so the tick responds immediately; the server's copy follows.
func gm_set_ally(a: String, b: String, on: bool) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_ally(1, a, b, on)
		return
	var allies: Array = state.get("allies", [])
	var had := -1
	for i in allies.size():
		var pair: Array = allies[i]
		if pair.size() == 2 and ((pair[0] == a and pair[1] == b) or (pair[0] == b and pair[1] == a)):
			had = i
	if on and had < 0:
		allies.append([a, b])
	elif not on and had >= 0:
		allies.remove_at(had)
	touch()
	Server.rpc_id(1, "c_gm_set_ally", a, b, on)


# Places blocks the Game Master has dragged about.
func gm_place_units(poses: Array) -> void:
	if role != "gm":
		return
	if _solo:
		Server.place_units(1, poses)
	else:
		Server.rpc_id(1, "c_gm_place_units", poses)


func add_unit(team: String, pos: Vector2) -> int:
	if role != "gm":
		return -1
	if _solo:
		return Server.add_unit(1, team, pos)
	Server.rpc_id(1, "c_gm_add_unit", team, pos)
	return -1


func duplicate_unit(uid: int) -> int:
	if role != "gm":
		return -1
	if _solo:
		return Server.duplicate_unit(1, uid)
	Server.rpc_id(1, "c_gm_duplicate_unit", uid)
	return -1


func delete_unit(uid: int) -> void:
	if role != "gm":
		return
	if _solo:
		Server.delete_unit(1, uid)
	else:
		Server.rpc_id(1, "c_gm_delete_unit", uid)


func add_zone(type: String, poly: PackedVector2Array) -> int:
	if role != "gm":
		return -1
	if _solo:
		return Server.add_zone(1, type, poly)
	Server.rpc_id(1, "c_gm_add_zone", type, poly)
	return -1


func delete_zone(zid: int) -> void:
	if role != "gm":
		return
	if _solo:
		Server.delete_zone(1, zid)
	else:
		Server.rpc_id(1, "c_gm_delete_zone", zid)


func delete_zones(ids: Array) -> void:
	if role != "gm":
		return
	if _solo:
		Server.delete_zones(1, ids)
	else:
		Server.rpc_id(1, "c_gm_delete_zones", ids)


# Combines several selected areas into the main one (the first in the list).
func merge_zones(ids: Array) -> void:
	if role != "gm":
		return
	if _solo:
		Server.merge_zones(1, ids)
	else:
		Server.rpc_id(1, "c_gm_merge_zones", ids)


func erase_zones(shape: PackedVector2Array) -> void:
	if role != "gm":
		return
	if _solo:
		Server.erase_zones(1, shape)
	else:
		Server.rpc_id(1, "c_gm_erase_zones", shape)


func load_demo() -> void:
	if role != "gm":
		return
	if _solo:
		Server.load_demo(1)
	else:
		Server.rpc_id(1, "c_gm_demo")


# ------------------------------------------------------------ turn engine

func resolve_turn() -> void:
	if role != "gm":
		return
	if _solo:
		Server.resolve_turn(1)
	else:
		Server.rpc_id(1, "c_gm_resolve")


func abort_to_plot() -> void:
	if role != "gm":
		return
	if _solo:
		Server.abort_to_plot(1)
	else:
		Server.rpc_id(1, "c_gm_abort")


func apply_missile(rows: Array) -> void:
	if role != "gm":
		return
	if _solo:
		Server.apply_missile(1, rows)
	else:
		Server.rpc_id(1, "c_gm_missile", rows)


func apply_melee(d: Dictionary) -> void:
	if role != "gm":
		return
	if _solo:
		Server.apply_melee(1, d)
	else:
		Server.rpc_id(1, "c_gm_melee", d)


func apply_recovery(rows: Array) -> void:
	if role != "gm":
		return
	if _solo:
		Server.apply_recovery(1, rows)
	else:
		Server.rpc_id(1, "c_gm_recovery", rows)


# The Game Master's ruling on a wedge breaking through, made mid-movement.
func apply_breakthrough(d: Dictionary) -> void:
	if role != "gm":
		return
	if _solo:
		Server.apply_breakthrough(1, d)
	else:
		Server.rpc_id(1, "c_gm_breakthrough", d)


# Marks local state as changed without telling the server, for live drags.
func touch() -> void:
	rev += 1
	state_changed.emit()


# Kept for the development checks: the server commits, not the client.
func commit() -> void:
	if _solo:
		Server.commit()


# ------------------------------------------------------------------ reads

func get_orders(uid: int) -> Dictionary:
	var all: Dictionary = state["orders"]
	if all.has(uid):
		return all[uid]
	return {"steps": [], "fire": {"mode": "none"}}


func can_control(uid: int) -> bool:
	if state["phase"] != "plot" or not state["units"].has(uid):
		return false
	if Defs.is_routing(state["units"][uid]):
		return false
	if role == "gm":
		return true
	var team: String = state["units"][uid]["team"]
	return role == team and not state["locked"][team]


func group_members(uid: int) -> Array:
	for g: Array in state["groups"]:
		if uid in g:
			return g
	return []


func weld_members(uid: int) -> Array:
	for w: Array in state["welds"]:
		if uid in w:
			return w
	return []


func find_zone(zid: int) -> Dictionary:
	for z: Dictionary in state["zones"]:
		if z["id"] == zid:
			return z
	return {}


# -------------------------------------------------------------------- map

func _decode_map() -> bool:
	map_texture = null
	if map_bytes.is_empty():
		return true
	var img := Image.new()
	var order: Array = ["png", "jpg", "webp", "bmp"]
	var first := "jpg" if map_ext == "jpeg" else map_ext
	if first in order:
		order.erase(first)
		order.push_front(first)
	for ext: String in order:
		var err := ERR_FILE_UNRECOGNIZED
		match ext:
			"png": err = img.load_png_from_buffer(map_bytes)
			"jpg": err = img.load_jpg_from_buffer(map_bytes)
			"webp": err = img.load_webp_from_buffer(map_bytes)
			"bmp": err = img.load_bmp_from_buffer(map_bytes)
		if err == OK and not img.is_empty():
			map_texture = ImageTexture.create_from_image(img)
			return true
	return false


# True when the bytes are an image the game can read, whatever the extension
# claims.
static func _is_image(bytes: PackedByteArray, ext: String) -> bool:
	var img := Image.new()
	var order: Array = ["png", "jpg", "webp", "bmp"]
	var first := "jpg" if ext == "jpeg" else ext
	if first in order:
		order.erase(first)
		order.push_front(first)
	for e: String in order:
		var err := ERR_FILE_UNRECOGNIZED
		match e:
			"png": err = img.load_png_from_buffer(bytes)
			"jpg": err = img.load_jpg_from_buffer(bytes)
			"webp": err = img.load_webp_from_buffer(bytes)
			"bmp": err = img.load_bmp_from_buffer(bytes)
		if err == OK and not img.is_empty():
			return true
	return false


# Sends a file the Game Master chose up to the server, in chunks the network
# can carry.
func _upload(kind: String, ext: String, bytes: PackedByteArray) -> void:
	Server.rpc_id(1, "c_gm_file_begin", kind, ext)
	var off := 0
	while off < bytes.size():
		var n := mini(CHUNK, bytes.size() - off)
		Server.rpc_id(1, "c_gm_file_chunk", bytes.slice(off, off + n))
		off += n
	Server.rpc_id(1, "c_gm_file_end")


func load_map_image(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can change the map. You are joined as %s." % Defs.role_name(role)
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not read that file."
	var ext := path.get_extension().to_lower()
	if not _is_image(bytes, ext):
		return "That file is not a PNG, JPG, WebP or BMP image."
	if _solo:
		var err := Server.load_map_bytes(bytes, ext)
		return err if err != "" else "Map loaded."
	# A map is drawn at screen size, so a huge one is trimmed and re-encoded
	# before it goes over the wire: tens of megabytes is minutes on a home
	# connection, and looks for all the world like a hang. A local game keeps
	# the picture at full size, since nothing has to carry it.
	var shrunk := _shrink_map(bytes, ext)
	bytes = shrunk["bytes"]
	ext = shrunk["ext"]
	_upload("map", ext, bytes)
	return "Sending %s to the server (was %s)..." % [_size_text(bytes.size()), _size_text(FileAccess.get_file_as_bytes(path).size())]


# A map is drawn at screen size, so a huge one is trimmed and re-encoded before
# it is sent anywhere. A 4096 pixel painting is tens of megabytes, which is
# minutes over a home connection and would look for all the world like a hang;
# the same picture at 2048 is a couple of megabytes.
const MAP_MAX := 2048


static func _load_image_into(img: Image, bytes: PackedByteArray, ext: String) -> bool:
	var order: Array = ["png", "jpg", "webp", "bmp"]
	var first := "jpg" if ext == "jpeg" else ext
	if first in order:
		order.erase(first)
		order.push_front(first)
	for e: String in order:
		var err := ERR_FILE_UNRECOGNIZED
		match e:
			"png": err = img.load_png_from_buffer(bytes)
			"jpg": err = img.load_jpg_from_buffer(bytes)
			"webp": err = img.load_webp_from_buffer(bytes)
			"bmp": err = img.load_bmp_from_buffer(bytes)
		if err == OK and not img.is_empty():
			return true
	return false


static func _size_text(n: int) -> String:
	if n >= 1048576:
		return "%.1f MB" % (float(n) / 1048576.0)
	return "%d KB" % maxi(1, n / 1024)


static func _shrink_map(bytes: PackedByteArray, ext: String) -> Dictionary:
	var img := Image.new()
	if not _load_image_into(img, bytes, ext):
		return {"bytes": bytes, "ext": ext}
	var w := img.get_width()
	var h := img.get_height()
	if maxi(w, h) <= MAP_MAX:
		return {"bytes": bytes, "ext": ext}
	var f := float(MAP_MAX) / float(maxi(w, h))
	img.resize(maxi(1, int(round(w * f))), maxi(1, int(round(h * f))), Image.INTERPOLATE_LANCZOS)
	var out := img.save_webp_to_buffer(true, 0.9)
	if out.is_empty():
		return {"bytes": bytes, "ext": ext}
	return {"bytes": out, "ext": "webp"}


# Reads a colour-coded marker image and adds the terrain zones it describes.
func load_terrain_markers(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can add terrain. You are joined as %s." % Defs.role_name(role)
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not read that file."
	var img := Image.new()
	var ext := path.get_extension().to_lower()
	var err := ERR_FILE_UNRECOGNIZED
	match ext:
		"png": err = img.load_png_from_buffer(bytes)
		"jpg", "jpeg": err = img.load_jpg_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
		"bmp": err = img.load_bmp_from_buffer(bytes)
	if err != OK or img.is_empty():
		return "That file is not a PNG, JPG, WebP or BMP image."
	var mp: Dictionary = state["map"]
	var res := TerrainImport.build(img, Vector2(float(mp["w"]), float(mp["h"])))
	if res.has("error"):
		return res["error"]
	var counts: Dictionary = res["counts"]
	var parts: Array = []
	for t: String in counts:
		parts.append("%d %s" % [int(counts[t]), Defs.ZONE_NAMES[t]])
	var added: int = res["zones"].size()
	_send_zones(res["zones"], counts)
	if added == 0:
		return "No terrain markers found in that image. Paint the zones in the marker colours."
	return "Added %d terrain zones: %s" % [added, ", ".join(parts)]


# Reads a standard Block Move map and works the terrain out of the art.
func load_terrain_from_map(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can add terrain. You are joined as %s." % Defs.role_name(role)
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not read that file."
	var img := Image.new()
	var ext := path.get_extension().to_lower()
	var err := ERR_FILE_UNRECOGNIZED
	match ext:
		"png": err = img.load_png_from_buffer(bytes)
		"jpg", "jpeg": err = img.load_jpg_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
		"bmp": err = img.load_bmp_from_buffer(bytes)
	if err != OK or img.is_empty():
		return "That file is not a PNG, JPG, WebP or BMP image."
	var mp: Dictionary = state["map"]
	var res := TerrainImportMap.build(img, Vector2(float(mp["w"]), float(mp["h"])))
	if res.has("error"):
		return res["error"]
	var counts: Dictionary = res["counts"]
	var parts: Array = []
	for t: String in counts:
		parts.append("%d %s" % [int(counts[t]), Defs.ZONE_NAMES[t]])
	var added: int = res["zones"].size()
	_send_zones(res["zones"], counts)
	if added == 0:
		return "No terrain could be read out of that map."
	return "Read %d areas out of the map: %s" % [added, ", ".join(parts)]


# The areas go up in batches. One RPC carrying several hundred polygons is more
# than a packet will hold, and it would be dropped without a word.
func _send_zones(zones: Array, counts: Dictionary) -> void:
	if _solo:
		Server.marker_zones(1, zones, counts, true)
		return
	if zones.is_empty():
		Server.rpc_id(1, "c_gm_marker_zones", [], counts, true)
		return
	var off := 0
	while off < zones.size():
		var n := mini(ZONE_CHUNK, zones.size() - off)
		Server.rpc_id(1, "c_gm_marker_zones", zones.slice(off, off + n), counts, off + n >= zones.size())
		off += n


# --------------------------------------------------------- save and load

# The Game Master's own copy of the state is complete, so saving a scenario
# writes it out here, on the machine that asked.
func save_scenario(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can save a scenario."
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return "Could not write to that location."
	f.store_var({"magic": "BlockMove", "version": 1, "state": state, "map_bytes": map_bytes, "map_ext": map_ext})
	f.close()
	return ""


# Loading one reads the file here and sends it to the server, so every client
# gets the same scenario.
func load_scenario(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can load a scenario."
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not open that file."
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var d: Variant = buf.get_var()
	if not (d is Dictionary) or d.get("magic") != "BlockMove" or not (d.get("state") is Dictionary):
		return "That is not a BlockMove scenario file."
	if _solo:
		var err := Server.load_scenario_bytes(bytes)
		return err if err != "" else "Scenario loaded."
	_upload("scenario", "", bytes)
	return ""
