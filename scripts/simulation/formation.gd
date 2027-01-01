extends RefCounted
# Shape calculations shared by the order preview and the soldier solver.
const UnitData = preload("../core/unit_data.gd")
const Geometry = preload("geometry.gd")
const CHANGE_MU := 1.0
const DEFAULT_BRACE := preload("../core/brace.gd").DEFAULT
const BRACE_COST := 0.5 # Fraction of the full movement allowance.

static func can_brace(u: Dictionary, budget: float) -> bool:
	return budget+0.000001>=BRACE_COST and u.move>0 and u.get("brace",DEFAULT_BRACE)>0 \
		and u.role!="commander" and not u.has("garrison") and not UnitData.is_routing(u)

static func is_action(order: Dictionary) -> bool:
	return is_change(order) or order.has("brace_order")


static func org_cap(u: Dictionary) -> int:
	return Geometry.org_cap(u)

static func density(u: Dictionary) -> float:
	return Geometry.density(u)

static func cohesion(u: Dictionary) -> int:
	return clampi(u.get("cohesion",6),1,org_cap(u))

static func is_change(order: Dictionary) -> bool:
	return order.has("shape_order") or order.has("density_order")

static func apply_change(u: Dictionary, order: Dictionary):
	if order.has("shape_order"): change_formation(u,order.shape_order)
	if order.has("density_order"): u.density = clampi(order.density_order,0,10)

static func planned(u: Dictionary, steps: Array, ppm: float) -> Dictionary:
	var result := u.duplicate()
	if not steps.is_empty(): result.erase("garrison")
	for order in steps:
		apply_change(result,order)
		if order.has("reform"): result = reformed(result,ppm,order.reform)
	return result

static func change_formation(u: Dictionary, formation: String):
	if u.formation==formation: return
	var pitch: float = layout(u,1.0).base_pitch
	if Geometry.is_square(u):
		u.rank_depth = u.get("prior_depth",0)
		u.erase("prior_depth")
		u.erase("square_pitch")
	if formation=="square":
		u.square_pitch = pitch
		u.prior_depth = u.get("rank_depth",0)
		u.rank_depth = 0
	u.formation = formation
	# Fit the footprint to the incoming soldier spacing. Both the rendered
	# radius and the collision disc follow the tightest gap in the layout.
	if formation!="square" and u.has("soldiers"):
		var scale: float = pitch/layout(u,1.0).base_pitch
		if not is_equal_approx(scale,1.0):
			# Discard Vector2 rounding noise on round trips.
			u.w = snappedf(u.w*scale,0.000001)
			u.d = snappedf(u.d*scale,0.000001)

# A rush replaces the approach, keeping explicit formation and density orders.
static func direct_orders(steps: Array) -> Array:
	for i in range(steps.size()-1,-1,-1):
		if steps[i].get("rush",false):
			return steps.slice(0,i).filter(is_action)+steps.slice(i)
	return steps

static func square_orders(u: Dictionary, steps: Array) -> Array:
	var allowed := []
	var holds := true
	for step in steps:
		if is_action(step):
			if step.has("shape_order"): holds = step.shape_order=="square"
			allowed.append(step)
		elif not holds or step.has("regroup"): allowed.append(step)
		elif step.has("reform"):
			if step.has("rush"):
				allowed.append(step)
			else:
				var order: Dictionary = step.duplicate()
				order.p = u.pos
				order.erase("rush")
				allowed.append(order)
	return allowed

