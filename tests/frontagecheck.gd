extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
var fails := 0

func check(ok: bool, label: String):
	if not ok: fails += 1
	print("FRONTAGE ", "ok " if ok else "FAIL ",label)

func _init():
	# At ordinary loose spacing the centre gives way. Also exercise a
	# packed centre so the original two-flank contract stays covered.
	trial(false)
	trial(true)
	print("FRONTAGE failures ",fails)
	quit(int(fails>0))

func trial(packed: bool):
	var st := Defs.new_state()
	st.map.merge({"w":1200.0,"h":900.0,"width_mu":60.0},true)
	for id in [3,2,1,4]:
		var u := Defs.new_unit(id,"blue" if id==4 else "red",Vector2(300,450+(id-2)*85))
		u.merge(Soldiers.DEFAULTS)
		u.move = 30.0
		u.speed = 6.0
		st.units[id] = u
		if id!=4: st.orders[id] = {"steps":[],"charge":4}
	st.units[4].pos = Vector2(620,450)
	if packed: st.units[4].density = 10
	st.orders[4] = {"steps":[{"p":st.units[4].pos,"face":null,"back":false,"brace_order":true}]}
	var ctx := Sim.start_move(st)
	var goals := []
	for id in [1,2,3]:
		var m: Sim.Mover = ctx.by_id[id]
		var preview := Charge.preview(ctx.wd,m,4,st.units)
		check(not preview.is_empty() and preview==m.steps and not m.charge_goal in goals,"distinct preview %d"%id)
		goals.append(m.charge_goal)
	check(goals[0].y<450 and goals[1].x<620 and goals[2].y>450,"upper and lower wings flank")
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var saved := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	var fights: Array = ctx.ranks.reports(st)
	check(fights.size()==3,"three sustained contacts")
	if packed:
		check(fights.filter(func(e):return e.kind=="flank").size()==2,"two actual flank fights")
	else:
		check(fights.filter(func(e):return e.kind=="flank").size()==1 and fights.filter(func(e):return e.kind=="front").size()==2,"loose centre exposes one flank and two mutual fights")
	check(result.final[1].pos.y<result.final[4].pos.y and result.final[3].pos.y>result.final[4].pos.y,"actual envelopment")
	Sim.rewind_to(ctx,saved,0.5)
	check(Sim.step_move(ctx).final==result.final,"rewind deterministic")
	var column := st.duplicate(true)
	for id in [1,2,3]:
		column.units[id].pos = Vector2(190+id*65,450)
	var stacked := Sim.start_move(column)
	stacked.ranks = Soldiers.new()
	stacked.ranks.setup(stacked)
	Sim.step_move(stacked)
	var column_fights: Array = stacked.ranks.reports(column)
	if packed:
		check(column_fights.size()==3 and column_fights.filter(func(e): return e.kind=="flank").size()==2,"column opens onto both flanks")
		return
	check(column_fights.size()==3 and column_fights.filter(func(e): return e.kind=="rear").size()==1 and column_fights.filter(func(e):return e.kind=="front").size()==2,"column reaches the rear of a loose centre")
	st.units[4].w = 12.0
	ctx = Sim.start_move(st)
	check(ctx.by_id[1].charge_goal.y<ctx.by_id[2].charge_goal.y and ctx.by_id[2].charge_goal.y<ctx.by_id[3].charge_goal.y and ctx.by_id[1].charge_goal.x==ctx.by_id[3].charge_goal.x,"wide target shares frontage")
	var solo := st.duplicate(true)
	solo.orders.erase(2)
	solo.orders.erase(3)
	var nearest: Vector2 = Sim.start_move(solo).by_id[1].charge_goal
	check(is_equal_approx(nearest.y,solo.units[1].pos.y),"single charger aims at nearby file")
	var turning := Sim.start_move(st)
	turning.by_id[4].rot += PI/2
	var wing: Sim.Mover = turning.by_id[1]
	var last := wing.charge_goal
	Charge.refresh(turning,wing)
	check(wing.charge_goal.is_equal_approx(st.units[4].pos+(last-st.units[4].pos).rotated(PI/2)),"frontage follows defender rotation")
	turning.wd.spot_mu = 0.1
	last = wing.charge_goal
	turning.by_id[4].pos += Vector2(50,90)
	Charge.refresh(turning,wing)
	check(wing.charge_goal==last,"concealed target freezes last visible approach")
	st.units[4].w = 3.0
	st.orders.erase(2)
	st.units[2].pos = Vector2(580,450)
	ctx = Sim.start_move(st)
	check(ctx.by_id[1].charge_goal.y<450 and ctx.by_id[3].charge_goal.y>450,"occupied front")
	var wave := column.duplicate(true)
	for id in [5,6]:
		wave.units[id] = wave.units[1].duplicate()
		wave.units[id].id = id
		wave.units[id].pos = Vector2(100,450+(id-5)*85)
		wave.orders[id] = {"steps":[],"charge":4}
	var live := Sim.start_move(wave)
	live.ranks = Soldiers.new()
	live.ranks.setup(live)
	var reserve: Sim.Mover = live.movers.filter(func(m):return m.frontage.has("waiting"))[0]
	var lost: Sim.Mover = live.by_id[3]
	lost.u.morale = 0.0
	lost.halted = true
	lost.done = true
	Sim.step_move(live,false,0.2)
	check(not reserve.frontage.has("waiting") and not reserve.done,"waiting charger takes freed reservation")
