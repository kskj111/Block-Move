extends RefCounted

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
var fails := 0

func run(main: Node, _args: Dictionary):
	start.call_deferred(main)

func check(ok: bool, label: String):
	if not ok: fails += 1
	print("STAMINA ", "ok " if ok else "FAIL ", label)

func step(p: Vector2, back := false) -> Dictionary:
	return {"p":p,"back":back,"face":null}

func start(main: Node):
	check_melee()
	await main.get_tree().process_frame
	Game.pause_action("automatic",0,0)
	Game.gm_set_auto_resolve(false)
	var origin := Vector2(500,500)
	var id := Game.add_unit("red",origin)
	var st := Game.state
	var u: Dictionary = st.units[id]
	u.merge({"move":12.0,"speed":4.0,"back":4.0,"back_speed":2.0,"stamina_max":4.0},true)
	var wd := Sim.make_world(st)
	var forward := [step(origin+Vector2.RIGHT*20*wd.ppm)]
	var reverse := [step(origin+Vector2.LEFT*10*wd.ppm,true)]
	for value in [4.0,3.0,2.0,1.0,0.0]:
		Game.gm_set_unit_field(id,"stamina",value)
		var factor: float = 0.5+value/8.0
		var summary: Dictionary = main.board.order_summary(id)
		check(is_equal_approx(summary.move_left,12*factor),"HUD allowance at %s/4" % value)
		for back in [false,true]:
			var steps: Array = reverse if back else forward
			var preview := Sim.walk(wd,u,steps)
			var distance: float = (4 if back else 12)*factor
			var speed: float = (2 if back else 4)*factor
			check(absf(origin.distance_to(preview.end_pos)/wd.ppm-distance)<0.01,"preview %s MU" % distance)
			Game.set_orders(id,{"steps":steps})
			var ctx := Sim.start_move(st)
			Server._start_ranks(ctx)
			Sim.step_move(ctx,false,1.0)
			check(absf(ctx.by_id[id].pos.distance_to(origin)/wd.ppm-speed)<0.02,"soldiers %s MU/s" % speed)
			var result := Sim.step_move(ctx)
			check(result.final[id].pos.distance_to(preview.end_pos)<0.5,"preview matches resolution")
			Game.set_orders(id,{"steps":[]})
	var turn := Sim.walk(wd,u,[step(origin+Vector2.DOWN*400)])
	check(absf(turn.end_pos.y-origin.y-4*wd.ppm)<0.2,"fixed 2 MU turn cost at exhaustion")
	var shape := step(origin)
	shape["shape_order"] = "wedge"
	check(is_equal_approx(Sim.walk(wd,u,[shape]).move_left,5.0),"fixed 1 MU formation cost")
	Game.gm_set_unit_field(id,"stamina",4.0)
	var zone := Game.add_zone("rough",PackedVector2Array([Vector2.ZERO,Vector2(1200,0),Vector2(1200,900),Vector2(0,900)]))
	Game.gm_set_zone_field(zone,"pen_light",0.0)
	Game.gm_set_zone_field(zone,"stam_light",1.0)
	Game.set_orders(id,{"steps":forward})
	Game.resolve_turn()
	Server._move_timer.stop()
	Server.movement_finished()
	check(absf(u.pos.x-origin.x-12*wd.ppm)<0.5 and u.stamina==0,"terrain drains stamina without shortening current movement")
	# A standing march reserves next turn's allowance until cancelled.
	check(Game.get_orders(id).steps == forward and is_zero_approx(main.board.order_summary(id).move_left),"standing march reserves exhausted allowance")
	Game.set_orders(id,{"steps":[]})
	check(main.board.order_summary(id).move_left==6,"terrain penalty starts next phase")
	Game.gm_set_unit_field(id,"stamina",4.0)
	check(main.board.order_summary(id).move_left==12 and u.move==12 and u.speed==4,"recovery restores base stats")
	Game.gm_set_unit_field(id,"stamina_max",0.0)
	check(main.board.order_summary(id).move_left==6,"zero maximum handled safely")
	print("STAMINA failures ",fails)
	main.get_tree().quit(int(fails>0))


func check_melee():
	var a := {"stamina":4.0,"stamina_max":4.0,"magnitude":2,"quality":4}
	for sample in [[0,4,"Spent"],[1,4,"Exhausted"],[2,4,"Tired"],[3,4,"Winded"],[4,4,"Fresh"],
			[1,3,"Exhausted"],[2,3,"Winded"],[1,10,"Exhausted"],[9,10,"Winded"],[5,3,"Fresh"],[0,0,"Spent"]]:
		check(Defs.stamina_state({"stamina":sample[0],"stamina_max":sample[1]})==sample[2],
			"%d/%d is %s" % sample)
	var spears := {"stamina":1,"stamina_max":3,"magnitude":3,"quality":3}
	var shock := spears.duplicate()
	shock.stamina = 2
	check(Defs.melee_suggestion(spears,shock).index==Defs.DMG_LEVELS.find("neutral") and
		Defs.melee_suggestion(shock,spears).index==Defs.DMG_LEVELS.find("winning"),
		"Exhausted levy spearmen vs Winded shock infantry gives Neutral vs Winning")
	# Opponent stamina, magnitude, quality and expected categories for A and B.
	for sample in [[3,2,4,"neutral","neutral"],[2,2,4,"winning","neutral"],
			[1,2,4,"overwhelming","neutral"],[0,2,4,"overwhelming","neutral"],
			[4,3,4,"losing","winning"],[4,4,4,"negligible","overwhelming"],[4,6,4,"negligible","overwhelming"],
			[4,3,2,"neutral","neutral"],[4,4,2,"losing","winning"],[4,3,5,"losing","winning"],
			[4,2,3,"neutral","neutral"],[4,2,1,"winning","losing"],[4,2,8,"negligible","overwhelming"],
			[2,4,2,"neutral","winning"],[0,6,2,"losing","overwhelming"],[0,10,2,"negligible","overwhelming"]]:
		var b := {"stamina":sample[0],"stamina_max":4,"magnitude":sample[1],"quality":sample[2]}
		var result := Defs.melee_suggestion(a,b)
		check(Defs.DMG_LEVELS[result.index]==sample[3] and Defs.DMG_LEVELS[Defs.melee_suggestion(b,a).index]==sample[4],
			"vs stamina %d magnitude %d quality %d gives %s vs %s" % sample)
