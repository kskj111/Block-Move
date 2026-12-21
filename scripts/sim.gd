extends RefCounted

# Rules engine. Everything here is plain data in, plain data out, so the same
# code drives the order preview on every client and the turn resolution on the host.
# All positions are in map pixels; unit stats are in movement units (MU).

const Defs = preload("res://scripts/defs.gd")

const DT := 1.0 / 30.0
const MAX_TIME := 240.0
const OVERLAP_EPS := 0.05

# Friendly blocks closer than this (in MU) count as locked together, and may
# swing through one another while turning on the spot.
const LINK_GAP := 0.75
const SETTLE_TIME := 0.5
const SETTLE_PASSES := 12

# How far allies may overlap while moving, in MU. A little slack at the edges
# keeps tight formations from jamming; they can never work further in.
const FRIEND_SLACK := 0.25
const SLACK_EPS := 0.001
# A move shorter than this (in pixels) is a block grinding against something
# rather than getting anywhere, so it does not count as progress.
const CREEP_EPS := 0.05

# How far a blocked routing block shoves the block in its way, in MU. Small
# enough that it cannot get through in one turn, but it grinds out room to
# escape over several turns.
const ROUT_SHOVE := 0.5

const HIT_NONE := 0
const HIT_UNIT := 1
const HIT_TERRAIN := 2


class Mover:
	extends RefCounted
	var id := 0
	var u: Dictionary
	var team := ""
	var pos := Vector2.ZERO
	var rot := 0.0
	var w := 0.0
	var d := 0.0
	var rad := 0.0
	var steps: Array = []
	var si := 0
	var stage := 0
	var budget := 1.0
	var stam := 0.0
	# Breakthroughs already paid for, MU lost to them, and how far this block
	# has travelled in one continuous run.
	var paid := {}
	var broke := 0.0
	var moved := 0.0
	var moved_fwd := 0.0
	var pre_pos := Vector2.ZERO
	var pre_rot := 0.0
	var pre_moved := 0.0
	var pre_moved_fwd := 0.0
	var pre_stam := 0.0
	var height := 0.0
	var rout := false
	var rout_dir := Vector2.ZERO
	var stopped_by: Mover = null
	var skip_turn := false
	var ti: Dictionary = {}
	var halted := false
	var done := false
	var blocked := false
	var progressed := false
	var acted := false
	var acting := false
	var dirty := false
	var marks: Array = []
	var frames := PackedFloat32Array()
	var last_t := 0.0
	var last_pos := Vector2.ZERO
	var last_rot := 0.0


class World:
	extends RefCounted
	var ppm := 1.0
	var rect := Rect2()
	var zones: Array = []
	var imp: Array = []
	var adv: Array = []
	var blocks: Array = []
	# The pairs of sides the Game Master has allied; everyone else is an enemy.
	var allies: Array = []
	var hit_kind := 0
	var hit_other: Mover = null
	# The Game Master's rulings on wedges breaking through, keyed "wedge:foe":
	# "through" or "stop". A wedge driving into a block with no ruling yet is
	# noted in attempts so the Game Master can be asked about it.
	var rulings := {}
	# Pre-damage breakthrough MU costs shown to the Game Master, keyed "wedge:foe",
	# so applying breakthrough damage before resuming never changes the cost.
	var preset_costs := {}
	var attempts := {}
	# Set the moment a wedge meets a block nobody has ruled on yet, so the
	# movement stops there and the Game Master can be asked.
	var held_up := false
	# False while the movement is a follow-through rather than the ordered
	# movement itself, where there is nobody to ask and nothing should stall.
	var asks := true


class MoveCtx:
	extends RefCounted
	var wd: World
	var movers: Array = []
	var by_id := {}
	var orders := {}
	var hits := {}
	var shots: Array = []
	var overlapped := {}
	var clusters: Array = []
	var found := {}
	var t := 0.0
	var tick := 0


# A welded cluster on the move: the leading block carries the rest, so the
# cluster keeps its shape, and anything that stops one block stops them all.
class Cluster:
	extends RefCounted
	var anchor: Mover
	var anchor_pos := Vector2.ZERO
	var anchor_rot := 0.0
	var members: Array = []


# ---------------------------------------------------------------- geometry

static func fwd(rot: float) -> Vector2:
	return Vector2(cos(rot), sin(rot))


static func side(rot: float) -> Vector2:
	return Vector2(-sin(rot), cos(rot))


# Corners in order: front-left, front-right, rear-right, rear-left.
static func unit_poly(pos: Vector2, rot: float, w: float, d: float) -> PackedVector2Array:
	var f := fwd(rot) * (d * 0.5)
	var s := side(rot) * (w * 0.5)
	return PackedVector2Array([pos + f - s, pos + f + s, pos - f + s, pos - f - s])


# A wedge's outline: its point to the front, its base across the rear, made a
# little longer than the block and a little narrower at the back.
static func wedge_poly(pos: Vector2, rot: float, w: float, d: float) -> PackedVector2Array:
	var s := maxf(w, d)
	var f := fwd(rot) * (s * 0.5)
	var sd := side(rot) * (s * Defs.WEDGE_BACK * 0.5)
	return PackedVector2Array([pos + f, pos - f + sd, pos - f - sd])


# The outline a block is drawn with, which follows its formation: a square in
# square, a triangle in wedge, otherwise the plain rectangle.
static func form_poly(pos: Vector2, rot: float, w: float, d: float, u: Dictionary) -> PackedVector2Array:
	if is_wedge(u):
		return wedge_poly(pos, rot, w, d)
	if is_square(u):
		var s := maxf(w, d)
		return unit_poly(pos, rot, s, s)
	return unit_poly(pos, rot, w, d)


static func point_in_unit(p: Vector2, pos: Vector2, rot: float, w: float, d: float) -> bool:
	var r := p - pos
	return absf(r.dot(fwd(rot))) <= d * 0.5 and absf(r.dot(side(rot))) <= w * 0.5


static func point_in_shape(p: Vector2, pos: Vector2, rot: float, w: float, d: float, u: Dictionary) -> bool:
	if is_wedge(u):
		return Geometry2D.is_point_in_polygon(p, wedge_poly(pos, rot, w, d))
	return point_in_unit(p, pos, rot, w, d)


static func _shape_poly(pos: Vector2, rot: float, w: float, d: float, as_wedge: bool) -> PackedVector2Array:
	return wedge_poly(pos, rot, w, d) if as_wedge else unit_poly(pos, rot, w, d)


static func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	var n := poly.size()
	for i in n:
		var p := poly[i]
		var q := poly[(i + 1) % n]
		a += p.x * q.y - q.x * p.y
	return absf(a) * 0.5


# True when two shapes (rectangle or wedge triangle) overlap beyond OVERLAP_EPS.
static func _shapes_overlap(p1: Vector2, r1: float, w1: float, d1: float, w1_wedge: bool,
		p2: Vector2, r2: float, w2: float, d2: float, w2_wedge: bool) -> bool:
	if not obb_overlap(p1, r1, w1, d1, p2, r2, w2, d2):
		return false
	if not w1_wedge and not w2_wedge:
		return true
	var poly1 := _shape_poly(p1, r1, w1, d1, w1_wedge)
	var poly2 := _shape_poly(p2, r2, w2, d2, w2_wedge)
	for hit: PackedVector2Array in Geometry2D.intersect_polygons(poly1, poly2):
		if _poly_area(hit) > maxf(OVERLAP_EPS * 20.0, 0.5):
			return true
	return false


static func _shape_in_rect(r: Rect2, pos: Vector2, rot: float, w: float, d: float, as_wedge: bool) -> bool:
	var poly := _shape_poly(pos, rot, w, d, as_wedge)
	var expanded := r.grow(OVERLAP_EPS)
	for p: Vector2 in poly:
		if not expanded.has_point(p):
			return false
	return true


static func _seg_hits_poly(a: Vector2, b: Vector2, poly: PackedVector2Array) -> bool:
	if Geometry2D.is_point_in_polygon(a, poly) or Geometry2D.is_point_in_polygon(b, poly):
		return true
	return _crosses(poly, a, b)


static func obb_overlap(p1: Vector2, r1: float, w1: float, d1: float, p2: Vector2, r2: float, w2: float, d2: float) -> bool:
	var f1 := fwd(r1)
	var s1 := side(r1)
	var f2 := fwd(r2)
	var s2 := side(r2)
	var dv := p2 - p1
	for ax: Vector2 in [f1, s1, f2, s2]:
		var ra := absf(ax.dot(f1)) * d1 * 0.5 + absf(ax.dot(s1)) * w1 * 0.5
		var rb := absf(ax.dot(f2)) * d2 * 0.5 + absf(ax.dot(s2)) * w2 * 0.5
		if absf(dv.dot(ax)) > ra + rb - OVERLAP_EPS:
			return false
	return true


