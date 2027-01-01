extends Node

# Builds the screen: the board, the lobby, and the HUD for whichever role
# this copy of the game is playing.

const Defs = preload("res://scripts/defs.gd")
const BoardScript = preload("res://scripts/board.gd")
const Form = preload("res://scripts/ui/form.gd")
const UnitPreview = preload("res://scripts/ui/unit_preview.gd")
const Lobby = preload("res://scripts/ui/lobby.gd")
const MeleePopup = preload("res://scripts/ui/melee_popup.gd")
const MissilePopup = preload("res://scripts/ui/missile_popup.gd")
const RecoveryPopup = preload("res://scripts/ui/recovery_popup.gd")
const UiTheme = preload("res://scripts/ui/theme.gd")
const PlayOrders = preload("res://scripts/ui/play_orders.gd")
var play_orders: PlayOrders

const PANEL_W := 350.0
const TAB_MODES: Array[String] = ["orders", "units", "terrain", "none"]

const HELP_ORDERS := """Orders
 - Click one of your blocks to select it.
 - Several blocks: drag a box over them, or Shift-click or Ctrl-click to add or remove one. Select all picks your whole side.
 - Ctrl+G groups the selected blocks into a formation, and breaks up one they already form. A grouped block is ordered with the rest of its formation: they keep their shape and the whole group stops short together.
 - Drag from a block, or from its last ghost, to plot a move. The block turns to face the way it travels. A selected group moves together and keeps its shape, stopping short if any block cannot make the full distance.
 - Hold Shift while dragging to back up instead.
 - Select melee blocks and right-click an enemy to charge or chase until cancelled. Right-click your block while paused to alter orders.
 - Right-click your unit to inspect it. For related splinters, select the units and right-click the one they should reform around.
 - Right-drag to set facing. With one unit selected, Ctrl + right-drag draws its new front rank.
 - Choose Line, Wedge or Square to plot a switch for 1 MU. Density changes cost no MU.
 - A standing group instead pivots: the block you turn stays where it is and turns, and the rest swing round it, so the formation keeps its shape. It stops short together if a block cannot make the swing.
 - Backspace undoes the last step. Delete clears the move.
 - T, O, V and H give a target, an overwatch area, fire at will or hold fire to every selected missile block. Shift-click in Target mode to toggle additional enemies. All shots require side visibility. A missile block spends 1 ammo on any turn it fires, and a supply wagon tops friends back up.
 - The Game Master can ally any pair of sides on the Map tab: allies march and see together, and will not shoot or fight one another.

View
 - Mouse wheel zooms. Middle-drag pans, and so does right-drag with nothing selected.
 - WASD or the arrow keys pan. F fits the map. Esc deselects."""

var board: BoardScript
var ui: CanvasLayer
var lobby: Lobby
var hud: Control

var lbl_turn: Label
var lbl_locks: Label
var lbl_players: Label
var btn_lock: Button
var lock_btns := {}
var btn_resolve: Button
var pause_button: Button
var physical_label: Label
var reform_button: Button
var rank_table: GridContainer
var rank_stamp := -1
var adjustments_label: Label
var pause_after: CheckBox
var adjustment_player: OptionButton
var allowance: SpinBox
var _peer_key := ""
var _shown_pause := -1
var btn_save_scenario: Button
var lbl_server: Label
var banner: Label

var tabs: TabContainer
var info: RichTextLabel
var btn_undo: Button
var btn_clear: Button
var btn_select_all: Button
var btn_group: Button
var fire_actions: Array[Button] = []
var inspector: VBoxContainer
var inspect_title: Label
var inspect_side: Label
var splinter_note: Label
var play_scroll: ScrollContainer
var play_settings: VBoxContainer
var glossary: VBoxContainer
var glossary_button: Button
var detail_button: Button
var side_panel: PanelContainer
var side_buttons: HBoxContainer
var close_side: Button
var form_row: HBoxContainer
var formation_pick: OptionButton
var density_pick: OptionButton
var density_row: HBoxContainer
var order_limits: Label
var yield_allies: CheckBox
var seek_flanks: CheckBox
var max_frontage: CheckBox
var cb_auto_resolve: CheckBox

const UnitPicker = preload("res://scripts/ui/unit_picker.gd")
var unit_picker: UnitPicker
var unit_form: Form
var unit_preview: UnitPreview
var unit_scroll: ScrollContainer
var unit_hint: Label
var demo_button: Button
var btn_dup: Button
var btn_del: Button

var terrain_controls: Array[BaseButton] = []
var zone_form: Form
var zone_scroll: ScrollContainer
var btn_zone_del: Button
var btn_zone_merge: Button

var width_spin: SpinBox
var spot_spin: SpinBox
var ally_boxes: Array = []
var lbl_allies: Label
var map_info: Label
var map_status: Label

var log_box: RichTextLabel
var melee: MeleePopup
var missile: MissilePopup
var shooting_bar: PanelContainer
var review_selected: Button
var recovery: RecoveryPopup
var dlg: FileDialog
var _dlg_action := ""
var _log_key := ""


func _ready() -> void:
	var args := Defs.parse_args()
	# A dedicated server has no screen at all: it just runs the game.
	if Defs.server_mode():
		var err := Server.start(args)
		if err != "":
			print("BlockMove server: %s" % err)
			get_tree().quit(1)
			return
		if args.has("quit-after"):
			get_tree().create_timer(float(args["quit-after"])).timeout.connect(func() -> void: get_tree().quit())
		return
	RenderingServer.set_default_clear_color(Color(0.09, 0.09, 0.1))
	get_window().title = "BlockMove"
	# A test run can ask the window to close itself after a while.
	if args.has("quit-after"):
		get_tree().create_timer(float(args["quit-after"])).timeout.connect(func() -> void: get_tree().quit())
	board = BoardScript.new()
	# The contact table reads the playback clock after the board advances it.
	process_priority = board.process_priority + 1
	add_child(board)
	ui = CanvasLayer.new()
	add_child(ui)
	lobby = Lobby.new()
	lobby.theme = UiTheme.make()
	ui.add_child(lobby)
	Game.session_started.connect(_on_session_started)
	Game.session_ended.connect(_on_session_ended)
	Game.state_changed.connect(_refresh)
	Game.transfer_changed.connect(_refresh_transfer)
	Game.peers_changed.connect(_refresh)
	Game.map_changed.connect(_refresh)
	Game.notice.connect(_on_notice)
	Game.unit_added.connect(_on_unit_added)
	Game.zone_added.connect(_on_zone_added)
	board.selection_changed.connect(_refresh)
	board.inspect_requested.connect(_inspect_units)
	get_viewport().size_changed.connect(_fit_inspector)
	_handle_args(args)


# Optional launch shortcuts, given after "--" on the command line:
#   --join=1.2.3.4  --port=24555  --name=Bob  --side=red|blue|spectator|gm
#   --gm-password=...  --solo   (or --server, to run the server itself)
func _handle_args(args: Dictionary) -> void:
	var pname: String = args.get("name", "Player")
	var p := int(args.get("port", str(Defs.PORT)))
	if args.has("solo"):
		lobby.set_status(Game.start_solo(pname))
	elif args.has("join"):
		lobby.set_status(Game.connect_to(args["join"], p, pname, args.get("side", "spectator"), args.get("gm-password", "")))
	if not OS.has_feature("editor"): return
	for aid: String in ["harasssolo","harassnet","skirmishsolo","skirmishnet","engagecheck","deliverycheck","chasecheck","popupcheck","hudcheck","splinternet","splinterui","fragmentui", "building_import", "buildingcheck", "showcase", "netcheck", "inputcheck", "rulecheck", "flowcheck", "rankcheck", "reformcheck", "volleycheck", "casualtycheck", "ordercheck", "momentumcheck", "soldiernet","commandercheck","staminacheck","reviewcheck","librarycheck"]:
		if args.has(aid):
			# Scripted solo checks inspect the replay immediately after resolve_turn().
			Server.background_moves = false
			var helper: RefCounted = load("res://tests/%s.gd" % aid).new()
			set_meta(aid, helper)
			helper.run(self, args)


func _on_session_started() -> void:
	lobby.visible = false
	_build_hud()
	board.fit_view()
	_refresh()


func _on_session_ended(reason: String) -> void:
	board.side_open = false
	terrain_controls.clear()
	if hud != null:
		hud.queue_free()
		hud = null
	map_status = null
	cb_auto_resolve = null
	board.reset_session()
	lobby.visible = true
	lobby.set_status(reason)


