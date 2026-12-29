extends Control
# The trigger, list and translucent frame share a single local centre line.
const Palette = preload("theme.gd")
const SHAPES := ["square","line","wedge"]
signal chosen(shape: String)
var shape := "line"
var large := false
var enabled := true
var menu := Panel.new()
var trigger := Button.new()
var choices: Array[Button] = []

func build(center: Vector2, more: bool, actions: Array = []):
	large = more
	size = Vector2.ONE * (112 if more else 88)
	position = center-size/2
	mouse_filter = MOUSE_FILTER_IGNORE
	var row := 38 if more else 52
	var width := 210 if more else 86
	var count := actions.size() if more else 3
	menu.size = Vector2(width,row*count+size.y/2-10)
	menu.position = Vector2((size.x-width)/2,size.y/2-13-menu.size.y)
	menu.hide()
	add_child(menu)
	Palette.paint(menu)
	for i in count:
		var b: Button = actions[i] if more else Button.new()
		b.position = Vector2(5,4+i*row)
		b.size = Vector2(width-10,row)
		for state in ["normal","disabled","focus","hover","pressed","hover_pressed"]:
			var style: StyleBox = Palette.brush().duplicate() if state in ["hover","pressed","hover_pressed"] else StyleBoxEmpty.new()
			if more: style.content_margin_left = 33
			b.add_theme_stylebox_override(state,style)
		if more:
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.add_theme_font_size_override("font_size",18)
		else:
			b.tooltip_text = SHAPES[i].capitalize()+" · 1 MU"
		b.draw.connect(func():
			b.draw_line(Vector2(32 if more else 4,row-1),Vector2(width-14,row-1),Palette.RULE)
			if more:
				Palette.marker(b,Vector2(16,row*.5),not b.disabled and (b.is_hovered() or b.has_focus()),Palette.MUTED if b.disabled else Palette.IVORY)
			else: _symbol(b,SHAPES[i],b.size/2,6.0))
		b.pressed.connect(func():
			menu.hide()
			if not more and enabled: chosen.emit(SHAPES[i])
			trigger.queue_redraw())
		menu.add_child(b)
		choices.append(b)
	add_child(trigger)
	trigger.z_index = 1
	trigger.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for state in ["normal","hover","pressed","disabled","focus","hover_pressed"]:
		trigger.add_theme_stylebox_override(state,StyleBoxEmpty.new())
	trigger.draw.connect(_frame)
	trigger.mouse_entered.connect(_open)
	trigger.pressed.connect(_open)
	visibility_changed.connect(func(): menu.hide())

func _open():
	if not enabled: return
	menu.show()
	trigger.queue_redraw()

func _input(event: InputEvent):
	if menu.visible and event.is_action_pressed("ui_cancel"):
		menu.hide()
		trigger.queue_redraw()
		get_viewport().set_input_as_handled()
		return
	if not menu.visible or not event is InputEventMouseMotion: return
	var p: Vector2 = get_global_transform_with_canvas().affine_inverse()*event.position
	# Include the painted fringe so the pointer can cross the sloped frame.
	if not enabled or (not Rect2(Vector2.ZERO,size).grow(4).has_point(p) and not menu.get_rect().grow(6).has_point(p)):
		menu.hide()
		trigger.queue_redraw()

func _frame():
	var c := size/2
	var radius := c.x-2
	# Leave the board and rail visible between the two strokes and at both tips.
	if menu.visible:
		trigger.draw_colored_polygon(PackedVector2Array([c+Vector2.UP*radius*.74,c+Vector2.RIGHT*radius*.74,c+Vector2.DOWN*radius*.74,c+Vector2.LEFT*radius*.74]),Color("95702eae"))
	for side in [-1,1]:
		var path := PackedVector2Array()
		for p in [Vector2(.31,-1),Vector2(.24,-.82),Vector2(1,0),Vector2(.24,.82),Vector2(.31,1)]:
			path.append(c+p*Vector2(side,1)*radius)
		trigger.draw_polyline(path,Color("021215aa"),5,true)
		trigger.draw_polyline(path,Palette.GOLD if enabled else Palette.MUTED,2.5,true)
		var d := Vector2(side,1)*radius
		trigger.draw_polyline(PackedVector2Array([c+Vector2(.20,-.66)*d,c+Vector2(.81,0)*d,c+Vector2(.20,.66)*d]),Palette.BRASS,1.8,true)
	if not large: _symbol(trigger,shape,c,4.25)
	else:
		for y in [-9,0,9]:
			trigger.draw_line(c+Vector2(-11,y),c+Vector2(12,y),Palette.GOLD,1.6,true)
			trigger.draw_circle(c+Vector2(-17,y),1.8,Palette.IVORY)

func _symbol(b: Button, form: String, c: Vector2, r: float):
	var rows := [3,2,3] if form=="square" else [4,4] if form=="line" else [1,2,3]
	if form=="mixed":
		b.draw_line(c-Vector2(10,0),c+Vector2(10,0),Palette.GOLD,2)
		return
	for y in rows.size():
		for x in rows[y]:
			var at := c+Vector2((x-(rows[y]-1)*.5)*2.1,(y-(rows.size()-1)*.5)*2.25)*r
			var angle := 0.0
			if form=="square":
				if y==1:
					angle = -PI/2 if x==0 else PI/2
					at.x = c.x+(-2.4 if x==0 else 2.4)*r
				if y==2: angle = PI
			var arrow := PackedVector2Array()
			for p in [Vector2(0,-1),Vector2(.8,.8),Vector2(0,.42),Vector2(-.8,.8),Vector2(0,-1)]:
				arrow.append(at+p.rotated(angle)*r)
			b.draw_polyline(arrow,Palette.IVORY,1.45,true)
