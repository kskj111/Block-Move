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
				if (other.budget>0 or other.chasing) and (not other.done or other.waiting_route) and not (ctx.ranks and ctx.ranks.groups[other.id].get("in_contact",false)):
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
			# Only the remaining allowance can fund a newly opened lane.
			pose.move = unit.allowance()*unit.budget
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
	m.chasing = false
	m.frontage = lanes.get(m.id,{})
	m.joined = false
	m.charge_goal = Vector2.INF
	m.sight_time = -1.0
	m.sight_pos = Vector2.INF
	m.observe_since = -1.0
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
		# Before committing to an expensive wheel, sample the defender's
		# actual opening motion. Keep the normal preview until then.
		var flank_run := m.frontage.has("approach") and absf(m.frontage.normal.y)>0.9 and m.steps.size()==2 and Geometry.fwd(m.rot).dot(
				m.frontage.normal.rotated(ctx.by_id[id].rot)) < -0.9
		if not joining and ((not m.frontage.has("approach") and m.steps.size()==1) or flank_run):
			var angle := angle_difference(m.rot,m.pos.angle_to_point(m.steps[0].p if flank_run else m.charge_goal))
			if absf(angle)>deg_to_rad(8.0): m.observe_since = ctx.t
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
		if m.auto_state.has("pattern") and m.auto_state.target==other.id: continue
		if m.si<m.steps.size() and m.steps[m.si].get("assault")==other.id: continue
		if other == m or other.id == m.charge or other.id in body:
			continue
		var friendly := Types.friends(ctx.wd, m, other)
		if friendly and (other.u.get("yield_allies",false) or (m.charge>=0 and Defs.is_routing(other.u))): continue
		if not finishing_rush and not m.rushing() and not _avoid(m.u, friendly): continue
		if not friendly and not _visible(ctx, m, other):
			continue
		blocks.append([other.pos, other.rot, other.w, other.d, Geometry.is_wedge(other.u)])
	return blocks


# Only a confirmed fight with the ordered target unlocks further movement.
# A chain of charges must still end at a mover with a finite order.
static func begin_chase(ctx: Types.MoveCtx, m: Types.Mover, target: Types.Mover) -> void:
	if m.halted or m.rout or m.u.role!="melee" or m.charge!=target.id: return
	var lead := target
	while lead.chasing and ctx.by_id.has(lead.charge):
		lead = ctx.by_id[lead.charge]
		if lead==m: return
	m.chasing = true
	m.observe_since = -1.0
	m.charge_goal = Vector2.INF
	m.done = false


# Chasers may follow other chasers, but they cannot extend the turn by
# themselves. Resolve this for the whole tick before updating any routes.
static func limit_chases(movers: Array) -> void:
	var chasing := false
	for m: Types.Mover in movers:
		if m.chasing:
			chasing = true
		elif not m.done and not m.halted and not m.blocked and m.budget>0 and m.si<m.steps.size():
			return
	if chasing:
		for m: Types.Mover in movers:
			if m.chasing: end_chase(m)


static func end_chase(m: Types.Mover) -> void:
	m.chasing = false
	m.charge = -1
	m.steps = []
	m.si = 0
	m.stage = 0
	m.done = true
	m.waiting_route = false
	m.frontage = {}


# Observe only resolved, visible positions. A plot preview, a newly spotted
# enemy and a stationary defender all have zero lead.
static func _observe(ctx: Types.MoveCtx, m: Types.Mover, target: Types.Mover) -> Vector2:
	var elapsed := ctx.t - m.sight_time
	var velocity := Vector2.ZERO
	if m.sight_time >= 0 and elapsed > 0.0001:
		velocity = (target.pos - m.sight_pos) / elapsed
	m.sight_time = ctx.t
	m.sight_pos = target.pos
	m.sight_rot = target.rot
	return velocity


