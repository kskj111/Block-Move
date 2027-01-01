extends Control

const Palette = preload("theme.gd")
const Defs = preload("res://scripts/defs.gd")
const OrderMenu = preload("order_menu.gd")
const OrderSlider = preload("order_slider.gd")
const Board = preload("res://scripts/board.gd")
const PANEL := Vector2(678,408)
const OPTIONS := ["yield_allies","maintain","snap","max_frontage","engage_all","avoid_enemy","avoid_friendly","avoid_impassable","avoid_difficult","skirmish"]
const TITLES := ["Yield to Allies","Maintain Formation","Seek Flanks","Seek Max Frontage","Engage All","Avoid Enemies","Avoid Allies","Avoid Impassable Terrain","Avoid Difficult Terrain","Skirmish"]
const SK_OPTIONS := {
	"sk_range":["Automatic","Short","Medium","Long"],
	"sk_radius":["Hold vicinity","Local","Wide","Unrestricted"],
	"sk_risk":["Cautious","Balanced","Aggressive","Reckless"]}
const RAID := {"h_pattern":["Automatic","Light strike — Ride By","Medium strike — Flank or rear","Heavy strike — Breakthrough"],
	"h_direction":["Any","Flank and rear only","Rear only"],"h_risk":SK_OPTIONS.sk_risk,"h_once":["Enabled","Disabled"]}
var raid := MenuButton.new()
var settings := MenuButton.new()
var board: Board
var formation := OrderMenu.new()
var more := OrderMenu.new()
var density := OrderSlider.new()
var cohesion := OrderSlider.new()
var toggles := {}
var mixed_icon := Palette.diamond(false,false,true)
var selected_count := Palette.box(Color("896931"))
var normal_count := StyleBoxEmpty.new()
var labels: Array[Label] = []
var values: Array[Label] = []
var roster := ScrollContainer.new()
var grid := GridContainer.new()
var cards := {}
var selection: Array = []
var brace := Button.new()
var fold := Button.new()
var collapsed := false
var log_panel: PanelContainer

func build(source: Board, log_view: PanelContainer, existing: Dictionary, commands: Array, shortcuts: Array):
	board = source
	log_panel = log_view
	size = PANEL
	name = "PlayOrders"
	Palette.paint(self)
	for i in shortcuts.size():
		var b: Button = shortcuts[i]
		b.position = Vector2(238+112*(i%2),303+45*floori(i/2.0))
		b.size = Vector2(106,38)
		b.add_theme_stylebox_override("normal",Palette.box(Color("13282aa0"),Palette.RULE,4,3))
		add_child(b)
	for i in OPTIONS.size():
		var key: String = OPTIONS[i]
		var b: CheckBox
		if existing.has(key):
			b = existing[key]
			b.reparent(self,false)
		else:
			b = CheckBox.new()
			add_child(b)
			b.toggled.connect(_toggle.bind(key))
		b.text = TITLES[i]
		b.layout_direction = Control.LAYOUT_DIRECTION_RTL
		b.text_direction = Control.TEXT_DIRECTION_LTR
		b.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.add_theme_font_size_override("font_size",15)
		b.position = Vector2(13,58+i*24)
		b.size = Vector2(212,24)
		toggles[key] = b
	toggles.skirmish.size.x = 114
	toggles.skirmish.mouse_entered.connect(board.show_skirmish_hint.bind(true))
	toggles.skirmish.mouse_exited.connect(board.show_skirmish_hint.bind(false))
	toggles.skirmish.tooltip_text = "Evade visible threats after manual moves. Shift-click in Target mode to toggle several targets."
	add_child(raid)
	raid.position = Vector2(470,31)
	raid.size = Vector2(192,32)
	raid.text = "Harassment"
	raid.tooltip_text = "Right-click an enemy to Harass, or enable Harass at Will. Gold shows approach, orange contact and green withdrawal."
	raid.add_theme_font_size_override("font_size",15)
	raid.get_popup().id_pressed.connect(func(id):
		var edits := {}
		for uid in board.group():
			if Game.state.units[uid].role!="melee": continue
			if id==20: edits[uid] = {"harass_any":not Game.get_orders(uid).get("harass_any",false)}
			else: edits[uid] = {RAID.keys()[id/4]:id%4}
		if not edits.is_empty(): Game.edit_orders(edits))
	add_child(settings)
	settings.position = Vector2(132,274)
	settings.size = Vector2(92,24)
	settings.text = "Settings"
	settings.add_theme_font_size_override("font_size",14)
	settings.get_popup().id_pressed.connect(func(id):
		var edits := {}
		for uid in board.group():
			if Game.state.units[uid].role=="missile": edits[uid] = {SK_OPTIONS.keys()[id/4]:id%4}
		if not edits.is_empty(): Game.edit_orders(edits))
	toggles.engage_all.tooltip_text = "After movement, idle soldiers reinforce all enemies in contact using remaining MU. Repeats until unchecked. Replaces targeted Engage."
	toggles.maintain.tooltip_text = "Keep ranks for new moves. Turn off to break ranks, run and reform."
	for i in 6:
		var l := Label.new()
		l.position = Vector2(239,72+i*37)
		add_child(l)
		labels.append(l)
		var v := Label.new()
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		v.position = Vector2(239,72+i*37)
		v.size = Vector2(217,24)
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_theme_color_override("font_color",Palette.GOLD)
		add_child(v)
		values.append(v)
	for control in [density,cohesion]:
		add_child(control)
		control.position = Vector2(17,298 if control==density else 351)
	density.build("Formation Density",0)
	cohesion.build("Unit Cohesion",1)
	density.committed.connect(_setting.bind("density"))
	cohesion.committed.connect(_setting.bind("cohesion"))
	roster.position = Vector2(470,72)
	roster.size = Vector2(196,323)
	roster.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(roster)
	grid.columns = 2
	grid.add_theme_constant_override("h_separation",6)
	grid.add_theme_constant_override("v_separation",7)
	roster.add_child(grid)
	add_child(formation)
	formation.build(Vector2(81,14),false)
	formation.chosen.connect(board.set_formation)
	add_child(more)
	more.build(Vector2(197,14),true,commands)
	more.trigger.tooltip_text = "Turn orders and unit inspection"
	add_child(brace)
	brace.position = Vector2(277,30)
	brace.size = Vector2(178,34)
	brace.tooltip_text = "Spend half the full movement allowance here. Gain extra frontal file support while stationary this turn."
	brace.pressed.connect(func():
		var edits := board.brace_orders()
		if not edits.is_empty(): Game.edit_orders(edits))
	add_child(fold)
	fold.position = Vector2(592,1)
	fold.size = Vector2(84,26)
	fold.pressed.connect(func():
		collapsed = not collapsed
		_layout())
	get_viewport().size_changed.connect(_layout)
	_layout()

