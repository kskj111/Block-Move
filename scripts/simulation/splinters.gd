extends RefCounted

const Defs = preload("../defs.gd")
const F = preload("fragments.gd")
const Formation = preload("formation.gd")
const Movement = preload("movement.gd")
const Types = preload("sim_types.gd")
const MIN_SOLDIERS := 5
const MIN_SHARE := 0.15
const MIN_GAP := 3.0
const SECONDS := 3.0
const LIMIT := 4
const LINEAGE := ["is_splinter","original_unit_id","splinter_group_id","splinter_index","original_shape"]

static func detach(u: Dictionary):
	for key in LINEAGE: u.erase(key)

static func valid_lineage(u: Dictionary) -> bool:
	if u.get("is_splinter")!=true: return false
	if not u.get("splinter_index") is int or u.splinter_index<0 or u.splinter_index>=LIMIT: return false
	if not u.get("splinter_group_id") is int or not u.get("original_unit_id") is int or u.get("splinter_group_id")!=u.original_unit_id: return false
	if not u.get("original_shape") is Dictionary: return false
	var shape: Dictionary = u.original_shape
	if not shape.get("name") is String or shape.get("formation") not in ["line","square","wedge"]: return false
	if not shape.get("rank_depth") is int or not shape.rank_depth in range(121) or not shape.get("soldiers") is int or not shape.soldiers in range(1,121): return false
	for key in ["w","d"]:
		if not Defs.num_valid(shape.get(key)) or shape[key]<=0: return false
	return true

static func family(u: Dictionary) -> int:
	return u.get("splinter_group_id",u.id)

static func related(a: Dictionary,b: Dictionary) -> bool:
	return a.team==b.team and family(a)==family(b) and a.get("is_splinter",false) and b.get("is_splinter",false)

static func eligible(u: Dictionary) -> bool:
	return not Defs.is_routing(u) and u.role!="commander" and not u.has("garrison")

# Track each component separately, even when another split is already confirmed.
static func observe(ctx,m,g: Dictionary,elapsed := F.INTERVAL) -> Array:
	if not g.has("physical"):
		g.erase("carried_pairs")
		return []
	var previous: Dictionary = g.physical.get("separation",{})
	var carried: Dictionary = g.get("carried_pairs",{})
	g.carried_pairs = {}
	g.physical.separation = {}
	if not eligible(m.u) or m.rout or ctx.wd.weld_by_unit.has(m.id): return []
	var count := 1
	var result := []
	var main: Dictionary = g.parts[g.physical.main]
	var survivors: int = g.n
	if m.u.has("splinter_group_id"):
		for other in ctx.movers:
			if other!=m and related(m.u,other.u):
				count += 1
				survivors += ctx.ranks.groups[other.id].n
	if count>=LIMIT: return []
	var minimum := maxi(MIN_SOLDIERS,ceili(survivors*MIN_SHARE))
	if main.members.size()<minimum: return []
	# Contact takes several solver ticks to establish. Track candidates
	# from the outset, but only apply the combined share during melee.
	if g.n-main.members.size()<minimum: return []
	for id in g.parts:
		var part: Dictionary = g.parts[id]
		if id==g.physical.main or part.members.size()<MIN_SOLDIERS: continue
		# Disconnected bodies are measured centre to centre. A trailing
		# file on the edge should not postpone a split of the entire body.
		if main.center.distance_to(part.center)<MIN_GAP*g.physical.gap: continue
		# A change of majority does not reconnect two separated bodies.
		var pair := Vector2i(mini(id,g.physical.main),maxi(id,g.physical.main))
		if elapsed==0.0 or carried.has(pair): g.carried_pairs[pair] = true
		var age := minf(SECONDS,previous.get(pair,-elapsed)+elapsed)
		g.physical.separation[pair] = age
		if not part.ready: continue
		# In melee the fragment's own continuous disconnection age includes
		# time spent cut off before the current turn or saved battle.
		if age<SECONDS or part.members.size()<minimum:
			if not g.get("in_contact",false): continue
			# Only carry credit from a body already detached on entry.
			# Fresh breaks must sustain the full gap during this move.
			if age<SECONDS and not g.carried_pairs.has(pair): continue
			var confirmed := 0
			for i in part.members:
				if g.physical.ages[i]>=SECONDS: confirmed += 1
			if confirmed<MIN_SOLDIERS: continue
		result.append(part.members)
	result.sort_custom(func(a,b): return a.size()>b.size())
	return result.slice(0,LIMIT-count)

