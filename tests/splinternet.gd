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
	if role=="blue":
		main.board.select(2)
		main.reform_button.pressed.emit()
		main.reform_button.pressed.emit()
		if not Game.get_orders(5).steps.is_empty():
			fail("cancel failed")
			return
		main.reform_button.pressed.emit()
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