func _on_notice(text: String) -> void:
	if is_instance_valid(order_limits) and order_limits.visible:
		order_limits.text = text
	if is_instance_valid(banner) and (not is_instance_valid(order_limits) or not order_limits.is_visible_in_tree()):
		banner.text = text
		get_tree().create_timer(3.0).timeout.connect(func():
			if is_instance_valid(hud) and banner.text==text: banner.text = _banner_text())
	if map_status != null:
		map_status.text = text


func _on_unit_added(uid: int) -> void:
	board.select(uid)


func _on_zone_added(zid: int) -> void:
	board.select_zone(zid)


# The top bar reminds everyone which server they are on.
func _update_server_label() -> void:
	if lbl_server == null:
		return
	if Game.is_solo():
		lbl_server.text = "Soldiers · Solo"
	elif Game.server_addr != "":
		lbl_server.text = "Server: %s:%d" % [Game.server_addr, Game.port]
	else:
		lbl_server.text = ""


# -------------------------------------------------------------- building

func _button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(on_press)
	return b


func _wrapped(text: String, dim: bool = true) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if dim:
		l.add_theme_color_override("font_color", Color(0.72, 0.72, 0.72))
		l.add_theme_font_size_override("font_size", 13)
	return l


func _tab(title: String) -> VBoxContainer:
	var mc := MarginContainer.new()
	mc.name = title
	for side: String in ["left", "right", "top", "bottom"]:
		mc.add_theme_constant_override("margin_" + side, 8)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	mc.add_child(vb)
	return vb


func _build_hud() -> void:
	if hud != null:
		hud.queue_free()
	hud = Control.new()
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.theme = UiTheme.make()
	ui.add_child(hud)
	ui.move_child(hud, 0)
	var gm := Game.is_gm()

	# Top bar
	var top := PanelContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size.y = 42
	hud.add_child(top)
	UiTheme.paint(top)
	var top_margin := MarginContainer.new()
	top_margin.add_theme_constant_override("margin_left", 10)
	top_margin.add_theme_constant_override("margin_right", 10)
	top.add_child(top_margin)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	top_margin.add_child(hb)
	lbl_turn = Label.new()
	lbl_turn.add_theme_font_size_override("font_size", 17)
	hb.add_child(lbl_turn)
	lbl_locks = Label.new()
	lbl_locks.clip_text = true
	lbl_locks.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	lbl_locks.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_locks.size_flags_stretch_ratio = 3.0
	hb.add_child(lbl_locks)
	lbl_players = Label.new()
	lbl_players.clip_text = true
	lbl_players.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_players.add_theme_color_override("font_color", Color(0.72, 0.72, 0.72))
	hb.add_child(lbl_players)
	lbl_server = Label.new()
	lbl_server.add_theme_color_override("font_color", Color(0.62, 0.82, 0.62))
	hb.add_child(lbl_server)
	btn_lock = _button("Lock in orders", _on_lock_mine)
	btn_lock.visible = Game.role in Defs.TEAMS
	hb.add_child(btn_lock)
	for t: String in Defs.TEAMS:
		var team := t
		var lb := _button("Lock %s" % Defs.TEAM_NAMES[team], func() -> void: Game.set_lock(team, not Game.state["locked"][team]))
		lb.visible = gm
		hb.add_child(lb)
		lock_btns[team] = lb
	btn_resolve = _button("Resolve turn", func() -> void: Game.resolve_turn())
	btn_resolve.visible = gm
	hb.add_child(btn_resolve)
	pause_button = _button("Pause", func() -> void:
		Game.pause_action("resume" if Game.state["phase"] == "paused" else "pause"))
	hb.add_child(pause_button)

	banner = Label.new()
	banner.anchor_right = 1.0
	banner.offset_top = 50
	banner.offset_bottom = 78
	banner.offset_right = -PANEL_W
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.add_theme_font_size_override("font_size", 17)
	banner.add_theme_constant_override("outline_size", 6)
	banner.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_child(banner)

	# Side panel
	var side := PanelContainer.new()
	side.anchor_left = 1.0
	side.anchor_right = 1.0
	side.anchor_bottom = 1.0
	side.offset_left = -PANEL_W
	side.offset_top = 85
	side.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	hud.add_child(side)
	side_panel = side
	UiTheme.paint(side)
	side_buttons = HBoxContainer.new()
	side_buttons.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	side_buttons.offset_left = -PANEL_W
	side_buttons.offset_right = -4
	side_buttons.offset_top = 48
	side_buttons.alignment = BoxContainer.ALIGNMENT_END
	hud.add_child(side_buttons)
	for i in (4 if gm else 1):
		var title: String = ["Play","Units","Terrain","Map"][i] if gm else "Glossary"
		var tab_button := _button(title,_open_side.bind(i) if gm else _toggle_glossary)
		if not gm: glossary_button = tab_button
		tab_button.toggle_mode = true
		tab_button.add_theme_stylebox_override("pressed",UiTheme.brush())
		side_buttons.add_child(tab_button)
	close_side = _button("×",_close_side)
	close_side.tooltip_text = "Close panel and return to Play" if gm else "Close panel"
	side_buttons.add_child(close_side)
	var play := _tab("Play")
	_build_play(play, gm)
	if gm:
		tabs = TabContainer.new()
		tabs.tabs_visible = false
		tabs.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
		side.add_child(tabs)
		tabs.add_child(play.get_parent())
		var units := _tab("Units")
		_build_units(units)
		tabs.add_child(units.get_parent())
		var terrain := _tab("Terrain")
		_build_terrain(terrain)
		tabs.add_child(terrain.get_parent())
		var map_tab := _tab("Map")
		_build_map(map_tab)
		tabs.add_child(map_tab.get_parent())
		tabs.tab_changed.connect(func(i: int) -> void:
			board.set_mode(TAB_MODES[i])
			_show_side(i))
	else:
		tabs = null
		side.add_child(play.get_parent())
	_close_side()

	# Log
	var log_panel := PanelContainer.new()
	log_panel.anchor_top = 1.0
	log_panel.anchor_bottom = 1.0
	log_panel.offset_left = 8
	log_panel.offset_right = 440
	log_panel.offset_top = -138
	log_panel.offset_bottom = -8
	log_panel.self_modulate = Color(1, 1, 1, 0.85)
	hud.add_child(log_panel)
	UiTheme.paint(log_panel)
	log_box = RichTextLabel.new()
	log_box.scroll_following = true
	log_box.add_theme_font_size_override("normal_font_size", 13)
	log_panel.add_child(log_box)
	_log_key = ""
	play_orders = PlayOrders.new()
	hud.add_child(play_orders)
	var commands := fire_actions.duplicate()
	commands.append(reform_button)
	commands.append(_button("Inspect units",_inspect_units))
	play_orders.build(board,log_panel,{"yield_allies":yield_allies,"snap":seek_flanks,"max_frontage":max_frontage},
		commands,[btn_undo,btn_clear,btn_select_all,btn_group])

	# Combat pop-ups, centred over the map area
	melee = MeleePopup.new()
	melee.sidebar_width = PANEL_W
	missile = MissilePopup.new()
	shooting_bar = PanelContainer.new()
	shooting_bar.anchor_left = 0.5
	shooting_bar.anchor_right = 0.5
	shooting_bar.offset_left = -PANEL_W * 0.5
	shooting_bar.offset_right = -PANEL_W * 0.5
	shooting_bar.offset_top = 84
	shooting_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	shooting_bar.add_theme_stylebox_override("panel", UiTheme.popup_box())
	hud.add_child(shooting_bar)
	UiTheme.paint(shooting_bar)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	shooting_bar.add_child(actions)
	actions.add_child(_button("Resolve all shooting", func() -> void: missile.review(Game.pending_shooters())))
	review_selected = _button("Resolve selected", func() -> void: missile.review(board.selected_shooters))
	actions.add_child(review_selected)
	missile.visibility_changed.connect(_refresh_shooting)
	recovery = RecoveryPopup.new()
	for p: Control in [melee, missile, recovery]:
		p.anchor_left = 0.5
		p.anchor_right = 0.5
		p.offset_left = -390 - PANEL_W * 0.5
		p.offset_right = 390 - PANEL_W * 0.5
		p.offset_top = 84
		p.offset_bottom = 84
		p.grow_horizontal = Control.GROW_DIRECTION_BOTH
		p.add_theme_stylebox_override("panel", UiTheme.popup_box())
		p.visible = false
		hud.add_child(p)
		UiTheme.paint(p)
	_update_server_label()

	dlg = FileDialog.new()
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.use_native_dialog = true
	dlg.file_selected.connect(_on_file)
	hud.add_child(dlg)

	board.set_mode("orders")


