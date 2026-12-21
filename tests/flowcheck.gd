extends RefCounted

# Temporary development check for the turn flow: leftover movement after the
# fighting, and cavalry breakthroughs. Run with:
#   Godot_console.exe --headless --path E:\BlockMove -- --solo --flowcheck

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")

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
	print("FLOW ", "ok    " if ok else "FAIL  ", name, "" if ok else "  " + detail)


func _until(cond: Callable, limit: float) -> bool:
	var t := 0.0
	while t < limit:
		if cond.call():
			return true
		await tree.create_timer(0.1).timeout
		t += 0.1
	return false


func _unit(team: String, pos: Vector2, rot: float) -> int:
	var id := Game.add_unit(team, pos)
	var u: Dictionary = Game.state["units"][id]
	u["rot"] = rot
	u["w"] = 6.0
	u["d"] = 4.0
	for k: String in ["org", "org_max", "morale", "morale_max", "stamina", "stamina_max"]:
		u[k] = 100.0
	u["move"] = 12.0
	u["speed"] = 3.0
	return id


func _order(uid: int, to: Vector2) -> void:
	Game.set_orders(uid, {"steps": [{"p": to, "back": false, "face": null}], "fire": {"mode": "none"}})


func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return absf(a) * 0.5


func _to_plot() -> void:
	if Game.state["phase"] != "plot":
		Game.abort_to_plot()


func _wipe() -> void:
	for uid: int in Game.state["units"].keys():
		Game.delete_unit(uid)


