extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
var failed := false

func verify(ok: bool, description: String):
	print("Ranks ", "ok " if ok else "FAIL ",description)
	if not ok: failed = true

func place(st: Dictionary, team: String, point: Vector2, rot: float) -> Dictionary:
	var u := Defs.new_unit(st.next_id,team,point)
	st.next_id += 1
	u.merge({"density":10,"w":3.0,"d":3.0,"rot":rot,"soldiers":9},true)
	st.units[u.id] = u
	return u

func solve(st: Dictionary):
	var ctx := Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx,true)
	return ctx

func check_visibility():
	var state := Defs.new_state()
	state.map.spot_mu = 5
	place(state,"red",Vector2(500,500),0)
	place(state,"blue",Vector2(560,500),PI)
	place(state,"blue",Vector2(1800,400),PI)
	state.engagements = [{"a":1,"b":2,"ranks":{1:[1],2:[2],3:[3]},"rank_note":"Contact\nHidden supporter"}]
	state.log = ["Public","Hidden supporter"]
	var view := preload("res://scripts/server/state_sync.gd").state_for(state,[{},{"units":[1,2,3]}],"red")
	verify(view.units.size()==2 and view.engagements.size()==1,"Visible combatants")
	var shown: Dictionary = view.engagements[0]
	verify(not shown.ranks.has(3) and shown.rank_note=="Contact" and view.log==["Public"],"Hide supporting formation")
	verify(state.engagements[0].ranks.has(3),"Filtering preserves original report")

func check_legacy():
	var manager = preload("res://scripts/server/scenario_manager.gd")
	var state := Defs.new_state()
	place(state,"red",Vector2(500,500),0)
	place(state,"red",Vector2(500,560),0)
	state.welds = [[1,2]]
	state.groups = [[1,2]]
	var loaded: Dictionary = manager.upgrade(state)
	verify(loaded.welds.is_empty() and loaded.groups==[[1,2]],"Retire welds without losing groups")
	var sample := FileAccess.get_file_as_bytes("res://block move units.bmsave")
	if not sample.is_empty():
		var decoded: Dictionary = manager.decode(sample)
		var legacy: Dictionary = manager.upgrade(decoded.scenario.state)
		for u: Dictionary in legacy.units.values():
			u.merge(Ranks.DEFAULTS)
		var ctx = solve(legacy)
		verify(ctx.ranks.groups.size()==legacy.units.size() and not legacy.units.is_empty(),"Original BlockMove scenario")

