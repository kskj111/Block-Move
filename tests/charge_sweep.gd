extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

# Run with -s tests/charge_sweep.gd. Append -- oblique 0 -35 0 to trace
# one case (target motion, vertical offset, initial wheel, cavalry flag).
# Use -- mirror for the reflected sweep, or -- verbose for every result.
# Sample only the approach, before melee pushes and pursuit take over.
var mirror := false

func trial(mode: String, y: int, angle: int, fast: bool, trace:=false) -> Array:
	var s := Defs.new_state()
	s.map.merge({"w":1600,"h":1200,"width_mu":80},true)
	var a := Defs.new_unit(1,"red",Vector2(500,600+y))
	var b := Defs.new_unit(2,"blue",Vector2(665,600))
	for u in [a,b]:
		u.merge({"w":1.2,"d":0.7,"rank_depth":2,"soldiers":12,"move":15.0,"speed":4.0,"turn_speed":100.0,"turn_cost":2.0},true)
	a.rot = a.pos.angle_to_point(b.pos)+deg_to_rad(angle)
	b.rot = PI
	if fast:
		a.merge({"branch":"cavalry","speed":9.0,"move":22.0,"turn_speed":165.0,"turn_cost":1.0},true)
	s.units={1:a,2:b}
	s.orders={1:{"charge":2,"steps":[]}}
	if mode=="mutual": s.orders[2]={"charge":1,"steps":[]}
	elif mode!="still":
		var delta:Vector2={"cross":Vector2(0,180),"stop":Vector2(0,60),"turn":Vector2(0,180),"oblique":Vector2(-120,150),"retreat":Vector2(95,0)}[mode]
		if mirror: delta.y *= -1
		if mode!="turn": b.rot=delta.angle()
		s.orders[2]={"steps":[{"p":b.pos+delta,"face":null,"back":false}]}
	var c:=Sim.start_move(s)
	c.ranks=Soldiers.new()
	c.ranks.setup(c)
	var m:Sim.Mover=c.by_id[1]
	var wheel:=0.0
	var last:=m.rot
	var distance:=0.0
	var prev:=m.pos
	for i in range(1,101):
		Sim.step_move(c,false,i*0.1)
		wheel+=absf(angle_difference(last,m.rot))
		last=m.rot
		distance+=prev.distance_to(m.pos)
		prev=m.pos
		if trace: print(snapped(c.t,0.01)," ",m.pos," ",roundi(rad_to_deg(m.rot))," goal ",m.charge_goal," target ",c.by_id[2].pos," ",m.frontage)
		if c.ranks.fights.size() or m.done or m.halted: break
	# Miss, cumulative degrees turned, excess pixels travelled, centiseconds, final gap.
	return [int(c.ranks.fights.is_empty()),roundi(rad_to_deg(wheel)),roundi(distance-m.pos.distance_to(a.pos)),roundi(c.t*100),roundi(m.pos.distance_to(c.by_id[2].pos))]

func _init():
	var args:=OS.get_cmdline_user_args()
	mirror = args.has("mirror")
	if args.size()==4:
		print(trial(args[0],int(args[1]),int(args[2]),bool(int(args[3])),true))
		quit()
		return
	var start:=Time.get_ticks_msec()
	var contacts := 0
	var cases := 0
	var worst := 0
	var total_wheel := 0
	var extra := 0
	var failures := 0
	for mode in ["still","mutual","cross","turn","oblique","stop","retreat"]:
		for y in [-100,-45,0,45,100]:
			for angle in [-35,0,35]:
				for fast in [false,true]:
					var result := trial(mode,y,angle,fast)
					var missed: bool = result[0]!=0
					cases += 1
					contacts += int(not missed)
					worst = maxi(worst,result[1])
					total_wheel += result[1]
					extra += result[2]
					# The far crossing ends 325 px away on a 300 px infantry
					# budget. Do not require a catch or penalise an improvement.
					var long_run: bool = not fast and y==(100 if mirror else -100) and mode in ["turn","cross"]
					var failed: bool = (missed and not long_run) or result[1]>160
					if failed: failures += 1
					if failed or missed or result[1]>120 or args.has("verbose"):
						print("FAIL " if failed else "CASE ",mode," ",y," ",angle," ",int(fast)," ",result)
	print("Contacts ",contacts,"/",cases," peak wheel ",worst," total wheel ",total_wheel," extra pixels ",extra)
	print("elapsed ms ",Time.get_ticks_msec()-start)
	quit(int(failures>0))