func _go() -> void:
	Game.pause_action("automatic", 0, 0)
	Game.gm_set_auto_resolve(false)
	var units: Dictionary = Game.state["units"]

	print("Leftover movement after the fighting")
	var a := _unit("red", Vector2(500, 500), 0.0)
	var b := _unit("blue", Vector2(620, 500), PI)
	units[b]["org"] = 5.0
	units[b]["morale"] = 5.0
	_order(a, Vector2(740, 500))
	Game.resolve_turn()
	var in_melee: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("the two blocks meet", in_melee, Game.state["phase"])
	var stopped: Vector2 = units[a]["pos"]
	check("the mover is held up short of its checkpoint", stopped.x < 560.0 and stopped.x >= 520.0, str(stopped))
	_resolve_first({"a_org": 20.0, "a_mor": 20.0, "a_lvl": "overwhelming",
		"b_org": 0.0, "b_mor": 0.0, "b_lvl": "negligible"})
	check("the broken block routs", Defs.is_routing(units[b]) if units.has(b) else false)
	check("the first turn of fighting costs no stamina yet",
		float(units[a]["stamina"]) == 100.0 and int(units[a]["fight_turns"]) == 1,
		str([float(units[a]["stamina"]), int(units[a]["fight_turns"])]))
	await _until(func() -> bool: return Game.state["phase"] != "move", 12.0)
	check("the turn goes on to the pursuit step", Game.state["phase"] == "pursue", Game.state["phase"])
	var moved_on: bool = await _until(func() -> bool: return Game.state["phase"] != "pursue", 25.0)
	check("the pursuit plays out", moved_on, Game.state["phase"])
	check("the held-up block carried on once the way was clear",
		units[a]["pos"].x > stopped.x + 20.0, "%s -> %s" % [stopped, units[a]["pos"]])
	check("and the broken block ran", units[b]["pos"].x > 620.0, str(units[b]["pos"]))
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	print("Cavalry breakthrough")
	_wipe()
	a = _unit("red", Vector2(300, 500), 0.0)
	units[a]["branch"] = "cavalry"
	units[a]["move"] = 30.0
	units[a]["speed"] = 6.0
	b = _unit("blue", Vector2(700, 500), PI)
	units[b]["morale"] = 0.0
	var c := _unit("blue", Vector2(820, 500), PI)
	_order(a, Vector2(1100, 500))
	Game.resolve_turn()
	in_melee = await _until(func() -> bool: return Game.state["phase"] in ["melee", "recover"], 20.0)
	var overruns: Array = Game.state["overruns"]
	check("the ride through the routed block is recorded", overruns.size() == 1 and overruns[0]["a"] == a and overruns[0]["b"] == b, str(overruns))
	var found := false
	for e: Dictionary in Game.state["engagements"]:
		if e.get("overrun", false):
			found = true
	check("and fights it on the resolution sheet", found, str(Game.state["engagements"]))
	check("cavalry stops for the overrun ruling", units[a]["pos"].x < 700.0 and Game.state.get("movement_paused", false))
	_resolve_first({"skip": true})
	await _until(func() -> bool: return Game.state["phase"] != "move", 20.0)
	check("the rider got past it", units[a]["pos"].x > 700.0, str(units[a]["pos"]))
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	print("Formations")
	_to_plot()
	_wipe()
	var b1 := _unit("red", Vector2(500, 500), 0.0)
	var b2 := _unit("red", Vector2(500, 600), 0.0)
	var b3 := _unit("red", Vector2(500, 700), 0.0)
	var foe := _unit("blue", Vector2(1400, 600), PI)
	main.board.select_many([b1, b2, b3], false)
	check("selecting them all picks the three blocks", main.board.group().size() == 3, str(main.board.sel_ids))
	main.board.toggle_group()
	check("Ctrl+G makes them a group", Game.state["groups"].size() == 1 and Game.state["groups"][0].size() == 3, str(Game.state["groups"]))
	main.board.select(b2)
	check("touching one member selects the whole formation", main.board.sel_ids.size() == 3 and b1 in main.board.sel_ids and b3 in main.board.sel_ids, str(main.board.sel_ids))
	check("and ordering it orders the formation", main.board.group().size() == 3, str(main.board.group()))
	var legs: Dictionary = main.board._build_leg(main.board._end_pos(b1) + Vector2(120, 0), false)
	check("a formation move gives every member a leg", legs.size() == 3, str(legs.keys()))
	var offs: Array = []
	for uid: int in legs:
		offs.append(legs[uid][legs[uid].size() - 1]["p"] - Game.state["units"][uid]["pos"])
	var same := true
	for o: Vector2 in offs:
		if o.distance_to(offs[0]) > 0.01:
			same = false
	check("each member moves by the same offset, keeping the shape", same, str(offs))

	# Pivoting: the block you turn stays put and turns, the rest swing round it.
	for uid: int in [b1, b2, b3]:
		Game.state["units"][uid]["move"] = 40.0
	main.board.select(b3)
	check("the block you turn is the pivot", main.board.sel_unit == b3, str(main.board.sel_unit))
	var wd := Sim.make_world(Game.state)
	var plans: Dictionary = main.board._build_pivot(main.board.group(), PI / 2.0)
	check("a pivot plans a leg for every member", plans.size() == 3, str(plans.keys()))
	check("the whole formation can make the swing", main.board._all_complete(plans))
	var pv: Vector2 = Game.state["units"][b3]["pos"]
	var ends := {}
	for uid: int in [b1, b2, b3]:
		ends[uid] = Sim.walk(wd, Game.state["units"][uid], plans[uid])
	check("the pivot block stays where it is",
		ends[b3]["end_pos"].distance_to(pv) < 0.5, str(ends[b3]["end_pos"]))
	var want1: Vector2 = pv + (Game.state["units"][b1]["pos"] - pv).rotated(PI / 2.0)
	var want2: Vector2 = pv + (Game.state["units"][b2]["pos"] - pv).rotated(PI / 2.0)
	check("the far block swings round the pivot", ends[b1]["end_pos"].distance_to(want1) < 0.5, str([ends[b1]["end_pos"], want1]))
	check("so does the one between", ends[b2]["end_pos"].distance_to(want2) < 0.5, str([ends[b2]["end_pos"], want2]))
	var turned := true
	for uid: int in [b1, b2, b3]:
		if absf(angle_difference(ends[uid]["end_rot"], PI / 2.0)) > 0.02:
			turned = false
	check("every block turns with it, keeping the formation", turned, str(ends[b1]["end_rot"]))
	check("the pivot swings the far block further than it can walk in one turn",
		absf(float(Game.state["units"][b1]["move"]) - 40.0) < 0.01, "move")

	# A swing the far block cannot afford stops the whole formation short.
	Game.state["units"][b1]["move"] = 12.0
	plans = main.board._build_pivot(main.board.group(), PI / 2.0)
	check("a swing the far block cannot afford still plans for everyone", main.board._all_complete(plans), str(plans.keys()))
	var short: Dictionary = Sim.walk(wd, Game.state["units"][b1], plans[b1])
	var pivot_short: Dictionary = Sim.walk(wd, Game.state["units"][b3], plans[b3])
	check("and it stops the swing short rather than breaking the shape",
		short["end_pos"].distance_to(Game.state["units"][b1]["pos"]) < want1.distance_to(Game.state["units"][b1]["pos"]) - 1.0,
		str(short["end_pos"]))
	check("so the pivot block only turns part of the way",
		absf(angle_difference(0.0, pivot_short["end_rot"])) < PI / 2.0 - 0.01 and absf(angle_difference(0.0, pivot_short["end_rot"])) > 0.01,
		str(pivot_short["end_rot"]))
	Game.state["units"][b1]["move"] = 12.0

	main.board.toggle_group()
	check("Ctrl+G again breaks the group up", Game.state["groups"].is_empty(), str(Game.state["groups"]))
	main.board.select(b2)
	check("and then one block can be ordered alone", main.board.group().size() == 1, str(main.board.sel_ids))
	main.board.select_many([b2, b3], false)
	main.board.toggle_group()
	check("a pair can be grouped", Game.state["groups"].size() == 1, str(Game.state["groups"]))
	Game.delete_unit(b2)
	check("deleting a block drops it from its group", Game.state["groups"].is_empty(), str(Game.state["groups"]))

	print("Welds")
	_to_plot()
	_wipe()
	var w1 := _unit("red", Vector2(500, 500), 0.0)
	var w2 := _unit("red", Vector2(500, 600), 0.0)
	var w3 := _unit("red", Vector2(500, 700), 0.0)
	var apart := _unit("red", Vector2(1400, 500), 0.0)
	for uid: int in [w1, w2, w3]:
		Game.state["units"][uid]["move"] = 40.0
	main.board.select_many([w1, w2, w3], false)
	main.board.toggle_weld()
	check("Ctrl+L welds touching blocks", Game.state["welds"].size() == 1 and Game.state["welds"][0].size() == 3, str(Game.state["welds"]))
	check("the blocks are one mass", Sim.all_touching(Sim.make_world(Game.state), Game.state["units"], Game.state["welds"][0]))
	main.board.select(w1)
	var weld: Array = Game.weld_members(w1)
	check("dragging any member finds the weld", weld.size() == 3, str(weld))
	var wplans: Dictionary = main.board._build_weld(weld, PI / 2.0)
	check("the weld plans a leg for every member and they can all make it",
		wplans.size() == 3 and main.board._all_complete(wplans), str(wplans.keys()))
	var centre := Vector2.ZERO
	for uid: int in weld:
		centre += Game.state["units"][uid]["pos"]
	centre /= weld.size()
	check("the cluster turns about its own centre", centre.distance_to(Game.state["units"][w2]["pos"]) < 0.01, str(centre))
	var swung := true
	for uid: int in weld:
		var want_pos: Vector2 = centre + (Game.state["units"][uid]["pos"] - centre).rotated(PI / 2.0)
		var res: Dictionary = Sim.walk(Sim.make_world(Game.state), Game.state["units"][uid], wplans[uid])
		if res["end_pos"].distance_to(want_pos) > 0.5 or absf(angle_difference(res["end_rot"], PI / 2.0)) > 0.02:
			swung = false
	check("each block swings to its rotated place and turns with the cluster", swung, str(wplans))
	# A weld moves as one body too, whichever block you take hold of.
	var wlegs: Dictionary = main.board._build_leg(main.board._end_pos(w1) + Vector2(120, 0), false)
	check("dragging one welded block gives every member a leg", wlegs.size() == 3, str(wlegs.keys()))
	var woffs: Array = []
	for uid: int in wlegs:
		woffs.append(wlegs[uid][wlegs[uid].size() - 1]["p"] - Game.state["units"][uid]["pos"])
	var wsame := true
	for o: Vector2 in woffs:
		if o.distance_to(woffs[0]) > 0.01:
			wsame = false
	check("and the whole cluster moves by one shared offset", wsame, str(woffs))
	main.board.toggle_weld()
	check("Ctrl+L again breaks the weld up", Game.state["welds"].is_empty(), str(Game.state["welds"]))
	main.board.select_many([w1, apart], false)
	main.board.toggle_weld()
	check("blocks that are not touching cannot be welded", Game.state["welds"].is_empty(), str(Game.state["welds"]))
	check("and the log says why", "not all touching" in "\n".join(Game.state["log"]), str(Game.state["log"].back()))
	main.board.select_many([w1, w2, w3], false)
	main.board.toggle_weld()
	# A weld holds after movement has spread the blocks about.
	Game.state["units"][w3]["pos"] = Vector2(Game.state["units"][w3]["pos"]) + Vector2(0, 600)
	Game.touch()
	main.board.select(w1)
	var spread: Dictionary = main.board._build_leg(main.board._end_pos(w1) + Vector2(120, 0), false)
	check("a weld spread apart by movement still moves as one body", spread.size() == 3, str(spread.keys()))
	Game.state["units"][w3]["pos"] = Vector2(Game.state["units"][w3]["pos"]) - Vector2(0, 600)
	# A block of the weld that is routing cannot be ordered, so it is left out.
	Game.state["units"][w2]["morale"] = 0.0
	main.board.select(w1)
	var with_rout: Dictionary = main.board._build_leg(main.board._end_pos(w1) + Vector2(120, 0), false)
	check("a routing block of the weld is left out and the rest still move as one",
		with_rout.size() == 2 and not with_rout.has(w2), str(with_rout.keys()))
	Game.state["units"][w2]["morale"] = 100.0
	Game.delete_unit(w2)
	check("deleting a block drops it from its weld",
		Game.state["welds"].size() == 1 and not (w2 in Game.state["welds"][0]) and Game.state["welds"][0].size() == 2,
		str(Game.state["welds"]))
	Game.delete_unit(w1)
	check("and a weld left with one block is dropped", Game.state["welds"].is_empty(), str(Game.state["welds"]))

	print("Stamina over a long fight")
	_to_plot()
	_wipe()
	var s1 := _unit("red", Vector2(500, 500), 0.0)
	var s2 := _unit("blue", Vector2(585, 500), PI)
	var s0: float = float(Game.state["units"][s1]["stamina"])
	var t0: int = int(Game.state["turn"])
	Game.resolve_turn()
	var met: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("the two blocks come to blows", met, Game.state["phase"])
	_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])
	check("the first turn of a fight costs no stamina",
		float(Game.state["units"][s1]["stamina"]) == s0 and int(Game.state["units"][s1]["fight_turns"]) == 1,
		str([float(Game.state["units"][s1]["stamina"]), int(Game.state["units"][s1]["fight_turns"])]))
	Game.resolve_turn()
	met = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("they are still locked together", met, Game.state["phase"])
	_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])
	check("the second turn of fighting costs a point of stamina",
		float(Game.state["units"][s1]["stamina"]) == s0 - 1.0 and int(Game.state["units"][s1]["fight_turns"]) == 2,
		str([float(Game.state["units"][s1]["stamina"]), int(Game.state["units"][s1]["fight_turns"])]))
	# A turn out of contact breaks the run.
	var settled: bool = await _until(func() -> bool: return Game.state["phase"] == "plot", 25.0)
	check("the turn is over before the next one", settled, Game.state["phase"])
	Game.delete_unit(s2)
	Game.resolve_turn()
	var rested: bool = await _until(func() -> bool: return Game.state["phase"] == "plot" and int(Game.state["units"][s1]["fight_turns"]) == 0, 30.0)
	check("a turn without fighting resets the run", rested,
		"phase=%s ft=%d" % [Game.state["phase"], int(Game.state["units"][s1]["fight_turns"])])

	print("Cavalry riding down one block after another")
	_to_plot()
	_wipe()
	var rider := _unit("red", Vector2(400, 500), 0.0)
	Game.state["units"][rider]["branch"] = "cavalry"
	Game.state["units"][rider]["move"] = 45.0
	Game.state["units"][rider]["speed"] = 6.0
	for i in 3:
		var victim := _unit("blue", Vector2(700 + 250 * i, 500), PI)
		Game.state["units"][victim]["morale"] = 1.0
		Game.state["units"][victim]["org"] = 1.0
	_order(rider, Vector2(1400, 500))
	Game.resolve_turn()
	var rounds := 0
	while rounds < 6:
		var blows: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 25.0)
		if not blows:
			break
		rounds += 1
		# The rider strikes the block in front; two points break a block with one.
		_resolve_first({"a_org": 2.0, "a_mor": 2.0, "a_lvl": "winning",
			"b_org": 0.0, "b_mor": 0.0, "b_lvl": "negligible"})
	check("the rider engaged again after each block broke", rounds >= 3, str(rounds))
	check("and rode on until its movement was gone",
		float(Game.state["units"][rider]["pos"].x) > 1150.0, str(Game.state["units"][rider]["pos"]))

	print("Terrain markers")
	_to_plot()
	var marker_path := (OS.get_environment("BLOCKMOVE_TEST_DIR") if OS.has_environment("BLOCKMOVE_TEST_DIR") else OS.get_user_data_dir()).path_join("flowcheck_markers.png")
	var mark := Image.create(40, 40, false, Image.FORMAT_RGBA8)
	mark.fill(Color(0, 0, 0, 0))
	for y in range(5, 20):
		for x in range(5, 20):
			mark.set_pixel(x, y, Color(0.2, 0.75, 0.2))
	mark.save_png(marker_path)
	var before: int = Game.state["zones"].size()
	var note: String = Game.load_terrain_markers(marker_path)
	check("loading a marker image adds terrain zones",
		Game.state["zones"].size() > before and "Added" in note, note)
	var last: Dictionary = Game.state["zones"][Game.state["zones"].size() - 1]
	check("of the kind its colour asked for", last["type"] == "rough", str(last["type"]))
	check("and a new area arrives with the defaults of its kind",
		last["blocks_los"] == ["hiding"] and last["pen_light"] == 30.0 and last["dmg_light"] == 0.0 and last["adv_defend"] == 1.0,
		str(last))
	check("and the log records it", "Terrain markers read" in "\n".join(Game.state["log"]), str(Game.state["log"].back()))

	print("Erasing terrain")
	_to_plot()
	for z: Dictionary in Game.state["zones"].duplicate():
		Game.delete_zone(z["id"])
	check("the map starts clear", Game.state["zones"].is_empty(), str(Game.state["zones"].size()))
	var wide := PackedVector2Array([Vector2(200, 200), Vector2(800, 200), Vector2(800, 800), Vector2(200, 800)])
	var zid: int = Game.add_zone("rough", wide)
	check("an area is added", Game.state["zones"].size() == 1, str(Game.state["zones"].size()))
	var bite := PackedVector2Array([Vector2(600, 600), Vector2(900, 600), Vector2(900, 900), Vector2(600, 900)])
	Game.erase_zones(bite)
	var left: Dictionary = Game.find_zone(zid)
	check("erasing a corner pares the area back and keeps the rest",
		not left.is_empty() and absf(_poly_area(left["poly"]) - 320000.0) < 1000.0, str(left.get("poly")))
	# An erase dropped inside an area cannot cut a hole, so it leaves it alone.
	var keep: PackedVector2Array = left["poly"]
	var inside := PackedVector2Array([Vector2(300, 300), Vector2(400, 300), Vector2(400, 400), Vector2(300, 400)])
	Game.erase_zones(inside)
	var after: Dictionary = Game.find_zone(zid)
	check("an erase inside an area leaves it alone", not after.is_empty() and after["poly"] == keep, str(after.get("poly")))
	# A shape that cuts right across splits the area in two.
	var across := PackedVector2Array([Vector2(0, 450), Vector2(1000, 450), Vector2(1000, 550), Vector2(0, 550)])
	Game.erase_zones(across)
	check("an erase right across an area splits it in two", Game.state["zones"].size() == 2, str(Game.state["zones"].size()))
	for z: Dictionary in Game.state["zones"].duplicate():
		Game.delete_zone(z["id"])
	check("and the map is clear again", Game.state["zones"].is_empty(), str(Game.state["zones"].size()))

	print("Combining terrain")
	_to_plot()
	var part_a: int = Game.add_zone("rough", PackedVector2Array([Vector2(200, 200), Vector2(600, 200), Vector2(600, 600), Vector2(200, 600)]))
	Game.find_zone(part_a)["height"] = 4
	var part_b: int = Game.add_zone("height", PackedVector2Array([Vector2(500, 300), Vector2(900, 300), Vector2(900, 700), Vector2(500, 700)]))
	Game.merge_zones([part_a, part_b])
	var joined: Dictionary = Game.find_zone(part_a)
	check("two touching areas combine into one",
		Game.state["zones"].size() == 1 and not joined.is_empty(), str(Game.state["zones"].size()))
	check("the combined area keeps the numbers of the main one",
		not joined.is_empty() and joined["type"] == "rough" and int(joined["height"]) == 4, str(joined))
	check("and its outline is the union of both",
		not joined.is_empty() and absf(_poly_area(joined["poly"]) - 290000.0) < 3000.0, str(_poly_area(joined["poly"])))
	var far_zone: int = Game.add_zone("rough", PackedVector2Array([Vector2(1200, 1100), Vector2(1400, 1100), Vector2(1400, 1300), Vector2(1200, 1300)]))
	Game.merge_zones([part_a, far_zone])
	check("areas that do not touch refuse to combine",
		Game.state["zones"].size() == 2 and "not all touching" in "\n".join(Game.state["log"]), str(Game.state["zones"].size()))
	Game.delete_zones([part_a, far_zone])
	check("deleting several areas at once clears them", Game.state["zones"].is_empty(), str(Game.state["zones"].size()))

	print("Fog of war")
	_to_plot()
	_wipe()
	var fog_red := _unit("red", Vector2(500, 500), 0.0)
	var fog_near := _unit("blue", Vector2(700, 500), PI)
	var fog_far := _unit("blue", Vector2(1200, 500), PI)
	Game.state["map"]["spot_mu"] = 15.0
	var red_sees: Dictionary = Server._state_for("red")["units"]
	check("a side sees its own blocks and the enemy it can spot",
		red_sees.has(fog_red) and red_sees.has(fog_near) and not red_sees.has(fog_far), str(red_sees.keys()))
	var blue_sees: Dictionary = Server._state_for("blue")["units"]
	check("and the other side sees its own, and the enemy near enough to spot",
		blue_sees.has(fog_near) and blue_sees.has(fog_far) and blue_sees.has(fog_red), str(blue_sees.keys()))
	check("the Game Master still sees everything",
		Game.state["units"].has(fog_red) and Game.state["units"].has(fog_far), str(Game.state["units"].size()))
	Game.state["map"]["spot_mu"] = 0.0
	var open: Dictionary = Server._state_for("red")["units"]
	check("with the fog switched off everything is shown", open.has(fog_far), str(open.keys()))

	print("Formations")
	_to_plot()
	_wipe()
	var foot := _unit("red", Vector2(500, 500), 0.0)
	var horse := _unit("blue", Vector2(900, 500), PI)
	Game.set_formation(foot, "square")
	check("a formation can be set on a block",
		str(Game.state["units"][foot]["formation"]) == "square", str(Game.state["units"][foot]["formation"]))
	check("and the log records it", "square formation" in "\n".join(Game.state["log"]), str(Game.state["log"].back()))
	Game.set_formation(foot, "rubbish")
	check("and nonsense is refused", str(Game.state["units"][foot]["formation"]) == "square", str(Game.state["units"][foot]["formation"]))
	Game.set_formation(horse, "wedge")
	check("any block can take a formation",
		str(Game.state["units"][horse]["formation"]) == "wedge", str(Game.state["units"][horse]["formation"]))

	print("Initiative")
	_to_plot()
	_wipe()
	var slow_red := _unit("red", Vector2(500, 500), 0.0)
	_unit("blue", Vector2(585, 500), PI)
	var quick_red := _unit("red", Vector2(500, 800), 0.0)
	_unit("blue", Vector2(585, 800), PI)
	Game.state["units"][quick_red]["initiative"] = 9.0
	Game.resolve_turn()
	var came_to_blows: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("both pairs are fighting", came_to_blows and Game.state["engagements"].size() == 2, str(Game.state["engagements"].size()))
	var found_slow := false
	var found_quick := false
	for e: Dictionary in Game.state["engagements"]:
		if int(e["a"]) == slow_red or int(e["b"]) == slow_red:
			found_slow = true
		if int(e["a"]) == quick_red or int(e["b"]) == quick_red:
			found_quick = true
	check("the slow and the quick block are both in a fight", found_slow and found_quick, str(Game.state["engagements"]))
	check("the quicker fight is suggested first",
		int(Game.state["engagements"][0]["a"]) == quick_red or int(Game.state["engagements"][0]["b"]) == quick_red,
		str(Game.state["engagements"][0]))

	if came_to_blows and Game.state["engagements"].size() == 2:
		var first: Dictionary = Game.state["engagements"][0]
		var second: Dictionary = Game.state["engagements"][1]
		check("no fight opens automatically", not main.melee.visible)
		var marker: Vector2 = main.board._fight_markers(Game.pending_melees())[1]
		main.board._left_press((marker - main.board.cam.position) * main.board._zoom() + main.board.get_viewport_rect().size * 0.5)
		check("clicking the second fight opens its sheet", main.melee.visible and Game.selected_melee() == second)
		Game.select_melee(-1)
		check("back leaves both pending", not main.melee.visible and Game.pending_melees().size() == 2)
		Game.select_melee(second["ruling_id"])
		main.melee._on_skip()
		check("only the chosen fight was resolved", Game.pending_melees() == [first] and not main.melee.visible)
		Game.select_melee(first["ruling_id"])
		Server.apply_melee(1, {"skip": true, "ruling_id": second["ruling_id"]})
		check("a repeated ruling does not consume the next encounter", Game.selected_melee() == first)
		var cancelled_survivor: int = first["b"]
		units[cancelled_survivor]["org"] = 90.0
		Game.delete_unit(first["a"])
		check("a cancelled fight leaves its other participant eligible for recovery",
			Game.state["phase"] == "recover" and Game.state["recovery"].any(
				func(row: Dictionary) -> bool: return row["id"] == cancelled_survivor))
		check("removing a unit in the current fight cannot strand the turn", Game.state["phase"] != "melee")

	print("Abort restores the pre-resolution plot")
	_to_plot()
	_wipe()
	var rollback_start := Vector2(500, 500)
	var rollback_mover := _unit("red", rollback_start, 0.0)
	_unit("blue", Vector2(700, 500), PI)
	_order(rollback_mover, Vector2(780, 500))
	Game.resolve_turn()
	var rollback_ready: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("the turn has already moved the plotted block",
		rollback_ready and units[rollback_mover]["pos"] != rollback_start)
	if rollback_ready:
		var save_path := "user://flowcheck-%d.bmsave" % Time.get_ticks_usec()
		var save_error := Game.save_scenario(save_path)
		check("a mid-turn save is refused before writing", "roll back" in save_error and not FileAccess.file_exists(save_path))
		if FileAccess.file_exists(save_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
		Game.gm_set_unit_field(rollback_mover, "org", 7.0)
		Game.abort_to_plot()
	check("rollback restores the original pose, stats and plotted route",
		rollback_ready and Game.state["phase"] == "plot" and units[rollback_mover]["pos"] == rollback_start
		and units[rollback_mover]["org"] == 100.0 and Game.get_orders(rollback_mover)["steps"].size() == 1)

	await _check_moving_fire()
	await _check_two_pauses()
	await _check_contact_pauses()
	await _check_pursuit_pause()
	_check_volleys()
	check("late ruling credits the entire previous segment", is_equal_approx(Server._resume_offset(6.0, 0.0), 6.0))
	check("early ruling keeps the unplayed part", is_equal_approx(Server._resume_offset(6.0, 4.0 + Server.MOVE_GRACE), 2.0))
	check("grace never counts as unplayed animation", is_equal_approx(Server._resume_offset(6.0, 0.3), 6.0))

	print("Mutual blows land together")
	_to_plot()
	_wipe()
	var mutual_a := _unit("red", Vector2(500, 500), 0.0)
	var mutual_b := _unit("blue", Vector2(585, 500), PI)
	for id: int in [mutual_a, mutual_b]:
		units[id]["magnitude"] = 1
		units[id]["org"] = 1.0
	Server._begin_melee()
	check("the new pair is in mutual melee", Game.state["phase"] == "melee"
		and Game.state["engagements"].size() == 1 and Game.state["engagements"][0]["mutual"])
	_resolve_first({"a_org": 1.0, "a_mor": 0.0, "b_org": 1.0, "b_mor": 0.0})
	check("both blocks can be annihilated in the same fight", not units.has(mutual_a) and not units.has(mutual_b))

	print("A wedge that pierces a rear")
	_to_plot()
	_wipe()
	var piercer := _unit("red", Vector2(500, 500), 0.0)
	Game.state["units"][piercer]["formation"] = "wedge"
	Game.state["units"][piercer]["move"] = 30.0
	_unit("blue", Vector2(700, 500), 0.0)
	_order(piercer, Vector2(1200, 500))
	Game.resolve_turn()
	# A wedge is held at the block until the Game Master rules it through.
	await _until(func() -> bool: return Game.state["phase"] == "breakthrough", 20.0)
	if Game.state["phase"] == "breakthrough":
		Game.apply_breakthrough({"through": true, "skip": true})
	var clashed: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("the wedge comes to blows", clashed, Game.state["phase"])
	var rear_fight: Dictionary = {}
	for e: Dictionary in Game.state["engagements"]:
		if int(e["a"]) == piercer or int(e["b"]) == piercer:
			rear_fight = e
	check("a wedge that drove clean through a rear still fights it",
		not rear_fight.is_empty(), str(Game.state["engagements"]))
	check("and it is a one-sided rear attack, with the wedge as the striker",
		str(rear_fight.get("kind", "")) == "rear" and int(rear_fight.get("a", 0)) == piercer
			and not bool(rear_fight.get("mutual", true)),
		str(rear_fight))
	check("rear attack waits for a ruling before crossing", Game.state["units"][piercer]["pos"].x < 700.0)
	_resolve_first({"skip": true})
	await _until(func() -> bool: return Game.state["phase"] != "move", 20.0)
	check("it really did come out the far side",
		float(Game.state["units"][piercer]["pos"].x) > 740.0, str(Game.state["units"][piercer]["pos"]))
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})

	print("A wedge that stops against a front")
	_to_plot()
	_wipe()
	var stopper := _unit("red", Vector2(500, 500), 0.0)
	Game.state["units"][stopper]["formation"] = "wedge"
	Game.state["units"][stopper]["move"] = 30.0
	_unit("blue", Vector2(700, 500), PI)
	_order(stopper, Vector2(1200, 500))
	Game.resolve_turn()
	await _until(func() -> bool: return Game.state["phase"] == "breakthrough", 20.0)
	if Game.state["phase"] == "breakthrough":
		Game.apply_breakthrough({"through": true, "skip": true})
	clashed = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	var its_fights := 0
	for e: Dictionary in Game.state["engagements"]:
		if int(e["a"]) == stopper or int(e["b"]) == stopper:
			its_fights += 1
	check("a wedge held against a front gives one fight, not two",
		clashed and its_fights == 1, str(Game.state["engagements"]))
	check("and it is fought front to front, both ways",
		Game.state["engagements"].size() == 1 and bool(Game.state["engagements"][0]["mutual"])
			and str(Game.state["engagements"][0]["kind"]) == "front",
		str(Game.state["engagements"]))

	print("Breakthroughs")
	_to_plot()
	_wipe()
	var breach := _unit("red", Vector2(500, 500), 0.0)
	Game.state["units"][breach]["formation"] = "wedge"
	Game.state["units"][breach]["move"] = 30.0
	var wall := _unit("blue", Vector2(700, 500), PI)
	Game.state["units"][wall]["density"] = 9.0
	_order(breach, Vector2(1200, 500))
	Game.resolve_turn()
	var asked: bool = await _until(func() -> bool: return Game.state["phase"] == "breakthrough", 25.0)
	check("the movement stops and asks the Game Master", asked, Game.state["phase"])
	var ask: Dictionary = Game.state.get("ask", {})
	check("and the question names both blocks, with what it will cost",
		not ask.is_empty() and int(ask.get("a", -1)) == breach and int(ask.get("b", -1)) == wall
			and float(ask.get("cost", 0.0)) > 0.0, str(ask))
	check("the wedge is held short of the block",
		Game.state["units"][breach]["pos"].x < 660.0, str(Game.state["units"][breach]["pos"]))
	# While the screen is up the wedge must sit where it actually got to, not
	# back at the spot it started the move from.
	check("and it sits where it got to, not back where it started",
		Game.state["units"][breach]["pos"].x > 560.0, str(Game.state["units"][breach]["pos"]))
	Game.apply_breakthrough({"through": false, "skip": true})
	asked = await _until(func() -> bool: return Game.state["phase"] == "melee", 25.0)
	check("ruled against, the turn goes on to the melee", asked, Game.state["phase"])
	check("and the wedge never got past the block",
		Game.state["units"][breach]["pos"].x < 680.0, str(Game.state["units"][breach]["pos"]))
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	_to_plot()
	_wipe()
	var charger := _unit("red", Vector2(300, 500), 0.0)
	Game.state["units"][charger]["formation"] = "wedge"
	Game.state["units"][charger]["branch"] = "cavalry"
	Game.state["units"][charger]["move"] = 30.0
	Game.state["units"][charger]["speed"] = 6.0
	var obstacle := _unit("blue", Vector2(700, 500), PI)
	_order(charger, Vector2(1300, 500))
	Game.resolve_turn()
	asked = await _until(func() -> bool: return Game.state["phase"] == "breakthrough", 25.0)
	check("a cavalry wedge is held at the block as well", asked, Game.state["phase"])
	# The map must play the movement out to where the wedge is held, hold it
	# there while the screen is up, and carry on from that spot when the ruling
	# comes back - not snap back and start the move over.
	var board: Node = main.board
	var was_at := 0.0
	if board != null:
		var played: bool = await _until(func() -> bool:
			return float(board._tl_t) >= float(board._tl.get("duration", 0.0)), 30.0)
		check("the movement plays out to where the wedge is held", played,
			"%s of %s" % [board._tl_t, board._tl.get("duration", 0.0)])
		await tree.create_timer(2.5).timeout
		var held_at: Array = board._pose(charger)
		check("and the map holds it there while the screen is up",
			board.playing and held_at[0].x > 450.0,
			"playing %s at %s, from 300" % [board.playing, held_at[0]])
		was_at = float(board._tl_t)
	Game.apply_breakthrough({"through": true, "skip": false,
		"a_org": 2.0, "a_mor": 0.0, "b_org": 1.0, "b_mor": 0.0})
	var carried_on: bool = await _until(func() -> bool: return Game.state["phase"] != "breakthrough", 25.0)
	check("ruled through, the movement carries on", carried_on, Game.state["phase"])
	if board != null:
		check("and the animation carries on from where it was held, not from the start",
			float(board._tl_t) >= was_at - 0.2, "t %s -> %s" % [was_at, board._tl_t])
	check("and the block took the damage the Game Master set",
		float(Game.state["units"][obstacle]["org"]) < float(Game.state["units"][obstacle]["org_max"]),
		str(Game.state["units"][obstacle]["org"]))
	check("the wedge took its share too",
		float(Game.state["units"][charger]["org"]) < float(Game.state["units"][charger]["org_max"]),
		str(Game.state["units"][charger]["org"]))
	# The movement only lands on the block once the phase is over, so wait for
	# that before reading where it got to.
	var contact := await _until(func() -> bool: return Game.state["phase"] == "melee", 15.0)
	check("wedge pauses for melee after breakthrough", contact and Game.state.get("movement_paused", false))
	_resolve_first({"skip": true})
	var run_recorded: bool = await _until(func() -> bool: return float(Game.state["units"][charger].get("run_mu", 0.0)) > 0.0, 30.0)
	check("and its run of continuous movement is recorded", run_recorded,
		str(Game.state["units"][charger].get("run_mu")))
	check("and it came out the far side of the block rather than stopping in it",
		Game.state["units"][charger]["pos"].x > Game.state["units"][obstacle]["pos"].x,
		"%s vs %s" % [Game.state["units"][charger]["pos"], Game.state["units"][obstacle]["pos"]])
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	# A wedge broken by what it took on the breakthrough screen holds the ground
	# it reached. It must not be run back to where it started the move and sent
	# off from there.
	_to_plot()
	_wipe()
	var breaker := _unit("red", Vector2(300, 500), 0.0)
	Game.state["units"][breaker]["formation"] = "wedge"
	Game.state["units"][breaker]["branch"] = "cavalry"
	Game.state["units"][breaker]["move"] = 30.0
	Game.state["units"][breaker]["speed"] = 6.0
	_unit("blue", Vector2(700, 500), PI)
	_order(breaker, Vector2(1300, 500))
	Game.resolve_turn()
	var to_break: bool = await _until(func() -> bool: return Game.state["phase"] == "breakthrough", 25.0)
	check("a wedge is held at the block, to be broken on", to_break, Game.state["phase"])
	var at_block: Vector2 = Game.state["units"][breaker]["pos"]
	check("and it is drawn where it got to", at_block.x > 450.0, str(at_block))
	# The block deals enough to break the wedge outright: morale to nothing.
	Game.apply_breakthrough({"through": false, "skip": false,
		"a_org": 0.0, "a_mor": 0.0, "b_org": 0.0, "b_mor": 100.0})
	var went_on: bool = await _until(func() -> bool:
		return Game.state["phase"] in ["melee", "recover", "plot"], 25.0)
	check("ruled against and broken, the turn goes on", went_on, Game.state["phase"])
	check("the wedge is broken", Defs.is_routing(Game.state["units"][breaker]),
		str(Game.state["units"][breaker]["org"]))
	check("and it holds the ground it reached, not back where it started the move",
		absf(Game.state["units"][breaker]["pos"].x - at_block.x) < 40.0,
		"%s, held at %s" % [Game.state["units"][breaker]["pos"], at_block])
	if board != null:
		var drawn: Array = board._pose(breaker)
		check("and the map keeps it there rather than snapping it back",
			absf(drawn[0].x - at_block.x) < 40.0, "%s, held at %s" % [drawn[0], at_block])
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	print("Casualty markers")
	_to_plot()
	_wipe()
	var bruised := _unit("red", Vector2(500, 500), 0.0)
	var hitter := _unit("blue", Vector2(585, 500), PI)
	Game.resolve_turn()
	var casualty_fight: bool = await _until(func() -> bool: return Game.state["phase"] == "melee", 20.0)
	check("the two blocks come to blows", casualty_fight, Game.state["phase"])
	# Damage keyed "a_*" lands on the engagement's defender, "b".
	var victim := bruised
	if not Game.state["engagements"].is_empty():
		victim = int(Game.state["engagements"][0]["b"])
	units[victim]["magnitude"] = 3
	units[victim]["casualties"] = 0
	check("a fresh block carries no casualty markers", int(units[victim]["casualties"]) == 0, "")
	_resolve_first({"a_org": float(units[victim]["org"]), "a_mor": 0.0, "a_lvl": "winning",
		"b_org": 0.0, "b_mor": 0.0, "b_lvl": "negligible"})
	check("losing all organization takes a casualty marker",
		int(units[victim]["casualties"]) == 1, str(units[victim]["casualties"]))
	check("and the log says so", "casualty marker" in "\n".join(Game.state["log"]), str(Game.state["log"].back()))
	if Game.state["phase"] == "melee":
		_resolve_first({"skip": true})
	if Game.state["phase"] == "recover":
		Game.apply_recovery([])

	var mark_before := int(units[victim]["casualties"])
	Server._take_casualty(victim, "morale gone")
	check("a marker for morale is tallied as well",
		int(units[victim]["casualties"]) == mark_before + 1, str(units[victim]["casualties"]))
	var cas_w := float(units[victim]["w"])
	var cas_d := float(units[victim]["d"])
	Server._take_casualty(victim, "made to fight while routing")
	check("reaching the magnitude cuts the block down by a quarter",
		absf(float(units[victim]["w"]) - cas_w * 0.75) < 0.001
			and absf(float(units[victim]["d"]) - cas_d * 0.75) < 0.001,
		"%s x %s -> %s x %s" % [cas_w, cas_d, units[victim]["w"], units[victim]["d"]])
	check("and the tally starts again from nothing",
		int(units[victim]["casualties"]) == 0, str(units[victim]["casualties"]))
	check("and the magnitude falls with the size, so the next one comes sooner",
		int(units[victim]["magnitude"]) == 2, str(units[victim]["magnitude"]))
	Server._take_casualty(victim, "made to fight while routing")
	Server._take_casualty(victim, "made to fight while routing")
	check("a block at magnitude two is cut down again after two markers",
		int(units[victim]["magnitude"]) == 1 and int(units[victim]["casualties"]) == 0,
		"%s markers, magnitude %s" % [units[victim]["casualties"], units[victim]["magnitude"]])
	# The last step of the cascade: a block already down to magnitude one is
	# annihilated by its next marker. A fresh block is used so the checks above
	# are not disturbed - the victim may be the same block as the hitter.
	var doomed := _unit("red", Vector2(760, 500), 0.0)
	units[doomed]["magnitude"] = 1
	Server._take_casualty(doomed, "made to fight while routing")
	check("and a block reduced to magnitude nothing is annihilated on the spot",
		not units.has(doomed), "still there" if units.has(doomed) else "")
	check("and the log says so", "annihilated" in "\n".join(Game.state["log"]), str(Game.state["log"].back()))
	var sample := _unit("red", Vector2(760, 640), 0.0)
	check("the magnitude is editable, and defaults to three",
		int(units[sample].get("magnitude", 0)) == 3, str(units[sample].get("magnitude")))
	check("quality sits alongside it, and defaults to three",
		int(units[sample].get("quality", 0)) == 3, str(units[sample].get("quality")))
	Server.set_unit_field(1, sample, "quality", 5)
	check("and the Game Master can set it", int(units[sample]["quality"]) == 5, str(units[sample]["quality"]))

	print("Movement circles")
	_to_plot()
	_wipe()
	var idle := _unit("red", Vector2(500, 400), 0.0)
	var part := _unit("red", Vector2(500, 600), 0.0)
	var spent := _unit("red", Vector2(500, 800), 0.0)
	check("a block with nothing plotted carries the green circle",
		main.board.move_dot(idle) == "green", main.board.move_dot(idle))
	_order(part, Vector2(640, 600))
	check("a block with only part of its move plotted carries neither",
		main.board.move_dot(part) == "", main.board.move_dot(part))
	_order(spent, Vector2(980, 800))
	check("a block whose plot uses its whole move carries the red circle",
		main.board.move_dot(spent) == "red", main.board.move_dot(spent))
	Game.set_orders(spent, {"steps": [], "fire": {"mode": "none"}})
	check("and giving the move back brings the green circle back",
		main.board.move_dot(spent) == "green", main.board.move_dot(spent))

	print("Solo server")
	check("a game on one PC runs a server inside the window", Game.is_solo(), str(Game.is_solo()))
	check("the Game Master role is the client's", Game.is_gm() and Game.role == "gm", str(Game.role))
	check("the state is the server's own, shared with the client", is_same(Game.state, Server.state), "")
	check("the server says it is running", Server.running and Server.local, str([Server.running, Server.local]))

	await _check_adjustments()
	print("FLOW %d failed" % fails)
	tree.quit(1 if fails > 0 else 0)


