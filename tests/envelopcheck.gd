extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

func trial(mode: int, charge: bool, moving := false, cohesion := 5, frames := []) -> int:
	var state := Defs.new_state()
	state.map.merge({"w":1600,"h":1200,"width_mu":80},true)
	var a := Defs.new_unit(1,"red",Vector2(400,500))
	var b := Defs.new_unit(2,"blue",Vector2(600,500))
	a.merge({"w":12.0,"d":2.0,"soldiers":36,"rank_depth":2,"speed":4.0,"move":20.0,"density":8,"mass":3,"rot":0.0,"max_frontage":bool(mode&2),"snap":bool(mode&1),"cohesion":cohesion},true)
	b.merge({"w":4.0,"d":4.0,"soldiers":36,"rank_depth":6,"speed":4.0,"move":20.0,"density":8,"mass":10,"rot":PI},true)
	state.units = {1:a,2:b}
	state.orders = {1:{"steps":[],"charge":2} if charge else {"steps":[{"p":Vector2(800,500),"face":null,"back":false}]}}
	if moving:
		a.pos.y += 55
		state.orders[1].steps[0].p.y += 55
		state.orders[2] = {"steps":[{"p":Vector2(300,500),"face":null,"back":false}]}
	var ctx := Sim.start_move(state)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx)
	frames.append_array(ctx.ranks.history)
	var best := 0
	var streak := 0
	# Count only direct, simultaneous contacts. Support ranks cannot
	# satisfy the test by piling up behind a single fighter.
	for frame in ctx.ranks.history:
		var sides := [0,0,0,0]
		for i in frame[2].p.size():
			if frame[2].depths[i]==1: sides[frame[2].sides[i]]+=1
		var wrapped: bool = sides[0]>=3 and sides[1]>=2 and sides[2]>=2
		if moving: wrapped = sides[0]>=1 and sides[1]+sides[2]>=2
		if wrapped: streak+=1
		else: streak=0
		best=maxi(best,streak)
	print("mode ",mode," charge ",charge," moving ",moving," cohesion ",cohesion," sustained ",best)
	return best

func _init():
	var failures := 0
	var baseline := trial(0,false,true)
	if trial(0,false)>0 or trial(0,true)>0:
		push_error("Disabled flank steering changed the line")
		failures += 1
	if trial(1,false,false,10)>0:
		push_error("Cohesion 10 should hold a shallow bend in this encounter")
		failures += 1
	for mode in [1,2,3]:
		for charge in [false,true]:
			if trial(mode,charge)<30:
				push_error("Centre and both wings must hold for one second, mode %d charge %s" % [mode,charge])
				failures += 1
		if trial(mode,false,true)<=baseline:
			push_error("Offset march did not improve on incidental flank contact, mode %d" % mode)
			failures += 1
	print("ENVELOP failures ",failures)
	quit(int(failures>0))
