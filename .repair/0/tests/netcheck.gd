extends RefCounted

# Development aid: checks the client/server link with real processes.
#   server:  Godot_console.exe --headless --path E:\Block-Move -- --server --port=24567 --gm-password=secret --quit-after=120
#   gm:      Godot_console.exe --headless --path E:\Block-Move -- --join=127.0.0.1 --port=24567 --name=GM --side=gm --gm-password=secret --netcheck=gm
#   player:  Godot_console.exe --headless --path E:\Block-Move -- --join=127.0.0.1 --port=24567 --name=Alice --side=red --netcheck=client
#
# Start the server first, then the GM, then the player. The GM drives the
# turn and the player checks what a player may and may not do.

var main: Node
var tree: SceneTree
var got_timeline := false
var refused := ""
var fails := 0
var port := 24567


func run(p_main: Node, args: Dictionary) -> void:
	main = p_main
	tree = main.get_tree()
	port = int(args.get("port", "24567"))
	if args.get("netcheck") == "gm":
		_gm.call_deferred()
	else:
		_client.call_deferred()


func check(name: String, ok: bool, detail: String = "") -> void:
	if not ok:
		fails += 1
	print("NETCHECK ", "ok    " if ok else "FAIL  ", name, "" if ok else "  " + detail)


func _wait(seconds: float) -> void:
	await tree.create_timer(seconds).timeout


func _until(cond: Callable, limit: float) -> bool:
	var t := 0.0
	while t < limit:
		if cond.call():
			return true
		await tree.create_timer(0.1).timeout
		t += 0.1
	return false


func _team_ids(team: String) -> Array:
	var units: Dictionary = Game.state["units"]
	var ids: Array = units.keys()
	ids.sort()
	return ids.filter(func(i: int) -> bool: return units[i]["team"] == team)


