extends RefCounted

const Types = preload("sim_types.gd")
const Threat = preload("threat_map.gd")
const Route = preload("route_planner.gd")
const Geo = preload("geometry.gd")
const Defs = preload("../defs.gd")
const Auto = preload("skirmish.gd")
const LABEL := ["","Ride By","Flank or Rear Strike","Breakthrough"]

static func enabled(o: Dictionary) -> bool:
	return o.has("harass") or o.get("harass_any",false)

static func update(ctx: Types.MoveCtx, delivered: bool):
	var views := {}
	# When Skirmish has already observed this side at this tick, keep
	# its velocity estimates instead of replacing them with zeros.
	for m: Types.Mover in ctx.movers:
		var o: Dictionary = ctx.orders.get(m.id,{})
		if not enabled(o): continue
		var mem := m.auto_state
		if mem.get("finished",false) and not mem.has("pass_target"): continue
		if m.rout or Defs.is_routing(m.u) or m.u.role!="melee" or Geo.is_square(m.u) or m.u.has("garrison") or ctx.wd.weld_by_unit.has(m.id) or m.paid.has("brace") or m.charge>=0 or o.has("charge") or o.has("attach") or o.has("reform_target_id") or o.has("engage_all"):
			o.h_status = "Suspended"
			continue
		if mem.is_empty() and m.si<m.steps.size():
			o.h_status = "Manual movement"
			continue
		var g: Dictionary = ctx.ranks.groups[m.id] if ctx.ranks else {}
		var touching: bool = g.get("in_contact",false)
		if not mem.has("pass_target") and not mem.has("evading") and (g.get("dressing",false) or g.get("reforming",false) or g.has("physical") or g.has("entering")):
			Auto.clear(m)
			o.h_status = "Regrouping"
			continue
		if mem.has("evading") and not mem.has("returning"):
			if (m.u.branch=="cavalry" and not mem.get("completed",false) and not mem.get("second_break",false)
					and not touching and not m.halted and not m.blocked and not g.has("physical")
					and not g.get("reforming",false) and not g.get("dressing",false)
					and m.budget*m.allowance()>3 and m.speed()>0 and (ctx.tick%3==0 or m.done)
					and m.pos.distance_to(mem.origin)>1.5*ctx.wd.ppm):
				if not views.has(m.team):
					views[m.team] = Threat.observe(ctx,m,ctx.observations.get(m.team,{}))
					ctx.observations[m.team] = views[m.team].samples
				_choose(ctx,m,o,views[m.team],true)
				if m.auto_state.has("returning"): continue
			if m.done or m.blocked or m.halted:
				mem.finished = true
				o.h_status = "Trapped in melee" if touching else "Regrouping"
			continue
		# Recheck a closing target even during the initial wheel. Once a
		# pass actually reaches the line, continue along the committed exit.
		var inbound := not mem.has("pass_target")
		if not inbound and not touching:
			inbound = (m.done and not g.has("physical")) or (not mem.has("hit") and (mem.contact-m.pos).dot(mem.dir)>0)
		if inbound and not m.blocked and not m.halted and m.budget>0 and m.speed()>0 and m.allowance()>0 and (ctx.tick%3==0 or touching or delivered):
			if not views.has(m.team):
				views[m.team] = Threat.observe(ctx,m,ctx.observations.get(m.team,{}))
				ctx.observations[m.team] = views[m.team].samples
			var threat := _interceptor(ctx,m,o,views[m.team],touching)
			if not threat.is_empty():
				_evade(ctx,m,o,views[m.team],threat)
				continue
		if mem.has("pass_target"):
			if mem.get("finished",false): continue
			if touching: mem.hit = true
			if m.halted or m.blocked or m.done or m.budget<=0:
				mem.finished = true
				o.h_status = "Trapped in melee" if touching else "Regrouping"
			elif touching: o.h_status = "Making contact"
			elif mem.has("hit") or (m.pos-mem.contact).dot(mem.dir)>0: o.h_status = "Withdrawing"
			if mem.has("diverted") or m.halted or m.blocked or m.budget<=0: continue
			if not m.waiting_route and (m.done or ctx.tick%9!=0): continue
			var sight := Threat.observe(ctx,m,{})
			var threats: Array = sight.foes.filter(func(f): return f.unit.id!=mem.pass_target)
			var size := Threat.extent(ctx,m)
			if not m.waiting_route and _risk(ctx,m,size,sight.known,threats,mem.goal,m.pos)<2.4: continue
			# One bounded diversion when the ordinary pathfinder cannot advance.
			for offset in [0.55,-0.55,1.0,-1.0]:
				var exit: Vector2 = m.pos+mem.dir.rotated(offset)*minf(m.allowance()*m.budget,3.0)*ctx.wd.ppm
				if Route._clear(ctx.wd,m,m.pos,exit,m.rot) and _risk(ctx,m,size,sight.known,threats,exit,m.pos)<2.4:
					mem.diverted = true
					mem.finished = false
					mem.goal = exit
					_move(m,mem)
					break
			continue
		if touching:
			Auto.clear(m)
			o.h_status = "Trapped in melee"
			continue
		if m.blocked or m.halted or m.budget<0.01 or m.speed()<=0 or m.allowance()<=0: continue
		if not delivered and not mem.is_empty() and not m.done and ctx.tick%(3 if mem.has("returning") else 9)!=0: continue
		if ctx.tick<mem.get("retry",0) and not delivered: continue
		if not views.has(m.team):
			views[m.team] = Threat.observe(ctx,m,ctx.observations.get(m.team,{}))
			ctx.observations[m.team] = views[m.team].samples
		_choose(ctx,m,o,views[m.team])