func _check_volleys() -> void:
	print("Simultaneous missile fire")
	for reverse_order in [false, true]:
		_to_plot()
		_wipe()
		var units: Dictionary = Game.state["units"]
		var a := _unit("red", Vector2(400, 500), 0.0)
		var b := _unit("blue", Vector2(640, 500), PI)
		var c := _unit("purple", Vector2(400, 700), 0.0)
		for uid: int in [a, b, c]:
			units[uid]["role"] = "missile"
			units[uid]["magnitude"] = 1
			units[uid]["org"] = 1.0
			units[uid]["ammo"] = 5.0
		var rows := [
			{"s": a, "t": b, "org": 1.0, "mor": 0.0},
			{"s": b, "t": a, "org": 1.0, "mor": 0.0},
			{"s": c, "t": b, "org": 0.0, "mor": 0.0},
			{"s": c, "t": a, "org": 0.0, "mor": 0.0},
		]
		if reverse_order:
			rows.reverse()
		Game.state["phase"] = "missile"
		Game.state["missile_report"] = rows
		Game.state["touched"] = {a: true, b: true, c: true}
		Server.commit()
		check("shooting pauses with three shooters for four shots", main.shooting_bar.visible and not main.missile.visible and Game.pending_shooters().size() == 3)
		if reverse_order:
			Game.apply_missile([rows[0], rows[3]])
			check("a missing split target rejects the whole batch", Game.pending_shooters().size() == 3)
			var board = main.board
			board._left_press((units[a]["pos"] - board.cam.position) * board._zoom() + board.get_viewport_rect().size * 0.5)
			board._drag_end()
			check("click selects one shooter", board.selected_shooters == [a])
			board._start_box(units[c]["pos"], true)
			board._drag = "shoot_box"
			board._drag_end()
			check("shift adds a shooter", board.selected_shooters == [a, c])
			main.review_selected.pressed.emit()
			check("selected review includes all split targets", main.missile._spins.size() == 3)
			main.missile._close()
			check("back preserves the volley", Game.pending_shooters().size() == 3 and main.shooting_bar.visible)
			var center: Vector2 = board.get_viewport_rect().size * 0.5
			board._left_press((Vector2(350, 450) - board.cam.position) * board._zoom() + center)
			var release := InputEventMouseButton.new()
			release.button_index = MOUSE_BUTTON_LEFT
			release.position = (Vector2(450, 850) - board.cam.position) * board._zoom() + center
			board._input(release)
			check("box selects only enclosed shooters", board.selected_shooters.size() == 2 and a in board.selected_shooters and c in board.selected_shooters, str([board.selected_shooters, board._zoom()]))
			main.review_selected.pressed.emit()
			main.missile._on_apply()
			check("return fire remains pending", Game.pending_shooters() == [b] and units.has(b) and main.shooting_bar.visible)
			check("resolved selection clears", board.selected_shooters.is_empty() and main.review_selected.disabled)
			Game.apply_missile(rows)
			check("stale batch cannot consume the last shot", Game.pending_shooters() == [b])
		main.missile.review(Game.pending_shooters())
		main.missile._on_apply()
		check("lethal return fire lands in either order", not units.has(a) and not units.has(b))
		check("a surviving shooter spends one ammo even when both targets die", units[c]["ammo"] == 4.0)

