extends SceneTree
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Generic = preload("res://scripts/core/generic_units.gd")

func clash(mass: float, defense: float, acceleration := 2.0, moving := false, offset := 0.0, standard := false):
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":100},true)
	var b := Defs.new_unit(1,"red",Vector2(800,600))
	var a := Defs.new_unit(2,"blue",Vector2(1010,600+offset))
	var roster := Generic.roster()
	b.merge(roster["Levy Spearmen"],true)
	a.merge(roster["Heavy Cavalry"],true)
	b.merge({"rot":0.0,"soldiers":48,"rank_depth":6,"mass":defense,"acceleration":0.4,"w":1.2,"d":0.9},true)
	a.merge({"rot":PI,"soldiers":30,"rank_depth":9,"mass":mass,"density":10,"acceleration":acceleration,"formation":"wedge","w":0.9,"d":1.2},true)
	if standard:
		b.merge({"soldiers":30,"rank_depth":0,"w":1.0,"d":0.7},true)
		a.merge({"rank_depth":0,"w":0.8,"d":0.5},true)
	st.units = {1:b,2:a}
	st.orders[2] = {"steps":[{"p":Vector2(730,600+offset),"face":null,"back":false}]}
	if moving: st.orders[1] = {"steps":[{"p":Vector2(842,600),"face":null,"back":false}]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var result := Sim.step_move(ctx)
	var fight: Dictionary = ctx.ranks.fights.get("1:2",{})
	var gap: float = (result.final[1].pos.x-result.final[2].pos.x)/20
	print(defense," ",mass," ",gap," ",fight.get("through",false))
	return {"attack":mass,"defense":defense,"gap":gap,"through":fight.get("through",false)}

func _init():
	var data := []
	for mass in [8,8.25,8.5,8.75,9,10,11,12]: data.append(clash(mass,5))
	for mass in [30,35,40,50]: data.append(clash(mass,30))
	var failed := false
	for i in range(1,data.size()):
		if i==8: continue
		var delta: float = data[i].gap-data[i-1].gap
		if delta<=0 or (i<=4 and delta>0.4): failed = true
	if data[0].through or not data[4].through: failed = true
	print("Cavalry mass progression ",not failed)
	quit(int(failed))