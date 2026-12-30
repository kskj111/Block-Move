extends RefCounted

# Use a fresh dedicated server running playtest.bmsave with one client per role.
var role: String
var main: Node
var tree: SceneTree
var failed := false
var tracks := 0

func run(node: Node,args: Dictionary):
	main = node
	tree = node.get_tree()
	role = args.side
	Game.session_ended.connect(func(reason): fail(reason))
	Game.timeline_started.connect(func(tl):
		if not tl.has("rank_frames"): fail("missing rank frames")
		tracks += 1)
	start.call_deferred()

func fail(message: String):
	failed = true
	print("FAIL ",role," ",message," phase=",Game.state.phase)
	tree.quit(1)

func until(test: Callable,label: String) -> bool:
	var deadline := Time.get_ticks_msec()+45000
	while not test.call():
		if failed: return false
		if Time.get_ticks_msec()>deadline:
			fail(label)
			return false
		await tree.create_timer(0.05).timeout
	print(role," ",label)
	return true

func start():
	if not await until(func():return Game.role==role and Game.state.units.has(2),"joined"): return
	if role!="gm":
		var button: Button = main.glossary_button
		if button.text!="Glossary" or main.side_panel.visible:
			fail("player glossary default")
			return
		for enabled in [true,false]:
			button.set_pressed_no_signal(enabled)
			button.pressed.emit()
			if main.glossary.is_visible_in_tree()!=enabled or main.side_panel.visible!=enabled:
				fail("player glossary toggle")
				return
	if role=="gm":
		if not await until(func():return Game.peer_list.size()==3,"three peers"): return
		Game.resolve_turn()
	if not await until(func():return Game.state.phase=="paused" and Game.state.units.has(5),"split"): return
	var st := Game.state
	if st.units[2].soldiers!=27 or st.units[5].soldiers!=13 or st.rank_frame[5].p.size()!=13 or st.rank_frame[2].p.size()!=27:
		fail("split roster")
		return
	if role=="red":
		if st.orders.has(5) or st.budgets.has(5): fail("private orders leaked")
		Game.edit_orders({5:{"steps":[]}})
	elif not is_equal_approx(st.budgets[2],st.budgets[5]) or st.budgets[5]>=1:
		fail("spent budget")
		return
	if role=="blue":
		if not await until(func():return Game.my_adjustments()>0,"adjustment granted"): return
		Game.pause_action("alter",5)
		if not await until(func():return Game.can_control(5),"editable sibling"): return
		Game.edit_orders({5:{"steps":[{"p":Vector2(110,320),"face":null,"back":false}]}})
	if role=="gm":
		await tree.create_timer(1.0).timeout
		if Game.get_orders(5).steps.is_empty():
			fail("enemy order accepted")
			return
		var original: Array = Game.get_orders(2).steps.duplicate(true)
		for peer in Game.peer_list:
			if peer.role=="blue": Game.pause_action("limit",peer.id,1)
		if not await until(func():return not Game.get_orders(5).steps.is_empty() and Game.get_orders(5).steps[0].p==Vector2(110,320),"player replot"): return
		if Game.get_orders(2).steps!=original:
			fail("other sibling order changed")
			return
		Game.pause_action("resume")
		if not await until(func():return Game.state.phase=="melee","melee"): return
		while Game.state.phase=="melee":
			var id: int = Game.pending_melees()[0].ruling_id
			Game.select_melee(id)
			if not await until(func():return Game.state.selected_melee==id,"selected fight"): return
			Game.apply_melee({"skip":true})
			if not await until(func():return Game.state.phase!="melee" or Game.state.selected_melee!=id,"ruled"): return
	if not await until(func():return Game.state.turn==2 and Game.state.phase=="plot","turn two"): return
	if role=="red" and main.board._own_unit(2):
		fail("enemy treated as own unit")
		return
	if role=="blue":
		# A split formation's nominal centre may be occupied by the other fragment.
		if not await until(func():return not main.board.playing,"board ready"): return
		main.board.fit_view()
		await tree.process_frame
		var unit: Dictionary = Game.state.units[2]
		var point := Vector2.INF
		for offset: Vector2 in Game.state.rank_positions[2].offsets:
			var soldier: Vector2 = unit.pos + offset.rotated(unit.rot)
			var screen: Vector2 = main.board.get_canvas_transform()*soldier
			if main.board.unit_at(main.board.s2w(screen))==2:
				point = screen
				break
		if not point.is_finite():
			fail("no selectable soldier at %s, camera %s"%[unit.pos,main.board.get_canvas_transform()])
			return
		var menu = main.board._alter_menu
		if not main.board._order_menu(point) or menu.get_item_text(0)!="Inspect":
			fail("own inspection missing")
			return
		menu.hide()
		menu.id_pressed.emit(main.board.INSPECT)
		if main.board.sel_unit!=2 or not main.inspector.is_visible_in_tree():
			fail("own unit report selection=%s visible=%s"%[main.board.sel_unit,main.inspector.is_visible_in_tree()])
			return
		main.close_side.pressed.emit()
		main.reform_button.pressed.emit()
		main.reform_button.pressed.emit()
		if not Game.get_orders(5).steps.is_empty():
			fail("cancel failed")
			return
		main.board.select_many([2,5],false)
		if not main.board._order_menu(point) or menu.item_count!=2 or menu.get_item_text(1)!="Reform":
			fail("missing Reform for related selection")
			return
		menu.hide()
		menu.id_pressed.emit(main.board.REFORM)
		Game.set_lock(role,true)
	if role=="gm":
		if not await until(func():return Game.state.locked.blue,"blue ready"): return
		for id in [2,5]:
			if Game.get_orders(id).get("reform_target_id")!=2:
				fail("missing sibling order")
				return
		Game.resolve_turn()
	if not await until(func():return Game.state.turn>=3 or (Game.state.phase=="recover" and not Game.state.units.has(5)),"reunion"): return
	if Game.state.units.has(5) or Game.state.units[2].soldiers!=40 or Game.state.units[2].has("is_splinter") or tracks<3:
		fail("reunited roster or playback")
		return
	var row: Dictionary = Game.state.get("rank_positions",{}).get(2,{})
	if row.get("offsets",[]).size()!=40:
		fail("missing reunited positions")
		return
	print("SPLINTERNET PASS ",role," positions=",hash(row.offsets))
	tree.quit()
