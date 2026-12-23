extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Geometry = preload("res://scripts/simulation/geometry.gd")
const Types = preload("res://scripts/simulation/sim_types.gd")
const Terrain = preload("res://scripts/simulation/terrain_effects.gd")
const World = Types.World


# Only the forward axis can deliver a wedge attack. Include the segment
# behind the point so a deep penetration retains its original entry face.
static func _wedge_face(wd: World, a: Dictionary, b: Dictionary) -> String:
	if not _all_round_contact(wd, a, b):
		return ""
	var heading := Geometry.fwd(a.rot)
	var centre: Vector2 = a.pos
	var tip := centre + heading * Geometry.span(a).y * wd.ppm * 0.5
	var size := Geometry.span(b) * wd.ppm
	var poly := Geometry.form_poly(b.pos, b.rot, size.x, size.y, b)
	var tol := minf(2.0, 0.1 * size.y)
	var touches := Geometry2D.is_point_in_polygon(tip, poly)
	for i in poly.size():
		var near := Geometry2D.get_closest_points_between_segments(centre, tip, poly[i], poly[(i + 1) % poly.size()])
		if near[0].distance_to(near[1]) <= tol:
			touches = true
			break
	if not touches:
		return ""
	return Geometry.entry_face(tip, heading, b.pos, b.rot, size.x, size.y, b)


# Compare the attacker's actual front segment with the triangle. A hit on
# the flat base is a rear attack, and the sloping edges are flanks.
static func _against_wedge(wd: World, a: Dictionary, b: Dictionary) -> String:
	var size := Geometry.span(a) * wd.ppm
	var target := Geometry.span(b) * wd.ppm
	var edge := Geometry.unit_poly(a.pos, a.rot, size.x, size.y)
	var tri := Geometry.form_poly(b.pos, b.rot, target.x, target.y, b)
	var tol := minf(2.0, 0.1 * minf(size.y, target.y))
	if Geometry.is_square(a):
		for i in edge.size():
			for j in tri.size():
				var pair := Geometry2D.get_closest_points_between_segments(edge[i], edge[(i + 1) % 4], tri[j], tri[(j + 1) % 3])
				if pair[0].distance_to(pair[1]) <= tol:
					return "front"
		return ""
	var alignment := Geometry.fwd(a.rot).dot(Geometry.fwd(b.rot))
	var nearest := Geometry2D.get_closest_point_to_segment(tri[0], edge[0], edge[1])
	if alignment < 0.0 and nearest.distance_to(tri[0]) <= tol:
		return "front"
	for i: int in [1, 0, 2]:
		var near := Geometry2D.get_closest_points_between_segments(edge[0], edge[1], tri[i], tri[(i + 1) % 3])
		if near[0].distance_to(near[1]) <= tol:
			return "rear" if i == 1 and alignment > 0.0 else "flank"
	return ""


# Does a's front edge touch b? Returns "", "front", "flank" or "rear" for
# the face of b that is being struck. A square fights on every side, and is
# struck on every side as a front.
static func front_contact(wd: World, a: Dictionary, b: Dictionary) -> String:
	if Geometry.is_wedge(a):
		return _wedge_face(wd, a, b)
	if Geometry.is_wedge(b):
		return _against_wedge(wd, a, b)
	if Geometry.is_square(a) or Geometry.is_square(b):
		return "front" if _all_round_contact(wd, a, b) else ""
	var a_pos: Vector2 = a["pos"]
	var b_pos: Vector2 = b["pos"]
	var a_fp := Geometry.span(a)
	var b_fp := Geometry.span(b)
	var a_w := a_fp.x * wd.ppm
	var a_d := a_fp.y * wd.ppm
	var b_w := b_fp.x * wd.ppm
	var b_d := b_fp.y * wd.ppm
	var tol := 0.25 * minf(a_d, b_d)
	var f := Geometry.fwd(float(a["rot"]))
	var s := Geometry.side(float(a["rot"]))
	var bf := Geometry.fwd(float(b["rot"]))
	var bs := Geometry.side(float(b["rot"]))
	var sum := Vector2.ZERO
	var count := 0
	# Probe a line just ahead of a's front edge and see how much of it lies inside b.
	for i in 11:
		var k := lerpf(-0.48, 0.48, i / 10.0)
		var rel := a_pos + f * (a_d * 0.5 + tol) + s * (a_w * k) - b_pos
		var lf := rel.dot(bf)
		var ls := rel.dot(bs)
		if absf(lf) <= b_d * 0.5 and absf(ls) <= b_w * 0.5:
			sum += Vector2(lf, ls)
			count += 1
	if count == 0:
		return ""
	var c := sum / count
	# Of the faces of b near the contact, pick the one a is driving into most squarely.
	var faces: Array = [
		["front", absf(b_d * 0.5 - c.x), -f.dot(bf)],
		["rear", absf(c.x + b_d * 0.5), f.dot(bf)],
		["flank", absf(b_w * 0.5 - c.y), -f.dot(bs)],
		["flank", absf(c.y + b_w * 0.5), f.dot(bs)],
	]
	var best := ""
	var best_score := -INF
	for near_only: bool in [true, false]:
		for fc: Array in faces:
			if near_only and float(fc[1]) > tol * 1.5:
				continue
			if float(fc[2]) > best_score:
				best_score = float(fc[2])
				best = fc[0]
		if best != "":
			break
	return best


