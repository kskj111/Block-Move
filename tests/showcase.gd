extends RefCounted

# Development aid: sets up a small battle and saves screenshots so the
# screens can be checked without clicking through them by hand.
#   Godot.exe --path E:\BlockMove -- --solo --showcase=E:\BlockMove\shots

const Defs = preload("res://scripts/defs.gd")

var main: Node
var dir := ""


func run(p_main: Node, args: Dictionary) -> void:
	main = p_main
	dir = args.get("showcase", "")
	if dir == "":
		dir = "user://shots"
	DirAccess.make_dir_recursive_absolute(dir)
	_go.call_deferred()


func _rect(r: Rect2) -> PackedVector2Array:
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


func _shot(name: String) -> void:
	var tree := main.get_tree()
	for i in 4:
		await tree.process_frame
	await RenderingServer.frame_post_draw
	var img := main.get_viewport().get_texture().get_image()
	img.save_png(dir.path_join(name + ".png"))
	print("saved ", name)


func _wait_phase(phase: String, limit: float = 30.0) -> void:
	var tree := main.get_tree()
	var t := 0.0
	while Game.state["phase"] != phase and t < limit:
		await tree.process_frame
		t += tree.root.get_process_delta_time()


func _go() -> void:
	var tree := main.get_tree()
	var board = main.board
	Game.gm_set_auto_resolve(false)
	Game.load_demo()
	var st: Dictionary = Game.state

	var hill := Game.add_zone("height", _rect(Rect2(900, 150, 380, 300)))
	Game.find_zone(hill)["name"] = "Ridge"
	Game.find_zone(hill)["climb_heavy"] = 10.0
	var wood := Game.add_zone("rough", PackedVector2Array([
		Vector2(820, 900), Vector2(1000, 840), Vector2(1200, 900), Vector2(1240, 1100), Vector2(1020, 1200), Vector2(840, 1100)]))
	Game.find_zone(wood)["name"] = "Wood"
	Game.find_zone(wood)["pen_heavy"] = 40.0
	Game.find_zone(wood)["stam_heavy"] = 2.0
	Game.add_zone("impassable", _rect(Rect2(620, 1180, 90, 180)))
	var bog := Game.add_zone("horrible", _rect(Rect2(1010, 700, 260, 170)))
	Game.find_zone(bog)["name"] = "Bog"
	Game.find_zone(bog)["dmg_cav"] = 6.0

	var ids: Array = st["units"].keys()
	ids.sort()
	var red: Array = ids.filter(func(i: int) -> bool: return st["units"][i]["team"] == "red")
	var blue: Array = ids.filter(func(i: int) -> bool: return st["units"][i]["team"] == "blue")

	st["units"][red[2]]["pos"].x = 840.0
	st["units"][blue[2]]["pos"].x = 1160.0
	st["units"][red[0]]["shielded"] = true
	st["units"][red[1]]["ms_long_range"] = 42.0
	st["units"][blue[3]]["ms_long_range"] = 46.0
	Game.commit()

	# Red pike marches forward then wheels; red lancers charge blue's line.
	Game.set_orders(red[0], {"steps": [
		{"p": st["units"][red[0]]["pos"] + Vector2(130, 0), "back": false, "face": null},
		{"p": st["units"][red[0]]["pos"] + Vector2(200, 60), "back": false, "face": 0.0}],
		"fire": {"mode": "none"}})
	Game.set_orders(red[2], {"steps": [
		{"p": st["units"][blue[2]]["pos"] - Vector2(60, 0), "back": false, "face": null}],
		"fire": {"mode": "none"}})
	Game.set_orders(red[1], {"steps": [], "fire": {"mode": "area", "rect": Rect2(1000, 500, 520, 400)}})
	Game.set_orders(blue[2], {"steps": [
		{"p": st["units"][red[2]]["pos"] + Vector2(60, 0), "back": false, "face": null}],
		"fire": {"mode": "none"}})
	Game.set_orders(blue[0], {"steps": [
		{"p": st["units"][blue[0]]["pos"] + Vector2(60, 0), "back": true, "face": null}],
		"fire": {"mode": "none"}})
	Game.set_orders(blue[3], {"steps": [], "fire": {"mode": "target", "target": red[1]}})
	var slope := Game.add_zone("slope", _rect(Rect2(900, 450, 380, 120)))
	Game.find_zone(slope)["height"] = 2
	Game.find_zone(slope)["adv_defend"] = 4.0
	st["units"][blue[0]]["morale"] = 0.0
	board.select_many([red[0], red[1], red[2]], false)
	await _shot("1_orders")

	main.tabs.current_tab = 1
	await _shot("2_units_tab")
	main.tabs.current_tab = 2
	board.select_zone(wood)
	await _shot("3_terrain_tab")
	main.tabs.current_tab = 3
	await _shot("4_map_tab")
	main.tabs.current_tab = 0
	board.select(red[1])
	await _shot("5_missile_selected")

	Game.resolve_turn()
	for i in 45:
		await tree.process_frame
	await _shot("6_moving")
	await _wait_phase("missile")
	await _shot("7_missile_report")
	if Game.state["phase"] == "missile":
		Game.apply_missile(Game.state["missile_report"])
	for i in 30:
		await tree.process_frame
	await _shot("8_melee")
	print("phase=", Game.state["phase"], " engagements=", Game.state["engagements"].size())
	if Game.state["phase"] == "melee":
		main.melee._on_apply()
	await _shot("9_next_turn")
	print("phase=", Game.state["phase"], " turn=", Game.state["turn"])
	tree.quit()
