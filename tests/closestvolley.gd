extends SceneTree

const Sync = preload("../scripts/server/state_sync.gd")
const Defs = preload("../scripts/defs.gd")
const Sim = preload("../scripts/sim.gd")
const Job = preload("../scripts/server/move_job.gd")
var failures := 0

func check(ok: bool, label: String):
	if not ok:
		push_error(label)
		failures += 1

# The middle target starts receding before the crossbow is closest.
func battle() -> Dictionary:
	var s := Defs.new_state()
	for id in [1,2,3]:
		var u := Defs.new_unit(id,"blue" if id==1 else "red",Vector2.ZERO)
		u.merge({"role":"melee" if id==2 else "missile","pos":[Vector2(300,500),Vector2(440,600),Vector2(660,500)][id-1],
			"speed":4.0,"move":16.0,"rot":0.0 if id==1 else PI,"front_only":id==3,
			"shoot_moving":id==1,"density":10,"soldiers":4,"w":1.0,"d":1.0},true)
		s.units[id] = u
		s.orders[id] = {"steps":[],"fire":{"mode":"at_will" if id==1 else "none"}}
	s.orders[1].steps = [{"p":Vector2(580,500),"face":null,"back":false}]
	s.orders[3].fire = {"mode":"target","target":1}
	return s

func _initialize():
	var s := battle()
	var ctx := Job.start(s.duplicate(true),{})
	var initial := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx,true)
	print("Volley ",result.get("shots",[]))
	check(result.get("fire_pause",false) and result.missile.size()==3,"both shooters, three pairs")
	var pairs := {}
	for row in result.missile:
		print(row.s," -> ",row.t," ",row.band," ",row.distance_mu," MU at ",row.shot_time," s, split ",row.split)
		pairs[Vector2i(row.s,row.t)] = row
		check(is_equal_approx(row.origin.distance_to(row.impact)/ctx.wd.ppm,row.distance_mu),"stored shot geometry")
		check(row.split==(2 if row.s==1 else 1),"one share per target")
		check(row.band=="short","closest band")
		check(absf(row.distance_mu-(5.0 if row.t==2 else 4.0))<0.01,"closest distance")
		check(absf(row.shot_time-(1.75 if row.t==2 else 3.5))<0.04,"closest tick")
	check(pairs.size()==3 and result.shots.size()==3,"one playback event per pair")
	check(result.shots[0][3].x<450 and result.shots[1][3].x>570,"distinct playback origins")
	check(Sim.step_move(ctx,true).missile.is_empty(),"no repeat on resume")
	Sim.rewind_to(ctx,initial,2.2)
	var after := Sim.step_move(ctx,true)
	check(after.missile==result.missile and after.shots==result.shots,"rewind keeps earlier best")
	var preview := Sim.step_move(Job.start(s.duplicate(true),{}))
	check(preview.missile==result.missile and preview.shots==result.shots,"offline and live agree")
	s.orders[1].fire = {"mode":"area","rect":Rect2(400,570,90,60)}
	var area := Sim.step_move(Job.start(s.duplicate(true),{}),true)
	check(area.missile.size()==2 and area.missile[0].t==2 and area.missile[0].split==1,"area only")
	s.orders[1].fire = {"mode":"target","target":2,"targets":[2,3]}
	s.units[1].front_only = true
	var arc := Sim.step_move(Job.start(s.duplicate(true),{}),true)
	check(arc.missile.size()==3 and arc.missile[0].band=="medium" and arc.missile[0].shot_time<0.55,"closest inside arc")
	s.units[1].shoot_moving = false
	var stopped := Sim.step_move(Job.start(s.duplicate(true),{}),true)
	check(stopped.missile.size()==2 and stopped.missile[0].t==3 and stopped.missile[0].shot_time>=3.49,"stationary fire restriction")
	s = battle()
	s.map.spot_mu = 4.5
	var fog := Sim.step_move(Job.start(s.duplicate(true),{}),true)
	check(fog.missile.size()==2 and fog.missile[0].t==3 and fog.missile[0].split==1,"hidden target excluded")
	s.missile_report = fog.missile
	s.map.spot_mu = 30.0
	var filtered := Sync.state_for(s,[],"blue")
	check(filtered.missile_report.size()==2 and not filtered.missile_report[0].has("origin") and not filtered.missile_report[0].has("distance_mu") and s.missile_report[0].has("origin"),"fog review keeps previous positions private")
	s = battle()
	s.orders[1].fire = {"mode":"target","target":2}
	s.orders[1].received = {"steps":s.orders[1].steps,"fire":{"mode":"target","target":3}}
	s.orders[1].delay = 1.0
	s.orders[1].courier_mu = 10
	var changed := Sim.step_move(Job.start(s,{}),true)
	check(changed.missile.size()==3 and changed.missile[0].split==2 and changed.missile[1].split==2,"one split across delivered target changes")
	check(changed.missile[1].shot_time<=1.001 and changed.missile[0].shot_time>1.0,"each order applies only while active")
	print("CLOSEST failures=",failures)
	quit(failures)
