extends Control
# A viewport-sized input shield keeps the smoke translucent without allowing
# clicks or hotkeys through to the board while a command is being chosen.
const Palette = preload("theme.gd")
const BLEED := Vector2(110,102)
signal id_pressed(id: int)

var wash := ColorRect.new()
var brush := Palette.ink_material()
var entries: Array[Dictionary] = []
var item_count: int:
	get: return entries.size()
var area := Rect2()
var row_height := 42
var active := -1
var anchor := Vector2.ZERO
var building := false

func _ready():
	hide()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	focus_mode = FOCUS_ALL
	mouse_force_pass_scroll_events = false
	wash.mouse_filter = MOUSE_FILTER_IGNORE
	wash.show_behind_parent = true
	wash.material = brush
	add_child(wash)
	resized.connect(func():
		if visible: _arrange())

func clear():
	hide()
	entries.clear()

func add_item(title: String, id: int):
	entries.append({"title":title,"id":id,"disabled":false,"tip":""})

func get_item_text(index: int) -> String:
	return entries[index].title

func set_item_disabled(index: int, disabled: bool):
	entries[index].disabled = disabled

func is_item_disabled(index: int) -> bool:
	return entries[index].disabled

func set_item_tooltip(index: int, tip: String):
	entries[index].tip = tip

func _get_tooltip(at: Vector2) -> String:
	var i := _index(at)
	return entries[i].tip if i>=0 else ""

func open_at(at: Vector2, roof := false):
	if entries.is_empty(): return
	anchor = at
	building = roof
	active = -1
	show()
	_arrange()
	grab_focus()
	_next(1)

func _arrange():
	var font := get_theme_default_font()
	var width := 242.0
	row_height = 60 if building and item_count>1 else 42
	for entry in entries:
		var title: String = entry.title.get_slice(" (",0)
		width = maxf(width,font.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,20).x+66)
	area.size = Vector2(minf(width,maxf(1,size.x-36)),row_height*item_count)
	# Grow to the left near the right edge, keeping the first row by the pointer.
	var gap := 76 if building else 64
	var x := anchor.x+gap if anchor.x+width+gap+40<size.x else anchor.x-area.size.x-gap
	var margin := Vector2(24,28).min(((size-area.size)*0.5).max(Vector2.ZERO))
	area.position = Vector2(x,anchor.y-row_height*0.5).clamp(margin,size-area.size-margin).round()
	wash.size = area.size+BLEED*2
	wash.position = area.position-BLEED
	brush.set_shader_parameter("extent",wash.size)
	brush.set_shader_parameter("content",area.size)
	brush.set_shader_parameter("row_height",float(row_height))
	_highlight(active)

func _highlight(index: int):
	active = index
	var y := (index+0.5)*row_height-area.size.y*0.5 if index>=0 else -999.0
	brush.set_shader_parameter("highlight",y)
	queue_redraw()

func _next(direction: int):
	for step in item_count:
		var i := posmod(active+direction*(step+1),item_count)
		if not is_item_disabled(i):
			_highlight(i)
			return

func _index(at: Vector2) -> int:
	return floori((at.y-area.position.y)/row_height) if area.has_point(at) else -1

func _choose(i: int):
	if i<0 or is_item_disabled(i) or entries[i].id<0: return
	var id: int = entries[i].id
	hide()
	id_pressed.emit(id)

func _gui_input(event: InputEvent):
	if event is InputEventMouseMotion:
		var i := _index(event.position)
		if i>=0 and not is_item_disabled(i) and active!=i: _highlight(i)
	elif event is InputEventMouseButton and event.pressed:
		var i := _index(event.position)
		if event.button_index==MOUSE_BUTTON_RIGHT or (event.button_index==MOUSE_BUTTON_LEFT and i<0):
			hide()
		elif event.button_index==MOUSE_BUTTON_LEFT:
			_choose(i)
		elif event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			_next(-1 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1)
	elif event is InputEventKey and event.pressed:
		match event.keycode:
			KEY_ESCAPE: hide()
			KEY_UP: _next(-1)
			KEY_DOWN: _next(1)
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE: _choose(active)
	accept_event()

func _draw():
	var font := get_theme_default_font()
	for i in item_count:
		var entry := entries[i]
		var start := area.position+Vector2(0,i*row_height)
		var center := start+Vector2(22,row_height*0.5)
		var color := Palette.MUTED if entry.disabled else Palette.IVORY
		var lines: PackedStringArray = entry.title.split(" (",true,1) if building else PackedStringArray([entry.title])
		var at := start+Vector2(41,24 if lines.size()>1 else 28)
		Palette.marker(self,center,i==active,color)
		_letter(font,at,lines[0],20,color)
		if lines.size()>1:
			_letter(font,at+Vector2(0,21),lines[1].trim_suffix(")"),15,Palette.IVORY if active==i else Color("d4c6a3"))
		var line := start+Vector2(41,row_height-1)
		var end := area.position.x+area.size.x-12
		var rng := RandomNumberGenerator.new()
		rng.seed = 95+i
		while line.x<end:
			var to := minf(line.x+rng.randf_range(4,31),end)
			draw_line(line,Vector2(to,line.y),Color(0.88,0.77,0.54,rng.randf_range(.27,.55)),1)
			line.x = to+rng.randf_range(.4,2.8)

func _letter(font: Font, at: Vector2, title: String, px: int, color: Color):
	var width := area.size.x-48
	draw_string(font,at+Vector2(1,1),title,HORIZONTAL_ALIGNMENT_LEFT,width,px,Color("0000009a"))
	draw_string(font,at,title,HORIZONTAL_ALIGNMENT_LEFT,width,px,color)
