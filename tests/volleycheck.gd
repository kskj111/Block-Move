extends RefCounted

const Sim = preload("res://scripts/sim.gd")
var main: Node
var photos := false
var failed := false

func run(node: Node, args: Dictionary):
	main = node
	photos = args.has("photos")
	start.call_deferred()

func check(ok: bool, message: String):
	if not ok:
		push_error(message)
		failed = true

func sample(state: Dictionary, ranked := true) -> Array:
	var ctx := Sim.start_move(state.duplicate(true))
	if ranked: Server._start_ranks(ctx)
	return Sim.step_move(ctx,true).missile

func opening_sample(state: Dictionary) -> Dictionary:
	var ctx := Sim.start_move(state.duplicate(true))
	Server._start_ranks(ctx)
	return Sim._build_missile_report(ctx)[0]

func start():
	var tree := main.get_tree()
	await tree.process_frame
	var state := Game.state
	for id in state.units: Game.set_orders(id,{"steps":[]})
	var shooter: Dictionary = state.units[3]
	var target: Dictionary = state.units[4]
	check(shooter.shooting_ranks==2 and not shooter.half_damage_back,"editor defaults")
	Game.gm_set_unit_field(3,"role","missile")
	Game.gm_set_unit_field(3,"shooting_ranks",1)
	Game.gm_set_unit_field(3,"half_damage_back",true)
	check(shooter.shooting_ranks==1 and shooter.half_damage_back,"editor changes")
	shooter.merge({"w":5.0,"d":4.0,"rank_depth":4,"soldiers":20,"shooting_ranks":2},true)
	target.pos = Vector2(290,492)
	Game.set_orders(3,{"steps":[],"fire":{"mode":"target","target":4}})
	var base: Dictionary = sample(state,false)[0]
	check(not base.has("shooters") and base.org==2.0 and base.mor==1.0,"classic damage")
	for spec in [[2,false,0.5],[2,true,0.75],[4,false,1.0],[5,true,1.0],[1,true,0.375]]:
		shooter.shooting_ranks = spec[0]
		shooter.half_damage_back = spec[1]
		var shot: Dictionary = sample(state)[0]
		print(shot.shooters.summary," org ",shot.org," morale ",shot.mor)
		check(is_equal_approx(shot.org,2*spec[2]) and is_equal_approx(shot.mor,spec[2]),"weight "+str(spec))
	shooter.merge({"soldiers":17,"shooting_ranks":2},true)
	var short_row: Dictionary = sample(state)[0]
	check(short_row.shooters.full==10 and short_row.shooters.half==7 and is_equal_approx(short_row.org,27.0/17),"short rear rank")
	var loose := state.duplicate(true)
	for level in 11:
		loose.units[4].density = level
		var shot: Dictionary = sample(loose)[0]
		var factor := minf(1.0,0.5+level*0.1)
		check(is_equal_approx(shot.org,short_row.org*factor) and is_equal_approx(shot.mor,short_row.mor*factor),"missile resistance "+str(level))
	var split := state.duplicate(true)
	split.units[2].merge({"pos":Vector2(270,427),"w":1.0,"d":1.0},true)
	split.units[4].merge({"pos":Vector2(270,550),"w":1.0,"d":1.0},true)
	split.orders[3].fire = {"mode":"at_will"}
	var shots := sample(split)
	check(shots.size()==2 and is_equal_approx(shots[0].org,short_row.org/2*0.9) and is_equal_approx(shots[1].org,short_row.org/2),"split volley at densities 4 and 8")
	var changing := state.duplicate(true)
	changing.units[4].density = 0
	changing.orders[4].steps = [{"p":target.pos,"density_order":10,"face":null,"back":false}]
	var opening := opening_sample(changing)
	check(is_equal_approx(opening.org,short_row.org*0.5),"opening shot retains target density")
	var closer: Dictionary = sample(changing)[0]
	check(closer.shot_time>0 and closer.distance_mu<opening.distance_mu and is_equal_approx(closer.org,short_row.org),"closer shot uses changed target density")
	var commanded := split.duplicate(true)
	commanded.units[3]["commander"] = {"shock_org":2.0,"shock_mor":1.0}
	commanded.units[2]["commander"] = {"hold":0.25}
	for shot in sample(commanded):
		var blocked := 0.25 if shot.t==2 else 0.0
		var factor := 0.9 if shot.t==2 else 1.0
		check(is_equal_approx(shot.org,(short_row.org/2+1-blocked)*factor) and is_equal_approx(shot.mor,(short_row.mor/2+0.5-blocked)*factor),"split Shock and individual Hold")
	var armoured := state.duplicate(true)
	armoured.units[4].heavy = true
	armoured.units[4].branch = "cavalry"
	armoured.units[3].mc_short_org = 0.5
	var vs: Dictionary = sample(armoured)[0]
	check(is_equal_approx(vs.org,1.5*13.5/17) and is_equal_approx(vs.mor,0.5*13.5/17),"armour and cavalry")
	var reform := state.duplicate(true)
	reform.units[4].pos = Vector2(350,492)
	reform.orders[3].steps = [{"p":Vector2(230,492),"face":0.0,"back":false,"reform":9}]
	var formed: Dictionary = sample(reform)[0]
	check(formed.shooters.full==17 and formed.shooters.scale==1.0,"new frontage used after reform")
	reform.units[3].shoot_moving = true
	var early := opening_sample(reform)
	check(early.shooters.full==10 and early.shooters.half==7,"opening shot keeps original ranks")
	var later: Dictionary = sample(reform)[0]
	check(later.shot_time>0 and later.distance_mu<early.distance_mu and later.shooters.full==17 and later.shooters.half==0,"closest shot uses reformed ranks")
	var wedge := state.duplicate(true)
	wedge.units[3].formation = "wedge"
	wedge.units[3].soldiers = 28
	wedge.units[3].rank_depth = 0
	var point: Dictionary = sample(wedge)[0]
	check(point.shooters.full==3 and point.shooters.half==5 and point.shooters.total==28,"wedge row sizes")
	shooter.name = "Archers"
	target.density = 0
	main.board.select(3)
	Server.commit()
	await tree.process_frame
	var org: float = target.org
	var morale: float = target.morale
	Game.resolve_turn()
	if state.phase=="move":
		Server._move_timer.stop()
		Server.movement_finished()
	check(state.phase=="missile","GM shooting phase")
	main.missile.review([3])
	await tree.process_frame
	if photos:
		await RenderingServer.frame_post_draw
		tree.root.get_texture().get_image().save_png("res://../ranks-volley.png")
	main.missile._on_apply()
	check(is_equal_approx(org-target.org,13.5/17) and is_equal_approx(morale-target.morale,6.75/17),"apply density 0 once and preserve exact fraction through review")
	check(shooter.ammo==4,"one ammo")
	print("VOLLEY ", "FAIL" if failed else "PASS")
	tree.quit(1 if failed else 0)
