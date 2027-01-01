extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Commanders = preload("res://scripts/core/commanders.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const Visibility = preload("res://scripts/simulation/visibility.gd")
const World = Types.World
const Mover = Types.Mover
const MoveCtx = Types.MoveCtx


# A sampled shot is internal to movement, not a new save or wire format.
class ShotHit:
	var distance := INF
	var time := 0.0
	var origin := Vector2.ZERO
	var impact := Vector2.ZERO
	var band: int
	var advantage: float
	var armoured: bool
	var uphill: float
	var reach: float
	var resistance := 0.0
	var profile := {}

	func _init(b: int, adj: float, armour: bool, up: float, extra_reach: float) -> void:
		band = b
		advantage = adj
		armoured = armour
		uphill = up
		reach = extra_reach


static func band_for(u: Dictionary, dist_mu: float) -> int:
	for i in 3:
		var b: String = Defs.BANDS[i]
		if dist_mu <= float(u["ms_%s_range" % b]):
			return i if u["ms_%s_on" % b] else -1
	return -1


# Heavy blocks are armoured from every side; shielded blocks only from the front,
# except a square, which is shielded on every side.
static func armoured_against(from: Vector2, target: Mover) -> bool:
	if target.u["heavy"]:
		return true
	if target.u.get("shielded", false):
		if Geometry.is_square(target.u):
			return true
		var dir := (from - target.pos).normalized()
		return dir.dot(Geometry.fwd(target.rot)) >= 0.7071
	return false


# Org and morale damage (x, y) of one shot at the given range band.
static func shot_damage(u: Dictionary, band: int, armoured: bool) -> Vector2:
	var b: String = Defs.BANDS[band]
	var base := Vector2(u["ms_%s_org" % b], u["ms_%s_mor" % b])
	# Clamp only after cavalry and terrain modifiers have also been added.
	return base + armour_modifier(u, b) if armoured else base


static func armour_modifier(u: Dictionary, b: String) -> Vector2:
	return Vector2(u.get("ma_%s_org" % b, 0.0), u.get("ma_%s_mor" % b, 0.0))


# Returns the range band (0 short, 1 medium, 2 long) or -1 when m has no shot at c.
static func can_shoot(wd: World, m: Mover, c: Mover, movers: Array, orders: Dictionary = {}) -> int:
	var reach := Terrain.height_reach_at(m.height)
	var band := band_for(m.u, maxf(m.pos.distance_to(c.pos) / wd.ppm - reach + Terrain.height_penalty(m, c), 0.0))
	if band < 0:
		return -1
	if m.u["front_only"] and not m.u.has("garrison"):
		var dir := (c.pos - m.pos).normalized()
		if dir.dot(Geometry.fwd(m.rot)) < 0.7071:
			return -1
	for o: Mover in movers:
		if o == m or o == c or o.joined:
			continue
		# Height lets the shooter fire over a screen, or exposes the target above it.
		if m.height > o.height or c.height > o.height:
			continue
		var blocked := Geometry._seg_hits_poly(m.pos, c.pos, Geometry.form_poly(o.pos, o.rot, o.w, o.d, o.u)) if Geometry.is_wedge(o.u) \
			else Geometry.seg_hits_box(m.pos, c.pos, o.pos, o.rot, o.w, o.d)
		if blocked:
			return -1
	# Terrain marked as blocking does the same, again unless either end of the
	# shot stands above it. An area can block in more than one way, and stops
	# the shot if any of them applies.
	for e: Dictionary in wd.blocks:
		var poly: PackedVector2Array = e["poly"]
		if not (e["bb"] as Rect2).intersects(Rect2(m.pos, c.pos - m.pos).abs().grow(1.0)):
			continue
		var level := Defs.zone_elevation(e["z"])
		if m.height > level or c.height > level:
			continue
		if e.z.type=="building" and c.pos in c.fired_roofs and Geometry2D.is_point_in_polygon(c.pos,poly):
			continue
		for mode: String in Defs.los_modes(e["z"]):
			if mode=="always" and e.z.type=="building" and (Geometry2D.is_point_in_polygon(m.pos,poly) or Geometry2D.is_point_in_polygon(c.pos,poly)):
				continue
			if Visibility._mode_blocks(mode, poly, m, c, orders):
				return -1
	return band


# One firing origin per occupied roof. Keep a single ammunition cost and
# report, counting only the roofs with an unobstructed shot at this target.
static func _roof_shot(wd: World, m: Mover, c: Mover, movers: Array, orders: Dictionary) -> Dictionary:
	var old_pos := m.pos
	var old_height := m.height
	var origins := {}
	for i in mini(m.u.soldiers,m.u.garrison.cells.size()):
		var cell: Dictionary = m.u.garrison.cells[i]
		if cell.limit<=0: continue
		if not origins.has(cell.zone): origins[cell.zone] = {"p":cell.p,"n":0}
		origins[cell.zone].n += 1
	var best := {}
	var full := 0
	var exposed := []
	for origin in origins.values():
		m.pos = origin.p
		m.height = Terrain.height_at(wd,m.pos)
		var band := can_shoot(wd,m,c,movers,orders)
		if band<0: continue
		full += origin.n
		exposed.append(origin.p)
		var distance := m.pos.distance_to(c.pos)
		if best.is_empty() or distance<best.distance:
			best = {"origin":m.pos,"distance":distance,"band":band,"bonus":Terrain.defend_bonus(wd,m.pos,c.pos),
				"armour":armoured_against(m.pos,c),"up":Terrain.height_penalty(m,c),
				"reach":Terrain.height_reach_at(m.height)}
	m.pos = old_pos
	m.height = old_height
	if not best.is_empty():
		var total: int = m.u.soldiers
		var strength := clampf(1.0-0.25*int(m.u.get("magnitude_lost",0)),0,1)
		var scale := full*strength/total
		best.origins = exposed
		best.profile = {"full":full,"total":total,"half":0,"strength":strength,"scale":scale,
			"summary":"%d firing · %d idle · %s%% damage" % [full,total-full,snappedf(scale*100,0.1)]}
	return best

static func _missile_tick(wd: World, movers: Array, by_id: Dictionary, orders: Dictionary, hits: Dictionary, shots: Array, t: float, rec: bool) -> void:
	# Retry newly exposed targets even if the opposing shooter was sampled first.
	var targets := {}
	while true:
		var revealed := {}
		_sample_fire(wd,movers,by_id,orders,hits,t,targets,revealed)
		if revealed.is_empty(): break
		targets = revealed
	if rec:
		# Publish only winners. Earlier samples are provisional until movement ends.
		shots.clear()
		for sid in hits:
			for tid in hits[sid]:
				if not by_id.has(sid) or not by_id.has(tid): continue
				var hit: ShotHit = hits[sid][tid]
				shots.append([hit.time,sid,tid,hit.origin,hit.impact])
		shots.sort_custom(func(a,b):
			if a[0]!=b[0]: return a[0]<b[0]
			if a[1]!=b[1]: return a[1]<b[1]
			return a[2]<b[2])

static func _sample_fire(wd: World, movers: Array, by_id: Dictionary, orders: Dictionary, hits: Dictionary, t: float, targets: Dictionary, revealed: Dictionary) -> void:
	var views := {}
	for m: Mover in movers:
		if m.fired or m.u["role"] != "missile" or m.rout or Defs.is_routing(m.u):
			continue
		# A block that has run out of ammo stays quiet, whatever its orders.
		if float(m.u.get("ammo", 0.0)) <= 0.0:
			continue
		var o: Dictionary = orders.get(m.id, {})
		var fire: Dictionary = o.get("fire", {})
		var mode: String = fire.get("mode", "none")
		if mode == "none":
			continue
		# A block that cannot shoot on the move fires only once it has stopped.
		if not m.u["shoot_moving"] and not m.done:
			continue
		var cands: Array = []
		if mode == "target":
			for id in fire.get("targets",[fire.get("target",-1)]):
				var tm: Mover = by_id.get(id)
				if tm != null and not Types.friends(wd, tm, m):
					cands.append(tm)
		elif mode == "area":
			var r: Rect2 = fire.get("rect", Rect2())
			for c: Mover in movers:
				if not Types.friends(wd, c, m) and (r.has_point(c.pos) or c.fired_roofs.any(func(p): return r.has_point(p))):
					cands.append(c)
		elif mode == "at_will":
			# Fire at will: everything in range and in sight, wherever it is.
			for c: Mover in movers:
				if not Types.friends(wd, c, m):
					cands.append(c)
		if wd.spot_mu>0 and not views.has(m.team):
			views[m.team] = Visibility.visible_movers(wd,movers,m.team,orders)
		for c: Mover in cands:
			if c.joined or (wd.spot_mu>0 and not views[m.team].has(c.id)): continue
			if not targets.is_empty() and not targets.has(c.id): continue
			var anchor := c.pos
			var level := c.height
			var best: ShotHit = hits.get(m.id,{}).get(c.id)
			for point in c.fired_roofs + [anchor]:
				if mode=="area" and not fire.rect.has_point(point): continue
				var distance := m.pos.distance_to(point)
				# Exact ties retain the earliest opportunity, including its profile.
				if best!=null and not m.u.has("garrison") and distance>=best.distance: continue
				c.pos = point
				c.height = level if point==anchor else Terrain.height_at(wd,point)
				var roof := {}
				var band := -1
				if m.u.has("garrison"):
					roof = _roof_shot(wd,m,c,movers,orders)
					if roof.is_empty(): continue
					band = roof.band
					distance = roof.distance
					for origin in roof.origins:
						if origin not in m.fired_roofs:
							m.fired_roofs.append(origin)
							revealed[m.id] = true
				else:
					band = can_shoot(wd,m,c,movers,orders)
				if band<0 or (best!=null and distance>=best.distance): continue
				# Replace the entire sample. Never mix terrain, armour or ranks
				# from an earlier point with a closer shot.
				if roof.is_empty():
					best = ShotHit.new(band,Terrain.defend_bonus(wd,m.pos,c.pos),
						armoured_against(m.pos,c),Terrain.height_penalty(m,c),Terrain.height_reach_at(m.height))
					best.profile = m.shooting_profile
				else:
					best = ShotHit.new(band,roof.bonus,roof.armour,roof.up,roof.reach)
					best.profile = roof.profile
				best.origin = roof.get("origin",m.pos)
				best.impact = c.pos
				best.time = t
				best.distance = distance
				best.resistance = maxf(0.0,5.0-Geometry.density(c.u))*0.1 if c.u.has("soldiers") else 0.0
				if not hits.has(m.id): hits[m.id] = {}
				hits[m.id][c.id] = best
			c.pos = anchor
			c.height = level


static func _build_missile_report(ctx: MoveCtx) -> Array:
	var report: Array = []
	# A commander can reach a shooter or target before the final volley.
	# Keep the movement checkpoint independent of the merged unit record.
	var joined := {}
	for mover: Mover in ctx.movers:
		if mover.joined: joined[mover.charge] = {"commander":mover.u}
	var sids: Array = ctx.hits.keys()
	sids.sort()
	for sid: int in sids:
		if not ctx.by_id.has(sid):
			continue
		var sm: Mover = ctx.by_id[sid]
		var h: Dictionary = ctx.hits[sid]
		# The delivered fire order may have changed between opportunities.
		var tids: Array = h.keys().filter(func(id): return ctx.by_id.has(id))
		var split := tids.size()
		tids.sort()
		for tid: int in tids:
			var hit: ShotHit = h[tid]
			var b: String = Defs.BANDS[hit.band]
			var adv := hit.advantage
			var armoured := hit.armoured
			var up := hit.uphill
			var dmg := shot_damage(sm.u, hit.band, armoured)
			var cav := Vector2.ZERO
			if ctx.by_id[tid].u["branch"] == "cavalry":
				cav = Vector2(float(sm.u.get("mc_%s_org" % b, 0.0)), float(sm.u.get("mc_%s_mor" % b, 0.0)))
			var scale: float = hit.profile.get("scale",1.0)
			# Terrain advantage applies to organization damage only, not morale.
			var adjusted := Commanders.damage(joined.get(sid,sm.u),joined.get(tid,ctx.by_id[tid].u),
				maxf(0,dmg.x+adv+cav.x)*scale/split,maxf(0,dmg.y+cav.y)*scale/split,split)
			report.append({
				"s": sid,
				"t": tid,
				"band": b,
				"shot_time": hit.time, "distance_mu": hit.distance/ctx.wd.ppm,
				"origin": hit.origin, "impact": hit.impact,
				"org": adjusted.org*(1.0-hit.resistance),
				"mor": adjusted.mor*(1.0-hit.resistance),
				"split": split,
				"adv": adv,
				"cav": cav,
				"reach": hit.reach,
				"up": up,
				"armoured": armoured,
			})
			if armoured: report[-1]["armour"] = armour_modifier(sm.u, b)
			if hit.resistance>0: report[-1]["density_resistance"] = hit.resistance
			if not hit.profile.is_empty(): report[-1]["shooters"] = hit.profile
	return report