func _show_side(index: int):
	board.side_open = true
	side_panel.anchor_bottom = 1.0
	side_panel.offset_bottom = 0
	play_settings.show()
	inspector.hide()
	glossary.visible = not Game.is_gm()
	if Game.is_gm(): glossary_button.set_pressed_no_signal(false)
	side_panel.show()
	close_side.show()
	for i in side_buttons.get_child_count()-1:
		side_buttons.get_child(i).set_pressed_no_signal(i==index)
	if index==0:
		play_scroll.scroll_vertical = 0
		_fit_inspector()

func _toggle_glossary():
	if Game.is_gm():
		glossary.visible = glossary_button.button_pressed
		_fit_inspector()
	elif glossary_button.button_pressed:
		_open_side(0)
	else:
		_close_side()

func _open_side(index: int):
	if is_instance_valid(tabs): tabs.current_tab = index
	_show_side(index)

func _inspect_units():
	_open_side(0)
	if not Game.is_gm(): glossary_button.set_pressed_no_signal(false)
	play_settings.hide()
	inspector.show()
	detail_button.set_pressed_no_signal(false)
	info.hide()
	_fit_inspector()

func _fit_inspector():
	if not is_instance_valid(side_panel) or not side_panel.is_visible_in_tree(): return
	var section := inspector if inspector.visible else play_settings
	if not section.is_visible_in_tree(): return
	side_panel.anchor_bottom = 0.0
	side_panel.offset_bottom = minf(get_viewport().get_visible_rect().size.y-8,
		side_panel.offset_top+section.get_combined_minimum_size().y+30)

func _close_side():
	if is_instance_valid(tabs): tabs.current_tab = 0
	board.side_open = false
	side_panel.hide()
	close_side.hide()
	for button in side_buttons.get_children(): button.set_pressed_no_signal(false)

func _player_option(vb: VBoxContainer, key: String, label: String, tip: String) -> CheckBox:
	var box := CheckBox.new()
	box.text = label
	box.tooltip_text = tip
	box.toggled.connect(func(on: bool):
		var edits := {}
		for id in board.group(): edits[id] = {key:on}
		Game.edit_orders(edits))
	vb.add_child(box)

	return box


func _build_play(vb: VBoxContainer, gm: bool) -> void:
	# Like the Map tab, this one is taller than the panel and gets a scroll
	# area of its own.
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(sc)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(col)
	play_scroll = sc
	vb = col
	inspector = VBoxContainer.new()
	inspector.add_theme_constant_override("separation",7)
	vb.add_child(inspector)
	inspector.minimum_size_changed.connect(_fit_inspector)
	inspector.resized.connect(_fit_inspector)
	play_settings = VBoxContainer.new()
	play_settings.add_theme_constant_override("separation",6)
	vb.add_child(play_settings)
	play_settings.minimum_size_changed.connect(_fit_inspector)
	vb = play_settings
	glossary = VBoxContainer.new()
	glossary.add_theme_constant_override("separation",9)
	var heading := _wrapped("Formation and contact",false)
	heading.add_theme_font_size_override("font_size",21)
	heading.add_theme_color_override("font_color",UiTheme.GOLD)
	glossary.add_child(heading)
	inspect_title = _wrapped("",false)
	inspect_title.add_theme_font_size_override("font_size",22)
	inspect_title.add_theme_color_override("font_color",UiTheme.GOLD)
	inspector.add_child(inspect_title)
	inspect_side = _wrapped("",false)
	inspector.add_child(inspect_side)
	glossary.add_child(_wrapped("Ctrl + right-drag to draw a front rank. Reverse to flip facing. Gold rings show direct contact. Cyan rings show support. Both count as fighting.",false))
	var outlines := CheckBox.new()
	outlines.text = "Show terrain outlines"
	outlines.button_pressed = board.show_terrain
	outlines.toggled.connect(func(on: bool): board.show_terrain = on)
	vb.add_child(outlines)
	var rush := CheckBox.new()
	rush.name = "BreakRanks"
	rush.hide()
	rush.text = "Break ranks and reform"
	rush.button_pressed = board.break_ranks
	rush.tooltip_text = "Soldiers break formation for every move. They run to the destination at 1.5× speed, avoiding impassable terrain and units that do not yield. Ctrl + right-drag replaces plotted waypoints. Until formed, they resist pushes poorly and take +1 suggested organization damage in melee."
	rush.toggled.connect(func(on: bool): board.break_ranks = on)
	inspector.add_child(rush)
	var status_row := HBoxContainer.new()
	inspector.add_child(status_row)
	var fields := Label.new()
	fields.text = "Physical cohesion\nMain body\nFragments\nDisconnected\nReform"
	fields.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.add_child(fields)
	physical_label = Label.new()
	physical_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	physical_label.add_theme_color_override("font_color",UiTheme.GOLD)
	status_row.add_child(physical_label)
	for label in [fields,physical_label]:
		label.add_theme_constant_override("line_spacing",9)
	status_row.draw.connect(func():
		for i in range(1,5):
			var y := roundf((status_row.size.y+9.0)*i/5.0)-4
			status_row.draw_line(Vector2(0,y),Vector2(status_row.size.x,y),Color("ab935a55")))
	splinter_note = _wrapped("")
	inspector.add_child(splinter_note)
	inspector.add_child(HSeparator.new())
	reform_button = _button("Reform",board.toggle_reform)
	reform_button.tooltip_text = "Replace movement orders and gather around the main body. Uses the remaining movement allowance."

	rank_table = GridContainer.new()
	rank_table.columns = 6
	rank_table.tooltip_text = "Mom. = momentum. Clear movement adds acceleration per MU. Crossing another unit costs half its mass per MU. A stationary turn halves momentum."
	rank_table.add_theme_constant_override("h_separation",9)
	rank_table.add_theme_constant_override("v_separation",7)
	inspector.add_child(rank_table)
	inspector.add_child(HSeparator.new())
	rank_stamp = -1
	adjustments_label = Label.new()
	vb.add_child(adjustments_label)
	adjustments_label.visible = not gm
	if gm:
		_peer_key = ""
		pause_after = CheckBox.new()
		pause_after.text = "Pause after each resolution"
		pause_after.toggled.connect(func(on: bool) -> void: Game.pause_action("automatic", 0, int(on)))
		vb.add_child(pause_after)
		adjustment_player = OptionButton.new()
		adjustment_player.fit_to_longest_item = false
		adjustment_player.item_selected.connect(_choose_player)
		vb.add_child(adjustment_player)
		var controls := HBoxContainer.new()
		vb.add_child(controls)
		allowance = SpinBox.new()
		allowance.max_value = 9999
		controls.add_child(allowance)
		controls.add_child(_button("Set per turn", func() -> void:
			allowance.apply()
			if adjustment_player.selected >= 0:
				Game.pause_action("limit", adjustment_player.get_selected_id(), int(allowance.value))))
	info = RichTextLabel.new()
	info.bbcode_enabled = true
	info.fit_content = true
	detail_button = Button.new()
	detail_button.text = "Unit details"
	detail_button.add_theme_stylebox_override("pressed",UiTheme.brush())
	detail_button.toggle_mode = true
	detail_button.toggled.connect(info.set_visible)
	inspector.add_child(detail_button)
	inspector.add_child(info)
	btn_undo = _button("Undo step",board.undo_step)
	btn_clear = _button("Clear move",board.clear_orders)
	btn_select_all = _button("Select all",board.select_all_of_side)
	btn_group = _button("Group",board.toggle_group)
	btn_group.tooltip_text = "Group or ungroup selected units (Ctrl+G)"
	lbl_allies = _wrapped("")
	glossary.add_child(lbl_allies)
	fire_actions = [
		_button("Target (T)",board.start_fire_pick.bind("target")),
		_button("Overwatch (O)",board.start_fire_pick.bind("area")),
		_button("Fire at will (V)",board.fire_at_will),
		_button("Hold fire (H)",board.hold_fire)]
	form_row = HBoxContainer.new()
	vb.add_child(form_row)
	var fl := Label.new()
	fl.text = "Formation"
	form_row.add_child(fl)
	formation_pick = OptionButton.new()
	formation_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	formation_pick.fit_to_longest_item = false
	for e: Array in [["line", "Line"], ["square", "Square (holds its ground)"], ["wedge", "Wedge (drives in)"]]:
		formation_pick.add_item(e[1])
		formation_pick.set_item_metadata(formation_pick.item_count - 1, e[0])
	formation_pick.item_selected.connect(func(i: int) -> void: board.set_formation(formation_pick.get_item_metadata(i)))
	form_row.add_child(formation_pick)
	vb.move_child(form_row,2)
	density_row = HBoxContainer.new()
	var dl := Label.new()
	dl.text = "Density"
	density_row.add_child(dl)
	density_pick = OptionButton.new()
	density_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for n in 11: density_pick.add_item(str(n),n)
	density_pick.item_selected.connect(func(i: int):
		var selected := board.group()
		if selected.size()==1: Game.plot_setting(selected[0],"density_order",i))
	density_row.add_child(density_pick)
	vb.add_child(density_row)
	vb.move_child(density_row,3)
	order_limits = _wrapped("")
	glossary.add_child(order_limits)
	yield_allies = _player_option(vb,"yield_allies","Yield to allied units",
		"Let allies pass through. Both units break ranks and risk +1 organization damage in melee until they reform. Stays on until unchecked.")
	seek_flanks = _player_option(vb,"snap","Seek exposed flanks",
		"On contact, wings turn in around exposed sides. Cohesion 10 keeps a shallow bend. Cohesion 1 lets soldiers range behind the enemy.")
	max_frontage = _player_option(vb,"max_frontage","Seek maximum frontage",
		"Spread rear ranks along the enemy line and around its ends. More soldiers can fight directly, but fewer remain behind to resist a push.")
	if gm:
		var debug := CheckBox.new()
		debug.text = "Show fragment links"
		debug.button_pressed = board.fragment_debug
		debug.toggled.connect(func(on: bool):
			board.fragment_debug = on
			board.queue_redraw())
		vb.add_child(debug)
		cb_auto_resolve = CheckBox.new()
		cb_auto_resolve.text = "Resolve as soon as every side in play has locked"
		cb_auto_resolve.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cb_auto_resolve.button_pressed = bool(Game.state.get("auto_resolve", true))
		cb_auto_resolve.toggled.connect(func(on: bool) -> void: Game.gm_set_auto_resolve(on))
		vb.add_child(cb_auto_resolve)
	if gm:
		glossary_button = _button("Glossary",_toggle_glossary)
		glossary_button.toggle_mode = true
		glossary_button.add_theme_stylebox_override("pressed",UiTheme.brush())
		vb.add_child(glossary_button)
		glossary.hide()
	vb.add_child(glossary)
	glossary.add_child(HSeparator.new())
	glossary.add_child(_wrapped("Buildings · Select one unit, then right-click a roof. Shift-click to mark several roofs first. Gold dots show fighting positions. Grey dots show reserves or overflow.",false))
	glossary.add_child(_wrapped(HELP_ORDERS,false))