static func seg_hits_box(a: Vector2, b: Vector2, pos: Vector2, rot: float, w: float, d: float) -> bool:
	var f := fwd(rot)
	var s := side(rot)
	var a2 := Vector2((a - pos).dot(f), (a - pos).dot(s))
	var b2 := Vector2((b - pos).dot(f), (b - pos).dot(s))
	var dv := b2 - a2
	var half := Vector2(d * 0.5, w * 0.5)
	var t0 := 0.0
	var t1 := 1.0
	for axis in 2:
		var p0: float = a2[axis]
		var dd: float = dv[axis]
		var h: float = half[axis]
		if absf(dd) < 1e-9:
			if absf(p0) > h:
				return false
		else:
			var ta := (-h - p0) / dd
			var tb := (h - p0) / dd
			if ta > tb:
				var tmp := ta
				ta = tb
				tb = tmp
			t0 = maxf(t0, ta)
			t1 = minf(t1, tb)
			if t0 > t1:
				return false
	return true


# ------------------------------------------------------------------ world

static func make_world(state: Dictionary) -> World:
	var wd := World.new()
	var mp: Dictionary = state["map"]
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
		if z["type"] == "impassable":
			wd.imp.append(e)
		if float(z.get("adv_defend", 0.0)) != 0.0:
			wd.adv.append(e)
		if not Defs.los_modes(z).is_empty():
			wd.blocks.append(e)
	return wd


static func zones_at(wd: World, p: Vector2) -> Array:
	var out: Array = []
	for e: Dictionary in wd.zones:
		var bb: Rect2 = e["bb"]
		if bb.has_point(p) and Geometry2D.is_point_in_polygon(p, e["poly"]):
			out.append(e["z"])
	return out


# Cavalry has its own movement and damage columns; stamina and climbing
# only distinguish heavy from light.
static func class_key(u: Dictionary, kind: String) -> String:
	if (kind == "pen" or kind == "dmg") and u["branch"] == "cavalry":
		return kind + "_cav"
	return kind + ("_heavy" if u["heavy"] else "_light")


static func terrain_info(wd: World, p: Vector2, u: Dictionary) -> Dictionary:
	var pen := 0.0
	var stam := 0.0
	var h := 0.0
	var climb := 0.0
	for z: Dictionary in zones_at(wd, p):
		if z["type"] == "impassable":
			continue
		pen += float(z[class_key(u, "pen")])
		stam += float(z[class_key(u, "stam")])
		var e := Defs.zone_elevation(z)
		if e > h:
			h = e
			climb = float(z[class_key(u, "climb")])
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


static func hits_impassable(wd: World, pos: Vector2, rot: float, w: float, d: float, as_wedge: bool = false) -> bool:
	if wd.imp.is_empty():
		return false
	var shape := _shape_poly(pos, rot, w * 0.98, d * 0.98, as_wedge)
	var sbb := Rect2(shape[0], Vector2.ZERO)
	for p: Vector2 in shape:
		sbb = sbb.expand(p)
	var pts: Array[Vector2] = [pos]
	for p: Vector2 in shape:
		pts.append(p)
	if not as_wedge:
		var f := fwd(rot) * d * 0.49
		var s := side(rot) * w * 0.49
		pts.append_array([pos + f, pos - f, pos + s, pos - s])
	for e: Dictionary in wd.imp:
		var bb: Rect2 = e["bb"]
		if not bb.intersects(sbb):
			continue
		var poly: PackedVector2Array = e["poly"]
		for p in pts:
			if bb.has_point(p) and Geometry2D.is_point_in_polygon(p, poly):
				return true
		for i in shape.size():
			if _crosses(poly, shape[i], shape[(i + 1) % shape.size()]):
				return true
		# Catch tiny boulders wholly enclosed inside the block's footprint.
		for vp: Vector2 in poly:
			if sbb.has_point(vp) and Geometry2D.is_point_in_polygon(vp, shape):
				return true
	return false


# --------------------------------------------------------------- movement

static func make_mover(wd: World, u: Dictionary, steps: Array) -> Mover:
	var m := Mover.new()
	m.id = int(u["id"])
	m.u = u
	m.team = u["team"]
	m.pos = u["pos"]
	m.rot = float(u["rot"])
	var fp := span(u)
	m.w = fp.x * wd.ppm
	m.d = fp.y * wd.ppm
	m.rad = 0.5 * sqrt(m.w * m.w + m.d * m.d) + 1.0
	m.steps = steps
	m.ti = terrain_info(wd, m.pos, u)
	m.height = float(m.ti["h"])
	m.done = steps.is_empty()
	m.last_pos = m.pos
	m.last_rot = m.rot
	m.frames = PackedFloat32Array([0.0, m.pos.x, m.pos.y, m.rot])
	return m


# A square stands its ground and fights on every side. A wedge drives into the
# block in front of it.
static func is_square(u: Dictionary) -> bool:
	return str(u.get("formation", "line")) == "square"


static func is_wedge(u: Dictionary) -> bool:
	return str(u.get("formation", "line")) == "wedge"


# The space a block actually takes up, which follows its formation: a square
# stands as a square, and a wedge reaches further forward and is narrower at
# the back. Everything that measures or collides with a block uses this, so the
# footprint is the size the block is drawn.
static func span(u: Dictionary) -> Vector2:
	var w := float(u["w"])
	var d := float(u["d"])
	if is_wedge(u) or is_square(u):
		var s := maxf(w, d)
		return Vector2(s * Defs.WEDGE_BACK, s) if is_wedge(u) else Vector2(s, s)
	return Vector2(w, d)


static func _can_overrun(m: Mover) -> bool:
	return m.u["branch"] == "cavalry" and not m.rout and not Defs.is_routing(m.u)


# True when these two blocks are on the same side, allies included.
static func _friends(wd: World, a: Mover, b: Mover) -> bool:
	return Defs.allied(wd.allies, a.team, b.team)


static func _linked(m: Mover, o: Mover, ppm: float) -> bool:
	var tol := LINK_GAP * ppm
	return obb_overlap(m.pos, m.rot, m.w + tol * 2.0, m.d + tol * 2.0, o.pos, o.rot, o.w, o.d)


# True when two blocks are touching: their boxes overlap, or come within the
# link gap, so a packed formation counts as one mass.
static func touching(wd: World, a: Dictionary, b: Dictionary) -> bool:
	var tol := LINK_GAP * wd.ppm
	var fa := span(a)
	var fb := span(b)
	return obb_overlap(
		a["pos"], float(a["rot"]), fa.x * wd.ppm + tol * 2.0, fa.y * wd.ppm + tol * 2.0,
		b["pos"], float(b["rot"]), fb.x * wd.ppm, fb.y * wd.ppm)


# True when the given blocks form one connected mass, each touching another.
static func all_touching(wd: World, units: Dictionary, ids: Array) -> bool:
	if ids.size() < 2:
		return false
	for uid: int in ids:
		if not units.has(uid):
			return false
	var seen := {ids[0]: true}
	var queue: Array = [ids[0]]
	while not queue.is_empty():
		var uid: int = queue.pop_front()
		for other: int in ids:
			if seen.has(other):
				continue
			if touching(wd, units[uid], units[other]):
				seen[other] = true
				queue.append(other)
	return seen.size() == ids.size()


# How far a block of m's size, placed at pos and facing rot, reaches into o.
static func _depth_into(m: Mover, pos: Vector2, rot: float, o: Mover) -> float:
	var dv := o.pos - pos
	var depth := INF
	for ax: Vector2 in [fwd(rot), side(rot), fwd(o.rot), side(o.rot)]:
		var ra := absf(ax.dot(fwd(rot))) * m.d * 0.5 + absf(ax.dot(side(rot))) * m.w * 0.5
		var rb := absf(ax.dot(fwd(o.rot))) * o.d * 0.5 + absf(ax.dot(side(o.rot))) * o.w * 0.5
		depth = minf(depth, ra + rb - absf(dv.dot(ax)))
	return maxf(depth, 0.0)


# A block may overlap an ally by a little at the edges, or keep (or ease) an
# overlap it already has, but it may never push further in. That is enough
# slack for a tight formation to jostle through a move or a turn against a
# neighbour without jamming, and never enough to walk through a friend.
static func _leeway(m: Mover, pos: Vector2, rot: float, o: Mover, ppm: float) -> bool:
	var depth := _depth_into(m, pos, rot, o)
	if depth <= FRIEND_SLACK * ppm + OVERLAP_EPS:
		return true
	return depth <= _depth_into(m, m.pos, m.rot, o) + SLACK_EPS


# A wedge may drive into an enemy block up to its back, but no further, and
# not out past the enemy's flank.
static func _wedge_may_enter(m: Mover, pos: Vector2, rot: float, o: Mover) -> bool:
	var point := pos + fwd(rot) * (m.d * 0.5)
	var rel := point - o.pos
	return rel.dot(fwd(o.rot)) >= -(o.d * 0.5) and absf(rel.dot(side(o.rot))) <= (o.w + m.w) * 0.5


