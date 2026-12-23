extends RefCounted

var main: Node
var failed := false

func run(node: Node, _args: Dictionary):
	main = node
	start.call_deferred()

func check(ok: bool, label: String):
	print("Momentum ", label, " ", ok)
	if not ok:
		failed = true
		push_error(label)

func march(uid: int, mu: float):
	if mu>0:
		var pos: Vector2 = Game.state.units[uid].pos
		Game.set_orders(uid,{"steps":[{"p":pos+Vector2.RIGHT*20*mu,"face":null,"back":false}]})
	Game.resolve_turn()
	Server._move_timer.stop()
	Server.movement_finished()
	check(Game.state.phase=="plot","finished turn")

func start():
	await main.get_tree().process_frame
	var st := Game.state
	for id in st.units.keys(): Game.delete_unit(id)
	Game.pause_action("automatic",0,0)
	var uid := Game.add_unit("red",Vector2(150,300))
	var u: Dictionary = st.units[uid]
	check(u.momentum==0.0 and u.acceleration==1.0,"fresh unit")
	Game.gm_set_unit_field(uid,"acceleration",2.0)
	Game.set_orders(uid,{"steps":[{"p":Vector2(200,300),"face":null,"back":false}]})
	Game.resolve_turn()
	Server._move_timer.stop()
	var history: Array = Server.rank_run.history.duplicate(true)
	check(history[0][uid].momentum==0 and absf(history[-1][uid].momentum-5)<0.01,"fractional distance")
	Server._move_timer.start(Server._sent_t-0.4+Server.MOVE_GRACE)
	Game.pause_action("pause")
	check(Server.rank_run.history[-1][uid].momentum<5,"rewind")
	Game.pause_action("resume")
	Server._move_timer.stop()
	check(Server.rank_run.history==history,"replay")
	Game.abort_to_plot()
	u = st.units[uid]
	check(u.momentum==0,"rollback")
	march(uid,2.5)
	check(absf(u.momentum-5)<0.01,"first turn")
	march(uid,1)
	check(absf(u.momentum-7)<0.01,"carry over")
	march(uid,3)
	check(u.momentum==10,"cap")
	march(uid,0)
	check(u.momentum==5,"idle")
	Game.set_formation(uid,"wedge")
	march(uid,0)
	check(u.momentum==2.5,"stationary reform")
	var copy := Game.duplicate_unit(uid)
	check(st.units[copy].momentum==0 and st.units[copy].acceleration==2,"duplicate starts at rest")
	print("MOMENTUM ", "FAIL" if failed else "PASS")
	main.get_tree().quit(int(failed))
