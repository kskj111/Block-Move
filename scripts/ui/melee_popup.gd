extends PanelContainer

# Shows the fight currently being resolved. Everyone sees the facts;
# only the Game Master gets the damage controls.

const Defs = preload("res://scripts/defs.gd")
const Sim = preload("res://scripts/sim.gd")
const UnitPreview = preload("res://scripts/ui/unit_preview.gd")

const CUSTOM := 5


var _title: Label
var _facts: Label
var _scroll := ScrollContainer.new()
var _details := VBoxContainer.new()
var _contact := {}
var sidebar_width := 0.0
var _prev := {}
var _info := {}
var _kill := {}
var _rows := {}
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

	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(_scroll)
	_details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_details)
	_details.resized.connect(_fit_details)
	get_viewport().size_changed.connect(_fit_details)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	_details.add_child(hb)
	_add_side(hb, "a")
	var vs := Label.new()
	vs.text = "vs"
	vs.add_theme_font_size_override("font_size", 20)
	hb.add_child(vs)
	_add_side(hb, "b")

	_facts = Label.new()
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_details.add_child(_facts)

	vb.add_child(HSeparator.new())
	_add_row(vb, "a")
	_add_row(vb, "b")

	_buttons = HBoxContainer.new()
	_buttons.alignment = BoxContainer.ALIGNMENT_END
	vb.add_child(_buttons)
	var back := Button.new()
	back.text = "Back to fights"
	back.pressed.connect(func() -> void: Game.select_melee(-1))
	_buttons.add_child(back)
	var skip := Button.new()
	skip.text = "Skip (no damage)"
	skip.pressed.connect(_on_skip)
	_buttons.add_child(skip)
	var apply := Button.new()
	apply.text = "Resolve fight"
	apply.pressed.connect(_on_apply)
	_buttons.add_child(apply)

	_waiting = Label.new()
	_waiting.text = "The Game Master is resolving this fight."
	_waiting.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	vb.add_child(_waiting)


func _fit_details() -> void:
	# Keep the damage controls and GM buttons accessible on short screens.
	var available := get_viewport_rect().size.y - position.y - 228
	_scroll.custom_minimum_size.y = minf(_details.size.y, maxf(100,available))
	reset_size()
	var center := (get_viewport_rect().size.x - sidebar_width) * 0.5
	position.x = maxf(0,center - size.x * 0.5)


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
	_info[key] = l
	var contact := Label.new()
	contact.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	contact.add_theme_font_size_override("font_size",14)
	contact.mouse_filter = Control.MOUSE_FILTER_PASS
	contact.tooltip_text = "Integrity compares both formations at peak contact. Whole-unit displacement is excluded.\nPressure received counts front ×1, flank ×2 and rear ×3. It does not shift results.\nOnly a forward approach adds momentum and charge bonus to impact.\nThe Brace order costs half the turn’s MU and increases frontal resistance through connected rear files while stationary. The percentage is for the closest supporter. Only the extra bonus tapers with depth. Supported frontal Brace reduces incoming impact at first contact. Anti-cavalry adds protection against mounted charges."
	v.add_child(contact)
	_contact[key] = contact
	var kill := CheckBox.new()
	kill.text = "Unit annihilated?"
	v.add_child(kill)
	_kill[key] = kill


func _add_row(parent: VBoxContainer, key: String) -> void:
	var hb := HBoxContainer.new()
	parent.add_child(hb)
	var name_l := Label.new()
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_l.clip_text = true
	hb.add_child(name_l)
	var level := OptionButton.new()
	for lv in Defs.DMG_LEVELS:
		level.add_item(lv.capitalize())
	level.add_item("Custom")
	level.item_selected.connect(func(_i: int) -> void: _fill(key))
	hb.add_child(level)
	var org_l := Label.new()
	org_l.text = "Org"
	hb.add_child(org_l)
	var org := _spin(key)
	hb.add_child(org)
	var mor_l := Label.new()
	mor_l.text = "Morale"
	hb.add_child(mor_l)
	var mor := _spin(key)
	hb.add_child(mor)
	var note := Label.new()
	note.custom_minimum_size.x = 96
	note.add_theme_color_override("font_color", Color(1.0, 0.6, 0.4))
	hb.add_child(note)
	_rows[key] = {"box": hb, "name": name_l, "level": level, "org": org, "mor": mor, "note": note}


