extends "formation.gd"

# Authoritative per-soldier movement. Orders and budgets still belong to Movers.
const Buildings = preload("buildings.gd")
const Types = preload("sim_types.gd")
const Defs = preload("../defs.gd")
const Terrain = preload("terrain_effects.gd")
const Movement = preload("movement.gd")
const Melee = preload("melee.gd")
const Impact = preload("melee_impact.gd")
const Engage = preload("engage.gd")
const Strength = preload("effective_strength.gd")
var participation := Strength.new()
const Fragments = preload("fragments.gd")
const DWELL := 6
const CONTACT_SPEED := 0.4
const CONTACT_SECONDS := 1
const FLANK_SPEED := 0.2
const FLANK_SECONDS := 2.0
const WALK_ANGLES: Array[float] = [0.0, 0.65, -0.65, 1.2, -1.2]
const DEFAULTS := {"soldiers":30,"rank_depth":0,"fighting_ranks":2,"base_engagement":0,"shooting_ranks":2,"charge_bonus":0.0,"brace":DEFAULT_BRACE,"anti_cavalry":0.0,
	"half_damage_back":false,"mass":5.0,"momentum":0.0,"acceleration":1.0,"cohesion":6,"snap":false,"max_frontage":false,"magnitude_lost":0}
const FIELDS := [
	{"t":"header","label":"Soldier movement"},
	{"t":"int","k":"soldiers","label":"Soldiers","min":1,"max":120},
	{"t":"int","k":"rank_depth","label":"Ranks (0 = auto)","min":0,"max":120},
	{"t":"int","k":"fighting_ranks","label":"Fighting ranks","min":1,"max":120},
	{"t":"int","k":"base_engagement","label":"Base engagement (0 = formation)","min":0,"max":120},
	{"t":"int","k":"shooting_ranks","label":"Shooting ranks","min":1,"max":120},
	{"t":"bool","k":"half_damage_back","label":"Half damage for back ranks"},
	{"t":"num","k":"density","label":"Density","step":1.0,"min":0,"max":10},
	{"t":"num","k":"mass","label":"Mass","min":1.0,"step":0.01},
	{"t":"num","k":"brace","label":"Brace (extra stationary support)","min":0.0,"step":0.05},
	{"t":"num","k":"anti_cavalry","label":"Anti-cavalry (braced impact points)","min":0.0,"step":0.25},
	{"t":"num","k":"momentum","label":"Current momentum","min":0.0,"step":0.01},
	{"t":"num","k":"charge_bonus","label":"Charge bonus at impact","min":0.0,"step":0.01},
	{"t":"num","k":"acceleration","label":"Acceleration / MU","min":0.0,"step":0.01},
	{"t":"int","k":"cohesion","label":"Cohesion","min":1,"max":10}]

var groups := {}
var split_events := {}
const Splinters = preload("splinters.gd")
var joining := {}
var ids := PackedInt32Array()
var p := PackedVector2Array()
var local_slot := PackedVector2Array()
var radius := PackedFloat32Array()
var shove := PackedVector2Array()
var age := {}
var pending_impacts := {}
var history := []
# Server-only sight samples. Keep these out of serialized soldier rows.
var sight_samples := []
var fights := {}
# Rebuilt by steer before every sweep. Only active, visible wraps qualify.
var _wrap_targets := {}
var settle := DWELL
var dead := {}
var cell := 1.0
var _near_buf: Array[Array] = []
var _cell_heads := PackedInt32Array()
var _next_in_cell := PackedInt32Array()
var _group_isolated := true
var _touching_groups := {}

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
	if u.has("garrison"):
		if remaining>u.garrison.cells.size(): u.erase("garrison")
		return
	if Geometry.is_square(u): return
	var fresh := layout(u,1.0)
	# Contract the footprint when a file disappears instead of making
	# the surviving collision discs bigger. Preserve the ordered rank count.
	if not Geometry.is_wedge(u) and not Geometry.is_square(u):
		u.w *= float(fresh.widths.max())/old.widths.max()
		u.d *= float(fresh.widths.size())/old.widths.size()
		fresh = layout(u,1.0)
	var scale: float = old.base_pitch/fresh.base_pitch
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
	if u.has("garrison"):
		total = mini(u.soldiers,u.garrison.cells.size())
		full = 0
		half = 0
		for i in total:
			if u.garrison.cells[i].limit>0: full += 1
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
	g.pitch = shape.pitch
	g.base_pitch = shape.base_pitch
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

func dress_at_center(m: Types.Mover, g: Dictionary, ppm: float):
	refresh_layout(m,g,ppm,m.rot)
	g.dressing = true
	g.anchor = m.pos
	g.fast = false
	g.lag = Vector2.ZERO
	g.on_slots = false
	# Allow a bounded settling period even if no route or budget remains.
	var distance := 0.0
	for i in g.assignment:
		distance = maxf(distance,p[i].distance_to(m.pos+local_slot[i].rotated(m.rot)))
	g.setting_ticks = clampi(ceili(distance/maxf(0.01,m.speed()*ppm*Movement.DT))+30,1,180)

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
	var spots: PackedVector2Array = g.spots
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
				var cost := start[i-1].distance_squared_to(spots[k-1])-u[i]-v[k]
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

func _hold_building(m: Types.Mover, g: Dictionary, arriving := false):
	var gar: Dictionary = m.u.garrison
	var shape := layout(m.u,1.0)
	g.spots = shape.spots
	g.angles = shape.angles
	g.widths = shape.widths
	g.cells = gar.cells.duplicate()
	if arriving:
		gar.slot_order = g.assignment.map(func(i): return i-g.start)
	elif gar.get("slot_order",[]).size()==g.n:
		g.assignment = gar.slot_order.map(func(i): return i+g.start)
	else:
		g.assignment = range(g.start,g.start+g.n)
	g.loose = false
	g.reforming = false
	g.dressing = false
	g.lag = Vector2.ZERO
	for k in g.n:
		var i: int = g.assignment[k]
		g.cells[i-g.start] = gar.cells[k]
		p[i] = gar.cells[k].p
		local_slot[i] = g.spots[k]
		m.rad = maxf(m.rad,g.spots[k].length()+g.r)
	if m.u.role=="missile": m.shooting_profile = volley(m.u,g.widths)

func _enter(ctx: Types.MoveCtx, m: Types.Mover, g: Dictionary, order: Dictionary):
	var taken := {}
	for other in ctx.movers:
		var pending: Dictionary = groups[other.id].get("entering",{})
		for slot in pending.get("cells",[]): taken[slot.zone] = true
		if other.u.has("garrison"):
			for i in mini(other.u.soldiers,other.u.garrison.cells.size()):
				taken[other.u.garrison.cells[i].zone] = true
	var zones := Buildings.reachable(ctx.wd,order,m.budget*m.allowance()*ctx.wd.ppm,taken)
	var gar := Buildings.plan(zones,order,g.approach,g.base_pitch,g.r,g.n,ctx.wd.rect)
	if gar.is_empty(): return
	for slot in gar.cells:
		if Terrain.hits_impassable(ctx.wd,slot.p,0,g.r*2,g.r*2,false,order.buildings): return
	m.access = order.buildings.duplicate()
	gar.anchor = m.pos
	gar.rot = m.rot
	m.done = true
	if order.buildings.size()==1:
		m.u.garrison = gar
		_hold_building(m,g)
		return
	# Match nearby soldiers to the ordered slots without changing replay IDs.
	g.entering = gar
	g.spots = PackedVector2Array()
	for slot in gar.cells: g.spots.append((slot.p-m.pos).rotated(-m.rot))
	assign_slots(g,m.rot)
	g.reforming = true
	g.lag = Vector2.ZERO
	g.loose = false
	g.spread = 0
	g.setting_ticks = 90
	var speed := maxf(0.01,m.speed()*ctx.wd.ppm*Movement.DT)
	for k in g.n:
		var dist := p[g.assignment[k]].distance_to(gar.cells[k].p)
		g.setting_ticks = maxi(g.setting_ticks,ceili(dist/speed)+90)
	m.route_blocks = Movement.Charge._live_blocks(ctx,m,true)

func _advance_entry(ctx: Types.MoveCtx, m: Types.Mover, g: Dictionary):
	var farthest := 0.0
	for k in g.n:
		farthest = maxf(farthest,p[g.assignment[k]].distance_to(g.entering.cells[k].p))
	g.setting_ticks -= 1
	m.progressed = true
	if farthest<=maxf(g.stride,g.r*0.35):
		m.u.garrison = g.entering
		g.erase("entering")
		_hold_building(m,g,true)
	elif g.setting_ticks<=0:
		# A blocked file must never be teleported through the obstacle.
		g.erase("entering")
		dress_at_center(m,g,ctx.wd.ppm)
		g.loose = true
	else:
		settle = maxi(settle,2)

func setup(ctx: Types.MoveCtx, previous: Dictionary = {}):
	for m: Types.Mover in ctx.movers:
		if m.rout or not m.steps.is_empty() or m.charge>=0: m.u.erase("garrison")
		var g := layout(m.u,ctx.wd.ppm)
		g.approach = m.pos
		g.access = m.access
		if m.u.role=="missile":
			m.shooting_profile = volley(m.u,g.widths)
			# The opening shot is sampled before the soldier solver attaches.
			for hit in ctx.hits.get(m.id,{}).values():
				if hit.profile.is_empty(): hit.profile = m.shooting_profile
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
		g.slow_until = 0
		g.flank_until = 0
		g.lag = Vector2.ZERO
		g.power = 0.0
		g.momentum = maxf(m.u.get("momentum",0.0),0.0)
		g.cohesion = cohesion(m.u)
		g.allowance = clampi(m.u.get("fighting_ranks",DEFAULTS.fighting_ranks),1,120)
		g.enemy = {}
		for other: Types.Mover in ctx.movers:
			if not Types.friends(ctx.wd,m,other): g.enemy[other.id] = true
		groups[m.id] = g
		var prior: Dictionary = previous.get(m.id,{})
		var carried_split: bool = Fragments.valid(prior.get("physical"),g.n) and prior.get("offsets",[]).size()==g.n
		var carry: bool = carried_split or (prior.get("slots",null)==g.spots and prior.get("r",0)==g.r)
		# Formation changes can alter spacing between turns.
		# Keep split soldiers in place and grow their discs as space opens.
		if carried_split: g.r = minf(g.r,prior.r)
		g.loose = m.rout or (carry and prior.get("loose",false))
		for k in g.n:
			var at: Vector2 = prior.offsets[k] if carry else g.spots[k]
			ids.append(m.id)
			p.append(m.pos+at.rotated(m.rot))
			local_slot.append(g.spots[k])
			radius.append(g.r)
			cell = maxf(cell,g.r*5)
		if m.u.has("garrison"): _hold_building(m,g)
		elif carry:
			if carried_split:
				g.physical = prior.physical.duplicate(true)
				g.clock = g.physical.clock
				Fragments.rebuild(g,p.slice(g.start,g.start+g.n))
			else:
				Fragments.sample(g,p.slice(g.start,g.start+g.n),0.0)
	shove.resize(p.size())
	participation.setup(p.size())
	capture(ctx,[])

# Rebuild cached relationships after the GM changes alliances mid-turn.
func refresh_alliances(ctx: Types.MoveCtx, state: Dictionary) -> void:
	ctx.wd.allies = state.allies
	ctx.frontage_state.clear()
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		g.enemy = {}
		for other: Types.Mover in ctx.movers:
			if not Types.friends(ctx.wd,m,other): g.enemy[other.id] = true
		if m.charge>=0 and m.u.role!="commander" and not g.enemy.has(m.charge):
			Movement.Charge.end_chase(m)
			m.via = []
			m.observe_since = -1
		if not g.enemy.has(g.get("contact_target",-1)):
			g.in_contact = false
			g.contact_target = -1
	for key in fights.keys():
		var fight: Dictionary = fights[key]
		if not groups[fight.a].enemy.has(fight.b): fights.erase(key)
	for pair in age.keys():
		if not groups[ids[pair.x]].enemy.has(ids[pair.y]): age.erase(pair)


func positions(ctx: Types.MoveCtx) -> Dictionary:
	var result := {}
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		var offsets := PackedVector2Array()
		for i in g.assignment:
			offsets.append((p[i]-m.pos).rotated(-m.rot))
		result[m.id] = {"offsets":offsets,"slots":g.spots,"r":g.r,"loose":g.loose}
		if g.has("physical"): result[m.id].physical = Fragments.save(g,offsets,m.pos,m.rot)
	return result

# Retire figures from the end of this group's packed range. Other groups
# keep their indices and contact timers through a mid-move missile ruling.
func reduce_strength(u: Dictionary, ppm: float) -> Dictionary:
	var g: Dictionary = groups[u.id]
	# A reduction may never claim packed slots belonging to another group.
	u.soldiers = clampi(u.soldiers,1,g.n)
	if g.has("entering"):
		g.erase("entering")
		g.reforming = false
	var shape := layout(u,ppm)
	if u.has("garrison"):
		u.garrison.erase("slot_order")
		g.cells = u.garrison.cells
		for k in u.soldiers:
			p[g.start+k] = g.cells[k].p
			local_slot[g.start+k] = shape.spots[k]
	g.pitch = shape.pitch
	g.base_pitch = shape.base_pitch
	g.n = shape.spots.size()
	g.target_r = shape.r
	g.fill = shape.fill
	g.cohesion = cohesion(u)
	g.spots = shape.spots
	if shape.has("angles"): g.angles = shape.angles
	g.widths = shape.widths
	g.r = shape.r
	g.assignment = range(g.start,g.start+g.n)
	if not u.has("garrison"): assign_slots(g,u.rot)
	var offsets := PackedVector2Array()
	for i in g.assignment:
		radius[i] = g.r
		offsets.append((p[i]-u.pos).rotated(-u.rot))
	if not u.has("garrison"): Fragments.sample(g,p.slice(g.start,g.start+g.n),0.0)
	if not history.is_empty() and history[-1].has(u.id):
		var row: Dictionary = history[-1][u.id]
		for field in ["p","sides","depths"]: row[field] = row[field].slice(0,g.n)
		row.r = g.r
		row.erase("physical")
		if g.has("physical"): row.physical = g.physical
		if g.has("angles"): row.angles = assigned_angles(g)
		row.counts = [0,0,0,0]
		for side in row.sides:
			if side>=0: row.counts[side] += 1
	var saved := {"offsets":offsets,"slots":g.spots,"r":g.r,"loose":g.loose}
	if g.has("physical"): saved.physical = Fragments.save(g,offsets,u.pos,u.rot)
	return saved

