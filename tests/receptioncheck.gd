extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Impact = Soldiers.Impact
const Generic = preload("res://scripts/core/generic_units.gd")
const Scenario = preload("res://scripts/server/scenario_manager.gd")
var failures := 0

func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)
	else: print("PASS ",label)

func trial(anti: float, ordered := true, facing := PI, mounted := true, rows := 6, density := 10, replay := false, offset := 0.0, narrow := false) -> Dictionary:
	var st := Defs.new_state()
	st.map.merge({"w":2400,"h":1400,"width_mu":24},true)
	var a := Defs.new_unit(1,"red",Vector2(400,600))
	var b := Defs.new_unit(2,"blue",Vector2(1150,600+offset))
	var roster := Generic.roster()
	a.merge(roster["Heavy Cavalry"],true)
	b.merge(roster["Levy Spearmen"],true)
	a.merge({"rot":0.0,"formation":"wedge","soldiers":35,"rank_depth":7,"w":1.35,"d":1.05,"branch":"cavalry" if mounted else "infantry"},true)
	b.merge({"rot":facing,"soldiers":rows*8,"w":1.2,"d":rows*0.15,"rank_depth":rows,"density":density,"anti_cavalry":anti},true)
	if narrow:
		# The point slips between two files. Both defenders register side
		# contacts even though the four-file front received the charge.
		a.merge({"mass":9.0,"w":0.09*9,"d":0.09*7},true)
		b.merge({"soldiers":48,"w":12*0.15,"brace":1.0},true)
	st.units = {1:a,2:b}
	st.orders[1] = {"steps":[{"p":Vector2(1700,600),"face":null,"back":false}]}
	if ordered: st.orders[2] = {"steps":[{"p":b.pos,"face":null,"back":false,"brace_order":true}]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var saved := Sim.checkpoint(ctx)
	var result := Sim.step_move(ctx)
	var reports: Array = ctx.ranks.reports(st)
	check(reports.size()==1,"contact")
	if reports.is_empty(): return {}
	var contact: Dictionary = reports[0].contact[1]
	if narrow:
		var fight: Dictionary = reports[0]
		var opening: Dictionary = ctx.ranks.fights["1:2"].opening
		check(opening[2][0]==0 and contact.get("frontal_entry",false),"wedge entered front despite lateral first contacts")
		if ordered:
			check(contact.reception_files==4,"four-file frontal reception despite lateral first contacts")
		else:
			check(not contact.has("effective_impact") and not contact.has("reception_files") and contact.charge==2,"unbraced reply grants no impact reduction")
		check(fight.mutual and fight.kind=="front" and fight.b==2 and fight.get("reception_reply",false),"received wedge permits spear reply")
		ctx.ranks.participation.freeze(reports,st.units,ctx.ranks.groups)
		check(fight.has("b_strength") and fight.b_strength.allocated>0,"spears have actual fighters to retaliate")
	elif facing==PI/2 or facing==0.0:
		check(not reports[0].mutual and reports[0].kind==("rear" if facing==0.0 else "flank"),"true side or rear stays one-sided")
	print("raw ",contact.impact," effective ",contact.get("effective_impact",contact.impact)," shift ",contact.charge)
	if replay:
		Sim.rewind_to(ctx,saved,0.5)
		check(Sim.step_move(ctx).final==result.final and ctx.ranks.reports(st)[0].contact[1]==contact,"replay reception once")
		if narrow:
			check(ctx.ranks.reports(st)[0].get("reception_reply",false),"rewind preserves frontal reply")
			# Hold the same sustained contacts and late physical support fixed.
			# No opening reception means the original flank rule must stand.
			var encounter: Dictionary = ctx.ranks.fights["1:2"]
			encounter.impact[1].erase("frontal_entry")
			encounter.impact[1].erase("reception_files")
			encounter.impact[2].braced = true
			encounter.impact[2].file_support = 1.5
			var late: Dictionary = ctx.ranks.reports(st)[0]
			check(not late.mutual and late.kind=="flank","later file support alone cannot grant a reply")
	return {"data":contact,"final":result.final,"ranks":reports[0].ranks}

func local_files():
	var ranks := Soldiers.new()
	# Glancing wedge contact between files. Index 3 lies beyond the first
	# neighbour, 4 is behind, 5 is a separate unit and 6 is the rider.
	ranks.p = PackedVector2Array([Vector2.ZERO,Vector2.UP,Vector2.DOWN,Vector2(0,2),Vector2.LEFT,Vector2(0,-0.9),Vector2(0.45,0.89)])
	ranks.ids = PackedInt32Array([1,1,1,1,1,3,2])
	ranks.radius = PackedFloat32Array([0.5,0.5,0.5,0.5,0.5,0.5,0.5])
	var near := [[1,2,3,4,5,6],[0],[0,3],[2],[0],[0],[0]]
	var local := ranks._reception_files({0:6},near,Vector2.RIGHT)
	check(local.size()==3 and local.has_all([0,1,2]),"diagonal touch draws only adjacent connected files")
	local = ranks._reception_files({0:6,2:6},near,Vector2.RIGHT)
	check(local.size()==4 and local.has_all([0,1,2,3]),"adjacent contacts share files only once")
	ranks.p[1] = Vector2(0,-1.9)
	check(not ranks._reception_files({0:6},near,Vector2.RIGHT).has(1),"gap breaks lateral connection")
	ranks.p[6] = Vector2.LEFT
	check(ranks._reception_files({0:6},near,Vector2.RIGHT).is_empty(),"rear cannot recruit files")

func _init():
	local_files()
	var roster := Generic.roster()
	check(roster["Levy Spearmen"].anti_cavalry==6 and roster["Levy Footmen"].anti_cavalry==0,"unit ratings")
	for value in [-1,0,8]:
		var state := Defs.new_state()
		var unit := Defs.new_unit(1,"blue",Vector2.ZERO)
		unit.name = "Levy Spearmen"
		if value>=0: unit.anti_cavalry = value
		state.units[1] = unit
		check(Scenario.upgrade(state).units[1].anti_cavalry==(6 if value<0 else value),"save rating "+str(value))
	var stationary := Impact.opening(0,0,false)
	for spec in [[0.0,2],[0.5,1],[1.0,0]]:
		var start := Impact.opening(7.31,5,true)
		Impact.receive(start,1.0,6.0,spec[0])
		var report := Impact.report(start,stationary,95,[5,0,0,0],100)
		check(report.charge==spec[1] and is_equal_approx(report.impact,12.31),"screenshot impact at readiness "+str(spec[0]))
	var weak := Impact.opening(1,0,true)
	Impact.receive(weak,1,9,1)
	check(weak.effective_impact==0 and Impact.report(stationary,weak,100,[1,0,0,0],100).charge==0,"no negative impact or defender bonus")
	trial(6,true,PI,true,4,5,true,0.0,true)
	trial(6,false,PI,true,4,5,true,0.0,true)
	var normal := trial(0)
	var spears := trial(6,true,PI,true,6,10,true)
	check(normal.data.brace_block>0 and normal.data.anti_block==0,"general Brace")
	check(spears.data.reception_files>=3,"wedge meets connected local front")
	check(spears.data.anti_block>0 and spears.data.charge<normal.data.charge,"specialist lowers cavalry category")
	check(normal.final==spears.final and normal.ranks==spears.ranks and normal.data.impact==spears.data.impact,"same positions, ranks and raw momentum")
	check(not trial(6,false).data.has("effective_impact"),"unpaid")
	check(not trial(6,true,PI/2).data.has("effective_impact"),"flank")
	check(not trial(6,true,0.0).data.has("effective_impact"),"rear")
	check(not trial(6,false,PI/2).data.get("frontal_entry",false),"unbraced flank stays a flank")
	check(not trial(6,false,0.0).data.get("frontal_entry",false),"unbraced rear stays a rear attack")
	check(trial(6,true,PI,false).data.anti_block==0,"infantry receives only general Brace")
	check(not trial(6,true,PI,true,1).data.has("effective_impact"),"unsupported file")
	check(trial(6,true,PI,true,2).data.brace_block<spears.data.brace_block,"depth")
	var medium: Dictionary = trial(6,true,PI,true,6,5).data
	check(medium.brace_block<spears.data.brace_block,"density")
	for offset in [-9.0,-4.5,4.5,9.0]:
		var shifted: Dictionary = trial(6,true,PI,true,6,5,false,offset).data
		check(shifted.reception_files>=3 and is_equal_approx(shifted.brace_block,medium.brace_block) and is_equal_approx(shifted.anti_block,medium.anti_block),"offset "+str(offset))
	print("RECEPTION failures ",failures)
	quit(int(failures>0))
