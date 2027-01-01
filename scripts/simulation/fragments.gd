extends RefCounted

# Distances in formation spacings, times in simulation seconds.
const SEPARATION := 1.85
const RECONNECT := 1.40
const INTERVAL := 0.5
const GRACE := 3.0
const SEPARATED := 0.25
const ISOLATED := 0.10
const TOLERANCE := 0.20

static func kind(count: int, total: int) -> String:
	if count >= total * SEPARATED: return "Separated"
	if count >= total * ISOLATED: return "Isolated"
	return "Stragglers"

# The pitch is the smaller axis. Include row depth and actual file spacing
# for stretched lines. Square ranks already share a single pitch.
static func spacing(g: Dictionary) -> float:
	var gap: float = g.pitch
	if not g.has("angles"):
		var start := 0
		for width in g.widths:
			if width>1: gap = maxf(gap,g.spots[start].distance_to(g.spots[start+1]))
			if start>0: gap = maxf(gap,absf(g.spots[start].x-g.spots[start-1].x))
			start += width
	return gap

static func root(parent: PackedInt32Array, i: int) -> int:
	while i!=parent[i]:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i

# Local indices in the solver's packed order. Debug drawing can request
# the spanning forest without adding any edges to network playback.
static func components(points: PackedVector2Array, gap: float, labels: PackedInt32Array, links: Variant = null, blockers: Dictionary = {}) -> Array:
	var grid := {}
	var parent := PackedInt32Array()
	var reach := gap*(SEPARATION if blockers.is_empty() else RECONNECT)
	var join := gap*RECONNECT
	for i in points.size():
		parent.append(i)
		var key := Vector2i((points[i]/reach).floor())
		for x in range(key.x-1,key.x+2):
			for y in range(key.y-1,key.y+2):
				var bucket: Variant = grid.get(Vector2i(x,y))
				if bucket==null: continue
				for j: int in bucket:
					var limit := reach if labels.is_empty() or labels[i]==labels[j] else join
					if points[i].distance_squared_to(points[j])>limit*limit: continue
					var a := root(parent,i)
					var b := root(parent,j)
					if a==b: continue
					if not blockers.is_empty() and (blocked(points[i],points[j],blockers.get(i,[])) or blocked(points[i],points[j],blockers.get(j,[]))): continue
					parent[a] = b
					if links!=null: links.append(Vector2i(i,j))
		if not grid.has(key): grid[key] = []
		grid[key].append(i)
	var groups := {}
	for i in points.size():
		var id := root(parent,i)
		if not groups.has(id): groups[id] = []
		groups[id].append(i)
	return groups.values()

# An enemy occupying the link prevents the two files supporting one another.
static func blocked(a: Vector2, b: Vector2, enemies: Array) -> bool:
	for disc: Vector3 in enemies:
		var center := Vector2(disc.x,disc.y)
		var nearest := Geometry2D.get_closest_point_to_segment(center,a,b)
		if center.distance_squared_to(nearest)<=disc.z*disc.z: return true
	return false

static func valid(data: Variant, n: int) -> bool:
	if not data is Dictionary or not data.get("labels") is PackedInt32Array or not data.get("ages") is PackedFloat32Array: return false
	if data.labels.size()!=n or data.ages.size()!=n or not data.get("main") is int: return false
	if not data.get("clock") is float or not (data.clock>=0 and data.clock<INTERVAL): return false
	for i in n:
		if data.labels[i]<0 or data.labels[i]>100000000 or not (data.ages[i]>=0 and data.ages[i]<=GRACE): return false
	return data.main in data.labels

static func save(g: Dictionary, offsets: PackedVector2Array, center: Vector2, rotation: float) -> Dictionary:
	var data: Dictionary = g.physical.duplicate(true)
	data.clock = g.get("clock",0.0)
	# positions() serializes by assigned slot, unlike live playback.
	for k in g.n:
		var i: int = g.assignment[k]-g.start
		data.labels[k] = g.physical.labels[i]
		data.ages[k] = g.physical.ages[i]
	# Regrouping targets depend on float summation order. Use the same
	# slot order and local-to-world conversion as a subsequent load.
	if not data.get("targets",{}).is_empty():
		var points := PackedVector2Array()
		for offset in offsets: points.append(center+offset.rotated(rotation))
		var saved := g.duplicate(false)
		saved.physical = data
		rebuild(saved,points)
	return data

# Pending groups still use the main body's connection radius.
static func confirmed_labels(data: Dictionary) -> PackedInt32Array:
	if data.get("count",1)<2: return PackedInt32Array()
	var labels: PackedInt32Array = data.labels.duplicate()
	for i in labels.size():
		if not data.targets.has(labels[i]): labels[i] = data.main
	return labels

