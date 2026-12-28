extends RefCounted

const OPTIONS := [
	"Enter building (Remaining men take cover)",
	"Enter building (Remaining men split off)",
	"Garrison building to max frontage (Remaining men take cover)",
	"Garrison building to max frontage (Remaining men split off)",
]

# A concave roof's bounding centre may lie outside it.
static func defender(units: Dictionary, zid: int) -> int:
	for uid in units:
		var unit: Dictionary = units[uid]
		if not unit.has("garrison"): continue
		for i in mini(unit.soldiers,unit.garrison.cells.size()):
			if unit.garrison.cells[i].zone==zid: return uid
	return -1

static func assault_point(unit: Dictionary, zid: int, origin: Vector2) -> Vector2:
	var goal := Vector2.INF
	for i in mini(unit.soldiers,unit.garrison.cells.size()):
		var slot: Dictionary = unit.garrison.cells[i]
		if slot.zone==zid and origin.distance_squared_to(slot.p)<origin.distance_squared_to(goal):
			goal = slot.p
	return goal

static func anchor(poly: PackedVector2Array) -> Vector2:
	var centre := Vector2.ZERO
	for point in poly: centre += point
	centre /= poly.size()
	# Point-in-polygon includes shared edges. Keep the order anchor off
	# those edges so adjacent terrain cannot claim the same location.
	if Geometry2D.is_point_in_polygon(centre,poly):
		var on_edge := false
		for i in poly.size():
			if centre.distance_to(Geometry2D.get_closest_point_to_segment(centre,poly[i-1],poly[i]))<0.001:
				on_edge = true
				break
		if not on_edge: return centre
	var triangles := Geometry2D.triangulate_polygon(poly)
	var largest := 0.0
	for i in range(0,triangles.size(),3):
		var a := poly[triangles[i]]
		var b := poly[triangles[i+1]]
		var c := poly[triangles[i+2]]
		var area := absf((b-a).cross(c-a))
		if area>largest:
			largest = area
			centre = (a+b+c)/3
	return centre

# Pack on the longest wall's axes. Distance to the nearest wall defines
# the firing ring, including inside corners of L-shaped buildings.
static func cells(z: Dictionary, pitch: float, r: float, front_only: bool) -> Array:
	var poly: PackedVector2Array = z.poly
	var axis := Vector2.ZERO
	for i in poly.size():
		var edge := poly[i]-poly[i-1]
		if edge.length_squared()>axis.length_squared(): axis = edge
	var angle := axis.angle()
	var box := Rect2(poly[0].rotated(-angle),Vector2.ZERO)
	for point in poly: box = box.expand(point.rotated(-angle))
	var nx := floori((box.size.x-2*r)/pitch+1.0001)
	var ny := floori((box.size.y-2*r)/pitch+1.0001)
	if nx<1 or ny<1: return []
	var rows := []
	var limit := clampi(z.get("frontage",2),1,120)
	# Bound work for oversized terrain polygons and very small units.
	var stride := maxi(1,ceili(sqrt(float(nx)*ny/16384.0)))
	for y in range(0,ny,stride):
		for x in range(0,nx,stride):
			var local := Vector2(x-(nx-1)*0.5,y-(ny-1)*0.5)*pitch
			var point := (box.get_center()+local).rotated(angle)
			if not Geometry2D.is_point_in_polygon(point,poly): continue
			var dist := INF
			var normal := Vector2.ZERO
			for i in poly.size():
				var wall := Geometry2D.get_closest_point_to_segment(point,poly[i-1],poly[i])
				if point.distance_to(wall)<dist:
					dist = point.distance_to(wall)
					normal = wall-point
			if dist+0.001<r: continue
			var depth := 1+floori((dist-r+0.001)/pitch)
			if front_only and depth>limit: continue
			rows.append({"p":point,"limit":limit if depth<=limit else 0,"depth":depth,
				"angle":normal.angle(),"zone":z.id})
	rows.sort_custom(func(a,b): return a.depth<b.depth)
	return rows

