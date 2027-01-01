extends RefCounted

const Defs = preload("res://scripts/defs.gd")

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
	if args.get("netcheck") in ["melee","impact","frontage"]:
		_melee_check.call_deferred(args.netcheck=="impact",args.netcheck=="frontage")
	elif args.get("netcheck") == "garrison":
		_garrison_check.call_deferred()
	elif args.get("netcheck") == "create":
		_create_check.call_deferred(args.has("legacy-host"))
	elif args.get("netcheck") == "sync":
		_sync_check.call_deferred()
	elif args.get("netcheck") == "pause":
		_pause_check.call_deferred()
	elif args.get("netcheck") == "scenario":
		_scenario.call_deferred()
	elif args.get("netcheck") == "gm":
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

	Game.pause_action("automatic", 0, 0)
	# The map goes up to the server, which sends it back to everyone.
	var img := Image.create(640, 480, false, Image.FORMAT_RGB8)
	img.fill(Color(0.3, 0.5, 0.3))
	var path := (OS.get_environment("BLOCKMOVE_TEST_DIR") if OS.has_environment("BLOCKMOVE_TEST_DIR") else OS.get_user_data_dir()).path_join("netcheck_map.png")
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
	var scen := (OS.get_environment("BLOCKMOVE_TEST_DIR") if OS.has_environment("BLOCKMOVE_TEST_DIR") else OS.get_user_data_dir()).path_join("netcheck.bmsave")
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

	# The Game Master can reposition either side.
	var blue := _team_ids("blue")
	var b0: Dictionary = Game.state["units"][blue[0]]
	var b1: Dictionary = Game.state["units"][blue[1]]
	var ppm := float(Game.state["map"]["w"]) / maxf(float(Game.state["map"]["width_mu"]), 0.001)
	var b1_pos := Vector2(b0["pos"].x, b0["pos"].y - (float(b0["w"]) + float(b1["w"])) * 0.5 * ppm * 0.9)
	Game.gm_place_units([{"id": blue[1], "pos": b1_pos, "rot": float(b1["rot"])}])
	var moved: bool = await _until(func() -> bool: return Game.state["units"][blue[1]]["pos"].distance_to(b1_pos) < 0.5, 10.0)
	check("gm: a dragged block was placed by the server", moved, str(Game.state["units"][blue[1]]["pos"]))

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
	var paused := await _until(func() -> bool: return Game.state["phase"] == "melee", 15.0)
	check("gm: movement stops for melee after breakthrough", paused and Game.state.get("movement_paused", false))
	if paused:
		Game.select_melee(Game.pending_melees()[0]["ruling_id"])
		await _until(func() -> bool: return not Game.selected_melee().is_empty(), 5.0)
		Game.apply_melee({"skip": true})
	var settled: bool = await _until(func() -> bool:
		return not Game.state.get("movement_paused", false) and Game.state["phase"] != "move", 30.0)
	check("gm: the wedge's run of continuous movement was recorded",
		settled and float(Game.state["units"][red[0]].get("run_mu", 0.0)) > 0.0,
		"%s %s" % [settled, Game.state["units"][red[0]].get("run_mu")])
	check("gm: the wedge ended up past the block it broke through",
		float(Game.state["units"][red[0]]["pos"].x) > float(Game.state["units"][blue[0]]["pos"].x),
		"%s vs %s" % [Game.state["units"][red[0]]["pos"], Game.state["units"][blue[0]]["pos"]])
	Game.abort_to_plot()
	await _until(func() -> bool: return Game.state["phase"] == "plot", 10.0)

	# Arrange two isolated face-to-face pairs and resolve the second first.
	Game.set_orders(red[0], {"steps": [], "fire": {"mode": "none"}})
	var poses := []
	for i in [0, 1]:
		var a: Dictionary = Game.state["units"][red[i]]
		var b: Dictionary = Game.state["units"][blue[i]]
		var origin := Vector2(300, 60 + i * 350)
		var spacing := (float(a["d"]) + float(b["d"])) * 0.5 * ppm
		poses.append({"id": red[i], "pos": origin, "rot": 0.0})
		poses.append({"id": blue[i], "pos": origin + Vector2.RIGHT * spacing, "rot": PI})
	Game.gm_place_units(poses)
	Game.resolve_turn()
	var ready := await _until(func() -> bool: return Game.pending_melees().size() >= 2, 12.0)
	check("gm: fights wait for a selection", ready and Game.selected_melee().is_empty(), Game.state["phase"])
	if ready:
		var fights := Game.pending_melees()
		var chosen: int = fights[1]["ruling_id"]
		Game.select_melee(chosen)
		var opened := await _until(func() -> bool: return Game.selected_melee().get("ruling_id") == chosen, 5.0)
		check("gm: server opened the requested fight", opened)
		Game.apply_melee({"skip": true})
		var closed := await _until(func() -> bool: return Game.selected_melee().is_empty(), 5.0)
		var remaining := Game.pending_melees()
		check("gm: other fights remain pending", closed and remaining.size() == fights.size() - 1 and remaining[0]["ruling_id"] == fights[0]["ruling_id"])
	Game.abort_to_plot()

	await _until(func() -> bool: return Game.state["phase"] == "plot", 10.0)
	# Interrupt a third unit's movement for two simultaneous shots.
	var marching: Vector2 = Game.state["units"][red[2]]["pos"]
	Game.set_orders(red[2], {"steps": [{"p": marching + Vector2(2 * ppm, 0), "back": false, "face": null}], "fire": {"mode": "none"}})
	for uid: int in [red[1], blue[1]]:
		Game.gm_set_unit_field(uid, "role", "missile")
		Game.gm_set_unit_field(uid, "ammo", 5.0)
	Game.gm_place_units([{"id": red[1], "pos": Vector2(300, 360), "rot": 0.0},
		{"id": blue[1], "pos": Vector2(300 + 10 * ppm, 360), "rot": PI}])
	Game.set_orders(red[1], {"steps": [], "fire": {"mode": "target", "target": blue[1]}})
	Game.set_orders(blue[1], {"steps": [], "fire": {"mode": "target", "target": red[1]}})
	Game.resolve_turn()
	var volley := await _until(func() -> bool: return Game.pending_shooters().size() == 2, 12.0)
	check("gm: two shooters await review", volley, Game.state["phase"])
	if volley:
		check("gm: marching block waits for shooting", Game.state.get("movement_paused", false) and Game.state["units"][red[2]]["pos"] == marching)
		Game.apply_missile([Game.state["missile_report"][0]])
		var partial := await _until(func() -> bool: return Game.pending_shooters().size() == 1, 5.0)
		check("gm: server keeps the second shooter pending", partial)
		Game.apply_missile(Game.state["missile_report"])
		var finished := await _until(func() -> bool: return Game.state["phase"] != "missile", 5.0)
		check("gm: confirming the last shooter advances the turn", finished)
	Game.abort_to_plot()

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

