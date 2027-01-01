extends PanelContainer

# Game Master's review of the turn's missile fire. Each line can be
# adjusted before it is applied.

const Defs = preload("res://scripts/defs.gd")

var _grid: GridContainer
var _spins: Array = []
var _report: Array = []
var _title: Label
var _volley := -1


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
	_title = title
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
	var note := Label.new()
	note.text = "Damage and ammo apply after all shooting is reviewed."
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(note)
	var back := Button.new()
	back.text = "Back"
	back.pressed.connect(_close)
	hb.add_child(back)
	var apply := Button.new()
	apply.text = "Confirm shooting"
	apply.pressed.connect(_on_apply)
	hb.add_child(apply)


func _cell(text: String, expand: bool = false) -> void:
	var l := Label.new()
	l.text = text
	if expand:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
	_grid.add_child(l)


func _spin(v: float, precise := false) -> SpinBox:
	var sb := SpinBox.new()
	sb.max_value = 9999
	sb.step = 0.001 if precise else 0.1
	sb.allow_greater = true
	sb.custom_minimum_size.x = 84
	sb.custom_arrow_step = 1.0
	sb.value = v
	_grid.add_child(sb)
	return sb


static func _num(v: float) -> String:
	return Defs.fmt_num(v)


func _close() -> void:
	visible = false
	_report.clear()


func refresh() -> void:
	if not visible:
		return
	var st: Dictionary = Game.state
	if not Game.is_gm() or st["phase"] != "missile" or _volley != st.get("volley_id", -1) or _report != st["missile_report"]:
		_close()


func review(ids: Array) -> void:
	var st: Dictionary = Game.state
	if not Game.is_gm() or st["phase"] != "missile" or ids.is_empty():
		return
	_report = st["missile_report"].duplicate(true)
	_volley = st.get("volley_id", -1)
	visible = true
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
	var targets := {}
	for row: Dictionary in _report:
		if row["s"] not in ids or not units.has(row["s"]) or not units.has(row["t"]):
			continue
		targets[row["t"]] = true
		_cell(units[row["s"]]["name"], true)
		_cell(units[row["t"]]["name"], true)
		var band: String = row.get("band", "")
		if int(row.get("split", 1)) > 1:
			band += " (split %d ways)" % int(row["split"])
		if row.get("armoured", false):
			band += ", vs armour"
			if row.has("armour"):
				var armour: Vector2 = row.armour
				band += " %s/%s" % [
					("+" if armour.x > 0.0 else "") + _num(armour.x),
					("+" if armour.y > 0.0 else "") + _num(armour.y)]
		var cav: Vector2 = row.get("cav", Vector2.ZERO)
		if cav.x != 0.0 or cav.y != 0.0:
			band += ", vs cavalry %s/%s" % [
				("+" if cav.x > 0.0 else "") + _num(cav.x),
				("+" if cav.y > 0.0 else "") + _num(cav.y)]
		if float(row.get("reach", 0.0)) > 0.0:
			band += ", high ground +%s MU" % _num(float(row["reach"]))
		if float(row.get("up", 0.0)) > 0.0:
			band += ", firing up -%s MU" % _num(float(row["up"]))
		if float(row.get("adv", 0.0)) != 0.0:
			band += ", ground %s%s (org)" % ["+" if float(row["adv"]) > 0.0 else "", _num(float(row["adv"]))]
		var ranked := row.has("shooters")
		if ranked:
			var counts: Dictionary = row.shooters
			band += "\n%d full · %d half · %d idle" % [counts.full,counts.half,counts.total-counts.full-counts.half]
			band += "\n%s%% damage" % snappedf(counts.scale*100,0.1)
			if counts.get("strength",1.0)<1.0:
				band += "\nIncludes -%d%% from losses" % roundi(100*(1.0-counts.strength))
		if row.has("density_resistance"):
			band += "\nDensity reduces damage by %d%%" % roundi(row.density_resistance*100)
		if row.has("shot_time"):
			band += "\n%.2f MU at %.2f s" % [row.distance_mu,row.shot_time]
		_cell(band)
		var org := _spin(float(row["org"]),ranked)
		var mor := _spin(float(row["mor"]),ranked)
		_spins.append([row,org,mor,org.value,mor.value])
		_cell("%s / %s" % [_num(float(units[row["s"]].get("ammo", 0.0))), _num(float(units[row["s"]].get("ammo_max", 0.0)))])
		_cell("%s/%s" % [_num(float(units[row["t"]]["stamina"])), _num(float(units[row["t"]]["stamina_max"]))])
	_title.text = "Review shooting  |  Units %d of %d  |  Targets %d  |  Shots %d" % [
		ids.size(), Game.pending_shooters().size(), targets.size(), _spins.size()]


func _on_apply() -> void:
	if not visible:
		return
	var rows: Array = []
	for entry: Array in _spins:
		var row: Dictionary = entry[0]
		var org: SpinBox = entry[1]
		var mor: SpinBox = entry[2]
		org.apply()
		mor.apply()
		# Confirming unchanged preserves exact fractions such as one third.
		var exact := row.has("shooters")
		rows.append({"s": row["s"], "t": row["t"],
			"org": row.org if exact and org.value==entry[3] else org.value,
			"mor": row.mor if exact and mor.value==entry[4] else mor.value})
	Game.apply_missile(rows)
