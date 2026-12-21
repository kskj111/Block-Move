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

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")

const CHUNK := 48000
const LOG_MAX := 80
const MAX_UPLOAD := 64 * 1024 * 1024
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
var _carry := {}
var _rx := {}
var _move_timer: Timer
# Set while the movement is waiting at a breakthrough for the Game Master.
var _held_for_gm := false
# How much of the movement the players have already been shown.
var _sent_t := 0.0
# Where every block stood when the movement began. Each stage is run from
# these, so a ruling never changes where a stage starts, while the blocks the
# players see sit where they actually got to.
var _move_from := {}


func _ready() -> void:
	_move_timer = Timer.new()
	_move_timer.one_shot = true
	_move_timer.timeout.connect(_on_move_timeout)
	add_child(_move_timer)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


# ---------------------------------------------------------------- lifecycle

# Opens the server and returns an error to show, or "" when it is up.
func start(args: Dictionary) -> String:
	stop()
	port = int(args.get("port", str(Defs.PORT)))
	if port <= 0 or port > 65535:
		return "Bad port %s." % str(args.get("port", ""))
	gm_password = String(args.get("gm-password", ""))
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
	state = Defs.new_state()
	map_bytes = PackedByteArray()
	map_ext = ""
	peers = {1: {"name": pname, "role": "gm"}}
	peer_list = []
	_update_peer_list()
	return ""


func stop() -> void:
	if not running:
		return
	if not local and multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	if not local:
		print("BlockMove server stopped.")
	running = false
	local = false
	_move_timer.stop()
	peers = {}
	peer_list = []
	_pending = {}
	_carry = {}
	_rx = {}


# ------------------------------------------------------------------ peers

func _on_peer_disconnected(id: int) -> void:
	if not running or local or not peers.has(id):
		return
	var pname := String(peers[id]["name"])
	print("%s left." % pname)
	_log("%s left." % pname)
	peers.erase(id)
	_update_peer_list()
	commit()


func _update_peer_list() -> void:
	peer_list = []
	for id: int in peers:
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
	Game.rpc_id(peer_id, "s_refused", reason)
	get_tree().create_timer(0.5).timeout.connect(func() -> void: _drop_peer(peer_id))


func _drop_peer(peer_id: int) -> void:
	# A refused peer often hangs up on its own before the timer fires, so only
	# close a link that is still there.
	if running and not local and multiplayer.multiplayer_peer != null:
		if peer_id in multiplayer.get_peers():
			multiplayer.multiplayer_peer.disconnect_peer(peer_id)


func _is_gm(from_id: int) -> bool:
	return peers.has(from_id) and peers[from_id]["role"] == "gm"


# ------------------------------------------------------------------- RPCs

@rpc("any_peer", "call_remote", "reliable")
func c_hello(pname: String, want: String, password: String) -> void:
	if not running or local:
		return
	var id := multiplayer.get_remote_sender_id()
	if peers.has(id):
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
	Game.rpc_id(id, "s_hello_ok", want)
	_send_map(id)
	print("%s joined as %s." % [pname, Defs.role_name(want)])
	_log("%s joined as %s." % [pname, Defs.role_name(want)])
	_update_peer_list()
	commit()


@rpc("any_peer", "call_remote", "reliable")
func c_set_orders(uid: int, o: Dictionary) -> void:
	set_orders(multiplayer.get_remote_sender_id(), uid, o)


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
func c_gm_unit_field(uid: int, key: String, value: Variant) -> void:
	set_unit_field(multiplayer.get_remote_sender_id(), uid, key, value)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_zone_field(zid: int, key: String, value: Variant) -> void:
	set_zone_field(multiplayer.get_remote_sender_id(), zid, key, value)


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
func c_gm_missile(rows: Array) -> void:
	apply_missile(multiplayer.get_remote_sender_id(), rows)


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
func c_gm_file_begin(kind: String, ext: String) -> void:
	file_begin(multiplayer.get_remote_sender_id(), kind, ext)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_file_chunk(bytes: PackedByteArray) -> void:
	file_chunk(multiplayer.get_remote_sender_id(), bytes)


@rpc("any_peer", "call_remote", "reliable")
func c_gm_file_end() -> void:
	file_end(multiplayer.get_remote_sender_id())


# ------------------------------------------------------------- state sync

# Sends a state update to every client, each filtered to what they may see.
func commit() -> void:
	if local:
		Game._srv_state(state)
		return
	for id: int in peers:
		Game.rpc_id(id, "s_state", _state_for(peers[id]["role"]))


