extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const TerrainData = preload("res://scripts/core/terrain_data.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const World = Types.World
const Mover = Types.Mover


static func make_world(state: Dictionary) -> World:
	var wd := World.new()
	var mp: Dictionary = state["map"]
	wd.units = state.get("units", {})
	for weld: Array in state.get("welds", []):
		for id: int in weld:
			if wd.units.has(id) and not Defs.is_routing(wd.units[id]) and not Geometry.is_square(wd.units[id]):
				wd.weld_by_unit[id] = weld
	wd.spot_mu = float(mp.get("spot_mu", 0.0))
	wd.rect = Rect2(0.0, 0.0, float(mp["w"]), float(mp["h"]))
	wd.ppm = float(mp["w"]) / maxf(float(mp["width_mu"]), 0.001)
	wd.rulings = state.get("breakthroughs", {})
	wd.allies = state.get("allies", [])
	for z: Dictionary in state["zones"]:
		var poly: PackedVector2Array = z["poly"]
		if poly.size() < 3:
			continue
		var bb := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			bb = bb.expand(p)
		var e := {"z": z, "poly": poly, "bb": bb.grow(0.01)}
		wd.zones.append(e)
		if z.type in ["impassable","building"]:
			wd.imp.append(e)
		if float(z.get("adv_defend", 0.0)) != 0.0:
			wd.adv.append(e)
		if not Defs.los_modes(z).is_empty():
			wd.blocks.append(e)
	return wd


static func zones_at(wd: World, p: Vector2) -> Array:
	var out: Array = []
	for e: Dictionary in wd.nearby(p,false):
		var bb: Rect2 = e["bb"]
		if bb.has_point(p) and Geometry2D.is_point_in_polygon(p, e["poly"]):
			out.append(e["z"])
	return out


static func terrain_info(wd: World, p: Vector2, u: Dictionary) -> Dictionary:
	var pen := 0.0
	var stam := 0.0
	var h := 0.0
	var climb := 0.0
	for z: Dictionary in zones_at(wd, p):
		if z["type"] == "impassable":
			continue
		pen += float(z[TerrainData.class_key(u, "pen")])
		stam += float(z[TerrainData.class_key(u, "stam")])
		var e := Defs.zone_elevation(z)
		if e > h:
			h = e
			climb = float(z[TerrainData.class_key(u, "climb")])
	return {"pen": clampf(pen / 100.0, -1.0, 0.9), "stam": maxf(stam, 0.0), "h": h, "climb": climb}


# Elevation of a point: a height's level, or half a level less on a slope.
static func height_at(wd: World, p: Vector2) -> float:
	var h := 0.0
	for z: Dictionary in zones_at(wd, p):
		h = maxf(h, Defs.zone_elevation(z))
	return h


# Extra damage a unit at "from" deals to one at "to": the sum of the
# defender's advantage of every area that holds the first but not the second.
static func defend_bonus(wd: World, from: Vector2, to: Vector2) -> float:
	var bonus := 0.0
	for e: Dictionary in wd.adv:
		var bb: Rect2 = e["bb"]
		var poly: PackedVector2Array = e["poly"]
		if not bb.has_point(from) or not Geometry2D.is_point_in_polygon(from, poly):
			continue
		if bb.has_point(to) and Geometry2D.is_point_in_polygon(to, poly):
			continue
		bonus += float(e["z"]["adv_defend"])
	return bonus


static func hits_impassable(wd: World, pos: Vector2, rot: float, w: float, d: float, as_wedge: bool = false, access: Array = []) -> bool:
	if wd.imp.is_empty():
		return false
	var nearby := wd.nearby(pos,true,(w+d)*0.5)
	if nearby.is_empty(): return false
	var shape := Geometry._shape_poly(pos, rot, w * 0.98, d * 0.98, as_wedge)
	var sbb := Rect2(shape[0], Vector2.ZERO)
	for p: Vector2 in shape:
		sbb = sbb.expand(p)
	var pts: Array[Vector2] = [pos]
	for p: Vector2 in shape:
		pts.append(p)
	if not as_wedge:
		var f := Geometry.fwd(rot) * d * 0.49
		var s := Geometry.side(rot) * w * 0.49
		pts.append_array([pos + f, pos - f, pos + s, pos - s])
	for e: Dictionary in nearby:
		var bb: Rect2 = e["bb"]
		if not bb.intersects(sbb):
			continue
		if not access.is_empty() and e.has("z") and e.z.type=="building" and e.z.id in access: continue
		var poly: PackedVector2Array = e["poly"]
		for p in pts:
			if bb.has_point(p) and Geometry2D.is_point_in_polygon(p, poly):
				return true
		for i in shape.size():
			if Geometry._crosses(poly, shape[i], shape[(i + 1) % shape.size()]):
				return true
		# Catch tiny boulders wholly enclosed inside the block's footprint.
		for vp: Vector2 in poly:
			if sbb.has_point(vp) and Geometry2D.is_point_in_polygon(vp, shape):
				return true
	return false


# Extra reach (in MU) a block gets for the ground it stands on: two movement
# units for every level of height, so a slope gives half of that per level.
static func height_reach_at(h: float) -> float:
	return h * 2.0


static func height_reach(wd: World, u: Dictionary) -> float:
	return height_reach_at(height_at(wd, u["pos"]))


# The reach a shooter loses firing up at a target on higher ground: two
# movement units for every level of height the target stands above it, so a
# slope half a level up costs 1 MU of that.
static func height_penalty(m: Mover, c: Mover) -> float:
	return maxf(c.height - m.height, 0.0) * 2.0


static func _zone_names(wd: World, p: Vector2, type: String) -> Array:
	var out: Array = []
	for z: Dictionary in zones_at(wd, p):
		if z.type==type or (type=="rough" and z.type in ["woods","brush"]):
			out.append(Defs.zone_label(z))
	return out


# Terrain the unit stands in counts against it. A height or slope instead
# counts against whoever is fighting up into it from lower ground. A block can
# also carry its own bonus or penalty for each kind of terrain it fights in.
static func damage_penalty(wd: World, u: Dictionary, foe: Dictionary) -> float:
	var pen := 0.0
	var key := TerrainData.class_key(u, "dmg")
	for z: Dictionary in zones_at(wd, u["pos"]):
		if Defs.zone_elevation(z) <= 0.0:
			pen += float(z[key])
		pen -= float(u.get("terr_" + str(z["type"]), 0.0))
	var my_h := height_at(wd, u["pos"])
	var top: Dictionary = {}
	for z: Dictionary in zones_at(wd, foe["pos"]):
		var e := Defs.zone_elevation(z)
		if e > my_h and (top.is_empty() or e > Defs.zone_elevation(top)):
			top = z
	if not top.is_empty():
		pen += float(top[key])
	return pen
