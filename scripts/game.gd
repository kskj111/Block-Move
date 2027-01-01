extends Node

# The client session. It connects to a BlockMove server, keeps the copy of the
# game state the server sends it, and passes this machine's orders and edits
# up to the server. The Game Master is a client like any other; the server
# holds the authority.
#
# When a game is played on one PC ("solo") the server runs inside this process
# instead, and this is the Game Master's own view of the one shared state.

const ScenarioManager = preload("res://scripts/server/scenario_manager.gd")
const Defs = preload("res://scripts/defs.gd")
const TerrainImport = preload("res://scripts/terrain_import.gd")
const TerrainImportMap = preload("res://scripts/terrain_import_map.gd")

const Sync = preload("res://scripts/net_sync.gd")
var _baseline := {}
var _ticket := ""
var _map_key := ""
var _retry := 0
var _generation := 0
var _revision := 0
var _resyncing := false
var _field_edits := []
var _pending_profiles := []
const LEGACY_STATS_NOTICE := "Older server uses legacy unit stats. Update the host for full template support."
var _order_times := {}
var _net_stats := false

const CHUNK := 48000
const MAX_DOWNLOAD := 64 * 1024 * 1024
# How many terrain areas go up in one message. Several hundred polygons in a
# single RPC is more than a packet will hold.
const ZONE_CHUNK := 60

signal state_changed
signal transfer_changed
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
var _uploading := {}
var _tl_rx := PackedByteArray()
var _join_addr := ""
var _joining := false
var _join_timer: Timer
var _order_serial := 0
var _pending_order_edits := {}


func _ready() -> void:
	_net_stats = Defs.parse_args().has("net-stats")
	if _net_stats:
		var stats := Timer.new()
		stats.ignore_time_scale = true
		add_child(stats)
		stats.timeout.connect(_report_network)
		stats.start(1.0)
	if Defs.server_mode():
		return
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _report_network() -> void:
	var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	var host := peer.host
	var sent := host.pop_statistic(ENetConnection.HOST_TOTAL_SENT_DATA)
	var received := host.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_DATA)
	if sent + received > 0:
		print("NET bytes/s sent=", sent, " received=", received)


func _exit_tree() -> void:
	if _terrain_task!=-1:
		WorkerThreadPool.wait_for_task_completion(_terrain_task)
		_terrain_task = -1
	_stop_joining()


# ---------------------------------------------------------------- session

# Dials a server and, once the link is up, asks to join it. Returns an error
# to show, or "" when the attempt is under way.
func connect_to(addr: String, p_port: int, pname: String, want: String, password: String, retry := false) -> String:
	if role != "":
		return "Already in a game."
	if _joining:
		return "Already connecting to %s." % _join_addr
	if not retry:
		_cancel_retry()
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
		_join_timer.ignore_time_scale = true
		add_child(_join_timer)
		_join_timer.timeout.connect(_on_join_timeout)
	# ENet can sit on an unreachable address for half a minute without a word,
	# so give up sooner and say so.
	_join_timer.start(12.0)
	return ""


# Runs a server inside this window, as the one Game Master, for a game on one
# PC. There is no network involved: the client and the server share the state.
func start_solo(pname: String, rank_demo := false) -> String:
	if role != "":
		return "Already in a game."
	_cancel_retry()
	var err := Server.start_local(pname,rank_demo)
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


func _cancel_retry() -> void:
	_generation += 1
	_retry = 0
	_ticket = ""
	_gm_password = ""
	_map_key = ""
	map_bytes = PackedByteArray()
	map_ext = ""
	map_texture = null


func leave(retrying := false) -> void:
	if not retrying:
		_cancel_retry()
	_baseline = {}
	_pending_profiles.clear()
	_revision = 0
	_resyncing = false
	_order_times.clear()
	_field_edits.clear()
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
	_rx = {}
	_uploading = {}
	_tl_rx = PackedByteArray()
	_pending_order_edits.clear()
	state = Defs.new_state()


func is_gm() -> bool:
	return role == "gm"


func is_solo() -> bool:
	return _solo


func _stop_joining() -> void:
	_joining = false
	if _join_timer != null:
		_join_timer.stop()


