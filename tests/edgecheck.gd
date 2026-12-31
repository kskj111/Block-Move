extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
const Scenario = preload("res://scripts/server/scenario_manager.gd")
const Defs = preload("res://scripts/defs.gd")

class Probe extends Ranks:
	var switches := 0
	var last := {}
	var owners := {}
	var reassigned := 0
	var used_front := false
	var terrain_errors := 0
	var excess := 0.0
	var overlap := 0.0
	var idle := 0
	var samples := 0
	var trace := []
	var record := false

	func steer(ctx: Types.MoveCtx, near: Array, goals: PackedVector2Array):
		var before := goals.duplicate()
		super.steer(ctx,near,goals)
		var g: Dictionary = groups[3]
		var current := {}
		for i in g.get("openings",{}):
			current[i] = g.openings[i].key
			if g.assignment.find(i)<g.widths[0]: used_front = true
			if owners.has(i) and owners[i]!=current[i]: reassigned += 1
		owners = current
		for i in range(g.start,g.start+g.n):
			if before[i]==goals[i]:
				last.erase(i)
				continue
			if last.has(i) and goals[i].distance_to(last[i])>2.1*g.r: switches += 1
			last[i] = goals[i]

	func _move_discs(ctx: Types.MoveCtx, ordered: PackedInt32Array, near: Array, goals: PackedVector2Array, subdivisions: int):
		var old := p.duplicate()
		super._move_discs(ctx,ordered,near,goals,subdivisions)
		for i in ordered:
			var g: Dictionary = groups[ids[i]]
			var stride: float = g.stride
			if g.running: stride *= 0.88+0.02*((i*7+ids[i])%13)
			stride = minf(stride,g.get("return_speed",{}).get(i,stride))
			var bound := minf(radius[i]*0.55,(stride+shove[i].length())/subdivisions)
			excess = maxf(excess,p[i].distance_to(old[i])-bound)

	func capture(ctx: Types.MoveCtx,pairs: Array,near: Array=[]):
		super.capture(ctx,pairs,near)
		var frame: Dictionary = history[-1]
		for i in p.size():
			if Terrain.hits_impassable(ctx.wd,p[i],0,radius[i]*2/0.98,radius[i]*2/0.98): terrain_errors += 1
			for j in i:
				overlap = maxf(overlap,radius[i]+radius[j]-p[i].distance_to(p[j]))
		if record:
			var row := []
			for id in [1,2,3]:
				var f: Dictionary = frame[id]
				var pts := []
				for i in f.p.size():
					pts.append([roundi(f.p[i].x),roundi(f.p[i].y),int(f.depths[i]==1)])
				row.append([f.r,pts])
			trace.append(row)
		if ctx.tick%12 or not groups[3].in_contact: return
		samples += 1
		var g: Dictionary = groups[3]
		for i in range(g.start,g.start+g.n):
			if frame[3].depths[i-g.start]==1: continue
			if vacancy(ctx,i): idle += 1

	# Independent conservative probe for a short, unobstructed approach.
	func vacancy(ctx,i:int)->bool:
		var e: Dictionary = groups[2]
		for j in range(e.start,e.start+e.n):
			if p[i].distance_to(p[j])>radius[i]*9: continue
			for axis in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
				var spot: Vector2 = p[j]+axis*(radius[i]+radius[j])*1.05
				if p[i].distance_to(spot)>radius[i]*7: continue
				var clear := true
				for k in p.size():
					if k!=i and Geometry2D.get_closest_point_to_segment(p[k],p[i],spot).distance_to(p[k])<radius[i]+radius[k]-0.001:
						clear = false
						break
				if clear:
					for t in 9:
						if Terrain.hits_impassable(ctx.wd,p[i].lerp(spot,t/8.0),0,2.05*radius[i],2.05*radius[i]): clear = false
				if clear: return true
		return false