func neighbors(skip_groups: Dictionary = {}, short_reach := false) -> Array:
	var count := p.size()
	var near := _near_buf
	if near.size() != count:
		near.resize(count)
		for i in count:
			near[i] = []
	else:
		for i in count:
			near[i].clear()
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
		# Keep the original grid and traversal order for deterministic ties.
		# With a single sweep each disc can travel at most 0.55 radii.
		# Even support at 1.16 diameters needs only 1.71 before the sweep.
		var cutoff := mx_r * 3.5 + 0.002 if short_reach and same_r else reach_max
		var reach_sq_max := cutoff * cutoff
		var inv_c := 1.0 / maxf(reach_max, 0.001)
		var cols := int((mx_x - mn_x) * inv_c) + 1
		var rows := int((mx_y - mn_y) * inv_c) + 1
		var grid_size := cols * rows
		if grid_size <= 2048:
			if cell_heads.size() < grid_size:
				cell_heads.resize(grid_size)
			cell_heads.fill(-1)
			for i in range(s, e):
				var at := px_arr[i]
				var ax := at.x
				var ay := at.y
				var cx := int((ax - mn_x) * inv_c)
				var cy := int((ay - mn_y) * inv_c)
				# Preserve traversal order. Skip adjacent cells entirely
				# outside the short sweep's reach, including a rounding guard.
				var pad := minf(reach_max,cutoff+0.00001)
				var x0 := maxi(0,int((ax-mn_x-pad)*inv_c))
				var x1 := mini(cols-1,int((ax-mn_x+pad)*inv_c))
				var y0 := maxi(0,int((ay-mn_y-pad)*inv_c))
				var y1 := mini(rows-1,int((ay-mn_y+pad)*inv_c))
				var neighbors_i: Array = near[i]
				var r_sq := reach_sq_max
				for ry in range(y0, y1 + 1):
					var row_off := ry * cols
					for rx in range(x0, x1 + 1):
						var j: int = cell_heads[row_off + rx]
						while j >= 0:
							var pj := px_arr[j]
							if not same_r:
								var reach := (rad_arr[i] + rad_arr[j]) * 2.5
								r_sq = reach * reach
							# Native float32 distances are faster. Recompute close
							# calls in float64 to preserve exact neighbor ties.
							var dist := at.distance_squared_to(pj)
							if dist<=r_sq*1.000001:
								if dist>r_sq*0.999999:
									var dx := ax - pj.x
									var dy := ay - pj.y
									dist = dx*dx+dy*dy
								if dist<=r_sq:
									neighbors_i.append(j)
									near[j].append(i)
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
						near[j].append(i)
	# Cross-group neighbors via group AABB broadphase and per-group grids.
	var num_g := g_ids.size()
	var any_close := false
	_touching_groups.clear()
	var max_group_r := 0.0
	for gi in num_g:
		if g_max_r[gi] > max_group_r: max_group_r = g_max_r[gi]
	var minimum_cell := maxf(max_group_r * 5.0, 0.001)
	var next_grid := PackedInt32Array()
	next_grid.resize(count)
	next_grid.fill(-1)
	var g_cols := PackedInt32Array()
	g_cols.resize(num_g)
	var g_heads := []
	g_heads.resize(num_g)
	var g_offsets := []
	g_offsets.resize(num_g)
	var g_ox := PackedFloat64Array()
	g_ox.resize(num_g)
	var g_oy := PackedFloat64Array()
	g_oy.resize(num_g)
	var cell_sizes := PackedFloat64Array()
	cell_sizes.resize(num_g)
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
			var bx0 := maxf(a_min_x, g_min_x[b]) - pad
			var bx1 := minf(a_max_x, g_max_x[b]) + pad
			var by0 := maxf(a_min_y, g_min_y[b]) - pad
			var by1 := minf(a_max_y, g_max_y[b]) + pad
			# Only the second group is queried. Build once, on first overlap.
			# Wider cells admit extra candidates, never a smaller search radius.
			# Bound each axis to 32 intervals plus padding even for distant files.
			if g_cols[b] == 0:
				var span := maxf(g_max_x[b]-g_min_x[b], g_max_y[b]-g_min_y[b])
				var grid_cell := maxf(minimum_cell, span / 32.0)
				cell_sizes[b] = grid_cell
				var s: int = g_start[b]
				var e: int = g_end[b]
				var min_x: float = g_min_x[b] - 2.0 * grid_cell
				var min_y: float = g_min_y[b] - 2.0 * grid_cell
				var cols := int((g_max_x[b] - min_x) / grid_cell) + 5
				var rows := int((g_max_y[b] - min_y) / grid_cell) + 5
				var heads := PackedInt32Array()
				heads.resize(cols * rows)
				heads.fill(-1)
				for j in range(s, e):
					var cx := int((px_arr[j].x - min_x) / grid_cell)
					var cy := int((px_arr[j].y - min_y) / grid_cell)
					var idx := cy * cols + cx
					next_grid[j] = heads[idx]
					heads[idx] = j
				g_cols[b] = cols
				g_heads[b] = heads
				g_offsets[b] = PackedInt32Array([-cols - 1, -cols, -cols + 1, -1, 0, 1, cols - 1, cols, cols + 1])
				g_ox[b] = min_x
				g_oy[b] = min_y
			var b_cell := cell_sizes[b]
			var b_ox: float = g_ox[b]
			var b_oy: float = g_oy[b]
			var b_heads: PackedInt32Array = g_heads[b]
			var b_cols: int = g_cols[b]
			var b_offs: PackedInt32Array = g_offsets[b]
			var connected := false
			for i in range(a_s, a_e):
				var at := px_arr[i]
				if at.x < bx0 or at.x > bx1 or at.y < by0 or at.y > by1: continue
				var ri := rad_arr[i]
				var cx := int((at.x - b_ox) / b_cell)
				var cy := int((at.y - b_oy) / b_cell)
				var cell_index := cy * b_cols + cx
				var matched: Variant = null
				for off: int in b_offs:
					var j: int = b_heads[cell_index + off]
					while j >= 0:
						var pj := px_arr[j]
						var dx := at.x - pj.x
						var reach := (ri + rad_arr[j]) * 2.5
						if absf(dx) <= reach:
							var dy := at.y - pj.y
							if dx * dx + dy * dy <= reach * reach:
								if matched == null: matched = []
								matched.append(j)
						j = next_grid[j]
				if matched != null:
					connected = true
					if matched.size() > 1: matched.sort()
					var neighbors_i: Array = near[i]
					for j: int in matched:
						neighbors_i.append(j)
						near[j].append(i)
			if connected:
				_touching_groups[g_ids[a]] = true
				_touching_groups[g_ids[b]] = true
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
		if g.has("engage") and (not g.engage.is_empty() or not g.engage_live.is_empty()): continue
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
		# Slot assignments shuffle during a rush. Keep the approach to a
		# corner if its final segment still reaches the new slot.
		if path.size()>1 and Movement.Planner._clear(g.run_world,probe,path[-2].p,target,0.0):
			path[-1] = {"p":target}
		elif Movement.Planner._clear(g.run_world,probe,p[i],target,0.0):
			path = [{"p":target}]
		else:
			path = Movement.Planner.route(ctx.wd,probe,target,g.get("blocks",m.route_blocks),false)
		if path.is_empty():
			var fallback := Movement.Planner.approach(ctx.wd,probe,target,g.get("blocks",m.route_blocks),false)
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

# Follow one close file behind the point of impact, including allied
# formations. Each link must go strictly rearward along the original
# facing, so a chain can't loop, fan out, or count neighbors abreast.
const DRIVE_SUPPORT := 0.5
const BRACE_WEIGHTS := [1.0,0.85,0.70,0.55,0.40,0.30]
const PUSH_START := 2.0
const PUSH_FULL := 18.0

# Depth zero is the nearest connected supporter, including an allied file.
static func support_share(brace: float, depth: int) -> float:
	return DRIVE_SUPPORT+brace*BRACE_WEIGHTS[mini(depth,BRACE_WEIGHTS.size()-1)]

static func push_scale(margin: float) -> float:
	return smoothstep(PUSH_START,PUSH_FULL,margin)


const CAVALRY_DRAG_MASS_RATIO := 1.5

# Scale the entire file once. An unopposed advance keeps its existing drive
# curve. In a head-on contest both files resist the opposing advance.
static func _file_force(body: Dictionary, support: float, projection: float, resisting: bool) -> float:
	var fill: float = body.fill
	if body.march<0.001:
		return (body.power*0.65+support)*fill
	var scale := fill if resisting else (0.55+0.65*fill)/1.2
	return (body.power+support)*projection*scale

func _file_support(i: int, normal: Vector2, near: Array, depth_only := false) -> float:
	var body: Dictionary = groups[ids[i]]
	var axis: Vector2 = body.forward
	if body.loose or axis.dot(normal)<0.5: return 0.0 # Beyond 60 degrees, the file cannot brace.
	# Sum each link once. The ordinary share never tapers.
	var power := 0.0
	var brace: float = body.get("brace",0.0) if body.march<0.001 else 0.0
	var depth := 0
	var origin := p[i]
	while true:
		var behind := -1
		var best := INF
		for j: int in near[i]:
			var link := p[i]-p[j]
			var along := axis.dot(link)
			if along<=0: continue
			var span := radius[i]+radius[j]
			if along<0.75*span or link.length_squared()>span*span*1.65*1.65: continue
			var lateral := absf(axis.cross(link))
			if lateral>0.7*span or absf(axis.cross(origin-p[j]))>span: continue
			var score := along+2.0*lateral
			if score>=best: continue
			if ids[j]!=ids[i]:
				var ally: Dictionary = groups[ids[j]]
				if body.enemy.has(ids[j]) or ally.power<=0 or ally.loose or ally.forward.dot(axis)<0.8: continue
			behind = j
			best = score
		if behind<0: break
		if depth_only:
			depth += 1
			if depth==Impact.DEPTH_SCALE.size()-1: break
			i = behind
			continue
		var share := support_share(brace,depth) if brace>0 else DRIVE_SUPPORT
		power = minf(MAX_FINITE/16,power+groups[ids[behind]].power*share)
		depth += 1
		i = behind
	return float(depth) if depth_only else power


# Resolve pressure along the file, independently of the individual contact
# angle at the wedge tip. Keep ordinary shoves for slow or equal-mass files.
func _impact(i: int, j: int, near: Array) -> float:
	var a: Dictionary = groups[ids[i]]
	var b: Dictionary = groups[ids[j]]
	if a.loose or a.momentum<=0 or a.mass<=b.mass: return 0.0
	var speed := smoothstep(0.5,2.0,a.march/b.r)
	if speed<=0: return 0.0
	var drive: Vector2 = a.drive
	if drive.dot(a.forward)<0.8 or drive.dot(p[j]-p[i])<=0: return 0.0
	var attack := _file_force(a,_file_support(i,drive,near),1.0,false)
	var support := _file_support(j,-drive,near)
	var resistance := _file_force(b,support,1.0,true)
	if attack<=0: return 0.0
	var ratio: float = a.mass/b.mass
	return speed*(ratio-1.0)/ratio*attack/(attack+resistance)

# A head-on collision slows the whole mounted formation as ranks feed in.
func _breach_drag(ctx: Types.MoveCtx, i: int, j: int):
	var a: Dictionary = groups[ids[i]]
	var b: Dictionary = groups[ids[j]]
	if b.fill<=0 or a.loose or a.march<=b.r*1.3 or a.drive.dot(a.forward)<0.8: return
	if a.drive.dot(p[j]-p[i])<=0 or b.forward.dot(a.drive)>-0.5: return
	var mover: Types.Mover = ctx.by_id[ids[i]]
	if mover.u.branch!="cavalry" or a.get("drag_left",0.0)>0: return
	var target: Types.Mover = ctx.by_id[ids[j]]
	var ratio: float = a.mass/b.mass
	var depth := sqrt(float(b.widths.size())/6.0)
	var offset := absf(a.drive.cross(mover.pos-target.pos))
	var coverage := clampf(((mover.w+target.w)*0.5-offset)/mover.w,0.0,1.0)
	# A gap through several ranks is less likely than a gap in one.
	# Use the expected coverage, without introducing random rolls. Momentum
	# already scales with mass ratio, so reserve the extra reduction for
	# riders more than 50% heavier than the defenders.
	var occupied := 1.0-pow(1.0-b.fill,b.widths.size())
	var mass_resistance := pow(minf(1.0,CAVALRY_DRAG_MASS_RATIO/ratio),4)
	a.drag = 0.92*coverage*occupied*mass_resistance
	a.drive_ratio = pow(ratio/2.0,4)/depth
	a.drag_axis = a.drive
	a.drag_left = mover.d+target.d