func _spin(key: String) -> SpinBox:
	var sb := SpinBox.new()
	sb.max_value = 9999
	sb.step = 0.1
	sb.allow_greater = true
	sb.custom_minimum_size.x = 84
	sb.custom_arrow_step = 1.0
	sb.value_changed.connect(_on_spin_changed.bind(key))
	return sb


# Editing a number by hand turns the row into a custom result.
func _on_spin_changed(_v: float, key: String) -> void:
	if not _loading:
		_rows[key]["level"].select(CUSTOM)


static func _num(v: float) -> String:
	return Defs.fmt_num(v)


# How far into a run of fights this block is, and whether this one will cost it.
static func _fight_note(u: Dictionary) -> String:
	if Game.state["fighters"].has(u["id"]):
		return "turn %d, already fought this turn" % int(u["fight_turns"])
	var n := int(u.get("fight_turns", 0)) + 1
	var note := "turn %d of the fight" % n
	if n % 2 == 0:
		note += ": 1 stamina"
	return note


# Sets a row's damage from the chosen level, less the terrain penalty.
func _fill(key: String) -> void:
	var e := Game.selected_melee()
	if e.is_empty():
		return
	var row: Dictionary = _rows[key]
	var idx: int = row["level"].selected
	if idx >= CUSTOM:
		return
	var u: Dictionary = Game.state["units"][e[key]]
	var lv: String = Defs.DMG_LEVELS[idx]
	var foe: Dictionary = Game.state.units[e["b" if key=="a" else "a"]]
	var adjusted := Server.melee_damage(e,key,u,foe,lv,Game.state.routers)
	_loading = true
	var data_scaled: bool = e.has(key+"_strength") or e.get("contact",{}).get(u.id,{}).has("integrity_scale")
	var precise: bool = adjusted.magnitude<1.0 or u.has("commander") or foe.has("commander") or data_scaled
	for control in [row.org,row.mor]: control.step = 0.001 if precise else 0.1
	var report: Dictionary = e.get(key+"_strength",{})
	row.level.tooltip_text = row.level.tooltip_text.get_slice("\nFighters ",0)
	if report.has("roles") and Game.is_gm():
		row.level.tooltip_text += "\nFighters %d / %d (%d direct, %d supporting)\nBy enemy ID %s\nParticipation %.3f, target factor %.3f, magnitude %.3f, integrity %.3f\nOrg / morale %.3f / %.3f -> %.3f / %.3f" % [
			report.total,report.expected,report.direct,report.support,str(report.by_target),
			report.multiplier,report.scale,adjusted.magnitude,adjusted.integrity,adjusted.before_org,adjusted.before_mor,adjusted.org,adjusted.mor]
	row.org.value = Server.melee_amount(adjusted.org) if data_scaled else adjusted.org
	row.mor.value = Server.melee_amount(adjusted.mor) if data_scaled else adjusted.mor
	_loading = false