# The plotting view at 00:50 uses march waypoints, including the
# red screen's shallow turn. Exercise explicit charges separately.
func trial(kind: String, mode: int) -> Dictionary:
	var file := FileAccess.open("res://tests/edge-fixture.bmsave",FileAccess.READ)
	var st: Dictionary = Scenario.decode(file.get_buffer(file.get_length())).scenario.state
	var a: Dictionary = st.units[2].duplicate(true)
	a.merge({"team":"red","id":3,"pos":Vector2(510,160),"rot":0.055,"snap":bool(mode&1),"max_frontage":bool(mode&2)},true)
	st.units[3] = a
	st.orders[3] = {"steps":[{"p":Vector2(846,231),"face":null,"back":false}]}
	var saved := {}
	if kind!="clip":
		st.orders = {3:{"steps":[],"charge":2}}
		a.pos = Vector2(380,265)
		a.rot = 0.0
		st.units[2].w = 8.0
		st.units[2].soldiers = 24
		if kind=="pair":
			st.orders[1] = {"steps":[],"charge":2}
			st.units[1].pos = Vector2(300,490)
		else: st.units.erase(1)
		if kind=="moving":
			st.orders[2] = {"steps":[{"p":Vector2(540,400),"face":PI,"back":false}]}
		if kind=="wall":
			# The expanded formation starts at y=232 with an 8.32 px radius.
			# Leave clearance at deployment so this tests movement into a wall.
			a.pos.y = 380
			st.zones.append(Defs.new_zone(1,"impassable",PackedVector2Array([Vector2(650,140),Vector2(800,140),Vector2(800,220),Vector2(650,220)])))
		if kind=="reform":
			st.orders[3] = Scenario.clean_orders({"steps":[{"p":a.pos,"regroup":true}]})
			var shape := Ranks.layout(a,20)
			var offsets: PackedVector2Array = shape.spots.duplicate()
			for k in range(32,40): offsets[k].x -= 130
			# Carry a confirmed break across a turn boundary, past grace.
			shape.n = offsets.size()
			Ranks.Fragments.sample(shape,offsets,0.0)
			Ranks.Fragments.sample(shape,offsets,Ranks.Fragments.GRACE)
			saved[3] = {"offsets":offsets,"slots":shape.spots,"r":shape.r,"physical":shape.physical}
	var timing := Sim.start_move(st.duplicate(true))
	timing.ranks = Ranks.new()
	timing.ranks.setup(timing,saved.duplicate(true))
	var start := Time.get_ticks_usec()
	Sim.step_move(timing)
	var ms := (Time.get_ticks_usec()-start)/1000
	var ctx := Sim.start_move(st)
	if kind=="wide": check(absf(ctx.by_id[3].charge_goal.y-a.pos.y)<10,"wide charge retains offset")
	var probe := Probe.new()
	probe.record = kind=="clip" and OS.get_cmdline_user_args().size()>0
	ctx.ranks = probe
	probe.setup(ctx,saved)
	Sim.step_move(ctx)
	check(probe.history==timing.ranks.history,kind+" repeated simulation")
	if kind=="wide":
		check(absf(ctx.by_id[3].moved)<=a.move+0.001,"wide charge allowance")
	var unique := {}
	var peak := 0
	var sustained := 0
	var faces := [0,0,0,0]
	for frame in probe.history:
		sustained += frame[3].depths.count(1)
		peak = maxi(peak,frame[3].depths.count(1))
		for i in frame[3].depths.size():
			if frame[3].depths[i]==1: unique[i] = true
		for i in frame[2].depths.size():
			if frame[2].depths[i]==1: faces[frame[2].sides[i]] += 1
	print(kind," ",mode," ticks ",ctx.tick," unique ",unique.size()," peak ",peak," lineTicks ",sustained," blue ",faces," idle ",snappedf(float(probe.idle)/maxi(1,probe.samples),0.01)," jumps ",probe.switches," switches ",probe.reassigned," terrain ",probe.terrain_errors," ms ",ms," overlap ",probe.overlap," excess ",probe.excess," ",probe.history[-1][3].get("rally",""))
	if probe.record:
		FileAccess.open(OS.get_cmdline_user_args()[0]+str(mode)+".json",FileAccess.WRITE).store_string(JSON.stringify(probe.trace))
	check(probe.terrain_errors==0 and probe.overlap<0.002 and probe.excess<0.002,kind+" movement bounds")
	if kind=="reform":
		check(probe.history[0][3].physical.count>1 and probe.history[-1][3].get("rally")=="Complete","detached files return")
	else:
		check(peak>0,kind+" reaches sustained contact")
	if kind=="clip" and mode==3:
		check(probe.used_front,"unused front file gets a reservation")
	if kind=="pair":
		check(probe.history.any(func(frame):return frame[1].depths.has(1)),"second attacker contacts")
	return {"unique":unique.size(),"peak":peak,"ticks":sustained,"switches":probe.reassigned}

func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)

var failures := 0
func _init():
	var clips := []
	for mode in 4: clips.append(trial("clip",mode))
	for mode in [2,3]:
		check(clips[mode].peak>clips[0].peak and clips[mode].ticks>clips[0].ticks,"more sustained frontage")
	check(clips[3].unique>clips[0].unique and clips[3].switches<clips[3].unique,"stable combined coverage")
	for kind in ["wide","pair","moving","wall","reform"]: trial(kind,3)
	print("EDGE failures ",failures)
	quit(int(failures>0))

