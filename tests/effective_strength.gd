extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Strength = Soldiers.Strength
const Sync = preload("res://scripts/server/state_sync.gd")
var checks := 0
var failures := 0

func check(ok: bool, label: String):
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func unit(id: int) -> Dictionary:
	var u := Defs.new_unit(id,"red" if id==1 else "blue",Vector2(500,500))
	u.merge({"w":8.0,"d":6.0,"rank_depth":6,"soldiers":48,"fighting_ranks":2,"density":10,"rot":0.0},true)
	return u

func fight(foe := 2) -> Dictionary:
	return {"a":1,"b":foe,"mutual":false,"ranks":{},"a_adv":0.0,"a_pen":0.0}

func _initialize():
	run.call_deferred()

func run():
	ProjectSettings.set_setting("combat/effective_strength",true)
	ProjectSettings.set_setting("combat/strength_debug",true)
	for sample in [[0,0.0],[4,0.25],[8,0.5],[12,0.75],[16,1.0],[20,1.125],[24,1.25],[32,1.5],[48,1.75]]:
		check(Strength.multiplier(sample[0],16)==sample[1],"curve "+str(sample))
	var u := unit(1)
	u.expected_fighters = Strength.baseline(u)
	check(u.expected_fighters==16,"default layout")
	for files in [1,4,12,48]:
		check(Strength.baseline(Soldiers.reformed(u,1.0,files))==16,"reform")
	u.soldiers = 8
	check(Strength.baseline(bytes_to_var(var_to_bytes(u)))==16,"save after losses")
	var cavalry := unit(1)
	cavalry.branch = "cavalry"
	cavalry.soldiers = 35
	cavalry.base_engagement = Strength.default_engagement(cavalry.branch)
	for shape_name in ["line","square","wedge"]:
		cavalry.formation = shape_name
		check(Strength.baseline(cavalry)==14,"same cavalry base in "+shape_name)
	cavalry.expected_fighters = Strength.baseline(cavalry)
	cavalry.soldiers = 5
	check(Strength.baseline(Soldiers.reformed(cavalry,1.0,2))==14,"losses cannot lower configured base")
	cavalry.erase("expected_fighters")
	check(Strength.baseline(cavalry)==5,"small unit capped at full headcount")
	var scenario := preload("res://scripts/server/scenario_manager.gd")
	var saved := Defs.new_state()
	saved.units = {1:unit(1),2:unit(2),3:unit(3)}
	saved.units[1].branch = "cavalry"
	saved.units[2].expected_fighters = 24
	saved.units[3].base_engagement = 17
	var restored := scenario.upgrade(saved)
	check(Strength.baseline(restored.units[1])==14,"unlocked legacy cavalry adopts branch base")
	check(Strength.baseline(restored.units[2])==24,"locked legacy battle retains original base")
	check(Strength.baseline(restored.units[3])==17,"saved custom base")
	var template := preload("res://scripts/core/unit_profile.gd")
	var custom := unit(2)
	custom.base_engagement = 19
	var copy := unit(3)
	check(template.apply(copy,template.capture(custom,"Custom")) and Strength.baseline(copy)==19,"custom engagement template")
	custom.base_engagement = 0
	check(template.apply(copy,template.capture(custom,"Layout")) and Strength.baseline(copy)==16,"opt into formation baseline")
	for form in ["line","square","wedge"]:
		var shape := unit(1)
		shape.formation = form
		shape.soldiers = 11
		shape.rank_depth = 3
		var widths: Array = Soldiers.layout(shape,1.0).widths
		check(Strength.baseline(shape)==widths[0]+widths[1],"irregular "+form)
		shape.fighting_ranks = 120
		check(Strength.baseline(shape)==11,"short rows")
	for n in [1,2,3]:
		for files in [0,1,2,4,8]:
			contact(files,n)
	allocations()
	local_support()
	fragment_links()
	for cohesion in [1,10]:
		var ctx = preload("res://tests/anglecheck.gd").crossing(3,30.0,cohesion)
		Sim.step_move(ctx)
		var units := {1:ctx.by_id[1].u,2:ctx.by_id[2].u}
		var e := fight()
		ctx.ranks.participation.freeze([e],units,ctx.ranks.groups)
		check(e.a_strength.direct>0 and e.a_strength.total<=36,"angled wrap "+str(cohesion))
	print("Effective strength: %d checks, %d failed" % [checks,failures])
	quit(int(failures>0))

# Feed sustained contacts into the real depth solver on an exact 8 x 6 grid.
func contact(files: int, ranks: int):
	var st := Defs.new_state()
	st.map.merge({"w":1600,"h":1200,"width_mu":80},true)
	st.units = {1:unit(1),2:unit(2)}
	st.units[1].fighting_ranks = ranks
	st.units[2].pos.x += 120
	st.units[2].rot = PI
	var ctx := Sim.start_move(st)
	var solver := Soldiers.new()
	ctx.ranks = solver
	solver.setup(ctx)
	var pairs := []
	for i in files: pairs.append(Vector2i(i,55-i))
	var near := solver.neighbors()
	var saved := solver.snapshot()
	var first := {}
	for replay in 2:
		if replay: solver.restore(saved)
		for tick in Soldiers.DWELL: solver.capture(ctx,pairs,near)
		var e := fight()
		solver.participation.freeze([e],st.units,solver.groups)
		var row: Dictionary = e.a_strength
		check(row.direct==files and row.support==(ranks-1)*files,"contact %d x %d got %s" % [files,ranks,row])
		check(row.scale==files/8.0,"frontage ratio")
		if replay: check(row==first,"rewind")
		first = row

