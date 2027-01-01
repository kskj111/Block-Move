extends RefCounted

const Geometry = preload("res://scripts/simulation/geometry.gd")
const TerrainData = preload("res://scripts/core/terrain_data.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")


static func runner(m: Types.Mover, start: Vector2, radius: float) -> Types.Mover:
	var probe := Types.Mover.new()
	probe.runner = true
	probe.access = m.access
	probe.u = m.u.duplicate()
	probe.u.merge({"formation":"line","avoid_impassable":true,"avoid_difficult":false,"back":0},true)
	probe.pos = start
	probe.pace = m.pace
	# Match the physical collision square. A larger probe starts inside
	# the wall when a runner is pushed flush against it.
	probe.w = radius*2.0
	probe.d = probe.w
	probe.rad = probe.w*0.71+1.0
	return probe

# A leg sweeps the block's whole footprint. Check the turn separately so a
# clear straight path through a narrow gap does not require room to pivot.
static func _clear(wd: Types.World, m: Types.Mover, a: Vector2, b: Vector2, facing: float, final_leg := false, back := false) -> bool:
	var angle := (b - a).angle() + (PI if back else 0.0)
	if m.runner: angle = 0.0
	# At contact only the front of the charger needs to reach the target.
	# Its centre may never fit at the enemy centre, e.g. beside a cliff.
	if final_leg:
		b = b.move_toward(a, m.d * 0.5)
	var wedge := Geometry.is_wedge(m.u)
	if not Geometry._shape_in_rect(wd.rect, b, angle, m.w, m.d, wedge):
		return false
	if wd.imp.is_empty() and wd.rect.encloses(Rect2(a,Vector2.ZERO).grow(m.rad)):
		return true
	# Most runners have distant blockers. Build the same hull only when
	# an obstacle actually passes the original bounding-box test.
	var sweep := PackedVector2Array()
	var bounds := Rect2(a, b - a).abs().grow(m.rad)
	for obstacle: Dictionary in wd.imp:
		if not bounds.intersects(obstacle["bb"]): continue
		if sweep.is_empty():
			sweep = Geometry._shape_poly(a, angle, m.w, m.d, wedge)
			sweep.append_array(Geometry._shape_poly(b, angle, m.w, m.d, wedge))
			sweep = Geometry2D.convex_hull(sweep)
			sweep.resize(sweep.size() - 1)
		if not Geometry2D.intersect_polygons(sweep, obstacle["poly"]).is_empty():
			return false
	return pivot_clear(wd,m,a,facing,angle)


static func pivot_clear(wd: Types.World,m: Types.Mover,a: Vector2,facing: float,angle: float) -> bool:
	var wedge := Geometry.is_wedge(m.u)
	# Runners have zero turn and therefore zero pivot samples.
	if m.runner: return true
	var turn := angle_difference(facing, angle)
	var samples := 0
	var pivot := Rect2(a, Vector2.ZERO).grow(m.rad)
	if not wd.rect.encloses(pivot) or wd.imp.any(func(e: Dictionary) -> bool: return pivot.intersects(e["bb"])):
		samples = ceili(absf(turn) / deg_to_rad(5.0))
	for i in samples:
		var rot := facing + turn * (i + 1) / samples
		if not Geometry._shape_in_rect(wd.rect, a, rot, m.w, m.d, wedge) or Terrain.hits_impassable(wd, a, rot, m.w, m.d, wedge):
			return false
	return true


# Integrate travel time between terrain boundaries. Overlapping movement
# modifiers use exactly the same clamp as normal movement.
static func _travel(wd: Types.World, m: Types.Mover, a: Vector2, b: Vector2, zones: Array, back: bool) -> float:
	var speed := m.speed(back) * wd.ppm
	var length := a.distance_to(b)
	var cuts := [0.0, 1.0]
	var area := Rect2(a,b-a).abs().grow(0.01)
	var touches := false
	for e: Dictionary in zones:
		var poly: PackedVector2Array = e["poly"]
		if not (e["bb"] as Rect2).intersects(area):
			continue
		touches = true
		for i in poly.size():
			var p: Variant = Geometry2D.segment_intersects_segment(a, b, poly[i], poly[(i + 1) % poly.size()])
			if p != null:
				cuts.append(a.distance_to(p) / length)
	if not touches:
		return length / speed
	cuts.sort()
	var seconds := 0.0
	for i in range(1, cuts.size()):
		var mid := a.lerp(b, (cuts[i - 1] + cuts[i]) * 0.5)
		var mult := 1.0 - float(Terrain.terrain_info(wd, mid, m.u)["pen"])
		seconds += length * (cuts[i] - cuts[i - 1]) / (speed * mult)
	return seconds