func _physical_status(frame: Dictionary):
	var uid := board.sel_unit
	var unit: Dictionary = Game.state.units.get(uid,{})
	var ids := board.sel_ids.filter(func(id): return Game.state.units.has(id))
	var valid := not unit.is_empty() and not ids.is_empty()
	reform_button.disabled = not valid or board.reform_selection(uid).is_empty()
	reform_button.text = "Reform"
	physical_label.get_parent().visible = valid
	splinter_note.hide()
	inspect_title.text = "All units"
	inspect_side.visible = valid
	if not valid: return
	inspect_title.text = unit.name if ids.size()==1 else "%d units selected" % ids.size()
	var total := 0
	var strength := 0
	var count := 0
	var status := ""
	var team: String = unit.team
	var shape := ""
	for id in ids:
		var u: Dictionary = Game.state.units[id]
		var row: Dictionary = frame.get(id,board._rank_positions().get(id,{}))
		var data: Dictionary = row.get("physical",{})
		var n: int = row.p.size() if row.has("p") else u.soldiers
		var fragments: int = data.get("count",1)
		total += n
		strength += data.get("strength",n) if fragments>1 else n
		count += fragments
		var steps: Array = Game.get_orders(id).steps
		var state: String = row.get("rally","Regrouping" if fragments>1 else "Idle")
		if not steps.is_empty() and steps[0].has("regroup") and Game.state.phase in ["plot","paused"]: state = "Ordered"
		if Defs.is_routing(u): state = "Routing"
		status = state if status=="" or status==state else "Mixed"
		if team!=u.team: team = ""
		var planned: String = board.planned_unit(id).formation
		shape = planned if shape=="" or shape==planned else "mixed formations"
	inspect_side.text = "%s  ·  %s" % [Defs.TEAM_NAMES[team]+" army" if team!="" else "Multiple armies",shape.capitalize()]
	var moves: Array = Game.get_orders(uid).steps
	var queued: bool = not moves.is_empty() and moves[0].has("regroup")
	reform_button.text = "Cancel Reform" if queued else "Reform"
	reform_button.tooltip_text = "Gather eligible siblings around the selected unit." if unit.has("splinter_group_id") else "Gather around the main body using remaining movement."
	if reform_button.disabled: reform_button.tooltip_text = "Select one controllable field unit or related splinters."
	if status=="Idle": status = "Unavailable" if reform_button.disabled else "Available"
	physical_label.text = "%.1f%%\n%d / %d\n%d\n%d\n%s" % [100.0*strength/maxi(total,1),strength,total,count,total-strength,status]
	if unit.has("splinter_group_id"):
		splinter_note.show()
		var siblings := 0
		for other in Game.state.units.values():
			if Server.Soldiers.Splinters.related(unit,other): siblings += 1
		splinter_note.text = "Splinter %s  |  %d related units" % [String.chr(65+unit.splinter_index),siblings]
		if queued and Game.state.units.has(Game.get_orders(uid).get("reform_target_id",-1)):
			splinter_note.text += "\nRally at " + Game.state.units[Game.get_orders(uid).reform_target_id].name

func _process(_delta: float):
	if not is_instance_valid(rank_table): return
	var frame: Dictionary = board.rank_frame()
	var stamp: int = Game.rev*100000 + (int(board._tl_t*30) if board.playing else 0)
	if stamp==rank_stamp: return
	rank_stamp = stamp
	_physical_status(frame)
	var rows := [["Formation","Front","L","R","Rear","Mom."]]
	var shown := [true]
	var colors := [Color("ffdb76")]
	for uid in Game.state.units:
		var u: Dictionary = Game.state.units[uid]
		var c: Array = frame.get(uid,{}).get("counts",[0,0,0,0])
		var momentum: float = frame.get(uid,{}).get("momentum",u.momentum)
		rows.append([str(u.name).left(16)]+c+["%.2f" % momentum])
		shown.append(board.sel_ids.is_empty() or uid in board.sel_ids)
		colors.append(UiTheme.GOLD if uid in board.sel_ids else Defs.TEAM_COLORS[u.team].lightened(0.55))
	var index := 0
	for i in rows.size():
		for col in rank_table.columns:
			if rank_table.get_child_count()<=index:
				var cell := Label.new()
				cell.add_theme_font_size_override("font_size",14)
				if col==0:
					cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					cell.clip_text = true
				else: cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				rank_table.add_child(cell)
			var cell: Label = rank_table.get_child(index)
			cell.visible = shown[i]
			cell.text = str(rows[i][col])
			cell.add_theme_color_override("font_color",colors[i] if col==0 or i==0 else UiTheme.IVORY)
			index += 1
	for i in range(index,rank_table.get_child_count()): rank_table.get_child(i).visible = false

func _build_units(vb: VBoxContainer) -> void:
	unit_picker = UnitPicker.new()
	vb.add_child(unit_picker)
	unit_picker.template_selected.connect(func():
		board.select(-1)
		_refresh()
	)
	unit_picker.unit_list_changed.connect(_refresh, CONNECT_DEFERRED)
	var row := HFlowContainer.new()
	vb.add_child(row)
	for t: String in Defs.TEAMS:
		var team := t
		row.add_child(_button("Add %s" % Defs.TEAM_NAMES[team], func() -> void: _add_unit(team)))
	btn_dup = _button("Duplicate", func() -> void: Game.duplicate_unit(board.sel_unit))
	btn_del = _button("Delete", func() -> void: Game.delete_unit(board.sel_unit))
	row.add_child(btn_dup)
	row.add_child(btn_del)
	unit_hint = _wrapped("Shift-click to add or remove blocks, or drag a selection box. Drag any selected block to move them together. Right-drag to rotate (Ctrl snaps to 15 degrees). Click one block to edit it.")
	vb.add_child(unit_hint)
	var centre := CenterContainer.new()
	vb.add_child(centre)
	unit_preview = UnitPreview.new()
	centre.add_child(unit_preview)
	unit_scroll = ScrollContainer.new()
	unit_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	unit_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(unit_scroll)
	unit_form = Form.new()
	unit_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var fields := Defs.unit_fields()
	var command_fields := Server.Commanders.FIELDS.duplicate(true)
	for field in command_fields: field["command_only"] = true
	for i in fields.size():
		if fields[i].get("k")=="role":
			fields = fields.slice(0,i+1) + command_fields + fields.slice(i+1)
			break
	fields = Server.Soldiers.FIELDS + fields.filter(func(f): return f.get("k","")!="density")
	for field in fields:
		if field.get("k")=="magnitude": field.label = "Magnitude (edit to reset losses)"
	unit_form.setup(fields)
	unit_form.changed.connect(_on_unit_field)
	unit_scroll.add_child(unit_form)


