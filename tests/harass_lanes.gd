extends "res://tests/harasscheck.gd"

var solo_contacts := 0
var solo_clear := 0
var solo_splits := 0
var pair_clear := 0
var confirmed := 0
var settled := false

func trial(target: String, angle: float, gap: float, spacing: float, pattern: int):
	var s := Defs.new_state()
	s.map.merge({"w":2400,"h":1600,"width_mu":60.0},true)
	s.units[2] = unit(2,target,30,20,angle)
	s.orders[2] = {"steps":[]}
	var ids := [1,4] if spacing>0 else [1]
	for id in ids:
		s.units[id] = unit(id,LIGHT,30-gap,20+spacing*(-0.5 if id==1 else 0.5),0)
		s.orders[id] = {"steps":[],"harass":[2],"h_pattern":pattern}
	# Keep the phase open past the three-second fragment grace period
	# using a distant unit waiting for a normal command delivery.
	if OS.get_cmdline_user_args().has("settle"):
		s.units[5] = unit(5,BOW,55,35,0)
		s.orders[5] = {"steps":[],"received":{"steps":[]},"delay":6.0,"courier_mu":60.0}
	var ctx := Sim.start_move(s)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	var initial := INF
	if spacing>0:
		var a_group: Dictionary = ctx.ranks.groups[1]
		var b_group: Dictionary = ctx.ranks.groups[4]
		for i in range(a_group.start,a_group.start+a_group.n):
			for j in range(b_group.start,b_group.start+b_group.n):
				initial = minf(initial,ctx.ranks.p[i].distance_to(ctx.ranks.p[j])-a_group.r-b_group.r)
	var before := Time.get_ticks_usec()
	Sim.step_move(ctx)
	var elapsed := Time.get_ticks_usec()-before
	var reports: Array = ctx.ranks.reports(s)
	var clearance := INF
	var nearest := INF
	if spacing>0:
		for frame in ctx.ranks.history:
			var centers := []
			for id in ids:
				var c := Vector2.ZERO
				for p in frame[id].p: c += p
				centers.append(c/frame[id].p.size())
			for a: Vector2 in frame[1].p:
				for b: Vector2 in frame[4].p:
					nearest = minf(nearest,a.distance_to(b)-frame[1].r-frame[4].r)
			clearance = minf(clearance,centers[0].distance_to(centers[1])/40)
	for id in ids:
		var m: Sim.Mover = ctx.by_id[id]
		var g: Dictionary = ctx.ranks.groups[id]
		var contact := false
		var integrity := 0
		var peak := 0
		var riders := 0
		for report in reports:
			if id not in [report.a,report.b]: continue
			contact = true
			integrity = report.contact[id].integrity
			peak = ctx.ranks.fights["1:2" if id==1 else "2:4"].count
		for frame in ctx.ranks.history:
			riders = maxi(riders,frame[id].depths.count(1))
		var touching: bool = g.get("in_contact",false)
		if g.get("physical",{}).get("count",1)>1: confirmed += 1
		if settled: check(ctx.t>=6.0,"insufficient time to confirm splits")
		if spacing>0:
			if contact and not touching: pair_clear += 1
			if spacing>=3 and target==BOW: check(nearest>0.4*40,"pinched exit")
			if initial>0: check(nearest>=-0.01,"new overlap")
		elif pattern==2:
			if contact: solo_contacts += 1
			if contact and not touching: solo_clear += 1
			if g.has("physical"): solo_splits += 1
		var row := [target,angle,gap,spacing,pattern,id,int(m.auto_state.has("pass_target")),int(contact),int(g.get("in_contact",false)),int(g.has("physical")),integrity,peak,clearance if spacing>0 else 0,elapsed,riders,int(g.get("physical",{}).get("count",1)>1),nearest/40 if spacing>0 else 0,ctx.t,initial/40 if spacing>0 else 0]
		print("LANE ",JSON.stringify(row))
		check(ctx.t<60 and not m.chasing and m.moved<=s.units[id].move+0.1,"bounded")

func start():
	settled = OS.get_cmdline_user_args().has("settle")
	for roster in Armies.rosters().values(): sheets.merge(roster)
	for target in [BOW,"Guild Crossbowmen","Ducal Handgunners","Goedendag Militia"]:
		for rot in [0.0,PI/2]:
			for gap in ([5.0] if OS.get_cmdline_user_args().has("settle") else [4.0,5.0,7.0]):
				for pattern in ([2] if OS.get_cmdline_user_args().has("settle") else [1,2]): trial(target,rot,gap,0,pattern)
	for spacing in [2.0,3.0,4.0,6.0]:
		for pattern in [0,2]: trial(BOW,0,5,spacing,pattern)
	if OS.get_cmdline_user_args().has("settle"):
		check(confirmed==0 and solo_clear==8 and pair_clear==16,"extended withdrawal")
		print("SETTLED failures=",failures)
		quit(int(failures>0))
		return
	for target in [BOW,"Guild Crossbowmen","Ducal Handgunners","Goedendag Militia"]:
		for angle in [-PI/2,PI/4]:
			for gap in [4.5,6.5]:
				trial(target,angle,gap,0,2)
	for spacing in [2.5,3.5,5.0]:
		for angle in [PI/2,PI/4]: trial("Guild Crossbowmen",angle,6,spacing,2)
	check(solo_contacts>=38 and solo_clear>=36 and solo_splits<=12,"medium strike balance")
	check(pair_clear>=24,"paired withdrawal")
	print("LANES failures=",failures)
	quit(int(failures>0))