func _on_connected() -> void:
	if not _joining: return
	# ENet may have used most of the dial timeout. Give the server a
	# separate window for the application handshake.
	_join_timer.start(12.0)
	if _net_stats: print("NET connected to ",_join_addr,", requesting role")
	var err := Server.rpc_id(1, "c_hello", my_name, _want_role, _gm_password, _ticket, _map_key)
	if err!=OK:
		leave()
		session_ended.emit("Could not send the join request to %s. %s" % [_join_addr,error_string(err)])


func _try_reconnect() -> void:
	var addr := server_addr
	var generation := _generation
	leave(true)
	_retry += 1
	session_ended.emit("Connection lost. Reconnecting to %s (attempt %d of 3)..." % [_join_addr, _retry])
	await get_tree().create_timer(float(_retry), true, false, true).timeout
	if generation != _generation:
		return
	if connect_to(addr, port, my_name, _want_role, _gm_password, true) != "":
		server_addr = addr
		_on_connection_failed()


func _on_connection_failed() -> void:
	if _retry > 0 and _retry < 3:
		_try_reconnect()
		return
	_stop_joining()
	leave()
	session_ended.emit("Could not reach the server at %s. Check the address and that the server is running." % _join_addr)


func _on_server_disconnected() -> void:
	# A refusal also closes the link; its own message has already been shown.
	if role == "" and not _joining:
		return
	if _ticket != "" and _retry < 3:
		_try_reconnect()
		return
	leave()
	session_ended.emit("The server closed the game.")


func _on_join_timeout() -> void:
	if not _joining:
		return
	if _retry > 0 and _retry < 3:
		_try_reconnect()
		return
	var connected := multiplayer.multiplayer_peer.get_connection_status()==MultiplayerPeer.CONNECTION_CONNECTED
	leave()
	if connected:
		session_ended.emit("Connected to %s, but the server did not acknowledge the join request within 12 seconds. Check that both builds match." % _join_addr)
	else:
		session_ended.emit("No UDP response from %s after 12 seconds. Check the server address and UDP port. A TCP-only tunnel will not work." % _join_addr)


# ------------------------------------------------------------ server talk
#
# Messages from the server, and the local versions of the same thing for a
# game played on one PC.

@rpc("authority", "call_remote", "reliable")
func s_hello_ok(r: String, ticket: String) -> void:
	_retry = 0
	_ticket = ticket
	_srv_hello_ok(r)


@rpc("authority", "call_remote", "reliable")
func s_refused(reason: String) -> void:
	leave()
	session_ended.emit(reason)


@rpc("authority", "call_remote", "reliable")
func s_state(base: int, revision: int, packet: PackedByteArray) -> void:
	if base != 0 and _resyncing:
		return
	var payload := Sync.decode(packet)
	if payload.is_empty() or (base != 0 and base != _revision):
		if not _resyncing:
			_resyncing = true
			Server.rpc_id(1, "c_resync")
		return
	_resyncing = false
	_revision = revision
	_baseline = payload if base == 0 else Sync.patched(_baseline, payload)
	_srv_state(_baseline.duplicate(false))
	if _net_stats:
		print("NET received revision=", revision, " bytes=", packet.size())


@rpc("authority", "call_remote", "reliable")
func s_order_batch(serial: int) -> void:
	if _order_times.has(serial):
		print("NET order ack_ms=", Time.get_ticks_msec() - _order_times[serial])
		_order_times.erase(serial)
	if _pending_order_edits.erase(serial):
		touch()


@rpc("authority", "call_remote", "reliable")
func s_peers(list: Array) -> void:
	_srv_peers(list)


@rpc("authority", "call_remote", "reliable")
func s_timeline(packet: PackedByteArray) -> void:
	var tl := Sync.decode(packet)
	if not tl.is_empty():
		_srv_timeline(tl)


@rpc("authority", "call_remote", "reliable")
func s_tl_begin() -> void:
	_tl_rx = PackedByteArray()


@rpc("authority", "call_remote", "reliable")
func s_tl_chunk(bytes: PackedByteArray) -> void:
	if _tl_rx.size() + bytes.size() > MAX_DOWNLOAD:
		_tl_rx = PackedByteArray()
		return
	_tl_rx.append_array(bytes)