# A rider on the outside of the wedge can be farther from the centerline
# than the soldier it hits. Use the outward normal of the whole flank.
static func _wedge_normal(drive: Vector2, offset: Vector2, width: float, depth: float) -> Vector2:
	var side := drive.orthogonal()
	if side.dot(offset)<0: side = -side
	return (drive*width+side*(2.0*depth)).normalized()

func _press_file(winner: int, loser: int, strength: float, next: PackedVector2Array, near: Array, normal := Vector2.ZERO):
	var lead: Dictionary = groups[ids[winner]]
	if normal==Vector2.ZERO: normal = p[winner].direction_to(p[loser])
	var impulse: float = strength*minf(lead.march*1.8,radius[loser]*9.0)
	# Glancing hits slide along the wedge. A centered hit pushes straight back.
	var axis: Vector2 = (normal-0.65*lead.drive*normal.dot(lead.drive)).normalized()
	if impulse>next[loser].length(): next[loser] = axis*impulse
	for k: int in near[loser]:
		if ids[k]!=ids[loser]: continue
		var link := p[k]-p[loser]
		if link.length()>(radius[k]+radius[loser])*1.35: continue
		var force := impulse*0.75*maxf(0,axis.dot(link.normalized()))
		if force>next[k].length(): next[k] = axis*force

static func _contact_speed(g: Dictionary, tick: int) -> float:
	if tick < g.flank_until: return FLANK_SPEED
	return CONTACT_SPEED if tick < g.slow_until else 1.0


# Clip relative motion against the separating axes of both formation
# outlines. Return the fraction of the tick spent inside the other unit.
static func _crossing(a: Types.Mover, b: Types.Mover) -> Vector2:
	var offset := b.pre_pos-a.pre_pos
	var delta := b.pos-a.pos-offset
	var reach := a.rad+b.rad+delta.length()
	if offset.length_squared()>reach*reach: return Vector2.ZERO
	var pa := Geometry.form_poly(Vector2.ZERO,a.rot,a.w,a.d,a.u)
	var pb := Geometry.form_poly(offset,b.rot,b.w,b.d,b.u)
	var enter := 0.0
	var leave := 1.0
	for poly: PackedVector2Array in [pa,pb]:
		for i in poly.size():
			var n := (poly[i]-poly[i-1]).orthogonal().normalized()
			var lo := INF
			var hi := -INF
			var left := INF
			var right := -INF
			for point in pa:
				var x := point.dot(n)
				lo = minf(lo,x)
				hi = maxf(hi,x)
			for point in pb:
				var x := point.dot(n)
				left = minf(left,x)
				right = maxf(right,x)
			var speed := delta.dot(n)
			if absf(speed)<0.00001:
				if left>=hi-0.0001 or right<=lo+0.0001: return Vector2.ZERO
				continue
			var t1 := (lo-right)/speed
			var t2 := (hi-left)/speed
			enter = maxf(enter,minf(t1,t2))
			leave = minf(leave,maxf(t1,t2))
			if enter>=leave: return Vector2.ZERO
	return Vector2(enter,leave)

# Saturate only at floating-point overflow, without a gameplay ceiling.
const MAX_FINITE := 1.7976931348623157e308

func _momentum(ctx: Types.MoveCtx, m: Types.Mover, gain: float, isolated: bool):
	if gain<=0: return
	var g: Dictionary = groups[m.id]
	var acceleration := maxf(m.u.get("acceleration",1.0),0.0)
	var spans: Array[Array] = []
	var cuts: Array[float] = [0.0,1.0]
	if not isolated:
		for other: Types.Mover in ctx.movers:
			if other==m or other.joined or dead.has(other.id): continue
			var interval := _crossing(m,other)
			if interval.y<=interval.x: continue
			spans.append([interval,groups[other.id].mass])
			cuts.append(interval.x)
			cuts.append(interval.y)
	if spans.is_empty():
		g.momentum = minf(MAX_FINITE,g.momentum+gain*acceleration)
		return
	# Apply entry and exit in order. Simultaneous overlaps use the
	# heaviest overlapping mass once, regardless of soldier count.
	cuts.sort()
	for i in range(1,cuts.size()):
		var length := cuts[i]-cuts[i-1]
		if length<=0: continue
		var mass := 0.0
		for span in spans:
			if span[0].x<cuts[i] and span[0].y>cuts[i-1]: mass = maxf(mass,span[1])
		var rate := -0.5*mass if mass>0 else acceleration
		g.momentum = clampf(g.momentum+gain*length*rate,0.0,MAX_FINITE)

# Explicit phases of one simultaneous tick. All formations declare motion
# before any soldier moves. Resolve all centers before crediting momentum.
func act(ctx: Types.MoveCtx, active: bool):
	var origins := PackedVector2Array()
	var rotations := PackedFloat32Array()
	var targets := _joining_targets(ctx)
	if not active: settle -= 1
	var flags := _advance_orders(ctx,origins,rotations)
	var rigid := _rigid_groups(ctx,active,targets,origins,rotations)
	var near := []
	var pairs := []
	if rigid.size()<ctx.movers.size():
		var goals := PackedVector2Array()
		goals.resize(p.size())
		near = neighbors(rigid if not flags.resize_discs else {}, flags.short_reach and not flags.resize_discs)
		var subdivisions := _plan_steps(ctx,rigid,near,goals)
		_apply_pressure(ctx,rigid,near,pairs)
		near = _sweep(ctx,rigid,near,goals,subdivisions,flags)
		if subdivisions>1: _refresh_pairs(rigid,near,pairs)
	_advance_rigid(ctx,rigid)
	_resolve_centers(ctx,rigid)
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		if g.has("cut") and (not g.in_contact or rigid.has(m.id) or g.has("cells") or g.has("entering")):
			g.erase("cut")
		if g.has("cells") or g.has("entering"):
			g.erase("parts")
			g.erase("physical")
			continue
		# A verified rigid transform preserves every edge.
		if rigid.has(m.id) or g.n<2: continue
		# Stationary melee normally settles before even one sample.
		if ctx.tick==0 and ctx.wd.asks and g.has("physical"):
			Splinters.observe(ctx,m,g,0.0)
		g.clock = g.get("clock",0.0)+Movement.DT
		if g.clock+0.000001>=Fragments.INTERVAL:
			g.clock = maxf(0,g.clock-Fragments.INTERVAL)
			var points := p.slice(g.start,g.start+g.n)
			Fragments.sample(g,points,Fragments.INTERVAL)
			if ctx.wd.asks:
				var parts := Splinters.observe(ctx,m,g)
				if parts.is_empty(): parts = Splinters.combat_cut(ctx,m,g,points,near)
				if not parts.is_empty(): split_events[m.id] = parts
		# Allow at most one grace window for an existing separation.
		if ctx.wd.asks and ctx.tick*Movement.DT<Splinters.SECONDS and (g.has("cut") or not g.get("physical",{}).get("separation",{}).is_empty()):
			settle = maxi(settle,2)
	capture(ctx,pairs,near)


func _joining_targets(ctx: Types.MoveCtx) -> Dictionary:
	joining.clear()
	var joining_targets := {}
	for id in groups:
		if not ctx.by_id.has(id): dead[id] = true
		elif ctx.by_id[id].u.role=="commander":
			if ctx.by_id[id].charge>=0:
				joining[id] = ctx.by_id[id].charge
				joining_targets[ctx.by_id[id].charge] = true
			groups[id]["joined"] = ctx.by_id[id].joined
	return joining_targets


class SweepFlags:
	var resize_discs := false
	var short_reach := true


func _start_rally(m: Types.Mover, g: Dictionary):
	g.rally = true
	g.on_slots = false
	g.reforming = false
	g.dressing = false
	g.lag = Vector2.ZERO
	g.anchor = m.pos
	if g.has("physical"):
		g.anchor = Vector2.ZERO
		var members: Array = g.parts[g.physical.main].members
		for k in members: g.anchor += p[g.start+k]/members.size()
	assign_slots(g,m.rot)

func _finish_rally(m: Types.Mover, g: Dictionary):
	var aligned := not g.has("physical")
	if aligned:
		for i in g.assignment:
			if p[i].distance_to(g.anchor+local_slot[i].rotated(m.rot))>g.pitch*Fragments.TOLERANCE:
				aligned = false
				break
	if aligned or m.budget<=0:
		g.rally = false
		g.rally_result = "Complete" if aligned else "Incomplete"
		m.done = true
		m.si = m.steps.size()
		if aligned: g.loose = false

func _advance_orders(ctx: Types.MoveCtx, origins: PackedVector2Array, prev_rots: PackedFloat32Array) -> SweepFlags:
	var flags := SweepFlags.new()
	var mover_count := ctx.movers.size()
	prev_rots.resize(mover_count)
	origins.resize(mover_count)
	for mi in mover_count:
		var m: Types.Mover = ctx.movers[mi]
		var g: Dictionary = groups[m.id]
		# Slow voluntary movement, including wheels, without changing MU
		# costs, collision impulses or the simulation clock.
		var pace := _contact_speed(g,ctx.tick) if not m.done and not m.halted else 1.0
		var dt := Movement.DT * pace
		# Organization may have changed during a missile ruling.
		g.crossing = false
		g.cohesion = cohesion(m.u)
		if not is_equal_approx(g.fill,density(m.u)/10.0):
			var reduced := layout(m.u,ctx.wd.ppm)
			g.fill = reduced.fill
			g.pitch = reduced.pitch
			var footprint := Geometry.span(m.u)*ctx.wd.ppm
			m.w = footprint.x
			m.d = footprint.y
			m.rad = footprint.length()*0.5+1.0
			g.target_r = reduced.r
			g.spots = reduced.spots
			g.on_slots = false
			for k in g.n: local_slot[g.assignment[k]] = g.spots[k]
		var leg := m.si
		var order: Dictionary = m.steps[leg] if leg<m.steps.size() else {}
		var rushing: bool = not g.dressing and order.get("rush",false) and not m.halted and not m.done and m.budget>0
		var origin := m.pos
		prev_rots[mi] = m.rot
		# A standing preference never replaces a route, a deployment or pursuit.
		var automatic: bool = m.done and leg>=m.steps.size() and ctx.wd.asks and not m.halted and not g.dressing \
				and not g.has("cells") and not g.has("entering") and not Geometry.is_square(m.u) \
				and m.u.role=="melee" and not ctx.wd.weld_by_unit.has(m.id) and ctx.orders.get(m.id,{}).get("engage_all",false)==true
		var engaging := (automatic or order.has("engage")) and not m.rout and not Defs.is_routing(m.u) and m.charge<0
		if engaging:
			# An empty selection means every eligible contact, recomputed each tick.
			var selection := [] if automatic else Engage.targets(order)
			if g.get("engage")!=selection:
				g.openings = {}
				g.engage_live = []
				g.engage = selection
			flags.short_reach = false
		elif g.erase("engage"):
			g.erase("engage_live")
			g.erase("openings")
		var rally: bool = order.has("regroup") and not m.rout and not Defs.is_routing(m.u) and not m.halted and not m.done and m.charge<0
		if rally and not g.get("rally",false): _start_rally(m,g)
		g.seeking = false
		if g.has("parked") and not order.has("regroup"): g.erase("parked")
		if rally and m.u.has("splinter_group_id"):
			var target := Splinters.joining(ctx,m)
			if target>=0:
				g.family_order = m.budget>0 and m.allowance()>0 and not g.get("in_contact",false)
				if not g.family_order:
					m.done = true
					rally = false
				elif target!=m.id:
					g.seeking = true
					g.anchor = ctx.by_id[target].pre_pos
					if Splinters.close(ctx,g,groups[target]):
						g.parked = true
						m.done = true
						rally = false
		if not rally: g.rally = false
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
		if engaging:
			m.acted = true
			if m.allowance()<=0 or m.speed()<=0 or m.budget<=0: m.done = true
			if automatic: dt = Movement.DT * _contact_speed(g,ctx.tick)
			g.engage_cost = 0.0 if m.halted or m.allowance()<=0 else minf(m.budget,m.speed()*dt/m.allowance())
		elif rally:
			m.progressed = true
			m.acted = true
			g.rally_stride = minf(m.speed()*dt,m.budget*m.allowance())*ctx.wd.ppm*(1.0-float(m.ti.pen))
			if m.allowance()<=0 or m.speed()<=0: m.budget = 0.0
			else: m.budget = maxf(0,m.budget-m.speed()*dt/m.allowance())
		elif not g.dressing:
			Movement._act(m,ctx.wd,[],dt)
			if rushing: g.guide = m.pos
			if not g.has("physical") and m.si>leg and m.si==m.steps.size() and not m.steps[-1].has("assault") and m.steps[-1].has("buildings") and m.pos.distance_to(m.steps[-1].p)<0.01:
				_enter(ctx,m,g,m.steps[-1])
			elif m.si>leg: g.approach = m.pos
			if is_change(order) and m.si>leg:
				dress_at_center(m,g,ctx.wd.ppm)
			# Only a completed waypoint (including its final turn) changes
			# an ordered formation. A blocked or truncated march keeps its ranks.
			if order.has("reform") and m.si>leg and (at_front or m.pos.distance_to(order.p)<0.01):
				if not rushing: deploy(m,g,ctx.wd.ppm,order.reform,m.rot)
				g.dressing = true
				g.anchor = order.p
				g.fast = rushing
				g.on_slots = false
				m.progressed = true
		g.access = m.access
		if not is_equal_approx(g.r,g.target_r):
			flags.resize_discs = true
		if m.rout: g.loose = true
		g.running = m.rout or (rushing and not g.dressing)
		var step := m.pos-origin
		g.drive = step.normalized()
		if step.length_squared()<0.00001: g.lag = Vector2.ZERO
		g.march = step.length()
		g.stride = maxf(g.march,minf(g.r*0.48*pace,maxf(g.march*1.15,ctx.wd.ppm*0.065*pace)))
		if g.reforming and (m.budget>0 or g.setting_ticks>0):
			var rate := Movement.RUSH_SPEED if rushing or (g.dressing and g.fast) else 1.0
			g.stride = m.speed()*ctx.wd.ppm*dt*rate*(1.0-float(m.ti.pen))
		if g.reforming and m.budget<=0 and g.setting_ticks==0: g.stride = g.march
		if rally: g.stride = g.rally_stride
		if engaging:
			g.engage_stride = g.engage_cost*m.allowance()*ctx.wd.ppm*(1.0-float(m.ti.pen))
		if g.get("parked",false): g.stride = 0.0
		# Steering checks empty spots beyond contact.
		if m.u.get("snap",false) or g.has("cells"):
			flags.short_reach = false
		g.forward = Geometry.fwd(m.rot)
		g.mass = maxf(m.u.get("mass",5.0),1.0)
		g.brace = 0.0
		if m.paid.has("brace") and not m.rout and not Defs.is_routing(m.u) and is_zero_approx(angle_difference(prev_rots[mi],m.rot)):
			g.brace = maxf(m.u.get("brace",DEFAULT_BRACE),0.0)
		# Carry resistance through the formation until the rear files clear.
		if g.get("drag_left",0.0)>0 and g.march>0 and not g.loose:
			# Re-evaluate the same resistance with the remaining momentum.
			var drag: float = g.drag/(1.0+(g.drive_ratio*pow(g.momentum/16.0,3) if g.drive_ratio>0 and g.momentum>0 else 0.0))
			g.stride *= 1.0-drag*minf(1.0,g.drag_left/m.d)*maxf(0,g.drag_axis.dot(g.drive))
		# Full-density power before resolving drive or resistance at contact.
		g.power = (5.0+g.momentum)*(g.mass+2.0)*1.2
		# Leave arithmetic headroom for sums of supporting files.
		if g.power>MAX_FINITE/1024: g.power = MAX_FINITE/1024
		if g.loose: g.power *= 0.25
		if m.rout: g.power = 0.0
	return flags


