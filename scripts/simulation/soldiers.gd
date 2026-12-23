extends "formation.gd"

# Authoritative per-soldier movement. Orders and budgets still belong to Movers.
const Types = preload("sim_types.gd")
const Defs = preload("../defs.gd")
const Terrain = preload("terrain_effects.gd")
const Movement = preload("movement.gd")
const Melee = preload("melee.gd")
const DWELL := 6
const DEFAULTS := {"soldiers":30,"rank_depth":0,"fighting_ranks":2,"shooting_ranks":2,
	"half_damage_back":false,"mass":5,"momentum":0.0,"acceleration":1.0,"cohesion":6,"snap":false,"magnitude_lost":0}
const FIELDS := [
	{"t":"header","label":"Soldier movement"},
	{"t":"int","k":"soldiers","label":"Soldiers","min":1,"max":120},
	{"t":"int","k":"rank_depth","label":"Ranks (0 = auto)","min":0,"max":120},
	{"t":"int","k":"fighting_ranks","label":"Fighting ranks","min":1,"max":120},
	{"t":"int","k":"shooting_ranks","label":"Shooting ranks","min":1,"max":120},
	{"t":"bool","k":"half_damage_back","label":"Half damage for back ranks"},
	{"t":"num","k":"density","label":"Density","step":1.0,"min":0,"max":10},
	{"t":"int","k":"mass","label":"Mass","min":1,"max":10},
	{"t":"num","k":"acceleration","label":"Acceleration / MU","min":0.0,"max":10.0,"step":0.1},
	{"t":"int","k":"cohesion","label":"Cohesion","min":1,"max":10},
	{"t":"bool","k":"snap","label":"Seek exposed flanks"}]

var groups := {}
var joining := {}
var ids := PackedInt32Array()
var p := PackedVector2Array()
var local_slot := PackedVector2Array()
var radius := PackedFloat32Array()
var shove := PackedVector2Array()
var age := {}
var history := []
var fights := {}
var settle := DWELL
var dead := {}
var cell := 1.0

static func damage_scale(u: Dictionary) -> float:
	return clampf(1.0-0.25*int(u.get("magnitude_lost",0)),0.0,1.0)

# Work from the headcount at the start of this magnitude. Rounding separate
# markers would make small formations immune or charge too many casualties.
static func marker_strength(u: Dictionary, markers: int) -> void:
	var mag := maxi(1,u.magnitude)
	var before := clampi(u.get("soldiers",30),1,120)
	if not u.has("marker_base"):
		var fraction := 1.0-0.25*clampi(u.casualties,0,mag)/mag
		u.marker_base = clampi(roundi(before/fraction),before,120)
	var base: int = u.marker_base
	var remaining := maxi(1,base-roundi(base*0.25*markers/mag))
	if markers >= u.casualties:
		remaining = mini(before,remaining)
	u.casualties = markers
	if before==remaining: return
	var old := layout(u,1.0)
	u.soldiers = remaining
	if Geometry.is_square(u): return
	var fresh := layout(u,1.0)
	# Contract the footprint when a file disappears instead of making
	# the surviving collision discs bigger. Preserve the ordered rank count.
	if not Geometry.is_wedge(u) and not Geometry.is_square(u):
		u.w *= float(fresh.widths.max())/old.widths.max()
		u.d *= float(fresh.widths.size())/old.widths.size()
		fresh = layout(u,1.0)
	var scale: float = old.pitch/fresh.pitch
	u.w *= scale
	u.d *= scale

# Count actual files, including short last ranks and widening wedges.
static func volley(u: Dictionary, widths: Array) -> Dictionary:
	var limit := clampi(u.get("shooting_ranks",DEFAULTS.shooting_ranks),1,120)
	var full := 0
	var half := 0
	var total := 0
	for row in widths.size():
		total += widths[row]
		if row<limit:
			full += widths[row]
		elif row<2*limit and u.get("half_damage_back",false):
			half += widths[row]
	var strength := damage_scale(u)
	var scale := (full+0.5*half)/total*strength
	return {"full":full,"half":half,"total":total,"scale":scale,"strength":strength,
		"summary":"%d full · %d half · %d idle · %s%% damage" % [full,half,total-full-half,snappedf(scale*100,0.1)]}

func deploy(m: Types.Mover, g: Dictionary, ppm: float, files: int, facing: float):
	var target := reformed(m.u,ppm,files)
	for field in ["rank_depth","w","d"]:
		m.u[field] = target[field]
	refresh_layout(m,g,ppm,facing)

func refresh_layout(m: Types.Mover, g: Dictionary, ppm: float, facing: float):
	var footprint := Geometry.span(m.u)*ppm
	m.w = footprint.x
	m.d = footprint.y
	m.rad = Vector2(m.w,m.d).length()*0.5+1.0
	var shape := layout(m.u,ppm)
	g.spots = shape.spots
	if shape.has("angles"): g.angles = shape.angles
	else: g.erase("angles")
	g.widths = shape.widths
	if m.u.role=="missile": m.shooting_profile = volley(m.u,g.widths)
	g.setting_ticks = 0
	g.fill = shape.fill
	g.target_r = shape.r
	g.cohesion = cohesion(m.u)
	g.reforming = true
	g.best = INF
	g.stall = 0
	g.spread = 0
	assign_slots(g,facing)
	settle = maxi(settle, DWELL)