static func finish(ctx: Types.MoveCtx):
	for m: Types.Mover in ctx.movers:
		if not m.auto_state.has("pass_target") and not m.auto_state.has("evading"): continue
		var o: Dictionary = ctx.orders[m.id]
		var touching: bool = ctx.ranks and ctx.ranks.groups[m.id].get("in_contact",false)
		if touching: o.h_status = "Trapped in melee"
		elif m.auto_state.has("evading") and not m.auto_state.has("returning") and m.auto_state.has("goal"): o.h_status = "Withdrew from countercharge"
		elif m.auto_state.has("pass_target"): o.h_status = "Regrouping"
		if o.get("h_once",0)==1 and (m.auto_state.has("pass_target") or m.auto_state.get("completed",false)):
			o.erase("harass")
			o.erase("harass_any")

static func _move(m: Types.Mover, mem: Dictionary):
	Auto.clear(m)
	m.auto_state = mem
	m.route_blocks = []
	m.done = false
	m.si = 0
	m.stage = 0
	m.planned_step = -1
	m.steps = [{"p":mem.goal,"face":null,"back":mem.get("back",false)}]

# Use only successive visible poses. A target that can close during a
# wheel or approach is dangerous even if the intended exit is clear.
static func _interceptor(ctx: Types.MoveCtx,m: Types.Mover,o: Dictionary,view: Dictionary,touching: bool) -> Dictionary:
	var closest := {}
	var soonest := INF
	var half := Threat.extent(ctx,m)
	for foe in view.foes:
		var e: Types.Mover = foe.unit
		if e.rout or e.u.has("garrison"): continue
		var away := e.pos.direction_to(m.pos)
		var gap := e.pos.distance_to(m.pos)-Threat.support(half,m.rot,away)-Threat.support(foe.size,e.rot,away)
		var closing: float = foe.v.dot(away)
		var overlap := Geo.obb_overlap(m.pos,m.rot,m.w,m.d,e.pos,e.rot,e.w,e.d)
		var trapped := not m.auto_state.has("pass_target") and (overlap or (touching and gap<ctx.wd.ppm*0.3))
		if not trapped:
			if closing<0.24*foe.speed or closing<0.65*foe.v.length(): continue
			var approach := Vector2.ZERO if m.done else m.pos.direction_to(m.auto_state.get("goal",m.pos))
			var advance := maxf(0,-approach.dot(away))*m.speed()*ctx.wd.ppm
			var eta := gap/maxf(1,closing+advance)
			if eta>float([2.2,1.7,1.3,0.9][o.get("h_risk",1)]): continue
			if not m.done and m.auto_state.has("goal") and advance<=0 and gap>closing: continue
		var time := gap/maxf(1,closing)
		if time<soonest:
			soonest = time
			closest = foe
	return closest

