extends RefCounted

const Types = preload("sim_types.gd")
const Defs = preload("../defs.gd")
const Geo = preload("geometry.gd")
const Route = preload("route_planner.gd")
const Threat = preload("threat_map.gd")
const Shooting = preload("shooting.gd")
const Terrain = preload("terrain_effects.gd")
const Movement = preload("movement.gd")

# Local hint only. The caller supplies its already filtered view and the
# selected order. Never request another side's orders or a server prediction.
static func preview(wd: Types.World,uid: int,order: Dictionary,budget: float, raid := Callable()) -> Dictionary:
	if (not raid.is_valid() and not order.get("skirmish",false)) or not order.steps.is_empty() or order.has("received"): return {}
	var ctx := Types.MoveCtx.new()
	ctx.wd = wd
	ctx.orders[uid] = order.duplicate(true)
	var ids := wd.units.keys()
	ids.sort()
	for id in ids:
		var m := Movement.make_mover(wd,wd.units[id],[])
		ctx.movers.append(m)
		ctx.by_id[id] = m
	if not ctx.by_id.has(uid): return {}
	var active: Types.Mover = ctx.by_id[uid]
	active.budget = budget
	if raid.is_valid():
		raid.call(ctx,false)
		var plan := active.auto_state.duplicate()
		if not plan.has("goal"): return {}
		return {"id":uid,"contact":plan.get("contact",active.pos),"p":plan.goal,"label":ctx.orders[uid].h_status}
	update(ctx,false)
	return {"id":uid,"p":active.pos if active.steps.is_empty() else active.steps[0].p,
		"label":ctx.orders[uid].get("sk_status","Suspended")}


static func clear(m: Types.Mover):
	if m.auto_state.is_empty(): return
	m.steps = []
	m.si = 0
	m.stage = 0
	m.via = []
	m.planned_step = -1
	m.waiting_route = false
	m.partial_route = false
	m.skip_turn = false
	m.done = true
	m.auto_state = {}

static func update(ctx: Types.MoveCtx, delivered: bool):
	var views := {}
	var reserved := []
	for m: Types.Mover in ctx.movers:
		if m.auto_state.has("raid"): continue
		if m.u.role!="missile" and m.auto_state.is_empty(): continue
		var plan: Dictionary = ctx.orders.get(m.id,{})
		if not plan.get("skirmish",false) or m.u.role!="missile":
			if not m.auto_state.is_empty(): clear(m)
			continue
		if (m.rout or Defs.is_routing(m.u) or m.chasing or m.charge>=0 or m.joined
				or plan.has("charge") or plan.has("attach") or plan.has("reform_target_id")
				or m.u.has("garrison") or Geo.is_square(m.u) or ctx.wd.weld_by_unit.has(m.id)
				or m.paid.has("brace")):
			if not m.rout and m.charge<0: clear(m)
			plan.sk_status = "Suspended"
			continue
		if m.auto_state.is_empty() and m.si<m.steps.size():
			plan.sk_status = "Manual movement"
			plan.erase("anchor")
			continue
		if m.halted or m.blocked: continue
		if not plan.has("anchor"): plan.anchor = m.pos
		if m.budget<0.02 or m.speed()<=0 or m.allowance()<=0: continue
		if ctx.ranks:
			var g: Dictionary = ctx.ranks.groups[m.id]
			if g.dressing or g.reforming or g.has("entering") or g.has("physical"):
				clear(m)
				continue
			if g.get("in_contact",false):
				clear(m)
				plan.sk_status = "Trapped in melee"
				continue
		if ctx.tick%6!=0 and not delivered and not m.auto_state.is_empty():
			if m.si<m.steps.size(): reserved.append([m.team,m.steps[-1].p,m.rad])
			continue
		if not views.has(m.team):
			views[m.team] = Threat.observe(ctx,m,ctx.observations.get(m.team,{}))
			ctx.observations[m.team] = views[m.team].samples
		var view: Dictionary = views[m.team]
		if view.foes.any(func(f): return Geo.obb_overlap(m.pos,m.rot,m.w+0.2,m.d+0.2,f.unit.pos,f.unit.rot,f.unit.w,f.unit.d)):
			clear(m)
			plan.sk_status = "Trapped in melee"
			continue
		_choose(ctx,m,plan,view,reserved)
		if m.si<m.steps.size(): reserved.append([m.team,m.steps[-1].p,m.rad])