# Growing a disc into a nearby soldier would leave both stuck. Increase
# the group's radius only as space opens up, including during a wheel.
func update_radius(g: Dictionary, near: Array):
	if is_equal_approx(g.r,g.target_r): return
	var allowed: float = g.target_r
	if allowed>g.r:
		for i in g.assignment:
			for j in near[i]:
				var gap := p[i].distance_to(p[j])-0.001
				allowed = minf(allowed,gap*0.5 if ids[j]==ids[i] else gap-radius[j])
		allowed = maxf(g.r,minf(allowed,g.r*1.15))
	g.r = allowed
	cell = maxf(cell,g.r*5)
	for i in g.assignment: radius[i] = g.r

# Minimum squared walking distance (Hungarian assignment). Unlike sorting
# into rows, this can shift a whole chain of soldiers to free a central slot.
func assign_slots(g: Dictionary, facing: float):
	var n: int = g.n
	var u := PackedFloat64Array()
	var v := PackedFloat64Array()
	var match_slot := PackedInt32Array()
	var via := PackedInt32Array()
	u.resize(n+1)
	v.resize(n+1)
	match_slot.resize(n+1)
	via.resize(n+1)
	var start := PackedVector2Array()
	for i in range(g.start,g.start+n):
		start.append((p[i]-p[g.start]).rotated(-facing))
	for a in range(1,n+1):
		match_slot[0] = a
		var best := PackedFloat64Array()
		var used := PackedByteArray()
		best.resize(n+1)
		best.fill(INF)
		used.resize(n+1)
		var j := 0
		while match_slot[j]!=0:
			used[j] = 1
			var i := match_slot[j]
			var delta := INF
			var dest := 0
			for k in range(1,n+1):
				if used[k]: continue
				var cost := start[i-1].distance_squared_to(g.spots[k-1])-u[i]-v[k]
				if cost<best[k]:
					best[k] = cost
					via[k] = j
				if best[k]<delta:
					delta = best[k]
					dest = k
			for k in n+1:
				if used[k]:
					u[match_slot[k]] += delta
					v[k] -= delta
				else: best[k] -= delta
			j = dest
		while j!=0:
			match_slot[j] = match_slot[via[j]]
			j = via[j]
	for k in n:
		var index: int = g.start+match_slot[k+1]-1
		g.assignment[k] = index
		local_slot[index] = g.spots[k]

# When two paths cross, exchange destinations without moving either body.
# This also lets a turning column dress ranks without files walking through one another.
func uncross(g: Dictionary, angle: float) -> bool:
	var changed := false
	var axis := Vector2.from_angle(-angle)
	var order: Array = g.assignment
	for a in order.size():
		for b in range(a+1,order.size()):
			var i: int = order[a]
			var j: int = order[b]
			var gap := p[i]-p[j]
			var local := Vector2(gap.x*axis.x-gap.y*axis.y,gap.x*axis.y+gap.y*axis.x)
			if local.dot(local_slot[i]-local_slot[j]) < -0.001:
				order[a] = j
				order[b] = i
				local_slot[i] = g.spots[b]
				local_slot[j] = g.spots[a]
				changed = true
	return changed

func setup(ctx: Types.MoveCtx, previous: Dictionary = {}):
	for m: Types.Mover in ctx.movers:
		var g := layout(m.u,ctx.wd.ppm)
		if m.u.role=="missile":
			m.shooting_profile = volley(m.u,g.widths)
			# The opening shot is sampled before the soldier solver attaches.
			for hit in ctx.hits.get(m.id,{}).values():
				hit.profile = m.shooting_profile
		g.start = p.size()
		g.n = g.spots.size()
		g.assignment = range(g.start,g.start+g.n)
		g.reforming = false
		g.dressing = false
		g.setting_ticks = 0
		g.target_r = g.r
		g.loose = false
		g.drive = Vector2.ZERO
		g.march = 0.0
		g.lag = Vector2.ZERO
		g.power = 0.0
		g.momentum = clampf(m.u.get("momentum",0.0),0,10)
		g.cohesion = cohesion(m.u)
		g.allowance = clampi(m.u.get("fighting_ranks",DEFAULTS.fighting_ranks),1,120)
		g.enemy = {}
		for other: Types.Mover in ctx.movers:
			if not Types.friends(ctx.wd,m,other): g.enemy[other.id] = true
		groups[m.id] = g
		var prior: Dictionary = previous.get(m.id,{})
		var carry: bool = prior.get("slots",null)==g.spots and prior.get("r",0)==g.r
		g.loose = m.rout or (carry and prior.get("loose",false))
		for k in g.n:
			var at: Vector2 = prior.offsets[k] if carry else g.spots[k]
			ids.append(m.id)
			p.append(m.pos+at.rotated(m.rot))
			local_slot.append(g.spots[k])
			radius.append(g.r)
			cell = maxf(cell,g.r*5)
	shove.resize(p.size())
	capture(ctx,[])

func positions(ctx: Types.MoveCtx) -> Dictionary:
	var result := {}
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		var offsets := PackedVector2Array()
		for i in g.assignment:
			offsets.append((p[i]-m.pos).rotated(-m.rot))
		result[m.id] = {"offsets":offsets,"slots":g.spots,"r":g.r,"loose":g.loose}
	return result

