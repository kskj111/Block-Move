extends SceneTree

const Demo = preload("res://scripts/simulation/soldier_demo.gd")
const Defs = preload("res://scripts/defs.gd")
const S = preload("res://scripts/simulation/splinters.gd")
var failures := 0

func check(ok: bool,label: String):
	print("PASS " if ok else "FAIL ",label)
	if not ok: failures += 1

func _initialize():
	run.call_deferred()

func thresholds():
	var u := Defs.new_unit(1,"blue",Vector2.ZERO)
	var m := {"id":1,"u":u,"rout":false}
	var ctx := {"wd":{"weld_by_unit":{}},"movers":[m]}
	var g := {"n":40,"physical":{"main":0,"gap":10.0},"parts":{0:{"members":range(16),"center":Vector2.ZERO}}}
	for i in range(1,5):
		g.parts[i] = {"members":range(6),"center":Vector2(40*i,0),"ready":true}
	for tick in 6: check(S.observe(ctx,m,g).is_empty(),"grace sample %d"%tick)
	check(S.observe(ctx,m,g).size()==3,"four-unit limit includes the parent")
	g.parts[1].members = range(5)
	g.parts[2].center = Vector2(29,0)
	g.parts[3].members = range(4)
	check(S.observe(ctx,m,g).size()==1,"ignore small and close groups")
	g.parts[2].center = Vector2(30,0)
	check(S.observe(ctx,m,g).size()==1,"a renewed gap restarts its timer")
	g = {"n":21,"physical":{"main":0,"gap":10.0},"parts":{
		0:{"members":range(11),"center":Vector2.ZERO,"ready":true},
		1:{"members":range(10),"center":Vector2(50,0),"ready":true}}}
	for tick in 6: S.observe(ctx,m,g)
	g.n = 19
	g.parts[0].members = range(9)
	g.physical.main = 1
	check(S.observe(ctx,m,g)==[range(9)],"casualties changing the larger body preserve elapsed separation")
	# Red's 44 spearmen at the first confirmed sample in the village fight.
	var ages := PackedFloat32Array()
	ages.resize(44)
	for i in range(37,41): ages[i] = 3.0
	g = {"n":44,"physical":{"main":0,"gap":6.83,"ages":ages},"parts":{
		0:{"members":range(37),"center":Vector2.ZERO},
		1:{"members":range(37,43),"center":Vector2(-39,19),"ready":true},
		2:{"members":[43],"center":Vector2(6,-49),"ready":false}}}
	g.in_contact = true
	check(S.observe(ctx,m,g,0.0).is_empty(),"four confirmed soldiers cannot trigger a combat split")
	ages[41] = 3.0
	check(S.observe(ctx,m,g)==[range(37,43)],"saved combat separation counts before the gap timer restarts")
	g.in_contact = false
	for tick in 7: S.observe(ctx,m,g)
	check(S.observe(ctx,m,g).is_empty(),"six of 44 still fall below the marching threshold")
	g.in_contact = true
	check(S.observe(ctx,m,g)==[range(37,43)],"melee releases the six together and leaves the straggler")
	g.parts[0].members.append(43)
	g.parts.erase(2)
	check(S.observe(ctx,m,g).is_empty(),"melee still requires 15 percent disconnected")
	var wall := PackedVector2Array([Vector2(4,-4),Vector2(6,-4),Vector2(6,4),Vector2(4,4)])
	check(not S.clear_link({"imp":[{"poly":wall}]},Vector2.ZERO,Vector2(10,0)),"no reunion across a wall")