# Solo: the client sees the state it shares with this server. Networked: a
# change a client made itself is sent straight back to it, so it does not have
# to wait for the next full commit to see its own orders.
func _echo(from_id: int) -> void:
	if local:
		Game._srv_state(state)
	elif peers.has(from_id):
		Game.rpc_id(from_id, "s_state", _state_for(peers[from_id]["role"]))


# Marks the state changed without sending anything: for live drags, which only
# matter to the machine doing the dragging.
func touch() -> void:
	if local:
		Game._srv_state(state)


# The blocks a side can see: its own and its allies', and any enemy block one
# of its own can spot. With the map's spotting distance at 0 the fog is off and
# all are shown.
func _visible_units(team: String) -> Dictionary:
	var base := float(state["map"].get("spot_mu", 0.0))
	if base <= 0.0:
		return state["units"]
	var wd := Sim.make_world(state)
	var mine: Array = []
	var out := {}
	for uid: int in state["units"]:
		# Allied blocks are shown as freely as a side's own.
		if Defs.allied(wd.allies, state["units"][uid]["team"], team):
			out[uid] = state["units"][uid]
			if state["units"][uid]["team"] == team:
				mine.append(uid)
	if mine.is_empty():
		return out
	var ranges := {}
	for m: int in mine:
		ranges[m] = Sim.spot_range(wd, state["units"][m], base)
	for uid: int in state["units"]:
		if out.has(uid):
			continue
		for m: int in mine:
			if Sim.can_see(wd, state["units"][m], state["units"][uid], float(ranges[m])):
				out[uid] = state["units"][uid]
				break
	return out


func _state_for(r: String) -> Dictionary:
	var s := state.duplicate(false)
	# A player sees their own side's orders; a spectator none at all. The Game
	# Master sees every order, because they plot for any side.
	if r in Defs.TEAMS:
		var visible := {}
		for uid: int in state["orders"]:
			if state["units"].has(uid) and state["units"][uid]["team"] == r:
				visible[uid] = state["orders"][uid]
		s["orders"] = visible
	elif r != "gm":
		s["orders"] = {}
	# A player only sees their own side's formations and welds.
	if r in Defs.TEAMS:
		var mine: Array = []
		for g: Array in state["groups"]:
			if not g.is_empty() and state["units"].has(g[0]) and state["units"][g[0]]["team"] == r:
				mine.append(g)
		s["groups"] = mine
		var welds: Array = []
		for w: Array in state["welds"]:
			if not w.is_empty() and state["units"].has(w[0]) and state["units"][w[0]]["team"] == r:
				welds.append(w)
		s["welds"] = welds
		# Fog of war: the enemy blocks this side cannot spot are left out.
		s["units"] = _visible_units(r)
	return s


func _log(text: String) -> void:
	var lg: Array = state["log"]
	lg.append(text)
	while lg.size() > LOG_MAX:
		lg.pop_front()


# ------------------------------------------------------------------- map

# Sends the map image to one client, in chunks the network can carry.
func _send_map(peer_id: int) -> void:
	if local:
		Game._srv_map(map_ext, map_bytes)
		return
	Game.rpc_id(peer_id, "s_map_begin", map_ext)
	var off := 0
	while off < map_bytes.size():
		var n := mini(CHUNK, map_bytes.size() - off)
		Game.rpc_id(peer_id, "s_map_chunk", map_bytes.slice(off, off + n))
		off += n
	Game.rpc_id(peer_id, "s_map_end")


func _broadcast_map() -> void:
	if local:
		Game._srv_map(map_ext, map_bytes)
		return
	for id: int in peers:
		_send_map(id)


# Takes a map image (already uploaded by the Game Master) and makes it the
# map. Returns "" on success, or what is wrong with the file.
func load_map_bytes(bytes: PackedByteArray, ext: String) -> String:
	var img := Image.new()
	if not _decode_image(img, bytes, ext):
		return "That file is not a PNG, JPG, WebP or BMP image."
	map_bytes = bytes
	map_ext = ext
	state["map"]["w"] = float(img.get_width())
	state["map"]["h"] = float(img.get_height())
	state["map"]["has_image"] = true
	_log("The Game Master loaded a map image.")
	print("Map loaded: %d x %d pixels." % [img.get_width(), img.get_height()])
	_broadcast_map()
	commit()
	return ""


# --------------------------------------------------------------- scenarios

func load_scenario_bytes(bytes: PackedByteArray) -> String:
	if bytes.is_empty():
		return "That scenario file is empty."
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var d: Variant = buf.get_var()
	if not (d is Dictionary) or d.get("magic") != "BlockMove" or not (d.get("state") is Dictionary):
		return "That is not a BlockMove scenario file."
	state = _upgrade(d["state"])
	_prune_groups()
	_prune_welds()
	map_bytes = d.get("map_bytes", PackedByteArray())
	map_ext = d.get("map_ext", "")
	_pending = {}
	_log("Scenario loaded.")
	print("Scenario loaded.")
	_broadcast_map()
	commit()
	return ""