func allocations():
	var st := Defs.new_state()
	st.units = {1:unit(1),2:unit(2),3:unit(3)}
	var groups := {1:{"start":0,"n":48},2:{"start":48,"n":48},3:{"start":96,"n":48}}
	var tracker := Strength.new()
	tracker.setup(144)
	var edges := PackedInt32Array()
	for i in 24: edges.append_array(PackedInt32Array([i,i%12,48 if i%3 else 96]))
	edges.append_array(PackedInt32Array([0,0,48]))
	tracker.frames.append(edges)
	var later := PackedInt32Array()
	for i in 18: later.append_array(PackedInt32Array([i,i,96]))
	tracker.frames.append(later)
	var a := fight()
	var b := fight(3)
	st.engagements = [b,a]
	tracker.freeze(st.engagements,st.units,groups)
	check(a.a_strength.total==24 and a.a_strength.support==12,"one peak, no duplicate")
	check(a.a_strength.allocated==16 and b.a_strength.allocated==8,"allocation")
	check(is_equal_approx(a.a_strength.scale+b.a_strength.scale,1.25),"capped once")
	check(not a.has("b_strength"),"one-sided flank or rear")
	var server := root.get_node("Server")
	var u: Dictionary = st.units[1]
	u.expected_fighters = Strength.baseline(u)
	u.magnitude_lost = 1
	u.dmg_neutral_org = 4.0
	u.dmg_neutral_mor = 2.0
	var hit: Dictionary = server.melee_damage(a,"a",u,st.units[2],"neutral",{})
	check(hit.before_org==3.0 and hit.org==2.5 and hit.mor==1.25,"magnitude and target share")
	var view := Sync.state_for(st,[],"red")
	check(not view.engagements[0].has("a_strength") and b.has("a_strength"),"private allocation")
	check(Sync.state_for(st,[],"gm").engagements==st.engagements,"GM reconnect")
	u.soldiers = 8
	tracker.freeze([a,b],st.units,groups)
	check(a.a_strength.total==8 and a.a_strength.multiplier==0.5,"retire lost slots")
	var pass_through := fight()
	pass_through.overrun = true
	tracker.freeze([pass_through],st.units,groups)
	check(not pass_through.has("a_strength"),"overrun")
	tracker.enabled = false
	var old := fight()
	tracker.freeze([old],st.units,groups)
	check(not old.has("a_strength"),"legacy")

# Three ranks supporting along a flank or rear, with an adjacent idle file.
func local_support():
	var st := Defs.new_state()
	st.units = {1:unit(1),2:unit(2)}
	st.units[1].branch = "cavalry"
	st.units[1].fighting_ranks = 3
	var ids := PackedInt32Array([1,1,1,1,2])
	var radii := PackedFloat32Array([0.5,0.5,0.5,0.5,0.5])
	var groups := {1:{"start":0,"n":4,"allowance":3,"pitch":1.0},2:{"start":4,"n":1}}
	var near := [[1,3],[0,2],[1],[0],[]]
	for angle in [PI/2,PI,0.62]:
		var axis := Vector2.RIGHT.rotated(angle)
		var points := PackedVector2Array([Vector2.ZERO,-axis,-2*axis,axis.orthogonal(),axis])
		var tracker := Strength.new()
		tracker.setup(5)
		tracker.capture({0:4},near,ids,groups,points,radii)
		var e := fight()
		tracker.freeze([e],st.units,groups)
		check(e.a_strength.total==3 and not e.a_strength.roles.has(3),"local support on flank, rear or oblique")
		for limit in [0,1,2,3]:
			groups[1].cells = [{"limit":limit,"zone":1},{"limit":limit,"zone":1},
				{"limit":limit,"zone":2},{"limit":limit,"zone":1}]
			tracker.frames.clear()
			tracker.capture({0:4},near,ids,groups,points,radii)
			tracker.freeze([e],st.units,groups)
			check(e.a_strength.total==mini(2,limit),"garrison depth and zone")
		groups[1].erase("cells")
	var host: Dictionary = st.units[1]
	host.magnitude = 2
	host.casualties = 1
	host.dmg_neutral_org = 4.0
	var routed: Dictionary = root.get_node("Server").melee_damage(fight(),"a",host,st.units[2],"neutral",{1:true})
	check(routed.org==3.0,"forced routing marker retained")

func fragment_links():
	var tracker := Strength.new()
	tracker.setup(4)
	var units := {1:unit(1),2:unit(2)}
	var groups := {1:{"start":0,"n":3},2:{"start":3,"n":1}}
	var e := fight()
	tracker.frames.append(PackedInt32Array([0,0,3,2,0,3,1,2,3]))
	units[1].soldiers = 2
	tracker.freeze([e],units,groups)
	check(e.a_strength.total==1,"lost intermediate supporter breaks chain")
	tracker.remap({0:2,2:0})
	units[3] = unit(3)
	units[3].expected_fighters = 16
	units[3].soldiers = 1
	groups[1].n = 2
	groups[3] = {"start":2,"n":1}
	var child := fight()
	child.a = 3
	tracker.freeze([e,child],units,groups)
	check(e.a_strength.total==0 and child.a_strength.total==1,"detached soldier credited only to new owner")
	check(child.a_strength.expected==16,"fragment retains parent baseline")
