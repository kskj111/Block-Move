extends RefCounted

# Reads a standard Block Move map — the painted kind, like "map 1" — and works
# the terrain out of the art itself, so no marker drawing is needed.
#
# What it looks for, and what it makes of it:
#   woods and orchards (green canopy, dark leaves to lit)   rough
#   buildings (roofs, with their stone walls)               rough
#   ploughed fields, heath and bare earth (warm washes)     rough
#   rivers and standing water (pale blue)                   impassable
#   loose rock and boulders (blue-grey)                     impassable
# and what it leaves alone:
#   roads and cobbles (pale, washed out), open ground.
#
# The maps are paper — white, or a painted ground — with the terrain painted on
# it: anything with colour on it is a feature, and what separates a house from a
# ploughed field — both painted the same warm brown — is that a field is one
# huge wash while a house is a small shape, so each category is filtered by the
# size it ought to be.
#
# This is a reading of a painting, not a survey, so it is a first pass: it is
# meant to be looked at and corrected, not trusted blindly.

const Defs = preload("res://scripts/defs.gd")

const WORK_MAX := 1200
# The smallest traced shape worth keeping, in working pixels. Below this it is
# texture, not terrain.
const MIN_AREA := 40.0
# A lone tree is far smaller than a wood, a village house far smaller than a
# ploughed field, so their floors differ.
const MIN_WOOD := 14.0
const MIN_FIELD := 40.0
# A grey blob bigger than this share of the picture is a building, not a rock.
const ROCK_MAX_SHARE := 0.00012
# A building is between these shares of the picture. Bigger and it is a
# ploughed field wearing the same colours; smaller and it is bare earth.
const BUILDING_MIN_SHARE := 0.000012
const BUILDING_MAX_SHARE := 0.0016
# Buildings are grown by this many work pixels so the stone walls go with the
# roof rather than being left behind as loose rock.
const ROOF_GROW := 3
# Woods are grown by this much once closed, so the dotted canopies of the
# painting come back as one shape rather than a shower of leaf.
const WOOD_GROW := 1

# What each pixel is. Ground is 0, so an unfilled index means "nothing here".
enum { GROUND, WOOD, WATER, ROOF, STONE, FIELD, PALE, INK }


# Which of the above a pixel is.
static func classify(c: Color) -> int:
	var h := c.h * 360.0
	var s := c.s
	var v := c.v
	# Heavy ink outlines round every shape: not terrain, just edges. Dark
	# brushwork that is still clearly green or warm is the thing it draws,
	# so the deepest leaves and the brightest roofs keep their colours. The
	# hue floors here keep a map's dark grass out of the woods.
	if v < 0.17:
		if s >= 0.25 and h >= 75.0 and h <= 165.0:
			return WOOD
		if s >= 0.25 and (h < 40.0 or h > 340.0):
			return ROOF
		return INK
	# Roads, cobbles and other washed-out light stone.
	if s < 0.16 and v > 0.70:
		return PALE
	# Canopy: green, from the dark leaves under the trees to the lit ones. A
	# map's grass sits at hue 50-65, so the band starts above it and stops
	# cleanly before pale blue water.
	if h >= 68.0 and h < 145.0 and s >= 0.22 and v < 0.75:
		return WOOD
	# Water: pale and blue, and never dark.
	if h >= 145.0 and h <= 215.0 and s < 0.34 and v >= 0.42:
		return WATER
	# Roofs and timber: warm red-brown, well saturated. The ground is a yellower
	# brown (hue 40-65), so the band has to stop short of it.
	if (h < 35.0 or h > 345.0) and s >= 0.28:
		return ROOF
	# Ploughed fields, heath and bare earth: pale warm washes. A painted map's
	# open ground is a darker khaki, so the band sits above it; paper is too
	# washed out for this and stone too grey. A broad wash becomes one rough
	# area, while the specks painted on it are filtered away by size.
	if h >= 30.0 and h < 68.0 and s >= 0.20 and v >= 0.62 and v < 0.95:
		return FIELD
	# Grey stone: almost no colour left, and cool rather than warm.
	if s < 0.20 and v >= 0.28 and (h < 40.0 or h > 175.0):
		return STONE
	return GROUND


