extends VBoxContainer

const Generic = preload("res://scripts/core/generic_units.gd")
const Profile = preload("res://scripts/core/unit_profile.gd")
const DEFAULT_PATH := "user://dot_move_units_v1.dat"

var path := ProjectSettings.globalize_path(DEFAULT_PATH)
var custom := {}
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
	unit.item_selected.connect(func(_index): unit.tooltip_text = unit.text + ". Choose Add for the desired side.")
	faction.item_selected.connect(func(_index): refresh_units())
	var actions := HBoxContainer.new()
	add_child(actions)
	create.text = "New faction"
	save.text = "Save selected unit"
	for button: Button in [create, save]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_child(button)
	create.pressed.connect(open_prompt.bind(false))
	save.pressed.connect(open_prompt.bind(true))
	add_child(prompt)
	add_child(replace)
	add_child(notice)
	entry.max_length = 80
	entry.custom_minimum_size.x = 310
	prompt.add_child(entry)
	prompt.confirmed.connect(submit)
	replace.get_ok_button().text = "Replace"
	replace.confirmed.connect(store_pending)
	if FileAccess.file_exists(path):
		var file := FileAccess.open(path, FileAccess.READ)
		var data: Variant = file.get_var(false) if file else null
		if valid_library(data):
			custom = data
		else:
			writable = false
			show_error.call_deferred("Could not read the unit library. Saving is disabled to protect the file.")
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
	faction.add_item("Generic")
	for key in custom:
		if key != "Generic": faction.add_item(key)
	for i in faction.item_count:
		if faction.get_item_text(i) == group: faction.select(i)
	refresh_units(label)


func roster() -> Dictionary:
	var result := Generic.roster() if faction.text == "Generic" else {}
	result.merge(custom.get(faction.text,{}))
	return result


func refresh_units(label := "") -> void:
	faction.tooltip_text = "Faction: " + faction.text
	unit.tooltip_text = "Choose a unit, then use Add for the desired side."
	unit.clear()
	unit.add_item("Blank unit")
	unit.select(0)
	for key in roster():
		unit.add_item(key)
		if key == label: unit.select(unit.item_count - 1)


func profile() -> Dictionary:
	return {} if unit.selected <= 0 else roster()[unit.text].duplicate(true)


func set_source(uid: int, editing: bool) -> void:
	source = uid
	save.disabled = not writable or uid < 0
	create.disabled = not writable or not editing
	save.tooltip_text = "Select one block to save its sheet in this faction." if uid < 0 else "Save a fresh copy in " + faction.text


func open_prompt(for_unit: bool) -> void:
	saving_unit = for_unit
	prompt.title = "Save unit in " + faction.text if for_unit else "New faction"
	prompt.get_ok_button().text = "Save" if for_unit else "Create"
	entry.placeholder_text = "Unit name" if for_unit else "Faction name"
	entry.text = Game.state.units[source].name if for_unit else ""
	prompt.popup_centered()
	entry.grab_focus()
	entry.select_all()


func submit() -> void:
	var label := entry.text.strip_edges()
	if label.is_empty() or (saving_unit and label.to_lower() == "blank unit"):
		show_error("Enter a distinct name.")
		return
	if not saving_unit:
		for i in faction.item_count:
			if faction.get_item_text(i).nocasecmp_to(label) == 0:
				show_error("That faction already exists.")
				return
		pending = {"group":label,"label":"","sheet":{}}
	else:
		if not Game.state.units.has(source): return
		if faction.text == "Generic" and Generic.PROFILES.has(label):
			show_error("This playtest unit is built in. Choose another name or faction.")
			return
		pending = {"group":faction.text,"label":label,"sheet":Profile.capture(Game.state.units[source],label)}
		if roster().has(label):
			replace.dialog_text = "Replace %s in %s?" % [label,faction.text]
			replace.popup_centered()
			return
	store_pending()


func store_pending() -> void:
	if not writable or not Game.is_gm() or Game.state.phase != "plot": return
	var updated := custom.duplicate(true)
	if not updated.has(pending.group): updated[pending.group] = {}
	if pending.label != "": updated[pending.group][pending.label] = pending.sheet
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file:
		file.store_var(updated)
		file.flush()
		var error := file.get_error()
		file.close()
		if error == OK and DirAccess.rename_absolute(temp,path) == OK:
			custom = updated
			refresh_factions(pending.group, pending.label)
			return
	show_error("Could not save the unit library to " + path)


func show_error(message: String) -> void:
	notice.dialog_text = message
	notice.popup_centered()

