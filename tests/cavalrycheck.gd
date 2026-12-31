extends SceneTree
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Generic = preload("res://scripts/core/generic_units.gd")

func clash(mass: float, acceleration: float, moving: bool, offset := 0.0, standard := false, braced := false):
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":100},true)
	var b := Defs.new_unit(1,"red",Vector2(800,600))
	var a := Defs.new_unit(2,"blue",Vector2(1010,600+offset))
	var roster := Generic.roster()
	b.merge(roster["Levy Spearmen"],true)
	a.merge(roster["Heavy Cavalry"],true)
	b.merge({"rot":0.0,"soldiers":48,"rank_depth":6,"mass":6.0,"acceleration":0.4,"w":1.2,"d":0.9},true)
	a.merge({"rot":PI,"soldiers":30,"rank_depth":9,"mass":mass,"density":10,"acceleration":acceleration,"formation":"wedge","w":0.9,"d":1.2},true)
	if standard:
		b.merge({"soldiers":30,"rank_depth":0,"w":1.0,"d":0.7},true)
		a.merge({"rank_depth":0,"w":0.8,"d":0.5},true)
	st.units = {1:b,2:a}
	st.orders[2] = {"steps":[{"p":Vector2(730,600+offset),"face":null,"back":false}]}
	if moving: st.orders[1] = {"steps":[{"p":Vector2(842,600),"face":null,"back":false}]}
	# Exercise the same reinforced line both at rest and after a 2.1 MU approach.
	if braced:
		var brace := {"p":Vector2(842,600) if moving else b.pos,"face":null,"back":false,"brace_order":true}
		if moving: st.orders[1].steps.append(brace)
		else: st.orders[1] = {"steps":[brace]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var saved := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	var f: Dictionary = ctx.ranks.fights.get("1:2",{})
	var gap: float = (result.final[1].pos.x-result.final[2].pos.x)/20
	print("mass ",mass," acc ",acceleration," moving ",moving," off ",offset," through ",f.get("through",false)," gap ",snappedf(gap,0.01)," advance ",snappedf((1010-result.final[2].pos.x)/20,0.01)," r ",ctx.ranks.groups[2].r)
	for frame in ctx.ranks.history:
		for rider in frame[2].p:
			for spear in frame[1].p:
				if rider.distance_to(spear)<frame[2].r+frame[1].r-0.001:
					push_error("Cavalry and spear collision circles overlap")
					failures += 1
					return false
	if moving and mass==12 and acceleration==1 and offset==0 and not standard:
		var history: Array = ctx.ranks.history.duplicate(true)
		Sim.rewind_to(ctx,saved,0.9)
		if Sim.step_move(ctx).final!=result.final or ctx.ranks.history!=history:
			push_error("Breakthrough replay diverged")
			failures += 1
	# The report remembers a crossing even if the two units close again.
	# Check final clearance against the deployed depths, including density.
	return f.get("through",false) and gap>0.5*(ctx.by_id[1].d+ctx.by_id[2].d)/ctx.wd.ppm

var failures := 0

func expect_crossing(expected: bool, mass: float, acceleration: float, moving: bool, offset := 0.0, standard := false):
	if clash(mass,acceleration,moving,offset,standard)!=expected:
		failures += 1
		push_error("Expected crossing %s, mass %s, acceleration %s, moving %s, offset %s, standard %s" % [expected,mass,acceleration,moving,offset,standard])

func _init():
	for moving in [true,false]:
		if clash(6,1,moving,0,false,true) or not clash(12,1,moving,0,false,true):
			push_error("Braced spear crossing mismatch")
			failures += 1
		expect_crossing(false,6,1,moving)
		expect_crossing(true,12,1,moving)
		expect_crossing(true,100,100,moving)
		expect_crossing(true,12,100,moving)
		expect_crossing(true,12,0.4,moving)
		for off in [-3.0,2.0]:
			expect_crossing(true,12,1,moving,off)
		expect_crossing(true,12,1,moving,0,true)
	print("CAVALRY failures ",failures)
	quit(int(failures>0))