# A single paid escape leg. Sample separation during the turn as well as
# along the route. Reversing can buy space when a full wheel takes too long.
static func _evade(ctx: Types.MoveCtx,m: Types.Mover,o: Dictionary,view: Dictionary,foe: Dictionary):
	var e: Types.Mover = foe.unit
	var wd := ctx.wd
	var half := Threat.extent(ctx,m)
	var away := e.pos.direction_to(m.pos)
	if away.is_zero_approx(): away = -Vector2.from_angle(m.rot)
	var velocity: Vector2 = foe.v.limit_length(foe.speed)
	var distance := m.pos.distance_to(e.pos)/wd.ppm
	var others: Array = view.foes.filter(func(f): return f.unit!=e)
	var best := {}
	var high := -INF
	var angles := [0.0,0.55,-0.55,1.05,-1.05,1.45,-1.45]
	var swing: bool = (m.u.branch=="cavalry" and not m.auto_state.has("returning") and not m.done
			and distance>3 and m.budget*m.allowance()>9 and foe.speed<m.speed()*wd.ppm*0.85
			and e.u.branch!="cavalry" and e.u.get("brace",0)<0.7)
	if swing: angles.append_array([1.9,-1.9,2.2,-2.2])
	for angle in angles:
		var dir := away.rotated(angle)
		for back in [false,true]:
			if back and absf(angle)>1.6: continue
			if m.speed(back)<=0 or m.allowance(back)<=0: continue
			var rot := dir.angle()+(PI if back else 0.0)
			var turn := absf(angle_difference(m.rot,rot))
			if turn>0.001 and m.u.turn_speed<=0: continue
			var pivot := turn/deg_to_rad(maxf(1,m.u.turn_speed))
			var left: float = m.budget-turn*m.u.turn_cost/(PI*0.5*m.allowance())
			var reach := minf(left*m.allowance(back),clampf(foe.speed/wd.ppm*2.4+3-distance,4,10))
			if reach<0.2: continue
			for fraction in [1.0,0.55,0.25]:
				var goal: Vector2 = m.pos+dir*reach*fraction*wd.ppm
				if not Route._clear(wd,m,m.pos,goal,m.rot,false,back): continue
				var travel := Route._travel(wd,m,m.pos,goal,wd.zones,back)
				if travel*m.speed(back)>left*m.allowance(back)+0.001: continue
				var risk := _risk(ctx,m,half,view.known,others,goal,m.pos.lerp(goal,0.5))
				if not is_finite(risk): continue
				var worst := INF
				var separation := 0.0
				for t in [0.2,0.45,0.75,1.1,1.6]:
					var pos := m.pos.lerp(goal,clampf((t-pivot)/maxf(travel,0.001),0,1))
					var delta := pos-e.pos-velocity*float(t)
					var axis := delta.normalized()
					separation = (delta.length()-Threat.support(half,rot,axis)-Threat.support(foe.size,e.rot,axis))/wd.ppm
					worst = minf(worst,separation)
				var score: float = 5*minf(worst,1.5)+minf(separation,6.0)-2*pivot-4*risk+reach*fraction*0.2
				# When space permits, break across the approach instead of
				# yielding the entire flank or reversing along the charge line.
				score += absf(dir.cross(away))*minf(3,distance*0.4)
				if swing and not back and absf(angle)>1.6:
					if worst<=0.65: continue
					score += 7.0+absf(angle)*2
				if score>high:
					high = score
					best = {"raid":true,"evading":true,"goal":goal,"back":back}
				break
	var completed := m.auto_state.has("pass_target") and m.done
	var abandoned: int = m.auto_state.get("abandoned",0)+int(m.auto_state.has("pattern") and not completed)
	if best.is_empty():
		Auto.clear(m)
		m.auto_state = {"raid":true,"finished":true,"abandoned":abandoned,"evading":true,"completed":completed}
		o.h_status = "No safe withdrawal"
		return
	best.abandoned = abandoned
	best.completed = completed
	best.origin = m.pos
	best.second_break = m.auto_state.has("returning")
	o.h_status = "Evading countercharge"
	_move(m,best)

