extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
const F = Ranks.Fragments
const Sync = preload("res://scripts/server/rank_sync.gd")
const Scenario = preload("res://scripts/server/scenario_manager.gd")
var failures := 0

func check(ok: bool, label: String):
	if not ok: failures += 1
	print("PASS " if ok else "FAIL ",label)

func army(count := 1) -> Dictionary:
	var st := Defs.new_state()
	st.map.merge({"w":6000,"h":4000,"width_mu":300},true)
	for i in count:
		var u := Defs.new_unit(i+1,"red",Vector2(500+i%10*500,500+i/10*450))
		# The obstacle, bridge and reconnection fixtures use 20-pixel slots.
		u.merge({"rot":0.0,"speed":2.0,"move":14.0,"soldiers":20,"w":5.0,"d":4.0,"rank_depth":4,"density":10},true)
		st.units[i+1] = u
	return st

func start(st: Dictionary, saved := {}):
	var ctx := Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx,saved)
	return ctx

# Fixture positions only. No generated fragment IDs or synthetic battle events.
func split(st: Dictionary, distance := 100.0) -> Dictionary:
	var saved := {}
	for id in st.units:
		var shape := Ranks.layout(st.units[id],20)
		var offsets: PackedVector2Array = shape.spots.duplicate()
		for k in range(15,20): offsets[k].x -= distance
		saved[id] = {"offsets":offsets,"slots":shape.spots,"r":shape.r}
	return saved

func advance(ctx, ticks: int):
	for tick in ticks:
		for m in ctx.movers:
			m.pre_pos = m.pos
			m.pre_rot = m.rot
		ctx.ranks.act(ctx,true)
		ctx.tick += 1

func battlefield(obstacle: bool):
	var st := Defs.new_state()
	preload("res://scripts/simulation/soldier_demo.gd").populate(st)
	st.units.erase(3)
	st.units.erase(4)
	st.map.w = 2000
	st.map.width_mu = 100
	st.units[2].pos = Vector2(710,200)
	st.units[2].move = 40
	st.units[2].speed = 2
	st.units[2].avoid_impassable = false
	st.orders[2].steps[0].p = Vector2(100,200)
	if obstacle:
		st.units.erase(1)
		st.orders[2].steps[0].rush = true
		st.orders[2].steps[0].reform = 20
		st.zones.append(Defs.new_zone(1,"impassable",PackedVector2Array([
			Vector2(225,174),Vector2(550,174),Vector2(550,226),Vector2(225,226)])))
	else:
		st.units[1].pos = Vector2(300,200)
		st.units[1].move = 40
		st.units[1].speed = 3
		st.orders[1].steps[0].p = Vector2(1350,200)
	var ctx = start(st)
	Sim.step_move(ctx,true)
	check(not ctx.ranks.history[0][2].has("physical") and ctx.ranks.history.any(
		func(frame): return frame[2].get("physical",{}).get("count",1)>1),
		"intact screen splits around terrain" if obstacle else "wedge penetration splits intact screen")