# A sustained enemy line between two substantial wings can cut the unit
# sooner than a marching separation. This second graph never steers movement.
const CUT_SECONDS := 1.0
const CUT_ENEMIES := 3

static func combat_cut(ctx, m, g: Dictionary, points: PackedVector2Array, near: Array) -> Array:
	var previous: Dictionary = g.get("cut",{})
	g.erase("cut")
	if not g.get("in_contact",false) or g.n<2*MIN_SOLDIERS or m.rout or not eligible(m.u) or ctx.wd.weld_by_unit.has(m.id): return []
	var minimum := maxi(MIN_SOLDIERS,ceili(g.n*F.SEPARATED))
	if m.u.has("splinter_group_id"):
		var count := 1
		var survivors: int = g.n
		for other in ctx.movers:
			if other!=m and related(m.u,other.u):
				count += 1
				survivors += ctx.ranks.groups[other.id].n
		if count>=LIMIT: return []
		minimum = maxi(minimum,ceili(survivors*MIN_SHARE))
	var ranks = ctx.ranks
	var blockers := {}
	var enemies := {}
	for k in g.n:
		var i: int = g.start+k
		for j: int in near[i]:
			if not g.enemy.has(ranks.ids[j]): continue
			var pos: Vector2 = ranks.p[j]
			if points[k].distance_to(pos)>1.65*(ranks.radius[i]+ranks.radius[j]): continue
			if not blockers.has(k): blockers[k] = []
			blockers[k].append(Vector3(pos.x,pos.y,ranks.radius[j]))
			enemies[ranks.ids[j]] = true
	if enemies.is_empty(): return []
	var gap := F.spacing(g)
	var wings := []
	for part in F.components(points,gap,PackedInt32Array(),null,blockers):
		if part.size()>=minimum: wings.append(part)
	if wings.size()!=2 or wings[0].size()+wings[1].size()<g.n*0.85: return []
	var centers := [Vector2.ZERO,Vector2.ZERO]
	for side in 2:
		for k in wings[side]: centers[side] += points[k]
		centers[side] /= wings[side].size()
	var axis: Vector2 = centers[1]-centers[0]
	if axis.length()<MIN_GAP*gap: return []
	var middle: Vector2 = (centers[0]+centers[1])*0.5
	# Look inside the contacting formation too. Its central files can be
	# beyond the neighbour radius once the defenders have been driven apart.
	if not holds_gap(ranks,enemies,middle,axis,gap): return []
	# Membership can change at the edges or the larger wing can switch.
	var labels := PackedInt32Array()
	labels.resize(g.n)
	var same := 0
	var swapped := 0
	for side in 2:
		for k in wings[side]:
			labels[k] = side+1
			if previous.is_empty() or previous.labels.size()!=g.n: continue
			if previous.labels[k]==side+1: same += 1
			elif previous.labels[k]!=0: swapped += 1
	var age: float = previous.age+F.INTERVAL if maxi(same,swapped)>=g.n*0.75 else 0.0
	g.cut = {"labels":labels,"age":age}
	if age<CUT_SECONDS: return []
	return [wings[1] if wings[0].size()>=wings[1].size() else wings[0]]

static func holds_gap(ranks, enemies: Dictionary, middle: Vector2, axis: Vector2, gap: float) -> bool:
	# A thin file can poke through an otherwise intact front. Require
	# a band at least three soldiers across, measured from center to center.
	var half_length := axis.length()*0.25
	var direction := axis.normalized()
	for uid in enemies:
		var group: Dictionary = ranks.groups[uid]
		var low := INF
		var high := -INF
		var count := 0
		for j in range(group.start,group.start+group.n):
			var delta: Vector2 = ranks.p[j]-middle
			var along := delta.dot(direction)
			if absf(along)>half_length or absf(delta.cross(direction))>gap*0.75: continue
			low = minf(low,along)
			high = maxf(high,along)
			count += 1
		if count>=CUT_ENEMIES and high-low>=group.r*2.0*(CUT_ENEMIES-1): return true
	return false

static func resize(u: Dictionary,n: int,ppm: float):
	var old := Formation.layout(u,ppm)
	var ratio := sqrt(float(n)/u.soldiers)
	u.soldiers = n
	u.w *= ratio
	u.d *= ratio
	var scale: float = old.base_pitch/Formation.layout(u,ppm).base_pitch
	u.w *= scale
	u.d *= scale