# Run both clients with --netcheck=scenario and BLOCKMOVE_TEST_DIR set.
func _scenario() -> void:
	var ready := await _until(func() -> bool: return Game.peer_list.size() >= 2, 15.0)
	check("both peers connected", ready)
	if not ready:
		tree.quit(1)
		return
	var dir := OS.get_environment("BLOCKMOVE_TEST_DIR")
	var progress: Array = []
	if Game.is_gm():
		Game.notice.connect(func(message: String) -> void:
			if message.contains("received by server"):
				progress.append(message))
		var path := dir.path_join("large.bmsave")
		var st := Defs.new_state()
		st["turn"] = 74
		st["map"]["w"] = 4096.0
		st["map"]["h"] = 3072.0
		st["map"]["has_image"] = true
		var pixels := PackedByteArray()
		pixels.resize(4096 * 3072 * 3)
		var rng := RandomNumberGenerator.new()
		rng.seed = 12
		for i in range(0, pixels.size(), 4):
			pixels.encode_u32(i, rng.randi())
		var img := Image.create_from_data(4096, 3072, false, Image.FORMAT_RGB8, pixels)
		for i in 450:
			st["units"][i+1] = Defs.new_unit(i+1, "red", Vector2(40 + i%30 * 60, 40 + i/30 * 60))
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_var({"magic":"BlockMove", "version":1, "state":st, "map_bytes":img.save_png_to_buffer(), "map_ext":"png"})
		print("Scenario bytes ", file.get_length())
		file.close()
		main._dlg_action = "load"
		await main._on_file(path)
		check("upload has a visible status", main.map_status.text.begins_with("Sending"), main.map_status.text)
		# Delay receipt of acknowledgements to mimic a higher-latency link.
		tree.multiplayer_poll = false
		var deadline := Time.get_ticks_msec() + 100000
		while not Game._uploading.is_empty() and Time.get_ticks_msec() < deadline:
			await _wait(0.035)
			main.multiplayer.poll()
		tree.multiplayer_poll = true
		check("server acknowledged each window", progress.size() >= 2, str(progress.size()))
		check("GM sees confirmation", main.map_status.text == "Scenario loaded.", main.map_status.text)
	var loaded := await _until(func() -> bool: return Game.state["turn"] == 74 and Game.map_texture != null, 115.0)
	check("large scenario loaded", loaded and Game.state["units"].size() == 450, str([Game.state["turn"], Game.map_bytes.size(), Game.role]))
	if loaded:
		var center: Vector2 = main.board.cam.position
		main.board.fit_view()
		check("camera fitted new dimensions", center.is_equal_approx(main.board.cam.position), str(center))
		if Game.is_gm():
			Game.gm_set_unit_field(1, "name", "Imported")
		var edited := await _until(func() -> bool: return Game.state["units"][1]["name"] == "Imported", 10.0)
		check("edits after import reach both clients", edited)
		await _wait(1.0)
	print("SCENARIO %d failed" % fails)
	tree.quit(1 if fails else 0)

