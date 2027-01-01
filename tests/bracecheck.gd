extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Scenario = preload("res://scripts/server/scenario_manager.gd")
var failures := 0

func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)
	else: print("PASS ",label)

func trial(state: Dictionary, steps: Array):
	state.orders[1] = {"steps":steps}
	var ctx := Sim.start_move(state)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	return ctx

func _init():
	var state := Defs.new_state()
	state.map.merge({"w":1600,"h":1000,"width_mu":80},true)
	var u := Defs.new_unit(1,"red",Vector2(400,500))
	u.merge({"rot":0.0,"speed":4.0,"move":8.0,"w":3.0,"d":3.0,"soldiers":9,"rank_depth":3},true)
	state.units = {1:u}
	var roster := preload("res://scripts/core/generic_units.gd").roster()
	var expected := {"Levy Spearmen":0.75,"Mudpeasants":0.2,"Levy Footmen":0.5,"Levy Shock Infantry":0.35,"Levy Bowmen":0.25,"Heavy Cavalry":0.5}
	for label in expected:
		check(roster[label].brace==expected[label],"rating "+label)
	for rating in [-1.0,0.0,1.0,1.25]:
		var legacy := state.duplicate(true)
		legacy.units[1].name = "Levy Spearmen"
		legacy.units[1].erase("brace")
		if rating>=0: legacy.units[1].brace = rating
		check(Scenario.upgrade(legacy).units[1].brace==(0.75 if rating<0 else rating),"saved rating "+str(rating))
	var weights := [1.0,0.85,0.70,0.55,0.40,0.30,0.30,0.30]
	for depth in weights.size():
		check(is_equal_approx(Soldiers.support_share(0.75,depth),0.5+0.75*weights[depth]) and Soldiers.support_share(0,depth)==0.5,"support depth "+str(depth+1))
	check(Soldiers.push_scale(2)==0 and Soldiers.push_scale(10)==0.5 and Soldiers.push_scale(18)==1,"gradual pressure")
	var wd := Sim.make_world(state)
	var saved := state.duplicate(true)
	saved.phase = "paused"
	saved.brace_paid = {1:true}
	saved.budgets = {1:0.0}
	var restored := Scenario.upgrade(saved)
	check(restored.phase=="plot" and not restored.has("brace_paid") and restored.get("budgets",{}).is_empty(),"fresh budget after loading a paused scenario")
	var brace := {"p":u.pos,"face":null,"back":false,"brace_order":true}
	var half := {"p":Vector2(480,500),"face":null,"back":false}
	var over := {"p":Vector2(481,500),"face":null,"back":false}
	check(Scenario.clean_orders({"steps":[brace]}).steps==[brace],"order round trip")
	for steps in [[brace],[half,brace],[brace,half],[over,brace],[brace,over],[brace,brace]]:
		var preview := Sim.walk(wd,u,steps)
		var ctx = trial(state,steps)
		var start := Sim.checkpoint(ctx)
		Sim.step_move(ctx)
		var m = ctx.by_id[1]
		var paid: bool = steps[0]!=over
		var left := 0.5 if steps==[brace] or steps==[brace,brace] else (0.49375 if not paid else 0.0)
		check(is_equal_approx(preview.budget,left) and is_equal_approx(m.budget,left),"budget "+str(steps))
		check(preview.complete==(over not in steps) and m.paid.has("brace")==paid,"activation and cutoff")
		check(m.pos.is_equal_approx(preview.end_pos) and is_equal_approx(m.moved,(m.pos.x-400)/20),"no return to marker or false travel")
		Sim.rewind_to(ctx,start,0.0)
		check(m.paid.is_empty() and m.budget==1.0,"rewind payment")
		Sim.step_move(ctx)
		check(is_equal_approx(m.budget,left) and m.paid.has("brace")==paid,"deterministic replay")
	check(Sim.walk(wd,u,[brace],0.5).complete and not Sim.walk(wd,u,[brace],0.4999).complete,"paused cutoff")
	var ctx = trial(state,[half,brace])
	Sim.TurnResolution.step_move(ctx,false,0.5)
	check(ctx.ranks.groups[1].brace==0 and ctx.by_id[1].moved>0,"no early benefit")
	Sim.step_move(ctx)
	check(ctx.ranks.groups[1].brace==0.5 and Sim.TurnResolution.carry_order(ctx,ctx.by_id[1]).steps.is_empty(),"consumed on arrival")
	ctx = trial(state,[])
	Sim.step_move(ctx)
	check(ctx.ranks.groups[1].brace==0,"expires next turn")
	var turn := {"p":u.pos,"face":PI/2,"back":false}
	ctx = trial(state,[brace,turn])
	Sim.TurnResolution.step_move(ctx,false,0.2)
	check(ctx.by_id[1].paid.has("brace") and ctx.ranks.groups[1].brace==0,"suspend resistance during a wheel")
	u.stamina = 0
	check(is_equal_approx(Sim.walk(wd,u,[brace]).move_left,4*Defs.stamina_factor(u)),"stamina adjusted allowance")
	Soldiers.change_formation(u,"square")
	ctx = trial(state,[brace])
	Sim.step_move(ctx)
	check(ctx.by_id[1].budget==0.5 and u.formation=="square","stationary square")
	u.erase("square_pitch")
	ctx = trial(state,[brace])
	Sim.step_move(ctx)
	check(ctx.by_id[1].budget==0.5,"legacy square pays for support")
	u.morale = 0
	check(not Soldiers.can_brace(u,1.0),"routing excluded")
	print("BRACE failures ",failures)
	quit(int(failures>0))
