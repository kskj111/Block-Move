extends RefCounted

const Geometry = preload("geometry.gd")
const Types = preload("sim_types.gd")
const Planner = preload("route_planner.gd")
const Terrain = preload("terrain_effects.gd")
const Defs = preload("res://scripts/defs.gd")


# Evaluate straight runs on visible faces before asking the route planner
# for a staged approach. A wider attacker can overhang either end without
# losing a file of contact. Keep goals in the defender's rotating frame.
static func _direct(wd: Types.World, u: Dictionary, defender: Dictionary, size: Vector2) -> Dictionary:
	var span := Geometry.span(u)*wd.ppm
	var local: Vector2 = (u.pos-defender.pos).rotated(-defender.rot)
	var forward := Geometry.fwd(u.rot-defender.rot)
	var best := INF
	var goal := Vector2.ZERO
	for face in 4:
		var normal := Geometry.fwd(face*PI/2)
		var tangent := normal.orthogonal()
		var across := size.x if face%2==0 else size.y
		var depth := size.y if face%2==0 else size.x
		if local.dot(normal)<depth*0.5: continue
		var lateral := local.dot(tangent)
		var room := absf(across-span.x)*0.5
		var aim := lateral
		if span.x>across and forward.dot(normal)<-0.1:
			aim -= local.dot(normal)*forward.dot(tangent)/forward.dot(normal)
		var limit := room
		if span.x>across and forward.dot(normal)<-0.9: limit += 0.2*across
		for shift: float in [clampf(aim,-limit,limit),clampf(lateral,-room,room),0.0,-room,room,-limit,limit]:
			var point := tangent*shift
			var run := point-local
			var direction := run.normalized()
			var incidence := -direction.dot(normal)
			if incidence<0.5: continue
			var at := point-direction*(depth+span.y)*0.5/incidence
			var center: Vector2 = defender.pos+at.rotated(defender.rot)
			var angle := direction.angle()+float(defender.rot)
			if not Geometry._shape_in_rect(wd.rect,center,angle,span.x,span.y,false): continue
			if Terrain.hits_impassable(wd,center,angle,span.x,span.y): continue
			var edge_shift := absf(shift-direction.dot(tangent)*depth*0.5/incidence)
			var contact := minf(minf(across,span.x),(across+span.x)*0.5-edge_shift)*incidence
			if contact<=0: continue
			var wheel: float = absf(forward.angle_to(direction))*u.turn_cost*wd.ppm/(PI*0.5)
			var cost := local.distance_to(at)+wheel+absf(shift-lateral)*0.25
			var score := cost+maxf(0,cost-u.move*wd.ppm)-contact*2
			if score<best-0.001:
				best = score
				goal = point
	if best==INF: return {"blocked":true}
	return {} if goal.length()<0.01 else {u.id:{"goal":goal}}