# Two clients on a clean server, one GM and one red player.
func _pause_check() -> void:
	var joined := await _until(func() -> bool: return Game.peer_list.size() == 2, 10.0)
	check("pause peers connected", joined)
	if not joined:
		tree.quit(1)
		return
	if Game.is_gm():
		Game.gm_set_auto_resolve(false)
		Game.add_unit("red", Vector2(500, 500))
		Game.add_unit("red", Vector2(500, 900))
		Game.add_unit("blue", Vector2(500, 1300))
	else:
		check("player defaults to zero", Game.my_adjustments() == 0)
	var ready := await _until(func() -> bool: return Game.state["units"].size() == 3, 8.0)
	if not ready:
		check("test units created", false)
		tree.quit(1)
		return
	var a: int = _team_ids("red")[0]
	var b: int = _team_ids("red")[1]
	var enemy: int = _team_ids("blue")[0]
	var dest := Vector2(1000, 500)
	if Game.is_gm():
		for peer: Dictionary in Game.peer_list:
			if peer["role"] == "red":
				Game.pause_action("limit", peer["id"], 1)
		Game.gm_set_unit_field(a, "move", 12.0)
		Game.gm_set_unit_field(a, "speed", 3.0)
		Game.set_orders(a, {"steps": [{"p": dest, "face": null, "back": false}]})
		Game.resolve_turn()
	else:
		await _until(func() -> bool: return Game.state["phase"] == "move", 8.0)
		await _wait(0.8)
		Game.pause_action("pause")
	var paused := await _until(func() -> bool: return Game.state["phase"] == "paused", 8.0)
	check("red pauses the server during playback", paused)
	if not paused:
		tree.quit(1)
		return
	var at: Vector2 = Game.state["units"][a]["pos"]
	check("pause is mid-route", at.x > 500 and at.x < dest.x, str(at))
	if Game.is_gm():
		var changed := await _until(func() -> bool: return Game.get_orders(a)["steps"].size() == 1 and Game.get_orders(a)["steps"][0]["p"].y > 500, 10.0)
		check("GM sees replacement orders", changed)
		Game.pause_action("resume")
	else:
		Game.pause_action("resume")
		Game.pause_action("alter", enemy)
		await _wait(0.3)
		check("only GM resumes and invalid alterations cost nothing", Game.state["phase"] == "paused" and Game.my_adjustments() == 1)
		var board = main.board
		var click: Vector2 = (at - board.cam.position) * board._zoom() + board.get_viewport_rect().size * 0.5
		board._left_press(click)
		check("left click only selects while paused", board.sel_unit == a and not board._alter_menu.visible)
		board._right_press(click)
		check("right click offers Alter orders", board._alter_menu.get_item_text(0) == "Alter orders" and not board._alter_menu.is_item_disabled(0))
		board._alter_menu.id_pressed.emit(0)
		board._alter_menu.hide()
		var unlocked := await _until(func() -> bool: return Game.can_control(a), 5)
		check("paid alteration clears route", unlocked and Game.get_orders(a)["steps"].is_empty() and Game.my_adjustments() == 0)
		Game._on_server_disconnected()
		var restored := await _until(func() -> bool: return Game.role == "red" and Game.can_control(a), 5.0)
		check("reconnect restores paused editing and spent allowance", restored and Game.my_adjustments() == 0)
		Game.pause_action("alter", b)
		await _wait(0.3)
		check("cannot overspend", not Game.can_control(b))
		Game.edit_orders({a: {"steps": [{"p": at + Vector2(35, 15), "face": null, "back": false}]}})
	var done := await _until(func() -> bool: return Game.state["turn"] == 2, 12)
	check("server follows revised route", done and Game.state["units"][a]["pos"].y > 500)
	if not Game.is_gm():
		check("per-turn allowance refilled", Game.my_adjustments() == 1)
	await _wait(0.5)
	print("PAUSE %d failed" % fails)
	tree.quit(1 if fails else 0)