# Sample actual lateral extremes. Tangents touch only the outside files.
static func _cloud(ctx: Types.MoveCtx, e: Types.Mover) -> Dictionary:
	var points := PackedVector2Array()
	var radius := 0.0
	if ctx.ranks:
		var g: Dictionary = ctx.ranks.groups[e.id]
		radius = g.r
		for i in range(g.start,g.start+g.n): points.append(ctx.ranks.p[i]-e.pos)
	else:
		for x in [-0.5,0.0,0.5]:
			for y in [-0.5,0.0,0.5]: points.append(Vector2(x*e.d,y*e.w).rotated(e.rot))
	return {"points":points,"r":radius}

static func _choose(ctx: Types.MoveCtx,m: Types.Mover,o: Dictionary,view: Dictionary,returning := false):
	var wd := ctx.wd
	var half := Threat.extent(ctx,m)
	var risk: int = o.get("h_risk",1)
	var preference: int = o.get("h_pattern",0)
	var restriction: int = o.get("h_direction",0)
	returning = returning or m.auto_state.has("returning")
	if returning: restriction = maxi(1,restriction)
	var reach := m.budget*m.allowance()
	var best := {}
	var stage := {}
	var status := "Seeking opportunity"
	var local := Threat.nearby(view.foes,m.pos,reach*wd.ppm+half.length(),4)
	var targets: Array = view.foes.filter(func(f): return o.has("harass_any") or f.unit.id in o.get("harass",[]))
	targets.sort_custom(func(a,b): return m.pos.distance_squared_to(a.unit.pos)<m.pos.distance_squared_to(b.unit.pos))
	for foe in targets.slice(0,8):
		var e: Types.Mover = foe.unit
		if e.u.has("garrison"): continue
		var rel := e.pos-m.pos
		var forward := Vector2.from_angle(e.rot)
		var others := local.filter(func(f): return f.unit!=e)
		var front := -rel.normalized().dot(forward)
		if returning:
			if front>0.35 or foe.v.dot(-rel.normalized())>0.35*foe.speed: continue
			if rel.length()>reach*wd.ppm: continue
			# Track a passing formation while wheeling. Limit prediction to
			# a short interval and recheck before committing to the exit.
			var wheel := absf(angle_difference(m.rot,rel.angle()))/deg_to_rad(maxf(1,m.u.turn_speed))
			var lead := minf(0.22,wheel+rel.length()/(wd.ppm*m.speed()))
			rel += foe.v*lead
		var square := Geo.is_square(e.u)
		var pike := float(e.u.get("anti_cavalry",0))>0.0
		var fragile := float(e.u.org)<0.55*float(e.u.org_max) or float(e.u.morale)<0.4*float(e.u.morale_max)
		var supported := false
		for ally: Types.Mover in view.known:
			if ally!=m and Types.friends(wd,m,ally) and ally.pos.distance_to(e.pos)<ally.rad+e.rad+0.2*wd.ppm:
				supported = true
				break
		var exposed: bool = e.rout or e.u.role=="missile" or e.u.get("density",5)<4
		var cloud := _cloud(ctx,e)
		if cloud.points.is_empty(): continue
		status = "Awaiting safe exit"
		# The approach must start on an allowed side and drive into that side.
		if not (square and risk<3) and not (front>0.4 and pike and risk<3) and (restriction==0 or (not square and front<0.65 and (restriction==1 or front< -0.72))):
			for pattern in [1,2,3]:
				if preference!=0 and preference!=pattern: continue
				if pattern==2 and front>0.65: continue
				var lanes := [-1,1,0]
				# Also probe a sparse internal file between two occupied bands.
				var opening := 0.0
				if pattern==3 and cloud.points.size()>2:
					var across := rel.normalized().orthogonal()
					var offsets := PackedFloat32Array()
					for pt in cloud.points: offsets.append(across.dot(pt))
					offsets.sort()
					var widest: float = 2.1*cloud.r
					for i in range(1,offsets.size()):
						if offsets[i]-offsets[i-1]>widest:
							widest = offsets[i]-offsets[i-1]
							opening = (offsets[i]+offsets[i-1])*0.5
					if absf(opening)>cloud.r: lanes.append(2)
				for lane in lanes:
					if lane==0 and pattern!=3: continue
					var dir := rel.normalized()
					for iteration in 3:
						if lane==2:
							dir = (rel+dir.orthogonal()*opening).normalized()
							break
						var normal := dir.orthogonal()
						var edge := -INF
						for pt in cloud.points: edge = maxf(edge,pt.dot(normal)*lane)
						var overlap := minf(half.y,cloud.r+wd.ppm*0.12)
						# Pass the outer file with 15% of our half-width inside
						# its centre line. A glancing pass stays outside it.
						var offset := edge*0.36
						if pattern==1: offset = edge+cloud.r+half.y-overlap
						elif pattern==2: offset = edge+half.y*0.85
						dir = (rel+normal*offset*lane).normalized()
					if restriction==2 and dir.dot(forward)<0.72: continue
					if restriction==1 and dir.dot(forward)< -0.65: continue
					var first := INF
					var last := -INF
					var files := 0
					for pt in cloud.points:
						var delta: Vector2 = rel+pt
						if absf(dir.cross(delta))>half.y+cloud.r: continue
						first = minf(first,dir.dot(delta)-cloud.r)
						last = maxf(last,dir.dot(delta)+cloud.r)
						files += 1
					if files==0 or first<=half.x: continue
					if pattern==1 and files>maxi(2,ceili(cloud.points.size()*0.35)): continue
					var depth := (last-first)/wd.ppm
					var load: float = float(files)/cloud.points.size()
					var resistance: float = depth*load*float(e.u.get("mass",5))/maxf(1,m.u.get("mass",5))
					if e.rout: resistance *= 0.3
					elif fragile: resistance *= 0.75
					var drive: float = ctx.ranks.groups[m.id].momentum if ctx.ranks else m.u.get("momentum",0)
					resistance *= 1.0+maxf(0,1.0-(drive+first/wd.ppm*float(m.u.get("acceleration",1)))/6)*0.4
					if front>0.65: resistance *= 1.0+float(e.u.get("brace",0))
					if pike and front>0: resistance *= 2
					if resistance>float([0.65,1.5,3,6][risk]): continue
					var turn := absf(angle_difference(m.rot,dir.angle()))
					if turn>0.01 and m.u.turn_speed<=0: continue
					var margin := float([2.5,1.7,1.1,0.65][risk])
					var goal := m.pos+dir*(last+half.x+margin*wd.ppm)
					var contact := m.pos+dir*(first-half.x)
					var cost: float = Route._travel(wd,m,m.pos,goal,wd.zones,false)*m.speed()+turn*m.u.turn_cost/(PI/2)
					cost += resistance+margin*0.5+maxf(0,1-m.pace)
					if cost>reach:
						status = "Insufficient movement"
						continue
					if not Route._clear(wd,m,m.pos,goal,m.rot): continue
					if Geo.obb_overlap(goal,dir.angle(),half.y*2,half.x*2,e.pos,e.rot,foe.size.y*2,foe.size.x*2): continue
					var danger := _risk(ctx,m,half,view.known,others,goal,contact)
					if danger>float([0.3,1,1.8,2.8][risk]): continue
					var score: float = cost*0.25+turn*(1+m.speed()*0.1)+danger*4+resistance+load
					if pattern==2:
						# Reward a strike against a pinned or weakened target.
						# Otherwise keep a premium for the extra files exposed.
						score += -1.3 if supported or fragile else 0.35
					if pattern==3:
						score += 2.5-risk*0.65-float(m.u.get("mass",5))*0.15
						if not exposed and not fragile: score += 2
						if m.u.get("heavy",false): score -= 2
					if m.auto_state.get("target")==e.id: score -= 0.5
					if m.auto_state.get("pattern")==pattern: score -= 0.35
					if m.auto_state.has("dir"): score += 2*(1-dir.dot(m.auto_state.dir))
					if pattern==1: score -= 1.0 if risk==0 else 0.0
					if returning:
						# Prefer the trailing corner over the leading files.
						score += 2.5*dir.dot(forward)
					if score<best.get("score",INF):
						best = {"raid":true,"score":score,"target":e.id,"pattern":pattern,"contact":contact,"goal":goal,"dir":dir}
		if returning or not best.is_empty() or square: continue
		if pike and front>0.65 and risk<3 and rel.length()<6*wd.ppm: continue
		if front< -0.85 and rel.length()<foe.size.length()+half.length()+3*wd.ppm: continue
		# Stage outside the contact envelope. Never cross the target to stage.
		var radius: float = foe.size.length()+half.length()+2*wd.ppm
		for angle in [PI,2.3,-2.3,1.57,-1.57,0.85,-0.85]:
			var p := e.pos+forward.rotated(angle)*radius
			if p.distance_to(m.pos)<wd.ppm*0.4: continue
			if rel.length()<radius+wd.ppm and cos(angle)>front-0.05: continue
			var near := Geometry2D.get_closest_point_to_segment(e.pos,m.pos,p)
			if near.distance_to(e.pos)<radius-1.6*wd.ppm: continue
			if not Route._clear(wd,m,m.pos,p,m.rot): continue
			var danger := _risk(ctx,m,half,view.known,others,p,p.lerp(m.pos,0.5))
			if danger>1+risk*0.4: continue
			var score := p.distance_to(m.pos)/wd.ppm+danger*3+cos(angle)*radius/wd.ppm*1.6
			if m.auto_state.get("goal")==p: score -= 3
			if score<stage.get("score",INF): stage = {"raid":true,"target":e.id,"goal":p,"score":score}
	if returning and best.is_empty():
		if m.auto_state.has("returning"):
			Auto.clear(m)
			m.auto_state = {"raid":true,"evading":true,"finished":true}
			o.h_status = "Regrouping"
		return
	if returning:
		best.returning = true
		best.evading = true
	if best.is_empty():
		best = stage
		if not stage.is_empty(): status = "Moving to flank"
	else:
		var gap := m.pos.distance_to(best.contact)/wd.ppm
		if gap<=maxf(1.6,m.speed()*0.32) and (not returning or absf(angle_difference(m.rot,best.dir.angle()))<0.25):
			best.pass_target = best.target
			status = "Committed - "+LABEL[best.pattern]
		else: status = ("Swinging back - " if returning else "Preparing ")+LABEL[best.pattern]
	o.h_status = status
	var prior := m.auto_state
	var abandoned: int = prior.get("abandoned",0)
	if prior.has("pattern") and (not best.has("pattern") or best.target!=prior.target): abandoned += 1
	best.abandoned = abandoned
	if not best.has("goal"):
		Auto.clear(m)
		m.auto_state = {"raid":true,"retry":ctx.tick+18,"abandoned":abandoned}
	elif m.auto_state.get("goal")==best.goal and not m.done:
		m.auto_state = best
	else: _move(m,best)