@rpc("authority", "call_remote", "reliable")
func s_tl_end() -> void:
	if _tl_rx.is_empty():
		return
	var tl := Sync.decode(_tl_rx)
	_tl_rx = PackedByteArray()
	if not tl.is_empty():
		_srv_timeline(tl)


@rpc("authority", "call_remote", "reliable")
func s_playback_probe(stamp: int) -> void:
	Server.rpc_id(1,"c_playback_received",stamp)


@rpc("authority", "call_remote", "reliable")
func s_cached_map() -> void:
	map_changed.emit()


@rpc("authority", "call_remote", "reliable")
func s_map_begin(ext: String, size: int, serial: int) -> void:
	_rx = {"ext": ext, "buf": PackedByteArray(), "size": size, "serial": serial}
	transfer_changed.emit()


@rpc("authority", "call_remote", "reliable")
func s_map_chunk(bytes: PackedByteArray) -> void:
	if _rx.is_empty():
		return
	var buf: PackedByteArray = _rx["buf"]
	if buf.size() + bytes.size() > MAX_DOWNLOAD:
		_rx = {}
		return
	buf.append_array(bytes)
	_rx["buf"] = buf
	if buf.size() < _rx["size"] and buf.size() % Defs.FILE_WINDOW == 0:
		Server.rpc_id(1, "c_map_received", _rx["serial"], buf.size())
		transfer_changed.emit()


@rpc("authority", "call_remote", "reliable")
func s_map_end() -> void:
	if _rx.is_empty():
		return
	var received := _rx
	_rx = {}
	_srv_map(received["ext"], received["buf"])
	transfer_changed.emit()


@rpc("authority", "call_remote", "reliable")
func s_unit_added(uid: int) -> void:
	# On an empty legacy board the first confirmed unit reveals the host's schema.
	var unit: Dictionary = state.units.get(uid, {})
	for pending in _pending_profiles:
		if pending.team != unit.get("team") or pending.label != unit.get("name"):
			continue
		_pending_profiles.erase(pending)
		var missing := false
		for key in pending.fields:
			if not unit.has(key):
				missing = true
			elif unit[key] != pending.fields[key]:
				gm_set_unit_field(uid, key, pending.fields[key])
		if missing:
			_srv_notice.call_deferred(LEGACY_STATS_NOTICE)
		break
	_srv_unit_added(uid)


@rpc("authority", "call_remote", "reliable")
func s_zone_added(zid: int) -> void:
	_srv_zone_added(zid)


@rpc("authority", "call_remote", "reliable")
func s_notice(text: String) -> void:
	_srv_notice(text)


func _srv_hello_ok(r: String) -> void:
	_stop_joining()
	role = r
	rev += 1
	session_started.emit()


func _srv_state(st: Dictionary) -> void:
	if st["phase"] not in ["plot", "paused"] or st["phase"] != state["phase"] or st["turn"] != state["turn"] or st.get("pause_id") != state.get("pause_id"):
		_pending_order_edits.clear()
	state = st
	rev += 1
	state_changed.emit()


func _srv_peers(list: Array) -> void:
	peer_list = list
	peers_changed.emit()


func _srv_timeline(tl: Dictionary) -> void:
	timeline_started.emit(tl)


func _srv_map(ext: String, bytes: PackedByteArray) -> void:
	_map_key = "" if _solo else Sync.map_key(bytes)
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
		_command("c_set_orders", uid, o)


# Only the changed fields travel. Pending ones are overlaid on the last
# authoritative state so the preview stays put and later edits compose.
func edit_orders(edits: Dictionary) -> void:
	if edits.is_empty():
		return
	if _solo:
		Server.edit_orders(1, edits, 0)
	elif role != "":
		_order_serial += 1
		_pending_order_edits[_order_serial] = edits.duplicate(true)
		if _net_stats:
			_order_times[_order_serial] = Time.get_ticks_msec()
		var err := _command("c_edit_orders", edits, _order_serial)
		if err != OK:
			_order_times.erase(_order_serial)
			_pending_order_edits.erase(_order_serial)
			notice.emit("Could not send the order changes.")
		else:
			touch()