# Fresh server, GM and Red both using --netcheck=create, or --solo --netcheck=create.
func _create_check(legacy_host: bool) -> void:
	var joined := Game.is_solo() or await _until(func() -> bool: return Game.peer_list.size() == 2, 12)
	check("creation peers joined", joined)
	if joined and Game.is_gm():
		for button in main.hud.find_children("*", "Button", true, false):
			if button.text == "Add " + Defs.TEAM_NAMES.red:
				button.pressed.emit()
				break
		await _until(func() -> bool: return main.board.sel_unit >= 0, 3)
		check("GM selected new unit", Game.state.units.has(main.board.sel_unit))
		main.board._drag = "zone_rect"
		main.board._rect_a = Vector2(20, 20)
		# Keep the drag above the eight-pixel minimum even in headless mode.
		main.board._rect_b = main.board._rect_a + Vector2(20, 20) / main.board.cam.zoom.x
		main.board._drag_end()
	if joined:
		await _until(func() -> bool: return Game.state.units.size() == 1 and Game.state.zones.size() == 1, 5)
		check("unit received", Game.state.units.size() == 1)
		check("terrain received", Game.state.zones.size() == 1)
		if Game.is_gm() and Game.state.units.size() == 1:
			check("GM selected terrain", not Game.find_zone(main.board.sel_zone).is_empty())
			var uid: int = Game.state.units.keys()[0]
			var original: Dictionary = Game.state.units
			Game.state.units = original.duplicate(true)
			Game.state.units[uid].erase("brace")
			check("legacy unit details", main._unit_text(uid).contains("Brace "))
			Game.state.units = original
		if Game.is_gm() and not Game.is_solo() and not legacy_host:
			var notices: Array[String] = []
			var capture := func(message: String) -> void: notices.append(message)
			Game.notice.connect(capture)
			Game.add_unit("invalid", Vector2.ZERO)
			Game.add_zone("rough", PackedVector2Array())
			await _until(func() -> bool: return notices.size() >= 2, 2)
			Game.notice.disconnect(capture)
			check("GM receives both rejection notices", notices.size() == 2)
		var templates := {"Generic":"Levy Spearmen", "Swiss Cantons (1470s)":"Vorhut Pikes"}
		if Game.is_gm():
			if legacy_host and not Game.state.units.is_empty():
				await _wait(0.3)
				Game.delete_unit(Game.state.units.keys()[0])
				await _until(func() -> bool: return Game.state.units.is_empty(), 2)
			var picker = main.unit_picker
			for faction in templates:
				picker.refresh_factions(faction, templates[faction])
				picker.unit.item_selected.emit(picker.unit.selected)
				check("draft " + templates[faction], picker.draft.get("name") == templates[faction])
				main._add_unit("red")
		var expected := 2 if legacy_host else 3
		await _until(func() -> bool: return Game.state.units.size() == expected, 5)
		for label in templates.values():
			check("received " + label, Game.state.units.values().any(func(u): return u.name == label))
		if not legacy_host:
			check("full spear stats", Game.state.units.values().any(func(u): return u.name == "Levy Spearmen" and u.anti_cavalry == 6.0))
			check("full pike stats", Game.state.units.values().any(func(u): return u.name == "Vorhut Pikes" and u.anti_cavalry == 5.0))
	await _wait(0.5)
	tree.quit(1 if fails else 0)