# Retire figures from the end of this group's packed range. Other groups
# keep their indices and contact timers through a mid-move missile ruling.
func reduce_strength(u: Dictionary, ppm: float) -> Dictionary:
	var g: Dictionary = groups[u.id]
	# A reduction may never claim packed slots belonging to another group.
	u.soldiers = clampi(u.soldiers,1,g.n)
	var shape := layout(u,ppm)
	g.n = shape.spots.size()
	g.target_r = shape.r
	g.fill = shape.fill
	g.cohesion = cohesion(u)
	g.spots = shape.spots
	if shape.has("angles"): g.angles = shape.angles
	g.widths = shape.widths
	g.r = shape.r
	g.assignment = range(g.start,g.start+g.n)
	assign_slots(g,u.rot)
	var offsets := PackedVector2Array()
	for i in g.assignment:
		radius[i] = g.r
		offsets.append((p[i]-u.pos).rotated(-u.rot))
	if not history.is_empty() and history[-1].has(u.id):
		var row: Dictionary = history[-1][u.id]
		for field in ["p","sides","depths"]: row[field] = row[field].slice(0,g.n)
		row.r = g.r
		if g.has("angles"): row.angles = assigned_angles(g)
		row.counts = [0,0,0,0]
		for side in row.sides:
			if side>=0: row.counts[side] += 1
	return {"offsets":offsets,"slots":g.spots,"r":g.r,"loose":g.loose}

func neighbors() -> Array:
	var grid := {}
	var near := []
	for i in p.size():
		near.append([])
		if dead.has(ids[i]): continue
		if i>=groups[ids[i]].start+groups[ids[i]].n: continue
		var c := Vector2i((p[i]/cell).floor())
		for x in range(c.x-1,c.x+2):
			for y in range(c.y-1,c.y+2):
				for j in grid.get(Vector2i(x,y),[]):
					var reach := (radius[i]+radius[j])*2.5
					if p[i].distance_squared_to(p[j])<=reach*reach:
						near[i].append(j)
						near[j].append(i)
		if not grid.has(c): grid[c] = []
		grid[c].append(i)
	# Only the officer and the designated formation may pass through one
	# another. Keep every other collision, including intervening allies.
	for id in joining:
		var i: int = groups[id].start
		for j in near[i].duplicate():
			if ids[j]==joining[id] or groups[id].get("joined",false):
				near[j].erase(i)
				near[i].erase(j)
	return near

# Open a corridor in the direction of the allied march. Move the files
# outwards using the normal swept-disc solver, including terrain and enemies.
func _yield_files(ctx: Types.MoveCtx, goals: PackedVector2Array, subdivisions: int) -> int:
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		if not m.u.get("yield_allies",false) and not Defs.is_routing(m.u): continue
		if m.joined: continue
		for ally: Types.Mover in ctx.movers:
			if ally==m or ally.joined or g.enemy.has(ally.id): continue
			if ally.u.role=="commander" and ally.charge==m.id: continue
			if not m.u.get("yield_allies",false) and (ally.charge<0 or ally.u.role=="commander"): continue
			var moving: Dictionary = groups[ally.id]
			if moving.march<0.001: continue
			# When both opt in, open one corridor. The slower unit yields,
			# with unit ID breaking ties so playback and rewind agree.
			if ally.u.get("yield_allies",false) and g.march>0.001:
				if is_equal_approx(g.march,moving.march):
					if m.id<ally.id: continue
				elif g.march>moving.march: continue
			var axis: Vector2 = moving.drive
			var side := axis.orthogonal()
			var gap := m.pre_pos-ally.pre_pos
			var along := gap.dot(axis)
			var f := Geometry.fwd(m.rot)
			var depth := 0.5*(absf(f.dot(axis))*m.d+absf(f.dot(side))*m.w+ally.d)
			var width := 0.5*(absf(f.dot(side))*m.d+absf(f.dot(axis))*m.w+ally.w)
			# Allow time to split before the front files meet. Keep the
			# corridor open until the rear files have cleared one another.
			if absf(gap.dot(side))>=width or along < -depth-g.r-moving.r: continue
			var closing: float = moving.march-g.drive.dot(axis)*g.march
			if closing<=0.0 or along>depth+ally.w*0.85: continue
			if along>depth and ally.si<ally.steps.size() and ally.pos.distance_to(ally.steps[ally.si].p)<along-depth: continue
			# Until the back files clear, keep both formations exposed, even
			# if the passing unit happens to be exactly on its own slots.
			if not g.loose: g.power *= 0.25
			if not moving.loose: moving.power *= 0.25
			g.loose = true
			moving.loose = true
			g.crossing = true
			moving.crossing = true
			if not g.has("yield_origin"): g.yield_origin = m.pre_pos
			var clearance: float = ally.w*0.5+g.r+moving.r
			for i in g.assignment:
				var lateral := (goals[i]-ally.pre_pos).dot(side)
				var direction := 1.0 if lateral>=0 else -1.0
				var shift := maxf(0,clearance-absf(lateral)*0.1)
				goals[i] += side*direction*shift
			g.stride = maxf(g.stride,closing*Movement.RUSH_SPEED)
			subdivisions = maxi(subdivisions,ceili(g.stride/(g.r*0.55)))
			break
	return subdivisions