func _resolve_first(d: Dictionary) -> void:
	var pending := Game.pending_melees()
	if not pending.is_empty():
		Game.select_melee(pending[0]["ruling_id"])
		Game.apply_melee(d)

func _check_moving_fire() -> void:
	for outcome in ["survive", "destroy", "rout"]:
		var lethal: bool = outcome == "destroy"
		_to_plot()
		_wipe()
		var units: Dictionary = Game.state["units"]
		var ppm := Sim.make_world(Game.state).ppm
		var origin := Vector2(300, 600)
		var shooter := _unit("red", origin, 0)
		var target := _unit("blue", origin + Vector2.RIGHT * 22 * ppm, PI)
		units[shooter]["role"] = "missile"
		units[shooter]["ms_long_range"] = 18.0
		units[target]["magnitude"] = 1 if lethal else 3
		var goal := origin + Vector2.RIGHT * 12 * ppm
		_order(target, goal)
		Game.set_orders(shooter, {"steps": [], "fire": {"mode": "target", "target": target}})
		Game.resolve_turn()
		var paused := await _until(func() -> bool: return Game.state["phase"] == "missile", 12)
		check("movement pauses at first range entry", paused and absf(units[target]["pos"].distance_to(origin) / ppm - 18.0) < 0.2, str(units[target]["pos"]))
		if not paused:
			continue
		var rows: Array = Game.state["missile_report"].duplicate(true)
		rows[0]["org"] = 100 if lethal else 1
		rows[0]["mor"] = 100 if outcome == "rout" else 0
		var stopped_at: Vector2 = units[target]["pos"]
		Game.apply_missile(rows)
		if outcome == "rout":
			check("routing cancels remaining movement", Server._move_ctx.by_id[target].halted and units[target]["pos"] == stopped_at)
			Game.abort_to_plot()
			continue
		if lethal:
			check("destroyed mover removed before resuming", not units.has(target) and not Server._move_ctx.by_id.has(target))
		var finished := await _until(func() -> bool: return Game.state["phase"] == "plot", 15)
		check("movement continues without a second shot", finished and units[shooter]["ammo"] == 4.0, Game.state["phase"])
		if not lethal:
			check("survivor completes original route with damage", units[target]["pos"].distance_to(goal) < 1.0 and units[target]["org"] == 99.0)