func refresh() -> void:
	var e := Game.selected_melee()
	if e.is_empty():
		visible = false
		_key = ""
		return
	visible = true
	var st: Dictionary = Game.state
	var a: Dictionary = st["units"][e["a"]]
	var b: Dictionary = st["units"][e["b"]]
	var gm := Game.is_gm()

	_title.text = "%s %d of %d" % ["Pursuit melee" if int(st["round"]) > 1 else "Melee", Game.pending_melees().find(e) + 1, Game.pending_melees().size()]
	for key: String in ["a", "b"]:
		var u: Dictionary = a if key == "a" else b
		_prev[key].set_unit(u)
		_info[key].text = "%s\n%s\nOrg %s/%s   Morale %s/%s\n%s %s/%s  (%s)\nInitiative %s   Quality %d" % [
			u["name"], Defs.unit_class(u).capitalize(),
			_num(float(u["org"])), _num(float(u["org_max"])), _num(float(u["morale"])), _num(float(u["morale_max"])),
			Defs.stamina_state(u), _num(float(u["stamina"])), _num(float(u["stamina_max"])), _fight_note(u),
			_num(float(u.get("initiative", 0.0))), int(u.get("quality", 3))]
		if e.has("ranks"):
			var c: Array = e.ranks[u.id]
			_info[key].text += "\nFront %d      Rear %d\nLeft %d        Right %d" % [c[0],c[3],c[1],c[2]]
		_info[key].text += "\n%d soldiers · Magnitude %d · %d%% damage" % [u.soldiers,u.magnitude,roundi(Server._strength(u)*100)]
		if gm and e.has(key+"_strength"):
			var report: Dictionary = e[key+"_strength"]
			_info[key].text += "\n%d here · %d engaged" % [report.allocated,report.total]
			if report.has("expected"): _info[key].text += " · base %d" % report.expected
			_info[key].text += "\n%.1f%% damage share" % (report.scale*100)
		var moved: float = float(u.get("run_mu", 0.0))
		if moved > 0.05:
			_info[key].text += "\nMoved %s MU without stopping" % _num(moved)
		var data: Dictionary = e.get("contact",{}).get(u.id,{})
		var detail: Label = _contact[key]
		detail.visible = not data.is_empty()
		if detail.visible:
			var modifier := "(%+d)" % data.get("formation",0)
			var penalty: bool = data.get("formation",0)<0
			if data.has("integrity_scale"):
				modifier = "Relative integrity %+.1f%% damage" % ((data.integrity_scale-1.0)*100)
				penalty = data.integrity_scale<1.0
			detail.modulate = Color("#ffbc88") if penalty else Color("#a8e3d1")
			detail.text = "Integrity %d%% · %s\n%s\nPressure received %d\nMomentum %s at contact · %s now\nCharge bonus +%s · Impact %s\nImpact category shift %+d" % [
				data.integrity,data.condition,modifier,data.pressure,
				_num(data.momentum),_num(u.get("momentum",0.0)),_num(data.bonus),_num(data.impact),data.charge]
			if data.has("effective_impact"):
				detail.text += "\nEnemy Brace −%s" % _num(data.brace_block)
				if data.has("reception_files"): detail.text += " (%d files)" % data.reception_files
				if data.anti_block>0: detail.text += " · Anti-cavalry −%s" % _num(data.anti_block)
				detail.text += "\nEffective impact %s" % _num(data.effective_impact)
			if data.get("braced",false):
				detail.text += "\nBraced · %s%% file support (nearest)" % _num(data.file_support*100)
			elif data.get("brace_ready",false):
				detail.text += "\nBrace ready · no push at peak"

	var lines: Array = []
	if e.has("rank_note"): lines.append(e.rank_note)
	lines.append("Fight initiative %s. The GM chooses which fight to resolve next." % _num(Sim.fight_initiative(st["units"], e)))
	if e.get("overrun", false):
		if str(e.get("by", "cavalry")) == "wedge":
			lines.append("Pierced through: %s drove clean through %s and strikes it as it passes." % [a["name"], b["name"]])
		else:
			lines.append("Breakthrough: %s rode through the routed %s and strikes it as it passes." % [a["name"], b["name"]])
	if e.get("breakthrough_reply",false):
		lines.append("Both sides fight. %s fought through %s’s ranks." % [a.name,b.name])
	elif e.get("reception_reply",false):
		lines.append("Both sides fight. %s charged the front of %s." % [a.name,b.name])
	elif e.get("front_reply",false):
		var peak: Array = e.ranks[b.id]
		lines.append("Both sides fight. %s brought its front to bear (%d of %d at peak contact)." % [
			b.name,peak[0],peak[0]+peak[1]+peak[2]+peak[3]])
	elif e["mutual"]:
		lines.append("Both sides fight." if e.has("ranks") else "Front to front: both sides fight.")
	elif e["kind"] == "rear":
		lines.append("%s strikes %s in the REAR: one-sided, no reply." % [a["name"], b["name"]])
	else:
		lines.append("%s strikes %s in the FLANK: one-sided, no reply." % [a["name"], b["name"]])
	if a["heavy"] != b["heavy"]:
		lines.append("Heavy vs light: %s is heavy, %s is light." % [
			a["name"] if a["heavy"] else b["name"], b["name"] if a["heavy"] else a["name"]])
	else:
		lines.append("Even weight: both %s." % ("heavy" if a["heavy"] else "light"))
	var ea := float(e["a_elev"])
	var eb := float(e["b_elev"])
	if not is_equal_approx(ea, eb):
		var hi: Dictionary = a if ea > eb else b
		lines.append("Uneven elevation: %s holds the higher ground (%s against %s)." % [
			hi["name"], Defs.elevation_name(maxf(ea, eb)), Defs.elevation_name(minf(ea, eb))])
	else:
		lines.append("Even elevation.")
	var terrain: Array = []
	for key: String in ["a", "b"]:
		var u: Dictionary = a if key == "a" else b
		for nm: String in e[key + "_rough"]:
			terrain.append("%s is in rough terrain (%s)." % [u["name"], nm])
		for nm: String in e[key + "_horrible"]:
			terrain.append("%s is in horrible engagement terrain (%s)." % [u["name"], nm])
	if terrain.is_empty():
		lines.append("No rough or horrible terrain.")
	else:
		lines.append_array(terrain)
	for key: String in ["a", "b"]:
		var u: Dictionary = a if key == "a" else b
		if st["routers"].has(e[key]):
			var n := int(u["rout_fights"])
			if n == 0:
				lines.append("%s is ROUTING and has been forced to fight: the first turn since it broke." % u["name"])
			else:
				lines.append("%s is ROUTING and has already been forced to fight for %d turn%s since it broke." % [
					u["name"], n, "" if n == 1 else "s"])
	for key: String in ["a", "b"]:
		var u: Dictionary = a if key == "a" else b
		if float(e[key + "_adv"]) != 0.0 and (e["mutual"] or key == "a"):
			lines.append("%s defends favourable ground: +%s damage." % [u["name"], _num(float(e[key + "_adv"]))])
	_facts.text = "\n".join(lines)

	for key: String in ["a", "b"]:
		var u: Dictionary = a if key == "a" else b
		var row: Dictionary = _rows[key]
		row["box"].visible = gm and (key == "a" or e["mutual"])
		row["name"].text = "%s deals" % u["name"]
		_kill[key].visible = gm
		var adj := float(e[key + "_adv"]) - float(e[key + "_pen"]) + float(e.get(key+"_exposure",0))
		if absf(adj) < 0.001:
			row["note"].text = ""
		else:
			row["note"].text = "modifier %s%s" % ["+" if adj > 0.0 else "-", _num(absf(adj))]
	_buttons.visible = gm
	_waiting.visible = not gm

	# Only reset the GM's choices when a different fight comes up.
	var key_now := str(e["ruling_id"])
	if key_now != _key:
		_key = key_now
		_scroll.scroll_vertical = 0
		_fit_details.call_deferred()
		for key: String in ["a", "b"]:
			var u: Dictionary = st.units[e[key]]
			var suggestion := Defs.melee_suggestion(u,b if key=="a" else a,e.get("contact",{}).get(u.id,{}))
			var level: OptionButton = _rows[key].level
			level.select(suggestion.index)
			level.tooltip_text = "Suggested %s from Neutral\nStamina %+d · Magnitude %+d · Quality %+d\nImpact %+d" % [
				level.text, suggestion.stamina, suggestion.magnitude, suggestion.quality,suggestion.charge]
			var data: Dictionary = e.get("contact",{}).get(u.id,{})
			if data.has("integrity_scale"):
				level.tooltip_text += "\nRelative integrity %+.1f%% to damage" % ((data.integrity_scale-1.0)*100)
			elif data.has("formation"):
				level.tooltip_text += "\nFormation %+d" % suggestion.formation
			_kill[key].button_pressed = false
			_fill(key)


func _on_skip() -> void:
	Game.apply_melee({"skip": true, "a_kill": _kill["a"].button_pressed, "b_kill": _kill["b"].button_pressed})


func _on_apply() -> void:
	var e := Game.selected_melee()
	if e.is_empty():
		return
	var d := {"a_kill": _kill["a"].button_pressed, "b_kill": _kill["b"].button_pressed}
	for key: String in ["a", "b"]:
		var row: Dictionary = _rows[key]
		row["org"].apply()
		row["mor"].apply()
		d[key + "_org"] = row["org"].value
		d[key + "_mor"] = row["mor"].value
		var data: Dictionary = e.get("contact",{}).get(e[key],{})
		if (e.has(key+"_strength") or data.has("integrity_scale")) and row.level.selected<CUSTOM:
			d[key+"_table"] = Defs.DMG_LEVELS[row.level.selected]
		d[key + "_lvl"] = row["level"].get_item_text(row["level"].selected).to_lower()
	Game.apply_melee(d)
