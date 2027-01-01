extends SceneTree

const Defs = preload("../scripts/defs.gd")
const Sim = preload("../scripts/sim.gd")
const Ranks = preload("../scripts/simulation/soldiers.gd")
const Profile = preload("../scripts/core/unit_profile.gd")
const Armies = preload("../scripts/core/playtest_armies.gd")
const Turn = Sim.TurnResolution
const BOW := "Ordonnance Archers"
const LIGHT := "Coustilliers"
const PIKE := "Guild Pikemen"
var sheets := preload("../scripts/core/generic_units.gd").roster()
var failures := 0

func _initialize():
	start.call_deferred()

func unit(id: int,label: String,x: float,y: float,rot: float) -> Dictionary:
	var u := Defs.new_unit(id,"red" if id in [1,4] else "blue",Vector2(x,y)*40)
	u.merge(Ranks.DEFAULTS)
	assert(Profile.apply(u,sheets[label]))
	u.rot = rot
	return u

func check(ok: bool,label: String):
	if not ok:
		push_error(label)
		failures += 1

func battle(label: String,pattern := 0,target := BOW,rot := 0.0,attacker := LIGHT,risk := 1,changes := {},enemy := {},gap := 5.0) -> Dictionary:
	var s := Defs.new_state()
	s.map.merge({"w":2400,"h":1600,"width_mu":60.0},true)
	var a := unit(1,attacker,20,20,0)
	var b := unit(2,target,20+gap,20,rot)
	a.merge(changes,true)
	b.merge(enemy,true)
	s.units = {1:a,2:b}
	s.orders = {1:{"steps":[],"harass":[2],"h_pattern":pattern,"h_risk":risk},2:{"steps":[]}}
	var ordinary := label.get_slice("-",0) in ["charge","chase"]
	if ordinary: s.orders[1] = {"steps":[],"charge":2,"chase":label.begins_with("chase")}
	if label=="brace": s.orders[2].steps = [{"p":b.pos,"face":null,"back":false,"brace_order":true}]
	if label=="reserves" or label=="blocked":
		s.units[3] = unit(3,"Ducal Lances",27,22 if label=="reserves" else 20,-PI/2)
		s.orders[3] = {"steps":[{"p":Vector2(1000,600),"face":null,"back":false}]}
	if label=="pair" or label=="engaged":
		s.units[4] = unit(4,LIGHT if label=="pair" else PIKE,20 if label=="pair" else 25,23,0 if label=="pair" else -PI/2)
		s.orders[4] = {"steps":[],"harass":[2]} if label=="pair" else {"steps":[],"charge":2}
	if label=="moving" or label=="turn":
		s.orders[2].steps = [{"p":b.pos if label=="turn" else b.pos+Vector2.DOWN*180,"face":PI if label=="turn" else null,"back":false}]
	if label=="rear" or label=="turn": s.orders[1].h_direction = 2
	if label=="edge": a.pos.y = 35; b.pos.y = 35
	if label=="once": s.orders[1].h_once = 1
	if label=="narrow":
		for y in [700,890]:
			s.zones.append(Defs.new_zone(y,"impassable",PackedVector2Array([Vector2(900,y),Vector2(1200,y),Vector2(1200,y+10),Vector2(900,y+10)])))
	if label=="miss":
		b.rot = -PI/2
		s.orders[2].steps = [{"p":b.pos+Vector2.UP*180,"face":null,"back":false}]
	var ctx := Sim.start_move(s)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	var m: Sim.Mover = ctx.by_id[1]
	if label=="short": m.budget = 0.1
	if label=="pair":
		Turn.Harass.update(ctx,false)
		var other: Dictionary = ctx.by_id[4].auto_state
		check(not other.has("goal") or other.goal!=m.auto_state.get("goal"),"identical lanes")
	var before := Time.get_ticks_usec()
	Sim.step_move(ctx)
	var elapsed := Time.get_ticks_usec()-before
	var reports: Array = ctx.ranks.reports(s)
	ctx.ranks.participation.freeze(reports,s.units,ctx.ranks.groups)
	var g: Dictionary = ctx.ranks.groups[1]
	var damage := [0.0,0.0,0.0,0.0]
	var direction := ""
	var integrity := 0
	var contacts := 0
	for e in reports:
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
	var carried := Turn.carry_order(ctx,m)
	var mem := m.auto_state
	var touching: bool = g.get("in_contact",false)
	var dwell := 0
	var trapped := 0
	for frame in ctx.ranks.history:
		if frame.has(1) and 1 in frame[1].depths:
			dwell += 1
			trapped += 1
		else: trapped = 0
	print("ROW ",[label,mem.get("pattern",0),mem.has("pass_target"),contacts,touching,damage,integrity,g.has("physical"),a.stamina-m.stam,g.momentum,direction,ctx.tick,elapsed,carried.get("h_status",""),m.pos/40,dwell*Turn.DT,mem.get("abandoned",0),mem.get("goal",m.pos).distance_to(m.pos)/40,trapped*Turn.DT])
	check(ctx.t<100 and (ordinary or not m.chasing),label+" finite")
	if not ordinary:
		check(carried.steps.is_empty() and m.charge<0,label+" leaked route")
		check(m.moved<=a.move+0.1,label+" allowance")
	if label in ["short","brace","square","rear"]: check(not mem.has("pass_target"),label+" unsafe")
	if label=="once": check(not carried.has("harass"),"one pass")
	if label=="auto": check(not touching and contacts==1 and mem.pattern==1,"balanced exposed target")
	if label in ["reserves","narrow","blocked"]: check(not mem.has("pass_target"),"unsafe "+label)
	if label=="strike": check(direction=="flank","genuine flank")
	if label=="glance": check(direction=="rear" and not touching,"rear escape")
	if label=="failed": check(contacts==1 and touching,"failed penetration must remain in ordinary melee")
	if label=="turn": check(not mem.has("pass_target") and mem.abandoned>0,"turn reassessment")
	if label=="heavy": check(direction=="front","front entry incorrectly credited")
	if label=="glance": check(contacts==1,"expected ordinary glancing melee")
	if label=="miss": check(mem.has("pass_target") and contacts==0 and damage==[0.0,0.0,0.0,0.0],"artificial contact")
	return carried