# Each runner follows a path to their own slot, including while the last
# stragglers are still arriving. Reuse bends until the slot or blockers move.
func run_goal(ctx: Types.MoveCtx, m: Types.Mover, g: Dictionary, i: int, target: Vector2) -> Vector2:
	var routes: Dictionary = g.routes
	var path: Array = routes.get(i,[])
	if path.is_empty() or path.back().p!=target:
		var probe := Movement.Planner.runner(m,p[i],radius[i])
		path = Movement.Planner.route(ctx.wd,probe,target,m.route_blocks,false)
		if path.is_empty():
			return Movement.Planner.approach(ctx.wd,probe,target,m.route_blocks,false)
		routes[i] = path
	# Several files may share a corner. Let the outer file pass as soon
	# as it can see the next bend instead of queueing on the same pixel.
	if path.size()>1 and p[i].distance_to(path[0].p)<radius[i]*3.0:
		var probe := Movement.Planner.runner(m,p[i],radius[i])
		if Movement.Planner._clear(g.run_world,probe,p[i],path[1].p,0.0):
			path.pop_front()
	return path[0].p

func act(ctx: Types.MoveCtx, active: bool):
	var goals := PackedVector2Array()
	goals.resize(p.size())
	joining.clear()
	for id in groups:
		if not ctx.by_id.has(id): dead[id] = true
		elif ctx.by_id[id].u.role=="commander":
			if ctx.by_id[id].charge>=0: joining[id] = ctx.by_id[id].charge
			groups[id]["joined"] = ctx.by_id[id].joined
	var near := neighbors()
	var subdivisions := 1
	if not active: settle -= 1
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		# Organization may have changed during a missile ruling.
		g.crossing = false
		g.cohesion = cohesion(m.u)
		if not is_equal_approx(g.fill,density(m.u)/10.0):
			var reduced := layout(m.u,ctx.wd.ppm)
			g.fill = reduced.fill
			g.target_r = reduced.r
			g.spots = reduced.spots
			for k in g.n: local_slot[g.assignment[k]] = g.spots[k]
		var leg := m.si
		var order: Dictionary = m.steps[leg] if leg<m.steps.size() else {}
		var rushing: bool = not g.dressing and order.get("rush",false) and not m.halted and not m.done and m.budget>0
		var origin := m.pos
		var at_front: bool = order.has("reform") and m.stage==2 and m.via.is_empty()
		if rushing:
			# Keep route timing independent of the scattered soldiers' centroid.
			if not is_same(g.get("applied"),order):
				var files: int = order.get("reform", layout(m.u,ctx.wd.ppm).widths.max())
				var asked: Variant = order.get("face",null)
				var facing: float = float(asked) if asked!=null else m.rot
				deploy(m,g,ctx.wd.ppm,files,facing)
				g.applied = order
				g.guide = m.pos
				g.loose = true
			m.pos = g.guide
			origin = m.pos
		if not g.dressing:
			Movement._act(m,ctx.wd,[])
			if rushing: g.guide = m.pos
			if is_change(order) and m.si>leg:
				refresh_layout(m,g,ctx.wd.ppm,m.rot)
				g.dressing = true
				g.anchor = m.pos
				g.fast = false
				g.lag = Vector2.ZERO
				# The switch already paid its fixed cost. Cap the time spent
				# trying to reach occupied slots, then continue the route.
				var distance := 0.0
				for i in g.assignment:
					distance = maxf(distance,p[i].distance_to(m.pos+local_slot[i].rotated(m.rot)))
				g.setting_ticks = clampi(ceili(distance/maxf(0.01,m.speed()*ctx.wd.ppm*Movement.DT))+30,1,180)
			# Only a completed waypoint (including its final turn) changes
			# an ordered formation. A blocked or truncated march keeps its ranks.
			if order.has("reform") and m.si>leg and (at_front or m.pos.distance_to(order.p)<0.01):
				if not rushing: deploy(m,g,ctx.wd.ppm,order.reform,m.rot)
				g.dressing = true
				g.anchor = order.p
				g.fast = rushing
				m.progressed = true
		update_radius(g,near)
		if m.rout: g.loose = true
		g.running = m.rout or (rushing and not g.dressing)
		var aim: Variant = order.get("face",null)
		var facing: float = float(aim) if rushing and aim!=null else m.rot
		if (g.reforming or g.has("yield_origin")) and ctx.tick%4==0: uncross(g,facing)
		var step := m.pos-origin
		g.drive = step.normalized()
		if step.length_squared()<0.00001: g.lag = Vector2.ZERO
		var center: Vector2 = m.pos+g.lag
		if g.has("yield_origin"):
			if step.length_squared()>0.00001:
				g.yield_origin = m.pos
			else:
				center = g.yield_origin
		if g.dressing: center = g.anchor
		elif rushing: center = order.p
		g.march = step.length()
		g.stride = maxf(g.march,minf(g.r*0.48,maxf(g.march*1.15,ctx.wd.ppm*0.065)))
		if g.reforming and (m.budget>0 or g.setting_ticks>0):
			var rate := Movement.RUSH_SPEED if rushing or (g.dressing and g.fast) else 1.0
			g.stride = m.speed()*ctx.wd.ppm*Movement.DT*rate*(1.0-float(m.ti.pen))
		if g.reforming and m.budget<=0 and g.setting_ticks==0: g.stride = g.march
		subdivisions = maxi(subdivisions,ceili(g.stride*(1.12 if g.running else 1.0)/(g.r*0.55)))
		g.power = (5.0+g.momentum)*(clampi(m.u.get("mass",5),1,10)+2.0)*(0.55+g.fill*0.65)
		if g.loose: g.power *= 0.25
		if m.rout: g.power = 0.0
		var navigating: bool = rushing or (g.dressing and g.fast)
		if g.dressing and g.fast and ctx.tick%6==0:
			m.route_blocks = Movement.Charge._live_blocks(ctx,m,true)
		if navigating and g.get("blockers")!=m.route_blocks:
			g.blockers = m.route_blocks
			g.routes = {}
			var probe := Movement.Planner.runner(m,m.pos,g.r)
			g.run_world = Movement.Planner._planning_world(ctx.wd,probe,m.route_blocks)
		elif not navigating:
			g.erase("run_world")
			g.erase("blockers")
			g.erase("routes")
		for i in range(g.start,g.start+g.n):
			if m.rout:
				# Flee from the current position, never wheel or seek a rank slot.
				var scatter := float((i*11+m.id)%17-8)*0.022
				goals[i] = p[i]+m.rout_dir.rotated(scatter)*g.march*1.15
			else:
				goals[i] = center+local_slot[i].rotated(facing)*(1.4 if g.dressing and g.spread>0 else 1.0)
				if navigating:
					goals[i] = run_goal(ctx,m,g,i,goals[i])
	subdivisions = _yield_files(ctx,goals,subdivisions)
	steer(ctx,near,goals)
	var next := shove.duplicate()
	var force := PackedFloat32Array()
	for i in p.size():
		next[i] *= 0.72
		var g: Dictionary = groups[ids[i]]
		var backing := 0.0
		for j in near[i]:
			if ids[i]!=ids[j]: continue
			var tail: Vector2 = p[i]-p[j]
			var ratio := tail.length()/(radius[i]+radius[j])
			if ratio<1.55:
				backing += maxf(0,tail.normalized().dot(g.drive))*clampf((1.55-ratio)*2,0,1)
			if ratio<1.14 and shove[j].dot(tail)>0 and shove[j].length()*0.91>next[i].length():
				next[i] = shove[j]*0.91
		force.append(g.power if g.loose else g.power*(1+0.48*minf(backing,1.7)))
	var pairs := []
	for i in p.size():
		var a: Dictionary = groups[ids[i]]
		for j in near[i]:
			if j<=i or not a.enemy.has(ids[j]): continue
			pairs.append(Vector2i(i,j))
			if age.get(Vector2i(i,j),0)<DWELL: continue
			var gap: Vector2 = p[j]-p[i]
			if gap.length()>(radius[i]+radius[j])*1.15: continue
			var b: Dictionary = groups[ids[j]]
			var n := gap.normalized()
			var x := force[i]*maxf(0,a.drive.dot(n))
			var y := force[j]*maxf(0,-b.drive.dot(n))
			if maxf(x,y)<0.01: continue
			# A stationary formation still resists, with mass and density.
			if a.march<0.001: x = a.power*0.65
			if b.march<0.001: y = b.power*0.65
			var diff := x-y
			if absf(diff)<2: continue
			var loser: int = j if diff>0 else i
			var winner: int = i if diff>0 else j
			var lead: Dictionary = groups[ids[winner]]
			if lead.march<0.001: continue
			var drive: Vector2 = lead.drive
			var side := drive.orthogonal()
			var out := 1 if side.dot(p[loser]-ctx.by_id[ids[winner]].pos)>=0 else -1
			var advantage := clampf((absf(diff)-18)/120,0,1)
			var axis := (drive+side*out*advantage*1.5).normalized()
			var load := minf(radius[loser]*(0.7+advantage*0.6),lead.march*(1.18+advantage*1.32))
			if next[loser].length()<load: next[loser] = axis*load
	shove = next
	# Small figures and fast movers need more than one swept step. Rebuild
	# neighborhoods between steps so an approaching pair cannot tunnel.
	for sub in subdivisions:
		if sub>0: near = neighbors()
		# In free space move the leading files first so a tightly packed
		# rank does not spend movement waiting for its own front to step.
		var ordered := []
		for index in ctx.movers.size():
			var m: Types.Mover = ctx.movers[index if (ctx.tick+sub)%2==0 else ctx.movers.size()-1-index]
			var body: Dictionary = groups[m.id]
			var files := range(body.start,body.start+body.n)
			var open := true
			for i in files:
				for j in near[i]:
					if ids[j]!=m.id:
						open = false
						break
				if not open: break
			if open and body.march>0.0:
				files.sort_custom(func(i,j): return p[i].dot(body.drive)>p[j].dot(body.drive))
			elif (ctx.tick+sub)%2!=0: files.reverse()
			ordered.append_array(files)
		for i: int in ordered:
			if dead.has(ids[i]): continue
			var g: Dictionary = groups[ids[i]]
			var stride: float = g.stride
			# Stable individual paces break up even a straight run to an identical line.
			if g.running: stride *= 0.88+0.02*((i*7+ids[i])%13)
			var aim := goals[i]-p[i]
			var delta := (aim.limit_length(stride/subdivisions)+shove[i]/subdivisions).limit_length(radius[i]*0.55)
			if delta.length_squared()>0.00001:
				var world: Types.World = g.get("run_world",ctx.wd)
				# A moving blocker can overtake a runner. Allow them to leave
				# its footprint while retaining physical soldier collisions.
				if world!=ctx.wd and Terrain.hits_impassable(world,p[i],0,radius[i]*2/0.98,radius[i]*2/0.98):
					world = ctx.wd
				walk(world,i,near[i],delta)
	if subdivisions>1:
		pairs.clear()
		for i in p.size():
			for j in near[i]:
				if j>i and groups[ids[i]].enemy.has(ids[j]): pairs.append(Vector2i(i,j))
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		var mean := Vector2.ZERO
		for i in range(g.start,g.start+g.n):
			mean += (p[i] if m.rout else p[i]-local_slot[i].rotated(m.rot))/g.n
		g.lag = (g.lag+m.pos-mean).limit_length(minf(m.d*0.65,g.r*5)) if g.march>0.001 else Vector2.ZERO
		if not m.rout and (g.dressing or g.loose):
			var desired: Vector2 = g.anchor if g.dressing else g.get("yield_origin",mean)
			var error := 0.0
			for i in g.assignment:
				error = maxf(error,p[i].distance_to(desired+local_slot[i].rotated(m.rot)))
			if g.dressing and error>0.05 and (g.setting_ticks>0 or (g.setting_ticks==0 and m.budget>0)) and m.u.move>0 and m.u.speed>0:
				# If friends have jammed, open temporary gaps before closing ranks.
				if g.spread>0:
					g.spread -= 1
				elif error<g.best-0.1:
					g.best = error
					g.stall = 0
				else:
					g.stall += 1
					if g.stall>=5 and g.n>1 and not g.get("in_contact",false):
						g.spread = 10
						g.best = INF
						g.stall = 0
				# Finish this deployment before starting a subsequent order.
				if g.setting_ticks>0:
					g.setting_ticks -= 1
					if g.setting_ticks==0: g.setting_ticks = -1
				else:
					m.budget = maxf(0,m.budget-Movement.DT*m.speed()/m.allowance())
				m.progressed = true
				settle = maxi(settle,2)
			elif g.dressing or not g.reforming:
				g.dressing = false
				g.setting_ticks = 0
				g.reforming = false
				m.progressed = true
				if not g.running and not g.crossing and error<maxf(0.06,g.r*0.3):
					g.loose = false
					g.erase("yield_origin")
		m.pos = mean
		m.dirty = true
		m.ti = Terrain.terrain_info(ctx.wd,m.pos,m.u)
		m.height = m.ti.h
		# Movement allowance is spent on the attempted advance. Run distance
		# only credits ground actually gained, never forced displacement.
		var gain := clampf((m.pos-m.pre_pos).dot(g.drive)/ctx.wd.ppm,0,g.march/ctx.wd.ppm)
		m.moved = m.pre_moved+gain
		# Only resolved progress counts. The next collision uses this speed.
		g.momentum = minf(10.0,g.momentum+gain*clampf(m.u.get("acceleration",1.0),0,10))
		if m.moved_fwd>m.pre_moved_fwd: m.moved_fwd = m.pre_moved_fwd+gain
	# Ride with the host after reaching its center. Merge on confirmed movement.
	for m: Types.Mover in ctx.movers:
		if m.u.role!="commander" or not ctx.by_id.has(m.charge) or m.halted: continue
		var host: Types.Mover = ctx.by_id[m.charge]
		if not m.joined and minf(m.pos.distance_to(host.pre_pos),m.pos.distance_to(host.pos))>0.01: continue
		m.joined = true
		m.done = true
		m.pos = host.pos
		m.rot = host.rot
		p[groups[m.id].start] = host.pos
	capture(ctx,pairs,near)

