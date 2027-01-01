extends "res://tests/pikecheck.gd"

# Explicit Charge alongside the ordinary marches in pikecheck. Change IDs
# as well as the impact side so either unit can be first in the pair.
func charge(rider_id: int, angle: float, offset: float, brace: bool):
	var riders := unit(rider_id,"Ducal Lances")
	var pikes := unit(3-rider_id,"Guild Pikemen")
	riders.rot = 0.0
	pikes.rot = angle
	var distance := 9.0
	for u in [riders,pikes]:
		var layout := Ranks.layout(u,1.0)
		var extent := 0.0
		for slot in layout.spots:
			extent = maxf(extent,absf(slot.rotated(u.rot).x)+layout.r)
		distance += extent
	pikes.pos = riders.pos+Vector2(distance,offset)*PPM
	var st := battle(riders if rider_id==1 else pikes,pikes if rider_id==1 else riders)
	st.orders[riders.id] = {"charge":pikes.id,"steps":[]}
	if brace: st.orders[pikes.id] = {"steps":[{"p":pikes.pos,"face":null,"back":false,"brace_order":true}]}
	var ctx = move(st)
	Sim.step_move(ctx)
	var reports: Array = ctx.ranks.reports(st)
	var label := str([rider_id,angle,offset,brace])
	check(reports.size()==1,"missing fight "+label)
	if reports.size()!=1: return
	var e: Dictionary = reports[0]
	var rows: Array = e.ranks[pikes.id]
	var reply: bool = rows[0]>0 and rows[0]>=rows[1]+rows[2]+rows[3]
	check(e.a==riders.id and e.b==pikes.id,"reversed attack "+label)
	check(e.mutual==reply and e.kind==("front" if reply else "flank"),"defender reply "+label)
	ctx.ranks.participation.freeze(reports,st.units,ctx.ranks.groups)
	check(e.get("a_strength",{}).get("allocated",0)>0,"no attacking riders "+label)
	if not reply: check(e.get("b_strength",{}).get("allocated",0)==0,"unexpected reply "+label)

func start():
	for roster in Armies.rosters().values(): sheets.merge(roster)
	for rider_id in [1,2]:
		for angle in [-PI/2,PI/2]:
			for offset in [-0.45,-0.15,0.0,0.15,0.45]:
				for brace in [false,true]: charge(rider_id,angle,offset,brace)
	print("WEDGE FLANK ",trials," trials, ",failures," failures")
	quit(int(failures>0))
