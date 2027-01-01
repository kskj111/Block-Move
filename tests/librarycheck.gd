extends RefCounted

const Picker = preload("res://scripts/ui/unit_picker.gd")
const NAMES := ["Mudpeasants","Levy Spearmen","Levy Shock Infantry","Levy Footmen",
	"Heavy Cavalry","Light Cavalry","Levy Bowmen","Levy Crossbowmen"]
var failed := false

func check(ok: bool, label: String):
	print("LIBRARY ", label, " ", ok)
	if not ok:
		failed = true
		push_error(label)

func run(main: Node, args: Dictionary):
	start.call_deferred(main,args)

func start(main: Node, args: Dictionary):
	var tree := main.get_tree()
	for i in 100:
		if Game.role == args.get("side","gm") and Game.state.has("units"): break
		await tree.create_timer(0.1).timeout
	if args.has("join"):
		if Game.role != args.side:
			check(false,"connection timed out for "+args.side)
			tree.quit(1)
			return
		if Game.is_gm():
			main.unit_picker.refresh_factions("Generic")
			main.unit_picker.unit.select(8)
			if args.has("armies"):
				main.unit_picker.unit.item_selected.emit(8)
				main.unit_form._ctl.move.value = 9
			main._add_unit("red")
			if args.has("armies"):
				for pair in [["Salt League","Quay Spears"],["Thorn March","Briar Blades"],
						["Town Militias (1300s)","Guild Pikemen"],["Swiss Cantons (1470s)","Gewalthut Pikes"],
						["Burgundy (1470s)","Ducal Handgunners"]]:
					main.unit_picker.refresh_factions(pair[0],pair[1])
					main._add_unit("red")
		else:
			check(main.unit_picker == null,"player has no library")
		for i in 100:
			if Game.state.units.size() >= (6 if args.has("armies") else 1): break
			await tree.create_timer(0.1).timeout
		if args.has("armies"):
			var deployed := {}
			for u in Game.state.units.values():
				deployed[u.name] = u.cohesion
				if u.name == NAMES[7]: check(u.move == 9,"replicated template edit")
			check(deployed.has(NAMES[7]),"replicated Generic crossbowmen")
			check(deployed.get("Quay Spears") == 9 and deployed.get("Briar Blades") == 2,"replicated armies")
			check(deployed.get("Guild Pikemen")==9 and deployed.get("Gewalthut Pikes")==10 and deployed.get("Ducal Handgunners")==6,"replicated medieval units")
		else:
			check(Game.state.units.size() == 1 and Game.state.units.values()[0].name == NAMES[7] and Game.state.units.values()[0].ms_long_org == 2,"replicated crossbowmen")
		tree.quit(int(failed))
		return
	var picker: Picker = main.unit_picker
	picker.path = "%s/test_library_%s.dat" % [OS.get_temp_dir(), OS.get_process_id()]
	picker.library = {"Generic": Picker.Generic.roster()}
	picker.refresh_factions()
	main.tabs.current_tab = 1
	await tree.process_frame
	check(picker.faction.text == "Generic" and picker.unit.item_count == 9,"starter roster")
	check(picker.profile().is_empty(),"blank by default")
	var reference := {}
	if args.has("reference"):
		reference = FileAccess.open(args.reference,FileAccess.READ).get_var(false).state.units
	for i in NAMES.size():
		picker.unit.select(i+1)
		main._add_unit("blue")
		await tree.process_frame
		var u: Dictionary = Game.state.units[main.board.sel_unit]
		check(u.name == NAMES[i] and u.team == "blue" and u.soldiers == 30 and is_equal_approx(u.rot,PI),NAMES[i])
		if u.name == "Heavy Cavalry":
			check(u.stamina == 5 and u.stamina_max == 3,"playtest cavalry stamina")
		if not reference.is_empty():
			var src: Dictionary = reference[[283,273,276,275,281,285,274,277][i]]
			for key in src:
				if key in ["id","name","team","pos","rot","run_mu"]: continue
				var matches: bool = is_equal_approx(src[key],u[key]) if src[key] is float else src[key] == u[key]
				if not matches: check(false,u.name + " " + key)
	var id: int = main.board.sel_unit
	var original: Dictionary = Game.state.units[id]
	check(original.ma_long_org == 1 and original.ms_long_org == 2,"red crossbow values")
	picker.library.Generic[NAMES[7]].d = 0.1
	picker.repair_crossbows()
	picker.refresh_factions("Generic", NAMES[7])
	picker.unit.item_selected.emit(picker.unit.selected)
	check(main.board.sel_unit == -1 and main.unit_scroll.visible and picker.draft.d == 0.2,"legacy crossbow template")
	main.unit_form._ctl.charge_bonus.value = 2.25
	main.unit_form._ctl.brace.value = 1.75
	main.unit_form._ctl.move.value = 9
	check(picker.profile().move == 9 and original.move == 7,"draft isolated from placed unit")
	picker.save_sheet("Edited crossbows")
	check(picker.draft.get("move") == 9 and picker.roster()["Edited crossbows"].move == 9,"save keeps template open")
	main._add_unit("red")
	await tree.process_frame
	var spawned_id: int = main.board.sel_unit
	check(spawned_id > 0 and Game.state.units[spawned_id].move == 9,"spawn edited crossbow")
	check(Game.state.units[spawned_id].charge_bonus == 2.25,"saved template preserves charge bonus")
	check(Game.state.units[spawned_id].brace == 1.75,"saved template preserves brace")
	main.unit_form._ctl.brace.value = 0.0
	check(Game.state.units[spawned_id].brace == 0.0 and picker.profile().brace == 1.75,"individual brace edit")
	main.board.select(id)
	main.unit_form._ctl.move.value = 8
	check(Game.state.units[id].move == 8 and picker.profile().move == 9,"individual edits isolated")
	Game.gm_set_unit_field(id,"move",7)
	picker.library.Generic = Picker.Generic.roster()
	picker.refresh_factions()
	Game.gm_set_unit_field(id,"soldiers",47)
	Game.gm_set_unit_field(id,"ammo",0)
	picker.create.pressed.emit()
	picker.entry.text = "East"
	picker.prompt.get_ok_button().pressed.emit()
	check(picker.faction.text == "East" and picker.unit.item_count == 1,"empty faction")
	picker.save.pressed.emit()
	picker.entry.text = "Guard"
	picker.prompt.get_ok_button().pressed.emit()
	check(picker.unit.text == "Guard","saved selection")
	Game.gm_set_unit_field(id,"mass",29.25)
	Game.gm_set_unit_field(id,"momentum",12.5)
	Game.gm_set_unit_field(id,"acceleration",15.25)
	picker.open_prompt(true)
	picker.entry.text = "Guard"
	picker.prompt.get_ok_button().pressed.emit()
	check(picker.replace.visible and picker.profile().get("mass") == 5,"replace confirmation")
	picker.replace.get_ok_button().pressed.emit()
	var restored := Picker.new()
	restored.path = picker.path
	main.add_child(restored)
	restored.refresh_factions("East")
	restored.unit.select(1)
	var before := Server._state_for("green").duplicate(true)
	var request: Dictionary = bytes_to_var(var_to_bytes(restored.profile()))
	var fresh := Game.add_unit("green",Vector2.ZERO,request)
	var delta := Server.Sync.changes(before,Server._state_for("green"))
	var packet := Server.Sync.encode(var_to_bytes(delta))
	var view := Server.Sync.patched(before,Server.Sync.decode(packet))
	check(view.units.has(fresh) and view.units[fresh].name == "Guard" and view.units[fresh].mass == 29.25,"player state delta")
	var copy: Dictionary = Game.state.units[fresh]
	check(copy.name == "Guard" and copy.soldiers == 47 and copy.mass == 29.25 and copy.acceleration == 15.25 and copy.momentum == 0 and copy.ammo == copy.ammo_max and copy.team == "green","reload and deploy")
	check(original.name == NAMES[7] and original.ammo == 0,"source unchanged")
	var invalid := restored.profile()
	invalid.id = 7
	check(Game.add_unit("red",Vector2.ZERO,invalid) == -1,"reject identity injection")
	check(Server.add_unit(555,"red",Vector2.ZERO,picker.profile()) == -1,"GM only")
	Game.gm_set_unit_field(fresh,"formation","square")
	var square := Picker.Profile.capture(copy,"Square")
	var square_id := Game.add_unit("purple",Vector2.ZERO,square)
	check(square_id > 0 and Game.state.units[square_id].square_pitch == copy.square_pitch,"square size")
	Game.gm_set_unit_field(fresh,"role","commander")
	Game.gm_set_unit_field(fresh,"rally",4.5)
	var officer := Picker.Profile.capture(copy,"Officer")
	var officer_id := Game.add_unit("red",Vector2.ZERO,officer)
	check(officer_id > 0 and Game.state.units[officer_id].rally == 4.5 and Game.state.units[officer_id].soldiers == 1,"commander")
	var count: int = Game.state.units.size()
	picker.refresh_factions("East","Guard")
	main.board.select(id)
	Game.gm_set_unit_field(id,"mass",7)
	var menu := picker.manage.get_popup()
	menu.about_to_popup.emit()
	check(not menu.is_item_disabled(menu.get_item_index(Picker.Action.OVERWRITE)),"replace enabled for selected block")
	menu.id_pressed.emit(Picker.Action.OVERWRITE)
	check(picker.replace.visible and picker.profile().mass == 29.25,"explicit replacement waits for confirmation")
	picker.replace.get_ok_button().pressed.emit()
	check(picker.profile().name == "Guard" and picker.profile().mass == 7,"replace under saved name")
	menu.id_pressed.emit(Picker.Action.REMOVE_UNIT)
	picker.confirm.get_cancel_button().pressed.emit()
	check(picker.roster().has("Guard"),"cancel keeps unit")
	menu.id_pressed.emit(Picker.Action.REMOVE_UNIT)
	picker.confirm.get_ok_button().pressed.emit()
	check(picker.faction.text == "East" and picker.roster().is_empty() and picker.profile().is_empty(),"delete last unit keeps faction")
	menu.about_to_popup.emit()
	check(menu.is_item_disabled(menu.get_item_index(Picker.Action.REMOVE_UNIT)),"blank unit protected")
	picker.save_sheet("First")
	picker.save_sheet("Second")
	menu.id_pressed.emit(Picker.Action.REMOVE_FACTION)
	check(picker.confirm.visible and picker.confirm.dialog_text.contains("(2)"),"confirm faction size")
	picker.confirm.get_ok_button().pressed.emit()
	check(not picker.library.has("East") and picker.faction.text == "Generic","delete faction and its units")
	picker.refresh_factions("Generic","Light Cavalry")
	menu.id_pressed.emit(Picker.Action.OVERWRITE)
	picker.replace.get_ok_button().pressed.emit()
	picker.refresh_factions("Generic","Mudpeasants")
	menu.id_pressed.emit(Picker.Action.REMOVE_UNIT)
	picker.confirm.get_ok_button().pressed.emit()
	var reopened := Picker.new()
	reopened.path = picker.path
	main.add_child(reopened)
	check(reopened.library.size() == 1 and not reopened.roster().has("Mudpeasants") and reopened.roster()["Light Cavalry"].mass == 7,"deletions and replacement survive reload")
	menu.id_pressed.emit(Picker.Action.RESTORE)
	picker.confirm.get_ok_button().pressed.emit()
	check(picker.roster().size() == 8 and picker.roster()["Light Cavalry"].mass == 7,"restore only missing presets")
	menu.id_pressed.emit(Picker.Action.REMOVE_FACTION)
	picker.confirm.get_ok_button().pressed.emit()
	check(picker.library.is_empty() and picker.save.disabled and picker.profile().is_empty(),"delete final faction")
	var empty := Picker.new()
	empty.path = picker.path
	main.add_child(empty)
	check(empty.library.is_empty(),"empty library survives reload")
	menu.id_pressed.emit(Picker.Action.RESTORE)
	picker.confirm.get_ok_button().pressed.emit()
	check(picker.roster().size() == 8 and picker.faction.text == "Generic","restore deleted Generic")
	check(Game.state.units.size() == count and original.name == NAMES[7] and copy.mass == 29.25,"deployed units unaffected")
	var legacy := Picker.new()
	legacy.path = picker.path + ".new"
	legacy.legacy_path = picker.path + ".old"
	var file := FileAccess.open(legacy.legacy_path,FileAccess.WRITE)
	file.store_var({"East":{"Guard":request},"Generic":{"Extra":request}})
	file.close()
	main.add_child(legacy)
	check(legacy.library.East.has("Guard") and legacy.roster().size() == 9,"import previous custom library")
	check(legacy.library.has("Salt League") and legacy.library.has("Thorn March"),"legacy armies")
	var revision_one := Picker.new()
	revision_one.path = picker.path + ".rev1"
	file = FileAccess.open(revision_one.path,FileAccess.WRITE)
	file.store_var({"Salt League":{"Guard":request}})
	file.store_8(1)
	file.close()
	main.add_child(revision_one)
	check(revision_one.library.size()==4 and not revision_one.library.has("Thorn March") and revision_one.library["Salt League"].keys()==["Guard"],"preserve prior edits and deletions")
	check(revision_one.library.has("Town Militias (1300s)") and revision_one.library.has("Swiss Cantons (1470s)") and revision_one.library.has("Burgundy (1470s)"),"upgrade from revision one")
	DirAccess.remove_absolute(revision_one.path)
	var upgraded := Picker.new()
	upgraded.path = picker.path
	file = FileAccess.open(picker.path,FileAccess.WRITE)
	file.store_var({"East":{"Guard":request}})
	file.close()
	main.add_child(upgraded)
	check(upgraded.library.size() == 6 and upgraded.library.has("East") and not upgraded.library.has("Generic"),"upgrade V2 without restoring deleted Generic")
	main.unit_picker = upgraded
	var sizes := {"Salt League":5,"Thorn March":5,"Town Militias (1300s)":4,"Swiss Cantons (1470s)":4,"Burgundy (1470s)":5}
	for group in sizes:
		var team := "red" if group == "Salt League" else "blue"
		var prior := Server._state_for(team).duplicate(true)
		upgraded.refresh_factions(group)
		check(upgraded.faction.text == group and upgraded.unit.item_count == sizes[group]+1,group)
		for i in range(1,sizes[group]+1):
			upgraded.unit.select(i)
			if group not in ["Salt League","Thorn March"]:
				upgraded.unit.item_selected.emit(i)
				check(not upgraded.draft.is_empty(),"template "+upgraded.unit.text)
			var sheet := upgraded.profile()
			var army_count: int = Game.state.units.size()
			main._add_unit(team)
			await tree.process_frame
			var added: Dictionary = Game.state.units[main.board.sel_unit]
			check(Game.state.units.size() == army_count+1 and added.name == sheet.name and added.cohesion == sheet.cohesion and added.move == sheet.move,sheet.name)
			if group not in ["Salt League","Thorn March"]:
				var preset: Dictionary = upgraded.roster()[sheet.name]
				for stat in preset:
					check(added.get(stat)==preset[stat],sheet.name+" "+stat)
		var changes := Server.Sync.changes(prior,Server._state_for(team))
		var received := Server.Sync.patched(prior,Server.Sync.decode(Server.Sync.encode(var_to_bytes(changes))))
		var replicated := {}
		for u in received.units.values():
			if u.team == team: replicated[u.name] = u.cohesion
		for label in upgraded.roster():
			check(replicated.get(label) == upgraded.roster()[label].cohesion,"player delta " + label)
	upgraded.library["Salt League"]["Quay Spears"].cohesion = 7
	upgraded.pending = {"action":Picker.Action.REMOVE_FACTION,"group":"Thorn March","label":""}
	upgraded.store_pending()
	upgraded.pending = {"action":Picker.Action.REMOVE_FACTION,"group":"Burgundy (1470s)","label":""}
	upgraded.store_pending()
	var reload_armies := Picker.new()
	reload_armies.path = picker.path
	main.add_child(reload_armies)
	check(not reload_armies.library.has("Thorn March"),"army deletion persists")
	check(not reload_armies.library.has("Burgundy (1470s)"),"medieval deletion persists")
	reload_armies.request_action(Picker.Action.RESTORE_ARMIES)
	reload_armies.confirm.get_ok_button().pressed.emit()
	check(reload_armies.library.get("Burgundy (1470s)",{}).size()==5,"restore Burgundy")
	check(reload_armies.library.has("Thorn March") and reload_armies.library["Salt League"]["Quay Spears"].cohesion == 7,"restore preserves edits")
	main.unit_picker = picker
	DirAccess.remove_absolute(legacy.legacy_path)
	DirAccess.remove_absolute(picker.path)
	tree.quit(int(failed))
