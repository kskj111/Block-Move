extends SceneTree

const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

var errors := 0
func check(value: float, expected: float):
	if not is_equal_approx(value,expected):
		push_error("Momentum %f expected %f" % [value,expected])
		errors += 1

func _init():
	var st := Defs.new_state()
	st.units = {}
	for id in [1,2,3]:
		var u := Defs.new_unit(id,"red" if id==1 else "blue",Vector2(400,300))
		u.merge({"w":1.0,"d":1.0,"rot":0.0,"acceleration":2.0},true)
		st.units[id] = u
	var ctx := Sim.start_move(st)
	var ranks := Soldiers.new()
	ctx.ranks = ranks
	ranks.setup(ctx)
	for m in ctx.movers:
		m.pre_pos = m.pos
		m.w = 20
		m.d = 20
		m.rad = 15
		ranks.groups[m.id].mass = 5.0
	var a = ctx.by_id[1]
	var g: Dictionary = ranks.groups[1]
	g.momentum = 10.0
	a.pre_pos.x = 370
	a.pos.x = 390
	ranks._momentum(ctx,a,1.0,false)
	check(g.momentum,9.75) # half clear, half inside
	a.pre_pos = a.pos
	a.pos.x = 410
	ranks._momentum(ctx,a,1.0,false)
	check(g.momentum,7.25) # two overlapping targets only count once
	ranks.groups[3].mass = 30.0
	ranks._momentum(ctx,a,0.25,false)
	check(g.momentum,3.5)
	a.pre_pos = a.pos
	a.pos.x = 430
	ranks._momentum(ctx,a,1.0,false)
	check(g.momentum,1.0) # floor at zero then gain on the clear half
	a.pre_pos = a.pos
	a.pos.x = 450
	ranks._momentum(ctx,a,1.0,false)
	check(g.momentum,3.0)
	print("Momentum loss errors ",errors)
	quit(int(errors>0))
