extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
const Buildings = Ranks.Buildings
var failed := false

func check(ok: bool, msg: String):
	if not ok:
		failed = true
		push_error(msg)
	else: print("ok ",msg)

func scenario(mode: int) -> Dictionary:
	var st := Defs.new_state()
	st.map.width_mu = st.map.w/20.0
	var u := Defs.new_unit(1,"red",Vector2(400,500))
	u.merge({"role":"missile","w":6.0,"d":6.0,"soldiers":36,"rot":0.0,"density":10,"magnitude":6},true)
	st.units[1] = u
	st.next_id = 3
	var z := Defs.new_zone(2,"building",PackedVector2Array([Vector2(450,450),Vector2(550,450),Vector2(550,550),Vector2(450,550)]))
	z.height = 3
	z.frontage = 1
	st.zones.append(z)
	st.orders[1] = {"steps":[{"p":Vector2(500,500),"entry":mode,"buildings":[2],"face":null,"back":false}],"fire":{"mode":"none"}}
	return st

func solve(st: Dictionary):
	var ctx := Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx,true)
	return ctx

func _initialize():
	var mask := BitMap.new()
	mask.create(Vector2i(110,60))
	mask.set_bit_rect(Rect2i(5,5,45,45),true)
	mask.set_bit_rect(Rect2i(9,9,37,37),false)
	mask.set_bit_rect(Rect2i(20,20,12,12),true)
	mask.set_bit_rect(Rect2i(58,5,42,45),true)
	var roofs := preload("res://scripts/building_import.gd").footprints(mask,1.0)
	check(roofs.size()==2 and roofs.any(func(poly): return Geometry2D.is_point_in_polygon(Vector2(15,15),poly)),"filled roof without internal borders, street preserved")
	for mode in 4:
		var st := scenario(mode)
		var ctx = solve(st)
		var u: Dictionary = st.units[1]
		check(u.has("garrison"),"arrives "+str(mode))
		if not u.has("garrison"): continue
		var g: Dictionary = u.garrison
		check(g.inside==(25 if mode<2 else 16),"capacity")
		check(ctx.by_id[1].shooting_profile.full==16,"only the perimeter fires")
		check(ctx.by_id[1].height==3,"elevation")
		check(g.cells[-1].p.x<450,"approach cover")
		check(g.split==(mode%2==1),"split policy")
		if g.split:
			var other := Buildings.divide(u,3)
			check(other.soldiers+u.soldiers==36 and other.magnitude+u.magnitude==6 and other.role==u.role,"split keeps strength")
	var st := scenario(2)
	st.units[1].move = 15
	for i in [3,4]:
		var roof: Dictionary = st.zones[0].duplicate(true)
		roof.id = i
		for k in roof.poly.size(): roof.poly[k].y += 120*(1 if i==3 else -1)
		st.zones.append(roof)
		st.orders[1].steps[0].buildings.append(i)
	var ctx = solve(st)
	var longest := 0.0
	for frame in range(1,ctx.ranks.history.size()):
		var prev: PackedVector2Array = ctx.ranks.history[frame-1][1].p
		var current: PackedVector2Array = ctx.ranks.history[frame][1].p
		for i in current.size(): longest = maxf(longest,prev[i].distance_to(current[i]))
	check(longest<6.0,"individual soldiers walk to assigned buildings")
	var used := {}
	for cell in st.units[1].garrison.cells: used[cell.zone] = true
	check(used.size()==3 and not used.has(-1),"one unit, three buildings")
	st.units[1].pos = ctx.by_id[1].pos
	st.orders.clear()
	check(solve(st).ranks.p==ctx.ranks.p,"holds through next turn")
	var archer := Defs.new_unit(0,"blue",Vector2(500,820))
	archer.merge({"role":"missile","ammo":1,"front_only":false,"ms_long_range":19.0},true)
	st.units[0] = archer
	st.units[1].ammo = 1
	st.orders[0] = {"steps":[],"fire":{"mode":"target","target":1}}
	check(not Sim.start_move(st).hits.has(0),"silent distant anchor beyond range")
	st.orders[1] = {"steps":[],"fire":{"mode":"target","target":0}}
	var volley := Sim.start_move(st)
	check(volley.hits.has(0) and volley.hits.has(1),"same-turn return fire at secondary building")
	check(volley.by_id[1].pos==st.units[1].pos,"return fire preserves garrison position")
	st = scenario(0)
	st.units[1].move = 1.0
	solve(st)
	check(not st.units[1].has("garrison"),"no entry before arrival")
	var roof: Dictionary = st.zones[0]
	roof.frontage = 2
	for i in roof.poly.size():
		roof.poly[i] = Vector2(500,500)+(roof.poly[i]-Vector2(500,500)).rotated(0.56)
	check(Buildings.cells(roof,20,9.6,true).size()==24,"rotated roof with two ranks")
	check_combat()
	check_assault()
	check_plotting()
	quit(int(failed))