func _build_terrain(vb: VBoxContainer) -> void:
	var row := HFlowContainer.new()
	vb.add_child(row)
	var group := ButtonGroup.new()
	for entry: Array in [["select", "Select"], ["rect", "Rectangle"], ["free", "Freehand"], ["erase_rect", "Erase box"], ["erase_free", "Erase freehand"]]:
		var b := Button.new()
		b.text = entry[1]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = entry[0] == "select"
		var id: String = entry[0]
		b.pressed.connect(func() -> void: board.zone_tool = id)
		terrain_controls.append(b)
		row.add_child(b)
	board.zone_tool = "select"
	var kind_row := HBoxContainer.new()
	vb.add_child(kind_row)
	var kl := Label.new()
	kl.text = "New area is"
	kind_row.add_child(kl)
	var kind := OptionButton.new()
	kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	kind.fit_to_longest_item = false
	for t in Defs.ZONE_TYPES:
		kind.add_item(Defs.ZONE_NAMES[t])
	kind.item_selected.connect(func(i: int) -> void: board.zone_type = Defs.ZONE_TYPES[i])
	kind.select(Defs.ZONE_TYPES.find(board.zone_type))
	kind_row.add_child(kind)
	terrain_controls.append(kind)
	vb.add_child(_wrapped("Pick Rectangle or Freehand and drag on the map to mark an area. Use Select to click an area and edit its numbers — Ctrl-click or drag a box to pick several, and Combine areas to merge them into one (they must all touch). Erase box or Erase freehand pare areas back, and Delete removes the selected areas. An erase that falls inside an area cannot cut a hole in it, so it does nothing; erase from the edge instead."))
	zone_scroll = ScrollContainer.new()
	zone_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	zone_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(zone_scroll)
	zone_form = Form.new()
	zone_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	zone_form.setup(Defs.zone_fields())
	zone_form.changed.connect(_on_zone_field)
	zone_scroll.add_child(zone_form)
	btn_zone_merge = _button("Combine areas (Ctrl+M)", func() -> void: board.merge_zones())
	vb.add_child(btn_zone_merge)
	btn_zone_del = _button("Delete area", func() -> void: Game.delete_zones(board.sel_zones))
	vb.add_child(btn_zone_del)


func _import_button(vb: VBoxContainer, label: String, action: String) -> void:
	var button := _button(label, _open_dialog.bind(action))
	terrain_controls.append(button)
	vb.add_child(button)


func _build_map(vb: VBoxContainer) -> void:
	# Everything on this tab goes in a scroll area: with the importers, the
	# alliance boxes and the notes, it is taller than the panel.
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(sc)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(col)
	vb = col
	_import_button(vb,"Load map image...","map")
	_import_button(vb,"Load terrain markers...","markers")
	_import_button(vb,"Import trees and forests...","read_trees")
	vb.add_child(_wrapped("Dark trees become Woods. Smaller yellow-green shrubs become Brush. Both slow movement, but Brush leaves sight clear."))
	_import_button(vb,"Import buildings only...","read_buildings")
	_import_button(vb,"Import terrain (advanced)...","read_map")
	vb.add_child(_wrapped("Import buildings only adds editable Building zones from a standard BlockMove map or a matching buildings-only layer. Use the original full-resolution image with the same crop as the board. Advanced terrain import also detects buildings, plus rough ground, rivers and rocks. Check closely spaced roofs after import."))
	vb.add_child(_wrapped("Terrain markers: paint the zones on a copy of the map, one colour per kind - yellow impassable, green rough, blue slope, red horrible, white or magenta height - then load that image here and the areas are made for you. Any shade of the colour will do, and a transparent background stays empty; black is left alone."))
	var row := HBoxContainer.new()
	vb.add_child(row)
	var l := Label.new()
	l.text = "Map width (MU, edge to edge)"
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	width_spin = SpinBox.new()
	width_spin.min_value = 1
	width_spin.max_value = 100000
	width_spin.custom_minimum_size.x = 96
	width_spin.value_changed.connect(_on_width)
	row.add_child(width_spin)
	var srow := HBoxContainer.new()
	vb.add_child(srow)
	var sl := Label.new()
	sl.text = "Units can see each other out to (MU, 0 = no fog of war)"
	sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	srow.add_child(sl)
	spot_spin = SpinBox.new()
	spot_spin.min_value = 0
	spot_spin.max_value = 100000
	spot_spin.custom_minimum_size.x = 96
	spot_spin.value_changed.connect(_on_spot)
	srow.add_child(spot_spin)
	map_info = _wrapped("")
	vb.add_child(map_info)
	vb.add_child(HSeparator.new())
	vb.add_child(_wrapped("Allies: tick a pair of sides and they treat one another as friends - march and see together, and never shoot or fight each other. Every pair left unticked are enemies. Alliances can be changed at any time, even between turns."))
	ally_boxes = []
	for i in Defs.TEAMS.size():
		for j in range(i + 1, Defs.TEAMS.size()):
			var a: String = Defs.TEAMS[i]
			var b: String = Defs.TEAMS[j]
			var cb := CheckBox.new()
			cb.text = "%s and %s are allies" % [Defs.TEAM_NAMES[a], Defs.TEAM_NAMES[b]]
			cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			var ta := a
			var tb := b
			cb.toggled.connect(func(on: bool) -> void: Game.gm_set_ally(ta, tb, on))
			vb.add_child(cb)
			ally_boxes.append([a, b, cb])
	vb.add_child(HSeparator.new())
	btn_save_scenario = _button("Save scenario...", func() -> void: _open_dialog("save"))
	vb.add_child(btn_save_scenario)
	vb.add_child(_button("Load scenario...", func() -> void: _open_dialog("load")))
	demo_button = _button("Place demo units", func() -> void: Game.load_demo())
	vb.add_child(demo_button)
	vb.add_child(_button("Rollback turn, back to plotting", func() -> void: Game.abort_to_plot()))
	map_status = _wrapped("", false)
	map_status.add_theme_color_override("font_color", Color(1.0, 0.7, 0.4))
	vb.add_child(map_status)
	vb.add_child(HSeparator.new())
	vb.add_child(_wrapped("A scenario is saved on this PC and loaded onto the server, so both sides play the same file. Everyone must be running the same build."))


# --------------------------------------------------------------- actions

func _on_lock_mine() -> void:
	if Game.role in Defs.TEAMS:
		Game.set_lock(Game.role, not Game.state["locked"][Game.role])


func _add_unit(team: String) -> void:
	var vs := board.get_viewport_rect().size
	var mp: Dictionary = Game.state["map"]
	var p := board.s2w(Vector2((vs.x - PANEL_W) * 0.5, vs.y * 0.5))
	p = Vector2(clampf(p.x, 0.0, mp["w"]), clampf(p.y, 0.0, mp["h"]))
	# The new block is selected when the server confirms it, on either path.
	Game.add_unit(team, p, unit_picker.profile())


func _on_unit_field(key: String, value: Variant) -> void:
	if Game.is_gm() and board.sel_unit < 0 and Game.state.phase == "plot" and not unit_picker.draft.is_empty():
		var draft := unit_picker.draft
		Defs.apply_unit_field(draft, key, value)
		for stat in ["org","morale","stamina","ammo","surplus"]:
			if key == stat + "_max": draft[stat] = value
		_refresh()
		return
	var uid := board.sel_unit
	if not Game.is_gm() or not Game.state["units"].has(uid):
		return
	Game.gm_set_unit_field(uid, key, value)


func _on_zone_field(key: String, value: Variant) -> void:
	var z := Game.find_zone(board.sel_zone)
	if not Game.is_gm() or z.is_empty():
		return
	Game.gm_set_zone_field(z["id"], key, value)


func _on_width(v: float) -> void:
	if not Game.is_gm():
		return
	Game.gm_set_map_width(v)


func _on_spot(v: float) -> void:
	if not Game.is_gm():
		return
	Game.gm_set_spot(v)


func _open_dialog(action: String) -> void:
	_dlg_action = action
	match action:
		"map":
			dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			dlg.title = "Choose a map image"
			dlg.filters = PackedStringArray(["*.png,*.jpg,*.jpeg,*.webp,*.bmp;Images"])
		"markers":
			dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			dlg.title = "Choose a terrain marker image"
			dlg.filters = PackedStringArray(["*.png,*.jpg,*.jpeg,*.webp,*.bmp;Images"])
		"read_map", "read_buildings", "read_trees":
			dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			dlg.title = "Choose a map or vegetation layer" if action=="read_trees" else "Choose a map or buildings layer" if action=="read_buildings" else "Choose a Block Move map to read terrain from"
			dlg.filters = PackedStringArray(["*.png,*.jpg,*.jpeg,*.webp,*.bmp;Images"])
		"save":
			dlg.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			dlg.title = "Save scenario"
			dlg.filters = PackedStringArray(["*.bmsave;BlockMove scenario"])
		"load":
			dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			dlg.title = "Load scenario"
			dlg.filters = PackedStringArray(["*.bmsave;BlockMove scenario"])
	dlg.popup_centered(Vector2i(900, 600))