func _rigid_groups(ctx: Types.MoveCtx, active: bool, joining_targets: Dictionary,
		origins: PackedVector2Array, prev_rots: PackedFloat32Array) -> Dictionary:
	var mover_count := ctx.movers.size()
	# Identify isolated, settled, in-formation units that can advance rigidly
	# without running the per-soldier neighbor grid and swept-disc solver.
	var rigid := {}
	# A moving blocker can wake a waiting order every tick. If every
	# attempted move immediately blocked again, allow contact to settle
	# just as it would for stationary units.
	if active and settle>0:
		var still_marching := false
		var waiting := false
		for mover: Types.Mover in ctx.movers:
			if mover.waiting_route: waiting = true
			if not mover.done and not mover.halted:
				still_marching = true
				break
		if waiting and not still_marching: settle -= 1
	var has_imp := not ctx.wd.imp.is_empty()
	var wd_rect := ctx.wd.rect
	var p_arr := p
	var shove_arr := shove
	for mi in mover_count:
		var m: Types.Mover = ctx.movers[mi]
		var g: Dictionary = groups[m.id]
		if g.has("engage") or g.rally or g.has("physical") or g.loose or g.reforming or g.dressing or g.running or m.rout or g.has("yield_origin"):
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
			for e: Dictionary in ctx.wd.nearby(mp,true,margin):
				if e.has("z") and e.z.type=="building" and e.z.id in m.access: continue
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
		# A conservative bound avoids looking up another group's dictionary
		# for every distant pair. Keep the original exact test for candidates.
		var largest := 0.0
		for other: Types.Mover in ctx.movers:
			var body: Dictionary = groups[other.id]
			# Outlying discs can lie far outside the nominal unit footprint.
			body.extent = other.rad
			if not rigid.has(other.id):
				for i in body.assignment:
					body.extent = maxf(body.extent,other.pos.distance_to(p_arr[i])+body.r)
			largest = maxf(largest,body.extent+body.stride+body.r*2.5+2.0)
		for mi in mover_count:
			var a: Types.Mover = ctx.movers[mi]
			if not rigid.has(a.id): continue
			var ga: Dictionary = groups[a.id]
			var ap := a.pos
			var ar: float = a.rad+ga.stride+ga.r*2.5
			var limit := (ar+largest)*(ar+largest)
			for mj in mover_count:
				if mj==mi: continue
				var b: Types.Mover = ctx.movers[mj]
				var d2 := ap.distance_squared_to(b.pos)
				if d2>limit: continue
				var gb: Dictionary = groups[b.id]
				var reach: float = ar+gb.extent+gb.stride+gb.r*2.5+1.0
				if d2<=reach*reach:
					dropped.append(a.id)
					break
		for id: int in dropped:
			rigid.erase(id)
			groups[id].on_slots = false
	return rigid


# Override only voluntary goals. Shoves, contact and the swept collision
# solver still run for every figure, including defenders holding their ground.
func _regroup(ctx: Types.MoveCtx, m: Types.Mover, g: Dictionary, near: Array, goals: PackedVector2Array):
	var data: Dictionary = g.physical
	if data.count<2 and not g.get("rally",false): return
	if m.rout or Defs.is_routing(m.u) or g.crossing or g.has("entering") or g.has("cells"): return
	if not g.has("return_path") or g.get("clock",0.0)<Movement.DT:
		var blocks := Movement.Charge._live_blocks(ctx,m,true)
		var probe := Movement.Planner.runner(m,m.pos,g.r)
		g.return_path = {"routes":{},"blocks":blocks,"run_world":Movement.Planner._planning_world(ctx.wd,probe,blocks)}
	var nav: Dictionary = g.return_path
	var speed := m.speed()*Movement.DT*_contact_speed(g,ctx.tick)*ctx.wd.ppm
	if m.allowance()<=0: speed = 0.0
	var body: Dictionary = g.parts[data.main]
	for id in g.parts:
		var part: Dictionary = g.parts[id]
		if id==data.main or (not part.ready and not g.get("rally",false)): continue
		var defend := false
		if part.kind=="Isolated":
			for k in part.members:
				var i: int = g.start+k
				for j in near[i]:
					if g.enemy.has(ids[j]) and p[i].distance_to(p[j])<=(radius[i]+radius[j])*1.16:
						defend = true
						break
				if defend: break
		var target: Vector2 = part.get("target",body.center)
		for k in part.members:
			var i: int = g.start+k
			if defend:
				goals[i] = p[i]
				continue
			var dest := target
			if part.kind=="Separated":
				# Translate the local cluster, preserving its internal offsets.
				dest += part.offsets[k]
			g.return_speed[i] = speed*(1.0-float(Terrain.terrain_info(ctx.wd,p[i],m.u).pen))
			goals[i] = dest if nav.run_world.imp.is_empty() else run_goal(ctx,m,nav,i,dest)

func _plan_steps(ctx: Types.MoveCtx, rigid: Dictionary, near: Array, goals: PackedVector2Array) -> int:
	var subdivisions := 1
	var steering := not fights.is_empty()
	var p_arr := p
	var mover_count := ctx.movers.size()
	for mi in mover_count:
		var m: Types.Mover = ctx.movers[mi]
		var g: Dictionary = groups[m.id]
		if rigid.has(m.id): continue
		if g.has("engage"): steering = true
		var leg := m.si
		var order: Dictionary = m.steps[leg] if leg<m.steps.size() else {}
		var rushing: bool = not g.dressing and order.get("rush",false) and not m.halted and not m.done and m.budget>0
		update_radius(g,near)
		var aim: Variant = order.get("face",null)
		var facing: float = float(aim) if rushing and aim!=null else m.rot
		if (g.rally or g.reforming or g.has("yield_origin")) and ctx.tick%4==0: uncross(g,facing)
		var center: Vector2 = m.pos+g.lag
		if g.has("yield_origin"):
			if g.march>0.0031622776:
				g.yield_origin = m.pos
			else:
				center = g.yield_origin
		if g.dressing or g.rally: center = g.anchor
		elif rushing: center = order.p
		subdivisions = maxi(subdivisions,ceili(g.stride*(1.12 if g.running else 1.0)/(g.r*0.55)))
		var navigating: bool = g.seeking or g.has("entering") or rushing or (g.dressing and g.fast)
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
	if steering: steer(ctx,near,goals)
	else: _wrap_targets.clear()
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		if g.has("return_speed"): g.erase("return_speed")
		if g.has("engage") and (not g.engage.is_empty() or not g.engage_live.is_empty()):
			g.stride = g.engage_stride
			subdivisions = maxi(subdivisions,ceili(g.stride/(g.r*0.55)))
			if g.openings.is_empty() or g.engage_cost<=0:
				m.done = true
			else:
				m.budget = maxf(0.0,m.budget-g.engage_cost)
				m.progressed = true
				# Finished movers can still spend time reinforcing during settling.
				if m.done: settle = maxi(settle,2)
			continue
		if g.has("physical") and not g.get("parked",false):
			g.return_speed = {}
			_regroup(ctx,m,g,near,goals)
	return subdivisions


# Use the unresisted fraction to steer displaced soldiers out of the way.
static func _exposure(lead: Dictionary, target: Dictionary) -> float:
	if lead.loose or lead.march<0.001: return 0.0
	if lead.drive.dot(lead.forward)<0.8: return 0.0
	return 1.0-target.fill

# Keep the evidence with the pair's opening, which already survives
# checkpoints and splinter transfers. Peak contact may be on a later tick.
func _record_brace(i: int, j: int, support: float):
	var body: Dictionary = groups[ids[i]]
	if body.march>=0.001 or support<=0 or body.brace<=0 or body.fill<=0: return
	var key := Movement._pair_key(ids[i],ids[j])
	var opening: Dictionary = fights[key].impact if fights.has(key) else pending_impacts.get(key,{})
	if opening.has(ids[i]):
		opening[ids[i]].braced = true
		opening[ids[i]].file_support = DRIVE_SUPPORT+body.brace


func _apply_pressure(ctx: Types.MoveCtx, rigid: Dictionary, near: Array, pairs: Array):
	var p_arr := p
	var r_arr := radius
	var ids_arr := ids
	var shove_arr := shove
	var next := shove.duplicate()
	for m: Types.Mover in ctx.movers:
		if rigid.has(m.id): continue
		var id := m.id
		var g: Dictionary = groups[id]
		var s_idx: int = g.start
		var e_idx: int = s_idx+g.n
		for i in range(s_idx,e_idx):
			next[i] *= 0.72
			var at := p_arr[i]
			var ri := r_arr[i]
			for j: int in near[i]:
				var other := ids_arr[j]
				if id!=other:
					if j>i and g.enemy.has(other): pairs.append(Vector2i(i,j))
					continue
				var tx := at.x-p_arr[j].x
				var ty := at.y-p_arr[j].y
				var r_sum := ri+r_arr[j]
				var dist_sq := tx*tx+ty*ty
				var reach := r_sum*1.14
				if dist_sq<reach*reach:
					var sj := shove_arr[j]
					if sj.x*tx+sj.y*ty>0.0 and sj.length()*0.91>next[i].length():
						next[i] = sj*0.91
	for pair: Vector2i in pairs:
		var i := pair.x
		var j := pair.y
		var a: Dictionary = groups[ids[i]]
		var held: float = age.get(pair,0)
		if held<=0: continue
		var gap: Vector2 = p_arr[j]-p_arr[i]
		if gap.length()>(r_arr[i]+r_arr[j])*1.15: continue
		var b: Dictionary = groups[ids[j]]
		var n := gap.normalized()
		var ax := maxf(0,a.drive.dot(n))
		var bx := maxf(0,-b.drive.dot(n))
		if ax==0 and bx==0: continue
		var support_a := _file_support(i,n,near)
		var support_b := _file_support(j,-n,near)
		var x := _file_force(a,support_a,ax,bx>0)
		var y := _file_force(b,support_b,bx,ax>0)
		if bx>0: _record_brace(i,j,support_a)
		if ax>0: _record_brace(j,i,support_b)
		var diff := x-y
		if absf(diff)<PUSH_START: continue
		var loser: int = j if diff>0 else i
		var winner: int = i if diff>0 else j
		var lead: Dictionary = groups[ids[winner]]
		if lead.march<0.001: continue
		var strength := _impact(winner,loser,near)
		var drive: Vector2 = lead.drive
		var mover: Types.Mover = ctx.by_id[ids[winner]]
		if strength>0:
			var normal := Vector2.ZERO
			if mover.u.branch=="cavalry" and Geometry.is_wedge(mover.u):
				normal = _wedge_normal(drive,p_arr[loser]-mover.pre_pos,mover.w,mover.d)
			_press_file(winner,loser,strength,next,near,normal)
		if held<DWELL: continue
		var exposure := _exposure(lead,groups[ids[loser]])
		var side := drive.orthogonal()
		var out := 1 if side.dot(p_arr[loser]-mover.pos)>=0 else -1
		var advantage := maxf(exposure,clampf((absf(diff)-PUSH_FULL)/120,0,1))
		var target: Dictionary = groups[ids[loser]]
		var holding: bool = target.march<0.001
		var lateral := side*out*advantage*(1.5+exposure)
		# Keep displaced troops clear of a widening infantry wedge.
		if holding and exposure>0 and mover.u.branch!="cavalry" and Geometry.is_wedge(mover.u):
			lateral += side*out*exposure*mover.w/(2.0*mover.d)
		var axis := (drive+lateral).normalized()
		var load := minf(r_arr[loser]*(0.7+advantage*0.6),lead.march*(1.18+advantage*1.32))
		# Soften sustained shoves against a holding line. Opposed marches
		# and gap clearance retain their force.
		var support := support_b if diff>0 else support_a
		if holding and support>0 and drive.dot(target.forward)<=-cos(PI/4):
			load *= push_scale(absf(diff))
		load = maxf(load,exposure*minf(lead.march*1.5,r_arr[loser]*3.0))
		if next[loser].length()<load: next[loser] = axis*load
	shove = next