func check_combat():
	var st := scenario(0)
	var u: Dictionary = st.units[1]
	u.fighting_ranks = 1
	u.shooting_ranks = 1
	st.zones[0].frontage = 2
	var ctx = solve(st)
	u.pos = ctx.by_id[1].pos
	st.orders.clear()
	var enemy := Defs.new_unit(3,"blue",Vector2(700,500))
	st.units[3] = enemy
	var wall := Defs.new_zone(4,"impassable",PackedVector2Array([Vector2(600,400),Vector2(620,400),Vector2(620,600),Vector2(600,600)]))
	st.zones.append(wall)
	u.ammo = 5
	st.orders[1] = {"steps":[],"fire":{"mode":"target","target":3}}
	ctx = Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	check(ctx.hits.has(1) and ctx.hits[1][3].profile.full==24,"two ranks fire over a screen")
	check(Sim.can_see(ctx.wd,u,enemy,30),"roof can spot over a screen")
	var roots := PackedInt32Array()
	var ranks = ctx.ranks
	roots.resize(ranks.p.size())
	var contact := 0
	for i in 25:
		if ranks.p[i].distance_to(Vector2(540,500))<1: contact = i
	var depths: PackedInt32Array = ranks.fighting_depths({contact:36},ranks.neighbors(),roots)
	check(Array(depths).max()==2,"melee reaches exactly two ranks")
	var manager = preload("res://scripts/server/scenario_manager.gd")
	check(manager._check_state(st)=="","scenario accepts deployed unit")
	st.zones.pop_back()
	var ground := Defs.new_unit(5,"red",Vector2(390,500))
	check(not Sim.can_see(Sim.make_world(st),ground,enemy,30),"building screens approach-side cover")

func check_assault():
	var st := scenario(2)
	var u: Dictionary = st.units[1]
	u.pos.x = 380
	u.move = 15
	var entry: Dictionary = st.orders[1].steps[0].duplicate()
	st.orders[1].steps[0].erase("buildings")
	st.orders[1].steps[0].erase("entry")
	u.avoid_impassable = false
	var ctx = solve(st)
	check(ctx.by_id[1].pos.x<450,"ordinary movement blocked by roof")
	for point in ctx.ranks.p:
		if Geometry2D.is_point_in_polygon(point,st.zones[0].poly):
			check(false,"soldier crossed building")
			break
	st.orders[1].steps = [entry]
	ctx = solve(st)
	u.pos = ctx.by_id[1].pos
	st.orders.clear()
	var enemy := Defs.new_unit(3,"blue",Vector2(660,500))
	enemy.merge({"rot":PI,"soldiers":9,"w":3.0,"d":3.0,"move":12.0,"density":10,"avoid_enemy":true},true)
	st.units[3] = enemy
	var target := Buildings.assault_point(u,2,enemy.pos)
	st.orders[3] = {"steps":[{"p":target,"buildings":[2],"assault":1,"face":null,"back":false}]}
	ctx = solve(st)
	check(not ctx.ranks.fights.is_empty() and not enemy.has("garrison"),"assault fights the garrison")
	st.orders = {1:{"steps":[{"p":Vector2(350,500),"back":false,"face":null}]}}
	u.move = 20.0
	u.rot = PI
	ctx = solve(st)
	check(not u.has("garrison") and ctx.by_id[1].pos.x<450,"garrison can leave")

func check_plotting():
	var st := scenario(0)
	var u: Dictionary = st.units[1]
	u.pos = Vector2(150,500)
	u.avoid_impassable = true
	var poly := PackedVector2Array()
	for i in 32:
		poly.append(Vector2(500,500)+Vector2.from_angle(TAU*i/32)*50)
	st.zones[0].poly = poly
	var wd := Sim.make_world(st)
	var before := Time.get_ticks_usec()
	var preview := Sim.walk(wd,u,[{"p":Vector2(440,500),"face":null,"back":false}])
	var elapsed := Time.get_ticks_usec()-before
	print("Building edge preview usec ",elapsed)
	check(elapsed<250000,"blocked preview avoids exhaustive corner search")
	check(preview.route_pending and preview.end_pos.x<391,"preview stops before overlapping a detailed roof")
	before = Time.get_ticks_usec()
	preview = Sim.walk(wd,u,[{"p":Vector2(850,500),"face":null,"back":false}])
	print("Building detour usec ",Time.get_ticks_usec()-before)
	check(preview.detoured and not preview.route_pending,"reachable destination still routes around roof")
