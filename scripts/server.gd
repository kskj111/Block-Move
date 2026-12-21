extends Node

# The dedicated server. It owns the game state and applies every rule; the
# Game Master and the players are all clients of it. Run it on its own machine
# (BlockMoveServer.exe, or this executable with --server) and everyone joins
# with the ordinary game.
#
# The same code also runs inside a client window when a game is played on one
# PC ("solo"). Solo shares this one state object with the client, which is how
# a single machine can play both sides and how the development checks drive a
# game; a networked server keeps its state to itself and sends each client the
# part of it they may see.

const StateSync = preload("res://scripts/server/state_sync.gd")
const ScenarioManager = preload("res://scripts/server/scenario_manager.gd")
const Contours = preload("res://scripts/simulation/contours.gd")
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Charge = preload("res://scripts/simulation/charge.gd")

const Sync = preload("res://scripts/net_sync.gd")
var _current_playback := {}
var _map_key := ""
var _tickets := {}
var _departed := {}
var _views := {}
var _revisions := {}
var _batching := false
var _net_stats := false

const CHUNK := 48000
const LOG_MAX := 80
const MAX_UPLOAD := 64 * 1024 * 1024
const MAX_MAP_DIM := 8192
const ALLOWED_BRANCHES: Array[String] = ["infantry", "cavalry", "other"]
const ALLOWED_ROLES: Array[String] = ["melee", "missile", "wagon"]
const ALLOWED_FORMATIONS: Array[String] = ["line", "square", "wedge"]
# How long the server gives the clients to play a movement timeline before the
# phase is ended and the next one begins. The clients need the timeline plus a
# little; the server cannot see their playback.
const MOVE_GRACE := 0.8

var running := false
var local := false
var port := Defs.PORT
var gm_password := ""
var state: Dictionary = Defs.new_state()
var map_bytes := PackedByteArray()
var map_ext := ""
var peers := {}
var peer_list: Array = []

var _pending := {}
var _reviewed_shots := []
var _carry := {}
var _rx := {}
var _map_transfers := {}
var _map_serial := 0
var _move_timer: Timer
# Set while the movement is waiting at a breakthrough for the Game Master.
var _held_for_gm := false
# How much of the movement the players have already been shown.
var _sent_t := 0.0
# Where every block stood when the movement began.
var _move_from := {}
# Active pause/resume simulation context during ordered movement.
var _move_ctx: Sim.MoveCtx = null
var _segment := {}
var _remaining_budget := {}
var _continuation := ""
var _allowances := {}
var _pause_serial := 0
# Units damaged during mid-movement breakthroughs so they cannot recover later that turn.
var _break_touched := {}
# Parallel Fog-of-War visibility tags for state["log"] entries (empty = public).
var _log_meta: Array = []
# Accumulated count across chunked marker_zones RPC calls.
var _zone_batch_added := 0
# Generation token guarding deferred pursuit timeline broadcasts.
var _tl_gen := 0
var _ruling_serial := 0
var _before_resolve := {}
# Peers waiting for delayed disconnect after refusal (blocks password brute-force).
var _refused_peers := {}


func _next_ruling_id() -> int:
	_ruling_serial += 1
	return _ruling_serial


func _ready() -> void:
	_move_timer = Timer.new()
	_move_timer.one_shot = true
	_move_timer.timeout.connect(_on_move_timeout)
	add_child(_move_timer)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


# ---------------------------------------------------------------- lifecycle

# Opens the server and returns an error to show, or "" when it is up.
func start(args: Dictionary) -> String:
	_net_stats = args.has("net-stats")
	stop()
	port = int(args.get("port", str(Defs.PORT)))
	if port <= 0 or port > 65535:
		return "Bad port %s." % str(args.get("port", ""))
	gm_password = String(args.get("gm-password", ""))
	_reset_runtime()
	state = Defs.new_state()
	map_bytes = PackedByteArray()
	map_ext = ""
	peers = {}
	peer_list = []
	if args.has("scenario"):
		var err := _load_scenario_file(String(args["scenario"]))
		if err != "":
			return "Could not load the scenario: %s" % err
	# An explicit setting beats whatever the scenario was saved with.
	if args.has("auto-resolve"):
		state["auto_resolve"] = String(args["auto-resolve"]).to_lower() != "false"
	var peer := ENetMultiplayerPeer.new()
	if args.has("loopback-only"):
		peer.set_bind_ip("127.0.0.1")
	var err2 := peer.create_server(port, 16)
	if err2 != OK:
		return "Could not open port %d. Is another copy already using it?" % port
	multiplayer.multiplayer_peer = peer
	running = true
	print("BlockMove dedicated server listening on port %d." % port)
	if gm_password == "":
		print("No Game Master password is set: the first client to ask for the Game Master role gets it.")
	else:
		print("A Game Master password is set.")
	print("Stop the server with Ctrl+C.")
	return ""


# Runs the server inside this window, as the one Game Master, for a game on
# one PC. The state is shared with the client rather than sent to it.
func start_local(pname: String) -> String:
	stop()
	local = true
	running = true
	gm_password = ""
	_reset_runtime()
	state = Defs.new_state()
	map_bytes = PackedByteArray()
	map_ext = ""
	peers = {1: {"name": pname, "role": "gm"}}
	peer_list = []
	_update_peer_list()
	return ""


func _reset_runtime() -> void:
	_current_playback = {}
	_views.clear()
	_revisions.clear()
	_remaining_budget.clear()
	_segment = {}
	_continuation = ""
	_before_resolve = {}
	_move_timer.stop()
	_reviewed_shots.clear()
	_pending = {}
	_carry = {}
	_rx = {}
	_map_transfers.clear()
	_held_for_gm = false
	_sent_t = 0.0
	_move_from = {}
	_move_ctx = null
	_break_touched = {}
	_log_meta = []
	_zone_batch_added = 0
	_tl_gen += 1
	_refused_peers = {}


func stop() -> void:
	_tickets.clear()
	_departed.clear()
	_map_key = ""
	_allowances.clear()
	if not running:
		return
	if not local and multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	if not local:
		print("BlockMove server stopped.")
	running = false
	local = false
	peers = {}
	peer_list = []
	_reset_runtime()


# ------------------------------------------------------------------ peers

func _on_peer_disconnected(id: int) -> void:
	_refused_peers.erase(id)
	if not running or local or not peers.has(id):
		return
	var pname := String(peers[id]["name"])
	print("%s left." % pname)
	_log("%s left." % pname)
	if _rx.get("sender") == id:
		_rx = {}
	_map_transfers.erase(id)
	_views.erase(id)
	_revisions.erase(id)
	if _tickets.has(id):
		var token: String = _tickets[id]
		_tickets.erase(id)
		_departed[token] = {"role": peers[id]["role"], "old_id": id, "account": _account(id)}
		get_tree().create_timer(60.0, true, false, true).timeout.connect(func() -> void: _departed.erase(token))
	_allowances.erase(id)
	peers.erase(id)
	_update_peer_list()
	commit()


func _account(id: int) -> Dictionary:
	var key := id
	if not _allowances.has(key):
		_allowances[key] = {"limit": 0, "used": 0}
	return _allowances[key]


func _refill() -> void:
	for entry: Dictionary in _departed.values():
		entry["account"]["used"] = 0
	for account: Dictionary in _allowances.values():
		account["used"] = 0
	_update_peer_list()


func _update_peer_list() -> void:
	peer_list = []
	for id: int in peers:
		var account := _account(id)
		peers[id]["id"] = id
		peers[id]["limit"] = account["limit"]
		peers[id]["left"] = maxi(0, account["limit"] - account["used"])
		peer_list.append(peers[id])
	if local:
		Game._srv_peers(peer_list)
		return
	for id: int in peers:
		Game.rpc_id(id, "s_peers", peer_list)


# Tells one client to go away, with the reason shown in its lobby. The link is
# closed a moment later, so the reason is not lost to the disconnect.
func refuse(peer_id: int, reason: String) -> void:
	print("Refused a connection: %s" % reason)
	_refused_peers[peer_id] = true
	Game.rpc_id(peer_id, "s_refused", reason)
	get_tree().create_timer(0.5).timeout.connect(func() -> void: _drop_peer(peer_id))


func _drop_peer(peer_id: int) -> void:
	# A refused peer often hangs up on its own before the timer fires, so only
	# close a link that is still there.
	_refused_peers.erase(peer_id)
	if running and not local and multiplayer.multiplayer_peer != null:
		if peer_id in multiplayer.get_peers():
			multiplayer.multiplayer_peer.disconnect_peer(peer_id)


func _is_gm(from_id: int) -> bool:
	return peers.has(from_id) and peers[from_id]["role"] == "gm"


# ------------------------------------------------------------------- RPCs

@rpc("any_peer", "call_remote", "reliable")
func c_hello(pname: String, want: String, password: String, ticket: String, cached: String) -> void:
	if not running or local:
		return
	var id := multiplayer.get_remote_sender_id()
	if peers.has(id) or _refused_peers.has(id):
		return
	if not (want in Defs.TEAMS or want == "spectator" or want == "gm"):
		want = "spectator"
	if want == "gm":
		if gm_password != "" and password != gm_password:
			refuse(id, "Wrong Game Master password.")
			return
		for pid: int in peers:
			if peers[pid]["role"] == "gm":
				refuse(id, "There is already a Game Master.")
				return
	pname = pname.strip_edges().substr(0, 24)
	if pname == "":
		pname = "Player %d" % id
	peers[id] = {"name": pname, "role": want}
	# Standard role/password checks above still apply. Never publish tickets in peer_list.
	if _departed.has(ticket) and _departed[ticket]["role"] == want:
		var saved: Dictionary = _departed[ticket]
		_departed.erase(ticket)
		_allowances[id] = saved["account"]
		if state["phase"] == "paused":
			for uid in state["editing"]:
				if state["editing"][uid] == saved["old_id"]:
					state["editing"][uid] = id
	_tickets[id] = Crypto.new().generate_random_bytes(32).hex_encode()
	Game.rpc_id(id, "s_hello_ok", want, _tickets[id])
	print("%s joined as %s." % [pname, Defs.role_name(want)])
	_log("%s joined as %s." % [pname, Defs.role_name(want)])
	_update_peer_list()
	commit()
	if cached != "" and cached == _map_key:
		Game.rpc_id(id, "s_cached_map")
		if _net_stats:
			print("NET cached map peer=", id, " saved=", map_bytes.size())
	else:
		_send_map(id)
	if state["phase"] in ["move", "breakthrough", "pursue"] and not _current_playback.is_empty():
		var playback := _current_playback.duplicate(false)
		playback["offset"] = _resume_offset(playback["duration"], _move_timer.time_left)
		_send_playback(id, playback)


@rpc("any_peer", "call_remote", "reliable")
func c_set_orders(uid: int, o: Dictionary) -> void:
	set_orders(multiplayer.get_remote_sender_id(), uid, o)


@rpc("any_peer", "call_remote", "reliable")
func c_edit_orders(edits: Dictionary, serial: int) -> void:
	edit_orders(multiplayer.get_remote_sender_id(), edits, serial)


@rpc("any_peer", "call_remote", "reliable")
func c_set_formation(uid: int, f: String) -> void:
	set_formation(multiplayer.get_remote_sender_id(), uid, f)


@rpc("any_peer", "call_remote", "reliable")
func c_toggle_group(ids: Array) -> void:
	toggle_group(multiplayer.get_remote_sender_id(), ids)


@rpc("any_peer", "call_remote", "reliable")
func c_toggle_weld(ids: Array) -> void:
	toggle_weld(multiplayer.get_remote_sender_id(), ids)