static func _step(p: Vector2) -> Dictionary:
	return {"p":p, "back":false, "face":null}


static func _later(a: Dictionary, b: Dictionary) -> bool:
	return a["cost"] > b["cost"]


static func _difficult(z: Dictionary, u: Dictionary) -> bool:
	if z["type"] in ["rough", "woods", "brush", "horrible"]:
		return true
	for kind in ["pen", "stam", "climb"]:
		if float(z.get(TerrainData.class_key(u, kind), 0.0)) > 0.0:
			return true
	return false


# The route planner uses a private obstacle list. Physical collisions always
# use the original world, including impassable terrain even if unchecked.
static func _planning_world(wd: Types.World, m: Types.Mover, blocks: Array) -> Types.World:
	var plan := Types.World.new()
	plan.rect = wd.rect
	plan.ppm = wd.ppm
	plan.zones = wd.zones
	if m.u.get("avoid_impassable", true):
		for obstacle in wd.imp:
			if not m.access.is_empty() and obstacle.has("z") and obstacle.z.type=="building" and obstacle.z.id in m.access: continue
			plan.imp.append(obstacle)
	if m.u.get("avoid_difficult", false):
		var start := Geometry._shape_poly(m.pos, m.rot, m.w, m.d, Geometry.is_wedge(m.u))
		for e: Dictionary in wd.zones:
			if e.z.type in ["impassable","building"] or not _difficult(e["z"], m.u):
				continue
			# A block already in difficult ground must be able to leave it.
			if Geometry2D.intersect_polygons(start, e["poly"]).is_empty():
				plan.imp.append(e)
	for block: Array in blocks:
		var poly := Geometry._shape_poly(block[0], block[1], block[2], block[3], block[4])
		var bb := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			bb = bb.expand(p)
		plan.imp.append({"poly":poly, "bb":bb.grow(0.01)})
	return plan


# A destination inside a blocker has no complete path. Find a temporary
# stopping point without replacing the player's checkpoint.
static func approach(world: Types.World, m: Types.Mover, goal: Vector2, blocks: Array, back: bool) -> Vector2:
	var wd := _planning_world(world, m, blocks)
	var near := m.pos
	var far := goal
	for i in 16:
		var mid := near.lerp(far, 0.5)
		if _clear(wd, m, m.pos, mid, m.rot, false, back):
			near = mid
		else:
			far = mid
	return near.move_toward(m.pos, 0.5)


