extends SceneTree
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Generic = preload("res://scripts/core/generic_units.gd")

var failures := 0

func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)

func clash(level: int, single: bool, attack_density := 10) -> float:
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":20},true)
	var a := Defs.new_unit(1,"red",Vector2(400,600))
	var b := Defs.new_unit(2,"blue",Vector2(850,600))
	var roster := Generic.roster()
	a.merge(roster["Levy Shock Infantry"],true)
	b.merge(roster["Levy Spearmen"],true)
	a.merge({"rot":0.0,"soldiers":48,"rank_depth":9,"mass":7.0,"density":attack_density,"formation":"wedge","w":0.9,"d":1.2,"org":3.0},true)
	b.merge({"rot":PI,"soldiers":48,"rank_depth":6,"mass":6.0,"density":level,"w":1.2,"d":0.9},true)
	if single:
		b.merge({"soldiers":1,"rank_depth":1,"w":0.15,"d":0.15},true)
	st.units = {1:a,2:b}
	st.orders[1] = {"steps":[{"p":Vector2(1050,600),"face":null,"back":false}]}
	st.orders[2] = {"steps":[{"p":b.pos,"face":null,"back":false,"brace_order":true}]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var result := Sim.step_move(ctx)
	var frames: Array = ctx.ranks.history
	var peak := 0.0
	var trapped := 0
	var clearance := INF
	var size := Sim.span(a)*100
	for frame in frames:
		var center := Vector2.ZERO
		for p in frame[1].p: center += p/48
		var inside := 0
		for i in frame[2].p.size():
			var at: Vector2 = frame[2].p[i]
			peak = maxf(peak,absf(at.y-frames[0][2].p[i].y))
			var local := at-center
			# Ignore the tip and rear edge when checking the interior.
			if absf(local.x)<size.y*0.42 and absf(local.y)<(size.y*0.5-local.x)*size.x/(2*size.y): inside += 1
			for soldier in frame[1].p:
				clearance = minf(clearance,at.distance_to(soldier)-frame[1].r-frame[2].r)
		trapped = maxi(trapped,inside)
	var label := "%d vs %d, defenders %d" % [attack_density,level,b.soldiers]
	print(label," end ",result.final[1].pos," side ",peak," trapped ",trapped," melee ",ctx.ranks.fights.has("1:2"))
	check(clearance>=-0.001,label+" overlap")
	check(ctx.ranks.fights.has("1:2"),label+" missing melee")
	if level<=4:
		check(result.final[1].pos.x>1030 and peak>20,label+" failed to clear a path")
		check(trapped==0,label+" defender inside the wedge")
	elif level>=7 and not single:
		check(result.final[1].pos.x<850,label+" failed to hold")
	return result.final[1].pos.x

func one_supporter(body: Dictionary) -> float:
	var bonus: float = body.get("brace",0.0) if body.march==0 else 0.0
	return Soldiers._file_force(body,30*Soldiers.support_share(bonus,0),1,true)

func _init():
	for level in 11:
		var body := {"fill":level/10.0,"power":100.0,"march":0.0}
		check(is_equal_approx(one_supporter(body),8.0*level),"unpaid stationary resistance")
		body.brace = Soldiers.DEFAULT_BRACE
		check(is_equal_approx(one_supporter(body),9.5*level),"default resistance")
		body.brace = 1.0
		check(is_equal_approx(one_supporter(body),11.0*level),"braced resistance "+str(level))
		body.brace = 0.0
		check(is_equal_approx(one_supporter(body),8.0*level),"zero brace retains ordinary support")
		body.brace = 1.5
		check(is_equal_approx(one_supporter(body),12.5*level),"custom brace scales support")
		check(is_equal_approx(Soldiers._file_force(body,0,1,true),6.5*level),"no brace without support")
		body.march = 1.0
		check(is_equal_approx(one_supporter(body),11.5*level),"moving resistance "+str(level))
	var advance := []
	for level in 11:
		clash(level,true)
		advance.append(clash(level,false))
	# Resistance is linear. Travel also depends on spacing and file support.
	for level in range(5,8):
		check(advance[level]<advance[level-1],"stronger resistance at "+str(level))
	clash(3,false,8)
	print("DENSITY PUSH failures ",failures)
	quit(int(failures>0))
