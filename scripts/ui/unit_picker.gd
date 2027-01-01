extends VBoxContainer

const Generic = preload("res://scripts/core/generic_units.gd")
const Armies = preload("res://scripts/core/playtest_armies.gd")
const Profile = preload("res://scripts/core/unit_profile.gd")
const DEFAULT_PATH := "user://dot_move_units_v2.dat"
const LEGACY_PATH := "user://dot_move_units_v1.dat"
const ARMY_REVISION := 2
signal template_selected
signal unit_list_changed
var draft := {}
enum Action { OVERWRITE, REMOVE_UNIT, REMOVE_FACTION, RESTORE, RESTORE_ARMIES }

var path := ProjectSettings.globalize_path(DEFAULT_PATH)
var legacy_path := ProjectSettings.globalize_path(LEGACY_PATH)
var library := {"Generic": Generic.roster()}
var manage := MenuButton.new()
var confirm := ConfirmationDialog.new()
var faction := OptionButton.new()
var unit := OptionButton.new()
var save := Button.new()
var create := Button.new()
var prompt := ConfirmationDialog.new()
var entry := LineEdit.new()
var replace := ConfirmationDialog.new()
var notice := AcceptDialog.new()
var source := -1
var saving_unit := false
var pending := {}
var writable := true


func _ready() -> void:
	var choices := HBoxContainer.new()
	add_child(choices)
	for menu: OptionButton in [faction, unit]:
		menu.fit_to_longest_item = false
		menu.clip_text = true
		menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choices.add_child(menu)
	unit.size_flags_stretch_ratio = 1.8
	faction.tooltip_text = "Faction"
	unit.tooltip_text = "Choose a unit, then use Add for the desired side."
	unit.allow_reselect = true
	unit.item_selected.connect(choose_template)
	faction.item_selected.connect(func(_index): refresh_units())
	var actions := HBoxContainer.new()
	add_child(actions)
	create.text = "New faction"
	save.text = "Save as..."
	manage.text = "Manage"
	var menu := manage.get_popup()
	menu.add_item("Replace unit...", Action.OVERWRITE)
	menu.add_item("Delete unit...", Action.REMOVE_UNIT)
	menu.add_item("Delete faction...", Action.REMOVE_FACTION)
	menu.add_separator()
	menu.add_item("Restore missing playtest units...", Action.RESTORE)
	menu.add_item("Restore playtest armies...", Action.RESTORE_ARMIES)
	menu.about_to_popup.connect(update_menu)
	menu.id_pressed.connect(request_action)
	for button: Button in [create, save, manage]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_child(button)
	create.pressed.connect(open_prompt.bind(false))
	save.pressed.connect(open_prompt.bind(true))
	add_child(prompt)
	add_child(replace)
	add_child(notice)
	add_child(confirm)
	confirm.confirmed.connect(store_pending)
	for dialog: AcceptDialog in [confirm, replace]:
		dialog.dialog_autowrap = true
		dialog.min_size = Vector2i(400,160)
	entry.max_length = 80
	entry.custom_minimum_size.x = 310
	prompt.add_child(entry)
	prompt.confirmed.connect(submit)
	replace.get_ok_button().text = "Replace"
	replace.confirmed.connect(store_pending)
	# V1 stored only additions. V2 stores complete rosters so deleted
	# defaults stay deleted, even when the last faction is removed.
	var load_path := path if FileAccess.file_exists(path) else legacy_path
	var installed_revision := 0
	if FileAccess.file_exists(load_path):
		var file := FileAccess.open(load_path, FileAccess.READ)
		var data: Variant = file.get_var(false) if file else null
		if valid_library(data):
			if load_path == legacy_path:
				for group in data:
					if not library.has(group): library[group] = {}
					library[group].merge(data[group])
			else:
				library = data
				# Older V2 files end after the dictionary. A trailing version
				# records that the player has already received these armies.
				if file.get_position() < file.get_length(): installed_revision = file.get_8()
		else:
			writable = false
			show_error.call_deferred("Could not read the unit library. Saving is disabled to protect the file.")
	# V2 stored full copies of the old stock sheets. Fill only missing
	# ratings, preserving custom values, including zero, and deletions.
	var defaults := Armies.rosters()
	defaults.Generic = Generic.roster()
	for group in defaults:
		for label in library.get(group,{}):
			if not defaults[group].has(label): continue
			for stat in ["brace","anti_cavalry","base_engagement"]:
				if not library[group][label].has(stat):
					library[group][label][stat] = defaults[group][label][stat]
	repair_crossbows()
	if installed_revision < ARMY_REVISION:
		Armies.add_missing(library, false, installed_revision)
	refresh_factions()


