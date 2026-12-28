extends SceneTree

const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
var failures := 0

func check(ok: bool, label: String):
	print("PASS " if ok else "FAIL ",label)
	if not ok: failures += 1

func chase(flank: bool, charge: bool) -> Sim.MoveCtx:
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":100},true)
	var defender := Defs.new_unit(1,"red",Vector2(500,500))
	var attacker := Defs.new_unit(2,"blue",Vector2(560,650) if flank else Vector2(380,500))
	for u in [attacker,defender]:
		u.merge({"speed":3.0,"move":30.0,"w":1.0,"d":1.0,"density":10,"soldiers":1,"rot":0.0},true)
	st.units = {1:defender,2:attacker}
	st.orders[1] = {"steps":[{"p":Vector2(960,500),"face":null,"back":false}]}
	if charge:
		if flank:
			defender.soldiers = 12
			attacker.soldiers = 12
			attacker.w = 2.0
			defender.d = 2.0
		attacker.move = 10.0
		attacker.speed = 7.5
		attacker.rot = -PI/2 if flank else 0.0
		st.orders[2] = {"steps":[],"charge":1}
	else:
		# March together, then let the rear attacker stop so the target
		# can move freely without a collision or shove masking its speed.
		attacker.pos = Vector2(506,521) if flank else Vector2(480,500)
		attacker.rot = -PI/2 if flank else 0.0
		var dest := Vector2(506,520) if flank else Vector2(490,500)
		st.orders[2] = {"steps":[{"p":dest,"face":null,"back":false}]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	return ctx

func _init():
	var ctx := chase(false,false)
	var d: Sim.Mover = ctx.by_id[1]
	Sim.step_move(ctx,false,5.0/30)
	check(ctx.ranks.groups[1].slow_until==0 and is_equal_approx(d.pos.x,510),"brush does not slow movement")
	Sim.step_move(ctx,false,0.2)
	check(is_equal_approx(d.pos.x,512) and ctx.ranks.groups[1].slow_until==36,"rear contact starts after six ticks")
	Sim.step_move(ctx,false,0.4)
	var saved := Sim.checkpoint(ctx)
	Sim.step_move(ctx,false,0.7)
	print("after half second ",d.pos," moved ",d.moved)
	check(is_equal_approx(d.pos.x,524) and is_equal_approx(d.moved,1.2),"40 percent speed for 15 ticks")
	Sim.step_move(ctx,false,1.3)
	check(is_equal_approx(d.pos.x,542) and not d.done,"full speed after one second")
	check(not ctx.by_id[2].chasing and ctx.by_id[2].done,"manual rear attack grants no chase")
	var history: Array = ctx.ranks.history.duplicate(true)
	Sim.rewind_to(ctx,saved,1.3)
	check(history==ctx.ranks.history,"mid-slowdown replay")
	var a: Sim.Mover = ctx.by_id[2]
	var mutual := {1:[1,0,0,0],2:[1,0,0,0]}
	check(Ranks._defender(a,d,mutual)==null,"mutual contact has no sole defender")
	a.charge = d.id
	d.charge = a.id
	check(Ranks._defender(a,d,mutual)==null,"countercharges do not slow both units")
	ctx = chase(true,false)
	Sim.step_move(ctx,false,0.2)
	d = ctx.by_id[1]
	check(ctx.ranks.groups[1].flank_until==66 and not ctx.by_id[2].chasing,"manual flank attack slows without chase")
	Sim.step_move(ctx,false,2.2)
	check(is_equal_approx(d.pos.x,536),"manual flank 20 percent speed for two seconds")
	Sim.step_move(ctx,false,2.3)
	check(is_equal_approx(d.pos.x,542),"flank recovers at normal speed")
	for flank in [false,true]:
		ctx = chase(flank,true)
		var label := "flank" if flank else "rear"
		for tick in range(1,121):
			Sim.step_move(ctx,false,tick/30.0)
			if not ctx.ranks.fights.is_empty(): break
		if ctx.ranks.fights.is_empty():
			check(false,label+" charge missed")
			continue
		var opening: Dictionary = ctx.ranks.fights.values()[0].opening
		print(label," opening ",opening)
		check(opening[1][1]+opening[1][2]>0 if flank else opening[1][3]>0,label+" contact on moving target")
		var until: int = ctx.tick+(60 if flank else 30)
		var timer := "flank_until" if flank else "slow_until"
		var charger: Sim.Mover = ctx.by_id[2]
		check(ctx.ranks.groups[1][timer]==until and Ranks._contact_speed(ctx.ranks.groups[2],ctx.tick)==1.0,label+" charge slows only defender")
		check(charger.chasing and charger.moved<=10.001,label+" contact unlocks chase")
		Sim.step_move(ctx,false,(until+1)/30.0)
		check(ctx.ranks.groups[1][timer]==until and not ctx.by_id[1].done,label+" no repeated slow or lost order")
		var mid := Sim.checkpoint(ctx)
		var result := Sim.step_move(ctx)
		check(charger.moved>20 and charger.budget==0 and charger.pos.distance_to(ctx.by_id[1].pos)<40,label+" chases beyond 10 MU")
		check(not charger.chasing and charger.done and not result.leftover.has(2) and ctx.t<15,label+" chase ends with target")
		Sim.rewind_to(ctx,mid,mid.t)
		check(charger.chasing and Sim.step_move(ctx).final==result.final,label+" replay during chase")
	quit(int(failures>0))
