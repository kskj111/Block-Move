extends RefCounted

const Formation = preload("formation.gd")

# Server-only contact history. Each triple is (fighter, supporting link, opposing
# soldier). Stable indices survive splinter repacking and never enter replay.
var enabled := not OS.get_cmdline_user_args().has("--legacy-melee") and bool(ProjectSettings.get_setting("combat/effective_strength",true))
var frames: Array[PackedInt32Array] = []
var identity := PackedInt32Array()

static func default_engagement(branch: String) -> int:
	return 14 if branch=="cavalry" else (16 if branch=="infantry" else 0)

static func baseline(u: Dictionary) -> int:
	var saved: Variant = u.get("expected_fighters")
	if saved is int and saved in range(1,121): return saved
	var shape := u.duplicate()
	shape.erase("garrison")
	if u.has("original_shape"):
		shape.merge(u.original_shape,true)
	else:
		# Legacy saves lack the initial layout. Undo completed magnitude
		# losses as closely as integer marker rounding permits.
		var n := int(u.get("marker_base",u.get("soldiers",30)))
		for loss in clampi(u.get("magnitude_lost",0),0,4):
			n = mini(120,roundi(n/0.75))
		shape.soldiers = n
	# Zero opts into the original layout rule. Cap once at full strength,
	# before the server locks this value for losses, splits and reforms.
	var base := clampi(u.get("base_engagement",0),0,120)
	if base>0: return mini(base,maxi(1,shape.get("soldiers",30)))
	var widths: Array = Formation.layout(shape,1.0).widths
	var expected := 0
	for row in mini(widths.size(),maxi(1,u.get("fighting_ranks",2))):
		expected += widths[row]
	return maxi(1,expected)

static func multiplier(total: int, expected: int) -> float:
	var ratio := float(total)/maxi(1,expected)
	if ratio<=1.0: return ratio
	var slope := maxf(0.0,ProjectSettings.get_setting("combat/excess_return",0.5))
	var cap := maxf(1.0,ProjectSettings.get_setting("combat/strength_cap",1.75))
	return minf(cap,1.0+(ratio-1.0)*slope)

func setup(size: int):
	if enabled: identity = PackedInt32Array(range(size))

func remap(indices: Dictionary):
	if not enabled: return
	var prior := identity.duplicate()
	for old in indices: identity[indices[old]] = prior[old]

# Read the same sustained contacts and spatial neighbors as fighting_depths.
# A lateral neighbor can be part of the legacy contact tally without being
# behind a fighter. Keep this search independent so it cannot affect movement.
func capture(nearest: Dictionary, near: Array, ids: PackedInt32Array, groups: Dictionary,
		p: PackedVector2Array, radius: PackedFloat32Array):
	var edges := PackedInt32Array()
	if nearest.is_empty():
		frames.append(edges)
		return
	support_depths(nearest,near,ids,groups,p,radius,identity,edges)
	frames.append(edges)

static func support_depths(nearest: Dictionary, near: Array, ids: PackedInt32Array, groups: Dictionary,
		p: PackedVector2Array, radius: PackedFloat32Array, slots := PackedInt32Array(), edges := PackedInt32Array()) -> PackedInt32Array:
	var direct := nearest.keys()
	direct.sort()
	var depth := PackedInt32Array()
	depth.resize(ids.size())
	var queue := PackedInt32Array()
	var roots := PackedInt32Array()
	roots.resize(ids.size())
	for i: int in direct:
		var g: Dictionary = groups[ids[i]]
		if g.has("cells") and g.cells[i-g.start].limit<=0: continue
		depth[i] = 1
		roots[i] = i
		queue.append(i)
		if not slots.is_empty():
			edges.append(slots[i])
			edges.append(slots[i])
			edges.append(slots[nearest[i]])
	var head := 0
	while head<queue.size():
		var i := queue[head]
		head += 1
		var g: Dictionary = groups[ids[i]]
		if depth[i]>=g.allowance: continue
		var root := roots[i]
		var foe: int = nearest[root]
		var back := p[foe].direction_to(p[root])
		for j: int in near[i]:
			if depth[j]!=0 or ids[j]!=ids[i]: continue
			var reach := (radius[i]+radius[j])*1.16
			if g.has("cells"):
				var cell: Dictionary = g.cells[j-g.start]
				if cell.limit<=depth[i] or cell.zone!=g.cells[root-g.start].zone: continue
				reach = maxf(reach,g.pitch*1.001)
			if p[i].distance_squared_to(p[j])>reach*reach: continue
			# Allow oblique support up to 60 degrees behind the local face.
			if back.dot(p[i].direction_to(p[j]))<0.5: continue
			depth[j] = depth[i]+1
			roots[j] = root
			queue.append(j)
			if not slots.is_empty():
				edges.append(slots[j])
				edges.append(slots[i])
				edges.append(slots[foe])
	return depth

# Select one simultaneous peak per attacker after removing ineligible fights
# and retired slots. Prefer more opponents on ties, then the earlier frame.
func freeze(engagements: Array, units: Dictionary, groups: Dictionary):
	if not enabled: return
	var targets := {}
	for e: Dictionary in engagements:
		if e.get("overrun",false) or not e.has("ranks"): continue
		for side in ["a","b"] if e.mutual else ["a"]:
			var uid: int = e[side]
			if not targets.has(uid): targets[uid] = {}
			targets[uid][e.b if side=="a" else e.a] = e
	if targets.is_empty(): return
	var owner := PackedInt32Array()
	owner.resize(identity.size())
	owner.fill(-1)
	var slot := PackedInt32Array()
	slot.resize(identity.size())
	for uid in groups:
		if not units.has(uid): continue
		var g: Dictionary = groups[uid]
		for k in mini(g.n,units[uid].soldiers):
			var i := identity[g.start+k]
			owner[i] = uid
			slot[i] = k
	var best := {}
	for edges in frames:
		if edges.is_empty(): continue
		var current := {}
		for k in range(0,edges.size(),3):
			var i := edges[k]
			var parent := edges[k+1]
			var uid := owner[i]
			var foe := owner[edges[k+2]]
			if owner[parent]!=uid or not targets.has(uid) or not targets[uid].has(foe): continue
			if not current.has(uid): current[uid] = {"by_target":{},"roles":{},"direct":0}
			var row: Dictionary = current[uid]
			# Parents precede children. A lost link cuts off deeper ranks.
			if i!=parent and not row.roles.has(slot[parent]): continue
			if row.roles.has(slot[i]): continue
			row.roles[slot[i]] = 1 if i==parent else 2
			if i==parent: row.direct += 1
			row.by_target[foe] = row.by_target.get(foe,0)+1
		for uid in current:
			var row: Dictionary = current[uid]
			if best.has(uid):
				var delta: int = row.roles.size()-best[uid].roles.size()
				if delta<0 or (delta==0 and row.by_target.size()<=best[uid].by_target.size()): continue
			best[uid] = row
	for uid in targets:
		var row: Dictionary = best.get(uid,{"by_target":{},"roles":{},"direct":0})
		var total: int = row.roles.size()
		var expected := baseline(units[uid])
		var factor := multiplier(total,expected)
		for foe in targets[uid]:
			var e: Dictionary = targets[uid][foe]
			var count: int = row.by_target.get(foe,0)
			var report := {"expected":expected,"direct":row.direct,"support":total-row.direct,
				"total":total,"allocated":count,"multiplier":factor,"scale":factor*count/maxi(1,total)}
			if ProjectSettings.get_setting("combat/strength_debug",false):
				report.roles = row.roles
				report.by_target = row.by_target
			e["a_strength" if uid==e.a else "b_strength"] = report
