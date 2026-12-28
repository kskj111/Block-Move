extends RefCounted

# Local inference for default BlockMove artwork. The trainer uses the same
# RGB bins, ink threshold and 3, 9 and 15 pixel neighbourhoods.
const Model = preload("core/building_model.gd")
const WORK_MAX := 2048

static func _mask(img: Image, original: Image) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var pixels := img.get_data()
	var palette := Marshalls.base64_to_raw(Model.PALETTE)
	var stride := w+16
	# Three counters packed in one summed-area table. Subtract corners
	# before unpacking. Each local sum is <=225 and fits in ten bits.
	var sums := PackedInt32Array()
	sums.resize(stride*(h+16))
	var weights := [0,1,1024]
	var paper := 0
	for y in h:
		var row := 0
		var index := (y+8)*stride+8
		for x in w:
			var p := (y*w+x)*4
			if pixels[p+3]>=128:
				var r := pixels[p]
				var g := pixels[p+1]
				var b := pixels[p+2]
				if r+g+b>710: paper += 1
				if r+g+b<170:
					row += 1048576
				else:
					var code := ((r>>3)<<10) | ((g>>3)<<5) | (b>>3)
					row += weights[(palette[code>>2]>>((code&3)*2))&3]
			else: paper += 1
			sums[index] = row+sums[index-stride]
			index += 1
		for x in 8:
			sums[index+x] = sums[index-1]
	for y in range(h+8,h+16):
		for x in stride: sums[y*stride+x] = sums[(h+7)*stride+x]
	var isolated := paper>0.75*w*h
	var alpha := PackedByteArray()
	var native := isolated and original.get_width()==2*w and original.get_height()==2*h
	var source := original.get_data() if native else pixels
	var evidence := PackedByteArray()
	evidence.resize(w*h)
	alpha.resize(source.size())
	var tree := PackedInt32Array(Model.TREE)
	var delta := stride+1
	for y in h:
		var index := (y+8)*stride+8
		for x in w:
			var p := (y*w+x)*4
			var i := index+x
			if pixels[p+3]<128: continue
			var a := i+7*delta
			var b := i-8*delta
			var broad := sums[a]+sums[b]-sums[a-15]-sums[b+15]
			# No ink anywhere nearby. Accept solid terracotta swatches
			# on simple painted plans as well as outlined artwork.
			if ((broad>>20)&1023)==0:
				if pixels[p]>140 and pixels[p]>pixels[p+1]*2 and pixels[p+2]<90:
					evidence[p>>2] = 100
					if native:
						var at := (y*4*w+x*2)*4+3
						alpha[at] = 255
						alpha[at+4] = 255
						alpha[at+8*w] = 255
						alpha[at+8*w+4] = 255
					else: alpha[p+3] = 255
				continue
			a = i+4*delta
			b = i-5*delta
			var mid := sums[a]+sums[b]-sums[a-9]-sums[b+9]
			if ((mid>>20)&1023)<3: continue
			a = i+delta
			b = i-2*delta
			var small := sums[a]+sums[b]-sums[a-3]-sums[b+3]
			var node := 0
			while tree[node]>=0:
				var feature := tree[node]
				var scale := feature%3
				var value := small if scale==0 else (mid if scale==1 else broad)
				var count := (value>>(10*int(feature/3)))&1023
				node = node+3 if count<=tree[node+1] else tree[node+2]*3
			evidence[p>>2] = tree[node+1]
			var light := pixels[p]+pixels[p+1]+pixels[p+2]
			if native:
				var at := (y*4*w+x*2)*4
				for k in 4:
					var q := at+(k&1)*4+(k>>1)*8*w
					var intensity := source[q]+source[q+1]+source[q+2]
					if source[q+3]>=128 and intensity<305: alpha[q+3] = 255
			elif isolated:
				if light<240: alpha[p+3] = 255
			elif (tree[node+1]>=52 and light<138) or (tree[node+1]>=91 and light>=310 and light<565):
				alpha[p+3] = 255
	if native:
		w *= 2
		h *= 2
	var mask := BitMap.new()
	mask.create_from_image_alpha(Image.create_from_data(w,h,false,Image.FORMAT_RGBA8,alpha))
	return {"mask":mask,"isolated":isolated,"evidence":evidence,"pixels":pixels}

