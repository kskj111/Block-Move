# Optional reproduction. Pass the original bhhb save after -- and add approx for the reconstructed turn.
extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Charge = preload("res://scripts/simulation/charge.gd")
func _initialize():
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		print("Skipping optional bhhb reproduction without a save")
		quit()
		return
	var decoded := preload("res://scripts/server/scenario_manager.gd").decode(FileAccess.get_file_as_bytes(args[0]))
	if decoded.has("error"):
		push_error(decoded.error)
		quit(1)
		return
	var st: Dictionary = decoded.scenario.state
	var counts := {}
	for z in st.zones: counts[z.type] = counts.get(z.type,0)+1
	print(st.turn," ",counts," ",st.map.w)
	if "approx" in args:
		st.units[908].pos = Vector2(2177,1338)
		st.units[899].pos = Vector2(2436,1419)
		st.units[908].rot = 0.15
	var wd := Sim.make_world(st)
	print("ppm ",wd.ppm)
	var verts := 0
	for z in st.zones:
		if z.type!="building": verts+=z.poly.size()
	print("soft vertices ",verts)
	for uid in [906,907,908]:
		var mover := Sim.make_mover(wd,st.units[uid],[])
		var start := Time.get_ticks_usec()
		var path := Charge.preview(wd,mover,899,st.units)
		print(uid," ms ",(Time.get_ticks_usec()-start)/1000.0," path ",path.size())
	st.orders[908] = {"charge":899,"steps":[],"fire":{"mode":"none"}}
	st.orders[899] = {"steps":[{"p":Vector2(2210,1380),"face":null,"back":false,"rush":true,"reform":8}],"fire":{"mode":"none"}}
	var before := Time.get_ticks_msec()
	var ctx := Sim.start_move(st)
	ctx.ranks = preload("res://scripts/simulation/soldiers.gd").new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx,true,10.0)
	print("turn ms ",Time.get_ticks_msec()-before," ticks ",ctx.tick," ",ctx.by_id[908].pos," ",ctx.by_id[899].pos)
	var stalled: bool = ctx.tick>=299 or ctx.ranks.settle>0
	if "approx" in args and ctx.by_id[908].pos.x<2200: stalled = true
	quit(1 if stalled else 0)
