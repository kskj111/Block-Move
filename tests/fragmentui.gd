extends RefCounted
# Run with --headless -- --solo --fragmentui
var failed := false

func check(ok: bool, message: String):
	print("FAIL " if not ok else "PASS ",message)
	if not ok: failed = true

func run(main: Node, _args: Dictionary):
	start.call_deferred(main)

func start(main: Node):
	var tree := main.get_tree()
	await tree.process_frame
	Game.gm_set_auto_resolve(false)
	var uid := Game.add_unit("red",Vector2(500,500))
	var u: Dictionary = Game.state.units[uid]
	main.board.select(uid)
	Game.edit_orders({uid:{"steps":[{"p":Vector2(600,500),"back":false,"face":null}]}})
	main.reform_button.pressed.emit()
	check(Game.get_orders(uid).steps[0].has("regroup"),"Reform replaces movement")
	main.reform_button.pressed.emit()
	check(Game.get_orders(uid).steps.is_empty(),"cancel Reform")
	main.reform_button.pressed.emit()
	Game.edit_orders({uid:{"steps":Game.get_orders(uid).steps+[{"p":Vector2(700,500)}]}})
	check(Game.get_orders(uid).steps.size()==1 and Game.get_orders(uid).steps[0].p.x==700,"route overrides Reform")
	var ppm := Server.Sim.make_world(Game.state).ppm
	var g := Server.Soldiers.layout(u,ppm)
	g.n = g.spots.size()
	var points: PackedVector2Array = g.spots.duplicate()
	for i in range(g.n/2,g.n): points[i].x -= ppm*12
	for i in 7: Server.Soldiers.Fragments.sample(g,points,0.5)
	Server.rank_positions[uid] = {"slots":g.spots,"offsets":points,"r":g.r,"physical":g.physical}
	main.reform_button.pressed.emit()
	var path := OS.get_environment("TEMP").path_join("fragment-%d.bmsave"%OS.get_process_id())
	check(Game.save_scenario(path)=="","save scenario")
	check(Game.load_scenario(path)=="Scenario loaded.","load scenario")
	DirAccess.remove_absolute(path)
	main.board.select(uid)
	main.board.fragment_debug = true
	main.board.queue_redraw()
	await tree.process_frame
	check(main.physical_label.text.contains("50.0%") and main.physical_label.text.contains("Ordered"),"selection and saved order")
	check(Server.rank_positions[uid].physical.count==2,"server restores both groups")
	Server.set_orders(999,uid,{"steps":[]})
	check(Game.get_orders(uid).steps[0].has("regroup"),"unauthorized edit refused")
	Game.resolve_turn()
	check(Server.rank_run.history.any(func(frame): return frame[uid].get("rally")=="Reforming"),"authoritative playback")
	print("FRAGMENT UI ", "FAIL" if failed else "PASS")
	tree.quit(int(failed))