func walk(wd: Types.World, i: int, near: Array, delta: Vector2):
	var best := Vector2.ZERO
	var score := 0.0
	for angle in [0.0,0.65,-0.65,1.2,-1.2]:
		var step := delta.rotated(angle)
		var fraction := 1.0
		for j in near:
			var gap: Vector2 = p[j]-p[i]
			var along := gap.dot(step)
			if along<=0: continue
			var d := radius[i]+radius[j]+0.001
			var disc := along*along-step.length_squared()*(gap.length_squared()-d*d)
			if disc>0: fraction = minf(fraction,(along-sqrt(disc))/step.length_squared())
			if fraction<=0: break
		if fraction<=0: continue
		step *= fraction
		var dest := p[i]+step
		if step.dot(delta)<=score or not wd.rect.grow(-radius[i]).has_point(dest): continue
		if Terrain.hits_impassable(wd,dest,0,radius[i]*2/0.98,radius[i]*2/0.98): continue
		score = step.dot(delta)
		best = step
		if fraction==1 and angle==0.0: break
	p[i] += best

func steer(ctx: Types.MoveCtx, near: Array, goals: PackedVector2Array):
	if fights.is_empty(): return
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		if g.loose or g.dressing or not m.u.get("snap",false) or m.rout or g.cohesion==10: continue
		var limit := roundi(g.n*(10-g.cohesion)/9.0)
		for i in range(g.start,g.start+g.n):
			if limit<=0: break
			var tied := false
			for j in near[i]:
				if g.enemy.has(ids[j]) and p[i].distance_to(p[j])<=(radius[i]+radius[j])*1.16:
					tied = true
				if ids[i]==ids[j] and g.drive.dot(p[j]-p[i])>radius[i] and p[i].distance_to(p[j])<radius[i]*2.6:
					tied = true
			if tied: continue
			var best: float = radius[i]*(10-g.cohesion)*1.8
			var goal := goals[i]
			for enemy in g.enemy:
				if not ctx.by_id.has(enemy) or not fights.has(Movement._pair_key(m.id,enemy)): continue
				var other: Dictionary = groups[enemy]
				var f := Geometry.fwd(ctx.by_id[enemy].rot)
				for j in range(other.start,other.start+other.n):
					for axis in [f.orthogonal(),-f.orthogonal(),-f]:
						var spot: Vector2 = p[j]+axis*(radius[i]+radius[j])*1.03
						var cost := goals[i].distance_to(spot)+(radius[i]*3 if axis==-f else 0.0)
						if cost>=best: continue
						var clear := true
						for k in near[j]:
							if k!=i and spot.distance_to(p[k])<radius[i]+radius[k]:
								clear = false
								break
						if clear:
							goal = spot
							best = cost
			if goal!=goals[i]:
				goals[i] = goal
				limit -= 1


