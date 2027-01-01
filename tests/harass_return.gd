extends "res://tests/harasscheck.gd"

func trial(label: String, rider: String, target: String, gap: float, facing: float, offset: float, risk: int, pattern := 0, restriction := 0, heading := 0.0):
	var s := Defs.new_state()
	s.map.merge({"w":2400,"h":1600,"width_mu":60.0},true)
	var a := unit(1,rider,20,20,heading)
	var b := unit(2,target,20+gap,20+offset,facing)
	s.units = {1:a,2:b}
	s.orders = {1:{"steps":[],"harass":[2],"h_risk":risk,"h_pattern":pattern,"h_direction":restriction},2:{"steps":[]}}
	if label=="charge": s.orders[2].charge = 1
	if label=="redirect": s.orders[2] = {"received":{"steps":[],"charge":1},"steps":[{"p":b.pos+Vector2.LEFT*350,"face":null,"back":false}],"delay":0.45,"courier_mu":5.0}
	if label in ["advance","short","rear_only"]: s.orders[2].steps = [{"p":b.pos+Vector2.LEFT*350,"face":null,"back":false}]
	var ctx := Sim.start_move(s)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	var m: Sim.Mover = ctx.by_id[1]
	if label=="short": m.budget = 0.35
	var t := Time.get_ticks_usec()
	Sim.step_move(ctx)
	var ms := (Time.get_ticks_usec()-t)/1000
	var r: Array = ctx.ranks.reports(s)
	ctx.ranks.participation.freeze(r,s.units,ctx.ranks.groups)
	var g: Dictionary = ctx.ranks.groups[1]
	var damage := [0.0,0.0,0.0,0.0]
	var direction := ""
	var integrity := 0
	var contacts := 0
	for e in r:
		if 1 not in [e.a,e.b]: continue
		contacts += 1
		integrity = e.contact[1].integrity
		direction = str(e.kind)
		for i in 2:
			var id: int = 1 if i==0 else e.a+e.b-1
			if not e.mutual and e.a!=id: continue
			var u: Dictionary = s.units[id]
			var v: Dictionary = s.units[e.a+e.b-id]
			var level := Defs.DMG_LEVELS[Defs.melee_suggestion(u,v,e.contact[id]).index]
			var d: Dictionary = root.get_node("Server").melee_damage(e,"a" if id==e.a else "b",u,v,level,{})
			damage[i*2] += d.org
			damage[i*2+1] += d.mor
	var kind := direction
	var source: int = r[0].a if contacts else 0
	var dwell := 0
	for frame in ctx.ranks.history:
		if frame.has(1) and 1 in frame[1].depths: dwell += 1
	var row := [label,rider,target,gap,facing,offset,risk,pattern,restriction,m.auto_state.has("evading"),m.auto_state.has("returning"),kind,g.get("in_contact",false),m.moved,m.budget,ms,m.pos.x/40,m.pos.y/40,ctx.by_id[2].rot,m.pos.distance_to(ctx.by_id[2].pos)/40,ctx.orders[1].get("h_status"),heading,source,m.auto_state.has("pass_target"),damage[0],damage[1],damage[2],damage[3],integrity,g.has("physical"),a.stamina-m.stam,g.momentum,dwell*Turn.DT]
	print("RETURN ",JSON.stringify(row))
	check(ctx.t<30 and not m.chasing and m.budget>=-0.001 and m.moved<=a.move+0.01 and r.size()<=1,"bounded")
	check(Turn.carry_order(ctx,m).get("harass")==[2],"persistent")

	if m.auto_state.has("returning"):
		check(m.auto_state.has("evading") and rider==LIGHT and not g.get("in_contact",false),"unsafe return")
	if label=="redirect" and gap==6.0 and offset==0.0 and heading==0.0:
		check(m.auto_state.has("returning") and source==1 and kind=="rear","missed exposed rear after redirected charge")
	if label=="advance" and gap==7.0 and offset==0.0:
		check(m.auto_state.has("returning") and source==1 and kind=="flank","missed passing flank")
	if label=="short":
		check(not m.auto_state.has("returning") and m.moved<=0.35*a.move+0.01,"unfunded turnback")
	if label=="rear_only":
		check(not m.auto_state.has("returning") or kind!="flank","ignored rear restriction")
	if rider=="Levy Footmen":
		check(a.shielded and a.branch=="infantry" and not g.get("in_contact",false),"infantry profile or escape")
		if label=="charge": check(m.auto_state.has("evading") and r.is_empty(),"failed to avoid spears")
		elif gap==2.5 and facing==0.0: check(contacts==1 and m.auto_state.has("pass_target"),"foot attack")
		elif facing==PI: check(contacts==0,"unnecessary spear contact")

func start():
	for roster in Armies.rosters().values(): sheets.merge(roster)
	for gap in [4.5,6.0,7.5,9.0]:
		for offset in [-2.0,0.0,2.0]:
			for heading in [0.0,PI/2]: trial("charge",LIGHT,PIKE,gap,PI,offset,2,0,0,heading)
	trial("short",LIGHT,"Levy Footmen",7.0,PI,0,1)
	trial("rear_only",LIGHT,"Levy Footmen",7.0,PI,0,1,0,2)
	for heading in [0.0,PI/2]:
		for gap in [4.0,6.0,8.0,10.0]:
			for offset in [-2.0,0.0,2.0]: trial("redirect",LIGHT,"Levy Footmen",gap,PI,offset,2,0,0,heading)
	for gap in [6.0,9.0]:
		for offset in [-2.0,0.0,2.0]: trial("charge",LIGHT,"Light Cavalry",gap,PI,offset,1)
	for label in ["charge","advance"]:
		for gap in [4.0,5.5,7.0,8.5]:
			for offset in [0.0,1.5,-2.5]:
				for risk in [1,2]:
					trial(label,LIGHT,"Levy Footmen",gap,PI,offset,risk)
	for gap in [4.5,6.0,7.5,9.0]:
		for offset in [0.0,-0.75,1.0,2.0]:
			trial("charge",LIGHT,"Levy Spearmen",gap,PI,offset,1)
	for gap in [2.5,3.5,5.0]:
		for rot in [0.0,PI/2,PI]:
			for risk in [1,2]:
				trial("hold","Levy Footmen","Levy Spearmen",gap,rot,0,risk)
		trial("charge","Levy Footmen","Levy Spearmen",gap,PI,0,1)
	print("RETURNS failures=",failures)
	quit(int(failures>0))