func _on_file(path: String) -> void:
	var action := _dlg_action
	var status := map_status
	if not is_instance_valid(status):
		return
	if action == "map":
		if Game.state.phase != "plot":
			status.text = "Change maps during plotting."
			return
		var st := Game.state
		if st.map.has_image or not st.units.is_empty() or not st.zones.is_empty() or not st.orders.is_empty():
			var prompt := ConfirmationDialog.new()
			prompt.title = "Replace map artwork?"
			prompt.dialog_text = "Keep the %d x %d board, units, orders and terrain?\nThe picture will fit the existing board and may stretch.\nFor a different battlefield, cancel and start a blank game." % [st.map.w,st.map.h]
			prompt.ok_button_text = "Keep placements"
			status.add_child(prompt)
			prompt.canceled.connect(prompt.queue_free)
			prompt.confirmed.connect(func():
				prompt.queue_free()
				status.text = Game.load_map_image(path))
			prompt.popup_centered()
			return
	if action in ["map", "markers", "read_map", "read_buildings", "read_trees", "load"]:
		status.text = "Reading %s..." % path.get_file()
		await get_tree().process_frame
		if not is_instance_valid(status) or status != map_status:
			return
	var err := ""
	match action:
		"map":
			err = Game.load_map_image(path)
		"markers":
			err = Game.load_terrain_markers(path)
		"read_map", "read_buildings", "read_trees":
			err = await Game.load_terrain_from_map(path,action=="read_buildings",action=="read_trees")
		"save":
			if path.get_extension().to_lower() != "bmsave":
				path += ".bmsave"
			err = Game.save_scenario(path)
			if err == "":
				err = "Saved to %s" % path
		"load":
			err = Game.load_scenario(path)
			if err == "":
				err = "Sending %s to the server..." % path.get_file()
	if is_instance_valid(status) and status == map_status:
		status.text = err


# --------------------------------------------------------------- refresh

static func _num(v: float) -> String:
	return Defs.fmt_num(v)


func _unit_text(uid: int) -> String:
	var st: Dictionary = Game.state
	var u: Dictionary = st["units"][uid]
	var col: Color = Defs.TEAM_COLORS[u["team"]].lightened(0.45)
	var t := "[b][color=#%s]%s[/color][/b]\n%s\n" % [col.to_html(false), u["name"], Defs.unit_class(u).capitalize()]
	for key in ["org","morale","stamina"]:
		var title: String = "Organization" if key=="org" else key.capitalize()
		if key == "stamina": title += " · " + Defs.stamina_state(u)
		t += "%s [color=#ffe6a1]%s / %s[/color]\n" % [title,_num(u[key]),_num(u[key+"_max"])]
	var officer := Server.Commanders.source(u)
	if not officer.is_empty():
		t += "[color=#ffd574]Command · %s MU[/color]\n" % _num(officer.command_radius)
		if u.has("commander"):
			t += "Attached: %s\n" % officer.name
			if Game.get_orders(uid).get("detach",false):
				t += "Detaching at the start of movement.\n"
			elif Game.can_control(uid) and st.phase=="plot":
				t += "Right-click this unit to detach.\n"
		else:
			var target: int = Game.get_orders(uid).get("attach",-1)
			t += ("Joining %s\n" % st.units[target].name) if st.units.has(target) else "Right-click a unit on your side to attach.\n"
		t += "Rally %s · Coordination %s · Soothe %s\n" % [_num(officer.rally),_num(officer.coordination),_num(officer.soothe)]
		t += "Shock %s org / %s morale · Hold %s\n" % [_num(officer.shock_org),_num(officer.shock_mor),_num(officer.hold)]
	if u["role"] == "missile":
		var shape := Server.Soldiers.layout(u,board._ppm())
		var volley := Server.Soldiers.volley(u,shape.widths)
		t += "[color=#8bd8ff]Shooting · %s[/color]\n" % volley.summary
		var ammo := float(u.get("ammo", 0.0))
		if ammo <= 0.0:
			t += "[color=#ff8866]Ammo 0 / %s[/color] (out of ammo: it cannot shoot until it is resupplied)\n" % _num(u.get("ammo_max", 0.0))
		else:
			t += "[color=#e8cf6a]Ammo %s / %s[/color] (1 is spent on any turn it fires)\n" % [_num(ammo), _num(u.get("ammo_max", 0.0))]
	t += "[color=#e6c35c]Initiative %s[/color] (the quicker block sets the suggested order)\n" % _num(u.get("initiative", 0.0))
	var cas := int(u.get("casualties", 0))
	var mag := maxi(int(u.get("magnitude", 3)), 1)
	var cas_col := "#ff6666" if cas >= mag - 1 else "#c8b070"
	t += "[color=%s]Casualties %d of %d[/color]" % [cas_col, cas, mag]
	t += "  ·  1 soldier\n" if u.soldiers==1 else "  ·  %d soldiers\n" % u.soldiers
	t += "Mass %.2f  |  Momentum %.2f  |  Gain %.2f / MU\n" % [u.mass,u.momentum,u.acceleration]
	var brace := float(u.get("brace", Server.Soldiers.DEFAULTS.brace))
	t += "Brace %.2f  |  Anti-cavalry %.2f  |  Charge bonus %.2f\n" % [brace,u.get("anti_cavalry",0.0),u.get("charge_bonus",0.0)]
	t += "Magnitude %d  ·  %d lost  ·  %d%% damage\n" % [mag,u.magnitude_lost,roundi(Server.Soldiers.damage_scale(u)*100)]
	t += "%s  ·  Density %s  ·  Cohesion %d\n" % [str(u.formation).capitalize(),_num(Server.Soldiers.density(u)),Server.Soldiers.cohesion(u)]
	t += "Each marker costs %s%% of starting strength at this magnitude.\n" % snappedf(25.0/mag,0.01)
	t += "[color=#c8b070]Quality %d[/color] (how good the troops are)\n" % int(u.get("quality", 3))
	var is_wagon := str(u.get("role", "melee")) == "wagon"
	if is_wagon or bool(u.get("supply", false)):
		var surplus := float(u.get("surplus", 0.0))
		var kind := "Supply wagon" if is_wagon else "Carries supplies"
		t += "[color=#7ee8a2]%s: radius %s MU, surplus %s / %s[/color]%s\n" % [
			kind, _num(u.get("supply_radius", 0.0)), _num(surplus), _num(u.get("surplus_max", 0.0)),
			" - empty" if surplus <= 0.0 else " (1 spent per block refilled)"]
	var run_mu := float(u.get("run_mu", 0.0))
	if run_mu > 0.05:
		t += "[color=#8fd0ff]Has moved %s MU without stopping[/color] (for judging a charge)\n" % _num(run_mu)
	var pace := Defs.stamina_factor(u)
	t += "Move %s MU · Speed %s MU/s\n" % [_num(u.move*pace),_num(u.speed*pace)]
	t += "Back %s MU · %s MU/s · Turn %s MU per 90°\n" % [_num(u.back*pace),_num(u.back_speed*pace),_num(u.turn_cost)]
	if pace<1.0:
		t += "[color=#ffb36b]Stamina penalty: −%s%% movement and speed[/color]\n" % _num((1.0-pace)*100.0)
	var raid_order := Game.get_orders(uid)
	if raid_order.has("harass") or raid_order.has("harass_any") or raid_order.has("h_status"):
		var mode := " at Will" if raid_order.has("harass_any") else (" (%d targets)" % raid_order.harass.size() if raid_order.has("harass") else " complete")
		t += "Harass%s: %s\n" % [mode,raid_order.get("h_status","Seeking opportunity")]
	if Defs.is_routing(u):
		t += "[color=#ff9944][b]ROUTING[/b]: out of morale. It ignores orders and runs from the enemy next turn.[/color]\n"
	elif str(u.get("formation", "line")) == "square":
		t += "[color=#7ff0ff]Square holds position. Ctrl + right-drag to resize in place. Two ranks face out on each side.[/color]\n"
	elif str(u.get("formation", "line")) == "wedge":
		t += "Right-click an enemy in contact to engage with idle soldiers.\n"
		t += "[color=#7ff0ff]Wedge concentrates the push at its tip. Momentum, density and supporting ranks affect penetration.[/color]\n"
	elif Game.can_control(uid) or (Game.is_gm() and st["phase"] == "plot"):
		var s := board.order_summary(uid)
		var charge: int = Game.get_orders(uid).get("charge", -1)
		if charge >= 0:
			t += ("Chase: %s\n" if Game.get_orders(uid).get("chase",false) else "Charge: %s\n") % (st["units"][charge]["name"] if st["units"].has(charge) else "target out of sight")
		elif u["role"] == "melee":
			t += "Right-click to charge, chase or engage an enemy already in contact.\n"
		if int(s.get("checkpoints", 0)) > 0:
			t += "Plotted: %d checkpoint(s), %s MU left" % [int(s["checkpoints"]), _num(s["move_left"])]
			if float(s["stam"]) > 0.05:
				t += ", costs %s stamina" % _num(s["stam"])
			t += "\n"
		elif charge < 0 and not raid_order.has("harass") and not raid_order.has("harass_any"):
			t += "No move plotted.\n"
		if u["role"] == "missile":
			var fire: Dictionary = Game.get_orders(uid).get("fire", {})
			var plan := Game.get_orders(uid)
			if plan.get("skirmish",false): t += "Skirmish: %s\n" % plan.get("sk_status","Ready")
			match fire.get("mode", "none"):
				"target":
					var names := PackedStringArray()
					for tid in fire.get("targets",[fire.target]):
						names.append(st.units[tid].name if st.units.has(tid) else "out of sight")
					t += "Fire: targeting %s\n" % ", ".join(names)
				"area":
					t += "Fire: overwatching an area\n"
				"at_will":
					t += "Fire: at will\n"
				_:
					t += "Fire: holding fire\n"
			if fire.get("mode", "none") != "none" and float(u.get("ammo", 0.0)) <= 0.0:
				t += "[color=#ff8866]It is out of ammo, so it will not shoot.[/color]\n"
	return t