# If only one daughter is still fighting a given enemy, the existing
# engagement belongs to it. Do not award a second hit for the same clash.
static func transfer_contacts(ranks,uid: int,start: int,end: int):
	var contacts := {}
	for pair in ranks.age:
		if ranks.age[pair]<ranks.DWELL: continue
		for i in [pair.x,pair.y]:
			if i<start or i>=end: continue
			var id: int = ranks.ids[i]
			var enemy: int = ranks.ids[pair.x+pair.y-i]
			if not contacts.has(enemy): contacts[enemy] = {}
			contacts[enemy][id] = true
			ranks.groups[id].contact_target = enemy
	for enemy in contacts:
		if contacts[enemy].size()!=1 or contacts[enemy].has(uid): continue
		var id: int = contacts[enemy].keys()[0]
		var key := Movement._pair_key(uid,enemy)
		if not ranks.fights.has(key): continue
		var hit: Dictionary = ranks.fights[key]
		ranks.fights.erase(key)
		for field in ["a","b","pushed"]:
			if hit.get(field)==uid: hit[field] = id
		for field in ["opening","rows","direct","exposed","impact","contact"]:
			if hit.get(field,{}).has(uid):
				hit[field][id] = hit[field][uid]
				hit[field].erase(uid)
		# capture() stores pairs in ascending ID order.
		if hit.a>hit.b:
			var old: int = hit.a
			hit.a = hit.b
			hit.b = old
			var origin: Vector2 = hit.start_a
			hit.start_a = hit.start_b
			hit.start_b = origin
			hit.axis = -hit.axis
		ranks.fights[Movement._pair_key(id,enemy)] = hit

