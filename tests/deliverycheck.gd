extends RefCounted
const Sim = preload("res://scripts/sim.gd")
const Turns = Sim.TurnResolution
var failed := false

func check(ok: bool, label: String):
	print("DELIVERY ", "PASS " if ok else "FAIL ", label)
	if not ok: failed = true

func run(main: Node, _args: Dictionary):
	start.call_deferred(main)

func start(main: Node):
	var state := Server.state
	var ppm := Sim.make_world(state).ppm
	var id := Game.add_unit("red",Vector2(450,400))
	var unit: Dictionary = state.units[id]
	unit.merge({"speed":2.0,"move":6.0,"rot":0.0},true)
	var goal: Vector2 = unit.pos+Vector2.RIGHT*15*ppm
	var route := [{"p":goal,"face":null,"back":false}]
	main.board.select(id)
	main.board._commit_group(main.board._build_leg(goal,false))
	check(state.orders[id].steps==route,"plot past one turn")
	var later: Vector2 = goal+Vector2.DOWN*ppm*3
	main.board._commit_group(main.board._build_leg(later,false))
	check(state.orders[id].steps.size()==2 and state.orders[id].steps[-1].p==later,"append after distant waypoint")
	main.board.undo_step()
	check(not state.orders[id].has("delay"),"no officers")
	var officer := Game.add_unit("red",Vector2(100,400))
	Game.gm_set_unit_field(officer,"role","commander")
	var c: Dictionary = state.units[officer]
	c.pos = unit.pos-Vector2.RIGHT*4*ppm
	Game.edit_orders({id:{"steps":[]}})
	check(not state.orders[id].has("delay"),"edge inclusive")
	c.pos = unit.pos-Vector2.RIGHT*14*ppm
	c.move = 4.0
	Game.edit_orders({id:{"steps":route}})
	check(is_equal_approx(state.orders[id].delay,5),"edge distance")
	var saved := Server.ScenarioManager.upgrade(bytes_to_var(var_to_bytes(state)))
	check(saved.orders[id]==state.orders[id],"save round trip")
	check(Server._state_for("red").orders[id].has("received") and not Server._state_for("blue").orders.has(id),"orders private")
	c.pos = unit.pos-Vector2.RIGHT*8*ppm
	Game.edit_orders({id:{"steps":route}})
	check(is_equal_approx(state.orders[id].delay,5),"unchanged trip frozen")
	for expected in [3.0,1.0]:
		var wait := Sim.start_move(state)
		Sim.step_move(wait)
		state.orders[id] = Turns.carry_order(wait,wait.by_id[id])
		check(is_equal_approx(state.orders[id].delay,expected) and wait.by_id[id].moved==0,"courier MU across turns")
	var ctx := Server.MoveJob.start(state,{})
	var checkpoint := Sim.checkpoint(ctx)
	Sim.step_move(ctx)
	var m: Sim.Mover = ctx.by_id[id]
	check(m.moved>0 and m.budget<0.001 and ctx.t>=3.99,"delivery then full allowance")
	var remaining := Turns.carry_order(ctx,m)
	check(remaining.steps==route and not remaining.has("delay"),"route persists")
	Sim.rewind_to(ctx,checkpoint,0.5)
	check(m.moved==0 and ctx.pending.has(id),"rewind before receipt")
	state.orders[id] = remaining
	Game.edit_orders({id:{"steps":[]}})
	ctx = Sim.start_move(state)
	Sim.step_move(ctx)
	m = ctx.by_id[id]
	check(absf(m.pos.x-unit.pos.x-4*ppm)<0.1 and m.steps.is_empty(),"march until cancellation")
	var first := {"p":unit.pos+Vector2.RIGHT*ppm,"face":null,"back":false}
	state.orders[id] = {"steps":[first,route[0]],"fire":{"mode":"none"}}
	Game.edit_orders({id:{"steps":[first,{"p":goal+Vector2.RIGHT*ppm}]}})
	ctx = Sim.start_move(state)
	Sim.step_move(ctx)
	m = ctx.by_id[id]
	check(m.si==1 and m.pos.x>unit.pos.x+5.9*ppm,"future edit preserves progress")
	Game.pause_action("automatic",0,0)
	Game.gm_set_auto_resolve(false)
	state.orders[id] = remaining
	var start_x: float = unit.pos.x
	for turn in 3:
		Game.resolve_turn()
		Server._move_timer.stop()
		Server.movement_finished()
		check(state.phase=="plot" and unit.pos.x>start_x,"server advances route")
		start_x = unit.pos.x
	check(state.orders[id].steps.is_empty() and unit.pos.distance_to(goal)<0.1,"reached destination and retired order")
	Game.gm_set_unit_field(id,"role","missile")
	c.pos = unit.pos-Vector2.RIGHT*8*ppm
	var enemy := Game.add_unit("blue",unit.pos+Vector2.RIGHT*5*ppm)
	Game.set_orders(id,{"steps":[],"fire":{"mode":"target","target":enemy}})
	ctx = Sim.start_move(state)
	check(ctx.hits.is_empty(),"no opening shot before delivery")
	var shot := Sim.step_move(ctx,true)
	check(shot.get("fire_pause",false) and absf(ctx.t-2.0)<0.04,"fire on receipt")
	state.orders[id] = Turns.instructions(state.orders[id])
	Game.set_orders(id,{"steps":[],"fire":{"mode":"none"}})
	ctx = Sim.start_move(state)
	check(not ctx.hits.is_empty(),"existing fire until ceasefire arrives")
	main.get_tree().quit(int(failed))
