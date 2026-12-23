extends RefCounted
var main: Node
var tree: SceneTree
var failed := false
var photos := false
var example := false

func run(node: Node,args: Dictionary):
	main = node
	tree = node.get_tree()
	photos = args.has("photos")
	example = args.has("generate-example")
	start.call_deferred()

func check(ok: bool, msg: String):
	if not ok:
		push_error(msg)
		failed = true

func photo(tag: String):
	if not photos: return
	await RenderingServer.frame_post_draw
	tree.root.get_texture().get_image().save_png("res://../ranks-"+tag+".png")

func audit(sim):
	var old := {}
	var minimum := INF
	var peak := 0
	for frame in sim.history:
		var points := PackedVector2Array()
		var radii := PackedFloat32Array()
		var teams := PackedInt32Array()
		var sides := PackedInt32Array()
		var depths := PackedInt32Array()
		for id in frame:
			var row: Dictionary = frame[id]
			var tally := [0,0,0,0]
			for side in row.sides:
				if side>=0: tally[side]+=1
			check(tally==row.counts,"Tally mismatch")
			points.append_array(row.p)
			sides.append_array(row.sides)
			depths.append_array(row.depths)
			for i in row.p.size():
				teams.append(id)
				radii.append(row.r)
		var current := {}
		var matched := {}
		for i in points.size():
			for j in range(i+1,points.size()):
				var distance := points[i].distance_to(points[j])
				var sum := radii[i]+radii[j]
				minimum = minf(minimum,distance-sum)
				if teams[i]==teams[j] or distance>sum*1.16: continue
				var key := Vector2i(i,j)
				current[key] = old.get(key,0)+1
				if current[key]<6: continue
				for k in [i,j]:
					var other := i+j-int(k)
					if not matched.has(k) or distance<points[k].distance_to(points[matched[k]]):
						matched[k] = other
		for i in points.size():
			if not matched.has(i):
				if depths[i]==0:
					check(sides[i]==-1,"Transient counted")
					continue
				var linked := false
				for j in points.size():
					if teams[i]==teams[j] and depths[j]==depths[i]-1 and points[i].distance_to(points[j])<=(radii[i]+radii[j])*1.16:
						linked = true
						break
				check(linked and depths[i]>=2 and depths[i]<=Game.state.units[teams[i]].fighting_ranks and sides[i]>=0,"Invalid support")
				continue
			check(depths[i]==1,"Direct fighter misclassified")
			var angle := (points[matched[i]]-points[i]).angle()
			angle = absf(angle_difference(Game.state.units[teams[i]].rot,angle))
			check((sides[i]==0)==(angle<=PI/4) and (sides[i]==3)==(angle>=3*PI/4),"Facing mismatch")
		peak = maxi(peak,matched.size())
		old = current
	print("audit minimum separation ",minimum," peak ",peak)
	check(minimum>=-0.0003 and peak>0,"Solver overlap or no contact")

func start():
	await tree.process_frame
	var st := Game.state
	print("RANKS enabled ",Server.soldier_mode," phase ",st.phase," units ",st.units.size())
	check(st.units.size()==4,"Missing demo")
	if example:
		var path := "res://Soldier encounters.bmsave"
		if not FileAccess.file_exists(path):
			check(Game.save_scenario(path)=="","Save demo")
		check(Game.load_scenario(path)=="Scenario loaded.","Reload demo")
		st = Game.state
		check(Server.soldier_mode and st.units[2].soldiers==40 and st.orders[1].steps.size()==1,"Scenario settings")
	await photo("plot")
	main.tabs.current_tab = 1
	main.board.select(1)
	await tree.process_frame
	await photo("editor")
	check(st.units[1].fighting_ranks==2,"Default fighting ranks")
	Game.gm_set_unit_field(1,"fighting_ranks",3)
	check(st.units[1].fighting_ranks==3,"Fighting ranks edit")
	Game.gm_set_unit_field(1,"fighting_ranks",2)
	Game.gm_set_unit_field(1,"mass",7)
	check(st.units[1].mass==7,"Mass edit")
	Game.gm_set_unit_field(1,"mass",10)
	main.tabs.current_tab = 0
	main.board.select(-1)
	await tree.process_frame
	var start_time := Time.get_ticks_usec()
	Game.resolve_turn()
	var run = Server.rank_run
	print("resolved ",Time.get_ticks_usec()-start_time," us ticks ",run.history.size()," fights ",run.fights)
	for uid in st.units:
		print(uid," ",st.units[uid].name," ",st.units[uid].pos)
	check(run.fights["1:2"].through,"No crossing")
	check(run.fights["3:4"].push>20 and not run.fights["3:4"].through,"No pushback")
	if not photos:
		Server._move_timer.stop()
		var baseline = run.history.duplicate(true)
		audit(run)
		Server._move_timer.start(Server._sent_t-3.2+Server.MOVE_GRACE)
		Game.pause_action("pause")
		check(st.phase=="paused" and run.history.size()<baseline.size(),"Pause")
		Game.pause_action("resume")
		check(run.history==baseline,"Pause diverged")
		Game.abort_to_plot()
		check(st.turn==1 and st.phase=="plot" and st.units[1].pos==Vector2(180,161),"Rollback")
		Game.resolve_turn()
		run = Server.rank_run
		check(run.history==baseline,"Replay")
	if photos:
		main.board.set_process(false)
		main.board._tl_t = minf(3.57,Server._sent_t)
		main.board.queue_redraw()
		await tree.process_frame
		await photo("move")
		var row := 1
		for uid in st.units:
			for col in 4:
				var cell: Label = main.rank_table.get_child(row*main.rank_table.columns+col+1)
				check(cell.text==str(main.board.rank_frame()[uid].counts[col]),"Display mismatch")
			row+=1
		main.board.set_process(true)
		for sample in 10:
			await RenderingServer.frame_post_draw
			for uid in st.units:
				for col in 4:
					var cell: Label = main.rank_table.get_child(uid*main.rank_table.columns+col+1)
					check(cell.text==str(main.board.rank_frame()[uid].counts[col]),"Playback mismatch")
	Server._move_timer.stop()
	Server.movement_finished()
	print("phase ",st.phase," engagements ",st.engagements.size())
	check(st.phase=="melee" and st.engagements.size()==2,"GM encounters")
	for e in st.engagements:
		print(e.rank_note," ",e.ranks)
	while st.phase=="melee":
		var e: Dictionary = st.engagements[st.eng_index]
		check(main.board._choose_fight(main.board._fight_markers(Game.pending_melees())[0]),"Map selection")
		await tree.process_frame
		await photo("gm"+str(st.eng_index))
		Game.apply_melee({"skip":st.eng_index!=0,"a_org":0.25,"a_mor":0.0,"b_org":0.0,"b_mor":0.0})
		if st.phase=="melee" and st.selected_melee==e.ruling_id: break
	print("after ",st.phase," turn ",st.turn)
	check(st.phase=="plot" and st.turn==2,"Next turn")
	check(st.units[2].org==2.75,"GM damage")
	if not photos:
		Game.resolve_turn()
		for id in st.units:
			var initial = Server.rank_run.history[0][id].p
			var last = run.history.back()[id].p
			for i in initial.size(): check(initial[i].distance_to(last[i])<0.001,"Lost position")
		Game.abort_to_plot()
	print("RANKS ", "FAIL" if failed else "PASS")
	tree.quit(int(failed))