@rpc("any_peer", "call_remote", "reliable")
func c_set_lock(team: String, on: bool) -> void:
	set_lock(multiplayer.get_remote_sender_id(), team, on)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_fields(edits: Array) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not _is_gm(sender):
		return
	_batching = true
	for edit in edits:
		if not edit is Array or edit.size() != 4 or not edit[1] is int or not edit[2] is String:
			continue
		if edit[0] == "unit":
			set_unit_field(sender, edit[1], edit[2], edit[3])
		elif edit[0] == "zone":
			set_zone_field(sender, edit[1], edit[2], edit[3])
	_batching = false
	commit()


@rpc("any_peer", "call_remote", "reliable")
func c_gm_map_width(v: float) -> void:
	set_map_width(multiplayer.get_remote_sender_id(), v)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_spot(v: float) -> void:
	set_spot(multiplayer.get_remote_sender_id(), v)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_auto_resolve(on: bool) -> void:
	set_auto_resolve(multiplayer.get_remote_sender_id(), on)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_set_ally(a: String, b: String, on: bool) -> void:
	set_ally(multiplayer.get_remote_sender_id(), a, b, on)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_place_units(poses: Array) -> void:
	place_units(multiplayer.get_remote_sender_id(), poses)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_add_unit(team: String, pos: Vector2) -> void:
	add_unit(multiplayer.get_remote_sender_id(), team, pos)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_duplicate_unit(uid: int) -> void:
	duplicate_unit(multiplayer.get_remote_sender_id(), uid)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_delete_unit(uid: int) -> void:
	delete_unit(multiplayer.get_remote_sender_id(), uid)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_add_zone(type: String, poly: PackedVector2Array) -> void:
	add_zone(multiplayer.get_remote_sender_id(), type, poly)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_delete_zone(zid: int) -> void:
	delete_zone(multiplayer.get_remote_sender_id(), zid)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_delete_zones(ids: Array) -> void:
	delete_zones(multiplayer.get_remote_sender_id(), ids)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_merge_zones(ids: Array) -> void:
	merge_zones(multiplayer.get_remote_sender_id(), ids)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_erase_zones(shape: PackedVector2Array) -> void:
	erase_zones(multiplayer.get_remote_sender_id(), shape)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_marker_zones(zones: Array, counts: Dictionary, last: bool) -> void:
	marker_zones(multiplayer.get_remote_sender_id(), zones, counts, last)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_breakthrough(d: Dictionary) -> void:
	apply_breakthrough(multiplayer.get_remote_sender_id(), d)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_resolve() -> void:
	resolve_turn(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func c_gm_abort() -> void:
	abort_to_plot(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func c_gm_missile(rows: Array, volley_id: int) -> void:
	apply_missile(multiplayer.get_remote_sender_id(), rows, volley_id)


@rpc("any_peer", "call_remote", "reliable")
func c_select_melee(id: int) -> void:
	select_melee(multiplayer.get_remote_sender_id(), id)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_melee(d: Dictionary) -> void:
	apply_melee(multiplayer.get_remote_sender_id(), d)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_recovery(rows: Array) -> void:
	apply_recovery(multiplayer.get_remote_sender_id(), rows)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_demo() -> void:
	load_demo(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func c_gm_file_begin(kind: String, ext: String, size: int) -> void:
	file_begin(multiplayer.get_remote_sender_id(), kind, ext, size)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_file_chunk(bytes: PackedByteArray) -> void:
	file_chunk(multiplayer.get_remote_sender_id(), bytes)


# ------------------------------------------------------------- state sync

# Sends a state update to every client, each filtered to what they may see.
func commit() -> void:
	if _batching:
		return
	if local:
		Game._srv_state(state)
		return
	for id: int in peers:
		_send_view(id)


# Solo: the client sees the state it shares with this server. Networked: a
# change a client made itself is sent straight back to it, so it does not have
# to wait for the next full commit to see its own orders.
func _echo(from_id: int) -> void:
	if local:
		Game._srv_state(state)
	elif peers.has(from_id):
		_send_view(from_id)


@rpc("any_peer", "call_remote", "reliable")
func c_resync() -> void:
	var id := multiplayer.get_remote_sender_id()
	if peers.has(id):
		_views.erase(id)
		_send_view(id)


func _send_view(id: int) -> void:
	if _batching:
		return
	var start := Time.get_ticks_usec()
	var view := _state_for(peers[id]["role"])
	var filtered := Time.get_ticks_usec()
	var base: int = _revisions.get(id, 0) if _views.has(id) else 0
	var revision: int = _revisions.get(id, 0) + 1
	var payload := view if base == 0 else Sync.changes(_views[id], view)
	var raw := var_to_bytes(payload)
	var packet := Sync.encode(raw)
	if Game.rpc_id(id, "s_state", base, revision, packet) != OK:
		_views.erase(id)
		return
	# _state_for shares nested data with the live game. Freeze only new data.
	_views[id] = view.duplicate(true) if base == 0 else Sync.patched(_views[id], payload.duplicate(true))
	_revisions[id] = revision
	if _net_stats:
		print("NET state peer=", id, " base=", base, " rev=", revision, " raw=", raw.size(),
			" bytes=", packet.size(), " filter_us=", filtered - start, " sync_us=", Time.get_ticks_usec() - filtered)


# Marks the state changed without sending anything: for live drags, which only
# matter to the machine doing the dragging.
func touch() -> void:
	if local:
		Game._srv_state(state)


func _visible_units(team: String) -> Dictionary:
	return StateSync.visible_units(state, team)


func _state_for(r: String) -> Dictionary:
	return StateSync.state_for(state, _log_meta, r)


func _log(text: String, uids: Array = [], team: String = "") -> void:
	var lg: Array = state["log"]
	lg.append(text)
	var meta := {}
	if not uids.is_empty():
		meta["units"] = uids
	elif team != "":
		meta["team"] = team
	_log_meta.append(meta)
	while lg.size() > LOG_MAX:
		lg.pop_front()
		if not _log_meta.is_empty():
			_log_meta.pop_front()


# ------------------------------------------------------------------- map

# Sends the map image to one client, in chunks the network can carry.
func _send_map(peer_id: int) -> void:
	if local:
		Game._srv_map(map_ext, map_bytes)
		return
	_map_serial += 1
	_map_transfers[peer_id] = {"serial": _map_serial, "offset": 0}
	Game.rpc_id(peer_id, "s_map_begin", map_ext, map_bytes.size(), _map_serial)
	_send_map_window(peer_id)


@rpc("any_peer", "call_remote", "reliable")
func c_map_received(serial: int, offset: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	var transfer: Dictionary = _map_transfers.get(id, {})
	if transfer.get("serial") == serial and transfer.get("offset") == offset:
		_send_map_window(id)


func _send_map_window(peer_id: int) -> void:
	var off: int = _map_transfers[peer_id]["offset"]
	var limit := mini(map_bytes.size(), off + Defs.FILE_WINDOW)
	while off < limit:
		var end := mini(limit, off + CHUNK)
		Game.rpc_id(peer_id, "s_map_chunk", map_bytes.slice(off, end))
		off = end
	if off == map_bytes.size():
		_map_transfers.erase(peer_id)
		Game.rpc_id(peer_id, "s_map_end")
	else:
		_map_transfers[peer_id]["offset"] = off


func _broadcast_map(uploader := 0) -> void:
	_map_key = "" if local else Sync.map_key(map_bytes)
	_map_transfers.clear()
	if local:
		Game._srv_map(map_ext, map_bytes)
		return
	for id: int in peers:
		if id != uploader:
			_send_map(id)


# Takes a map image (already uploaded by the Game Master) and makes it the
# map. Returns "" on success, or what is wrong with the file.
func load_map_bytes(bytes: PackedByteArray, ext: String, uploader := 0) -> String:
	var img := Image.new()
	if not _decode_image(img, bytes, ext):
		return "That file is not a PNG, JPG, WebP or BMP image."
	if img.get_width() > MAX_MAP_DIM or img.get_height() > MAX_MAP_DIM:
		return "That image is too large (%d x %d pixels; maximum is %d x %d)." % [
			img.get_width(), img.get_height(), MAX_MAP_DIM, MAX_MAP_DIM]
	map_bytes = bytes
	map_ext = ext
	state["map"]["w"] = float(img.get_width())
	state["map"]["h"] = float(img.get_height())
	state["map"]["has_image"] = true
	_log("The Game Master loaded a map image.")
	print("Map loaded: %d x %d pixels." % [img.get_width(), img.get_height()])
	commit()
	_broadcast_map(uploader)
	return ""


# --------------------------------------------------------------- scenarios

func load_scenario_bytes(bytes: PackedByteArray, uploader := 0) -> String:
	var result := ScenarioManager.decode(bytes)
	if result.has("error"):
		return result["error"]
	var d: Dictionary = result["scenario"]
	_reset_runtime()
	state = _upgrade(d["state"])
	state["movement_paused"] = false
	_refill()
	_prune_groups()
	_prune_welds()
	map_bytes = d.get("map_bytes", PackedByteArray())
	map_ext = d.get("map_ext", "")
	_log("Scenario loaded.")
	print("Scenario loaded.")
	commit()
	_broadcast_map(uploader)
	return ""


func _load_scenario_file(path: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "could not read %s." % path
	return load_scenario_bytes(bytes)


func _upgrade(st: Dictionary) -> Dictionary:
	return ScenarioManager.upgrade(st)


# ----------------------------------------------------------------- orders

func get_orders(uid: int) -> Dictionary:
	var all: Dictionary = state["orders"]
	if all.has(uid):
		return all[uid]
	return {"steps": [], "fire": {"mode": "none"}}


# Orders arrive from other machines, so rebuild them from known-good types.
func _clean_orders(o: Dictionary) -> Dictionary:
	var steps: Array = []
	var raw = o.get("steps", [])
	if raw is Array:
		for s in raw:
			if steps.size() >= 40:
				break
			if not (s is Dictionary) or not (s.get("p") is Vector2) or not s["p"].is_finite():
				continue
			var face = s.get("face")
			steps.append({
				"p": s["p"],
				"back": s.get("back") == true,
				"face": float(face) if Defs.num_valid(face) else null,
			})
	var fire := {"mode": "none"}
	var rf = o.get("fire")
	if rf is Dictionary:
		if rf.get("mode") == "target" and rf.get("target") is int:
			fire = {"mode": "target", "target": rf["target"]}
		elif rf.get("mode") == "area" and rf.get("rect") is Rect2 and rf["rect"].is_finite():
			fire = {"mode": "area", "rect": rf["rect"]}
		elif rf.get("mode") == "at_will":
			fire = {"mode": "at_will"}
	return {"steps": steps, "fire": fire}


@rpc("any_peer", "call_remote", "reliable")
func c_pause_action(action: String, id: int, value: int) -> void:
	pause_action(multiplayer.get_remote_sender_id(), action, id, value)


func pause_action(sender: int, action: String, id := 0, value := 0) -> void:
	if not peers.has(sender):
		return
	match action:
		"limit":
			if _is_gm(sender) and peers.has(id) and peers[id]["role"] in Defs.TEAMS:
				_account(id)["limit"] = clampi(value, 0, 9999)
				_update_peer_list()
		"automatic":
			if _is_gm(sender):
				state["pause_after"] = value != 0
				commit()
		"pause":
			if state["phase"] in ["missile", "melee"] and _move_ctx != null:
				_hold("shots" if state["phase"] == "missile" else "fight")
				commit()
				return
			if state["phase"] not in ["move", "pursue", "breakthrough"] or _move_ctx == null or _segment.is_empty():
				return
			var elapsed := _resume_offset(_sent_t, _move_timer.time_left)
			if elapsed >= _sent_t and state["phase"] == "breakthrough":
				_hold("breakthrough")
				commit()
				return
			_move_timer.stop()
			_tl_gen += 1
			Sim.rewind_to(_move_ctx, _segment, maxf(_segment["t"], elapsed))
			_sent_t = _move_ctx.t
			_held_for_gm = false
			state["ask"] = {}
			_hold("move")
			commit()
		"alter":
			if state["phase"] != "paused" or value != _pause_serial or not state["budgets"].has(id):
				return
			var role: String = peers[sender]["role"]
			if state["editing"].has(id) and (role != "gm" or state["editing"][id] == sender):
				return
			if role != "gm" and role != state["units"][id]["team"]:
				return
			var account := _account(sender)
			if role != "gm":
				if account["used"] >= account["limit"]:
					return
				account["used"] += 1
			state["editing"][id] = sender
			state["orders"][id] = {"steps": [], "fire": {"mode": "none"}}
			_update_peer_list()
			commit()
		"resume":
			if _is_gm(sender) and state["phase"] == "paused" and value == _pause_serial:
				_resume_game()


func _hold(next: String) -> void:
	_continuation = next
	_pause_serial += 1
	_segment = {}
	_move_timer.stop()
	state["phase"] = "paused"
	state["movement_paused"] = true
	state["pause_id"] = _pause_serial
	state["editing"] = {}
	state["budgets"] = {}
	if _move_ctx != null:
		for m: Sim.Mover in _move_ctx.movers:
			if state["units"].has(m.id) and not m.rout and not Defs.is_routing(m.u):
				state["budgets"][m.id] = m.budget


func _resume_game() -> void:
	for uid: int in state["editing"]:
		if not _move_ctx.by_id.has(uid):
			continue
		var m: Sim.Mover = _move_ctx.by_id[uid]
		if Defs.is_routing(m.u):
			continue
		# Keep spent budget, stamina, distance, paid breakthroughs and fired flag.
		m.steps = [] if Sim.is_square(m.u) else get_orders(uid)["steps"]
		m.si = 0
		m.stage = 0
		m.skip_turn = false
		m.stopped_by = null
		m.blocked = false
		m.halted = false
		m.done = m.steps.is_empty() or m.budget <= 0.0
		Charge.assign(_move_ctx, m, state, get_orders(uid).get("charge"))
	var next := _continuation
	_continuation = ""
	state["editing"] = {}
	state["budgets"] = {}
	state["movement_paused"] = false
	match next:
		"move":
			_continue_movement()
			return
		"melee":
			_begin_melee()
		"after":
			_after_melee()
		"turn":
			_next_turn()
		"breakthrough":
			state["phase"] = "breakthrough"
		"fight", "shots":
			state["phase"] = "melee" if next == "fight" else "missile"
			state["movement_paused"] = _move_ctx != null
	commit()


func _continue_movement() -> void:
	if _move_ctx.wd.asks:
		_run_move_stage()
	else:
		_segment = Sim.checkpoint(_move_ctx)
		_pending = Sim.step_pursuit(_move_ctx, state)
		state["phase"] = "pursue"
		_play_timeline({"frames": _pending["frames"], "shots": [], "duration": _pending["duration"], "append": _sent_t > 0.0})
		_sent_t = _pending["duration"]
		commit()


func _can_edit_order(from_id: int, uid: int) -> bool:
	if state["phase"] == "paused":
		return peers.has(from_id) and state["editing"].get(uid) == from_id and state["units"].has(uid)
	if not peers.has(from_id) or state["phase"] != "plot" or not state["units"].has(uid):
		return false
	var u: Dictionary = state["units"][uid]
	var r: String = peers[from_id]["role"]
	return not Defs.is_routing(u) and (r == "gm" or (r in Defs.TEAMS and r == u["team"] and not state["locked"][r]))


func _store_order(from_id: int, uid: int, o: Dictionary) -> void:
	var clean := _clean_orders(o)
	if o.has("charge"):
		var target: Variant = o["charge"]
		if not target is int or not Charge.eligible(state, uid, target):
			return
		if not _is_gm(from_id) and not _visible_units(peers[from_id]["role"]).has(target):
			return
		clean["charge"] = target
		clean["steps"] = []
	state["orders"][uid] = clean


func set_orders(from_id: int, uid: int, o: Dictionary) -> void:
	if _can_edit_order(from_id, uid):
		_store_order(from_id, uid, o)
		if state["phase"] == "paused":
			commit()
		else:
			_echo(from_id)


func edit_orders(from_id: int, edits: Dictionary, serial: int) -> void:
	if not peers.has(from_id):
		return
	for uid in edits:
		if not (uid is int) or not _can_edit_order(from_id, uid) or not (edits[uid] is Dictionary):
			continue
		var change: Dictionary = edits[uid]
		var merged := get_orders(uid).duplicate(false)
		if change.has("steps") and change["steps"] is Array:
			merged["steps"] = change["steps"]
			merged.erase("charge")
		if change.has("charge"):
			merged["charge"] = change["charge"]
		if change.has("fire") and change["fire"] is Dictionary:
			merged["fire"] = change["fire"]
		_store_order(from_id, uid, merged)
	if local:
		_echo(from_id)
		return
	# Keep the revision baseline in sync even when orders revert before a commit.
	if state["phase"] == "paused":
		commit()
	else:
		_echo(from_id)
	Game.rpc_id(from_id, "s_order_batch", serial)


# ---------------------------------------------------------------- groups

# A group is a formation: blocks that are ordered together and keep their
# shape. It lives in the shared state, so the Game Master plots with the
# groups the players have set up.

func group_members(uid: int) -> Array:
	for g: Array in state["groups"]:
		if uid in g:
			return g
	return []


# Puts the given blocks in one group, or breaks the group they already share.
func toggle_group(from_id: int, ids: Array) -> void:
	if not peers.has(from_id):
		return
	var r: String = peers[from_id]["role"]
	var own: Array = []
	if r == "gm":
		for uid in ids:
			if uid is int:
				own.append(uid)
	elif r in Defs.TEAMS:
		if state["phase"] != "plot" or state["locked"][r]:
			return
		for uid in ids:
			if uid is int and state["units"].has(uid) and state["units"][uid]["team"] == r:
				own.append(uid)
	else:
		return
	_apply_toggle_group(own)


func _apply_toggle_group(ids: Array) -> void:
	var team := ""
	var want: Array = []
	for uid in ids:
		if not (uid is int) or not state["units"].has(uid):
			continue
		var uteam: String = state["units"][uid]["team"]
		if team == "":
			team = uteam
		elif uteam != team:
			_log("Cannot group blocks from different sides.")
			commit()
			return
		if not (uid in want):
			want.append(uid)
	want.sort()
	if want.size() < 2:
		return
	var same := false
	for g: Array in state["groups"]:
		if g == want:
			same = true
	_drop_from_groups(want)
	if same:
		_log("Group of %d broken up." % want.size(), want, team)
	else:
		state["groups"].append(want)
		_log("Group of %d formed." % want.size(), want, team)
	commit()


# Takes blocks out of whatever group they were in, dropping any group left
# with fewer than two members.
func _drop_from_groups(ids: Array) -> void:
	for g: Array in state["groups"]:
		for uid: int in ids:
			g.erase(uid)
	_prune_groups()


func _prune_groups() -> void:
	var out: Array = []
	for g: Array in state["groups"]:
		var kept: Array = []
		for uid: int in g:
			if state["units"].has(uid) and not (uid in kept):
				kept.append(uid)
		if kept.size() >= 2:
			out.append(kept)
	state["groups"] = out


# ----------------------------------------------------------------- welds

# A weld is a cluster of touching blocks that turns as one rigid body: drag
# any one of them and the whole cluster swings about its own centre. It is
# only a single body while its blocks still touch.

func weld_members(uid: int) -> Array:
	for w: Array in state["welds"]:
		if uid in w:
			return w
	return []


func toggle_weld(from_id: int, ids: Array) -> void:
	if not peers.has(from_id):
		return
	var r: String = peers[from_id]["role"]
	var own: Array = []
	if r == "gm":
		for uid in ids:
			if uid is int:
				own.append(uid)
	elif r in Defs.TEAMS:
		if state["phase"] != "plot" or state["locked"][r]:
			return
		for uid in ids:
			if uid is int and state["units"].has(uid) and state["units"][uid]["team"] == r:
				own.append(uid)
	else:
		return
	_apply_toggle_weld(own)


func _apply_toggle_weld(ids: Array) -> void:
	var team := ""
	var want: Array = []
	for uid in ids:
		if not (uid is int) or not state["units"].has(uid):
			continue
		var uteam: String = state["units"][uid]["team"]
		if team == "":
			team = uteam
		elif uteam != team:
			_log("Cannot weld blocks from different sides.")
			commit()
			return
		if not (uid in want):
			want.append(uid)
	want.sort()
	if want.size() == 1:
		# One block on its own can only mean "let this one out of its weld".
		var members: Array = weld_members(want[0])
		if members.size() >= 2:
			_drop_from_welds(members)
			_log("Weld of %d broken up." % members.size(), members, team)
			commit()
		return
	if want.size() < 2:
		return
	var same := false
	for w: Array in state["welds"]:
		if w == want:
			same = true
	_drop_from_welds(want)
	if same:
		_log("Weld of %d broken up." % want.size(), want, team)
		commit()
		return
	if not Sim.all_touching(Sim.make_world(state), state["units"], want):
		_log("Cannot weld %d blocks: they are not all touching each other." % want.size(), want, team)
		commit()
		return
	state["welds"].append(want)
	for uid: int in want:
		get_orders(uid).erase("charge")
	_log("Weld of %d blocks formed; they turn as one body." % want.size(), want, team)
	commit()


func _drop_from_welds(ids: Array) -> void:
	for w: Array in state["welds"]:
		for uid: int in ids:
			w.erase(uid)
	_prune_welds()


func _prune_welds() -> void:
	var out: Array = []
	for w: Array in state["welds"]:
		var kept: Array = []
		for uid: int in w:
			if state["units"].has(uid) and not (uid in kept):
				kept.append(uid)
		if kept.size() >= 2:
			out.append(kept)
	state["welds"] = out


# -------------------------------------------------------------- formations

func set_formation(from_id: int, uid: int, f: String) -> void:
	if not peers.has(from_id) or not (f in ["line", "square", "wedge"]):
		return
	var r: String = peers[from_id]["role"]
	if r != "gm":
		if not (r in Defs.TEAMS) or state["phase"] != "plot":
			return
		if not state["units"].has(uid) or state["units"][uid]["team"] != r or state["locked"][r]:
			return
	_apply_formation(uid, f)


func _apply_formation(uid: int, f: String) -> void:
	if not state["units"].has(uid):
		return
	var u: Dictionary = state["units"][uid]
	if str(u["formation"]) == f:
		return
	u["formation"] = f
	if f == "square":
		get_orders(uid).erase("charge")
	_log("%s is in %s formation." % [u["name"], "square" if f == "square" else ("wedge" if f == "wedge" else "line")], [uid])
	commit()


func set_lock(from_id: int, team: String, on: bool) -> void:
	if not peers.has(from_id) or not (team in Defs.TEAMS):
		return
	var r: String = peers[from_id]["role"]
	if r == "gm":
		_apply_lock(team, on)
	elif r == team:
		_apply_lock(r, on)


func _apply_lock(team: String, on: bool) -> void:
	if state["phase"] != "plot" or state["locked"][team] == on:
		return
	state["locked"][team] = on
	_log("%s %s." % [Defs.TEAM_NAMES[team], "locked in orders" if on else "unlocked orders"])
	commit()
	# With the auto-resolve option on, the turn goes as soon as every side a
	# player is sitting on has locked. Sides nobody plays do not hold it up.
	if bool(state.get("auto_resolve", true)) and _all_played_locked():
		resolve_turn(0)


# True when every side that is being played is locked in. A side is being
# played when a player is sitting on it; with nobody but the Game Master
# around, every side that has blocks on the map counts, so a game on one PC
# still goes as soon as the sides in play are locked.
func _all_played_locked() -> bool:
	var played := {}
	for id: int in peers:
		var r: String = peers[id]["role"]
		if r in Defs.TEAMS:
			played[r] = true
	if played.is_empty():
		for uid: int in state["units"]:
			var t: String = state["units"][uid]["team"]
			if t in Defs.TEAMS:
				played[t] = true
	if played.is_empty():
		return false
	for t: String in played:
		if not state["locked"].get(t, false):
			return false
	return true


# ------------------------------------------------------------ turn engine

func resolve_turn(from_id: int) -> void:
	if from_id != 0 and not _is_gm(from_id):
		return
	if state["phase"] != "plot":
		return
	_remaining_budget.clear()
	_before_resolve = {"state": state.duplicate(true), "log_meta": _log_meta.duplicate(true),
		"map_bytes": map_bytes, "map_ext": map_ext}
	# Blocks already routing as the turn starts run in the movement phase;
	# anything that breaks later in the turn runs in the pursuit step.
	var fled := {}
	for uid: int in state["units"]:
		if Defs.is_routing(state["units"][uid]):
			fled[uid] = true
	state["fled"] = fled
	state["stopped"] = {}
	state["round"] = 1
	state["forced"] = {}
	state["touched"] = {}
	state["fought"] = {}
	state["overruns"] = []
	_carry = {}
	state["breakthroughs"] = {}
	state["ask"] = {}
	_held_for_gm = false
	_break_touched = {}
	_move_ctx = null
	_tl_gen += 1
	_sent_t = 0.0
	_move_from = {}
	for uid: int in state["units"]:
		var u: Dictionary = state["units"][uid]
		_move_from[uid] = {"pos": u["pos"], "rot": u["rot"]}
	state["locked"] = Defs.fresh_locks(true)
	_run_move_stage()


# Puts where every block got to into the state the players are sent, so the map
# is right at a breakthrough screen and nothing jumps back when a ruling is
# made.
func _write_reached() -> void:
	var units: Dictionary = state["units"]
	var final: Dictionary = _pending.get("final", {})
	for uid: int in final:
		if units.has(uid):
			units[uid]["pos"] = final[uid]["pos"]
			units[uid]["rot"] = final[uid]["rot"]


# Runs or resumes the movement as far as the next block a wedge is driving into,
# or to the end of the phase. Using a paused MoveCtx avoids rewriting history
# from t = 0 after breakthrough damage, casualties or routing.
func _run_move_stage() -> void:
	if _move_ctx == null:
		_move_ctx = Sim.start_move(state)
		_move_ctx.idle_rulings = state.get("pause_after", true)
	_segment = Sim.checkpoint(_move_ctx)
	_pending = Sim.step_move(_move_ctx, true)
	_write_reached()
	var ask := _next_attempt()
	var append := _sent_t > 0.0
	if ask.is_empty():
		state["phase"] = "move"
		_held_for_gm = false
		_log("Turn %d: all units move." % int(state["turn"]))
		print("Turn %d resolved." % int(state["turn"]))
	else:
		state["phase"] = "breakthrough"
		ask["ruling_id"] = _next_ruling_id()
		state["ask"] = ask
		_held_for_gm = true
		_log("%s drives into %s: the Game Master rules on the breakthrough." % [ask["a_name"], ask["b_name"]], [ask["a"], ask["b"]])
	var tl := {"frames": _pending["frames"], "shots": _pending["shots"],
		"duration": float(_pending["duration"]), "append": append}
	_play_timeline(tl)
	_sent_t = float(_pending["duration"])
	commit()


# The first wedge still driving into a block nobody has ruled on.
func _next_attempt() -> Dictionary:
	var att: Dictionary = _pending.get("attempts", {})
	var units: Dictionary = state["units"]
	var out := {}
	var best_a := 1 << 30
	var best_b := 1 << 30
	for key: String in att:
		if state["breakthroughs"].has(key):
			continue
		var e: Dictionary = att[key]
		if not units.has(e["a"]) or not units.has(e["b"]):
			continue
		var a := int(e["a"])
		var b := int(e["b"])
		if a < best_a or (a == best_a and b < best_b):
			best_a = a
			best_b = b
			out = {"a": a, "b": b}
	if out.is_empty():
		return {}
	var ua: Dictionary = units[out["a"]]
	var ub: Dictionary = units[out["b"]]
	out["a_name"] = ua["name"]
	out["b_name"] = ub["name"]
	out["a_weight"] = Sim.breakthrough_weight(ua, ub)
	out["b_weight"] = Sim.breakthrough_weight(ub, ua)
	out["cost"] = Sim.breakthrough_cost(ua, ub)
	out["a_density"] = float(ua.get("density", 0.0))
	out["b_density"] = float(ub.get("density", 0.0))
	return out


func _sync_movers(affected: Array) -> void:
	var units: Dictionary = state["units"]
	for uid: int in affected:
		if not units.has(uid):
			if _move_ctx.by_id.has(uid):
				var dead_m: Sim.Mover = _move_ctx.by_id[uid]
				_move_ctx.movers.erase(dead_m)
				_move_ctx.by_id.erase(uid)
				_drop_mover_from_clusters(uid)
			continue
		if _move_ctx.by_id.has(uid):
			var sm: Sim.Mover = _move_ctx.by_id[uid]
			var fp := Sim.span(units[uid])
			sm.w = fp.x * _move_ctx.wd.ppm
			sm.d = fp.y * _move_ctx.wd.ppm
			sm.rad = 0.5 * sqrt(sm.w * sm.w + sm.d * sm.d) + 1.0
			if Defs.is_routing(units[uid]):
				state["stopped"][uid] = true
				sm.done = true
				sm.halted = true
				_drop_mover_from_clusters(uid)


func _drop_mover_from_clusters(uid: int) -> void:
	if _move_ctx == null:
		return
	var kept: Array = []
	for c: Sim.Cluster in _move_ctx.clusters:
		if c.anchor.id == uid:
			if c.members.is_empty():
				continue
			var first: Dictionary = c.members[0]
			c.anchor = first["m"]
			c.anchor_pos = first["pos"]
			c.anchor_rot = first["rot"]
			c.members.remove_at(0)
		else:
			c.members = c.members.filter(func(e: Dictionary) -> bool: return e["m"].id != uid)
		if c.members.size() >= 1:
			kept.append(c)
	_move_ctx.clusters = kept


# The Game Master's ruling on one breakthrough: what each side takes, and
# whether the wedge gets through.
func apply_breakthrough(from_id: int, d: Dictionary) -> void:
	if not _is_gm(from_id) or state["phase"] != "breakthrough":
		return
	var ask: Dictionary = state["ask"]
	if ask.is_empty() or d.get("ruling_id") != ask["ruling_id"]:
		return
	var units: Dictionary = state["units"]
	var a := int(ask["a"])
	var b := int(ask["b"])
	if not units.has(a) or not units.has(b):
		state["ask"] = {}
		_run_move_stage()
		return
	var through: bool = d.get("through", true) == true
	var skip: bool = d.get("skip", false) == true
	var a_org := maxf(0.0, float(d["a_org"])) if (not skip and Defs.num_valid(d.get("a_org"))) else 0.0
	var a_mor := maxf(0.0, float(d["a_mor"])) if (not skip and Defs.num_valid(d.get("a_mor"))) else 0.0
	var b_org := maxf(0.0, float(d["b_org"])) if (not skip and Defs.num_valid(d.get("b_org"))) else 0.0
	var b_mor := maxf(0.0, float(d["b_mor"])) if (not skip and Defs.num_valid(d.get("b_mor"))) else 0.0
	var key := "%d:%d" % [a, b]
	state["breakthroughs"][key] = "through" if through else "stop"
	if _move_ctx != null:
		_move_ctx.wd.rulings[key] = state["breakthroughs"][key]
		# Lock in the MU cost displayed on the popup before damage alters weights.
		_move_ctx.wd.preset_costs[key] = maxf(0.0, float(ask.get("cost", 0.0)))
	_log("Breakthrough: %s %s %s." % [
		units[a]["name"], "breaks through" if through else "is held up by", units[b]["name"]], [a, b])
	_break_touched[a] = true
	_break_touched[b] = true
	if not skip:
		_damage(b, a_org, a_mor)
		_damage(a, b_org, b_mor)
	# Sync survivors (size shrinkage, routing halt) and remove annihilated movers
	# at timestamp t so history prior to the impact is never rewritten.
	if _move_ctx != null:
		_sync_movers([a, b])
		if units.has(a) and _move_ctx.by_id.has(a):
			var ma: Sim.Mover = _move_ctx.by_id[a]
			if through and not Defs.is_routing(units[a]) and not ma.paid.has(key):
				# Charge the quoted cost even if the opposing block was
				# annihilated or routed and the next step cannot hit it.
				var cost := float(ask["cost"])
				ma.paid[key] = true
				ma.budget = maxf(ma.budget - cost / maxf(float(ma.u["move"]), 0.001), 0.0)
				ma.broke += cost
			elif not through:
				# The block stops where it was shown, not one tick earlier.
				ma.halted = true
				ma.done = true
				if units.has(b) and _move_ctx.by_id.has(b):
					var mb: Sim.Mover = _move_ctx.by_id[b]
					mb.halted = true
					mb.done = true
	else:
		for uid: int in [a, b]:
			if units.has(uid) and Defs.is_routing(units[uid]):
				state["stopped"][uid] = true
	state["ask"] = {}
	if state.get("pause_after", true):
		_held_for_gm = false
		_hold("move")
		commit()
	else:
		commit()
		_run_move_stage()


# Filters movement playback for Fog of War so unseen enemy paths and shots are
# never transmitted to players.
func _timeline_for(tl: Dictionary, r: String) -> Dictionary:
	if not (r in Defs.TEAMS) or float(state["map"].get("spot_mu", 0.0)) <= 0.0:
		return tl
	var vis := _visible_units(r)
	var saved_units := {}
	if not _move_from.is_empty():
		for uid: int in state["units"]:
			if _move_from.has(uid):
				saved_units[uid] = state["units"][uid]["pos"]
				state["units"][uid]["pos"] = _move_from[uid]["pos"]
		var vis_start := _visible_units(r)
		for uid: int in vis_start:
			vis[uid] = vis_start[uid]
		for uid: int in saved_units:
			state["units"][uid]["pos"] = saved_units[uid]
	var fframes := {}
	var frames: Dictionary = tl.get("frames", {})
	for uid: int in frames:
		if vis.has(uid):
			fframes[uid] = frames[uid]
	var fshots: Array = []
	for sh: Array in tl.get("shots", []):
		if sh.size() >= 3 and vis.has(sh[1]) and vis.has(sh[2]):
			fshots.append(sh)
	return {"frames": fframes, "shots": fshots, "duration": tl.get("duration", 0.0), "append": tl.get("append", false),
		"offset": tl.get("offset", 0.0)}


# An early ruling may arrive before the previous segment has finished.
# The old timer includes one grace period, which is not playback time.
func _resume_offset(previous: float, time_left: float) -> float:
	return maxf(0.0, previous - maxf(0.0, time_left - MOVE_GRACE))


# Sends a movement timeline out (chunked when large) and waits for it to play.
func _play_timeline(tl: Dictionary) -> void:
	var offset := 0.0
	if tl.get("append", false):
		offset = _resume_offset(_sent_t, _move_timer.time_left)
		tl["offset"] = offset
	if local:
		Game._srv_timeline(tl)
	else:
		_current_playback = tl
		for id: int in peers:
			_send_playback(id, tl)
	_move_timer.start(maxf(0.0, float(tl.get("duration", 0.0)) - offset) + MOVE_GRACE)


func _send_playback(id: int, tl: Dictionary) -> void:
	var ftl := _timeline_for(tl, peers[id]["role"])
	var plain := var_to_bytes(ftl)
	var raw := Sync.encode(plain)
	if _net_stats:
		print("NET timeline peer=", id, " raw=", plain.size(), " bytes=", raw.size())
	if raw.size() <= CHUNK:
		Game.rpc_id(id, "s_timeline", raw)
	else:
		Game.rpc_id(id, "s_tl_begin")
		var off := 0
		while off < raw.size():
			var n := mini(CHUNK, raw.size() - off)
			Game.rpc_id(id, "s_tl_chunk", raw.slice(off, off + n))
			off += n
		Game.rpc_id(id, "s_tl_end")


func _on_move_timeout() -> void:
	# Held up at a breakthrough: the turn waits for the Game Master.
	if _held_for_gm:
		return
	movement_finished()


# The movement a phase has played out. Runs the next step of the turn: the
# missile report, the melee, or the pursuit after a melee.
func movement_finished() -> void:
	_current_playback = {}
	if not (state["phase"] in ["move", "pursue"]):
		return
	if _pending.has("contacts"):
		_write_reached()
		state["movement_paused"] = true
		state["touched"].merge(_break_touched)
		state["overruns"] = _move_ctx.found.values()
		_begin_melee(_pending["contacts"])
		commit()
		return
	if _pending.get("fire_pause", false):
		# Playback has caught up. Preserve the movement context until confirmation.
		state["phase"] = "missile"
		state["movement_paused"] = true
		state["volley_id"] = _next_ruling_id()
		state["missile_report"] = _pending["missile"]
		_reviewed_shots.clear()
		for shot: Dictionary in state["missile_report"]:
			_break_touched[shot["s"]] = true
			_break_touched[shot["t"]] = true
		state["touched"].merge(_break_touched)
		commit()
		return
	var pursuit: bool = state["phase"] == "pursue"
	var units: Dictionary = state["units"]
	var final: Dictionary = _pending.get("final", {})
	for uid: int in final:
		if not units.has(uid):
			continue
		var f: Dictionary = final[uid]
		var u: Dictionary = units[uid]
		u["pos"] = f["pos"]
		u["rot"] = f["rot"]
		u["stamina"] = maxf(0.0, float(u["stamina"]) - float(f["stam"]))
		# How far this block has moved forward in one unbroken run (excluding
		# backing up and routing). Standing still resets it to 0.
		var mf := float(f.get("moved_fwd", 0.0))
		if pursuit:
			if mf > 0.01:
				u["run_mu"] = float(u.get("run_mu", 0.0)) + mf
		else:
			if mf > 0.01:
				u["run_mu"] = float(u.get("run_mu", 0.0)) + mf
			else:
				u["run_mu"] = 0.0
	state["overruns"] = _pending.get("overruns", [])
	if _move_ctx != null:
		for m: Sim.Mover in _move_ctx.movers:
			_remaining_budget[m.id] = m.budget
	_move_ctx = null
	if pursuit:
		_carry = _pending.get("leftover", {})
		_pending = {}
		state["round"] = int(state["round"]) + 1
		_begin_melee()
		commit()
		return
	for uid: int in state["orders"]:
		state["orders"][uid]["steps"] = []
		state["orders"][uid].erase("charge")
	var report: Array = []
	var touched: Dictionary = state["touched"].duplicate()
	touched.merge(_break_touched)
	for row: Dictionary in _pending.get("missile", []):
		if units.has(row["s"]) and units.has(row["t"]):
			report.append(row)
			touched[row["t"]] = true
			touched[row["s"]] = true
	_reviewed_shots.clear()
	state["volley_id"] = _next_ruling_id()
	state["missile_report"] = report
	state["touched"] = touched
	_carry = _pending.get("leftover", {})
	_pending = {}
	if report.is_empty():
		_begin_melee()
	else:
		state["phase"] = "missile"
	commit()


func _damage(uid: int, org: float, mor: float) -> void:
	# A casualty can take a block out of the game on the spot, so it may already
	# be gone by the time a later blow lands.
	if not state["units"].has(uid):
		return
	var u: Dictionary = state["units"][uid]
	var had_org := float(u["org"]) > 0.0
	var had_mor := float(u["morale"]) > 0.0
	# Organization damage beyond what is left carries over into morale.
	var over := maxf(0.0, org - float(u["org"]))
	u["org"] = maxf(0.0, float(u["org"]) - org)
	u["morale"] = maxf(0.0, float(u["morale"]) - mor - over)
	if over > 0.0 and had_org:
		_log("  %s's organization collapses; %s carries over into morale." % [u["name"], _num(over)], [uid])
	elif over > 0.0:
		_log("  %s has no organization left: %s goes straight to morale." % [u["name"], _num(over)], [uid])
	if had_org and float(u["org"]) <= 0.0:
		_take_casualty(uid, "organization gone")
	if state["units"].has(uid) and had_mor and float(u["morale"]) <= 0.0:
		_log("  %s breaks and routs." % u["name"], [uid])
		_take_casualty(uid, "morale gone")


# A casualty marker is a lasting dent in a block: it takes one when its
# organization is broken, when its morale is broken, and every time it is made
# to fight while routing. Enough of them and the block is cut down in size.
# Its magnitude falls by one with each reduction, so the next one is needed a
# marker sooner, and a block reduced to nothing at all is annihilated on the
# spot - the same as the Game Master ticking "Unit annihilated?".
func _take_casualty(uid: int, reason: String) -> void:
	if not state["units"].has(uid):
		return
	var u: Dictionary = state["units"][uid]
	var mag := maxi(int(u.get("magnitude", 3)), 1)
	var n := int(u.get("casualties", 0)) + 1
	u["casualties"] = n
	_log("  %s takes a casualty marker (%s): %d of %d." % [u["name"], reason, n, mag], [uid])
	if n < mag:
		return
	var w := float(u["w"])
	var d := float(u["d"])
	u["casualties"] = n - mag
	u["magnitude"] = mag - 1
	u["w"] = w * 0.75
	u["d"] = d * 0.75
	if mag <= 1:
		_log("  %s is cut down in size one last time: %s x %s MU becomes %s x %s MU, and it is annihilated." % [
			u["name"], _num(w), _num(d), _num(float(u["w"])), _num(float(u["d"]))], [uid])
		_remove_unit(uid)
		return
	_log("  %s is cut down in size: %s x %s MU becomes %s x %s MU, and its magnitude falls to %d." % [
		u["name"], _num(w), _num(d), _num(float(u["w"])), _num(float(u["d"])), mag - 1], [uid])


func apply_missile(from_id: int, rows: Array, volley_id: int) -> void:
	if not _is_gm(from_id) or state["phase"] != "missile" or rows.is_empty():
		return
	if volley_id != state.get("volley_id", -1):
		return
	# Each shooter is one decision, including every target of a split shot.
	# Validate the entire batch before removing anything from the report.
	var edits := {}
	var shooters := {}
	for row in rows:
		if not row is Dictionary or not row.get("s") is int or not row.get("t") is int:
			return
		if not Defs.num_valid(row.get("org")) or not Defs.num_valid(row.get("mor")):
			return
		var pair := Vector2i(row["s"], row["t"])
		if edits.has(pair):
			return
		edits[pair] = row
		shooters[row["s"]] = true
	var remaining := []
	var reviewed := []
	for shot: Dictionary in state["missile_report"]:
		if not shooters.has(shot["s"]):
			remaining.append(shot)
			continue
		var pair := Vector2i(shot["s"], shot["t"])
		if not edits.has(pair):
			return
		var adjusted := shot.duplicate()
		adjusted["org"] = edits[pair]["org"]
		adjusted["mor"] = edits[pair]["mor"]
		reviewed.append(adjusted)
		edits.erase(pair)
	if not edits.is_empty():
		return
	_reviewed_shots.append_array(reviewed)
	state["missile_report"] = remaining
	if remaining.is_empty():
		_finish_volley()
		return
	if state.get("pause_after", true):
		_hold("shots")
	commit()


func _finish_volley() -> void:
	var rows := _reviewed_shots
	_reviewed_shots = []
	var units: Dictionary = state["units"]
	# Capture the whole volley before any casualty can cancel another shot.
	var damage := {}
	var fired := {}
	for row in rows:
		if not (row is Dictionary) or not units.has(row.get("s")) or not units.has(row.get("t")):
			continue
		if not Defs.num_valid(row.get("org")) or not Defs.num_valid(row.get("mor")):
			continue
		var org := maxf(0.0, float(row["org"]))
		var mor := maxf(0.0, float(row["mor"]))
		fired[int(row["s"])] = true
		_log("%s shot %s at %s range: %s org, %s morale." % [
			units[row["s"]]["name"], units[row["t"]]["name"], str(row.get("band", "?")), _num(org), _num(mor)], [int(row["s"]), int(row["t"])])
		var tid := int(row["t"])
		if not damage.has(tid):
			damage[tid] = {"org": 0.0, "mor": 0.0}
		damage[tid]["org"] += org
		damage[tid]["mor"] += mor
	for tid: int in damage:
		_damage(tid, damage[tid]["org"], damage[tid]["mor"])
	# Firing costs a point of ammo for the turn, however many targets it hit.
	# A shooter on the list may have been annihilated by return fire, and it
	# spends nothing.
	var spent: Array = fired.keys()
	spent.sort()
	for sid: int in spent:
		if not units.has(sid):
			continue
		var u: Dictionary = units[sid]
		if float(u.get("ammo", 0.0)) <= 0.0:
			continue
		u["ammo"] = maxf(0.0, float(u["ammo"]) - 1.0)
		if float(u["ammo"]) <= 0.0:
			_log("  %s has fired its last shot." % u["name"], [sid])
	state["missile_report"] = []
	if _move_ctx != null and _pending.get("fire_pause", false):
		state["movement_paused"] = false
		_sync_movers(damage.keys())
		if state.get("pause_after", true):
			_hold("move")
			commit()
		else:
			_run_move_stage()
		return
	if state.get("pause_after", true):
		_hold("melee")
	else:
		_begin_melee()
	commit()


static func _pair_key(a: int, b: int) -> String:
	return "%d:%d" % [mini(a, b), maxi(a, b)]


# Works out who is fighting. After the pursuit step this runs a second time,
# for new contacts and breakthroughs only; pairs that already fought stay out.
func _begin_melee(contacts := {}) -> void:
	var units: Dictionary = state["units"]
	var wd := Sim.make_world(state)
	var engs: Array = Sim.find_engagements(state)
	var seen := {}
	for e: Dictionary in engs:
		seen[_pair_key(e["a"], e["b"])] = e
	# Blocks that went through an enemy rather than stopping against it - cavalry
	# riding down a routed block, a wedge punching clean through one - fight it
	# even though they are no longer touching by the time the movement ends.
	for o: Dictionary in state["overruns"]:
		var key := _pair_key(o["a"], o["b"])
		if seen.has(key) and contacts.has(key):
			seen[key]["overrun"] = true
			seen[key]["by"] = o["by"]
		if seen.has(key) or not units.has(o["a"]) or not units.has(o["b"]):
			continue
		seen[key] = Sim.pass_through_engagement(wd, units, o)
		engs.append(seen[key])
	var fought: Dictionary = state["fought"]
	engs = engs.filter(func(e: Dictionary) -> bool:
		var key := _pair_key(e["a"], e["b"])
		return not fought.has(key) and (contacts.is_empty() or contacts.has(key)))
	# Number pending fights by initiative. The GM chooses the resolution order.
	Sim.sort_engagements(engs, units)
	for e: Dictionary in engs:
		e["ruling_id"] = _next_ruling_id()
	state["selected_melee"] = -1
	state["engagements"] = engs
	state["eng_index"] = 0
	# Keep the start-of-round routing snapshot for the resolution sheet.
	var routers := {}
	for uid: int in units:
		if Defs.is_routing(units[uid]):
			routers[uid] = true
	state["routers"] = routers
	if engs.is_empty():
		_after_melee()
	else:
		state["phase"] = "melee"


# After the fighting comes the pursuit step, and another one after each melee
# that follows it, so a charge can keep rolling while anything gives way.
func _after_melee() -> void:
	if _move_ctx != null and _pending.has("contacts"):
		var affected := {}
		for fight: Dictionary in state["engagements"]:
			affected[fight["a"]] = true
			affected[fight["b"]] = true
		_sync_movers(affected.keys())
		state["movement_paused"] = false
		state["engagements"] = []
		state["eng_index"] = 0
		if state.get("pause_after", true):
			_hold("move")
		else:
			_continue_movement()
		return
	if _begin_pursuit():
		return
	_begin_recovery()


# Blocks that broke this turn flee, and blocks whose orders were cut short
# (held up by something that is now gone) carry on. Returns false if nothing would move.
func _begin_pursuit() -> bool:
	# A charge cannot roll on for ever; this is a guard, not a rule of play.
	if int(state["round"]) >= 8:
		return false
	var ctx := Sim.start_pursuit(state, _carry, state["fled"])
	# A stationary participant in pursuit still has only what was left after
	# ordered movement, even if it had no outstanding route.
	for mover: Sim.Mover in ctx.movers:
		if not mover.rout and _remaining_budget.has(mover.id):
			mover.budget = minf(mover.budget, _remaining_budget[mover.id])
	var checkpoint := Sim.checkpoint(ctx)
	var res := Sim.step_pursuit(ctx, state)
	if not res["moved"]:
		return false
	_move_ctx = ctx
	_segment = checkpoint
	_sent_t = res["duration"]
	_pending = res
	state["phase"] = "pursue"
	state["engagements"] = []
	# Anything now running has had its run for this turn, so it will not be
	# sent on its way again by the next pursuit step.
	for uid: int in state["units"]:
		if Defs.is_routing(state["units"][uid]):
			state["fled"][uid] = true
	_log("Pursuit %d: routed blocks flee and pursuers follow through." % int(state["round"]))
	# The timeline goes out once this change of phase has been committed.
	var tl := {"frames": res["frames"], "shots": res["shots"], "duration": res["duration"]}
	var gen := _tl_gen
	_play_timeline_if_current.call_deferred(tl, gen)
	return true


func _play_timeline_if_current(tl: Dictionary, gen: int) -> void:
	if running and gen == _tl_gen and state["phase"] == "pursue":
		_play_timeline(tl)


# Blocks that neither fought nor were shot at get a chance to recover.
func _begin_recovery() -> void:
	var rows: Array = []
	var ids: Array = state["units"].keys()
	ids.sort()
	for uid: int in ids:
		var u: Dictionary = state["units"][uid]
		if state["touched"].has(uid):
			continue
		if float(u["org"]) >= float(u["org_max"]) and float(u["morale"]) >= float(u["morale_max"]):
			continue
		rows.append({"id": uid, "org": float(u["rec_org"]), "mor": float(u["rec_mor"])})
	state["recovery"] = rows
	if rows.is_empty():
		_next_turn()
	else:
		state["phase"] = "recover"


func apply_recovery(from_id: int, rows: Array) -> void:
	if not _is_gm(from_id) or state["phase"] != "recover":
		return
	var units: Dictionary = state["units"]
	for row in rows:
		if not (row is Dictionary) or not units.has(row.get("id")):
			continue
		if not Defs.num_valid(row.get("org")) or not Defs.num_valid(row.get("mor")):
			continue
		var u: Dictionary = units[row["id"]]
		var org := clampf(float(row["org"]), 0.0, maxf(0.0, float(u["org_max"]) - float(u["org"])))
		var mor := clampf(float(row["mor"]), 0.0, maxf(0.0, float(u["morale_max"]) - float(u["morale"])))
		if org <= 0.0 and mor <= 0.0:
			continue
		var was_routing := Defs.is_routing(u)
		u["org"] = float(u["org"]) + org
		u["morale"] = float(u["morale"]) + mor
		_log("%s recovered %s org, %s morale." % [u["name"], _num(org), _num(mor)], [int(row["id"])])
		if was_routing and not Defs.is_routing(u):
			_log("  %s rallies." % u["name"], [int(row["id"])])
	state["recovery"] = []
	if state.get("pause_after", true):
		_hold("turn")
	else:
		_next_turn()
	commit()


# d holds what a deals to b (a_org, a_mor, a_lvl) and what b deals to a.
func _pending_index(id: int) -> int:
	var engs: Array = state["engagements"]
	for i in range(state["eng_index"], engs.size()):
		var e: Dictionary = engs[i]
		if e["ruling_id"] == id and state["units"].has(e["a"]) and state["units"].has(e["b"]):
			return i
	return -1


func select_melee(from_id: int, id: int) -> void:
	if not _is_gm(from_id) or state["phase"] != "melee":
		return
	if id != -1 and _pending_index(id) < 0:
		return
	state["selected_melee"] = id
	commit()


func apply_melee(from_id: int, d: Dictionary) -> void:
	if not _is_gm(from_id) or state["phase"] != "melee":
		return
	var engs: Array = state["engagements"]
	var idx: int = state["eng_index"]
	var units: Dictionary = state["units"]
	var selected := _pending_index(state.get("selected_melee", -1))
	if selected < 0 or d.get("ruling_id") != engs[selected]["ruling_id"]:
		return
	if idx < engs.size():
		var e: Dictionary = engs[selected]
		var skip: bool = d.get("skip", false) == true
		if not skip:
			if not Defs.num_valid(d.get("a_org")) or not Defs.num_valid(d.get("a_mor")):
				return
			if e["mutual"] and (not Defs.num_valid(d.get("b_org")) or not Defs.num_valid(d.get("b_mor"))):
				return
		var a_org := maxf(0.0, float(d.get("a_org", 0.0)))
		var a_mor := maxf(0.0, float(d.get("a_mor", 0.0)))
		var b_org := maxf(0.0, float(d.get("b_org", 0.0)))
		var b_mor := maxf(0.0, float(d.get("b_mor", 0.0)))
		var a_lvl := str(d.get("a_lvl", "custom"))
		var b_lvl := str(d.get("b_lvl", "custom"))
		if units.has(e["a"]) and units.has(e["b"]):
			var an: String = units[e["a"]]["name"]
			var bn: String = units[e["b"]]["name"]
			var pair_ids := [int(e["a"]), int(e["b"])]
			# Only count a fight that actually takes place. A previous fight
			# may have removed one of the scheduled opponents.
			state["fought"][_pair_key(e["a"], e["b"])] = true
			for key: String in ["a", "b"]:
				state["touched"][e[key]] = true
				if state["routers"].has(e[key]):
					state["forced"][e[key]] = true
					var u: Dictionary = units[e[key]]
					var n := int(u["rout_fights"])
					_log("%s is routing and was forced to fight (%s)." % [
						u["name"], "the first turn since it broke" if n == 0 else "already fought %d turn%s while routing" % [n, "" if n == 1 else "s"]], [int(e[key])])
					_take_casualty(e[key], "made to fight while routing")
			if skip:
				_log("Melee %s vs %s: no damage." % [an, bn], pair_ids)
			else:
				# The marker for fighting while routing can annihilate a block
				# outright, so each side strikes only while it is still there.
				var both_present := units.has(e["a"]) and units.has(e["b"])
				if both_present:
					_log("Melee: %s dealt %s org, %s morale to %s (%s)." % [
						an, _num(a_org), _num(a_mor), bn, a_lvl], pair_ids)
					_damage(e["b"], a_org, a_mor)
				if e["mutual"] and both_present:
					_log("Melee: %s dealt %s org, %s morale to %s (%s)." % [
						bn, _num(b_org), _num(b_mor), an, b_lvl], pair_ids)
					_damage(e["a"], b_org, b_mor)
			# The Game Master can rule that a block is simply gone.
			for key: String in ["a", "b"]:
				if d.get(key + "_kill", false) == true and units.has(e[key]):
					_log("  %s is annihilated, ground into paste." % units[e[key]]["name"], [int(e[key])])
					_remove_unit(e[key])
			# Fighting is heavy work: a block loses 1 stamina every other turn
			# of it, counting turns (not individual engagements in the same turn).
			for key: String in ["a", "b"]:
				if units.has(e[key]) and not state["fighters"].has(e[key]):
					var wu: Dictionary = units[e[key]]
					wu["fight_turns"] = int(wu["fight_turns"]) + 1
					state["fighters"][e[key]] = true
					var n := int(wu["fight_turns"])
					if n % 2 == 0:
						var before := float(wu["stamina"])
						wu["stamina"] = maxf(0.0, before - 1.0)
						if before > 0.0:
							_log("  %s has fought %d turns running: 1 stamina." % [wu["name"], n], [int(e[key])])
		# Keep completed fights in the prefix and the rest in initiative order.
		engs.remove_at(selected)
		engs.insert(idx, e)
	_seek_melee(idx + 1)
	commit()


func _seek_melee(idx: int) -> void:
	var engs: Array = state["engagements"]
	var units: Dictionary = state["units"]
	while idx < engs.size() and not (units.has(engs[idx]["a"]) and units.has(engs[idx]["b"])):
		idx += 1
	state["eng_index"] = idx
	if _pending_index(state.get("selected_melee", -1)) < 0:
		state["selected_melee"] = -1
	if idx >= engs.size():
		if state.get("pause_after", true) and _move_ctx == null:
			_hold("after")
		else:
			_after_melee()
	elif state.get("pause_after", true):
		_hold("fight")


func _next_turn() -> void:
	_segment = {}
	_refill()
	_before_resolve = {}
	state["turn"] = int(state["turn"]) + 1
	state["phase"] = "plot"
	state["locked"] = Defs.fresh_locks()
	state["engagements"] = []
	state["eng_index"] = 0
	state["missile_report"] = []
	state["recovery"] = []
	state["touched"] = {}
	var units: Dictionary = state["units"]
	var orders: Dictionary = state["orders"]
	# A block caught fighting while routing adds a turn to its tally; one that has rallied starts over.
	for uid: int in state["forced"]:
		if units.has(uid):
			units[uid]["rout_fights"] = int(units[uid]["rout_fights"]) + 1
	for uid: int in units:
		if not Defs.is_routing(units[uid]):
			units[uid]["rout_fights"] = 0
		# A turn without fighting breaks a block's run of combat turns.
		if not state["fighters"].has(uid):
			units[uid]["fight_turns"] = 0
	state["fighters"] = {}
	state["routers"] = {}
	state["forced"] = {}
	state["round"] = 1
	state["overruns"] = []
	state["fought"] = {}
	state["fled"] = {}
	state["stopped"] = {}
	state["breakthroughs"] = {}
	state["ask"] = {}
	_held_for_gm = false
	_sent_t = 0.0
	_carry = {}
	for uid: int in orders.keys():
		if not units.has(uid):
			orders.erase(uid)
			continue
		var o: Dictionary = orders[uid]
		o["steps"] = []
		o.erase("charge")
		var fire: Dictionary = o.get("fire", {"mode": "none"})
		if fire.get("mode") == "target" and not units.has(fire.get("target")):
			o["fire"] = {"mode": "none"}
	# Supplies are drawn as the turn begins: blocks within a supplier's radius
	# refill their ammo, a supply block beside a wagon refills its surplus, and
	# the supplier spends 1 surplus for each block it refills.
	for r: Dictionary in Sim.run_supply(state):
		var wn: String = units[r["w"]]["name"]
		var un: String = units[r["u"]]["name"]
		var pair_ids := [int(r["w"]), int(r["u"])]
		if float(r["ammo"]) > 0.0:
			_log("%s draws from %s: ammo back to %s." % [un, wn, _num(units[r["u"]]["ammo"])], pair_ids)
		if bool(r["refilled"]):
			_log("%s refills its surplus from %s." % [un, wn], pair_ids)
		if float(r["left"]) <= 0.0:
			_log("  %s has no supplies left." % wn, [int(r["w"])])
	_log("Turn %d begins." % int(state["turn"]))
	print("Turn %d begins." % int(state["turn"]))


# Cancel playback and undo all results of the unresolved turn, leaving the
# plot intact and unlocked so the players can correct and resubmit it.
func abort_to_plot(from_id: int) -> void:
	if not _is_gm(from_id) or state["phase"] == "plot":
		return
	_segment = {}
	_continuation = ""
	_move_timer.stop()
	_reviewed_shots.clear()
	_pending = {}
	_move_ctx = null
	_break_touched = {}
	_tl_gen += 1
	_held_for_gm = false
	_sent_t = 0.0
	_move_from = {}
	_carry = {}
	var map_changed := false
	if not _before_resolve.is_empty():
		var restored: Dictionary = _before_resolve["state"]
		# Keep the in-process solo dictionary and unit records stable.
		var units: Dictionary = state["units"]
		var saved_units: Dictionary = restored["units"]
		for uid: int in units.keys():
			if not saved_units.has(uid):
				units.erase(uid)
		for uid: int in saved_units:
			if units.has(uid):
				units[uid].assign(saved_units[uid])
			else:
				units[uid] = saved_units[uid]
		restored["units"] = units
		state.assign(restored)
		_refill()
		_log_meta = _before_resolve["log_meta"]
		map_changed = map_bytes != _before_resolve["map_bytes"] or map_ext != _before_resolve["map_ext"]
		map_bytes = _before_resolve["map_bytes"]
		map_ext = _before_resolve["map_ext"]
		_before_resolve = {}
	else:
		# Development checks can enter individual phases without resolving.
		state["phase"] = "plot"
		state["eng_index"] = 0
		state["round"] = 1
		for key in ["engagements", "missile_report", "recovery", "overruns"]:
			state[key] = []
		for key in ["touched", "routers", "forced", "fighters", "fought", "fled", "stopped", "breakthroughs", "ask"]:
			state[key] = {}
	state["locked"] = Defs.fresh_locks()
	_log("The Game Master rolled back the turn and returned to plotting.")
	commit()
	if map_changed:
		_broadcast_map()


static func _num(v: float) -> String:
	return Defs.fmt_num(v)


# ------------------------------------------------------------ GM editing

# A field an incoming message may set has to match the type it already has,
# so a malformed or hostile message cannot break the state.
static func _coerce(old: Variant, v: Variant) -> Variant:
	if typeof(v) == typeof(old):
		return v
	if old is float and v is int:
		return float(v)
	if old is int and v is float:
		return int(roundf(v))
	return null


func set_unit_field(from_id: int, uid: int, key: String, value: Variant) -> void:
	if state.get("movement_paused", false):
		return
	if not _is_gm(from_id) or not state["units"].has(uid):
		return
	var u: Dictionary = state["units"][uid]
	if not u.has(key) or key == "id":
		_echo(from_id)
		return
	var v: Variant = _coerce(u[key], value)
	if v == null:
		_echo(from_id)
		return
	if v is float and not is_finite(float(v)):
		_echo(from_id)
		return
	if key == "pos":
		var p: Vector2 = v
		if not is_finite(p.x) or not is_finite(p.y):
			_echo(from_id)
			return
		var mp: Dictionary = state["map"]
		v = Vector2(clampf(p.x, 0.0, float(mp["w"])), clampf(p.y, 0.0, float(mp["h"])))
	elif key == "team" and not (String(v) in Defs.TEAMS):
		_echo(from_id)
		return
	elif key == "branch" and not (String(v) in ALLOWED_BRANCHES):
		_echo(from_id)
		return
	elif key == "role" and not (String(v) in ALLOWED_ROLES):
		_echo(from_id)
		return
	elif key == "formation" and not (String(v) in ALLOWED_FORMATIONS):
		_echo(from_id)
		return
	elif key in ["w", "d"]:
		v = maxf(float(v), 0.2)
	elif key in ["magnitude", "quality"]:
		v = maxi(int(v), 1)
	elif key == "casualties":
		v = maxi(int(v), 0)
	elif key in ["density", "move", "speed", "turn_cost", "turn_speed", "back", "back_speed",
			"supply_radius", "org", "org_max", "morale", "morale_max", "stamina", "stamina_max",
			"ammo", "ammo_max", "surplus", "surplus_max", "rec_org", "rec_mor",
			"ms_short_range", "ms_medium_range", "ms_long_range"]:
		v = maxf(float(v), 0.0)
	var old_team: String = u["team"]
	var old_role: String = u["role"]
	Defs.apply_unit_field(u, key, v)
	if key in ["team", "role", "formation", "morale"]:
		_prune_charges()
	if key == "team" and String(v) != old_team:
		_drop_from_groups([uid])
		_drop_from_welds([uid])
		var allies: Array = state.get("allies", [])
		for oid: int in state["orders"]:
			var fo: Dictionary = state["orders"][oid].get("fire", {})
			if fo.get("mode") == "target" and fo.get("target") == uid and state["units"].has(oid):
				if Defs.allied(allies, state["units"][oid]["team"], String(v)):
					state["orders"][oid]["fire"] = {"mode": "none"}
		var my_fo: Dictionary = state["orders"].get(uid, {}).get("fire", {})
		if my_fo.get("mode") == "target" and state["units"].has(my_fo.get("target")):
			if Defs.allied(allies, String(v), state["units"][my_fo["target"]]["team"]):
				state["orders"][uid]["fire"] = {"mode": "none"}
	elif key == "role" and old_role == "missile" and String(v) != "missile":
		if state["orders"].has(uid):
			state["orders"][uid]["fire"] = {"mode": "none"}
	commit()


func set_zone_field(from_id: int, zid: int, key: String, value: Variant) -> void:
	if not _is_gm(from_id):
		return
	var z := find_zone(zid)
	if z.is_empty() or key == "id" or key == "poly" or not z.has(key):
		_echo(from_id)
		return
	var tmpl := Defs.new_zone(0, "rough", PackedVector2Array())
	if not tmpl.has(key):
		_echo(from_id)
		return
	var v: Variant = _coerce(z[key], value)
	if v == null:
		_echo(from_id)
		return
	if v is float and not is_finite(float(v)):
		_echo(from_id)
		return
	if key == "type" and not (String(v) in Defs.ZONE_TYPES):
		_echo(from_id)
		return
	elif key == "height":
		v = clampi(int(v), 1, 20)
	elif key == "blocks_los":
		v = Defs.los_modes({"blocks_los": v})
	elif key in ["pen_heavy", "pen_light", "pen_cav"]:
		v = clampf(float(v), -100.0, 90.0)
	elif key in ["stam_heavy", "stam_light"]:
		v = maxf(float(v), 0.0)
	z[key] = v
	commit()


func set_map_width(from_id: int, v: float) -> void:
	if not _is_gm(from_id):
		return
	if not is_finite(v):
		_echo(from_id)
		return
	state["map"]["width_mu"] = maxf(v, 1.0)
	commit()


func set_spot(from_id: int, v: float) -> void:
	if not _is_gm(from_id):
		return
	if not is_finite(v):
		_echo(from_id)
		return
	state["map"]["spot_mu"] = maxf(v, 0.0)
	commit()


func set_auto_resolve(from_id: int, on: bool) -> void:
	if not _is_gm(from_id):
		return
	state["auto_resolve"] = on
	commit()


# The Game Master allies two sides, or breaks them apart again. This can be
# done at any time, which is the whole point: sides can switch about between
# turns, or band together against a third.
func _prune_charges() -> void:
	for uid: int in state["orders"]:
		var order := get_orders(uid)
		if order.has("charge") and not Charge.eligible(state, uid, order["charge"]):
			order.erase("charge")


func set_ally(from_id: int, a: String, b: String, on: bool) -> void:
	if not _is_gm(from_id) or not (a in Defs.TEAMS) or not (b in Defs.TEAMS) or a == b:
		return
	var allies: Array = state["allies"]
	var had := -1
	for i in allies.size():
		var pair: Array = allies[i]
		if pair.size() == 2 and ((pair[0] == a and pair[1] == b) or (pair[0] == b and pair[1] == a)):
			had = i
	if on and had < 0:
		allies.append([a, b])
		_prune_charges()
	elif not on and had >= 0:
		allies.remove_at(had)
	else:
		return
	_log("%s and %s are %s." % [Defs.TEAM_NAMES[a], Defs.TEAM_NAMES[b], "allies" if on else "enemies again"])
	commit()


# Places blocks the Game Master has dragged about, in one go.
func place_units(from_id: int, poses: Array) -> void:
	if state.get("movement_paused", false):
		return
	if not _is_gm(from_id) or state["phase"] in ["move", "breakthrough", "pursue"]:
		return
	var mp: Dictionary = state["map"]
	for p in poses:
		if not (p is Dictionary) or not (p.get("id") is int) or not state["units"].has(p["id"]):
			continue
		var u: Dictionary = state["units"][p["id"]]
		var pos = p.get("pos")
		if pos is Vector2 and is_finite(pos.x) and is_finite(pos.y):
			u["pos"] = Vector2(clampf(pos.x, 0.0, float(mp["w"])), clampf(pos.y, 0.0, float(mp["h"])))
		var rot = p.get("rot")
		if Defs.num_valid(rot):
			u["rot"] = float(rot)
	commit()


func add_unit(from_id: int, team: String, pos: Vector2) -> int:
	if state.get("movement_paused", false):
		return -1
	if not _is_gm(from_id) or not (team in Defs.TEAMS):
		return -1
	var id: int = state["next_id"]
	state["next_id"] = id + 1
	state["units"][id] = Defs.new_unit(id, team, pos)
	commit()
	_notify_unit_added(from_id, id)
	return id


func duplicate_unit(from_id: int, uid: int) -> int:
	if state.get("movement_paused", false):
		return -1
	if not _is_gm(from_id) or not state["units"].has(uid):
		return -1
	var id: int = state["next_id"]
	state["next_id"] = id + 1
	var src: Dictionary = state["units"][uid]
	var u: Dictionary = src.duplicate(true)
	u["id"] = id
	u["name"] = "%s (%d)" % [str(src["name"]), id]
	var mp: Dictionary = state["map"]
	var ppm := float(mp["w"]) / maxf(float(mp["width_mu"]), 0.001)
	var offset := Sim.side(float(src["rot"])) * (Sim.span(src).x + 0.5) * ppm
	var np: Vector2 = src["pos"] + offset
	u["pos"] = Vector2(clampf(np.x, 0.0, float(mp["w"])), clampf(np.y, 0.0, float(mp["h"])))
	state["units"][id] = u
	commit()
	_notify_unit_added(from_id, id)
	return id


func delete_unit(from_id: int, uid: int) -> void:
	if state.get("movement_paused", false):
		return
	if not _is_gm(from_id) or not state["units"].has(uid):
		return
	if state["phase"] in ["move", "breakthrough", "pursue"]:
		return
	_remove_unit(uid)
	if state["phase"] == "melee":
		_seek_melee(int(state["eng_index"]))
	elif state["phase"] == "missile" and state["missile_report"].is_empty():
		_finish_volley()
		return
	elif state["phase"] == "recover" and state["recovery"].is_empty():
		_next_turn()
	commit()


# Takes a block out of the game, along with anything that referred to it.
func _remove_unit(uid: int) -> void:
	state["units"].erase(uid)
	state["orders"].erase(uid)
	for other: int in state["orders"]:
		if state["orders"][other].get("charge") == uid:
			state["orders"][other].erase("charge")
		var fire: Dictionary = state["orders"][other].get("fire", {})
		if fire.get("mode") == "target" and fire.get("target") == uid:
			state["orders"][other]["fire"] = {"mode": "none"}
	for key: String in ["touched", "routers", "forced", "fighters", "fled", "stopped"]:
		state[key].erase(uid)
	_break_touched.erase(uid)
	state["missile_report"] = state["missile_report"].filter(func(row: Dictionary) -> bool:
		return int(row.get("s", -1)) != uid and int(row.get("t", -1)) != uid)
	state["recovery"] = state["recovery"].filter(func(row: Dictionary) -> bool:
		return int(row.get("id", -1)) != uid)
	state["overruns"] = state["overruns"].filter(func(o: Dictionary) -> bool:
		return int(o.get("a", -1)) != uid and int(o.get("b", -1)) != uid)
	_prune_groups()
	_prune_welds()


# Cuts a shape out of every area it crosses. An area cut in two becomes two
# areas, each keeping the numbers of the one it came from. A shape dropped
# entirely inside an area cannot be cut out of it, and leaves it alone.
func erase_zones(from_id: int, shape: PackedVector2Array) -> void:
	if not _is_gm(from_id) or shape.size() < 3:
		return
	var out: Array = []
	var changed := 0
	for z: Dictionary in state["zones"]:
		var keep := Contours.clip_polygon(z["poly"], shape)
		if keep.is_empty():
			changed += 1
			continue
		if keep.size() == 1 and Defs.polys_same_ring(keep[0], z["poly"]):
			out.append(z)
			continue
		changed += 1
		for i in keep.size():
			var nz: Dictionary = z.duplicate(true)
			nz["poly"] = keep[i]
			# The first piece keeps the area's identity, so a selection survives.
			if i == 0:
				nz["id"] = z["id"]
			else:
				var id: int = state["next_id"]
				state["next_id"] = id + 1
				nz["id"] = id
			out.append(nz)
	if changed == 0:
		return
	# Filled in place, so anything already holding the list keeps seeing it.
	state["zones"].clear()
	state["zones"].append_array(out)
	_log("Terrain erased: %d area%s changed." % [changed, "" if changed == 1 else "s"])
	commit()


# Adds a hand-drawn terrain area and selects it for the GM who drew it.
func add_zone(from_id: int, type: String, poly: PackedVector2Array) -> int:
	if not _is_gm(from_id) or not (type in Defs.ZONE_TYPES) or poly.size() < 3:
		return -1
	for point in poly:
		if not point.is_finite():
			return -1
	var id: int = state["next_id"]
	state["next_id"] = id + 1
	state["zones"].append(Defs.new_zone(id, type, poly))
	commit()
	_notify_zone_added(from_id, id)
	return id


# Adds the areas read out of a colour-coded marker image on the GM's machine.
func marker_zones(from_id: int, zones: Array, counts: Dictionary, last: bool = true) -> void:
	if not _is_gm(from_id):
		if last:
			_notice(from_id, "The server does not have you down as the Game Master, so it ignored that terrain. Leave and join again as Game Master.")
			print("Ignored %d terrain areas from peer %d: not the Game Master." % [zones.size(), from_id])
		return
	var added := 0
	for z in zones:
		if not (z is Dictionary) or not (z.get("type") in Defs.ZONE_TYPES) or not (z.get("poly") is PackedVector2Array):
			continue
		if z["poly"].size() < 3:
			continue
		var id: int = state["next_id"]
		state["next_id"] = id + 1
		state["zones"].append(Defs.new_zone(id, z["type"], z["poly"]))
		added += 1
	if last:
		var total := _zone_batch_added + added
		_zone_batch_added = 0
		var parts: Array = []
		for t in counts:
			if str(t) in Defs.ZONE_NAMES and Defs.num_valid(counts[t]):
				parts.append("%d %s" % [int(counts[t]), Defs.ZONE_NAMES[str(t)]])
		_log("Terrain markers read: %d zones (%s)." % [total, ", ".join(parts) if not parts.is_empty() else "none"])
		commit()
	else:
		_zone_batch_added += added


func find_zone(zid: int) -> Dictionary:
	for z: Dictionary in state["zones"]:
		if z["id"] == zid:
			return z
	return {}


func delete_zone(from_id: int, zid: int) -> void:
	if not _is_gm(from_id):
		return
	var zones: Array = state["zones"]
	for i in zones.size():
		if zones[i]["id"] == zid:
			zones.remove_at(i)
			commit()
			return


# Removes every area in the list in one go.
func delete_zones(from_id: int, ids: Array) -> void:
	if not _is_gm(from_id):
		return
	var zones: Array = state["zones"]
	var removed := 0
	for i in range(zones.size() - 1, -1, -1):
		if zones[i]["id"] in ids:
			zones.remove_at(i)
			removed += 1
	if removed > 0:
		_log("Terrain erased: %d area%s removed." % [removed, "" if removed == 1 else "s"])
		commit()


# Combines several areas into one: the union of their outlines, keeping the
# numbers of the first, which is the main area of the selection. They must all
# touch, because an area here is a single piece with no holes.
func merge_zones(from_id: int, ids: Array) -> void:
	if not _is_gm(from_id):
		return
	var want: Array = []
	for zid in ids:
		if zid is int and not (zid in want) and not find_zone(zid).is_empty():
			want.append(zid)
	if want.size() < 2:
		return
	var primary: Dictionary = find_zone(want[0])
	var polys: Array = []
	for zid: int in want:
		polys.append(find_zone(zid)["poly"])
	var union := Sim.merge_polys(polys)
	if union.is_empty():
		_log("Cannot combine %d areas: they are not all touching." % want.size())
		commit()
		return
	var out: Array = []
	for z: Dictionary in state["zones"]:
		if z["id"] == primary["id"]:
			z["poly"] = union
			out.append(z)
		elif z["id"] in want:
			continue
		else:
			out.append(z)
	state["zones"].clear()
	state["zones"].append_array(out)
	_log("Combined %d areas into one." % want.size())
	commit()


func load_demo(from_id: int) -> void:
	if not _is_gm(from_id):
		return
	var mp: Dictionary = state["map"]
	var w := float(mp["w"])
	var h := float(mp["h"])
	var ppm := w / maxf(float(mp["width_mu"]), 0.001)
	var gap := 4.0 * ppm
	var setups: Array = [
		["infantry", true, "melee", "Pike"],
		["infantry", false, "missile", "Shot"],
		["cavalry", true, "melee", "Lancers"],
		["cavalry", false, "missile", "Horse Archers"],
		["other", false, "wagon", "Supply Train"],
	]
	# Where each side's column starts, left to right. Red and blue keep the
	# places they have always had; purple takes the far left and green the
	# far right, clear of the lanes the showcase rides down the middle.
	var places := {"red": 0.3, "blue": 0.7, "purple": 0.15, "green": 0.85}
	for team: String in Defs.TEAMS:
		var x := w * float(places.get(team, 0.5))
		for i in setups.size():
			var s: Array = setups[i]
			var id: int = state["next_id"]
			state["next_id"] = id + 1
			var y := h * 0.5 + (i - (setups.size() - 1) * 0.5) * gap
			var u := Defs.new_unit(id, team, Vector2(x, y))
			u["branch"] = s[0]
			u["heavy"] = s[1]
			u["role"] = s[2]
			u["name"] = "%s %s" % [Defs.TEAM_NAMES[team], s[3]]
			var mv := Defs.branch_move(s[0])
			u["move"] = mv.x
			u["speed"] = mv.y
			if s[2] == "missile" and s[0] == "cavalry":
				u["shoot_moving"] = true
				u["front_only"] = false
			state["units"][id] = u
	_log("Demo units placed.")
	commit()


# ---------------------------------------------------------- GM file uploads

# Files the Game Master sends (a map image, a scenario). They arrive in
# chunks, because a map can be several megabytes.
func file_begin(from_id: int, kind: String, ext: String, size: int) -> void:
	if not _is_gm(from_id):
		Game.rpc_id(from_id, "s_upload_result", "Only the Game Master can import files.", false)
		return
	_rx = {}
	if kind not in ["map", "scenario"] or size <= 0 or size > MAX_UPLOAD:
		Game.rpc_id(from_id, "s_upload_result", "Invalid file type or size. Maximum 64 MiB.", false)
		return
	_rx = {"sender": from_id, "kind": kind, "ext": ext, "size": size, "buf": PackedByteArray()}


func file_chunk(from_id: int, bytes: PackedByteArray) -> void:
	if not _is_gm(from_id) or _rx.get("sender") != from_id:
		return
	var buf: PackedByteArray = _rx["buf"]
	var size: int = _rx["size"]
	if bytes.size() != mini(CHUNK, size - buf.size()):
		_rx = {}
		Game.rpc_id(from_id, "s_upload_result", "Incomplete file transfer. Please retry.", false)
		return
	buf.append_array(bytes)
	_rx["buf"] = buf
	if buf.size() == size or buf.size() % Defs.FILE_WINDOW == 0:
		Game.rpc_id(from_id, "s_upload_progress", buf.size())
	if buf.size() != size:
		return
	var kind: String = _rx["kind"]
	var ext: String = _rx["ext"]
	_rx = {}
	var err := load_map_bytes(buf, ext, from_id) if kind == "map" else load_scenario_bytes(buf, from_id)
	var message := err if err != "" else "%s loaded." % kind.capitalize()
	Game.rpc_id(from_id, "s_upload_result", message, err == "")


func _notice(peer_id: int, text: String) -> void:
	if local:
		Game._srv_notice(text)
	else:
		Game.rpc_id(peer_id, "s_notice", text)


func _notify_unit_added(peer_id: int, uid: int) -> void:
	if local:
		Game._srv_unit_added(uid)
	else:
		Game.rpc_id(peer_id, "s_unit_added", uid)


func _notify_zone_added(peer_id: int, zid: int) -> void:
	if local:
		Game._srv_zone_added(zid)
	else:
		Game.rpc_id(peer_id, "s_zone_added", zid)


# ------------------------------------------------------------------ image

# Reads an image file the server has been handed, whatever its extension
# claims; returns false when it is not an image at all.
static func _decode_image(img: Image, bytes: PackedByteArray, ext: String) -> bool:
	return Defs.decode_image_bytes(img, bytes, ext)
