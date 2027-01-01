extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const World = Types.World
const Mover = Types.Mover


# Rebuild only the current poses. Allied spotting is shared, even when
# a shooter has a shorter spotting range than a nearby scout.
static func visible_movers(wd: World, movers: Array, team: String, orders: Dictionary) -> Dictionary:
	var seen := {}
	var spotters := []
	var enemies := []
	for m: Mover in movers:
		var u := m.u.duplicate()
		u.pos = m.pos
		if not m.fired_roofs.is_empty(): u.roof_fired = true
		if Defs.allied(wd.allies,team,m.team):
			seen[m.id] = true
			var reach := spot_range(wd,u,wd.spot_mu)
			spotters.append([u,reach,reach*wd.ppm+0.01])
		else: enemies.append(u)
	for target in enemies:
		for pair in spotters:
			if not pair[0].has("garrison") and not target.has("garrison") and pair[0].pos.distance_squared_to(target.pos)>pair[2]*pair[2]: continue
			if can_see(wd,pair[0],target,pair[1],orders):
				seen[target.id] = true
				break
	return seen


# True when a block has been given a fire order and is able to fire, so it is
# not keeping quiet inside hiding terrain.
static func _is_firing_dict(u: Dictionary, orders: Dictionary, routing: bool = false) -> bool:
	if u.has("garrison") and u.get("roof_fired",false): return true
	if str(u.get("role", "melee")) != "missile":
		return false
	if routing or Defs.is_routing(u):
		return false
	if float(u.get("ammo", 0.0)) <= 0.0:
		return false
	var o: Dictionary = orders.get(int(u.get("id", -1)), {})
	var fire: Dictionary = o.get("received",o).get("fire", {})
	return str(fire.get("mode", "none")) != "none"


static func _is_firing(m: Mover, orders: Dictionary) -> bool:
	return not m.fired_roofs.is_empty() or _is_firing_dict(m.u, orders, m.rout)


# How far a block can spot: the map's setting, adjusted by the terrain it
# stands in, so a hilltop sees further and a wood sees less.
static func spot_range(wd: World, u: Dictionary, base: float) -> float:
	# A garrison has multiple origins. Apply modifiers inside can_see.
	if u.has("garrison"): return base
	return _range_at(wd,u.pos,base)

static func _range_at(wd: World, point: Vector2, base: float) -> float:
	var out := base
	for z: Dictionary in Terrain.zones_at(wd, point):
		out += float(z.get("vision", 0.0))
	return maxf(out, 0.0)


# Whether a block at "from" can see one at "to", over the range it can spot,
# with any terrain that blocks sight getting in the way.
static func can_see(wd: World, from: Dictionary, to: Dictionary, spot_mu: float, orders: Dictionary = {}) -> bool:
	if from.has("garrison") or to.has("garrison"):
		for source in _positions(from):
			var reach := _range_at(wd,source,spot_mu) if from.has("garrison") else spot_mu
			for target in _positions(to):
				if _line_visible(wd,source,target,to,reach,orders): return true
		return false
	return _line_visible(wd,from.pos,to.pos,to,spot_mu,orders)

static func _positions(u: Dictionary) -> Array:
	if not u.has("garrison"): return [u.pos]
	var points := {}
	for i in mini(u.soldiers,u.garrison.cells.size()):
		var cell: Dictionary = u.garrison.cells[i]
		if cell.zone>=0 and not points.has(cell.zone): points[cell.zone] = cell.p
	return points.values()

static func _line_visible(wd: World, a: Vector2, b: Vector2, to: Dictionary, spot_mu: float, orders: Dictionary) -> bool:
	# Negative vision on the target's terrain reduces how far away it can be spotted.
	var hide_mod := 0.0
	for tz: Dictionary in Terrain.zones_at(wd, b):
		hide_mod += minf(0.0, float(tz.get("vision", 0.0)))
	if a.distance_to(b) / wd.ppm > maxf(spot_mu + hide_mod, 0.0):
		return false
	var ah := Terrain.height_at(wd, a)
	var bh := Terrain.height_at(wd, b)
	for e: Dictionary in wd.blocks:
		var poly: PackedVector2Array = e["poly"]
		if not (e["bb"] as Rect2).intersects(Rect2(a, b - a).abs().grow(1.0)):
			continue
		var level := Defs.zone_elevation(e["z"])
		if ah > level or bh > level:
			continue
		var a_in := Geometry2D.is_point_in_polygon(a, poly)
		var b_in := Geometry2D.is_point_in_polygon(b, poly)
		for mode: String in Defs.los_modes(e["z"]):
			if mode == "always":
				if not a_in and not b_in and Geometry._crosses(poly, a, b):
					return false
			elif mode == "hiding":
				if a_in:
					continue
				if b_in:
					if not _is_firing_dict(to, orders):
						return false
				elif Geometry._crosses(poly, a, b):
					return false
	return true


# True when an area stops this shot under the given way of blocking.
static func _mode_blocks(mode: String, poly: PackedVector2Array, m: Mover, c: Mover, orders: Dictionary) -> bool:
	if not Geometry._crosses(poly, m.pos, c.pos):
		return false
	var m_in := Geometry2D.is_point_in_polygon(m.pos, poly)
	var c_in := Geometry2D.is_point_in_polygon(c.pos, poly)
	match mode:
		"always":
			return true
		"hiding":
			# Nothing outside can see in or through, and a block inside shoots
			# out freely - but it is seen from then on once it has fired.
			if m_in:
				return false
			if c_in:
				return not _is_firing(c, orders)
			return true
	return false
