extends SceneTree

# Run headless with -s res://tests/brace_balance.gd -- all (or one batch).
# CSV rows use the real solver. No changes to settings, saves or unit templates.
# In brace_balance.tsv, live records the pre-balance solver. The two isolated experiments
# multiplied ordinary shove load immediately before assigning next[loser]:
#   relative: clampf((absf(diff)-2.0)/(0.5*maxf(x,y)),0.0,1.0)
#   ramp: smoothstep(2.0,18.0,absf(diff))
# brace=0 omits the order. used is the melee report flag. pushed_id is 1
# for the attacker, 2 for the defender, 0 for neither. peak_push credits
# the defender only when it was the reported pushed unit. final_shift is
# signed defender displacement from deployment. Distances are in MU.
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Profile = preload("res://scripts/core/unit_profile.gd")
const Generic = preload("res://scripts/core/generic_units.gd")
var roster := Generic.roster()
var runs := 0
var failures := 0

func unit(id: int, label: String) -> Dictionary:
	var u := Defs.new_unit(id,"red" if id==1 else "blue",Vector2(320,500))
	u.merge(Soldiers.DEFAULTS)
	if label=="Control":
		u.merge({"speed":5.0,"move":25.0,"w":6.0,"d":2.0,"soldiers":12,"rank_depth":2,"density":10},true)
	elif not Profile.apply(u,roster[label]):
		failures += 1
		push_error("Invalid unit "+label)
	u.name = label
	u.rot = 0.0 if id==1 else PI
	return u

func trial(batch: String, attacker: Dictionary, defender: Dictionary, gap: float, bonus: float, offset := 0.0):
	var a := attacker.duplicate(true)
	var b := defender.duplicate(true)
	var ppm := 20.0 if batch in ["control","files"] else 100.0
	var st := Defs.new_state()
	st.map.merge({"w":3200,"h":1400,"width_mu":3200/ppm},true)
	var front := 0.0
	var rows := 0
	for u in [a,b]:
		var layout := Soldiers.layout(u,ppm)
		front += layout.spots[0].x+layout.r
		rows = layout.widths.size()
	# Control matches depthcheck exactly. Other runs measure the gap
	# between forward disc edges, so depth does not change the run-up.
	b.pos = a.pos+Vector2((20+b.d*10 if batch=="control" else front)+gap*ppm,offset*ppm)
	var start: Vector2 = b.pos
	if bonus>0: b.brace = bonus
	st.units = {1:a,2:b}
	st.orders[1] = {"steps":[{"p":a.pos+Vector2.RIGHT*a.move*ppm,"face":null,"back":false}]}
	if bonus>0: st.orders[2] = {"steps":[{"p":b.pos,"face":null,"back":false,"brace_order":true}]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	var result := Sim.step_move(ctx)
	var fight: Dictionary = ctx.ranks.fights.get("1:2",{})
	var used: bool = fight.get("impact",{}).get(2,{}).get("braced",false)
	var final_shift: float = (result.final[2].pos.x-start.x)/ppm
	var peak: float = fight.get("push",0.0)/ppm if fight.get("pushed",2)==2 else 0.0
	if fight.is_empty():
		failures += 1
		push_error("Missing contact in "+batch)
	if ctx.by_id[2].paid.has("brace")!=(bonus>0) or (used and bonus==0):
		failures += 1
		push_error("Payment mismatch")
	print("DATA,%s,%s,%s,%d,%d,%d,%.2f,%.2f,%.2f,%.2f,%d,%d,%.5f,%.5f,%d,%.5f,%.5f,%d,%.2f" % [
		batch,a.name,b.name,b.soldiers,rows,b.density,a.move,gap,offset,bonus,int(not fight.is_empty()),
		int(used),peak,final_shift,int(fight.get("through",false)),(result.final[1].pos.x-320)/ppm,fight.get("push",0.0)/ppm,fight.get("pushed",0),defender.brace])
	runs += 1

func _init():
	var args := OS.get_cmdline_user_args()
	var mode := "all" if args.is_empty() else args[0]
	print("DATA,batch,attacker,defender,men,ranks,density,allowance,gap,offset,brace,contact,used,peak_push,final_shift,through,advance,reported_push,pushed_id,assigned")
	if mode in ["all","control"]:
		var a := unit(1,"Control")
		var b := unit(2,"Control")
		for distance in [7,25]:
			a.move = float(distance)
			for bonus in [0.0,0.25,0.28,0.30,0.31,0.32,0.33,0.35,0.4,0.5,0.6,0.75,1.0]:
				trial("control",a,b,0.0,bonus)
	if mode in ["all","alignment"]:
		for gap in [0.0,3.0]:
			for offset in [-0.15,-0.05,0.0,0.05,0.15]:
				for bonus in [0.0,0.25,0.5,0.75,1.0]:
					trial("alignment",unit(1,"Levy Footmen"),unit(2,"Levy Spearmen"),gap,bonus,offset)
	if mode in ["all","files"]:
		# Vary depth without narrowing the front. Keep the same six files
		# and one-MU base pitch as depthcheck, but only a 7 MU advance.
		var a := unit(1,"Control")
		a.move = 7.0
		for depth in [1,2,3,4,6]:
			var b := unit(2,"Control")
			b.soldiers = depth*6
			b.rank_depth = depth
			b.d = float(depth)
			for density in [3,4,5,7,10]:
				b.density = density
				for bonus in [0.0,0.25,0.5,1.0]:
					trial("files",a,b,0.0,bonus)
	if mode in ["all","roster"]:
		for attack in ["Levy Footmen","Levy Shock Infantry","Heavy Cavalry"]:
			for defense in ["Levy Footmen","Levy Spearmen","Mudpeasants","Levy Bowmen","Heavy Cavalry"]:
				for gap in [0.0,3.0]:
					var b := unit(2,defense)
					var levels := [0.0,0.5,1.0]
					if b.brace not in levels: levels.append(b.brace)
					for bonus in levels:
						trial("roster",unit(1,attack),b,gap,bonus)
	for attack in ["foot","shock","mounted"]:
		if mode not in ["all",attack]: continue
		var a := unit(1,{"foot":"Levy Footmen","shock":"Levy Shock Infantry","mounted":"Heavy Cavalry"}[attack])
		if attack=="mounted":
			a.mass = 12.0
			a.formation = "wedge"
			a.name = "Mass 12 wedge"
		else:
			a.soldiers = 48
			a = Soldiers.reformed(a,100,8)
			a.density = 7
		var spears := unit(2,"Levy Spearmen")
		spears.soldiers = 48
		for depth in [1,2,3,4,6,8]:
			var b := Soldiers.reformed(spears,100,48/depth)
			for density in [3,4,5,7,10]:
				b.density = density
				for bonus in [0.0,0.5,1.0,b.brace]:
					trial(attack,a,b,3.0,bonus)
	print("Trials ",runs," errors ",failures)
	quit(int(failures>0 or runs==0))
