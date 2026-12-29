extends PanelContainer

# The Game Master's ruling on a wedge driving into a block: what each side
# takes for it, and whether the wedge gets through. Shown mid-movement, with
# the animation held where it is until the ruling is made.

const Defs = preload("res://scripts/defs.gd")
const UnitPreview = preload("res://scripts/ui/unit_preview.gd")


var _title: Label
var _facts: Label
var _prev := {}
var _info := {}
var _org := {}
var _mor := {}
var _through: CheckBox
var _buttons: HBoxContainer
var _waiting: Label
var _key := ""
var _loading := false


func _ready() -> void:
	custom_minimum_size = Vector2(780, 0)
	var mc := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		mc.add_theme_constant_override("margin_" + side, 12)
	add_child(mc)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	mc.add_child(vb)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 18)
	_title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
	vb.add_child(_title)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	vb.add_child(hb)
	_add_side(hb, "a")
	var vs := Label.new()
	vs.text = "into"
	vs.add_theme_font_size_override("font_size", 20)
	hb.add_child(vs)
	_add_side(hb, "b")

	_facts = Label.new()
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_facts)

	vb.add_child(HSeparator.new())
	for key: String in ["a", "b"]:
		var row := HBoxContainer.new()
		vb.add_child(row)
		var name_l := Label.new()
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.clip_text = true
		row.add_child(name_l)
		var ol := Label.new()
		ol.text = "Org"
		row.add_child(ol)
		var org := _spin(key)
		row.add_child(org)
		var ml := Label.new()
		ml.text = "Morale"
		row.add_child(ml)
		var mor := _spin(key)
		row.add_child(mor)
		_org[key] = org
		_mor[key] = mor
		_info[key]["row"] = name_l

	_through = CheckBox.new()
	_through.text = "The wedge breaks through and carries on"
	_through.button_pressed = true
	vb.add_child(_through)

	_buttons = HBoxContainer.new()
	_buttons.alignment = BoxContainer.ALIGNMENT_END
	vb.add_child(_buttons)
	var skip := Button.new()
	skip.text = "No damage"
	skip.pressed.connect(func() -> void: _apply(true))
	_buttons.add_child(skip)
	var apply := Button.new()
	apply.text = "Apply and carry on"
	apply.pressed.connect(func() -> void: _apply(false))
	_buttons.add_child(apply)

	_waiting = Label.new()
	_waiting.text = "The Game Master is ruling on the breakthrough."
	_waiting.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	vb.add_child(_waiting)


func _add_side(parent: HBoxContainer, key: String) -> void:
	var p := UnitPreview.new()
	parent.add_child(p)
	_prev[key] = p
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(v)
	var l := Label.new()
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(l)
	_info[key] = {"label": l}


func _spin(key: String) -> SpinBox:
	var sb := SpinBox.new()
	sb.max_value = 9999
	sb.step = 0.1
	sb.allow_greater = true
	sb.custom_minimum_size.x = 84
	sb.custom_arrow_step = 1.0
	return sb


static func _num(v: float) -> String:
	return Defs.fmt_num(v)


func _ask() -> Dictionary:
	var st: Dictionary = Game.state
	if st.get("phase", "") != "breakthrough":
		return {}
	var a: Dictionary = st.get("ask", {})
	if a.is_empty() or not st["units"].has(a.get("a")) or not st["units"].has(a.get("b")):
		return {}
	return a


func refresh() -> void:
	var ask := _ask()
	if ask.is_empty():
		visible = false
		_key = ""
		return
	visible = true
	var st: Dictionary = Game.state
	var gm := Game.is_gm()
	var a: Dictionary = st["units"][ask["a"]]
	var b: Dictionary = st["units"][ask["b"]]
	var cost := float(ask.get("cost", 0.0))

	_title.text = "Breakthrough"
	for key: String in ["a", "b"]:
		var u: Dictionary = a if key == "a" else b
		_prev[key].set_unit(u)
		var weight := float(ask["%s_weight" % key])
		_info[key]["label"].text = "%s\n%s\nOrg %s/%s   Morale %s/%s   Stamina %s/%s\nDensity %s   weight %s" % [
			u["name"], Defs.unit_class(u).capitalize(),
			_num(float(u["org"])), _num(float(u["org_max"])), _num(float(u["morale"])), _num(float(u["morale_max"])),
			_num(float(u["stamina"])), _num(float(u["stamina_max"])),
			_num(float(u.get("density", 0.0))), _num(weight)]
		_info[key]["row"].text = "%s deals" % u["name"]

	var lines: Array = []
	if ask.get("doubled", false):
		lines.append("%s faces the charge with at least half its movement left. Its total weight doubles." % b["name"])
	if cost > 0.0:
		lines.append("%s weighs %s against %s's %s, so breaking through will cost it %s MU." % [
			a["name"], _num(float(ask["a_weight"])), b["name"], _num(float(ask["b_weight"])), _num(cost)])
	else:
		lines.append("%s weighs %s against %s's %s, so breaking through costs it nothing." % [
			a["name"], _num(float(ask["a_weight"])), b["name"], _num(float(ask["b_weight"]))])
	if bool(a.get("heavy", false)) and not bool(b.get("heavy", false)):
		lines.append("%s is heavy against light, so its density counts double." % a["name"])
	elif bool(b.get("heavy", false)) and not bool(a.get("heavy", false)):
		lines.append("%s is heavy against light, so its density counts double." % b["name"])
	lines.append("Rule what each side takes for it, and whether the wedge gets through. Held up, it stays where it stands and fights.")
	_facts.text = "\n".join(lines)

	_buttons.visible = gm
	_waiting.visible = not gm
	_through.disabled = not gm

	# Only reset the Game Master's choices when a different breakthrough comes up.
	var key_now := str(ask["ruling_id"])
	if key_now != _key:
		_key = key_now
		_loading = true
		for key: String in ["a", "b"]:
			_org[key].value = 0.0
			_mor[key].value = 0.0
		_through.button_pressed = true
		_loading = false


func _apply(skip: bool) -> void:
	var ask := _ask()
	if ask.is_empty():
		return
	var d := {"through": _through.button_pressed, "skip": skip}
	for key: String in ["a", "b"]:
		_org[key].apply()
		_mor[key].apply()
		d[key + "_org"] = _org[key].value if not skip else 0.0
		d[key + "_mor"] = _mor[key].value if not skip else 0.0
	Game.apply_breakthrough(d)