static func face(rot: float, gap: Vector2) -> int:
	var v := gap.rotated(-rot)
	if absf(v.x)>=absf(v.y): return 0 if v.x>=0 else 3
	return 1 if v.y<0 else 2

# Start at all sustained enemy contacts simultaneously. The first path to
# each figure is its shortest allied chain, so overlapping fights count once.
func fighting_depths(nearest: Dictionary, near: Array, roots: PackedInt32Array) -> PackedInt32Array:
	var depths := PackedInt32Array()
	depths.resize(p.size())
	var queue := nearest.keys()
	for i in queue:
		depths[i] = 1
		roots[i] = i
	var head := 0
	while head<queue.size():
		var i: int = queue[head]
		head += 1
		var root := roots[i]
		var enemy: int = ids[nearest[root]]
		var next_depth := depths[i]+1
		for j: int in near[i]:
			if depths[j]!=0: continue
			var ally: Dictionary = groups[ids[j]]
			if next_depth>ally.allowance or ally.enemy.has(ids[i]): continue
			if not ally.enemy.has(enemy) or ally.enemy.has(ids[root]): continue
			if p[i].distance_squared_to(p[j])>pow((radius[i]+radius[j])*1.16,2): continue
			depths[j] = next_depth
			roots[j] = root
			queue.append(j)
	return depths

