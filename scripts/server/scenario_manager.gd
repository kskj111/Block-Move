extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
const Commanders = preload("res://scripts/core/commanders.gd")
const ScenarioData = preload("res://scripts/core/scenario_data.gd")


static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.is_empty():
		return {"error":"That scenario file is empty."}
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var d: Variant = buf.get_var()
	if not ScenarioData.has_valid_header(d):
		return {"error":"That is not a BlockMove scenario file."}
	if not Defs.num_valid(d.get("version",1)):
		return {"error":"Invalid scenario version."}
	if int(d.get("version", 1)) > 1:
		return {"error":"That scenario file is from a newer version of BlockMove."}
	if not d.get("map_bytes",PackedByteArray()) is PackedByteArray or not d.get("map_ext","") is String:
		return {"error":"Invalid scenario image data."}
	var error := _check_state(d.state)
	if error != "": return {"error":error}
	return {"scenario":d}


# Check the structures used by upgrade before touching the running session.
# Missing fields remain valid for older saves.
static func _check_state(st: Dictionary) -> String:
	for k in ["map","units","orders"]:
		if not st.get(k,{}) is Dictionary: return "Invalid scenario field "+k
	for k in ["zones","groups","log"]:
		if not st.get(k,[]) is Array: return "Invalid scenario field "+k
	var board: Dictionary = st.get("map",{})
	for key in ["w","h","width_mu"]:
		if board.has(key) and (not Defs.num_valid(board[key]) or board[key]<=0):
			return "Invalid board dimensions."
	var units: Dictionary = st.get("units",{})
	var attached := {}
	for uid in units:
		var u: Variant = units[uid]
		if not uid is int or not u is Dictionary or u.get("id",uid)!=uid:
			return "Invalid unit record."
		var pos: Variant = u.get("pos",Vector2.ZERO)
		if not pos is Vector2 or not pos.is_finite(): return "Invalid unit position."
		for key in ["w","d","rot","momentum","acceleration"]:
			if u.has(key) and not Defs.num_valid(u[key]): return "Invalid unit measurement."
		if u.get("w",1)<=0 or u.get("d",1)<=0: return "Invalid unit dimensions."
		var count: Variant = u.get("soldiers",30)
		if not count is int or count<1 or count>120: return "Invalid soldier count."
		if u.has("commander"):
			var c: Variant = u.commander
			if not c is Dictionary or not c.get("id") is int or units.has(c.id) or attached.has(c.id):
				return "Invalid or duplicate attached commander."
			attached[c.id] = true
	for uid in st.get("orders",{}):
		var order: Variant = st.orders[uid]
		if not uid is int or not order is Dictionary or not order.get("fire",{}) is Dictionary or not order.get("steps",[]) is Array:
			return "Invalid unit order."
		for step in order.get("steps",[]):
			if not step is Dictionary or not step.get("p") is Vector2 or not step.p.is_finite():
				return "Invalid route waypoint."
	for group in st.get("groups",[]):
		if not group is Array: return "Invalid unit group."
		for member in group:
			if not member is int: return "Invalid group member."
	for zone in st.get("zones",[]):
		if not zone is Dictionary: return "Invalid terrain record."
	return ""


# Fills in anything a file from an older version is missing.
static func upgrade(st: Dictionary) -> Dictionary:
	# Rigid clusters retired. Release members before validating their orders.
	st["welds"] = []
	var base := Defs.new_state()
	for k: String in base:
		if not st.has(k):
			st[k] = base[k]
	for k: String in base["map"]:
		if not st["map"].has(k):
			st["map"][k] = base["map"][k]
	var max_id := 0
	for uid: int in st["units"].keys():
		max_id = maxi(max_id, uid)
		var u: Dictionary = st["units"][uid]
		var uteam := str(u.get("team", "red"))
		if not (uteam in Defs.TEAMS):
			uteam = "red"
			u["team"] = uteam
		# Old saves stored a fixed push rating. Keep relative acceleration,
		# without giving a newly loaded legacy formation a running start.
		if not u.has("acceleration"):
			u.acceleration = clampf(u.get("momentum",10)/10.0,0,10)
			u.momentum = 0.0
		var tmpl := Defs.new_unit(uid, uteam, Vector2.ZERO)
		if u.get("role")=="commander":
			u.soldiers = 1
			u.merge(Commanders.DEFAULTS)
		if u.has("commander"):
			u.commander.merge(Commanders.DEFAULTS)
			max_id = maxi(max_id,u.commander.id)
		for k: String in tmpl:
			if not u.has(k):
				u[k] = tmpl[k]
	var kept_zones: Array = []
	for z: Dictionary in st["zones"]:
		var ztype := str(z.get("type", "rough"))
		if not (ztype in Defs.ZONE_TYPES):
			ztype = "rough"
			z["type"] = ztype
		if not (z.get("poly") is PackedVector2Array) or z["poly"].size() < 3:
			continue
		max_id = maxi(max_id, int(z.get("id", 0)))
		var tmpl := Defs.new_zone(0, ztype, PackedVector2Array())
		for k: String in tmpl:
			if not z.has(k):
				z[k] = tmpl[k]
		if not (z["blocks_los"] is Array):
			z["blocks_los"] = Defs.los_modes(z)
		kept_zones.append(z)
	st["zones"] = kept_zones
	var clean_allies: Array = []
	if st["allies"] is Array:
		for pair in st["allies"]:
			if pair is Array and pair.size() == 2 and (pair[0] in Defs.TEAMS) and (pair[1] in Defs.TEAMS) and pair[0] != pair[1]:
				clean_allies.append([pair[0], pair[1]])
	st["allies"] = clean_allies
	for uid: int in st["orders"].keys():
		if not st["units"].has(uid):
			st["orders"].erase(uid)
			continue
		st.orders[uid].merge({"steps":[],"fire":{"mode":"none"}})
		var fo: Dictionary = st["orders"][uid].get("fire", {})
		var target: Variant = st["orders"][uid].get("charge")
		var attachment: Variant = st.orders[uid].get("attach")
		if st.orders[uid].get("detach")!=true or not st.units[uid].has("commander"):
			st.orders[uid].erase("detach")
		if not attachment is int or not Commanders.eligible(st,uid,attachment):
			st.orders[uid].erase("attach")
		if not target is int or not Charge.eligible(st, uid, target):
			st["orders"][uid].erase("charge")
		if fo.get("mode") == "target" and not st["units"].has(fo.get("target")):
			st["orders"][uid]["fire"] = {"mode": "none"}
	st["next_id"] = maxi(int(st.get("next_id", 1)), max_id + 1)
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