func _sweep(ctx: Types.MoveCtx, rigid: Dictionary, near: Array, goals: PackedVector2Array,
		subdivisions: int, flags: SweepFlags) -> Array:
	var mover_count := ctx.movers.size()
	var need_radius := flags.resize_discs
	var short_reach := flags.short_reach
	# Small figures and fast movers need more than one swept step. Rebuild
	# neighborhoods between steps so an approaching pair cannot tunnel.
	var ordered := PackedInt32Array()
	# Three substeps can close more than the spare 1.5 radii in
	# the broadphase. Recheck fast pairs even when initially apart.
	var all_rigid := _group_isolated and (subdivisions<=2 or mover_count-rigid.size()==1)
	if all_rigid:
		for m: Types.Mover in ctx.movers:
			if rigid.has(m.id): continue
			var body: Dictionary = groups[m.id]
			if body.has("physical") or body.reforming or body.loose or body.running:
				all_rigid = false
				break
	# Isolated ranks can reuse a single grid across several sweeps.
	# That case needs the full reach for cumulative displacement.
	if all_rigid and subdivisions>1 and short_reach and not need_radius:
		near = neighbors(rigid)
	for sub in subdivisions:
		if sub>0 and not all_rigid: near = neighbors(rigid if not need_radius else {}, true)
		_order_files(ctx,rigid,near,ordered,sub)
		_move_discs(ctx,ordered,near,goals,subdivisions)
	return near


func _order_files(ctx: Types.MoveCtx, rigid: Dictionary, near: Array, ordered: PackedInt32Array, sub: int):
	var mover_count := ctx.movers.size()
	var ids_arr := ids
	var p_arr := p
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
		var open := not _touching_groups.has(m.id)
		# Officer pass-through can erase the last cross-group edge.
		if not open and not joining.is_empty():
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


func _move_discs(ctx: Types.MoveCtx, ordered: PackedInt32Array, near: Array, goals: PackedVector2Array, subdivisions: int):
	var p_arr := p
	var r_arr := radius
	var ids_arr := ids
	var rect_x0 := ctx.wd.rect.position.x
	var rect_y0 := ctx.wd.rect.position.y
	var rect_x1 := ctx.wd.rect.end.x
	var rect_y1 := ctx.wd.rect.end.y
	var wd_has_imp := not ctx.wd.imp.is_empty()
	# Ordered contains only live movers, grouped by formation.
	var last_id := -1
	var g: Dictionary
	var group_stride := 0.0
	var running := false
	var returning: Dictionary
	var run_world: Types.World
	var gaps := PackedVector2Array()
	var clearances := PackedFloat64Array()
	for i: int in ordered:
		var mid_i := ids_arr[i]
		if mid_i!=last_id:
			g = groups[mid_i]
			group_stride = g.stride
			running = g.running
			returning = g.get("return_speed",{})
			run_world = g.get("run_world",ctx.wd)
			last_id = mid_i
		var stride := group_stride
		# Stable individual paces break up even a straight run to an identical line.
		if running: stride *= 0.88+0.02*((i*7+mid_i)%13)
		var returning_now: bool = returning.has(i) and not g.crossing
		if returning_now: stride = minf(stride,returning[i])
		var origin := p_arr[i]
		var ri := r_arr[i]
		var aim := goals[i]-origin
		var delta := (aim.limit_length(stride/subdivisions)+shove[i]/subdivisions).limit_length(ri*0.55)
		if delta.length_squared()>0.00001:
			var world: Types.World = g.return_path.run_world if returning_now else run_world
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
			# For a given soldier all five trial directions share the same
			# stationary neighbors. Compute offsets and circle gaps once.
			var count := 0
			if gaps.size()<near_i.size():
				gaps.resize(near_i.size())
				clearances.resize(near_i.size())
			var pressing_wrap := false
			var distance := delta.length()
			for j: int in near_i:
				var gap := p_arr[j]-origin
				var d := ri+r_arr[j]+0.001
				var d2 := gap.length_squared()
				# Round the rejection bound outward for rotated float32 steps.
				# The original quadratic below still decides actual contact.
				var reach := (d+distance)*1.00001+0.001
				if d2>reach*reach: continue
				# During a wrap, a clipped step into the opposing line means
				# hold contact. A sideways detour here would open the centre.
				# Free files and steps away from contact keep normal steering.
				if not _wrap_targets.is_empty() and not pressing_wrap and ids_arr[j]!=mid_i and gap.dot(delta)>0.0:
					var contact := (ri+r_arr[j])*1.16
					pressing_wrap = d2<=contact*contact and (
							_wrap_targets.get(mid_i)==ids_arr[j] or _wrap_targets.get(ids_arr[j])==mid_i)
				gaps[count] = gap
				clearances[count] = d2-d*d
				count += 1
			for a_idx in (1 if pressing_wrap else 5):
				var step := delta if a_idx == 0 else delta.rotated(WALK_ANGLES[a_idx])
				var sx := step.x
				var sy := step.y
				# Clipping only shortens a step. If the full step
				# cannot beat the current projection, no sweep is needed.
				if sx*dx+sy*dy<=score: continue
				var length_sq := step.length_squared()
				var fraction := 1.0
				for j in count:
					var along := gaps[j].dot(step)
					if along<=0.0: continue
					var disc := along*along-length_sq*clearances[j]
					if disc>0.0: fraction = minf(fraction,(along-sqrt(disc))/length_sq)
					if fraction<=0.0: break
				if fraction<=0.0: continue
				sx *= fraction
				sy *= fraction
				var dest_x := origin.x+sx
				var dest_y := origin.y+sy
				var candidate := sx*dx+sy*dy
				if candidate<=score or dest_x<bx0 or dest_y<by0 or dest_x>bx1 or dest_y>by1: continue
				if has_imp_w and Terrain.hits_impassable(world,Vector2(dest_x,dest_y),0,diameter,diameter,false,g.access): continue
				score = candidate
				best_x = sx
				best_y = sy
				if fraction==1.0 and a_idx==0: break
			p_arr[i] = Vector2(origin.x+best_x,origin.y+best_y)


func _refresh_pairs(rigid: Dictionary, near: Array, pairs: Array):
	var p_arr := p
	var ids_arr := ids
	pairs.clear()
	for i in p_arr.size():
		if rigid.has(ids_arr[i]): continue
		for j: int in near[i]:
			if j>i and groups[ids_arr[i]].enemy.has(ids_arr[j]): pairs.append(Vector2i(i,j))


func _advance_rigid(ctx: Types.MoveCtx, rigid: Dictionary):
	var p_arr := p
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


func _resolve_centers(ctx: Types.MoveCtx, rigid: Dictionary):
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		var mean := m.pos
		if g.has("entering"):
			_advance_entry(ctx,m,g)
		elif g.has("cells"):
			for k in g.n: p[g.start+k] = g.cells[k].p
		elif not rigid.has(m.id):
			mean = Vector2.ZERO
			if g.has("physical") and g.physical.count>1 and not m.rout and not g.crossing:
				# Only the main body's slot errors steer the command reference.
				var members: Array = g.parts[g.physical.main].members
				for k in members:
					var i: int = g.start+k
					mean += (p[i]-local_slot[i].rotated(m.rot))/members.size()
			else:
				for i in range(g.start,g.start+g.n):
					mean += (p[i] if m.rout else p[i]-local_slot[i].rotated(m.rot))/g.n
			g.lag = (g.lag+m.pos-mean).limit_length(minf(m.d*0.65,g.r*5)) if g.march>0.001 else Vector2.ZERO
		if g.rally and not g.crossing:
			if not g.seeking: mean = g.anchor
			_finish_rally(m,g)
		elif not m.rout and (g.dressing or g.loose):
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
					var dt := Movement.DT * _contact_speed(g,ctx.tick)
					m.budget = maxf(0,m.budget-dt*m.speed()/m.allowance())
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
		if g.get("drag_left",0.0)>0:
			g.drag_left = maxf(0.0,g.drag_left-gain*ctx.wd.ppm)
		m.moved = m.pre_moved+gain
		g.resolved_mu = gain
		if m.moved_fwd>m.pre_moved_fwd: m.moved_fwd = m.pre_moved_fwd+gain
	# Both centers must be resolved before measuring relative travel.
	for m: Types.Mover in ctx.movers:
		if not m.joined: _momentum(ctx,m,groups[m.id].resolved_mu,rigid.has(m.id))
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

# Feed reserves out around the files already fighting. Use temporary
# walking goals only: the saved formation and collision radii stay intact.
# Reservations use global soldier indices and defender-local directions. They
# live in groups so checkpoints restore both ownership and the next waypoint.
const EDGE_PERIOD := 4

# A compressed file may already overlap at the start of a route.
# Only test obstacles we move toward. Receding ones cannot get closer
# along this straight segment, and destination clearance is checked separately.
func _edge_clear(ctx: Types.MoveCtx, i: int, a: Vector2, b: Vector2, obstacles: Array) -> bool:
	var r := radius[i]
	if not ctx.wd.rect.grow(-r).has_point(b): return false
	for k: int in obstacles:
		if k==i or dead.has(ids[k]): continue
		var gap := radius[k]+r
		if (p[k]-a).dot(b-a)<0.0 and Geometry2D.get_closest_point_to_segment(p[k],a,b).distance_squared_to(p[k])<gap*gap:
			return false
	if not ctx.wd.imp.is_empty():
		var steps := maxi(1,ceili(a.distance_to(b)/r))
		for step in steps:
			if Terrain.hits_impassable(ctx.wd,a.lerp(b,(step+1.0)/steps),0,r*2/0.98,r*2/0.98,false,groups[ids[i]].access):
				return false
	return true


func _edge_clear_grid(ctx: Types.MoveCtx, i: int, a: Vector2, b: Vector2,
		grid: Dictionary, cell_size: float, max_radius: float) -> bool:
	var r := radius[i]
	if not ctx.wd.rect.grow(-r).has_point(b): return false
	var reach := r+max_radius+0.01
	var x0 := int(floor((minf(a.x,b.x)-reach)/cell_size))
	var x1 := int(floor((maxf(a.x,b.x)+reach)/cell_size))
	var y0 := int(floor((minf(a.y,b.y)-reach)/cell_size))
	var y1 := int(floor((maxf(a.y,b.y)+reach)/cell_size))
	for cy in range(y0,y1+1):
		for cx in range(x0,x1+1):
			var bucket: Variant = grid.get(Vector2i(cx,cy))
			if bucket==null: continue
			for k: int in bucket:
				if k==i: continue
				var gap := radius[k]+r
				if (p[k]-a).dot(b-a)<0.0 and Geometry2D.get_closest_point_to_segment(p[k],a,b).distance_squared_to(p[k])<gap*gap:
					return false
	return true


func _edge_route(ctx: Types.MoveCtx, i: int, spot: Vector2, forward: Vector2,
		grid: Dictionary, cell_size: float, max_radius: float, flank: bool, nearby: Array) -> Vector2:
	# Try straight, then step out of the file before turning in, or
	# advance through a gap before moving along the fighting edge.
	var offset := spot-p[i]
	var along := forward*forward.dot(offset)
	var across := offset-along
	var bends := [spot,spot-along,p[i]+along]
	if flank: bends.append(spot-along+across.normalized()*radius[i]*1.5)
	for bend: Vector2 in bends:
		# Packed files usually fail at the first neighbor.
		if not _edge_clear(ctx,i,p[i],bend,nearby): continue
		if not _edge_clear_grid(ctx,i,p[i],bend,grid,cell_size,max_radius): continue
		if bend==spot: return bend
		if not _edge_clear_grid(ctx,i,bend,spot,grid,cell_size,max_radius): continue
		if _edge_clear(ctx,i,bend,spot,[]): return bend
	return Vector2.INF


# Travel is a search radius, never an allowance. Leave enough room for
# the nearest file to round a corner even at maximum cohesion.
static func _flank_reach(g: Dictionary) -> float:
	return g.r*(3.0+1.2*(10-g.cohesion)+1.2*maxi(0,5-g.cohesion))


# Project the actual connected body onto the approach axis. Detached
# stragglers must not move the corner for the rest of the formation.
func _contact_span(enemy: Dictionary, forward: Vector2) -> Vector2:
	var span := Vector2(INF,-INF)
	var members: Array = enemy.parts[enemy.physical.main].members if enemy.has("physical") and enemy.physical.count>1 else range(enemy.n)
	for k in members:
		var j: int = enemy.start+k
		var along := p[j].dot(forward)
		span.x = minf(span.x,along-radius[j])
		span.y = maxf(span.y,along+radius[j])
	return span


static func _wing_limit(g: Dictionary, span: Vector2) -> float:
	var freedom := (10.0-float(g.cohesion))/5.0
	return span.x+g.r*1.5+freedom*(span.y-span.x+g.r*2.0)