static func divide(state: Dictionary,ctx) -> Array:
	var ranks = ctx.ranks
	var created := []
	for uid in ranks.split_events:
		var parent: Types.Mover = ctx.by_id[uid]
		var source := parent.u.duplicate(true)
		var g: Dictionary = ranks.groups[uid]
		var available := range(g.n)
		var chunks := [available]
		var taken := {}
		for other in state.units.values():
			if related(source,other): taken[other.splinter_index] = true
		for members in ranks.split_events[uid]:
			if maxi(1,taken.size())+chunks.size()-1>=LIMIT: break
			chunks.append(members)
			for k in members: available.erase(k)
		if chunks.size()==1: continue
		var cursor: int = g.start
		var points: PackedVector2Array = ranks.p.slice(cursor,cursor+g.n)
		var impulses: PackedVector2Array = ranks.shove.slice(cursor,cursor+g.n)
		var row: Dictionary = ranks.history[-1][uid]
		var remap := {}
		var losses: int = source.casualties
		var base: Dictionary = source.get("original_shape",{"w":source.w,"d":source.d,"formation":source.formation,"rank_depth":source.get("rank_depth",0),"name":source.name,"soldiers":g.n})
		var remaining := parent.steps.slice(parent.si) if parent.auto_state.is_empty() else []
		var radii: PackedFloat32Array = ranks.radius.slice(cursor,cursor+g.n)
		for c in chunks.size():
			var members: Array = chunks[c]
			var u := source.duplicate(true)
			var index: int = source.get("splinter_index",0)
			if c>0:
				index = 0
				while taken.has(index): index += 1
				u.id = state.next_id
				state.next_id += 1
				u.erase("commander")
				u.casualties = floori(float(source.casualties)*members.size()/g.n)
				losses -= u.casualties
				created.append(Vector2i(uid,u.id))
			taken[index] = true
			u.erase("marker_base")
			for key in ["surplus","surplus_max"]: u[key] = source[key]*members.size()/g.n
			u.merge({"original_unit_id":source.get("original_unit_id",uid),"splinter_group_id":family(source),"splinter_index":index,"is_splinter":true,"original_shape":base,"name":base.name+" "+String.chr(65+index)},true)
			resize(u,members.size(),ctx.wd.ppm)
			u.pos = Vector2.ZERO
			u.rot = parent.rot
			var start := cursor
			var frame := {"p":PackedVector2Array(),"depths":PackedInt32Array(),"sides":PackedInt32Array(),"counts":[0,0,0,0],"momentum":g.momentum,"r":g.r,"loose":true}
			for k in members:
				remap[g.start+k] = cursor
				ranks.ids[cursor] = u.id
				ranks.p[cursor] = points[k]
				ranks.shove[cursor] = impulses[k]
				ranks.radius[cursor] = radii[k]
				u.pos += points[k]/members.size()
				for field in ["p","depths","sides","angles"]:
					if row.has(field):
						if not frame.has(field): frame[field] = PackedFloat32Array()
						frame[field].append(row[field][k])
				if row.sides[k]>=0: frame.counts[row.sides[k]] += 1
				cursor += 1
			state.units[u.id] = u
			var m := Movement.make_mover(ctx.wd,u,remaining.duplicate(true))
			for key in ["budget","stam","pace","moved","moved_fwd","fired","halted","done","broke","charge","blocked"]:
				m.set(key,parent.get(key))
			if not parent.auto_state.is_empty(): m.done = true
			m.paid = parent.paid.duplicate()
			m.charge_goal = parent.charge_goal
			m.frontage = parent.frontage.duplicate(true)
			m.fired_roofs = parent.fired_roofs.duplicate()
			m.stopped_by = parent.stopped_by
			m.last_t = ctx.t
			m.frames[0] = ctx.t
			if c==0:
				ctx.movers[ctx.movers.find(parent)] = m
				for other in ctx.movers:
					if other.stopped_by==parent: other.stopped_by = m
			else:
				ctx.movers.append(m)
			ctx.by_id[u.id] = m
			var order: Dictionary = ctx.orders.get(uid,{"steps":[],"fire":{"mode":"none"}}).duplicate(true)
			order.steps = [] if m.charge>=0 else m.steps
			ctx.orders[u.id] = order
			if ctx.pending.has(uid):
				ctx.pending[u.id] = ctx.pending[uid].duplicate(true)
				state.orders[u.id] = state.orders[uid].duplicate(true)
				state.orders[u.id].received = order.duplicate(true)
			else:
				state.orders[u.id] = order.duplicate(true)
			var body := g.duplicate(true)
			body.contact_target = -1
			if body.has("engage"): body.openings = {}
			if not (1 in frame.depths):
				body.slow_until = 0
				body.flank_until = 0
			for key in ["parts","physical","cut","separation","return_path","return_speed","routes","run_world","yield_origin","applied","rally_result","angles"]:
				body.erase(key)
			body.merge(Formation.layout(u,ctx.wd.ppm),true)
			body.merge({"start":start,"n":members.size(),"assignment":range(start,cursor),"target_r":body.r,"r":g.r,"loose":true,"on_slots":false,"approach":u.pos,"lag":Vector2.ZERO,"rally":false,"dressing":false,"reforming":false,"in_contact":1 in frame.depths},true)
			ranks.groups[u.id] = body
			ranks.assign_slots(body,m.rot)
			F.sample(body,frame.p,0.0)
			if body.has("physical"): frame.physical = body.physical
			ranks.history[-1][u.id] = frame
			if not ranks.sight_samples.is_empty(): ranks.sight_samples[-1][u.id] = [m.pos,m.rot,null]
			if u.role=="missile": m.shooting_profile = ranks.volley(u,body.widths)
		state.units[uid].casualties = losses
		var ages := {}
		for pair in ranks.age:
			var a: int = remap.get(pair.x,pair.x)
			var b: int = remap.get(pair.y,pair.y)
			ages[Vector2i(mini(a,b),maxi(a,b))] = ranks.age[pair]
		ranks.age = ages
		ranks.participation.remap(remap)
		transfer_contacts(ranks,uid,g.start,cursor)
	ranks.split_events.clear()
	ranks.refresh_alliances(ctx,state)
	return created


static func target(orders: Dictionary,id: int) -> int:
	var order: Dictionary = orders.get(id,{})
	var steps: Array = order.get("steps",[])
	if steps.size()!=1 or not steps[0].has("regroup"): return -1
	var value: Variant = order.get("reform_target_id",-1)
	return value if value is int else -1

static func joining(ctx,m) -> int:
	var id := target(ctx.orders,m.id)
	if id<0 or not ctx.by_id.has(id) or target(ctx.orders,id)!=id: return -1
	var anchor: Types.Mover = ctx.by_id[id]
	if not related(m.u,anchor.u) or not eligible(anchor.u) or not eligible(m.u): return -1
	return id

static func clear_link(wd,a: Vector2,b: Vector2) -> bool:
	for wall in wd.imp:
		for k in wall.poly.size():
			if Geometry2D.segment_intersects_segment(a,b,wall.poly[k-1],wall.poly[k])!=null: return false
	return true

static func close(ctx,first: Dictionary,second: Dictionary) -> bool:
	var reach := minf(first.pitch,second.pitch)*F.RECONNECT
	for a in first.assignment:
		for b in second.assignment:
			var p: Vector2 = ctx.ranks.p[a]
			var q: Vector2 = ctx.ranks.p[b]
			if p.distance_squared_to(q)<=reach*reach and clear_link(ctx.wd,p,q): return true
	return false