func _load_scenario_file(path: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return "could not read %s." % path
	return load_scenario_bytes(bytes)


# Fills in anything a file from an older version is missing.
func _upgrade(st: Dictionary) -> Dictionary:
	var base := Defs.new_state()
	for k: String in base:
		if not st.has(k):
			st[k] = base[k]
	for k: String in base["map"]:
		if not st["map"].has(k):
			st["map"][k] = base["map"][k]
	for uid: int in st["units"]:
		var u: Dictionary = st["units"][uid]
		var tmpl := Defs.new_unit(uid, u.get("team", "red"), Vector2.ZERO)
		for k: String in tmpl:
			if not u.has(k):
				u[k] = tmpl[k]
	for z: Dictionary in st["zones"]:
		# A saved area keeps its own numbers; anything an older file is missing
		# comes from the defaults of that kind of area.
		var tmpl := Defs.new_zone(0, str(z.get("type", "rough")), PackedVector2Array())
		for k: String in tmpl:
			if not z.has(k):
				z[k] = tmpl[k]
		# Line of sight used to be a tick box, then a single choice.
		if not (z["blocks_los"] is Array):
			z["blocks_los"] = Defs.los_modes(z)
	if st["phase"] != "plot":
		st["phase"] = "plot"
		st["engagements"] = []
		st["missile_report"] = []
		st["recovery"] = []
		st["touched"] = {}
		st["routers"] = {}
		st["forced"] = {}
		st["fighters"] = {}
		st["round"] = 1
		st["overruns"] = []
		st["fought"] = {}
		st["fled"] = {}
		st["stopped"] = {}
	st["locked"] = Defs.fresh_locks()
	return st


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
			if steps.size() >= 40 or not (s is Dictionary) or not (s.get("p") is Vector2):
				continue
			var face = s.get("face")
			steps.append({
				"p": s["p"],
				"back": s.get("back") == true,
				"face": float(face) if (face is float or face is int) else null,
			})
	var fire := {"mode": "none"}
	var rf = o.get("fire")
	if rf is Dictionary:
		if rf.get("mode") == "target" and rf.get("target") is int:
			fire = {"mode": "target", "target": rf["target"]}
		elif rf.get("mode") == "area" and rf.get("rect") is Rect2:
			fire = {"mode": "area", "rect": rf["rect"]}
		elif rf.get("mode") == "at_will":
			fire = {"mode": "at_will"}
	return {"steps": steps, "fire": fire}


func set_orders(from_id: int, uid: int, o: Dictionary) -> void:
	if not peers.has(from_id):
		return
	if state["phase"] != "plot" or not state["units"].has(uid):
		return
	if Defs.is_routing(state["units"][uid]):
		return
	var r: String = peers[from_id]["role"]
	if r == "gm":
		state["orders"][uid] = _clean_orders(o)
		_echo(from_id)
		return
	if not (r in Defs.TEAMS):
		return
	if state["units"][uid]["team"] != r or state["locked"][r]:
		return
	state["orders"][uid] = _clean_orders(o)
	_echo(from_id)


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
		own = ids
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
	for uid: int in ids:
		if not state["units"].has(uid):
			continue
		team = state["units"][uid]["team"]
		if not (uid in want):
			want.append(uid)
	want = want.filter(func(uid: int) -> bool: return state["units"][uid]["team"] == team)
	want.sort()
	if want.size() < 2:
		return
	var same := false
	for g: Array in state["groups"]:
		if g == want:
			same = true
	_drop_from_groups(want)
	if same:
		_log("Group of %d broken up." % want.size())
	else:
		state["groups"].append(want)
		_log("Group of %d formed." % want.size())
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
		own = ids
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
	for uid: int in ids:
		if not state["units"].has(uid):
			continue
		team = state["units"][uid]["team"]
		if not (uid in want):
			want.append(uid)
	want = want.filter(func(uid: int) -> bool: return state["units"][uid]["team"] == team)
	want.sort()
	if want.size() == 1:
		# One block on its own can only mean "let this one out of its weld".
		var members: Array = weld_members(want[0])
		if members.size() >= 2:
			_drop_from_welds(members)
			_log("Weld of %d broken up." % members.size())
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
		_log("Weld of %d broken up." % want.size())
		commit()
		return
	if not Sim.all_touching(Sim.make_world(state), state["units"], want):
		_log("Cannot weld %d blocks: they are not all touching each other." % want.size())
		commit()
		return
	state["welds"].append(want)
	_log("Weld of %d blocks formed; they turn as one body." % want.size())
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
	_log("%s is in %s formation." % [u["name"], "square" if f == "square" else ("wedge" if f == "wedge" else "line")])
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
	# Blocks already routing as the turn starts run in the movement phase;
	# anything that breaks later in the turn runs in the pursuit step.
	var fled := {}
	for uid: int in state["units"]:
		if Defs.is_routing(state["units"][uid]):
			fled[uid] = true
	state["fled"] = fled
	state["stopped"] = {}
	# A block that is given no move this turn has come to a halt, so its run of
	# continuous movement starts again from nothing.
	for uid: int in state["units"]:
		var u: Dictionary = state["units"][uid]
		if Defs.is_routing(u):
			continue
		var steps: Array = state["orders"].get(uid, {}).get("steps", [])
		if steps.is_empty():
			u["run_mu"] = 0.0
	state["round"] = 1
	state["fought"] = {}
	state["overruns"] = []
	_carry = {}
	state["breakthroughs"] = {}
	state["ask"] = {}
	_sent_t = 0.0
	_move_from = {}
	for uid: int in state["units"]:
		var u: Dictionary = state["units"][uid]
		_move_from[uid] = {"pos": u["pos"], "rot": u["rot"]}
	state["locked"] = Defs.fresh_locks(true)
	_run_move_stage()


# Puts every block back where the movement began, so each stage can be run from
# the top again whatever has been ruled since.
func _restore_move_start() -> void:
	var units: Dictionary = state["units"]
	var stopped: Dictionary = state.get("stopped", {})
	for uid: int in _move_from:
		# A block that broke part-way through holds the spot it reached; every
		# other block goes back so the stage runs the same way it did before.
		if units.has(uid) and not stopped.has(uid):
			units[uid]["pos"] = _move_from[uid]["pos"]
			units[uid]["rot"] = _move_from[uid]["rot"]


# Puts where every block got to into the state the players are sent, so the map
# is right at a breakthrough screen and nothing jumps back when a ruling is
# made. The movement itself always runs on from the positions it began at.
func _write_reached() -> void:
	var units: Dictionary = state["units"]
	var final: Dictionary = _pending.get("final", {})
	for uid: int in final:
		if units.has(uid):
			units[uid]["pos"] = final[uid]["pos"]
			units[uid]["rot"] = final[uid]["rot"]


# Runs the movement as far as the next block a wedge is driving into, or to the
# end of the phase. What has happened is shown to the players either way; where
# a wedge is held up, the movement waits there for the Game Master's ruling.
func _run_move_stage() -> void:
	_restore_move_start()
	_pending = Sim.run(state)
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
		state["ask"] = ask
		_held_for_gm = true
		_log("%s drives into %s: the Game Master rules on the breakthrough." % [ask["a_name"], ask["b_name"]])
	var tl := {"frames": _pending["frames"], "shots": _pending["shots"],
		"duration": float(_pending["duration"]), "append": append}
	_sent_t = float(_pending["duration"])
	# The animation goes out before the new positions, so the blocks the players
	# are watching carry on from where they were rather than jumping to where
	# this stage ends and then starting again.
	_play_timeline(tl)
	commit()


# The first wedge still driving into a block nobody has ruled on.
func _next_attempt() -> Dictionary:
	var att: Dictionary = _pending.get("attempts", {})
	var units: Dictionary = state["units"]
	var out := {}
	var best := 1 << 30
	for key: String in att:
		if state["breakthroughs"].has(key):
			continue
		var e: Dictionary = att[key]
		if not units.has(e["a"]) or not units.has(e["b"]):
			continue
		var a := int(e["a"])
		var b := int(e["b"])
		if a < best:
			best = a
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


# The Game Master's ruling on one breakthrough: what each side takes, and
# whether the wedge gets through.
func apply_breakthrough(from_id: int, d: Dictionary) -> void:
	if not _is_gm(from_id) or state["phase"] != "breakthrough":
		return
	var ask: Dictionary = state["ask"]
	if ask.is_empty():
		return
	var units: Dictionary = state["units"]
	var a := int(ask["a"])
	var b := int(ask["b"])
	if not units.has(a) or not units.has(b):
		state["ask"] = {}
		_run_move_stage()
		return
	var through: bool = bool(d.get("through", true))
	state["breakthroughs"]["%d:%d" % [a, b]] = "through" if through else "stop"
	_log("Breakthrough: %s %s %s." % [
		units[a]["name"], "breaks through" if through else "is held up by", units[b]["name"]])
	if not d.get("skip", false):
		_damage(b, float(d.get("a_org", 0.0)), float(d.get("a_mor", 0.0)))
		_damage(a, float(d.get("b_org", 0.0)), float(d.get("b_mor", 0.0)))
	# A wedge broken by what it took holds the ground it reached, locked with
	# the block, rather than being run back to where it started the move and
	# sent off from there. It still flees in the pursuit step.
	if units.has(a) and Defs.is_routing(units[a]):
		state["stopped"][a] = true
	state["ask"] = {}
	commit()
	_run_move_stage()


# Sends a movement timeline out and waits for it to play before the phase is
# ended. With append set, the clients carry on from where they are rather than
# starting the animation again.
func _play_timeline(tl: Dictionary) -> void:
	if local:
		Game._srv_timeline(tl)
	else:
		for id: int in peers:
			Game.rpc_id(id, "s_timeline", tl)
	_move_timer.start(float(tl.get("duration", 0.0)) + MOVE_GRACE)


func _on_move_timeout() -> void:
	# Held up at a breakthrough: the turn waits for the Game Master.
	if _held_for_gm:
		return
	movement_finished()


# The movement a phase has played out. Runs the next step of the turn: the
# missile report, the melee, or the pursuit after a melee.
func movement_finished() -> void:
	if not (state["phase"] in ["move", "pursue"]):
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
		# How far this block has come in one unbroken run. It builds up turn
		# after turn, so a charge can be judged on the ground it covered, and
		# starts again from nothing the turn it stands still.
		if float(f.get("moved", 0.0)) > 0.01:
			u["run_mu"] = float(u.get("run_mu", 0.0)) + float(f["moved"])
	state["overruns"] = _pending.get("overruns", [])
	if pursuit:
		_carry = _pending.get("leftover", {})
		_pending = {}
		state["round"] = int(state["round"]) + 1
		_begin_melee()
		commit()
		return
	for uid: int in state["orders"]:
		state["orders"][uid]["steps"] = []
	var report: Array = []
	var touched := {}
	for row: Dictionary in _pending.get("missile", []):
		if units.has(row["s"]) and units.has(row["t"]):
			report.append(row)
			touched[row["t"]] = true
			touched[row["s"]] = true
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
		_log("  %s's organization collapses; %s carries over into morale." % [u["name"], _num(over)])
	elif over > 0.0:
		_log("  %s has no organization left: %s goes straight to morale." % [u["name"], _num(over)])
	if had_org and float(u["org"]) <= 0.0:
		_take_casualty(uid, "organization gone")
	if state["units"].has(uid) and had_mor and float(u["morale"]) <= 0.0:
		_log("  %s breaks and routs." % u["name"])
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
	_log("  %s takes a casualty marker (%s): %d of %d." % [u["name"], reason, n, mag])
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
			u["name"], _num(w), _num(d), _num(float(u["w"])), _num(float(u["d"]))])
		_remove_unit(uid)
		return
	_log("  %s is cut down in size: %s x %s MU becomes %s x %s MU, and its magnitude falls to %d." % [
		u["name"], _num(w), _num(d), _num(float(u["w"])), _num(float(u["d"])), mag - 1])


