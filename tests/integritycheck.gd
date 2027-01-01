extends SceneTree

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Melee = preload("res://scripts/simulation/melee.gd")
const Impact = preload("res://scripts/simulation/melee_impact.gd")
const Strength = preload("res://scripts/simulation/effective_strength.gd")
const Generic = preload("res://scripts/core/generic_units.gd")
var failures := 0

func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)
	else:
		print("PASS ",label)

func _initialize():
	run.call_deferred()

func run():
	ProjectSettings.set_setting("combat/integrity_modifier_cap",0.5)
	for n in [0,24,25,49,50,62,74,75,89,90,100]:
		check(Impact.integrity_factor(n,n)==1.0,"equal integrity %d" % n)
	for n in [25,50,75,90]:
		check(is_equal_approx(Impact.integrity_factor(n-1,n),0.995),"smooth boundary %d" % n)
	ProjectSettings.set_setting("combat/integrity_modifier_cap",0.2)
	check(Impact.integrity_factor(100,0)==1.2 and Impact.integrity_factor(0,100)==0.8,"custom cap")
	ProjectSettings.set_setting("combat/integrity_modifier_cap",0.5)
	check(Impact.integrity_factor(100,0)==1.5 and Impact.integrity_factor(0,100)==0.5,"default cap")

	var game := root.get_node("Game")
	var server := root.get_node("Server")
	check(server.melee_amount(3.0*0.5*1.035)==1.553,"half-thousandth rounds up")
	game.start_solo("Integrity")
	var st: Dictionary = game.state
	var roster := Generic.roster()
	var a := Defs.new_unit(1,"red",Vector2(300,300))
	var b := Defs.new_unit(2,"blue",Vector2(350,300))
	a.merge(roster["Levy Footmen"],true)
	b.merge(roster["Levy Spearmen"],true)
	for u in [a,b]:
		u.merge({"org":3.0,"org_max":3.0,"stamina":3.0,"stamina_max":3.0,"quality":3,"magnitude":3,"soldiers":48},true)
	st.units = {1:a,2:b}
	var e := Melee._engagement(Sim.make_world(st),a,b,true,"front")
	var foot := Impact.opening(1.45,1.0,true)
	var spear := Impact.opening(0.95,0.0,true)
	e.contact = {1:Impact.report(foot,spear,62,[8,7,13,2],75),2:Impact.report(spear,foot,75,[18,3,14,8],62)}
	check(e.contact[1].condition=="Disordered" and e.contact[2].condition=="Strained","condition labels")
	check(e.contact[1].charge==0 and is_equal_approx(e.contact[1].impact,2.45),"impact stays independent")
	e.a_strength = {"allocated":26,"total":26,"scale":Strength.multiplier(26,16)}
	e.b_strength = {"allocated":35,"total":35,"scale":Strength.multiplier(35,24)}
	e.ruling_id = 1
	st.merge({"phase":"melee","engagements":[e],"eng_index":0,"selected_melee":1,"pause_after":true},true)
	var popup = load("res://scripts/ui/melee_popup.gd").new()
	root.add_child(popup)
	e.contact[1].braced = true
	e.contact[1].file_support = 1.5
	e.contact[2].brace_ready = true
	popup.refresh()
	check(popup._contact.a.text.contains("Braced · 150% file support"),"applied brace shown")
	check(popup._contact.b.text.contains("Brace ready"),"idle brace shown separately")
	for key in ["a","b"]:
		check(popup._rows[key].level.text=="Neutral","neutral suggestion "+key)
		check(popup._contact[key].text.contains("-6.5%" if key=="a" else "+6.5%"),"damage label "+key)
	check(is_equal_approx(popup._rows.a.org.value,1.227) and is_equal_approx(popup._rows.b.org.value,1.964),"Generic damage preview")
	a.dmg_neutral_mor = 2.0
	var hit: Dictionary = server.melee_damage(e,"a",a,b,"neutral",{})
	check(is_equal_approx(hit.mor,2.0*1.3125*0.935),"morale scaled once")
	a.dmg_neutral_mor = 0.0
	await process_frame
	popup._on_apply()
	check(popup._rows.a.level.text=="Neutral","table selection retained")
	check(is_equal_approx(3.0-b.org,1.227) and is_equal_approx(3.0-a.org,1.964),"GM and authoritative resolution agree")
	# A fresh ruling with a manual value must bypass all multipliers.
	a.org = 3.0
	b.org = 3.0
	e.ruling_id = 2
	st.merge({"phase":"melee","engagements":[e],"eng_index":0,"selected_melee":2},true)
	popup.refresh()
	popup._rows.a.org.value = 0.7
	await process_frame
	popup._on_apply()
	check(is_equal_approx(b.org,2.3),"custom GM damage remains final")
	# Reproduce the 12.31-impact wedge ruling with a half-density spear file.
	a.merge(roster["Heavy Cavalry"],true)
	b.merge(roster["Levy Spearmen"],true)
	for u in [a,b]:
		u.stamina = 3.0
		u.stamina_max = 3.0
		u.org = u.org_max
		u.morale = u.morale_max
	st.units = {1:a,2:b}
	var cavalry := Impact.opening(7.31,5.0,true)
	var line := Impact.opening(0,0,false)
	Impact.receive(cavalry,1.0,6.0,0.5)
	e = Melee._engagement(Sim.make_world(st),a,b,true,"front")
	e.contact = {1:Impact.report(cavalry,line,95,[5,0,0,0],100),2:Impact.report(line,cavalry,100,[3,0,0,0],95)}
	e.a_strength = {"allocated":5,"total":5,"scale":Strength.multiplier(5,3)}
	e.b_strength = {"allocated":3,"total":3,"scale":Strength.multiplier(3,24)}
	e.ruling_id = 3
	st.merge({"phase":"melee","engagements":[e],"eng_index":0,"selected_melee":3},true)
	popup.refresh()
	check(popup._contact.a.text.contains("Anti-cavalry") and popup._contact.a.text.contains("Effective impact 6.81"),"reception breakdown")
	check(popup._rows.a.level.text=="Winning" and popup._rows.b.level.text=="Neutral","reception affects attacker category only")
	check(is_equal_approx(popup._rows.a.org.value,5.2) and is_equal_approx(popup._rows.a.mor.value,3.9),"reduced cavalry preview")
	# Fixed participation denominators with the five-rider, two-spear contact.
	a.formation = "wedge"
	a.soldiers = 35
	b.soldiers = 48
	var tracker := Strength.new()
	tracker.setup(7)
	tracker.frames.append(PackedInt32Array([0,0,5,1,1,5,2,2,5,3,3,6,4,4,6,5,5,0,6,6,3]))
	e.ranks = {1:[4,0,1,0],2:[2,0,0,0]}
	e.ruling_id = 4
	cavalry = Impact.opening(7.85,5.0,true)
	Impact.receive(cavalry,1.0,6.0,0.5)
	e.contact = {1:Impact.report(cavalry,line,97,[4,0,1,0],95),2:Impact.report(line,cavalry,95,[2,0,0,0],97)}
	tracker.freeze([e],st.units,{1:{"start":0,"n":5},2:{"start":5,"n":2}})
	st.selected_melee = 4
	popup.refresh()
	check(e.a_strength.expected==14 and e.b_strength.expected==16,"fixed branch baselines")
	check(popup._info.a.text.contains("base 14") and popup._info.b.text.contains("base 16"),"GM sees both bases")
	check(is_equal_approx(popup._rows.a.org.value,1.443) and is_equal_approx(popup._rows.a.mor.value,1.082),"five riders against braced line")
	check(is_equal_approx(popup._rows.b.org.value,0.186),"two spearmen retaliate")
	print("INTEGRITY failures ",failures)
	quit(int(failures>0))
