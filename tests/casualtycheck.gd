extends RefCounted
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
var main: Node
var failed := false
var photos := false

func run(node: Node, _args: Dictionary):
	main = node
	photos = _args.has("photos")
	start.call_deferred()

func check(ok: bool, label: String):
	if not ok:
		failed = true
		push_error(label)

func start():
	var tree := main.get_tree()
	await tree.process_frame
	var st := Game.state
	var u: Dictionary = st.units[3]
	var original := u.duplicate(true)
	for spec in [[2,40,5],[6,120,5],[6,24,1]]:
		u.assign(original)
		Game.gm_set_unit_field(3,"soldiers",spec[1])
		Game.gm_set_unit_field(3,"magnitude",spec[0])
		for i in spec[0]:
			Server._take_casualty(3,"test")
			print("mag ",spec[0]," marker ",i+1," remaining ",u.soldiers," power ",Server._strength(u))
			check(u.soldiers==spec[1]-(i+1)*spec[2],"wrong loss")
			check(Server._strength(u)==(0.75 if i+1==spec[0] else 1.0),"wrong penalty")
		check(u.casualties==0 and u.magnitude==spec[0]-1,"threshold")
	for power in [0.5,0.25,0.0,0.0]:
		var previous: int = u.soldiers
		for i in u.magnitude: Server._take_casualty(3,"test")
		check(Server._strength(u)==power and u.soldiers==previous-roundi(0.25*previous),"second cycle and cap")
	Server._take_casualty(3,"test")
	check(not st.units.has(3),"annihilation")
	st.units[3] = original.duplicate(true)
	u = st.units[3]
	Game.gm_set_unit_field(3,"soldiers",30)
	Game.gm_set_unit_field(3,"magnitude",6)
	Game.gm_set_unit_field(3,"casualties",3)
	check(u.soldiers==26 and u.casualties==3,"cumulative rounding")
	Game.gm_set_unit_field(3,"casualties",0)
	check(u.soldiers==30,"edit correction")
	u.assign(original)
	u.soldiers = 40
	u.magnitude = 2
	Server._damage(3,u.org,u.morale)
	check(u.soldiers==30 and u.magnitude==1 and u.magnitude_lost==1,"two simultaneous markers")
	u.assign(original)
	u.soldiers = 40
	u.magnitude = 2
	u.casualties = 0
	for id in st.units: Game.set_orders(id,{"steps":[]})
	var foe: Dictionary = st.units[4]
	foe.pos = Vector2(290,492)
	foe.role = "missile"
	foe.ms_short_org = 3.0
	foe.ms_short_mor = 0.0
	foe.shooting_ranks = 120
	Game.set_orders(4,{"steps":[],"fire":{"mode":"target","target":3}})
	Game.resolve_turn()
	if st.phase=="move":
		Server._move_timer.stop()
		Server.movement_finished()
	check(st.phase=="missile","missile interruption")
	main.missile.review([4])
	main.missile._on_apply()
	Server._move_timer.stop()
	check(u.soldiers==35 and u.casualties==1,"missile loss")
	check(Server.rank_run.groups[3].n==35 and Server.rank_run.history[-1][3].p.size()==35,"live soldiers")
	check(Server.rank_run.history[-1][4].p.size()==30,"neighbor unaffected")
	Game.abort_to_plot()
	check(u.soldiers==40 and u.casualties==0 and u.org==3,"rollback")
	for i in 2: Server._take_casualty(3,"test")
	u.role = "missile"
	u.shooting_ranks = 120
	Game.set_orders(4,{"steps":[]})
	Game.set_orders(3,{"steps":[],"fire":{"mode":"target","target":4}})
	var ctx := Sim.start_move(st)
	Server._start_ranks(ctx)
	var shot: Dictionary = Sim.step_move(ctx,true).missile[0]
	check(shot.org==1.5 and shot.mor==0.75,"missile damage")
	u.shooting_ranks = 1
	u.rank_depth = 3
	ctx = Sim.start_move(st)
	Server._start_ranks(ctx)
	shot = Sim.step_move(ctx,true).missile[0]
	check(shot.org==0.5 and shot.mor==0.25,"stacked shooting penalty")
	Game.set_orders(3,{"steps":[]})
	foe.pos = Vector2(232,492)
	u.w = 9.0
	u.d = 3.0
	u.density = 10
	foe.density = 10
	foe.pos.x = 234
	main.board.select(3)
	Server.commit()
	if photos:
		await RenderingServer.frame_post_draw
		tree.root.get_texture().get_image().save_png("res://../ranks-loss.png")
	Game.resolve_turn()
	Server._move_timer.stop()
	Server.movement_finished()
	check(st.phase=="melee","melee phase")
	if st.phase=="melee":
		main.board._choose_fight(main.board._fight_markers(Game.pending_melees())[0])
		await tree.process_frame
		var key := "a" if Game.selected_melee().a==3 else "b"
		main.melee._rows[key].level.select(0)
		main.melee._fill(key)
		var engagement := Game.selected_melee()
		var enabled: bool = Server.rank_run.participation.enabled
		var expected_org := 2.25
		if enabled:
			var report: Dictionary = engagement[key+"_strength"]
			check(report.expected==27 and report.total==20,"20 of 27 expected fighters after magnitude loss")
			expected_org = 1.667
			var base := Server.melee_damage(engagement,key,u,foe,Defs.DMG_LEVELS[0],st.routers)
			check(base.before_org==2.25 and base.before_mor==0.75,"melee penalty before participation")
			check(is_equal_approx(main.melee._rows[key].org.value,expected_org) and is_equal_approx(main.melee._rows[key].mor.value,0.556),"scaled melee preview")
		else:
			check(main.melee._rows[key].org.value==2.25 and main.melee._rows[key].mor.value==0.75,"melee penalty")
		u["commander"] = {"shock_org":1.0,"shock_mor":0.5}
		foe["commander"] = {"hold":0.25}
		main.melee._fill(key)
		if enabled:
			var modified := Server.melee_damage(engagement,key,u,foe,Defs.DMG_LEVELS[0],st.routers)
			check(modified.before_org==3 and modified.before_mor==1,"melee Shock and Hold before participation")
			check(is_equal_approx(main.melee._rows[key].org.value,2.222) and is_equal_approx(main.melee._rows[key].mor.value,0.741),"scaled Shock and Hold")
		else:
			check(main.melee._rows[key].org.value==3 and main.melee._rows[key].mor.value==1,"melee Shock and Hold")
		u.erase("commander")
		foe.erase("commander")
		main.melee._fill(key)
		if photos:
			await RenderingServer.frame_post_draw
			tree.root.get_texture().get_image().save_png("res://../ranks-cas.png")
		await tree.process_frame
		var prior: float = foe.org
		main.melee._on_apply()
		print("before ",prior," after ",foe.org," ",st.log.slice(-7))
		check(is_equal_approx(prior-foe.org,expected_org),"melee applied once")
	print("CASUALTY ", "FAIL" if failed else "PASS")
	tree.quit(1 if failed else 0)
