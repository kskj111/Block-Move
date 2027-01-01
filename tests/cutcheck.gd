extends SceneTree
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
const Generic = preload("res://scripts/core/generic_units.gd")
const S = preload("res://scripts/simulation/splinters.gd")
const F = Ranks.Fragments

func battle() -> Dictionary:
	var st := Defs.new_state()
	st.map.merge({"w":2400,"h":1400,"width_mu":24},true)
	var b := Defs.new_unit(1,"blue",Vector2(1200,700))
	var a := Defs.new_unit(2,"red",Vector2(850,700))
	var roster := Generic.roster()
	b.merge(roster["Levy Footmen"],true)
	a.merge(roster["Levy Shock Infantry"],true)
	for u in [a,b]: u.merge(Ranks.DEFAULTS)
	b.merge({"rot":PI,"soldiers":48,"rank_depth":6,"w":1.2,"d":0.9},true)
	a.merge({"rot":0.0,"soldiers":44,"formation":"wedge","rank_depth":9,"w":1.35,"d":1.35},true)
	st.units = {1:b,2:a}
	st.next_id = 3
	return st

func start(st):
	var ctx := Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	return ctx

var failures := 0

func check(ok: bool, message: String):
	print("PASS " if ok else "FAIL ",message)
	if not ok: failures += 1

# Approximate soldier centers at 25 seconds in the Footmen vs Shock Infantry footage.
const FOOT := [
	Vector2(106,58), Vector2(101,81), Vector2(125,72), Vector2(156,65),
	Vector2(172,83), Vector2(135,106), Vector2(171,128), Vector2(213,109),
	Vector2(256,110), Vector2(290,110), Vector2(307,124), Vector2(345,120),
	Vector2(341,145), Vector2(335,170), Vector2(381,193), Vector2(183,159),
	Vector2(205,151), Vector2(205,177), Vector2(229,163), Vector2(249,185),
	Vector2(263,164), Vector2(286,161), Vector2(257,210), Vector2(382,278),
	Vector2(177,327), Vector2(198,316), Vector2(236,333), Vector2(255,356),
	Vector2(290,333), Vector2(319,333), Vector2(353,325), Vector2(347,353),
	Vector2(297,366), Vector2(275,376), Vector2(242,381), Vector2(247,414),
	Vector2(289,414), Vector2(331,416), Vector2(79,379), Vector2(91,405),
	Vector2(125,409), Vector2(145,364), Vector2(158,393), Vector2(148,419),
	Vector2(159,441), Vector2(181,444), Vector2(198,425), Vector2(189,403)]
const SHOCK := [
	Vector2(81,96), Vector2(151,87), Vector2(167,105), Vector2(79,139),
	Vector2(163,150), Vector2(128,163), Vector2(76,180), Vector2(178,187),
	Vector2(229,189), Vector2(308,148), Vector2(329,193), Vector2(127,205),
	Vector2(283,211), Vector2(380,216), Vector2(74,224), Vector2(226,229),
	Vector2(327,235), Vector2(429,239), Vector2(478,240), Vector2(125,247),
	Vector2(234,254), Vector2(276,254), Vector2(378,256), Vector2(73,266),
	Vector2(174,271), Vector2(225,273), Vector2(325,277), Vector2(427,282),
	Vector2(476,284), Vector2(528,264), Vector2(124,290), Vector2(275,296),
	Vector2(377,301), Vector2(71,309), Vector2(175,305), Vector2(225,313),
	Vector2(331,312), Vector2(122,332), Vector2(69,350), Vector2(277,352),
	Vector2(121,370), Vector2(105,384), Vector2(138,387), Vector2(174,418)]

func sample(ctx) -> Array:
	var ranks = ctx.ranks
	var g: Dictionary = ranks.groups[1]
	return S.combat_cut(ctx,ctx.by_id[1],g,ranks.p.slice(g.start,g.start+g.n),ranks.neighbors())

func _init():
	var st := battle()
	var ctx = start(st)
	var ranks = ctx.ranks
	var g: Dictionary = ranks.groups[1]
	for id in [1,2]:
		var group: Dictionary = ranks.groups[id]
		var layout := FOOT if id==1 else SHOCK
		for i in group.n:
			ranks.p[group.start+i] = Vector2(800,400)+layout[i]*(g.r/14.0)
	var points: PackedVector2Array = ranks.p.slice(g.start,g.start+g.n)
	check(F.components(points,F.spacing(g),PackedInt32Array()).size()==1,"ordinary distance links still connect both wings")
	var original: PackedVector2Array = ranks.p.duplicate()
	g.in_contact = true
	for i in range(ranks.groups[2].start,ranks.p.size()): ranks.p[i] += Vector2(500,0)
	check(sample(ctx).is_empty() and not g.has("cut"),"empty gap uses normal grace even with stale contact")
	ranks.p = original
	g.in_contact = true
	check(sample(ctx).is_empty() and g.has("cut"),"wedge between two wings starts a timer")
	check(sample(ctx).is_empty(),"brief penetration does not split")
	g.in_contact = false
	check(sample(ctx).is_empty() and not g.has("cut"),"lost contact cancels the cut")
	g.in_contact = true
	check(sample(ctx).is_empty() and sample(ctx).is_empty(),"renewed contact restarts the timer")
	var parts := sample(ctx)
	check(parts.size()==1,"sustained cut produces one detached wing")
	if not parts.is_empty():
		ranks.history[-1][1].p = points
		ranks.split_events[1] = parts
		S.divide(st,ctx)
		check(st.units.size()==3 and st.units[1].soldiers+st.units[3].soldiers==48 and S.related(st.units[1],st.units[3]),"exactly two related Footmen units retain all 48 soldiers")
		check(st.units[1].soldiers==25 and st.units[3].soldiers==23,"isolated defender stays with the larger wing")
	var first := moving_cut(1.5,5)
	check(first.size()==24 and first==moving_cut(1.5,5),"moving wedge detaches the same 24 Footmen on replay")
	check(moving_cut(2.5,3).is_empty(),"brief passage leaves the unit intact")
	var demo := Defs.new_state()
	preload("res://scripts/simulation/soldier_demo.gd").populate(demo)
	var run = start(demo)
	Sim.step_move(run,true)
	check(run.ranks.split_events.is_empty(),"narrow penetration in the guard melee does not interrupt resolution")
	quit(int(failures>0))

func moving_cut(speed: float, mass: int) -> Array:
	var st := battle()
	st.units[2].merge({"mass":mass,"speed":speed},true)
	st.orders[2] = {"steps":[{"p":Vector2(1550,700),"face":null,"back":false}]}
	var ctx = start(st)
	var result := Sim.step_move(ctx,true)
	if not result.get("split",false): return []
	check(ctx.ranks.history[-1][1].get("physical",{}).get("count",0)==2,"playback shows both wings at the split")
	return ctx.ranks.split_events.get(1,[[]])[0]
