extends RefCounted
const Sim = preload("res://scripts/sim.gd")
var main: Node
var b
var failed := false
var photos := false

func run(node: Node, args: Dictionary):
	main = node
	b = main.board
	photos = args.has("photos")
	start.call_deferred()

func check(ok: bool, msg: String):
	if not ok:
		failed = true
		push_error(msg)

func button(at: Vector2, down: bool, ctrl: bool):
	var event := InputEventMouseButton.new()
	event.position = (at-b.cam.position)*b._zoom()+b.get_viewport_rect().size*0.5
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = down
	event.ctrl_pressed = ctrl
	b._input(event)
	if down: b._unhandled_input(event)

# A plain left-drag comes back in one release after passing the threshold.
func ldrag(at: Vector2, end: Vector2):
	var press := InputEventMouseButton.new()
	press.position = (at-b.cam.position)*b._zoom()+b.get_viewport_rect().size*0.5
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	b._input(press)
	b._unhandled_input(press)
	var release := InputEventMouseButton.new()
	release.position = (end-b.cam.position)*b._zoom()+b.get_viewport_rect().size*0.5
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	b._input(release)

func start():
	var tree := main.get_tree()
	await tree.process_frame
	await tree.process_frame
	var st := Game.state
	if not photos: b.cam.zoom = Vector2.ONE
	b.select(3)
	var unit: Dictionary = st.units[3]
	var original := unit.duplicate(true)
	# Draw fifteen files with two ranks centered at (351,492).
	var pitch: float = Server.Soldiers.layout(unit,20).pitch
	var a := Vector2(351+pitch,492-7.5*pitch)
	var end := Vector2(351+pitch,492+7.5*pitch)
	button(a,true,false)
	check(b._drag=="face","plain right drag")
	b._cancel_drag()
	button(a,true,true)
	check(b._drag=="reform","ctrl right drag")
	b._drag_update((end-b.cam.position)*b._zoom()+b.get_viewport_rect().size*0.5)
	check(b._previews.has(3),"missing preview")
	b._key(KEY_ESCAPE)
	check(Game.get_orders(3).steps.size()==1 and not Game.get_orders(3).steps[0].has("reform"),"cancel")
	button(a,true,true)
	button(end,false,false)
	var steps: Array = Game.get_orders(3).steps
	print("steps ",steps)
	check(steps.size()==1 and steps[-1].get("reform")==15 and steps[-1].p.distance_to(Vector2(351,492))<0.01,"frontage")
	check(unit==original,"plot mutated unit")
	b.undo_step()
	check(Game.get_orders(3).steps.is_empty(),"atomic undo")
	for id in st.units: Game.set_orders(id,{"steps":[]})
	await square_test(st,unit)
	button(end,true,true)
	button(a,false,false)
	check(absf(angle_difference(Game.get_orders(3).steps[-1].face,PI))<0.001,"reverse facing")
	b.undo_step()
	button(a,true,true)
	button(end,false,false)
	if photos:
		await RenderingServer.frame_post_draw
		tree.root.get_texture().get_image().save_png("res://../ranks-reform.png")
	var short := st.duplicate(true)
	short.units[3].move = 3.0
	var blocked := Sim.start_move(short)
	Server._start_ranks(blocked)
	Sim.step_move(blocked)
	check(short.units[3].rank_depth==0 and short.units[3].w==original.w,"short march changed formation")
	var ctx := Sim.start_move(st)
	Server._start_ranks(ctx)
	var saved := Sim.checkpoint(ctx)
	Sim.step_move(ctx,false,1.0)
	check(unit.w==original.w and unit.rank_depth==0,"premature deployment")
	check(ctx.by_id[3].pos.x>250 and ctx.by_id[3].pos.x<350,"march underway")
	Sim.step_move(ctx)
	var run = ctx.ranks
	var normal_ticks := ctx.tick
	var data: Dictionary = run.history[-1][3]
	check(unit.get("rank_depth")==2 and is_equal_approx(unit.w,13.5),"deployed dimensions")
	var err := 0.0
	for i in run.groups[3].assignment:
		err = maxf(err,run.p[i].distance_to(Vector2(351,492)+run.local_slot[i]))
	print("final ",ctx.by_id[3].pos," error ",err," ticks ",ctx.tick)
	check(err<1,"settled")
	check(run.history[0][3].p!=data.p,"walked")
	Sim.rewind_to(ctx,saved,0.0)
	check(unit.w==original.w and unit.get("rank_depth")==0,"rewind shape")
	Sim.step_move(ctx)
	check(run.history[-1][3].p==data.p,"deterministic replay")
	for spec in [[5,0.0],[30,0.0],[11,0.65],[6,PI/2],[14,PI],[2,0.0],[15,0.55,Vector2(560,440)],[6,-0.4,Vector2(610,260)]]:
		var scenario := st.duplicate(true)
		scenario.units[3] = original.duplicate()
		scenario.units[3].pos = Vector2(450,330)
		var target: Vector2 = spec[2] if spec.size()==3 else Vector2(450,330)
		scenario.orders[3].steps = [{"p":target,"back":false,"face":spec[1],"reform":spec[0]}]
		var sim := Sim.start_move(scenario)
		Server._start_ranks(sim)
		Sim.step_move(sim)
		var peak := 0.0
		for i in sim.ranks.groups[3].assignment:
			peak = maxf(peak,sim.ranks.p[i].distance_to(target+sim.ranks.local_slot[i].rotated(spec[1])))
		print(spec," error ",peak," ticks ",sim.tick)
		check(peak<1,"change "+str(spec))
	var wedge := st.duplicate(true)
	wedge.orders[3].steps = []
	wedge.orders[1].steps = [{"p":Vector2(350,161),"back":false,"face":0.0,"reform":10}]
	var trial := Sim.start_move(wedge)
	Server._start_ranks(trial)
	Sim.step_move(trial)
	check(wedge.units[1].formation=="wedge" and wedge.units[1].rank_depth==5,"wedge deployment")
	var wedge_error := 0.0
	for i in trial.ranks.groups[1].assignment:
		wedge_error = maxf(wedge_error,trial.ranks.p[i].distance_to(Vector2(350,161)+trial.ranks.local_slot[i]))
	print("wedge error ",wedge_error," ticks ",trial.tick, " rank ", wedge.units[1].rank_depth)
	check(wedge_error<1,"wedge settled")
	Sim.rewind_to(ctx,saved,0.0)
	b.clear_orders()
	var toggle: CheckBox = main.rank_table.get_parent().get_node("BreakRanks")
	Game.set_orders(3,{"steps":[{"p":Vector2(180,300),"back":false,"face":null}]})
	toggle.button_pressed = true
	button(a,true,true)
	button(end,false,false)
	check(Game.get_orders(3).steps[-1].get("rush",false),"rush flag")
	check(Game.get_orders(3).steps.size()==1,"rush replaces the plotted approach")
	if photos:
		await RenderingServer.frame_post_draw
		tree.root.get_texture().get_image().save_png("res://../ranks-rush.png")
	toggle.button_pressed = false
	var rush := st.duplicate(true)
	var fast := Sim.start_move(rush)
	Server._start_ranks(fast)
	Sim.step_move(fast)
	print("fast ",fast.tick," vs ",normal_ticks," end ",fast.by_id[3].pos)
	check(fast.tick<normal_ticks and fast.ranks.history[10][3].loose,"rush speed or status")
	check(not fast.ranks.history[-1][3].loose and fast.by_id[3].pos.distance_to(Vector2(351,492))<1,"rush did not rally")
	var turned := st.duplicate(true)
	turned.orders[3].steps[0].face = -0.65
	var angled := Sim.start_move(turned)
	Server._start_ranks(angled)
	Sim.step_move(angled)
	check(not angled.ranks.history[-1][3].loose and absf(angled.by_id[3].rot+0.65)<0.001,"angled rush")
	# A plain left-drag with break-ranks must rush too: scattered runners
	# reach the far end and rally facing the drag direction.
	var keep: Array = Game.get_orders(3).get("steps",[]).duplicate(true)
	b.select(3)
	b.clear_orders()
	toggle.button_pressed = true
	var origin: Vector2 = st.units[3]["pos"]
	var dest := origin + Vector2(90,-54)
	ldrag(origin,dest)
	var plain: Dictionary = Game.get_orders(3).steps[-1]
	check(plain.get("rush",false) and plain.has("reform"),"plain drag keeps the rush")
	check(plain["face"]!=null and absf(angle_difference(plain["face"],Vector2(90,-54).angle()))<0.001,"plain drag faces the march")
	var walk := st.duplicate(true)
	var jog := Sim.start_move(walk)
	Server._start_ranks(jog)
	Sim.step_move(jog)
	var broke := false
	for frame in jog.ranks.history:
		if frame[3].get("loose",false): broke = true
	print("plain rush ",jog.tick," end ",jog.by_id[3].pos," rot ",jog.by_id[3].rot)
	check(broke,"plain rush scatters")
	check(not jog.ranks.history[-1][3].loose and jog.by_id[3].pos.distance_to(dest)<1.5,"plain rush rallies")
	check(absf(angle_difference(jog.by_id[3].rot,Vector2(90,-54).angle()))<0.001,"plain rush faces the march")
	# A rush stored with a null facing survives the server's order cleaning
	# instead of silently reverting to an ordinary march.
	Game.set_orders(3,{"steps":[{"p":Vector2(351,492),"back":false,"face":null,"rush":true,"reform":15}]})
	var kept: Dictionary = Game.get_orders(3).steps[-1]
	check(kept.get("rush",false) and kept.get("reform",0)==15 and kept.get("face",null)==null,"null-facing rush survives cleaning")
	toggle.button_pressed = false
	Game.edit_orders({3:{"steps": keep}})
	var late := st.duplicate(true)
	late.orders[4].steps = [{"p":Vector2(180,492),"back":false,"face":null}]
	var rallied := Sim.start_move(late)
	Server._start_ranks(rallied)
	Sim.step_move(rallied)
	var after: Array = rallied.ranks.reports(late)
	check(not after.is_empty() and not after[0].has("a_exposure") and not after[0].has("b_exposure"),"penalty after rally")
	var clash := st.duplicate(true)
	clash.units[4].pos = Vector2(340,492)
	clash.orders[4].steps = [{"p":Vector2(180,492),"back":false,"face":null}]
	var attack := Sim.start_move(clash)
	Server._start_ranks(attack)
	Sim.step_move(attack)
	var reports: Array = attack.ranks.reports(clash)
	check(not reports.is_empty(),"missing attack")
	if not reports.is_empty():
		var fight: Dictionary = reports[0]
		print(fight.rank_note, " movement ",attack.by_id[3].pos,attack.by_id[4].pos)
		check(fight.get("a_exposure" if fight.b==3 else "b_exposure")==1.0,"rush penalty")
	b.clear_orders()
	Game.set_orders(3,{"steps":[{"p":Vector2(245,492),"face":null,"back":false}]})
	button(a,true,true)
	button(end,false,false)
	check(st.orders[3].steps.size()==2,"append route")
	Game.resolve_turn()
	Server._move_timer.stop()
	check(st.units[3].rank_depth==2,"turn retained shape")
	var sim = Server.rank_run
	check(is_equal_approx(sim.history[1][3].p[1].distance_to(sim.history[1][3].p[0]),pitch),"earlier leg")
	var err2 := 0.0
	for i in sim.groups[3].assignment:
		err2 = maxf(err2,sim.p[i].distance_to(Vector2(351,492)+sim.local_slot[i]))
	print("queued move error ",err2," ticks ",sim.history.size())
	check(err2<1,"queued order settled")
	print("REFORM ", "FAIL" if failed else "PASS")
	tree.quit(1 if failed else 0)




