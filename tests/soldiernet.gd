extends RefCounted

# Start a loopback --server --rank-demo --auto-resolve=false and join with
# --soldiernet --side=gm, red and blue. Each runs the normal client HUD.
var main: Node
var tree: SceneTree
var failed := false
var timelines := 0
var original_frames: Array = []
var last_momentum := 0.0
var carried_momentum := -1.0
var port: int
var role := ""

func run(node: Node, args: Dictionary):
	main = node
	tree = node.get_tree()
	role = args.side
	port = int(args.port)
	Game.timeline_started.connect(on_playback)
	Game.state_changed.connect(record_carry)
	start.call_deferred()

func record_carry():
	# Turn 2 and the GM's subsequent edit can arrive in the same frame.
	if carried_momentum<0 and Game.state.get("turn")==2:
		carried_momentum = Game.state.units[4 if role=="blue" else 3].momentum

func check(ok: bool, label: String):
	if not ok:
		failed = true
		push_error(label)
	print(role," ",label," ",ok)

func until(condition: Callable, label: String) -> bool:
	for i in 320:
		if condition.call(): return true
		await tree.create_timer(0.05).timeout
	check(false,label+" timed out in "+Game.state.phase)
	tree.quit(1)
	return false

func on_playback(tl: Dictionary):
	timelines += 1
	if not tl.has("rank_frames"):
		check(false,"missing soldier frames")
		return
	var frames: Array = tl.rank_frames
	if Game.state.turn==2:
		check(not frames.is_empty() and frames[0].has(3),"volley pause positions")
		return
	var own := 4 if role=="blue" else 3
	# A splinter pause ends the first segment. The continuation can be
	# short and need not contain another melee or a fresh acceleration.
	# The continuation includes the previous interpolation key. A reconnect
	# partway through the first segment is still checked against that replay.
	var continuation: bool = timelines>1 and tl.rank_start>=original_frames.size()-2
	check(not frames.is_empty() if continuation else frames.size()>100,"received movement")
	if timelines == 1:
		original_frames = frames
		check(frames[0][own].momentum==0,"initial momentum")
	else:
		check(tl.rank_start > 0 and tl.rank_start == int(tl.offset*30),"resume excludes played history")
		if not continuation: check(frames[0][own].momentum>0,"momentum retained at cut")
		if tl.rank_start<original_frames.size():
			check(frames[0][own].momentum==original_frames[tl.rank_start][own].momentum,"momentum matches original replay")
	last_momentum = frames[-1][own].momentum
	if not continuation:
		check(frames.any(func(frame):return frame[own].momentum>0),"momentum gained")
		if role=="blue": check(last_momentum==0,"momentum exhausted in melee")
	var fighting := false
	for frame in frames:
		if role!="gm" and frame.has(5):
			check(false,"hidden soldier")
			break
		for row in frame.values():
			if row.counts.max()>0: fighting = true
	if not continuation: check(fighting,"contact counts")
	print("history ",hash(frames.map(func(frame): return frame[4 if role=="blue" else 3].p)))

