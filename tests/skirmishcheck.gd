extends SceneTree

const Defs = preload("../scripts/defs.gd")
const Sim = preload("../scripts/sim.gd")
const Job = preload("../scripts/server/move_job.gd")
const Saves = preload("../scripts/server/scenario_manager.gd")
const Sync = preload("../scripts/server/state_sync.gd")
const Turn = Sim.TurnResolution
var failed := 0

func check(ok: bool,label: String):
	if not ok:
		failed += 1
		push_error(label)

func unit(s: Dictionary,id: int,pos: Vector2,red := false) -> Dictionary:
	var u := Defs.new_unit(id,"red" if red else "blue",pos)
	u.merge({"w":3.0,"d":2.0,"soldiers":12,"rot":0.0 if red else PI,"speed":3.0,"move":8.0},true)
	s.units[id] = u
	s.orders[id] = {"steps":[],"fire":{"mode":"none"}}
	if red:
		u.role = "missile"
		s.orders[id].merge({"skirmish":true,"fire":{"mode":"at_will"}},true)
	return u

func step(p: Vector2) -> Dictionary:
	return {"p":p,"back":false,"face":null}

func battle(gap := 8.0) -> Dictionary:
	var s := Defs.new_state()
	unit(s,1,Vector2(600,600),true)
	unit(s,2,Vector2(600+gap*20,600))
	return s

func trial(label: String,s: Dictionary) -> Sim.MoveCtx:
	var start := Time.get_ticks_usec()
	var ctx := Job.start(s.duplicate(true),{})
	var result := Sim.step_move(ctx,false)
	var m: Sim.Mover = ctx.by_id[1]
	var g: Dictionary = ctx.ranks.groups[1]
	var error := 0.0
	for k in g.n:
		error += ctx.ranks.p[g.assignment[k]].distance_to(m.pos+g.spots[k].rotated(m.rot))
	print(label," time_us=",Time.get_ticks_usec()-start," ticks=",ctx.tick," shots=",result.missile.size()," contact=",g.get("in_contact",false)," MU=",m.moved," stamina=",m.stam," mean_slot_error_px=",error/g.n," pos=",m.pos," ",ctx.orders[1].get("sk_status",""))
	check(m.budget>=-0.001 and m.budget<=1 and ctx.tick<1800,label+" bounded")
	check(not result.leftover.has(1) or not s.orders[1].steps.is_empty(),label+" no pursuit")
	return ctx