func apply_missile(from_id: int, rows: Array) -> void:
	if not _is_gm(from_id) or state["phase"] != "missile":
		return
	var units: Dictionary = state["units"]
	var fired := {}
	for row in rows:
		if not (row is Dictionary) or not units.has(row.get("s")) or not units.has(row.get("t")):
			continue
		if not (row.get("org") is float or row.get("org") is int) or not (row.get("mor") is float or row.get("mor") is int):
			continue
		var org := float(row["org"])
		var mor := float(row["mor"])
		fired[int(row["s"])] = true
		_log("%s shot %s at %s range: %s org, %s morale." % [
			units[row["s"]]["name"], units[row["t"]]["name"], str(row.get("band", "?")), _num(org), _num(mor)])
		_damage(row["t"], org, mor)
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
			_log("  %s has fired its last shot." % u["name"])
	state["missile_report"] = []
	_begin_melee()
	commit()


static func _pair_key(a: int, b: int) -> String:
	return "%d:%d" % [mini(a, b), maxi(a, b)]


# Works out who is fighting. After the pursuit step this runs a second time,
# for new contacts and breakthroughs only; pairs that already fought stay out.
func _begin_melee() -> void:
	var units: Dictionary = state["units"]
	var second: bool = int(state["round"]) > 1
	var wd := Sim.make_world(state)
	var engs: Array = Sim.find_engagements(state)
	var seen := {}
	for e: Dictionary in engs:
		seen[_pair_key(e["a"], e["b"])] = true
	# Blocks that went through an enemy rather than stopping against it - cavalry
	# riding down a routed block, a wedge punching clean through one - fight it
	# even though they are no longer touching by the time the movement ends.
	for o: Dictionary in state["overruns"]:
		var key := _pair_key(o["a"], o["b"])
		if seen.has(key) or not units.has(o["a"]) or not units.has(o["b"]):
			continue
		seen[key] = true
		engs.append(Sim.pass_through_engagement(wd, units, o))
	var fought: Dictionary = state["fought"]
	if second:
		engs = engs.filter(func(e: Dictionary) -> bool: return not fought.has(_pair_key(e["a"], e["b"])))
	# The quickest blocks fight first, so a fast block can settle its fight
	# before a slower one has struck.
	Sim.sort_engagements(engs, units)
	for e: Dictionary in engs:
		fought[_pair_key(e["a"], e["b"])] = true
	state["engagements"] = engs
	state["eng_index"] = 0
	var touched: Dictionary = state["touched"]
	# Note which blocks start the melee already routing, and which of them are caught in a fight.
	var routers := {}
	for uid: int in units:
		if Defs.is_routing(units[uid]):
			routers[uid] = true
	var forced: Dictionary = state["forced"] if second else {}
	for e: Dictionary in engs:
		touched[e["a"]] = true
		touched[e["b"]] = true
		for key: String in ["a", "b"]:
			if routers.has(e[key]):
				forced[e[key]] = true
	state["routers"] = routers
	state["forced"] = forced
	if engs.is_empty():
		_after_melee()
	else:
		state["phase"] = "melee"


