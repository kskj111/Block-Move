extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Commanders = preload("res://scripts/core/commanders.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const Planner = preload("res://scripts/simulation/route_planner.gd")
const Visibility = preload("res://scripts/simulation/visibility.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const Frontage = preload("frontage.gd")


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


static func reservations(wd: Types.World, state: Dictionary, orders: Dictionary, team: String, target: int) -> Dictionary:
	var ids := []
	for id in orders:
		if orders[id].get("charge")==target and eligible(state,id,target) and state.units[id].team==team:
			ids.append(id)
	return Frontage.allocate(wd,state.units,ids,target)


# Reconsider openings on a change of participants or occupied frontage.
# Use live poses, not the last board update. Keep soldiers already fighting
# on their side of the target and never use a concealed enemy's new pose.
static func update_frontage(ctx: Types.MoveCtx, initial := false) -> void:
	var groups := {}
	for m: Types.Mover in ctx.movers:
		if m.charge<0 or m.u.role=="commander" or m.rout or m.halted or Defs.is_routing(m.u): continue
		if not ctx.by_id.has(m.charge): continue
		var key := "%s:%d" % [m.team,m.charge]
		if not groups.has(key): groups[key] = []
		groups[key].append(m)
	for key in groups:
		var participants: Array = groups[key]
		var lead: Types.Mover = participants[0]
		var target: Types.Mover = ctx.by_id[lead.charge]
		if not _visible(ctx,lead,target): continue
		var signature := [target.w,target.d]
		var free := []
		var nearby := []
		for other: Types.Mover in ctx.movers:
			if not Types.friends(ctx.wd,lead,other) or other.rout or Defs.is_routing(other.u): continue
			var charging: bool = other.team==lead.team and other.charge==target.id and other.u.role!="commander" and not other.halted
			var close := other.pos.distance_to(target.pos)<=other.rad+target.rad+ctx.wd.ppm and Geometry.obb_overlap(
				target.pos,target.rot,target.w+ctx.wd.ppm,target.d+ctx.wd.ppm,other.pos,other.rot,other.w,other.d)
			if not charging and not close: continue
			nearby.append(other)
			if charging:
				signature.append([other.id,other.w,other.d])
				if other.budget>0 and (not other.done or other.waiting_route) and not (ctx.ranks and ctx.ranks.groups[other.id].get("in_contact",false)):
					free.append(other.id)
			else:
				var local := (other.pos-target.pos).rotated(-target.rot)
				signature.append([other.id,"occupied",Vector2i((local/maxf(ctx.wd.ppm,other.w*0.5)).round())])
		if ctx.frontage_state.get(key)==signature: continue
		ctx.frontage_state[key] = signature
		if initial or free.is_empty(): continue
		var poses := {}
		nearby.append(target)
		for unit: Types.Mover in nearby:
			var pose := unit.u.duplicate(false)
			pose.pos = unit.pos
			pose.rot = unit.rot
			poses[unit.id] = pose
		var lanes := Frontage.allocate(ctx.wd,poses,free,target.id)
		for id in free:
			var mover: Types.Mover = ctx.by_id[id]
			var lane: Dictionary = lanes.get(id,{})
			if mover.frontage==lane: continue
			mover.frontage = lane
			mover.charge_goal = Vector2.INF
			mover.planned_step = -1
			mover.via = []
			mover.si = 0
			mover.stage = 0
			refresh(ctx,mover)


static func assign(ctx: Types.MoveCtx, m: Types.Mover, state: Dictionary, id: Variant, lanes := {}) -> void:
	m.charge = -1
	m.frontage = lanes.get(m.id,{})
	m.joined = false
	m.charge_goal = Vector2.INF
	m.route_blocks = []
	m.planned_step = -1
	m.partial_route = false
	m.waiting_route = false
	m.via = []
	# Attach orders share the moving-target planner and its normal costs.
	var joining: bool = id is int and ctx.orders.get(m.id,{}).get("attach")==id and Commanders.eligible(state,m.id,id)
	if id is int and (joining or eligible(state,m.id,id)) and ctx.by_id.has(id) and not m.rout:
		m.charge = id
		m.steps = []
		m.done = false
		refresh(ctx, m)
	elif not m.rout and avoids_units(m):
		m.route_blocks = _live_blocks(ctx, m)


static func _avoid(u: Dictionary, friendly: bool) -> bool:
	return u.get("avoid_friendly" if friendly else "avoid_enemy", false)


# Use the same footprint description for the filtered client board and live
# movers. Never read another player's planned route to anticipate movement.
static func preview(wd: Types.World, m: Types.Mover, target: int, units: Dictionary) -> Array:
	var u: Dictionary = units[target]
	return Frontage.path(wd,m,u.pos,u.rot,Geometry.span(u)*wd.ppm,preview_blocks(wd,m,units,target))


static func preview_blocks(wd: Types.World, m: Types.Mover, units: Dictionary, target := -1) -> Array:
	var blocks := []
	if not avoids_units(m):
		return blocks
	var body: Array = wd.weld_by_unit.get(m.id, [])
	for id: int in units:
		if id == m.id or id == target or id in body:
			continue
		var other: Dictionary = units[id]
		var friendly := Defs.allied(wd.allies,m.team,other.team)
		if friendly and (other.get("yield_allies",false) or (target>=0 and Defs.is_routing(other))): continue
		if not m.rushing() and not _avoid(m.u, friendly):
			continue
		var size := Geometry.span(other) * wd.ppm
		blocks.append([other["pos"], other["rot"], size.x, size.y, Geometry.is_wedge(other)])
	return blocks


static func avoids_units(m: Types.Mover) -> bool:
	return m.rushing() or _avoid(m.u, true) or _avoid(m.u, false)


static func _live_blocks(ctx: Types.MoveCtx, m: Types.Mover, finishing_rush := false) -> Array:
	var blocks := []
	if not finishing_rush and not avoids_units(m):
		return blocks
	var body: Array = ctx.wd.weld_by_unit.get(m.id, [])
	for other: Types.Mover in ctx.movers:
		if other == m or other.id == m.charge or other.id in body:
			continue
		var friendly := Types.friends(ctx.wd, m, other)
		if friendly and (other.u.get("yield_allies",false) or (m.charge>=0 and Defs.is_routing(other.u))): continue
		if not finishing_rush and not m.rushing() and not _avoid(m.u, friendly): continue
		if not friendly and not _visible(ctx, m, other):
			continue
		blocks.append([other.pos, other.rot, other.w, other.d, Geometry.is_wedge(other.u)])
	return blocks


# Replan from the current pose without refunding the cost of previous legs.
# The last visible destination remains fixed while the enemy is concealed.
static func refresh(ctx: Types.MoveCtx, m: Types.Mover) -> void:
	if m.charge < 0:
		var current := _live_blocks(ctx, m)
		if current != m.route_blocks:
			m.route_blocks = current
			m.planned_step = -1
			if m.waiting_route:
				m.done = false
				m.waiting_route = false
			if m.stage != 2 or m.partial_route:
				m.stage = 0
			m.partial_route = false
		return
	var target: Types.Mover = ctx.by_id.get(m.charge)
	var joining: bool = m.u.role=="commander"
	if target == null or Types.friends(ctx.wd,m,target)!=joining or m.budget<=0 or (joining and Defs.is_routing(target.u)):
		m.done = true
		m.charge = -1
		return
	if not joining and not _visible(ctx,m,target):
		if not m.charge_goal.is_finite(): m.done = true
		return
	# Once committed to the last inward leg, keep the line facing into
	# contact while the defender is being jostled by the other attackers.
	if m.frontage.has("normal") and m.si>0 and m.si==m.steps.size()-1:
		var inward: Vector2 = -m.frontage.normal.rotated(target.rot)
		var drift: Vector2 = target.pos+m.frontage.goal.rotated(target.rot)-m.charge_goal
		if drift.length()<m.w*0.4 and Geometry.fwd(m.rot).dot(inward)>0.95:
			return
	var goal := target.pos
	if m.frontage.has("goal"): goal += m.frontage.goal.rotated(target.rot)
	var blocks := _live_blocks(ctx, m)
	if m.charge_goal.is_finite() and m.charge_goal.distance_to(goal) < (0.005 if joining else 0.5) and blocks == m.route_blocks:
		return
	m.route_blocks = blocks
	m.charge_goal = goal
	m.steps = Frontage.path(ctx.wd,m,target.pos,target.rot,Vector2(target.w,target.d),blocks)
	m.si = 0
	m.stage = 0
	m.done = m.steps.is_empty()
	m.waiting_route = m.done


# Compatibility entry point for terrain-only callers.
static func route(wd: Types.World, m: Types.Mover, goal: Vector2) -> Array:
	return Planner.route(wd, m, goal)
