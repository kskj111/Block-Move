extends SceneTree

# Run with -s res://tests/pikecheck.gd [-- calibrate]. Flat ground, fresh units.
const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const Ranks = preload("res://scripts/simulation/soldiers.gd")
const Profile = preload("res://scripts/core/unit_profile.gd")
const Armies = preload("res://scripts/core/playtest_armies.gd")
const PPM := 60.0
var sheets := preload("res://scripts/core/generic_units.gd").roster()
var failures := 0
var trials := 0
var server: Node

func _initialize():
	start.call_deferred()

func check(ok: bool, note: String):
	if not ok:
		failures += 1
		print("FAIL ",note)

func unit(id: int, label: String) -> Dictionary:
	var u := Defs.new_unit(id,"red" if id==1 else "blue",Vector2(600,800))
	u.merge(Ranks.DEFAULTS)
	check(Profile.apply(u,sheets[label]),"invalid "+label)
	u.rot = 0.0 if id==1 else PI
	return u

func battle(a: Dictionary,b: Dictionary) -> Dictionary:
	var st := Defs.new_state()
	st.map.merge({"w":3000,"h":1600,"width_mu":3000/PPM},true)
	st.units = {1:a,2:b}
	st.next_id = 3
	trials += 1
	return st

func move(st: Dictionary):
	var ctx := Sim.start_move(st)
	ctx.ranks = Ranks.new()
	ctx.ranks.setup(ctx)
	return ctx

func clash(attacker: String, defender: String, gap: float, brace: bool, offset := 0.0, facing := PI, overrides := {}) -> Dictionary:
	var a := unit(1,attacker)
	var b := unit(2,defender)
	b.merge(overrides,true)
	b.rot = facing
	var reach := gap
	for u in [a,b]:
		var layout := Ranks.layout(u,1.0)
		var extent := 0.0
		for slot in layout.spots: extent = maxf(extent,absf(slot.rotated(u.rot).x)+layout.r)
		reach += extent
	b.pos = a.pos+Vector2(reach,offset)*PPM
	var st := battle(a,b)
	st.orders[1] = {"steps":[{"p":a.pos+Vector2.RIGHT*a.move*PPM,"face":null,"back":false}]}
	if brace: st.orders[2] = {"steps":[{"p":b.pos,"face":null,"back":false,"brace_order":true}]}
	var ctx = move(st)
	Sim.step_move(ctx)
	var reports: Array = ctx.ranks.reports(st)
	if reports.is_empty():
		check(false,"no melee "+str([attacker,defender,gap,offset]))
		return {"org":0.0,"reply":0.0,"shift":0,"through":false,"fighters":0,"formation":0,"kind":"none"}
	ctx.ranks.participation.freeze(reports,st.units,ctx.ranks.groups)
	var e: Dictionary = reports[0]
	var key := "a" if e.a==1 else "b"
	var other := "b" if key=="a" else "a"
	var contact: Dictionary = e.contact[1]
	var level := Defs.DMG_LEVELS[Defs.melee_suggestion(a,b,contact).index]
	var reply := Defs.DMG_LEVELS[Defs.melee_suggestion(b,a,e.contact[2]).index]
	var out: Dictionary = server.melee_damage(e,key,a,b,level,{})
	var ret: Dictionary = server.melee_damage(e,other,b,a,reply,{})
	var row := {"org":out.org if e.mutual or e.a==1 else 0.0,"reply":ret.org if e.mutual or e.a==2 else 0.0,
		"shift":contact.charge,"through":ctx.ranks.fights["1:2"].get("through",false),
		"fighters":e.get(key+"_strength",{}).get("allocated",0),"formation":e.contact[2].integrity,"kind":e.kind}
	print("MELEE,%s,%s,%.1f,%d,%.2f,%.2f,%s,%d,%d,%d,%.4f,%.4f,%d"%[attacker,defender,gap,int(brace),offset,facing,row.kind,int(row.through),row.shift,row.fighters,row.org,row.reply,row.formation])
	return row

func volley(shooter: String, target: String, distance: float, screen := false, moving := false, empty := false) -> Vector2:
	var a := unit(1,shooter)
	var b := unit(2,target)
	if empty: a.ammo = 0.0
	b.pos = a.pos+Vector2.RIGHT*distance*PPM
	var st := battle(a,b)
	if screen:
		st.units[3] = unit(3,"Levy Spearmen")
		st.next_id = 4
		st.units[3].team = "red"
		st.units[3].pos = (a.pos+b.pos)*0.5
	var steps := [] if not moving else [{"p":a.pos+Vector2.RIGHT*PPM,"face":null,"back":false}]
	st.orders[1] = {"steps":steps,"fire":{"mode":"target","target":2}}
	var ctx = move(st)
	var hits: Array = Sim.step_move(ctx,true).missile
	var hit: Dictionary = {} if hits.is_empty() else hits[0]
	var damage := Vector2(hit.get("org",0),hit.get("mor",0))
	print("SHOT,%s,%s,%.1f,%d,%d,%d,%s,%.4f,%.4f"%[shooter,target,distance,int(screen),int(moving),int(empty),hit.get("band","none"),damage.x,damage.y])
	return damage