func stationary():
	var st := Defs.new_state()
	st.map.merge({"w":6000,"h":4000,"width_mu":300},true)
	var u := Defs.new_unit(1,"red",Vector2(1000,1000))
	u.merge({"soldiers":20,"w":5.0,"d":4.0,"rank_depth":4,"rot":0.0},true)
	st.units[1] = u
	var ranks = preload("res://scripts/simulation/soldiers.gd")
	var sim = preload("res://scripts/sim.gd")
	var shape: Dictionary = ranks.layout(u,20)
	var offsets: PackedVector2Array = shape.spots.duplicate()
	for i in range(10,20): offsets[i].x -= 400
	var ctx = sim.start_move(st)
	ctx.ranks = ranks.new()
	ctx.ranks.setup(ctx,{1:{"slots":shape.spots,"offsets":offsets,"r":shape.r}})
	sim.step_move(ctx,true,1.5)
	var saved: Dictionary = ctx.ranks.positions(ctx)
	check(is_equal_approx(ctx.t,1.5) and ctx.ranks.split_events.is_empty(),"stationary Red waits through partial grace")
	ctx = sim.start_move(st)
	ctx.ranks = ranks.new()
	ctx.ranks.setup(ctx,saved)
	var result: Dictionary = sim.step_move(ctx,true)
	check(result.get("split",false) and is_equal_approx(ctx.t,1.5) and ctx.ranks.split_events[1][0].size()==10,"stationary Red splits after three seconds across phases")

func run():
	stationary()
	thresholds()
	var game = root.get_node("Game")
	var server = root.get_node("Server")
	game.start_solo("GM")
	var st := Defs.new_state()
	Demo.populate(st)
	for id in [3,4]:
		st.units.erase(id)
		st.orders.erase(id)
	st.map.merge({"w":1400,"h":640,"width_mu":70},true)
	st.auto_resolve = false
	st.units[1].merge({"pos":Vector2(300,320),"move":40.0,"speed":2.0},true)
	st.units[2].merge({"pos":Vector2(710,320),"move":40.0,"speed":1.5,"casualties":1},true)
	st.orders[1].steps[0].p = Vector2(1200,320)
	st.orders[2].steps[0].p = Vector2(100,320)
	var buf := StreamPeerBuffer.new()
	buf.put_var({"magic":"BlockMove","version":1,"state":st})
	server.load_scenario_bytes(buf.data_array)
	for background in [false,true]:
		server.background_moves = background
		game.resolve_turn()
		while server.state.phase=="calculating": await process_frame
		check(server._pending.get("split",false),"live wedge creates split, background="+str(background))
		if not server._pending.has("split"):
			quit(1)
			return
		var ctx = server._move_ctx
		var before: PackedVector2Array = ctx.ranks.history[-1][2].p.duplicate()
		var budget: float = ctx.by_id[2].budget
		var old_age: int = ctx.ranks.age.size()
		server.movement_finished()
		var units: Dictionary = server.state.units
		var a: Dictionary = units[2]
		var b: Dictionary = units[5]
		check(server.state.phase=="paused" and a.soldiers>b.soldiers and b.soldiers>=6 and a.soldiers+b.soldiers==40,"largest retains identity and all soldiers accounted for")
		check(a.casualties+b.casualties==1 and a.surplus+b.surplus==6 and S.related(a,b),"lineage, supplies and losses")
		check(ctx.by_id[5].budget==budget and ctx.by_id[2].budget==budget and budget<1,"no renewed movement")
		check(ctx.ranks.age.size()==old_age,"contact ages retained")
		for id in [2,5]:
			for point in ctx.ranks.history[-1][id].p:
				var i := before.find(point)
				if i>=0: before.remove_at(i)
		check(before.is_empty(),"no soldier teleported or replaced")
		var kept: Array = ctx.by_id[2].steps.duplicate(true)
		server.pause_action(1,"alter",5,server.state.pause_id)
		game.edit_orders({5:{"steps":[{"p":Vector2(200,500)}]}})
		check(server.state.orders[5].steps[0].p==Vector2(200,500) and server.state.orders[2].steps==kept,"independent replot")
		server.pause_action(1,"resume",0,server.state.pause_id)
		while server.state.phase=="calculating": await process_frame
		check(server._pending.frames.has(5) and server._pending.frames.has(2),"both tracks resume")
		server.movement_finished()
		check(server.state.phase=="melee","resolved combat")
		server.abort_to_plot(1)
		check(server.state.units.size()==2 and server.state.units[2].soldiers==40 and not server.state.units[2].has("is_splinter"),"rollback restores original")
	quit(int(failures))