func persistence():
	var s := Defs.new_state()
	s.map.merge({"w":2400,"h":1600,"width_mu":60.0},true)
	s.units = {1:unit(1,LIGHT,20,20,0),2:unit(2,BOW,25,20,0)}
	s.orders = {1:{"steps":[],"harass_any":true,"h_pattern":1,"fire":{"mode":"none"}},2:{"steps":[],"fire":{"mode":"none"}}}
	var job = preload("../scripts/server/move_job.gd")
	var saves = preload("../scripts/server/scenario_manager.gd")
	var buf := StreamPeerBuffer.new()
	buf.put_var({"magic":"BlockMove","state":s})
	var loaded: Dictionary = saves.decode(buf.data_array)
	check(loaded.has("scenario") and saves.upgrade(loaded.scenario.state).orders[1]==s.orders[1],"save")
	var manual := s.duplicate(true)
	manual.orders[1].steps = [{"p":Vector2(800,1550),"face":null,"back":false}]
	var hand: Sim.MoveCtx = job.start(manual,{})
	Sim.step_move(hand)
	check(hand.by_id[1].pos.y>1200 and hand.by_id[1].auto_state.is_empty(),"manual priority")
	var preview := Turn.Skirmish.preview(Sim.make_world(s),1,s.orders[1],1.0,Turn.Harass.update)
	check(preview.has("contact") and preview.p!=preview.contact,"route hint")
	var hidden := s.duplicate(true)
	hidden.map.spot_mu = 0.5
	check(Turn.Skirmish.preview(Sim.make_world(hidden),1,hidden.orders[1],1.0,Turn.Harass.update).is_empty(),"hidden preview")
	var ctx: Sim.MoveCtx = job.start(hidden,{})
	Sim.step_move(ctx)
	check(ctx.by_id[1].moved==0,"fog")
	var delayed := s.duplicate(true)
	delayed.orders[1].merge({"received":{"steps":[],"fire":{"mode":"none"}},"delay":0.5,"courier_mu":5})
	ctx = job.start(delayed,{})
	Sim.step_move(ctx,false,0.4)
	check(ctx.by_id[1].moved==0,"delay")
	Sim.step_move(ctx)
	check(ctx.by_id[1].moved>0,"delivery")
	var positions := {}
	for turn in 4:
		ctx = job.start(s,positions)
		var saved := Turn.checkpoint(ctx)
		Sim.step_move(ctx)
		var end: Vector2 = ctx.by_id[1].pos
		if turn==0:
			Turn.rewind_to(ctx,saved,0.2)
			Sim.step_move(ctx)
			check(ctx.by_id[1].pos.is_equal_approx(end),"rewind")
		positions = ctx.ranks.positions(ctx)
		for m in ctx.movers:
			s.orders[m.id] = Turn.carry_order(ctx,m)
			s.units[m.id].pos = m.pos
			s.units[m.id].rot = m.rot
			s.units[m.id].momentum = ctx.ranks.groups[m.id].momentum
		check(s.orders[1].has("harass_any") and s.orders[1].steps.is_empty(),"repeat")
		print("REPEAT ",turn," ",s.orders[1].get("h_status")," contacts ",ctx.ranks.fights.size()," ",end/40)