# Whether two blocks are touching at all, from any side.
static func _all_round_contact(wd: World, a: Dictionary, b: Dictionary) -> bool:
	var fa := Geometry.span(a)
	var fb := Geometry.span(b)
	var tol := 0.25 * minf(fa.y, fb.y) * wd.ppm
	return Geometry.obb_overlap(
		a["pos"], float(a["rot"]), fa.x * wd.ppm + tol * 2.0, fa.y * wd.ppm + tol * 2.0,
		b["pos"], float(b["rot"]), fb.x * wd.ppm, fb.y * wd.ppm)


# A block's initiative. It does not change a fight itself: it decides which
# fight is settled first, so the quickest block in an engagement leads the way.
static func initiative_of(units: Dictionary, uid: int) -> float:
	var u: Dictionary = units.get(uid, {})
	return float(u.get("initiative", 0.0))


# The initiative a fight settles at: the quicker of the two blocks in it.
static func fight_initiative(units: Dictionary, e: Dictionary) -> float:
	return maxf(initiative_of(units, e["a"]), initiative_of(units, e["b"]))


# Orders the fights of a melee so the highest initiative is settled first.
# Fights that settle at the same initiative keep their old order, by unit id.
static func sort_engagements(engs: Array, units: Dictionary) -> void:
	engs.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		var xi := fight_initiative(units, x)
		var yi := fight_initiative(units, y)
		if not is_equal_approx(xi, yi):
			return xi > yi
		var xa := mini(int(x["a"]), int(x["b"]))
		var ya := mini(int(y["a"]), int(y["b"]))
		if xa != ya:
			return xa < ya
		return maxi(int(x["a"]), int(x["b"])) < maxi(int(y["a"]), int(y["b"])))


static func _engagement(wd: World, a: Dictionary, b: Dictionary, mutual: bool, kind: String) -> Dictionary:
	var a_pos: Vector2 = a["pos"]
	var b_pos: Vector2 = b["pos"]
	return {
		"a": int(a["id"]),
		"b": int(b["id"]),
		"mutual": mutual,
		"kind": kind,
		"a_elev": Terrain.height_at(wd, a_pos),
		"b_elev": Terrain.height_at(wd, b_pos),
		"a_rough": Terrain._zone_names(wd, a_pos, "rough"),
		"b_rough": Terrain._zone_names(wd, b_pos, "rough"),
		"a_horrible": Terrain._zone_names(wd, a_pos, "horrible"),
		"b_horrible": Terrain._zone_names(wd, b_pos, "horrible"),
		"a_pen": Terrain.damage_penalty(wd, a, b),
		"b_pen": Terrain.damage_penalty(wd, b, a),
		"a_adv": Terrain.defend_bonus(wd, a_pos, b_pos),
		"b_adv": Terrain.defend_bonus(wd, b_pos, a_pos),
	}


# The fight for a block that went through another rather than stopping against
# it: a is the one that went through, whether a rider or a wedge.
static func pass_through_engagement(wd: World, units: Dictionary, o: Dictionary) -> Dictionary:
	var e := _engagement(wd, units[o["a"]], units[o["b"]], bool(o["mutual"]), String(o["kind"]))
	e["overrun"] = true
	e["by"] = String(o.get("by", "cavalry"))
	return e


# How two blocks are engaged, if they are at all: who is striking whom, whether
# both sides fight, and the face struck. Returns {} when they are not touching.
static func _pair_fight(wd: World, a: Dictionary, b: Dictionary) -> Dictionary:
	var ab := front_contact(wd, a, b)
	var ba := front_contact(wd, b, a)
	if ab == "" and ba == "":
		return {}
	# A wedge's own face decides its fight. It drove in through that face, so a
	# wedge that has punched into a block's front fights it front to front,
	# while one that took it in the rear or the flank keeps its one-sided
	# attack, even though its body is now wrapped round the block.
	if Geometry.is_wedge(a) and ab != "":
		return {"a_attacks": true, "mutual": ab == "front", "kind": "front" if ab == "front" else ab}
	if Geometry.is_wedge(b) and ba != "":
		return {"a_attacks": false, "mutual": ba == "front", "kind": "front" if ba == "front" else ba}
	if (ab != "" and ba != "") or ab == "front" or ba == "front":
		return {"a_attacks": true, "mutual": true, "kind": "front"}
	if ab != "":
		return {"a_attacks": true, "mutual": false, "kind": ab}
	return {"a_attacks": false, "mutual": false, "kind": ba}


# For one-sided fights "a" is always the attacker.
static func find_engagements(state: Dictionary) -> Array:
	var wd := Terrain.make_world(state)
	var units: Dictionary = state["units"]
	var ids: Array = units.keys()
	ids.sort()
	var out: Array = []
	for i in ids.size():
		for j in range(i + 1, ids.size()):
			var a: Dictionary = units[ids[i]]
			var b: Dictionary = units[ids[j]]
			if Defs.allied(wd.allies, a["team"], b["team"]):
				continue
			var f := _pair_fight(wd, a, b)
			if f.is_empty():
				continue
			if bool(f["a_attacks"]):
				out.append(_engagement(wd, a, b, bool(f["mutual"]), String(f["kind"])))
			else:
				out.append(_engagement(wd, b, a, bool(f["mutual"]), String(f["kind"])))
	sort_engagements(out, units)
	return out