func valid_library(data: Variant) -> bool:
	if not data is Dictionary: return false
	for group in data:
		if not group is String or not data[group] is Dictionary: return false
		for label in data[group]:
			if not label is String or not data[group][label] is Dictionary: return false
	return true


func refresh_factions(group := "Generic", label := "") -> void:
	faction.clear()
	faction.disabled = library.is_empty()
	if library.is_empty():
		faction.add_item("No factions")
	for key in library:
		faction.add_item(key)
	for i in faction.item_count:
		if faction.get_item_text(i) == group: faction.select(i)
	refresh_units(label)


func roster() -> Dictionary:
	return library.get(faction.text,{})


func refresh_units(label := "") -> void:
	faction.tooltip_text = "Faction: " + faction.text
	unit.tooltip_text = "Choose a unit, then use Add for the desired side."
	unit.disabled = library.is_empty()
	draft = {}
	unit.clear()
	unit.add_item("Blank unit")
	unit.select(0)
	for key in roster():
		unit.add_item(key)
		if key == label: unit.select(unit.item_count - 1)
	unit_list_changed.emit()
	update_buttons()


func repair_crossbows() -> void:
	# Older single-rank sheets could record less than the legal block depth.
	var sheet: Dictionary = library.get("Generic", {}).get("Levy Crossbowmen", {})
	if sheet.get("d") is float and sheet.d > 0 and sheet.d < 0.2:
		sheet.d = 0.2


func choose_template(index: int) -> void:
	if index <= 0:
		draft = {}
	else:
		var block := Profile.Defs.new_unit(-1, "red", Vector2.ZERO)
		block.merge(Profile.Soldiers.DEFAULTS)
		if not Profile.apply(block, roster()[unit.text]):
			draft = {}
			show_error("Cannot load the saved stats for " + unit.text)
			return
		draft = block
	template_selected.emit()


func save_source() -> Dictionary:
	return Game.state.units.get(source, draft)


func profile() -> Dictionary:
	if not draft.is_empty():
		return Profile.capture(draft, draft.name)
	return {} if unit.selected <= 0 else roster()[unit.text].duplicate(true)


func set_source(uid: int, editing: bool) -> void:
	source = uid
	create.disabled = not writable or not editing
	manage.disabled = create.disabled
	update_buttons()


func update_buttons() -> void:
	save.disabled = create.disabled or (source < 0 and draft.is_empty()) or library.is_empty()
	save.tooltip_text = "Select a block and a faction to save a unit." if save.disabled else "Save a fresh copy in " + faction.text


func update_menu() -> void:
	var menu := manage.get_popup()
	var has_unit := unit.selected > 0
	menu.set_item_disabled(menu.get_item_index(Action.OVERWRITE), not has_unit or save.disabled)
	menu.set_item_disabled(menu.get_item_index(Action.REMOVE_UNIT), not has_unit)
	menu.set_item_disabled(menu.get_item_index(Action.REMOVE_FACTION), library.is_empty())
	menu.set_item_disabled(menu.get_item_index(Action.RESTORE), missing_defaults().is_empty())


func missing_defaults() -> Dictionary:
	var missing := Generic.roster()
	for label in library.get("Generic",{}):
		missing.erase(label)
	return missing


