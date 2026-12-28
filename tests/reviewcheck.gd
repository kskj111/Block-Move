extends RefCounted

var failed := false

func check(ok: bool, label: String):
	if not ok:
		failed = true
		push_error(label)
	print("REVIEW ",label," ",ok)

func run(main: Node, _args: Dictionary):
	start.call_deferred(main)

func start(main: Node):
	await main.get_tree().process_frame
	var image := Image.create(640,480,false,Image.FORMAT_RGB8)
	var bytes := image.save_png_to_buffer()
	var st := Game.state
	var uid := Game.add_unit("red",Vector2(1400,900))
	var poly := PackedVector2Array([Vector2(1100,800),Vector2(1200,800),Vector2(1175,850)])
	Game.add_zone("rough",poly)
	Game.set_orders(uid,{"steps":[{"p":Vector2(1550,900),"face":0.0,"back":false}]})
	var saved := st.duplicate(true)
	main._dlg_action = "map"
	main._on_file("res://cancel.png")
	var dialog := main.map_status.get_child(-1) as ConfirmationDialog
	check(dialog != null and dialog.visible,"map confirmation")
	if dialog:
		dialog.canceled.emit()
		await main.get_tree().process_frame
	check(not st.map.has_image,"cancel preserves board")
	check(Server.load_map_bytes(bytes,"png")=="","replacement loads")
	check(st.map.w==2000 and st.map.h==1400 and st.units[uid].pos==Vector2(1400,900) and st.orders==saved.orders and st.zones==saved.zones,"board, unit, route and terrain retained")
	Game.resolve_turn()
	Server._move_timer.stop()
	check(st.phase=="move" and Server.rank_run.groups[uid].n==30,"live 30 soldier group")
	for phase in ["calculating","move","paused","missile","melee","pursue","recover"]:
		st.phase = phase
		var zid: int = st.zones[0].id
		Server.set_zone_field(1,zid,"height",9)
		Server.add_zone(1,"rough",poly)
		Server.marker_zones(1,[{"type":"rough","poly":poly}],{})
		Server.erase_zones(1,poly)
		Server.merge_zones(1,[zid])
		Server.delete_zone(1,zid)
		Server.delete_zones(1,[zid])
		check(st.zones==saved.zones,"locked terrain "+phase)
		if phase in ["missile","melee","move","pursue"]:
			Server.peers[42] = {"role":"spectator"}
			Server.pause_action(42,"pause")
			if phase in ["missile","melee"]:
				Server.peers[42].role = "red"
				Server.pause_action(42,"pause")
			Server.peers.erase(42)
			check(st.phase==phase,"pause permissions "+phase)
		Server.set_unit_field(1,uid,"soldiers",120)
		Server.set_unit_field(1,uid,"role","commander")
		Server.place_units(1,[{"id":uid,"pos":Vector2.ZERO}])
		Server.delete_unit(1,uid)
		Server.load_demo(1)
		var add := Server.add_unit(1,"red",Vector2.ONE)
		var copy := Server.duplicate_unit(1,uid)
		check(st.units.size()==1 and st.units.has(uid) and st.units[uid].soldiers==30 and st.units[uid].pos!=Vector2.ZERO and add==-1 and copy==-1,"locked "+phase)
	st.phase = "move"
	var u: Dictionary = st.units[uid]
	Server._take_casualty(uid,"regression")
	var count: int = u.soldiers
	check(count<30 and count==Server.rank_run.groups[uid].n and Server.rank_positions[uid].offsets.size()==count,"live casualty fits allocated slots")
	var invalid := u.duplicate(true)
	invalid.soldiers = 120
	var layout: Dictionary = Server.rank_run.reduce_strength(invalid,Server.Sim.make_world(st).ppm)
	check(layout.offsets.size()==count,"stale sheet cannot grow group")
	Game.abort_to_plot()
	Game.gm_set_unit_field(uid,"soldiers",120)
	check(Game.state.units[uid].soldiers==120,"plot edits restored")
	var square: Dictionary = Game.state.units[uid]
	square.formation = "square"
	square.erase("square_pitch")
	Game.gm_set_unit_field(uid,"w",4.0)
	check(square.get("square_pitch",0.0)>0,"legacy square edit")
	square.prior_depth = 3
	var pitch: float = square.square_pitch
	Game.gm_set_unit_field(uid,"role","commander")
	Game.gm_set_unit_field(uid,"role","melee")
	check(square.formation=="square" and square.get("square_pitch")==pitch and square.get("prior_depth")==3,"square survives commander role switch")
	for broken in [{"units":{1:{"mass":INF}}},{"units":{1:{"role":[]}}},{"units":{1:{"org":NAN}}},
		{"zones":[{"vision":INF}]},{"zones":[{"poly":PackedVector2Array([Vector2.INF])}]},{"map":{"w":0}},{"units":{1:{"soldiers":121}}},{"groups":[42]},{"orders":{1:{"steps":[{}]}}}]:
		var file := StreamPeerBuffer.new()
		file.put_var({"magic":"BlockMove","state":broken})
		var old := Server.state.duplicate(true)
		check(Server.load_scenario_bytes(file.data_array)!="" and Server.state==old,"invalid save preserves game")
	var placed := Server.add_unit(1,"red",Vector2(2300,1700))
	check(Game.state.units[placed].pos==Vector2(2000,1400),"new position clamped")
	check(Server.add_unit(1,"red",Vector2(NAN,0))==-1,"invalid position rejected")
	for path in ["res://block move units.bmsave","res://Soldier encounters.bmsave"]:
		check(Game.load_scenario(path)=="Scenario loaded." and not Game.state.units.is_empty(),path)
	Game.state.units.clear()
	Game.state.zones.clear()
	Game.state.orders.clear()
	Game.state.map.has_image = false
	check(Server.load_map_bytes(bytes,"png",0,Vector2i(3200,2400))=="" and Game.state.map.w==3200 and Game.state.map.h==2400,"first upload retains source dimensions")
	print("REVIEW ", "FAIL" if failed else "PASS")
	main.get_tree().quit(int(failed))
