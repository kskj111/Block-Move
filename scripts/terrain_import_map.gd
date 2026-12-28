extends RefCounted

# Reads a standard Block Move map — the painted kind, like "map 1" — and works
# the terrain out of the art itself, so no marker drawing is needed.
#
# What it looks for, and what it makes of it:
#   trees and shrubs                                       woods / brush
#   buildings (separate trained detector)                   building
#   ploughed fields, heath and bare earth (warm washes)     rough
#   rivers and standing water (pale blue)                   impassable
#   loose rock and boulders (blue-grey)                     impassable
# and what it leaves alone:
#   roads and cobbles (pale, washed out), open ground.
#
const Buildings = preload("building_import.gd")
const Defs = preload("res://scripts/defs.gd")

const WORK_MAX := 1200
# The smallest traced shape worth keeping, in working pixels. Below this it is
# texture, not terrain.
const MIN_AREA := 40.0
const MIN_FIELD := 40.0
# Large stone washes remain rough ground.
const ROCK_MAX_SHARE := 0.00012
const FIELD_SHARE := 0.0016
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
		if poly.size() >= 3 and _area(poly)>=min_area:
			raw.append(poly)
	for i in raw.size():
		if not Defs.is_outer_contour(raw, i):
			continue
		var poly: PackedVector2Array = raw[i]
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


static func _bounds(poly: PackedVector2Array) -> Rect2:
	var box := Rect2(poly[0],Vector2.ZERO)
	for p in poly: box = box.expand(p)
	return box

# Growing and simplifying a terrain mask can bridge a roof again. Cut
# footprints back out, including holes that a single zone cannot represent.
static func _subtract(poly: PackedVector2Array, roof: PackedVector2Array) -> Array:
	if Geometry2D.intersect_polygons(poly,roof).is_empty(): return [poly]
	var result := Geometry2D.clip_polygons(poly,roof)
	if not result.any(func(p): return Geometry2D.is_polygon_clockwise(p)): return result
	var box := _bounds(poly).grow(1)
	box.end = Vector2(_bounds(roof).get_center().x,box.end.y)
	var left := PackedVector2Array([box.position,Vector2(box.end.x,box.position.y),box.end,Vector2(box.position.x,box.end.y)])
	var halves := Geometry2D.clip_polygons(poly,left)
	halves.append_array(Geometry2D.intersect_polygons(poly,left))
	var pieces := []
	# Only clip output has a defined winding. Uncut imported contours
	# can use either winding.
	for half in halves:
		for part in Geometry2D.clip_polygons(half,roof):
			if not Geometry2D.is_polygon_clockwise(part): pieces.append(part)
	return pieces

static func _clear_footprints(zones: Array, n: int, kind: String) -> Dictionary:
	var output := zones.slice(0,n)
	var boxes := []
	for z in output: boxes.append(_bounds(z.poly))
	var counts := {}
	if n>0: counts[kind] = n
	for zone in zones.slice(n):
		var bounds := _bounds(zone.poly)
		var pieces := [zone.poly]
		for i in n:
			if not bounds.intersects(boxes[i]): continue
			var next := []
			for piece in pieces: next.append_array(_subtract(piece,zones[i].poly))
			pieces = next
		for piece in pieces:
			if piece.size()<3 or Geometry2D.triangulate_polygon(piece).is_empty(): continue
			output.append({"type":zone.type,"poly":piece})
			counts[zone.type] = counts.get(zone.type,0)+1
	return {"zones":output,"counts":counts}

# Count canopy, olive leaves and dark outline pixels independently in
# 5x5 windows. Dense shrubs retain their colour class even in large patches.
static func vegetation(img: Image, map_size: Vector2) -> Dictionary:
	if img==null or img.is_empty(): return {"error":"That file is not an image."}
	var work := img.duplicate() as Image
	work.convert(Image.FORMAT_RGBA8)
	var factor := minf(1.0,1600.0/maxi(work.get_width(),work.get_height()))
	var w := maxi(1,roundi(work.get_width()*factor))
	var h := maxi(1,roundi(work.get_height()*factor))
	if mini(w,h)<8: return {"error":"That image is too small to read."}
	if factor<1: work.resize(w,h,Image.INTERPOLATE_BILINEAR)
	var data := work.get_data()
	var stride := w+1
	var sums := PackedInt64Array()
	sums.resize(stride*(h+1))
	for y in h:
		var row := 0
		for x in w:
			var p := (y*w+x)*4
			if data[p+3]>=128:
				var r := data[p]
				var g := data[p+1]
				var b := data[p+2]
				if g>=r+8 and g-b>=12 and g<155: row += 1
				elif g>=r+1 and g-b>=17 and g<175: row += 256
				if r+g+b<115: row += 65536
			var idx := y*stride+x+1
			sums[idx+stride] = sums[idx]+row
	var trees := PackedByteArray()
	var brush := PackedByteArray()
	trees.resize(w*h*4)
	brush.resize(w*h*4)
	for y in h:
		var top := maxi(0,y-2)*stride
		var bottom := mini(h,y+3)*stride
		for x in w:
			var a := maxi(0,x-2)
			var b := mini(w,x+3)
			var counts := sums[bottom+b]-sums[bottom+a]-sums[top+b]+sums[top+a]
			var green := counts&255
			var olive := (counts>>8)&255
			var ink := counts>>16
			var index := (y*w+x)*4+3
			if green>=5 and green>=olive and (ink>=1 or green>=13):
				trees[index] = 255
			elif olive>=4 and ink>=2 and olive>green:
				brush[index] = 255
	var zones := []
	var counts := {}
	for kind in ["woods","brush"]:
		var forest: bool = kind=="woods"
		var mask := trees if forest else brush
		for poly in _trace(mask,w,h,map_size.x/w,map_size.y/h,1.3,14 if forest else 9):
			zones.append({"type":kind,"poly":poly})
			counts[kind] = counts.get(kind,0)+1
	var result := _clear_footprints(zones,counts.get("woods",0),"woods")
	result.trees = trees
	result.brush = brush
	result.size = Vector2i(w,h)
	return result

