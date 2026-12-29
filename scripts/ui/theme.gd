extends RefCounted

const INK := Color("06191e")
const DEEP := Color("031015")
const TEAL := Color("172e32")
const BRASS := Color("ba9653")
const GOLD := Color("ffe6a1")
const IVORY := Color("ffefd3")
const RULE := Color("726243")
const MUTED := Color("aaa28b")
static var grain: ImageTexture
static var stroke: StyleBoxTexture

static func ink_material() -> ShaderMaterial:
	if not grain:
		var noise := FastNoiseLite.new()
		noise.seed = 4319
		noise.frequency = 0.082
		noise.fractal_octaves = 4
		grain = ImageTexture.create_from_image(noise.get_seamless_image(256,256))
	var mat := ShaderMaterial.new()
	mat.shader = preload("order_ink.gdshader")
	mat.set_shader_parameter("grain",grain)
	mat.set_shader_parameter("highlight",-4096.0)
	return mat

# A non-Control child lets the wash bleed beyond a container without taking
# a layout slot, clipping its children or intercepting clicks on the map.
static func paint(panel: Control) -> Node2D:
	var wash := Node2D.new()
	var mat := ink_material()
	mat.set_shader_parameter("panel_mode",true)
	wash.material = mat
	wash.show_behind_parent = true
	if panel is Panel or panel is PanelContainer:
		var margins := panel.get_theme_stylebox("panel")
		var clear := StyleBoxEmpty.new()
		for side in 4: clear.set_content_margin(side,margins.get_margin(side))
		panel.add_theme_stylebox_override("panel",clear)
	panel.add_child(wash)
	panel.resized.connect(wash.queue_redraw)
	wash.draw.connect(func():
		if panel.size.x<=0 or panel.size.y<=0: return
		var bounds := Rect2(Vector2.ZERO,panel.size).grow(64)
		mat.set_shader_parameter("extent",bounds.size)
		mat.set_shader_parameter("content",panel.size)
		wash.draw_rect(bounds,Color.WHITE))
	return wash

static func marker(canvas: Control, center: Vector2, active: bool, color := IVORY):
	if active:
		for i in 4:
			var ray := Vector2.RIGHT.rotated(PI*i/4.0)*(9 if i%2==0 else 6)
			canvas.draw_line(center-ray,center+ray,GOLD,1.35,true)
		canvas.draw_circle(center,2.4,IVORY)
	else:
		canvas.draw_colored_polygon(PackedVector2Array([center+Vector2.UP*4,center+Vector2.RIGHT*4,center+Vector2.DOWN*4,center+Vector2.LEFT*4]),color)