static func reachable(world, order: Dictionary, remaining: float, taken: Dictionary) -> Array:
	var roofs := []
	var arrived := false
	for e in world.zones:
		if e.z.type!="building" or e.z.id in taken or e.z.id not in order.buildings: continue
		if Geometry2D.is_point_in_polygon(order.p,e.poly):
			arrived = true
		elif order.p.distance_to(anchor(e.poly))>remaining+0.01:
			continue
		roofs.append(e.z)
	return roofs if arrived else []

static func plan(zones: Array, order: Dictionary, origin: Vector2, pitch: float, r: float, n: int, bounds: Rect2) -> Dictionary:
	var roofs := []
	var queues := []
	for z in zones:
		if z.type!="building" or z.id not in order.buildings: continue
		var slots := cells(z,pitch,r,order.entry>=2)
		if slots.is_empty(): continue
		roofs.append(z)
		queues.append(slots)
	if roofs.is_empty(): return {}
	var result := []
	var cursor := 0
	while result.size()<n:
		var more := false
		for queue in queues:
			if cursor>=queue.size(): continue
			more = true
			var cell: Dictionary = queue[cursor]
			if clear(cell.p,result,r,bounds): result.append(cell)
			if result.size()==n: break
		if not more: break
		cursor += 1
	if result.is_empty(): return {}
	var inside := result.size()
	var approach: Vector2 = origin-order.p
	if approach.is_zero_approx(): approach = Vector2.DOWN
	approach = approach.normalized()
	var side := approach.orthogonal()
	var rear := -INF
	var left := INF
	var right := -INF
	# Keep the reserve together behind the entry roof, even when the
	# selected buildings have large open gaps between them.
	for z in roofs:
		if not Geometry2D.is_point_in_polygon(order.p,z.poly): continue
		for point: Vector2 in z.poly:
			rear = maxf(rear,point.dot(approach))
			left = minf(left,point.dot(side))
			right = maxf(right,point.dot(side))
	if not is_finite(rear): return {}
	var files := clampi(floori((right-left)/pitch),1,n)
	for row in n+1:
		if result.size()==n: break
		var width := mini(files,n-result.size())
		for k in width:
			var point := approach*(rear+pitch*(row+0.5))+side*((left+right)*0.5+pitch*(k-(width-1)*0.5))
			if clear(point,result,r,bounds) and not roofs.any(func(z): return Geometry2D.is_point_in_polygon(point,z.poly)):
				result.append({"p":point,"limit":0,"angle":(-approach).angle(),"zone":-1})
	if result.size()!=n: return {}
	return {"cells":result,"inside":inside,"split":order.entry%2==1 and inside<n,"pitch":pitch}

static func clear(point: Vector2, placed: Array, r: float, bounds: Rect2) -> bool:
	if not bounds.grow(-r).has_point(point): return false
	for other in placed:
		if point.distance_squared_to(other.p)<3.999*r*r: return false
	return true

static func divide(u: Dictionary, id: int) -> Dictionary:
	var g: Dictionary = u.garrison
	g.split = false
	var total: int = u.soldiers
	if g.inside>=total: return {}
	var rest := u.duplicate(true)
	rest.erase("garrison")
	rest.erase("commander")
	rest.id = id
	rest.name = str(u.name)+" (detachment)"
	rest.soldiers = total-g.inside
	u.soldiers = g.inside
	var mag: int = u.magnitude
	u.magnitude = clampi(roundi(float(mag)*u.soldiers/total),1,maxi(1,mag-1))
	rest.magnitude = maxi(1,mag-u.magnitude)
	var markers: int = u.casualties
	u.casualties = mini(u.magnitude-1,roundi(float(markers)*u.soldiers/total))
	rest.casualties = mini(rest.magnitude-1,markers-u.casualties)
	rest.pos = Vector2.ZERO
	for i in range(g.inside,total): rest.pos += g.cells[i].p
	rest.pos /= rest.soldiers
	g.cells = g.cells.slice(0,g.inside)
	for part in [u,rest]:
		part.erase("marker_base")
		var scale := sqrt(float(part.soldiers)/total)
		part.w *= scale
		part.d *= scale
	return rest