func benchmark():
	var s := Defs.new_state()
	s.map.merge({"w":5000,"h":3600,"width_mu":125.0},true)
	for i in 12:
		var x := 15.0+26.0*(i%4)
		var y := 15.0+26.0*(i/4)
		s.units[i*2+1] = unit(i*2+1,LIGHT,x,y,0)
		s.units[i*2+2] = unit(i*2+2,BOW,x+5,y,0)
		s.orders[i*2+1] = {"steps":[],"harass_any":true}
		s.orders[i*2+2] = {"steps":[]}
	# Alternate attacker IDs also need their correct side.
	for id in s.units: s.units[id].team = "red" if id%2 else "blue"
	for mode in ["idle","harass"]:
		var state := s.duplicate(true)
		if mode=="idle":
			for plan in state.orders.values(): plan.erase("harass_any")
		var ctx := Sim.start_move(state)
		ctx.ranks = Ranks.new()
		ctx.ranks.setup(ctx)
		var before := Time.get_ticks_usec()
		Sim.step_move(ctx)
		print("BENCH ",mode," us=",Time.get_ticks_usec()-before," ticks=",ctx.tick," fights=",ctx.ranks.fights.size())
		check(ctx.t<100,"bounded")

func start():
	for roster in Armies.rosters().values(): sheets.merge(roster)
	persistence()
	for name in ["auto","charge","chase","short","once","reserves","blocked","pair","edge"]: battle(name)
	battle("glance",1)
	battle("miss",1,BOW,0,LIGHT,1,{},{},3.5)
	battle("narrow",1)
	battle("failed",3)
	battle("light rear",1,BOW,0,"Light Cavalry")
	for depth in [2,4,6]:
		for density in [3,7]:
			battle("depth%d-density%d"%[depth,density],0,PIKE,PI/2,LIGHT,2,{},{"rank_depth":depth,"density":density})
	battle("strike",2,BOW,PI/2)
	battle("heavy",3,BOW,PI,"Ducal Lances")
	for order in ["charge","chase"]:
		battle(order+"-crossbow",0,"Guild Crossbowmen")
		battle(order+"-guns",0,"Ducal Handgunners")
		battle(order+"-deep",0,"Gewalthut Pikes",PI,"Light Cavalry")
	battle("crossbow",0,"Guild Crossbowmen")
	battle("guns",0,"Ducal Handgunners")
	battle("brace",0,PIKE,PI)
	battle("square",0,PIKE,PI,LIGHT,1,{},{"formation":"square"})
	battle("rear",2,PIKE,PI)
	battle("engaged",2,PIKE,PI/2)
	battle("deep",0,"Gewalthut Pikes",PI,"Light Cavalry")
	battle("broken",0,"Goedendag Militia",0,LIGHT,1,{},{"org":1.0})
	battle("scattered",0,"Goedendag Militia",0,LIGHT,1,{},{"density":1})
	battle("rout",0,BOW,0,LIGHT,1,{},{"morale":0.0})
	battle("turn",2,BOW,0,LIGHT,1,{},{},9)
	battle("moving",1,BOW,PI/2)
	for speed in [6.0,9.0]:
		for mass in [4.0,5.5]:
			battle("speed%d-mass%.1f"%[speed,mass],0,BOW,0,LIGHT,1,{"mass":mass,"speed":speed})
	for risk in 4:
		for cohesion in [2,3,4]:
			battle("risk%d-coh%d"%[risk,cohesion],0,PIKE,PI/2,LIGHT,risk,{"cohesion":cohesion})
	benchmark()
	print("HARASS failures=",failures)
	quit(int(failures>0))
