extends SceneTree
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Generic = preload("res://scripts/core/generic_units.gd")

# Observe the actual solver without changing the order of contacts or movement.
# In this fixture the riders (2) advance left along the horizontal centerline.
class ChargeTrace extends Soldiers:
	var drag_ticks := []
	var inward_ticks := []
	var trace := false

	func _breach_drag(ctx: Types.MoveCtx, i: int, j: int):
		var previous: float = groups[2].get("drag_left",0.0)
		super._breach_drag(ctx,i,j)
		if previous<=0 and groups[2].get("drag_left",0.0)>0:
			drag_ticks.append(ctx.tick)

	func _apply_pressure(ctx: Types.MoveCtx, rigid: Dictionary, near: Array, pairs: Array):
		super._apply_pressure(ctx,rigid,near,pairs)
		var riders: Types.Mover = ctx.by_id[2]
		var defenders: Dictionary = groups[1]
		var inward := []
		for i in range(defenders.start,defenders.start+defenders.n):
			if (p[i].y-riders.pre_pos.y)*shove[i].y>=0: continue
			for j in near[i]:
				if ids[j]==2 and p[i].distance_to(p[j])<=(radius[i]+radius[j])*1.16:
					inward.append(i-defenders.start)
					break
		if not inward.is_empty(): inward_ticks.append(ctx.tick)
		if trace and not pairs.is_empty():
			print("  tick %d  stride %.3f px  inward spear indices %s" % [ctx.tick,groups[2].stride,inward])

func clash(mass: float, defense: float, acceleration := 2.0, moving := false, offset := 0.0, standard := false):
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":100},true)
	var b := Defs.new_unit(1,"red",Vector2(800,600))
	var a := Defs.new_unit(2,"blue",Vector2(1010,600+offset))
	var roster := Generic.roster()
	b.merge(roster["Levy Spearmen"],true)
	a.merge(roster["Heavy Cavalry"],true)
	b.merge({"rot":0.0,"soldiers":48,"rank_depth":6,"mass":defense,"acceleration":0.4,"w":1.2,"d":0.9},true)
	a.merge({"rot":PI,"soldiers":30,"rank_depth":9,"mass":mass,"density":10,"acceleration":acceleration,"formation":"wedge","w":0.9,"d":1.2},true)
	if standard:
		b.merge({"soldiers":30,"rank_depth":0,"w":1.0,"d":0.7},true)
		a.merge({"rank_depth":0,"w":0.8,"d":0.5},true)
	st.units = {1:b,2:a}
	st.orders[2] = {"steps":[{"p":Vector2(730,600+offset),"face":null,"back":false}]}
	if moving: st.orders[1] = {"steps":[{"p":Vector2(842,600),"face":null,"back":false}]}
	var ctx := Sim.start_move(st)
	var ranks := ChargeTrace.new()
	ranks.trace = "--trace" in OS.get_cmdline_user_args()
	if ranks.trace: print("Rider mass %s vs defender mass %s" % [mass,defense])
	ctx.ranks = ranks
	ctx.ranks.setup(ctx)
	var result := Sim.step_move(ctx)
	var fight: Dictionary = ctx.ranks.fights.get("1:2",{})
	var gap: float = (result.final[1].pos.x-result.final[2].pos.x)/ctx.wd.ppm
	var advance: float = (1010-result.final[2].pos.x)/ctx.wd.ppm
	var retreat: float = (800-result.final[1].pos.x)/ctx.wd.ppm
	print("Mass %s vs %s  advance %.4f  retreat %.4f  gap %.4f MU  crossed %s  drag starts %s  inward ticks %s" % [
		mass,defense,advance,retreat,gap,fight.get("through",false),ranks.drag_ticks,ranks.inward_ticks])
	return {"attack":mass,"defense":defense,"gap":gap,"through":fight.get("through",false),"advance":advance,"retreat":retreat,"inward":ranks.inward_ticks}

func _init():
	var data := []
	for mass in [8,8.25,8.5,8.75,9,10,11,12]: data.append(clash(mass,5))
	for mass in [30,35,40,50]: data.append(clash(mass,30))
	var failed := false
	for run in data:
		if not run.inward.is_empty():
			push_error("Rider mass %s vs %s pushed inward at ticks %s" % [run.attack,run.defense,run.inward])
			failed = true
	for i in range(1,data.size()):
		if i==8: continue
		var delta: float = data[i].gap-data[i-1].gap
		if delta<=0 or (i<=4 and delta>0.4):
			push_error("Defender mass %s, rider mass %s to %s changed clearance by %.4f MU (advance %+.4f, retreat %+.4f)" % [
				data[i].defense,data[i-1].attack,data[i].attack,delta,data[i].advance-data[i-1].advance,data[i].retreat-data[i-1].retreat])
			failed = true
	if data[0].through or not data[4].through:
		push_error("Expected mass 8 to stop and mass 9 to cross, got %s and %s" % [data[0].through,data[4].through])
		failed = true
	print("Cavalry mass progression ",not failed)
	quit(int(failed))
