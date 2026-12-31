extends SceneTree

const Defs = preload("../scripts/defs.gd")
const Sim = preload("../scripts/sim.gd")
const Soldiers = preload("../scripts/simulation/soldiers.gd")
const Impact = Soldiers.Impact
const Generic = preload("../scripts/core/generic_units.gd")
var failures := 0

func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)
	else: print("PASS ",label)

func clash(counter: bool, stationary: bool, order := false):
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":20},true)
	var roster := Generic.roster()
	var a := Defs.new_unit(1,"red",Vector2(400,600))
	var b := Defs.new_unit(2,"blue",Vector2(500 if stationary else 1000,600))
	a.merge(roster["Levy Shock Infantry"],true)
	b.merge(roster["Heavy Cavalry"],true)
	for u in [a,b]:
		u.merge(Soldiers.DEFAULTS)
		u.merge({"soldiers":48,"rank_depth":6,"w":1.5,"d":1.0,"mass":5.0,"speed":4.0,"density":5},true)
	a.rot = 0.0
	b.rot = PI
	st.units = {1:a,2:b}
	if stationary: a.momentum = 18.0
	else:
		st.orders[1] = {"charge":2} if order else {"steps":[{"p":Vector2(1100,600),"face":null,"back":false}]}
	if counter: st.orders[2] = {"steps":[{"p":Vector2(300,600),"face":null,"back":false}]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx)
	var reports: Array = ctx.ranks.reports(st)
	check(reports.size()==1,"one contact")
	if reports.is_empty(): return
	var data: Dictionary = reports[0].contact
	print("Shock ",data[1]," cavalry ",data[2])
	if stationary:
		check(data[1].impact==0 and data[2].impact==0,"no repeated impact from retained momentum")
	elif counter:
		check(data[1].bonus==3 and data[2].bonus==5 and data[1].charge==0 and data[2].charge==0,"countercharge cancels")
	else:
		check(data[1].momentum>0 and data[1].bonus==3 and data[1].charge==1,"shock infantry impact")
		check(data[2].impact==0 and data[2].bonus==0,"stationary cavalry")

func scenario():
	const Manager = preload("../scripts/server/scenario_manager.gd")
	var decoded := Manager.decode(FileAccess.get_file_as_bytes("res://Charge Playtest.bmsave"))
	check(not decoded.has("error"),"playtest loads")
	if decoded.has("error"): return
	var st := Manager.upgrade(decoded.scenario.state)
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx)
	var reports: Array = ctx.ranks.reports(st)
	check(reports.size()==3,"three independent playtest fights")
	for fight in reports:
		var c: Dictionary = fight.contact
		if c.has(1): check(c[1].charge==1 and c[2].impact==0,"top lane charges stationary cavalry")
		if c.has(3): check(c[3].impact>0 and c[4].impact>0,"middle lane countercharges")
		if c.has(5): check(c[5].impact==0 and c[6].impact==0,"bottom lane starts engaged")


func _init():
	scenario()
	var g := {"start":0,"n":2,"r":1.0}
	var slots := PackedVector2Array([Vector2.LEFT,Vector2.RIGHT])
	var moved := PackedVector2Array([Vector2(10,9),Vector2(10,11)])
	check(Impact.integrity(moved,slots,g,PI/2)==100,"rigid push and rotation preserve integrity")
	moved[0].y -= 4
	moved[1].y += 4
	check(Impact.integrity(moved,slots,g,PI/2)==50,"deformation costs integrity")
	var rest := Impact.opening(0,0,false)
	for test in [[100,0,0,0],[90,4.99,0,0],[75,5,0,1],[74,10,-1,2],[50,20,-1,3],[49,0,-2,0],[25,0,-2,0],[24,0,-3,0]]:
		var contact := Impact.report(Impact.opening(test[1],0,true),rest,test[0],[13,0,7,5],100,true)
		check(contact.pressure==42 and contact.formation==test[2] and contact.charge==test[3],str(test))
	var cavalry := {"stamina":5,"stamina_max":5,"magnitude":2,"quality":5}
	var shock := {"stamina":3,"stamina_max":3,"magnitude":3,"quality":3}
	check(Defs.melee_suggestion(cavalry,shock).index==2 and Defs.melee_suggestion(shock,cavalry).index==2,
		"one magnitude cancels two quality")
	check(Defs.melee_suggestion(cavalry,shock,{"formation":-1}).index==3 and
		Defs.melee_suggestion(shock,cavalry,{"charge":1}).index==1,"disorder and charge after cancellation")
	clash(false,false)
	clash(false,false,true)
	clash(true,false)
	clash(false,true)
	quit(int(failures>0))
