extends RefCounted
var failed := false

func check(ok: bool, label: String):
	if not ok: failed = true
	print("POPUP ", "PASS " if ok else "FAIL ", label)

func run(main: Node, args: Dictionary):
	start.call_deferred(main,args)

func mouse(main: Node, at: Vector2, click := false):
	var motion := InputEventMouseMotion.new()
	motion.position = at
	main.get_viewport().push_input(motion,true)
	if click:
		for down in [true,false]:
			var button := InputEventMouseButton.new()
			button.position = at
			button.pressed = down
			button.button_index = MOUSE_BUTTON_LEFT
			main.get_viewport().push_input(button,true)

func capture(main: Node, menu: Control, file: String):
	await RenderingServer.frame_post_draw
	var image := main.get_viewport().get_texture().get_image()
	image.get_region(Rect2i(menu.area.grow(105))).save_png("res://.godot/"+file+".png")

func start(main: Node,args: Dictionary):
	var tree := main.get_tree()
	main.get_window().size = Vector2i(1600,900)
	await tree.process_frame
	main.board.fit_view()
	Game.gm_set_auto_resolve(false)
	var a := Game.add_unit("red",Vector2(780,600))
	var b := Game.add_unit("blue",Vector2(960,600))
	var board = main.board
	board.select(a)
	await tree.process_frame
	var at: Vector2 = board.get_canvas_transform()*Game.state.units[b].pos
	var menu = board._alter_menu
	check(board._order_menu(at) and menu.item_count==8 and menu.get_item_text(0)=="Charge enemy unit" and menu.get_item_text(1)=="Chase unit" and menu.get_item_text(2)=="Harass" and menu.get_item_text(7)=="Add to Harassment Targets","charge and persistent chase")
	await tree.process_frame
	if args.has("photos"): await capture(main,menu,"charge")
	var first: Vector2 = menu.area.position+Vector2(80,menu.row_height*0.5)
	mouse(main,first+Vector2(0,menu.row_height),true)
	check(not menu.visible and Game.get_orders(a).get("chase",false) and Game.get_orders(a).charge==b,"chase click")
	var own_at: Vector2 = board.get_canvas_transform()*Game.state.units[a].pos
	check(board._order_menu(own_at) and menu.get_item_text(1)=="Cancel chase","cancel chase menu")
	menu.id_pressed.emit(board.CANCEL_CHASE)
	menu.hide()
	check(not Game.get_orders(a).has("charge") and not Game.get_orders(a).has("chase"),"cancel chase click")
	board._order_menu(at)
	menu.id_pressed.emit(board.CHASE)
	menu.hide()
	board.undo_step()
	check(not Game.get_orders(a).has("chase") and not Game.get_orders(a).has("charge"),"undo clears chase")
	board._order_menu(at)
	await tree.process_frame
	mouse(main,first,true)
	check(not menu.visible and Game.get_orders(a).get("charge")==b,"charge click")
	board.clear_orders()
	board.select(-1)
	board._right_press(board.get_canvas_transform()*Game.state.units[a].pos)
	check(menu.visible and menu.item_count==1 and menu.get_item_text(0)=="Inspect","right-click without a selection")
	mouse(main,menu.area.get_center(),true)
	check(board.sel_unit==a and main.inspector.is_visible_in_tree(),"Inspect selects and opens the report")
	main.close_side.pressed.emit()
	var center := Vector2(920,490)
	var poly := PackedVector2Array()
	for corner in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]:
		poly.append(center+corner*50)
	var zid := Game.add_zone("building",poly)
	board.set_mode("orders")
	board.select(a)
	await tree.process_frame
	menu = board._building_menu
	check(board._pick_building(board.get_canvas_transform()*center,false) and menu.item_count==4,"building choices")
	await tree.process_frame
	var point: Vector2 = menu.area.position+Vector2(120,2.5*menu.row_height)
	mouse(main,point)
	if args.has("photos"): await capture(main,menu,"building")
	mouse(main,point,true)
	var steps: Array = Game.get_orders(a).steps
	check(not menu.visible and not steps.is_empty() and steps.back().get("entry")==2 and steps.back().get("buildings")==[zid],"building click")
	menu.open_at(Vector2(1599,899),true)
	check(menu.area.end.x<=1600 and menu.area.end.y<=900,"bottom right clamp")
	mouse(main,Vector2(100,100),true)
	check(not menu.visible and board.sel_unit==a,"dismiss without board click")
	tree.quit(int(failed))
