extends PanelContainer

# Game Master's review of which blocks catch their breath this turn:
# those that neither fought nor were shot at.

const Defs = preload("res://scripts/defs.gd")

var _grid: GridContainer
var _spins: Array = []
var _key := ""


func _ready() -> void:
	custom_minimum_size = Vector2(780, 0)
	var mc := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		mc.add_theme_constant_override("margin_" + side, 12)
	add_child(mc)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	mc.add_child(vb)

	var title := Label.new()
	title.text = "Recovery"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
	vb.add_child(title)

	var note := Label.new()
	note.text = "These blocks neither fought nor were shot at this turn. Change the amounts, or set them to 0 to deny a block its rest."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	vb.add_child(note)

	var sc := ScrollContainer.new()
	sc.custom_minimum_size.y = 200
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(sc)
	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 12)
	sc.add_child(_grid)

	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_END
	vb.add_child(hb)
	var apply := Button.new()
	apply.text = "Apply and start next turn"
	apply.pressed.connect(_on_apply)
	hb.add_child(apply)


func _cell(text: String, expand: bool = false) -> void:
	var l := Label.new()
	l.text = text
	if expand:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
	_grid.add_child(l)


func _spin(v: float) -> SpinBox:
	var sb := SpinBox.new()
	sb.max_value = 9999
	sb.step = 0.1
	sb.allow_greater = true
	sb.custom_arrow_step = 1.0
	sb.custom_minimum_size.x = 84
	sb.value = v
	_grid.add_child(sb)
	return sb


func _fmt(cur: float, mx: float) -> String:
	return "%s / %s" % [Defs.fmt_num(cur), Defs.fmt_num(mx)]


func refresh() -> void:
	var st: Dictionary = Game.state
	if not Game.is_gm() or st["phase"] != "recover":
		visible = false
		_key = ""
		return
	visible = true
	var key_now := "%d:%d" % [int(st["turn"]), st["recovery"].size()]
	if key_now == _key:
		return
	_key = key_now
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	_spins = []
	_cell("Block", true)
	_cell("Org / Morale now")
	_cell("Org regained")
	_cell("Morale regained")
	var units: Dictionary = st["units"]
	for row: Dictionary in st["recovery"]:
		if not units.has(row["id"]):
			continue
		var u: Dictionary = units[row["id"]]
		var name_text: String = u["name"]
		if Defs.is_routing(u):
			name_text += " (routing)"
		_cell(name_text, true)
		_cell("%s   %s" % [_fmt(u["org"], u["org_max"]), _fmt(u["morale"], u["morale_max"])])
		_spins.append([row["id"], _spin(float(row["org"])), _spin(float(row["mor"]))])


func _on_apply() -> void:
	var rows: Array = []
	for entry: Array in _spins:
		var org: SpinBox = entry[1]
		var mor: SpinBox = entry[2]
		org.apply()
		mor.apply()
		rows.append({"id": entry[0], "org": org.value, "mor": mor.value})
	Game.apply_recovery(rows)
