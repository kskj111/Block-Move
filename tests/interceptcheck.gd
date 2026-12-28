extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
var failures := 0

func check(ok: bool, label: String):
	print("PASS " if ok else "FAIL ", label)
	if not ok: failures += 1

func battle(direction: Vector2, speed: float, allowance: float) -> Sim.MoveCtx:
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1800,"width_mu":100},true)
	var a := Defs.new_unit(1,"blue",Vector2(1030,1050))
	var b := Defs.new_unit(2,"red",Vector2(500,900))
	a.merge({"rot":a.pos.angle_to_point(b.pos),"move":allowance,"speed":speed},true)
	b.merge({"rot":direction.angle(),"move":38.0,"speed":6.0},true)
	st.units = {1:a,2:b}
	st.orders = {1:{"steps":[],"charge":2},2:{"steps":[{"p":b.pos+direction*760,"face":null,"back":false}]}}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	return ctx

func first_contact(ctx: Sim.MoveCtx) -> int:
	for i in ctx.ranks.history.size():
		if ctx.ranks.history[i][1].counts.max()>0: return i
	return -1

# Approximate the two plotted setups from the clips at 20 pixels per MU.
func clip(cavalry: bool) -> Sim.MoveCtx:
	var st := Defs.new_state()
	st.map.merge({"w":1600,"h":1200,"width_mu":80},true)
	var b := Defs.new_unit(2,"red",Vector2(500,600))
	var a := Defs.new_unit(1,"blue",b.pos+(Vector2(196,64) if cavalry else Vector2(100,28)))
	for u in [a,b]:
		u.merge({"speed":3.0,"move":7.0,"turn_speed":75.0,"turn_cost":3.0,"soldiers":48,"w":1.0,"d":0.7},true)
	a.rot = PI if cavalry else a.pos.angle_to_point(b.pos)
	if cavalry:
		a.merge({"branch":"cavalry","speed":9.0,"move":14.0,"turn_cost":1.0,"turn_speed":170.0,"soldiers":35,"w":0.8,"d":0.5},true)
	var first: Vector2 = b.pos+(Vector2(94,-102) if cavalry else Vector2(22,-44))
	b.rot = b.pos.angle_to_point(first)
	var steps := [{"p":first,"face":null,"back":false}]
	if not cavalry: steps.append({"p":first+Vector2(38,0),"face":null,"back":false})
	st.units = {1:a,2:b}
	st.orders = {1:{"steps":[],"charge":2},2:{"steps":steps}}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	return ctx

func check_tracking():
	var ctx := battle(Vector2.UP,11,43)
	var a: Sim.Mover = ctx.by_id[1]
	var b: Sim.Mover = ctx.by_id[2]
	check(a.charge_goal==b.pos,"no lead before observing enemy movement")
	Sim.step_move(ctx,false,0.45)
	var projected := a.charge_goal
	ctx.wd.spot_mu = 0.1
	b.pos += Vector2(120,50)
	ctx.t += 0.2
	Charge.refresh(ctx,a)
	check(a.charge_goal==projected,"fog freezes the last visible approach")
	ctx.wd.spot_mu = 0
	ctx.t += 0.2
	Charge.refresh(ctx,a)
	check(a.charge_goal==b.pos,"reacquisition discards stale velocity")
	ctx.t += 0.2
	b.pos += Vector2(15,0)
	Charge.refresh(ctx,a)
	check(a.charge_goal.x>b.pos.x,"lead follows a change of direction")
	ctx.t += 0.2
	Charge.refresh(ctx,a)
	check(a.charge_goal==b.pos,"stationary target clears lead")
	var wall := Rect2(780,100,30,1400)
	var polygon := PackedVector2Array([wall.position,Vector2(wall.end.x,wall.position.y),wall.end,Vector2(wall.position.x,wall.end.y)])
	ctx.wd.imp = [{"bb":wall.grow(0.1),"poly":polygon}]
	var stop := Charge._intercept(ctx.wd,a,b,Vector2(120,0))
	check(stop.x>b.pos.x and stop.x<wall.position.x,"projection stops at a wall")
	var escape := battle(Vector2.LEFT,4,7)
	Sim.step_move(escape)
	check(first_contact(escape)==-1 and escape.by_id[1].moved<=7.001,"faster enemy can escape")


func _init():
	check_tracking()
	for cavalry in [true,false]:
		var example := clip(cavalry)
		Sim.step_move(example)
		print("clip cavalry=",cavalry," first contact ",first_contact(example)," moved ",example.by_id[1].moved)
		check(first_contact(example)>0,"clip melee contact")
	for spec in [[Vector2(1,-1).normalized(),8.0,28.0],[Vector2.UP,11.0,43.0],[Vector2(1,-0.55).normalized(),7.0,27.0]]:
		var ctx: Sim.MoveCtx = battle(spec[0],spec[1],spec[2])
		var saved := Sim.checkpoint(ctx)
		Sim.step_move(ctx,false,0.45)
		var a: Sim.Mover = ctx.by_id[1]
		var b: Sim.Mover = ctx.by_id[2]
		print("aim ",a.charge_goal," target ",b.pos)
		check((a.charge_goal-b.pos).dot(spec[0])>60,"aim ahead of crossing target")
		while ctx.ranks.fights.is_empty() and ctx.tick<180 and not a.done:
			Sim.step_move(ctx,false,(ctx.tick+1)/30.0)
		check(a.moved<=spec[2]+0.001 and a.chasing,"normal allowance through first contact")
		var result := Sim.step_move(ctx)
		var tick := first_contact(ctx)
		print("first contact ",tick," moved ",a.moved," final ",a.pos," target ",b.pos)
		check(tick>0 and tick<180,"intercept before target stops")
		check(a.moved>spec[2] and a.budget==0 and not a.chasing,"extra MU ends with the fleeing target")
		check(a.pos.distance_to(b.pos)<a.rad+b.rad and not result.leftover.has(a.id),"follow to destination without leftover MU")
		Sim.rewind_to(ctx,saved,0.45)
		check(Sim.step_move(ctx).final==result.final and first_contact(ctx)==tick,"rewind reproduces interception")
	quit(int(failures>0))
