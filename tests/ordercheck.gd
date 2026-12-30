extends RefCounted
const Sim = preload("res://scripts/sim.gd")
const Formation = preload("res://scripts/simulation/formation.gd")
var main: Node
var failed := false
var photos := false

func run(node: Node,args: Dictionary):
	main = node
	photos = args.has("photos")
	start.call_deferred()

func check(ok: bool,label: String):
	if not ok:
		failed = true
		push_error(label)

func start():
	var tree := main.get_tree()
	await tree.process_frame
	await tree.process_frame
	var st := Game.state
	var b = main.board
	var u: Dictionary = st.units[3]
	for id in st.units: Game.set_orders(id,{"steps":[]})
	b.select(3)
	var single := {"soldiers":1,"formation":"line","w":0.6,"d":0.6,"density":1}
	check(Sim.span(single).is_equal_approx(Vector2(0.6,0.6)),"lone soldier keeps its footprint")
	for form in ["line","wedge","square"]:
		var sample := u.duplicate()
		sample.density = 10
		Formation.change_formation(sample,form)
		var tight := Formation.layout(sample,20)
		var size := Sim.span(sample)
		var previous := 0.0
		for level in range(10,-1,-1):
			sample.density = level
			var shape := Formation.layout(sample,20)
			check(shape.pitch>previous and is_equal_approx(shape.r,tight.r),form+" spacing "+str(level))
			previous = shape.pitch
			if level==1:
				check(Sim.span(sample).is_equal_approx(size*3),form+" loose footprint")
				for i in tight.spots.size():
					check(shape.spots[i].is_equal_approx(tight.spots[i]*3),form+" loose slot "+str(i))
				var redrawn := Formation.layout(Formation.reformed(sample,20,6),20)
				check(is_equal_approx(redrawn.pitch,shape.pitch),form+" loose redraw")
	var trial := st.duplicate(true)
	trial.units[3].density = 10
	trial.units[3].pos = Vector2(500,330)
	trial.orders[3].steps = [{"p":trial.units[3].pos,"face":null,"back":false,"density_order":1}]
	var loose := Sim.start_move(trial)
	Server._start_ranks(loose)
	var before: float = loose.ranks.groups[3].r
	Sim.step_move(loose)
	var group: Dictionary = loose.ranks.groups[3]
	check(is_equal_approx(before,group.r),"density order keeps collision radius")
	for i in group.assignment:
		check(loose.ranks.p[i].distance_to(trial.units[3].pos+loose.ranks.local_slot[i])<1,"density order settled")
	for depth in [0,3]:
		var sample := u.duplicate()
		sample.rank_depth = depth
		var radius: float = Formation.layout(sample,20).r
		for form in ["wedge","square","wedge","line","square","line"]:
			Formation.change_formation(sample,form)
			check(is_equal_approx(Formation.layout(sample,20).r,radius),"soldier size in "+form+" depth "+str(depth))
	for spec in [[12.0,10],[10.01,10],[10.0,9],[8.0,8],[6.01,8],[6.0,7],[3.01,7],[3.0,6],[0.01,6],[0.0,5]]:
		var sample := {"org_max":12.0,"org":spec[0],"density":10,"cohesion":10}
		check(Formation.density(sample)==spec[1] and Formation.cohesion(sample)==spec[1],"cap "+str(spec))
	var wounded := {"org_max":4.0,"org":1.0}
	Formation.apply_change(wounded,{"density_order":9})
	check(Formation.density(wounded)==6,"damage before queued density")
	wounded.org = 4.0
	check(Formation.density(wounded)==9,"queued density after recovery")
	Game.gm_set_unit_field(3,"cohesion",10)
	Game.gm_set_unit_field(3,"density",10)
	Game.gm_set_unit_field(3,"org",1.5)
	await tree.process_frame
	check(main.density_pick.selected==7 and main.density_pick.is_item_disabled(8),"density cap menu")
	main.density_pick.item_selected.emit(6)
	check(u.density==10 and b.planned_unit(3).density==6,"density plotted")
	main.formation_pick.item_selected.emit(2)
	check(u.formation=="line" and b.planned_unit(3).formation=="wedge","queued wedge")
	check(is_equal_approx(b.order_summary(3).move_left,30),"wedge costs 1")
	b.undo_step()
	check(u.formation=="line" and b.planned_unit(3).formation=="line","undo switch")
	b.set_formation("wedge")
	b._commit_group(b._build_leg(Vector2(360,492),false))
	b.set_formation("square")
	print(Game.get_orders(3).steps)
	check(u.formation=="line" and b.planned_unit(3).formation=="square","queued square")
	check(b._move_group().is_empty(),"projected square holds")
	check(is_equal_approx(b.order_summary(3).move_left,20),"two switches plus nine MU")
	if photos:
		await RenderingServer.frame_post_draw
		tree.root.get_texture().get_image().save_png("res://../ranks-orders.png")
	var copy := st.duplicate(true)
	var ctx := Sim.start_move(copy)
	Server._start_ranks(ctx)
	var saved := Sim.checkpoint(ctx)
	Sim.step_move(ctx,false,0.1)
	print("start ",copy.units[3].formation," density ",copy.units[3].density)
	check(copy.units[3].density==6,"density applies on turn")
	Sim.step_move(ctx)
	print("end ",copy.units[3].formation," ",ctx.by_id[3].pos," remaining ",ctx.by_id[3].budget*31," ticks ",ctx.tick)
	check(copy.units[3].formation=="square" and ctx.by_id[3].pos.distance_to(Vector2(360,492))<1,"march then square")
	check(absf(ctx.by_id[3].budget*31-20)<0.15,"actual MU")
	check(ctx.ranks.groups[3].cohesion==7 and is_equal_approx(ctx.ranks.groups[3].fill,0.6),"effective stats")
	var baseline = ctx.ranks.history.duplicate(true)
	Sim.rewind_to(ctx,saved,0)
	check(copy.units[3].formation=="line" and copy.units[3].density==10 and not copy.units[3].has("square_pitch"),"rewind settings")
	Sim.step_move(ctx)
	check(ctx.ranks.history==baseline,"replay")
	b.clear_orders()
	Game.gm_set_unit_field(3,"formation","square")
	b.set_formation("line")
	check(b._move_group().has(3),"plotted exit permits march")
	b._commit_group(b._build_leg(Vector2(280,492),false))
	Game.resolve_turn()
	Server._move_timer.stop()
	print("exit ",u.formation," ",u.pos)
	check(u.formation=="line" and u.pos.distance_to(Vector2(280,492))<1,"exit then move")
	Game.abort_to_plot()
	check(u.formation=="square" and u.has("square_pitch"),"rollback")
	b.clear_orders()
	Game.gm_set_unit_field(3,"org",3.0)
	check(Formation.density(u)==10 and Formation.cohesion(u)==10,"recovered settings")
	Game.gm_set_unit_field(3,"formation","line")
	Game.gm_set_unit_field(3,"move",0.5)
	b.set_formation("square")
	check(Game.get_orders(3).steps.is_empty(),"insufficient budget refused")
	Game.gm_set_unit_field(3,"move",1.0)
	b.set_formation("square")
	check(is_zero_approx(b.order_summary(3).move_left),"last MU reserved")
	var limited := st.duplicate(true)
	var exact := Sim.start_move(limited)
	Server._start_ranks(exact)
	Sim.step_move(exact,true)
	check(limited.units[3].formation=="square" and is_zero_approx(exact.by_id[3].budget),"last MU switch")
	b.clear_orders()
	Game.gm_set_unit_field(3,"move",31.0)
	var enemy: Dictionary = st.units[4]
	enemy.role = "missile"
	enemy.pos = Vector2(290,492)
	enemy.ms_short_org = 1.5
	enemy.ms_short_mor = 0.0
	enemy.shooting_ranks = 120
	Game.set_orders(4,{"steps":[],"fire":{"mode":"target","target":3}})
	Game.resolve_turn()
	if st.phase=="move":
		Server._move_timer.stop()
		Server.movement_finished()
	check(st.phase=="missile","interrupted by volley")
	main.missile.review([4])
	await tree.process_frame
	main.missile._on_apply()
	Server._move_timer.stop()
	var g: Dictionary = Server.rank_run.groups[3]
	check(is_equal_approx(u.org,1.5) and g.cohesion==7 and is_equal_approx(g.fill,0.7),"mid-turn organization cap")
	check(u.density==10 and u.cohesion==10,"base values preserved")
	Game.abort_to_plot()
	print("ORDER ", "FAIL" if failed else "PASS")
	tree.quit(1 if failed else 0)