func _layout():
	var view := get_viewport_rect().size
	var factor := minf((view.y-50)/684.0,minf(1.0,minf((view.x-360)/PANEL.x,maxf(.76,view.y/1140.0))))
	scale = Vector2.ONE*maxf(.45,factor)
	position = Vector2(0,view.y-(28 if collapsed else PANEL.y)*scale.y)
	fold.text = "Orders  +" if collapsed else "Hide  −"
	for child in get_children():
		if child!=fold: child.visible = not collapsed
	var left := ceilf(PANEL.x*scale.x)+8 if visible and not collapsed else 8.0
	if view.x-left-360<180:
		left = 8
		log_panel.offset_bottom = position.y-view.y-58
	else:
		log_panel.offset_bottom = -8 if not collapsed or not visible else -36
	log_panel.offset_top = log_panel.offset_bottom-112
	log_panel.offset_left = left
	log_panel.offset_right = minf(left+432,view.x-360)
	queue_redraw()

func _draw():
	if not collapsed:
		for y in [106,178]:
			draw_line(Vector2(18,y),Vector2(221,y),Palette.RULE)
		for i in labels.size():
			if labels[i].visible:
				draw_line(Vector2(239,100+37*i),Vector2(456,100+37*i),Palette.RULE)
	draw_rect(Rect2(0,0,PANEL.x,28),Color("10272bce"))
	for y in [0,4,24,28]:
		draw_line(Vector2(0,y),Vector2(PANEL.x,y),Palette.BRASS if y==0 or y==28 else Palette.RULE)

func _select(uid: int):
	if not Game.state.units.has(uid): return
	if Input.is_key_pressed(KEY_SHIFT): board.toggle_select(uid)
	else: board.select(uid)

func _cards(team: String):
	var units: Dictionary = Game.state.units
	var ids := units.keys().filter(func(id): return units[id].team==team)
	ids.sort()
	if cards.keys()!=ids:
		for child in grid.get_children():
			grid.remove_child(child)
			child.queue_free()
		cards.clear()
		for uid in ids:
			var b := Button.new()
			b.custom_minimum_size = Vector2(88,158)
			b.toggle_mode = true
			b.pressed.connect(_select.bind(uid))
			for key in ["normal","pressed","hover","hover_pressed"]:
				var on: bool = key.contains("pressed")
				var bg := Palette.box(Color("263330") if on else Palette.TEAL,Palette.GOLD if on or key=="hover" else Palette.RULE)
				if on: bg.set_border_width_all(2)
				b.add_theme_stylebox_override(key,bg)
			var count := Label.new()
			count.mouse_filter = MOUSE_FILTER_IGNORE
			count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			count.position = Vector2(5,5)
			count.size = Vector2(78,26)
			b.add_child(count)
			grid.add_child(b)
			cards[uid] = b
	for uid in ids:
		var u: Dictionary = units[uid]
		var b: Button = cards[uid]
		var active: bool = uid in board.sel_ids
		b.set_pressed_no_signal(active)
		b.tooltip_text = str(u.name)+" · Shift-click to add or remove"
		var count: Label = b.get_child(0)
		count.text = "%d / %d" % [u.soldiers,u.get("marker_base",u.soldiers)]
		count.add_theme_stylebox_override("normal",selected_count if active else normal_count)