static func _break_key(a: int, b: int) -> String:
	return "%d:%d" % [a, b]


# How hard a block is to shift: its density, doubled when it is heavy and the
# other side is light, plus what is left of its stamina, organization and
# morale.
static func breakthrough_weight(u: Dictionary, other: Dictionary) -> float:
	var den := float(u.get("density", 0.0))
	if bool(u.get("heavy", false)) and not bool(other.get("heavy", false)):
		den *= 2.0
	return den + float(u["stamina"]) + float(u["org"]) + float(u["morale"])


# What breaking through a block costs the wedge: one MU for every point the
# block has over it, so a fresh dense block can bog a wedge right down.
static func breakthrough_cost(wedge: Dictionary, foe: Dictionary) -> float:
	return maxf(0.0, breakthrough_weight(foe, wedge) - breakthrough_weight(wedge, foe))


# "rotating" is true for a turn on the spot, where a block packed against its
# friends is let through them so the whole block can turn together.
static func _hit(m: Mover, pos: Vector2, rot: float, wd: World, others: Array, rotating: bool = false) -> int:
	wd.hit_other = null
	var mw := is_wedge(m.u)
	if not _shape_in_rect(wd.rect, pos, rot, m.w, m.d, mw) and _shape_in_rect(wd.rect, m.pos, m.rot, m.w, m.d, mw):
		return HIT_TERRAIN
	if hits_impassable(wd, pos, rot, m.w, m.d, mw) and not hits_impassable(wd, m.pos, m.rot, m.w, m.d, mw):
		return HIT_TERRAIN
	var friend: Mover = null
	for o: Mover in others:
		if o == m:
			continue
		var rr := m.rad + o.rad
		if pos.distance_squared_to(o.pos) > rr * rr:
			continue
		if rotating and _friends(wd, o, m) and _linked(m, o, wd.ppm):
			continue
		# Cavalry rides through routed enemies instead of stopping against them.
		if not _friends(wd, o, m) and _can_overrun(m) and Defs.is_routing(o.u):
			continue
		var ow := is_wedge(o.u)
		if not _shapes_overlap(pos, rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			continue
		if _friends(wd, o, m) and _leeway(m, pos, rot, o, wd.ppm):
			continue
		# A wedge drives into the block in front of it. Ruled through, it passes
		# right through and out the far side, paying for it in movement; ruled
		# against, it is stopped like any other block. With nothing ruled on it
		# yet, a genuine drive into the block is noted and the whole movement
		# stops there so the Game Master can be asked. A wedge that is running
		# away is just a fleeing mass, so it is stopped like any other block.
		if not _friends(wd, o, m) and mw and not m.rout and not Defs.is_routing(m.u):
			var key := _break_key(m.id, o.id)
			var ruling := String(wd.rulings.get(key, ""))
			if ruling == "stop":
				wd.hit_other = o
				return HIT_UNIT
			if ruling == "through":
				if not m.paid.has(key):
					m.paid[key] = true
					var cost := float(wd.preset_costs.get(key, breakthrough_cost(m.u, o.u)))
					if cost > 0.0:
						m.budget = maxf(m.budget - cost / maxf(float(m.u["move"]), 0.001), 0.0)
						m.broke += cost
				continue
			# Allow an already-overlapping wedge to pull out without stalling.
			if _shapes_overlap(m.pos, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow) \
					and _depth_into(m, pos, rot, o) < _depth_into(m, m.pos, m.rot, o) - SLACK_EPS:
				continue
			if _wedge_may_enter(m, pos, rot, o) and wd.asks:
				wd.attempts[key] = {"a": m.id, "b": o.id}
				wd.held_up = true
				continue
		# Units that already overlap (placed that way by the GM) may separate.
		if not _friends(wd, o, m) and not mw and _shapes_overlap(m.pos, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			continue
		if not _friends(wd, o, m):
			wd.hit_other = o
			return HIT_UNIT
		if friend == null:
			friend = o
	if friend != null:
		wd.hit_other = friend
		return HIT_UNIT
	return HIT_NONE


# Returns how much of the attempted change is possible (0..1) and leaves the
# reason for any shortfall in wd.hit_kind / wd.hit_other.
static func _resolve(m: Mover, to_pos: Vector2, to_rot: float, wd: World, others: Array, rotating: bool = false) -> float:
	var kind := _hit(m, to_pos, to_rot, wd, others, rotating)
	if kind == HIT_UNIT:
		var o: Mover = wd.hit_other
		# Let the other unit take its own step first, so a unit that is
		# pulling away is not pinned just because it is processed later.
		if not o.acted and not o.acting:
			_act(o, wd, others)
			# If o halted m during its recursive step, stop immediately instead
			# of moving m on after it was marked halted.
			if m.halted or m.done:
				wd.hit_kind = HIT_UNIT
				wd.hit_other = o
				return 0.0
			kind = _hit(m, to_pos, to_rot, wd, others, rotating)
	if kind == HIT_NONE:
		wd.hit_kind = HIT_NONE
		wd.hit_other = null
		return 1.0
	var last_kind := kind
	var last_other: Mover = wd.hit_other
	var lo := 0.0
	var hi := 1.0
	# Four halvings put the stop within a sixteenth of one tick's step, which
	# is a small fraction of a pixel. More than that is wasted work.
	for i in 4:
		var mid := (lo + hi) * 0.5
		var k := _hit(m, m.pos.lerp(to_pos, mid), lerp_angle(m.rot, to_rot, mid), wd, others, rotating)
		if k == HIT_NONE:
			lo = mid
		else:
			hi = mid
			last_kind = k
			last_other = wd.hit_other
	wd.hit_kind = last_kind
	wd.hit_other = last_other
	return lo


static func _blocked(m: Mover, wd: World) -> float:
	if wd.hit_kind == HIT_TERRAIN:
		m.blocked = true
		m.done = true
	elif wd.hit_kind == HIT_UNIT:
		var o: Mover = wd.hit_other
		m.stopped_by = o
		if not _friends(wd, o, m):
			m.halted = true
			# Cavalry is not stopped by a routed block that runs into it.
			if not (_can_overrun(o) and Defs.is_routing(m.u)):
				o.halted = true
		elif o.done or o.halted or o.blocked or o.stopped_by == m:
			# Waiting on a friend only helps while that friend might still
			# move. Once it has finished, or the two are wedged on each
			# other, going on trying just burns the rest of the phase - which
			# is what made a block jostle against a neighbour for seconds.
			m.done = true
	return -1.0


# Both _turn and _move return the time they used, or -1 when the unit can
# do nothing more this tick.
static func _turn(m: Mover, want: float, time_left: float, wd: World, others: Array) -> float:
	var diff := angle_difference(m.rot, want)
	var rem := absf(diff)
	if rem < 1e-4:
		m.rot = want
		return 0.0
	var tspeed := deg_to_rad(float(m.u["turn_speed"]))
	if tspeed <= 0.0:
		m.done = true
		return -1.0
	var cost_per_rad := 0.0
	var tc := float(m.u["turn_cost"])
	if tc > 0.0:
		var mv := float(m.u["move"])
		if mv <= 0.0:
			m.done = true
			return -1.0
		cost_per_rad = (tc / mv) / (PI * 0.5)
	var step := minf(rem, tspeed * time_left)
	if cost_per_rad > 0.0:
		var afford := m.budget / cost_per_rad
		if afford < 1e-4:
			m.done = true
			return -1.0
		step = minf(step, afford)
	var full := step >= rem - 1e-9
	var new_rot := want if full else m.rot + signf(diff) * step
	var frac := _resolve(m, m.pos, new_rot, wd, others, true)
	if frac > 0.0:
		m.rot = new_rot if frac >= 1.0 else m.rot + signf(diff) * step * frac
		m.budget = maxf(m.budget - step * frac * cost_per_rad, 0.0)
		m.progressed = true
		m.dirty = true
	if wd.hit_kind == HIT_NONE:
		return step / tspeed
	# A routing block that has no room to finish turning runs anyway.
	if m.rout and wd.hit_kind == HIT_UNIT:
		m.skip_turn = true
		return 0.0
	return _blocked(m, wd)


static func _move(m: Mover, target: Vector2, back: bool, time_left: float, wd: World, others: Array) -> float:
	var to := target - m.pos
	var rem := to.length()
	if rem < 1e-4:
		m.pos = target
		return 0.0
	var dir := to / rem
	var mult := 1.0 - float(m.ti["pen"])
	var spd := float(m.u["back_speed"] if back else m.u["speed"]) * wd.ppm
	var allow := float(m.u["back"] if back else m.u["move"]) * wd.ppm
	if spd <= 0.0 or allow <= 0.0:
		m.done = true
		return -1.0
	var afford := m.budget * allow * mult
	if afford < 0.01:
		m.done = true
		return -1.0
	var step := minf(minf(rem, spd * mult * time_left), afford)
	var full := step >= rem - 1e-6
	var np := target if full else m.pos + dir * step
	var frac := _resolve(m, np, m.rot, wd, others)
	if frac > 0.0:
		var moved := step * frac
		m.pos = np if frac >= 1.0 else m.pos + dir * moved
		m.budget = maxf(m.budget - moved / (allow * mult), 0.0)
		m.moved += moved / wd.ppm
		if not back and not m.rout:
			m.moved_fwd += moved / wd.ppm
		m.stam += (moved / wd.ppm) * float(m.ti["stam"])
		m.ti = terrain_info(wd, m.pos, m.u)
		var h := float(m.ti["h"])
		if h > m.height:
			m.stam += float(m.ti["climb"])
		m.height = h
		# Grinding against a neighbour a tiny fraction of a pixel at a time keeps
		# the movement phase running long after everyone has really stopped.
		# Scale the threshold down for legitimately slow full-speed steps.
		var eps := minf(CREEP_EPS, maxf(step * 0.5, 1e-4))
		if moved > eps:
			m.progressed = true
		m.dirty = true
	if wd.hit_kind == HIT_NONE:
		return step / (spd * mult)
	return _blocked(m, wd)


static func _next_step(m: Mover) -> void:
	m.marks.append([m.pos, m.rot])
	m.si += 1
	m.stage = 0
	m.skip_turn = false


# Each order step is: turn towards the checkpoint, travel to it, then
# optionally turn to a final facing.
static func advance(m: Mover, dt: float, wd: World, others: Array) -> void:
	if m.done or m.halted:
		return
	var time_left := dt
	var guard := 0
	while time_left > 1e-6 and not m.done and not m.halted and guard < 16:
		guard += 1
		if m.si >= m.steps.size():
			m.done = true
			break
		var st: Dictionary = m.steps[m.si]
		var target: Vector2 = st["p"]
		var back: bool = st["back"]
		var used := 0.0
		if m.stage == 0:
			var to := target - m.pos
			if to.length() < 0.01:
				m.stage = 2
				continue
			var want := to.angle() + (PI if back else 0.0)
			used = _turn(m, want, time_left, wd, others)
			if used < 0.0:
				break
			if m.skip_turn or absf(angle_difference(m.rot, want)) < 1e-4:
				m.stage = 1
		elif m.stage == 1:
			used = _move(m, target, back, time_left, wd, others)
			if used < 0.0:
				break
			if m.pos.distance_to(target) < 0.01:
				m.stage = 2
		else:
			if st["face"] == null:
				_next_step(m)
				continue
			var face := float(st["face"])
			used = _turn(m, face, time_left, wd, others)
			if used < 0.0:
				break
			if absf(angle_difference(m.rot, face)) < 1e-4:
				_next_step(m)
		time_left -= used
	if m.si >= m.steps.size():
		m.done = true


static func _act(m: Mover, wd: World, others: Array) -> void:
	m.acting = true
	advance(m, DT, wd, others)
	m.acting = false
	m.acted = true


# Follows one unit's orders with nothing else on the field. Used to draw
# the plotted route and to clip checkpoints to what the unit can reach.
static func walk(wd: World, u: Dictionary, steps: Array) -> Dictionary:
	return _walk_result(make_mover(wd, u, steps), wd)


# The same preview for a routing block's forced move.
static func walk_rout(wd: World, units: Dictionary, u: Dictionary) -> Dictionary:
	return _walk_result(make_rout_mover(wd, units, u), wd)


# Direction leading away from the enemy, with nearer enemies counting for more.
# Allies are not run from.
static func rout_direction(allies: Array, units: Dictionary, u: Dictionary) -> Vector2:
	var pos: Vector2 = u["pos"]
	var away := Vector2.ZERO
	var any := false
	for id: int in units:
		var o: Dictionary = units[id]
		if Defs.allied(allies, o["team"], u["team"]):
			continue
		any = true
		var d: Vector2 = pos - o["pos"]
		var dist := maxf(d.length(), 1.0)
		away += d / (dist * dist * dist)
	if not any:
		return Vector2.ZERO
	if away.length() < 1e-12:
		return -fwd(float(u["rot"]))
	return away.normalized()


# A block with no morale left ignores its orders and runs in a straight line.
static func make_rout_mover(wd: World, units: Dictionary, u: Dictionary) -> Mover:
	var dir := rout_direction(wd.allies, units, u)
	if dir == Vector2.ZERO:
		return make_mover(wd, u, [])
	var pos: Vector2 = u["pos"]
	var reach := (float(u["move"]) + 1.0) * wd.ppm * 3.0
	var m := make_mover(wd, u, [{"p": pos + dir * reach, "back": false, "face": null}])
	m.rout = true
	m.rout_dir = dir
	return m


static func _walk_result(m: Mover, wd: World) -> Dictionary:
	var steps := m.steps
	var t := 0.0
	while not m.done and t < MAX_TIME:
		m.progressed = false
		advance(m, DT, wd, [])
		t += DT
		if not m.progressed and not m.done:
			break
	var ghosts: Array = m.marks.duplicate()
	var complete := m.si >= steps.size()
	if not complete:
		ghosts.append([m.pos, m.rot])
	return {
		"ghosts": ghosts,
		"complete": complete,
		"end_pos": m.pos,
		"end_rot": m.rot,
		"budget": maxf(m.budget, 0.0),
		"stam": m.stam,
		"time": t,
		"blocked": m.blocked,
	}


static func _record(m: Mover, t: float) -> void:
	# After a long pause, pin the old pose just before the new one so playback
	# does not drift slowly across the gap.
	if t - m.last_t > DT * 2.5:
		m.frames.append_array(PackedFloat32Array([t - DT * 2.0, m.last_pos.x, m.last_pos.y, m.last_rot]))
	m.frames.append_array(PackedFloat32Array([t, m.pos.x, m.pos.y, m.rot]))
	m.last_t = t
	m.last_pos = m.pos
	m.last_rot = m.rot
	m.dirty = false


# ---------------------------------------------------------------- missiles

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
		if is_square(target.u):
			return true
		var dir := (from - target.pos).normalized()
		return dir.dot(fwd(target.rot)) >= 0.7071
	return false


# Org and morale damage (x, y) of one shot at the given range band.
static func shot_damage(u: Dictionary, band: int, armoured: bool) -> Vector2:
	var b: String = Defs.BANDS[band]
	var prefix := "ma_" if armoured else "ms_"
	return Vector2(float(u[prefix + b + "_org"]), float(u[prefix + b + "_mor"]))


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


# Does the line from a to b cross this area's edge?
static func _crosses(poly: PackedVector2Array, a: Vector2, b: Vector2) -> bool:
	for i in poly.size():
		if Geometry2D.segment_intersects_segment(a, b, poly[i], poly[(i + 1) % poly.size()]) != null:
			return true
	return false


# True when a block has been given a fire order and is able to fire, so it is
# not keeping quiet inside hiding terrain.
static func _is_firing_dict(u: Dictionary, orders: Dictionary, routing: bool = false) -> bool:
	if str(u.get("role", "melee")) != "missile":
		return false
	if routing or Defs.is_routing(u):
		return false
	if float(u.get("ammo", 0.0)) <= 0.0:
		return false
	var o: Dictionary = orders.get(int(u.get("id", -1)), {})
	var fire: Dictionary = o.get("fire", {})
	return str(fire.get("mode", "none")) != "none"


static func _is_firing(m: Mover, orders: Dictionary) -> bool:
	return _is_firing_dict(m.u, orders, m.rout)


# How far a block can spot: the map's setting, adjusted by the terrain it
# stands in, so a hilltop sees further and a wood sees less.
static func spot_range(wd: World, u: Dictionary, base: float) -> float:
	var out := base
	for z: Dictionary in zones_at(wd, u["pos"]):
		out += float(z.get("vision", 0.0))
	return maxf(out, 0.0)


# Whether a block at "from" can see one at "to", over the range it can spot,
# with any terrain that blocks sight getting in the way.
static func can_see(wd: World, from: Dictionary, to: Dictionary, spot_mu: float, orders: Dictionary = {}) -> bool:
	var a: Vector2 = from["pos"]
	var b: Vector2 = to["pos"]
	# Negative vision on the target's terrain reduces how far away it can be spotted.
	var hide_mod := 0.0
	for tz: Dictionary in zones_at(wd, b):
		hide_mod += minf(0.0, float(tz.get("vision", 0.0)))
	if a.distance_to(b) / wd.ppm > maxf(spot_mu + hide_mod, 0.0):
		return false
	var ah := height_at(wd, a)
	var bh := height_at(wd, b)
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
				if not a_in and not b_in and _crosses(poly, a, b):
					return false
			elif mode == "hiding":
				if a_in:
					continue
				if b_in:
					if not _is_firing_dict(to, orders):
						return false
				elif _crosses(poly, a, b):
					return false
	return true


# True when an area stops this shot under the given way of blocking.
static func _mode_blocks(mode: String, poly: PackedVector2Array, m: Mover, c: Mover, orders: Dictionary) -> bool:
	if not _crosses(poly, m.pos, c.pos):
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


# Returns the range band (0 short, 1 medium, 2 long) or -1 when m has no shot at c.
static func can_shoot(wd: World, m: Mover, c: Mover, movers: Array, orders: Dictionary = {}) -> int:
	var reach := height_reach_at(m.height)
	var band := band_for(m.u, maxf(m.pos.distance_to(c.pos) / wd.ppm - reach + height_penalty(m, c), 0.0))
	if band < 0:
		return -1
	if m.u["front_only"]:
		var dir := (c.pos - m.pos).normalized()
		if dir.dot(fwd(m.rot)) < 0.7071:
			return -1
	for o: Mover in movers:
		if o == m or o == c:
			continue
		# Height lets the shooter fire over a screen, or exposes the target above it.
		if m.height > o.height or c.height > o.height:
			continue
		var blocked := _seg_hits_poly(m.pos, c.pos, wedge_poly(o.pos, o.rot, o.w, o.d)) if is_wedge(o.u) \
			else seg_hits_box(m.pos, c.pos, o.pos, o.rot, o.w, o.d)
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
		for mode: String in Defs.los_modes(e["z"]):
			if _mode_blocks(mode, poly, m, c, orders):
				return -1
	return band


# A sampled shot is internal to movement, not a new save or wire format.
class ShotHit:
	var band: int
	var advantage: float
	var armoured: bool
	var uphill: float
	var reach: float

	func _init(b: int, adj: float, armour: bool, up: float, extra_reach: float) -> void:
		band = b
		advantage = adj
		armoured = armour
		uphill = up
		reach = extra_reach


static func _missile_tick(wd: World, movers: Array, by_id: Dictionary, orders: Dictionary, hits: Dictionary, shots: Array, t: float, rec: bool) -> void:
	for m: Mover in movers:
		if m.u["role"] != "missile" or m.rout or Defs.is_routing(m.u):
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
			var tm: Mover = by_id.get(int(fire.get("target", -1)))
			if tm != null and not _friends(wd, tm, m):
				cands.append(tm)
		elif mode == "area":
			var r: Rect2 = fire.get("rect", Rect2())
			for c: Mover in movers:
				if not _friends(wd, c, m) and r.has_point(c.pos):
					cands.append(c)
		elif mode == "at_will":
			# Fire at will: everything in range and in sight, wherever it is.
			for c: Mover in movers:
				if not _friends(wd, c, m):
					cands.append(c)
		for c: Mover in cands:
			var band := can_shoot(wd, m, c, movers, orders)
			if band < 0:
				continue
			if not hits.has(m.id):
				hits[m.id] = {}
			# Keep the closest band (and the armour check made at that moment),
			# plus the best defender's advantage seen.
			var h: Dictionary = hits[m.id]
			var bonus := defend_bonus(wd, m.pos, c.pos)
			var armoured := armoured_against(m.pos, c)
			var up := height_penalty(m, c)
			var reach := height_reach_at(m.height)
			if h.has(c.id):
				var cur: ShotHit = h[c.id]
				var better := band < cur.band
				if band == cur.band:
					var now := shot_damage(m.u, band, armoured)
					var was := shot_damage(m.u, cur.band, cur.armoured)
					better = now.x + now.y > was.x + was.y
				if better:
					cur.band = band
					cur.armoured = armoured
					cur.uphill = up
					cur.reach = reach
				cur.advantage = maxf(cur.advantage, bonus)
			else:
				h[c.id] = ShotHit.new(band, bonus, armoured, up, reach)
			if rec:
				shots.append([t, m.id, c.id])


# ---------------------------------------------------------------- supply

# A supply wagon is the Role of a block; any other block can also be ticked
# as carrying supplies, which gives it the same radius and surplus.
static func is_wagon(u: Dictionary) -> bool:
	return str(u.get("role", "melee")) == "wagon"


static func is_supplier(u: Dictionary) -> bool:
	return is_wagon(u) or bool(u.get("supply", false))


# Tops blocks up from the suppliers near them at the start of a turn: a block
# within a supplier's supply radius has its ammo refilled to full, and a
# supply block beside a wagon has its own surplus refilled. Every block
# refilled costs that supplier 1 surplus, whatever it received; a supplier
# with nothing left gives nothing. Returns what happened, for the log.
static func run_supply(state: Dictionary) -> Array:
	var units: Dictionary = state["units"]
	var ids: Array = units.keys()
	var out: Array = []
	if ids.size() < 2:
		return out
	# Resolve shortages in board order. Only co-located blocks tie on position.
	ids.sort_custom(func(a: int, b: int) -> bool:
		var pa: Vector2 = units[a]["pos"]
		var pb: Vector2 = units[b]["pos"]
		return a < b if pa == pb else pa < pb
	)
	var ppm := float(state["map"]["w"]) / maxf(float(state["map"]["width_mu"]), 0.001)
	var allies: Array = state.get("allies", [])
	# All wagons distribute first, including combined ammo and surplus
	# refills at a single cost. Newly stocked carriers can then supply others.
	var wagons: Array = []
	var carriers: Array = []
	for uid: int in ids:
		if is_wagon(units[uid]):
			wagons.append(uid)
		elif is_supplier(units[uid]):
			carriers.append(uid)
	for sid: int in wagons + carriers:
		var s: Dictionary = units[sid]
		var radius := float(s.get("supply_radius", 0.0)) * ppm
		if radius <= 0.0:
			continue
		for uid: int in ids:
			if uid == sid:
				continue
			var left := float(s.get("surplus", 0.0))
			if left <= 0.0:
				break
			var u: Dictionary = units[uid]
			# A wagon feeds its friends, not the enemy.
			if not Defs.allied(allies, s["team"], u["team"]):
				continue
			if s["pos"].distance_to(u["pos"]) > radius:
				continue
			var want_ammo: bool = u["role"] == "missile" and float(u.get("ammo", 0.0)) < float(u.get("ammo_max", 0.0))
			# Only a wagon refills a supply block's own surplus.
			var want_sup: bool = is_wagon(s) and not is_wagon(u) \
				and bool(u.get("supply", false)) and float(u.get("surplus", 0.0)) < float(u.get("surplus_max", 0.0))
			if not want_ammo and not want_sup:
				continue
			var got := 0.0
			if want_ammo:
				got = float(u["ammo_max"]) - float(u["ammo"])
				u["ammo"] = float(u["ammo_max"])
			if want_sup:
				u["surplus"] = float(u["surplus_max"])
			s["surplus"] = maxf(0.0, left - 1.0)
			out.append({"w": sid, "u": uid, "ammo": got, "refilled": want_sup, "left": float(s["surplus"])})
	return out


# ------------------------------------------------------------- terrain

# The union of these outlines as one polygon, or an empty one when they do not
# all join up into a single piece. An area in this game has no holes, so a hole
# made by the union is filled in: only the outer contour is kept.
static func merge_polys(polys: Array) -> PackedVector2Array:
	var pieces: Array = []
	for p: PackedVector2Array in polys:
		if p.size() >= 3:
			pieces.append(p)
	if pieces.size() < 2:
		return PackedVector2Array()
	var joined := true
	while joined and pieces.size() > 1:
		joined = false
		for i in pieces.size():
			for j in range(i + 1, pieces.size()):
				var merged: Array = Geometry2D.merge_polygons(pieces[i], pieces[j])
				var outers: Array = []
				for mi in merged.size():
					var m: PackedVector2Array = merged[mi]
					if m.size() >= 3 and Defs.is_outer_contour(merged, mi):
						outers.append(m)
				if outers.size() != 1:
					continue
				pieces[i] = outers[0]
				pieces.remove_at(j)
				joined = true
				break
			if joined:
				break
	if pieces.size() != 1:
		return PackedVector2Array()
	return pieces[0]


# ---------------------------------------------------------------- settling

static func _pair_key(a: int, b: int) -> String:
	return "%d:%d" % [mini(a, b), maxi(a, b)]


# Pairs that already overlap, so the GM's own placement is left alone.
static func _overlapping_pairs(movers: Array) -> Dictionary:
	var out := {}
	for i in movers.size():
		var a: Mover = movers[i]
		for j in range(i + 1, movers.size()):
			var b: Mover = movers[j]
			if obb_overlap(a.pos, a.rot, a.w, a.d, b.pos, b.rot, b.w, b.d):
				out[_pair_key(a.id, b.id)] = true
	return out


# The smallest push that would take b clear of a, or zero if they do not overlap.
static func _push_vector(a: Mover, b: Mover) -> Vector2:
	var dv := b.pos - a.pos
	var best_depth := INF
	var best := Vector2.ZERO
	for ax: Vector2 in [fwd(a.rot), side(a.rot), fwd(b.rot), side(b.rot)]:
		var ra := absf(ax.dot(fwd(a.rot))) * a.d * 0.5 + absf(ax.dot(side(a.rot))) * a.w * 0.5
		var rb := absf(ax.dot(fwd(b.rot))) * b.d * 0.5 + absf(ax.dot(side(b.rot))) * b.w * 0.5
		var proj := dv.dot(ax)
		var depth := ra + rb - absf(proj)
		if depth <= OVERLAP_EPS:
			return Vector2.ZERO
		if depth < best_depth:
			best_depth = depth
			best = ax * (1.0 if proj >= 0.0 else -1.0)
	return best * best_depth


# Friends do not stop the move unless "solid" is set: blocks easing apart
# pass the push down the line.
static func _shift(m: Mover, delta: Vector2, wd: World, movers: Array, solid: bool = false) -> bool:
	var np := m.pos + delta
	var mw := is_wedge(m.u)
	if not _shape_in_rect(wd.rect, np, m.rot, m.w, m.d, mw) and _shape_in_rect(wd.rect, m.pos, m.rot, m.w, m.d, mw):
		return false
	if hits_impassable(wd, np, m.rot, m.w, m.d, mw) and not hits_impassable(wd, m.pos, m.rot, m.w, m.d, mw):
		return false
	for o: Mover in movers:
		if o == m:
			continue
		if _friends(wd, o, m):
			if solid and _depth_into(m, np, m.rot, o) > _depth_into(m, m.pos, m.rot, o) + OVERLAP_EPS:
				return false
			continue
		var ow := is_wedge(o.u)
		if _shapes_overlap(np, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow) \
				and not _shapes_overlap(m.pos, m.rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			return false
	m.pos = np
	return true


# A routing block that is stopped shoves the block in its way a little, so a
# block hemmed in slowly works itself room to escape over several turns.
# Returns true if anything moved.
static func _rout_pushes(wd: World, movers: Array) -> bool:
	var moved := false
	for m: Mover in movers:
		var o: Mover = m.stopped_by
		if not m.rout or o == null:
			continue
		# Only while it is still up against the block that stopped it.
		var step := m.rout_dir * ROUT_SHOVE * wd.ppm
		if not obb_overlap(m.pos + step, m.rot, m.w, m.d, o.pos, o.rot, o.w, o.d):
			continue
		var away := o.pos - m.pos
		if away.length() < 1e-4:
			continue
		if _shift(o, away.normalized() * step.length(), wd, movers, true):
			moved = true
	return moved


# Eases apart friendly blocks that ended the turn overlapping because they
# turned through one another. Returns true if anything moved.
static func _settle(movers: Array, wd: World, before: Dictionary) -> bool:
	var moved := false
	for _pass in SETTLE_PASSES:
		var changed := false
		for i in movers.size():
			var a: Mover = movers[i]
			for j in range(i + 1, movers.size()):
				var b: Mover = movers[j]
				if before.has(_pair_key(a.id, b.id)):
					continue
				if not _friends(wd, a, b):
					# Cavalry that ended its move inside a routed block brushes it aside
					# if there is room, or else draws back, unless it is held in a fight.
					# Neither is pushed into another block; failing that they stay as they are.
					var rider: Mover = null
					var routed: Mover = null
					if _can_overrun(a) and Defs.is_routing(b.u):
						rider = a
						routed = b
					elif _can_overrun(b) and Defs.is_routing(a.u):
						rider = b
						routed = a
					if rider == null:
						continue
					var shove := _push_vector(rider, routed)
					if shove == Vector2.ZERO:
						continue
					if _shift(routed, shove, wd, movers, true) or (not rider.halted and _shift(rider, -shove, wd, movers, true)):
						changed = true
					continue
				var push := _push_vector(a, b)
				if push == Vector2.ZERO:
					continue
				var half := push * 0.5
				var b_ok := _shift(b, half, wd, movers)
				var a_ok := _shift(a, -half, wd, movers)
				# If one of them is boxed in, the other takes up the slack.
				if a_ok and not b_ok:
					_shift(a, -half, wd, movers)
				elif b_ok and not a_ok:
					_shift(b, half, wd, movers)
				changed = changed or a_ok or b_ok
		if not changed:
			break
		moved = true
	return moved


# ------------------------------------------------------------ turn resolve

# The welded clusters among the movers. A block that is routing or holding
# square is not carried with its cluster.
static func make_clusters(movers: Array, welds: Array) -> Array:
	var by_id := {}
	for m: Mover in movers:
		by_id[m.id] = m
	var out: Array = []
	for w: Array in welds:
		var ids: Array = []
		for uid: int in w:
			if by_id.has(uid) and not Defs.is_routing(by_id[uid].u) and not is_square(by_id[uid].u):
				ids.append(uid)
		if ids.size() < 2:
			continue
		ids.sort()
		var c := Cluster.new()
		c.anchor = by_id[ids[0]]
		c.anchor_pos = c.anchor.pos
		c.anchor_rot = c.anchor.rot
		for i in range(1, ids.size()):
			var m: Mover = by_id[ids[i]]
			c.members.append({"m": m, "pos": m.pos, "rot": m.rot})
		out.append(c)
	return out


static func _cluster_member_hit(m: Mover, want: Vector2, want_rot: float, wd: World, movers: Array, ids: Dictionary) -> int:
	var mw := is_wedge(m.u)
	if not _shape_in_rect(wd.rect, want, want_rot, m.w, m.d, mw) and _shape_in_rect(wd.rect, m.pre_pos, m.pre_rot, m.w, m.d, mw):
		return HIT_TERRAIN
	if hits_impassable(wd, want, want_rot, m.w, m.d, mw) and not hits_impassable(wd, m.pre_pos, m.pre_rot, m.w, m.d, mw):
		return HIT_TERRAIN
	for o: Mover in movers:
		if o == m or ids.has(o.id):
			continue
		if not _friends(wd, o, m) and _can_overrun(m) and Defs.is_routing(o.u):
			continue
		var ow := is_wedge(o.u)
		if not _shapes_overlap(want, want_rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			continue
		if _friends(wd, o, m) and _leeway(m, want, want_rot, o, wd.ppm):
			continue
		if not _friends(wd, o, m) and not mw and _shapes_overlap(m.pre_pos, m.pre_rot, m.w, m.d, mw, o.pos, o.rot, o.w, o.d, ow):
			continue
		wd.hit_other = o
		return HIT_UNIT
	return HIT_NONE


# Keeps every cluster rigid while it moves, checks collisions/terrain/bounds
# for dragged members, and stops the whole cluster together with no drift.
static func hold_clusters(clusters: Array, wd: World = null, movers: Array = []) -> void:
	for c: Cluster in clusters:
		var a: Mover = c.anchor
		var ids := {a.id: true}
		for e: Dictionary in c.members:
			ids[e["m"].id] = true
		var any_halt := a.halted
		var any_block := a.blocked
		for e: Dictionary in c.members:
			var m: Mover = e["m"]
			any_halt = any_halt or m.halted
			any_block = any_block or m.blocked
		if any_halt or any_block:
			a.pos = a.pre_pos
			a.rot = a.pre_rot
			a.moved = a.pre_moved
			a.moved_fwd = a.pre_moved_fwd
			a.stam = a.pre_stam
			a.halted = any_halt
			a.blocked = any_block
			a.done = true
			for e: Dictionary in c.members:
				var m: Mover = e["m"]
				m.pos = m.pre_pos
				m.rot = m.pre_rot
				m.moved = m.pre_moved
				m.moved_fwd = m.pre_moved_fwd
				m.stam = m.pre_stam
				m.halted = any_halt
				m.blocked = any_block
				m.done = true
			continue
		var turn := angle_difference(c.anchor_rot, a.rot)
		var wants: Array = []
		var hit_kind := HIT_NONE
		var hit_other: Mover = null
		for e: Dictionary in c.members:
			var m: Mover = e["m"]
			var want: Vector2 = a.pos + (Vector2(e["pos"]) - c.anchor_pos).rotated(turn)
			var want_rot := float(e["rot"]) + turn
			wants.append([m, want, want_rot])
			if wd != null and (m.pre_pos.distance_to(want) > 0.001 or absf(angle_difference(m.pre_rot, want_rot)) > 0.0001):
				var hk := _cluster_member_hit(m, want, want_rot, wd, movers, ids)
				if hk != HIT_NONE:
					hit_kind = hk
					hit_other = wd.hit_other
					break
		if hit_kind != HIT_NONE:
			var is_enemy := hit_kind == HIT_UNIT and hit_other != null and not _friends(wd, hit_other, a)
			a.pos = a.pre_pos
			a.rot = a.pre_rot
			a.moved = a.pre_moved
			a.moved_fwd = a.pre_moved_fwd
			a.stam = a.pre_stam
			a.done = true
			if is_enemy:
				a.halted = true
				if not (_can_overrun(hit_other) and Defs.is_routing(a.u)):
					hit_other.halted = true
			else:
				a.blocked = true
			for e: Dictionary in c.members:
				var m: Mover = e["m"]
				m.pos = m.pre_pos
				m.rot = m.pre_rot
				m.moved = m.pre_moved
				m.moved_fwd = m.pre_moved_fwd
				m.stam = m.pre_stam
				m.done = true
				if is_enemy:
					m.halted = true
				else:
					m.blocked = true
			continue
		for item: Array in wants:
			var m: Mover = item[0]
			var want: Vector2 = item[1]
			var want_rot: float = item[2]
			var changed := m.pos.distance_to(want) > 0.001 or absf(angle_difference(m.rot, want_rot)) > 0.0001
			if changed:
				m.pos = want
				m.rot = want_rot
				m.dirty = true
				if wd != null:
					var net := want.distance_to(m.pre_pos) / wd.ppm
					m.moved = m.pre_moved + net
					if (want - m.pre_pos).dot(fwd(want_rot)) > 0.0 and not m.rout:
						m.moved_fwd = m.pre_moved_fwd + net
					m.stam = m.pre_stam + net * float(m.ti["stam"])
			if wd != null:
				m.ti = terrain_info(wd, m.pos, m.u)
				var h := float(m.ti["h"])
				if h > m.height:
					m.stam += float(m.ti["climb"])
				m.height = h


# Starts a turn movement simulation that can pause at breakthroughs and resume
# from the exact timestamp without re-running from t = 0.
static func start_move(state: Dictionary) -> MoveCtx:
	var ctx := MoveCtx.new()
	ctx.wd = make_world(state)
	ctx.orders = state["orders"]
	var ids: Array = state["units"].keys()
	ids.sort()
	for uid: int in ids:
		var u: Dictionary = state["units"][uid]
		var m: Mover
		if Defs.is_routing(u):
			if state.get("stopped", {}).has(uid):
				m = make_mover(ctx.wd, u, [])
			else:
				m = make_rout_mover(ctx.wd, state["units"], u)
		elif is_square(u):
			m = make_mover(ctx.wd, u, [])
		else:
			var o: Dictionary = ctx.orders.get(uid, {})
			var steps: Array = o.get("steps", [])
			m = make_mover(ctx.wd, u, steps)
		ctx.movers.append(m)
		ctx.by_id[uid] = m
	ctx.overlapped = _overlapping_pairs(ctx.movers)
	ctx.clusters = make_clusters(ctx.movers, state.get("welds", []))
	_missile_tick(ctx.wd, ctx.movers, ctx.by_id, ctx.orders, ctx.hits, ctx.shots, 0.0, true)
	return ctx


# Advances a MoveCtx until a breakthrough requires a GM ruling or movement ends.
static func step_move(ctx: MoveCtx) -> Dictionary:
	ctx.wd.held_up = false
	ctx.wd.attempts = {}
	var mctx := {"by_id": ctx.by_id, "orders": ctx.orders, "hits": ctx.hits, "shots": ctx.shots}
	var n := ctx.movers.size()
	while ctx.t < MAX_TIME:
		var active := false
		for m: Mover in ctx.movers:
			m.acted = false
			m.progressed = false
			m.pre_pos = m.pos
			m.pre_rot = m.rot
			m.pre_moved = m.moved
			m.pre_moved_fwd = m.moved_fwd
			m.pre_stam = m.stam
			if not m.done and not m.halted:
				active = true
		if not active:
			break
		for i in n:
			var m: Mover = ctx.movers[i if ctx.tick % 2 == 0 else n - 1 - i]
			if not m.acted:
				_act(m, ctx.wd, ctx.movers)
		if not ctx.clusters.is_empty():
			hold_clusters(ctx.clusters, ctx.wd, ctx.movers)
		ctx.t += DT
		ctx.tick += 1
		var any := false
		for m: Mover in ctx.movers:
			if m.progressed:
				any = true
			if m.dirty and (ctx.tick % 2 == 0 or not m.progressed):
				_record(m, ctx.t)
		_note_pass_throughs(ctx.wd, ctx.movers, ctx.found)
		if ctx.wd.held_up:
			for m: Mover in ctx.movers:
				if m.dirty:
					_record(m, ctx.t)
			var mid_col := _collect(ctx.movers)
			return {"held": true, "frames": mid_col["frames"], "final": mid_col["final"],
				"duration": ctx.t, "shots": ctx.shots, "missile": [],
				"leftover": _leftover(ctx.movers), "overruns": ctx.found.values(),
				"attempts": ctx.wd.attempts}
		if not mctx.is_empty() and ctx.tick % 3 == 0:
			_missile_tick(ctx.wd, ctx.movers, ctx.by_id, ctx.orders, ctx.hits, ctx.shots, ctx.t, ctx.tick % 15 == 0)
		if not any:
			break

	var leftover := _leftover(ctx.movers)
	# Blocks that cannot shoot on the move now take their shots from where they ended.
	ctx.t = _finish(ctx.wd, ctx.movers, ctx.overlapped, ctx.t)
	_missile_tick(ctx.wd, ctx.movers, ctx.by_id, ctx.orders, ctx.hits, ctx.shots, ctx.t, true)
	var collected := _collect(ctx.movers)
	var report := _build_missile_report(ctx)
	return {"held": false, "frames": collected["frames"], "final": collected["final"],
		"duration": ctx.t, "shots": ctx.shots, "missile": report,
		"leftover": leftover, "overruns": ctx.found.values(), "attempts": {}}


static func _build_missile_report(ctx: MoveCtx) -> Array:
	var report: Array = []
	var sids: Array = ctx.hits.keys()
	sids.sort()
	for sid: int in sids:
		if not ctx.by_id.has(sid):
			continue
		var sm: Mover = ctx.by_id[sid]
		var h: Dictionary = ctx.hits[sid]
		var fire: Dictionary = ctx.orders.get(sid, {}).get("fire", {"mode": "none"})
		var split := h.size() if fire.get("mode", "none") in ["area", "at_will"] else 1
		var tids: Array = h.keys()
		tids.sort()
		for tid: int in tids:
			if not ctx.by_id.has(tid):
				continue
			var hit: ShotHit = h[tid]
			var b: String = Defs.BANDS[hit.band]
			var adv := hit.advantage
			var armoured := hit.armoured
			var up := hit.uphill
			var dmg := shot_damage(sm.u, hit.band, armoured)
			var cav := Vector2.ZERO
			if ctx.by_id[tid].u["branch"] == "cavalry":
				cav = Vector2(float(sm.u.get("mc_%s_org" % b, 0.0)), float(sm.u.get("mc_%s_mor" % b, 0.0)))
			# Terrain advantage applies to organization damage only, not morale.
			report.append({
				"s": sid,
				"t": tid,
				"band": b,
				"org": maxf(0.0, dmg.x + adv + cav.x) / split,
				"mor": maxf(0.0, dmg.y + cav.y) / split,
				"split": split,
				"adv": adv,
				"cav": cav,
				"reach": hit.reach,
				"up": up,
				"armoured": armoured,
			})
	return report


static func run(state: Dictionary) -> Dictionary:
	return step_move(start_move(state))


# The movement that follows the fighting: blocks that broke this turn flee at
# once, and blocks whose orders were cut short carry on with what was left.
static func run_pursuit(state: Dictionary, leftover: Dictionary, fled: Dictionary) -> Dictionary:
	var wd := make_world(state)
	# A follow-through is not the ordered movement, so a wedge meeting a block
	# here is not put to the Game Master: it either has a ruling already or it
	# is stopped like any other block.
	wd.asks = false
	var movers: Array = []
	var ids: Array = state["units"].keys()
	ids.sort()
	for uid: int in ids:
		var u: Dictionary = state["units"][uid]
		var m: Mover
		if Defs.is_routing(u):
			# Blocks that already ran this turn stay put.
			m = make_mover(wd, u, []) if fled.has(uid) else make_rout_mover(wd, state["units"], u)
		elif leftover.has(uid):
			m = make_mover(wd, u, leftover[uid]["steps"])
			m.budget = float(leftover[uid]["budget"])
		else:
			m = make_mover(wd, u, [])
		movers.append(m)
	var overlapped := _overlapping_pairs(movers)
	var clusters := make_clusters(movers, state.get("welds", []))
	var found := {}
	var t := _move_all(wd, movers, found, {}, clusters)
	t = _finish(wd, movers, overlapped, t)
	var collected := _collect(movers)
	var moved := false
	for m: Mover in movers:
		var start: Dictionary = state["units"][m.id]
		if m.pos.distance_to(start["pos"]) > 0.5 or absf(angle_difference(m.rot, float(start["rot"]))) > 0.01:
			moved = true
	return {"frames": collected["frames"], "final": collected["final"], "duration": t, "shots": [],
		"moved": moved, "overruns": found.values(), "leftover": _leftover(movers),
		"attempts": wd.attempts}


# What each block still had to do when it stopped, if it could do it later.
static func _leftover(movers: Array) -> Dictionary:
	var out := {}
	for m: Mover in movers:
		if m.rout or Defs.is_routing(m.u) or m.blocked:
			continue
		if m.si >= m.steps.size() or m.budget < 0.02:
			continue
		out[m.id] = {"steps": m.steps.slice(m.si), "budget": m.budget}
	return out


static func _collect(movers: Array) -> Dictionary:
	var frames := {}
	var final := {}
	for m: Mover in movers:
		frames[m.id] = m.frames
		final[m.id] = {"pos": m.pos, "rot": wrapf(m.rot, -PI, PI), "stam": m.stam, "halted": m.halted,
			"moved": m.moved, "moved_fwd": m.moved_fwd, "broke": m.broke,
			"stopped": m.halted or m.blocked or m.stopped_by != null}
	return {"frames": frames, "final": final}


# Ends the movement: everything has stopped, blocks that turned through
# their neighbours slide apart, and the playback follows them to their
# final places. Returns the new total time.
static func _finish(wd: World, movers: Array, overlapped: Dictionary, t: float) -> float:
	for m: Mover in movers:
		m.done = true
		if m.dirty:
			_record(m, t)
	var placed := {}
	for m: Mover in movers:
		placed[m.id] = m.pos
	var moved := _rout_pushes(wd, movers)
	if _settle(movers, wd, overlapped):
		moved = true
	if moved:
		for m: Mover in movers:
			var from: Vector2 = placed[m.id]
			if from.distance_to(m.pos) > 0.01:
				m.frames.append_array(PackedFloat32Array([t, from.x, from.y, m.rot, t + SETTLE_TIME, m.pos.x, m.pos.y, m.rot]))
		t += SETTLE_TIME
	return t


# Fights that happen on the way through a block rather than by stopping against
# it: cavalry riding down a routed block, and a wedge punching clean through one
# it has pierced. The face struck is read exactly as it is for a wedge that
# stops, so a wedge that goes in at the rear strikes the rear as it passes.
static func _note_pass_throughs(wd: World, movers: Array, found: Dictionary) -> void:
	for m: Mover in movers:
		var by := ""
		if _can_overrun(m):
			by = "cavalry"
		elif is_wedge(m.u) and not m.rout and not Defs.is_routing(m.u):
			by = "wedge"
		else:
			continue
		for o: Mover in movers:
			if _friends(wd, o, m):
				continue
			if by == "cavalry" and not Defs.is_routing(o.u):
				continue
			var key := _pair_key(m.id, o.id)
			if found.has(key):
				continue
			var rr := m.rad + o.rad
			if m.pos.distance_squared_to(o.pos) > rr * rr:
				continue
			var da := {"pos": m.pos, "rot": m.rot, "w": float(m.u["w"]), "d": float(m.u["d"]), "formation": m.u.get("formation", "line")}
			var db := {"pos": o.pos, "rot": o.rot, "w": float(o.u["w"]), "d": float(o.u["d"]), "formation": o.u.get("formation", "line")}
			var f := _pair_fight(wd, da, db)
			if f.is_empty():
				continue
			var a_attacks := bool(f["a_attacks"])
			found[key] = {
				"a": m.id if a_attacks else o.id,
				"b": o.id if a_attacks else m.id,
				"mutual": bool(f["mutual"]),
				"kind": String(f["kind"]),
				"by": by,
			}


# Runs every block's orders at once until nobody can do any more, and
# returns the time that took. With a missile context, shots are checked on the way.
static func _move_all(wd: World, movers: Array, found: Dictionary, mctx: Dictionary, clusters: Array = []) -> float:
	var t := 0.0
	var tick := 0
	var n := movers.size()
	while t < MAX_TIME:
		var active := false
		for m: Mover in movers:
			m.acted = false
			m.progressed = false
			m.pre_pos = m.pos
			m.pre_rot = m.rot
			m.pre_moved = m.moved
			m.pre_moved_fwd = m.moved_fwd
			m.pre_stam = m.stam
			if not m.done and not m.halted:
				active = true
		if not active:
			break
		for i in n:
			var m: Mover = movers[i if tick % 2 == 0 else n - 1 - i]
			if not m.acted:
				_act(m, wd, movers)
		# Welded clusters are one body: they hold their shape, and stop together.
		if not clusters.is_empty():
			hold_clusters(clusters, wd, movers)
		t += DT
		tick += 1
		var any := false
		for m: Mover in movers:
			if m.progressed:
				any = true
			if m.dirty and (tick % 2 == 0 or not m.progressed):
				_record(m, t)
		_note_pass_throughs(wd, movers, found)
		# A wedge has met a block nobody has ruled on: the movement stops
		# here, and what has happened so far is what the players are shown.
		if wd.held_up:
			break
		if not mctx.is_empty() and tick % 3 == 0:
			_missile_tick(wd, movers, mctx["by_id"], mctx["orders"], mctx["hits"], mctx["shots"], t, tick % 15 == 0)
		if not any:
			break
	return t


# ------------------------------------------------------------------ melee

# The face of b that a wedge drove in through: the face its own back is turned
# to. Empty when the two are not in contact.
static func _wedge_face(wd: World, a: Dictionary, b: Dictionary) -> String:
	if not _all_round_contact(wd, a, b):
		return ""
	var back := -fwd(float(a["rot"]))
	var bf := fwd(float(b["rot"]))
	var bs := side(float(b["rot"]))
	var f := back.dot(bf)
	var s := back.dot(bs)
	if absf(f) >= absf(s):
		return "front" if f > 0.0 else "rear"
	return "flank"


# Does a's front edge touch b? Returns "", "front", "flank" or "rear" for
# the face of b that is being struck. A square fights on every side, and is
# struck on every side as a front.
static func front_contact(wd: World, a: Dictionary, b: Dictionary) -> String:
	if is_square(a) or is_square(b):
		return "front" if _all_round_contact(wd, a, b) else ""
	# A wedge fights the face it drove in through. Its point ends up deep in
	# the block, or clean out of the far side, so where the point has got to
	# is no guide at all: what tells is the way the wedge came at it, which is
	# the face its own back is turned to. A wedge that punched in through the
	# front goes on fighting the front, and never steals a rear attack out of
	# having driven through.
	if is_wedge(a):
		return _wedge_face(wd, a, b)
	var a_pos: Vector2 = a["pos"]
	var b_pos: Vector2 = b["pos"]
	var a_fp := span(a)
	var b_fp := span(b)
	var a_w := a_fp.x * wd.ppm
	var a_d := a_fp.y * wd.ppm
	var b_w := b_fp.x * wd.ppm
	var b_d := b_fp.y * wd.ppm
	var tol := 0.25 * minf(a_d, b_d)
	var f := fwd(float(a["rot"]))
	var s := side(float(a["rot"]))
	var bf := fwd(float(b["rot"]))
	var bs := side(float(b["rot"]))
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
	var fa := span(a)
	var fb := span(b)
	var tol := 0.25 * minf(fa.y, fb.y) * wd.ppm
	return obb_overlap(
		a["pos"], float(a["rot"]), fa.x * wd.ppm + tol * 2.0, fa.y * wd.ppm + tol * 2.0,
		b["pos"], float(b["rot"]), fb.x * wd.ppm, fb.y * wd.ppm)


static func _zone_names(wd: World, p: Vector2, type: String) -> Array:
	var out: Array = []
	for z: Dictionary in zones_at(wd, p):
		if z["type"] == type:
			out.append(Defs.zone_label(z))
	return out


# Terrain the unit stands in counts against it. A height or slope instead
# counts against whoever is fighting up into it from lower ground. A block can
# also carry its own bonus or penalty for each kind of terrain it fights in.
static func damage_penalty(wd: World, u: Dictionary, foe: Dictionary) -> float:
	var pen := 0.0
	var key := class_key(u, "dmg")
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
		"a_elev": height_at(wd, a_pos),
		"b_elev": height_at(wd, b_pos),
		"a_rough": _zone_names(wd, a_pos, "rough"),
		"b_rough": _zone_names(wd, b_pos, "rough"),
		"a_horrible": _zone_names(wd, a_pos, "horrible"),
		"b_horrible": _zone_names(wd, b_pos, "horrible"),
		"a_pen": damage_penalty(wd, a, b),
		"b_pen": damage_penalty(wd, b, a),
		"a_adv": defend_bonus(wd, a_pos, b_pos),
		"b_adv": defend_bonus(wd, b_pos, a_pos),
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
	if is_wedge(a) and ab != "":
		return {"a_attacks": true, "mutual": ab == "front", "kind": "front" if ab == "front" else ab}
	if is_wedge(b) and ba != "":
		return {"a_attacks": false, "mutual": ba == "front", "kind": "front" if ba == "front" else ba}
	if (ab != "" and ba != "") or ab == "front" or ba == "front":
		return {"a_attacks": true, "mutual": true, "kind": "front"}
	if ab != "":
		return {"a_attacks": true, "mutual": false, "kind": ab}
	return {"a_attacks": false, "mutual": false, "kind": ba}


# For one-sided fights "a" is always the attacker.
static func find_engagements(state: Dictionary) -> Array:
	var wd := make_world(state)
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