static func sample(g: Dictionary, points: PackedVector2Array, elapsed: float) -> void:
	var old: Dictionary = g.get("physical",{})
	var prior: PackedInt32Array = old.get("labels",PackedInt32Array())
	var gap := spacing(g)
	# Only confirmed breaks need the smaller join radius.
	var parts := components(points,gap,confirmed_labels(old))
	if parts.size()==1:
		g.erase("physical")
		g.erase("parts")
		g.erase("return_path")
		return
	var main: int = old.get("main",0)
	var votes := []
	var next := 1
	for part in parts:
		var counts := {}
		for i in part:
			var id := prior[i] if not prior.is_empty() else 0
			counts[id] = counts.get(id,0)+1
			next = maxi(next,id+1)
		votes.append(counts)
	var order := range(parts.size())
	order.sort_custom(func(a,b):
		if parts[a].size()!=parts[b].size(): return parts[a].size()>parts[b].size()
		return votes[a].get(main,0)>votes[b].get(main,0))
	var labels := PackedInt32Array()
	var ages := PackedFloat32Array()
	labels.resize(g.n)
	ages.resize(g.n)
	var used := {}
	var old_main_age := 0.0
	for k in order:
		var best := 0
		var chosen := -1
		for id in votes[k]:
			if not used.has(id) and votes[k][id]>best:
				best = votes[k][id]
				chosen = id
		if chosen<0:
			chosen = next
			next += 1
		used[chosen] = true
		if k==order[0]:
			main = chosen
			# A casualty or merger can promote a previously detached body.
			if not old.is_empty() and main!=old.main:
				for i in parts[k]:
					if prior[i]==main: old_main_age = maxf(old_main_age,old.ages[i])
		for i in parts[k]:
			labels[i] = chosen
			if chosen!=main and not prior.is_empty():
				if prior[i]!=old.main:
					ages[i] = minf(GRACE,old.ages[i]+elapsed)
				elif main!=old.main:
					ages[i] = minf(GRACE,old_main_age+elapsed)
	g.physical = {"labels":labels,"ages":ages,"main":main,"clock":0.0}
	if old.has("separation"): g.physical.separation = old.separation
	rebuild(g,points)

# Record the actual split on the last frame before division. Use a copy
# so playback cannot introduce a regrouping target into the movement solver.
static func cut_frame(g: Dictionary, points: PackedVector2Array, detached: Array) -> Dictionary:
	var preview := g.duplicate(false)
	var labels := PackedInt32Array()
	var ages := PackedFloat32Array()
	labels.resize(g.n)
	ages.resize(g.n)
	for i in detached:
		labels[i] = 1
		ages[i] = GRACE
	preview.physical = {"labels":labels,"ages":ages,"main":0,"clock":0.0}
	rebuild(preview,points)
	return preview.physical

static func rebuild(g: Dictionary, points: PackedVector2Array):
	var data: Dictionary = g.physical
	var parts := {}
	for i in points.size():
		var id: int = data.labels[i]
		if not parts.has(id): parts[id] = {"members":[],"center":Vector2.ZERO,"ready":false}
		var part: Dictionary = parts[id]
		part.members.append(i)
		part.center += points[i]
		if data.ages[i]>=GRACE: part.ready = true
	var body: Dictionary = parts[data.main]
	for id in parts:
		var part: Dictionary = parts[id]
		part.center /= part.members.size()
		part.kind = "Main" if id==data.main else kind(part.members.size(),g.n)
		if part.kind=="Separated":
			part.offsets = {}
			for k in part.members: part.offsets[k] = points[k]-part.center
	g.parts = parts
	data.strength = body.members.size()
	data.count = 1
	data.gap = spacing(g)
	data.targets = {}
	var centers := []
	var need_nearest := false
	for part in parts.values():
		if part.ready or part.kind=="Main": centers.append(part)
		if part.ready and part.kind=="Stragglers": need_nearest = true
	if need_nearest:
		# Sweep outwards on the widest axis. Once the projected gap
		# exceeds the best distance, no further center can win.
		var box := Rect2(body.center,Vector2.ZERO)
		for part in centers: box = box.expand(part.center)
		var axis := box.size.max_axis_index()
		centers.sort_custom(func(a,b): return a.center[axis]<b.center[axis])
		for index in centers.size():
			var part: Dictionary = centers[index]
			if part.kind!="Stragglers": continue
			var best: float = part.center.distance_squared_to(body.center)
			for step in [-1,1]:
				var j: int = index+step
				while j>=0 and j<centers.size():
					var candidate: Vector2 = centers[j].center
					var dx: float = candidate[axis]-part.center[axis]
					if dx*dx>=best: break
					var distance: float = candidate.distance_squared_to(part.center)
					if distance<best:
						part.target = candidate
						best = distance
					j += step
	for id in parts:
		var part: Dictionary = parts[id]
		if id==data.main or not part.ready: continue
		data.count += 1
		if not part.has("target"): part.target = body.center
		data.targets[id] = part.target
