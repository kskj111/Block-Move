extends RefCounted
const Sim = preload("res://scripts/sim.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
const Scenario = preload("res://scripts/server/scenario_manager.gd")
var failures := 0

func check(ok: bool, label: String):
	print("PASS " if ok else "FAIL ",label)
	if not ok: failures += 1

func run(main: Node, _args: Dictionary):
	start.call_deferred(main)

func start(main: Node):
	var st := Server.state
	st.auto_resolve = false
	st.pause_after = false
	var wedge := Game.add_unit("red",Vector2(440,320))
	var top := Game.add_unit("blue",Vector2(400,260))
	var bottom := Game.add_unit("blue",Vector2(400,380))
	var far := Game.add_unit("blue",Vector2(820,320))
	for uid in [wedge,top,bottom,far]:
		st.units[uid].merge({"w":1.0,"d":1.0,"rot":0.0,"soldiers":1,"rank_depth":1,"density":10,"role":"melee"},true)
	st.units[wedge].merge({"w":3.0,"d":3.0,"formation":"wedge","rank_depth":3,"soldiers":6,"move":7.0,"speed":4.0,"fighting_ranks":2},true)
	var ppm: float = Sim.make_world(st).ppm
	var center := Vector2(400,320)
	st.units[top].pos = center+Vector2.UP*3*ppm
	st.units[bottom].pos = center+Vector2.DOWN*3*ppm
	st.units[wedge].pos = center+Vector2.RIGHT*ppm
	for uid in [wedge,top,bottom,far]:
		var shape := Ranks.layout(st.units[uid],ppm)
		var offsets: PackedVector2Array = shape.spots
		if uid==wedge:
			offsets = PackedVector2Array()
			for v in [Vector2(3,0),Vector2(2,0),Vector2(0,-2),Vector2(0,-1),Vector2(0,2),Vector2(0,1)]:
				offsets.append((v-Vector2.RIGHT)*ppm)
		Server.rank_positions[uid] = {"r":shape.r,"slots":shape.spots,"offsets":offsets,"loose":false}
	Server.commit()
	var board = main.board
	board.select(wedge)
	check(board._engagers(top)==[wedge] and board._engagers(bottom)==[wedge] and board._engagers(far).is_empty(),"only existing fights selectable")
	board._alter_uid = top
	board._order_action(board.ENGAGE)
	var plan := Server.get_orders(wedge)
	check(plan.steps.size()==1 and plan.steps[0].get("engage")==top,"context action sends the target")
	if plan.steps.is_empty():
		main.get_tree().quit(1)
		return
	check(Scenario.upgrade(bytes_to_var(var_to_bytes(st))).orders[wedge].steps==plan.steps,"saved order round trip")
	check(not Server._state_for("blue").orders.has(wedge),"opponent cannot see Engage order")
	Game.edit_orders({wedge:{"steps":[{"p":center,"engage":far}]}})
	check(Server.get_orders(wedge).steps==plan.steps,"server rejects distant enemy")
	board._alter_uid = bottom
	board._order_action(board.ENGAGE)
	var both := Server.get_orders(wedge).duplicate(true)
	check(both.steps[0].engage==[top,bottom],"second click adds the other fight")
	check(Scenario.upgrade(bytes_to_var(var_to_bytes(st))).orders[wedge].steps==both.steps,"both targets survive reload")
	check(not Server._state_for("blue").orders.has(wedge),"multi-target order stays private")
	Game.edit_orders({wedge:{"steps":[{"p":center,"engage":[bottom,far]}]}})
	check(Server.get_orders(wedge).steps==both.steps,"invalid second target cannot replace the order")
	Game.edit_orders({wedge:{"steps":[{"p":center,"engage":[top,bottom,top]}]}})
	check(Server.get_orders(wedge).steps==both.steps,"duplicate opponent ignored")
	var removed := st.duplicate(true)
	removed.units.erase(top)
	Ranks.Engage.prune(removed,wedge,removed.orders[wedge])
	check(Ranks.Engage.ordered(removed.orders[wedge])==[bottom],"lost unit leaves the other target intact")
	var multi := Sim.start_move(st.duplicate(true))
	multi.by_id[wedge].budget = 0.05
	multi.ranks = Ranks.new()
	multi.ranks.setup(multi,Server.rank_positions)
	var initial: PackedVector2Array = multi.ranks.p.duplicate()
	Sim.step_move(multi)
	for i in range(2,6): check(initial[i]==multi.ranks.p[i],"holding both fights "+str(i))
	for i in 2: check(initial[i].distance_to(multi.ranks.p[i])<=0.05*7*ppm+0.001,"one shared allowance "+str(i))
	check(Ranks.Engage.ordered(Sim.TurnResolution.carry_order(multi,multi.by_id[wedge]))==[top,bottom],"both targets persist together")
	var partial := Sim.start_move(st.duplicate(true))
	partial.by_id[top].pos += Vector2.UP*4*ppm
	partial.ranks = Ranks.new()
	partial.ranks.setup(partial,Server.rank_positions)
	Sim.step_move(partial)
	check(partial.ranks.groups[wedge].engage_live==[bottom] and partial.ranks.p[0].y>initial[0].y,"remaining fight continues when the upper target leaves")
	board._order_action(board.ENGAGE)
	check(Server.get_orders(wedge).steps==plan.steps,"removing one target preserves the other")
	var ctx := Sim.start_move(st.duplicate(true))
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx,Server.rank_positions)
	var ranks = ctx.ranks
	var before: PackedVector2Array = ranks.p.duplicate()
	var checkpoint := Sim.TurnResolution.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	check(not result.get("leftover",{}).has(wedge),"no Engage in pursuit movement")
	var m = ctx.by_id[wedge]
	var end: PackedVector2Array = ranks.p.duplicate()
	var budget: float = m.budget
	Sim.TurnResolution.rewind_to(ctx,checkpoint,0.4)
	Sim.step_move(ctx)
	check(end==ranks.p and budget==m.budget,"rewind restores reservations and movement budget")
	for i in range(2,6): check(before[i].is_equal_approx(ranks.p[i]),"fighter or support holds "+str(i))
	check(ranks.p[0].distance_to(before[6])<before[0].distance_to(before[6]),"wedge tip moves toward upper unit")
	check(ranks.history[-1][wedge].depths.count(1)>2,"more direct fighters")
	check(m.budget<1 and m.budget>=0 and is_zero_approx(m.moved) and m.charge<0,"pays movement without charging")
	var carried := Sim.TurnResolution.carry_order(ctx,m)
	check(Ranks.Engage.ordered(carried)==[top] and carried.steps[0].p==m.pos,"repeats at the current position")
	var limited := Sim.start_move(st.duplicate(true))
	limited.by_id[wedge].budget = 0.05
	limited.ranks = Ranks.new()
	limited.ranks.setup(limited,Server.rank_positions)
	Sim.step_move(limited)
	check(is_zero_approx(limited.by_id[wedge].budget) and before[0].distance_to(limited.ranks.p[0])<=0.05*7*ppm+0.001,"limited to remaining movement")
	var lost := Sim.start_move(st.duplicate(true))
	lost.by_id[top].pos += Vector2.UP*4*ppm
	lost.ranks = Ranks.new()
	lost.ranks.setup(lost,Server.rank_positions)
	Sim.step_move(lost)
	check(lost.by_id[wedge].budget==1 and lost.ranks.p.slice(0,6)==before.slice(0,6),"lost contact never becomes a chase")
	board.undo_step()
	check(Server.get_orders(wedge).steps.is_empty(),"undo clears Engage")
	var box: CheckBox = main.play_orders.toggles.engage_all
	main.play_orders.refresh()
	check(not box.disabled and not box.button_pressed,"Engage All starts off")
	var toggles: Dictionary = main.play_orders.toggles
	var clear := true
	var previous := 0.0
	for control: CheckBox in toggles.values():
		clear = clear and control.position.y>=previous and control.get_rect().end.x<239
		previous = control.get_rect().end.y
	check(clear and previous<=main.play_orders.density.position.y,"toggle controls fit without overlap")
	box.button_pressed = true
	var auto_plan := Server.get_orders(wedge)
	check(auto_plan.get("engage_all",false) and auto_plan.steps.is_empty(),"toggle sends standing order")
	check(not Server._state_for("blue").orders.has(wedge),"Engage All stays private")
	check(Scenario.upgrade(bytes_to_var(var_to_bytes(st))).orders[wedge].get("engage_all",false),"toggle survives scenario reload")
	var automatic := Sim.start_move(st.duplicate(true))
	automatic.ranks = Ranks.new()
	automatic.ranks.setup(automatic,Server.rank_positions)
	Sim.step_move(automatic)
	check(automatic.ranks.groups[wedge].engage_live==[top,bottom],"automatically finds both contacts and skips distant enemy")
	check(automatic.by_id[wedge].budget<1.0 and automatic.by_id[wedge].budget>=0,"automatic reinforcement pays movement")
	check(Sim.TurnResolution.carry_order(automatic,automatic.by_id[wedge]).get("engage_all",false),"toggle carries across turns")
	var incoming := Sim.start_move(st.duplicate(true))
	incoming.ranks = Ranks.new()
	incoming.ranks.setup(incoming,Server.rank_positions)
	Sim.TurnResolution.step_move(incoming,true,0.1)
	var new_foe: int = incoming.ranks.groups[far].start
	incoming.ranks.p[new_foe] = incoming.ranks.p[2]+Vector2.LEFT*ppm
	incoming.by_id[far].pos = incoming.ranks.p[new_foe]
	Sim.TurnResolution.step_move(incoming,true,0.2)
	check(far in incoming.ranks.groups[wedge].engage_live,"new contact joins during resolution")
	var free := st.duplicate(true)
	free.units[top].pos.y -= 100
	free.units[bottom].pos.y += 100
	var waiting := Sim.start_move(free)
	waiting.ranks = Ranks.new()
	waiting.ranks.setup(waiting,Server.rank_positions)
	Sim.step_move(waiting)
	check(waiting.by_id[wedge].budget==1 and waiting.ranks.groups[wedge].engage_live.is_empty(),"no contact spends no MU")
	var marching := st.duplicate(true)
	marching.orders[wedge].steps = [{"p":st.units[wedge].pos+Vector2.RIGHT*0.1*ppm,"face":null,"back":false}]
	var march := Sim.start_move(marching)
	march.ranks = Ranks.new()
	march.ranks.setup(march,Server.rank_positions)
	Sim.step_move(march)
	check(march.by_id[wedge].si==1 and march.by_id[wedge].moved>0 and march.by_id[wedge].budget<0.95 and march.ranks.history[-1][wedge].depths.count(1)>2,"march finishes before idle soldiers reinforce")
	var route := [{"p":st.units[far].pos+Vector2.RIGHT*ppm,"face":null,"back":false}]
	Game.edit_orders({far:{"steps":route}})
	Game.edit_orders({far:{"engage_all":true}})
	check(Server.get_orders(far).steps==route and Server.get_orders(far).get("engage_all",false),"toggle preserves route")
	Game.edit_orders({far:{"engage_all":false}})
	check(Server.get_orders(far).steps==route and not Server.get_orders(far).has("engage_all"),"unticking keeps plotted movement")
	board._alter_uid = top
	board._order_action(board.ENGAGE)
	check(not Server.get_orders(wedge).has("engage_all") and Ranks.Engage.ordered(Server.get_orders(wedge))==[top],"targeted order switches off Engage All")
	var old_turn: int = st.turn
	resolve_turn()
	check(Server.state.turn==old_turn+1 and Ranks.Engage.ordered(Server.get_orders(wedge))==[top],"targeted Engage survives a full turn")
	board.select(wedge)
	board._alter_uid = wedge
	board._order_action(board.CANCEL_ENGAGE)
	check(Server.get_orders(wedge).steps.is_empty(),"Cancel Engage clears the standing order")
	main.play_orders.refresh()
	box.button_pressed = true
	resolve_turn()
	check(Server.state.turn==old_turn+2 and Server.get_orders(wedge).get("engage_all",false),"Engage All survives a full turn")
	board.select(wedge)
	main.play_orders.refresh()
	box.button_pressed = false
	check(not Server.get_orders(wedge).has("engage_all"),"unchecking cancels Engage All")
	main.get_tree().quit(int(failures>0))

func resolve_turn():
	Server.resolve_turn(1)
	for i in 24:
		match Server.state.phase:
			"move","pursue": Server.movement_finished()
			"melee":
				var e: Dictionary = Server.state.engagements[Server.state.eng_index]
				Server.select_melee(1,e.ruling_id)
				Server.apply_melee(1,{"skip":true,"ruling_id":e.ruling_id})
			"recover": Server.apply_recovery(1,[])
			"plot": return
			_: break
	check(false,"turn did not finish: "+Server.state.phase)