func _toggle(on: bool, key: String):
	if key=="maintain":
		board.break_ranks = not on
		return
	var edits := {}
	for uid in board.group():
		if key=="skirmish" and Game.state.units[uid].role!="missile": continue
		if key=="engage_all":
			if Game.state.units[uid].role!="melee": continue
			edits[uid] = {key:on}
			if on and not board._engage_targets(uid).is_empty(): edits[uid].steps = []
		else: edits[uid] = {key:on}
	Game.edit_orders(edits)

func _setting(value: int, key: String):
	var edits := {}
	for uid in board.group():
		if key=="density": Game.plot_setting(uid,"density_order",value)
		else: edits[uid] = {key:value}
	if not edits.is_empty(): Game.edit_orders(edits)
	refresh()

func _stat(row: int, title: String, value: String):
	var font := labels[row].get_theme_font("font")
	var width := font.get_string_size(title+"  "+value,HORIZONTAL_ALIGNMENT_LEFT,-1,16).x
	var px := clampi(floori(16*217/maxf(width,1)),12,16)
	labels[row].add_theme_font_size_override("font_size",px)
	values[row].add_theme_font_size_override("font_size",px)
	labels[row].text = title
	values[row].text = value

func _statistics(ids: Array):
	var multi := ids.size()>1
	var prefix := "Avg. " if multi else ""
	var stats := ["org","morale","stamina"]
	var titles := ["Organization","Morale","Stamina"]
	if not multi: titles[2] += " · " + Defs.stamina_state(Game.state.units[ids[0]])
	for i in 3:
		var points := 0.0
		var maximum := 0.0
		for uid in ids:
			var u: Dictionary = Game.state.units[uid]
			points += u[stats[i]]
			maximum += u[stats[i]+"_max"]
		_stat(i,prefix+titles[i],Defs.fmt_num(points/ids.size())+"/"+Defs.fmt_num(maximum/ids.size()))
	var lowest := INF
	var allowance := 0.0
	var penalty := 0.0
	var damage := 0.0
	for uid in ids:
		var u: Dictionary = Game.state.units[uid]
		var pace := Defs.stamina_factor(u)
		var left: float = board.order_summary(uid).move_left
		if left<lowest:
			lowest = left
			allowance = u.move*pace
		penalty += 1.0-pace
		damage += 1.0-Server.Soldiers.damage_scale(u)
	_stat(3,"Lowest MU" if multi else "Movement Units",Defs.fmt_num(lowest)+"/"+Defs.fmt_num(allowance))
	_stat(4,prefix+"Move penalty",Defs.fmt_num(100*penalty/ids.size())+"%")
	_stat(5,prefix+"Damage penalty",Defs.fmt_num(100*damage/ids.size())+"%")

func _scroll_selected():
	if cards.has(board.sel_unit):
		roster.ensure_control_visible(cards[board.sel_unit])