func calibrate():
	sheets["Probe lance"] = sheets["Heavy Cavalry"].merged({"formation":"wedge","mass":9.0,"soldiers":35,"w":1.35,"d":1.05,"rank_depth":7,"heavy":true},true)
	for density in [4,7,10]:
		for depth in [3,6,8]:
			var label := "Probe %dx%d"%[density,depth]
			sheets[label] = sheets["Levy Spearmen"].merged({"density":density,"rank_depth":depth,"soldiers":depth*8,"w":1.2,"d":depth*0.15},true)
			for braced in [false,true]: clash("Probe lance",label,9,braced)
	for shooter in ["Levy Bowmen","Levy Crossbowmen"]:
		for target in ["Levy Shock Infantry","Probe lance"]:
			for distance in [4,9,15,19]: volley(shooter,target,distance)

const PIKES := ["Guild Pikemen","Vorhut Pikes","Gewalthut Pikes","Ordonnance Pikes"]
const SHOOTERS := ["Guild Crossbowmen","Handgonne Crews","Cantonal Crossbows","Ordonnance Archers","Ducal Handgunners"]

func volleys():
	var close := {}
	for shooter in SHOOTERS:
		for target in ["Gewalthut Pikes","Ducal Lances","Guild Crossbowmen","Cantonal Crossbows"]:
			for distance in [2.5,4,6,8,10,12,15,18,21,23]:
				var damage := volley(shooter,target,distance)
				check(damage.x>=0 and damage.y>=0 and damage.is_finite(),"volley damage "+shooter)
				if distance==23: check(damage==Vector2.ZERO,"beyond long range "+shooter)
				if distance==18: check((damage.x>0)==(shooter=="Ordonnance Archers"),"archer reach "+shooter)
				if distance==2.5 and target=="Ducal Lances": close[shooter] = damage
		check(volley(shooter,"Gewalthut Pikes",6,true)==Vector2.ZERO,"screen "+shooter)
		check(volley(shooter,"Gewalthut Pikes",6,false,false,true)==Vector2.ZERO,"empty "+shooter)
		check(volley(shooter,"Gewalthut Pikes",6,false,true).x>0,"advance and shoot "+shooter)
	check(close["Ducal Handgunners"].x>close["Guild Crossbowmen"].x and close["Guild Crossbowmen"].x>close["Ordonnance Archers"].x,"close armour penetration")
	check(close["Handgonne Crews"].y>close["Ducal Handgunners"].y,"close morale shock")

func charges():
	var crossings := {}
	var damage := {}
	for foe in PIKES+["Guild Crossbowmen","Ducal Handgunners","Cantonal Halberdiers","Goedendag Militia"]:
		crossings[foe] = 0
		for gap in [5.0,9.0]:
			for braced in [false,true]:
				for offset in [0.0,0.45]:
					var result := clash("Ducal Lances",foe,gap,braced,offset)
					crossings[foe] += int(result.through)
					if foe in PIKES and gap==9 and braced and offset==0:
						check(result.shift<2 and result.reply>0,"frontal pike reception "+foe)
		if foe in PIKES: clash("Ducal Lances",foe,9,true,0,PI/2)
	check(crossings["Gewalthut Pikes"]==0 and crossings["Vorhut Pikes"]>0,"pike depth")
	check(crossings["Ducal Handgunners"]>crossings["Ordonnance Pikes"],"exposed gunners")
	for attacker in ["Coustilliers","Cantonal Halberdiers","Goedendag Militia","Vorhut Pikes"]:
		for foe in ["Guild Pikemen","Gewalthut Pikes","Ducal Handgunners","Ordonnance Archers"]:
			var total := 0.0
			for braced in [false,true]:
				var result := clash(attacker,foe,3,braced)
				total += result.org
				if attacker=="Coustilliers" and foe in PIKES: check(result.org<result.reply,"pikes repel light horse")
			damage[attacker+foe] = total/2
		check(damage[attacker+"Ducal Handgunners"]>damage[attacker+"Guild Pikemen"],"screen vulnerability "+attacker)
	check(damage["Cantonal HalberdiersDucal Handgunners"]>damage["Goedendag MilitiaDucal Handgunners"],"shock infantry")