# Commit only after the movement playback. No retired id can still be awaiting a ruling.
static func reunite(state: Dictionary,ctx,positions: Dictionary,reports: Array,shots: Array) -> Array:
	var merged := []
	var blocked := {}
	for shot in shots:
		blocked[shot.s] = true
		blocked[shot.t] = true
	for fight in reports:
		for id in fight.ranks: blocked[id] = true
	var ranks = ctx.ranks
	for m in ctx.movers:
		if not state.units.has(m.id) or joining(ctx,m)!=m.id or blocked.has(m.id): continue
		var anchor: Dictionary = ranks.groups[m.id]
		if anchor.in_contact or not anchor.get("family_order",false): continue
		var ids := [m.id]
		var total: int = anchor.n
		for other in ctx.movers:
			if other==m or not state.units.has(other.id) or joining(ctx,other)!=m.id or blocked.has(other.id): continue
			var g: Dictionary = ranks.groups[other.id]
			if g.in_contact or not g.get("family_order",false) or total+g.n>120: continue
			if not close(ctx,anchor,g): continue
			if other.u.has("commander") and ids.any(func(i):return state.units[i].has("commander")): continue
			ids.append(other.id)
			total += g.n
		if ids.size()<2: continue
		var keep: int = m.u.original_unit_id if m.u.original_unit_id in ids else m.id
		var u: Dictionary = state.units[keep]
		var all := true
		for unit in state.units.values():
			if related(u,unit) and unit.id not in ids: all = false
		var points := PackedVector2Array()
		var stats := {}
		var losses := 0
		var stores := Vector2.ZERO
		for id in ids:
			var part: Dictionary = state.units[id]
			points.append_array(ranks.history[-1][id].p)
			for key in ["org","morale","stamina","momentum","ammo","ammo_max"]:
				stats[key] = stats.get(key,0.0)+part[key]*part.soldiers
			losses += part.casualties
			stores += Vector2(part.surplus,part.surplus_max)
			if part.has("commander"): u.commander = part.commander
		for key in stats: u[key] = stats[key]/total
		u.casualties = losses
		u.surplus = stores.x
		u.surplus_max = stores.y
		u.erase("marker_base")
		u.pos = m.pos
		u.rot = m.rot
		if all:
			for key in ["name","w","d","rank_depth","formation","soldiers"]: u[key] = u.original_shape[key]
			detach(u)
		resize(u,total,ctx.wd.ppm)
		var shape := Formation.layout(u,ctx.wd.ppm)
		# Preserve the encounter coordinates, but assign nearby slots so
		# the next movement dresses the line without crossing whole files.
		var placement = ranks.get_script().new()
		placement.p = points
		placement.local_slot.resize(total)
		var combined := {"start":0,"n":total,"assignment":range(total),"spots":shape.spots}
		placement.assign_slots(combined,u.rot)
		var offsets := PackedVector2Array()
		for i in combined.assignment: offsets.append((points[i]-u.pos).rotated(-u.rot))
		positions[keep] = {"offsets":offsets,"slots":shape.spots,"r":shape.r,"loose":true}
		var frame: Dictionary = ranks.history[-1][keep]
		frame.p = points
		frame.loose = true
		frame.r = shape.r
		frame.rally = "Reunited"
		frame.erase("physical")
		frame.erase("angles")
		frame.depths.resize(total)
		frame.sides.resize(total)
		frame.sides.fill(-1)
		for id in ids:
			if id==keep: continue
			state.units.erase(id)
			state.orders.erase(id)
			positions.erase(id)
			ranks.history[-1].erase(id)
			ranks.groups.erase(id)
			for field in ["touched","routers","forced","fighters","fled","stopped"]:
				if state.get(field,{}).has(id):
					state[field][keep] = state[field][id]
					state[field].erase(id)
			for order in state.orders.values():
				for active: Dictionary in [order,order.get("received",{})]:
					var fire: Dictionary = active.get("fire",{})
					if fire.get("target")==id: fire.target = keep
					if id in fire.get("targets",[]):
						if keep not in fire.targets: fire.targets[fire.targets.find(id)] = keep
						else: fire.targets.erase(id)
						if fire.targets.size()<2: fire.erase("targets")
		# The packed solver is finished. Retire its old range so a later
		# casualty edit cannot truncate the reunited roster to its former size.
		ranks.groups.erase(keep)
		merged.append(keep)
	return merged