# After the fighting comes the pursuit step, and another one after each melee
# that follows it, so a charge can keep rolling while anything gives way.
func _after_melee() -> void:
	if _begin_pursuit():
		return
	_begin_recovery()


# Blocks that broke this turn flee, and blocks whose orders were cut short
# (held up by something that is now gone) carry on. Returns false if nothing would move.
func _begin_pursuit() -> bool:
	# A charge cannot roll on for ever; this is a guard, not a rule of play.
	if int(state["round"]) >= 8:
		return false
	var res := Sim.run_pursuit(state, _carry, state["fled"])
	if not res["moved"]:
		return false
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
	_play_timeline.call_deferred(tl)
	return true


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
		if not (row.get("org") is float or row.get("org") is int) or not (row.get("mor") is float or row.get("mor") is int):
			continue
		var u: Dictionary = units[row["id"]]
		var org := minf(float(row["org"]), maxf(0.0, float(u["org_max"]) - float(u["org"])))
		var mor := minf(float(row["mor"]), maxf(0.0, float(u["morale_max"]) - float(u["morale"])))
		if org <= 0.0 and mor <= 0.0:
			continue
		var was_routing := Defs.is_routing(u)
		u["org"] = float(u["org"]) + org
		u["morale"] = float(u["morale"]) + mor
		_log("%s recovered %s org, %s morale." % [u["name"], _num(org), _num(mor)])
		if was_routing and not Defs.is_routing(u):
			_log("  %s rallies." % u["name"])
	state["recovery"] = []
	_next_turn()
	commit()


