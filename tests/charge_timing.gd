extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

# Approximate the two crossing lanes in the 10-06-39 clip at 20 px/MU.
func scene(cavalry: bool, angle: float) -> Sim.MoveCtx:
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":100},true)
	var red := Defs.new_unit(2,"red",Vector2(500,600))
	var blue := Defs.new_unit(1,"blue",red.pos+(Vector2(61,70) if cavalry else Vector2(75,57))*20/14.7)
	for u in [blue,red]:
		u.merge({"speed":3.0,"move":7.0,"turn_speed":75.0,"turn_cost":3.0,"soldiers":48,"w":1.0,"d":0.7,"density":5},true)
	blue.rot = deg_to_rad(angle)
	if cavalry:
		blue.merge({"branch":"cavalry","speed":9.0,"move":14.0,"turn_cost":1.0,"turn_speed":170.0,"soldiers":35,"w":0.8,"d":0.5},true)
	red.rot = 0.0
	var end: Vector2 = red.pos+(Vector2(88,-31) if cavalry else Vector2(85,-34))*20/14.7
	st.units = {1:blue,2:red}
	st.orders = {1:{"steps":[],"charge":2},2:{"steps":[{"p":end,"face":null,"back":false}]}}

	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	return ctx


func _init():
	var failures := 0
	for cavalry in [false,true]:
		for angle in ([-105,-100,-110] if cavalry else [-96,-100,-92]):
			var ctx := scene(cavalry,angle)
			var m: Sim.Mover = ctx.by_id[1]
			var saved := Sim.checkpoint(ctx)
			Sim.step_move(ctx,false,0.2)
			var ok := is_equal_approx(m.budget,1.0) and m.pos.is_equal_approx(m.u.pos)
			var result := Sim.step_move(ctx)
			var fights: Array = ctx.ranks.fights.values()
			var opening: Array = fights[0].opening[1] if fights.size()==1 else []
			ok = ok and not opening.is_empty() and opening[0]>opening[3] and m.moved<=m.allowance()+0.001
			var history: Array = ctx.ranks.history.duplicate(true)
			Sim.rewind_to(ctx,saved,0.2)
			ok = ok and Sim.step_move(ctx).final==result.final and ctx.ranks.history==history
			print("Charge timing ", "cavalry" if cavalry else "infantry", " ",angle," opening ",opening," ", "PASS" if ok else "FAIL")
			if not ok: failures += 1
	quit(int(failures>0))