func check_runs():
	var st := Defs.new_state()
	var red := place(st,"red",Vector2(500,500),0)
	red.morale = 0
	red.move = 7
	red.speed = 5
	red.turn_speed = 0
	place(st,"blue",Vector2(850,500),PI)
	var flight = solve(st)
	var frames: Array = flight.ranks.history
	var first: Dictionary = frames[0][1]
	var last: Dictionary = frames[-1][1]
	verify(frames[1][1].p[0].x<first.p[0].x and last.loose,"Rout runs immediately without wheeling")
	verify((last.p[0]-first.p[0]).distance_to(last.p[1]-first.p[1])>2,"Rout disperses soldiers")

	for obstacle in ["clear","terrain","friend","enemy","yield"]:
		st = Defs.new_state()
		red = place(st,"red",Vector2(300,500),PI)
		red.move = 40
		red.speed = 8
		red.turn_speed = 0
		red.avoid_impassable = false
		red.avoid_friendly = false
		red.avoid_enemy = false
		var goal := Vector2(780,500)
		st.orders[1] = {"steps":[{"p":Vector2(300,900),"back":false,"face":null},
			{"p":goal,"face":0.0,"back":false,"rush":true,"reform":3}]}
		if obstacle=="terrain":
			st.zones.append(Defs.new_zone(1,"impassable",PackedVector2Array([Vector2(500,420),Vector2(580,420),Vector2(580,580),Vector2(500,580)])))
		elif obstacle!="clear":
			var other := place(st,"blue" if obstacle=="enemy" else "red",Vector2(540,500),0)
			other.yield_allies = obstacle=="yield"
		var ctx = solve(st)
		var m = ctx.by_id[1]
		var end: Dictionary = ctx.ranks.history[-1][1]
		print(obstacle," ",m.pos," loose ",end.loose," ticks ",ctx.tick)
		if obstacle in ["friend","enemy"]:
			var avoided := true
			for frame in ctx.ranks.history:
				for at in frame[1].p:
					if Rect2(510,470,60,60).grow(frame[1].r-0.01).has_point(at): avoided = false
			verify(avoided,"Each soldier avoids "+obstacle)
		verify(m.steps.size()==1 and m.detoured==(obstacle in ["friend","enemy","terrain"]),"Direct rush path "+obstacle)
		verify(m.pos.distance_to(goal)<1 and not end.loose and is_zero_approx(m.rot),"Rush reforms "+obstacle)
		if obstacle=="terrain":
			var clear := true
			for frame in ctx.ranks.history:
				for at in frame[1].p:
					if Rect2(500,420,80,160).grow(frame[1].r-0.01).has_point(at): clear = false
			verify(clear,"Each runner clears impassable terrain")

	# A rush leg stored without a facing (an order saved before the drag set
	# one) still scatters and rallies without changing the heading.
	st = Defs.new_state()
	red = place(st,"red",Vector2(300,500),0.5)
	red.move = 40
	red.speed = 8
	st.orders[1] = {"steps":[{"p":Vector2(780,500),"back":false,"face":null,"rush":true,"reform":3}]}
	var plain = solve(st)
	var loose_seen := false
	for frame in plain.ranks.history:
		if frame[1].get("loose",false): loose_seen = true
	verify(loose_seen and not plain.ranks.history[-1][1].loose,"Faceless rush scatters and rallies")
	verify(plain.by_id[1].pos.distance_to(Vector2(780,500))<1 and absf(plain.by_id[1].rot-0.5)<1e-6,"Faceless rush keeps heading")

func check_diagonal_reply():
	var st := Defs.new_state()
	var direction := Vector2.RIGHT.rotated(deg_to_rad(-55))
	var red := place(st,"red",Vector2(600,445)-direction*160,direction.angle())
	var blue := place(st,"blue",Vector2(600,500),PI)
	for u in [red,blue]:
		u.merge(Ranks.DEFAULTS)
		u.merge({"move":10.0,"speed":6.0,"soldiers":24,"w":4.0,"d":2.0,"density":3},true)
	st.orders[red.id] = {"steps":[{"p":red.pos+direction*200,"back":false,"face":null}]}
	var run = solve(st).ranks
	var fights: Array = run.reports(st)
	verify(fights.size()==1 and fights[0].b==red.id and fights[0].mutual and fights[0].get("front_reply",false),
		"diagonal march opens on the side then establishes a fighting front")


