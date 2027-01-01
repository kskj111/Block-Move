extends "res://tests/cutcheck.gd"

func _init():
	var st := battle()
	var ctx = start(st)
	var ranks = ctx.ranks
	var g: Dictionary = ranks.groups[1]
	for id in [1,2]:
		var group: Dictionary = ranks.groups[id]
		var layout := FOOT if id==1 else SHOCK
		for i in group.n:
			ranks.p[group.start+i] = Vector2(800,400)+layout[i]*(g.r/14.0)
		var rows: PackedVector2Array = ranks.p.slice(group.start,group.start+group.n)
		ranks.history[-1][id].p = rows
		var center := Vector2.ZERO
		for point in rows: center += point/rows.size()
		ctx.by_id[id].pos = center
		st.units[id].pos = center
	g.in_contact = true
	for i in 3: ranks.split_events[1] = sample(ctx)
	S.divide(st,ctx)
	var saved: Dictionary = ranks.positions(ctx)
	# Keep the simulation running for the same duration when the wedge holds.
	var clock := Defs.new_unit(4,"red",Vector2(200,1200))
	clock.merge(Ranks.DEFAULTS)
	clock.merge({"move":8.0,"speed":4.0,"soldiers":1,"w":0.2,"d":0.2,"rot":0.0},true)
	st.units[4] = clock
	st.next_id = 5
	st.orders[4] = {"steps":[{"p":Vector2(1000,1200),"face":null,"back":false}]}
	var counts := {}
	var duration := 0.0
	var both_end := PackedVector2Array()
	for target in [3,1,-1,0,-2,-3]:
		var opponents := [target] if target>0 else ([1,3] if target==0 else [3,1])
		st.orders[2] = {"steps":[] if target==-1 else [Ranks.Engage.order(st.units[2].pos,opponents)]}
		if target==-3: st.orders[2] = {"steps":[],"engage_all":true}
		var run := Sim.start_move(st.duplicate(true))
		run.ranks = Ranks.new()
		run.ranks.setup(run,saved)
		var r = run.ranks
		var tip: int = r.groups[2].start+29
		var before: Vector2 = r.p[tip]
		Sim.step_move(run,true)
		if duration==0: duration = run.t
		check(is_equal_approx(duration,run.t),"equal time for comparison "+str(run.t))
		if target>0:
			check((before.y-r.p[tip].y)*(before.y-st.units[target].pos.y)>0,"tip moves to the selected wing "+str(target))
		if target==0: both_end = r.p.duplicate()
		if target==-3:
			check(both_end==r.p,"Engage All matches both explicit targets")
			continue
		if target==-2:
			check(both_end==r.p,"selection order does not change the allocation")
			continue
		counts[target] = {1:0,3:0}
		var edges: PackedInt32Array = r.participation.frames[-1]
		var assigned := {}
		for k in range(0,edges.size(),3):
			if r.ids[edges[k]]!=2: continue
			assigned[edges[k]] = true
			counts[target][r.ids[edges[k+2]]] += 1
		check(assigned.size()==counts[target][1]+counts[target][3],"each fighter counted once")
	print("Final active fighters by target ",counts)
	for id in [1,3]:
		check(counts[0][id]>counts[-1][id],"both fights reinforced "+str(id))
		check(counts[id][id]>counts[-1][id] and counts[id][id]>counts[4-id][id],"more active fighters against selected Footmen "+str(id))
	quit(int(failures>0))
