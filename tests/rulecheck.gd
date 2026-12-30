extends RefCounted

# Development aid: checks the turn flow on the server (damage bleed-through,
# routing across turns, recovery).
#   Godot_console.exe --headless --path E:\BlockMove -- --solo --rulecheck

const Defs = preload("res://scripts/defs.gd")

var main: Node
var tree: SceneTree
var fails := 0


func run(p_main: Node, _args: Dictionary) -> void:
	main = p_main
	tree = main.get_tree()
	_go.call_deferred()


func check(name: String, ok: bool, detail: String = "") -> void:
	if not ok:
		fails += 1
	print("RULE ", "ok    " if ok else "FAIL  ", name, "" if ok else "  " + detail)


func _until(cond: Callable, limit: float) -> bool:
	var t := 0.0
	while t < limit:
		if cond.call():
			return true
		await tree.create_timer(0.1).timeout
		t += 0.1
	return false


# These checks were written around a 6 x 4 MU block with 100-point stats,
# 12 MU of movement and 8/16/24 MU ranges, so they set those explicitly.
func _unit(team: String, pos: Vector2, rot: float) -> int:
	var id := Game.add_unit(team, pos)
	var u: Dictionary = Game.state["units"][id]
	u["rot"] = rot
	u["w"] = 6.0
	u["density"] = 10
	u["shooting_ranks"] = 120
	u["d"] = 4.0
	for k: String in ["org", "org_max", "morale", "morale_max", "stamina", "stamina_max"]:
		u[k] = 100.0
	u["move"] = 12.0
	u["speed"] = 3.0
	u["ms_short_range"] = 8.0
	u["ms_medium_range"] = 16.0
	u["ms_long_range"] = 24.0
	return id


