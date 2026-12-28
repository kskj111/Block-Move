extends RefCounted

var main: Node
var failed := false

func run(node: Node, _args: Dictionary):
	main = node
	if _args.has("join"): network.call_deferred(_args.side)
	else: start.call_deferred()

func check(value: bool, label: String):
	if not value:
		failed = true
		push_error(label)

func start():
	var tree := main.get_tree()
	await tree.process_frame
	await tree.process_frame
	var st := Game.state
	var board = main.board
	var ppm: float = board._ppm()
	var pos := Vector2(400,400)
	var uid := Game.add_unit("red",pos)
	var u: Dictionary = st.units[uid]
	u.merge({"rot":0.0,"w":6.0,"d":6.0,"soldiers":36,"magnitude":6,"move":15.0},true)
	var center := pos+Vector2.RIGHT*ppm*5
	var poly := PackedVector2Array()
	for offset in [Vector2(-2,-2),Vector2(2,-2),Vector2(2,2),Vector2(-2,2)]:
		poly.append(center+offset*ppm)
	var zid := Game.add_zone("building",poly)
	Game.gm_set_zone_field(zid,"frontage",1)
	Game.gm_set_zone_field(zid,"height",2)
	board.set_mode("orders")
	board.select(uid)
	var sp: Vector2 = (center-board.cam.position)*board._zoom()+board.get_viewport_rect().size*0.5
	board._right_press(sp)
	check(board._building_menu.visible and board._building_menu.item_count==4,"four right-click orders")
	board._building_menu.hide()
	board._enter_buildings(3)
	var steps: Array = Game.get_orders(uid).steps
	check(steps.size()==1 and steps[0].get("buildings")==[zid],"server stores building order")
	await tree.process_frame
	await tree.process_frame
	Game.resolve_turn()
	if st.phase=="move":
		Server._move_timer.stop()
		Server.movement_finished()
	check(st.units.size()==2 and u.soldiers==12 and u.magnitude==2,"split on arrival")
	for id in st.units:
		if id!=uid: check(st.units[id].soldiers==24 and st.units[id].magnitude==4,"detachment strength")
	print("BUILDING ", "FAIL" if failed else "PASS")
	tree.quit(int(failed))

# Run against an empty loopback server with auto-resolve off.
func until(condition: Callable, label: String) -> bool:
	for i in 250:
		if condition.call(): return true
		await main.get_tree().create_timer(0.05).timeout
	check(false,label)
	main.get_tree().quit(1)
	return false

func network(side: String):
	if not await until(func(): return Game.role==side,"join"): return
	var ppm: float = main.board._ppm()
	var pos := Vector2(400,400)
	var center := pos+Vector2.RIGHT*ppm*5
	if side=="gm":
		Game.add_unit("red",pos)
		if not await until(func(): return Game.state.units.has(1),"create"): return
		var stats := {"rot":0.0,"w":6.0,"d":6.0,"soldiers":36,"magnitude":6,"move":15.0}
		for key in stats: Game.gm_set_unit_field(1,key,stats[key])
		var poly := PackedVector2Array()
		for corner in [Vector2(-2,-2),Vector2(2,-2),Vector2(2,2),Vector2(-2,2)]:
			poly.append(center+corner*ppm)
		Game.add_zone("building",poly)
		if not await until(func(): return not Game.state.zones.is_empty(),"zone"): return
		Game.gm_set_zone_field(2,"frontage",1)
		if not await until(func(): return Game.state.locked.red,"orders locked"): return
		check(Game.get_orders(1).steps[0].entry==3,"network entry policy")
		Game.resolve_turn()
	else:
		if not await until(func(): return not Game.state.zones.is_empty() and Game.state.zones[0].frontage==1,"frontage"): return
		main.board.select(1)
		var sp: Vector2 = (center-main.board.cam.position)*main.board._zoom()+main.board.get_viewport_rect().size*0.5
		main.board._right_press(sp)
		main.board._building_menu.hide()
		main.board._enter_buildings(3)
		Game.set_lock("red",true)
	if not await until(func(): return Game.state.units.size()==2,"split"): return
	check(Game.state.units[1].soldiers==12 and Game.state.units[3].soldiers==24,"network sizes")
	check(Game.state.units[1].garrison.cells.size()==12 and Game.state.units[3].magnitude==4,"network formation")
	print("BUILDING NET ",side," ", "FAIL" if failed else "PASS")
	main.get_tree().quit(int(failed))
