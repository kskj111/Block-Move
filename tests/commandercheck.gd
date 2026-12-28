extends RefCounted

var failed := false

func check(ok: bool, label: String):
	if not ok: failed = true
	print("COMMAND ", "ok " if ok else "FAIL ", label)

func run(main: Node, _args: Dictionary):
	start.call_deferred(main)

func resolve():
	Game.resolve_turn()
	Server._move_timer.stop()
	Server.movement_finished()

func start(main: Node):
	await main.get_tree().process_frame
	Game.pause_action("automatic",0,0)
	Game.gm_set_auto_resolve(false)
	var st := Game.state
	var ppm := Server.Sim.make_world(st).ppm
	var origin := Vector2(200,300)
	var id := Game.add_unit("red",origin)
	var target := Game.add_unit("red",origin+Vector2.RIGHT*25*ppm)
	var host: Dictionary = st.units[target]
	Game.gm_set_unit_field(id,"role","commander")
	var c: Dictionary = st.units[id]
	check(c.soldiers==1 and c.org==1 and c.morale==1 and c.stamina==1 and c.move==20 and c.dmg_overwhelming_org==0,"defaults")
	check(c.rally==1 and c.soothe==1 and c.coordination==1 and c.command_radius==4,"command fields")
	Game.gm_set_unit_field(id,"soldiers",12)
	check(c.soldiers==1,"one soldier enforced")
	Game.gm_set_unit_field(id,"shock_org",1.5)
	Game.gm_set_unit_field(id,"shock_mor",0.5)
	Game.gm_set_unit_field(id,"hold",1.0)
	var board = main.board
	board.select(target)
	main.yield_allies.button_pressed = true
	check(host.yield_allies,"player enables yield")
	board.clear_orders()
	check(host.yield_allies,"clear orders preserves yield")
	main.yield_allies.button_pressed = false
	check(not host.yield_allies,"player can disable yield")
	board.select_many([id,target],false)
	main.seek_flanks.button_pressed = true
	main.max_frontage.button_pressed = true
	check(c.snap and host.snap and c.max_frontage and host.max_frontage,"group can set both melee options")
	board.select(target)
	board.clear_orders()
	check(main.seek_flanks.button_pressed and main.max_frontage.button_pressed,"melee options survive clearing moves")
	main.seek_flanks.button_pressed = false
	check(not host.snap and host.max_frontage and c.snap,"flank preference is independent per unit")
	main.max_frontage.button_pressed = false
	check(not host.max_frontage and c.max_frontage,"frontage preference is independent per unit")
	board.select(id)
	var screen: Vector2 = (host.pos-board.cam.position)*board._zoom()+board.get_viewport_rect().size*0.5
	check(board._order_menu(screen),"right click menu")
	board._alter_menu.hide()
	board._order_action(board.ATTACH)
	check(Game.get_orders(id).get("attach")==target,"attach order")
	resolve()
	check(st.units.has(id) and c.pos.distance_to(origin)>19*ppm and c.pos.distance_to(origin)<=20.01*ppm,"movement cap")
	check(Game.get_orders(id).get("attach")==target,"pending next turn")
	Game.set_orders(target,{"steps":[{"p":host.pos+Vector2.RIGHT*ppm*2,"back":false,"face":null}]})
	resolve()
	check(not st.units.has(id) and host.has("commander"),"reached moving formation")
	if not host.has("commander"):
		print(st.phase," ",host.pos," ",c.pos," ",Game.get_orders(id))
		main.get_tree().quit(1)
		return
	check(host.org_max==4 and host.stamina_max==4 and host.morale_max==4 and host.morale==4,"condition bonus once")
	check(Server.Commanders.damage(host,{},1,1)=={"org":2.5,"mor":1.5},"shock")
	check(Server.Commanders.damage({},host,2,0.5)=={"org":1.0,"mor":0.0},"hold")
	var friend := Game.add_unit("red",host.pos+Vector2.DOWN*4*ppm)
	var second := Game.add_unit("red",host.pos+Vector2.DOWN*6*ppm)
	Game.gm_set_unit_field(second,"role","commander")
	Game.gm_set_unit_field(second,"rally",2.0)
	Game.gm_set_unit_field(target,"coordination",2.0)
	var ally: Dictionary = st.units[friend]
	ally.org = 0.0
	ally.stamina = 0.0
	ally.morale = 0.0
	st.touched[friend] = true
	st.fighters[friend] = true
	Server._next_turn()
	check(ally.org==2 and ally.morale==2 and ally.stamina==1,"strongest per stat after combat")
	var enemy := Game.add_unit("blue",host.pos+Vector2.UP*ppm)
	check(not Server.Commanders.recovery(st.units,[],ppm).has(enemy),"enemy excluded")
	Game.set_orders(second,{"attach":enemy})
	check(not Game.get_orders(second).has("attach"),"enemy order rejected")
	var loaded := Server.ScenarioManager.upgrade(st.duplicate(true))
	check(loaded.units[target].commander.id==id and loaded.units[target].morale_max==4,"scenario upgrade")
	Game.delete_unit(enemy)
	board.select(target)
	screen = (host.pos-board.cam.position)*board._zoom()+board.get_viewport_rect().size*0.5
	check(board._order_menu(screen) and board._alter_menu.get_item_text(0)=="Detach commander","detach menu")
	board._alter_menu.hide()
	board._order_action(board.DETACH)
	check(Game.get_orders(target).get("detach",false) and not st.units.has(id),"detach queued")
	board._order_action(board.DETACH)
	check(not Game.get_orders(target).has("detach"),"cancel detach")
	board._order_action(board.DETACH)
	Game.edit_orders({target:{"steps":[{"p":host.pos+Vector2.RIGHT*ppm,"face":null,"back":false}]}})
	host.org = 2.0
	host.morale = 3.0
	host.stamina = 1.0
	var start_pos: Vector2 = host.pos
	Game.resolve_turn()
	Server._move_timer.stop()
	check(st.units.has(id) and not host.has("commander") and host.pos.x>start_pos.x,"detach before host march")
	check(c.pos.x<start_pos.x and c.org==0.5 and c.morale==0.75 and c.stamina==0.25,"proportional commander share behind host")
	check(host.morale_max==3 and host.org==1.5 and host.morale==2.25 and host.stamina==0.75,"host share")
	Game.abort_to_plot()
	check(host.has("commander") and host.org==2.0 and not st.units.has(id) and Game.get_orders(target).get("detach",false),"rollback detach")
	c = host.commander
	host.magnitude = 1
	Server._take_casualty(target,"test")
	check(not st.units.has(target) and st.units.has(id) and c.pos==host.pos and c.shock_org==1.5,"commander survives")
	print("COMMANDERS ", "FAIL" if failed else "PASS")
	main.get_tree().quit(int(failed))