# Reads the map and returns {"zones": [...], "counts": {...}, "size": Vector2}
# or {"error": ...}.
static func build(img: Image, map_size: Vector2, epsilon: float = 2.5) -> Dictionary:
	if img == null or img.is_empty():
		return {"error": "That file is not an image."}
	var detected := Buildings.build(img,map_size)
	if detected.has("error"): return detected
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
	# Reserve detected footprints before interpreting terrain colours.
	var reserved := PackedByteArray()
	reserved.resize(w*h)
	for zone in detected.zones:
		_fill(reserved,_scale_poly(zone.poly,w/map_size.x,h/map_size.y),w,h)
	var greenery := vegetation(img,map_size)
	var data := work.get_data()
	var kind := PackedByteArray()
	kind.resize(w * h)
	for p in w * h:
		if reserved[p]!=0 or data[p * 4 + 3] < 128:
			continue
		var gy := int((int(p/w)+0.5)*greenery.size.y/h)
		var gx := int((p%w+0.5)*greenery.size.x/w)
		var offset: int = (gy*greenery.size.x+gx)*4+3
		if greenery.trees[offset]!=0 or greenery.brush[offset]!=0: continue
		kind[p] = classify(Color8(data[p * 4], data[p * 4 + 1], data[p * 4 + 2]))

	# One set of flags per category that becomes terrain.
	var flags := {}
	for k: int in [WATER, ROOF, STONE, FIELD]:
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
	var zones: Array = detected.zones
	var roof_count := zones.size()

	zones.append_array(greenery.zones)

	# Water: straight through.
	if flags.has(WATER):
		for poly: PackedVector2Array in _trace(_mask_of(flags[WATER], w, h), w, h, sx, sy, epsilon, MIN_AREA):
			zones.append({"type": "impassable", "poly": poly})

	# Ploughed fields, heath and bare earth: one rough area per patch. A warm
	# wash too big to be a building is a field wearing roof colours, so the
	# oversized roof blobs join them.
	var field := PackedByteArray()
	field.resize(w * h)
	if flags.has(FIELD):
		field = _grow(_close(flags[FIELD], w, h), w, h, 1)
	if flags.has(ROOF):
		var roof := _close(flags[ROOF], w, h)
		var minimum := maxf(MIN_FIELD,float(w*h)*FIELD_SHARE)
		for poly: PackedVector2Array in _trace(_mask_of(roof,w,h),w,h,1.0,1.0,epsilon,minimum):
			_fill(field,poly,w,h)
	if flags.has(FIELD) or flags.has(ROOF):
		# Evaluate _slim in working-image space so non-uniform sx/sy cannot
		# distort the area/perimeter^2 ratio.
		for poly: PackedVector2Array in _trace(_mask_of(_close(field, w, h), w, h), w, h, 1.0, 1.0, epsilon, MIN_FIELD):
			if _slim(poly):
				continue
			zones.append({"type": "rough", "poly": _scale_poly(poly, sx, sy)})

	# Ignore stone shading within woods or fields.
	if flags.has(STONE):
		var stone: PackedByteArray = flags[STONE]
		var big := float(w * h) * ROCK_MAX_SHARE
		# Keep poly in working-image coordinates until after _centre_on checks.
		for poly: PackedVector2Array in _trace(_mask_of(_close(stone, w, h), w, h), w, h, 1.0, 1.0, epsilon, MIN_AREA):
			if _centre_on(field, w, h, poly):
				continue
			var t := "impassable" if _area(poly) < big else "rough"
			zones.append({"type": t, "poly": _scale_poly(poly, sx, sy)})

	var result := _clear_footprints(zones,roof_count,"building")
	result.size = Vector2(w,h)
	return result