static func _targets(wd: Types.World, plan: Dictionary, view: Dictionary) -> Array:
	var fire: Dictionary = plan.get("fire",{})
	var result := []
	for f in view.foes:
		var enemy: Types.Mover = f.unit
		if enemy.joined: continue
		match fire.get("mode","none"):
			"at_will": result.append(enemy)
			"target":
				if enemy.id in fire.get("targets",[fire.target]): result.append(enemy)
			"area":
				if fire.rect.has_point(enemy.pos): result.append(enemy)
	if result.is_empty() and fire.get("mode")=="area":
		var point := Types.Mover.new()
		point.id = -1
		point.pos = fire.rect.get_center()
		point.height = Terrain.height_at(wd,point.pos)
		result.append(point)
	return result

static func _range(m: Types.Mover, preference: int, horizon: float) -> float:
	var best := -INF
	var desired := 0.0
	var low := 0.0
	for i in 3:
		var band: String = Defs.BANDS[i]
		var high := float(m.u["ms_%s_range"%band])
		if m.u["ms_%s_on"%band] and high>low:
			var damage := Shooting.shot_damage(m.u,i,false)
			var score := damage.x+damage.y+minf(high*0.2,horizon)
			if preference>0: score = -absf(i+1-preference)
			if score>best:
				best = score
				desired = lerpf(low,high,0.72)
		low = maxf(low,high)
	return desired