# d holds what a deals to b (a_org, a_mor, a_lvl) and what b deals to a.
func apply_melee(from_id: int, d: Dictionary) -> void:
	if not _is_gm(from_id) or state["phase"] != "melee":
		return
	var engs: Array = state["engagements"]
	var idx: int = state["eng_index"]
	var units: Dictionary = state["units"]
	if idx < engs.size():
		var e: Dictionary = engs[idx]
		if units.has(e["a"]) and units.has(e["b"]):
			var an: String = units[e["a"]]["name"]
			var bn: String = units[e["b"]]["name"]
			for key: String in ["a", "b"]:
				if state["routers"].has(e[key]):
					var u: Dictionary = units[e[key]]
					var n := int(u["rout_fights"])
					_log("%s is routing and was forced to fight (%s)." % [
						u["name"], "the first turn since it broke" if n == 0 else "already fought %d turn%s while routing" % [n, "" if n == 1 else "s"]])
					_take_casualty(e[key], "made to fight while routing")
			if d.get("skip", false):
				_log("Melee %s vs %s: no damage." % [an, bn])
			else:
				# The marker for fighting while routing can annihilate a block
				# outright, so each side strikes only while it is still there.
				if units.has(e["a"]) and units.has(e["b"]):
					_log("Melee: %s dealt %s org, %s morale to %s (%s)." % [
						an, _num(d["a_org"]), _num(d["a_mor"]), bn, d["a_lvl"]])
					_damage(e["b"], float(d["a_org"]), float(d["a_mor"]))
				if e["mutual"] and units.has(e["b"]) and units.has(e["a"]):
					_log("Melee: %s dealt %s org, %s morale to %s (%s)." % [
						bn, _num(d["b_org"]), _num(d["b_mor"]), an, d["b_lvl"]])
					_damage(e["a"], float(d["b_org"]), float(d["b_mor"]))
			# The Game Master can rule that a block is simply gone.
			for key: String in ["a", "b"]:
				if d.get(key + "_kill", false) and units.has(e[key]):
					_log("  %s is annihilated, ground into paste." % units[e[key]]["name"])
					_remove_unit(e[key])
			# Fighting is heavy work: a block loses 1 stamina every other turn
			# of it, counting the turns it has fought running.
			for key: String in ["a", "b"]:
				if units.has(e[key]):
					var wu: Dictionary = units[e[key]]
					wu["fight_turns"] = int(wu["fight_turns"]) + 1
					state["fighters"][e[key]] = true
					var n := int(wu["fight_turns"])
					if n % 2 == 0:
						var before := float(wu["stamina"])
						wu["stamina"] = maxf(0.0, before - 1.0)
						if before > 0.0:
							_log("  %s has fought %d turns running: 1 stamina." % [wu["name"], n])
	idx += 1
	while idx < engs.size() and not (units.has(engs[idx]["a"]) and units.has(engs[idx]["b"])):
		idx += 1
	state["eng_index"] = idx
	if idx >= engs.size():
		_after_melee()
	commit()


