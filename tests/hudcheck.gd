extends RefCounted
# --headless -- --solo --hudcheck (omit --headless and add --photos for previews)
var failed := false

func check(ok: bool, label: String):
	if not ok: failed = true
	print("HUD ", "PASS " if ok else "FAIL ",label)

func run(main: Node, args: Dictionary):
	start.call_deferred(main,args)

func hover(main: Node, control: Control):
	var event := InputEventMouseMotion.new()
	event.position = control.get_global_rect().get_center()
	main.get_viewport().push_input(event,true)

func start(main: Node, args: Dictionary):
	var tree := main.get_tree()
	main.get_window().size = Vector2i(1600,900)
	# Allow the native window's initial cursor-position event to arrive before
	# injecting pointer motion. A headless viewport has no window events.
	if args.has("photos"):
		await RenderingServer.frame_post_draw
		await tree.create_timer(0.8).timeout
	await tree.process_frame
	Game.gm_set_auto_resolve(false)
	var a := Game.add_unit("red",Vector2(350,400))
	var b := Game.add_unit("red",Vector2(560,400))
	for i in 4: Game.add_unit("red",Vector2(350+i*200,610))
	var enemy := Game.add_unit("blue",Vector2(550,200))
	Game.gm_set_unit_field(a,"move",8)
	Game.gm_set_unit_field(b,"move",4)
	Game.gm_set_unit_field(a,"org_max",10)
	Game.gm_set_unit_field(b,"org_max",10)
	Game.gm_set_unit_field(a,"org",10)
	Game.gm_set_unit_field(b,"org",6)
	var panel = main.play_orders
	main.board.select(a)
	panel.cards[a].pressed.emit()
	await tree.process_frame
	check(panel.visible and panel.cards.size()==6 and main.board.sel_unit==a,"team roster and selection")
	check(not panel.brace.disabled,"brace available")
	panel.brace.pressed.emit()
	check(Game.get_orders(a).steps.back().get("brace_order",false) and panel.brace.disabled,"queue brace once")
	check(is_equal_approx(main.board.order_summary(a).move_left,4.0),"brace costs half the allowance")
	main.board.undo_step()
	check(Game.get_orders(a).steps.is_empty() and not panel.brace.disabled,"undo restores brace")
	var origin: Vector2 = Game.state.units[a].pos
	var distance: float = 4*main.board._ppm()
	Game.edit_orders({a:{"steps":[{"p":origin+Vector2.RIGHT*(distance+1),"face":null,"back":false}]}})
	check(panel.brace.disabled and main.board.brace_orders().is_empty(),"insufficient MU blocks Brace")
	Game.edit_orders({a:{"steps":[{"p":origin+Vector2.RIGHT*distance,"face":null,"back":false}]}})
	check(not panel.brace.disabled,"exactly half left enables Brace")
	panel.brace.pressed.emit()
	check(Game.get_orders(a).steps.size()==2 and is_zero_approx(main.board.order_summary(a).move_left),"move then brace spends full allowance")
	main.board.clear_orders()
	check(panel.density.number.size.x<=39,"numeric field fits beside denominator")
	check(panel.toggles.maintain.button_pressed,"maintain by default")
	panel.toggles.maintain.button_pressed = false
	check(main.board.break_ranks,"inverse break ranks")
	main.board.select(b)
	check(panel.toggles.maintain.button_pressed,"separate preference for each unit")
	var shift := InputEventKey.new()
	shift.keycode = KEY_SHIFT
	shift.pressed = true
	Input.parse_input_event(shift)
	Input.flush_buffered_events()
	panel.cards[a].pressed.emit()
	shift = shift.duplicate()
	shift.pressed = false
	Input.parse_input_event(shift)
	Input.flush_buffered_events()
	check(main.board.sel_ids.size()==2,"Shift-click adds a unit")
	panel.brace.pressed.emit()
	check(is_equal_approx(main.board.order_summary(a).move_left,4.0) and is_equal_approx(main.board.order_summary(b).move_left,2.0),"group pays individual costs")
	main.board.undo_step()
	var legs: Dictionary = main.board._legs([a,b],Vector2(25,0),false)
	check(legs[a].back().get("rush",false) and not legs[b].back().has("rush"),"mixed move respects both preferences")
	main.board.select(a)
	panel.toggles.maintain.button_pressed = true
	check(not main.side_panel.visible and panel.more.choices.size()==6,"inspector closed, six turn actions")
	check(panel.more.choices[0].disabled and not main.reform_button.disabled,"melee action availability")
	Game.gm_set_unit_field(a,"role","missile")
	check(not panel.more.choices[0].disabled,"missile orders enabled")
	panel.more.choices[0].pressed.emit()
	check(main.board.fire_pick=="target","target menu order")
	panel.more.choices[1].pressed.emit()
	check(main.board.fire_pick=="area","overwatch menu order")
	panel.more.choices[2].pressed.emit()
	check(Game.get_orders(a).fire.mode=="at_will","fire at will menu order")
	panel.more.choices[3].pressed.emit()
	check(Game.get_orders(a).fire.mode=="none","hold fire menu order")
	for control in [panel.formation,panel.more]:
		hover(main,control.trigger)
		await tree.process_frame
		var popup: Rect2 = control.menu.get_global_rect()
		check(control.menu.visible and is_equal_approx(popup.get_center().x,control.trigger.get_global_rect().get_center().x) and absf(popup.end.y-panel.position.y)<2,"menu centred on rail")
		if args.has("photos"):
			hover(main,control.choices.back())
			await tree.process_frame
			await RenderingServer.frame_post_draw
			main.get_viewport().get_texture().get_image().save_png("res://.godot/hud-%s.png" % control.large)
		hover(main,control.choices[0])
		await tree.process_frame
		check(control.menu.visible,"menu stays open over choices")
		for option in control.choices:
			hover(main,option)
			await tree.process_frame
			check(control.menu.visible,"cross each menu row "+option.text)
		hover(main,panel.cards[b])
		await tree.process_frame
		check(not control.menu.visible,"menu closes on exit")
	main.side_buttons.get_child(0).pressed.emit()
	for frame in 5: await tree.process_frame
	check(main.play_settings.is_visible_in_tree() and not main.glossary.is_visible_in_tree() and not main.inspector.is_visible_in_tree(),"GM Play opens with options only")
	var compact_height: float = main.side_panel.size.y
	for enabled in [true,false]:
		main.glossary_button.set_pressed_no_signal(enabled)
		main.glossary_button.pressed.emit()
		for frame in 5: await tree.process_frame
		check(main.glossary.is_visible_in_tree()==enabled and (main.side_panel.size.y>compact_height)==enabled,"GM glossary toggle and panel size "+str(enabled))
		if args.has("photos"):
			await RenderingServer.frame_post_draw
			var image: Image = main.get_viewport().get_texture().get_image()
			image.get_region(Rect2i(image.get_width()-400,0,400,image.get_height())).save_png("res://.godot/glossary-%s.png"%enabled)
	main.close_side.pressed.emit()
	Game.gm_set_unit_field(a,"role","melee")
	panel.formation.choices[2].pressed.emit()
	check(main.board.planned_unit(a).formation=="wedge","formation order")
	panel.density.slider.value = 7
	check(main.board.planned_unit(a).density==7,"density order")
	main.board.select_many([a,b],false)
	panel.more.choices.back().pressed.emit()
	await tree.process_frame
	await tree.process_frame
	check(main.side_panel.visible and main.inspect_title.text=="2 units selected" and main.physical_label.text.contains("60 / 60"),"inspect selected units")
	check(main.btn_group.get_parent()==panel and main.btn_undo.position.y>panel.values.back().position.y,"shortcuts below penalties")
	if args.has("photos"):
		for i in 4: await tree.process_frame
		await RenderingServer.frame_post_draw
		main.get_viewport().get_texture().get_image().save_png("res://.godot/inspect.png")
	main.detail_button.button_pressed = true
	check(main.info.is_visible_in_tree() and not main.play_settings.is_visible_in_tree(),"details stay separate from Play options")
	main.close_side.pressed.emit()
	check(not main.side_panel.visible and main.board.sel_ids.size()==2,"close inspection without deselecting")
	check(panel.values[0].text=="8/10" and panel.values[3].text=="4/4","average organization and lowest MU")
	panel.toggles.snap.button_pressed = true
	check(Game.state.units[a].snap and Game.state.units[b].snap,"group option")
	panel.cohesion.number.grab_focus()
	panel.cohesion.number.text = "10"
	panel.cohesion.number.release_focus()
	check(Game.state.units[a].cohesion==8 and Game.state.units[b].cohesion==8,"manual entry and group cap")
	for key in ["avoid_enemy","avoid_friendly","avoid_impassable","avoid_difficult"]:
		var old: bool = Game.state.units[a][key]
		panel.toggles[key].button_pressed = not old
		check(Game.state.units[a][key]!=old and Game.state.units[b][key]!=old,key)
	Server.peers[1].role = "red"
	Server.edit_orders(1,{a:{"cohesion":0},enemy:{"maintain_formation":false,"cohesion":1}},0)
	check(Game.state.units[a].cohesion==1 and Game.state.units[enemy].get("maintain_formation",true) and Game.state.units[enemy].cohesion!=1,"player limit and enemy order protection")
	Server.peers[1].role = "gm"
	main.board.select(a)
	panel.toggles.maintain.button_pressed = false
	var path := "res://.godot/hud-%s.bmsave" % OS.get_process_id()
	check(Game.save_scenario(path)=="","save orders")
	panel.toggles.maintain.button_pressed = true
	check(Game.load_scenario(path)=="Scenario loaded." and not main.board._breaks_ranks(b) and main.board._breaks_ranks(a),"scenario remembers per-unit settings")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	panel.fold.pressed.emit()
	check(not panel.roster.visible,"collapse")
	panel.fold.pressed.emit()
	for resolution in [Vector2i(1280,720),Vector2i(1024,640)]:
		main.get_window().size = resolution
		await tree.process_frame
		await tree.process_frame
		var rect: Rect2 = panel.get_global_rect()
		check(main.btn_resolve.get_global_rect().end.x<=resolution.x,"resolve button fits "+str(resolution))
		check(rect.end.x<=resolution.x-350 and is_equal_approx(rect.end.y,resolution.y) and panel.more.menu.get_global_rect().position.y>42,"panel fits "+str(resolution))
	main.tabs.current_tab = 1
	check(not panel.visible,"hidden outside play")
	tree.quit(1 if failed else 0)