func _check_two_pauses() -> void:
	_to_plot()
	_wipe()
	var units: Dictionary = Game.state["units"]
	var ppm := Sim.make_world(Game.state).ppm
	var shooters := []
	var targets := []
	for i in 2:
		var origin := Vector2(300, 300 + i * 500)
		var sid := _unit("red", origin, 0)
		var tid := _unit("blue", origin + Vector2.RIGHT * (20 + i * 4) * ppm, PI)
		shooters.append(sid)
		targets.append(tid)
		units[sid]["role"] = "missile"
		units[sid]["ms_long_range"] = 18.0
		Game.set_orders(sid, {"steps": [], "fire": {"mode": "target", "target": tid}})
		_order(tid, origin + Vector2.RIGHT * 14 * ppm)
	var start: Vector2 = units[targets[0]]["pos"]
	Game.resolve_turn()
	for i in 2:
		var paused := await _until(func() -> bool: return Game.state["phase"] == "missile", 12)
		check("only the current shooter is offered", paused and Game.pending_shooters() == [shooters[i]])
		if not paused:
			return
		if i == 0:
			var rows: Array = Game.state["missile_report"].duplicate(true)
			rows[0]["mor"] = 0
			rows[0]["org"] = 1
			Game.apply_missile(rows)
	Game.abort_to_plot()
	var restored: Dictionary = Game.state["units"]
	check("rollback undoes earlier volley and movement", restored[shooters[0]]["ammo"] == 5.0 and restored[targets[0]]["org"] == 100.0 and restored[targets[0]]["pos"] == start)