# Changes a block's formation. A player may do this to their own blocks.
func set_formation(uid: int, f: String) -> void:
	if f in ["line","wedge","square"]:
		plot_setting(uid,"shape_order",f)


func plot_setting(uid: int, key: String, value: Variant) -> void:
	if not can_control(uid): return
	if key not in ["shape_order","density_order"]: return
	var order := get_orders(uid)
	if order.has("charge"):
		notice.emit("Clear the charge or chase before plotting formation orders.")
		return
	var u: Dictionary = state.units[uid]
	var steps: Array = order.steps.duplicate(true)
	# Revising a setting at the same waypoint replaces the last choice.
	if not steps.is_empty() and steps[-1].has(key): steps.pop_back()
	var wd := Server.Sim.make_world(state)
	var projected := Server.Soldiers.planned(u,steps,wd.ppm)
	if key=="density_order": value = clampi(value,0,Server.Soldiers.org_cap(u))
	var current: Variant = projected.formation if key=="shape_order" else Server.Soldiers.density(projected)
	if current!=value:
		if key=="shape_order" and u.move<Server.Soldiers.CHANGE_MU:
			notice.emit("Formation changes require a movement allowance of at least 1 MU.")
			return
		if steps.size()>=40:
			notice.emit("This route already has 40 orders. Undo a step first.")
			return
		var step := {"p":u.pos if steps.is_empty() else steps[-1].p,"face":null,"back":false}
		step[key] = value
		steps.append(step)
	edit_orders({uid:{"steps":steps}})


func toggle_group(ids: Array) -> void:
	if _solo:
		Server.toggle_group(1, ids)
	elif role != "":
		_command("c_toggle_group", ids)


func set_lock(team: String, on: bool) -> void:
	if _solo:
		Server.set_lock(1, team, on)
	elif role != "":
		_command("c_set_lock", team, on)


# ------------------------------------------------------------ GM editing

# A command issued in the same frame must observe the edits before it.
func _command(method: StringName, ...args: Array) -> Error:
	_flush_fields()
	return Server.callv("rpc_id", [1, method] + args)


func _queue_field(edit: Array) -> void:
	if _field_edits.is_empty():
		_flush_fields.call_deferred()
	_field_edits.append(edit)


func _flush_fields() -> void:
	if _field_edits.is_empty():
		return
	var edits := _field_edits
	_field_edits = []
	Server.rpc_id(1, "c_gm_fields", edits)


func gm_set_unit_field(uid: int, key: String, value: Variant) -> void:
	if state.phase != "plot":
		return
	if role != "gm" or not state["units"].has(uid):
		return
	if _solo:
		Server.set_unit_field(1, uid, key, value)
		return
	# The authoritative reply includes clamping, square layout and casualty side effects.
	_queue_field(["unit", uid, key, value])


func gm_set_zone_field(zid: int, key: String, value: Variant) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.set_zone_field(1, zid, key, value)
		return
	_queue_field(["zone", zid, key, value])


func gm_set_map_width(v: float) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.set_map_width(1, v)
		return
	state["map"] = state["map"].duplicate(false)
	state["map"]["width_mu"] = maxf(v, 1.0)
	touch()
	_command("c_gm_map_width", v)


func gm_set_spot(v: float) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_spot(1, v)
		return
	state["map"] = state["map"].duplicate(false)
	state["map"]["spot_mu"] = maxf(v, 0.0)
	touch()
	_command("c_gm_spot", v)


func gm_set_auto_resolve(on: bool) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_auto_resolve(1, on)
		return
	state["auto_resolve"] = on
	touch()
	_command("c_gm_auto_resolve", on)


# The Game Master allies two sides, or breaks them apart again. Applied here
# at once so the tick responds immediately; the server's copy follows.
func gm_set_ally(a: String, b: String, on: bool) -> void:
	if role != "gm":
		return
	if _solo:
		Server.set_ally(1, a, b, on)
		return
	state["allies"] = state.get("allies", []).duplicate(false)
	var allies: Array = state["allies"]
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
	_command("c_gm_set_ally", a, b, on)


# Places blocks the Game Master has dragged about.
func gm_place_units(poses: Array) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.place_units(1, poses)
	else:
		_command("c_gm_place_units", poses)