func _selection_is_one_group() -> bool:
	var ids: Array = board.group().duplicate()
	ids.sort()
	if ids.size() < 2:
		return false
	var g: Array = Game.group_members(ids[0]).duplicate()
	g.sort()
	return g == ids


func _group_text() -> String:
	var st: Dictionary = Game.state
	var ids: Array = board.sel_ids
	var t := "[b]%d blocks selected[/b]\n" % ids.size()
	var plotted := 0
	var shooters := 0
	for uid: int in ids:
		if not st["units"].has(uid):
			continue
		var u: Dictionary = st["units"][uid]
		var col: Color = Defs.TEAM_COLORS[u["team"]].lightened(0.45)
		var tag := "  [color=#ffdd55](main)[/color]" if uid == board.sel_unit else ""
		t += "[color=#%s]%s[/color]%s\n" % [col.to_html(false), u["name"], tag]
		if not Game.get_orders(uid)["steps"].is_empty():
			plotted += 1
		if u["role"] == "missile":
			shooters += 1
	t += "\n%d of %d have a move plotted." % [plotted, ids.size()]
	if _selection_is_one_group():
		t += "\n[color=#7ff0ff]Grouped: they move together and keep their shape. Ctrl+G breaks the group up.[/color]"
	if shooters > 0:
		t += "\n%d missile block(s): T, O, V and H order them all at once." % shooters
	var locked := board.group().size() < ids.size()
	if locked:
		t += "\n[color=#ff9944]Some of these cannot take orders now.[/color]"
	return t


func _choose_player(index: int) -> void:
	if index >= 0:
		allowance.value = adjustment_player.get_item_metadata(index)


func _refresh_pause() -> void:
	var phase: String = Game.state["phase"]
	var paused := phase == "paused"
	var moving := phase in ["move","pursue"]
	pause_button.visible = moving and (Game.is_gm() or Game.role in Defs.TEAMS)
	if paused or phase in ["missile","melee"]:
		pause_button.visible = Game.is_gm() and (paused or Game.state.get("movement_paused",false))
	pause_button.text = "Resume" if paused else "Pause"
	if paused and Game.is_gm() and _shown_pause != Game.state["pause_id"]:
		_shown_pause = Game.state["pause_id"]
		tabs.current_tab = 0
	adjustments_label.text = "Number of Adjustments: unlimited" if Game.is_gm() else "Number of Adjustments: %d left" % Game.my_adjustments()
	if not Game.is_gm():
		return
	pause_after.set_pressed_no_signal(Game.state.get("pause_after", true))
	var key := str(Game.peer_list)
	if key == _peer_key:
		return
	_peer_key = key
	var previous := adjustment_player.get_selected_id()
	adjustment_player.clear()
	for p: Dictionary in Game.peer_list:
		if not p.has("id") or p["role"] not in Defs.TEAMS:
			continue
		var label := "%s (%s)  %d/%d left" % [p["name"], p["role"], p["left"], p["limit"]]
		adjustment_player.add_item(label, p["id"])
		adjustment_player.set_item_metadata(adjustment_player.item_count - 1, p["limit"])
		if previous == p["id"]:
			adjustment_player.select(adjustment_player.item_count - 1)
	adjustment_player.disabled = adjustment_player.item_count == 0
	allowance.get_parent().visible = not adjustment_player.disabled
	adjustment_player.text = "No players connected" if adjustment_player.disabled else adjustment_player.get_item_text(adjustment_player.selected)
	_choose_player(adjustment_player.selected)


func _refresh_transfer() -> void:
	if is_instance_valid(hud) and is_instance_valid(banner):
		banner.text = _banner_text()


func _banner_text() -> String:
	var status := Game.transfer_status()
	if not status.is_empty():
		return status
	var st: Dictionary = Game.state
	var h := board.hint()
	if h != "":
		return h
	var locked: Dictionary = st["locked"]
	match st["phase"]:
		"paused":
			if st["budgets"].is_empty():
				return "Paused  |  Movement complete  |  Waiting for GM"
			return "Paused  |  Right-click a unit to alter orders  |  Unlimited adjustments" if Game.is_gm() else "Paused  |  Right-click a unit to alter orders  |  %d left" % Game.my_adjustments()
		"plot":
			if Game.is_gm():
				var played := {}
				for p: Dictionary in Game.peer_list:
					var pr: String = p["role"]
					if pr in Defs.TEAMS:
						played[pr] = true
				if played.is_empty():
					for uid_k: int in st["units"]:
						var ut: String = st["units"][uid_k]["team"]
						if ut in Defs.TEAMS:
							played[ut] = true
				var all := not played.is_empty()
				for t: String in played:
					if not locked[t]:
						all = false
				if all:
					return "Every side in play is locked in. Press Resolve turn."
				return ""
			if Game.role in Defs.TEAMS:
				if locked[Game.role]:
					return "Orders locked. Waiting for the turn to resolve."
				return "Plot your orders, then lock them in."
			return "The sides are plotting orders."
		"calculating":
			return "Orders locked. Calculating movement…"
		"move":
			return "All units are moving..."
		"pursue":
			return "Pursuit: units finish their remaining moves..."
		"missile":
			if not Game.is_gm():
				return "The Game Master is resolving missile fire."
			var n := Game.pending_shooters().size()
			var count_text := "1 unit needs to shoot" if n == 1 else "%d units need to shoot" % n
			if st.get("movement_paused", false):
				return "Movement paused   |   " + count_text + "   |   Review all or select shooters"
			return count_text + "   |   Click, Shift-click or drag over gold units."
		"melee":
			var count := Game.pending_melees().size()
			if Game.is_gm():
				return ("Movement paused  |  " if st.get("movement_paused", false) else "") + "%d pending. Click a red fight." % count
			return "The Game Master is resolving melee."
		"recover":
			return "Review recovery." if Game.is_gm() else "The Game Master is resolving recovery."
	return ""


func _refresh_shooting() -> void:
	if not is_instance_valid(shooting_bar) or not is_instance_valid(board):
		return
	board.reviewing_shots = missile.visible
	shooting_bar.visible = Game.is_gm() and Game.state.get("phase") == "missile" and not missile.visible
	var count := board.selected_shooters.size()
	review_selected.disabled = count == 0
	review_selected.text = "Resolve selected (%d)" % count