func _go() -> void:
	Game.pause_action("automatic", 0, 0)
	Game.gm_set_auto_resolve(false)
	var units: Dictionary = Game.state["units"]

	print("Damage")
	var t := _unit("red", Vector2(100, 100), 0.0)
	units[t]["org"] = 10.0
	units[t]["morale"] = 50.0
	Server._damage(t, 25.0, 5.0)
	check("org damage beyond zero carries into morale (10 org, 25 dealt: 15 over)", units[t]["org"] == 0.0 and units[t]["morale"] == 30.0, str(units[t]))
	Server._damage(t, 10.0, 0.0)
	check("with no org left all org damage goes to morale", units[t]["morale"] == 20.0, str(units[t]["morale"]))
	Server._damage(t, 0.0, 5.0)
	check("plain morale damage still works", units[t]["morale"] == 15.0)
	Server._damage(t, 40.0, 0.0)
	check("morale cannot go below zero", units[t]["morale"] == 0.0 and Defs.is_routing(units[t]))
	Game.delete_unit(t)

	print("Rout propagation")
	var origin := Vector2(500, 500)
	var mu: float = Server.Sim.make_world(Game.state).ppm
	var leader := _unit("red", origin, 0.0)
	var flank := _unit("red", origin + Vector2.RIGHT * 4.0 * mu, 0.0)
	var rear := _unit("purple", origin + Vector2.RIGHT * 7.0 * mu, 0.0)
	var outside := _unit("red", origin - Vector2.RIGHT * 4.01 * mu, 0.0)
	var enemy := _unit("blue", origin + Vector2.UP * mu, 0.0)
	Game.state.allies.append(["red", "purple"])
	units[leader].morale_max = 8.0
	units[leader].morale = 1.0
	units[flank].morale_max = 2.0
	units[flank].morale = 2.0
	units[flank].magnitude = 1
	Server._damage(leader, 0.0, 1.0)
	check("8 maximum breaks a 2 morale ally at 4 MU and applies its final marker", not units.has(flank))
	check("the lost ally passes on 0.5 to an allied team beyond the original radius", units[rear].morale == 99.5)
	check("enemies and allies outside 4 MU are unaffected", units[enemy].morale == 100.0 and units[outside].morale == 100.0)
	Server._damage(leader, 0.0, 1.0)
	check("an existing rout does not spread again", units[leader].casualties == 1 and units[rear].morale == 99.5)
	Game.state.allies.pop_back()
	for id in [leader, rear, outside, enemy]:
		Game.delete_unit(id)

	print("Turn flow")
	var r1 := _unit("red", Vector2(500, 500), 0.0)
	var b1 := _unit("blue", Vector2(574, 500), PI)
	var r2 := _unit("red", Vector2(300, 1000), 0.0)
	var b2 := _unit("blue", Vector2(1500, 1000), PI)
	var r3 := _unit("red", Vector2(300, 200), 0.0)
	units[r2]["org"] = 50.0
	units[r2]["morale"] = 90.0
	units[b2]["org"] = 40.0
	units[b2]["rec_org"] = 5.0
	units[r1]["org"] = 80.0
	units[r3]["morale"] = 0.0
	units[r3]["org"] = 20.0
	var r3_start: Vector2 = units[r3]["pos"]
	Game.resolve_turn()
	var in_melee: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("soldiers report sustained contact", in_melee, Game.state["phase"])
	check("routing is simultaneous with contact", units[r3]["pos"] != r3_start)
	check("the two blocks in contact are the only fight", Game.state["engagements"].size() == 1, str(Game.state["engagements"]))
	_resolve_first({"skip": true})
	await _until(func() -> bool: return Game.state["phase"] == "recover", 15.0)
	check("routing block ran from the enemy", units[r3]["pos"].distance_to(r3_start) > 100.0, str(units[r3]["pos"]))
	check("phase moves on to recovery", Game.state["phase"] == "recover", Game.state["phase"])
	var ids: Array = []
	for row: Dictionary in Game.state["recovery"]:
		ids.append(row["id"])
	check("blocks that fought are not offered recovery", not (r1 in ids) and not (b1 in ids), str(ids))
	check("quiet damaged blocks are offered it", r2 in ids and b2 in ids and r3 in ids, str(ids))
	var rows: Array = Game.state["recovery"].duplicate(true)
	var by_id := {}
	for row: Dictionary in rows:
		by_id[row["id"]] = row
	check("default is 1 org, 1 morale", by_id[r2]["org"] == 1.0 and by_id[r2]["mor"] == 1.0, str(by_id[r2]))
	check("the GM's per-block amount is the default", by_id[b2]["org"] == 5.0, str(by_id[b2]))
	by_id[r2]["mor"] = 50.0
	Game.apply_recovery(rows)
	check("recovery is applied", units[r2]["org"] == 51.0 and units[b2]["org"] == 45.0, "%s %s" % [units[r2]["org"], units[b2]["org"]])
	check("recovery cannot pass the maximum", units[r2]["morale"] == 100.0, str(units[r2]["morale"]))
	check("a resting routed block rallies", units[r3]["morale"] == 1.0 and not Defs.is_routing(units[r3]), str(units[r3]["morale"]))
	check("the next turn begins", Game.state["phase"] == "plot" and int(Game.state["turn"]) == 2, "%s %s" % [Game.state["phase"], Game.state["turn"]])

	print("No fights")
	units[b1]["pos"] = Vector2(1500, 300)
	units[r1]["pos"] = Vector2(300, 600)
	Game.resolve_turn()
	var rec: bool = await _until(func() -> bool: return Game.state["phase"] == "recover" or Game.state["phase"] == "melee", 20.0)
	check("a turn with no contact goes straight to recovery", rec and Game.state["phase"] == "recover", Game.state["phase"])
	Game.apply_recovery([])
	check("an empty recovery still ends the turn", Game.state["phase"] == "plot" and int(Game.state["turn"]) == 3, "%s %s" % [Game.state["phase"], Game.state["turn"]])

	print("Shooters")
	var shooter := _unit("red", Vector2(1000, 1250), 0.0)
	var target := _unit("blue", Vector2(1300, 1250), PI)
	units[shooter]["role"] = "missile"
	units[shooter]["org"] = 50.0
	units[target]["org"] = 50.0
	Game.set_orders(shooter, {"steps": [], "fire": {"mode": "target", "target": target}})
	Game.resolve_turn()
	var fired: bool = await _until(func() -> bool: return Game.state["phase"] == "missile", 20.0)
	check("the shot is reported", fired and Game.state["missile_report"].size() == 1, Game.state["phase"])
	Game.apply_missile(Game.state["missile_report"])
	await _until(func(): return Game.state.phase!="move",15.0)
	check("firing spends a point of ammo", units[shooter]["ammo"] == 4.0, str(units[shooter]["ammo"]))
	check("the turn goes on to recovery", Game.state["phase"] == "recover", Game.state["phase"])
	ids = []
	for row: Dictionary in Game.state["recovery"]:
		ids.append(row["id"])
	check("a block that fired does not recover", not (shooter in ids), str(ids))
	check("a block that was shot at does not recover", not (target in ids), str(ids))
	check("a block that did neither still does", r2 in ids, str(ids))
	Game.apply_recovery([])

	print("Fire at will, ammo and supply")
	# The shooter keeps its fire order between turns; give it a second target
	# in range and let it fire at will.
	var target2 := _unit("blue", Vector2(1250, 1320), PI)
	units[shooter]["ammo"] = 3.0
	Game.set_orders(shooter, {"steps": [], "fire": {"mode": "at_will"}})
	check("the at-will order survives the server", Game.get_orders(shooter)["fire"].get("mode") == "at_will", str(Game.get_orders(shooter)))
	Game.resolve_turn()
	var at_will: bool = await _until(func() -> bool: return Game.state["phase"] == "missile", 20.0)
	check("fire at will reports every target in range", at_will and Game.state["missile_report"].size() == 2, str(Game.state["missile_report"].size()))
	check("and splits the damage between them", Game.state["missile_report"].size() == 2 and Game.state["missile_report"][0]["org"] == 1.0, str(Game.state["missile_report"][0].get("org")))
	Game.apply_missile(Game.state["missile_report"])
	await _until(func(): return Game.state.phase!="move",15.0)
	check("two targets still cost only 1 ammo", units[shooter]["ammo"] == 2.0, str(units[shooter]["ammo"]))
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])
	# A wagon beside it as the next turn begins tops it back up.
	var wagon := _unit("red", Vector2(1060, 1250), 0.0)
	units[wagon]["role"] = "wagon"
	# Fire with nothing left: no shots at all.
	units[shooter]["ammo"] = 0.0
	Game.set_orders(shooter, {"steps": [], "fire": {"mode": "at_will"}})
	Game.resolve_turn()
	var quiet: bool = await _until(func() -> bool: return Game.state["phase"] == "recover", 20.0)
	check("a block with no ammo shoots at nothing", quiet and Game.state["missile_report"].is_empty(), Game.state["phase"])
	Game.apply_recovery([])
	check("a wagon in range refills the shooter's ammo as the turn begins", units[shooter]["ammo"] == 5.0, str(units[shooter]["ammo"]))
	check("and spends 1 surplus", units[wagon]["surplus"] == 5.0, str(units[wagon]["surplus"]))

	print("A shooter annihilated by return fire")
	# Two missile blocks that can kill each other. The doomed block's shot is
	# applied first, then the return fire annihilates it; it must not be asked
	# for ammo afterwards, or for anything else.
	Game.set_orders(shooter, {"steps": [], "fire": {"mode": "none"}})
	var doomed := _unit("red", Vector2(1400, 200), 0.0)
	var slayer := _unit("blue", Vector2(1500, 200), PI)
	units[doomed]["role"] = "missile"
	units[slayer]["role"] = "missile"
	units[doomed]["magnitude"] = 1
	units[doomed]["org"] = 1.0
	units[doomed]["morale"] = 1.0
	Game.set_orders(doomed, {"steps": [], "fire": {"mode": "target", "target": slayer}})
	Game.set_orders(slayer, {"steps": [], "fire": {"mode": "target", "target": doomed}})
	Game.resolve_turn()
	var exchanged: bool = await _until(func() -> bool: return Game.state["phase"] == "missile", 20.0)
	check("both blocks fire", exchanged and Game.state["missile_report"].size() == 2, str(Game.state["missile_report"].size()))
	var shots: Array = Game.state["missile_report"].duplicate()
	# Make sure the doomed block's shot is the one applied first.
	shots.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["s"]) == doomed)
	Game.apply_missile(shots)
	await _until(func(): return Game.state.phase!="move",15.0)
	check("a shooter annihilated by the return shot is skipped quietly",
		not units.has(doomed) and Game.state["phase"] in ["melee", "recover", "plot"],
		"%s %s" % [units.has(doomed), Game.state["phase"]])
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	print("Routing fights")
	# The shooter keeps its fire order from turn to turn, as the rules say; the
	# section below is about routing, so have it hold fire first.
	Game.set_orders(shooter, {"steps": [], "fire": {"mode": "none"}})
	# The router runs during movement. Advance the hunter to maintain contact
	# while the fleeing soldiers bunch up against a wide friendly line.
	var hunter := _unit("red", Vector2(1500, 1300), 0.0)
	var trapped := _unit("blue", Vector2(1580, 1300), PI)
	var wall := _unit("blue", Vector2(1660, 1300), PI)
	# Fill each 6 x 4 footprint with four complete ranks at 1 MU pitch.
	for id in [hunter,trapped]:
		units[id].merge({"soldiers":24,"rank_depth":4},true)
	units[wall].merge({"w":12.0,"soldiers":48,"rank_depth":4,"mass":15.0},true)
	units[trapped]["morale"] = 0.0
	units[trapped]["org"] = 100.0
	Game.set_orders(hunter,{"steps":[{"p":Vector2(1540,1300),"face":null,"back":false}]})
	Game.resolve_turn()
	await _until(func() -> bool: return Game.state.phase in ["melee","recover","plot"], 20.0)
	var fight1 := Game.pending_melees().any(func(e): return trapped in [e.a,e.b] and hunter in [e.a,e.b])
	check("a routing block boxed in by a friend is caught in melee", fight1, Game.state["phase"])
	check("the friend in its way did not let it through", units[trapped].pos.x < units[wall].pos.x and units[trapped].pos.x < 1600.0, str(units[trapped]["pos"]))
	check("the sheet shows routing before any fight counts", Game.state["routers"].has(trapped) and not Game.state["forced"].has(trapped), str(Game.state["routers"]))
	check("first time forced to fight is a tally of 0", int(units[trapped]["rout_fights"]) == 0)
	_resolve_first({"skip": true})
	await _until(func() -> bool: return Game.state["phase"] in ["recover", "plot"], 15.0)
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])
	check("the next turn counts it", int(units[trapped]["rout_fights"]) == 1, str(units[trapped]["rout_fights"]))
	# Close the gap left by missing files after the first casualty marker.
	Game.set_orders(hunter,{"steps":[{"p":units[trapped].pos,"face":null,"back":false}]})
	Game.resolve_turn()
	var fight2: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("it is caught again", fight2 and Game.state["routers"].has(trapped) and trapped in [Game.state["engagements"][Game.state["eng_index"]]["a"], Game.state["engagements"][Game.state["eng_index"]]["b"]], Game.state["phase"])
	check("and the sheet now shows one turn already", int(units[trapped]["rout_fights"]) == 1)
	if not fight2 or Game.pending_melees().is_empty():
		tree.quit(1)
		return
	var eng: Dictionary = Game.state["engagements"][Game.state["eng_index"]]
	var kill_key := "a_kill" if eng["a"] == trapped else "b_kill"
	_resolve_first({"skip": true, kill_key: true})
	check("an annihilated block is gone", not units.has(trapped), str(units.keys()))
	check("nothing else is removed", units.has(hunter) and units.has(wall))
	var told := false
	for line: String in Game.state["log"]:
		if "annihilated" in line:
			told = true
	check("the log records it", told)
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	print("RULE %d failed" % fails)
	tree.quit(1 if fails > 0 else 0)

func _resolve_first(d: Dictionary) -> void:
	var pending := Game.pending_melees()
	if not pending.is_empty():
		Game.select_melee(pending[0]["ruling_id"])
		Game.apply_melee(d)