# The colour a category is drawn in, for the summary the caller shows.
static func label_of(kind: int) -> String:
	match kind:
		WOOD: return "woods and orchards"
		WATER: return "water"
		ROOF, STONE: return "buildings and rock"
		FIELD: return "fields and bare earth"
		_: return "ground"


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return absf(a) * 0.5


# True when a traced shape is a thin ribbon rather than a patch: a cobbled road
# or a path. A ploughed field is a broad wash; the roads on a painted map run
# as long narrow threads of the same pale colour, and are meant to be walked on.
static func _slim(poly: PackedVector2Array) -> bool:
	var per := 0.0
	for i in poly.size():
		per += poly[i].distance_to(poly[(i + 1) % poly.size()])
	if per <= 0.0:
		return false
	return _area(poly) / (per * per) < 0.012


# An alpha mask from a 0/1 map.
static func _mask_of(flags: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(w * h * 4)
	for p in w * h:
		if flags[p] != 0:
			m[p * 4 + 3] = 255
	return m


# Marks every pixel of a 0/1 map that lies inside a polygon.
static func _fill(flags: PackedByteArray, poly: PackedVector2Array, w: int, h: int) -> void:
	var minx := 1e9
	var miny := 1e9
	var maxx := -1e9
	var maxy := -1e9
	for p: Vector2 in poly:
		minx = minf(minx, p.x)
		miny = minf(miny, p.y)
		maxx = maxf(maxx, p.x)
		maxy = maxf(maxy, p.y)
	for y in range(maxi(0, int(miny)), mini(h - 1, int(maxy) + 1) + 1):
		for x in range(maxi(0, int(minx)), mini(w - 1, int(maxx) + 1) + 1):
			if Geometry2D.is_point_in_polygon(Vector2(x + 0.5, y + 0.5), poly):
				flags[y * w + x] = 1


# True when the middle of this shape sits on the given 0/1 map, which is how a
# roof-coloured speck painted inside a ploughed field is told from a house.
static func _centre_on(flags: PackedByteArray, w: int, h: int, poly: PackedVector2Array) -> bool:
	if flags.size() == 0 or poly.is_empty():
		return false
	var c := Vector2.ZERO
	for p: Vector2 in poly:
		c += p
	c /= poly.size()
	var x := clampi(int(c.x), 0, w - 1)
	var y := clampi(int(c.y), 0, h - 1)
	return flags[y * w + x] != 0


# The morphology below works on 0/1 maps, one byte per pixel. Each step is a
# three-wide pass first across, then down, so a pixel is visited twice rather
# than nine times.

static func _dilate_x(src: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	for y in h:
		var row := y * w
		for x in w:
			if src[row + x] != 0 or (x > 0 and src[row + x - 1] != 0) or (x < w - 1 and src[row + x + 1] != 0):
				out[row + x] = 1
	return out


static func _dilate_y(src: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	for y in h:
		var row := y * w
		var up := row - w
		var down := row + w
		for x in w:
			if src[row + x] != 0 \
					or (y > 0 and src[up + x] != 0) \
					or (y < h - 1 and src[down + x] != 0):
				out[row + x] = 1
	return out


static func _erode_x(src: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	for y in h:
		var row := y * w
		for x in w:
			if src[row + x] == 0:
				continue
			if x > 0 and src[row + x - 1] == 0:
				continue
			if x < w - 1 and src[row + x + 1] == 0:
				continue
			out[row + x] = 1
	return out


static func _erode_y(src: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	for y in h:
		var row := y * w
		var up := row - w
		var down := row + w
		for x in w:
			if src[row + x] == 0:
				continue
			if y > 0 and src[up + x] == 0:
				continue
			if y < h - 1 and src[down + x] == 0:
				continue
			out[row + x] = 1
	return out


# Grows a 0/1 map by n pixels.
static func _grow(mask: PackedByteArray, w: int, h: int, n: int) -> PackedByteArray:
	var cur := mask
	for _step in n:
		cur = _dilate_y(_dilate_x(cur, w, h), w, h)
	return cur


# Fills single-pixel gaps so a textured painting traces as solid shapes:
# a dilation followed by an erosion, eight-neighbours both ways.
static func _close(mask: PackedByteArray, w: int, h: int) -> PackedByteArray:
	return _erode_y(_erode_x(_dilate_y(_dilate_x(mask, w, h), w, h), w, h), w, h)


# Traces a mask into outer polygons (holes dropped) in scaled coordinates.
static func _trace(mask: PackedByteArray, w: int, h: int, sx: float, sy: float,
		epsilon: float, min_area: float) -> Array:
	var out: Array = []
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, mask)
	var bm := BitMap.new()
	bm.create_from_image_alpha(img, 0.5)
	var raw: Array = []
	for poly: PackedVector2Array in bm.opaque_to_polygons(Rect2i(0, 0, w, h), epsilon):
		if poly.size() >= 3:
			raw.append(poly)
	for i in raw.size():
		if not Defs.is_outer_contour(raw, i):
			continue
		var poly: PackedVector2Array = raw[i]
		if _area(poly) < min_area:
			continue
		if sx == 1.0 and sy == 1.0:
			out.append(poly)
		else:
			out.append(_scale_poly(poly, sx, sy))
	return out


static func _scale_poly(poly: PackedVector2Array, sx: float, sy: float) -> PackedVector2Array:
	var scaled := PackedVector2Array()
	for p: Vector2 in poly:
		scaled.append(Vector2(p.x * sx, p.y * sy))
	return scaled


# Reads the map and returns {"zones": [...], "counts": {...}, "size": Vector2}
# or {"error": ...}.
static func build(img: Image, map_size: Vector2, epsilon: float = 2.5) -> Dictionary:
	if img == null or img.is_empty():
		return {"error": "That file is not an image."}
	var work := img.duplicate() as Image
	work.convert(Image.FORMAT_RGBA8)
	var w := work.get_width()
	var h := work.get_height()
	if w < 8 or h < 8:
		return {"error": "That image is too small to read."}
	if maxi(w, h) > WORK_MAX:
		var f := float(WORK_MAX) / float(maxi(w, h))
		w = maxi(8, int(round(float(w) * f)))
		h = maxi(8, int(round(float(h) * f)))
		work.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var data := work.get_data()
	var kind := PackedByteArray()
	kind.resize(w * h)
	for p in w * h:
		if data[p * 4 + 3] < 128:
			continue
		kind[p] = classify(Color8(data[p * 4], data[p * 4 + 1], data[p * 4 + 2]))

	# One set of flags per category that becomes terrain.
	var flags := {}
	for k: int in [WOOD, WATER, ROOF, STONE, FIELD]:
		var f := PackedByteArray()
		f.resize(w * h)
		var any := false
		for p in w * h:
			if kind[p] == k:
				f[p] = 1
				any = true
		if any:
			flags[k] = f

	var sx := map_size.x / float(w)
	var sy := map_size.y / float(h)
	var zones: Array = []
	var counts := {}

	# Woods and orchards: the painted canopy is a shower of leaf dots, so close
	# and grow it a little first. A wood then traces as one shape and a lone
	# tree survives as a small patch rather than being lost.
	var wood := PackedByteArray()
	wood.resize(w * h)
	if flags.has(WOOD):
		wood = _grow(_close(flags[WOOD], w, h), w, h, WOOD_GROW)
		for poly: PackedVector2Array in _trace(_mask_of(wood, w, h), w, h, sx, sy, epsilon, MIN_WOOD):
			zones.append({"type": "rough", "poly": poly})
			counts["rough"] = int(counts.get("rough", 0)) + 1

	# Water: straight through.
	if flags.has(WATER):
		for poly: PackedVector2Array in _trace(_mask_of(flags[WATER], w, h), w, h, sx, sy, epsilon, MIN_AREA):
			zones.append({"type": "impassable", "poly": poly})
			counts["impassable"] = int(counts.get("impassable", 0)) + 1

	# Ploughed fields, heath and bare earth: one rough area per patch. A warm
	# wash too big to be a building is a field wearing roof colours, so the
	# oversized roof blobs join them.
	var field := PackedByteArray()
	field.resize(w * h)
	var kept := PackedByteArray()
	kept.resize(w * h)
	if flags.has(FIELD):
		field = _grow(_close(flags[FIELD], w, h), w, h, 1)
	if flags.has(ROOF):
		var roof := _close(flags[ROOF], w, h)
		var roof_min := minf(MIN_AREA, float(w * h) * BUILDING_MIN_SHARE)
		for poly: PackedVector2Array in _trace(_mask_of(roof, w, h), w, h, 1.0, 1.0, epsilon, roof_min):
			var share := _area(poly) / float(w * h)
			if share < BUILDING_MIN_SHARE:
				# Too small to be anything: a speck of texture.
				continue
			if share > BUILDING_MAX_SHARE:
				# Too big to be a building: a ploughed field or orchard.
				_fill(field, poly, w, h)
				continue
			# A roof-coloured speck painted inside a field patch is the field,
			# not a house standing on it.
			if _centre_on(field, w, h, poly):
				continue
			_fill(kept, poly, w, h)
	if flags.has(FIELD) or flags.has(ROOF):
		# Evaluate _slim in working-image space so non-uniform sx/sy cannot
		# distort the area/perimeter^2 ratio.
		for poly: PackedVector2Array in _trace(_mask_of(_close(field, w, h), w, h), w, h, 1.0, 1.0, epsilon, MIN_FIELD):
			if _slim(poly):
				continue
			zones.append({"type": "rough", "poly": _scale_poly(poly, sx, sy)})
			counts["rough"] = int(counts.get("rough", 0)) + 1

	# Buildings: the roof, grown so the stone walls come with it rather than
	# being left behind as loose rock.
	var building := PackedByteArray()
	building.resize(w * h)
	if flags.has(ROOF):
		var grown := _grow(kept, w, h, ROOF_GROW)
		for p in w * h:
			if grown[p] != 0:
				building[p] = 1
	# Grey stone standing on its own is rock: impassable if it is a boulder,
	# a building if it is big enough to be one. Grey inside a wood or a field
	# is that texture's own shading, not a stone.
	if flags.has(STONE):
		var stone := PackedByteArray()
		stone.resize(w * h)
		for p in w * h:
			if flags[STONE][p] != 0 and building[p] == 0:
				stone[p] = 1
		var big := float(w * h) * ROCK_MAX_SHARE
		# Keep poly in working-image coordinates until after _centre_on checks.
		for poly: PackedVector2Array in _trace(_mask_of(_close(stone, w, h), w, h), w, h, 1.0, 1.0, epsilon, MIN_AREA):
			if _centre_on(wood, w, h, poly) or _centre_on(field, w, h, poly):
				continue
			var t := "impassable" if _area(poly) < big else "rough"
			zones.append({"type": t, "poly": _scale_poly(poly, sx, sy)})
			counts[t] = int(counts.get(t, 0)) + 1
	# The building footprints themselves.
	if flags.has(ROOF):
		var bmask := PackedByteArray()
		bmask.resize(w * h * 4)
		for p in w * h:
			if building[p] != 0:
				bmask[p * 4 + 3] = 255
		for poly: PackedVector2Array in _trace(bmask, w, h, sx, sy, epsilon, MIN_AREA):
			zones.append({"type": "rough", "poly": poly})
			counts["rough"] = int(counts.get("rough", 0)) + 1

	return {"zones": zones, "counts": counts, "size": Vector2(w, h)}