func request_action(action: int) -> void:
	if manage.disabled: return
	var group := faction.text
	var label := unit.text
	pending = {"group":group,"label":"","action":action}
	confirm.get_ok_button().text = "Delete"
	match action:
		Action.OVERWRITE:
			if unit.selected <= 0 or save_source().is_empty(): return
			save_sheet(label)
			return
		Action.REMOVE_UNIT:
			if unit.selected <= 0: return
			pending.label = label
			confirm.title = "Delete saved unit"
			confirm.dialog_text = "Delete %s from %s? Deployed units will stay on the board." % [label,group]
		Action.REMOVE_FACTION:
			if not library.has(group): return
			confirm.title = "Delete faction"
			confirm.dialog_text = "Delete %s and all its saved units (%d)? Deployed units will stay on the board." % [group,roster().size()]
		Action.RESTORE:
			pending.group = "Generic"
			confirm.title = "Restore playtest units"
			confirm.get_ok_button().text = "Restore"
			confirm.dialog_text = "Restore %d missing units in Generic? Existing units will be kept." % missing_defaults().size()
		Action.RESTORE_ARMIES:
			confirm.title = "Restore playtest armies"
			confirm.get_ok_button().text = "Restore"
			confirm.dialog_text = "Restore missing factions and units in all playtest armies? Existing units will be kept."
		_:
			return
	confirm.popup_centered()


func open_prompt(for_unit: bool) -> void:
	saving_unit = for_unit
	prompt.title = "Save unit in " + faction.text if for_unit else "New faction"
	prompt.get_ok_button().text = "Save" if for_unit else "Create"
	entry.placeholder_text = "Unit name" if for_unit else "Faction name"
	entry.text = save_source().name if for_unit else ""
	prompt.popup_centered()
	entry.grab_focus()
	entry.select_all()


func submit() -> void:
	var label := entry.text.strip_edges()
	if label.is_empty() or (saving_unit and label.to_lower() == "blank unit"):
		show_error("Enter a distinct name.")
		return
	if not saving_unit:
		if label.nocasecmp_to("Generic") == 0: label = "Generic"
		for key in library:
			if key.nocasecmp_to(label) == 0:
				show_error("That faction already exists.")
				return
		pending = {"group":label,"label":""}
		store_pending()
	else:
		save_sheet(label)


func save_sheet(label: String) -> void:
	if save_source().is_empty() or not library.has(faction.text): return
	var block: Dictionary = save_source()
	pending = {"group":faction.text,"label":label,"sheet":Profile.capture(block,label)}
	if roster().has(label):
		replace.dialog_text = "Replace %s in %s with the current stats (%s)? The saved name will stay the same." % [label,faction.text,block.name]
		replace.popup_centered()
	else:
		store_pending()


func store_pending() -> void:
	if not writable or not Game.is_gm() or Game.state.phase != "plot": return
	var updated := library.duplicate(true)
	var group: String = pending.group
	var label: String = pending.label
	match pending.get("action",-1):
		Action.REMOVE_UNIT:
			updated[group].erase(label)
			label = ""
		Action.REMOVE_FACTION:
			updated.erase(group)
			group = "Generic"
		Action.RESTORE:
			if not updated.has(group): updated[group] = {}
			updated[group].merge(missing_defaults())
		Action.RESTORE_ARMIES:
			Armies.add_missing(updated, true)
			if not updated.has(group): group = updated.keys()[0]
		_:
			if not updated.has(group): updated[group] = {}
			if label != "": updated[group][label] = pending.sheet
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file:
		file.store_var(updated)
		file.store_8(ARMY_REVISION)
		file.flush()
		var error := file.get_error()
		file.close()
		if error == OK and DirAccess.rename_absolute(temp,path) == OK:
			var keep_template := source < 0 and not draft.is_empty() and pending.has("sheet")
			library = updated
			refresh_factions(group, label)
			if keep_template: choose_template(unit.selected)
			return
	show_error("Could not save the unit library to " + path)


func show_error(message: String) -> void:
	notice.dialog_text = message
	notice.popup_centered()
