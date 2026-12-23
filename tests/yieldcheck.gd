extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
var fails := 0

func check(ok: bool, label: String):
	if not ok: fails += 1
	print("YIELD ", "ok " if ok else "FAIL ",label)

func unit(id: int, team: String, pos: Vector2) -> Dictionary:
	var u := Defs.new_unit(id,team,pos)
	u.merge(Soldiers.DEFAULTS)
	u.move = 25.0
	u.speed = 5.0
	u.density = 10
	return u

func scene() -> Dictionary:
	var st := Defs.new_state()
	st.map.merge({"w":1200.0,"h":900.0,"width_mu":60.0},true)
	st.units[1] = unit(1,"red",Vector2(200,450))
	st.units[2] = unit(2,"red",Vector2(400,450))
	st.orders[1] = {"steps":[{"p":Vector2(620,450),"face":null,"back":false}]}
	return st

func start(st: Dictionary) -> Sim.MoveCtx:
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	return ctx

func gap_test(reason: String):
	var st := scene()
	st.units[3] = unit(3,"blue",Vector2(520,450))
	st.units[2].pos = Vector2(480,450)
	st.orders[1] = {"steps":[],"charge":3}
	if reason=="march":
		st.units[2].rot = -PI/2
		st.orders[2] = {"steps":[{"p":Vector2(480,200),"face":null,"back":false}]}
	var ctx := start(st)
	var reserve: Sim.Mover = ctx.by_id[1]
	check(reserve.charge_goal.y!=450,"occupied front at start "+reason)
	Sim.step_move(ctx,false,0.3)
	var budget := reserve.budget
	if reason=="rout":
		st.units[2].morale = 0.0
		ctx.by_id[2].halted = true
	elif reason=="annihilation":
		ctx.movers.erase(ctx.by_id[2])
		ctx.by_id.erase(2)
		st.units.erase(2)
	Sim.step_move(ctx,false,1.0)
	# The departing unit can push the defender. Compare to its current center,
	# allowing movement between the six-tick refreshes.
	check(reserve.frontage.is_empty() and reserve.charge_goal.distance_to(ctx.by_id[3].pos)<ctx.wd.ppm*0.5 and reserve.budget<=budget,"retarget open center with remaining movement "+reason)
	Sim.step_move(ctx)
	check(ctx.ranks.reports(st).any(func(e):return e.a==1 and e.b==3 or e.b==1 and e.a==3),"reserve reaches contact "+reason)

func _init():
	var st := scene()
	var ctx := start(st)
	var blocked := Sim.step_move(ctx)
	check(blocked.final[1].pos.x<400,"ordinary allied ranks still block")
	st.units[2].team = "purple"
	st.allies = [["red","purple"]]
	st.units[2].yield_allies = true
	st.units[1].avoid_friendly = true
	ctx = start(st)
	var saved := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	check(result.final[1].pos.x>600,"allied formation lets a march through")
	check(ctx.ranks.history.any(func(frame):return frame[1].loose and frame[2].loose),"both formations break ranks")
	check(ctx.ranks.history.any(func(frame):return frame[2].p[0].distance_to(ctx.ranks.history[0][2].p[0])>10),"soldiers physically move aside")
	var clear := true
	for frame in ctx.ranks.history:
		var distance: float = frame[1].r+frame[2].r-0.01
		for a: Vector2 in frame[1].p:
			for b: Vector2 in frame[2].p:
				if a.distance_squared_to(b)<distance*distance: clear = false
	check(clear,"no soldier overlap during passage")
	check(not ctx.ranks.groups[1].loose and not ctx.ranks.groups[2].loose,"ranks close afterwards")
	check(result.final[2].pos.distance_to(st.units[2].pos)<2,"stationary unit returns")
	var combat := scene()
	combat.units[2].yield_allies = true
	combat.units[3] = unit(3,"blue",Vector2(445,450))
	var clash := start(combat)
	Sim.step_move(clash)
	check(clash.ranks.reports(combat).any(func(e):return e.rank_note.contains("Red 1 caught out of ranks")),"melee during passage applies broken-rank exposure")
	Sim.rewind_to(ctx,saved,2.0)
	check(Sim.step_move(ctx).final==result.final,"rewind passage")
	var head_on := scene()
	head_on.units[2].yield_allies = true
	head_on.units[2].rot = PI
	head_on.orders[2] = {"steps":[{"p":Vector2(100,450),"face":null,"back":false}]}
	var passing := start(head_on)
	var passed := Sim.step_move(passing)
	check(passed.final[1].pos.x>580 and passed.final[2].pos.x<150,"opposing friendly marches pass")
	head_on.units[1].yield_allies = true
	var both := start(head_on)
	var crossed := Sim.step_move(both)
	check(crossed.final[1].pos.x>580 and crossed.final[2].pos.x<150,"both checked opposing marches pass")
	var together := scene()
	together.units[2].yield_allies = true
	together.units[2].pos = Vector2(200,515)
	together.orders[2] = {"steps":[{"p":Vector2(620,515),"face":null,"back":false}]}
	var parallel := start(together)
	Sim.step_move(parallel)
	check(not parallel.ranks.history.any(func(frame):return frame[1].loose or frame[2].loose),"parallel march stays formed")
	st = scene()
	st.units[2].team = "blue"
	st.units[2].yield_allies = true
	ctx = start(st)
	Sim.step_move(ctx)
	check(not ctx.ranks.history.any(func(frame): return frame[1].loose or frame[2].loose),"enemies cannot request passage")
	check(not ctx.ranks.reports(st).is_empty(),"enemy still fights")
	for reason in ["rout","annihilation","march"]: gap_test(reason)
	print("YIELD failures ",fails)
	quit(int(fails>0))
