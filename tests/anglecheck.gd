extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

static func crossing(mode: int, degrees: float, cohesion := 5):
	var state := Defs.new_state()
	state.map.merge({"w":1600,"h":1200,"width_mu":80},true)
	var angle := deg_to_rad(degrees)
	var axis := Vector2.RIGHT.rotated(angle)
	var cross_at := Vector2(700,550)
	var a := Defs.new_unit(1,"red",cross_at-axis*150)
	var b := Defs.new_unit(2,"blue",cross_at+Vector2.RIGHT*150)
	a.merge({"w":12.0,"d":2.0,"soldiers":36,"rank_depth":2,"speed":4.0,"move":20.0,"density":8,"mass":5,"rot":angle,"max_frontage":bool(mode&2),"snap":bool(mode&1),"cohesion":5},true)
	b.merge({"w":4.0,"d":4.0,"soldiers":36,"rank_depth":6,"speed":4.0,"move":20.0,"density":8,"mass":5,"rot":PI},true)
	a.cohesion = cohesion
	state.units = {1:a,2:b}
	state.orders = {1:{"steps":[{"p":cross_at+axis*250,"face":null,"back":false}]},
			2:{"steps":[{"p":cross_at-Vector2.RIGHT*250,"face":null,"back":false}]}}
	var ctx := Sim.start_move(state)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	return ctx

func trial(mode: int, degrees: float) -> int:
	var ctx = crossing(mode,degrees)
	var a: Dictionary = ctx.by_id[1].u
	var start: int = ctx.ranks.groups[1].start
	var slots: PackedVector2Array = ctx.ranks.local_slot.slice(start,start+a.soldiers)
	var half_width: float = ctx.by_id[2].w*0.5
	Sim.step_move(ctx)
	var best := 0
	var streak := 0
	for frame in ctx.ranks.history:
		var wings := 0
		var centre := 0
		for j in frame[2].p.size():
			if frame[2].depths[j]!=1: continue
			var side: int = frame[2].sides[j]
			if side==0: centre+=1
			if side!=1 and side!=2: continue
			# A soldier from the original overhang must reach the
			# corresponding flank, in the same frame as the opposite wing.
			for i in frame[1].p.size():
				if frame[1].depths[i]!=1: continue
				var y := slots[i].y
				if (side==1 and y<=half_width) or (side==2 and y>=-half_width): continue
				if frame[1].p[i].distance_to(frame[2].p[j])<=(frame[1].r+frame[2].r)*1.16:
					wings |= side
					break
		streak = streak+1 if wings==3 and centre>=2 else 0
		best = maxi(best,streak)
	print("mode ",mode," angle ",degrees," sustained wrap ",best)
	return best

func replay_wrap() -> bool:
	var ctx = crossing(3,30.0,1)
	var saved := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	var history: Array = ctx.ranks.history.duplicate(true)
	var participation: Array = ctx.ranks.participation.frames.duplicate(true)
	# Rewind while the wings are in contact, then replay the remaining march.
	Sim.rewind_to(ctx,saved,3.0)
	var replay := Sim.step_move(ctx)
	return replay.final==result.final and history==ctx.ranks.history and participation==ctx.ranks.participation.frames

func _init():
	var failures := 0
	# At 30 degrees each option must maintain a genuine wrap for a second.
	for mode in [1,2,3]:
		if trial(mode,30)<30:
			push_error("Lost a wing on crossing paths, mode %d" % mode)
			failures += 1
	# Include the mirror approach, a steeper crossing and a centred control.
	for angle in [0,15,-30,45,-45]:
		if trial(3,angle)<20:
			push_error("Combined steering lost contact at %d degrees" % angle)
			failures += 1
	# Both tactics must also work independently when the opposite flank
	# points partly along the attacker's advance.
	for mode in [1,2]:
		for angle in [-45,-30,45]:
			if trial(mode,angle)<20:
				push_error("Lost oblique wrap at %d degrees, mode %d" % [angle,mode])
				failures += 1
	if trial(0,30)>=30:
		push_error("Disabled tactics unexpectedly wrapped the moving column")
		failures += 1
	if not replay_wrap():
		push_error("Replaying an angled wrap changed positions or fighter allocation")
		failures += 1
	print("ANGLE failures ",failures)
	quit(int(failures>0))