func _initialize():
	battlefield(true)
	battlefield(false)
	for face in [0.0,-PI/2]:
		var st := army()
		st.orders[1] = {"steps":[{"p":Vector2(740,500),"face":face,"back":false}]}
		var ctx = start(st)
		Sim.step_move(ctx,true)
		check(ctx.ranks.history.all(func(frame): return not frame[1].has("physical")) and absf(ctx.by_id[1].rot-face)<0.01,"march / wheel %.1f"%face)
	var st := army()
	var saved := split(st,300)
	var ctx = start(st,saved)
	advance(ctx,89)
	check(ctx.ranks.groups[1].physical.count==1,"three second grace")
	advance(ctx,1)
	var g: Dictionary = ctx.ranks.groups[1]
	check(g.physical.count==2 and g.physical.strength==15 and g.parts[g.physical.labels[19]].kind=="Separated","75% cohesion, separated at exactly 25%")
	var id: int = g.physical.labels[19]
	var transient: PackedVector2Array = saved[1].offsets.duplicate()
	for k in 5: transient[k].x += 30
	F.sample(g,transient,0.5)
	for k in 5: transient[k].x -= 18
	F.sample(g,transient,0.5)
	check(g.physical.strength==15 and g.physical.count==2,"temporary gap closes during another confirmed split")
	var pts: PackedVector2Array = g.spots.duplicate()
	for k in range(15,20): pts[k].x -= 12
	F.sample(g,pts,0.5)
	check(g.physical.labels[19]==id,"stable identity in hysteresis band")
	F.sample(g,g.spots,0.5)
	check(not g.has("physical"),"reconnect")
	# A loose formation must restore its pitch independently of disc size.
	st.units[1].density = 3
	var many := split(st,330)
	for k in range(17,20): many[1].offsets[k].y += 200 if k<19 else 400
	ctx = start(st,many)
	advance(ctx,90)
	g = ctx.ranks.groups[1]
	check(g.physical.count==4 and g.parts[g.physical.labels[15]].kind=="Isolated" and g.parts[g.physical.labels[19]].kind=="Stragglers","two isolated groups and a straggler")
	var before: Vector2 = ctx.ranks.p[19]
	var nearest: Vector2 = g.parts[g.physical.labels[17]].center
	advance(ctx,10)
	check(ctx.ranks.p[19].distance_to(nearest)<before.distance_to(nearest),"straggler closes on nearest group")
	st.units[1].pos = ctx.by_id[1].pos
	st.rank_positions = ctx.ranks.positions(ctx)
	var buf := StreamPeerBuffer.new()
	buf.put_var({"magic":"BlockMove","version":1,"state":st})
	var loaded: Dictionary = Scenario.decode(buf.data_array).scenario.state
	var positions := Sync.restore_positions(loaded.rank_positions,loaded.units,Sim.make_world(loaded).ppm)
	check(positions==st.rank_positions,"all soldier offsets and fragment targets survive reload")
	check(positions[1].physical.gap==st.rank_positions[1].physical.gap,"saved formation spacing")
	var restored = start(loaded,positions)
	check(restored.ranks.groups[1].physical.count==4 and restored.ranks.p[19].distance_to(ctx.ranks.p[19])<0.001,"scenario round trip")
	var tl := {"frames":{},"shots":[]}
	Sync.attach(tl,ctx.ranks.history,{1:true})
	var wire: Dictionary = bytes_to_var(Sync.serialize(tl))
	check(wire.rank_frames[-1][1].physical.count==4 and Sync.visible(ctx.ranks.history[-1],{}).is_empty(),"filtered playback serialization")
	st = army()
	st.orders[1] = Scenario.clean_orders({"steps":[{"p":st.units[1].pos,"regroup":true}]})
	ctx = start(st,split(st,130))
	var result := Sim.step_move(ctx,true)
	print("reform ",result.duration," ",ctx.ranks.history[-1][1].get("rally")," ",ctx.by_id[1].pos)
	check(ctx.ranks.history[-1][1].get("rally")=="Complete" and not ctx.ranks.groups[1].has("physical"),"Reform completes automatically")
	st.zones.append(Defs.new_zone(1,"impassable",PackedVector2Array([Vector2(375,0),Vector2(400,0),Vector2(400,4000),Vector2(375,4000)])))
	ctx = start(st,split(st,160))
	Sim.step_move(ctx,true)
	check(ctx.ranks.history.all(func(frame): return frame[1].p[19].x<375) and ctx.ranks.groups[1].physical.count==2,"impassable strip holds split")
	st.zones.clear()
	st.units[2] = Defs.new_unit(2,"blue",Vector2(405,500))
	st.units[2].merge({"rot":PI,"soldiers":20,"rank_depth":2,"w":10.0,"d":2.0,"density":10},true)
	ctx = start(st,split({ "units":{1:st.units[1]} },160))
	Sim.step_move(ctx,true)
	var overlaps := false
	for frame in ctx.ranks.history:
		for a in frame[1].p:
			for b in frame[2].p:
				if a.distance_to(b)+0.01<frame[1].r+frame[2].r: overlaps = true
	check(not overlaps and ctx.ranks.history.any(func(frame): return frame[1].get("physical",{}).get("count",1)>1),"enemy penetration blocks direct return")
	st.units[1].morale = 0
	ctx = start(st,split({"units":{1:st.units[1]}},160))
	Sim.step_move(ctx,true)
	check(ctx.by_id[1].rout and not ctx.ranks.history[-1][1].has("rally"),"routing overrides Reform")
	st = army()
	saved = split(st,250)
	# Last figure bridges two clusters until retired by reduce_strength.
	saved[1].offsets[19] = Vector2(-44,0)
	for i in range(15,19): saved[1].offsets[i] = Vector2(-76,20*(i-16))
	ctx = start(st,saved)
	check(not ctx.ranks.groups[1].has("physical"),"live bridge")
	st.units[1].soldiers = 19
	ctx.ranks.reduce_strength(st.units[1],20)
	var group: Dictionary = ctx.ranks.groups[1]
	for i in 6: F.sample(group,ctx.ranks.p.slice(0,19),0.5)
	check(group.physical.strength==15 and group.n==19,"casualty splits surviving ranks")
	st = army(80)
	var t := Time.get_ticks_usec()
	ctx = start(st,split(st,365))
	advance(ctx,105)
	print("80 units / 1600 soldiers / 105 ticks us ",Time.get_ticks_usec()-t)
	check(ctx.ranks.groups.values().all(func(body): return body.get("physical",{}).get("count",1)==2),"large fragmented army")
	print("Fragment failures ",failures)
	quit(int(failures))