func start():
	if not await until(func():return Game.role==role and Game.state.units.has(1),"join"): return
	if role=="gm":
		Game.add_unit("purple",Vector2(500,650))
		Game.add_unit("purple",Vector2(460,650))
		if not await until(func():return Game.state.units.has(6),"commander created"): return
		Game.edit_orders({5:{"steps":[{"p":Game.state.units[5].pos,"face":null,"back":false,"brace_order":true}]}})
		Game.gm_set_unit_field(6,"role","commander")
		Game.gm_set_unit_field(6,"hold",0.5)
		Game.gm_set_unit_field(6,"stamina",0.0)
		await tree.process_frame
		Game.edit_orders({6:{"steps":[],"attach":5}})
		if not await until(func():return Game.get_orders(6).get("attach")==5,"commander orders"): return
		Game.gm_set_unit_field(3,"fighting_ranks",3)
		Game.gm_set_unit_field(3,"shooting_ranks",4)
		Game.gm_set_unit_field(3,"half_damage_back",true)
		Game.gm_set_unit_field(3,"acceleration",0.7)
		Game.gm_set_unit_field(3,"org",1.5)
		Game.gm_set_spot(0.1)
		if not await until(func():return Game.state.locked.red and Game.state.locked.blue,"players ready"): return
		check(Game.state.units[6].move==20 and is_equal_approx(main.board.order_summary(6).move_left,8.0),"exhausted commander has 8 MU left after 2 MU march")
		var map_path := OS.get_environment("BLOCKMOVE_TEST_DIR").path_join("upload-map.png")
		var image := Image.create(3200,1600,false,Image.FORMAT_RGB8)
		image.save_png(map_path)
		Game.load_map_image(map_path)
		if not await until(func():return Game.state.map.has_image and Game.transfer_status()=="","map upload"): return
		check(Game.state.map.w == 1000 and Game.state.map.h == 660 and Game.map_texture.get_width()==2048,"resized art retains board")
		check(Game.state.units[3].half_damage_back and Game.state.units[3].shooting_ranks==4,"GM fields")
		check(Game.state.units[3].yield_allies and not Game.state.units[4].yield_allies,"player yield setting")
		check(Game.state.units[3].snap and Game.state.units[3].max_frontage and not Game.state.units[4].max_frontage,"player melee options")
		print("orders ",Game.get_orders(3))
		check(Game.get_orders(3).steps.size()==3 and Game.get_orders(3).steps[0].density_order==6 and Game.get_orders(3).steps[1].shape_order=="wedge","received player route")
		check(Game.get_orders(4).steps[0].has("reform"),"received reform")
		Game.resolve_turn()
	else:
		if not await until(func():return Game.state.map.spot_mu>0,"fog"): return
		var uid := 3 if role=="red" else 4
		check(not Game.state.units.has(5) and not Game.get_orders(7-uid).steps.size(),"private orders and fog")
		main.board.select(uid)
		main.board.clear_orders()
		if role=="red":
			main.yield_allies.button_pressed = true
			main.seek_flanks.button_pressed = true
			main.max_frontage.button_pressed = true
			check(main.density_pick.is_item_disabled(8),"org setting")
			main.density_pick.item_selected.emit(6)
			main.formation_pick.item_selected.emit(2)
			main.board._commit_group(main.board._build_leg(Vector2(730,492),false))
		else:
			Game.edit_orders({4:{"steps":[{"p":Vector2(250,492),"face":PI,"back":false,"reform":10,"rush":true}]}})
		Game.set_lock(role,true)
		if not await until(func():return Game.state.locked[role],"locked"): return
	if not await until(func():return Game.state.phase=="move" and timelines>0,"movement"): return
	check(not main.board.rank_frame().is_empty(),"render frame")
	if role!="gm": check(not Game.state.get("rank_frame",{}).has(5),"hidden final positions")
	if role=="gm":
		var roster: int = Game.state.units[3].soldiers
		Server.rpc_id(1,"c_gm_fields",[["unit",3,"soldiers",120]])
		# Red changes density and shape before advancing. A faster server
		# can still be dressing the ranks at a fixed wall-clock deadline.
		if not await until(func():return main.board.rank_frame().get(3,{}).get("momentum",0)>0,"red advancing"): return
		await tree.create_timer(0.15).timeout
		check(Game.state.units[3].soldiers == roster,"server rejected active edit")
		Game.pause_action("pause")
		if not await until(func():return Game.state.phase=="paused","pause"): return
		check(main.board.rank_frame()[1].p==Game.state.rank_frame[1].p,"paused pose")
		check(Game.state.get("brace_paid",{}).has(5) and is_equal_approx(Game.state.budgets.get(5,-1),0.5),"brace retained through pause")
		await tree.create_timer(0.25).timeout
		Game.pause_action("resume")
	if not await until(func():return timelines==2 and Game.state.phase=="move","resume"): return
	if role=="blue":
		Game.leave()
		Game.session_ended.emit("Test reconnect")
		await tree.create_timer(0.4).timeout
		Game.connect_to("127.0.0.1",port,"Blue",role,"")
		if not await until(func():return timelines==3 and Game.state.phase=="move","rejoin"): return
		check(main.board._tl_t>0.3 and main.board.rank_frame().has(4),"joined mid-movement")
	if role=="gm":
		while true:
			if not await until(func():return Game.state.phase in ["paused","melee"],"split or melee"): return
			if Game.state.phase=="melee": break
			check(Game.state.units.values().any(func(u):return u.get("is_splinter",false)),"splinter pause")
			Game.pause_action("resume")
			if not await until(func():return Game.state.phase!="paused","resume after split"): return
	if not await until(func():return Game.state.phase=="melee","melee"): return
	if role=="gm":
		check(not Game.state.units.has(6) and Game.state.units[5].get("commander",{}).get("hold")==0.5,"commander attached after rewind")
		check(Game.state.engagements.size()>=1 and Game.state.engagements[0].has("rank_note"),"GM report")
		if OS.get_cmdline_user_args().has("--expect-strength"):
			check(Game.state.engagements.any(func(e): return e.has("a_strength") and e.a_strength.total>0),"GM participation report")
		check(Game.state.units[3].formation=="wedge" and Game.state.units[3].density==6,"applied formation")
		await tree.create_timer(0.45).timeout
		while Game.state.phase=="melee":
			var id: int = Game.pending_melees()[0].ruling_id
			Game.select_melee(id)
			if not await until(func():return Game.state.selected_melee==id,"selection"): return
			var target: int = Game.selected_melee().b
			Game.apply_melee({"a_org":Game.state.units[target].org,"a_mor":0.0,"b_org":0.0,"b_mor":0.0})
			if not await until(func():return Game.state.phase!="melee" or Game.state.selected_melee!=id,"ruling"): return
	else:
		check(Game.state.engagements.all(func(e): return not e.has("a_strength") and not e.has("b_strength")),"private participation")
	if not await until(func():return Game.state.turn==2,"turn 2"): return
	check(is_equal_approx(carried_momentum,last_momentum),"final playback momentum carries over (%s vs %s)" % [carried_momentum,last_momentum])
	if role=="gm": check(Game.state.units.values().any(func(u):return u.casualties==1 and u.soldiers<40),"casualty markers")
	check(Game.state.rank_positions.has(3 if role=="red" else 4),"carry positions")
	if role!="gm": check(not Game.state.rank_positions.has(5),"private offsets")
	if role=="gm":
		var path := OS.get_environment("BLOCKMOVE_TEST_DIR").path_join("net-ranks-%d.bmsave"%port)
		var baseline: int = Game.state.units[3].expected_fighters
		var saved: Dictionary = Game.state.rank_positions.duplicate(true)
		Game.gm_set_unit_field(3,"momentum",3.25)
		if not await until(func():return Game.state.units[3].momentum==3.25,"save nonzero momentum"): return
		var momentum: float = Game.state.units[3].momentum
		check(Game.save_scenario(path)=="","save")
		Game.delete_unit(5)
		if not await until(func():return not Game.state.units.has(5),"delete"): return
		check(Game.load_scenario(path)=="","upload")
		if not await until(func():return Game.state.units.has(5) and Game.transfer_status()=="","reload"): return
		check(Game.state.units[5].get("commander",{}).get("id")==6 and Game.state.units[5].morale_max==4,"restored commander")
		check(Game.state.units[3].expected_fighters==baseline,"baseline survives reform, casualties and reload")
		check(Game.state.units[3].yield_allies,"yield survives turn and reload")
		check(Game.state.units[3].snap and Game.state.units[3].max_frontage,"melee options survive turn and reload")
		check(momentum>0 and Game.state.units[3].momentum==momentum and is_equal_approx(Game.state.units[3].acceleration,0.7),"restored momentum")
		check(Game.state.rank_positions==saved and Game.state.log.size()==Game.state.log_visibility.size(),"restored positions and log")
		Game.gm_set_spot(0.0)
		Game.gm_place_units([{"id":3,"pos":Vector2(180,492),"rot":0.0},{"id":4,"pos":Vector2(290,492),"rot":PI}])
		Game.gm_set_unit_field(3,"role","missile")
		Game.gm_set_unit_field(3,"formation","line")
		Game.gm_set_unit_field(3,"rank_depth",4)
		Game.gm_set_unit_field(3,"shooting_ranks",2)
		Game.set_orders(3,{"steps":[],"fire":{"mode":"target","target":4}})
		Game.edit_orders({5:{"detach":true}})
		Game.resolve_turn()
		if not await until(func():return Game.state.phase=="missile","volley"): return
		check(Game.state.units.has(6) and not Game.state.units[5].has("commander") and Game.state.units[5].morale_max==3,"detach before volley")
		var shot: Dictionary = Game.state.missile_report[0]
		check(shot.shooters.half>0 and shot.shooters.scale<1.0,"missile profile")
		Game.apply_missile(Game.state.missile_report)
		if not await until(func():return Game.state.units[3].ammo==4,"volley applied"): return
		Game.abort_to_plot()
		if not await until(func():return Game.state.phase=="plot","abort"): return
		check(Game.state.turn==2 and Game.state.units[3].ammo==5,"rollback")
		check(Game.state.units[5].has("commander") and not Game.state.units.has(6) and Game.get_orders(5).get("detach",false),"restore pending detach")
		Game.gm_set_unit_field(3,"mass",10.25)
		Game.gm_set_unit_field(3,"momentum",11.75)
		Game.gm_set_unit_field(3,"acceleration",12.5)
		if not await until(func():return Game.state.units[3].acceleration==12.5,"fractional field replication"): return
		check(Game.state.units[3].mass==10.25 and Game.state.units[3].momentum==11.75,"fractional mass and momentum")
	print("SOLDIERNET ",role," ", "FAIL" if failed else "PASS")
	tree.quit(int(failed))
