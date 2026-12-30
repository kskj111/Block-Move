extends RefCounted

const OVERLAP_EPS := 0.05
const WEDGE_BACK := 0.84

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
	var sd := side(rot) * (s * WEDGE_BACK * 0.5)
	return PackedVector2Array([pos + f, pos - f + sd, pos - f - sd])


static func fitted_wedge(pos: Vector2, rot: float, w: float, d: float) -> PackedVector2Array:
	var front := fwd(rot)*d*0.5
	var flank := side(rot)*w*0.5
	return PackedVector2Array([pos+front,pos-front+flank,pos-front-flank])


# The outline a block is drawn with, which follows its formation: a square in
# square, a triangle in wedge, otherwise the plain rectangle.
static func form_poly(pos: Vector2, rot: float, w: float, d: float, u: Dictionary) -> PackedVector2Array:
	if is_wedge(u):
		if u.has("soldiers"): return fitted_wedge(pos,rot,w,d)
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
		return Geometry2D.is_point_in_polygon(p, form_poly(pos, rot, w, d,u))
	return point_in_unit(p, pos, rot, w, d)


static func _shape_poly(pos: Vector2, rot: float, w: float, d: float, as_wedge: bool) -> PackedVector2Array:
	# Internal callers already supply the effective footprint from span().
	return fitted_wedge(pos, rot, w, d) if as_wedge else unit_poly(pos, rot, w, d)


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


# A square stands its ground and fights on every side. A wedge drives into the
# block in front of it.
static func is_square(u: Dictionary) -> bool:
	return str(u.get("formation", "line")) == "square"


static func is_wedge(u: Dictionary) -> bool:
	return str(u.get("formation", "line")) == "wedge"


# Trace back along the wedge's axis to the face it entered. This also
# works after the point has crossed the target's far edge.
static func entry_face(point: Vector2, heading: Vector2, pos: Vector2, rot: float, w: float, d: float, u: Dictionary) -> String:
	if is_square(u):
		return "front"
	var back := -heading
	var f := back.dot(fwd(rot))
	var s := back.dot(side(rot))
	var rel := point - pos
	if is_wedge(u):
		# A diagonal approach can strike the base or a sloping edge.
		# Follow the axis back to the base and check its actual endpoints.
		if f < -0.00001:
			var to_base := (-d * 0.5 - rel.dot(fwd(rot))) / f
			if absf(rel.dot(side(rot)) + to_base * s) <= w * 0.5 + OVERLAP_EPS:
				return "rear"
		var tip := pos + fwd(rot) * d * 0.5
		return "front" if f > 0.0 and absf((tip - point).cross(heading)) <= minf(2.0, 0.1 * w) else "flank"
	var tf := (d * 0.5 - signf(f) * rel.dot(fwd(rot))) / absf(f) if absf(f) > 0.00001 else INF
	var ts := (w * 0.5 - signf(s) * rel.dot(side(rot))) / absf(s) if absf(s) > 0.00001 else INF
	if ts < tf:
		return "flank"
	return "front" if f > 0.0 else "rear"


# Two perimeter rings on an N by N grid have 8N - 16 distinct slots.
static func square_cells(u: Dictionary) -> int:
	return maxi(maxi(4,ceili(clampi(u.get("soldiers",30),1,120)/8.0)+2),clampi(u.get("rank_depth",0),0,120))


# Exact threshold hits belong to the lower band. Never cross the half/zero
# checkpoints early, even when an organization value is fractional.
static func org_cap(u: Dictionary) -> int:
	var maximum := float(u.get("org_max",1.0))
	var ratio := clampf(float(u.get("org",maximum))/maximum,0,1) if maximum>0 else 0.0
	if ratio<=0.0: return 5
	if ratio<=0.25: return 6
	if ratio<=0.5: return 7
	if ratio<=2.0/3.0: return 8
	if ratio<=5.0/6.0: return 9
	return 10

static func density(u: Dictionary) -> float:
	return clampf(float(u.get("density",3)),0,org_cap(u))

# Stored dimensions and square_pitch describe close order. Spread the
# centers in both axes, keeping the same files and ranks at every setting.
const SPACING := [4.0,3.0,2.25,1.75,1.45,1.25,1.16,1.10,1.06,1.03,1.0]

static func spacing_scale(u: Dictionary) -> float:
	if u.get("soldiers",0)<=1: return 1.0
	var level := density(u)
	var low := floori(level)
	return lerpf(SPACING[low],SPACING[mini(low+1,10)],level-low)

# The space a block actually takes up, which follows its formation: a square
# stands as a square, and a wedge reaches further forward and is narrower at
# the back. Everything that measures or collides with a block uses this, so the
# footprint is the size the block is drawn.
static func span(u: Dictionary) -> Vector2:
	return base_span(u)*spacing_scale(u)

static func base_span(u: Dictionary) -> Vector2:
	var w := float(u["w"])
	var d := float(u["d"])
	if is_square(u) and u.get("square_pitch",0.0)>0:
		return Vector2.ONE*square_cells(u)*float(u.square_pitch)
	if is_wedge(u) and u.has("soldiers") and u.get("rank_depth",0)>0:
		return Vector2(w,d)
	if is_wedge(u) or is_square(u):
		var s := maxf(w, d)
		return Vector2(s * WEDGE_BACK, s) if is_wedge(u) else Vector2(s, s)
	return Vector2(w, d)


# Does the line from a to b cross this area's edge?
static func _crosses(poly: PackedVector2Array, a: Vector2, b: Vector2) -> bool:
	for i in poly.size():
		if Geometry2D.segment_intersects_segment(a, b, poly[i], poly[(i + 1) % poly.size()]) != null:
			return true
	return false
