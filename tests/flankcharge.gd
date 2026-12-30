extends SceneTree
const Sim = preload("res://scripts/sim.gd")
const Defs = preload("res://scripts/defs.gd")
const Soldiers = preload("res://scripts/simulation/soldiers.gd")

# Two spearmen close head-on while footmen approach the exposed side.
func trial(snap: bool) -> bool:
	var s=Defs.new_state()
	s.map.merge({"w":1600,"h":1200,"width_mu":80},true)
	for id in [1,2,3]:
		var u=Defs.new_unit(id,"blue" if id==2 else "red",[Vector2.ZERO,Vector2(540,600),Vector2(660,600),Vector2(610,475)][id])
		u.merge({"rot":[0,0,PI,1.61][id],"w":2.4 if id==3 else 1.5,"d":0.5 if id==3 else 1.0,"rank_depth":3 if id==3 else 6,"soldiers":48,
			"density":3,"turn_cost":1.0,"turn_speed":115.0,"move":7.0,"speed":4.5},true)
		u.snap = snap and id==3
		s.units[id]=u
		s.orders[id]={"charge":1 if id==2 else 2,"steps":[]}
	var c=Sim.start_move(s)
	c.ranks=Soldiers.new()
	c.ranks.setup(c)
	var m=c.by_id[3]
	Sim.step_move(c,false,0.6)
	var steady: bool = m.pos.y>500 and absf(angle_difference(m.rot,PI/2))<0.3
	Sim.step_move(c)
	if not c.ranks.fights.has("2:3"): return false
	var flank := false
	for fight in c.ranks.reports(s):
		if fight.a==3 and fight.b==2 and fight.kind=="flank": flank=true
	print("Break formation ",snap," steady ",steady," flank ",flank," fights ",c.ranks.fights.keys())
	return steady and flank

func _init():
	var rigid := trial(false)
	var loose := trial(true)
	quit(int(not (rigid and loose)))
