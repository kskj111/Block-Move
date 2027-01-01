extends RefCounted

var failures := 0

func check(ok: bool,label: String):
	if not ok:
		push_error(label)
		failures += 1

func run(main: Node,_args: Dictionary):
	start.call_deferred(main)

func start(main: Node):
	var st := Server.state
	st.auto_resolve = false
	st.pause_after = false
	var a := Game.add_unit("red",Vector2(600,500))
	var b := Game.add_unit("red",Vector2(600,800))
	var foe := Game.add_unit("blue",Vector2(740,500))
	var second := Game.add_unit("blue",Vector2(740,800))
	for uid in [a,b]:
		st.units[uid].role = "missile"
		st.units[uid].rot = 0.0
	main.board.select_many([a,b],false)
	main.play_orders.refresh()
	var box: CheckBox = main.play_orders.toggles.skirmish
	check(not box.disabled and not box.button_pressed,"default off")
	box.button_pressed = true
	var popup: PopupMenu = main.play_orders.settings.get_popup()
	popup.id_pressed.emit(3)
	popup.id_pressed.emit(6)
	popup.id_pressed.emit(8)
	for uid in [a,b]:
		var o := Server.get_orders(uid)
		check(o.get("skirmish",false) and o.sk_range==3 and o.sk_radius==2 and o.sk_risk==0,"multi controls")
	main.board._set_fire({"mode":"target","target":foe})
	var shift := InputEventKey.new()
	shift.keycode = KEY_SHIFT
	shift.pressed = true
	Input.parse_input_event(shift)
	Input.flush_buffered_events()
	main.board._set_fire({"mode":"target","target":second})
	shift = shift.duplicate()
	shift.pressed = false
	Input.parse_input_event(shift)
	Input.flush_buffered_events()
	check(Server.get_orders(a).fire.get("targets",[])==[foe,second],"shift multi target")
	main.board.hold_fire()
	main.board.show_skirmish_hint(true)
	check(not main.board.skirmish_hint.is_empty(),"preview")
	main.board.show_skirmish_hint(false)
	var origin: Vector2 = st.units[a].pos
	for i in 3:
		Server.resolve_turn(1)
		for j in 16:
			match Server.state.phase:
				"move","pursue": Server.movement_finished()
				"recover": Server.apply_recovery(1,[])
				"plot": break
				_: break
		check(Server.state.turn==i+2,"complete turn "+str(i)+" "+Server.state.phase)
		var order := Server.get_orders(a)
		check(order.get("anchor")==origin and order.steps.is_empty() and order.get("skirmish",false),"standing order")
	check(Server.state.units[a].pos.x<origin.x,"autonomous retreat")
	main.board.select(a)
	main.play_orders.refresh()
	box.button_pressed = false
	check(not Server.get_orders(a).has("skirmish") and Server.get_orders(b).skirmish,"disable independently")
	print("SKIRMISHSOLO failures=",failures)
	main.get_tree().quit(failures)