func square_test(state: Dictionary, unit: Dictionary):
	var initial := unit.duplicate(true)
	for n in range(1,121):
		var sample := initial.duplicate(true)
		sample.soldiers = n
		var previous := Server.Soldiers.layout(sample,20)
		Server.Soldiers.change_formation(sample,"square")
		var shape := Server.Soldiers.layout(sample,20)
		check(is_equal_approx(previous.r,shape.r) and shape.spots.size()==n,"square count and size")
		var rows := [{},{},{},{}]
		for i in n:
			var facing: float = shape.angles[i]
			var point: Vector2 = shape.spots[i]
			var distance := point.dot(Vector2.from_angle(facing))
			check(distance>0,"outward facing")
			rows[roundi(facing/(PI/2))][roundi(distance*2/shape.pitch)] = true
			for j in i:
				check(point.distance_to(shape.spots[j])>=shape.r*2,"overlapping square")
		if n>=8:
			for face in rows: check(face.size()==2,"two ranks per square face")
	Game.gm_set_unit_field(3,"formation","square")
	var size := Server.Soldiers.layout(unit,20)
	check(unit.formation=="square" and is_equal_approx(size.r,Server.Soldiers.layout(initial,20).r),"switch size")
	button(Vector2(300,300),true,true)
	button(Vector2(300,444),false,false)
	var steps: Array = Game.get_orders(3).steps
	check(steps.size()==1 and steps[0].p==initial.pos and steps[0].reform==8,"stationary resize order")
	var copy := state.duplicate(true)
	var ctx := Sim.start_move(copy)
	Server._start_ranks(ctx)
	Sim.step_move(ctx)
	var square: Dictionary = copy.units[3]
	var frame: Dictionary = ctx.ranks.history[-1][3]
	check(square.formation=="square" and square.rank_depth==8,"square survives resize")
	check(frame.angles.size()==30 and is_equal_approx(frame.r,size.r),"square playback facings")
	check(ctx.by_id[3].pos.distance_to(initial.pos)<0.1,"square held position")
	b.undo_step()
	check(Game.get_orders(3).steps.is_empty(),"square undo")
	Game.gm_set_unit_field(3,"d",8.1)
	check(unit.rank_depth==9 and unit.formation=="square","edit square side")
	Game.gm_set_unit_field(3,"rank_depth",8)
	check(unit.formation=="square" and is_equal_approx(Server.Soldiers.layout(unit,20).r,size.r),"editor square depth")
	if photos:
		await RenderingServer.frame_post_draw
		main.get_tree().root.get_texture().get_image().save_png("res://../ranks-square.png")
	Game.gm_set_unit_field(3,"formation","line")
	check(unit==initial,"restore original line")
	Game.gm_set_unit_field(3,"formation","wedge")
	Game.gm_set_unit_field(3,"rank_depth",6)
	var wedge := Server.Soldiers.layout(unit,20)
	check(unit.formation=="wedge" and wedge.widths.size()==6 and wedge.widths.front()<wedge.widths.back(),"edit wedge depth")
	Game.gm_set_unit_field(3,"formation","square")
	check(is_equal_approx(Server.Soldiers.layout(unit,20).r,wedge.r),"wedge to square size")
	Game.gm_set_unit_field(3,"formation","wedge")
	check(unit.rank_depth==6,"restore wedge depth")
	# Undo the depth edit before comparing the original line footprint.
	Game.gm_set_unit_field(3,"rank_depth",initial.rank_depth)
	Game.gm_set_unit_field(3,"formation","line")
	check(unit==initial,"restore line after wedge")
