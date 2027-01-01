extends SceneTree
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")
const Generic = preload("res://scripts/core/generic_units.gd")

func clash(facing: float, offset: float, finish: float) -> Dictionary:
	var st := Defs.new_state()
	st.map.merge({"w":2000,"h":1400,"width_mu":100},true)
	var b := Defs.new_unit(1,"blue",Vector2(800,600))
	var a := Defs.new_unit(2,"red",Vector2(1000,600+offset))
	var roster := Generic.roster()
	b.merge(roster.Mudpeasants,true)
	a.merge(roster["Heavy Cavalry"],true)
	b.merge({"rot":facing,"soldiers":96,"rank_depth":8,"mass":1.0,"w":4.0,"d":3.0},true)
	a.merge({"rot":PI,"soldiers":35,"mass":12.0,"formation":"wedge","move":30.0,"speed":15.0,"w":2.0,"d":3.0},true)
	st.units = {1:b,2:a}
	st.orders[2] = {"steps":[{"p":Vector2(finish,600+offset),"face":null,"back":false}]}
	var ctx := Sim.start_move(st)
	ctx.ranks = Soldiers.new()
	ctx.ranks.setup(ctx)
	Sim.step_move(ctx)
	var e: Dictionary = ctx.ranks.fights.get("1:2",{})
	if e.is_empty(): return {}
	var report: Dictionary = ctx.ranks.reports(st)[0]
	if e.through and facing==PI:
		# The ruling must not turn a ride through fleeing troops into a reply.
		b.morale = 0.0
		var fleeing: Dictionary = ctx.ranks.reports(st)[0]
		check(fleeing.kind=="rear" and not fleeing.mutual,"routing target retains rear ruling")
	return report

var failures := 0

func check(ok: bool, label: String):
	if not ok: failures += 1
	print("PASS " if ok else "FAIL ",label)

func _init():
	# The wedge hits the same rear file in both runs. Only the first
	# crosses the formation and engages the defenders on both sides.
	var passage := clash(PI,20,480)
	check(passage.get("breakthrough_reply",false) and passage.mutual and passage.kind=="front"
		and passage.a==2 and passage.b==1,"contested passage lets Mudpeasants reply")
	var partial := clash(PI,20,750)
	check(partial.get("breakthrough_reply",false) and partial.mutual and not partial.rank_note.begins_with("Breakthrough"),
		"reply while the tail of the wedge is still engaged")
	var stopped := clash(PI,20,840)
	check(stopped.get("kind")=="rear" and not stopped.mutual,"ordinary rear attack stays one-sided")
	var front := clash(0,20,480)
	check(front.get("kind")=="front" and front.mutual,"frontal breakthrough")
	var flank := clash(PI/2,20,480)
	check(flank.get("kind")=="flank" and not flank.mutual,"flank ruling preserved")
	check(flank.get("a")==2 and flank.get("b")==1,"passing wedge owns the flank attack")
	quit(int(failures>0))