func _check_contact_pauses() -> void:
	_to_plot()
	_wipe()
	var units: Dictionary = Game.state["units"]
	var movers := []
	var opponents := []
	for i in 3:
		var origin := Vector2(300, 300 + i * 350)
		var mover := _unit("red", origin, 0)
		movers.append(mover)
		opponents.append(_unit("blue", origin + Vector2(150 if i < 2 else 250, 0), PI))
		_order(mover, origin + Vector2(235, 0))
	Game.resolve_turn()
	var first := await _until(func() -> bool: return Game.state["phase"] == "melee", 12)
	check("two simultaneous contacts pause before a later fight", first and Game.pending_melees().size() == 2)
	if not first or Game.pending_melees().size() != 2:
		return
	var waiting: Vector2 = units[movers[2]]["pos"]
	var fight: Dictionary = Game.pending_melees()[1]
	var victim: int = fight["b"]
	Game.select_melee(fight["ruling_id"])
	Game.apply_melee({"skip": true, "b_kill": true})
	check("one ruling leaves the board paused", Game.pending_melees().size() == 1 and not units.has(victim) and units[movers[2]]["pos"] == waiting)
	_resolve_first({"skip": true})
	var later := await _until(func() -> bool: return Game.state["phase"] == "melee", 12)
	var pending := Game.pending_melees()
	check("only the later fight pauses the resumed move", later and pending.size() == 1 and opponents[2] in [pending[0]["a"], pending[0]["b"]] and units[movers[2]]["pos"].x > waiting.x)
	Game.abort_to_plot()
	check("rollback restores the casualty and all starting positions", Game.state["units"].has(victim) and Game.state["units"][movers[2]]["pos"] == Vector2(300, 1000))

