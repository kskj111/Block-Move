extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
const ScenarioData = preload("res://scripts/core/scenario_data.gd")


static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.is_empty():
		return {"error":"That scenario file is empty."}
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	var d: Variant = buf.get_var()
	if not ScenarioData.has_valid_header(d):
		return {"error":"That is not a BlockMove scenario file."}
	if int(d.get("version", 1)) > 1:
		return {"error":"That scenario file is from a newer version of BlockMove."}
	return {"scenario":d}


# Fills in anything a file from an older version is missing.
static func upgrade(st: Dictionary) -> Dictionary:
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
		var tmpl := Defs.new_unit(uid, uteam, Vector2.ZERO)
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
		var fo: Dictionary = st["orders"][uid].get("fire", {})
		var target: Variant = st["orders"][uid].get("charge")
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
