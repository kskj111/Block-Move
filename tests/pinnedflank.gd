extends "res://tests/pikecheck.gd"

# A short frontal charge pins the pikes before the riders reach their flank.
# Reproduce both the current roster and the experimental charge from the audit.
func trial(angle: float, offset: float, experimental: bool, gap := 9.0, short_budget := false):
	var riders := unit(1,"Coustilliers")
	if experimental:
		riders.merge({"snap":false,"acceleration":1.25,"charge_bonus":2.0},true)
	if short_budget: riders.move = 4.0
	var pikes := unit(2,"Guild Pikemen")
	pikes.rot = angle
	var reach := gap
	for u in [riders,pikes]:
		var layout := Ranks.layout(u,1.0)
		var extent := 0.0
		for slot in layout.spots:
			extent = maxf(extent,absf(slot.rotated(u.rot).x)+layout.r)
		reach += extent
	pikes.pos = riders.pos+Vector2(reach,offset)*PPM
	var st := battle(riders,pikes)
	var pin := unit(3,"Cantonal Halberdiers")
	pin.team = riders.team
	pin.rot = angle+PI
	pin.pos = pikes.pos+Vector2.RIGHT.rotated(angle)*1.9*PPM
	st.units[3] = pin
	st.next_id = 4
	st.orders = {1:{"charge":2,"steps":[]},3:{"charge":2,"steps":[]}}
	var ctx = move(st)
	Sim.step_move(ctx)
	var reports: Array = ctx.ranks.reports(st)
	ctx.ranks.participation.freeze(reports,st.units,ctx.ranks.groups)
	var label := str([angle,offset,experimental,gap,short_budget])
	check(ctx.ranks.fights.has("2:3"),"lost pin "+label)
	check(ctx.by_id[1].moved<=riders.move+0.001,"exceeded allowance "+label)
	var joined := false
	for e in reports:
		if 1 not in [e.a,e.b] or 2 not in [e.a,e.b]: continue
		joined = true
		var key := "a_strength" if e.a==1 else "b_strength"
		check(e.get(key,{}).get("allocated",0)>0,"no active riders "+label)
		if not experimental and gap==9:
			check(e.a==1 and e.kind=="flank" and not e.mutual,"lost flank "+label)
	check(joined!=short_budget,"unexpected contact result "+label)

func start():
	for roster in Armies.rosters().values(): sheets.merge(roster)
	for angle in [PI/2,-PI/2]:
		for offset in [0.0,0.45]:
			for experimental in [false,true]:
				trial(angle,offset,experimental)
			trial(angle,offset,false,3.0)
			trial(angle,offset,false,9.0,true)
	print("PINNED FLANK ",trials," trials, ",failures," failures")
	quit(int(failures>0))