static func brush() -> StyleBoxTexture:
	if stroke: return stroke
	var img := Image.create(192,40,false,Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 401
	for y in 40:
		var tip := rng.randf_range(-5,6)
		for x in 192:
			var dist := minf(minf(y,39-y)-2,minf(x,191-x)-6+tip)
			var col := Color("b39248").lerp(Color("8a6428"),x/192.0)
			col.a = clampf((dist+rng.randf_range(-1.6,1.6))*.55,0,1)
			img.set_pixel(x,y,col)
	stroke = StyleBoxTexture.new()
	stroke.texture = ImageTexture.create_from_image(img)
	stroke.set_texture_margin_all(8)
	stroke.content_margin_top = 4
	stroke.content_margin_bottom = 4
	return stroke

static func box(fill: Color, edge := Color.TRANSPARENT, x := 0, y := 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = edge
	sb.set_border_width_all(1 if edge.a > 0 else 0)
	sb.content_margin_left = x
	sb.content_margin_right = x
	sb.content_margin_top = y
	sb.content_margin_bottom = y
	return sb

static func popup_box() -> StyleBoxFlat:
	return box(INK,BRASS,6,5)

static func diamond(on: bool, disabled: bool, mixed := false) -> ImageTexture:
	var img := Image.create(22,22,false,Image.FORMAT_RGBA8)
	for y in 22:
		for x in 22:
			var r := absf(x-10.5)+absf(y-10.5)
			if r>10: continue
			var c := BRASS if r>=9 else DEEP if r>=7 else GOLD if on else TEAL
			if mixed and r<7 and x<11: c = GOLD
			if disabled: c.a = 0.5
			img.set_pixel(x,y,c)
	return ImageTexture.create_from_image(img)

static func make() -> Theme:
	var th := Theme.new()
	var face := SystemFont.new()
	face.font_names = PackedStringArray(["Georgia","Liberation Serif","DejaVu Serif","Times New Roman"])
	th.default_font = face
	th.default_font_size = 16
	for type in ["Label","Button","OptionButton","CheckBox","CheckButton","LineEdit","PopupMenu","TabContainer","TabBar","Tree","ItemList","MenuButton","TextEdit","TooltipLabel"]:
		for key in ["font_color","font_unselected_color","font_outline_color"]:
			th.set_color(key,type,DEEP if key=="font_outline_color" else IVORY)
		for key in ["font_hover_color","font_pressed_color","font_hover_pressed_color","font_focus_color","font_selected_color","font_hovered_color"]:
			th.set_color(key,type,GOLD)
		th.set_color("font_disabled_color",type,MUTED)
	th.set_color("default_color","RichTextLabel",IVORY)
	th.set_color("caret_color","LineEdit",GOLD)
	th.set_color("font_uneditable_color","LineEdit",MUTED)
	for type in ["Panel","PanelContainer","PopupPanel","PopupMenu","TooltipPanel","TabContainer","TabBar","Tree","ItemList","Window","AcceptDialog"]:
		th.set_stylebox("panel",type,box(INK,RULE,3,3))
	th.set_stylebox("panel","PopupMenu",popup_box())
	th.set_stylebox("hover","PopupMenu",brush())
	for type in ["TabBar","TabContainer"]:
		th.set_stylebox("tab_selected",type,brush())
		th.set_stylebox("tab_hovered",type,box(TEAL,BRASS,8,6))
		th.set_stylebox("tab_unselected",type,box(DEEP,RULE,8,6))
	for type in ["Button","OptionButton","MenuButton"]:
		th.set_stylebox("normal",type,box(TEAL,RULE,8,4))
		th.set_stylebox("hover",type,brush())
		th.set_stylebox("pressed",type,box(Color("604b26"),GOLD,8,4))
		th.set_stylebox("hover_pressed",type,box(Color("886837"),GOLD,8,4))
		th.set_stylebox("disabled",type,box(DEEP,Color("3b4138"),8,4))
	for type in ["LineEdit","TextEdit"]:
		th.set_stylebox("normal",type,box(DEEP,RULE,5,3))
		th.set_stylebox("read_only",type,box(INK,RULE,5,3))
	for type in ["Button","OptionButton","LineEdit","CheckBox","CheckButton","TextEdit","MenuButton"]:
		th.set_stylebox("focus",type,box(Color.TRANSPARENT,BRASS))
	for type in ["HScrollBar","VScrollBar"]:
		th.set_stylebox("scroll",type,box(DEEP,Color.TRANSPARENT,4,4))
		for key in ["grabber","grabber_highlight","grabber_pressed"]:
			th.set_stylebox(key,type,box(RULE if key=="grabber" else BRASS,Color.TRANSPARENT,4,4))
	for type in ["HSeparator","VSeparator"]:
		th.set_stylebox("separator",type,box(RULE))
	for key in ["checked","unchecked","checked_disabled","unchecked_disabled"]:
		th.set_icon(key,"CheckBox",diamond(key.begins_with("checked"),key.ends_with("disabled")))
	for state in ["normal","disabled","pressed","hover","hover_pressed"]:
		th.set_stylebox(state,"CheckBox",box(Color("24393a") if state.begins_with("hover") else Color.TRANSPARENT,Color.TRANSPARENT,3,1))
	return th
