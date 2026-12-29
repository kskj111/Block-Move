extends Control
const Palette = preload("theme.gd")
signal committed(value: int)
var slider := HSlider.new()
var number := LineEdit.new()
var dragging := false
var limit := 10
var current := -1

func build(title: String, minimum: int):
	size = Vector2(204,52)
	var label := Label.new()
	label.text = title
	label.position = Vector2(0,2)
	add_child(label)
	number.alignment = HORIZONTAL_ALIGNMENT_CENTER
	number.expand_to_text_length = false
	number.add_theme_constant_override("minimum_character_width",1)
	number.max_length = 2
	number.custom_minimum_size.x = 34
	number.position = Vector2(139,0)
	number.select_all_on_focus = true
	number.placeholder_text = "–"
	number.text_submitted.connect(func(_s): number.release_focus())
	number.focus_exited.connect(_submit)
	add_child(number)
	number.size = Vector2(34,24)
	var scale_label := Label.new()
	scale_label.text = "/10"
	scale_label.position = Vector2(178,2)
	add_child(scale_label)
	slider.min_value = minimum
	slider.max_value = 10
	slider.step = 1
	slider.position = Vector2(0,25)
	slider.size = Vector2(204,26)
	slider.scrollable = false
	var blank := ImageTexture.create_from_image(Image.create(22,22,false,Image.FORMAT_RGBA8))
	for key in ["grabber","grabber_highlight","grabber_disabled"]:
		slider.add_theme_icon_override(key,blank)
	for key in ["slider","grabber_area","grabber_area_highlight"]:
		slider.add_theme_stylebox_override(key,StyleBoxEmpty.new())
	add_child(slider)
	slider.draw.connect(_draw_track)
	slider.drag_started.connect(func(): dragging = true)
	slider.drag_ended.connect(func(changed):
		dragging = false
		if changed or current<0: committed.emit(mini(limit,int(slider.value))))
	slider.value_changed.connect(func(v):
		if v>limit: slider.set_value_no_signal(limit)
		number.text = str(int(slider.value))
		slider.queue_redraw()
		if not dragging: committed.emit(int(slider.value)))

func _draw_track():
	var p := Vector2(11+(slider.size.x-22)*slider.ratio,13)
	slider.draw_line(Vector2(0,13),Vector2(204,13),Palette.RULE,2)
	if current<0 and not dragging: return
	slider.draw_line(Vector2(0,13),p,Palette.GOLD,1.5)
	for sign_y in [-1,1]:
		var d := Vector2(1,sign_y)
		slider.draw_polyline(PackedVector2Array([p+Vector2(-11,3)*d,p+Vector2(-9,2)*d,p+Vector2(0,10)*d,p+Vector2(9,2)*d,p+Vector2(11,3)*d]),Palette.GOLD,1.8,true)
		slider.draw_polyline(PackedVector2Array([p+Vector2(-6,2)*d,p+Vector2(0,7)*d,p+Vector2(6,2)*d]),Palette.BRASS,1.2,true)

func _submit():
	if number.editable and number.text.is_valid_int():
		var v := clampi(number.text.to_int(),int(slider.min_value),limit)
		if v!=current: committed.emit(v)
	number.text = str(current) if current>=0 else ""

func sync(value: int, cap: int, enabled: bool):
	limit = cap
	current = value
	slider.editable = enabled
	number.editable = enabled
	modulate.a = 1.0 if enabled else 0.55
	slider.tooltip_text = "Organization limit: %d/10" % cap
	if not dragging:
		slider.set_value_no_signal(value if value>=0 else 5)
		slider.queue_redraw()
		if not number.has_focus(): number.text = str(value) if value>=0 else ""