func add_unit(team: String, pos: Vector2, profile: Dictionary = {}) -> int:
	if role != "gm" or state.phase != "plot":
		return -1
	if _solo:
		return Server.add_unit(1, team, pos, profile)
	# Older servers reject the entire sheet for a single unknown field.
	var pending := {}
	if not profile.is_empty():
		var supported: Array = []
		for peer in peer_list:
			if peer.role == "gm":
				supported = peer.get("profile_fields", [])
				break
		if supported.is_empty() and not state.units.is_empty():
			supported = state.units.values()[0].keys()
		var extra := {}
		profile = profile.duplicate()
		for key in preload("res://scripts/core/unit_profile.gd").OPTIONAL_STATS:
			if profile.has(key) and key not in supported:
				extra[key] = profile[key]
				profile.erase(key)
		if not extra.is_empty():
			if supported.is_empty():
				pending = {"team":team, "label":profile.get("name",""), "fields":extra}
			else:
				_srv_notice.call_deferred(LEGACY_STATS_NOTICE)
	if _command("c_gm_add_unit", team, pos, profile) != OK:
		notice.emit("Could not send the new unit. Check the server connection.")
	elif not pending.is_empty():
		_pending_profiles.append(pending)
	return -1


func duplicate_unit(uid: int) -> int:
	if role != "gm" or state.phase != "plot":
		return -1
	if _solo:
		return Server.duplicate_unit(1, uid)
	_command("c_gm_duplicate_unit", uid)
	return -1


func delete_unit(uid: int) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.delete_unit(1, uid)
	else:
		_command("c_gm_delete_unit", uid)


func add_zone(type: String, poly: PackedVector2Array) -> int:
	if role != "gm" or state.phase != "plot":
		return -1
	if _solo:
		return Server.add_zone(1, type, poly)
	if _command("c_gm_add_zone", type, poly) != OK:
		notice.emit("Could not send the terrain. Check the server connection.")
	return -1


func delete_zone(zid: int) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.delete_zone(1, zid)
	else:
		_command("c_gm_delete_zone", zid)


func delete_zones(ids: Array) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.delete_zones(1, ids)
	else:
		_command("c_gm_delete_zones", ids)


# Combines several selected areas into the main one (the first in the list).
func merge_zones(ids: Array) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.merge_zones(1, ids)
	else:
		_command("c_gm_merge_zones", ids)


func erase_zones(shape: PackedVector2Array) -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.erase_zones(1, shape)
	else:
		_command("c_gm_erase_zones", shape)


func load_demo() -> void:
	if role != "gm" or state.phase != "plot":
		return
	if _solo:
		Server.load_demo(1)
	else:
		_command("c_gm_demo")


# ------------------------------------------------------------ turn engine

func resolve_turn() -> void:
	if role != "gm":
		return
	if _solo:
		Server.resolve_turn(1)
	else:
		_command("c_gm_resolve")


func abort_to_plot() -> void:
	if role != "gm":
		return
	if _solo:
		Server.abort_to_plot(1)
	else:
		_command("c_gm_abort")


func pending_shooters() -> Array:
	var ids := {}
	if state.get("phase") == "missile":
		for row: Dictionary in state["missile_report"]:
			ids[row["s"]] = true
	return ids.keys()


func apply_missile(rows: Array) -> void:
	if role != "gm" or state["phase"] != "missile":
		return
	if _solo:
		Server.apply_missile(1, rows, state.get("volley_id", -1))
	else:
		_command("c_gm_missile", rows, state.get("volley_id", -1))


func pending_melees() -> Array:
	var pending := []
	if state.get("phase") == "melee":
		var engs: Array = state["engagements"]
		for i in range(state["eng_index"], engs.size()):
			var e: Dictionary = engs[i]
			if state["units"].has(e["a"]) and state["units"].has(e["b"]):
				pending.append(e)
	return pending


func selected_melee() -> Dictionary:
	var id: int = state.get("selected_melee", -1)
	if id != -1:
		for e: Dictionary in pending_melees():
			if e["ruling_id"] == id:
				return e
	return {}