func assigned_angles(g: Dictionary) -> PackedFloat32Array:
	var angles := PackedFloat32Array()
	angles.resize(g.n)
	for k in g.n:
		angles[g.assignment[k]-g.start] = g.angles[k]
	return angles

func capture(ctx: Types.MoveCtx, pairs: Array, near: Array = []):
	var frame := {}
	var table := {}
	var nearest := {}
	var updated := {}
	for pair: Vector2i in pairs:
		var i := pair.x
		var j := pair.y
		var dist := p[i].distance_to(p[j])
		if dist>(radius[i]+radius[j])*1.16: continue
		updated[pair] = age.get(pair,0)+1
		if updated[pair]<DWELL: continue
		for k in [i,j]:
			var other: int = i+j-k
			# Use a stable soldier index to break equidistant contact ties.
			var best := p[k].distance_to(p[nearest[k]]) if nearest.has(k) else INF
			if dist<best or (dist==best and other<nearest[k]):
				nearest[k] = other
	age = updated
	var roots := PackedInt32Array()
	roots.resize(p.size())
	var depths := fighting_depths(nearest,near,roots)
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		g.in_contact = false
		var sides := PackedInt32Array()
		var counts := [0,0,0,0]
		for i in range(g.start,g.start+g.n):
			if depths[i]==0:
				sides.append(-1)
				continue
			if depths[i]==1: g.in_contact = true
			var root := roots[i]
			var j: int = nearest[root]
			var side := face(m.rot,p[j]-p[root])
			sides.append(side)
			counts[side] += 1
			# Support from another allied block belongs to the original fight.
			# It must not create an extra damage ruling or change attack direction.
			var front := ids[root]
			var key := Movement._pair_key(front,ids[j])
			if not table.has(key):
				table[key] = {"a":mini(front,ids[j]),"b":maxi(front,ids[j]),"count":0,"rows":{},"direct":{}}
				for id in [front,ids[j]]:
					table[key].rows[id] = [0,0,0,0]
					table[key].direct[id] = [0,0,0,0]
			if not table[key].rows.has(m.id): table[key].rows[m.id] = [0,0,0,0]
			if depths[i]==1: table[key].direct[m.id][side] += 1
			table[key].rows[m.id][side] += 1
			table[key].count += 1
		frame[m.id] = {"momentum":g.momentum,"p":p.slice(g.start,g.start+g.n),"sides":sides,"depths":depths.slice(g.start,g.start+g.n),"counts":counts,"r":g.r,"loose":g.loose}
		if g.has("angles") and not m.rout: frame[m.id].angles = assigned_angles(g)
	for key in table:
		var hit: Dictionary = table[key]
		if not fights.has(key):
			var a: Types.Mover = ctx.by_id[hit.a]
			var b: Types.Mover = ctx.by_id[hit.b]
			fights[key] = {"count":0,"start_a":a.pos,"start_b":b.pos,"axis":a.pos.direction_to(b.pos),"through":false,"push":0.0,"opening":hit.direct.duplicate(true)}
		var e: Dictionary = fights[key]
		if not e.has("exposed"): e.exposed = {}
		for id in [hit.a,hit.b]:
			if groups[id].loose: e.exposed[id] = true
		if hit.count>e.count:
			e.merge(hit,true)
			e.time = history.size()*Movement.DT
	for e: Dictionary in fights.values():
		if not frame.has(e.a) or not frame.has(e.b): continue
		var a: Types.Mover = ctx.by_id[e.a]
		var b: Types.Mover = ctx.by_id[e.b]
		var axis: Vector2 = e.axis
		var da: float = (a.pos-e.start_a).dot(axis)
		var db: float = (b.pos-e.start_b).dot(axis)
		if maxf(db,-da)>e.push:
			e.push = maxf(db,-da)
			e.pushed = b.id if db>=-da else a.id
		if (b.pos-a.pos).dot(axis)<-0.5*(a.d+b.d):
			# Confirm the crossing with individual positions, even for scattered ranks.
			var crossed_a := 0
			var crossed_b := 0
			for point in frame[a.id].p:
				if (point-b.pos).dot(axis)>b.d*0.5: crossed_a += 1
			for point in frame[b.id].p:
				if (point-a.pos).dot(axis)<-a.d*0.5: crossed_b += 1
			if crossed_a*2>=groups[a.id].n and crossed_b*2>=groups[b.id].n:
				e.through = true
	history.append(frame)

