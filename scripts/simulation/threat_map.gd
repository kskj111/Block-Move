extends RefCounted

const Types = preload("sim_types.gd")
const Sight = preload("visibility.gd")
const Route = preload("route_planner.gd")

# One observation per side and planning instant. Only visibility itself may
# inspect the server's firing flags. No enemy destinations or budgets.
static func observe(ctx: Types.MoveCtx, observer: Types.Mover, previous: Dictionary) -> Dictionary:
	var wd := ctx.wd
	var foes := []
	var known := []
	var samples := {}
	var seen := Sight.visible_movers(wd,ctx.movers,observer.team,ctx.orders) if wd.spot_mu>0 else {}
	for m: Types.Mover in ctx.movers:
		if wd.spot_mu>0 and not seen.has(m.id): continue
		if not Types.friends(wd,observer,m):
			var v := Vector2.ZERO
			if previous.has(m.id):
				var old: Dictionary = previous[m.id]
				if ctx.t==old.t: v = old.v
				elif ctx.t>old.t: v = old.v.lerp((m.pos-old.p)/(ctx.t-old.t),0.7)
			samples[m.id] = {"p":m.pos,"t":ctx.t,"v":v}
			var drive := float(m.u.get("momentum",0))
			if ctx.ranks: drive = ctx.ranks.groups[m.id].momentum
			var speed := maxf(v.length(),m.speed()*wd.ppm*(1.0-m.ti.pen))
			foes.append({"unit":m,"v":v,"speed":maxf(speed,0.01),"drive":drive,
				"size":extent(ctx,m)})
		known.append(m)
	return {"foes":foes,"known":known,"samples":samples}

static func extent(ctx: Types.MoveCtx, m: Types.Mover) -> Vector2:
	var half := Vector2(m.d,m.w)*0.5
	if ctx.ranks:
		var g: Dictionary = ctx.ranks.groups[m.id]
		for i in range(g.start,g.start+g.n):
			var offset: Vector2 = ctx.ranks.p[i]-m.pos
			var local: Vector2 = offset.rotated(-m.rot).abs()+Vector2.ONE*g.r
			half = half.max(local)
	return half

static func support(half: Vector2, rot: float, dir: Vector2) -> float:
	return half.dot(dir.rotated(-rot).abs())

# Seconds to close the gap along the bearing, with a bounded credit for
# pivoting or a protective obstacle. Momentum is a risk cue, not free MU.
static func contact(wd: Types.World, p: Vector2, rot: float, half: Vector2, foe: Dictionary) -> float:
	var enemy: Types.Mover = foe.unit
	var dir := (p-enemy.pos).normalized()
	var gap := p.distance_to(enemy.pos)-support(half,rot,dir)-support(foe.size,enemy.rot,dir)
	# Projecting both rectangles onto their centre line overstates the
	# danger at a corner. Test their separating axes as well.
	if gap<foe.speed*4:
		var delta := p-enemy.pos
		for angle in [rot,enemy.rot]:
			var axis := Vector2.from_angle(angle)
			for i in 2:
				gap = maxf(gap,absf(delta.dot(axis))-support(half,rot,axis)-support(foe.size,enemy.rot,axis))
				axis = axis.orthogonal()
	if gap<=0: return 0.0
	var approach := clampf(foe.v.dot(dir)/foe.speed,-1,1)
	var pivot := absf(angle_difference(enemy.rot,dir.angle()))/deg_to_rad(maxf(1,enemy.u.turn_speed))
	var pressure := clampf((foe.drive+enemy.u.get("acceleration",1.0))*0.015,0,0.22)
	var eta: float = gap/foe.speed/(1.0+pressure+approach*0.3)+minf(1.2,pivot)*0.55
	if eta<5 and not wd.imp.is_empty() and not Route._clear(wd,enemy,enemy.pos,p,enemy.rot,true):
		eta += minf(1.4,eta*0.65)
	return eta

# Bound the fastest conceivable closure for the complete candidate disk.
# 1.52 is the maximum pressure and heading multiplier above.
static func nearby(foes: Array, p: Vector2, radius: float, horizon: float) -> Array:
	var result := []
	for foe in foes:
		var limit: float = radius+foe.size.length()+1.52*horizon*foe.speed
		if p.distance_squared_to(foe.unit.pos)<=limit*limit: result.append(foe)
	return result

static func danger(wd: Types.World, p: Vector2, rot: float, half: Vector2, foes: Array, horizon: float, elapsed := 0.0) -> float:
	var worst := 0.0
	var total := 0.0
	for foe in foes:
		var eta := contact(wd,p,rot,half,foe)
		# Discount the time already spent wheeling and moving when an
		# observed approach could reach this part of the route first.
		if elapsed>0:
			var axis: Vector2 = (p-foe.unit.pos).normalized()
			var closing := clampf(foe.v.dot(axis)/foe.speed,0,1)
			eta = maxf(0,eta-minf(0.8,elapsed)*closing)
		var risk := maxf(0,horizon-eta)
		worst = maxf(worst,risk)
		total += risk
	return worst+0.2*total