# Run both peers with --netcheck=sync.
func _sync_check() -> void:
	var joined := await _until(func() -> bool: return Game.peer_list.size() == 2, 12)
	check("sync peers joined", joined)
	if not joined:
		tree.quit(1)
		return
	if Game.is_gm():
		var image := Image.create(1200, 800, false, Image.FORMAT_RGB8)
		image.fill(Color.GREEN)
		Game._upload("map", "png", image.save_png_to_buffer())
		await _until(func() -> bool: return Game.map_texture != null, 6)
		Game.add_unit("red", Vector2(100, 100))
		Game.add_unit("blue", Vector2(1100, 700))
		await _until(func() -> bool: return Game.state["units"].size() == 2, 6)
		var red: int = _team_ids("red")[0]
		Game.gm_set_unit_field(red, "name", "First")
		Game.gm_set_unit_field(red, "speed", 4.5)
		Game.gm_set_unit_field(red, "avoid_friendly", true)
		Game.gm_set_unit_field(red, "avoid_enemy", true)
		Game.gm_set_unit_field(red, "avoid_impassable", false)
		Game.gm_set_unit_field(red, "avoid_difficult", true)
		await _wait(0.8)
		Game.gm_set_spot(1.0)
		await _wait(0.8)
		Game.gm_set_spot(0.0)
		await _wait(1.0)
		Game.gm_set_unit_field(red, "name", "Resynced")
		await _wait(5.0)
	else:
		var both := await _until(func() -> bool: return Game.state["units"].size() == 2, 8)
		if not both:
			tree.quit(1)
			return
		var red: int = _team_ids("red")[0]
		var blue: int = _team_ids("blue")[0]
		var edited := await _until(func() -> bool: return Game.state["units"][red]["name"] == "First", 3)
		check("batched fields arrive together", edited and Game.state["units"][red]["speed"] == 4.5)
		var prefs: Dictionary = Game.state["units"][red]
		check("route settings reach the player", prefs["avoid_friendly"] and prefs["avoid_enemy"] and not prefs["avoid_impassable"] and prefs["avoid_difficult"])
		var hidden := await _until(func() -> bool: return not Game.state["units"].has(blue), 3)
		check("hidden enemy removed from baseline", hidden and not Game._baseline["units"].has(blue))
		Game.edit_orders({red:{"charge":blue}})
		await _wait(0.25)
		check("server rejects charge against concealed enemy", not Game.state["orders"].get(red, {}).has("charge"))
		var shown := await _until(func() -> bool: return Game.state["units"].has(blue), 3)
		check("spotted enemy restored", shown)
		Game.edit_orders({red:{"charge":blue}})
		var charged := await _until(func() -> bool: return Game.state["orders"].get(red, {}).get("charge") == blue, 2)
		check("server confirms visible charge", charged)
		Game.edit_orders({red:{"charge":red}})
		await _wait(0.2)
		check("invalid charge preserves prior target", Game.state["orders"].get(red, {}).get("charge") == blue)
		Game.edit_orders({red:{"steps":[]}})
		await _until(func() -> bool: return not Game.state["orders"].get(red, {}).has("charge"), 2)
		Game._revision += 100
		var fixed := await _until(func() -> bool: return Game.state["units"][red]["name"] == "Resynced", 4)
		check("revision gap recovers", fixed and not Game._resyncing)
		var texture := Game.map_texture
		Game._on_server_disconnected()
		var rejoined := await _until(func() -> bool: return Game.role == "red" and Game.state["units"].size() == 2, 4)
		check("automatic rejoin with current state", rejoined and Game.state["units"][red]["name"] == "Resynced")
		check("cached map reused", texture != null and texture == Game.map_texture)
	print("SYNC %d failed" % fails)
	tree.quit(1 if fails else 0)

