extends RefCounted

var failures := 0

func check(ok: bool,label: String):
	if not ok:
		push_error(label)
		failures += 1

func run(main: Node,_args: Dictionary):
	start.call_deferred(main)

func start(main: Node):
	main.get_window().size = Vector2i(1600,900)
	await main.get_tree().process_frame
	main.board.fit_view()
	main.board.cam.force_update_scroll()
	var st := Server.state
	st.auto_resolve = false
	st.pause_after = false
	var a := Game.add_unit("red",Vector2(600,500))
	var b := Game.add_unit("red",Vector2(600,800))
	var foe := Game.add_unit("blue",Vector2(740,500))
	var second := Game.add_unit("blue",Vector2(740,800))
	for uid in [a,b]:
		st.units[uid].branch = "cavalry"
		st.units[uid].rot = 0.0
	main.board.select_many([a,b],false)
	main.play_orders.refresh()
	var menu: PopupMenu = main.play_orders.raid.get_popup()
	menu.id_pressed.emit(20)
	for id in [1,6,11,13]: menu.id_pressed.emit(id)
	for uid in [a,b]:
		var plan := Server.get_orders(uid)
		check(plan.get("harass_any",false) and plan.h_pattern==1 and plan.h_direction==2 and plan.h_risk==3 and plan.h_once==1,"group settings")
	var board = main.board
	for pair in [[foe,board.HARASS],[second,board.ADD_HARASS],[foe,board.REMOVE_HARASS],[a,board.CANCEL_HARASS]]:
		var at: Vector2 = board.get_canvas_transform()*st.units[pair[0]].pos
		check(board._order_menu(at),"context")
		check(board._alter_menu.entries.any(func(entry): return entry.id==pair[1]),"action "+str(pair))
		board._alter_menu.id_pressed.emit(pair[1])
		board._alter_menu.hide()
		var expected: Array = [foe] if pair[1]==board.HARASS else [foe,second] if pair[1]==board.ADD_HARASS else [second] if pair[1]==board.REMOVE_HARASS else []
		for uid in [a,b]:
			check(Server.get_orders(uid).get("harass",[])==expected and not Server.get_orders(uid).has("harass_any"),"target change "+str(pair))
	# Drive the actual right-click choices, without hovering the settings.
	var sheets := {}
	for roster in preload("../scripts/core/playtest_armies.gd").rosters().values(): sheets.merge(roster)
	var profile = preload("../scripts/core/unit_profile.gd")
	check(profile.apply(st.units[a],sheets["Coustilliers"]),"cavalry profile")
	check(profile.apply(st.units[foe],sheets["Ordonnance Archers"]),"archer profile")
	st.units[foe].rot = 0.0
	st.units[foe].pos = st.units[a].pos+Vector2.RIGHT*board._ppm()*5.0
	board.select(a)
	Game.edit_orders({a:{"steps":[{"p":Vector2(510,510),"face":null,"back":false}],"h_direction":0,"h_risk":1,"h_once":0}})
	for i in 4:
		board.fit_view()
		board.cam.force_update_scroll()
		var at: Vector2 = board.get_canvas_transform()*st.units[foe].pos
		board._right_press(at)
		board._drag_end()
		check(board._alter_menu.visible,"strike menu")
		var index: int = board._alter_menu.entries.find_custom(func(entry): return entry.id==board.HARASS_AUTO+i)
		check(index>=0,"missing strike choice")
		await main.get_tree().process_frame
		var click: Vector2 = board._alter_menu.area.position+Vector2(60,(index+0.5)*board._alter_menu.row_height)
		preload("popupcheck.gd").new().mouse(main,click,true)
		await main.get_tree().process_frame
		var plan := Server.get_orders(a)
		check(plan.get("harass")==[foe] and plan.steps.is_empty() and plan.h_pattern==i,"direct activation")
		var hint: Dictionary = board.raid_hint(a)
		print("STRIKE ",i," ",hint)
		check(hint.has("contact") and hint.has("goal") and hint.contact!=hint.goal,"route hint")
		check(main.play_orders.raid.text.contains(board.STRIKES[i]),"strike indicator")
		if i>0: check(hint.get("status")==preload("../scripts/simulation/harass.gd").LABEL[i],"selected pattern")
	Game.edit_orders({a:{"harass":[foe,second]}})
	for i in [1,2,3]:
		board._right_press(board.get_canvas_transform()*st.units[a].pos)
		board._drag_end()
		check(board._alter_menu.visible,"own strike menu")
		var index: int = board._alter_menu.entries.find_custom(func(entry): return entry.id==board.CHANGE_STRIKE+i)
		board._alter_menu._choose(index)
		var order := Server.get_orders(a)
		check(order.h_pattern==i and order.harass==[foe,second],"change strike without losing targets")
	st.map.spot_mu = 0.1
	Game.touch()
	check(not board.raid_hint(a).has("goal"),"no hidden route")
	st.map.spot_mu = 0
	Game.touch()
	var job = preload("../scripts/server/move_job.gd")
	var ctx = job.start(st.duplicate(true),{})
	preload("../scripts/sim.gd").step_move(ctx)
	check(ctx.by_id[a].moved>0 and ctx.by_id[a].auto_state.get("pattern")==3,"automatic movement")
	# A plain enemy right-click must offer the same controls to foot units.
	var stock := preload("../scripts/core/generic_units.gd").roster()
	check(profile.apply(st.units[a],stock["Levy Footmen"]),"foot profile")
	check(profile.apply(st.units[foe],stock["Levy Spearmen"]),"spear profile")
	Game.edit_orders({a:{"steps":[]}})
	board.select(a)
	board._right_press(board.get_canvas_transform()*st.units[foe].pos)
	board._drag_end()
	var medium: int = board._alter_menu.entries.find_custom(func(entry): return entry.id==board.HARASS_AUTO+2)
	check(board._alter_menu.visible and medium>=0,"infantry right click")
	if medium>=0: board._alter_menu._choose(medium)
	var infantry := Server.get_orders(a)
	check(infantry.get("harass")==[foe] and infantry.get("h_pattern")==2,"foot strike order")
	print("HARASSSOLO failures=",failures)
	main.get_tree().quit(failures)
