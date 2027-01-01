extends "res://tests/harasscheck.gd"

func clash(label: String,gap: float,heading: float,charge: bool,repeat := false, video_size := false):
	var s := Defs.new_state()
	s.map.merge({"w":2400,"h":1600,"width_mu":60.0},true)
	var a := unit(1,label,20,20,heading)
	var b := unit(2,"Levy Footmen",20+gap,20,PI-0.14)
	if video_size:
		a.soldiers = 35
		b.soldiers = 48
	s.units = {1:a,2:b}
	s.orders = {1:{"steps":[],"harass":[2]},2:{"steps":[]}}
	if charge: s.orders[2].charge = 1
	var positions := {}
	for turn in (2 if repeat else 1):
		var ctx := Sim.start_move(s)
		ctx.ranks = Ranks.new()
		ctx.ranks.setup(ctx,positions)
		var m: Sim.Mover = ctx.by_id[1]
		var t := Time.get_ticks_usec()
		Sim.step_move(ctx)
		var ms := (Time.get_ticks_usec()-t)/1000
		var g: Dictionary = ctx.ranks.groups[1]
		var row := [label,gap,heading,charge,turn,ctx.ranks.fights.size(),g.get("in_contact",false),m.pos.distance_to(ctx.by_id[2].pos)/40,m.moved,ctx.orders[1].get("h_status"),ms,ctx.tick,m.pos.x/40,m.pos.y/40,video_size,m.auto_state.has("evading")]
		print("CASE ",JSON.stringify(row))
		check(ctx.t<30 and not m.chasing and m.budget>=-0.001 and m.moved<=a.move+0.01,"bounded")
		if charge and gap>=5:
			check(not g.get("in_contact",false),"caught by approaching infantry "+str(row))
			check(m.auto_state.get("evading",false) and m.moved>0,"no evasive movement "+str(row))
		if not charge:
			check(ctx.ranks.fights.size()==1 and not g.get("in_contact",false),"stationary target pass")
		check(Turn.carry_order(ctx,m).get("harass")==[2],"lost persistent order")
		positions = ctx.ranks.positions(ctx)
		for mover in ctx.movers:
			s.units[mover.id].pos = mover.pos
			s.units[mover.id].rot = mover.rot
			s.units[mover.id].momentum = ctx.ranks.groups[mover.id].momentum
			s.orders[mover.id] = Turn.carry_order(ctx,mover)
		if charge: s.orders[2].charge = 1

func visibility():
	var s := Defs.new_state()
	s.map.merge({"w":2400,"h":1600,"width_mu":60.0},true)
	s.units = {1:unit(1,LIGHT,20,20,0),2:unit(2,"Levy Footmen",30,20,PI)}
	s.orders = {1:{"steps":[],"harass_any":true,"h_once":1},2:{"steps":[]}}
	var job = preload("../scripts/server/move_job.gd")
	var idle: Sim.MoveCtx = job.start(s.duplicate(true),{})
	Turn.Harass.update(idle,false)
	s.orders[2].charge = 1
	var ctx: Sim.MoveCtx = job.start(s.duplicate(true),{})
	var saved := Turn.checkpoint(ctx)
	Turn.Harass.update(ctx,false)
	check(idle.by_id[1].auto_state==ctx.by_id[1].auto_state,"undisclosed charge affected initial plan")
	Sim.step_move(ctx)
	var end: Vector2 = ctx.by_id[1].pos
	check(ctx.by_id[1].auto_state.has("evading") and Turn.carry_order(ctx,ctx.by_id[1]).has("harass_any"),"aborted attack consumed one-shot")
	Turn.rewind_to(ctx,saved,0.2)
	Sim.step_move(ctx)
	check(end.is_equal_approx(ctx.by_id[1].pos),"countercharge rewind")
	s.map.spot_mu = 0.2
	ctx = job.start(s,{})
	Sim.step_move(ctx,false,0.5)
	check(ctx.by_id[1].moved==0 and not ctx.by_id[1].auto_state.has("evading"),"reacted to concealed movement")

func start():
	for roster in Armies.rosters().values(): sheets.merge(roster)
	visibility()
	for rider in ["Light Cavalry",LIGHT]:
		for gap in [5.0,7.5,10.0,13.0]:
			for heading in [0.0,PI-0.14]:
				clash(rider,gap,heading,true)
		clash(rider,7.5,0.0,false)
		clash(rider,1.5,0.0,true,true)
	for gap in [6.5,8.0,12.0,14.0,16.0,18.0]:
		for heading in [0.0,PI-0.14]:
			clash("Light Cavalry",gap,heading,true,false,true)
	print("COUNTER failures=",failures)
	quit(int(failures>0))