func select_melee(id: int) -> void:
	if role != "gm" or state["phase"] != "melee":
		return
	if _solo:
		Server.select_melee(1, id)
	else:
		_command("c_select_melee", id)


func apply_melee(d: Dictionary) -> void:
	var e := selected_melee()
	if role != "gm" or e.is_empty():
		return
	d = d.duplicate(false)
	d["ruling_id"] = e["ruling_id"]
	if _solo:
		Server.apply_melee(1, d)
	else:
		_command("c_gm_melee", d)


func apply_recovery(rows: Array) -> void:
	if role != "gm":
		return
	if _solo:
		Server.apply_recovery(1, rows)
	else:
		_command("c_gm_recovery", rows)


# Compatibility for the retired block-solver test harness.
func apply_breakthrough(_d: Dictionary) -> void:
	push_warning("Wedge permission was retired. Rule on soldier contact in melee.")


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
	var current: Dictionary = state["orders"].get(uid, {"steps": [], "fire": {"mode": "none"}})
	var copied := false
	if state["phase"] in ["plot", "paused"] and state["units"].has(uid):
		for edits: Dictionary in _pending_order_edits.values():
			if edits.has(uid):
				if not copied:
					current = current.duplicate(false)
					copied = true
				if edits[uid].has("steps"):
					current.erase("charge")
					current.erase("chase")
					current.erase("attach")
				current.merge(edits[uid], true)
	return current


func my_id() -> int:
	return 1 if _solo else multiplayer.get_unique_id()


func my_adjustments() -> int:
	for p: Dictionary in peer_list:
		if p.get("id") == my_id():
			return p.get("left", 0)
	return 0


func pause_action(action: String, id := 0, value := 0) -> void:
	if action in ["alter", "resume"]:
		value = state.get("pause_id", -1)
	if _solo:
		Server.pause_action(1, action, id, value)
	elif role != "":
		_command("c_pause_action", action, id, value)


func can_control(uid: int) -> bool:
	if state["phase"] == "paused":
		return state["units"].has(uid) and state["editing"].get(uid) == my_id()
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
	if Defs.decode_image_bytes(img, map_bytes, map_ext):
		map_texture = ImageTexture.create_from_image(img)
		return true
	return false


# Sends a file the Game Master chose up to the server, in chunks the network
# can carry.
# Only queue one window at a time. Progress reflects bytes received by the
# server, even when the GM is on a slow upstream connection.
func _upload(kind: String, ext: String, bytes: PackedByteArray, embedded := PackedByteArray(), original := Vector2i.ZERO) -> String:
	if not _rx.is_empty():
		return "Wait for the current map to finish downloading."
	if not _uploading.is_empty():
		return "A file is already being sent. Wait for it to finish."
	if bytes.size() > MAX_DOWNLOAD:
		return "That file exceeds the multiplayer limit of 64 MiB."
	_uploading = {"kind": kind, "ext": ext, "bytes": bytes, "embedded": embedded, "offset": 0}
	if _command("c_gm_file_begin", kind, ext, bytes.size(), original) != OK or not _send_window():
		_uploading = {}
		return "Could not send the file to the server."
	transfer_changed.emit()
	return ""


func transfer_status() -> String:
	if not _uploading.is_empty():
		return "Sending %s to server (%d%% received)" % [_uploading["kind"], _uploading.get("percent", 0)]
	if not _rx.is_empty() and _rx["size"] > 0:
		return "Receiving map (%d%%)" % [_rx["buf"].size() * 100 / _rx["size"]]
	return ""


func _send_window() -> bool:
	var bytes: PackedByteArray = _uploading["bytes"]
	var off: int = _uploading["offset"]
	var limit := mini(bytes.size(), off + Defs.FILE_WINDOW)
	while off < limit:
		var end := mini(off + CHUNK, limit)
		if _command("c_gm_file_chunk", bytes.slice(off, end)) != OK:
			return false
		off = end
	_uploading["offset"] = off
	return true


