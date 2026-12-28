extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")

func _initialize():
	var st := Defs.new_state()
	st.map.width_mu = st.map.w/20.0
	var u := Defs.new_unit(1,"red",Vector2(300,500))
	u.merge({"move":24.0,"w":6.0,"d":4.0,"soldiers":48,"rot":0.0,"density":10},true)
	st.units[1] = u
	for i in 160:
		var c := Vector2(500,500) if i==0 else Vector2(1000+i%10*140,100+floori(i/10.0)*130)
		var poly := PackedVector2Array()
		for v in [Vector2(-50,-45),Vector2(50,-45),Vector2(50,45),Vector2(-50,45)]:
			poly.append(c+v.rotated(0.25))
		st.zones.append(Defs.new_zone(i+2,"building",poly))
	for i in 180:
		st.zones.append(Defs.new_zone(200+i,"brush",st.zones[i%159+1].poly))
	var dest := Vector2(700,500)
	st.orders[1] = {"steps":[{"p":dest,"face":0.0,"back":false,"rush":true,"reform":6}],"fire":{"mode":"none"}}
	var start := Time.get_ticks_msec()
	var ctx := Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx,true)
	print("street ms ",Time.get_ticks_msec()-start," ticks ",ctx.tick," end ",ctx.by_id[1].pos," loose ",ctx.ranks.history[-1][1].loose)
	for frame in ctx.ranks.history:
		for point in frame[1].p:
			if Geometry2D.is_point_in_polygon(point,st.zones[0].poly):
				push_error("Runner crossed building")
				quit(1)
				return
	for point in ctx.ranks.p:
		if point.distance_to(dest)>100:
			push_error("Runner stranded at corner")
			quit(1)
			return
	# A narrow straight lane admits an individual runner but not the line.
	st.zones.clear()
	for y in [390,510]:
		st.zones.append(Defs.new_zone(y,"building",PackedVector2Array([
			Vector2(430,y),Vector2(570,y),Vector2(570,y+100),Vector2(430,y+100)])))
	var wd := Sim.make_world(st)
	var probe := Ranks.Movement.Planner.runner(Sim.make_mover(wd,u,[]),u.pos,6)
	var lane := Ranks.Movement.Planner.route(wd,probe,dest,[],false)
	if lane.size()!=1:
		push_error("Runner rejected a clear narrow lane")
		quit(1)
		return
	print("STREET PASS")
	quit(0)