# Start with obstacles near the direct leg. Every detour is checked for
# additional obstacles before use, so a bend can bring a new block into play.
static func route(world: Types.World, m: Types.Mover, goal: Vector2, blocks: Array = [], charge := true, back := false) -> Array:
	if m.pos.distance_to(goal) < 0.01 or m.u["back_speed" if back else "speed"] <= 0 or m.u["back" if back else "move"] <= 0:
		return []
	var wd := _planning_world(world, m, blocks)
	var pending := wd.imp
	wd.imp = []
	# The inscribed disk of a rectangular formation must fit at every
	# heading. Charges stop short and wedges have a different footprint.
	var inset := 0.0 if charge or Geometry.is_wedge(m.u) else minf(m.w,m.d)*0.5-0.01
	for e: Dictionary in pending:
		if inset>0 and e.bb.grow(inset).has_point(goal):
			var poly: PackedVector2Array = e.poly
			for i in poly.size():
				if Geometry2D.get_closest_point_to_segment(goal,poly[i-1],poly[i]).distance_to(goal)<inset:
					return []
		if e["bb"].has_point(goal) and Geometry2D.is_point_in_polygon(goal, e["poly"]):
			return []
	var path := [_step(goal)]
	while not path.is_empty():
		var previous := m.pos
		var count := wd.imp.size()
		for step: Dictionary in path:
			var dest: Vector2 = step["p"]
			var area := Rect2(previous, dest - previous).abs().grow(m.rad)
			var outside := []
			for e: Dictionary in pending:
				if area.intersects(e["bb"]):
					wd.imp.append(e)
				else:
					outside.append(e)
			pending = outside
			previous = dest
		if path.size() > 1 and count == wd.imp.size():
			break
		path = _search(wd, m, m.pos, goal, charge, back)
		if path.is_empty() and m.runner:
			# Retry at physical clearance for alleys too narrow for file spacing.
			path = _search(wd,m,m.pos,goal,charge,back,true)
		if path.is_empty() and not back and m.u["back"] > 0 and m.u["back_speed"] > 0:
			# A close neighbour can block every initial turn. Make room for
			# the swept corners with a short, collision-checked reverse leg.
			var pivot := Rect2(m.pos, Vector2.ZERO).grow(m.rad)
			if wd.imp.any(func(e: Dictionary) -> bool: return pivot.intersects(e["bb"])):
				var start := m.pos - Vector2.from_angle(m.rot) * (m.rad - m.d * 0.5 + 1.0)
				if _clear(wd, m, m.pos, start, m.rot, false, true):
					path = _search(wd, m, start, goal, charge, false)
					if not path.is_empty():
						path.push_front({"p":start, "back":true, "face":null})
		if pending.is_empty() or path.size() <= 1:
			break
	return path


