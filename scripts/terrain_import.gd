extends RefCounted

# Reads a colour-coded marker image and turns it into terrain zones. The
# marker is painted on a plain background, one colour per kind of terrain,
# and is scaled to the map, so it lines up with the map image underneath.
#
# Colours are matched by hue, so any shade of the right colour works:
#   yellow  impassable      green  rough
#   blue    slope           red    horrible
#   white   height          magenta height
# White, pale and near-black pixels are ignored, so a washed-out edge or a
# black outline does not become terrain; transparent pixels are unpainted.

# One entry per marker colour, in the order the masks are built.
const MARKERS: Array = [
	{"label": "yellow", "type": "impassable", "hue": 50.0},
	{"label": "green", "type": "rough", "hue": 120.0},
	{"label": "blue", "type": "slope", "hue": 225.0},
	{"label": "red", "type": "horrible", "hue": 355.0},
	{"label": "magenta", "type": "height", "hue": 300.0},
]

# Marker images are scaled down to about this size before they are traced, so
# a full-resolution painting does not take all day or make huge polygons.
const WORK_MAX := 450


# The index of the marker that means a kind of terrain.
static func _index_of(kind: String) -> int:
	for i in MARKERS.size():
		if MARKERS[i]["type"] == kind:
			return i
	return -1


# The index into MARKERS of the colour this pixel is, or -1 for no marker.
# Painted markers are soft and textured, so muted and shaded versions of the
# colour count too; only pale, washed-out and near-black pixels are ignored.
# White is a marker in its own right: it means a height.
static func marker_index(r: int, g: int, b: int) -> int:
	var mx := maxi(maxi(r, g), b)
	var mn := mini(mini(r, g), b)
	if mn >= 200 and mx - mn <= 40:
		return _index_of("height")
	if mx < 70 or mx - mn < 28:
		return -1
	var d := float(mx - mn)
	var h := 0.0
	if mx == r:
		h = 60.0 * fmod(float(g - b) / d, 6.0)
	elif mx == g:
		h = 60.0 * (float(b - r) / d + 2.0)
	else:
		h = 60.0 * (float(r - g) / d + 4.0)
	if h < 0.0:
		h += 360.0
	var best := -1
	var best_off := 361.0
	for i in MARKERS.size():
		var off := absf(h - float(MARKERS[i]["hue"]))
		if off > 180.0:
			off = 360.0 - off
		if off < best_off:
			best_off = off
			best = i
	return best


# A contour is the outside of a blob rather than a hole in one when an even
# number of the other contours enclose it. (A hole is enclosed once; an island
# inside a hole twice, and that is a blob again.)
static func _is_outer(polys: Array, i: int) -> bool:
	var depth := 0
	for j in polys.size():
		if j != i and Geometry2D.is_point_in_polygon(polys[i][0], polys[j]):
			depth += 1
	return depth % 2 == 0


# More outlines than this and the picture is not a marker drawing at all, but
# a map or a photograph that happens to contain the marker colours. Nothing is
# created in that case, so a mis-click cannot fill the map with rubbish.
const SANE_MAX := 300


# The area a polygon encloses, in its own units.
static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return absf(a) * 0.5


# Fills the hairline gaps a painted marker leaves behind, without rounding the
# shapes off: grow every colour by a pixel, then take a pixel back.
static func _close(idx: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var grow := idx.duplicate()
	for y in h:
		for x in w:
			var p := y * w + x
			if idx[p] != 0:
				continue
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var nx := x + dx
					var ny := y + dy
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					if idx[ny * w + nx] != 0:
						grow[p] = idx[ny * w + nx]
						break
				if grow[p] != 0:
					break
	var back := grow.duplicate()
	for y in h:
		for x in w:
			var p := y * w + x
			if grow[p] == 0:
				continue
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx := x + d.x
				var ny := y + d.y
				if nx < 0 or ny < 0 or nx >= w or ny >= h or grow[ny * w + nx] == 0:
					back[p] = 0
					break
	return back


# Traces the marker image into zones, in map coordinates.
# Returns {"zones": [...], "counts": {...}, "size": Vector2} or {"error": ...}.
static func build(img: Image, map_size: Vector2, epsilon: float = 3.0) -> Dictionary:
	if img == null or img.is_empty():
		return {"error": "That file is not an image."}
	var work := img.duplicate() as Image
	work.convert(Image.FORMAT_RGBA8)
	var w := work.get_width()
	var h := work.get_height()
	if w < 2 or h < 2:
		return {"error": "That image is too small to read."}
	if maxi(w, h) > WORK_MAX:
		var f := float(WORK_MAX) / float(maxi(w, h))
		w = maxi(2, int(round(float(w) * f)))
		h = maxi(2, int(round(float(h) * f)))
		# Averaging, not picking, so a dithered or speckled painting reads as
		# the colour it was meant to be.
		work.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var data := work.get_data()
	# One pass over the picture: which marker colour, if any, each pixel is.
	# Transparent pixels are unpainted, so a marker drawn on a see-through
	# background does not turn into a great slab of terrain.
	var idx := PackedByteArray()
	idx.resize(w * h)
	for p in w * h:
		if data[p * 4 + 3] < 128:
			continue
		idx[p] = marker_index(data[p * 4], data[p * 4 + 1], data[p * 4 + 2]) + 1
	idx = _close(idx, w, h)
	# A mask per colour, traced into outlines.
	var zones: Array = []
	var counts := {}
	var sx := map_size.x / float(w)
	var sy := map_size.y / float(h)
	for i in MARKERS.size():
		var kind: String = MARKERS[i]["type"]
		var mask := PackedByteArray()
		mask.resize(w * h * 4)
		var any := false
		for p in w * h:
			if idx[p] == i + 1:
				mask[p * 4 + 3] = 255
				any = true
		if not any:
			continue
		var bm := BitMap.new()
		bm.create_from_image_alpha(Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, mask), 0.5)
		var polys: Array = []
		for poly: PackedVector2Array in bm.opaque_to_polygons(Rect2i(0, 0, w, h), epsilon):
			if poly.size() >= 3:
				polys.append(poly)
		for j in polys.size():
			if not _is_outer(polys, j):
				continue
			# Speckle left by the texture of the painting is not a zone.
			if _area(polys[j]) < float(w * h) * 0.00001:
				continue
			var scaled := PackedVector2Array()
			for p: Vector2 in polys[j]:
				scaled.append(Vector2(p.x * sx, p.y * sy))
			zones.append({"type": kind, "poly": scaled})
			counts[kind] = int(counts.get(kind, 0)) + 1
	if zones.size() > SANE_MAX:
		return {"error": "That image does not look like a terrain marker drawing: it traced %d separate areas. Paint the zones on a copy of the map in the marker colours and try again." % zones.size()}
	return {"zones": zones, "counts": counts, "size": Vector2(w, h)}