func _spread_front(ctx: Types.MoveCtx, m: Types.Mover, g: Dictionary, free: Dictionary,
		offers: Array, near: Array):
	var spread: bool = m.u.get("max_frontage",false) and not Geometry.is_square(m.u)
	var snap: bool = not g.has("engage") and m.u.get("snap",false)
	var reach := _flank_reach(g)
	var r: float = g.r
	var f := Geometry.fwd(m.rot)
	var previous: Dictionary = g.get("openings",{})
	# Marching files seeking frontage hold their places. Charges have
	# assigned lanes to share, and flank seekers may need to turn a corner.
	var hold_opening := (spread or g.has("engage")) and m.charge<0
	for id in g.enemy:
		if g.has("engage"):
			if id not in g.engage_live: continue
		elif not ctx.by_id.has(id) or not fights.has(Movement._pair_key(m.id,id)): continue
		var target: Types.Mover = ctx.by_id[id]
		if not Movement.Charge._visible(ctx,m,target): continue
		var enemy: Dictionary = groups[id]
		var limit := _wing_limit(g,_contact_span(enemy,f)) if snap and g.cohesion>5 else INF
		var front := Geometry.fwd(target.rot)
		for j in range(enemy.start,enemy.start+enemy.n):
			for side in 4:
				var axis := front.rotated(side*PI/2)
				var spot := p[j]+axis*(r+radius[j])*1.045
				if spot.dot(f)>limit: continue
				# Maximum frontage follows the engaged edge around its ends.
				# Only flank seeking can peel away behind that edge.
				# At an oblique crossing the far flank can point along our
				# advance. It is still adjacent to the engaged front.
				var adjacent: bool = side%2==1 and front.dot(f)<-0.5 and _wrap_targets.get(m.id)==id
				var edge: bool = g.has("engage") or spread and (axis.dot(f)<0.5 or adjacent) and (spot-m.pos).dot(f)>-m.d*0.5
				if not edge and (not snap or side==0): continue
				var occupant := -1
				for k in near[j]:
					if spot.distance_to(p[k])>=r+radius[k]: continue
					if not free.has(k) or occupant>=0:
						occupant = -2
						break
					occupant = k
				if occupant==-2: continue
				for i: int in free:
					if occupant>=0 and occupant!=i: continue
					var distance := p[i].distance_to(spot)
					var flank: bool = snap and side!=0 and (free[i] or g.cohesion<=3) and distance+(3*r if side==2 else 0)<reach
					if not flank and not edge: continue
					if not g.has("engage") and distance>maxf(m.w,m.d)+6*r: continue
					var key := Vector2i(j,side)
					# Keep steering toward a reserved opening until it closes.
					# Release a lost reservation for one auction before retargeting.
					var keep: bool = previous.has(i) and previous[i].key==key
					if hold_opening and previous.has(i) and not keep: continue
					var cost: float = distance-(3*r if keep else 0.0)-(r*(10-g.cohesion)/5.0 if flank else 0.0)
					if edge and axis.dot(f)>-0.5: cost += r
					offers.append({"i":i,"key":key,"spot":spot,"cost":cost,"edge":edge,"flank":flank,"f":f})


func _reserve_edges(ctx: Types.MoveCtx, offers: Array, near: Array):
	var cheaper := func(a,b):
		if a.cost!=b.cost: return a.cost<b.cost
		if a.i!=b.i: return a.i<b.i
		return a.key<b.key
	offers.sort_custom(cheaper)
	var max_radius := 0.0
	for k in p.size():
		if not dead.has(ids[k]) and radius[k]>max_radius: max_radius = radius[k]
	var cell_size := maxf(max_radius*2.0,1.0)
	var obstacles := {}
	for k in p.size():
		if dead.has(ids[k]): continue
		var key := Vector2i(int(floor(p[k].x/cell_size)),int(floor(p[k].y/cell_size)))
		if obstacles.has(key): obstacles[key].append(k)
		else: obstacles[key] = [k]
	var taken := {}
	var taken_grid := {}
	var index := 0
	while index<offers.size():
		var bid: Dictionary = offers[index]
		index += 1
		var i: int = bid.i
		var g: Dictionary = groups[ids[i]]
		if g.openings.has(i) or (not bid.edge and g.flank_left<=0): continue
		var clear := true
		if not taken.is_empty():
			var reach := 1.02*(radius[i]+max_radius)+0.01
			var spot: Vector2 = bid.spot
			var x0 := int(floor((spot.x-reach)/cell_size))
			var x1 := int(floor((spot.x+reach)/cell_size))
			var y0 := int(floor((spot.y-reach)/cell_size))
			var y1 := int(floor((spot.y+reach)/cell_size))
			for cy in range(y0,y1+1):
				if not clear: break
				for cx in range(x0,x1+1):
					var bucket: Variant = taken_grid.get(Vector2i(cx,cy))
					if bucket==null: continue
					for k: int in bucket:
						if spot.distance_to(taken[k])<1.02*(radius[i]+radius[k]):
							clear = false
							break
					if not clear: break
		if not clear: continue
		var via: Vector2 = bid.via if bid.has("via") else _edge_route(ctx,i,bid.spot,bid.f,obstacles,cell_size,max_radius,bid.key.y%2==1,near[i])
		if not via.is_finite(): continue
		var travel := p[i].distance_to(via)+via.distance_to(bid.spot)
		if not bid.edge and travel+(3*radius[i] if bid.key.y==2 else 0)>=_flank_reach(g): continue
		# Straight-line cost is a lower bound. Requeue a detour at
		# its actual length before accepting it over a closer file.
		if via!=bid.spot and not bid.has("via"):
			bid = bid.duplicate()
			bid.via = via
			bid.cost += travel-p[i].distance_to(bid.spot)
			offers.insert(maxi(index,offers.bsearch_custom(bid,cheaper)),bid)
			continue
		if bid.flank and not bid.edge: g.flank_left -= 1
		taken[i] = bid.spot
		var tkey := Vector2i(int(floor(bid.spot.x/cell_size)),int(floor(bid.spot.y/cell_size)))
		if taken_grid.has(tkey): taken_grid[tkey].append(i)
		else: taken_grid[tkey] = [i]
		g.openings[i] = {"key":bid.key,"via":via if via!=bid.spot else Vector2.INF}


static func _half_extent(m: Types.Mover, axis: Vector2) -> float:
	return 0.5*(absf(axis.dot(Geometry.side(m.rot)))*m.w+absf(axis.dot(Geometry.fwd(m.rot)))*m.d)


# Fold surplus files around an engaged enemy. Rear files follow the same line.
func _fold_wings(m: Types.Mover, enemy: Types.Mover, g: Dictionary, free: Dictionary, near: Array, goals: PackedVector2Array):
	var forward := Geometry.fwd(m.rot)
	var lateral := Geometry.side(m.rot)
	var half_width := _half_extent(enemy,lateral)
	var half_depth := _half_extent(enemy,forward)
	var offset := (m.pos-enemy.pos).dot(lateral)
	var front: float = g.spots[0].x
	var spread: bool = m.u.get("max_frontage",false) and not Geometry.is_square(m.u)
	var remaining: int = g.get("flank_left",0)
	var snap: bool = m.u.get("snap",false)
	var discipline := maxf(0.0,(float(g.cohesion)-5.0)/5.0) if snap else 0.0
	var span := _contact_span(groups[enemy.id],forward) if snap else Vector2.ZERO
	var reach := _flank_reach(g)
	for i: int in free:
		var file := offset+local_slot[i].y
		var overhang := absf(file)-half_width
		if overhang<=0.0: continue
		var outside: float = half_width+radius[i]+front-local_slot[i].x
		var along := minf(overhang-half_depth,half_depth)
		outside += maxf(0.0,overhang-2.0*half_depth)
		var slot := enemy.pos+forward*along+lateral*signf(file)*outside
		if discipline>0:
			# Give each file its own place along a curve. Capping depth
			# per file left a straight shelf beyond the first corner.
			var length := maxf(overhang,0.5*m.w+signf(file)*offset-half_width)
			var arc := length/lerpf(PI*0.5,PI/3,discipline)
			var angle := overhang/arc
			var rank := front-local_slot[i].x
			var depth := span.x-radius[i]+arc-(arc+rank)*cos(angle)
			var lane := half_width+(arc+rank)*sin(angle)
			slot = slot.lerp(forward*depth+lateral*(enemy.pos.dot(lateral)+signf(file)*lane),discipline)
			goals[i] = p[i].move_toward(slot,g.stride)
			continue
		elif snap and g.cohesion<5:
			# Turn the longest overhangs behind the actual rear rank.
			var curl := (5.0-float(g.cohesion))/4.0
			var extra := overhang*(1.0+curl)-(span.y-span.x)
			if extra>0.0:
				var behind := span.y+radius[i]
				var lane := maxf(radius[i],half_width+radius[i]-extra)
				# Clear the outside of the fighting files before turning in.
				if p[i].dot(forward)<behind-radius[i]*0.25:
					lane = half_width+3.2*radius[i]+front-local_slot[i].x
				slot = forward*behind+lateral*(enemy.pos.dot(lateral)+signf(file)*lane)
		if not spread:
			if g.get("openings",{}).has(i): continue
			if remaining<=0 or (not free[i] and g.cohesion>3) or p[i].distance_to(slot)>=reach:
				# Files too far away to reserve a fighting position still
				# follow the wing, instead of dressing on the original line.
				var tip := clampf(overhang/maxf(radius[i],0.5*m.w+signf(file)*offset-half_width),0.0,1.0)
				if tip>0.5 and (p[i]-slot).dot(lateral)*signf(file)>radius[i]:
					var inward := -signf(file)*lateral
					var supported := false
					for j: int in near[i]:
						if ids[j]!=m.id: continue
						var gap := p[j]-p[i]
						if gap.dot(inward)>radius[i] and gap.length()<2.6*radius[i]:
							supported = true
							break
					if not supported: goals[i] = p[i].move_toward(slot,g.stride)
				continue
			remaining -= 1
		goals[i] = p[i].move_toward(slot,g.stride)


# Start the bend from the outside. Stagger the following files so the
# tips have room to pass in front of their neighbours without clipping.
func _lead_wings(ctx: Types.MoveCtx, m: Types.Mover, enemy: Types.Mover, g: Dictionary, free: Dictionary, goals: PackedVector2Array):
	if not m.u.get("snap",false) or g.drive.dot(g.forward)<=0.0: return
	var elapsed: int = ctx.tick-g.get("curl_start",-100)
	if elapsed<1 or elapsed>8 or g.get("curl_enemy",-1)!=enemy.id: return
	var side := Geometry.side(m.rot)
	# When the opponent is crossing the line as fast as it closes,
	# leave a wider gap behind the leaders for the passing flank.
	var drive: Vector2 = groups[enemy.id].drive
	var stationary := drive.is_zero_approx()
	var crossing := absf(drive.dot(side))>=absf(drive.dot(g.forward))-0.001
	# A stationary line leaves time for a longer stagger. Against a
	# closing line hand back to local contact steering almost immediately.
	var duration := 8 if stationary else (5 if crossing else 2)
	if elapsed>duration: return
	var delay := 0.65 if stationary else (0.5 if crossing else 0.25)
	var pitch: float = m.w/g.widths[0]
	var edge := (m.w-pitch)*0.5
	var inward := (m.pos-enemy.pos).dot(side)
	var half := _half_extent(enemy,side)
	for i: int in free:
		var y := local_slot[i].y
		if absf(y)<=m.w/6.0 or (inward+y)*signf(y)<=half: continue
		var file := maxi(0,roundi((edge-absf(y))/pitch))
		var turn := clampf((elapsed-file*(2 if stationary else 1))/3.0,0.0,1.0)
		var angle := turn*lerpf(1.05,0.45,(g.cohesion-1.0)/9.0)
		var step: Vector2 = g.forward.rotated(-signf(y)*angle)
		goals[i] = p[i]+step*g.stride*(1.0 if file==0 else 1.0-delay+delay*turn)
		if g.has("openings"): g.openings.erase(i)


# Protect direct contacts and their local support chains even during the
# first dwell ticks after restoring a battle. No melee credit is created here.
func _engage_free(ctx: Types.MoveCtx, m: Types.Mover, g: Dictionary, near: Array) -> Dictionary:
	if m.halted or m.u.role!="melee" or ctx.wd.weld_by_unit.has(m.id) or g.has("cells"): return {}
	var nearest := {}
	var touching := {}
	for i in range(g.start,g.start+g.n):
		var best := INF
		for j: int in near[i]:
			if not g.enemy.has(ids[j]): continue
			var distance := p[i].distance_to(p[j])
			if distance>(radius[i]+radius[j])*1.16: continue
			touching[ids[j]] = true
			if distance<best or (distance==best and j<nearest[i]):
				nearest[i] = j
				best = distance
	# Drop lost contacts independently and release their reservations before
	# bidding again. All surviving fights use one pool of idle soldiers.
	var live := []
	for id in touching:
		if not g.engage.is_empty() and id not in g.engage: continue
		var target: Types.Mover = ctx.by_id.get(id)
		if not target or target.rout or Defs.is_routing(target.u) or target.u.role=="commander": continue
		if not groups[id].has("cells") and Movement.Charge._visible(ctx,m,target): live.append(id)
	live.sort()
	if live!=g.engage_live:
		g.engage_live = live
		g.openings = {}
	if live.is_empty() or g.engage_cost<=0: return {}
	var depth := Strength.support_depths(nearest,near,ids,groups,p,radius)
	var free := {}
	for i in range(g.start,g.start+g.n):
		if depth[i]>0: continue
		if g.has("physical") and g.physical.count>1 and g.physical.labels[i-g.start]!=g.physical.main: continue
		free[i] = true
	return free


# A pinning unit can otherwise wrap around the corner and seal an assigned
# charge lane before the second unit arrives. Only hold back free wing files.
# The normal movement solver still handles collisions and actual contact.
func _leave_charge_lane(m: Types.Mover, target: Types.Mover, g: Dictionary, inbound: Array,
		free: Dictionary, goals: PackedVector2Array):
	var side := Geometry.side(m.rot)
	var edge := _half_extent(target,g.forward)
	for ally: Types.Mover in inbound:
		if ally==m or ally.team!=m.team: continue
		var normal: Vector2 = ally.frontage.normal.rotated(target.rot)
		if absf(normal.dot(side))<0.7: continue
		var lane: Vector2 = ally.frontage.goal.rotated(target.rot)
		var corner := maxf(0.0,_half_extent(target,normal)-2.0*g.pitch)
		for i: int in free.keys():
			var rel := p[i]-target.pos
			if rel.dot(normal)<=corner or absf((rel-lane).cross(normal))>ally.w*0.5+radius[i]: continue
			free.erase(i)
			# Limit forward travel at the near face. Never pull a file back.
			var ahead := (goals[i]-target.pos).dot(g.forward)+edge+radius[i]
			var advance := (goals[i]-p[i]).dot(g.forward)
			if ahead>0 and advance>0: goals[i] -= g.forward*minf(ahead,advance)