# Exercise the server echo, not the client's optimistic order preview.
func _garrison_check() -> void:
	var joined := await _until(func(): return Game.peer_list.size()==2,12)
	check("garrison peers joined",joined)
	if not joined:
		tree.quit(1)
		return
	var center := Vector2(900,500)
	if Game.is_gm():
		var st := Defs.new_state()
		st.map.spot_mu = 1.0
		st.units[1] = Defs.new_unit(1,"red",Vector2(100,500))
		st.units[2] = Defs.new_unit(2,"blue",center)
		st.units[2].soldiers = 1
		st.units[2].garrison = {"anchor":center,"pitch":12.0,"rot":0.0,"inside":1,"split":false,
			"cells":[{"p":center,"zone":3,"angle":0.0,"limit":1,"depth":1}]}
		for id in [3,4]:
			var poly := PackedVector2Array()
			for delta in [Vector2(-40,-40),Vector2(40,-40),Vector2(40,40),Vector2(-40,40)]:
				poly.append(center+delta+Vector2(200*(id-3),0))
			st.zones.append(Defs.new_zone(id,"building",poly))
		var file := StreamPeerBuffer.new()
		file.put_var({"magic":"BlockMove","state":st})
		Game._upload("scenario","",file.data_array)
		var done := await _until(func(): return Game.state.locked.red,12)
		check("GM sees defender and completed orders",done and Game.state.units.has(2))
	else:
		var ready := await _until(func(): return Game.state.zones.size()==2,8)
		check("defender hidden",ready and not Game.state.units.has(2))
		# Draw a past sighting without a final unit dictionary and hover its soldier.
		var board = main.board
		var ghost := {"team":"blue","role":"melee","w":3.0,"d":2.0,"formation":"line"}
		var row := {"p":PackedVector2Array([center]),"r":5.0,"sides":[-1],"depths":[0]}
		board._tl = {"visible_enemies":{2:ghost},"rank_stride":1,"rank_frames":[{2:row}],
			"frames":{2:PackedFloat32Array([0,center.x,center.y,0])},"duration":1.0}
		board._mouse = (center-board.cam.position)*board._zoom()+board.get_viewport_rect().size*0.5
		board.playing = true
		board.queue_redraw()
		await tree.process_frame
		await tree.process_frame
		check("sparse playback hover",board.rank_frame().has(2) and board.s2w(board._mouse).distance_to(center)<5)
		board.playing = false
		board._tl = {}
		for id in [3,4]:
			var step := {"p":center+Vector2(200*(id-3),0),"face":null,"back":false,"buildings":[id],"entry":0}
			Game.edit_orders({1:{"steps":[step]}})
			var accepted := await _until(func():
				var route: Array = Game.state.orders.get(1,{}).get("steps",[])
				return route.size()==1 and route[0].get("buildings")==[id],3)
			check("same echo for building "+str(id),accepted and not Game.state.units.has(2))
		Game.set_lock("red",true)
		await _wait(0.5)
	print("GARRISON %d failed" % fails)
	tree.quit(int(fails>0))