@rpc("authority", "call_remote", "reliable")
func s_upload_progress(received: int) -> void:
	if _uploading.is_empty() or _uploading["offset"] != received:
		return
	var total: int = _uploading["bytes"].size()
	_uploading["percent"] = received * 100 / total
	transfer_changed.emit()
	if received == total:
		_srv_notice("Server is loading the %s..." % _uploading["kind"])
		return
	_srv_notice("Sending %s: %d%% of %s received by server." % [
		_uploading["kind"], received * 100 / total, _size_text(total)])
	if not _send_window():
		_uploading = {}
		transfer_changed.emit()
		_srv_notice("Could not finish sending the file.")


@rpc("authority", "call_remote", "reliable")
func s_upload_result(message: String, accepted: bool) -> void:
	if _uploading.is_empty():
		return
	var upload := _uploading
	_uploading = {}
	if accepted:
		# The GM already has the exact image that was imported.
		if upload["kind"] == "scenario":
			_srv_map(upload["ext"], upload["embedded"])
		else:
			_srv_map(upload["ext"], upload["bytes"])
	transfer_changed.emit()
	_srv_notice(message)


func load_map_image(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can change the map. You are joined as %s." % Defs.role_name(role)
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not read that file."
	var ext := path.get_extension().to_lower()
	if state.phase != "plot": return "Change maps during plotting."
	if _solo:
		var err := Server.load_map_bytes(bytes, ext)
		return err if err != "" else "Map loaded."
	# A map is drawn at screen size, so a huge one is trimmed and re-encoded
	# before it goes over the wire: tens of megabytes is minutes on a home
	# connection, and looks for all the world like a hang. A local game keeps
	# the picture at full size, since nothing has to carry it.
	var source := Image.new()
	if not _load_image_into(source, bytes, ext):
		return "That file is not a PNG, JPG, WebP or BMP image."
	var orig_size := bytes.size()
	var original := source.get_size()
	var shrunk := _shrink_map(bytes, ext, source)
	bytes = shrunk["bytes"]
	ext = shrunk["ext"]
	var err := _upload("map", ext, bytes, PackedByteArray(), original)
	if err != "":
		return err
	return "Sending %s to the server (was %s)..." % [_size_text(bytes.size()), _size_text(orig_size)]


# A map is drawn at screen size, so a huge one is trimmed and re-encoded before
# it is sent anywhere. A 4096 pixel painting is tens of megabytes, which is
# minutes over a home connection and would look for all the world like a hang;
# the same picture at 2048 is a couple of megabytes.
const MAP_MAX := 2048


static func _load_image_into(img: Image, bytes: PackedByteArray, ext: String) -> bool:
	return Defs.decode_image_bytes(img, bytes, ext)


static func _size_text(n: int) -> String:
	if n >= 1048576:
		return "%.1f MB" % (float(n) / 1048576.0)
	return "%d KB" % maxi(1, n / 1024)


static func _shrink_map(bytes: PackedByteArray, ext: String, img := Image.new()) -> Dictionary:
	if img.is_empty() and not _load_image_into(img, bytes, ext):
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
	if state.phase!="plot": return "Import terrain during plotting."
	if role != "gm":
		return "Only the Game Master can add terrain. You are joined as %s." % Defs.role_name(role)
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not read that file."
	var img := Image.new()
	var ext := path.get_extension().to_lower()
	if not Defs.decode_image_bytes(img, bytes, ext):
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
class TerrainJob:
	var result := {}
	func run(img: Image, size: Vector2, buildings_only: bool, vegetation_only: bool):
		if vegetation_only:
			result = TerrainImportMap.vegetation(img,size)
			return
		result = TerrainImportMap.Buildings.build(img,size) if buildings_only else TerrainImportMap.build(img,size)

var _terrain_task := -1

func load_terrain_from_map(path: String, buildings_only := false, vegetation_only := false) -> String:
	if state.phase!="plot": return "Import terrain during plotting."
	if _terrain_task!=-1: return "An import is already running."
	if role != "gm":
		return "Only the Game Master can add terrain. You are joined as %s." % Defs.role_name(role)
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not read that file."
	var img := Image.new()
	var ext := path.get_extension().to_lower()
	if not Defs.decode_image_bytes(img, bytes, ext):
		return "That file is not a PNG, JPG, WebP or BMP image."
	var mp: Dictionary = state["map"]
	var size := Vector2(mp.w,mp.h)
	var original_map := map_texture
	var original_ticket := _ticket
	var job := TerrainJob.new()
	_terrain_task = WorkerThreadPool.add_task(job.run.bind(img,size,buildings_only,vegetation_only))
	var task := _terrain_task
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
		if _terrain_task!=task: return "Import stopped."
	WorkerThreadPool.wait_for_task_completion(task)
	_terrain_task = -1
	if role!="gm" or _ticket!=original_ticket or map_texture!=original_map or state.phase!="plot" or size!=Vector2(state.map.w,state.map.h):
		return "Board or phase changed during import. No areas added."
	var res := job.result
	if res.is_empty(): return "Could not analyse the map."
	if res.has("error"):
		return res["error"]
	var counts: Dictionary = {}
	var fresh := []
	var existing := {}
	for zone in state.zones:
		if zone.type in ["building","woods","brush"]: existing[zone.poly] = true
	for zone in res.zones:
		if zone.type in ["building","woods","brush"] and existing.has(zone.poly): continue
		counts[zone.type] = counts.get(zone.type,0)+1
		fresh.append(zone)
	if fresh.is_empty():
		if vegetation_only: return "No new woods or brush found."
		return "No new buildings found." if buildings_only else "No new terrain found."
	var parts: Array = []
	for t: String in counts:
		parts.append("%d %s" % [int(counts[t]), Defs.ZONE_NAMES[t]])
	var added := fresh.size()
	_send_zones(fresh,counts)
	return "Read %d areas out of the map: %s" % [added, ", ".join(parts)]


# The areas go up in batches. One RPC carrying several hundred polygons is more
# than a packet will hold, and it would be dropped without a word.
func _send_zones(zones: Array, counts: Dictionary) -> void:
	if _solo:
		Server.marker_zones(1, zones, counts, true)
		return
	if zones.is_empty():
		_command("c_gm_marker_zones", [], counts, true)
		return
	var off := 0
	while off < zones.size():
		var n := mini(ZONE_CHUNK, zones.size() - off)
		_command("c_gm_marker_zones", zones.slice(off, off + n), counts, off + n >= zones.size())
		off += n


# --------------------------------------------------------- save and load

# The Game Master's own copy of the state is complete, so saving a scenario
# writes it out here, on the machine that asked.
func save_scenario(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can save a scenario."
	if not transfer_status().is_empty():
		return "Finish the current file transfer before saving."
	if state.get("phase") != "plot":
		return "Finish or roll back the turn before saving a scenario."
	var target := ProjectSettings.globalize_path(path)
	var temp := "%s.tmp.%d.%d" % [target, OS.get_process_id(), Time.get_ticks_usec()]
	var f := FileAccess.open(temp, FileAccess.WRITE)
	if f == null:
		return "Could not write to that location."
	var snapshot := state.duplicate(false)
	if _solo:
		snapshot["log_visibility"] = Server._log_meta
		if not Server.rank_positions.is_empty():
			snapshot["rank_positions"] = Server.rank_positions
	var written := f.store_var({"magic": "BlockMove", "version": 1, "state": snapshot, "map_bytes": map_bytes, "map_ext": map_ext})
	f.flush()
	var err := f.get_error()
	f.close()
	if not written or err != OK or DirAccess.rename_absolute(temp, target) != OK:
		DirAccess.remove_absolute(temp)
		return "Could not finish writing the scenario file."
	return ""


# Loading one reads the file here and sends it to the server, so every client
# gets the same scenario.
func load_scenario(path: String) -> String:
	if role != "gm":
		return "Only the Game Master can load a scenario."
	if not _solo:
		if not _uploading.is_empty():
			return "A file is already being sent. Wait for it to finish."
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			return "Could not open that file."
		if file.get_length() > MAX_DOWNLOAD:
			return "That scenario exceeds the multiplayer limit of 64 MiB."
		file.close()
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "Could not open that file."
	if _solo:
		var err := Server.load_scenario_bytes(bytes)
		return err if err != "" else "Scenario loaded."
	var result := ScenarioManager.decode(bytes)
	if result.has("error"): return result.error
	var d: Dictionary = result.scenario
	return _upload("scenario", d.get("map_ext", ""), bytes, d.get("map_bytes", PackedByteArray()))
