extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Job = preload("res://scripts/server/move_job.gd")
const Playback = preload("res://scripts/server/playback.gd")
const Sync = preload("res://scripts/server/rank_sync.gd")
const Net = preload("res://scripts/net_sync.gd")
const Scenarios = preload("../scripts/server/scenario_manager.gd")
const Shooting = preload("../scripts/simulation/shooting.gd")
const Roof = preload("../scripts/building_import.gd")
var failed := false

func check(ok: bool, label: String):
	print("PLAYBACK ",label," ",ok)
	if not ok: failed = true

func _initialize():
	run.call_deferred()

func battle() -> Dictionary:
	var st := Defs.new_state()
	st.map.merge({"w":1600,"h":1400,"width_mu":80},true)
	for i in [1,2]:
		var u := Defs.new_unit(i,"red" if i==1 else "blue",Vector2(300+i*200,500))
		u.merge({"rot":0.0,"move":12.0,"speed":5.0,"soldiers":12,"w":3.0,"d":2.0},true)
		st.units[i] = u
	return st

func until_ready(server) -> bool:
	var deadline := Time.get_ticks_msec()+10000
	while (server.state.phase=="calculating" or not server._move_tasks.is_empty()) and Time.get_ticks_msec()<deadline:
		await process_frame
	return server.state.phase=="move" and server._move_tasks.is_empty()

func review_cases(server):
	var st := battle()
	var poly := PackedVector2Array([Vector2(680,480),Vector2(720,480),Vector2(720,520),Vector2(680,520)])
	var zone := Defs.new_zone(3,"building",poly)
	st.zones = [zone]
	st.map.spot_mu = 1.0
	st.units[2].garrison = {"cells":[{"zone":3,"p":Vector2(700,500)}]}
	server.state.assign(st)
	server.peers[42] = {"role":"red"}
	var order := {"steps":[{"p":Vector2(700,500),"buildings":[3],"entry":0}]}
	server._store_order(42,1,order)
	check(st.orders.has(1),"hidden occupant does not reject entry")
	st.orders.clear()
	st.map.spot_mu = 0.0
	server._store_order(42,1,order)
	check(not st.orders.has(1),"visible occupant still rejects entry")
	server.peers.erase(42)
	st.map.spot_mu = 7.0
	st.units[2].pos = Vector2(900,500)
	st.units[2].garrison.cells.push_front({"zone":4,"p":Vector2(900,500)})
	zone.vision = 4.0
	check(server._visible_units("blue").has(1),"second roof grants its own range")
	zone.vision = 0.0
	check(not server._visible_units("blue").has(1),"roof bonus removed")
	var row := {"slots":PackedVector2Array([Vector2.INF]),"offsets":PackedVector2Array([Vector2.ZERO]),"r":1.0}
	check(Sync.restore_positions({1:row},{1:{"soldiers":1}}).is_empty(),"nonfinite slots rejected")
	st = battle()
	st.orders[1] = {"steps":[{"p":Vector2.ONE,"face":NAN,"density_order":99}],"fire":{"mode":"area","rect":Rect2(Vector2.INF,Vector2.ONE)}}
	var clean: Dictionary = Scenarios.upgrade(st).orders[1]
	check(clean.steps[0].face==null and clean.steps[0].density_order==10 and clean.fire.mode=="none","loaded orders cleaned")
	var pixels := PackedByteArray()
	pixels.resize(64)
	var evidence := PackedByteArray()
	evidence.resize(16)
	evidence.fill(100)
	var outline := PackedVector2Array([Vector2(-2,-2),Vector2(6,-2),Vector2(6,6),Vector2(-2,6)])
	check(Roof._roof(outline,{"pixels":pixels,"evidence":evidence,"isolated":true},4,1.0),"roof crossing image edges")
	st = battle()
	st.units[1].role = "commander"
	st.units[1].soldiers = 1
	var ctx := Job.start(st,{})
	var rider: Sim.Mover = ctx.by_id[1]
	rider.charge = 2
	rider.joined = true
	ctx.ranks.groups[1].joined = true
	ctx.hits[1] = {2:Shooting.ShotHit.new(1,2.0,false,0,0)}
	ctx.hits[1][2].resistance = 0.4
	var saved := Sim.checkpoint(ctx)
	ctx.hits[1][2].band = 3
	for i in 2:
		Sim.rewind_to(ctx,saved,0)
		check(ctx.hits[1][2].band==1 and not rider.paid.has(55) and ctx.ranks.groups[1].enemy.has(2),"checkpoint independent "+str(i))
		check(ctx.hits[1][2].resistance==0.4,"sampled missile resistance restored")
		ctx.hits[1][2].resistance = 0.0
		ctx.hits[1][2].band = 4
		rider.paid[55] = true
		ctx.ranks.groups[1].enemy.clear()
	server.state.assign(st)
	server._move_ctx = ctx
	server.state.units.erase(2)
	server._sync_movers([2])
	check(not rider.joined and rider.charge==-1 and not ctx.ranks.groups[1].joined,"commander released when host dies")
	server._move_ctx = null

	st = battle()
	st.map.spot_mu = 4
	ctx = Job.start(st,{})
	ctx.by_id[1].u.garrison = {"cells":[{"zone":4,"p":Vector2.ONE}]}
	ctx.ranks.capture(ctx,[])
	ctx.by_id[1].u.garrison.cells[0].p = Vector2.ZERO
	check(ctx.ranks.sight_samples[-1][1][2].cells[0].p==Vector2.ONE,"historical roof independent")
	ctx.by_id[1].u.erase("garrison")
	var g: Dictionary = ctx.ranks.groups[1]
	g.entering = {"cells":[]}
	ctx.ranks.p[0] += Vector2(8,0)
	ctx.by_id[1].budget = 0.0
	server.state.assign(st)
	server._move_ctx = ctx
	server._hold("shots")
	server.state.editing[1] = 1
	server._resume_game()
	check(g.dressing and g.setting_ticks>0 and not g.has("entering"),"aborted entry starts dressing")
	Sim.step_move(ctx,true)
	check(not g.reforming and not g.dressing and ctx.by_id[1].budget==0,"aborted entry settles without orders")
	server._move_ctx = null

	# A courier must not interrupt the deployment before it arrives.
	st = battle()
	ctx = Job.start(st,{})
	g = ctx.ranks.groups[1]
	var cells := []
	for i in g.assignment:
		cells.append({"zone":4,"p":ctx.ranks.p[i]+Vector2(100,0)})
	g.entering = {"cells":cells}
	g.setting_ticks = 90
	ctx.orders[1] = {"steps":[{"p":ctx.by_id[1].pos,"buildings":[4,5]}]}
	st.orders[1] = {"steps":[],"fire":{"mode":"none"},"delay":0.2,"courier_mu":10.0}
	server.state.assign(st)
	server._move_ctx = ctx
	server._hold("shots")
	server.state.editing[1] = 1
	server._resume_game()
	check(g.has("entering") and ctx.pending.has(1),"deployment continues while cancellation travels")
	Sim.step_move(ctx,true,0.3)
	check(not g.has("entering") and not ctx.pending.has(1) and not ctx.by_id[1].u.has("garrison"),"courier cancels deployment on arrival")
	server._move_ctx = null
	st = battle()
	st.units[1].merge({"mass":1e200,"momentum":1e308,"acceleration":1e308},true)
	st.orders[1] = {"steps":[{"p":Vector2(560,500),"face":null,"back":false}]}
	ctx = Job.start(st,{})
	Sim.step_move(ctx,true)
	g = ctx.ranks.groups[1]
	check(g.mass==1e200 and g.momentum>=1e308 and is_finite(g.momentum) and is_finite(g.power),"finite arithmetic beyond normal ranges")