func steer(ctx: Types.MoveCtx, near: Array, goals: PackedVector2Array):
	_wrap_targets.clear()
	var offers := []
	var active := {}
	var occupied := {}
	var wings := {}
	var refresh := ctx.tick%EDGE_PERIOD==0
	var inbound := {}
	if not fights.is_empty():
		for ally: Types.Mover in ctx.movers:
			if ally.charge<0 or ally.done or ally.halted or ally.rout or ally.waiting_route or ally.partial_route: continue
			if not ally.frontage.has("normal") or groups[ally.id].get("in_contact",false): continue
			var defender: Types.Mover = ctx.by_id.get(ally.charge)
			if not defender or defender.rout: continue
			var reach := ally.allowance()*ally.budget*ctx.wd.ppm+ally.rad+defender.rad
			if ally.pos.distance_squared_to(defender.pos)>reach*reach: continue
			if not inbound.has(ally.charge): inbound[ally.charge] = []
			inbound[ally.charge].append(ally)
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		var spread: bool = m.u.get("max_frontage",false) and not Geometry.is_square(m.u)
		if g.has("engage"):
			var idle := _engage_free(ctx,m,g,near)
			if g.engage.is_empty() and g.engage_live.is_empty(): continue
			for i in range(g.start,g.start+g.n): goals[i] = p[i]
			active[m.id] = idle
			if refresh or g.openings.is_empty():
				if not idle.is_empty(): _spread_front(ctx,m,g,idle,offers,near)
				g.openings = {}
			continue
		if m.auto_state.has("pass_target"): continue
		if fights.is_empty() or not (spread or m.u.get("snap",false)): continue
		if g.rally or g.loose or g.dressing or m.rout or g.crossing or g.has("cells") or g.has("entering") or Geometry.is_wedge(m.u):
			g.erase("support_center")
			g.erase("openings")
			continue
		var free := {}
		var anchor := Vector2.ZERO
		var contacts := 0
		# _regroup owns disconnected parts, including the isolated
		# defense exception. Do not reserve their places during grace.
		var detached := {}
		if g.has("physical") and g.physical.count>1:
			for part in g.parts:
				if part==g.physical.main: continue
				for k in g.parts[part].members: detached[g.start+k] = true
		for i in range(g.start,g.start+g.n):
			if detached.has(i): continue
			var tied := -1
			var solo := true
			for j in near[i]:
				if g.enemy.has(ids[j]) and p[i].distance_to(p[j])<=(radius[i]+radius[j])*1.16:
					if tied<0 or p[i].distance_squared_to(p[j])<p[i].distance_squared_to(p[tied]):
						tied = j
				if ids[i]==ids[j] and g.drive.dot(p[j]-p[i])>radius[i] and p[i].distance_to(p[j])<radius[i]*2.6:
					solo = false
			if tied>=0:
				var normal := p[i].direction_to(p[tied])
				var enemy: Types.Mover = ctx.by_id[ids[tied]]
				var lateral := Geometry.side(m.rot)
				var wing := (m.pos-enemy.pos).dot(lateral)+local_slot[i].y
				var turned: bool = (absf(wing)>_half_extent(enemy,lateral)
						and normal.dot(lateral)*signf(wing)<-0.7 and g.drive.dot(g.forward)>0.0)
				var other: Dictionary = groups[enemy.id]
				var oblique: bool = (absf(g.drive.cross(other.drive))>0.01
						or absf((m.pos-enemy.pos).dot(lateral))>radius[i])
				# After turning the far corner, follow the contact normal
				# in proportion to the same freedom used by _fold_wings.
				if (m.u.get("snap",false) and g.cohesion<5 and g.drive.dot(g.forward)>0.0
						and normal.dot(g.forward)<-0.7 and normal.dot(other.forward)>0.7
						and absf(wing)>_half_extent(enemy,lateral) and absf(local_slot[i].y)>m.w/6.0):
					goals[i] = p[i]+g.drive.lerp(normal,(5.0-g.cohesion)/4.0)*g.march
				elif (oblique and g.drive.dot(g.forward)>0.0 and other.drive.dot(other.forward)>0.0
						and g.drive.dot(other.drive)<0.0 and Movement.Charge._visible(ctx,m,enemy)):
					var drift: Vector2 = other.drive*other.march
					goals[i] = p[i]+drift.slide(normal)+normal*g.march
				else:
					goals[i] = p[i]+(normal if turned else g.drive)*g.march
				anchor += p[i]
				contacts += 1
			else: free[i] = solo
		if contacts and inbound.has(g.contact_target):
			_leave_charge_lane(m,ctx.by_id[g.contact_target],g,inbound[g.contact_target],free,goals)
		# Feed unassigned files toward support behind the engaged files.
		var offset := contacts>0 and absf((anchor/contacts-m.pos).dot(Geometry.side(m.rot)))>m.w*0.12
		var opposed := ctx.by_id.has(g.contact_target) and absf(g.forward.dot(groups[g.contact_target].forward))>0.5
		if spread and contacts and opposed and (offset or g.has("support_center")):
			var center: Vector2 = anchor/contacts-Geometry.fwd(m.rot)*m.d*0.35
			g.support_center = g.get("support_center",m.pos).move_toward(center,g.stride)
			center = g.support_center
			for i in free:
				goals[i] = p[i].move_toward(center+local_slot[i].rotated(m.rot),g.stride)
		else: g.erase("support_center")
		if contacts and ctx.by_id.has(g.contact_target) and g.drive.dot(g.forward)>=0.0:
			var target: Types.Mover = ctx.by_id[g.contact_target]
			if Movement.Charge._visible(ctx,m,target):
				wings[m.id] = target
				var other: Dictionary = groups[target.id]
				if (g.drive.dot(g.forward)>0 and other.drive.dot(other.forward)>0
						and g.drive.dot(other.drive)<0 and absf(g.drive.cross(other.drive))>0.01
						and m.w>target.w and not target.rout and not other.crossing and not Geometry.is_wedge(target.u)):
					_wrap_targets[m.id] = target.id
		active[m.id] = free
		if refresh:
			if not free.is_empty(): _spread_front(ctx,m,g,free,offers,near)
			g.openings = {}
			g.flank_left = mini(g.n,maxi(2,roundi(g.n*(10-g.cohesion)/9.0)))
	if not offers.is_empty(): _reserve_edges(ctx,offers,near)
	for id in active:
		var g: Dictionary = groups[id]
		if wings.has(id):
			_fold_wings(ctx.by_id[id],wings[id],g,active[id],near,goals)
			_lead_wings(ctx,ctx.by_id[id],wings[id],g,active[id],goals)
		for i in g.get("openings",{}).keys():
			var slot: Dictionary = g.openings[i]
			var j: int = slot.key.x
			var target: Types.Mover = ctx.by_id.get(ids[j])
			if (not active[id].has(i) or not target or not g.enemy.has(ids[j]) or (g.has("engage") and ids[j] not in g.engage_live)
					or j>=groups[ids[j]].start+groups[ids[j]].n
					or not Movement.Charge._visible(ctx,ctx.by_id[id],target)):
				g.openings.erase(i)
				continue
			var axis := Geometry.fwd(target.rot).rotated(slot.key.y*PI/2)
			var dest := p[j]+axis*(radius[i]+radius[j])*1.045
			# The defender can push a reserved place into another file
			# between auction ticks. Release it before steering.
			var blocked := false
			for k in near[j]:
				if k!=i and dest.distance_to(p[k])<radius[k]+radius[i]:
					blocked = true
					break
			for k in occupied:
				if dest.distance_to(occupied[k])<radius[k]+radius[i]:
					blocked = true
					break
			if blocked or not ctx.wd.rect.grow(-radius[i]).has_point(dest) or Terrain.hits_impassable(ctx.wd,dest,0,radius[i]*2/0.98,radius[i]*2/0.98,false,g.access):
				g.openings.erase(i)
				continue
			occupied[i] = dest
			if slot.via.is_finite() and p[i].distance_to(slot.via)>radius[i]*0.2:
				goals[i] = slot.via
			else:
				slot.via = Vector2.INF
				goals[i] = dest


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
			var limit: int = ally.allowance
			if ally.has("cells"):
				var slot: Dictionary = ally.cells[j-ally.start]
				limit = slot.limit
				if ids[root]!=ids[j] or ally.cells[root-ally.start].zone!=slot.zone: continue
			if next_depth>limit or ally.enemy.has(ids[i]): continue
			if not ally.enemy.has(enemy) or ally.enemy.has(ids[root]): continue
			var reach := (radius[i]+radius[j])*1.16
			if ally.has("cells"): reach = maxf(reach,ally.pitch*1.001)
			if p[i].distance_squared_to(p[j])>reach*reach: continue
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

# Movement slowdown depends on the opening alone. The later melee ruling
# can also account for a formation bringing its front into the fight.
static func _defender(a: Types.Mover, b: Types.Mover, direct: Dictionary) -> Types.Mover:
	if a.charge==b.id or b.charge==a.id:
		if a.charge==b.id and b.charge==a.id: return null
		return b if a.charge==b.id else a
	if Geometry.is_square(a.u) or Geometry.is_square(b.u): return null
	var a_front: bool = direct[a.id][0]>0
	var b_front: bool = direct[b.id][0]>0
	if a_front==b_front: return null
	# A stationary line beside a departing unit did not run it down.
	var attacker := a if a_front else b
	if attacker.moved_fwd<=0.0: return null
	return b if a_front else a


func _opening(m: Types.Mover, foe: Types.Mover) -> Dictionary:
	var g: Dictionary = groups[m.id]
	var toward := m.pos.direction_to(foe.pos)
	# An order alone is insufficient. Require a forward approach, including
	# ordinary marches into contact, and exclude already touching formations.
	var advancing: bool = history.size()>1 and not m.rout and not g.has("cells") and (
		g.drive.dot(toward)>0.5 and g.drive.dot(Vector2.RIGHT.rotated(m.rot))>0.5)
	var before: float = history[-1][m.id].momentum if not history.is_empty() and history[-1].has(m.id) else g.momentum
	var start := Impact.opening(before,m.u.get("charge_bonus",0.0),advancing)
	# Freeze the wedge's approach before its point separates the files.
	# Its line of travel must cross the defender's actual front span.
	if advancing and Geometry.is_wedge(m.u):
		var axis := Geometry.fwd(foe.rot)
		var closing: float = -g.drive.dot(axis)
		var offset := m.pos-foe.pos
		if closing>=cos(PI/4) and offset.dot(axis)>0:
			var to_front := (offset.dot(axis)-foe.d*0.5)/closing
			var crossing: Vector2 = offset+g.drive*to_front
			if absf(axis.cross(crossing))<=foe.w*0.5:
				start.frontal_entry = true
		# A wedge tip can pass between files before contact lasts long
		# enough to count. Record a side entry only if its path crosses
		# the side face within the defender's depth, away from the corners.
		var side := Geometry.side(foe.rot)
		var lateral: float = g.drive.dot(side)
		var across := offset.dot(side)
		if absf(lateral)>cos(PI/4) and absf(across)>foe.w*0.5 and across*lateral<0:
			var to_side := (signf(across)*foe.w*0.5-across)/lateral
			if absf(axis.dot(offset+g.drive*to_side))<foe.d*0.5:
				start.flank_entry = true
	return start


# A wedge tip can touch the inside edges of two files. Count each
# connected file once. Only direct contacts can recruit neighbours.
func _reception_files(files: Dictionary, near: Array, axis: Vector2) -> Dictionary:
	var local := {}
	for i: int in files:
		if axis.dot(p[files[i]]-p[i])<=0: continue
		local[i] = true
		var adjacent := [-1,-1]
		var best := [INF,INF]
		for j: int in near[i]:
			if ids[i]!=ids[j]: continue
			var link := p[j]-p[i]
			var span := radius[i]+radius[j]
			var across := axis.cross(link)
			if absf(across)<0.75*span or absf(axis.dot(link))>0.7*span: continue
			var distance := link.length_squared()
			if distance>span*span*1.65*1.65: continue
			var side := 0 if across<0 else 1
			if distance<best[side] or (distance==best[side] and j<adjacent[side]):
				best[side] = distance
				adjacent[side] = j
		for j in adjacent:
			if j>=0: local[j] = true
	return local


# Freeze reception on the first touching tick, before dwell or penetration.
func _receive_charge(ctx: Types.MoveCtx, opening: Dictionary, files: Dictionary, near: Array):
	var first: int = files.keys()[0]
	var defender: Types.Mover = ctx.by_id[ids[first]]
	var attacker: Types.Mover = ctx.by_id[ids[files[first]]]
	var body: Dictionary = groups[defender.id]
	var alignment: float = -groups[attacker.id].drive.dot(body.forward)
	if alignment<cos(PI/4) or body.loose or body.fill<=0: return
	var local := _reception_files(files,near,body.forward)
	var support := 0.0
	for i: int in local:
		var depth := int(_file_support(i,body.forward,near,true))
		support += Impact.DEPTH_SCALE[depth]
	if support<=0: return
	var integrity := Impact.integrity(p,local_slot,body,defender.rot)
	var readiness: float = alignment*body.fill*(integrity/100.0)*support/local.size()
	var anti: float = defender.u.get("anti_cavalry",0.0) if attacker.u.branch=="cavalry" else 0.0
	Impact.receive(opening[attacker.id],body.brace,anti,readiness)
	opening[attacker.id].reception_files = local.size()


