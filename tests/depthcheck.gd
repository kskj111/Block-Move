extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

func clash(rows: int, mass: float = 5.0, moving := false, brace := 1.0, touching := false, ordered := true) -> Dictionary:
	var state := Defs.new_state()
	state.map.merge({"w":1600,"h":1000,"width_mu":80},true)
	var a := Defs.new_unit(1,"red",Vector2(320,500))
	var b := Defs.new_unit(2,"blue",Vector2(560+rows*10,500))
	a.merge({"rot":0.0,"speed":5.0,"move":25.0,"w":6.0,"d":2.0,"soldiers":12,"rank_depth":2,"mass":5,"density":10,"acceleration":1.0},true)
	b.merge({"rot":PI,"speed":5.0,"move":25.0,"w":6.0,"d":float(rows),"soldiers":6*rows,"rank_depth":rows,"mass":mass,"density":10,"acceleration":1.0},true)
	b.brace = brace
	if touching: b.pos.x = 340+rows*10
	state.units = {1:a,2:b}
	state.orders[1] = {"steps":[{"p":Vector2(820,500),"face":null,"back":false}]}
	if moving: state.orders[2] = {"steps":[{"p":Vector2(200,500),"face":null,"back":false}]}
	elif ordered and brace>0: state.orders[2] = {"steps":[{"p":b.pos,"face":null,"back":false,"brace_order":true}]}
	var ctx := Sim.start_move(state)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var result := Sim.step_move(ctx)
	var fight: Dictionary = ctx.ranks.fights["1:2"]
	print("ranks ",rows," mass ",mass," moving ",moving," push ",snappedf(fight.push/20,0.01)," through ",fight.through," advance ",snappedf((result.final[1].pos.x-320)/20,0.01)," displaced ",snappedf((result.final[2].pos.x-b.pos.x)/20,0.01))
	return {"contact":ctx.ranks.reports(state)[0].contact,"through":fight.through,"push":fight.push/20,"advance":(result.final[1].pos.x-320)/20,"power":ctx.ranks.groups[2].power}

var failures := 0

func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)

func allied_file():
	var st := Defs.new_state()
	st.map.merge({"w":1600,"h":1000,"width_mu":80},true)
	st.allies = [["red","purple"]]
	for id in [1,2,3,4]:
		var team := "red" if id<=2 else ("purple" if id==3 else "blue")
		var u := Defs.new_unit(id,team,Vector2(520-id*20,500))
		u.merge({"rot":0.0,"w":1.0,"d":1.0,"soldiers":1,"rank_depth":1,"density":10},true)
		st.units[id] = u
	var ctx := Sim.start_move(st)
	var ranks := Soldiers.new()
	ctx.ranks = ranks
	ranks.setup(ctx)
	ranks.act(ctx,false)
	var i: int = ranks.groups[1].start
	var power: float = ranks.groups[2].power
	var near := ranks.neighbors()
	check(power>0 and is_equal_approx(ranks._file_support(i,Vector2.RIGHT,near),power*2*Soldiers.DRIVE_SUPPORT),"ally extends file, enemy excluded")
	ranks.groups[1].brace = 1.0
	check(is_equal_approx(ranks._file_support(i,Vector2.RIGHT,near),power*(1.5+1.35)),"allied file shares taper")
	ranks.groups[1].march = 1.0
	check(is_equal_approx(ranks._file_support(i,Vector2.RIGHT,near),power),"moving file suspends taper and bonus")
	ranks.groups[1].march = 0.0
	ranks.groups[1].brace = 0.0
	check(ranks._file_support(i,Vector2.UP,near)==0,"no flank support")
	ranks.groups[3].forward = Vector2.LEFT
	check(is_equal_approx(ranks._file_support(i,Vector2.RIGHT,near),power*Soldiers.DRIVE_SUPPORT),"opposing facing")
	ranks.p[ranks.groups[2].start] += Vector2.DOWN*60
	check(ranks._file_support(i,Vector2.RIGHT,ranks.neighbors())==0,"broken file")

func _init():
	allied_file()
	var held := clash(2,5,false,1.0,true)
	var unbraced := clash(2,5,false,0.0,true)
	var passive := clash(2,5,false,1.0,true,false)
	check(not passive.contact[2].braced and is_equal_approx(passive.push,unbraced.push),"no passive brace")
	check(held.push<1 and unbraced.push>3,"brace holds in ongoing melee")
	check(held.contact[2].braced and held.contact[2].file_support==1.5,"stationary defender used brace")
	check(not held.contact[1].braced and not unbraced.contact[2].braced,"moving and zero-brace files excluded")
	check(not clash(1,5,false,1.0,true).contact[2].braced,"single rank cannot brace without support")
	var shallow := []
	var moving := []
	for rows in [2,3,4,5]:
		var fixed: Dictionary = clash(rows)
		if rows<=3:
			check(fixed.through or fixed.push>3,"shallow formation yields")
			shallow.append(fixed.advance)
		else:
			check(not fixed.through and fixed.push<1 and fixed.advance+5<shallow.min(),"deep formation holds")
		moving.append(clash(rows,5,true).advance)
	check(maxf(moving[2],moving[3])<minf(moving[0],moving[1]),"moving ranks reinforce")
	check(clash(4,5,false,0.0).advance > clash(4,5,false,1.0).advance,"brace holds a stationary file against a charge")
	var medium: Dictionary = clash(2,10)
	var fine: Dictionary = clash(2,10.01)
	check(is_equal_approx(fine.power/medium.power,12.01/12.0),"fractional mass retains the original scale")
	var heavy: Dictionary = clash(2,20)
	check(heavy.push+3<medium.push and clash(2,40).power>heavy.power,"mass above ten")
	print("DEPTH failures ",failures)
	quit(int(failures>0))