func _next_turn() -> void:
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
		var fire: Dictionary = o.get("fire", {"mode": "none"})
		if fire.get("mode") == "target" and not units.has(fire.get("target")):
			o["fire"] = {"mode": "none"}
	# Supplies are drawn as the turn begins: blocks within a supplier's radius
	# refill their ammo, a supply block beside a wagon refills its surplus, and
	# the supplier spends 1 surplus for each block it refills.
	for r: Dictionary in Sim.run_supply(state):
		var wn: String = units[r["w"]]["name"]
		var un: String = units[r["u"]]["name"]
		if float(r["ammo"]) > 0.0:
			_log("%s draws from %s: ammo back to %s." % [un, wn, _num(units[r["u"]]["ammo"])])
		if bool(r["refilled"]):
			_log("%s refills its surplus from %s." % [un, wn])
		if float(r["left"]) <= 0.0:
			_log("  %s has no supplies left." % wn)
	_log("Turn %d begins." % int(state["turn"]))
	print("Turn %d begins." % int(state["turn"]))


# Emergency exit for the GM: drop whatever is being resolved and go back to plotting.
func abort_to_plot(from_id: int) -> void:
	if not _is_gm(from_id) or state["phase"] == "plot":
		return
	_move_timer.stop()
	_pending = {}
	state["phase"] = "plot"
	state["locked"] = Defs.fresh_locks()
	state["engagements"] = []
	state["missile_report"] = []
	state["recovery"] = []
	state["touched"] = {}
	state["routers"] = {}
	state["forced"] = {}
	state["fighters"] = {}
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
	_log("The Game Master returned the game to plotting.")
	commit()


static func _num(v: float) -> String:
	if absf(v - roundf(v)) < 0.005:
		return str(int(roundf(v)))
	return "%.1f" % v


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
	if not _is_gm(from_id) or not state["units"].has(uid):
		return
	var u: Dictionary = state["units"][uid]
	if not u.has(key) or key == "id":
		return
	var v: Variant = _coerce(u[key], value)
	if v == null:
		return
	Defs.apply_unit_field(u, key, v)
	commit()


func set_zone_field(from_id: int, zid: int, key: String, value: Variant) -> void:
	if not _is_gm(from_id):
		return
	var z := find_zone(zid)
	if z.is_empty() or key == "id" or key == "poly" or not z.has(key):
		return
	var tmpl := Defs.new_zone(0, "rough", PackedVector2Array())
	if not tmpl.has(key):
		return
	var v: Variant = _coerce(z[key], value)
	if v == null:
		return
	z[key] = v
	commit()


func set_map_width(from_id: int, v: float) -> void:
	if not _is_gm(from_id):
		return
	state["map"]["width_mu"] = maxf(v, 1.0)
	commit()


func set_spot(from_id: int, v: float) -> void:
	if not _is_gm(from_id):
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
	elif not on and had >= 0:
		allies.remove_at(had)
	else:
		return
	_log("%s and %s are %s." % [Defs.TEAM_NAMES[a], Defs.TEAM_NAMES[b], "allies" if on else "enemies again"])
	commit()


# Places blocks the Game Master has dragged about, in one go.
func place_units(from_id: int, poses: Array) -> void:
	if not _is_gm(from_id) or state["phase"] == "move":
		return
	var mp: Dictionary = state["map"]
	for p in poses:
		if not (p is Dictionary) or not (p.get("id") is int) or not state["units"].has(p["id"]):
			continue
		var u: Dictionary = state["units"][p["id"]]
		var pos = p.get("pos")
		if pos is Vector2:
			u["pos"] = Vector2(clampf(pos.x, 0.0, float(mp["w"])), clampf(pos.y, 0.0, float(mp["h"])))
		var rot = p.get("rot")
		if rot is float or rot is int:
			u["rot"] = float(rot)
	commit()