func _check_pursuit_pause() -> void:
	_to_plot()
	_wipe()
	var a := _unit("red", Vector2(300, 500), 0)
	var b := _unit("blue", Vector2(460, 500), PI)
	var c := _unit("red", Vector2(300, 900), 0)
	Server._carry = {}
	for uid: int in [a, c]:
		var destination: Vector2 = Game.state["units"][uid]["pos"] + Vector2(200, 0)
		Server._carry[uid] = {"steps": [{"p": destination, "back": false, "face": null}], "budget": 1.0}
	var started := Server._begin_pursuit()
	Server.commit()
	var paused := await _until(func() -> bool: return Game.state["phase"] == "melee", 12)
	var pos: Vector2 = Game.state["units"][c]["pos"]
	check("new pursuit contact freezes other pursuers", started and paused and pos.x > 300 and pos.x < 500)
	if not paused:
		return
	var e: Dictionary = Game.pending_melees()[0]
	var kill := "a_kill" if e["a"] == b else "b_kill"
	_resolve_first({"skip": true, kill: true})
	var done := await _until(func() -> bool: return Game.state["phase"] == "plot", 15)
	check("pursuit resumes without the destroyed opponent", done and not Game.state["units"].has(b) and absf(Game.state["units"][c]["pos"].x - 500) < 1)