func capture(ctx: Types.MoveCtx, pairs: Array, near: Array = []):
	var frame := {}
	var table := {}
	var nearest := {}
	var updated := {}
	var touching := {}
	var receiving := {}
	for pair: Vector2i in pairs:
		var i := pair.x
		var j := pair.y
		var dist := p[i].distance_to(p[j])
		if dist>(radius[i]+radius[j])*1.16: continue
		# Save the first touch even when the dwell check delays the ruling.
		var pair_id := Movement._pair_key(ids[i],ids[j])
		if not fights.has(pair_id) and not touching.has(pair_id):
			if pending_impacts.has(pair_id):
				touching[pair_id] = pending_impacts[pair_id]
			else:
				var left: Types.Mover = ctx.by_id[ids[i]]
				var right: Types.Mover = ctx.by_id[ids[j]]
				touching[pair_id] = {left.id:_opening(left,right),right.id:_opening(right,left)}
				for id in [left.id,right.id]:
					var other := right.id if id==left.id else left.id
					if groups[id].get("brace",0.0)>0 and groups[id].march<0.001 and touching[pair_id][other].impact>0:
						receiving[pair_id] = {"id":id,"files":{}}
						break
		if receiving.has(pair_id):
			var record: Dictionary = receiving[pair_id]
			var front := i if record.id==ids[i] else j
			var enemy := i+j-front
			var previous: int = record.files.get(front,-1)
			if previous<0 or dist<p[front].distance_to(p[previous]) or (dist==p[front].distance_to(p[previous]) and enemy<previous):
				record.files[front] = enemy
		if not age.has(pair):
			_breach_drag(ctx,i,j)
			_breach_drag(ctx,j,i)
		updated[pair] = age.get(pair,0)+1
		if updated[pair]<DWELL:
			var pressure := maxf(_impact(i,j,near),_impact(j,i,near))
			# Use the same speed bands as _impact. Slow shoves still need
			# sustained contact to count as melee.
			var a: Dictionary = groups[ids[i]]
			var b: Dictionary = groups[ids[j]]
			var gap := p[j]-p[i]
			var exposure := 0.0
			if a.drive.dot(gap)>0: exposure = _exposure(a,b)*smoothstep(0.5,2.0,a.march/b.r)
			if b.drive.dot(gap)<0: exposure = maxf(exposure,_exposure(b,a)*smoothstep(0.5,2.0,b.march/a.r))
			updated[pair] += maxf(pressure,exposure)*10.0
			if updated[pair]<DWELL: continue
		for k in [i,j]:
			var other: int = i+j-k
			# Use a stable soldier index to break equidistant contact ties.
			var best := p[k].distance_to(p[nearest[k]]) if nearest.has(k) else INF
			if dist<best or (dist==best and other<nearest[k]):
				nearest[k] = other
	for key in receiving:
		_receive_charge(ctx,touching[key],receiving[key].files,near)
	age = updated
	pending_impacts = touching
	var has_contacts := not nearest.is_empty()
	var roots := PackedInt32Array()
	var depths := PackedInt32Array()
	if has_contacts:
		roots.resize(p.size())
		depths = fighting_depths(nearest,near,roots)
	if participation.enabled: participation.capture(nearest,near,ids,groups,p,radius)
	for m: Types.Mover in ctx.movers:
		var g: Dictionary = groups[m.id]
		g.in_contact = false
		g.contact_target = -1
		if ctx.tick-g.get("curl_last",-100)>DWELL: g.erase("curl_enemy")
		var sides := PackedInt32Array()
		var counts := [0,0,0,0]
		var g_depths := PackedInt32Array()
		if not has_contacts:
			sides.resize(g.n)
			sides.fill(-1)
			g_depths.resize(g.n)
		else:
			for i in range(g.start,g.start+g.n):
				if g.has("cells") and g.cells[i-g.start].limit==0: depths[i] = 0
				if depths[i]==0:
					sides.append(-1)
					continue
				if depths[i]==1: g.in_contact = true
				var root := roots[i]
				var j: int = nearest[root]
				if depths[i]==1 and (g.contact_target<0 or ids[j]==m.charge):
					g.contact_target = ids[j]
				if depths[i]==1 and m.u.get("snap",false) and absf(local_slot[i].y)<=m.w/6.0:
					if not g.has("curl_enemy"):
						g.curl_enemy = ids[j]
						g.curl_start = ctx.tick
					if g.curl_enemy==ids[j]: g.curl_last = ctx.tick
				var side := 0 if g.has("cells") else face(m.rot,p[j]-p[root])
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
		if split_events.has(m.id) and g.has("cut") and g.cut.age>=Splinters.CUT_SECONDS:
			frame[m.id].physical = Fragments.cut_frame(g,frame[m.id].p,split_events[m.id][0])
		elif g.has("physical"): frame[m.id].physical = g.physical
		if g.get("rally",false):
			frame[m.id].rally = "Reforming"
			frame[m.id].anchor = g.anchor
		elif g.has("rally_result"): frame[m.id].rally = g.rally_result
		if g.has("angles") and not m.rout: frame[m.id].angles = assigned_angles(g)
	for key in table:
		var hit: Dictionary = table[key]
		if not fights.has(key):
			var a: Types.Mover = ctx.by_id[hit.a]
			var b: Types.Mover = ctx.by_id[hit.b]
			var defender := _defender(a,b,hit.direct)
			if defender != null and not defender.done and not defender.halted:
				# capture runs after movement. Start on the following tick,
				# once per engagement, independent of the number of soldiers.
				var attacker := b if defender==a else a
				var sides: Array = hit.direct[defender.id]
				var flank: bool = sides[1]+sides[2]>0 and sides[1]+sides[2]>=maxi(sides[0],sides[3])
				if flank:
					groups[defender.id].flank_until = ctx.tick+1+roundi(FLANK_SECONDS/Movement.DT)
				else:
					groups[defender.id].slow_until = ctx.tick+1+roundi(CONTACT_SECONDS/Movement.DT)
				if attacker.charge==defender.id:
					Movement.Charge.begin_chase(ctx,attacker,defender)
			fights[key] = {"count":0,"start_a":a.pos,"start_b":b.pos,"axis":a.pos.direction_to(b.pos),"through":false,"push":0.0,"opening":hit.direct.duplicate(true)}
			fights[key].impact = pending_impacts[key]
			pending_impacts.erase(key)
		var e: Dictionary = fights[key]
		if not e.has("exposed"): e.exposed = {}
		for id in [hit.a,hit.b]:
			if groups[id].loose: e.exposed[id] = true
		if hit.count>e.count:
			e.merge(hit,true)
			e.time = history.size()*Movement.DT
			e.contact = {}
			var integrity := {}
			for id in [hit.a,hit.b]:
				integrity[id] = Impact.integrity(p,local_slot,groups[id],ctx.by_id[id].rot)
			for id in [hit.a,hit.b]:
				var other: int = hit.b if id==hit.a else hit.a
				e.contact[id] = Impact.report(e.impact[id],e.impact[other],integrity[id],
						hit.rows[id],integrity[other],not participation.enabled)
				# Only inspect idle files at peak contact. Fighting ranks
				# alone cannot establish an unbroken physical support chain.
				var body: Dictionary = groups[id]
				if body.power<=0 or body.march>=0.001 or body.brace<=0 or body.fill<=0 or groups[other].march>=0.001: continue
				for i in range(body.start,body.start+body.n):
					if not nearest.has(i) or ids[nearest[i]]!=other: continue
					if _file_support(i,p[i].direction_to(p[nearest[i]]),near)>0:
						e.contact[id].brace_ready = true
						break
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
		# A wedge may still have its tail fighting on the entry side.
		# Remember which wedge passed the defending centre, independently
		# of full clearance, without changing the physical breakthrough flag.
		var separation := (b.pos-a.pos).dot(axis)
		if separation<0.0 and not e.has("piercer") and not e.through and (Geometry.is_wedge(a.u) or Geometry.is_wedge(b.u)):
			for rider: Types.Mover in [a,b]:
				if not Geometry.is_wedge(rider.u) or not e.impact[rider.id].advancing: continue
				var defender := b if rider==a else a
				var direction := axis if rider==a else -axis
				var past := 0
				for point in frame[rider.id].p:
					if (point-defender.pos).dot(direction)>0: past += 1
				if past*2>groups[rider.id].n:
					e.piercer = rider.id
					break
		if separation<-0.5*(a.d+b.d):
			# Confirm the crossing with individual positions, even for scattered ranks.
			var crossed_a := 0
			var crossed_b := 0
			for point in frame[a.id].p:
				if (point-b.pos).dot(axis)>b.d*0.5: crossed_a += 1
			for point in frame[b.id].p:
				if (point-a.pos).dot(axis)<-a.d*0.5: crossed_b += 1
			if crossed_a*2>=groups[a.id].n and crossed_b*2>=groups[b.id].n:
				e.through = true
	if ctx.wd.spot_mu>0:
		var poses := {}
		for m: Types.Mover in ctx.movers:
			var roofs: Variant = null
			if m.u.has("garrison"):
				# Retain one occupied point per roof, independent of later roster edits.
				var occupied := {}
				for i in mini(m.u.soldiers,m.u.garrison.cells.size()):
					var slot: Dictionary = m.u.garrison.cells[i]
					if slot.zone>=0 and not occupied.has(slot.zone):
						occupied[slot.zone] = {"zone":slot.zone,"p":slot.p}
				roofs = {"cells":occupied.values()}
			poses[m.id] = [m.pos,m.rot,roofs]
		sight_samples.append(poses)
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
		var mutual: bool = ((ca[0]>0)==(cb[0]>0)) or Geometry.is_square(a) or Geometry.is_square(b)
		# A side-on wedge may be credited with no front contacts while
		# the files either side of its tip show front and rear contacts.
		# Resolve the attacker before testing the actual defender's reply.
		var side_entry := false
		if not mutual and not Defs.is_routing(a) and not Defs.is_routing(b):
			var entrant: Dictionary = e.impact[e.a if reverse else e.b]
			var other: Dictionary = e.impact[e.b if reverse else e.a]
			if entrant.get("flank_entry",false) and not other.advancing:
				reverse = not reverse
				side_entry = true
		var target := ca if reverse else cb
		# A corner can touch first during a wheel. Count the target's own
		# fighting ranks at peak contact, excluding separate allied supports.
		var peak: Array = e.rows[e.a if reverse else e.b]
		var reply: bool = not mutual and peak[0]>0 and peak[0]>=peak[1]+peak[2]+peak[3]
		# Preserve a one-sided pass through the flank when the wedge's
		# front was already clear at peak contact. Correct only who struck.
		if side_entry and e.through and e.rows[e.b if reverse else e.a][0]==0:
			reply = false
		mutual = mutual or reply
		var kind := "front" if mutual else ("rear" if not side_entry and target[3]>target[1]+target[2] else "flank")
		# A wedge can split a file before dwell. Its first sustained contacts
		# then point sideways even though this pair received a frontal charge.
		# Entry direction is independent of a paid Brace or a later shove.
		var received := false
		if kind=="flank" and not Defs.is_routing(a) and not Defs.is_routing(b):
			for attacker in [e.a,e.b]:
				var start: Dictionary = e.impact[attacker]
				if start.get("frontal_entry",false) or start.get("reception_files",0)>0:
					received = true
					reverse = attacker==e.b
					mutual = true
					kind = "front"
					break
		# A rear opening becomes contested only with penetration and a
		# majority of the defender's own fighters engaged beyond the rear.
		var pierced: bool = e.get("piercer",-1)==(e.b if reverse else e.a) and peak[1]>0 and peak[2]>0
		var contested: bool = ((e.through or pierced) and kind=="rear" and not Defs.is_routing(a if reverse else b)
				and peak[0]+peak[1]+peak[2]>peak[3])
		if contested:
			mutual = true
			kind = "front"
		var fight := Melee._engagement(wd,b if reverse else a,a if reverse else b,mutual,kind)
		if received: fight["reception_reply"] = true
		if contested: fight["breakthrough_reply"] = true
		if reply: fight["front_reply"] = true
		fight["ranks"] = e.rows
		fight["contact"] = e.contact.duplicate(true)
		for id in [e.a,e.b]:
			var data: Dictionary = fight.contact[id]
			data.braced = e.impact[id].get("braced",false)
			if data.braced: data.file_support = e.impact[id].file_support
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
	var saved := groups.duplicate(true)
	# TurnResolution restores the active rush against the copied mover steps.
	return {"groups":saved,"slots":local_slot.duplicate(),"radius":radius.duplicate(),"cell":cell,"p":p.duplicate(),"shove":shove.duplicate(),"age":age.duplicate(),"history":history.size(),
		"identity":participation.identity.duplicate(),
		"pending_impacts":pending_impacts.duplicate(true),"fights":fights.duplicate(true),"settle":settle,"dead":dead.duplicate()}

func restore(data: Dictionary):
	split_events.clear()
	groups = data.groups.duplicate(true)
	local_slot = data.slots.duplicate()
	radius = data.radius.duplicate()
	cell = data.cell
	p = data.p.duplicate()
	shove = data.shove.duplicate()
	age = data.age.duplicate()
	pending_impacts = data.pending_impacts.duplicate(true)
	fights = data.fights.duplicate(true)
	settle = data.settle
	dead = data.dead.duplicate()
	history.resize(data.history)
	if participation.enabled:
		participation.frames.resize(data.history)
		participation.identity = data.identity.duplicate()
	if not sight_samples.is_empty(): sight_samples.resize(data.history)