func _melee_check(impact: bool, diagonal: bool):
	main.get_window().size = Vector2i(1280,720)
	if not await _until(func(): return Game.role == "gm" and Game.state.has("units"), 8):
		tree.quit(1)
		return
	Game.gm_set_auto_resolve(false)
	var ppm: float = float(Game.state.map.w) / Game.state.map.width_mu
	var direction := Vector2.RIGHT.rotated(deg_to_rad(-55))
	for team in ["red","blue"]:
		if diagonal:
			var start := Vector2(600,445)-direction*160 if team=="red" else Vector2(600,500)
			Game.add_unit(team,start,{"name":team,"formation":"line","role":"melee","w":4.0,"d":2.0,
				"move":10.0,"speed":6.0,"soldiers":24,"density":3})
			continue
		var pos := Vector2(500,500)
		if team == "blue": pos.x += (7 if impact else 4) * ppm
		Game.add_unit(team,pos,{"name":team,"formation":"line","role":"melee","w":6.0,"d":4.0,
			"charge_bonus":6.0 if impact else 0.0,
			"brace":1.25 if team=="red" else 1.0,
			"quality":5 if team=="red" else 3,"magnitude":3,"stamina_max":4.0})
	var ready := await _until(func(): return Game.state.units.size()==2, 5)
	check("two fighters spawned",ready)
	if ready and not diagonal:
		for u in Game.state.units.values():
			check("brace replicated "+u.team,u.brace==(1.25 if u.team=="red" else 1.0))
	if diagonal and ready:
		for u in Game.state.units.values():
			if u.team=="red":
				Game.gm_place_units([{"id":u.id,"pos":u.pos,"rot":direction.angle()}])
				Game.set_orders(u.id,{"steps":[{"p":u.pos+direction*200,"face":null,"back":false}]})
	if impact and ready:
		for u in Game.state.units.values():
			if u.team=="red":
				Game.set_orders(u.id,{"steps":[{"p":u.pos+Vector2.RIGHT*6*ppm,"face":null,"back":false}]})
	if ready:
		Game.resolve_turn()
		ready = await _until(func(): return not Game.pending_melees().is_empty(), 10)
		check("melee pending",ready)
	if ready:
		Game.select_melee(Game.pending_melees()[0].ruling_id)
		ready = await _until(func(): return main.melee.visible, 5)
		check("GM sees melee",ready)
	if ready:
		var fight := Game.selected_melee()
		if diagonal:
			check("red can reply after diagonal contact",fight.mutual and fight.get("front_reply",false) and
				Game.state.units[fight.b].team=="red" and main.melee._rows.b.box.visible and main.melee._facts.text.contains("Both sides fight"))
		for size in [Vector2i(1024,640),Vector2i(1600,900)]:
			main.get_window().size = size
			for i in 6: await tree.process_frame
			check("resolution controls on screen "+str(size),main.melee.get_viewport_rect().encloses(main.melee._buttons.get_global_rect()))
		for key in ["a","b"]:
			var row: Dictionary = main.melee._rows[key]
			var u: Dictionary = Game.state.units[fight[key]]
			var result := "winning" if u.team=="red" else "losing"
			if diagonal:
				check("damage controls active "+u.team,row.box.is_visible_in_tree())
				continue
			if impact:
				var data: Dictionary = fight.contact[u.id]
				check("impact replicated "+u.team,data.charge>=1 if u.team=="red" else data.impact==0)
				check("impact details "+u.team,main.melee._contact[key].text.contains("Integrity") and row.level.tooltip_text.contains("Impact"))
				var foe: Dictionary = Game.state.units[fight["b" if key=="a" else "a"]]
				result = Defs.DMG_LEVELS[Defs.melee_suggestion(u,foe,data).index]
			var expected: float = u["dmg_"+result+"_org"]
			if fight.has(key+"_strength"):
				var enemy_id: int = fight.b if key=="a" else fight.a
				var delta: int = fight.contact[u.id].integrity-fight.contact[enemy_id].integrity
				var cap: float = ProjectSettings.get_setting("combat/integrity_modifier_cap",0.5)
				var factor := 1.0+clampf(delta/200.0,-cap,cap)
				check("relative integrity "+u.team,is_equal_approx(fight.contact[u.id].integrity_scale,factor))
				expected = roundf(expected*fight[key+"_strength"].scale*factor*1000.0+1e-9)/1000.0
			check("suggested "+result,row.level.selected==Defs.DMG_LEVELS.find(result) and is_equal_approx(row.org.value,expected))
		main.melee._rows.a.org.value = 0.7
		main.melee.refresh()
		check("GM override retained",main.melee._rows.a.level.text=="Custom" and is_equal_approx(main.melee._rows.a.org.value,0.7))
		main.melee._on_apply()
		check("GM resolves melee",await _until(func(): return Game.selected_melee().is_empty(),5))
	tree.quit(int(fails>0))