func lanes():
	# The screen can hold the lane or stand beside it. Keep the same shot.
	for pair in [["Guild Pikemen","Handgonne Crews"],["Ordonnance Pikes","Ducal Handgunners"],
			["Gewalthut Pikes","Cantonal Crossbows"]]:
		for offset in [0.0,2.5]:
			var a := unit(1,pair[1])
			var b := unit(2,"Ducal Lances")
			b.pos = a.pos+Vector2.RIGHT*6*PPM
			var st := battle(a,b)
			var guard := unit(3,pair[0])
			guard.team = a.team
			guard.rot = a.rot
			guard.pos = a.pos+Vector2(2,offset)*PPM
			st.units[3] = guard
			st.next_id = 4
			st.orders[1] = {"steps":[],"fire":{"mode":"target","target":2}}
			st.orders[3] = {"steps":[{"p":guard.pos,"face":null,"back":false,"brace_order":true}]}
			var hits: Array = Sim.step_move(move(st),true).missile
			var landed: bool = not hits.is_empty() and hits[0].t==2 and hits[0].org>0
			check(landed==(offset>0),"pike lane "+str([pair,offset]))
			print("LANE,",pair,",",offset,",",landed)

func sides():
	for offset in [-0.45,-0.15,0.0,0.15,0.45]:
		for angle in [-PI/2,PI/2]:
			var result := clash("Ducal Lances","Guild Pikemen",9,true,offset,angle)
			check(result.kind=="flank" and result.fighters>0 and result.org>0 and result.reply==0,
				"Guild pike flank attribution "+str([offset,angle]))

func demo():
	var st := Defs.new_state()
	st.map.merge({"w":1800.0,"h":1100.0,"width_mu":36.0},true)
	# Open lanes on both wings and a reserve behind the Swiss centre.
	for row in [
		["red","Cantonal Crossbows",12,4],["red","Vorhut Pikes",11,7],
		["red","Gewalthut Pikes",11,11],["red","Cantonal Halberdiers",8,11],
		["red","Vorhut Pikes",11,15],["red","Cantonal Crossbows",12,18],
		["blue","Coustilliers",26,4],["blue","Ordonnance Archers",25,7],
		["blue","Ordonnance Pikes",25,11],["blue","Ducal Handgunners",24,14],
		["blue","Ducal Lances",26,18]]:
		var id: int = st.next_id
		var u := unit(id,row[1])
		u.team = row[0]
		u.rot = 0.0 if u.team=="red" else PI
		u.pos = Vector2(row[2],row[3])*50
		st.units[id] = u
		st.next_id += 1
	var buf := StreamPeerBuffer.new()
	buf.put_var({"magic":"BlockMove","version":1,"state":st})
	var error: String = server.load_scenario_bytes(buf.data_array)
	check(error.is_empty(),"scenario load "+error)
	if not error.is_empty(): return
	check(server.state.units.size()==11,"scenario count")
	for id in st.units:
		for key in ["name","team","soldiers","formation","brace","anti_cavalry","base_engagement","shooting_ranks","ammo","move"]:
			check(server.state.units[id].get(key)==st.units[id].get(key),"load "+st.units[id].name+" "+key)
	var opening: Dictionary = server.state.duplicate(true)
	opening.orders[1] = {"steps":[],"fire":{"mode":"target","target":7}}
	opening.orders[8] = {"steps":[],"fire":{"mode":"target","target":2}}
	var targets := {}
	for hit in Sim.step_move(move(opening),true).missile: targets[hit.s] = hit.t
	check(targets.get(1)==7 and targets.get(8)==2,"both scenario firing lanes")
	var path := "res://Pike_and_Shot.bmsave"
	if OS.get_cmdline_user_args().has("write-demo") and failures==0 and not FileAccess.file_exists(path):
		var file := FileAccess.open(path,FileAccess.WRITE)
		check(file!=null,"write scenario")
		if file:
			file.store_buffer(buf.data_array)
			file.close()
			check(server.load_scenario_bytes(FileAccess.get_file_as_bytes(path)).is_empty(),"load file")

func start():
	server = root.get_node("Server")
	var before := Time.get_ticks_msec()
	for roster in Armies.rosters().values(): sheets.merge(roster)
	var args := OS.get_cmdline_user_args()
	if not args.has("extras"): calibrate()
	if not args.has("calibrate"):
		if not args.has("extras"):
			volleys()
			charges()
		lanes()
		sides()
		demo()
	print("PIKE ",trials," trials, ",failures," failures, ",Time.get_ticks_msec()-before," ms")
	quit(int(failures>0))
