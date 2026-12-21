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
const BreakthroughPopup = preload("res://scripts/ui/breakthrough_popup.gd")
const UiTheme = preload("res://scripts/ui/theme.gd")

const PANEL_W := 350.0
const TAB_MODES: Array[String] = ["orders", "units", "terrain", "none"]

const HELP_ORDERS := """Orders
 - Click one of your blocks to select it.
 - Several blocks: drag a box over them, or Shift-click or Ctrl-click to add or remove one. Select all picks your whole side.
 - Ctrl+G groups the selected blocks into a formation, and breaks up one they already form. A grouped block is ordered with the rest of its formation: they keep their shape and the whole group stops short together.
 - Ctrl+L welds the selected blocks into one body. They must all be touching; from then on, drag any one of them and the whole cluster moves and turns as one, keeping its shape.
 - Drag from a block, or from its last ghost, to plot a move. The block turns to face the way it travels. A selected group moves together and keeps its shape, stopping short if any block cannot make the full distance.
 - Hold Shift while dragging to back up instead.
 - Select melee blocks and right-click an enemy to charge. Right-click your block while paused to alter orders.
 - Right-drag to set the facing at the last checkpoint. Hold Ctrl to snap to 15 degrees. A group all faces the same way.
 - A standing group instead pivots: the block you turn stays where it is and turns, and the rest swing round it, so the formation keeps its shape. It stops short together if a block cannot make the swing.
 - Backspace undoes the last step. Delete clears the move.
 - T, O, V and H give a target, an overwatch area, fire at will or hold fire to every selected missile block. A missile block spends 1 ammo on any turn it fires, and a supply wagon tops friends back up.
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
var btn_weld: Button
var fire_box: VBoxContainer
var form_row: HBoxContainer
var formation_pick: OptionButton
var cb_auto_resolve: CheckBox

var unit_form: Form
var unit_preview: UnitPreview
var unit_scroll: ScrollContainer
var unit_hint: Label
var btn_dup: Button
var btn_del: Button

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
var breakthrough: BreakthroughPopup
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
	for aid: String in ["showcase", "netcheck", "inputcheck", "rulecheck", "flowcheck"]:
		if args.has(aid):
			var helper: RefCounted = load("res://tests/%s.gd" % aid).new()
			set_meta(aid, helper)
			helper.run(self, args)


func _on_session_started() -> void:
	lobby.visible = false
	_build_hud()
	board.fit_view()
	_refresh()


func _on_session_ended(reason: String) -> void:
	if hud != null:
		hud.queue_free()
		hud = null
	map_status = null
	cb_auto_resolve = null
	board.reset_session()
	lobby.visible = true
	lobby.set_status(reason)


func _on_notice(text: String) -> void:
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
		lbl_server.text = "Local game (no server)"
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
	hb.add_child(lbl_locks)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(spacer)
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
	side.offset_top = 44
	side.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	hud.add_child(side)
	var play := _tab("Play")
	_build_play(play, gm)
	if gm:
		tabs = TabContainer.new()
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
		tabs.tab_changed.connect(func(i: int) -> void: board.set_mode(TAB_MODES[i]))
	else:
		tabs = null
		side.add_child(play.get_parent())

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
	log_box = RichTextLabel.new()
	log_box.scroll_following = true
	log_box.add_theme_font_size_override("normal_font_size", 13)
	log_panel.add_child(log_box)
	_log_key = ""

	# Combat pop-ups, centred over the map area
	melee = MeleePopup.new()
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
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	shooting_bar.add_child(actions)
	actions.add_child(_button("Resolve all shooting", func() -> void: missile.review(Game.pending_shooters())))
	review_selected = _button("Resolve selected", func() -> void: missile.review(board.selected_shooters))
	actions.add_child(review_selected)
	missile.visibility_changed.connect(_refresh_shooting)
	recovery = RecoveryPopup.new()
	breakthrough = BreakthroughPopup.new()
	for p: Control in [melee, missile, recovery, breakthrough]:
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
	_update_server_label()

	dlg = FileDialog.new()
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.use_native_dialog = true
	dlg.file_selected.connect(_on_file)
	hud.add_child(dlg)

	board.set_mode("orders")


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
	vb = col
	adjustments_label = Label.new()
	vb.add_child(adjustments_label)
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
	info.custom_minimum_size.y = 120
	vb.add_child(info)
	var row := HFlowContainer.new()
	vb.add_child(row)
	btn_undo = _button("Undo step", func() -> void: board.undo_step())
	btn_clear = _button("Clear move", func() -> void: board.clear_orders())
	row.add_child(btn_undo)
	row.add_child(btn_clear)
	btn_select_all = _button("Select all", func() -> void: board.select_all_of_side())
	row.add_child(btn_select_all)
	btn_group = _button("Group (Ctrl+G)", func() -> void: board.toggle_group())
	row.add_child(btn_group)
	btn_weld = _button("Weld (Ctrl+L)", func() -> void: board.toggle_weld())
	row.add_child(btn_weld)
	lbl_allies = _wrapped("")
	vb.add_child(lbl_allies)
	fire_box = VBoxContainer.new()
	fire_box.add_theme_constant_override("separation", 4)
	vb.add_child(fire_box)
	var fire_row := HBoxContainer.new()
	fire_box.add_child(fire_row)
	fire_row.add_child(_button("Target (T)", func() -> void: board.start_fire_pick("target")))
	fire_row.add_child(_button("Overwatch (O)", func() -> void: board.start_fire_pick("area")))
	var fire_row2 := HBoxContainer.new()
	fire_box.add_child(fire_row2)
	fire_row2.add_child(_button("At will (V)", func() -> void: board.fire_at_will()))
	fire_row2.add_child(_button("Hold (H)", func() -> void: board.hold_fire()))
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
	if gm:
		cb_auto_resolve = CheckBox.new()
		cb_auto_resolve.text = "Resolve as soon as every side in play has locked"
		cb_auto_resolve.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cb_auto_resolve.button_pressed = bool(Game.state.get("auto_resolve", true))
		cb_auto_resolve.toggled.connect(func(on: bool) -> void: Game.gm_set_auto_resolve(on))
		vb.add_child(cb_auto_resolve)
	vb.add_child(HSeparator.new())
	vb.add_child(_wrapped(HELP_ORDERS))


func _build_units(vb: VBoxContainer) -> void:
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
	unit_form.setup(Defs.unit_fields())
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
	vb.add_child(_button("Load map image...", func() -> void: _open_dialog("map")))
	vb.add_child(_button("Load terrain markers...", func() -> void: _open_dialog("markers")))
	vb.add_child(_button("Import terrain (advanced)...", func() -> void: _open_dialog("read_map")))
	vb.add_child(_wrapped("Import terrain (advanced): give it a standard Block Move map and it reads the terrain out of the art itself - woods and orchards become rough, buildings rough, rivers and loose rock impassable. Roads, fields and open ground are left alone. It is a reading of a painting rather than a survey, so check what it found and correct what it got wrong."))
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
	vb.add_child(_button("Place demo units", func() -> void: Game.load_demo()))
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
	Game.add_unit(team, p)


func _on_unit_field(key: String, value: Variant) -> void:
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
		"read_map":
			dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			dlg.title = "Choose a Block Move map to read terrain from"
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
	if action in ["map", "markers", "read_map", "load"]:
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
		"read_map":
			err = Game.load_terrain_from_map(path)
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
	t += "[color=#55dd66]Organization %s / %s[/color]\n" % [_num(u["org"]), _num(u["org_max"])]
	t += "[color=#6f9bff]Morale %s / %s[/color]\n" % [_num(u["morale"]), _num(u["morale_max"])]
	t += "[color=#ff6666]Stamina %s / %s[/color]\n" % [_num(u["stamina"]), _num(u["stamina_max"])]
	if u["role"] == "missile":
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
	t += " (at %d it is cut down 25%% and its magnitude falls)\n" % mag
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
	t += "Move %s MU, back %s MU, turn costs %s MU per 90 degrees\n" % [_num(u["move"]), _num(u["back"]), _num(u["turn_cost"])]
	var mates: Array = Game.weld_members(uid)
	if mates.size() >= 2:
		t += "[color=#d9a0ff]Welded with %d other block(s): they move and turn as one body.[/color]\n" % (mates.size() - 1)
		var routing := 0
		for m: int in mates:
			if st["units"].has(m) and m != uid and Defs.is_routing(st["units"][m]):
				routing += 1
		if routing > 0:
			t += "[color=#d9a0ff]%d of them is routing, so it cannot be ordered with the rest.[/color]\n" % routing
	if Defs.is_routing(u):
		t += "[color=#ff9944][b]ROUTING[/b]: out of morale. It ignores orders and runs from the enemy next turn.[/color]\n"
	elif str(u.get("formation", "line")) == "square":
		t += "[color=#7ff0ff]Square: it holds its ground and cannot move, and fights and is struck on every side as a front.[/color]\n"
	elif str(u.get("formation", "line")) == "wedge":
		t += "[color=#7ff0ff]Wedge: it drives into the block in front of it, as far as that block's back.[/color]\n"
	elif Game.can_control(uid) or (Game.is_gm() and st["phase"] == "plot"):
		var s := board.order_summary(uid)
		var charge: int = Game.get_orders(uid).get("charge", -1)
		if charge >= 0:
			t += "Charge: %s\n" % (st["units"][charge]["name"] if st["units"].has(charge) else "target out of sight")
		elif u["role"] == "melee" and Game.weld_members(uid).is_empty():
			t += "Right-click an enemy to charge.\n"
		if int(s.get("checkpoints", 0)) > 0:
			t += "Plotted: %d checkpoint(s), %s MU left" % [int(s["checkpoints"]), _num(s["move_left"])]
			if float(s["stam"]) > 0.05:
				t += ", costs %s stamina" % _num(s["stam"])
			t += "\n"
		else:
			t += "No move plotted.\n"
		if u["role"] == "missile":
			var fire: Dictionary = Game.get_orders(uid).get("fire", {})
			match fire.get("mode", "none"):
				"target":
					var tid: int = fire["target"]
					t += "Fire: targeting %s\n" % (st["units"][tid]["name"] if st["units"].has(tid) else "nobody")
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


func _selection_is_one_weld() -> bool:
	var ids: Array = board.group().duplicate()
	ids.sort()
	if ids.size() < 2:
		# One block on its own: the only thing Ctrl+L can do is let it out.
		return ids.size() == 1 and Game.weld_members(ids[0]).size() >= 2
	var w: Array = Game.weld_members(ids[0]).duplicate()
	w.sort()
	return w == ids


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
	if _selection_is_one_weld():
		t += "\n[color=#d9a0ff]Welded: they move and turn as one body. Ctrl+L breaks the weld up.[/color]"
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
	pause_button.visible = Game.is_gm() if paused else (phase in ["move", "pursue", "breakthrough"] or Game.state.get("movement_paused", false))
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
		"move":
			return "All units are moving..."
		"pursue":
			return "Pursuit: broken blocks flee and the rest finish their moves..."
		"breakthrough":
			return "Review the breakthrough." if Game.is_gm() else "The Game Master is ruling on a breakthrough."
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
	btn_group.text = "Ungroup (Ctrl+G)" if _selection_is_one_group() else "Group (Ctrl+G)"
	btn_weld.disabled = grp.is_empty() or (grp.size() < 2 and not _selection_is_one_weld())
	btn_weld.text = "Unweld (Ctrl+L)" if _selection_is_one_weld() else "Weld (Ctrl+L)"
	var any_missile := false
	for gid: int in grp:
		if st["units"][gid]["role"] == "missile":
			any_missile = true
	fire_box.visible = any_missile
	form_row.visible = not grp.is_empty()
	formation_pick.disabled = grp.is_empty()
	if not grp.is_empty():
		var ref_uid: int = board.sel_unit if board.sel_unit in grp else grp[0]
		var want: String = str(st["units"][ref_uid].get("formation", "line"))
		for i in formation_pick.item_count:
			if formation_pick.get_item_metadata(i) == want:
				formation_pick.select(i)
				break
	if cb_auto_resolve != null:
		var want_auto := bool(st.get("auto_resolve", true))
		if cb_auto_resolve.button_pressed != want_auto:
			cb_auto_resolve.set_pressed_no_signal(want_auto)

	if gm:
		var paused := bool(st.get("movement_paused", false))
		unit_scroll.visible = has_unit and not paused
		unit_preview.visible = has_unit
		btn_dup.disabled = not has_unit or paused
		btn_del.disabled = not has_unit or paused or st["phase"] in ["move", "breakthrough", "pursue"]
		if has_unit:
			unit_form.set_data(st["units"][uid])
			unit_preview.set_unit(st["units"][uid])
		var z := Game.find_zone(board.sel_zone)
		zone_scroll.visible = not z.is_empty()
		btn_zone_del.disabled = z.is_empty()
		var zone_count: int = board.sel_zones.size()
		btn_zone_del.text = "Delete area" if zone_count < 2 else "Delete %d areas" % zone_count
		btn_zone_merge.disabled = zone_count < 2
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
	var key := "%d:%s" % [lg.size(), lg[lg.size() - 1] if not lg.is_empty() else ""]
	if key != _log_key:
		_log_key = key
		log_box.text = "\n".join(lg)

	melee.refresh()
	missile.refresh()
	_refresh_shooting()
	recovery.refresh()
	breakthrough.refresh()