func _gm() -> void:
	var is_gm: bool = await _until(func() -> bool: return Game.role == "gm", 20.0)
	check("gm: joined as Game Master", is_gm, Game.role)
	if not is_gm:
		tree.quit(1)
		return

	# The map goes up to the server, which sends it back to everyone.
	var img := Image.create(640, 480, false, Image.FORMAT_RGB8)
	img.fill(Color(0.3, 0.5, 0.3))
	var path := OS.get_user_data_dir().path_join("netcheck_map.png")
	img.save_png(path)
	var err: String = Game.load_map_image(path)
	check("gm: map sent to the server", err.begins_with("Sending"), err)
	var got_map: bool = await _until(func() -> bool: return Game.map_texture != null, 20.0)
	check("gm: map came back and shows", got_map, "")

	Game.load_demo()
	var demo: bool = await _until(func() -> bool: return Game.state["units"].size() == 20, 20.0)
	check("gm: demo units arrived", demo, str(Game.state["units"].size()))

	# Scenarios: the GM saves their own copy, and loading one sends it to the
	# server for everyone.
	var scen := OS.get_user_data_dir().path_join("netcheck.bmsave")
	var save_err: String = Game.save_scenario(scen)
	check("gm: scenario saved on this PC", save_err == "" and FileAccess.file_exists(scen), save_err)
	var again: String = Game.save_scenario(scen)
	check("gm: saving again replaces the existing scenario", again == "", again)
	var first_blue: int = _team_ids("blue")[0]
	Game.delete_unit(first_blue)
	var gone: bool = await _until(func() -> bool: return not Game.state["units"].has(first_blue), 10.0)
	check("gm: a block was deleted", gone, str(Game.state["units"].size()))
	var load_err: String = Game.load_scenario(scen)
	check("gm: scenario sent to the server", load_err == "", load_err)
	var back: bool = await _until(func() -> bool: return Game.state["units"].size() == 20, 15.0)
	check("gm: the loaded scenario came back with every block", back, str(Game.state["units"].size()))

	var joined: bool = await _until(func() -> bool: return Game.peer_list.size() >= 2, 30.0)
	check("gm: the player joined", joined, str(Game.peer_list))

	# The Game Master can weld two touching blocks of either side.
	var blue := _team_ids("blue")
	var b0: Dictionary = Game.state["units"][blue[0]]
	var b1: Dictionary = Game.state["units"][blue[1]]
	var ppm := float(Game.state["map"]["w"]) / maxf(float(Game.state["map"]["width_mu"]), 0.001)
	var b1_pos := Vector2(b0["pos"].x, b0["pos"].y - (float(b0["w"]) + float(b1["w"])) * 0.5 * ppm * 0.9)
	Game.gm_place_units([{"id": blue[1], "pos": b1_pos, "rot": float(b1["rot"])}])
	var moved: bool = await _until(func() -> bool: return Game.state["units"][blue[1]]["pos"].distance_to(b1_pos) < 0.5, 10.0)
	check("gm: a dragged block was placed by the server", moved, str(Game.state["units"][blue[1]]["pos"]))
	Game.toggle_weld([blue[0], blue[1]])
	var welded: bool = await _until(func() -> bool: return Game.state["welds"].size() == 1 and Game.state["welds"][0].size() == 2, 10.0)
	check("gm: two touching blue blocks welded", welded, str(Game.state["welds"]))

	# Terrain areas go up to the server, combine there, and come back.
	# Over the network an add returns no id, so take them from the state.
	Game.add_zone("rough", PackedVector2Array([Vector2(300, 300), Vector2(500, 300), Vector2(500, 500), Vector2(300, 500)]))
	Game.add_zone("height", PackedVector2Array([Vector2(450, 350), Vector2(650, 350), Vector2(650, 550), Vector2(450, 550)]))
	var zoned: bool = await _until(func() -> bool: return Game.state["zones"].size() == 2, 10.0)
	var zone_ids: Array = []
	for z: Dictionary in Game.state["zones"]:
		zone_ids.append(int(z["id"]))
	check("gm: the areas arrived", zoned and zone_ids.size() == 2, str(zone_ids))
	Game.merge_zones([zone_ids[0], zone_ids[1]])
	var merged_zone: bool = await _until(func() -> bool: return Game.state["zones"].size() == 1 and int(Game.state["zones"][0]["id"]) == zone_ids[0], 10.0)
	check("gm: two touching areas were combined by the server", merged_zone, str(Game.state["zones"].size()))
	Game.delete_zones(zone_ids)
	var cleaned: bool = await _until(func() -> bool: return Game.state["zones"].is_empty(), 10.0)
	check("gm: the areas were removed again", cleaned, str(Game.state["zones"].size()))

	# Diplomacy: the Game Master allies two sides, and can break it again.
	Game.gm_set_ally("green", "purple", true)
	var allied: bool = await _until(func() -> bool: return Game.state.get("allies", []).size() == 1, 10.0)
	check("gm: two sides were allied", allied, str(Game.state.get("allies", [])))
	Game.gm_set_ally("green", "purple", false)
	var split: bool = await _until(func() -> bool: return Game.state.get("allies", []).is_empty(), 10.0)
	check("gm: and unallied again", split, str(Game.state.get("allies", [])))

	var bpos: Vector2 = Game.state["units"][blue[0]]["pos"]
	Game.set_orders(blue[0], {"steps": [{"p": bpos + Vector2(20, 0), "back": true, "face": null}], "fire": {"mode": "none"}})
	var ordered: bool = await _until(func() -> bool: return Game.state["orders"].has(blue[0]), 10.0)
	check("gm: an order for blue was accepted", ordered, str(Game.state["orders"].keys()))
	Game.set_lock("blue", true)
	var locked: bool = await _until(func() -> bool: return Game.state["locked"]["blue"], 10.0)
	check("gm: blue locked in", locked, str(Game.state["locked"]))

	var done: bool = await _until(func() -> bool: return int(Game.state["turn"]) == 2, 40.0)
	check("gm: the turn advanced", done, "%s %s" % [Game.state["phase"], Game.state["turn"]])
	if done:
		var now: Vector2 = Game.state["units"][blue[0]]["pos"]
		check("gm: the blue block moved as ordered", now.distance_to(bpos) > 10.0, "%s -> %s" % [bpos, now])

	# A breakthrough, over the network: a wedge drives into a block and the
	# server holds the movement there until the Game Master rules on it. The
	# ruling has to travel out to the server and the movement resume, which is
	# the whole point of the round trip.
	var red := _team_ids("red")
	var spot := Vector2(float(Game.state["units"][blue[0]]["pos"].x) - 24.0, float(Game.state["units"][blue[0]]["pos"].y))
	Game.gm_place_units([{"id": red[0], "pos": spot, "rot": 0.0}])
	var placed: bool = await _until(func() -> bool: return Game.state["units"][red[0]]["pos"].distance_to(spot) < 1.0, 10.0)
	check("gm: the wedge was placed to drive at a block", placed, str(Game.state["units"][red[0]]["pos"]))
	Game.gm_set_unit_field(red[0], "formation", "wedge")
	Game.gm_set_unit_field(red[0], "move", 60.0)
	Game.gm_set_unit_field(blue[0], "density", 9.0)
	var set_up: bool = await _until(func() -> bool:
		return str(Game.state["units"][red[0]].get("formation", "")) == "wedge" \
			and float(Game.state["units"][blue[0]].get("density", 0.0)) > 8.5, 10.0)
	check("gm: the wedge and the dense block are ready", set_up,
		"%s %s" % [Game.state["units"][red[0]].get("formation", ""), Game.state["units"][blue[0]].get("density", 0.0)])
	var drive := Vector2(float(Game.state["units"][blue[0]]["pos"].x) + 400.0, float(Game.state["units"][blue[0]]["pos"].y))
	Game.set_orders(red[0], {"steps": [{"p": drive, "back": false, "face": null}], "fire": {"mode": "none"}})
	await _until(func() -> bool: return Game.state["orders"].has(red[0]), 10.0)
	Game.resolve_turn()
	var held: bool = await _until(func() -> bool: return Game.state["phase"] == "breakthrough", 30.0)
	check("gm: the movement stopped and asked for a ruling", held, "%s %s" % [Game.state["phase"], Game.state["turn"]])
	var ask: Dictionary = Game.state.get("ask", {})
	check("gm: the question arrived over the network",
		not ask.is_empty() and int(ask.get("a", -1)) == red[0] and int(ask.get("b", -1)) == blue[0], str(ask))
	# A wedge can meet more than one block on its way through, and the Game
	# Master is asked about each in turn, so rule until the movement is free.
	var rulings := 0
	while rulings < 6 and Game.state["phase"] == "breakthrough":
		Game.apply_breakthrough({"through": true, "skip": rulings > 0,
			"a_org": 1.0, "a_mor": 0.0, "b_org": 2.0, "b_mor": 0.0})
		rulings += 1
		await _until(func() -> bool: return Game.state["phase"] != "breakthrough", 20.0)
	var carried: bool = Game.state["phase"] != "breakthrough"
	check("gm: each ruling was taken and the movement carried on", carried,
		"%s after %d rulings" % [Game.state["phase"], rulings])
	check("gm: the block took the damage the ruling set",
		float(Game.state["units"][blue[0]]["org"]) < float(Game.state["units"][blue[0]]["org_max"]),
		str(Game.state["units"][blue[0]]["org"]))
	# Where the wedge got to only lands on the block once the movement is over.
	var settled: bool = await _until(func() -> bool: return Game.state["phase"] != "move", 30.0)
	check("gm: the wedge's run of continuous movement was recorded",
		settled and float(Game.state["units"][red[0]].get("run_mu", 0.0)) > 0.0,
		"%s %s" % [settled, Game.state["units"][red[0]].get("run_mu")])
	check("gm: the wedge ended up past the block it broke through",
		float(Game.state["units"][red[0]]["pos"].x) > float(Game.state["units"][blue[0]]["pos"].x),
		"%s vs %s" % [Game.state["units"][red[0]]["pos"], Game.state["units"][blue[0]]["pos"]])
	Game.abort_to_plot()
	await _until(func() -> bool: return Game.state["phase"] == "plot", 10.0)

	# Stay up a little while so the player's refusal checks still see a GM.
	await _wait(15.0)
	print("NETCHECK GM %d failed" % fails)
	tree.quit(1 if fails > 0 else 0)


