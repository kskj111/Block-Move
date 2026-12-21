extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const TerrainData = preload("res://scripts/core/terrain_data.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const Visibility = preload("res://scripts/simulation/visibility.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")


static func eligible(state: Dictionary, uid: int, target: int) -> bool:
	var units: Dictionary = state["units"]
	if not units.has(uid) or not units.has(target):
		return false
	var u: Dictionary = units[uid]
	if u["role"] != "melee" or Geometry.is_square(u) or Defs.is_routing(u):
		return false
	for weld: Array in state.get("welds", []):
		if uid in weld:
			return false
	return not Defs.allied(state.get("allies", []), u["team"], units[target]["team"])


# A leg sweeps the block's whole footprint. Check the turn separately so a
# clear straight path through a narrow gap does not require room to pivot.
static func _clear(wd: Types.World, m: Types.Mover, a: Vector2, b: Vector2, facing: float, final_leg := false) -> bool:
	var angle := (b - a).angle()
	# At contact only the front of the charger needs to reach the target.
	# Its centre may never fit at the enemy centre, e.g. beside a cliff.
	if final_leg:
		b = b.move_toward(a, m.d * 0.5)
	var wedge := Geometry.is_wedge(m.u)
	var turn := angle_difference(facing, angle)
	var samples := 0
	var pivot := Rect2(a, Vector2.ZERO).grow(m.rad)
	if not wd.rect.encloses(pivot) or wd.imp.any(func(e: Dictionary) -> bool: return pivot.intersects(e["bb"])):
		samples = ceili(absf(turn) / deg_to_rad(5.0))
	for i in samples:
		var rot := facing + turn * (i + 1) / samples
		if not Geometry._shape_in_rect(wd.rect, a, rot, m.w, m.d, wedge) or Terrain.hits_impassable(wd, a, rot, m.w, m.d, wedge):
			return false
	if not Geometry._shape_in_rect(wd.rect, b, angle, m.w, m.d, wedge):
		return false
	if wd.imp.is_empty():
		return true
	var sweep := Geometry._shape_poly(a, angle, m.w, m.d, wedge)
	sweep.append_array(Geometry._shape_poly(b, angle, m.w, m.d, wedge))
	sweep = Geometry2D.convex_hull(sweep)
	sweep.resize(sweep.size() - 1)
	var bounds := Rect2(a, b - a).abs().grow(m.rad)
	for obstacle: Dictionary in wd.imp:
		if bounds.intersects(obstacle["bb"]) and not Geometry2D.intersect_polygons(sweep, obstacle["poly"]).is_empty():
			return false
	return true


# Integrate travel time between terrain boundaries. Overlapping movement
# modifiers use exactly the same clamp as normal movement.
static func _travel(wd: Types.World, m: Types.Mover, a: Vector2, b: Vector2, zones: Array) -> float:
	var speed := float(m.u["speed"]) * wd.ppm
	var length := a.distance_to(b)
	var cuts := [0.0, 1.0]
	for e: Dictionary in zones:
		var poly: PackedVector2Array = e["poly"]
		if not (e["bb"] as Rect2).intersects(Rect2(a, b - a).abs().grow(0.01)):
			continue
		for i in poly.size():
			var p: Variant = Geometry2D.segment_intersects_segment(a, b, poly[i], poly[(i + 1) % poly.size()])
			if p != null:
				cuts.append(a.distance_to(p) / length)
	if zones.is_empty():
		return length / speed
	cuts.sort()
	var seconds := 0.0
	for i in range(1, cuts.size()):
		var mid := a.lerp(b, (cuts[i - 1] + cuts[i]) * 0.5)
		var mult := 1.0 - float(Terrain.terrain_info(wd, mid, m.u)["pen"])
		seconds += length * (cuts[i] - cuts[i - 1]) / (speed * mult)
	return seconds


static func _visible(ctx: Types.MoveCtx, m: Types.Mover, target: Types.Mover) -> bool:
	if ctx.wd.spot_mu <= 0.0:
		return true
	var enemy := target.u.duplicate(false)
	enemy["pos"] = target.pos
	for ally: Types.Mover in ctx.movers:
		if not Types.friends(ctx.wd, m, ally):
			continue
		var observer := ally.u.duplicate(false)
		observer["pos"] = ally.pos
		var reach := Visibility.spot_range(ctx.wd, observer, ctx.wd.spot_mu)
		if Visibility.can_see(ctx.wd, observer, enemy, reach, ctx.orders):
			return true
	return false


static func assign(ctx: Types.MoveCtx, m: Types.Mover, state: Dictionary, id: Variant) -> void:
	m.charge = -1
	m.charge_goal = Vector2.INF
	if id is int and eligible(state, m.id, id) and ctx.by_id.has(id) and not m.rout:
		m.charge = id
		m.steps = []
		m.done = false
		refresh(ctx, m)


# Replan from the current pose without refunding the cost of previous legs.
# The last visible destination remains fixed while the enemy is concealed.
static func refresh(ctx: Types.MoveCtx, m: Types.Mover) -> void:
	var target: Types.Mover = ctx.by_id.get(m.charge)
	if target == null or Types.friends(ctx.wd, m, target) or m.budget <= 0:
		m.done = true
		m.charge = -1
		return
	if not _visible(ctx, m, target):
		m.done = m.steps.is_empty()
		return
	if m.charge_goal.is_finite() and m.charge_goal.distance_to(target.pos) < 0.5:
		return
	m.charge_goal = target.pos
	m.steps = route(ctx.wd, m, target.pos)
	m.si = 0
	m.stage = 0
	m.done = m.steps.is_empty()


static func _step(p: Vector2) -> Dictionary:
	return {"p":p, "back":false, "face":null}


static func _later(a: Dictionary, b: Dictionary) -> bool:
	return a["cost"] > b["cost"]


# Search corners with enough clearance to rotate. A different arrival
# heading at the same corner can win once the next turn is included.
static func route(wd: Types.World, m: Types.Mover, goal: Vector2) -> Array:
	if m.pos.distance_to(goal) < 0.01 or m.u["speed"] <= 0 or m.u["move"] <= 0:
		return []
	var zones := []
	var key := TerrainData.class_key(m.u, "pen")
	var top_speed := float(m.u["speed"]) * wd.ppm
	for e: Dictionary in wd.zones:
		if e["z"]["type"] == "impassable":
			continue
		var penalty := float(e["z"][key])
		if penalty != 0.0:
			zones.append(e)
			if penalty < 0:
				top_speed = float(m.u["speed"]) * wd.ppm * 2.0
	var spin := deg_to_rad(float(m.u["turn_speed"]))
	var direct := _clear(wd, m, m.pos, goal, m.rot, true)
	var direct_time := _travel(wd, m, m.pos, goal, zones) if direct else INF
	if direct and direct_time <= m.pos.distance_to(goal) / top_speed and (spin > 0 or absf(angle_difference(m.rot, (goal - m.pos).angle())) < 0.0001):
		return [_step(goal)]
	var points: Array[Vector2] = [m.pos, goal]
	var seen := {}
	for e: Dictionary in wd.imp + zones:
		var margin := m.rad if e["z"]["type"] == "impassable" else 1.0
		for ring: PackedVector2Array in Geometry2D.offset_polygon(e["poly"], margin, Geometry2D.JOIN_MITER):
			for p in ring:
				if wd.rect.has_point(p) and not seen.has(p):
					points.append(p)
					seen[p] = true
	var queue := [{"at":0, "angle":m.rot, "time":0.0, "cost":0.0, "path":[]}]
	var best := {}
	var travel := {}
	var limit := INF
	while not queue.is_empty():
		var cur: Dictionary = queue.pop_back()
		var at: int = cur["at"]
		var a := points[at]
		# Only test swept polygons once an edge can actually improve the route.
		# Most corners on a detailed map will never reach the front of the queue.
		if at != 0:
			var incoming := Vector2i(cur["from"], at)
			if best.has(incoming):
				continue
			if at != 1 and not _clear(wd, m, points[incoming.x], a, cur["facing"]):
				continue
			best[incoming] = cur["time"]
		if at == 1:
			return cur["path"]
		for j in range(1, points.size()):
			var b := points[j]
			if j == at or a.distance_to(b) < 0.01 or (at == 0 and j == 1 and not direct):
				continue
			var edge := Vector2i(at, j)
			if best.has(edge):
				continue
			var angle := (b - a).angle()
			var turn := absf(angle_difference(cur["angle"], angle))
			if spin <= 0 and turn >= 0.0001:
				continue
			var time := float(cur["time"]) + (turn / spin if spin > 0 else 0.0)
			var remaining := b.distance_to(goal) / top_speed
			if time + a.distance_to(b) / top_speed + remaining > limit:
				continue
			if not travel.has(edge):
				travel[edge] = _travel(wd, m, a, b, zones)
			time += travel[edge]
			if time + remaining > limit:
				continue
			if j == 1:
				if at != 0 and not _clear(wd, m, a, goal, cur["angle"], true):
					continue
				limit = time
			var candidate := {"at":j, "from":at, "facing":cur["angle"], "angle":angle,
				"time":time, "cost":time + remaining, "path":cur["path"] + [_step(b)]}
			queue.insert(queue.bsearch_custom(candidate, _later), candidate)
	return []
