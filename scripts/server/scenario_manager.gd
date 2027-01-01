extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("../simulation/soldiers.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
const Commanders = preload("res://scripts/core/commanders.gd")
const ScenarioData = preload("res://scripts/core/scenario_data.gd")


const ALLOWED_FORMATIONS: Array[String] = ["line", "square", "wedge"]

static func clean_orders(o: Dictionary) -> Dictionary:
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
			if s.has("engage"):
				var opponents := Soldiers.Engage.targets(s)
				if opponents.is_empty():
					steps.pop_back()
					continue
				steps[-1] = Soldiers.Engage.order(s.p,opponents)
			elif s.get("regroup")==true:
				steps[-1] = {"p":s.p,"face":null,"back":false,"regroup":true}
			elif s.get("assault") is int and s.get("buildings") is Array and s.buildings.size()==1 and s.buildings[0] is int:
				steps[-1].buildings = [s.buildings[0]]
				steps[-1].assault = s.assault
				steps[-1].face = null
				steps[-1].back = false
			elif s.get("buildings") is Array and s.get("entry") is int and s.entry in [0,1,2,3]:
				var targets := []
				for id in s.buildings.slice(0,64):
					if id is int and id not in targets: targets.append(id)
				if not targets.is_empty():
					steps[-1].buildings = targets
					steps[-1].entry = s.entry
					steps[-1].face = null
					steps[-1].back = false
			elif s.get("brace_order")==true:
				steps[-1] = {"p":s.p,"face":null,"back":false,"brace_order":true}
			elif s.get("shape_order") is String and s.shape_order in ALLOWED_FORMATIONS:
				steps[-1]["shape_order"] = s.shape_order
			elif s.get("density_order") is int:
				steps[-1]["density_order"] = clampi(s.density_order,0,10)
			elif s.get("reform") is int and (steps[-1].face!=null or s.get("rush")==true):
				steps[-1]["reform"] = clampi(s.reform, 1, 120)
				if s.get("rush")==true: steps[-1]["rush"] = true
	# A replacement route supersedes a stationary Reform.
	if steps.size()>1: steps = steps.filter(func(step): return not step.has("regroup") and not step.has("engage"))
	var fire := {"mode": "none"}
	var rf = o.get("fire")
	if rf is Dictionary:
		if rf.get("mode") == "target" and rf.get("target") is int:
			fire = {"mode": "target", "target": rf["target"]}
			var ids := [rf.target]
			if rf.get("targets") is Array:
				for id in rf.targets:
					if id is int and id not in ids: ids.append(id)
			if ids.size()>1: fire.targets = ids
		elif rf.get("mode") == "area" and rf.get("rect") is Rect2 and rf["rect"].is_finite():
			fire = {"mode": "area", "rect": rf["rect"]}
		elif rf.get("mode") == "at_will":
			fire = {"mode": "at_will"}
	var result := {"steps": steps, "fire": fire}
	if o.get("harass_any")==true: result.harass_any = true
	if o.get("harass") is Array:
		var ids := []
		for id in o.harass:
			if id is int and id not in ids: ids.append(id)
		if not ids.is_empty(): result.harass = ids
	if o.get("h_status") is String: result.h_status = o.h_status.left(48)
	for key in ["h_pattern","h_direction","h_risk","h_once"]:
		if o.get(key) is int: result[key] = clampi(o[key],0,{"h_direction":2,"h_once":1}.get(key,3))
	if o.get("skirmish")==true:
		result.skirmish = true
		if o.get("anchor") is Vector2 and o.anchor.is_finite(): result.anchor = o.anchor
		if o.get("sk_status") is String: result.sk_status = o.sk_status.left(48)
	for key in ["sk_range","sk_radius","sk_risk"]:
		if o.get(key) is int: result[key] = clampi(o[key],0,3)
	if o.get("engage_all")==true and Soldiers.Engage.ordered(result).is_empty(): result.engage_all = true
	return result


static func prune_fire(st: Dictionary,uid: int,plan: Dictionary):
	var fire: Dictionary = plan.get("fire",{})
	if fire.get("mode")!="target" or not st.units.has(uid): return
	var ids := []
	for id in fire.get("targets",[fire.get("target")]):
		if st.units.has(id) and not Defs.allied(st.allies,st.units[uid].team,st.units[id].team): ids.append(id)
	plan.fire = {"mode":"none"} if ids.is_empty() else {"mode":"target","target":ids[0]}
	if ids.size()>1: plan.fire.targets = ids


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


# Legacy saves can omit fields and mix integer and floating point measurements.
static func _valid_fields(record: Dictionary, defaults: Dictionary) -> bool:
	for key in defaults:
		if not record.has(key): continue
		match typeof(defaults[key]):
			TYPE_FLOAT, TYPE_INT:
				if not Defs.num_valid(record[key]): return false
			TYPE_BOOL, TYPE_STRING:
				if typeof(record[key])!=typeof(defaults[key]): return false
	return true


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
	var template := Defs.new_unit(0,"red",Vector2.ZERO)
	template.merge(Soldiers.DEFAULTS)
	template.merge(Commanders.DEFAULTS)
	template.square_pitch = 0.0
	template.prior_depth = 0
	if not _valid_fields(board,Defs.new_state().map): return "Invalid map field."
	for uid in units:
		var u: Variant = units[uid]
		if not uid is int or not u is Dictionary or u.get("id",uid)!=uid:
			return "Invalid unit record."
		var pos: Variant = u.get("pos",Vector2.ZERO)
		if not pos is Vector2 or not pos.is_finite(): return "Invalid unit position."
		if not _valid_fields(u,template): return "Invalid unit field."
		if u.get("w",1)<=0 or u.get("d",1)<=0: return "Invalid unit dimensions."
		var count: Variant = u.get("soldiers",30)
		if not count is int or count<1 or count>120: return "Invalid soldier count."
		if u.has("garrison"):
			var g: Variant = u.garrison
			if not g is Dictionary or not g.get("cells") is Array or g.cells.size()<count or g.cells.size()>120:
				return "Invalid garrison roster."
			if not g.get("anchor") is Vector2 or not g.anchor.is_finite() or not Defs.num_valid(g.get("rot")) or not Defs.num_valid(g.get("pitch")) or g.pitch<=0:
				return "Invalid garrison position."
			if not g.get("inside") is int or g.inside<1 or g.inside>g.cells.size() or not g.get("split") is bool:
				return "Invalid garrison capacity."
			if g.has("slot_order"):
				if not g.slot_order is Array or g.slot_order.size()>120: return "Invalid garrison assignment."
				var indices: Array = g.slot_order.duplicate()
				if not indices.all(func(i): return i is int): return "Invalid garrison assignment."
				indices.sort()
				if indices!=range(indices.size()): return "Invalid garrison assignment."
			for slot in g.cells:
				if not slot is Dictionary or not slot.get("p") is Vector2 or not slot.p.is_finite() or not Defs.num_valid(slot.get("angle")):
					return "Invalid garrison slot."
				if not slot.get("zone") is int or not slot.get("limit") is int or not slot.get("depth",0) is int:
					return "Invalid garrison frontage."
		if u.has("commander"):
			var c: Variant = u.commander
			if not c is Dictionary or not c.get("id") is int or units.has(c.id) or attached.has(c.id):
				return "Invalid or duplicate attached commander."
			if not _valid_fields(c,template): return "Invalid attached commander field."
			attached[c.id] = true
	for uid in st.get("orders",{}):
		var order: Variant = st.orders[uid]
		if not uid is int or not order is Dictionary or not order.get("fire",{}) is Dictionary or not order.get("steps",[]) is Array:
			return "Invalid unit order."
		if order.has("received"):
			if not order.received is Dictionary or not order.received.get("steps") is Array or not order.received.get("fire") is Dictionary:
				return "Invalid received order."
			for key in ["delay","courier_mu"]:
				if not Defs.num_valid(order.get(key)) or order[key]<0: return "Invalid order travel."
		for step in order.get("steps",[])+order.get("received",{}).get("steps",[]):
			if not step is Dictionary or not step.get("p") is Vector2 or not step.p.is_finite():
				return "Invalid route waypoint."
			if step.has("buildings"):
				if not step.buildings is Array or step.buildings.is_empty() or step.buildings.size()>64:
					return "Invalid building selection."
				if not step.buildings.all(func(id): return id is int): return "Invalid building ID."
				if step.has("assault"):
					if not step.assault is int or step.buildings.size()!=1: return "Invalid assault order."
				elif not step.get("entry") is int or step.entry not in [0,1,2,3]:
					return "Invalid building order."
	for group in st.get("groups",[]):
		if not group is Array: return "Invalid unit group."
		for member in group:
			if not member is int: return "Invalid group member."
	var terrain := Defs.new_zone(0,"rough",PackedVector2Array())
	for zone in st.get("zones",[]):
		if not zone is Dictionary or not _valid_fields(zone,terrain) or not zone.get("id",0) is int: return "Invalid terrain record."
		if zone.has("poly"):
			if not zone.poly is PackedVector2Array: return "Invalid terrain polygon."
			for point: Vector2 in zone.poly:
				if not point.is_finite(): return "Invalid terrain vertex."
	return ""


# Fills in anything a file from an older version is missing.
static func upgrade(st: Dictionary) -> Dictionary:
	# Rigid clusters retired. Release members before validating their orders.
	st["welds"] = []
	# A saved scenario reopens in plotting. Keep queued steps, never the
	# old playback cursor's movement allowance or payment status.
	st.erase("brace_paid")
	st.erase("budgets")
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
			u.acceleration = maxf(u.get("momentum",10)/10.0,0.0)
			u.momentum = 0.0
		var tmpl := Defs.new_unit(uid, uteam, Vector2.ZERO)
		if not u.has("base_engagement"):
			# Keep locked engagements from an ongoing battle consistent on reload.
			u.base_engagement = 0 if u.has("expected_fighters") else Soldiers.Strength.default_engagement(u.get("branch","infantry"))
		if not u.has("brace"): u.brace = preload("../core/brace.gd").rating(u.get("name",""))
		if not u.has("anti_cavalry"): u.anti_cavalry = preload("../core/brace.gd").anti_cavalry(u.get("name",""))
		if not u.has("charge_bonus"): u.charge_bonus = Soldiers.Impact.BONUS.get(u.get("name",""),0.0)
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
		if not z.frontage is int: z.frontage = 2
		z.frontage = clampi(z.frontage,1,120)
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
		var sanitized := clean_orders(st.orders[uid])
		for field in ["harass","harass_any","h_pattern","h_direction","h_risk","h_once","h_status","skirmish","sk_range","sk_radius","sk_risk","sk_status","anchor"]: st.orders[uid].erase(field)
		st.orders[uid].merge(sanitized,true)
		var plan: Dictionary = st.orders[uid]
		Soldiers.Engage.prune(st,uid,plan)
		if plan.has("received"):
			var received := clean_orders(plan.received)
			var old_target: Variant = plan.received.get("charge")
			if old_target is int and Charge.eligible(st,uid,old_target):
				received.charge = old_target
				if plan.received.get("chase")==true: received.chase = true
			if plan.received.get("reform_target_id") is int: received.reform_target_id = plan.received.reform_target_id
			Soldiers.Engage.prune(st,uid,received)
			plan.received = received
		else:
			plan.erase("delay")
			plan.erase("courier_mu")
		prune_fire(st,uid,plan)
		if plan.has("received"): prune_fire(st,uid,plan.received)
		var target: Variant = st["orders"][uid].get("charge")
		var attachment: Variant = st.orders[uid].get("attach")
		if st.orders[uid].get("detach")!=true or not st.units[uid].has("commander"):
			st.orders[uid].erase("detach")
		if not attachment is int or not Commanders.eligible(st,uid,attachment):
			st.orders[uid].erase("attach")
		if not target is int or not Charge.eligible(st, uid, target):
			st["orders"][uid].erase("charge")
		if not st.orders[uid].has("charge") or st.orders[uid].get("chase")!=true:
			st.orders[uid].erase("chase")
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