func add_unit(from_id: int, team: String, pos: Vector2) -> int:
	if not _is_gm(from_id) or not (team in Defs.TEAMS):
		return -1
	var id: int = state["next_id"]
	state["next_id"] = id + 1
	state["units"][id] = Defs.new_unit(id, team, pos)
	commit()
	_notify_unit_added(from_id, id)
	return id


func duplicate_unit(from_id: int, uid: int) -> int:
	if not _is_gm(from_id) or not state["units"].has(uid):
		return -1
	var id: int = state["next_id"]
	state["next_id"] = id + 1
	var src: Dictionary = state["units"][uid]
	var u: Dictionary = src.duplicate(true)
	u["id"] = id
	var ppm := float(state["map"]["w"]) / maxf(float(state["map"]["width_mu"]), 0.001)
	var offset := Sim.side(float(src["rot"])) * (Sim.span(src).x + 0.5) * ppm
	u["pos"] = src["pos"] + offset
	state["units"][id] = u
	commit()
	_notify_unit_added(from_id, id)
	return id


func delete_unit(from_id: int, uid: int) -> void:
	if not _is_gm(from_id) or not state["units"].has(uid):
		return
	_remove_unit(uid)
	commit()


# Takes a block out of the game, along with anything that referred to it.
func _remove_unit(uid: int) -> void:
	state["units"].erase(uid)
	state["orders"].erase(uid)
	for other: int in state["orders"]:
		var fire: Dictionary = state["orders"][other].get("fire", {})
		if fire.get("mode") == "target" and fire.get("target") == uid:
			state["orders"][other]["fire"] = {"mode": "none"}
	for key: String in ["touched", "routers", "forced", "fighters"]:
		state[key].erase(uid)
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
		var parts: Array = Geometry2D.clip_polygons(z["poly"], shape)
		var keep: Array = []
		for p: PackedVector2Array in parts:
			if p.size() >= 3 and _is_outer_contour(parts, p):
				keep.append(p)
		if keep.is_empty():
			changed += 1
			continue
		if keep.size() == 1 and keep[0] == z["poly"]:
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


# True for the outside of a shape rather than a hole cut into it.
static func _is_outer_contour(parts: Array, p: PackedVector2Array) -> bool:
	var depth := 0
	for q: PackedVector2Array in parts:
		if q != p and Geometry2D.is_point_in_polygon(p[0], q):
			depth += 1
	return depth % 2 == 0


func add_zone(from_id: int, type: String, poly: PackedVector2Array) -> int:
	if not _is_gm(from_id) or not (type in Defs.ZONE_TYPES) or poly.size() < 3:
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
	var parts: Array = []
	for t: String in counts:
		parts.append("%d %s" % [int(counts[t]), Defs.ZONE_NAMES[t]])
	if last:
		_log("Terrain markers read: %d zones (%s)." % [added, ", ".join(parts) if not parts.is_empty() else "none"])
		commit()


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
func file_begin(from_id: int, kind: String, ext: String) -> void:
	if not _is_gm(from_id):
		# Silence here looks exactly like the game being broken, so say so.
		_notice(from_id, "The server does not have you down as the Game Master, so it ignored that file. Leave and join again as Game Master.")
		print("Ignored a %s file from peer %d: not the Game Master." % [kind, from_id])
		return
	if not (kind in ["map", "scenario"]):
		_notice(from_id, "The server does not know what to do with a file of kind \"%s\"." % kind)
		return
	_rx = {"kind": kind, "ext": ext, "buf": PackedByteArray()}


func file_chunk(from_id: int, bytes: PackedByteArray) -> void:
	if not _is_gm(from_id) or _rx.is_empty():
		return
	var buf: PackedByteArray = _rx["buf"]
	if buf.size() + bytes.size() > MAX_UPLOAD:
		_rx = {}
		_notice(from_id, "That file is too big for the server.")
		return
	buf.append_array(bytes)
	_rx["buf"] = buf


func file_end(from_id: int) -> void:
	if not _is_gm(from_id) or _rx.is_empty():
		return
	var kind: String = _rx["kind"]
	var ext: String = _rx["ext"]
	var buf: PackedByteArray = _rx["buf"]
	_rx = {}
	var err := ""
	if kind == "map":
		err = load_map_bytes(buf, ext)
		_notice(from_id, err if err != "" else "Map loaded.")
	else:
		err = load_scenario_bytes(buf)
		_notice(from_id, err if err != "" else "Scenario loaded.")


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
