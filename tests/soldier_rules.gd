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

func _init():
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
	run = solve(st).ranks
	verify(run.history.back()[red.id].counts==[6,0,0,0],"Default two ranks")
	verify(run.history.back()[enemy.id].counts==[3,0,0,0],"Independent allowance")
	verify(run.reports(st)[0].ranks[red.id]==[6,0,0,0],"GM includes support")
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