static func _choose(ctx: Types.MoveCtx,m: Types.Mover,plan: Dictionary,view: Dictionary,reserved: Array):
	var wd := ctx.wd
	var scale := wd.ppm
	var memory := m.auto_state
	var horizon := float([3.8,2.8,1.9,1.1][plan.get("sk_risk",1)])
	horizon += clampf(1.0-m.pace,0,1)+minf(0.7,0.6/maxf(m.speed(true),0.1))
	var empty := float(m.u.get("ammo",0))<=0
	if empty: horizon *= 1.8
	var half := Threat.extent(ctx,m)
	var reach := maxf(m.allowance(),m.allowance(true))*m.budget*scale
	var local := Threat.nearby(view.foes,m.pos,reach+half.length()+3*scale,horizon+0.8)
	var risk := Threat.danger(wd,m.pos,m.rot,half,local,horizon)
	var moving := not memory.is_empty() and not m.done and m.si<m.steps.size()
	if not memory.is_empty() and memory.visible==view.samples.keys():
		if moving and risk<memory.risk+0.45:
			var goal: Vector2 = m.steps[m.si].p
			var end := Threat.danger(wd,goal,m.rot,half,local,horizon,0.8)
			# Commit to a short escape while both ends keep getting safer.
			# A newly threatened destination breaks the commitment early.
			if end<=risk+0.15 and (ctx.tick<memory.until or (risk>0 and risk<memory.risk and end<risk)):
				return
		elif not moving and ctx.tick<memory.until and risk<=memory.risk+0.15:
			return
	var targets := [] if empty else _targets(wd,plan,view)
	var desired := _range(m,plan.get("sk_range",0),horizon)*scale
	if desired<=0: targets.clear()
	var radius := float([2,8,18,INF][plan.get("sk_radius",1)])*scale
	var home: Vector2 = plan.anchor
	var outside := m.pos.distance_to(home)>radius+0.05*scale
	if wd.zones.is_empty() and targets.size()>1:
		# Keep every reachable shot plus the closest distant objective.
		var limit := maxf(m.u.ms_long_range,maxf(m.u.ms_medium_range,m.u.ms_short_range))*scale+reach
		var closest: Types.Mover = targets[0]
		var possible := []
		for t: Types.Mover in targets:
			if m.pos.distance_to(t.pos)<=limit: possible.append(t)
			if m.pos.distance_to(t.pos)<m.pos.distance_to(closest.pos): closest = t
		targets = [closest] if possible.is_empty() else possible
	var blocks := []
	for other: Types.Mover in view.known:
		if other==m or other.joined or other.pos.distance_to(m.pos)>reach+m.rad+other.rad+4*scale: continue
		blocks.append([other.pos,other.rot,other.w,other.d,Geo.is_wedge(other.u)])
	var world := Route._planning_world(wd,m,blocks)
	if not m.u.get("avoid_impassable",true): world.imp.append_array(wd.imp)
	var base := m.pos
	var facing := m.rot
	# The shot evaluator skips the shooter by identity. Keep the live
	# mover completely untouched while comparing hypothetical poses.
	var probe := Types.Mover.new()
	probe.u = m.u
	probe.id = m.id
	probe.team = m.team
	var blockers: Array = view.known.duplicate()
	blockers.erase(m)
	var best := -INF
	var step := {}
	var status := "Out of ammunition" if empty else "Waiting for target"
	var points := [base]
	var pivots := []
	if m.u.front_only and risk<=0:
		for t: Types.Mover in targets:
			var angle := base.angle_to_point(t.pos)
			if absf(angle_difference(facing,angle))<=PI/4: continue
			pivots.append(angle)
	if risk>0 or outside or not targets.is_empty():
		for i in 16:
			var dir := Vector2.from_angle(facing+i*TAU/16)
			var reverse := dir.dot(Geo.fwd(facing)) < -0.7 and m.speed(true)>0 and m.allowance(true)>0
			var limit := minf(m.allowance(reverse)*m.budget, maxf(2,m.speed(reverse)*1.5))*scale
			for fraction in [0.45,1.0]:
				if limit*fraction>0.1*scale: points.append(base+dir*limit*fraction)
		if outside: points.append(base.move_toward(home,reach))
		if moving and m.steps[-1].p!=base: points.append(m.steps[-1].p)
	for index in points.size()+pivots.size():
		var turning := index>=points.size()
		var p: Vector2 = base if turning else points[index]
		var stay := p==base and not turning
		var dir := (p-base).normalized()
		var back := not stay and not turning and dir.dot(Geo.fwd(facing)) < -0.7 and m.speed(true)>0 and m.allowance(true)>0
		var rot := facing if stay else dir.angle()+(PI if back else 0.0)
		if turning: rot = pivots[index-points.size()]
		var turn := absf(angle_difference(facing,rot))
		var length := p.distance_to(base)/scale
		var distance := p.distance_to(home)
		if not stay:
			if risk<=0 and distance>radius and distance>=base.distance_to(home): continue
			if turn>0.001 and m.u.turn_speed<=0: continue
			if length/m.allowance(back)+turn*m.u.turn_cost/(PI*0.5*m.allowance())>m.budget+0.001: continue
			if turning:
				if not Route.pivot_clear(world,m,base,facing,rot): continue
			elif not Route._clear(world,m,base,p,facing,false,back): continue
			if reserved.any(func(r): return r[0]==m.team and p.distance_to(r[1])<m.rad+r[2]): continue
		var travel := 0.0 if stay or turning else Route._travel(wd,m,base,p,wd.zones,back)
		if travel*m.speed(back)/m.allowance(back)+turn*m.u.turn_cost/(PI*0.5*m.allowance())>m.budget+0.001: continue
		var pivot := turn/deg_to_rad(maxf(1,m.u.turn_speed))
		var end_risk := Threat.danger(wd,p,rot,half,local,horizon,0.8 if stay else pivot+travel)
		var middle := Threat.danger(wd,base.lerp(p,0.5),rot,half,local,horizon,0.4 if stay else pivot+travel*0.5)
		var score := -100*end_risk-35*middle-30*maxf(0,middle-risk)
		score -= (travel+2*pivot)*(1.2+minf(6,risk*2))+length*(1.5-m.pace)
		score -= maxf(0,distance-radius)/scale*(18 if risk<=0 else 0.5)
		score -= distance/scale*0.15
		if not stay and not wd.zones.is_empty():
			score -= length*float(Terrain.terrain_info(wd,base.lerp(p,0.5),m.u).stam)*2.0
		if not stay and risk<=0 and end_risk>0.1 and outside: continue
		if risk>0 or end_risk>0:
			# Prefer an opening with room to keep moving, even if the
			# first lateral step barely changes the nearest approach.
			var escape := end_risk
			var corridor := 0.0
			for k in 4:
				var exit := p+Vector2.from_angle(rot+k*PI/2)*scale*3
				if Route._clear(world,m,p,exit,rot,false,k==2):
					score += 2
					if not stay and k==(2 if back else 0):
						corridor = maxf(0,risk-Threat.danger(wd,exit,rot,half,local,horizon))
					escape = minf(escape,Threat.danger(wd,exit,rot,half,local,horizon))
			score += 130*corridor-44*escape
		var valid := false
		var final_face: Variant = null
		var utility := -INF
		probe.pos = p
		probe.rot = rot
		probe.height = Terrain.height_at(wd,p)
		for target: Types.Mover in targets:
			var gap := absf(p.distance_to(target.pos)-desired)/scale
			var shot := Shooting.can_shoot(wd,probe,target,blockers)>=0
			var aim: Variant = null
			var extra := 0.0
			# A lateral move can end in a paid turn to face the target.
			# Only test this if a normal shot could reach it.
			if not shot and not stay and not turning and risk<=0 and m.u.front_only and m.u.turn_speed>0:
				var bearing := p.angle_to_point(target.pos)
				var spin := absf(angle_difference(rot,bearing))
				var cost: float = travel*m.speed(back)/m.allowance(back)+(turn+spin)*m.u.turn_cost/(PI*0.5*m.allowance())
				if spin>PI/4 and cost<=m.budget and Route.pivot_clear(world,m,p,rot,bearing):
					probe.rot = bearing
					shot = Shooting.can_shoot(wd,probe,target,blockers)>=0
					probe.rot = rot
					if shot:
						aim = bearing
						extra = 2*spin/deg_to_rad(m.u.turn_speed)
			var value := (27.0 if shot else 0.0)-gap*2-extra
			if not shot and m.u.front_only:
				value -= 6*absf(angle_difference(rot,p.angle_to_point(target.pos)))
			if shot and stay and not m.u.shoot_moving: value += 5
			if value>utility:
				utility = value
				valid = shot
				final_face = aim
		if is_finite(utility): score += utility/(1.0+risk)
		if stay: score += 2.5 if risk<=0 else 0.2
		elif moving and not turning and p==m.steps[-1].p: score += 5
		if score<=best: continue
		best = score
		step = {} if stay else {"p":p,"back":back,"face":final_face}
		if turning: step = {"p":base,"back":false,"face":rot}
		if risk>0:
			status = "Evading cavalry" if local.any(func(f): return f.unit.u.branch=="cavalry") else "Evading threats"
			if empty: status = "Withdrawing"
		elif outside: status = "Returning to position"
		elif not targets.is_empty(): status = "Maintaining range" if valid else "Seeking line of sight"
	plan.sk_status = status
	if moving and step==m.steps[-1]:
		memory.until = ctx.tick+12
		memory.risk = risk
		memory.visible = view.samples.keys()
		return
	clear(m)
	m.auto_state = {"until":ctx.tick+18,"risk":risk,"visible":view.samples.keys()}
	m.steps = [] if step.is_empty() else [step]
	m.si = 0
	m.stage = 0
	m.done = step.is_empty()
	m.planned_step = -1