static func _pursuit_lead(m: Types.Mover, origin: Vector2, velocity: Vector2, speed: float, horizon: float) -> Vector2:
	# If the target keeps moving and cannot be caught, steer near the
	# closest point on its track. A short lead smooths the transition to
	# pursuit without wheeling toward the far end of our movement budget.
	var closest := clampf((m.pos-origin).dot(velocity)/velocity.length_squared(),0.0,horizon)
	var lead := minf(0.6,m.pos.distance_to(origin)/speed*0.5)
	# Keep an unreachable pass in front of the attacker, even if a
	# faster enemy will cross behind it before the turn finishes.
	var axis := m.pos.direction_to(origin)
	var sideways := absf(axis.cross(velocity))
	var closing := -axis.dot(velocity)
	var aim_time := minf(horizon,closest+lead)
	if closing+sideways>0.0:
		aim_time = minf(aim_time,0.95*m.pos.distance_to(origin)/(closing+sideways))
	return velocity*aim_time


# Search forward in time: a crossing target can enter AND leave reach.
# Charge the wheel before advancing, and limit travel by remaining MU.
# If no contact is possible, head for the closest achievable pass.
static func _intercept(wd: Types.World, m: Types.Mover, target: Types.Mover, velocity: Vector2) -> Vector2:
	var speed := m.speed() * wd.ppm
	var spin := deg_to_rad(float(m.u.turn_speed))
	var budget := m.allowance() * wd.ppm * m.budget
	if speed <= 0 or spin <= 0 or budget <= 0 or velocity.length() < wd.ppm * 0.1:
		return target.pos
	var offset := Vector2.ZERO
	if m.frontage.has("goal"): offset = m.frontage.goal.rotated(target.rot)
	var origin := target.pos + offset
	var forward := Geometry.fwd(target.rot)
	var wheel_cost := float(m.u.turn_cost) * wd.ppm / (PI * 0.5)
	var horizon := budget / speed + PI / spin
	# Never extrapolate through a wall or beyond the playable board.
	var end := target.pos + velocity * horizon
	if not Planner._clear(wd,target,target.pos,end,target.rot,false,velocity.dot(forward)<0):
		var lo := 0.0
		var hi := horizon
		for i in 10:
			var mid := (lo + hi) * 0.5
			if Planner._clear(wd,target,target.pos,target.pos+velocity*mid,target.rot,false,velocity.dot(forward)<0):
				lo = mid
			else:
				hi = mid
		horizon = lo
	# Even a straight run with no turn cost cannot catch a target already
	# receding faster than us along its track. Keep the wall-clipped lead.
	var reach := 0.4*(m.d+Vector2(target.w,target.d).length())
	if wd.zones.is_empty() and velocity.length()>=speed and (origin-m.pos).dot(velocity.normalized())>reach:
		return target.pos+_pursuit_lead(m,origin,velocity,speed,horizon)
	var previous := 0.0
	var previous_gap := INF
	for i in range(49):
		var t := horizon * i / 48.0
		var aim := origin + velocity * t
		var dir := m.pos.direction_to(aim)
		var turn := absf(angle_difference(m.rot,dir.angle()))
		var remaining := maxf(0.0,budget-turn*wheel_cost)
		var travel := minf(maxf(0.0,t-turn/spin)*speed, remaining)
		# Aim into the enemy line so the leading files make sustained
		# contact before the guide reaches the projected centre.
		# A diagonal silhouette includes both far corners. Count at most
		# one full face so an isolated corner does not end the intercept early.
		var projection := absf(dir.dot(forward))*target.d + absf(dir.cross(forward))*target.w
		var depth := minf(projection,maxf(target.w,target.d))
		var distance := maxf(0.0,m.pos.distance_to(aim)-0.4*(m.d+depth))
		if not wd.zones.is_empty() and distance>0.01:
			distance = Planner._travel(wd,m,m.pos,m.pos+dir*distance,wd.zones,false)*speed
		var gap := distance-travel
		if gap<=0:
			var when := lerpf(previous,t,previous_gap/(previous_gap-gap)) if i>0 else 0.0
			return target.pos+velocity*when
		previous = t
		previous_gap = gap
	return target.pos+_pursuit_lead(m,origin,velocity,speed,horizon)


