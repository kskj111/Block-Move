extends RefCounted

# Reads a standard Block Move map — the painted kind, like "map 1" — and works
# the terrain out of the art itself, so no marker drawing is needed.
#
# What it looks for, and what it makes of it:
#   woods and orchards (dark green canopy)   rough
#   buildings (red-brown roofs, with their stone walls)   rough
#   rivers and standing water (pale blue)   impassable
#   loose rock and boulders (blue-grey)   impassable
# and what it leaves alone:
#   roads and cobbles (pale, washed out), ploughed fields, open ground.
#
# This is a reading of a painting, not a survey, so it is a first pass: it is
# meant to be looked at and corrected, not trusted blindly.

const WORK_MAX := 800
# More areas than this and the picture is not a map of this kind at all.
const SANE_MAX := 1500
# The smallest traced shape worth keeping, in working pixels. Below this it is
# texture, not terrain.
const MIN_AREA := 40.0
# A grey blob bigger than this share of the picture is a building, not a rock.
const ROCK_MAX_SHARE := 0.00012
# A building is between these shares of the picture. Bigger and it is a
# ploughed field wearing the same colours; smaller and it is bare earth.
const BUILDING_MIN_SHARE := 0.000012
const BUILDING_MAX_SHARE := 0.0016
# Buildings are grown by this many work pixels so the stone walls go with the
# roof rather than being left behind as loose rock.
const ROOF_GROW := 3

# What each pixel is. Ground is 0, so an unfilled index means "nothing here".
enum { GROUND, WOOD, WATER, ROOF, STONE, PALE, INK }


# Which of the above a pixel is.
static func classify(c: Color) -> int:
	var h := c.h * 360.0
	var s := c.s
	var v := c.v
	# Heavy ink outlines round every shape: not terrain, just edges.
	if v < 0.17:
		return INK
	# Roads, cobbles and other washed-out light stone.
	if s < 0.16 and v > 0.70:
		return PALE
	# Canopy: dark, clearly green.
	if h >= 65.0 and h <= 125.0 and s >= 0.20 and v < 0.55:
		return WOOD
	# Water: pale and blue, and never dark.
	if h >= 130.0 and h <= 210.0 and s < 0.34 and v >= 0.42:
		return WATER
	# Roofs and timber: warm red-brown, well saturated. The ground is a yellower
	# brown (hue 40-65), so the band has to stop short of it.
	if (h < 35.0 or h > 345.0) and s >= 0.28:
		return ROOF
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
		_: return "ground"


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return absf(a) * 0.5


# A 0/1 map from an alpha mask.
static func _flags_of(mask: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	for p in w * h:
		if mask[p * 4 + 3] != 0:
			out[p] = 1
	return out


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


# Grows a mask by n pixels, in place-ish: returns a new mask.
static func _grow(mask: PackedByteArray, w: int, h: int, n: int) -> PackedByteArray:
	var cur := mask
	for _step in n:
		var next := cur.duplicate()
		for y in h:
			for x in w:
				var p := y * w + x
				if cur[p] != 0:
					continue
				var hit := false
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						var nx := x + dx
						var ny := y + dy
						if nx < 0 or ny < 0 or nx >= w or ny >= h:
							continue
						if cur[ny * w + nx] != 0:
							hit = true
							break
					if hit:
						break
				if hit:
					next[p] = 1
		cur = next
	return cur


# Fills single-pixel gaps so a textured painting traces as solid shapes.
static func _close(mask: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var grow := mask.duplicate()
	for y in h:
		for x in w:
			var p := y * w + x
			if mask[p] != 0:
				continue
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var nx := x + dx
					var ny := y + dy
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					if mask[ny * w + nx] != 0:
						grow[p] = 1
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


# Traces a mask into polygons in map coordinates.
static func _trace(mask: PackedByteArray, w: int, h: int, sx: float, sy: float,
		epsilon: float, min_area: float) -> Array:
	var out: Array = []
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, mask)
	var bm := BitMap.new()
	bm.create_from_image_alpha(img, 0.5)
	for poly: PackedVector2Array in bm.opaque_to_polygons(Rect2i(0, 0, w, h), epsilon):
		if poly.size() < 3 or _area(poly) < min_area:
			continue
		var scaled := PackedVector2Array()
		for p: Vector2 in poly:
			scaled.append(Vector2(p.x * sx, p.y * sy))
		out.append(scaled)
	return out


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

	# One mask per category that becomes terrain.
	var masks := {}
	for k: int in [WOOD, WATER, ROOF, STONE]:
		var m := PackedByteArray()
		m.resize(w * h * 4)
		var any := false
		for p in w * h:
			if kind[p] == k:
				m[p * 4 + 3] = 255
				any = true
		if any:
			masks[k] = _close(m, w, h)

	var sx := map_size.x / float(w)
	var sy := map_size.y / float(h)
	var min_area := MIN_AREA
	var zones: Array = []
	var counts := {}

	# Woods, water: straight through.
	for k: int in [WOOD, WATER]:
		if not masks.has(k):
			continue
		var t := "rough" if k == WOOD else "impassable"
		for poly: PackedVector2Array in _trace(masks[k], w, h, sx, sy, epsilon, min_area):
			zones.append({"type": t, "poly": poly})
			counts[t] = int(counts.get(t, 0)) + 1

	# Buildings: the roof, grown so the stone walls come with it. A ploughed
	# field is the same warm brown as a roof, so only roof shapes of a sensible
	# size count: a field is one huge blob, a house is a small one.
	var building := PackedByteArray()
	building.resize(w * h)
	if masks.has(ROOF):
		var roof_flags := _flags_of(masks[ROOF], w, h)
		var kept := PackedByteArray()
		kept.resize(w * h)
		for poly: PackedVector2Array in _trace(_mask_of(roof_flags, w, h), w, h, 1.0, 1.0, epsilon, MIN_AREA):
			var share := _area(poly) / float(w * h)
			if share > BUILDING_MAX_SHARE or share < BUILDING_MIN_SHARE:
				continue
			_fill(kept, poly, w, h)
		var grown := _grow(_mask_of(kept, w, h), w, h, ROOF_GROW)
		for p in w * h:
			if grown[p * 4 + 3] != 0:
				building[p] = 1
	# Grey stone standing on its own is rock: impassable if it is a boulder,
	# a building if it is big enough to be one.
	if masks.has(STONE):
		var stone := PackedByteArray()
		stone.resize(w * h * 4)
		for p in w * h:
			if masks[STONE][p * 4 + 3] != 0 and building[p] == 0:
				stone[p * 4 + 3] = 255
		var big := float(w * h) * ROCK_MAX_SHARE
		for poly: PackedVector2Array in _trace(stone, w, h, sx, sy, epsilon, min_area):
			var t := "impassable" if _area(poly) < big * (sx * sy) else "rough"
			zones.append({"type": t, "poly": poly})
			counts[t] = int(counts.get(t, 0)) + 1
	# The building footprints themselves.
	if masks.has(ROOF):
		var bmask := PackedByteArray()
		bmask.resize(w * h * 4)
		for p in w * h:
			if building[p] != 0:
				bmask[p * 4 + 3] = 255
		for poly: PackedVector2Array in _trace(bmask, w, h, sx, sy, epsilon, min_area):
			zones.append({"type": "rough", "poly": poly})
			counts["rough"] = int(counts.get("rough", 0)) + 1

	if zones.size() > SANE_MAX:
		return {"error": "That image traced %d separate areas, which is too many to be a map of this kind. Try the marker importer instead." % zones.size()}
	return {"zones": zones, "counts": counts, "size": Vector2(w, h)}