func refresh():
	var units: Dictionary = Game.state.units
	var ids := board.sel_ids.filter(func(id): return units.has(id))
	var team: String = Game.role
	if Game.is_gm():
		team = units[board.sel_unit].team if units.has(board.sel_unit) else "red"
		if ids.is_empty() and not units.is_empty() and not units.values().any(func(u): return u.team==team):
			team = units.values()[0].team
	visible = board.mode=="orders" and Game.state.phase in ["plot","paused"] and team in Defs.TEAMS and not units.is_empty()
	_layout()
	if not visible: return
	_cards(team)
	if selection!=ids and cards.has(board.sel_unit):
		_scroll_selected.call_deferred()
	selection = ids
	if not ids.is_empty(): _statistics(ids)
	else:
		for i in labels.size(): _stat(i,"Select a unit" if i==0 else "","")
	var group := board.group()
	var editable := not group.is_empty() and group.size()==ids.size()
	for key in OPTIONS:
		var box: CheckBox = toggles[key]
		box.disabled = not editable or (key.begins_with("avoid_") and Game.state.phase!="plot")
		var eligible := ids
		if key=="engage_all": eligible = ids.filter(func(id): return units[id].role=="melee")
		if key=="skirmish": eligible = ids.filter(func(id): return units[id].role=="missile")
		if eligible.is_empty(): box.disabled = true
		var count := eligible.filter(func(id): return not board._breaks_ranks(id) if key=="maintain" else Game.get_orders(id).get(key,units[id].get(key,false))).size()
		box.set_pressed_no_signal(key=="maintain" if eligible.is_empty() else count==eligible.size())
		if count>0 and count<eligible.size():
			box.add_theme_icon_override("unchecked",mixed_icon)
		elif box.has_theme_icon_override("unchecked"):
			box.remove_theme_icon_override("unchecked")
		if key=="skirmish":
			settings.disabled = box.disabled
			var enabled := eligible.filter(func(id): return Game.get_orders(id).get("skirmish",false))
			settings.tooltip_text = "Skirmish settings"
			if not enabled.is_empty(): settings.tooltip_text = Game.get_orders(enabled[0]).get("sk_status","Ready")
			var popup := settings.get_popup()
			if not popup.visible:
				popup.clear()
				for i in 3:
					var option: String = SK_OPTIONS.keys()[i]
					popup.add_separator(["Preferred firing range","Operating radius","Aggression"][i])
					for j in 4:
						popup.add_radio_check_item(SK_OPTIONS[option][j],i*4+j)
						popup.set_item_checked(popup.item_count-1,not eligible.is_empty() and eligible.all(func(id): return Game.get_orders(id).get(option,mini(i,1))==j))
	var riders := ids.filter(func(id): return units[id].role=="melee")
	raid.disabled = not editable or riders.is_empty()
	raid.text = "Harass · Strike settings"
	if not riders.is_empty():
		var first: int = Game.get_orders(riders[0]).get("h_pattern",0)
		var same := riders.all(func(id): return Game.get_orders(id).get("h_pattern",0)==first)
		var active := riders.any(func(id): return Game.get_orders(id).get("harass_any",false) or not Game.get_orders(id).get("harass",[]).is_empty())
		raid.text = "%sHarass · %s ▾" % ["✓ " if active else "",Board.STRIKES[first] if same else "Mixed"]
	var menu := raid.get_popup()
	if not raid.disabled and not menu.visible:
		menu.clear()
		menu.add_check_item("Harass at Will",20)
		menu.set_item_checked(0,riders.all(func(id): return Game.get_orders(id).get("harass_any",false)))
		for i in 4:
			var field: String = RAID.keys()[i]
			menu.add_separator(["Attack preference","Attack direction","Aggression","Repeat attacks"][i])
			for j in RAID[field].size():
				menu.add_radio_check_item(RAID[field][j],4*i+j)
				menu.set_item_checked(menu.item_count-1,riders.all(func(id): return Game.get_orders(id).get(field,1 if i==2 else 0)==j))
	var cap := 10
	var can_shape := editable
	var can_density := editable
	var form := ""
	var d := -1
	var c := -1
	for uid in ids:
		var u := board.planned_unit(uid)
		var order := Game.get_orders(uid)
		var steps: Array = order.steps
		cap = mini(cap,Server.Soldiers.org_cap(u))
		var dens := roundi(Server.Soldiers.density(u))
		var coh := clampi(order.get("cohesion",Server.Soldiers.cohesion(u)),1,Server.Soldiers.org_cap(u))
		d = dens if form=="" or d==dens else -1
		c = coh if form=="" or c==coh else -1
		form = u.formation if form=="" or form==u.formation else "mixed"
		if order.has("charge") or u.role=="commander" or (not steps.is_empty() and steps[0].has("engage")):
			can_shape = false
			can_density = false
		elif editable:
			can_density = can_density and (steps.size()<40 or steps[-1].has("density_order"))
			can_shape = can_shape and u.move>=Server.Soldiers.CHANGE_MU and (steps.size()<40 or steps[-1].has("shape_order"))
	brace.disabled = not editable or board.brace_orders().is_empty()
	brace.text = "Brace · 50% MU"
	if ids.size()==1:
		var uid: int = ids[0]
		if Game.state.get("brace_paid",{}).has(uid):
			brace.text = "Brace paid"
		elif Game.get_orders(uid).steps.any(func(s): return s.has("brace_order")):
			brace.text = "Brace queued"
		else:
			brace.text = "Brace · %s MU" % snappedf(units[uid].move*Defs.stamina_factor(units[uid])*Server.Soldiers.BRACE_COST,0.01)
	formation.shape = form if form!="" else "mixed"
	formation.enabled = can_shape
	if not can_shape: formation.menu.hide()
	formation.trigger.queue_redraw()
	density.sync(d,cap,can_density)
	cohesion.sync(c,cap,editable and Game.state.phase=="plot")
	queue_redraw()