static func square_layout(u: Dictionary, ppm: float, n: int) -> Dictionary:
	var cells := Geometry.square_cells(u)
	var pitch: float = u.get("square_pitch",0.0)*ppm
	if pitch<=0:
		var line := u.duplicate()
		line.formation = "line"
		pitch = layout(line,ppm).base_pitch
	var base_pitch := pitch
	pitch *= Geometry.spacing_scale(u)
	var fill := density(u)/10
	var spots := PackedVector2Array()
	var directions := PackedFloat32Array()
	var widths := [0,0]
	# Each side owns its starting corner and leaves its end to the next
	# side. Even a partial ring therefore has no duplicated corner soldiers.
	for ring in 2:
		var length := cells-1-2*ring
		for side in 4:
			# Give spare figures to opposite edges first.
			var count := ceili(float(n-[0,2,1,3][side])/4)
			if count<=0: continue
			var outer := clampi(ceili(count*0.5)+1,1,maxi(1,count-1))
			var number := outer if ring==0 else count-outer
			widths[ring] += number
			var angle := side*PI*0.5
			for k in number:
				var along := float(k)*length/number-length*0.5
				spots.append(Vector2(length*0.5,along).rotated(angle)*pitch)
				directions.append(angle)
	return {"spots":spots,"angles":directions,"base_pitch":base_pitch,"r":base_pitch*0.48,"pitch":pitch,"fill":fill,"widths":widths}

static func layout(u: Dictionary, ppm: float) -> Dictionary:
	var n := clampi(u.get("soldiers",30),1,120)
	if u.has("garrison") and u.garrison.cells.size()>=n:
		var gar: Dictionary = u.garrison
		var offsets := PackedVector2Array()
		var directions := PackedFloat32Array()
		for i in n:
			offsets.append((gar.cells[i].p-gar.anchor).rotated(-gar.rot))
			directions.append(gar.cells[i].angle-gar.rot)
		var occupied := density(u)/10.0
		return {"spots":offsets,"angles":directions,"pitch":gar.pitch,"base_pitch":gar.pitch,"fill":occupied,
			"r":gar.pitch*0.48,"widths":[n]}
	if Geometry.is_square(u): return square_layout(u,ppm,n)
	var size := Geometry.base_span(u)*ppm
	var wedge := Geometry.is_wedge(u)
	var rows := clampi(roundi(sqrt(n*size.y/size.x*(2.0 if wedge else 1.0))),1,n)
	var manual := int(u.get("rank_depth",0))>0
	if manual:
		rows = clampi(u.rank_depth,1,n)
	# A drawn line packs full files and centers its incomplete last rank.
	var files := roundi(size.x*rows/size.y)
	var drawn: bool = not wedge and u.get("rank_depth",0)>0 and files>0 and ceili(float(n)/files)==rows and is_equal_approx(size.x/files,size.y/rows)
	var widths := []
	var left := n
	for r in rows:
		var width := files if drawn else ceili(float(left)/(rows-r))
		if wedge:
			width = clampi(roundi(2.0*n*(r+1)/(rows*(rows+1))),1,left-(rows-r-1))
		if r==rows-1: width = left
		widths.append(width)
		left -= width
	if wedge and manual: widths.sort()
	var pitch := minf(size.x/widths.max(),size.y/rows)
	var fill := density(u)/10
	var spots := PackedVector2Array()
	for row in rows:
		var w: int = widths[row]
		var space := size.x/files if drawn else size.x/w
		if wedge: space = pitch if manual else space*float(row+1)/rows
		var gap := minf(space,pitch)
		for col in w:
			var slot := Vector2((rows-1-2*row)*0.5*size.y/rows,(col-(w-1)*0.5)*gap)
			spots.append(slot)
			pitch = minf(pitch,gap)
	var base_pitch := pitch
	var scale := Geometry.spacing_scale(u)
	for i in spots.size(): spots[i] *= scale
	pitch *= scale
	return {"spots":spots,"base_pitch":base_pitch,"r":base_pitch*0.48,"fill":fill,"pitch":pitch,"widths":widths}

static func reformed(u: Dictionary, ppm: float, files: int) -> Dictionary:
	var shape := layout(u,ppm)
	var n: int = shape.spots.size()
	files = clampi(files,1,n)
	var rows := ceili(float(n)/files)
	var result := u.duplicate()
	if Geometry.is_square(u):
		result.rank_depth = files
		result.rank_depth = Geometry.square_cells(result)
		return result
	if Geometry.is_wedge(u):
		rows = clampi(roundi(2.0*n/files)-1,mini(n,2),n)
		result.rank_depth = rows
		files = layout(result,ppm).widths.max()
	result.merge({"rank_depth":rows,"w":files*shape.base_pitch/ppm,"d":rows*shape.base_pitch/ppm},true)
	return result
