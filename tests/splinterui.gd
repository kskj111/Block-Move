extends RefCounted
var failed := false

func check(ok: bool,label: String):
	print("PASS " if ok else "FAIL ",label)
	if not ok: failed = true

func run(main: Node,_args: Dictionary):
	start.call_deferred(main)

func start(main: Node):
	var tree := main.get_tree()
	await tree.process_frame
	Game.gm_set_auto_resolve(false)
	var ids := []
	for i in 3:
		var id := Game.add_unit("blue",Vector2(350+i*180,300))
		ids.append(id)
		var u: Dictionary = Server.state.units[id]
		u.merge({"original_unit_id":ids[0],"splinter_group_id":ids[0],"splinter_index":i,"is_splinter":true,"original_shape":{"formation":"line","name":"Guard","w":9.0,"d":2.0,"soldiers":50,"rank_depth":0},"soldiers":30 if i==0 else 10,"org":2.4 if i==0 else 0.6,"ammo":4.0 if i==0 else 2.0,"stamina":3.0 if i==0 else 1.0,"move":20.0,"speed":4.0},true)
	Server.commit()
	var copy := Server.duplicate_unit(1,ids[1])
	check(not Server.Soldiers.Splinters.related(Server.state.units[ids[1]],Server.state.units[copy]),"a GM duplicate has no family privileges")
	Server.set_orders(1,copy,{"steps":[{"p":Vector2.ZERO,"regroup":true}],"reform_target_id":ids[1]})
	check(not Server.get_orders(copy).has("reform_target_id"),"server rejects unrelated merge")
	main.board.select_many([ids[0],copy],false)
	var at: Vector2 = main.board.get_canvas_transform()*Game.state.units[ids[0]].pos
	var menu = main.board._alter_menu
	check(main.board._order_menu(at) and menu.item_count==1 and menu.get_item_text(0)=="Inspect","unrelated selection cannot Reform")
	menu.hide()
	Server.delete_unit(1,copy)
	Server.state.units[ids[2]].morale = 0.0
	main.board.select(ids[0])
	main.reform_button.pressed.emit()
	check(Game.get_orders(ids[2]).steps.is_empty(),"routing sibling excluded")
	main.reform_button.pressed.emit()
	Server.state.units[ids[2]].morale = 3.0
	main.board.select(ids[1])
	main.reform_button.pressed.emit()
	check(ids.all(func(id):return Game.get_orders(id).get("reform_target_id")==ids[1]),"one selection rallies family")
	main.reform_button.pressed.emit()
	check(ids.all(func(id):return Game.get_orders(id).steps.is_empty()),"cancel all")
	main.board.select_many(ids.slice(0,2),false)
	for title in ["Reform","Cancel Reform"]:
		main.board._right_press(at)
		main.board._drag_end()
		check(menu.visible and menu.item_count==2 and menu.get_item_text(1)==title,"right-click "+title)
		menu.hide()
		menu.id_pressed.emit(main.board.REFORM)
		if title=="Reform":
			check(Game.get_orders(ids[1]).get("reform_target_id")==ids[0] and Game.get_orders(ids[2]).steps.is_empty(),"clicked rally point and selected siblings only")
	check(ids.all(func(id):return Game.get_orders(id).steps.is_empty()),"right-click cancellation")
	main.board.select_many(ids.slice(0,2),false)
	main.reform_button.pressed.emit()
	check(Game.get_orders(ids[0]).get("reform_target_id")==ids[1] and Game.get_orders(ids[2]).steps.is_empty(),"partial selection")
	var path := OS.get_environment("TEMP").path_join("splinter-%d.bmsave"%OS.get_process_id())
	check(Game.save_scenario(path)=="" and Game.load_scenario(path)=="Scenario loaded.","save and load")
	DirAccess.remove_absolute(path)
	check(Game.get_orders(ids[0]).get("reform_target_id")==ids[1],"saved rally point")
	Game.resolve_turn()
	Server.movement_finished()
	var a: Dictionary = Game.state.units[ids[0]]
	check(a.soldiers==40 and not Game.state.units.has(ids[1]) and Game.state.units.has(ids[2]),"selective physical reunion")
	check(is_equal_approx(a.org,1.95),"weighted organisation")
	check(is_equal_approx(a.ammo,3.5) and is_equal_approx(a.stamina,2.5),"weighted ammunition per soldier and stamina")
	Game.apply_recovery([])
	if Game.state.phase=="paused": Server.pause_action(1,"resume",0,Game.state.pause_id)
	main.board.select(ids[2])
	main.reform_button.pressed.emit()
	Game.resolve_turn()
	var before: PackedVector2Array = Server.rank_run.history[-1][ids[0]].p.duplicate()
	before.append_array(Server.rank_run.history[-1][ids[2]].p)
	Server.movement_finished()
	check(Game.state.units.size()==1 and Game.state.units.has(ids[0]) and a.soldiers==50 and a.name=="Guard" and not a.has("is_splinter"),"full reunion restores original")
	if Server.rank_positions.has(ids[0]):
		var row: Dictionary = Server.rank_positions[ids[0]]
		for offset in row.offsets:
			var p: Vector2 = a.pos+offset.rotated(a.rot)
			for i in before.size():
				if before[i].distance_to(p)<0.001:
					before.remove_at(i)
					break
	check(before.is_empty(),"reunion preserves every position")
	tree.quit(int(failed))
