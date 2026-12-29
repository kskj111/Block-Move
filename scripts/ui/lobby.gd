extends Control

const Defs = preload("res://scripts/defs.gd")

var _name: LineEdit
var _ip: LineEdit
var _port: SpinBox
var _side: OptionButton
var _password: LineEdit
var _status: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = preload("theme.gd").DEEP
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var cc := CenterContainer.new()
	cc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(cc)
	var panel := PanelContainer.new()
	cc.add_child(panel)
	preload("theme.gd").paint(panel)
	var mc := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		mc.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(mc)
	var vb := VBoxContainer.new()
	vb.custom_minimum_size = Vector2(460, 0)
	vb.add_theme_constant_override("separation", 8)
	mc.add_child(vb)

	var title := Label.new()
	title.text = "BlockMove"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)

	_name = LineEdit.new()
	_name.text = "Player"
	_name.max_length = 24
	vb.add_child(_labelled("Your name", _name))

	vb.add_child(HSeparator.new())
	vb.add_child(_heading("Join a server"))
	_ip = LineEdit.new()
	_ip.text = "127.0.0.1"
	_ip.placeholder_text = "the server's address, e.g. 192.168.1.5 or game.example.com:24555"
	vb.add_child(_labelled("Server", _ip))
	_port = SpinBox.new()
	_port.min_value = 1024
	_port.max_value = 65535
	_port.value = Defs.PORT
	vb.add_child(_labelled("Port", _port))
	_side = OptionButton.new()
	for t: String in Defs.TEAMS:
		_side.add_item(Defs.TEAM_NAMES[t])
		_side.set_item_metadata(_side.item_count - 1, t)
	_side.add_item("Spectator")
	_side.set_item_metadata(_side.item_count - 1, "spectator")
	_side.add_item("Game Master")
	_side.set_item_metadata(_side.item_count - 1, "gm")
	vb.add_child(_labelled("Play as", _side))
	_password = LineEdit.new()
	_password.secret = true
	_password.placeholder_text = "only needed for the Game Master, if the server asks for one"
	vb.add_child(_labelled("GM password", _password))
	var join_btn := Button.new()
	join_btn.text = "Join server"
	join_btn.pressed.connect(_on_join)
	vb.add_child(join_btn)
	var jhint := Label.new()
	jhint.text = "The server's address, or address:port, can be pasted straight in. If it cannot be reached it says so after about twelve seconds."
	jhint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	jhint.add_theme_color_override("font_color", Color(0.68, 0.68, 0.68))
	jhint.add_theme_font_size_override("font_size", 13)
	vb.add_child(jhint)

	vb.add_child(HSeparator.new())
	vb.add_child(_heading("Or play on this machine"))
	var solo_btn := Button.new()
	solo_btn.text = "Start a local game as Game Master"
	solo_btn.pressed.connect(_on_solo)
	vb.add_child(solo_btn)
	var ranks := Button.new()
	ranks.text = "Play the soldier collision demo"
	ranks.pressed.connect(func(): set_status(Game.start_solo(_player_name(),true)))
	vb.add_child(ranks)
	var shint := Label.new()
	shint.text = "Runs a server inside this window for a game on one PC: the Game Master can plot for any side. Nothing is opened to the network."
	shint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	shint.add_theme_color_override("font_color", Color(0.68, 0.68, 0.68))
	shint.add_theme_font_size_override("font_size", 13)
	vb.add_child(shint)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_color_override("font_color", Color(1.0, 0.75, 0.4))
	vb.add_child(_status)


func _heading(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
	return l


func _labelled(text: String, c: Control) -> HBoxContainer:
	var hb := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 130
	hb.add_child(l)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(c)
	return hb


func _player_name() -> String:
	var n := _name.text.strip_edges()
	return n if n != "" else "Player"


func set_status(text: String) -> void:
	_status.text = text


func _on_join() -> void:
	var raw := _ip.text.strip_edges()
	if raw == "":
		set_status("Enter the server's address.")
		return
	# Accept what a host hands out, "address:port", and split it up.
	var bits := split_address(raw)
	if String(bits[0]) == "":
		set_status("That address does not look right.")
		return
	if int(bits[1]) < 0:
		set_status("Port must be a number between 1 and 65535.")
		return
	if int(bits[1]) > 0:
		_port.set_value_no_signal(int(bits[1]))
	var err := Game.connect_to(String(bits[0]), int(_port.value), _player_name(),
		_side.get_item_metadata(_side.selected), _password.text)
	set_status(err if err != "" else "Connecting to %s..." % bits[0])


func _on_solo() -> void:
	set_status(Game.start_solo(_player_name()))


# The Join box takes "address", "address:port", "[ipv6]", or "[ipv6]:port",
# with or without a scheme. Returns [address, port], where port 0 means "not
# given" and port -1 means "invalid port".
static func split_address(text: String) -> Array:
	var s := text.strip_edges()
	for scheme: String in ["tcp://", "udp://", "http://", "https://"]:
		if s.begins_with(scheme):
			s = s.substr(scheme.length())
	s = s.trim_suffix("/")
	var port := 0
	if s.begins_with("["):
		var close := s.find("]")
		if close < 0:
			return ["", -1]
		var host := s.substr(1, close - 1).strip_edges()
		var rest := s.substr(close + 1).strip_edges()
		if rest != "":
			if not rest.begins_with(":"):
				return ["", -1]
			var ps := rest.substr(1).strip_edges()
			if not ps.is_valid_int():
				return [host, -1]
			port = int(ps)
			if port < 1 or port > 65535:
				return [host, -1]
		return [host, port]
	if s.count(":") == 1:
		var bits := s.rsplit(":", true, 1)
		var ps := bits[1].strip_edges()
		if not ps.is_valid_int():
			return ["", -1]
		port = int(ps)
		if port < 1 or port > 65535:
			return [bits[0].strip_edges(), -1]
		s = bits[0].strip_edges()
	return [s, port]