func reports(state: Dictionary) -> Array:
	var result := []
	var wd := Terrain.make_world(state)
	for e: Dictionary in fights.values():
		if not wd.units.has(e.a) or not wd.units.has(e.b): continue
		var a: Dictionary = wd.units[e.a]
		var b: Dictionary = wd.units[e.b]
		var ca: Array = e.opening[e.a]
		var cb: Array = e.opening[e.b]
		var reverse: bool = ca[0]<cb[0]
		var target := ca if reverse else cb
		var mutual: bool = ((ca[0]>0)==(cb[0]>0)) or Geometry.is_square(a) or Geometry.is_square(b)
		var kind := "front" if mutual else ("rear" if target[3]>target[1]+target[2] else "flank")
		var fight := Melee._engagement(wd,b if reverse else a,a if reverse else b,mutual,kind)
		fight["ranks"] = e.rows
		var outcome := "Contact"
		if e.through:
			outcome = "Breakthrough"
		elif e.push>wd.ppm*0.1:
			outcome = "%s pushed back %.1f MU" % [wd.units[e.pushed].name,e.push/wd.ppm]
		fight["rank_note"] = "%s   |   Peak contact at %.2f s" % [outcome,e.time]
		for id in e.rows:
			if id in [e.a,e.b] or not wd.units.has(id): continue
			var c: Array = e.rows[id]
			fight.rank_note += "\n%s supporting · Front %d  Left %d  Right %d  Rear %d" % [wd.units[id].name,c[0],c[1],c[2],c[3]]
		for key in ["a","b"]:
			var victim: int = fight["b" if key=="a" else "a"]
			if e.exposed.has(victim) and (mutual or key=="a"):
				fight[key+"_exposure"] = 1.0
				fight.rank_note += "\n%s caught out of ranks (+1 organization damage)." % wd.units[victim].name
		result.append(fight)
	return result

func snapshot() -> Dictionary:
	var saved := {}
	for id in groups:
		saved[id] = groups[id].duplicate()
		saved[id].assignment = groups[id].assignment.duplicate()
		if groups[id].has("routes"): saved[id].routes = groups[id].routes.duplicate(true)
	return {"groups":saved,"slots":local_slot.duplicate(),"radius":radius.duplicate(),"cell":cell,"p":p.duplicate(),"shove":shove.duplicate(),"age":age.duplicate(),"history":history.size(),
		"fights":fights.duplicate(true),"settle":settle,"dead":dead.duplicate()}

func restore(data: Dictionary):
	for id in groups:
		groups[id] = data.groups[id].duplicate()
		groups[id].assignment = data.groups[id].assignment.duplicate()
		if data.groups[id].has("routes"): groups[id].routes = data.groups[id].routes.duplicate(true)
	local_slot = data.slots.duplicate()
	radius = data.radius.duplicate()
	cell = data.cell
	p = data.p.duplicate()
	shove = data.shove.duplicate()
	age = data.age.duplicate()
	fights = data.fights.duplicate(true)
	settle = data.settle
	dead = data.dead.duplicate()
	history.resize(data.history)
