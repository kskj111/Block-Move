extends RefCounted

# Development aid: drives the board with simulated mouse and keyboard input.
#   Godot_console.exe --headless --path E:\BlockMove -- --solo --inputcheck

const Sim = preload("res://scripts/sim.gd")

var main: Node
var tree: SceneTree
var board
var fails := 0
var mask := 0


func run(p_main: Node, _args: Dictionary) -> void:
	main = p_main
	tree = main.get_tree()
	_go.call_deferred()


func check(name: String, ok: bool, detail: String = "") -> void:
	if not ok:
		fails += 1
	print("INPUT ", "ok    " if ok else "FAIL  ", name, "" if ok else "  " + detail)


func _frames(n: int = 3) -> void:
	Input.flush_buffered_events()
	for i in n:
		await tree.process_frame


func w2s(wp: Vector2) -> Vector2:
	return (wp - board.cam.position) * board.cam.zoom.x + board.get_viewport_rect().size * 0.5


func _button(pos: Vector2, button: int, pressed: bool) -> void:
	var bit := 1 << (button - 1)
	mask = (mask | bit) if pressed else (mask & ~bit)
	var ev := InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = button
	ev.pressed = pressed
	ev.button_mask = mask
	Input.parse_input_event(ev)
	await _frames()


func _move(pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_mask = mask
	Input.parse_input_event(ev)
	await _frames()


func _drag(from: Vector2, to: Vector2, button: int = MOUSE_BUTTON_LEFT, via: Array = []) -> void:
	await _move(from)
	await _button(from, button, true)
	await _move(from.lerp(to, 0.3))
	for p: Vector2 in via:
		await _move(p)
	await _move(to)
	await _button(to, button, false)


func _key(code: int, pressed: bool = true) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	Input.parse_input_event(ev)
	await _frames()


func _tap(code: int) -> void:
	await _key(code, true)
	await _key(code, false)


func _steps(uid: int) -> Array:
	return Game.get_orders(uid)["steps"]


func _go() -> void:
	board = main.board
	# Headless runs start with a tiny window, which would put every click on the HUD.
	main.get_window().size = Vector2i(1600, 900)
	await _frames(5)
	board.fit_view()
	print("INPUT window ", board.get_viewport_rect().size)
	Game.gm_set_auto_resolve(false)
	Game.load_demo()
	await _frames(5)
	var units: Dictionary = Game.state["units"]
	var ids: Array = units.keys()
	ids.sort()
	var red: Array = ids.filter(func(i: int) -> bool: return units[i]["team"] == "red")
	var blue: Array = ids.filter(func(i: int) -> bool: return units[i]["team"] == "blue")
	var z: float = board.cam.zoom.x
	var pike: int = red[0]
	var start: Vector2 = units[pike]["pos"]
	var s0 := w2s(start)

	await _drag(s0, s0 + Vector2(150, 0))
	check("click selects the block", board.sel_unit == pike, str(board.sel_unit))
	check("drag plots one checkpoint", _steps(pike).size() == 1, str(_steps(pike)))
	if _steps(pike).size() == 1:
		check("long drag is clipped to the 7 MU allowance", absf(_steps(pike)[0]["p"].x - (start.x + 140.0)) < 1.0, str(_steps(pike)[0]["p"]))

	await _tap(KEY_BACKSPACE)
	check("Backspace removes the checkpoint", _steps(pike).is_empty(), str(_steps(pike)))

	var enemy := w2s(units[blue[0]]["pos"])
	await _move(enemy)
	await _button(enemy, MOUSE_BUTTON_RIGHT, true)
	await _button(enemy, MOUSE_BUTTON_RIGHT, false)
	check("right click enemy offers charge", board._alter_menu.visible and board._alter_menu.get_item_text(0) == "Charge enemy unit")
	board._alter_menu.id_pressed.emit(board.CHARGE)
	board._alter_menu.hide()
	await _frames()
	check("charge keeps attacker selected and previews route", board.sel_unit == pike and Game.get_orders(pike).get("charge") == blue[0] and not board._steps_of(pike).is_empty())
	await _tap(KEY_BACKSPACE)
	check("undo cancels charge", not Game.get_orders(pike).has("charge"))

	await _drag(s0, s0 + Vector2(40, 0))
	var want := start + Vector2(40.0 / z, 0)
	check("short drag lands where released", _steps(pike).size() == 1 and _steps(pike)[0]["p"].distance_to(want) < 1.0, str(_steps(pike)))

	var g := w2s(want)
	await _drag(g + Vector2(0, 30), g + Vector2(0, 90), MOUSE_BUTTON_RIGHT)
	check("right-drag sets the facing at the checkpoint",
		_steps(pike).size() == 1 and _steps(pike)[0]["face"] != null and absf(angle_difference(_steps(pike)[0]["face"], PI / 2)) < 0.02, str(_steps(pike)))

	await _drag(g, g + Vector2(0, 40))
	check("drag from the ghost adds a second leg", _steps(pike).size() == 2, str(_steps(pike)))

	await _tap(KEY_DELETE)
	check("Delete clears the move", _steps(pike).is_empty(), str(_steps(pike)))

	await _key(KEY_SHIFT, true)
	await _drag(s0, s0 - Vector2(30, 0))
	await _key(KEY_SHIFT, false)
	check("Shift-drag plots a backward move", _steps(pike).size() == 1 and _steps(pike)[0]["back"] == true, str(_steps(pike)))

	var shot: int = red[1]
	var ss := w2s(units[shot]["pos"])
	await _button(ss, MOUSE_BUTTON_LEFT, true)
	await _button(ss, MOUSE_BUTTON_LEFT, false)
	check("plain click selects without plotting", board.sel_unit == shot and _steps(shot).is_empty(), str(_steps(shot)))
	await _tap(KEY_T)
	var ts := w2s(units[blue[1]]["pos"])
	await _move(ts)
	await _button(ts, MOUSE_BUTTON_LEFT, true)
	await _button(ts, MOUSE_BUTTON_LEFT, false)
	var fire: Dictionary = Game.get_orders(shot)["fire"]
	check("T then click targets an enemy block", fire.get("mode") == "target" and fire.get("target") == blue[1], str(fire))
	check("the shooter stays selected", board.sel_unit == shot, str(board.sel_unit))
	await _tap(KEY_O)
	await _drag(ts - Vector2(80, 60), ts + Vector2(80, 60))
	fire = Game.get_orders(shot)["fire"]
	check("O then drag sets an overwatch area", fire.get("mode") == "area" and fire["rect"].has_point(units[blue[1]]["pos"]), str(fire))
	await _tap(KEY_H)
	check("H holds fire", Game.get_orders(shot)["fire"].get("mode") == "none")
	await _tap(KEY_V)
	check("V fires at will", Game.get_orders(shot)["fire"].get("mode") == "at_will")
	await _tap(KEY_H)

	var empty := w2s(Vector2(1000, 150))
	await _button(empty, MOUSE_BUTTON_LEFT, true)
	await _button(empty, MOUSE_BUTTON_LEFT, false)
	check("clicking empty ground deselects", board.sel_unit == -1, str(board.sel_unit))

	var before: Vector2 = board.s2w(empty)
	var wheel := InputEventMouseButton.new()
	wheel.position = empty
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	Input.parse_input_event(wheel)
	await _frames()
	check("wheel zooms in around the pointer", board.cam.zoom.x > z and board.s2w(empty).distance_to(before) < 0.5,
		"%s %s" % [board.cam.zoom.x, board.s2w(empty)])
	board.fit_view()
	await _frames()

	print("INPUT -- groups")
	Game.state["orders"].clear()
	board.select(-1)
	await _frames()
	await _drag(w2s(Vector2(420, 380)), w2s(Vector2(780, 1040)))
	var red_ok: bool = board.sel_ids.size() == 5
	for gid: int in board.sel_ids:
		if units[gid]["team"] != "red":
			red_ok = false
	check("a box drag selects every block inside it", red_ok, str(board.sel_ids))

	var lead: int = board.sel_unit
	var lp := w2s(units[lead]["pos"])
	await _drag(lp, lp + Vector2(400, 0))
	check("dragging a selected block keeps the group", board.sel_ids.size() == 5, str(board.sel_ids))
	var deltas: Array = []
	var all_planned := true
	for gid: int in board.sel_ids:
		var gs := _steps(gid)
		if gs.size() != 1:
			all_planned = false
			continue
		deltas.append(gs[0]["p"] - units[gid]["pos"])
	check("every block in the group got a move", all_planned, str(board.sel_ids.map(func(i: int) -> int: return _steps(i).size())))
	var same := all_planned and deltas.size() == 5
	for dl: Vector2 in deltas:
		if dl.distance_to(deltas[0]) > 0.01:
			same = false
	check("the group moves by one shared offset (formation kept)", same, str(deltas))
	check("the shared move stops where the slowest block runs out (about 140 px)", same and deltas[0].x > 133.0 and deltas[0].x < 141.0 and absf(deltas[0].y) < 0.01, str(deltas))

	await _tap(KEY_BACKSPACE)
	var undone := true
	for gid: int in board.sel_ids:
		if not _steps(gid).is_empty():
			undone = false
	check("Backspace undoes the step for the whole group", undone)

	await _drag(lp, lp + Vector2(40, 0))
	var short_ok := true
	var first_delta := Vector2.ZERO
	for i in board.sel_ids.size():
		var gid: int = board.sel_ids[i]
		var gs := _steps(gid)
		if gs.size() != 1:
			short_ok = false
			continue
		var dl: Vector2 = gs[0]["p"] - units[gid]["pos"]
		if i == 0:
			first_delta = dl
		elif dl.distance_to(first_delta) > 0.01:
			short_ok = false
	check("a short group move is not clipped", short_ok and absf(first_delta.x - 40.0 / z) < 1.0, str(first_delta))

	var ref_screen := w2s(board._end_pos(board.sel_unit))
	await _drag(ref_screen, ref_screen + Vector2(0, 80), MOUSE_BUTTON_RIGHT)
	var faced := true
	for gid: int in board.sel_ids:
		var gs := _steps(gid)
		if gs.is_empty() or gs[gs.size() - 1]["face"] == null or absf(angle_difference(gs[gs.size() - 1]["face"], PI / 2)) > 0.02:
			faced = false
	check("right-drag turns the whole group the same way", faced)

	await _tap(KEY_T)
	var enemy_shot: int = blue[1]
	var es := w2s(units[enemy_shot]["pos"])
	await _button(es, MOUSE_BUTTON_LEFT, true)
	await _button(es, MOUSE_BUTTON_LEFT, false)
	var targeted := 0
	var untouched := 0
	for gid: int in board.sel_ids:
		var f: Dictionary = Game.get_orders(gid)["fire"]
		if units[gid]["role"] == "missile":
			if f.get("mode") == "target" and f.get("target") == enemy_shot:
				targeted += 1
		elif f.get("mode", "none") == "none":
			untouched += 1
	check("T targets one enemy with every missile block selected", targeted == 2 and untouched == 3, "%d %d" % [targeted, untouched])
	check("the group stays selected afterwards", board.sel_ids.size() == 5, str(board.sel_ids))

	await _tap(KEY_O)
	var area_a := w2s(Vector2(1250, 550))
	await _drag(area_a, area_a + Vector2(120, 100))
	var areas := 0
	for gid: int in board.sel_ids:
		if Game.get_orders(gid)["fire"].get("mode") == "area":
			areas += 1
	check("O gives them all the same overwatch area", areas == 2, str(areas))
	await _tap(KEY_H)
	var held := 0
	for gid: int in board.sel_ids:
		if units[gid]["role"] == "missile" and Game.get_orders(gid)["fire"].get("mode") == "none":
			held += 1
	check("H holds fire for all of them", held == 2, str(held))

	await _tap(KEY_DELETE)
	var cleared := true
	for gid: int in board.sel_ids:
		if not _steps(gid).is_empty():
			cleared = false
	check("Delete clears every selected block's move", cleared)

	var third: int = board.sel_ids[2]
	var ts3 := w2s(units[third]["pos"])
	await _key(KEY_CTRL, true)
	await _button(ts3, MOUSE_BUTTON_LEFT, true)
	await _button(ts3, MOUSE_BUTTON_LEFT, false)
	await _key(KEY_CTRL, false)
	check("Ctrl-click removes a block from the selection", board.sel_ids.size() == 4 and not (third in board.sel_ids), str(board.sel_ids))
	await _key(KEY_CTRL, true)
	await _button(ts3, MOUSE_BUTTON_LEFT, true)
	await _button(ts3, MOUSE_BUTTON_LEFT, false)
	await _key(KEY_CTRL, false)
	check("Ctrl-click adds it back", board.sel_ids.size() == 5 and third in board.sel_ids, str(board.sel_ids))

	await _key(KEY_SHIFT, true)
	await _button(ts3, MOUSE_BUTTON_LEFT, true)
	await _button(ts3, MOUSE_BUTTON_LEFT, false)
	check("Shift-click removes one unit without plotting", board.sel_ids.size() == 4 and third not in board.sel_ids and _steps(third).is_empty())
	await _button(ts3, MOUSE_BUTTON_LEFT, true)
	await _button(ts3, MOUSE_BUTTON_LEFT, false)
	await _key(KEY_SHIFT, false)
	check("Shift-click restores the selection", board.sel_ids.size() == 5 and third in board.sel_ids)

	var one: int = board.sel_ids[1]
	var os := w2s(units[one]["pos"])
	await _button(os, MOUSE_BUTTON_LEFT, true)
	await _button(os, MOUSE_BUTTON_LEFT, false)
	check("a plain click on a grouped block narrows the selection to it", board.sel_ids == [one], str(board.sel_ids))

	board.select(red[0])
	board.select_all_of_side()
	check("Select all picks the whole side", board.sel_ids.size() == 5, str(board.sel_ids))
	await _tap(KEY_ESCAPE)
	check("Esc clears the whole selection", board.sel_ids.is_empty() and board.sel_unit == -1, str(board.sel_ids))

	print("INPUT -- cancelled unit drag")
	board.set_mode("units")
	var before_edit: Vector2 = units[pike]["pos"]
	var from := w2s(before_edit)
	await _move(from)
	await _button(from, MOUSE_BUTTON_LEFT, true)
	await _move(from + Vector2(30, 20))
	check("moving the unit preview does not move the authoritative block",
		board._pose(pike)[0] != before_edit and units[pike]["pos"] == before_edit)
	await _tap(KEY_ESCAPE)
	await _button(from + Vector2(30, 20), MOUSE_BUTTON_LEFT, false)
	check("Escape discards a unit edit", board._pose(pike)[0] == before_edit and units[pike]["pos"] == before_edit)
	var other_start: Vector2 = units[shot]["pos"]
	var other_screen := w2s(other_start)
	await _key(KEY_SHIFT, true)
	await _button(other_screen, MOUSE_BUTTON_LEFT, true)
	await _button(other_screen, MOUSE_BUTTON_LEFT, false)
	await _key(KEY_SHIFT, false)
	check("GM setup accepts Shift-click", board.sel_ids == [pike, shot], str(board.sel_ids))
	var shift_px := Vector2(35, 10)
	await _drag(from, from + shift_px)
	var offset: Vector2 = units[pike]["pos"] - before_edit
	check("dragging either member moves the whole selection", offset.length() > 1.0 and (units[shot]["pos"] - other_start).is_equal_approx(offset))
	check("moving the setup group keeps both selected", board.sel_ids.size() == 2)
	await _drag(other_screen + shift_px, other_screen)
	check("dragging the other member preserves spacing", units[pike]["pos"].distance_to(before_edit) < 0.1 and units[shot]["pos"].distance_to(other_start) < 0.1)
	await _button(from, MOUSE_BUTTON_LEFT, true)
	await _button(from, MOUSE_BUTTON_LEFT, false)
	check("click without dragging narrows the setup selection", board.sel_ids == [pike])
	await _drag(w2s(Vector2(420, 380)), w2s(Vector2(780, 1040)))
	check("GM setup supports box selection", board.sel_ids.size() == 5, str(board.sel_ids))
	board.set_mode("orders")

	print("INPUT -- formations")
	board.select_all_of_side()
	await _frames()
	await _key(KEY_CTRL, true)
	await _tap(KEY_G)
	await _key(KEY_CTRL, false)
	check("Ctrl+G groups the selected blocks", Game.state["groups"].size() == 1 and Game.state["groups"][0].size() == 5, str(Game.state["groups"]))
	board.select(-1)
	await _frames()
	board.select(red[1])
	check("touching one member picks up the whole formation", board.sel_ids.size() == 5, str(board.sel_ids))
	var f_lead := w2s(units[board.sel_unit]["pos"])
	await _drag(f_lead, f_lead + Vector2(30, 0))
	var f_all := true
	for gid: int in board.sel_ids:
		if _steps(gid).size() != 1:
			f_all = false
	check("dragging one member plots a move for all of them", f_all, str(board.sel_ids.map(func(i: int) -> int: return _steps(i).size())))

	# Right-dragging one member pivots the whole formation about it.
	await _tap(KEY_DELETE)
	board.select(red[2])
	await _frames()
	var wd := Sim.make_world(Game.state)
	var pivot_id: int = red[2]
	var pv0: Vector2 = units[pivot_id]["pos"]
	var was_at := {}
	for gid: int in board.sel_ids:
		was_at[gid] = units[gid]["pos"]
	var pv_screen := w2s(pv0)
	await _drag(pv_screen + Vector2(0, 10), pv_screen + Vector2(0, 130), MOUSE_BUTTON_RIGHT)
	var ends := {}
	var planned := true
	for gid: int in board.sel_ids:
		var steps := _steps(gid)
		if steps.is_empty():
			planned = false
			continue
		ends[gid] = Sim.walk(wd, units[gid], steps)
	check("right-dragging a formation plans a leg for every block",
		planned and ends.size() == 5, str(board.sel_ids.map(func(i: int) -> int: return _steps(i).size())))
	if ends.size() == 5:
		check("the block you turn stays where it is", ends[pivot_id]["end_pos"].distance_to(pv0) < 1.0, str(ends[pivot_id]["end_pos"]))
		var turned: float = ends[pivot_id]["end_rot"]
		check("and turns towards the drag", turned > 0.05, str(turned))
		var shaped := true
		var together := true
		for gid: int in board.sel_ids:
			if gid == pivot_id:
				continue
			var want_pos: Vector2 = pv0 + (was_at[gid] - pv0).rotated(turned)
			if ends[gid]["end_pos"].distance_to(want_pos) > 1.0:
				shaped = false
			if absf(angle_difference(ends[gid]["end_rot"], turned)) > 0.02:
				together = false
		check("the rest swing round it, keeping the formation", shaped, str(ends))
		check("and turn with it", together, str(ends))
	await _tap(KEY_DELETE)
	await _key(KEY_CTRL, true)
	await _tap(KEY_G)
	await _key(KEY_CTRL, false)
	check("Ctrl+G again breaks the group up", Game.state["groups"].is_empty(), str(Game.state["groups"]))
	board.select(-1)
	await _frames()
	board.select(red[1])
	check("and then one block is ordered alone again", board.sel_ids.size() == 1, str(board.sel_ids))

	print("INPUT -- welds")
	# Nudge two blocks together so they touch, then weld them.
	units[red[0]]["pos"] = Vector2(units[red[0]]["pos"].x, units[red[1]]["pos"].y - 70.0)
	Game.touch()
	board.select(-1)
	await _frames()
	board.select_many([red[0], red[1]], false)
	await _key(KEY_CTRL, true)
	await _tap(KEY_L)
	await _key(KEY_CTRL, false)
	check("Ctrl+L welds touching blocks", Game.state["welds"].size() == 1 and Game.state["welds"][0].size() == 2, str(Game.state["welds"]))
	var w_mates: Array = Game.weld_members(red[0])
	check("the weld holds both blocks", w_mates.size() == 2, str(w_mates))
	var w_centre := Vector2.ZERO
	var w_before := {}
	for gid: int in w_mates:
		w_before[gid] = units[gid]["pos"]
		w_centre += units[gid]["pos"]
	w_centre /= w_mates.size()
	var w_screen := w2s(w_before[red[0]])
	await _drag(w_screen + Vector2(0, 5), w_screen + Vector2(0, 125), MOUSE_BUTTON_RIGHT)
	var w_ends := {}
	var w_planned := true
	for gid: int in w_mates:
		var steps := _steps(gid)
		if steps.is_empty():
			w_planned = false
			continue
		w_ends[gid] = Sim.walk(wd, units[gid], steps)
	check("right-dragging a welded block plans a leg for the whole cluster",
		w_planned and w_ends.size() == 2, str(w_mates.map(func(i: int) -> int: return _steps(i).size())))
	if w_ends.size() == 2:
		var w_turned: float = w_ends[red[0]]["end_rot"]
		check("the cluster turns towards the drag", w_turned > 0.05, str(w_turned))
		var w_shaped := true
		for gid: int in w_mates:
			var w_want: Vector2 = w_centre + (w_before[gid] - w_centre).rotated(w_turned)
			if w_ends[gid]["end_pos"].distance_to(w_want) > 1.0:
				w_shaped = false
		check("every block swings about the cluster's own centre", w_shaped, str(w_ends))
	# A weld moves as one body too.
	await _tap(KEY_DELETE)
	board.select(red[0])
	await _frames()
	var m_lead := w2s(units[red[0]]["pos"])
	await _drag(m_lead, m_lead + Vector2(40, 0))
	var m_ok := true
	var m_off: Vector2 = Vector2.ZERO
	var m_first := true
	for gid: int in w_mates:
		var m_steps := _steps(gid)
		if m_steps.size() != 1:
			m_ok = false
			continue
		var off: Vector2 = m_steps[0]["p"] - units[gid]["pos"]
		if m_first:
			m_off = off
			m_first = false
		elif off.distance_to(m_off) > 1.0:
			m_ok = false
	check("dragging one welded block moves the whole cluster", m_ok and m_off.length() > 10.0,
		str(w_mates.map(func(i: int) -> int: return _steps(i).size())))
	await _tap(KEY_DELETE)
	board.select(red[0])
	await _frames()
	await _key(KEY_CTRL, true)
	await _tap(KEY_L)
	await _key(KEY_CTRL, false)
	check("Ctrl+L on one block of a weld lets it out", Game.state["welds"].is_empty(), str(Game.state["welds"]))
	# Blocks that are not touching cannot be welded.
	board.select_many([red[0], red[3]], false)
	await _key(KEY_CTRL, true)
	await _tap(KEY_L)
	await _key(KEY_CTRL, false)
	check("blocks that are not touching cannot be welded", Game.state["welds"].is_empty(), str(Game.state["welds"]))

	print("INPUT -- weld in the Units tab")
	main.tabs.current_tab = 0
	await _frames()
	board.select(-1)
	await _frames()
	board.select_many([red[0], red[1]], false)
	await _key(KEY_CTRL, true)
	await _tap(KEY_L)
	await _key(KEY_CTRL, false)
	check("welded again for the Units tab", Game.state["welds"].size() == 1, str(Game.state["welds"]))
	main.tabs.current_tab = 1
	await _frames()
	board.select(red[0])
	await _frames()
	var u_before := {}
	for gid: int in Game.weld_members(red[0]):
		u_before[gid] = units[gid]["pos"]
	var u_lead := w2s(units[red[0]]["pos"])
	await _drag(u_lead + Vector2(0, 5), u_lead + Vector2(30, 25))
	var u_ok := true
	var u_delta: Vector2 = Vector2.ZERO
	var u_first := true
	for gid: int in u_before:
		var d: Vector2 = units[gid]["pos"] - u_before[gid]
		if u_first:
			u_delta = d
			u_first = false
		elif d.distance_to(u_delta) > 0.5:
			u_ok = false
	check("dragging a welded block in the Units tab moves the cluster whole", u_ok and u_delta.length() > 10.0, str(u_delta))
	var r_before := {}
	var r_centre := Vector2.ZERO
	var r_ids: Array = Game.weld_members(red[0])
	for gid: int in r_ids:
		r_before[gid] = units[gid]["pos"]
		r_centre += units[gid]["pos"]
	r_centre /= r_ids.size()
	var r_lead := w2s(units[red[0]]["pos"])
	await _drag(r_lead + Vector2(0, -20), r_lead + Vector2(60, -20), MOUSE_BUTTON_RIGHT)
	var r_turn := angle_difference(0.0, float(units[red[0]]["rot"]))
	check("right-dragging in the Units tab turns the cluster whole", absf(r_turn) > 0.2, str(r_turn))
	var r_ok := true
	for gid: int in r_before:
		var want_pos: Vector2 = r_centre + (r_before[gid] - r_centre).rotated(r_turn)
		if units[gid]["pos"].distance_to(want_pos) > 0.5:
			r_ok = false
	check("and the cluster keeps its shape", r_ok, str(units[red[0]]["pos"]))
	await _key(KEY_CTRL, true)
	await _tap(KEY_L)
	await _key(KEY_CTRL, false)
	check("Ctrl+L unwelds in the Units tab too", Game.state["welds"].is_empty(), str(Game.state["welds"]))
	main.tabs.current_tab = 0
	await _frames()

	main.tabs.current_tab = 1
	await _frames()
	var bp: Vector2 = units[blue[0]]["pos"]
	var bs := w2s(bp)
	await _drag(bs, bs + Vector2(30, 30))
	check("GM drags a block to move it", units[blue[0]]["pos"].distance_to(bp + Vector2(30, 30) / z) < 1.0, str(units[blue[0]]["pos"]))
	var bs2 := w2s(units[blue[0]]["pos"])
	await _drag(bs2 + Vector2(0, -20), bs2 + Vector2(0, -120), MOUSE_BUTTON_RIGHT)
	check("GM right-drags to turn it", absf(angle_difference(units[blue[0]]["rot"], -PI / 2)) < 0.02, str(units[blue[0]]["rot"]))

	main.tabs.current_tab = 2
	await _frames()
	board.zone_tool = "rect"
	board.zone_type = "height"
	await _drag(w2s(Vector2(900, 150)), w2s(Vector2(1100, 300)))
	var zones: Array = Game.state["zones"]
	check("rectangle tool creates a height area", zones.size() == 1 and zones[0]["type"] == "height" and zones[0]["poly"].size() == 4, str(zones))
	# Erase box pares a corner off an existing area.
	board.zone_tool = "erase_rect"
	var hz: Dictionary = zones[0]
	var was: PackedVector2Array = hz["poly"]
	await _drag(w2s(Vector2(880, 130)), w2s(Vector2(960, 210)))
	var now: Dictionary = Game.find_zone(hz["id"])
	check("erase box pares a corner off the area", not now.is_empty() and now["poly"] != was, str(now.get("poly")))
	board.zone_tool = "select"
	board.zone_tool = "free"
	board.zone_type = "rough"
	var c := w2s(Vector2(1000, 1000))
	var loop: Array = []
	for i in range(1, 24):
		loop.append(c + Vector2(cos(i * TAU / 24.0), sin(i * TAU / 24.0)) * 70.0)
	await _drag(c + Vector2(70, 0), c + Vector2(cos(-0.2), sin(-0.2)) * 70.0, MOUSE_BUTTON_LEFT, loop)
	check("freehand tool creates a rough area", zones.size() == 2 and zones[1]["type"] == "rough" and zones[1]["poly"].size() >= 10,
		str(zones.size()))
	if zones.size() == 2:
		check("freehand area contains its middle", Geometry2D.is_point_in_polygon(Vector2(1000, 1000), zones[1]["poly"]))
	board.zone_tool = "select"
	var zs := w2s(Vector2(1000, 220))
	await _button(zs, MOUSE_BUTTON_LEFT, true)
	await _button(zs, MOUSE_BUTTON_LEFT, false)
	check("select tool picks the area under the pointer", zones.size() >= 1 and board.sel_zone == zones[0]["id"], str(board.sel_zone))

	# Several areas can be picked and combined into one.
	var first_zone: int = zones[0]["id"]
	var circle_zone: int = zones[1]["id"]
	await _key(KEY_CTRL, true)
	await _button(w2s(Vector2(1000, 1000)), MOUSE_BUTTON_LEFT, true)
	await _button(w2s(Vector2(1000, 1000)), MOUSE_BUTTON_LEFT, false)
	await _key(KEY_CTRL, false)
	check("Ctrl-click adds an area to the selection", board.sel_zones.size() == 2 and circle_zone in board.sel_zones and board.sel_zone == first_zone, str(board.sel_zones))
	await _key(KEY_CTRL, true)
	await _button(w2s(Vector2(1000, 1000)), MOUSE_BUTTON_LEFT, true)
	await _button(w2s(Vector2(1000, 1000)), MOUSE_BUTTON_LEFT, false)
	await _key(KEY_CTRL, false)
	check("Ctrl-click again takes it back out", board.sel_zones.size() == 1 and not (circle_zone in board.sel_zones), str(board.sel_zones))

	# A box drag with the select tool picks every area whose middle is inside.
	await _drag(w2s(Vector2(860, 120)), w2s(Vector2(1280, 320)))
	check("a box drag picks the areas inside it", board.sel_zones == [first_zone] and board.sel_zone == first_zone, str(board.sel_zones))

	board.zone_tool = "rect"
	board.zone_type = "rough"
	await _drag(w2s(Vector2(1100, 150)), w2s(Vector2(1250, 300)))
	check("a touching area is added", zones.size() == 3, str(zones.size()))
	board.zone_tool = "select"
	var third_zone: int = zones[2]["id"]
	await _drag(w2s(Vector2(860, 120)), w2s(Vector2(1280, 320)))
	check("both touching areas are picked up", board.sel_zones.size() == 2 and first_zone in board.sel_zones and third_zone in board.sel_zones, str(board.sel_zones))
	await _key(KEY_CTRL, true)
	await _tap(KEY_M)
	await _key(KEY_CTRL, false)
	var merged: Dictionary = Game.find_zone(first_zone)
	check("Ctrl+M combines them into the main area", zones.size() == 2 and Game.find_zone(third_zone).is_empty() and not merged.is_empty(), str(zones.size()))
	check("the combined area holds the ground of both",
		not merged.is_empty() and merged["type"] == "height" \
			and Geometry2D.is_point_in_polygon(Vector2(1000, 220), merged["poly"]) \
			and Geometry2D.is_point_in_polygon(Vector2(1200, 250), merged["poly"]), str(merged.get("poly")))
	check("the selection follows through the combine", board.sel_zones.size() == 1 and board.sel_zone == first_zone, str(board.sel_zones))

	await _tap(KEY_DELETE)
	check("Delete removes the selected area", zones.size() == 1, str(zones.size()))

	print("INPUT -- tunnel addresses")
	var split1: Array = main.lobby.split_address("tcp://abc123.playit.gg:34567")
	check("a tunnel address is split into address and port",
		String(split1[0]) == "abc123.playit.gg" and int(split1[1]) == 34567, str(split1))
	var split2: Array = main.lobby.split_address("192.168.1.5")
	check("a bare address is left alone, with no port",
		String(split2[0]) == "192.168.1.5" and int(split2[1]) == 0, str(split2))
	var split3: Array = main.lobby.split_address("https://xyz.example.com/")
	check("a pasted web address is cleaned up",
		String(split3[0]) == "xyz.example.com" and int(split3[1]) == 0, str(split3))
	var split4: Array = main.lobby.split_address("abc.playit.gg:34567")
	check("address:port with no scheme works too",
		String(split4[0]) == "abc.playit.gg" and int(split4[1]) == 34567, str(split4))

	print("INPUT %d failed" % fails)
	tree.quit(1 if fails > 0 else 0)
