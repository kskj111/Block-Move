extends "formation.gd"

# Authoritative per-soldier movement. Orders and budgets still belong to Movers.
const Types = preload("sim_types.gd")
const Defs = preload("../defs.gd")
const Terrain = preload("terrain_effects.gd")
const Movement = preload("movement.gd")
const Melee = preload("melee.gd")
const DWELL := 6
const WALK_ANGLES: Array[float] = [0.0, 0.65, -0.65, 1.2, -1.2]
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
var _near_buf: Array = []
var _cell_heads := PackedInt32Array()
var _next_in_cell := PackedInt32Array()
var _group_isolated := true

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

func neighbors(skip_groups: Dictionary = {}) -> Array:
	var count := p.size()
	var near := _near_buf
	if near.size() != count:
		near.resize(count)
		for i in count:
			near[i] = []
	else:
		for i in count:
			(near[i] as Array).clear()
	var px_arr := p
	var rad_arr := radius
	var g_ids := PackedInt32Array()
	var g_start := PackedInt32Array()
	var g_end := PackedInt32Array()
	var g_min_x := PackedFloat32Array()
	var g_min_y := PackedFloat32Array()
	var g_max_x := PackedFloat32Array()
	var g_max_y := PackedFloat32Array()
	var g_max_r := PackedFloat32Array()
	var cell_heads := _cell_heads
	var next_in_cell := _next_in_cell
	if next_in_cell.size() != count:
		next_in_cell.resize(count)
	for id: int in groups:
		if dead.has(id) or skip_groups.has(id): continue
		var group: Dictionary = groups[id]
		var s: int = group.start
		var e: int = s + group.n
		if e <= s: continue
		var mn_x := INF
		var mn_y := INF
		var mx_x := -INF
		var mx_y := -INF
		var mx_r := 0.0
		var same_r := true
		var r0 := rad_arr[s]
		for i in range(s, e):
			var at := px_arr[i]
			var ri := rad_arr[i]
			if at.x < mn_x: mn_x = at.x
			if at.y < mn_y: mn_y = at.y
			if at.x > mx_x: mx_x = at.x
			if at.y > mx_y: mx_y = at.y
			if ri > mx_r: mx_r = ri
			if ri != r0: same_r = false
		g_ids.append(id)
		g_start.append(s)
		g_end.append(e)
		g_min_x.append(mn_x)
		g_min_y.append(mn_y)
		g_max_x.append(mx_x)
		g_max_y.append(mx_y)
		g_max_r.append(mx_r)
		# Intra-group neighbors via flat array grid (zero Dictionary hashing).
		var g_n := e - s
		if g_n <= 1: continue
		var reach_max := mx_r * 5.0
		var reach_sq_max := reach_max * reach_max
		var inv_c := 1.0 / maxf(reach_max, 0.001)
		var cols := int((mx_x - mn_x) * inv_c) + 1
		var rows := int((mx_y - mn_y) * inv_c) + 1
		var grid_size := cols * rows
		if grid_size <= 2048:
			if cell_heads.size() < grid_size:
				cell_heads.resize(grid_size)
			for ci in grid_size:
				cell_heads[ci] = -1
			for i in range(s, e):
				var at := px_arr[i]
				var ax := at.x
				var ay := at.y
				var cx := int((ax - mn_x) * inv_c)
				var cy := int((ay - mn_y) * inv_c)
				var x0 := cx - 1 if cx > 0 else 0
				var x1 := cx + 1 if cx + 1 < cols else cols - 1
				var y0 := cy - 1 if cy > 0 else 0
				var y1 := cy + 1 if cy + 1 < rows else rows - 1
				var neighbors_i: Array = near[i]
				var r_sq := reach_sq_max
				for ry in range(y0, y1 + 1):
					var row_off := ry * cols
					for rx in range(x0, x1 + 1):
						var j: int = cell_heads[row_off + rx]
						while j >= 0:
							var pj := px_arr[j]
							var dx := ax - pj.x
							var dy := ay - pj.y
							if not same_r:
								var reach := (rad_arr[i] + rad_arr[j]) * 2.5
								r_sq = reach * reach
							if dx * dx + dy * dy <= r_sq:
								neighbors_i.append(j)
								(near[j] as Array).append(i)
							j = next_in_cell[j]
				var own_idx := cy * cols + cx
				next_in_cell[i] = cell_heads[own_idx]
				cell_heads[own_idx] = i
		else:
			# Scattered routing unit fallback: pairwise check with X-axis early reject.
			for i in range(s, e):
				var at := px_arr[i]
				var ri := rad_arr[i]
				var neighbors_i: Array = near[i]
				for j in range(i + 1, e):
					var pj := px_arr[j]
					var dx := at.x - pj.x
					var reach := (ri + rad_arr[j]) * 2.5
					if absf(dx) > reach: continue
					var dy := at.y - pj.y
					if dx * dx + dy * dy <= reach * reach:
						neighbors_i.append(j)
						(near[j] as Array).append(i)
	# Cross-group neighbors via group AABB broadphase.
	var num_g := g_ids.size()
	var any_close := false
	for a in num_g:
		var a_min_x := g_min_x[a]
		var a_max_x := g_max_x[a]
		var a_min_y := g_min_y[a]
		var a_max_y := g_max_y[a]
		var a_max_r := g_max_r[a]
		var a_s := g_start[a]
		var a_e := g_end[a]
		for b in range(a + 1, num_g):
			var pad := (a_max_r + g_max_r[b]) * 2.5
			if a_max_x + pad < g_min_x[b] or g_max_x[b] + pad < a_min_x: continue
			if a_max_y + pad < g_min_y[b] or g_max_y[b] + pad < a_min_y: continue
			any_close = true
			var b_s := g_start[b]
			var b_e := g_end[b]
			var bx0 := maxf(a_min_x, g_min_x[b]) - pad
			var bx1 := minf(a_max_x, g_max_x[b]) + pad
			var by0 := maxf(a_min_y, g_min_y[b]) - pad
			var by1 := minf(a_max_y, g_max_y[b]) + pad
			var b_cands := PackedInt32Array()
			for j in range(b_s, b_e):
				var pj := px_arr[j]
				if pj.x >= bx0 and pj.x <= bx1 and pj.y >= by0 and pj.y <= by1:
					b_cands.append(j)
			if b_cands.is_empty(): continue
			for i in range(a_s, a_e):
				var at := px_arr[i]
				if at.x < bx0 or at.x > bx1 or at.y < by0 or at.y > by1: continue
				var ri := rad_arr[i]
				var neighbors_i: Array = near[i]
				for j: int in b_cands:
					var pj := px_arr[j]
					var dx := at.x - pj.x
					var reach := (ri + rad_arr[j]) * 2.5
					if absf(dx) > reach: continue
					var dy := at.y - pj.y
					if dx * dx + dy * dy <= reach * reach:
						neighbors_i.append(j)
						(near[j] as Array).append(i)
	_group_isolated = not any_close
	_cell_heads = cell_heads
	_next_in_cell = next_in_cell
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
	var cached: Variant = routes.get(i)
	if cached is Dictionary and cached.get("failed",false) and cached.target==target:
		return cached.fallback
	var path: Array = cached if cached is Array else []
	if path.is_empty() or path.back().p!=target:
		var probe := Movement.Planner.runner(m,p[i],radius[i])
		path = Movement.Planner.route(ctx.wd,probe,target,m.route_blocks,false)
		if path.is_empty():
			var fallback := Movement.Planner.approach(ctx.wd,probe,target,m.route_blocks,false)
			routes[i] = {"failed":true,"target":target,"fallback":fallback}
			return fallback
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
	var joining_targets := {}
	for id in groups:
		if not ctx.by_id.has(id): dead[id] = true
		elif ctx.by_id[id].u.role=="commander":
			if ctx.by_id[id].charge>=0:
				joining[id] = ctx.by_id[id].charge
				joining_targets[ctx.by_id[id].charge] = true
			groups[id]["joined"] = ctx.by_id[id].joined
	var subdivisions := 1
	if not active: settle -= 1
	var mover_count := ctx.movers.size()
	var prev_rots := PackedFloat32Array()
	prev_rots.resize(mover_count)
	var origins := PackedVector2Array()
	origins.resize(mover_count)
	var need_radius := false
	for mi in mover_count:
		var m: Types.Mover = ctx.movers[mi]
		var g: Dictionary = groups[m.id]
		# Organization may have changed during a missile ruling.
		g.crossing = false
		g.cohesion = cohesion(m.u)
		if not is_equal_approx(g.fill,density(m.u)/10.0):
			var reduced := layout(m.u,ctx.wd.ppm)
			g.fill = reduced.fill
			g.target_r = reduced.r
			g.spots = reduced.spots
			g.on_slots = false
			for k in g.n: local_slot[g.assignment[k]] = g.spots[k]
		var leg := m.si
		var order: Dictionary = m.steps[leg] if leg<m.steps.size() else {}
		var rushing: bool = not g.dressing and order.get("rush",false) and not m.halted and not m.done and m.budget>0
		var origin := m.pos
		prev_rots[mi] = m.rot
		var at_front: bool = order.has("reform") and m.stage==2 and m.via.is_empty()
		if rushing:
			# Keep route timing independent of the scattered soldiers' centroid.
			if not is_same(g.get("applied"),order):
				var files: int = order.reform if order.has("reform") else layout(m.u,ctx.wd.ppm).widths.max()
				var asked: Variant = order.get("face",null)
				var facing: float = float(asked) if asked!=null else m.rot
				deploy(m,g,ctx.wd.ppm,files,facing)
				g.applied = order
				g.guide = m.pos
				g.loose = true
			m.pos = g.guide
			origin = m.pos
		origins[mi] = origin
		if not g.dressing:
			Movement._act(m,ctx.wd,[])
			if rushing: g.guide = m.pos
			if is_change(order) and m.si>leg:
				refresh_layout(m,g,ctx.wd.ppm,m.rot)
				g.dressing = true
				g.anchor = m.pos
				g.fast = false
				g.lag = Vector2.ZERO
				g.on_slots = false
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
				g.on_slots = false
				m.progressed = true
		if not is_equal_approx(g.r,g.target_r):
			need_radius = true
		if m.rout: g.loose = true
		g.running = m.rout or (rushing and not g.dressing)
		var step := m.pos-origin
		g.drive = step.normalized()
		if step.length_squared()<0.00001: g.lag = Vector2.ZERO
		g.march = step.length()
		g.stride = maxf(g.march,minf(g.r*0.48,maxf(g.march*1.15,ctx.wd.ppm*0.065)))
		if g.reforming and (m.budget>0 or g.setting_ticks>0):
			var rate := Movement.RUSH_SPEED if rushing or (g.dressing and g.fast) else 1.0
			g.stride = m.speed()*ctx.wd.ppm*Movement.DT*rate*(1.0-float(m.ti.pen))
		if g.reforming and m.budget<=0 and g.setting_ticks==0: g.stride = g.march
		g.power = (5.0+g.momentum)*(clampi(m.u.get("mass",5),1,10)+2.0)*(0.55+g.fill*0.65)
		if g.loose: g.power *= 0.25
		if m.rout: g.power = 0.0
	# Identify isolated, settled, in-formation units that can advance rigidly
	# without running the per-soldier neighbor grid and swept-disc solver.
	var rigid := {}
	var has_imp := not ctx.wd.imp.is_empty()
	var wd_rect := ctx.wd.rect
	var p_arr := p
	var r_arr := radius
	var ids_arr := ids
	var shove_arr := shove
	for mi in mover_count:
		var m: Types.Mover = ctx.movers[mi]
		var g: Dictionary = groups[m.id]
		if g.loose or g.reforming or g.dressing or g.running or m.rout or g.has("yield_origin"):
			g.on_slots = false
			continue
		if not is_equal_approx(g.r,g.target_r) or joining.has(m.id) or joining_targets.has(m.id):
			g.on_slots = false
			continue
		if m.u.get("yield_allies",false) or Defs.is_routing(m.u):
			g.on_slots = false
			continue
		if g.lag.length_squared()>0.01:
			g.on_slots = false
			continue
		# Must be safely inside the map border and clear of all impassable terrain.
		var margin: float = m.rad+g.stride+1.0
		var mp := m.pos
		if mp.x-margin<wd_rect.position.x or mp.y-margin<wd_rect.position.y or mp.x+margin>wd_rect.end.x or mp.y+margin>wd_rect.end.y:
			g.on_slots = false
			continue
		if has_imp:
			var clear_bb := Rect2(mp.x-margin,mp.y-margin,margin*2.0,margin*2.0)
			var blocked := false
			for e: Dictionary in ctx.wd.imp:
				if clear_bb.intersects(e["bb"]):
					blocked = true
					break
			if blocked:
				g.on_slots = false
				continue
		# No active shove on any soldier in this group.
		var s_idx: int = g.start
		var e_idx: int = s_idx+g.n
		var pushed := false
		for i in range(s_idx,e_idx):
			if shove_arr[i].length_squared()>0.00001:
				pushed = true
				break
		if pushed:
			g.on_slots = false
			continue
		# Check soldiers are already on their slots so entering rigid mode never snaps.
		if not g.get("on_slots",false):
			var prev_r := prev_rots[mi]
			var prev_p := origins[mi]
			var aligned := true
			for i in range(s_idx,e_idx):
				if p_arr[i].distance_squared_to(prev_p+local_slot[i].rotated(prev_r))>0.0025:
					aligned = false
					break
			if not aligned:
				continue
			g.on_slots = true
		rigid[m.id] = true
	# Reject any rigid unit whose expanded footprint could reach another unit.
	if not rigid.is_empty():
		var dropped := []
		for mi in mover_count:
			var a: Types.Mover = ctx.movers[mi]
			if not rigid.has(a.id): continue
			var ga: Dictionary = groups[a.id]
			var ap := a.pos
			var ar: float = a.rad+ga.stride+ga.r*2.5
			for mj in mover_count:
				if mj==mi: continue
				var b: Types.Mover = ctx.movers[mj]
				var gb: Dictionary = groups[b.id]
				var reach: float = ar+b.rad+gb.stride+gb.r*2.5+1.0
				if ap.distance_squared_to(b.pos)<=reach*reach:
					dropped.append(a.id)
					break
		for id: int in dropped:
			rigid.erase(id)
			groups[id].on_slots = false
	var any_active := rigid.size()<mover_count
	var near: Array = []
	var pairs := []
	if any_active:
		near = neighbors(rigid if not need_radius else {})
		for mi in mover_count:
			var m: Types.Mover = ctx.movers[mi]
			var g: Dictionary = groups[m.id]
			if rigid.has(m.id): continue
			var leg := m.si
			var order: Dictionary = m.steps[leg] if leg<m.steps.size() else {}
			var rushing: bool = not g.dressing and order.get("rush",false) and not m.halted and not m.done and m.budget>0
			update_radius(g,near)
			var aim: Variant = order.get("face",null)
			var facing: float = float(aim) if rushing and aim!=null else m.rot
			if (g.reforming or g.has("yield_origin")) and ctx.tick%4==0: uncross(g,facing)
			var center: Vector2 = m.pos+g.lag
			if g.has("yield_origin"):
				if g.march>0.0031622776:
					g.yield_origin = m.pos
				else:
					center = g.yield_origin
			if g.dressing: center = g.anchor
			elif rushing: center = order.p
			subdivisions = maxi(subdivisions,ceili(g.stride*(1.12 if g.running else 1.0)/(g.r*0.55)))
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
					goals[i] = p_arr[i]+m.rout_dir.rotated(scatter)*g.march*1.15
				else:
					goals[i] = center+local_slot[i].rotated(facing)*(1.4 if g.dressing and g.spread>0 else 1.0)
					if navigating:
						goals[i] = run_goal(ctx,m,g,i,goals[i])
		subdivisions = _yield_files(ctx,goals,subdivisions)
		steer(ctx,near,goals)
		var next := shove.duplicate()
		var force := PackedFloat32Array()
		force.resize(p_arr.size())
		for m: Types.Mover in ctx.movers:
			if rigid.has(m.id): continue
			var id := m.id
			var g: Dictionary = groups[id]
			var s_idx: int = g.start
			var e_idx: int = s_idx+g.n
			var drive_v: Vector2 = g.drive
			var g_power: float = g.power
			var g_loose: bool = g.loose
			for i in range(s_idx,e_idx):
				next[i] *= 0.72
				var at := p_arr[i]
				var ri := r_arr[i]
				var backing := 0.0
				for j: int in near[i]:
					var other := ids_arr[j]
					if id!=other:
						if j>i and g.enemy.has(other): pairs.append(Vector2i(i,j))
						continue
					var tx := at.x-p_arr[j].x
					var ty := at.y-p_arr[j].y
					var r_sum := ri+r_arr[j]
					var dist_sq := tx*tx+ty*ty
					var max_d := r_sum*1.55
					if dist_sq<max_d*max_d and dist_sq>0.0:
						var dist := sqrt(dist_sq)
						var ratio := dist/r_sum
						var inv_d := 1.0/dist
						backing += maxf(0.0,(tx*drive_v.x+ty*drive_v.y)*inv_d)*clampf((1.55-ratio)*2.0,0.0,1.0)
						if ratio<1.14:
							var sj := shove_arr[j]
							if sj.x*tx+sj.y*ty>0.0 and sj.length()*0.91>next[i].length():
								next[i] = sj*0.91
				force[i] = g_power if g_loose else g_power*(1+0.48*minf(backing,1.7))
		for pair: Vector2i in pairs:
			var i := pair.x
			var j := pair.y
			var a: Dictionary = groups[ids[i]]
			if age.get(Vector2i(i,j),0)<DWELL: continue
			var gap: Vector2 = p_arr[j]-p_arr[i]
			if gap.length()>(r_arr[i]+r_arr[j])*1.15: continue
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
			var out := 1 if side.dot(p_arr[loser]-ctx.by_id[ids[winner]].pos)>=0 else -1
			var advantage := clampf((absf(diff)-18)/120,0,1)
			var axis := (drive+side*out*advantage*1.5).normalized()
			var load := minf(r_arr[loser]*(0.7+advantage*0.6),lead.march*(1.18+advantage*1.32))
			if next[loser].length()<load: next[loser] = axis*load
		shove = next
		# Small figures and fast movers need more than one swept step. Rebuild
		# neighborhoods between steps so an approaching pair cannot tunnel.
		var ordered := PackedInt32Array()
		var all_rigid := _group_isolated
		if all_rigid:
			for m: Types.Mover in ctx.movers:
				if rigid.has(m.id): continue
				var body: Dictionary = groups[m.id]
				if body.reforming or body.loose or body.running:
					all_rigid = false
					break
		for sub in subdivisions:
			if sub>0 and not all_rigid: near = neighbors(rigid if not need_radius else {})
			# In free space move the leading files first so a tightly packed
			# rank does not spend movement waiting for its own front to step.
			ordered.resize(0)
			var even_turn := (ctx.tick+sub)%2==0
			for index in mover_count:
				var m: Types.Mover = ctx.movers[index if even_turn else mover_count-1-index]
				if rigid.has(m.id): continue
				var body: Dictionary = groups[m.id]
				var start_i: int = body.start
				var end_i: int = start_i+body.n
				var open := _group_isolated
				if not open:
					open = true
					var mid: int = m.id
					for i in range(start_i,end_i):
						for j: int in near[i]:
							if ids_arr[j]!=mid:
								open = false
								break
						if not open: break
				if open and body.march>0.0:
					var drive_v: Vector2 = body.drive
					var cached_order: Variant = body.get("sort_order")
					var cached_drive: Variant = body.get("sort_drive")
					if cached_order == null or body.reforming or body.n != (cached_order as PackedInt32Array).size() or cached_drive != drive_v:
						var drive_x := drive_v.x
						var drive_y := drive_v.y
						var dots := PackedFloat32Array()
						dots.resize(body.n)
						var files: Array = range(start_i,end_i)
						for k in body.n:
							var pt := p_arr[start_i+k]
							dots[k] = pt.x*drive_x+pt.y*drive_y
						files.sort_custom(func(a,b): return dots[a-start_i]>dots[b-start_i])
						var packed := PackedInt32Array(files)
						body["sort_order"] = packed
						body["sort_drive"] = drive_v
						ordered.append_array(packed)
					else:
						ordered.append_array(cached_order)
				elif not even_turn:
					for i in range(end_i-1,start_i-1,-1):
						ordered.append(i)
				else:
					for i in range(start_i,end_i):
						ordered.append(i)
			var rect_x0 := ctx.wd.rect.position.x
			var rect_y0 := ctx.wd.rect.position.y
			var rect_x1 := ctx.wd.rect.end.x
			var rect_y1 := ctx.wd.rect.end.y
			var wd_has_imp := not ctx.wd.imp.is_empty()
			for i: int in ordered:
				var mid_i := ids_arr[i]
				if dead.has(mid_i): continue
				var g: Dictionary = groups[mid_i]
				var stride: float = g.stride
				# Stable individual paces break up even a straight run to an identical line.
				if g.running: stride *= 0.88+0.02*((i*7+mid_i)%13)
				var origin := p_arr[i]
				var ri := r_arr[i]
				var aim := goals[i]-origin
				var delta := (aim.limit_length(stride/subdivisions)+shove[i]/subdivisions).limit_length(ri*0.55)
				if delta.length_squared()>0.00001:
					var world: Types.World = g.get("run_world",ctx.wd)
					var has_imp_w := wd_has_imp if world == ctx.wd else not world.imp.is_empty()
					# A moving blocker can overtake a runner. Allow them to leave
					# its footprint while retaining physical soldier collisions.
					if world!=ctx.wd and Terrain.hits_impassable(world,origin,0,ri*2/0.98,ri*2/0.98):
						world = ctx.wd
						has_imp_w = wd_has_imp
					var best_x := 0.0
					var best_y := 0.0
					var score := 0.0
					var dx := delta.x
					var dy := delta.y
					var bx0 := rect_x0+ri
					var by0 := rect_y0+ri
					var bx1 := rect_x1-ri
					var by1 := rect_y1-ri
					var near_i: Array = near[i]
					var diameter := ri*2.0/0.98
					for a_idx in 5:
						var step := delta if a_idx == 0 else delta.rotated(WALK_ANGLES[a_idx])
						var sx := step.x
						var sy := step.y
						var length_sq := step.length_squared()
						var fraction := 1.0
						for j: int in near_i:
							var gap := p_arr[j]-origin
							var along := gap.dot(step)
							if along<=0.0: continue
							var d := ri+r_arr[j]+0.001
							var disc := along*along-length_sq*(gap.length_squared()-d*d)
							if disc>0.0: fraction = minf(fraction,(along-sqrt(disc))/length_sq)
							if fraction<=0.0: break
						if fraction<=0.0: continue
						sx *= fraction
						sy *= fraction
						var dest_x := origin.x+sx
						var dest_y := origin.y+sy
						var candidate := sx*dx+sy*dy
						if candidate<=score or dest_x<bx0 or dest_y<by0 or dest_x>bx1 or dest_y>by1: continue
						if has_imp_w and Terrain.hits_impassable(world,Vector2(dest_x,dest_y),0,diameter,diameter): continue
						score = candidate
						best_x = sx
						best_y = sy
						if fraction==1.0 and a_idx==0: break
					p_arr[i] = Vector2(origin.x+best_x,origin.y+best_y)
		if subdivisions>1:
			pairs.clear()
			for i in p_arr.size():
				if rigid.has(ids_arr[i]): continue
				for j: int in near[i]:
					if j>i and groups[ids_arr[i]].enemy.has(ids_arr[j]): pairs.append(Vector2i(i,j))
	# Advance isolated rigid formations directly onto their slots.
	if not rigid.is_empty():
		for m: Types.Mover in ctx.movers:
			if not rigid.has(m.id): continue
			var g: Dictionary = groups[m.id]
			var s_idx: int = g.start
			var e_idx: int = s_idx+g.n
			var mp := m.pos
			var mr := m.rot
			var ca := cos(mr)
			var sa := sin(mr)
			for i in range(s_idx,e_idx):
				var ls := local_slot[i]
				p_arr[i] = Vector2(mp.x+ls.x*ca-ls.y*sa,mp.y+ls.x*sa+ls.y*ca)
			g.lag = Vector2.ZERO
	p = p_arr
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		var mean := m.pos
		if not rigid.has(m.id):
			mean = Vector2.ZERO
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
	var origin := p[i]
	var ri := radius[i]
	var bounds := wd.rect.grow(-ri)
	var diameter := ri*2/0.98
	var dx := delta.x
	var dy := delta.y
	var has_imp := not wd.imp.is_empty()
	for a_idx in 5:
		var step := delta if a_idx == 0 else delta.rotated(WALK_ANGLES[a_idx])
		var length_sq := step.length_squared()
		var fraction := 1.0
		for j: int in near:
			var gap := p[j]-origin
			var along := gap.dot(step)
			if along<=0.0: continue
			var d := ri+radius[j]+0.001
			var disc := along*along-length_sq*(gap.length_squared()-d*d)
			if disc>0.0: fraction = minf(fraction,(along-sqrt(disc))/length_sq)
			if fraction<=0.0: break
		if fraction<=0.0: continue
		step *= fraction
		var dest := origin+step
		var candidate := step.dot(delta)
		if candidate<=score or not bounds.has_point(dest): continue
		if has_imp and Terrain.hits_impassable(wd,dest,0,diameter,diameter): continue
		score = candidate
		best = step
		if fraction==1.0 and a_idx==0: break
	p[i] = origin+best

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
	var has_contacts := not nearest.is_empty()
	var roots := PackedInt32Array()
	var depths := PackedInt32Array()
	if has_contacts:
		roots.resize(p.size())
		depths = fighting_depths(nearest,near,roots)
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		g.in_contact = false
		var sides := PackedInt32Array()
		var counts := [0,0,0,0]
		var g_depths := PackedInt32Array()
		if not has_contacts:
			sides.resize(g.n)
			sides.fill(-1)
			g_depths.resize(g.n)
		else:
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
			g_depths = depths.slice(g.start,g.start+g.n)
		frame[m.id] = {"momentum":g.momentum,"p":p.slice(g.start,g.start+g.n),"sides":sides,"depths":g_depths,"counts":counts,"r":g.r,"loose":g.loose}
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