# Allocate in the defender's local frame. A turn alone never swaps the wings.
static func allocate(wd: Types.World, units: Dictionary, ids: Array, target: int) -> Dictionary:
	var result := {}
	if ids.is_empty(): return result
	ids.sort()
	var defender: Dictionary = units[target]
	var size := Geometry.span(defender)*wd.ppm
	var team: String = units[ids[0]].team
	var occupied := []
	for other: Dictionary in units.values():
		if not Defs.allied(wd.allies,team,other.team) or other.id in ids or Defs.is_routing(other): continue
		var span := Geometry.span(other)*wd.ppm
		if Geometry.obb_overlap(defender.pos,defender.rot,size.x+wd.ppm,size.y+wd.ppm,other.pos,other.rot,span.x,span.y):
			occupied.append([other.pos,other.rot,span.x,span.y])
	var width := 0.0
	for id in ids:
		width = maxf(width,Geometry.span(units[id]).x*wd.ppm)
		result[id] = {"waiting":true}
	if ids.size()==1 and occupied.is_empty():
		var lone: Dictionary = units[ids[0]]
		if Geometry.is_wedge(lone): return {}
		var from: Vector2 = (lone.pos-defender.pos).rotated(-defender.rot)
		# A sharply oblique charge needs the existing observation and
		# interception logic until the defender's movement is known.
		if minf(absf(from.x),absf(from.y))>0.5*maxf(absf(from.x),absf(from.y)): return {}
		var lane := _direct(wd,lone,defender,size)
		if not lane.has("blocked"): return lane
	var candidates := []
	for face in 4:
		var normal := Vector2.RIGHT.rotated(face*PI/2)
		var tangent := normal.orthogonal()
		var across := size.x if face%2==0 else size.y
		var depth := size.y if face%2==0 else size.x
		var slots := clampi(floori(across/width+0.001),1,ids.size()+occupied.size())
		for slot in slots:
			var lateral := (slot-(slots-1)*0.5)*across/slots
			var edge := normal*depth*0.5+tangent*lateral
			for id in ids:
				var u: Dictionary = units[id]
				var span := Geometry.span(u)*wd.ppm
				var local: Vector2 = (u.pos-defender.pos).rotated(-defender.rot)
				var reach := span.length()*0.5+0.15*wd.ppm
				# Units coming from behind the lead attacker need extra space
				# to complete their wheel before the inside files make contact.
				if local.dot(normal)<depth*0.5 and absf(local.dot(tangent)-lateral)>span.x:
					reach += 0.75*span.x
				# On a long lateral approach, leave clearance for the
				# inside corner of the turning front rank.
				var entry := edge
				if absf(local.dot(tangent)-lateral)>span.x and local.normalized().dot(normal)<0.5:
					entry -= tangent*signf(local.dot(tangent)-lateral)*minf(across/slots,span.x)*(0.3 if local.dot(normal)<depth*0.5 else 0.2)
				var approach := entry+normal*reach
				var at: Vector2 = defender.pos+approach.rotated(defender.rot)
				var facing := float(defender.rot)+normal.angle()+PI
				if not Geometry._shape_in_rect(wd.rect,at,facing,span.x,span.y,false): continue
				if Terrain.hits_impassable(wd,at,facing,span.x,span.y): continue
				var center: Vector2 = defender.pos+(entry+normal*span.y*0.5).rotated(defender.rot)
				if Terrain.hits_impassable(wd,center,facing,span.x,span.y): continue
				var wheel: float = absf(angle_difference(u.rot,facing))*u.turn_cost*wd.ppm/(PI*0.5)
				var cost := local.distance_to(approach)+wheel
				var score := cost+maxf(0,cost-u.move*wd.ppm)+(1-local.normalized().dot(normal))*maxf(width,depth)
				score -= minf(span.x,across/slots) if not Geometry.is_wedge(u) else 0.0
				candidates.append({"id":id,"score":score,"face":face,"slot":slot,"center":center,
					"angle":facing,"span":span,"approach":approach,"normal":normal,
					"goal":entry-normal*minf(depth*0.25,span.y*0.5)})
	candidates.sort_custom(func(a,b):
		if a.score!=b.score: return a.score<b.score
		if a.id!=b.id: return a.id<b.id
		if a.face!=b.face: return a.face<b.face
		return a.slot<b.slot)
	var used := {}
	for choice in candidates:
		var key := Vector2i(choice.face,choice.slot)
		if used.has(key) or not result[choice.id].has("waiting"): continue
		var blocked := false
		for box in occupied:
			if Geometry.obb_overlap(choice.center,choice.angle,choice.span.x,choice.span.y,box[0],box[1],box[2],box[3]):
				blocked = true
				break
		if blocked: continue
		result[choice.id] = {"approach":choice.approach,"goal":choice.goal,"normal":choice.normal}
		used[key] = true
	return result


static func path(wd: Types.World, m: Types.Mover, pos: Vector2, rot: float, size: Vector2, blocks: Array) -> Array:
	var lane := m.frontage
	if lane.is_empty(): return Planner.route(wd,m,pos,blocks,m.u.role!="commander")
	if lane.has("waiting"): return []
	var goal: Vector2 = pos+lane.goal.rotated(rot)
	if not lane.has("approach"): return Planner.route(wd,m,goal,blocks)
	var approach: Vector2 = pos+lane.approach.rotated(rot)
	var normal: Vector2 = lane.normal.rotated(rot)
	var offset := m.pos-approach
	# Once aligned with the opening, drive in. Never back out to a staging
	# point when refreshing a moving target in the middle of contact.
	if absf(offset.cross(normal))<=maxf(0.1,m.w*0.18) and offset.dot(normal)<=0.1:
		return Planner.route(wd,m,goal,blocks)
	var obstacles := blocks.duplicate()
	if (m.pos-pos).dot(normal)<0.0 or absf(offset.cross(normal))>m.w:
		obstacles.append([pos,rot,size.x,size.y,false])
	# A column needs to fan out before reaching the defender's corner.
	# Otherwise its inside file clips the front while the wing is wheeling.
	var tangent := normal.orthogonal()
	var sideways := offset.dot(tangent)
	var clearance := (size.y if absf(lane.normal.y)>0.5 else size.x)*0.5+m.rad+wd.ppm
	var first := []
	if absf(sideways)>clearance+wd.ppm and offset.dot(normal)<-m.w*0.5:
		var corner := approach+tangent*signf(sideways)*clearance
		if Planner._clear(wd,m,corner,approach,(approach-corner).angle()):
			first = Planner.route(wd,m,corner,obstacles,false)
			if not first.is_empty(): first.append({"p":approach,"face":null,"back":false})
	if first.is_empty(): first = Planner.route(wd,m,approach,obstacles,false)
	if first.is_empty(): return []
	first.append({"p":goal,"face":null,"back":false})
	return first