func _init():
	check_diagonal_reply()
	check_runs()
	check_legacy()
	check_visibility()
	var st := Defs.new_state()
	var red := place(st,"red",Vector2(500,500),0)
	place(st,"blue",Vector2(560,500),PI)
	place(st,"blue",Vector2(500,440),PI/2)
	place(st,"blue",Vector2(500,560),-PI/2)
	place(st,"blue",Vector2(440,500),0)
	var ctx = solve(st)
	var run = ctx.ranks
	var tally = run.history.back()[red.id].counts
	print("Facing sample ",tally)
	verify(run.fights.size()==4,"Four opposing formations recorded")
	verify(tally.min()>=1 and tally.reduce(func(x,y): return x+y)==9,"Surrounded center supports only once")
	verify(run.history.back()[red.id].depths.count(1)==8,"Eight direct fighters")
	red.fighting_ranks = 1
	verify(solve(st).ranks.history.back()[red.id].depths.count(0)==1,"One fighting rank excludes center")
	verify(run.history[5][red.id].counts==[0,0,0,0],"Exclude brushes")
	st.allies = [["red","blue"]]
	verify(solve(st).ranks.fights.is_empty(),"Exclude allies")
	st = Defs.new_state()
	red = place(st,"red",Vector2(500,500),0)
	var enemy := place(st,"blue",Vector2(560,500),PI)
	enemy.fighting_ranks = 1
	st.orders[red.id] = {"steps":[{"p":red.pos,"face":null,"back":false,"brace_order":true}]}
	run = solve(st).ranks
	st.orders.clear()
	var idle: Dictionary = run.reports(st)[0].contact
	verify(idle[red.id].brace_ready and not idle[red.id].braced,"stationary file ready without a push")
	verify(run.history.back()[red.id].counts==[6,0,0,0],"Default two ranks")
	verify(run.history.back()[enemy.id].counts==[3,0,0,0],"Independent allowance")
	verify(run.reports(st)[0].ranks[red.id]==[6,0,0,0],"GM includes support")
	# Reproduce a diagonal approach with an initial side contact. Only the
	# contact tallies are known from the screenshot, not the original orders.
	var encounter: Dictionary = run.fights.values()[0]
	encounter.opening = {red.id:[0,0,1,0],enemy.id:[1,0,0,0]}
	encounter.rows = {red.id:[8,0,3,0],enemy.id:[3,0,3,0]}
	var ruling: Dictionary = run.reports(st)[0]
	verify(ruling.mutual and ruling.kind=="front" and ruling.front_reply and ruling.b==red.id,"8 front vs 3 side lets red reply")
	encounter.opening = {red.id:[1,0,0,0],enemy.id:[0,1,0,0]}
	ruling = run.reports(st)[0]
	verify(ruling.mutual and ruling.front_reply and ruling.b==enemy.id,"3 front vs 3 side lets blue reply")
	encounter.rows[enemy.id] = [1,2,1,0]
	ruling = run.reports(st)[0]
	verify(not ruling.mutual and ruling.kind=="flank" and ruling.a==red.id,"minor front contact preserves flank")
	encounter.opening[enemy.id] = [0,0,0,1]
	encounter.rows[enemy.id] = [0,0,0,4]
	ruling = run.reports(st)[0]
	verify(not ruling.mutual and ruling.kind=="rear","rear remains one-sided")
	red.fighting_ranks = 3
	verify(solve(st).ranks.history.back()[red.id].counts==[9,0,0,0],"Three ranks through two friendly links")
	red.rot = PI/2
	verify(solve(st).ranks.history.back()[red.id].counts==[0,9,0,0],"Support inherits flank")
	st = Defs.new_state()
	st.allies = [["red","green"]]
	for spec in [["blue",520],["red",500],["green",480],["green",460]]:
		var soldier := place(st,spec[0],Vector2(spec[1],500),PI if spec[0]=="blue" else 0)
		soldier.merge({"soldiers":1,"w":1.0,"d":1.0},true)
	run = solve(st).ranks
	verify(run.history.back()[3].depths[0]==2 and run.history.back()[4].depths[0]==0,"Allied formation respects rank limit")
	verify(run.fights.size()==1 and run.reports(st)[0].ranks[3][0]==1,"Support avoids duplicate melee")
	st.units[3].pos.x = 475
	verify(solve(st).ranks.history.back()[3].depths[0]==0,"Gap breaks support")
	st = Defs.new_state()
	red = place(st,"red",Vector2(500,500),0)
	red.soldiers = 60
	red.speed = 5
	st.orders[red.id] = {"steps":[{"p":Vector2(1000,500),"face":null,"back":false}],"fire":{"mode":"none"}}
	ctx = solve(st)
	var actual: Vector2 = ctx.by_id[red.id].pos
	print("Open march ",actual)
	verify(actual.distance_to(Vector2(640,500))<0.3,"Unblocked march spends original 7 MU")
	var zone := Defs.new_zone(1,"impassable",PackedVector2Array([Vector2(610,0),Vector2(650,0),Vector2(650,1400),Vector2(610,1400)]))
	st.zones.append(zone)
	red.avoid_impassable = false
	ctx = solve(st)
	var blocked := true
	var high := 0.0
	for frame in ctx.ranks.history:
		for at in frame[red.id].p:
			high=maxf(high,at.x+frame[red.id].r)
			if at.x+frame[red.id].r>610.01: blocked = false
	print("furthest ",high)
	verify(blocked,"No crossing impassable strip")
	quit(1 if failed else 0)