# Check the enclosed roof as a whole. Ink alone can trace isolated black
# decorations or grey rocks with almost no variation in colour.
static func _roof(poly: PackedVector2Array, detection: Dictionary, stride: int, ratio: float) -> bool:
	var bounds := Rect2(poly[0],Vector2.ZERO)
	for point in poly: bounds = bounds.expand(point)
	var total := 0
	var score := 0
	var chroma := Vector2.ZERO
	var squared := 0.0
	var pixels: PackedByteArray = detection.pixels
	var evidence: PackedByteArray = detection.evidence
	var step := maxi(1,int(2*ratio))
	# Offset outlines can extend past any edge of the source image.
	var rows := floori(mini(evidence.size(),pixels.size() >> 2)/float(stride))
	bounds = bounds.intersection(Rect2(0,0,stride*ratio,rows*ratio))
	for y in range(int(bounds.position.y),int(bounds.end.y),step):
		for x in range(int(bounds.position.x),int(bounds.end.x),step):
			if not Geometry2D.is_point_in_polygon(Vector2(x+0.5,y+0.5),poly): continue
			var i := int(y/ratio)*stride+int(x/ratio)
			score += evidence[i]
			total += 1
			var p := i*4
			var sample := Vector2(pixels[p]-pixels[p+1],pixels[p+1]-pixels[p+2])
			chroma += sample
			squared += sample.length_squared()
	if total==0: return false
	if detection.isolated: return score>total*22
	var variance := squared/total-(chroma/total).length_squared()
	return score>total*50 and (variance>24.0 or score==total*100)

# Seal narrow breaks in the ink before tracing. Drawing only the
# outer loop fills windows, ridge lines and courtyards as a single zone.
static func footprints(mask: BitMap, ratio: float) -> Array:
	var rect := Rect2i(Vector2i.ZERO,mask.get_size())
	var radius := 1.65*ratio
	var result := []
	for outline in mask.opaque_to_polygons(rect,1.5*ratio):
		if outline.size()<3: continue
		var bounds := Rect2(outline[0],Vector2.ZERO)
		for point in outline: bounds = bounds.expand(point)
		if bounds.get_area()<145*ratio*ratio: continue
		if Geometry2D.is_polygon_clockwise(outline): outline.reverse()
		# Restore the exterior dimensions without reopening enclosed holes.
		# Close each connected roof separately so neighbouring buildings
		# across narrow streets never fuse during dilation.
		var shells := Geometry2D.offset_polygon(outline,radius,Geometry2D.JOIN_MITER)
		if shells.is_empty(): continue
		var rings := Geometry2D.offset_polygon(shells[0],-radius,Geometry2D.JOIN_MITER)
		for poly in rings:
			if poly.size()>=3: result.append(poly)
	# Disconnected ink islands can survive even inside a closed loop.
	# Test containment against the larger outlines before classifying.
	var boxes := []
	for poly in result:
		var box := Rect2(poly[0],Vector2.ZERO)
		for point in poly: box = box.expand(point)
		boxes.append(box)
	var exterior := []
	for i in result.size():
		var inside := false
		for j in result.size():
			if i==j or not boxes[j].encloses(boxes[i]): continue
			if Geometry2D.is_point_in_polygon(result[i][0],result[j]):
				inside = true
				break
		if not inside: exterior.append(result[i])
	return exterior

static func build(img: Image, map_size: Vector2) -> Dictionary:
	if img==null or img.is_empty(): return {"error":"That file is not an image."}
	var work := img.duplicate() as Image
	var w := work.get_width()
	var h := work.get_height()
	if mini(w,h)<8: return {"error":"That image is too small to read."}
	work.convert(Image.FORMAT_RGBA8)
	var original := work.duplicate() as Image
	if maxi(w,h)>WORK_MAX:
		var factor := float(WORK_MAX)/maxi(w,h)
		w = maxi(8,roundi(w*factor))
		h = maxi(8,roundi(h*factor))
		work.resize(w,h,Image.INTERPOLATE_BILINEAR)
	var detection := _mask(work,original)
	var mask: BitMap = detection.mask
	var isolated: bool = detection.isolated
	var ratio := float(mask.get_size().x)/w
	w = mask.get_size().x
	h = mask.get_size().y
	var zones := []
	var scale := map_size/Vector2(w,h)
	for poly: PackedVector2Array in footprints(mask,ratio):
		var area := 0.0
		var perimeter := 0.0
		for i in poly.size():
			area += poly[i].cross(poly[i-1])
			perimeter += poly[i].distance_to(poly[i-1])
		area = absf(area)*0.5/(ratio*ratio)
		perimeter /= ratio
		if area<(155 if isolated else 275) or area>24000 or area<perimeter*perimeter*(0.004 if isolated else 0.012): continue
		if Geometry2D.triangulate_polygon(poly).is_empty():
			# Smooth single-pixel self-contacts at chimneys and small annexes.
			var repaired := Geometry2D.offset_polygon(poly,0.4*ratio,Geometry2D.JOIN_SQUARE)
			if repaired.is_empty(): continue
			poly = repaired[0]
			if Geometry2D.triangulate_polygon(poly).is_empty(): continue
		if not _roof(poly,detection,work.get_width(),ratio): continue
		for i in poly.size(): poly[i] *= scale
		zones.append({"type":"building","poly":poly})
	var counts := {"building":zones.size()} if not zones.is_empty() else {}
	return {"zones":zones,"counts":counts,"size":Vector2(w,h)}
