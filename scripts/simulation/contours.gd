extends RefCounted


# A point strictly inside a polygon, used for hole-vs-outer testing even when
# a hole touches its enclosing outline at a shared vertex.
static func _interior_point(poly: PackedVector2Array) -> Vector2:
	var tris := Geometry2D.triangulate_polygon(poly)
	if tris.size() >= 3:
		return (poly[tris[0]] + poly[tris[1]] + poly[tris[2]]) / 3.0
	var c := Vector2.ZERO
	for p: Vector2 in poly:
		c += p
	return c / maxf(float(poly.size()), 1.0)


# True for an outer contour rather than a hole enclosed by another polygon in
# parts (even depth = outer; odd depth = hole).
static func is_outer_contour(parts: Array, idx: int) -> bool:
	var p: PackedVector2Array = parts[idx]
	if p.size() < 3:
		return false
	var sample := _interior_point(p)
	var depth := 0
	for j in parts.size():
		if j == idx:
			continue
		var q: PackedVector2Array = parts[j]
		if q.size() >= 3 and Geometry2D.is_point_in_polygon(sample, q):
			depth += 1
	return depth % 2 == 0


# True when two rings have identical vertices up to cyclic shift or reversal.
static func polys_same_ring(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	var n := a.size()
	if n != b.size():
		return false
	if n == 0:
		return true
	for start in n:
		if not a[0].is_equal_approx(b[start]):
			continue
		var fwd_ok := true
		var rev_ok := true
		for k in range(1, n):
			if fwd_ok and not a[k].is_equal_approx(b[(start + k) % n]):
				fwd_ok = false
			if rev_ok and not a[k].is_equal_approx(b[(start - k + n) % n]):
				rev_ok = false
			if not fwd_ok and not rev_ok:
				break
		if fwd_ok or rev_ok:
			return true
	return false


# Terrain zones store a single outline. Both editing operations discard holes
# and keep the order of the outer rings returned by Geometry2D.
static func outer_contours(parts: Array) -> Array:
	var keep: Array = []
	for i in parts.size():
		var p: PackedVector2Array = parts[i]
		if p.size() >= 3 and is_outer_contour(parts, i):
			keep.append(p)
	return keep


static func clip_polygon(poly: PackedVector2Array, shape: PackedVector2Array) -> Array:
	return outer_contours(Geometry2D.clip_polygons(poly, shape))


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
				var outers := outer_contours(merged)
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