func _check_adjustments() -> void:
	_to_plot()
	_wipe()
	Game.pause_action("automatic", 0, 1)
	var start := Vector2(400, 500)
	var a := _unit("red", start, 0)
	var b := _unit("blue", Vector2(400, 1000), 0)
	var ppm := Sim.make_world(Game.state).ppm
	Game.edit_orders({a:{"charge":b}})
	check("charge stored before manual replacement", Game.get_orders(a).get("charge") == b)
	_order(a, start + Vector2(11 * ppm, 0))
	check("manual route replaces charge", not Game.get_orders(a).has("charge"))
	Game.resolve_turn()
	await tree.create_timer(1.0).timeout
	Game.pause_action("pause")
	check("GM pauses an active move", Game.state["phase"] == "paused")
	if Game.state["phase"] != "paused":
		return
	var u: Dictionary = Game.state["units"][a]
	var spent: float = (u["pos"].x - start.x) / ppm
	check("pause restores the live point and remaining budget", spent > 1 and spent < 6 and absf(Game.state["budgets"][a] * 12 + spent - 12) < 0.1, str(spent))
	Game.pause_action("alter", a)
	Game.pause_action("alter", b)
	check("GM edits both teams for free", Game.can_control(a) and Game.can_control(b) and Game.get_orders(a)["steps"].is_empty())
	Game.edit_orders({a:{"charge":b}})
	check("paused unit accepts charge", Game.get_orders(a).get("charge") == b)
	_order(a, start + Vector2(20 * ppm, 0))
	Game.pause_action("resume")
	await tree.create_timer(0.6).timeout
	Game.pause_action("pause")
	check("a second pause preserves previous spending", Game.state["phase"] == "paused" and Game.state["budgets"][a] * 12 < 12 - spent)
	if Game.state["phase"] == "paused":
		var frames: PackedFloat32Array = Server._move_ctx.by_id[a].frames
		check("interrupted preview has no future frames", frames[frames.size() - 4] <= Server._move_ctx.t + 0.001)
		Game.pause_action("alter", a)
		_order(a, start + Vector2(20 * ppm, 0))
		Game.pause_action("resume")
	var ended := await _until(func() -> bool: return Game.state["phase"] == "plot", 15)
	check("new route cannot restore spent movement", ended and absf((u["pos"].x - start.x) / ppm - 12) < 0.1, str(u["pos"]))
	_to_plot()
	_wipe()
	a = _unit("red", start, 0)
	b = _unit("blue", start + Vector2(220, 0), PI)
	_order(a, start + Vector2(180, 0))
	Game.resolve_turn()
	await tree.create_timer(0.5).timeout
	Game.pause_action("pause")
	Game.pause_action("alter", a)
	Game.edit_orders({a:{"steps":[], "charge":b}})
	Game.pause_action("resume")
	var charged := await _until(func() -> bool: return Game.state["phase"] == "melee", 12)
	check("charge from pause reaches normal GM melee ruling", charged and not Game.pending_melees().is_empty())
	Game.abort_to_plot()
	_to_plot()
	_wipe()
	a = _unit("red", start, 0)
	b = _unit("blue", start + Vector2(150, 0), PI)
	_order(a, start + Vector2(200, 0))
	Game.resolve_turn()
	await _until(func() -> bool: return Game.state["phase"] == "melee", 12)
	_resolve_first({"skip": true})
	check("ruling waits for GM resume", Game.state["phase"] == "paused")
	Game.abort_to_plot()
	_wipe()
	a = _unit("red", start, 0)
	b = _unit("blue", start + Vector2(220, 0), PI)
	Game.state["units"][a]["role"] = "missile"
	Game.set_orders(a, {"steps": [], "fire": {"mode": "target", "target": b}})
	Game.resolve_turn()
	await _until(func() -> bool: return Game.state["phase"] == "missile", 10)
	Game.apply_missile(Game.state["missile_report"])
	check("stationary volley pauses with movement still available", Game.state["phase"] == "paused" and Game.state["budgets"].has(b))
	Game.pause_action("alter", b)
	_order(b, start + Vector2(170, 0))
	Game.pause_action("resume")
	var complete := await _until(func() -> bool: return Game.state["phase"] == "plot", 10)
	check("replacement after shooting moves without firing twice", complete and Game.state["units"][b]["pos"].x < start.x + 180 and Game.state["units"][a]["ammo"] == 4.0)