func _initialize():
	var s := battle()
	s.orders[2].steps = [step(Vector2(600,600))]
	s.orders[1].skirmish = false
	var control := trial("infantry control",s)
	s.orders[1].skirmish = true
	var ctx := trial("infantry",s)
	check(control.ranks.groups[1].in_contact and not ctx.ranks.groups[1].in_contact,"contact avoided")
	check(ctx.by_id[1].pos.x<600,"retreat")
	var paused := Job.start(s.duplicate(true),{})
	var volley := Sim.step_move(paused,true)
	check(volley.get("fire_pause",false) and paused.by_id[1].fired,"GM volley pause")
	var resumed := Sim.step_move(paused,true)
	check(resumed.missile.is_empty() and paused.by_id[1].pos.is_equal_approx(ctx.by_id[1].pos),"resumed without extra volley")
	check(trial("repeat",s).by_id[1].frames==ctx.by_id[1].frames,"determinism")
	var queued := battle(24)
	var manual := [step(Vector2(620,600))]
	queued.orders[1].merge({"steps":manual,"received":{"steps":manual,"fire":{"mode":"none"},"skirmish":true},"delay":20.0,"courier_mu":0.1},true)
	var pending := trial("delayed edit",queued)
	var carried := Turn.carry_order(pending,pending.by_id[1])
	check(carried.has("received") and carried.steps.is_empty() and carried.received.steps.is_empty(),"completed route stays retired")
	var rewind := Job.start(s.duplicate(true),{})
	var saved := Sim.checkpoint(rewind)
	Sim.step_move(rewind,true,0.8)
	Sim.rewind_to(rewind,saved,0.4)
	Sim.step_move(rewind,false)
	check(rewind.by_id[1].pos.is_equal_approx(ctx.by_id[1].pos),"rewind")
	s.units[2].merge({"branch":"cavalry","speed":10.0,"move":24.0},true)
	s.orders[2].charge = 1
	s.orders[2].steps = []
	ctx = trial("cavalry",s)
	check(ctx.ranks.groups[1].get("in_contact",false) or not ctx.ranks.fights.is_empty(),"cavalry catches")
	s = battle(10)
	s.orders[1].fire = {"mode":"none"}
	s.orders[1].steps = [step(Vector2(620,600))]
	s.orders[1].received = {"steps":[],"fire":{"mode":"none"},"skirmish":true}
	s.orders[1].delay = 0.5
	s.orders[1].courier_mu = 5
	ctx = Job.start(s.duplicate(true),{})
	Sim.step_move(ctx,false,0.4)
	var before: float = ctx.by_id[1].budget
	Sim.step_move(ctx,false,0.6)
	check(ctx.by_id[1].auto_state.is_empty() and ctx.by_id[1].budget<=before and ctx.by_id[1].steps==s.orders[1].steps,"manual interrupts autonomous route")
	s = battle(14)
	s.units[1].shoot_moving = false
	ctx = trial("crossbow",s)
	check(ctx.hits.has(1) and ctx.by_id[1].moved==0,"hold good shot")
	s.units[1].merge({"branch":"cavalry","shoot_moving":true},true)
	s.units[2].rot = 0.0
	s.orders[2].steps = [step(Vector2(1100,600))]
	ctx = trial("retreating target",s)
	check(ctx.by_id[1].moved>0 and ctx.hits.has(1),"mounted follows")
	s = battle(12)
	unit(s,3,Vector2(600,475)).rot = PI/2
	s.orders[1].fire = {"mode":"target","target":2}
	ctx = trial("flank",s)
	check(ctx.by_id[1].pos.y>600 and not ctx.hits.get(1,{}).has(3),"avoid flank")
	s.units[3].pos = Vector2(830,710)
	s.orders[1].fire.targets = [2,3]
	ctx = trial("multiple",s)
	check(ctx.hits[1].size()==2,"both targets")
	var report: Array = Sim.run(s.duplicate(true)).missile
	check(report.size()==2 and report[0].split==2 and report[1].split==2,"split volley")
	var removed := s.duplicate(true)
	removed.units.erase(2)
	Saves.prune_fire(removed,1,removed.orders[1])
	check(removed.orders[1].fire=={"mode":"target","target":3},"prune one target")
	s.map.spot_mu = 4
	ctx = trial("fog",s)
	check(ctx.by_id[1].moved==0 and ctx.observations.red.is_empty(),"hidden")
	check(ctx.hits.is_empty(),"hidden skirmish shots")
	s.orders[1].erase("skirmish")
	for fire in [{"mode":"target","target":2},{"mode":"at_will"},{"mode":"area","rect":Rect2(740,490,300,400)}]:
		s.orders[1].fire = fire
		check(Sim.start_move(s).hits.is_empty(),"hidden ordinary shot "+fire.mode)
	unit(s,4,Vector2(840,660),true).role = "melee"
	s.units[4].team = "green"
	s.allies = [["red","green"]]
	check(Sim.start_move(s).hits.has(1),"allied spotter")
	s = battle(7)
	s.units[1].ammo = 0
	ctx = trial("empty",s)
	check(ctx.by_id[1].pos.x<600 and ctx.hits.is_empty(),"withdraw empty")
	s.units[1].stamina = 0.1
	trial("tired",s)
	s = battle(7)
	s.units[1].morale = 0.0
	var rout := Job.start(s.duplicate(true),{})
	Sim.step_move(rout,false)
	s.orders[1].skirmish = false
	var rout_control := Job.start(s.duplicate(true),{})
	Sim.step_move(rout_control,false)
	check(rout.by_id[1].rout and rout.by_id[1].frames==rout_control.by_id[1].frames,"routing unchanged")
	s = battle(1.9)
	check(trial("melee",s).by_id[1].moved==0,"locked")
	s = battle(7)
	unit(s,3,Vector2(460,600)).rot = 0
	check(absf(trial("opposite",s).by_id[1].pos.y-600)>40,"lateral escape")
	s.units.erase(3)
	s.orders.erase(3)
	for i in 2: unit(s,3+i,Vector2(505,500+200*i),true).role = "melee"
	check(trial("screen gap",s).by_id[1].pos.x<600,"use corridor")
	for kind in ["building","woods","river","impassable"]:
		s.zones = [Defs.new_zone(1,"rough" if kind=="river" else kind,PackedVector2Array([Vector2(490,530),Vector2(550,530),Vector2(550,670),Vector2(490,670)]))]
		if kind=="river": s.zones[0].name = "River"
		ctx = trial(kind,s)
		check(ctx.wd.rect.has_point(ctx.by_id[1].pos),kind)
	s = battle(7)
	s.units[1].pos = Vector2(45,45)
	s.units[2].pos = Vector2(175,45)
	ctx = trial("corner",s)
	check(ctx.wd.rect.has_point(ctx.by_id[1].pos),"edge")
	s.units[1].pos = Vector2(70,70)
	s.units[2].pos = Vector2(205,70)
	trial("edge opening",s)
	s = battle(7)
	s.zones = [Defs.new_zone(1,"impassable",PackedVector2Array([Vector2(460,580),Vector2(535,580),Vector2(535,620),Vector2(460,620)]))]
	ctx = trial("blocked retreat",s)
	check(absf(ctx.by_id[1].pos.y-600)>10,"evade around blocked rear")
	s = battle(15)
	s.zones = [Defs.new_zone(1,"building",PackedVector2Array([Vector2(730,580),Vector2(760,580),Vector2(760,620),Vector2(730,620)]))]
	check(Sim.start_move(s).hits.is_empty(),"blocked initial sight")
	ctx = trial("reacquire",s)
	check(ctx.hits.has(1) and absf(ctx.by_id[1].pos.y-600)>30,"shoot around building")
	s = battle(23)
	s.orders[1].fire = {"mode":"none"}
	check(trial("hold",s).by_id[1].moved==0,"hold does not seek")
	s.orders[1].fire = {"mode":"area","rect":Rect2(1020,550,80,100)}
	check(trial("area",s).by_id[1].pos.x>600,"advance into area range")
	s.orders[1].fire = {"mode":"target","target":2}
	s.map.spot_mu = 24
	ctx = Job.start(s.duplicate(true),{})
	Sim.step_move(ctx,false,0.21)
	check(ctx.by_id[1].moved>0,"start pursuit in sight")
	ctx.wd.spot_mu = 5
	Sim.step_move(ctx,false)
	check(ctx.by_id[1].moved<2 and ctx.observations.red.is_empty(),"stop when lost")
	s = battle(14)
	s.units[1].ms_short_on = false
	s.units[1].ms_medium_on = false
	var only_long := Sim.start_move(s)
	check(Turn.Skirmish._range(only_long.by_id[1],1,2)>12,"fallback to enabled band")
	s.orders[1].fire = {"mode":"none"}
	s.orders[1].sk_risk = 0
	var cautious := trial("cautious",s)
	s.orders[1].sk_risk = 3
	var reckless := trial("reckless",s)
	check(cautious.by_id[1].moved>reckless.by_id[1].moved,"aggression independent of cohesion")
	s = battle(16)
	s.units[1].rot = PI
	ctx = trial("pivot",s)
	check(ctx.by_id[1].budget<1 and ctx.hits.has(1),"paid turn to fire")
	s = battle(16)
	s.orders[1].fire = {"mode":"none"}
	s.orders[2].steps = [step(Vector2(600,600))]
	ctx = trial("late approach",s)
	check(ctx.by_id[1].moved>0,"idle can react")
	s = battle(7)
	s.orders[1].sk_radius = 0
	ctx = trial("leave radius",s)
	check(ctx.by_id[1].pos.x<560,"danger overrides radius")
	s.units[1].pos = ctx.by_id[1].pos
	s.units[2].pos = Vector2(1500,600)
	s.orders[1] = Turn.carry_order(ctx,ctx.by_id[1])
	s.orders[1].fire = {"mode":"none"}
	ctx = trial("return",s)
	check(ctx.by_id[1].pos.distance_to(Vector2(600,600))<=40.1,"return within radius")
	s = battle(7)
	s.zones = [Defs.new_zone(1,"rough",PackedVector2Array([Vector2(300,300),Vector2(650,300),Vector2(650,900),Vector2(300,900)]))]
	s.zones[0].merge({"stam_light":0.5,"stam_heavy":0.5,"pen_light":30.0,"pen_heavy":30.0},true)
	check(trial("costly terrain",s).by_id[1].stam>0,"ordinary terrain cost")
	s = battle(7)
	unit(s,3,Vector2(600,730),true)
	unit(s,4,Vector2(740,730))
	ctx = trial("shared escape",s)
	check(ctx.by_id[1].pos.distance_to(ctx.by_id[3].pos)>90 and ctx.by_id[3].moved>0,"shared clearance")
	s = battle(20)
	s.orders[1].steps = [step(Vector2(600,640))]
	ctx = trial("manual",s)
	check(ctx.orders[1].anchor.distance_to(Vector2(600,640))<2,"manual anchor")
	s.orders[1] = Turn.carry_order(ctx,ctx.by_id[1])
	check(s.orders[1].steps.is_empty() and s.orders[1].skirmish,"carry")
	var buf := StreamPeerBuffer.new()
	buf.put_var({"magic":"BlockMove","state":s})
	var load_result := Saves.decode(buf.data_array)
	check(load_result.has("scenario"),"save")
	if load_result.has("scenario"):
		var loaded := Saves.upgrade(load_result.scenario.state)
		check(Sync.state_for(loaded,[],"red").orders[1]==s.orders[1],"reconnect view")
		check(not Sync.state_for(loaded,[],"blue").orders.has(1),"private orders")
	s = battle(8)
	s.orders[1].merge({"received":{"steps":[],"fire":{"mode":"none"}},"delay":0.5,"courier_mu":5})
	ctx = Job.start(s,{})
	Sim.step_move(ctx,false,0.4)
	check(ctx.by_id[1].moved==0,"wait courier")
	Sim.step_move(ctx,false)
	check(ctx.by_id[1].moved>0,"receipt")
	s = Defs.new_state()
	s.map.merge({"w":6400,"h":4000,"width_mu":320},true)
	for i in 40:
		var p := Vector2(300+750*(i%8),300+600*(i/8))
		unit(s,i*2+1,p,true)
		unit(s,i*2+2,p+Vector2(165,0))
	var off := s.duplicate(true)
	for order in off.orders.values(): order.erase("skirmish")
	trial("80 stationary control",off)
	for uid in off.orders:
		if off.units[uid].role=="missile":
			off.orders[uid].steps = [{"p":off.units[uid].pos-Vector2(80,0),"face":null,"back":true}]
	trial("80 manual retreats",off)
	trial("80 units",s)
	print("SKIRMISH failures=",failed)
	quit(failed)