func _client() -> void:
	Game.timeline_started.connect(func(_tl: Dictionary) -> void: got_timeline = true)
	var ready: bool = await _until(func() -> bool: return Game.role == "red" and Game.state["units"].size() == 20 and Game.map_texture != null, 30.0)
	check("client: joined as red, with map and blocks", ready, "%s %s %s" % [Game.role, Game.state["units"].size(), Game.map_texture != null])
	if not ready:
		tree.quit(1)
		return
	var red := _team_ids("red")
	var blue := _team_ids("blue")
	check("client: enemy orders are hidden", Game.state["orders"].is_empty(), str(Game.state["orders"]))
	check("client: can control red but not blue", Game.can_control(red[0]) and not Game.can_control(blue[0]), "")

	var start: Vector2 = Game.state["units"][red[0]]["pos"]
	var leg := {"p": start + Vector2(30, 0), "back": false, "face": null}
	Game.edit_orders({red[0]: {"steps": [leg]}, red[1]: {"steps": [leg]}})
	Game.edit_orders({red[0]: {"fire": {"mode": "at_will"}}})
	check("client: route and fire previews compose before the echo",
		Game.get_orders(red[0])["steps"].size() == 1 and Game.get_orders(red[0])["fire"]["mode"] == "at_will")
	var echoed: bool = await _until(func() -> bool:
		var orders: Dictionary = Game.state["orders"]
		return orders.has(red[0]) and orders.has(red[1]) and orders[red[0]]["steps"].size() == 1 \
			and orders[red[1]]["steps"].size() == 1 and orders[red[0]]["fire"]["mode"] == "at_will", 10.0)
	check("client: both routes and the newer fire order confirmed by the server", echoed, str(Game.state["orders"]))

	# A player trying to order an enemy block around must be ignored.
	Server.rpc_id(1, "c_set_orders", blue[1], {"steps": [{"p": Vector2(10, 10), "back": false, "face": null}], "fire": {"mode": "none"}})
	await _wait(0.8)
	check("client: a forged order for blue was refused", not Game.state["orders"].has(blue[1]), str(Game.state["orders"].keys()))

	# Nor may a player use the Game Master's own commands.
	Server.rpc_id(1, "c_gm_delete_unit", red[1])
	Server.rpc_id(1, "c_gm_resolve")
	await _wait(0.8)
	check("client: a forged GM command was refused", Game.state["units"].has(red[1]) and Game.state["phase"] == "plot", "%s %s" % [Game.state["units"].has(red[1]), Game.state["phase"]])

	# Nor the ruling on a breakthrough.
	Server.rpc_id(1, "c_gm_breakthrough", {"through": false})
	await _wait(0.8)
	check("client: a forged breakthrough ruling was refused",
		Game.state.get("breakthroughs", {}).is_empty() and Game.state["phase"] == "plot",
		"%s %s" % [Game.state.get("breakthroughs", {}), Game.state["phase"]])

	# A player's own blocks may be grouped; the enemy's may not.
	Game.toggle_group([red[0], red[1]])
	var grouped: bool = await _until(func() -> bool: return Game.state["groups"].size() == 1 and Game.state["groups"][0].size() == 2, 10.0)
	check("client: own group came back from the server", grouped, str(Game.state["groups"]))
	Server.rpc_id(1, "c_toggle_group", [blue[0], blue[1]])
	await _wait(0.8)
	check("client: a forged group for blue was refused", Game.state["groups"].size() == 1, str(Game.state["groups"]))

	# Blocks that are not touching cannot be welded.
	Game.toggle_weld([red[0], red[1]])
	await _wait(0.8)
	check("client: loose blocks refused a weld", Game.state["welds"].is_empty(), str(Game.state["welds"]))

	Game.set_lock("red", true)
	var locked: bool = await _until(func() -> bool: return Game.state["locked"]["red"], 10.0)
	check("client: lock confirmed by the server", locked, str(Game.state["locked"]))
	var done: bool = await _until(func() -> bool: return int(Game.state["turn"]) == 2, 40.0)
	var now: Vector2 = Game.state["units"][red[0]]["pos"]
	check("client: the turn advanced", done, "%s %s" % [Game.state["phase"], Game.state["turn"]])
	check("client: movement playback arrived, and the block moved",
		got_timeline and now.distance_to(start) > 25.0, "%s %s" % [got_timeline, now.distance_to(start)])

	# Refusals: a wrong Game Master password, and a second Game Master.
	Game.leave()
	await _wait(0.5)
	Game.session_ended.connect(func(reason: String) -> void: refused = reason)
	Game.connect_to("127.0.0.1", port, "Mallory", "gm", "wrong")
	var told: bool = await _until(func() -> bool: return refused != "", 20.0)
	check("client: a wrong GM password is refused", told and refused.contains("password"), refused)
	Game.leave()
	await _wait(0.5)
	refused = ""
	Game.connect_to("127.0.0.1", port, "Mallory", "gm", "secret")
	var told2: bool = await _until(func() -> bool: return refused != "", 20.0)
	check("client: a second Game Master is refused", told2 and refused.contains("already a Game Master"), refused)

	print("NETCHECK CLIENT %d failed" % fails)
	tree.quit(1 if fails > 0 else 0)