static func _risk(ctx: Types.MoveCtx,m: Types.Mover,half: Vector2,known: Array,others: Array,goal: Vector2,contact: Vector2) -> float:
	var rot := (goal-m.pos).angle()
	var risk := 0.0
	for ally: Types.Mover in known:
		if ally==m or not Types.friends(ctx.wd,m,ally): continue
		var end: Vector2 = ally.auto_state.get("goal",ally.pos) if ally.team==m.team else ally.pos
		# Reserve both full corridors, including a formation that starts close
		# and fans out. Allow a tight start only if separation never decreases.
		var margin := half.y+ally.rad
		var start_gap := m.pos.distance_to(ally.pos)
		var clearance := minf(margin,start_gap)
		if end!=ally.pos:
			var pair := Geometry2D.get_closest_points_between_segments(m.pos,goal,ally.pos,end)
			if pair[0].distance_to(pair[1])+0.01<clearance: return INF
		elif ally.pos.distance_to(Geometry2D.get_closest_point_to_segment(ally.pos,m.pos,goal))+0.01<clearance:
			return INF
		if goal.distance_to(end)<margin: return INF
	for p in [m.pos.lerp(contact,0.5),contact,contact.lerp(goal,0.5),goal]:
		var elapsed := m.pos.distance_to(p)/(m.speed()*ctx.wd.ppm)
		risk = maxf(risk,Threat.danger(ctx.wd,p,rot,half,others,2.1,elapsed))
	return risk
