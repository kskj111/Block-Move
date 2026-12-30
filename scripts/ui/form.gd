extends VBoxContainer

# Builds an editing form from a list of field descriptions (see Defs.unit_fields)
# and reports each edit as (key, value).

signal changed(key: String, value: Variant)

var _ctl := {}
var _loading := false
var _command_rows := []


func setup(fields: Array) -> void:
	add_theme_constant_override("separation", 3)
	for f: Dictionary in fields:
		var first := get_child_count()
		var t: String = f["t"]
		match t:
			"header":
				add_child(HSeparator.new())
				var l := Label.new()
				l.text = f["label"]
				l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				l.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
				add_child(l)
			"str":
				var e := LineEdit.new()
				e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				e.text_changed.connect(func(s: String) -> void: _emit(f["k"], s))
				_row(f["label"], [e])
				_ctl[f["k"]] = e
			"num", "int":
				var sb := _spin(f)
				var is_int := t == "int"
				sb.value_changed.connect(func(v: float) -> void: _emit(f["k"], int(v) if is_int else v))
				_row(f["label"], [sb])
				_ctl[f["k"]] = sb
			"pair":
				var s1 := _spin(f)
				var s2 := _spin(f)
				s1.value_changed.connect(func(v: float) -> void: _emit(f["k"], v))
				s2.value_changed.connect(func(v: float) -> void: _emit(f["k2"], v))
				_row(f["label"], [s1, s2])
				_ctl[f["k"]] = s1
				_ctl[f["k2"]] = s2
			"bool":
				var cb := CheckBox.new()
				cb.text = f["label"]
				cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				cb.toggled.connect(func(on: bool) -> void: _emit(f["k"], on))
				add_child(cb)
				_ctl[f["k"]] = cb
			"enum":
				var ob := OptionButton.new()
				ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				ob.fit_to_longest_item = false
				for o: Array in f["opts"]:
					ob.add_item(o[1])
					ob.set_item_metadata(ob.item_count - 1, o[0])
				ob.item_selected.connect(func(i: int) -> void: _emit(f["k"], ob.get_item_metadata(i)))
				_row(f["label"], [ob])
				_ctl[f["k"]] = ob
			"flags":
				# A set of tick boxes: any number of the options can be on.
				var head := Label.new()
				head.text = f["label"]
				head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				add_child(head)
				var box := VBoxContainer.new()
				box.add_theme_constant_override("separation", 0)
				add_child(box)
				var boxes: Array = []
				for o: Array in f["opts"]:
					var cb := CheckBox.new()
					cb.text = o[1]
					cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					cb.toggled.connect(func(_on: bool) -> void: _emit_flags(f["k"], boxes))
					box.add_child(cb)
					boxes.append([o[0], cb])
				_ctl[f["k"]] = boxes
		if f.get("command_only",false):
			for index in range(first,get_child_count()):
				_command_rows.append(get_child(index))


func _emit_flags(key: String, boxes: Array) -> void:
	var on: Array = []
	for b: Array in boxes:
		if (b[1] as CheckBox).button_pressed:
			on.append(b[0])
	_emit(key, on)


func _spin(f: Dictionary) -> SpinBox:
	var sb := SpinBox.new()
	sb.min_value = f.get("min", 0.0)
	sb.max_value = f.get("max", 9999.0)
	if f["t"] == "int":
		sb.step = 1.0
	else:
		sb.step = 0.01
		sb.custom_arrow_step = f.get("step", 0.5)
	sb.allow_greater = not f.has("max")
	sb.custom_minimum_size.x = 84
	sb.select_all_on_focus = true
	return sb


func _row(label: String, controls: Array) -> void:
	var hb := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	hb.add_child(l)
	for c: Control in controls:
		hb.add_child(c)
	add_child(hb)


func _emit(key: String, value: Variant) -> void:
	if not _loading:
		changed.emit(key, value)


func set_data(d: Dictionary) -> void:
	_loading = true
	for row in _command_rows:
		row.visible = d.get("role")=="commander" or d.has("commander")
	if _ctl.has("soldiers"):
		for key in ["soldiers","rank_depth","formation"]:
			_ctl[key].get_parent().visible = d.get("role")!="commander"
	for k: String in _ctl:
		if not d.has(k):
			continue
		var c: Variant = _ctl[k]
		if c is Array:
			var want: Array = d[k] if d[k] is Array else []
			for b: Array in c:
				(b[1] as CheckBox).set_pressed_no_signal(b[0] in want)
		elif c is LineEdit:
			var le: LineEdit = c
			if le.text != str(d[k]):
				le.text = str(d[k])
		elif c is SpinBox:
			var sb: SpinBox = c
			if not is_equal_approx(sb.value, float(d[k])):
				sb.set_value_no_signal(float(d[k]))
		elif c is CheckBox:
			var cb: CheckBox = c
			cb.set_pressed_no_signal(bool(d[k]))
		elif c is OptionButton:
			var ob: OptionButton = c
			for i in ob.item_count:
				if ob.get_item_metadata(i) == d[k]:
					ob.select(i)
					break
	_loading = false


func set_template_mode(active: bool) -> void:
	for key in ["team","momentum","casualties","org","morale","stamina","ammo","surplus"]:
		if not _ctl.has(key): continue
		var control: Control = _ctl[key]
		if control is SpinBox: control.editable = not active
		elif control is OptionButton: control.disabled = active