# Search corners with enough clearance to rotate. A different arrival
# heading at the same corner can win once the next turn is included.
static func _search(wd: Types.World, m: Types.Mover, start: Vector2, goal: Vector2, charge: bool, back: bool, tight := false) -> Array:
	if not charge and not m.runner and _clear(wd, m, start, goal, m.rot, false, back):
		return [_step(goal)]
	var zones := []
	var key := TerrainData.class_key(m.u, "pen")
	var top_speed := m.speed(back) * wd.ppm
	for e: Dictionary in wd.zones:
		if e["z"]["type"] == "impassable":
			continue
		var penalty := float(e["z"][key])
		if penalty != 0.0:
			zones.append(e)
			if penalty < 0:
				top_speed = m.speed(back) * wd.ppm * 2.0
	var spin := deg_to_rad(float(m.u["turn_speed"]))
	var direct := (charge or m.runner) and _clear(wd, m, start, goal, m.rot, charge)
	var direct_time := _travel(wd, m, start, goal, zones, back) if direct else INF
	if direct and direct_time <= start.distance_to(goal) / top_speed and (m.runner or spin > 0 or absf(angle_difference(m.rot, (goal - start).angle())) < 0.0001):
		return [_step(goal)]
	var points: Array[Vector2] = [start, goal]
	var seen := {}
	# Avoid adding every bush on the map to a local movement graph.
	# Travel still integrates all terrain crossed by any candidate segment.
	var obstacles := wd.imp.duplicate()
	var corridor := Rect2(start,goal-start).abs().grow(maxf(wd.ppm*4,start.distance_to(goal)*0.5))
	for e in zones:
		if not corridor.intersects(e.bb): continue
		if zones.size()>32:
			var center: Vector2 = e.bb.get_center()
			var closest := Geometry2D.get_closest_point_to_segment(center,start,goal)
			if not e.bb.grow(m.rad).has_point(closest): continue
		obstacles.append(e)
	for idx in obstacles.size():
		var e: Dictionary = obstacles[idx]
		var margin := m.rad if idx < wd.imp.size() else 1.0
		# Leave room for the next file when several soldiers share a bend.
		if m.runner and not tight and idx < wd.imp.size(): margin += m.w*0.75
		var rings: Array
		if idx>=wd.imp.size() and zones.size()>32:
			# Suggest bends around the patch. Actual costs use its full outline.
			var box: Rect2 = e.bb.grow(margin)
			rings = [PackedVector2Array([box.position,box.end,Vector2(box.end.x,box.position.y),Vector2(box.position.x,box.end.y)])]
		else:
			rings = Geometry2D.offset_polygon(e["poly"], margin, Geometry2D.JOIN_MITER)
		for ring: PackedVector2Array in rings:
			var last := Vector2.INF
			for p in ring:
				# Cluster nearby suggestions, never the collision polygon itself.
				if charge and wd.zones.size()>100 and ring.size()>8 and p.distance_to(last)<m.rad*0.5: continue
				last = p
				if wd.rect.has_point(p) and not seen.has(p):
					points.append(p)
					seen[p] = true
	# A cursor outside a roof can still put the formation through its wall.
	# Every detour ends with a straight leg from one of these corners.
	# Check that leg without the pivot first (a necessary condition only).
	if not direct and not wd.imp.is_empty() and not charge:
		var fits := false
		for i in range(2,points.size()):
			var facing := (goal-points[i]).angle() + (PI if back else 0.0)
			if _clear(wd,m,points[i],goal,facing,false,back):
				fits = true
				break
		if not fits: return []
	# All candidate segments lie inside the bounds of their endpoints.
	var bounds := Rect2(start,Vector2.ZERO)
	for point in points: bounds = bounds.expand(point)
	bounds = bounds.grow(0.1)
	zones = zones.filter(func(e): return bounds.intersects(e.bb))
	var queue := [{"at":0, "angle":m.rot, "time":0.0, "cost":0.0, "path":[]}]
	var best := {}
	var travel := {}
	var settled := {}
	var limit := INF
	# Dense imported outlines can generate cubic numbers of candidate turns.
	# Bound work deterministically on both host and client. An unfinished
	# search uses the same collision-checked approach as an unreachable goal.
	var remaining_edges := 6000 if charge and wd.zones.size()>100 else 12000
	var found := []
	while not queue.is_empty():
		var cur: Dictionary = queue.pop_back()
		var at: int = cur["at"]
		var a := points[at]
		# Runners never pivot. The cheapest arrival settles every heading.
		if m.runner and settled.has(at): continue
		# Only test swept polygons once an edge can actually improve the route.
		# Most corners on a detailed map will never reach the front of the queue.
		if at != 0:
			var incoming := Vector2i(cur["from"], at)
			if best.has(incoming):
				continue
			if at != 1 and not _clear(wd, m, points[incoming.x], a, cur["facing"], false, back):
				continue
			best[incoming] = cur["time"]
		if m.runner: settled[at] = true
		if at == 1:
			return cur["path"]
		remaining_edges -= points.size()-1
		if remaining_edges < 0: return found
		for j in range(1, points.size()):
			var b := points[j]
			if j == at or a.distance_to(b) < 0.01 or (at == 0 and j == 1 and not direct):
				continue
			var edge := Vector2i(at, j)
			if best.has(edge) or (m.runner and settled.has(j)):
				continue
			var angle := (b - a).angle() + (PI if back else 0.0)
			var turn := 0.0 if m.runner else absf(angle_difference(cur["angle"], angle))
			if spin <= 0 and turn >= 0.0001:
				continue
			var time := float(cur["time"]) + (turn / spin if spin > 0 else 0.0)
			var remaining := b.distance_to(goal) / top_speed
			if time + a.distance_to(b) / top_speed + remaining > limit:
				continue
			if not travel.has(edge):
				travel[edge] = _travel(wd, m, a, b, zones, back)
			time += travel[edge]
			if time + remaining > limit:
				continue
			if j == 1:
				if at != 0 and not _clear(wd, m, a, goal, cur["angle"], charge, back):
					continue
				limit = time
			var candidate := {"at":j, "from":at, "facing":cur["angle"], "angle":angle,
				"time":time, "cost":time + remaining, "path":cur["path"] + [_step(b)]}
			if j==1: found = candidate.path
			queue.insert(queue.bsearch_custom(candidate, _later), candidate)
	return []