func check_rush_rewind():
	var st := battle()
	st.units[2].rot = PI
	st.orders[2] = {"steps":[{"p":Vector2(490,500),"face":PI,"back":false,"reform":4,"rush":true}]}
	for cut in [18,23]:
		var ctx := Job.start(st.duplicate(true),{})
		var saved := Sim.checkpoint(ctx)
		Sim.step_move(ctx,true)
		var expected: Array = ctx.ranks.history.duplicate(true)
		Sim.rewind_to(ctx,saved,cut/30.0)
		var runner: Sim.Mover = ctx.by_id[2]
		var group: Dictionary = ctx.ranks.groups[2]
		check(runner.si==0 and is_same(group.get("applied"),runner.steps[0]),"rush waypoint restored at tick "+str(cut))
		Sim.step_move(ctx,true)
		check(ctx.ranks.history==expected,"unmodified rush replay matches every frame at tick "+str(cut))

func run():
	check_rush_rewind()
	var st := battle()
	st.map.spot_mu = 12.0
	st.orders[2] = {"steps":[{"p":Vector2(900,500),"face":null,"back":false}]}
	var ctx := Job.start(st,{})
	var result := Sim.step_move(ctx,true)
	var tl := {"frames":result.frames,"duration":result.duration,"shots":[[0.0,1,2],[1.0,1,2]]}
	var red := Playback.prepare(st,tl,"red",ctx.ranks)
	check(red.frames.has(2) and red.frames[2][-3]<=740 and red.rank_frames[0].has(2) and not red.rank_frames[-1].has(2),"hidden destination removed")
	check(red.shots==[[0.0,1,2]] and tl.shots.size()==2 and st.units[2].pos.x==700,"shots filtered without mutating board")
	var sample: Dictionary = ctx.ranks.sight_samples[0]
	ctx.ranks.sight_samples[0] = {1:sample[1]}
	var gap := Playback.prepare(st,tl,"red",ctx.ranks)
	check(not gap.rank_frames[0].has(2) and gap.rank_frames[1].has(2),"visibility recovers after missing sample")
	ctx.ranks.sight_samples[0] = sample
	tl.offset = 1.0
	red = Playback.prepare(st,tl,"red",ctx.ranks)
	check(not red.frames.has(2) and not red.visible_enemies.has(2),"reconnect hides old sighting")
	st.units[2].rot = PI
	st.units[2].pos = Vector2(900,500)
	st.orders[2].steps[0].p = Vector2(700,500)
	ctx = Job.start(st,{})
	result = Sim.step_move(ctx,true)
	tl = {"frames":result.frames,"duration":result.duration,"shots":[]}
	red = Playback.prepare(st,tl,"red",ctx.ranks)
	check(red.frames[2][0]>0 and red.frames[2][1]<=740 and not red.rank_frames[0].has(2) and red.rank_frames[-1].has(2),"hidden approach removed")
	var gm := Playback.prepare(st,tl,"gm",ctx.ranks)
	var limit := var_to_bytes(gm).size()/2
	var plain := Sync.serialize(gm,limit)
	check(plain.size()<=limit and gm.rank_stride>1 and Net.decode(Net.encode(plain))==gm,"size checked before compression")
	var paths := {"frames":{1:PackedFloat32Array([0,1,1,0,1,2,1,0,2,3,1,0])},"shots":[]}
	var trimmed := Sync.serialize(paths,var_to_bytes(paths).size()-1)
	check(not trimmed.is_empty() and paths.frames[1]==PackedFloat32Array([0,1,1,0,2,3,1,0]),"large paths keep both endpoints")
	var game := root.get_node("Game")
	var server := root.get_node("Server")
	game.start_solo("Playback")
	review_cases(server)
	st = battle()
	st.orders[1] = {"steps":[{"p":Vector2(740,500),"face":null,"back":false}]}
	game.state.assign(st)
	game.resolve_turn()
	game.gm_set_ally("red","blue",true)
	check(await until_ready(server),"alliance calculation completed")
	check(server.rank_run.fights.is_empty() and server._move_ctx.wd.allies==game.state.allies and not server.rank_run.groups[1].enemy.has(2),"alliance invalidates old job")
	game.abort_to_plot()
	game.resolve_turn()
	check(await until_ready(server) and not server.rank_run.fights.is_empty(),"enemy contact restored")
	var expected: Array = server.rank_run.history.duplicate(true)
	var saved: Dictionary = server._segment
	var move: Sim.MoveCtx = server._move_ctx
	Sim.rewind_to(move,saved,3.8)
	check(move.ranks.history==expected.slice(0,move.tick+1),"cached rewind matches original frames")
	server._sent_t = move.t
	server._hold("move")
	game.pause_action("resume")
	check(await until_ready(server) and server.rank_run.history==expected,"background continuation deterministic")
	game.gm_set_ally("red","blue",true)
	check(await until_ready(server) and server.rank_run.fights.is_empty(),"alliance during playback")
	game.pause_action("pause")
	game.pause_action("resume")
	game.gm_set_ally("red","blue",false)
	check(await until_ready(server) and server.rank_run.groups[1].enemy.has(2),"alliance during continuation")
	game.pause_action("pause")
	game.pause_action("resume")
	game.abort_to_plot()
	await until_ready(server)
	check(server.state.phase=="plot" and server._move_tasks.is_empty() and server._move_ctx==null,"abort during continuation")
	game.state.assign(battle())
	game.resolve_turn()
	check(await until_ready(server),"stationary opening")
	server._move_timer.stop()
	server._carry = {1:{"steps":[{"p":Vector2(570,500),"face":null,"back":false}],"budget":0.8}}
	check(server._begin_pursuit(),"pursuit dispatched")
	await until_ready(server)
	check(server.state.phase=="pursue" and server._pending.moved and server._move_ctx.by_id[1].pos.x>550,"background pursuit")
	game.abort_to_plot()
	print("PLAYBACK ", "FAIL" if failed else "PASS")
	quit(int(failed))