# Avoid paying for another wheel when the current run already intersects
# the defender. Compare their separation at the time of closest approach.
static func _hold_line(wd: Types.World, m: Types.Mover, target: Types.Mover, velocity: Vector2, turning: bool) -> bool:
	if not m.frontage.is_empty() or m.steps.size()!=1 or m.done:
		return false
	var line := m.charge_goal-m.pos
	var gap := target.pos-m.pos
	# Finish the inward run without wheeling through the defender.
	if m.stage==1 and gap.length()<m.rad+target.rad and line.normalized().dot(gap.normalized())>0.7:
		return true
	if line.length()<=m.d or line.dot(gap)<=0:
		return false
	# A visible wheel briefly stops translation. Avoid swinging back
	# toward the pivot while the defender is still changing direction.
	if turning and velocity.length()<wd.ppm*0.5:
		return line.normalized().dot(gap.normalized())>0.9
	if m.stage!=1 or not wd.zones.is_empty() or velocity.length()<=wd.ppm*0.1:
		return false
	var speed := m.speed()*wd.ppm
	var drift := line.normalized()*speed-velocity
	var time := gap.dot(drift)/maxf(0.001,drift.length_squared())
	var reach := minf(line.length(),m.allowance()*wd.ppm*m.budget)
	return time>0 and time*speed<=reach and (gap-drift*time).length()<0.49*(m.d+target.d)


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
	if not m.chasing and m.budget<=0 and not joining:
		# A final step can exhaust MU before the contact dwell completes.
		m.done = true
		m.waiting_route = false
		m.observe_since = -1.0
		return
	if target == null or Types.friends(ctx.wd,m,target)!=joining or (joining and (m.budget<=0 or Defs.is_routing(target.u))):
		m.done = true
		m.observe_since = -1.0
		m.charge = -1
		return
	if not joining and not _visible(ctx,m,target):
		if m.chasing:
			end_chase(m)
			return
		m.sight_time = -1.0
		m.observe_since = -1.0
		if not m.charge_goal.is_finite(): m.done = true
		return
	var turning := m.sight_time>=0 and absf(angle_difference(m.sight_rot,target.rot))>0.01
	var opening_pivot := turning and m.sight_time==0.0 and (
			Geometry.fwd(target.rot)-Geometry.fwd(m.sight_rot)).dot(m.pos-target.pos)<0.0
	var velocity := Vector2.ZERO if joining else _observe(ctx,m,target)
	if m.chasing:
		# Follow the moving opening directly. Returning to a staging point
		# after contact would pull the wing away from the moving line.
		var blocks := _live_blocks(ctx,m)
		var goal := target.pos
		if m.frontage.has("goal"): goal += m.frontage.goal.rotated(target.rot)
		# Predict only to the next steering update. Contact shoves are
		# short-lived and should not pull the pursuer off the moving line.
		# Even when centers coincide the target can move for the full
		# six ticks before we steer again. A zero lead causes a U-turn.
		var lead := velocity * 0.2
		m.steps = Planner.route(ctx.wd,m,goal+lead,blocks)
		if m.steps.is_empty() and not lead.is_zero_approx():
			m.steps = Planner.route(ctx.wd,m,goal,blocks)
		m.charge_goal = goal if m.steps.is_empty() else m.steps[-1].p
		m.route_blocks = blocks
		m.si = 0
		m.stage = 0
		m.done = m.steps.is_empty()
		m.waiting_route = false
		return
	# Watch a visible opening pivot away from our line, even if our
	# original heading was straight. Keep advancing inside striking range.
	if (not joining and opening_pivot and m.observe_since<0 and m.steps.size()==1
			and m.frontage.is_empty() and velocity.is_zero_approx()
			and m.pos.distance_to(target.pos)>m.rad+target.rad+m.speed()*ctx.wd.ppm):
		m.observe_since = ctx.t
	if m.observe_since>=0:
		if ctx.t==m.observe_since or (turning and ctx.t-m.observe_since<0.8):
			return
		m.observe_since = -1.0
	# A defender being shoved by the first attacker isn't marching along
	# that vector. Keep the remaining wings on their assigned openings.
	if ctx.ranks and ctx.ranks.groups[target.id].get("in_contact",false):
		velocity = Vector2.ZERO
	# Once committed to the last inward leg, keep the line facing into
	# contact while the defender is being jostled by the other attackers.
	var engaged_run: bool = ctx.ranks and ctx.ranks.groups[target.id].get("in_contact",false) and m.steps.size()==1 and not m.done
	if m.frontage.has("normal") and (m.si>0 or engaged_run) and m.si==m.steps.size()-1:
		var inward: Vector2 = -m.frontage.normal.rotated(target.rot)
		var drift: Vector2 = target.pos+m.frontage.goal.rotated(target.rot)-m.charge_goal
		if drift.length()<m.w*0.4 and Geometry.fwd(m.rot).dot(inward)>0.95:
			return
	var blocks := _live_blocks(ctx, m)
	if not joining and blocks==m.route_blocks and _hold_line(ctx.wd,m,target,velocity,turning):
		return
	if m.waiting_route and not joining and ctx.wd.zones.size()>100 and blocks==m.route_blocks:
		var current_goal := target.pos
		if m.frontage.has("goal"): current_goal += m.frontage.goal.rotated(target.rot)
		if current_goal.distance_to(m.charge_goal)<m.d*0.25 and velocity.length_squared()>0.001:
			return
	var predicted := target.pos if joining else _intercept(ctx.wd,m,target,velocity)
	# A flank intercept should not extrapolate a defender through the
	# friendly line closing head-on with it. Estimate first contact using
	# observed enemy motion and the other charger's approach speed.
	if ctx.ranks and m.frontage.has("approach") and predicted!=target.pos:
		var axis := velocity.normalized()
		for ally: Types.Mover in ctx.movers:
			if ally==m or ally.charge!=target.id or ally.rout or ally.halted or not Types.friends(ctx.wd,m,ally): continue
			var gap := ally.pos-target.pos
			if gap.dot(axis)<=0 or absf(gap.cross(axis))>=0.5*(ally.w+target.w): continue
			var closing := -Geometry.fwd(ally.rot).dot(axis)
			if closing<0.9 or Geometry.fwd(target.rot).dot(axis)<0.9: continue
			var distance := maxf(0.0,gap.dot(axis)-0.5*(ally.d+target.d))
			var speed := 0.0 if ally.done else closing*ally.speed()*ctx.wd.ppm
			var time := distance/(velocity.length()+speed)
			predicted = target.pos+axis*minf(target.pos.distance_to(predicted),time*velocity.length())
	# A crossing line can turn far enough to lose the original overhang.
	# Hand the run back to pursuit once it no longer covers that opening.
	if (m.frontage.has("goal") and not m.frontage.has("approach")
			and velocity.length()>ctx.wd.ppm*0.1 and not (ctx.ranks and ctx.ranks.groups[m.id].get("in_contact",false))):
		var offset: Vector2 = m.frontage.goal.rotated(target.rot)
		var across := target.w if absf(m.frontage.goal.y)>absf(m.frontage.goal.x) else target.d
		var direction := m.pos.direction_to(predicted+offset)
		var coverage := m.w*absf(direction.cross(offset.normalized()))
		if m.w>across and coverage<across+offset.length():
			m.frontage = {}
			predicted = _intercept(ctx.wd,m,target,velocity)
	var goal := predicted
	if m.frontage.has("goal"): goal += m.frontage.goal.rotated(target.rot)
	# A blocked charge through dense scenery need not repeat a failed
	# search for every subpixel of target drift. Retry as the gap changes.
	var tolerance := 0.005 if joining else 0.5
	if not joining and ctx.wd.zones.size()>100:
		if m.steps.size()>1: tolerance = maxf(tolerance,m.d*0.12)
	if m.charge_goal.is_finite() and m.charge_goal.distance_to(goal) < tolerance and blocks == m.route_blocks:
		return
	m.route_blocks = blocks
	m.steps = Frontage.path(ctx.wd,m,predicted,target.rot,Vector2(target.w,target.d),blocks)
	if m.steps.is_empty() and predicted != target.pos:
		# An avoided patch or another unit may occupy the predicted point.
		goal = target.pos + (goal-predicted)
		m.steps = Frontage.path(ctx.wd,m,target.pos,target.rot,Vector2(target.w,target.d),blocks)
	m.charge_goal = goal
	m.si = 0
	m.stage = 0
	m.done = m.steps.is_empty()
	m.waiting_route = m.done


# Compatibility entry point for terrain-only callers.
static func route(wd: Types.World, m: Types.Mover, goal: Vector2) -> Array:
	return Planner.route(wd, m, goal)
