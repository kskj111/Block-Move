extends RefCounted

const Charge = preload("charge.gd")
const Defs = preload("../defs.gd")

# Keep the original integer representation for a single opponent.
static func targets(step: Dictionary) -> Array:
	var value: Variant = step.get("engage")
	if value is int: return [value]
	if not value is Array: return []
	var unique := {}
	for id in value:
		if not id is int: return []
		unique[id] = true
	return unique.keys()

static func order(pos: Vector2, opponents: Array) -> Dictionary:
	var step := {"p":pos,"face":null,"back":false}
	if opponents.size()==1: step.engage = opponents[0]
	else: step.engage = opponents.duplicate()
	return step

static func label(step: Dictionary, units: Dictionary) -> String:
	var names := PackedStringArray()
	for id in targets(step):
		names.append(str(units[id].name) if units.has(id) else "(out of sight)")
	return "Engage "+", ".join(names)

static func ordered(plan: Dictionary) -> Array:
	var steps: Array = plan.get("steps",[])
	return [] if steps.is_empty() else targets(steps[0])

# Keep a standing order through temporary separation. Permanently invalid
# targets (removed units or new allies) must not block the other fights.
static func prune(state: Dictionary, uid: int, plan: Dictionary):
	var foes := ordered(plan)
	if foes.is_empty(): return
	var valid := foes.filter(func(id): return Charge.eligible(state,uid,id))
	if valid.size()!=foes.size():
		plan.steps = [] if valid.is_empty() else [order(state.units[uid].pos,valid)]

# Plotting uses the saved offsets. An interrupted move has a live frame instead.
static func eligible(state: Dictionary, uid: int, target: int, saved: Dictionary, frame: Dictionary) -> bool:
	if not Charge.eligible(state,uid,target): return false
	var enemy: Dictionary = state.units[target]
	if state.units[uid].has("garrison") or enemy.has("garrison") or enemy.role=="commander" or Defs.is_routing(enemy): return false
	var points := []
	var reach := 0.0
	for id in [uid,target]:
		if frame.has(id) and (state.phase=="paused" or not saved.has(id)):
			points.append(frame[id].p)
			reach += frame[id].r
		elif saved.has(id):
			var row: Dictionary = saved[id]
			var u: Dictionary = state.units[id]
			var world := PackedVector2Array()
			for offset in row.offsets: world.append(u.pos+offset.rotated(u.rot))
			points.append(world)
			reach += row.r
		else: return false
	reach *= 1.16
	if reach<=0: return false
	var grid := {}
	for point: Vector2 in points[0]:
		var key := Vector2i((point/reach).floor())
		if not grid.has(key): grid[key] = []
		grid[key].append(point)
	for point: Vector2 in points[1]:
		var key := Vector2i((point/reach).floor())
		for x in range(key.x-1,key.x+2):
			for y in range(key.y-1,key.y+2):
				for other in grid.get(Vector2i(x,y),[]):
					if point.distance_squared_to(other)<=reach*reach: return true
	return false