func _refresh() -> void:
	if hud == null or Game.role == "":
		return
	var st: Dictionary = Game.state
	var phase: String = st["phase"]
	var locked: Dictionary = st["locked"]
	var gm := Game.is_gm()
	var plotting := phase == "plot"

	lbl_turn.text = "  Turn %d  -  %s" % [int(st["turn"]), Defs.PHASE_NAMES[phase]]
	if plotting:
		var bits: Array = []
		for t: String in Defs.TEAMS:
			bits.append("%s: %s" % [Defs.TEAM_NAMES[t], "locked" if locked[t] else "plotting"])
		lbl_locks.text = "   ".join(bits)
	else:
		lbl_locks.text = ""
	lbl_locks.tooltip_text = lbl_locks.text
	var names: Array = []
	for p: Dictionary in Game.peer_list:
		names.append("%s (%s)" % [p["name"], "GM" if p["role"] == "gm" else Defs.TEAM_NAMES.get(p["role"], "watching")])
	lbl_players.text = ", ".join(names)
	lbl_players.tooltip_text = lbl_players.text

	if Game.role in Defs.TEAMS:
		btn_lock.text = "Unlock orders" if locked[Game.role] else "Lock in orders"
		btn_lock.visible = plotting
		btn_lock.disabled = not plotting
	for t: String in Defs.TEAMS:
		var lb: Button = lock_btns[t]
		lb.text = "Unlock %s" % Defs.TEAM_NAMES[t] if locked[t] else "Lock %s" % Defs.TEAM_NAMES[t]
		lb.visible = gm and plotting
		lb.disabled = not plotting
	btn_resolve.disabled = not plotting
	btn_resolve.visible = gm and plotting
	_refresh_pause()
	if gm and is_instance_valid(btn_save_scenario):
		btn_save_scenario.disabled = not plotting
		btn_save_scenario.tooltip_text = "" if plotting else "Finish or roll back the turn before saving."
	banner.text = _banner_text()

	var uid := board.sel_unit
	var has_unit: bool = st["units"].has(uid)
	rank_stamp = -1
	if is_instance_valid(physical_label): _physical_status(board.rank_frame())
	var who := Defs.allies_text(st.get("allies", []))
	lbl_allies.text = "Allies: %s" % who if who != "" else "Every side is against every other."
	var grp: Array = board.group()
	if board.sel_ids.size() > 1:
		info.text = _group_text()
	elif has_unit:
		info.text = _unit_text(uid)
	else:
		info.text = "[color=#b0b0b0]No block selected.[/color]"
	btn_undo.disabled = grp.is_empty()
	btn_clear.disabled = grp.is_empty()
	btn_select_all.disabled = not (Game.state["phase"] == "plot")
	btn_group.disabled = grp.size() < 2
	btn_group.text = "Ungroup" if _selection_is_one_group() else "Group"
	var any_missile := false
	for gid: int in grp:
		if st["units"][gid]["role"] == "missile":
			any_missile = true
	for action in fire_actions: action.disabled = not any_missile
	form_row.hide()
	formation_pick.disabled = grp.is_empty()
	if not grp.is_empty():
		var ref_uid: int = board.sel_unit if board.sel_unit in grp else grp[0]
		var want: String = str(board.planned_unit(ref_uid).get("formation","line"))
		for i in formation_pick.item_count:
			if formation_pick.get_item_metadata(i) == want:
				formation_pick.select(i)
				break
	if is_instance_valid(density_pick):
		density_row.hide()
		order_limits.visible = not grp.is_empty()
		order_limits.text = "Formation changes cost 1 MU per unit."
		if grp.size()==1:
			var id: int = grp[0]
			var planned := board.planned_unit(id)
			var cap := Server.Soldiers.org_cap(planned)
			var summary := board.order_summary(id)
			for i in 11: density_pick.set_item_disabled(i,i>cap)
			density_pick.select(roundi(Server.Soldiers.density(planned)))
			var steps: Array = Game.get_orders(id).steps
			var room: bool = summary.move_left>=0.99999 or (not steps.is_empty() and steps[-1].has("shape_order"))
			var engaging: bool = not steps.is_empty() and steps[0].has("engage")
			var restricted: bool = engaging or Game.get_orders(id).has("charge")
			formation_pick.disabled = restricted or not room
			density_pick.disabled = restricted or not board._walk(id,steps).complete
			order_limits.text = "1 MU per switch  ·  %s MU left\nDensity and cohesion limit %d/10" % [_num(summary.move_left),cap]
			if steps.any(Server.Soldiers.is_action):
				var sequence := PackedStringArray()
				for step in steps:
					if step.has("shape_order"): sequence.append(str(step.shape_order).capitalize())
					elif step.has("brace_order"): sequence.append("Brace")
					elif step.has("density_order"): sequence.append("Density %d" % step.density_order)
					elif step.has("reform"): sequence.append("Reform")
					else: sequence.append("Move" if step.face==null else "Face")
				order_limits.text += "\n"+" → ".join(sequence)
			if engaging:
				order_limits.text = Server.Soldiers.Engage.label(steps[0],st.units)
				order_limits.text += "\nRepeats each turn. Backspace cancels."
			elif restricted: order_limits.text += "\nClear charge or chase to change settings."
			elif not room: order_limits.text += "\nShorten the route to change formation."
			if st.units[id].role=="commander":
				form_row.visible = false
				density_row.visible = false
				order_limits.text = "Right-click a friendly unit to attach."
				if Game.get_orders(id).has("attach"):
					order_limits.text = "Marching to attach · Backspace cancels"
	play_orders.refresh()
	if cb_auto_resolve != null:
		var want_auto := bool(st.get("auto_resolve", true))
		if cb_auto_resolve.button_pressed != want_auto:
			cb_auto_resolve.set_pressed_no_signal(want_auto)

	if gm:
		var editing: bool = st.phase == "plot"
		unit_picker.set_source(uid if has_unit and grp.size() == 1 and editing else -1, editing)
		var template := not has_unit and not unit_picker.draft.is_empty()
		unit_scroll.visible = (has_unit or template) and editing
		unit_preview.visible = has_unit or template
		for button: Button in btn_dup.get_parent().get_children():
			button.disabled = not editing
		btn_dup.disabled = not editing or not has_unit
		btn_del.disabled = btn_dup.disabled
		demo_button.disabled = not editing
		width_spin.editable = editing
		if has_unit or template:
			var display: Dictionary = unit_picker.draft if template else st.units[uid]
			unit_hint.text = ("Template · " + unit_picker.unit.text + "  |  Add uses these stats. Save as… to keep edits.") if template else ("Board unit · " + display.name + "  #" + str(uid))
			unit_preview.set_unit(display)
			if display.formation=="square":
				display = display.duplicate()
				display.w = Server.Soldiers.Geometry.span(display).x
				display.d = display.w
			if display.has("commander"):
				display = display.duplicate()
				for stat in Server.Commanders.DEFAULTS: display[stat] = display.commander[stat]
			unit_form.set_data(display)
			unit_form.set_template_mode(template)
		else:
			unit_hint.text = "Choose a template or click a block to edit its stats. Shift-click to select multiple blocks."
		var z := Game.find_zone(board.sel_zone)
		for control in terrain_controls: control.disabled = not editing
		zone_scroll.visible = editing and not z.is_empty()
		btn_zone_del.disabled = not editing or z.is_empty()
		var zone_count: int = board.sel_zones.size()
		btn_zone_del.text = "Delete area" if zone_count < 2 else "Delete %d areas" % zone_count
		btn_zone_merge.disabled = not editing or zone_count < 2
		btn_zone_merge.text = "Combine areas (Ctrl+M)" if zone_count < 2 else "Combine %d areas (Ctrl+M)" % zone_count
		if not z.is_empty():
			zone_form.set_data(z)
		var mp: Dictionary = st["map"]
		if not is_equal_approx(width_spin.value, float(mp["width_mu"])):
			width_spin.set_value_no_signal(float(mp["width_mu"]))
		if not is_equal_approx(spot_spin.value, float(mp.get("spot_mu", 0.0))):
			spot_spin.set_value_no_signal(float(mp.get("spot_mu", 0.0)))
		for entry: Array in ally_boxes:
			var box: CheckBox = entry[2]
			var want := Defs.allied(st.get("allies", []), entry[0], entry[1])
			if box.button_pressed != want:
				box.set_pressed_no_signal(want)
		var ppm := float(mp["w"]) / maxf(float(mp["width_mu"]), 0.001)
		map_info.text = "%s, %d x %d pixels.\n1 MU = %.1f pixels. The map is %s MU wide and %s MU tall." % [
			"Map image loaded" if Game.map_texture != null else "No map image yet",
			int(mp["w"]), int(mp["h"]), ppm, _num(mp["width_mu"]), _num(float(mp["h"]) / ppm)]

	var lg: Array = st["log"]
	log_box.get_parent().visible = not lg.is_empty()
	var key := "%d:%s" % [lg.size(), lg[lg.size() - 1] if not lg.is_empty() else ""]
	if key != _log_key:
		_log_key = key
		log_box.text = "\n".join(lg)

	melee.refresh()
	missile.refresh()
	_refresh_shooting()
	recovery.refresh()
