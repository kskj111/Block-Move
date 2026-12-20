extends PanelContainer

# Game Master's review of the turn's missile fire. Each line can be
# adjusted before it is applied.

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
	title.text = "Missile fire"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
	vb.add_child(title)

	var sc := ScrollContainer.new()
	sc.custom_minimum_size.y = 220
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(sc)
	_grid = GridContainer.new()
	_grid.columns = 7
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 12)
	sc.add_child(_grid)

	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_END
	vb.add_child(hb)
	var apply := Button.new()
	apply.text = "Apply and continue"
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
	sb.custom_minimum_size.x = 84
	sb.custom_arrow_step = 1.0
	sb.value = v
	_grid.add_child(sb)
	return sb


static func _num(v: float) -> String:
	if absf(v - roundf(v)) < 0.005:
		return str(int(roundf(v)))
	return "%.1f" % v


func refresh() -> void:
	var st: Dictionary = Game.state
	if not Game.is_gm() or st["phase"] != "missile":
		visible = false
		_key = ""
		return
	visible = true
	var key_now := str(int(st["turn"]))
	if key_now == _key:
		return
	_key = key_now
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	_spins = []
	_cell("Shooter", true)
	_cell("Target", true)
	_cell("Range")
	_cell("Org")
	_cell("Morale")
	_cell("Ammo")
	_cell("Stamina")
	var units: Dictionary = st["units"]
	for row: Dictionary in st["missile_report"]:
		_cell(units[row["s"]]["name"], true)
		_cell(units[row["t"]]["name"], true)
		var band: String = row["band"]
		if int(row["split"]) > 1:
			band += " (split %d ways)" % int(row["split"])
		if row.get("armoured", false):
			band += ", vs armour"
		var cav: Vector2 = row.get("cav", Vector2.ZERO)
		if cav.x != 0.0 or cav.y != 0.0:
			band += ", vs cavalry %+d/%+d" % [int(cav.x), int(cav.y)]
		if float(row.get("reach", 0.0)) > 0.0:
			band += ", high ground +%d MU" % int(row["reach"])
		if float(row.get("up", 0.0)) > 0.0:
			band += ", firing up -%d MU" % int(row["up"])
		if float(row.get("adv", 0.0)) != 0.0:
			band += ", ground %+d" % int(row["adv"])
		_cell(band)
		_spins.append([row, _spin(float(row["org"])), _spin(float(row["mor"]))])
		_cell("%s / %s" % [_num(float(units[row["s"]].get("ammo", 0.0))), _num(float(units[row["s"]].get("ammo_max", 0.0)))])
		_cell("%d/%d" % [int(units[row["t"]]["stamina"]), int(units[row["t"]]["stamina_max"])])


func _on_apply() -> void:
	var rows: Array = []
	for entry: Array in _spins:
		var row: Dictionary = entry[0]
		var org: SpinBox = entry[1]
		var mor: SpinBox = entry[2]
		org.apply()
		mor.apply()
		rows.append({"s": row["s"], "t": row["t"], "band": row["band"], "org": org.value, "mor": mor.value})
	Game.apply_missile(rows)
