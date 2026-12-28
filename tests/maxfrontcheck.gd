extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

var failures := 0

func check(ok: bool, label: String):
	print("PASS " if ok else "FAIL ",label)
	if not ok: failures += 1

func run_line(wide: bool, flank: bool, spread: bool, snap := false):
	var state := Defs.new_state()
	state.map.merge({"w":1600,"h":1200,"width_mu":80},true)
	var a := Defs.new_unit(1,"red",Vector2(400,500))
	var b := Defs.new_unit(2,"blue",Vector2(600,500))
	a.merge({"w":4.0,"d":4.0,"soldiers":36,"rank_depth":6,"speed":4.0,"move":26.0,"density":8,"mass":3,"rot":0.0,"max_frontage":spread,"snap":snap},true)
	b.merge({"w":8.0 if wide else 4.0,"d":4.0,"soldiers":72 if wide else 36,"speed":4.0,"move":26.0,"density":8,"mass":10,"rot":PI*0.5 if flank else PI},true)
	state.units = {1:a,2:b}
	state.orders = {1:{"steps":[],"charge":2}}
	var ctx := Sim.start_move(state)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var saved := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	var peak := 0
	var low := INF
	var high := -INF
	var rear := 0
	for frame in ctx.ranks.history:
		peak = maxi(peak,frame[1].depths.count(1))
		rear = maxi(rear,frame[2].counts[1]+frame[2].counts[2])
		for pt in frame[1].p:
			low = minf(low,pt.y)
			high = maxf(high,pt.y)
	print("wide ",wide," flank ",flank," spread ",spread," snap ",snap," peak ",peak," span ",high-low," other sides ",rear," final ",ctx.ranks.history[-1][1].depths.count(1)," tick ",ctx.tick)

	if spread:
		var history: Array = ctx.ranks.history.duplicate(true)
		Sim.rewind_to(ctx,saved,1.0)
		check(Sim.step_move(ctx).final==result.final and history==ctx.ranks.history,"replay preserves wing movement")
		check(a.w==4.0 and a.d==4.0 and a.rank_depth==6,"formation sheet remains unchanged")
	return {"peak":peak,"span":high-low,"side":rear}


func check_turn_limit():
	var st := Defs.new_state()
	for id in [1,2,3]:
		var u := Defs.new_unit(id,"red" if id==1 else "blue",Vector2(200*id,300))
		st.units[id] = u
		st.orders[id] = {"steps":[{"p":u.pos+Vector2(300,0),"face":null,"back":false}]}
	var ctx := Sim.start_move(st)
	var a: Sim.Mover = ctx.by_id[1]
	var b: Sim.Mover = ctx.by_id[2]
	var ordinary: Sim.Mover = ctx.by_id[3]
	a.charge = b.id
	b.charge = a.id
	a.chasing = true
	b.chasing = true
	var charge = preload("res://scripts/simulation/charge.gd")
	charge.limit_chases(ctx.movers)
	check(a.chasing and b.chasing,"ordinary movement still active")
	ordinary.budget = 0.0
	charge.limit_chases(ctx.movers)
	check(a.done and b.done and not a.chasing and not b.chasing,"no extra tick after last regular MU")
	a.done = false
	b.done = false
	a.chasing = true
	b.chasing = true
	a.charge = b.id
	b.charge = a.id
	a.budget = 0.0
	b.budget = 0.0
	ordinary.done = true
	ordinary.budget = 0.5
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx)
	check(a.done and b.done and a.moved==0 and b.moved==0 and ctx.tick<=Soldiers.DWELL,"idle units cannot prolong the turn")


func _init():
	check_turn_limit()
	for flank in [false,true]:
		var normal: Dictionary = run_line(true,flank,false)
		var broad: Dictionary = run_line(true,flank,true)
		check(broad.peak>normal.peak and broad.span>normal.span,"more direct fighters across a wider line")
	var compact: Dictionary = run_line(false,false,false)
	var wings: Dictionary = run_line(false,false,true)
	check(wings.side>compact.side,"reserves round both ends of a narrow front")
	var combined: Dictionary = run_line(true,true,true,true)
	check(combined.peak>0,"both player options can operate together")
	quit(int(failures>0))
